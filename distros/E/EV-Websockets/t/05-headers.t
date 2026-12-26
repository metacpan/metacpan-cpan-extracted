use strict;
use warnings;
use Test::More;
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)
use AnyEvent;
use AnyEvent::Socket;
use AnyEvent::Handle;
use MIME::Base64;
use Digest::SHA;

EV::Websockets::_set_debug(1) if $ENV{EV_WS_DEBUG};

my $headers_ok = 0;
my $raw_server_cv = AnyEvent->condvar;

my $raw_port;
my $server_handle;
my $raw_server = tcp_server undef, 0, sub {
    my ($fh) = @_;
    $server_handle = AnyEvent::Handle->new(fh => $fh, on_read => sub {
        my ($h) = @_;
        my $data = $h->{rbuf};
        if ($data =~ /X-Custom-Header: MyValue/ && $data =~ /Sec-WebSocket-Key: (\S+)/i) {
            my $key = $1;
            $headers_ok = 1;
            my $accept = MIME::Base64::encode_base64(Digest::SHA::sha1($key . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'), '');
            # Send minimal handshake response
            $h->push_write("HTTP/1.1 101 Switching Protocols\015\012" .
                           "Upgrade: websocket\015\012" .
                           "Connection: Upgrade\015\012" .
                           "Sec-WebSocket-Accept: $accept\015\012\015\012");
            $raw_server_cv->send;
        }
    }, on_error => sub { warn "Server error: $_[1]" });
}, sub { $raw_port = $_[2]; 0 };

my $ctx = EV::Websockets::Context->new();
my $conn = $ctx->connect(
    url => "ws://127.0.0.1:$raw_port",
    headers => { 'X-Custom-Header' => 'MyValue' },
    on_error => sub {
        my ($c, $err) = @_;
        diag "Client error: $err";
        $raw_server_cv->send;
    }
);

# Timeout
my $t = EV::timer(10, 0, sub { $raw_server_cv->send; });

$raw_server_cv->recv;

ok($headers_ok, 'Custom header was sent');

# Ref header values would ship as "ARRAY(0x..)"; the options croak instead.
{
    my $ctx = EV::Websockets::Context->new();
    my $e1 = do { local $@;
        eval { $ctx->connect(url => "ws://127.0.0.1:1/",
            headers => { 'X-Ref' => [] }, on_error => sub {}) }; $@ };
    like($e1, qr/not a reference/, 'connect(headers => ref value) croaks');
    my $e2 = do { local $@;
        eval { $ctx->listen(port => 0, headers => { 'X-Ref' => {} },
            on_message => sub {}) }; $@ };
    like($e2, qr/not a reference/, 'listen(headers => ref value) croaks');
}

done_testing;
