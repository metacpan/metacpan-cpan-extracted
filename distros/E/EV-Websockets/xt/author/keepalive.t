use strict;
use warnings;
use Test::More;
use if -d 'blib', lib => 'blib/lib', 'blib/arch';
use IO::Socket::INET;
use EV;
use EV::Websockets;

# Author test, 65 seconds: libwebsockets pings after 40 seconds and hangs up
# after 50 unless a PONG was read, which neither connection here can do.

my $len = 6_000_000;
my $ctx = EV::Websockets::Context->new;
my ($paused, $got, @closed) = (undef, 0);

my $quiet = $ctx->listen(port => 0, name => 'paused',
    on_connect => sub { $paused = $_[0]; $paused->pause_recv },
    on_close   => sub { push @closed, "paused: $_[1]" });
my $client = $ctx->connect(url => "ws://127.0.0.1:$quiet/");

my $upload = $ctx->listen(port => 0, name => 'upload',
    on_message => sub { $got = length $_[1] },
    on_close   => sub { push @closed, "upload: $_[1]" });
my $peer = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$upload") or die "connect: $@";
syswrite $peer, "GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\n"
    . "Connection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
    . "Sec-WebSocket-Version: 13\r\n\r\n";

my $sent = 0;
my $feed = EV::timer(0.5, 0.1, sub {
    syswrite $peer, pack('CCNNN', 0x82, 0xff, 0, $len, 0) unless $sent;
    $sent += syswrite($peer, "a" x 10_000) || 0 if $sent < $len;
});
local $SIG{PIPE} = 'IGNORE';
my $stop = EV::timer(65, 0, sub { EV::break });
EV::run;

is_deeply(\@closed, [], 'no connection was dropped');
is($paused->state, 'connected', 'a paused connection stays up');
is($got, $len, 'one frame that took a minute arrives');

done_testing;
