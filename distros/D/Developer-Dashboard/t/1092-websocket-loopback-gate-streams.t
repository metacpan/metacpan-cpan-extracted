# t/1092-websocket-loopback-gate-streams.t
#
# Item 109: the loopback exemption reaches the built-in streams.
# The settled rule (Michael's ruling, completing item 92): a
# loopback peer needs no helper login, for any subscription
# kind. Item 92 implemented the exemption for command
# subscriptions only: the gate in the subscription handler is
# entered when the bind is wide or the kind is a command, and
# inside it the exemption is computed as kind cmd AND peer
# loopback - so under a wide bind the built-in streams (the
# all-collectors stream and the single-collector stream) fall
# into the session check even for a loopback peer, and a
# sessionless loopback peer is refused for them with the
# helper-login frame. A user-reported refusal at master
# ba8b96b0, replicated with the wide bind as its condition: on
# a loopback bind the same peer is accepted for every identity;
# on the wide bind it is refused for ws:collectors while the
# status stream and a command identity pass the gate.
#
# The acceptances these pins hold:
# (A1) Wide bind, loopback peer, no session: ws:collectors is
#      accepted and its snapshot flows; the single-collector
#      stream is accepted the same way; the status stream and
#      command subscriptions are unchanged.
# (A2) The boundary does not widen: a non-loopback peer with
#      no session is refused for every kind with the same named
#      refusal; with a session, everything is accepted as
#      today.
# (A3) Loopback bind behaviour is unchanged in every cell.
#
# The pins extend the t/1077 family shape: the same probe
# fixtures, the same two binds, the non-loopback peer presented
# by connecting to the machine's own non-loopback interface
# address. One presentation difference from t/1077, on the
# item 96 refinement Ryan accepted: the non-loopback
# connections present a loopback-alias Host header, so the
# handshake completes and the gate - which decides on the
# kernel-presented peer, never a header - is what the cells
# exercise; where the peer cannot be presented at all, the
# non-loopback set skips by name. On a loopback bind a
# non-loopback peer cannot be presented at all (the listener
# never sees one), so acceptance 2 is pinned where such a peer
# can exist: the wide bind.
#
# The refusal set runs against its own wide-bind server: an
# accepted collectors producer stands listener-less in its
# server's registry for the 30-second idle window after its
# client leaves, so the no-producer assertion must read a
# registry no accepted subscription has used, or it measures
# the idle window instead of the refusal (proof 552).
#
# HOW TO USE: prove -Ilib t/1092-websocket-loopback-gate-streams.t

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

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

my $GATE_REFUSAL = 'Subscription refused: the helper login is required before this subscription is accepted';

# The two parts of a frame envelope, or the sentinel pair.
sub envelope_parts {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( undef, '__NOT_AN_ENVELOPE__' )
      if !$env || ref $env ne 'HASH' || !exists $env->{identity};
    return ( $env->{identity},
        defined $env->{payload} && !ref $env->{payload} ? $env->{payload} : '__NOT_A_TEXT_PAYLOAD__' );
}

# The decoded envelopes for one identity, in arrival order.
sub envelopes_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out, $env
          if $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity;
    }
    return @out;
}

# The text payloads of the envelopes for one identity, in
# arrival order; any other frame maps to the sentinel.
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

# Subscribe and judge the all-collectors stream on one
# connection: a snapshot is an envelope under ws:collectors
# whose payload is the status hash (it carries the array of
# rows); a refusal is the gate's named frame under the same
# identity. Returns (snapshot_seen, refusal_seen).
sub collectors_exchange {
    my ( $port, $host, $cookie, $host_header ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake(
        $port,
        host => $host,
        $cookie     ? ( cookie     => $cookie )     : (),
        $host_header ? ( host_header => $host_header ) : (),
    );
    return ( 0, 0 ) if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collectors' );
    my @frames = Local::WebSocketProbe::ws_collect_text( $sock, 3 );
    close $sock;
    my @envs = envelopes_of( 'ws:collectors', @frames );
    my $snapshot = grep { ref $_->{payload} eq 'HASH' && exists $_->{payload}{array} } @envs;
    my $refusal  = grep { defined $_->{payload} && !ref $_->{payload} && $_->{payload} eq $GATE_REFUSAL } @envs;
    return ( $snapshot ? 1 : 0, $refusal ? 1 : 0 );
}

# The machine's non-loopback interface address, or undef, in
# the t/1077 shape: the address counts only when a listener on
# this machine can actually be reached at it.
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

# A send to a socket whose far end never really arrived must
# fail, never kill this file before its cleanup runs.
$SIG{PIPE} = 'IGNORE';

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

# The fixture skill, in the t/1077 shape: lines streams its
# arguments.
{
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $lines = File::Spec->catfile( $cli_dir, 'lines' );
    open my $lfh, '>', $lines or die "cannot write fixture command: $!";
    print {$lfh} "#!$^X\n";
    print {$lfh} "use strict; use warnings;\n";
    print {$lfh} "print 'pid ', \$\$, \"\\n\";\n";
    print {$lfh} "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n";
    print {$lfh} "for my \$i ( 1 .. 30 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.2 ); }\n";
    close $lfh;
    chmod 0755, $lines;
}

# The fixture collector, in the t/1077 shape, reaped at file
# end pass or fail.
my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my @started_loops;
END { for my $name (@started_loops) { eval { $runner->stop_loop($name) } } }
my $job = {
    name     => 'ws.demo',
    command  => q{perl -e "print qq(tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    my $loop_pid = $runner->start_loop($job);
    push @started_loops, 'ws.demo' if $loop_pid;
}
Time::HiRes::sleep(2.4);

my $LAN = lan_ip();

# Sessions bound to each peer kind, for the with-session cells:
# the session's stored address is the peer the server will see.
my ( $LAN_COOKIE, $LOOP_COOKIE );
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $loop_session = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $LOOP_COOKIE = 'dashboard_session=' . $loop_session->{session_id};
    if ($LAN) {
        my $lan_session = $sessions->create( username => 'ws-helper', remote_addr => $LAN );
        $LAN_COOKIE = 'dashboard_session=' . $lan_session->{session_id};
    }
}

sub subscribe_on {
    my ( $port, $host, $subscription, $cookie, $host_header ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake(
        $port,
        host => $host,
        $cookie      ? ( cookie      => $cookie )      : (),
        $host_header ? ( host_header => $host_header ) : (),
    );
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

# Subscribe on a presented non-loopback connection and read
# one frame: the refusal envelope's parts, or the sentinels.
# The third return value keeps two outcomes apart that the
# parts alone cannot (Q, PR 259): it is 1 when a frame
# arrived, envelope or not, and 0 when nothing arrived at
# all - no socket, or no frame on it. Only the second is
# "the peer could not be presented"; the first is an answer,
# and a wrong one fails its caller's assertion.
sub refusal_on_lan {
    my ( $port, $subscription, $cookie ) = @_;
    my $sock = subscribe_on( $port, $LAN, $subscription, $cookie, "127.0.0.1:$port" );
    return ( undef, undef, 0 ) if !$sock;
    my ( undef, $frame ) = eval { Local::WebSocketProbe::ws_recv_frame( $sock, 5 ) };
    close $sock;
    return ( undef, undef, 0 ) if !defined $frame;
    my ( $identity, $cause ) = envelope_parts($frame);
    return ( $identity, $cause, 1 );
}

# The loopback bind: acceptance 3, unchanged in every cell.
{
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started = $server && eval { $server->start; 1 };
    SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        ok( $started, 'loopback bind: the server starts' );
    }

    SKIP: {
        skip 'loopback server did not start', 3 if !$started;

        my ( $snapshot, $refusal ) = collectors_exchange( $port, '127.0.0.1', undef );
        ok( $snapshot && !$refusal,
            '(A3) loopback bind: ws:collectors without a session is accepted and its snapshot flows, as today' );

        my $coll = subscribe_on( $port, '127.0.0.1', 'ws:collector:ws.demo', undef );
        my @ticks = payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $coll, 2 ) );
        ok( ( grep { /^tick \d+$/ } @ticks ),
            '(A3) loopback bind: the single-collector stream without a session streams, as today' );
        close $coll;

        my ( $snapshot_s, $refusal_s ) = collectors_exchange( $port, '127.0.0.1', $LOOP_COOKIE );
        ok( $snapshot_s && !$refusal_s,
            '(A3) loopback bind: ws:collectors with a session is accepted and its snapshot flows, as today' );
    }
    eval { $server->stop } if $server;
}

# The wide bind: the peer decides, for every kind.
{
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $port } );
    my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started = $server && eval { $server->start; 1 };
    SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        ok( $started, 'wide bind: the server starts' );
    }

    SKIP: {
        skip 'wide server did not start', 12 if !$started;

        my ( $snapshot, $refusal ) = collectors_exchange( $port, '127.0.0.1', undef );
        ok( $snapshot && !$refusal,
            '(A1) wide bind: a loopback peer ws:collectors subscription without a session is accepted and its snapshot flows' );

        my $coll = subscribe_on( $port, '127.0.0.1', 'ws:collector:ws.demo', undef );
        my @ticks = payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $coll, 2 ) );
        ok( ( grep { /^tick \d+$/ } @ticks ),
            '(A1) wide bind: a loopback peer single-collector subscription without a session is accepted and streams' );
        close $coll;

        my $status = subscribe_on( $port, '127.0.0.1', 'ws:cmd@d2.ws.status', undef );
        my @snapshots = grep { ref $_->{payload} eq 'HASH' && exists $_->{payload}{server_uptime_seconds} }
          envelopes_of( 'ws:cmd@d2.ws.status', Local::WebSocketProbe::ws_collect_text( $status, 3 ) );
        ok( @snapshots >= 1,
            '(A1) wide bind: the status identity without a session answers with snapshots, unchanged' );
        close $status;

        my $cmd_id = 'ws:cmd:demo:wsfixture.lines?beta';
        my $cmd = subscribe_on( $port, '127.0.0.1', $cmd_id, undef );
        my @lines = payloads_of( $cmd_id, Local::WebSocketProbe::ws_collect_text( $cmd, 2 ) );
        ok( ( grep { $_ eq 'args: beta' } @lines ),
            '(A1) wide bind: a loopback peer command subscription without a session is accepted, unchanged' );
        close $cmd;

        SKIP: {
            skip 'no non-loopback interface address on this machine', 8 if !$LAN;

            # The refusal set runs against its own wide-bind
            # server, whose registry has never held an accepted
            # collectors subscription. On the first server the
            # A1 cell's producer stands listener-less for the
            # 30-second idle window after its client leaves, so
            # a no-producer assertion there reads the idle
            # window, not the refusal - proof 552's test 11
            # failure, 7.5 seconds into that window.
            my $rport = Local::WebSocketProbe::free_port();
            Local::WebSocketProbe::set_web_config( $config,
                { host => '0.0.0.0', websocket_port => $rport } );
            my $rserver  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
            my $rstarted = $rserver && eval { $rserver->start; 1 };
            ok( $rstarted, 'wide bind (refusal set): the server starts' );

            SKIP: {
                skip 'refusal-set server did not start', 7 if !$rstarted;

                # Presentation check: the first non-loopback
                # connection must complete its handshake (on the
                # loopback-alias Host header) and deliver its
                # refusal frame. Where no frame arrives at all,
                # the peer could not be presented and the whole
                # non-loopback set skips by name rather than
                # failing on the environment; where a frame DID
                # arrive, it is an answer, and a non-envelope or
                # wrong answer fails the first assertion instead
                # of skipping (Q, PR 259).
                my ( $pres_id, $pres_cause, $pres_answered ) =
                  refusal_on_lan( $rport, 'ws:collectors', undef );

                SKIP: {
                    skip 'a non-loopback peer could not be presented in this environment', 7
                      if !$pres_answered;

                    ok( ( $pres_id // '' ) eq 'ws:collectors' && $pres_cause eq $GATE_REFUSAL,
                        '(A2) non-loopback: ws:collectors without a session is refused with the named refusal' );
                    is( $rserver->producer_count('ws:collectors'), 0,
                        '(A2) non-loopback: no collectors producer stands after the refused subscription' );

                    my ( $coll_id, $coll_cause ) = refusal_on_lan( $rport, 'ws:collector:ws.demo', undef );
                    ok( ( $coll_id // '' ) eq 'ws:collector:ws.demo' && $coll_cause eq $GATE_REFUSAL,
                        '(A2) non-loopback: the single-collector stream without a session is refused with the named refusal' );

                    my ( $status_id, $status_cause ) = refusal_on_lan( $rport, 'ws:cmd@d2.ws.status', undef );
                    ok( ( $status_id // '' ) eq 'ws:cmd@d2.ws.status' && $status_cause eq $GATE_REFUSAL,
                        '(A2) non-loopback: the status identity without a session is refused with the named refusal' );

                    my $lan_cmd_id = 'ws:cmd:demo:wsfixture.lines?gamma';
                    my ( $cmd_id_got, $cmd_cause ) = refusal_on_lan( $rport, $lan_cmd_id, undef );
                    ok( ( $cmd_id_got // '' ) eq $lan_cmd_id && $cmd_cause eq $GATE_REFUSAL,
                        '(A2) non-loopback: a command subscription without a session is refused with the named refusal' );

                    my ( $snapshot_s, $refusal_s ) =
                      collectors_exchange( $rport, $LAN, $LAN_COOKIE, "127.0.0.1:$rport" );
                    ok( $snapshot_s && !$refusal_s,
                        '(A2) non-loopback: ws:collectors with a session for its peer is accepted and its snapshot flows, as today' );

                    my $lan_coll = subscribe_on( $rport, $LAN, 'ws:collector:ws.demo', $LAN_COOKIE, "127.0.0.1:$rport" );
                    my @lan_ticks = $lan_coll
                      ? payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $lan_coll, 2 ) )
                      : ();
                    ok( ( grep { /^tick \d+$/ } @lan_ticks ),
                        '(A2) non-loopback: the single-collector stream with a session for its peer streams, as today' );
                    close $lan_coll if $lan_coll;
                }
            }
            eval { $rserver->stop } if $rserver;
        }
    }
    eval { $server->stop } if $server;
}

eval { $runner->stop_loop('ws.demo') };
@started_loops = ();

done_testing();

__END__

=head1 NAME

t/1092-websocket-loopback-gate-streams.t - pins for the loopback exemption on the built-in streams

=head1 PURPOSE

Pins the completed loopback exemption: on a wide bind, a loopback peer needs no helper-login session for the built-in streams (the all-collectors stream and the single-collector stream) any more than for commands, while a non-loopback peer without a session is refused for every subscription kind with the same named refusal, a session still admits every kind, and the loopback bind behaves exactly as before.

=head1 WHY IT EXISTS

Item 92 exempted the loopback peer for command subscriptions only, so on a wide bind a single-user install's own dashboard was refused the collectors streams its pages subscribe to, with the helper-login frame, while its commands passed. The ruling completes the exemption: it follows the peer, for every kind. These pins hold the two stream cells that stood refused, and every surrounding cell that must not move.

=head1 WHEN TO USE

Run it when changing the WebSocket subscription gate, the loopback exemption, or the session check.

=head1 HOW TO USE

prove -Ilib t/1092-websocket-loopback-gate-streams.t - the non-loopback cases connect through the machine's own non-loopback interface address, presenting a loopback-alias Host header so the handshake completes, and skip by name where no such peer can be presented.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. It uses Developer::Dashboard::WebSocket, Developer::Dashboard::CollectorRunner and the Local::WebSocketProbe fixture helpers.

=head1 EXAMPLES

prove -Ilib t/1092-websocket-loopback-gate-streams.t

=head1 EXPECTED STATE

At the master the item was raised against, the two wide-bind loopback stream cells fail with the gate refusal while every other cell passes. Once the exemption follows the peer for every kind, the whole file passes.

=cut
