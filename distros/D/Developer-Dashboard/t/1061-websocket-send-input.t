use strict;
use warnings;

# NAME: websocket-send-input - item 85 acceptance pins I1 to I4,
# I6 and I7, the wire resolution and the platform gate.
#
# PURPOSE: Pin the send contract from the item 85 plan of record
# (Ryan, confirmed 9 Dec 2026): a client frame "send " plus the
# identity, a space and the payload delivers the payload to that
# subscription's producer input; only cmd subscriptions take
# input, as bytes on the running command's own stdin; a
# connection may send only to an identity it itself holds, which
# inherits the item 80 session gate by construction; every
# failure is a named refusal frame with the connection left open.
#
# WHY IT EXISTS: The shipped protocol routes every client frame
# to the subscription parser and spawns command producers with
# stdin on devnull (WebSocket.pm line 1089 at the base), so no
# input channel exists at all. These pins hold the channel's
# whole shape before the implementation lands: the echo
# round-trip, the four named refusals, the bounded queue, the
# wire resolution, and the platform gate.
#
# WHEN TO USE: Run when the send path, the producer spawn, the
# input queue or the refusal shapes change.
#
# HOW TO USE: prove -Ilib t/1061-websocket-send-input.t
#
# WHAT USES IT: The item 85 TDD branch
# (test/item85-ws-send-input) and the AMD64 proof over it.
#
# EXAMPLES: The I1 flow subscribes an echo command through the
# session gate, sends "hello A", and reads its own payload back
# on the stream.
#
# EXPECTED STATE: At the TDD base every send assertion fails -
# a send frame is parsed as a subscription string and draws the
# generic refusal, no payload is ever delivered, and no FIFO or
# queue exists. The shipped controls (the session gate refusing
# a cmd subscription, a held collector streaming) pass.
#
# Pinned contract points, from the plan and Ryan's rulings:
# - Wire resolution: identity strings can contain spaces (cmd
#   args), so a send frame is resolved against the identities
#   the sending connection holds, longest match wins; the
#   remainder after the identity and one space is the payload.
# - The queue bound is 64 KiB of buffered payload bytes per
#   producer, settled in these pins on Robin's preparation
#   figure. A single payload larger than the bound is refused
#   whole, whatever the queue holds - accepting part of it
#   would silently lose bytes - and the drain never splits a
#   payload across the bound.
# - I6's tombstone: a per-connection record of ended identities
#   keeps the ended refusal distinct from not-held; it clears
#   at connection close, so after a reconnect the two collapse
#   (documented, deliberately unpinned).
# - The platform gate (re-shaped for issue 272 part 1): the
#   flag once meant no input on Windows - stdin on the null
#   device and a named platform no-input refusal. It now
#   selects the native pipe path instead, so this cell pins
#   delivery under the flag: the send reaches the command and
#   echoes, and no platform refusal is drawn. The AMD64
#   harness cannot run Windows, so the gate is pinned through
#   the product's platform seams - Platform::is_windows and
#   the WebSocket module's own is_windows glob if it imports
#   one, localised for the life of a dedicated server, the
#   serving clone taking the values in force at start - and
#   the Windows native behaviour itself is named as unproven
#   here rather than a Windows run being faked.
# - I4's presentation (item 92 re-pin): the session gate now
#   exempts a loopback peer, so the I4 control's sessionless
#   connection is presented from a non-loopback peer, through
#   the t/1077 presentation mechanism, against a wide-bind
#   server. The control's substance is unchanged.

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET ();
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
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

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

# --- Fixtures: an echo command, a non-reading command, a
# --- short-lived command, and a ticking collector.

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

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
my $started = eval { $server->start; 1 };
ok( $started, 'the WebSocket server starts' );

my $ECHO_A = 'ws:cmd@wsfixture.echo';
my $ECHO_B = 'ws:cmd@wsfixture.echo?x=1';
my $ECHO_C = 'ws:cmd@wsfixture.echo?big=1';
my $NOREAD = 'ws:cmd@wsfixture.noread';
my $SHORT  = 'ws:cmd@wsfixture.short';

sub conn {
    my (%opts) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, %opts );
    return $sock;
}

# Item 87 re-pin: producer frames travel inside the frame
# envelope, so matchers see the envelope's payload; a frame that
# is not an envelope (a refusal) is seen as itself.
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

# I1 and the wire resolution: one gated connection holds both
# echo identities; sends resolve longest-match.
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, $ECHO_A );
    Local::WebSocketProbe::ws_send_text( $c, $ECHO_B );
    my @args = map { unwrapped($_) } Local::WebSocketProbe::ws_collect_text( $c, 8 );
    ok( ( grep { /^args:\s*$/m } @args ), 'setup: the plain echo producer is streaming' );
    ok( ( grep { /^args: x=1$/m } @args ), 'setup: the args echo producer is streaming' );

    Local::WebSocketProbe::ws_send_text( $c, "send $ECHO_A hello A" );
    my $back_a = drain_matching( $c, 6, sub { $_[0] =~ /^echo: hello A$/m } );
    ok( @$back_a >= 1, 'I1: a sent payload returns on the stream of the command that received it' );

    Local::WebSocketProbe::ws_send_text( $c, "send $ECHO_B hello B" );
    my $back_b = drain_matching( $c, 6, sub { $_[0] =~ /^echo: hello B$/m } );
    ok( @$back_b >= 1, 'wire: the longest held identity wins, the payload reaching the args producer' );
    my $wrong = drain_matching( $c, 2, sub { $_[0] =~ /echo: \?x=1/ } );
    ok( @$wrong == 0, 'wire: the shorter prefix identity never sees the longer one payload' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# I2: a gated connection that holds nothing sends to an identity
# another connection holds.
{
    my $holder = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $holder, $ECHO_A );
    Local::WebSocketProbe::ws_collect_text( $holder, 8 );
    my $stranger = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $stranger, "send $ECHO_A not yours" );
    my $refusals = drain_matching( $stranger, 5,
        sub { refusal_with( $_[0], qr/not held|not subscribed|do not hold|does not hold/i ) } );
    ok( @$refusals >= 1, 'I2: send to an identity the connection does not hold draws the not-held refusal' );
    my $leaked = drain_matching( $holder, 2, sub { $_[0] =~ /not yours/ } );
    ok( @$leaked == 0, 'I2: nothing is delivered anywhere on a refused send' );
    ok( !Local::WebSocketProbe::ws_socket_closed( $stranger, 1 ),
        'I2: the refused connection stays open' );
    Local::WebSocketProbe::ws_send_close($holder); close $holder;
    Local::WebSocketProbe::ws_send_close($stranger); close $stranger;
}

# I3: kinds that take no input.
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:collector:indrun' );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:collectors' );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:cmd@d2.ws.status' );
    Local::WebSocketProbe::ws_collect_text( $c, 8 );
    my %seen;
    for my $id ( 'ws:collector:indrun', 'ws:collectors', 'ws:cmd@d2.ws.status' ) {
        Local::WebSocketProbe::ws_send_text( $c, "send $id hello" );
        my $r = drain_matching( $c, 5,
            sub { refusal_with( $_[0], qr/no input|takes no input|does not accept input|input is not accepted/i ) } );
        $seen{$id} = @$r >= 1 ? 1 : 0;
    }
    ok( $seen{'ws:collector:indrun'}, 'I3: send to a collector identity draws the no-input refusal' );
    ok( $seen{'ws:collectors'}, 'I3: send to ws:collectors draws the no-input refusal' );
    ok( $seen{'ws:cmd@d2.ws.status'}, 'I3: send to the status identity draws the no-input refusal' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# The machine's non-loopback interface address, or undef,
# through the t/1077 presentation mechanism: an address only
# counts when a listener on this machine can actually be
# reached at it within a few seconds, probed by a spawned
# helper so its timeout cannot hang this file.
sub lan_ip {
    my $s = IO::Socket::INET->new(
        PeerAddr => '192.0.2.1', PeerPort => 9, Proto => 'udp' );
    return undef if !$s;
    my $ip = $s->sockhost;
    return undef if !$ip || $ip eq '127.0.0.1' || $ip eq '0.0.0.0';
    my $listener = IO::Socket::INET->new(
        LocalAddr => '0.0.0.0', LocalPort => 0,
        Proto => 'tcp', Listen => 1, ReuseAddr => 1,
    );
    return undef if !$listener;
    my $port = $listener->sockport;
    require Developer::Dashboard::GoRoutine;
    my $probe = "use IO::Socket::INET (); my \$c = IO::Socket::INET->new( PeerAddr => '$ip', PeerPort => $port, Proto => 'tcp', Timeout => 3 ); exit( \$c ? 0 : 1 );";
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', $probe ], {} );
    my $deadline = time() + 8;
    my $exited;
    while ( time() < $deadline ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) { $exited = 1; last }
        Time::HiRes::sleep(0.1);
    }
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        close $listener;
        return undef;
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid);
    close $listener;
    return ( defined $status && $status == 0 ) ? $ip : undef;
}

# I4: the gate is inherited, demonstrated. Item 92 amended the
# gate: a loopback peer is exempt, so the refusal this control
# exists to prove now belongs to a non-loopback peer. The
# sessionless connection is therefore presented from the
# machine's own non-loopback address against a wide-bind
# server; where no such peer can be presented, the pair skips
# by name. The control's substance is unchanged: a sessionless
# connection that must be refused is refused, and its send
# inherits nothing. A send to a socket whose far end never
# really arrived must fail, never kill this file, so SIGPIPE
# is ignored for the block.
SKIP: {
    my $lan = lan_ip();
    skip 'a non-loopback peer could not be presented in this environment', 2 if !$lan;

    my $wide_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $wide_port } );
    my $wide = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
    my $wide_started = eval { $wide->start; 1 };

    SKIP: {
        skip 'the wide-bind server did not start', 2 if !$wide_started;

        # Presentation probe: any frame at all on a probe
        # connection proves the peer can be presented; silence
        # means the environment cannot carry the exchange, and
        # the pair skips rather than failing on the sandbox.
        my ( $probe_sock, undef ) = Local::WebSocketProbe::ws_handshake( $wide_port, host => $lan );
        my $presented = 0;
        if ($probe_sock) {
            Local::WebSocketProbe::ws_send_text( $probe_sock, $ECHO_A );
            my ( $op, undef ) = eval { Local::WebSocketProbe::ws_recv_frame( $probe_sock, 5 ) };
            $presented = defined $op;
            close $probe_sock;
        }
        skip 'a non-loopback peer could not be presented in this environment', 2 if !$presented;

        local $SIG{PIPE} = 'IGNORE';
        my ( $c, undef ) = Local::WebSocketProbe::ws_handshake( $wide_port, host => $lan );
        Local::WebSocketProbe::ws_send_text( $c, $ECHO_A );
        my $gate = drain_matching( $c, 5, sub { $_[0] =~ /refus/i } );
        ok( @$gate >= 1, 'I4 control: a sessionless connection is refused the cmd subscription itself' );
        Local::WebSocketProbe::ws_send_text( $c, "send $ECHO_A hello" );
        my $r = drain_matching( $c, 5,
            sub { refusal_with( $_[0], qr/not held|not subscribed|do not hold|does not hold/i ) } );
        ok( @$r >= 1, 'I4: the same connection send draws the not-held refusal - the gate is inherited' );
        Local::WebSocketProbe::ws_send_close($c);
        close $c;
    }
    $wide->stop if $wide_started;
}

# I6: send after the command has ended.
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:collector:indrun' );

    # The flow assertion below measures continuity, not
    # latency, and continuity can only be judged against the
    # cadence the fixture actually produces on the machine
    # running the cell. That cadence belongs to the fixture
    # and the platform, not the product: the same collector
    # ticks about once a second on the leg and only every
    # five to seven seconds on the Windows box, so an absolute
    # window shorter than the local period can hold no tick
    # even with delivery perfect, and the cell would be
    # measuring the fixture against the clock. The baseline is
    # therefore measured here, from the flow itself, before
    # anything ends - the spacing of the first ticks to
    # arrive - and the post-ending window is a multiple of
    # that observed period. The cell's resolution on the
    # platform it runs on is one production period: a stall
    # shorter than one period cannot be told apart from the
    # fixture's own cadence here, and this cell does not
    # claim to see it.
    my @tick_at;
    {
        my $cap = Time::HiRes::time() + 45;
        while ( @tick_at < 3 && Time::HiRes::time() < $cap ) {
            my ( $opcode, $payload ) =
              Local::WebSocketProbe::ws_recv_frame( $c, 2 );
            next if !defined $opcode || $opcode != 1;
            push @tick_at, Time::HiRes::time()
              if unwrapped($payload) =~ /indrun tick/;
        }
    }
    my $period;
    if ( @tick_at >= 3 ) {
        my $first  = $tick_at[1] - $tick_at[0];
        my $second = $tick_at[2] - $tick_at[1];
        $period = $first > $second ? $first : $second;
    }

    Local::WebSocketProbe::ws_send_text( $c, $SHORT );
    my @lived = map { unwrapped($_) } Local::WebSocketProbe::ws_collect_text( $c, 8 );
    ok( ( grep { /short lived/ } @lived ), 'I6 setup: the short command streamed its line' );
    my $ended = 0;
    for my $try ( 1 .. 10 ) {
        Local::WebSocketProbe::ws_send_text( $c, "send $SHORT late $try" );
        my $r = drain_matching( $c, 1,
            sub { refusal_with( $_[0], qr/ended|already (?:ended|finished|exited)|no longer running|has ended/i ) } );
        if (@$r) { $ended = 1; last; }
    }
    ok( $ended, 'I6: send after the command has ended draws the ended refusal, distinct from not-held' );
    my $window = 4;
    if ( defined $period && $period * 3 > 4 ) {
        $window = int( $period * 3 ) + 1;
    }
    note( 'I6: the fixture produced a tick every '
          . ( defined $period ? sprintf( '%.1f', $period ) : 'unmeasured' )
          . " seconds on this machine; the post-ending window is $window seconds" );
    diag 'I6: no baseline cadence could be measured in 45 seconds, so continuity cannot be judged on this machine'
      if !defined $period;
    my $ticks = drain_matching( $c, $window, sub { $_[0] =~ /indrun tick/ } );
    ok( @$ticks >= 1, 'I6: the other subscription on the connection keeps flowing after the ended refusal' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# I7: the bounded queue, and the oversize payload refused whole.
{
    my $c = conn( cookie => $COOKIE );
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
        'I7: flooding a non-reading command past 64 KiB draws the queue-full refusal' );
    ok( ( grep { /indrun tick/ } @all ) >= 1,
        'I7: a second subscription keeps streaming throughout the flood - the loop never stalls' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;

    my $big = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $big, $ECHO_C );
    Local::WebSocketProbe::ws_collect_text( $big, 8 );
    Local::WebSocketProbe::ws_send_text( $big, "send $ECHO_C " . ( 'y' x 71680 ) );
    my $r = drain_matching( $big, 6,
        sub { refusal_with( $_[0], qr/queue.*full|full.*queue/i ) } );
    ok( @$r >= 1, 'bound: a single payload over 64 KiB is refused whole, whatever the queue holds' );
    my $echoed = drain_matching( $big, 2, sub { length( $_[0] ) > 2000 } );
    ok( @$echoed == 0, 'bound: no part of the oversize payload is delivered' );
    Local::WebSocketProbe::ws_send_close($big);
    close $big;
}

# The platform gate: the is_windows seams localised for a
# dedicated server's whole life (see the header for why).
{
    no warnings qw(once redefine);
    local *Developer::Dashboard::Platform::is_windows = sub { 1 };
    local *Developer::Dashboard::WebSocket::is_windows = sub { 1 };

    my $phome = Local::WebSocketProbe::make_home();
    my ( $ppaths, $pconfig ) = Local::WebSocketProbe::paths_and_config($phome);
    my $pport = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $pconfig, { websocket_port => $pport } );
    my $pfiles = Developer::Dashboard::FileRegistry->new( paths => $ppaths );
    my $pskill = $ppaths->skill_root('wsfixture');
    make_path( File::Spec->catdir( $pskill, 'cli' ) );
    _write( File::Spec->catfile( $pskill, 'SKILL.md' ), "# wsf\n" );
    _write( File::Spec->catfile( $pskill, 'cli', 'echo' ),
            "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
          . "print 'args: ' . join(' ', \@ARGV) . \"\\n\";\n"
          . "while (my \$line = <STDIN>) { chomp \$line; print \"echo: \$line\\n\"; }\n" );
    chmod 0755, File::Spec->catfile( $pskill, 'cli', 'echo' );
    my $pauth = Developer::Dashboard::Auth->new( paths => $ppaths, files => $pfiles );
    $pauth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $psessions = Developer::Dashboard::SessionStore->new( paths => $ppaths );
    my $psession  = $psessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    my $pcookie   = 'dashboard_session=' . $psession->{session_id};

    my $pserver = Developer::Dashboard::WebSocket->new( paths => $ppaths, idle_seconds => 30 );
    my $pstarted = eval { $pserver->start; 1 };
    ok( $pstarted, 'platform gate: the dedicated server started' );
  SKIP: {
        skip 'platform server did not start', 2 if !$pstarted;
        my ( $c, undef ) = Local::WebSocketProbe::ws_handshake( $pport, cookie => $pcookie );
        Local::WebSocketProbe::ws_send_text( $c, $ECHO_A );
        Local::WebSocketProbe::ws_collect_text( $c, 8 );
        Local::WebSocketProbe::ws_send_text( $c, "send $ECHO_A hello platform" );
        my $all = drain_matching( $c, 6, sub { 1 } );
        ok( ( grep { /echo: hello platform/ } @$all ) >= 1,
            'platform gate: under is_windows the send is delivered through the pipe path and echoed' );
        ok( ( grep { refusal_with( $_, qr/platform|windows/i ) } @$all ) == 0,
            'platform gate: no platform no-input refusal under is_windows' );
        Local::WebSocketProbe::ws_send_close($c);
        close $c;
    }
    $pserver->stop if $pstarted;
}

$server->stop;
$runner->stop_loop('indrun');
done_testing();

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh;
}

__END__

=head1 NAME

websocket-send-input - item 85 acceptance pins I1 to I4, I6, I7

=head1 PURPOSE

Pin the send contract: browser input delivered to a live cmd
subscription's stdin, bounded, gated and refused by name.

=head1 WHY IT EXISTS

The shipped protocol has no input channel to a running command;
these pins hold the channel's shape ahead of the implementation.

=head1 WHEN TO USE

When the send path, producer spawn, input queue or refusals change.

=head1 HOW TO USE

prove -Ilib t/1061-websocket-send-input.t

=head1 WHAT USES IT

The item 85 TDD branch and the AMD64 proof over it.

=head1 EXAMPLES

The I1 flow subscribes an echo command and reads its own sent
payload back on the stream.

=head1 EXPECTED STATE

Red at the TDD base on every send assertion; the shipped controls
(the gate refusing a cmd subscription) pass.

=cut
