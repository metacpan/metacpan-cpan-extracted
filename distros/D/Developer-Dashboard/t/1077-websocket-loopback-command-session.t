# t/1077-websocket-loopback-command-session.t
#
# Item 92: the loopback exemption for command subscriptions.
# The settled rule: acceptance is decided from the connection's
# peer. A loopback peer's command subscriptions - the built-in
# status identity included - are accepted with no helper-login
# session, and send follows the accepted subscription's
# standing. A non-loopback peer without a session is refused
# with the same named refusal as today, and send from such a
# connection stays gated. Collector subscriptions were
# unchanged by item 92 - session-free on the loopback bind,
# gated on the wide bind for both peer kinds - until item 109
# completed the exemption: a loopback peer now needs no session
# for any subscription kind, the built-in streams included,
# while a non-loopback peer stays gated on the wide bind. The
# one wide-bind loopback collector cell below is re-pinned to
# that completion; t/1092 holds the stream cells in full. This
# amends the every-bind session rule for loopback peers only.
#
# The wide-bind cases present a non-loopback peer by connecting
# to the machine's own non-loopback interface address, so the
# socket's peer is that address; where a machine has no
# reachable non-loopback address the non-loopback blocks skip
# by name. The loopback peer on the wide bind is pinned
# deliberately: the exemption follows the peer, not the bind.
#
# HOW TO USE: prove -Ilib t/1077-websocket-loopback-command-session.t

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

# The machine's non-loopback interface address, or undef. An
# address only counts when a listener on this machine can
# actually be reached at it within a few seconds: some
# sandboxed networks hand out an address that cannot be
# connected to at all, and a peer that cannot connect cannot
# present itself. The reachability probe runs as a spawned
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

# A send to a socket whose far end never really arrived must
# fail, never kill this file before its cleanup runs.
$SIG{PIPE} = 'IGNORE';

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

# The fixture skill: lines (streams its arguments) and echo
# (answers its stdin), in the t/1051 and t/1061 shapes.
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
    my $echo = File::Spec->catfile( $cli_dir, 'echo' );
    open my $efh, '>', $echo or die "cannot write fixture command: $!";
    print {$efh} "#!$^X\n";
    print {$efh} "use strict; use warnings;\n";
    print {$efh} "\$| = 1;\n";
    print {$efh} "while (my \$line = <STDIN>) { chomp \$line; print \"echo: \$line\\n\"; }\n";
    close $efh;
    chmod 0755, $echo;
}

# The fixture collector, in the t/1051 shape, reaped at file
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

# A session bound to the non-loopback peer, for the control
# that the gated path still works with one.
my $LAN_COOKIE;
if ($LAN) {
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => $LAN );
    $LAN_COOKIE = 'dashboard_session=' . $session->{session_id};
}

sub subscribe_on {
    my ( $port, $host, $subscription, $cookie ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake(
        $port,
        host => $host,
        $cookie ? ( cookie => $cookie ) : (),
    );
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

# The loopback bind.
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
        skip 'loopback server did not start', 4 if !$started;

        my $cmd_id = 'ws:cmd:demo:wsfixture.lines?alpha';
        my $cmd = subscribe_on( $port, '127.0.0.1', $cmd_id, undef );
        my @lines = payloads_of( $cmd_id, Local::WebSocketProbe::ws_collect_text( $cmd, 2 ) );
        ok( ( grep { $_ eq 'args: alpha' } @lines ),
            '(1) loopback: a command subscription without a session is accepted and streams' );
        close $cmd;

        my $status = subscribe_on( $port, '127.0.0.1', 'ws:cmd@d2.ws.status', undef );
        my @snapshots = grep { ref $_->{payload} eq 'HASH' && exists $_->{payload}{server_uptime_seconds} }
          envelopes_of( 'ws:cmd@d2.ws.status', Local::WebSocketProbe::ws_collect_text( $status, 3 ) );
        ok( @snapshots >= 1,
            '(1) loopback: the status identity without a session answers with snapshots' );
        close $status;

        my $echo_id = 'ws:cmd:demo:wsfixture.echo';
        my $echo = subscribe_on( $port, '127.0.0.1', $echo_id, undef );
        Time::HiRes::sleep(0.6);
        Local::WebSocketProbe::ws_send_text( $echo, "send $echo_id hello-92" );
        my @echoed = payloads_of( $echo_id, Local::WebSocketProbe::ws_collect_text( $echo, 3 ) );
        ok( ( grep { $_ eq 'echo: hello-92' } @echoed ),
            '(3) loopback: send reaches the accepted command and its answer returns' );
        close $echo;

        my $coll = subscribe_on( $port, '127.0.0.1', 'ws:collector:ws.demo', undef );
        my @ticks = payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $coll, 2 ) );
        ok( ( grep { /^tick \d+$/ } @ticks ),
            '(5) loopback bind: a collector subscription without a session streams, as today' );
        close $coll;
    }
    eval { $server->stop } if $server;
}

# The wide bind: the peer decides.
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
        skip 'wide server did not start', 2 + ( $LAN ? 6 : 1 ) if !$started;

        my $cmd_id = 'ws:cmd:demo:wsfixture.lines?beta';
        my $cmd = subscribe_on( $port, '127.0.0.1', $cmd_id, undef );
        my @lines = payloads_of( $cmd_id, Local::WebSocketProbe::ws_collect_text( $cmd, 2 ) );
        ok( ( grep { $_ eq 'args: beta' } @lines ),
            '(1) wide bind: a loopback peer command subscription without a session is accepted - the peer decides, not the bind' );
        close $cmd;

        my $coll_local = subscribe_on( $port, '127.0.0.1', 'ws:collector:ws.demo', undef );
        my @coll_ticks = payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $coll_local, 2 ) );
        ok( ( grep { /^tick \d+$/ } @coll_ticks ),
            '(5) wide bind: a loopback peer collector subscription without a session is accepted and streams (item 109 re-pin: the exemption follows the peer for every kind)' );
        close $coll_local;

        SKIP: {
            skip 'no non-loopback interface address on this machine', 6 if !$LAN;

            # Presentation check: the first non-loopback
            # connection must complete a handshake and deliver
            # its refusal frame. Some sandboxed networks accept
            # the TCP connection but cannot carry the exchange;
            # where the peer cannot be presented at all, the
            # whole non-loopback set skips by name rather than
            # failing on the environment.
            my $lan_cmd_id = 'ws:cmd:demo:wsfixture.lines?gamma';
            my $lan_cmd = subscribe_on( $port, $LAN, $lan_cmd_id, undef );
            my ( undef, $refusal ) = $lan_cmd
              ? eval { Local::WebSocketProbe::ws_recv_frame( $lan_cmd, 5 ) }
              : ( undef, undef );

            SKIP: {
                skip 'a non-loopback peer could not be presented in this environment', 6
                  if !$lan_cmd || !defined $refusal;

                my ( $ref_id, $ref_cause ) = envelope_parts($refusal);
                ok( ( $ref_id // '' ) eq $lan_cmd_id && $ref_cause eq $GATE_REFUSAL,
                    '(2) non-loopback: a command subscription without a session is refused with the named refusal' );
                is( $server->producer_count($lan_cmd_id), 0,
                    '(2) non-loopback: no producer starts for the refused subscription' );

                eval { Local::WebSocketProbe::ws_send_text( $lan_cmd, "send $lan_cmd_id hello-92" ) };
                my ( undef, $send_refusal ) = eval { Local::WebSocketProbe::ws_recv_frame( $lan_cmd, 5 ) };
                my ( $send_id, $send_cause ) = envelope_parts($send_refusal);
                ok( ( $send_id // '' ) eq $lan_cmd_id
                      && $send_cause eq "Send refused: this connection does not hold a subscription to '$lan_cmd_id'",
                    '(4) non-loopback: send stays gated - the connection holds no subscription to send to' );
                close $lan_cmd;

                my $lan_status = subscribe_on( $port, $LAN, 'ws:cmd@d2.ws.status', undef );
                my ( undef, $status_refusal ) = $lan_status
                  ? eval { Local::WebSocketProbe::ws_recv_frame( $lan_status, 5 ) }
                  : ( undef, undef );
                my ( $status_id, $status_cause ) = envelope_parts($status_refusal);
                ok( ( $status_id // '' ) eq 'ws:cmd@d2.ws.status' && $status_cause eq $GATE_REFUSAL,
                    '(2) non-loopback: the status identity without a session is refused with the named refusal' );
                close $lan_status if $lan_status;

                my $lan_coll = subscribe_on( $port, $LAN, 'ws:collector:ws.demo', undef );
                my ( undef, $lan_coll_refusal ) = $lan_coll
                  ? eval { Local::WebSocketProbe::ws_recv_frame( $lan_coll, 5 ) }
                  : ( undef, undef );
                my ( $lan_coll_id, $lan_coll_cause ) = envelope_parts($lan_coll_refusal);
                ok( ( $lan_coll_id // '' ) eq 'ws:collector:ws.demo' && $lan_coll_cause eq $GATE_REFUSAL,
                    '(5) non-loopback: a collector subscription without a session is refused, as today' );
                close $lan_coll if $lan_coll;

                my $lan_ok_id = 'ws:cmd:demo:wsfixture.lines?delta';
                my $lan_ok = subscribe_on( $port, $LAN, $lan_ok_id, $LAN_COOKIE );
                my @ok_lines = $lan_ok
                  ? payloads_of( $lan_ok_id, Local::WebSocketProbe::ws_collect_text( $lan_ok, 2 ) )
                  : ();
                ok( ( grep { $_ eq 'args: delta' } @ok_lines ),
                    'guard: a non-loopback command subscription with a valid session for its peer still runs' );
                close $lan_ok if $lan_ok;
            }
        }
    }
    eval { $server->stop } if $server;
}

eval { $runner->stop_loop('ws.demo') };
@started_loops = ();

done_testing();

__END__

=head1 NAME

t/1077-websocket-loopback-command-session.t - pins for the loopback exemption on command subscriptions

=head1 PURPOSE

Pins the peer-decided session gate: a loopback peer's command subscriptions, the built-in status identity included, are accepted with no helper-login session on either bind, and send follows the accepted subscription; a non-loopback peer without a session is refused with the exact named refusal, no producer starts, and send stays gated; a non-loopback subscription carrying a valid session for its peer still runs. One collector cell is carried forward from item 92 and re-pinned under item 109, which completed the loopback exemption for every subscription kind: the wide-bind loopback collector subscription is accepted, while the non-loopback collector refusal below stands unchanged.

=head1 WHY IT EXISTS

The every-bind session rule made a single-user loopback install create a helper-login user before its own dashboard's command subscriptions would answer. The settled rule exempts the loopback peer, following the web port's own loopback standing, while keeping the gate whole everywhere else. These pins hold both halves: the exemption where it was granted, and the refusal, word for word, where it was not.

=head1 WHEN TO USE

Run it when changing the WebSocket subscription gate, the session check, or the send standing rules.

=head1 HOW TO USE

prove -Ilib t/1077-websocket-loopback-command-session.t - the non-loopback cases connect through the machine's own non-loopback interface address and skip by name where a machine has none.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. It uses Developer::Dashboard::WebSocket, Developer::Dashboard::CollectorRunner and the Local::WebSocketProbe fixture helpers.

=head1 EXAMPLES

prove -Ilib t/1077-websocket-loopback-command-session.t

=head1 EXPECTED STATE

On the shipped code the loopback acceptance assertions (1) and the loopback send assertion (3) fail with the gate refusal while every refusal and collector guard passes. Once the peer-decided exemption is in, all assertions pass.

=cut
