# t/1099-websocket-windows-pipe-input.t
#
# Issue 272 part 1: sending input to a running command on the
# Windows path. Today the platform flag (the serving config's
# windows value, built from Platform::is_windows) makes
# _new_command_producer skip the input channel entirely - the
# command's stdin is the null device - and _handle_send refuse
# every send with the platform no-input refusal, in two places:
# for a held command, and on the ended-command tombstone path,
# where the platform refusal deliberately sits ahead of the
# ended answer because a command reading the null device ends
# at once. The change under pin gives the native spawn a pipe
# for the child's stdin, holds the write end on the producer
# record, drains the queue through it under the same contract
# as the FIFO path, and takes both refusal checks off.
#
# The pins:
# - Control (no flag): the bounded-queue flood on the plain
#   path draws the queue-full refusal - the queue rules sit
#   below the platform checks and are platform-blind, so this
#   cell is green before and after the change.
# - P1: under the flag, a send to the echo command is delivered
#   and echoed, and a second send also arrives - the command
#   never sees an end of input between sends.
# - P2: under the flag, a single payload over the 64 KiB bound
#   is refused whole with the queue-full refusal, no part of it
#   is delivered, and the producer still takes a normal send
#   afterwards.
# - P3: under the flag, flooding a non-reading command past
#   the bound draws the queue-full refusal, and a second
#   subscription keeps streaming throughout - the drain never
#   stalls the loop.
# - P4: under the flag, a send after the command has ended
#   draws the ended refusal on the tombstone path, not the
#   platform refusal - the platform refusal is gone from both
#   places it sits today.
#
# Coverage boundary, stated plainly: the AMD64 leg cannot run
# Windows, so the flagged cells drive the branch through the
# product's platform seams - Platform::is_windows and the
# WebSocket module's imported is_windows glob, localised for
# the flagged server's whole life, the serving clone taking
# the values in force at start (the t/1061 technique). That
# proves the branch's logic end to end on this leg. The
# Windows native behaviour itself - CreatePipe inheritance,
# the Win32 nonblocking write, handle behaviour when the
# child dies - is NOT proven here and waits for the Windows
# machine check.

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Config ();
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::WebSocket;

$SIG{PIPE} = 'IGNORE';

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $content;
    close $fh;
}

# --- Fixtures: an echo command, a non-reading command, a
# --- short-lived command, and a ticking collector (the
# --- t/1061 shapes).
my $skill_dir = $paths->skill_root('wsfixture');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# wsf\n" );
_write( File::Spec->catfile( $skill_dir, 'cli', 'echo' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . "print 'args: ' . join(' ', \@ARGV) . \"\\n\";\n"
      . "while (my \$line = <STDIN>) { chomp \$line; print \"echo: \$line\\n\"; }\n" );
_write( File::Spec->catfile( $skill_dir, 'cli', 'noread' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . "my \$n = 0;\nwhile (1) { \$n++; print \"noread tick \$n\\n\"; sleep 1; }\n" );
_write( File::Spec->catfile( $skill_dir, 'cli', 'short' ),
    "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\nprint \"short lived\\n\";\n" );
chmod 0755,
  File::Spec->catfile( $skill_dir, 'cli', 'echo' ),
  File::Spec->catfile( $skill_dir, 'cli', 'noread' ),
  File::Spec->catfile( $skill_dir, 'cli', 'short' );

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my $job = {
    name     => 'indrun',
    command  => q{perl -e "print qq(indrun tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);
my $loop_pid;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $loop_pid = $runner->start_loop($job);
}
ok( $loop_pid, 'the fixture collector loop starts' );
Time::HiRes::sleep(2.4);

my $COOKIE;
{
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $ECHO_A = 'ws:cmd@wsfixture.echo';
my $ECHO_C = 'ws:cmd@wsfixture.echo?big=1';
my $NOREAD = 'ws:cmd@wsfixture.noread';
my $SHORT  = 'ws:cmd@wsfixture.short';

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;
sub unwrapped {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( $env && ref $env eq 'HASH' && exists $env->{identity}
          && defined $env->{payload} && !ref $env->{payload} )
      ? $env->{payload}
      : $frame;
}

sub drain_matching {
    my ( $sock, $seconds, $wanted ) = @_;
    my @hits;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1;
        my $effective = unwrapped($payload);
        push @hits, $effective if $wanted->($effective);
    }
    return \@hits;
}

sub refusal_with {
    my ( $payload, $concept ) = @_;
    return ( $payload =~ /refus/i && $payload =~ $concept ) ? 1 : 0;
}

sub _conn {
    my ($port) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    return $sock;
}

sub _flood_queue_full {
    my ( $port, $label ) = @_;
    my $c = _conn($port);
    Local::WebSocketProbe::ws_send_text( $c, $NOREAD );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:collector:indrun' );
    Local::WebSocketProbe::ws_collect_text( $c, 8 );
    my $chunk = 'x' x 8192;
    my @during;
    for my $i ( 1 .. 40 ) {
        Local::WebSocketProbe::ws_send_text( $c, "send $NOREAD $chunk" );
        if ( $i % 8 == 0 ) {
            my $f = drain_matching( $c, 1, sub { 1 } );
            push @during, @$f;
        }
    }
    my $after = drain_matching( $c, 6, sub { 1 } );
    my @all = ( @during, @$after );
    ok( ( grep { refusal_with( $_, qr/queue.*full|full.*queue/i ) } @all ) >= 1,
        "$label: flooding a non-reading command past 64 KiB draws the queue-full refusal" );
    ok( ( grep { /indrun tick/ } @all ) >= 1,
        "$label: a second subscription keeps streaming throughout the flood - the loop never stalls" );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# ----------------------------------------------------------------
# Control: the plain path's queue bound, unflagged. Green at
# master; a red here is a finding, not a pin adjustment.
# ----------------------------------------------------------------
{
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
    my $started;
  SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        $started = eval { $server->start; 1 };
        ok( $started, 'control: the plain server starts' );
    }
    _flood_queue_full( $port, 'control' ) if $started;
    $server->stop if $started;
}

# ----------------------------------------------------------------
# The flagged server: the platform seams localised for its
# whole life (see the header for what this does and does not
# prove).
# ----------------------------------------------------------------
{
    no warnings qw(once redefine);
    local *Developer::Dashboard::Platform::is_windows = sub { 1 };
    local *Developer::Dashboard::WebSocket::is_windows = sub { 1 };

    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
    my $started;
  SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        $started = eval { $server->start; 1 };
        ok( $started, 'flagged: the dedicated server starts under the localised platform flag' );
    }

  SKIP: {
        skip 'flagged server did not start', 5 if !$started;

        # P1: delivery, and no end of input between sends.
        {
            my $c = _conn($port);
            Local::WebSocketProbe::ws_send_text( $c, $ECHO_A );
            Local::WebSocketProbe::ws_collect_text( $c, 5 );
            Local::WebSocketProbe::ws_send_text( $c, "send $ECHO_A hello pipe" );
            my $first = drain_matching( $c, 6, sub { $_[0] =~ /echo: hello pipe/ } );
            ok( @$first >= 1, 'P1: under the flag a send is delivered to the command and echoed' );
            Local::WebSocketProbe::ws_send_text( $c, "send $ECHO_A second line" );
            my $second = drain_matching( $c, 6, sub { $_[0] =~ /echo: second line/ } );
            ok( @$second >= 1,
                'P1: a second send also arrives - no end of input between sends' );
            Local::WebSocketProbe::ws_send_close($c);
            close $c;
        }

        # P2: the oversize payload refused whole, under the flag.
        {
            my $big = _conn($port);
            Local::WebSocketProbe::ws_send_text( $big, $ECHO_C );
            Local::WebSocketProbe::ws_collect_text( $big, 5 );
            Local::WebSocketProbe::ws_send_text( $big, "send $ECHO_C " . ( 'y' x 71680 ) );
            my $r = drain_matching( $big, 6,
                sub { refusal_with( $_[0], qr/queue.*full|full.*queue/i ) } );
            ok( @$r >= 1, 'P2: under the flag a single payload over 64 KiB draws the queue-full refusal' );
            my $echoed = drain_matching( $big, 2, sub { length( $_[0] ) > 2000 } );
            ok( @$echoed == 0, 'P2: no part of the oversize payload is delivered' );
            Local::WebSocketProbe::ws_send_text( $big, "send $ECHO_C still alive" );
            my $alive = drain_matching( $big, 6, sub { $_[0] =~ /echo: still alive/ } );
            ok( @$alive >= 1, 'P2: the producer still takes a normal send after the refusal' );
            Local::WebSocketProbe::ws_send_close($big);
            close $big;
        }

        # P3: the bounded queue under the flag.
        _flood_queue_full( $port, 'P3' );

        # P4: the tombstone path gives the ended answer.
        {
            my $c = _conn($port);
            Local::WebSocketProbe::ws_send_text( $c, $SHORT );
            my @lived = map { unwrapped($_) } Local::WebSocketProbe::ws_collect_text( $c, 8 );
            ok( ( grep { /short lived/ } @lived ), 'P4 setup: the short command streamed its line' );
            my $ended = 0;
            my $platform = 0;
            for my $try ( 1 .. 10 ) {
                Local::WebSocketProbe::ws_send_text( $c, "send $SHORT late $try" );
                my $r = drain_matching( $c, 1, sub { $_[0] =~ /refus/i } );
                for my $hit (@$r) {
                    $platform = 1 if refusal_with( $hit, qr/platform|windows/i );
                    $ended    = 1 if refusal_with( $hit, qr/ended|has ended|no longer running/i );
                }
                last if $ended || $platform;
            }
            ok( $ended && !$platform,
                'P4: under the flag a send after the command has ended draws the ended refusal, not the platform refusal' );
            Local::WebSocketProbe::ws_send_close($c);
            close $c;
        }
    }
    $server->stop if $started;
}

# ----------------------------------------------------------------
# Q round on PR 281: a fatal write error on the pipe path must
# close the pipe and clear the producer's pipe pid, as the FIFO
# path closes its handle on the same condition - otherwise every
# later drain retries the dead pipe. Staged at unit level on a
# fabricated producer record over a real pipe whose reader has
# exited.
# ----------------------------------------------------------------
{
    my $dead = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-e', 'exit 0' ], { stdin_pipe => 1 } );
    ok( $dead, 'dead-pipe cell: the short-lived reader spawns' );
    my $exited = 0;
    for my $i ( 1 .. 50 ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($dead) ) { $exited = 1; last }
        Time::HiRes::sleep(0.1);
    }
    ok( $exited, 'the reader has exited - its pipe read end is gone' );
    my $producer = {
        in_pipe_pid => $dead,
        in_fifo     => undef,
        in_fh       => undef,
        in_queue    => "queued after death\n",
    };
    Developer::Dashboard::WebSocket::_drain_input($producer);
    is( $producer->{in_queue}, '',
        'a fatal write error clears the queue' );
    ok( !defined $producer->{in_pipe_pid},
        'a fatal write error clears the pipe pid - the dead pipe is not retried' );
    $! = 0;
    my $w = Developer::Dashboard::GoRoutine::write_stdin( $dead, "x\n" );
    ok( !defined $w && $!{EBADF},
        'the native pipe itself is closed after the fatal error (EBADF, not EPIPE)' );
    $producer->{in_queue} = "later data\n";
    Developer::Dashboard::WebSocket::_drain_input($producer);
    ok( !defined $producer->{in_pipe_pid}
          && $producer->{in_queue} eq "later data\n",
        'a later drain leaves the closed state and the queued data untouched' );
    eval { Developer::Dashboard::GoRoutine::wait_process($dead) };
}

$runner->stop_loop('indrun') if $loop_pid;
done_testing();

__END__

=head1 NAME

t/1099-websocket-windows-pipe-input.t - issue 272 part 1: command input on the Windows pipe path

=head1 PURPOSE

Pins the behaviour the Windows input change must land: input
reaches a running command under the platform flag, under the
same queue limits as the FIFO path, and the platform no-input
refusal is gone from both places it sits today.

=head1 WHY IT EXISTS

Issue 272 part 1. On Windows a command's stdin is the null
device and every send draws the platform refusal; the fix
gives the native spawn a pipe for the child's stdin and takes
the refusals off once the working path is proven.

=head1 WHEN TO USE

Run when the WebSocket send path, the producer input channel
or the native spawn changes.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1099-websocket-windows-pipe-input.t

=head1 WHAT USES IT

Nothing in production code; it is a test.

=head1 EXAMPLES

The flagged cells localise the platform seams for a dedicated
server, subscribe the fixture echo command, and send through
the shipped send verb.

=head1 EXPECTED STATE

At the head this file was written (master 52ffdbb6) the
control cell passes and every flagged cell fails: P1 and P2's
delivery assertions draw the platform refusal, P2's and P3's
queue-full assertions draw the platform refusal instead, and
P4 draws the platform refusal on the tombstone path. After
the fix every cell passes on this leg; the Windows native
behaviour itself is proven only by the Windows machine check.

=cut
