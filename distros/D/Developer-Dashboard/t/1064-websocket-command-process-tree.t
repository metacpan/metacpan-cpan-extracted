use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::FileRegistry;

# Item 84, Michael's pre-merge ruling (relayed by Ryan, 9 Dec
# 2026): when the last listener leaves and the idle window
# closes, termination must take the command's whole process
# family, not the command's pid alone - children the command
# spawned are never signalled today and survive. The semantics
# are part of the contract: with more than one listener an
# unsubscribe kills nothing, neither the command nor its
# children; only the last listener leaving starts the clock.
#
# P1 a fixture command spawns a child of its own; both alive
#    while subscribed.
# P2 two listeners on the identity; one unsubscribes: command
#    pid alive, child pid alive, the remaining listener still
#    receiving frames.
# P3 the last listener unsubscribes: inside the idle window both
#    still alive (no instant kill); after the window closes the
#    command pid is dead AND the child pid is dead, and the
#    producer is freed - a fresh subscribe starts a new producer
#    with a new pid.
# P4 no leftovers: after termination neither pid answers, and
#    the file leaves zero stray processes behind its runs.
# P5 a fixture command that ignores TERM: the KILL that follows
#    takes the whole family, child included.
# P6 the abandonment path: a sole listener whose socket closes
#    with no unsubscribe frame - inside the window the family
#    lives, after it both are dead and the producer is freed,
#    exactly as in P3.
# P7 two listeners, one drops its connection without
#    unsubscribing: nothing dies, the remaining listener keeps
#    receiving, as in P2.
#
# The fixture commands print both pids in every tick line, so
# the pins read the family straight off the stream. A zombie
# counts as dead: the family is judged on whether anything still
# runs, not on whether a corpse awaits reaping.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $content;
    close $fh;
    return 1;
}

# The wstree fixture skill: parent forks a child that sleeps
# forever with its output sent nowhere, then ticks its own and
# the child's pid. stubborn sets TERM to IGNORE before the fork,
# so the child inherits the deafness.
my $skill_dir = $paths->skill_root('wstree');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# wstree\n" );
my $CHILD_AND_TICKS =
    "my \$child = fork();\ndie \"fork failed\" if !defined \$child;\n"
  . "if (\$child == 0) { open STDOUT, '>', '/dev/null' or exit 1; open STDERR, '>', '/dev/null' or exit 1; while (1) { sleep 1; } exit 0; }\n"
  . "my \$n = 0;\nwhile (1) { \$n++; print \"tree tick parent=\$\$ child=\$child n=\$n\\n\"; select undef, undef, undef, 0.4; }\n";
_write( File::Spec->catfile( $skill_dir, 'cli', 'parent' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n" . $CHILD_AND_TICKS );
_write( File::Spec->catfile( $skill_dir, 'cli', 'stubborn' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n\$SIG{TERM} = 'IGNORE';\n" . $CHILD_AND_TICKS );
chmod 0755,
  File::Spec->catfile( $skill_dir, 'cli', 'parent' ),
  File::Spec->catfile( $skill_dir, 'cli', 'stubborn' );

my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 ) : undef;
my $started = $server && eval { $server->start; 1 };
ok( $started, 'the WebSocket server starts with a 2 second idle window' );

# Every pid this file ever sees is recorded, and the END block
# KILLs any of them still running: a failed run must not leave
# the fixture family behind on the box.
my @known_pids;
END { for my $pid (@known_pids) { eval { kill 'KILL', $pid } } }

sub pid_running {
    my ($pid) = @_;
    return 0 if !$pid || !kill 0, $pid;
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $stat = <$fh>;
        close $fh;
        return 0 if $stat && $stat =~ /\) Z /;
    }
    return 1;
}

sub await_dead {
    my ( $pid, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        return 1 if !pid_running($pid);
        Time::HiRes::sleep(0.1);
    }
    return !pid_running($pid);
}

sub conn {
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    return $sock;
}

# Item 87 re-pin: producer frames travel inside the frame
# envelope, so the tick matchers read the envelope's payload,
# and only there - a bare tick frame maps to the sentinel.
use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;
sub unwrapped {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( $env && ref $env eq 'HASH' && exists $env->{identity}
          && defined $env->{payload} && !ref $env->{payload} )
      ? $env->{payload}
      : '__NOT_AN_ENVELOPE__';
}

sub await_tick {
    my ( $sock, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1 || !defined $payload;
        my $text = unwrapped($payload);
        if ( $text =~ /tree tick parent=(\d+) child=(\d+)/ ) {
            push @known_pids, $1, $2;
            return ( $1 + 0, $2 + 0 );
        }
    }
    return ( undef, undef );
}

sub drain {
    my ( $sock, $seconds ) = @_;
    my $deadline = time() + $seconds;
    my $frames = 0;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1;
        $frames++ if defined $payload && unwrapped($payload) =~ /tree tick/;
    }
    return $frames;
}

my $PARENT_ID   = 'ws:cmd@wstree.parent';
my $STUBBORN_ID = 'ws:cmd@wstree.stubborn';

# P1 and P2: one producer, two listeners; one leaves, nothing dies.
{
    my $a = conn();
    Local::WebSocketProbe::ws_send_text( $a, $PARENT_ID );
    my ( $ppid, $cpid ) = await_tick( $a, 10 );
    ok( $ppid && pid_running($ppid), 'P1: the fixture command runs while subscribed' );
    ok( $cpid && pid_running($cpid), 'P1: the child it spawned runs while subscribed' );

    my $b = conn();
    Local::WebSocketProbe::ws_send_text( $b, $PARENT_ID );
    my ( $ppid_b, undef ) = await_tick( $b, 10 );
    is( $ppid_b, $ppid, 'P2 setup: the second listener joins the same producer' );

    Local::WebSocketProbe::ws_send_text( $a, "unsubscribe $PARENT_ID" );
    drain( $b, 1 );
    ok( pid_running($ppid), 'P2: with a listener remaining, the command pid is untouched' );
    ok( pid_running($cpid), 'P2: with a listener remaining, the child pid is untouched' );
    ok( drain( $b, 3 ) >= 1, 'P2: the remaining listener still receives frames' );

    # P3: the last listener leaves; the window runs, then the
    # whole family goes and the producer is freed.
    Local::WebSocketProbe::ws_send_text( $b, "unsubscribe $PARENT_ID" );
    Time::HiRes::sleep(0.8);
    ok( pid_running($ppid), 'P3: inside the idle window the command pid still lives' );
    ok( pid_running($cpid), 'P3: inside the idle window the child pid still lives' );
    ok( await_dead( $ppid, 12 ), 'P3: after the window the command pid is dead' );
    ok( await_dead( $cpid, 12 ), 'P3: after the window the child pid is dead with it' );

    my $c = conn();
    Local::WebSocketProbe::ws_send_text( $c, $PARENT_ID );
    my ( $ppid2, $cpid2 ) = await_tick( $c, 10 );
    ok( $ppid2 && $ppid2 != $ppid, 'P3: a fresh subscribe starts a new producer with a new pid' );
    Local::WebSocketProbe::ws_send_text( $c, "unsubscribe $PARENT_ID" );
    await_dead( $ppid2, 12 );
    await_dead( $cpid2, 12 );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
    Local::WebSocketProbe::ws_send_close($a);
    close $a;
    Local::WebSocketProbe::ws_send_close($b);
    close $b;
}

# P5: the TERM-deaf family still falls to the KILL, whole.
{
    my $d = conn();
    Local::WebSocketProbe::ws_send_text( $d, $STUBBORN_ID );
    my ( $spid, $scpid ) = await_tick( $d, 10 );
    ok( $spid && pid_running($spid), 'P5 setup: the TERM-deaf command runs while subscribed' );
    ok( $scpid && pid_running($scpid), 'P5 setup: its TERM-deaf child runs while subscribed' );
    Local::WebSocketProbe::ws_send_text( $d, "unsubscribe $STUBBORN_ID" );
    ok( await_dead( $spid, 15 ), 'P5: the KILL after the ignored TERM takes the command' );
    ok( await_dead( $scpid, 15 ), 'P5: the KILL takes the child with it' );
    Local::WebSocketProbe::ws_send_close($d);
    close $d;
}

# P7 and P6: the abandonment path - no unsubscribe frame, the
# connection simply drops.
{
    my $e = conn();
    Local::WebSocketProbe::ws_send_text( $e, $PARENT_ID );
    my ( $p7p, $p7c ) = await_tick( $e, 10 );
    my $f = conn();
    Local::WebSocketProbe::ws_send_text( $f, $PARENT_ID );
    await_tick( $f, 10 );
    close $e;    # the drop: no close frame, no unsubscribe
    Time::HiRes::sleep(1);
    ok( $p7p && pid_running($p7p), 'P7: one listener dropping kills no command' );
    ok( $p7c && pid_running($p7c), 'P7: one listener dropping kills no child' );
    drain( $f, 0.5 );
    ok( drain( $f, 3 ) >= 1, 'P7: the remaining listener still receives frames' );
    close $f;
    await_dead( $p7p, 12 );
    await_dead( $p7c, 12 );

    my $g = conn();
    Local::WebSocketProbe::ws_send_text( $g, $PARENT_ID );
    my ( $p6p, $p6c ) = await_tick( $g, 10 );
    close $g;    # the sole listener drops without a word
    Time::HiRes::sleep(0.8);
    ok( $p6p && pid_running($p6p), 'P6: inside the window after the drop the command still lives' );
    ok( $p6c && pid_running($p6c), 'P6: inside the window after the drop the child still lives' );
    ok( await_dead( $p6p, 12 ), 'P6: after the window the command pid is dead' );
    ok( await_dead( $p6c, 12 ), 'P6: after the window the child pid is dead with it' );
    my $h = conn();
    Local::WebSocketProbe::ws_send_text( $h, $PARENT_ID );
    my ( $p6p2, $p6c2 ) = await_tick( $h, 10 );
    ok( $p6p2 && $p6p2 != $p6p, 'P6: a fresh subscribe starts a new producer with a new pid' );
    Local::WebSocketProbe::ws_send_text( $h, "unsubscribe $PARENT_ID" );
    close $h;
    await_dead( $p6p2, 12 );
    await_dead( $p6c2, 12 );
}

# P4: nothing the file started is still running, and nothing in
# the process table answers to the fixture's name.
{
    my @alive = grep { pid_running($_) } @known_pids;
    is( scalar @alive, 0, 'P4: every recorded family pid is dead at the end' );
    my $strays = 0;
    for my $cmdline ( glob('/proc/[0-9]*/cmdline') ) {
        next if $cmdline eq "/proc/$$/cmdline";
        open my $fh, '<', $cmdline or next;
        my $raw = do { local $/; <$fh> };
        close $fh;
        $strays++ if $raw && $raw =~ /wstree/;
    }
    is( $strays, 0, 'P4: no wstree process is left anywhere in the table' );
}

done_testing();

__END__

=head1 NAME

t/1064-websocket-command-process-tree.t - idle termination takes the whole command family

=head1 PURPOSE

Pins Michael's pre-merge ruling for item 84: when the last
listener leaves a command subscription and the idle window
closes, termination takes the command's whole process family,
children included; while any listener remains, an unsubscribe
kills nothing.

=head1 WHY IT EXISTS

The shipped termination signals the command's pid only, so a
command that spawned children leaves them running forever after
its stream ends - orphaned processes holding whatever the child
holds. The family is the unit the operator started; the family
is the unit that must end.

=head1 WHEN TO USE

Run when changing producer termination, the idle machinery, or
the unsubscribe verb in the WebSocket server.

=head1 HOW TO USE

Run with prove from the repository root. The file stages a
wstree fixture skill whose commands fork a sleeping child and
tick both pids, and drives the real server through the probe
harness with a 2 second idle window.

=head1 WHAT USES IT

The item 84 branch; Robin's process-tree termination fix is
verified against it.

=head1 EXAMPLES

At c8133de6 the last listener's unsubscribe never terminates
the command producer while its connections stay open (polled to
75 seconds against the 2 second window), so the P3 after-window
assertions and the P5 family assertions fail on both pids; on
the socket-close path the parent dies and the child answers on,
which is the surviving-child gap in its other shape - the P6
abandonment assertions fail on the child alone. The alive while
subscribed, two-listener safety (by verb and by drop), and
inside-window assertions pass.

=head1 EXPECTED STATE

Red at c8133de6 as described above; green once the last
listener's leaving hands the producer to the idle machinery and
termination signals the whole family, with the KILL escalation
taking a TERM-deaf family whole.

=cut
