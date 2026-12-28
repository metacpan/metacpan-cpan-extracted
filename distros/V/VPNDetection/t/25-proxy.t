use strict;
use warnings;

use lib 't/lib';

use Mojo::IOLoop;
use Mojo::Server::Daemon;
use Mojo::UserAgent;
use Mojolicious;
use Test::More;
use Time::HiRes ();
use VPNDetection;
use VPNDetectionTest;

# A proxy's user name and password are the proxy's alone. Mojolicious 9.55 sent them
# to the server behind it too, on every request but the first of a connection, which
# is why Makefile.PL requires a later one. That one gives the request inside the
# tunnel a time limit of its own once the proxy has answered, taken from the user
# agent rather than from the call, so a transfer and a call's timeout are checked too.

my $body = VPNDetectionTest::lookup_case('required-only-not-vpn')->{body};
my (@seen, $connects, $proxy_login);

my $app = Mojolicious->new;
$app->log->level('fatal');
my ($origin_port, $storage_port);

# A dataset that takes longer to arrive than the client's timeout.
my $CHUNK = 'x' x 1024;
$app->routes->get('/api/v1/database/download' => sub {
    my $c = shift;
    $c->res->headers->location("https://127.0.0.1:$storage_port/dataset");
    $c->rendered(302);
});
$app->routes->get('/dataset' => sub {
    my $c = shift;
    my $left = 8;
    $c->res->headers->content_length($left * length $CHUNK);
    $c->write;
    my $id;
    $id = Mojo::IOLoop->recurring(0.25 => sub {
        $c->write($CHUNK);
        Mojo::IOLoop->remove($id) unless --$left;
    });
    $c->on(finish => sub { Mojo::IOLoop->remove($id) });
});
# The one address the origin takes its time over.
my $SLOW = '4.4.4.4';
$app->routes->get('/*ip' => sub {
    my $c = shift;
    my $ip = $c->param('ip');
    push @seen, [$c->tx->connection, $c->req->headers->proxy_authorization];
    return $c->render(json => { %$body, ip => $ip }) unless $ip eq $SLOW;
    $c->render_later;
    Mojo::IOLoop->timer(2.5 => sub { $c->render(json => { %$body, ip => $ip }) if $c->tx });
});
# An https:// listener takes Mojolicious's own test certificate.
my $origin = Mojo::Server::Daemon->new(app => $app, silent => 1, listen => [('https://127.0.0.1') x 2]);
$origin->start;
# Storage is a host of its own, so a transfer opens a connection of its own.
($origin_port, $storage_port) = @{ $origin->ports };

# How long the proxy holds back the TLS handshake with each of the origin's ports.
my %handshake;

# The least CONNECT proxy: it notes the login it was given, then passes bytes along.
my $proxy_id = Mojo::IOLoop->server({ address => '127.0.0.1' } => sub {
    my ($loop, $client) = @_;
    my ($head, $early, $tunnel, $up) = ('', '');
    $client->on(read => sub {
        my ($stream, $bytes) = @_;
        return $up->write($bytes) if $up;
        return $early .= $bytes if $tunnel;
        $head .= $bytes;
        return unless $head =~ /\r\n\r\n\z/;
        $tunnel = 1;
        $connects++;
        my ($port) = $head =~ /^CONNECT \S+:(\d+) /;
        ($proxy_login) = $head =~ /^Proxy-Authorization: (\S.*?)\r$/mi;
        $client->write("HTTP/1.1 200 Connection established\r\n\r\n");
        Mojo::IOLoop->timer($handshake{$port} // 0 => sub {
            Mojo::IOLoop->client({ address => '127.0.0.1', port => $port } => sub {
                my ($loop, $err, $server) = @_;
                die "the proxy cannot reach the origin: $err" if $err;
                $up = $server;
                $server->on(read => sub { $client->write($_[1]) });
                $server->on(close => sub { $client->close });
                $client->on(close => sub { $server->close });
                $server->write($early) if length $early;
            });
        });
    });
});
my $proxy_port = Mojo::IOLoop->acceptor($proxy_id)->port;

my $ua = Mojo::UserAgent->new(insecure => 1);
$ua->proxy->https("http://puser:psecret\@127.0.0.1:$proxy_port");
my %options = (api_key => 'k', base_url => "https://127.0.0.1:$origin_port", retries => 0, ua => $ua);
my $client = VPNDetection->new(%options, timeout => 10);

my $error;
$client->lookup_p('8.8.8.8')
    ->then(sub { $client->lookup_p('1.1.1.1') })
    ->then(sub { $client->lookup_p('9.9.9.9') })
    ->catch(sub { $error = shift })
    ->wait;

is $error, undef, 'three lookups through the proxy are answered';
is scalar @seen, 3, 'each reached the origin';
is $connects, 1, 'on one connection, or a second request would prove nothing';
like $proxy_login, qr/\ABasic /, 'the proxy was given its login';
is_deeply [map { $_->[1] } @seen], [undef, undef, undef], 'the origin never was';

# From 9.56 a request behind a proxy is bound by the agent's own timeout again once the
# proxy has answered, which cut a transfer off.
$ua = Mojo::UserAgent->new(insecure => 1);
$ua->proxy->https("http://puser:psecret\@127.0.0.1:$proxy_port");
my ($bytes, $began) = (undef, Time::HiRes::time());
VPNDetection->new(%options, timeout => 1, ua => $ua)->database->download_bytes_p('cdn_ip_v1', 'csvgz')
    ->then(sub { $bytes = shift }, sub { $error = shift })->wait;
is $error, undef, 'a transfer through the proxy is not cut off at the timeout';
is length($bytes // ''), 8 * length $CHUNK, 'and arrives whole';
cmp_ok Time::HiRes::time() - $began, '>', 1.5, 'having taken longer than that';

# A client with an agent of its own, so its first request opens a tunnel.
sub tunneled {
    my $agent = Mojo::UserAgent->new(insecure => 1);
    $agent->proxy->https("http://puser:psecret\@127.0.0.1:$proxy_port");
    return VPNDetection->new(%options, cache_size => 0, ua => $agent, @_);
}

# The answer or the error a promise settles with, and how long that took.
sub settle {
    my ($promise) = @_;
    my ($value, $failed);
    my $started = Time::HiRes::time();
    $promise->then(sub { $value = shift }, sub { $failed = shift })->wait;
    return ($value, $failed, Time::HiRes::time() - $started);
}

subtest "the client's timeout bounds a lookup behind the proxy" => sub {
    my (undef, $failed, $took) = settle(tunneled(timeout => 1)->lookup_p($SLOW));
    is $failed && $failed->message, 'Request timeout', 'it fires';
    cmp_ok $took, '<', 2.4, 'before the origin answers';
};

subtest "a call's own timeout below the client's is kept" => sub {
    my (undef, $failed, $took) = settle(tunneled(timeout => 10)->lookup_p($SLOW, timeout => 1));
    is $failed && $failed->message, 'Request timeout', "the call's timeout fires";
    cmp_ok $took, '<', 2.4, 'before the origin answers';
};

subtest "a call's own timeout above the client's is kept" => sub {
    for my $timeout (10, 0) {
        my ($answer, $failed) = settle(tunneled(timeout => 1)->lookup_p($SLOW, timeout => $timeout));
        is $failed, undef, "timeout => $timeout: no error";
        is $answer && $answer->ip, $SLOW, "timeout => $timeout: the lookup is answered";
    }
};

subtest "a call's own timeout is kept by a client with none" => sub {
    my (undef, $failed, $took) = settle(tunneled(timeout => 0)->lookup_p($SLOW, timeout => 1));
    is $failed && $failed->message, 'Request timeout', "the call's timeout fires";
    cmp_ok $took, '<', 2.4, 'before the origin answers';
};

subtest "the handshake inside the tunnel has the call's own bound too" => sub {
    local $handshake{$storage_port} = 1.5;
    my ($file, $failed) = settle(tunneled(timeout => 1)->database->download_bytes_p('cdn_ip_v1', 'csvgz'));
    is $failed, undef, 'a transfer outlasts a handshake longer than the timeout';
    is length($file // ''), 8 * length $CHUNK, 'and arrives whole';

    local $handshake{$origin_port} = 1.5;
    my ($answer, $refused) = settle(tunneled(timeout => 1)->lookup_p('8.8.4.4', timeout => 10));
    is $refused, undef, "a call's longer timeout covers it";
    is $answer && $answer->ip, '8.8.4.4', 'and the lookup is answered';

    local $handshake{$origin_port} = 2.5;
    my (undef, $late, $took) = settle(tunneled(timeout => 30)->lookup_p('8.8.4.4', timeout => 1));
    is $late && $late->message, 'Request timeout', "a call's shorter timeout ends it";
    cmp_ok $took, '<', 2.4, 'before the handshake ends';
};

done_testing;
