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
# is why Makefile.PL requires a later one.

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
$app->routes->get('/*ip' => sub {
    my $c = shift;
    push @seen, [$c->tx->connection, $c->req->headers->proxy_authorization];
    $c->render(json => { %$body, ip => $c->param('ip') });
});
# An https:// listener takes Mojolicious's own test certificate.
my $origin = Mojo::Server::Daemon->new(app => $app, silent => 1, listen => [('https://127.0.0.1') x 2]);
$origin->start;
# Storage is a host of its own, so a transfer opens a connection of its own.
($origin_port, $storage_port) = @{ $origin->ports };

# The least CONNECT proxy: it notes the login it was given, then passes bytes along.
my $proxy_id = Mojo::IOLoop->server({ address => '127.0.0.1' } => sub {
    my ($loop, $client) = @_;
    my ($head, $up) = ('');
    $client->on(read => sub {
        my ($stream, $bytes) = @_;
        return $up->write($bytes) if $up;
        $head .= $bytes;
        return unless $head =~ /\r\n\r\n\z/;
        $connects++;
        my ($port) = $head =~ /^CONNECT \S+:(\d+) /;
        ($proxy_login) = $head =~ /^Proxy-Authorization: (\S.*?)\r$/mi;
        Mojo::IOLoop->client({ address => '127.0.0.1', port => $port } => sub {
            my ($loop, $err, $server) = @_;
            die "the proxy cannot reach the origin: $err" if $err;
            $up = $server;
            $server->on(read => sub { $client->write($_[1]) });
            $server->on(close => sub { $client->close });
            $client->on(close => sub { $server->close });
            $client->write("HTTP/1.1 200 Connection established\r\n\r\n");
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

done_testing;
