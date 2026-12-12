use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use IO::Select;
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

# Item 80, Hugo scan loop F2: the listener's pre-subscription resource
# bounds. The handshake head is capped, a fragmented message is
# capped in total at the single-frame payload cap, and concurrent
# clients are bounded - in each case the excess connection is dropped
# on the existing drop path, and a client inside every bound is
# unaffected.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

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

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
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
ok( $loop_pid, 'the fixture collector loop starts' );
Time::HiRes::sleep(2.4);

my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts' );
}

SKIP: {
    skip 'server did not start', 5 if !$started;

    # The handshake head cap: a request head padded past any sane cap
    # and never terminated is dropped, not buffered forever.
    {
        my $raw = IO::Socket::INET->new(
            PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 5,
        );
        ok( $raw, 'raw socket for the oversized handshake head' );
        my $head =
            "GET / HTTP/1.1\r\n"
          . "Host: 127.0.0.1:$port\r\n"
          . "Upgrade: websocket\r\n"
          . "Connection: Upgrade\r\n"
          . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
          . 'X-Pad: ' . ( 'a' x 524_288 ) . "\r\n";
        Local::WebSocketProbe::ws_write_all( $raw, $head, 30 ) if $raw;
        ok( $raw && Local::WebSocketProbe::ws_socket_closed( $raw, 8 ),
            'an unterminated handshake head past the cap is dropped' );
        close $raw if $raw;
    }

    # The fragmented-message total cap: three fragments of 1.5 MB
    # reassemble past the 4 MB single-frame cap, so the connection is
    # dropped on the same path as an over-cap single frame.
    {
        my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
        ok( $sock && $status && $status =~ /101/, 'handshake for the fragmented cap case' );
        my $chunk = 'a' x 1_572_864;
        Local::WebSocketProbe::ws_send_frame( $sock, fin => 0, opcode => 1, payload => $chunk );
        Local::WebSocketProbe::ws_send_frame( $sock, fin => 0, opcode => 0, payload => $chunk );
        Local::WebSocketProbe::ws_send_frame( $sock, fin => 1, opcode => 0, payload => $chunk );
        ok( Local::WebSocketProbe::ws_socket_closed( $sock, 10 ),
            'a fragmented message past the total cap is dropped' );
        close $sock;
    }

    # Control: a fragmented message inside the cap is reassembled
    # whole and routed as one subscription.
    {
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake($port);
        Local::WebSocketProbe::ws_send_frame( $sock, fin => 0, opcode => 1, payload => 'ws:collector:ws' );
        Local::WebSocketProbe::ws_send_frame( $sock, fin => 1, opcode => 0, payload => '.demo' );
        my @lines = payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $sock, 3 ) );
        ok( ( grep { /^tick \d+$/ } @lines ),
            'control: a fragmented subscription inside the cap is delivered whole' );
        close $sock;
    }

    # The concurrent-client bound: with 128 handshaked connections
    # held open, at least the excess over the bound is dropped, while
    # an early connection still answers.
    {
        my @held;
        for ( 1 .. 128 ) {
            my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
            last if !$sock || !$status || $status !~ /101/;
            push @held, $sock;
        }
        Time::HiRes::sleep(1);
        my $dropped = 0;
        for my $sock (@held) {
            my $sel = IO::Select->new($sock);
            next if !$sel->can_read(0);
            my $byte = '';
            my $n    = sysread( $sock, $byte, 1 );
            $dropped++ if !defined $n || $n == 0;
        }
        ok( $dropped >= 1,
            "concurrent clients are bounded (held 128, $dropped dropped by the server)" );
        Local::WebSocketProbe::ws_send_frame( $held[0], opcode => 9, payload => 'bound-check' )
          if $held[0];
        my ( $op, $payload ) =
          $held[0] ? Local::WebSocketProbe::ws_recv_frame( $held[0], 3 ) : ( undef, undef );
        ok( $op && $op == 10 && $payload eq 'bound-check',
            'an early connection inside the bound still answers a ping' );
        close $_ for @held;
    }
}
eval { $server->stop } if $server;
eval { $runner->stop_loop('ws.demo') } if $loop_pid;

done_testing();

__END__

=head1 NAME

t/1049-websocket-resource-bounds.t - pins for the WebSocket listener's resource bounds (Hugo scan loop F2)

=head1 PURPOSE

Prove that the listener bounds what an unauthenticated caller can
make it hold: the handshake head is capped, a fragmented message is
capped in total at the single-frame payload cap, and concurrent
clients are bounded, with the excess dropped on the existing drop
path in each case.

=head1 WHY IT EXISTS

Hugo's last-minute scan of PR 200 found three unbounded growth paths,
all reachable before any subscription is checked: the handshake
buffer accumulated until the header terminator with no cap or
deadline, continuation fragments were reassembled with no total cap
(the 4 MB cap applied per frame only), and accepted connections had
no count limit. A single hostile or stuck client could therefore
grow the serving process's memory without limit. These pins hold the
three bounds and, just as important, hold that a client inside every
bound - including one speaking in fragments - is unaffected.

=head1 WHEN TO USE

Run with the item 80 pin set whenever WebSocket.pm's read, frame or
accept handling changes.

=head1 HOW TO USE

prove -Ilib t/1049-websocket-resource-bounds.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home, the raw frame shapes and
the close watch, and the product's own Collector and CollectorRunner
for the control subscription's collector.

=head1 EXAMPLES

The head case sends a 512 KB header line with no terminator and
expects the drop; the fragment case sends three 1.5 MB fragments and
expects the drop past 4 MB in total; the bound case holds 128
handshaked connections and expects at least the excess dropped while
the first still answers a ping.

=head1 EXPECTED STATE

Against code without the bounds, the head, fragment and bound cases
fail (nothing is ever dropped); with them, every assertion passes,
including the in-cap fragment control.

=cut
