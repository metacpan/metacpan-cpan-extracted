use strict;
use warnings;

use Config ();
use Digest::SHA qw(sha1);
use File::Spec;
use FindBin qw($Bin);
use MIME::Base64 qw(encode_base64);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

# Item 80, AC1: the RFC 6455 handshake and frame layer, and the source pin
# over the module's construction rules. The module does not exist yet, so
# every assertion in this file fails for that reason until it is built.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
my $LOAD_ERROR = $@ || '';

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

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
diag "server start failed: $@" if $server && !$started;

ok( $LOADED, 'Developer::Dashboard::WebSocket loads' ) or diag $LOAD_ERROR;

# The source pin: the module's own text must show core-only transport,
# GoRoutine concurrency, and none of the forbidden machinery.
{
    my $root   = Local::WebSocketProbe::repo_root();
    my $source = '';
    my $file   = File::Spec->catfile( $root, 'lib', 'Developer', 'Dashboard', 'WebSocket.pm' );
    if ( open my $fh, '<', $file ) {
        $source = do { local $/; <$fh> };
        close $fh;
    }
    ok( length $source, 'the WebSocket module source exists' );
    unlike( $source, qr/use\s+(?:Protocol::WebSocket|Net::WebSocket|AnyEvent::WebSocket|WebSocket::|Mojo::|Twiggy|Starman|Plack)/,
        'source pin: no CPAN WebSocket module and no Starman or Plack is loaded' );
    unlike( $source, qr/^\s*use\s+threads/m, 'source pin: no threads module is loaded' );
    unlike( $source, qr/(?<!\w)fork\s*\(/, 'source pin: no direct fork call' );
    like( $source, qr/Developer::Dashboard::GoRoutine/, 'source pin: concurrency is built on the GoRoutine family' );
    like( $source, qr/^\s*go\s+sub/m, 'source pin: the serving loop is launched with go' );
    like( $source, qr/\bchannel\(\s*slot/, 'source pin: channel slots carry the registry traffic' );
    like( $source, qr/\bcontext\(\s*(?:background|with_cancel|cancel|err)/, 'source pin: context carries cancellation for the run' );
    like( $source, qr/\bwaitgroup\(\s*(?:add|wait|done)/, 'source pin: the waitgroup family tracks the serving loop' );
    like( $source, qr/^\s+spawn\(/m, 'source pin: producers are started with spawn' );
    like( $source, qr/IO::Socket::INET/, 'source pin: transport is core sockets' );
}

# The handshake: a real upgrade request gets a 101 with the RFC 6455
# accept value for the key the client sent.
my $key = encode_base64( '0123456789abcdef', '' );
my ( $sock, $status, $headers );
SKIP: {
    skip 'this perl is built without interpreter threads', 4
      if !$Config::Config{useithreads};
    ( $sock, $status, $headers, undef ) =
      Local::WebSocketProbe::ws_handshake( $port, key => $key );
    ok( $sock, 'the listener accepts a TCP connection' );
    like( $status // '', qr{^HTTP/1\.1 101}, 'the upgrade is answered 101 Switching Protocols' );
    my $expected_accept = encode_base64( sha1( $key . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11' ), '' );
    is( $headers->{'sec-websocket-accept'} // '', $expected_accept,
        'Sec-WebSocket-Accept is the RFC 6455 value for the sent key' );
    like( lc( $headers->{upgrade} // '' ), qr/websocket/, 'the response carries the websocket Upgrade header' );
}

# Frames round-trip: a text frame out (a subscription the server must
# refuse, for a collector that does not exist) is answered by a text
# frame in carrying the refusal envelope - proof the frame layer
# carries text in both directions with its boundaries intact. Item 87:
# a refusal travels in an envelope naming the identity it answers,
# its payload naming the cause.
SKIP: {
    skip 'no connection for the frame round-trip', 5 if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collector:no-such-collector' );
    my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
    is( $opcode // 0, 1, 'the answer arrives as a text frame' );
    my ( $identity, $cause ) = envelope_parts($payload);
    is( $identity // '', 'ws:collector:no-such-collector',
        'the refusal envelope names the identity it answers' );
    like( $cause, qr/no-such-collector/, 'the refusal names the unknown collector' );
    like( $cause, qr/refus|unknown|no such/i, 'the refusal says it is a refusal' );

    Local::WebSocketProbe::ws_send_close($sock);
    my ( $close_op, undef ) = Local::WebSocketProbe::ws_recv_frame( $sock, 5 );
    is( $close_op // 0, 8, 'a client close frame is answered with a close frame' );
    close $sock;
}

if ($server) { eval { $server->stop }; }
done_testing();

__END__

=head1 NAME

t/1043-websocket-handshake-frames.t - item 80 AC1 pins: RFC 6455 handshake, frames, and the module's construction rules

=head1 PURPOSE

These pins hold the WebSocket module's protocol surface: a client performing
the RFC 6455 upgrade receives a 101 response whose Sec-WebSocket-Accept is
the correct value for the key it sent, and text frames round-trip (a
subscription frame in, a named refusal frame out, a close answered with a
close). Beside the wire behaviour, a source pin holds the construction rules
from the item 80 specification: core sockets only, no CPAN WebSocket module,
no Starman or Plack, no direct fork or threads call, and concurrency built on
the GoRoutine family.

=head1 WHY IT EXISTS

The handshake and framing are implemented in the module itself, from the RFC,
so their correctness cannot be borrowed from a library's reputation: only a
real client speaking real frames proves the accept computation and the frame
boundaries. The source pin exists because the construction rules (core-only
transport, GoRoutine-only concurrency) are architectural promises a black-box
test cannot see.

=head1 WHEN TO USE

Run it when the module's handshake, framing or imports change. It is part of
the item 80 TDD branch: at the branch base the module does not exist and
every assertion fails for that reason.

=head1 HOW TO USE

  prove -lv t/1043-websocket-handshake-frames.t

The fixture home and the client come from Local::WebSocketProbe; the server
is started on a free port set through the web config, never the default port,
so the pin cannot collide with a live dashboard.

=head1 WHAT USES IT

The item 80 workflow: Ryan checks these pins, Robin implements
Developer::Dashboard::WebSocket against them, and the Jenkins proof runs
them on the Linux AMD64 leg.

=head1 EXAMPLES

The round-trip uses a subscription for a collector that does not exist
(ws:collector:no-such-collector) because a named refusal is the one response
every conforming server must produce at the frame layer, whatever streams it
later supports.

=head1 EXPECTED STATE

At the TDD branch base: all assertions fail (the module is absent). After
the implementation: all pass, and the fixture home and listener are cleaned
up by the file's own teardown.

=cut
