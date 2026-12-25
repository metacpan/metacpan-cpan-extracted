use strict;
use warnings;
use Test::More;
use Socket;
use IO::Handle;
use File::Temp ();
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};

# A write that fails must end like any other lost connection: one on_error, then one on_close.
$SIG{PIPE} = 'IGNORE';

my $upgrade = "GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
    . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n";

# The callbacks end it; the timer only keeps a failure from hanging.
sub run_loop {
    EV::now_update;
    my $t = EV::timer(10, 0, sub { EV::break });
    EV::run;
}

# Break only the sending half: the peer's end stays open, so nothing but the write can fail.
sub break_writes {
    my ($fd) = @_;
    open my $half, '+<&', $fd or die "dup: $!";
    shutdown $half, 1;
}

sub fd_connected_to {
    my ($port) = @_;
    for my $fd (3 .. 255) {
        open my $h, '+<&', $fd or next;
        my $peer = getpeername $h or next;
        next unless sockaddr_family($peer) == AF_INET;
        return $fd if (unpack_sockaddr_in $peer)[0] == $port;
    }
    die "no socket connected to port $port";
}

sub adopted_pair {
    socket(my $l, PF_INET, SOCK_STREAM, 0) or die "socket: $!";
    bind($l, sockaddr_in(0, INADDR_LOOPBACK)) && listen($l, 1) or die "listen: $!";
    socket(my $peer, PF_INET, SOCK_STREAM, 0) or die "socket: $!";
    connect($peer, getsockname $l) or die "connect: $!";
    accept(my $sock, $l) or die "accept: $!";
    $sock->blocking(0);
    return ($sock, $peer);
}

{
    my ($sock, $peer) = adopted_pair();
    my $fd = fileno $sock;
    my (@saw, %in_error, $conn);
    my $ctx = EV::Websockets::Context->new;
    $ctx->adopt(
        fh         => $sock,
        on_connect => sub { $conn = $_[0]; break_writes($fd); $conn->send('x') },
        on_error   => sub {
            my ($c, $err) = @_;
            push @saw, "error: $err";
            %in_error = (
                state      => $c->state,
                connected  => $c->is_connected,
                connecting => $c->is_connecting,
                sent       => eval { $c->send('more'); 1 } || 0,
            );
        },
        on_close => sub { push @saw, "close: $_[1]"; EV::break },
    );
    syswrite $peer, $upgrade;
    run_loop();

    is_deeply(\@saw, ['error: write failed', 'close: 1006'], 'server: on_error, then on_close');
    is_deeply(\%in_error, { state => 'closing', connected => 0, connecting => 0, sent => 0 },
        'server: on its way down in on_error');
    is($conn->state, 'closed', 'server: closed afterwards');
    is(scalar(() = $ctx->connections), 0, 'server: not among the connections');
}

{
    my ($sock, $peer) = adopted_pair();
    my $fd = fileno $sock;
    my (@saw, $settle);
    my $ctx = EV::Websockets::Context->new;
    $ctx->adopt(
        fh         => $sock,
        on_connect => sub { break_writes($fd); $_[0]->send('x') },
        on_error   => sub {
            push @saw, 'error';
            undef $ctx;
            $settle = EV::timer(0.1, 0, sub { EV::break });
        },
        on_close   => sub { push @saw, 'close' },
    );
    undef $sock;
    syswrite $peer, $upgrade;
    run_loop();
    is_deeply(\@saw, ['error'], 'destroying the context in on_error ends the callbacks');
}

sub client_case {
    my ($name, $scheme, @tls) = @_;
    my @saw;
    my $ctx  = EV::Websockets::Context->new;
    my $port = $ctx->listen(port => 0, name => "srv-$scheme", @tls, on_connect => sub { });
    my $conn = $ctx->connect(
        url        => "$scheme://127.0.0.1:$port/",
        ssl_verify => 0,
        on_connect => sub { break_writes(fd_connected_to($port)); $_[0]->send('x') },
        on_error   => sub { push @saw, "error: $_[1]" },
        on_close   => sub { push @saw, "close: $_[1]"; EV::break },
    );
    run_loop();
    is_deeply(\@saw, ['error: write failed', 'close: 1006'], "$name: on_error, then on_close");
    is($conn->state, 'closed', "$name: closed afterwards");
}

client_case('client', 'ws');

SKIP: {
    my $dir = File::Temp->newdir;
    my ($cert, $key) = ("$dir/cert.pem", "$dir/key.pem");
    system("openssl req -x509 -newkey rsa:2048 -keyout $key -out $cert "
        . "-days 1 -nodes -subj '/CN=localhost' >/dev/null 2>&1");
    skip 'openssl cannot make a certificate', 2 if $? || !-s $cert;
    client_case('TLS client', 'wss', ssl_cert => $cert, ssl_key => $key);
}

done_testing;
