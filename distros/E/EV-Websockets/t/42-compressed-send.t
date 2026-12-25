use strict;
use warnings;
use Test::More;
use IO::Socket::INET;
use Digest::SHA qw(sha1);
use MIME::Base64 qw(encode_base64);
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

EV::Websockets::_set_debug(1) if $ENV{EV_WS_DEBUG};

# lws before 5.1 goes on compressing a message from the caller's buffer after
# lws_write() has returned, so long messages arrived damaged, or it crashed.

eval { require Compress::Raw::Zlib; Compress::Raw::Zlib->import(qw(Z_OK)); 1 }
    or plan skip_all => "Compress::Raw::Zlib unavailable";

srand 42;
my $noise = join '', map { pack 'N', int rand 4294967296 } 1 .. 150_000;
my $prose = join '', map { sprintf 'item-%07d;', $_ * 7919 % 9999991 } 1 .. 50_000;
my @sent = ('first', substr($noise, 0, 100_000), $prose, $noise, $noise . $prose, 'last');

my $srv = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
) or plan skip_all => "listen: $!";

my ($peer, $io, $inflate, $in, $upgraded) = (undef, undef, undef, '', 0);
my ($message, $compressed, @got, @problems) = ('', 0);

sub take_frames {
    while (length $in >= 6) {
        my ($b0, $b1) = unpack 'CC', $in;
        my ($len, $at) = ($b1 & 0x7f, 2);
        if    ($len == 126) { return if length $in < 4;  $len = unpack 'x2 n', $in; $at = 4 }
        elsif ($len == 127) { return if length $in < 10; $len = unpack 'x6 N', $in; $at = 10 }
        return if length $in < $at + 4 + $len;
        my $mask = substr $in, $at, 4;
        my $data = substr($in, $at + 4, $len) ^ substr($mask x ($len / 4 + 1), 0, $len);
        substr $in, 0, $at + 4 + $len, '';
        my $opcode = $b0 & 0x0f;
        next if $opcode >= 8;
        $compressed = $b0 & 0x40 if $opcode;
        $message .= $data;
        next unless $b0 & 0x80;
        if ($compressed) {
            $message .= "\x00\x00\xff\xff";
            my $status = $inflate->inflate($message, my $plain);
            push @problems, "inflate: $status" if $status != Z_OK();
            $message = $plain;
        }
        push @got, $message;
        $message = '';
        EV::break if @got == @sent;
    }
}

my $accept = EV::io($srv, EV::READ, sub {
    $peer = $srv->accept or return;
    $peer->blocking(0);
    ($inflate) = Compress::Raw::Zlib::Inflate->new(WindowBits => -15);
    $io = EV::io($peer, EV::READ, sub {
        my $n = sysread $peer, $in, 1 << 20, length $in;
        if (defined $n && !$n) { $_[0]->stop; push @problems, 'peer hung up'; return EV::break }
        if (!$upgraded) {
            $in =~ s/\A(.*?\r\n\r\n)//s or return;
            my $request = $1;
            $upgraded = 1;
            my ($key) = $request =~ /Sec-WebSocket-Key:\s*(\S+)/i;
            syswrite $peer, join "\r\n",
                'HTTP/1.1 101 Switching Protocols',
                'Upgrade: websocket',
                'Connection: Upgrade',
                'Sec-WebSocket-Accept: ' . encode_base64(sha1($key . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'), ''),
                ($request =~ /permessage-deflate/ ? 'Sec-WebSocket-Extensions: permessage-deflate' : ()),
                '', '';
            $compressed = -1 unless $request =~ /permessage-deflate/;
        }
        take_frames();
    });
});

my $ctx = EV::Websockets::Context->new;
my $offered = 1;
my $conn = $ctx->connect(
    url        => 'ws://127.0.0.1:' . $srv->sockport . '/',
    on_connect => sub { $offered = 0 if $compressed == -1; $_[0]->send_binary($_) for @sent },
    on_error   => sub { push @problems, "error: $_[1]"; EV::break },
);
my $watchdog = EV::timer(30, 0, sub { push @problems, 'timeout'; EV::break });
EV::run;

plan skip_all => 'this libwebsockets has no permessage-deflate' unless $offered;

is_deeply(\@problems, [], 'no trouble on the way');
is_deeply([map length, @got], [map length, @sent], 'compressed messages arrive whole');
is(scalar(grep { ($got[$_] // '') eq $sent[$_] } 0 .. $#sent), scalar @sent, '... and unchanged');

done_testing;
