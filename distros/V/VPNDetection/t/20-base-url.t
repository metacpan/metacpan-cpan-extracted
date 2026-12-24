use strict;
use warnings;

use Mojo::UserAgent;
use Mojo::UserAgent::Server;
use Mojolicious;
use Test::More;
use VPNDetection;

# Without a scheme and a host Mojo takes a base URL for a path of an application
# inside the user agent: the agent's own, or the one a Mojolicious::Lite process
# shares, which is why this has a file of its own.

my $REFUSAL = qr/\AVPNDetection->new: base_url must be an http or https URL/;
my @NO_URL = (
    'not a url', 'api.vpndetection.io', 'localhost:3000', 'ftp://127.0.0.1', 'http://', 'https:///path',
    '//127.0.0.1/path', 'http+unix://',
);

# The API's lookup and its download, both under paths.
sub api_app {
    my $app = Mojolicious->new;
    $app->log->level('fatal');
    $app->routes->get('/api/v1/database/download' => sub {
        my $c = shift;
        $c->res->headers->location('/dataset');
        $c->rendered(302);
    });
    $app->routes->get('/dataset' => sub { shift->render(data => 'the file') });
    $app->routes->get('/:ip' => [ip => qr/[0-9.]+/] => sub {
        shift->render(json => { ip => '8.8.8.8', is_vpn => \0 });
    });
    return $app;
}

sub refused {
    my ($label, %args) = @_;
    for my $base (@NO_URL) {
        eval { VPNDetection->new(base_url => $base, %args) };
        like($@, $REFUSAL, "$label: '$base' is refused");
    }
}

sub serves_from_the_app {
    my ($label, %args) = @_;
    my $client = eval { VPNDetection->new(base_url => '/', %args) };
    my $answer = $client && eval { $client->lookup('8.8.8.8') };
    is($answer && $answer->ip, '8.8.8.8', "$label: a lookup");
    is($client && eval { $client->database->download_bytes('cdn_ip_v1', 'csvgz') }, 'the file',
        "$label: a download redirected to a path");
}

subtest 'with no application, only a whole URL is taken' => sub {
    refused('plain', ua => Mojo::UserAgent->new);
    refused('no agent given');
    eval { VPNDetection->new(base_url => '/') };
    like($@, $REFUSAL, 'a path too');
    for my $base (undef, '', 'HTTPS://api.example.com/', 'http://127.0.0.1:1', 'http+unix://%2Ftmp%2Fx.sock') {
        ok(eval { VPNDetection->new(base_url => $base) }, "'" . ($base // 'undef') . "' is taken");
    }
};

subtest 'an agent carrying an application takes a path, and nothing else' => sub {
    my $ua = Mojo::UserAgent->new;
    $ua->server->app(api_app());
    refused('its own application', ua => $ua);
    serves_from_the_app('its own application', ua => $ua);
};

subtest 'so does a process with a shared application, as a Lite one is' => sub {
    Mojo::UserAgent::Server->app(api_app());
    refused('shared, an agent given', ua => Mojo::UserAgent->new);
    refused('shared, no agent given');
    serves_from_the_app('shared, no agent given');
};

done_testing();
