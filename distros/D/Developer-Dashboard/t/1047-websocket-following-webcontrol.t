use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET;
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;

# Item 80, AC8 and AC9. AC8: collector following - when the collector
# stops, its stream ends for its subscribers; when it starts again, a
# live subscription follows and delivery resumes on the same
# subscription. AC9: the server's lifecycle follows the web - stopping
# releases the websocket listener, starting brings it back, and the web
# control layer is wired to the module (a source pin over the two web
# control modules, since the wiring itself is what AC9 promises).
#
# Item 87 re-pin: producer frames travel inside the frame envelope, so
# the delivery assertions below read the payload of the envelope
# carrying this subscription's identity, and the stream-ended frame is
# the envelope whose payload names the end; a frame that is not such
# an envelope maps to a sentinel and fails by name.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

# The payloads of the envelopes for one identity, in arrival order.
# A frame that is not an envelope for that identity becomes the
# sentinel string, so shape assertions fail on it by name.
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

# The payload of a single frame's envelope, or the sentinel.
sub envelope_payload {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( $env && ref $env eq 'HASH' && defined $env->{payload} && !ref $env->{payload} )
      ? $env->{payload}
      : '__NOT_AN_ENVELOPE__';
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

my $job = {
    name     => 'ws.follow',
    command  => q{perl -e "print qq(tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);

sub _start_collector {
    my $pid;
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $pid = $runner->start_loop($job);
    return $pid;
}

my $loop_pid = _start_collector();
ok( $loop_pid, 'the fixture collector loop starts' );
Time::HiRes::sleep(2.4);

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts' );
}

SKIP: {
    skip 'server did not start', 6 if !$started;

    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:ws.follow' );
    my @before = payloads_of( 'ws:collector:ws.follow', Local::WebSocketProbe::ws_collect_text( $sock, 2 ) );
    ok( ( grep { /^tick \d+$/ } @before ), 'the subscription delivers before the stop' );

    # Stopping the collector ends the stream: an end arrives as a close
    # frame or a text frame naming the end, within the window.
    $runner->stop_loop('ws.follow');
    my $ended = 0;
    my $deadline = time() + 6;
    while ( time() < $deadline && !$ended ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, $deadline - time() );
        last if !defined $opcode;
        $ended = 1 if $opcode == 8;
        $ended = 1 if $opcode == 1 && envelope_payload($payload) =~ /end|stopped|closed|stop/i;
    }
    ok( $ended, 'stopping the collector ends the stream for its subscribers' );

    # Restarting the collector resumes delivery to the still-subscribed
    # listener, on the same subscription.
    _start_collector();
    my @after = payloads_of( 'ws:collector:ws.follow', Local::WebSocketProbe::ws_collect_text( $sock, 5 ) );
    ok( ( grep { /^tick \d+$/ } @after ),
        'restarting the collector resumes delivery to the live subscription' );
    close $sock;

    # AC9, behaviour: stop releases the listener, start restores it.
    eval { $server->stop };
    my $refused = !IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 2,
    );
    ok( $refused, 'web stop releases the websocket listener (the port refuses connections)' );
    my $restarted = eval { $server->start; 1 };
    ok( $restarted, 'web start brings the websocket server back' );
    my ( $again, $again_status ) = Local::WebSocketProbe::ws_handshake($port);
    ok( $again && $again_status && $again_status =~ /101/,
        'the listener answers handshakes again after the restart' );
    close $again if $again;
}

# AC9, wiring: the web control layer references the WebSocket module,
# which is what "lifecycle follows the web" means in the tree.
{
    my $root = Local::WebSocketProbe::repo_root();
    my $wired = 0;
    for my $rel (
        [ 'lib', 'Developer', 'Dashboard', 'RuntimeManager.pm' ],
        [ 'lib', 'Developer', 'Dashboard', 'CLI', 'RuntimeControl.pm' ],
        [ 'lib', 'Developer', 'Dashboard', 'PageRuntime.pm' ],
      )
    {
        my $file = File::Spec->catfile( $root, @{$rel} );
        next if !open my $fh, '<', $file;
        my $text = do { local $/; <$fh> };
        close $fh;
        $wired = 1 if ( $text // '' ) =~ /Developer::Dashboard::WebSocket/;
    }
    ok( $wired, 'the web control layer is wired to Developer::Dashboard::WebSocket' );
}

eval { $server->stop } if $server;
$runner->stop_loop('ws.follow');
done_testing();

__END__

=head1 NAME

t/1047-websocket-following-webcontrol.t - item 80 AC8 and AC9 pins: collector following and the web-follows lifecycle

=head1 PURPOSE

AC8 pins collector following: a live subscription's stream ends when its
collector stops, and delivery resumes on the same subscription when the
collector starts again - the tail reattaches rather than the subscriber
reconnecting. AC9 pins the lifecycle promise in its two halves: behaviour
(stopping the server releases the websocket listener so the port refuses
connections, and starting it restores handshakes) and wiring (the web
control layer - RuntimeManager, CLI::RuntimeControl or PageRuntime -
references Developer::Dashboard::WebSocket, which is what "the lifecycle
follows the web" means in the tree).

=head1 WHY IT EXISTS

Following is the difference between a log view that survives a collector
restart and one that silently freezes on the last line before it - the
worst failure shape for a monitoring page, because it looks like a quiet
collector. The lifecycle pin exists because a WebSocket listener that
outlives web stop holds its port against the next start and leaks a server
the operator believes is down.

=head1 WHEN TO USE

Run it when the collector tail's follow logic, the server's start and stop
paths, or the web control wiring change. It is part of the item 80 TDD
branch: at the branch base the module does not exist and the server
assertions fail for that reason.

=head1 HOW TO USE

  prove -lv t/1047-websocket-following-webcontrol.t

The fixture collector and its sleep guard follow the t/1026 and t/1045
pattern; the collector is stopped and started through CollectorRunner, the
product's own control, never by hand.

=head1 WHAT USES IT

The item 80 workflow: Ryan checks these pins, Robin implements against
them, and the Jenkins proof runs them on the Linux AMD64 leg.

=head1 EXAMPLES

The stream-end assertion accepts either a close frame or a text frame
naming the end (end, stopped, closed): the specification promises the
stream ends, and both are honest shapes for ending it; what is pinned is
that the subscriber is told, never left reading a dead stream.

=head1 EXPECTED STATE

At the TDD branch base: the server and wiring assertions fail (the module
is absent and nothing references it). After the implementation: all pass.

=cut
