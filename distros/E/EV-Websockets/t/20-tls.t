use strict;
use warnings;
use Test::More;
use File::Temp ();
use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC);
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

EV::Websockets::_set_debug(1) if $ENV{EV_WS_DEBUG};

# Check openssl availability
my $openssl = `openssl version 2>&1`;
plan skip_all => 'openssl not available' unless $? == 0 && $openssl =~ /OpenSSL|LibreSSL/i;

# Generate self-signed cert+key
my $cert_file = File::Temp->new(SUFFIX => '.pem', UNLINK => 1);
my $key_file  = File::Temp->new(SUFFIX => '.pem', UNLINK => 1);

system('openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
    '-keyout', $key_file->filename, '-out', $cert_file->filename,
    '-days', '1', '-subj', '/CN=localhost',
    '-batch', '-quiet') == 0
    or plan skip_all => 'failed to generate self-signed certificate';

my $ctx = EV::Websockets::Context->new();

my ($connected, $srv_msg, $cli_msg, $closed);
my %keep;

my $port = $ctx->listen(
    port     => 0,
    ssl_cert => $cert_file->filename,
    ssl_key  => $key_file->filename,
    on_connect => sub {
        $keep{srv} = $_[0];
        diag "Server: TLS connection established" if $ENV{EV_WS_DEBUG};
    },
    on_message => sub {
        $srv_msg = $_[1];
        $_[0]->send("echo:$_[1]");
    },
    on_close => sub { delete $keep{srv} },
);

diag "TLS server listening on port $port";

my $start = EV::timer(0.1, 0, sub {
    $keep{cli} = $ctx->connect(
        url        => "wss://127.0.0.1:$port",
        ssl_verify => 0,
        on_connect => sub {
            $connected = 1;
            $_[0]->send("hello tls");
        },
        on_message => sub {
            $cli_msg = $_[1];
            $_[0]->close(1000);
        },
        on_close => sub {
            $closed = 1;
            delete $keep{cli};
            my $t; $t = EV::timer(0.3, 0, sub { undef $t; EV::break });
        },
        on_error => sub {
            diag "Client error: $_[1]";
            delete $keep{cli};
            EV::break;
        },
    );
});

my $timeout = EV::timer(5, 0, sub { diag "Timeout"; EV::break });
EV::run;

ok($connected,                          "TLS connection established");
is($srv_msg, "hello tls",              "server received message over TLS");
is($cli_msg, "echo:hello tls",        "client received echo over TLS");
ok($closed,                             "close completed");

# An adopted socket carries plain ws even in a context that listens with TLS.
{
    socketpair(my $sock, my $peer, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
    my $up;
    my $conn = eval {
        $ctx->adopt(fh => $sock, initial_data => "GET / HTTP/1.1\r\nHost: x\r\n"
                . "Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\n"
                . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n",
            on_connect => sub { $up = 1; EV::break });
    };
    is($@, '', "adopt() beside a TLS listener");
    my $t = EV::timer(5, 0, sub { EV::break });
    EV::run if $conn && !$up;
    ok($up, "... completes a plain handshake");
}

done_testing;
