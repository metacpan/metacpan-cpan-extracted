use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET ();
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;

# Item 80, Hugo scan loop F1 part B (Michael's ruling, 8 Dec 2026): a
# command subscription requires the helper-login session on EVERY
# bind, including the default loopback bind - not only under
# 0.0.0.0. Collector subscriptions keep the shape they have: no
# session is required for them on the loopback bind.
#
# Item 92 amendment: a loopback peer is exempt from the command
# gate on either bind, so the sessionless refusal control is
# presented from a non-loopback peer (the dedicated block at
# the end, through the t/1077 presentation mechanism). The
# with-session and collector cases keep their loopback and
# wide-bind presentations exactly as part B drew them.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

# The two parts of a frame envelope, or the sentinel pair.
sub envelope_parts {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, '__NOT_AN_ENVELOPE__' )
      if !$env || ref $env ne 'HASH' || !exists $env->{identity};
    return ( $env->{identity},
        defined $env->{payload} && !ref $env->{payload} ? $env->{payload} : '__NOT_A_TEXT_PAYLOAD__' );
}

# Item 87 re-pin helper: the payloads of the envelopes for one
# identity, in arrival order. A frame that is not an envelope for
# that identity becomes the sentinel string, so shape assertions
# fail on it by name.
sub payloads_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out,
          ( $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity
              && defined $env->{payload} && !ref $env->{payload} )
          ? $env->{payload}
          : '__NOT_AN_ENVELOPE__';
    }
    return @out;
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

# The fixture skill command, in the t/1046 shape.
{
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'lines' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\n";
    print {$fh} "use strict; use warnings;\n";
    print {$fh} "print 'pid ', \$\$, \"\\n\";\n";
    print {$fh} "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n";
    print {$fh} "for my \$i ( 1 .. 30 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.2 ); }\n";
    close $fh;
    chmod 0755, $script;
}

# The fixture collector, in the t/1045 shape.
my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my @started_loops;
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
# The fixture loop is reaped at file end on every path, pass
# or fail - a cleanup written only for the success path left
# a parentless loop behind when a case changed shape.
END { for my $name (@started_loops) { eval { $runner->stop_loop($name) } } }
my $job = {
    name     => 'ws.demo',
    command  => q{perl -e "print qq(tick ), time(), qq(\n)"},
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
push @started_loops, 'ws.demo' if $loop_pid;
ok( $loop_pid, 'the fixture collector loop starts' );
Time::HiRes::sleep(2.4);

# The helper session, through the product's own Auth and SessionStore.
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

# Each case uses its own arguments, hence its own identity, so no
# case inherits another case's producer.
my $CMD = 'ws:cmd:demo:wsfixture.lines?alpha';

sub _subscribe_on {
    my ( $on_port, $subscription, $with_session ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake(
        $on_port,
        $with_session ? ( cookie => $COOKIE ) : (),
    );
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

# The loopback bind: with a session the gate passes here, and
# the collector shape is unchanged. The sessionless refusal
# control no longer lives in this block: item 92 exempts a
# loopback peer, so the refusal is pinned from a non-loopback
# peer in the dedicated block below.
{
    my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started = $server && eval { $server->start; 1 };
    SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        ok( $started, 'the loopback server starts for the part B gate checks' );
    }

    SKIP: {
        skip 'loopback server did not start', 2 if !$started;

        my $logged = _subscribe_on( $port, 'ws:cmd:demo:wsfixture.lines?beta', 1 );
        my @lines = payloads_of( 'ws:cmd:demo:wsfixture.lines?beta', Local::WebSocketProbe::ws_collect_text( $logged, 2 ) );
        ok( ( grep { $_ eq 'args: beta' } @lines ),
            'loopback: a command subscription with a valid session runs' );
        close $logged;

        my $coll = _subscribe_on( $port, 'ws:collector:ws.demo', 0 );
        my @ticks = payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $coll, 2 ) );
        ok( ( grep { /^tick \d+$/ } @ticks ),
            'loopback: a collector subscription without a session still streams (its shape is unchanged)' );
        close $coll;
    }
    eval { $server->stop } if $server;
}

# The wide bind: with a session the gate passes here too. Its
# sessionless refusal case moved to the same dedicated block
# below - presented from a loopback peer it is exempt now, on
# this bind as on the other.
{
    my $wide_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $wide_port } );
    my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started = $server && eval { $server->start; 1 };
    SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        ok( $started, 'the wide-bind server starts for the part B gate checks' );
    }

    SKIP: {
        skip 'wide server did not start', 1 if !$started;

        my $logged = _subscribe_on( $wide_port, 'ws:cmd:demo:wsfixture.lines?delta', 1 );
        my @lines = payloads_of( 'ws:cmd:demo:wsfixture.lines?delta', Local::WebSocketProbe::ws_collect_text( $logged, 2 ) );
        ok( ( grep { $_ eq 'args: delta' } @lines ),
            'wide bind: a command subscription with a valid session runs' );
        close $logged;
    }
    eval { $server->stop } if $server;
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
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

# Give a producer started by a wrongly-accepting gate its
# short idle window to die, so this file never leaves one
# behind on any path. Cleanup only, never an assertion.
sub drain_producer {
    my ( $server, $identity ) = @_;
    my $deadline = time() + 6;
    while ( time() < $deadline && $server->producer_count($identity) > 0 ) {
        Time::HiRes::sleep(0.2);
    }
}

# The refusal control, presented from a non-loopback peer
# (item 92 re-pin): the sessionless connection connects from
# the machine's own non-loopback address to a wide-bind server
# with a short idle window. The assertions are the part B
# control unchanged in substance - the refusal envelope names
# the identity it answers, the refusal names the helper login
# as the cause, and no producer starts. Where no non-loopback
# peer can be presented, the control skips by name.
SKIP: {
    my $lan = lan_ip();
    skip 'a non-loopback peer could not be presented in this environment', 4 if !$lan;

    my $gate_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $gate_port } );
    my $server = $LOADED
      ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 )
      : undef;
    my $started = $server && eval { $server->start; 1 };

    SKIP: {
        skip 'the gate server did not start', 4 if !$started;

        # Presentation probe: any frame at all proves the peer
        # can be presented; silence means the environment
        # cannot carry the exchange.
        my ( $probe_sock, undef ) = Local::WebSocketProbe::ws_handshake( $gate_port, host => $lan );
        my $presented = 0;
        if ($probe_sock) {
            Local::WebSocketProbe::ws_send_text( $probe_sock, $CMD );
            my ( $op, undef ) = eval { Local::WebSocketProbe::ws_recv_frame( $probe_sock, 5 ) };
            $presented = defined $op;
            close $probe_sock;
            drain_producer( $server, $CMD );
        }
        skip 'a non-loopback peer could not be presented in this environment', 4 if !$presented;

        local $SIG{PIPE} = 'IGNORE';
        my ( $anon, undef ) = Local::WebSocketProbe::ws_handshake( $gate_port, host => $lan );
        Local::WebSocketProbe::ws_send_text( $anon, $CMD );
        my ( undef, $refusal ) = Local::WebSocketProbe::ws_recv_frame( $anon, 5 );
        my ( $anon_identity, $anon_cause ) = envelope_parts($refusal);
        is( $anon_identity // '', $CMD,
            'non-loopback: the gate refusal envelope names the identity it answers' );
        like( $anon_cause, qr/refus/i,
            'non-loopback: a command subscription without a session is refused' );
        like( $anon_cause, qr/login|helper|session/i,
            'non-loopback: the refusal names the helper login as the cause' );
        is( $server->producer_count($CMD), 0,
            'non-loopback: no producer starts for the refused command subscription' );
        close $anon;
        drain_producer( $server, $CMD );
    }
    eval { $server->stop } if $server;
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
}
eval { $runner->stop_loop('ws.demo') } if $loop_pid;

done_testing();

__END__

=head1 NAME

t/1051-websocket-command-session-gate.t - pins for the command subscription session gate (Hugo scan loop F1 part B, as amended by item 92)

=head1 PURPOSE

Prove the session gate as it now stands: a command subscription
from a non-loopback peer requires the helper-login session on every
bind - without one it is refused with the login named as the cause
and no producer starts; with a valid session it runs, on loopback
and on a wide bind alike. A command subscription from a loopback
peer is exempt under item 92 and is pinned by t/1077. A collector
subscription on the loopback bind keeps the shape it has always had
and streams without a session.

=head1 WHY IT EXISTS

Hugo's last-minute scan of PR 200 found that the session gate only
ran under a 0.0.0.0 bind, so on the default loopback bind a command
subscription ran a catalogued dotted command with caller arguments
and no credential checked - and a WebSocket is not same-origin-bound,
so any page in the user's browser could reach it. Michael ruled the
full fix: part A closed the handshake (t/1048), and part B, ruled in
on 8 Dec 2026, extends the helper-login requirement for command
subscriptions to every bind, beyond the security model originally
specified for item 80. Collector subscriptions were deliberately
left as they are. Item 92 later amended the line for loopback
peers only: a command subscription arriving from the machine
itself needs no session, on either bind, while every other gated
case stands exactly as part B drew it. These pins hold the
amended line: the refusal control is presented from a
non-loopback peer, and the collectors are unchanged.

=head1 WHEN TO USE

Run with the item 80 pin set whenever WebSocket.pm's subscription
routing or the session gate changes.

=head1 HOW TO USE

prove -Ilib t/1051-websocket-command-session-gate.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home and the wire shapes, the
product's own Auth and SessionStore for the helper session, and the
product's own Collector and CollectorRunner for the control
collector.

=head1 EXAMPLES

The refusal control subscribes to a wsfixture.lines command with
no cookie from a non-loopback peer (refused, login named, producer
count stays zero); the with-session cases subscribe with the
dashboard_session cookie on the loopback and wide binds (the
command runs and its args line streams); the control subscribes
to ws:collector:ws.demo with no cookie and receives tick lines.
Each case uses its own command arguments, hence its own identity,
so no case inherits another case's producer.

=head1 EXPECTED STATE

Against code with the wide-only gate, the refusal control fails
(the command runs with no session); with the gate as amended by
item 92 implemented, every assertion passes. The refusal control
skips by name on a machine where no non-loopback peer can be
presented.

=cut
