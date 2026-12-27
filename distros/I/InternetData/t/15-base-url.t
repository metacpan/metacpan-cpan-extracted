use strict;
use warnings;

use lib 't/lib';

use Mojo::URL;
use Mojo::UserAgent;
use Mojo::UserAgent::Server;
use Mojolicious;
use Test::More;
use InternetData;
use InternetDataTest;

# Without a scheme and a host Mojo takes a base URL for a path of an application
# inside the user agent: the agent's own, or the one a Mojolicious::Lite process
# shares, which is why this has a file of its own.

my $REFUSAL = qr/\AInternetData->new: base_url must be an http or https URL/;
my @NO_URL = (
    'not a url', 'api.internetdata.io', 'api.internetdata.io/v1', 'localhost:3000', '127.0.0.1:3000',
    'ftp://127.0.0.1', 'ws://127.0.0.1', ' https://api.internetdata.io', 'http://', 'https:///path',
    'http:127.0.0.1', 'http+unix://', '//127.0.0.1/path',
);

# The API's lookup and its download, both under paths.
sub api_app {
    my $app = Mojolicious->new;
    $app->log->level('fatal');
    $app->routes->get('/api/v2/database/download' => sub {
        my $c = shift;
        $c->res->headers->location('/presigned');
        $c->rendered(302);
    });
    $app->routes->get('/presigned' => sub { shift->render(data => 'the file') });
    $app->routes->get('/:ip' => [ip => qr/[0-9.]+/] => sub {
        shift->render(json => InternetDataTest::lookup());
    });
    return $app;
}

sub refused {
    my ($label, %args) = @_;
    for my $base (@NO_URL) {
        eval { InternetData->new(base_url => $base, %args) };
        like($@, $REFUSAL, "$label: '$base' is refused");
    }
}

sub serves_from_the_app {
    my ($label, %args) = @_;
    my $client = eval { InternetData->new(base_url => '/', %args) };
    my $answer = $client && eval { $client->lookup('9.9.9.9') };
    is($answer && $answer->ip, '9.9.9.9', "$label: a lookup");
    is($client && eval { $client->database->download_bytes('bogon_ip_v1', 'csvgz') }, 'the file',
        "$label: a download redirected to a path");
}

subtest 'with no application, only a whole URL is taken' => sub {
    refused('plain', ua => Mojo::UserAgent->new);
    refused('no agent given');
    for my $path ('/', '/prefix') {
        eval { InternetData->new(base_url => $path) };
        like($@, $REFUSAL, "a path too: $path");
    }
    my @taken = (
        undef, '', 'HTTPS://api.example.com/', 'http://127.0.0.1:1/prefix', 'http://[::1]:1',
        'http://user:pass@127.0.0.1:1', 'http://:1', 'http+unix://%2Ftmp%2Fx.sock',
        Mojo::URL->new('https://api.example.com'),
        map { $_->{baseUrl} } @{ InternetDataTest::corpus()->{oauth}{apex}{cases} },
    );
    for my $base (@taken) {
        ok(eval { InternetData->new(base_url => $base) }, "'" . ($base // 'undef') . "' is taken");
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

# A `@`, `/`, `\`, `?` or `#` written as itself in a login ends the host early: a
# call of such a URL fails or goes to a host named by the login, and the sign-in
# link carried the password.
subtest 'a login that cannot be read is refused, without repeating it' => sub {
    for my $login ('bob:pa/ss', 'bob:p@ss', 'bob:pa?ss', 'bob:pa#ss', 'bob:123?ss', 'bob:12#ss', 'bob?ss',
        'bob:pa\ss', 'bob\x', 'CORP\bob:pa-ss', 'bob:123\ss', 'CORP\bob:pa/ss', 'bob\x/y', 'bob:12\3/4') {
        my $client = eval { InternetData->new(base_url => "http://$login\@127.0.0.1:1") };
        ok(!$client, "$login: refused");
        like($@, qr{\AInternetData->new: base_url holds a login that cannot be read; percent-encode its \@ / \\ \? and # at },
            "$login: saying what to do");
        unlike($@, qr/bob|ss\b/, "$login: and not the login");
    }
    ok(!eval { InternetData->new(base_url => 'http+unix://CORP\bob:pa-ss@%2Ftmp%2Fx.sock') },
        'a socket URL with a backslash in its login: refused');
    for my $base ('http://bob:pa%2Fss%40x@127.0.0.1:1', 'http://CORP%5Cbob:pa-ss@127.0.0.1:1', 'http://secret@[::1]:1',
        'http://127.0.0.1:1/@scope') {
        ok(eval { InternetData->new(base_url => $base) }, "'$base' is taken");
    }
};

done_testing();
