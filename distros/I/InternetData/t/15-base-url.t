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

# The one message for every `@` outside a login before the host.
my $AT_REFUSAL = qr{\AInternetData->new: base_url holds an \@ outside its login, or a login that cannot be read; percent-encode the login's \@ / \\ \? and #, and write a literal \@ as %40 at };

# A `@`, `/`, `\`, `?` or `#` written as itself in a login ends the host early: a
# call of such a URL fails or goes to a host named by the login, and the sign-in
# link carried the password.
subtest 'a login that cannot be read is refused, without repeating it' => sub {
    for my $login ('bob:pa/ss', 'bob:p@ss', 'bob:pa?ss', 'bob:pa#ss', 'bob:123?ss', 'bob:12#ss', 'bob?ss',
        'bob:pa\ss', 'bob\x', 'CORP\bob:pa-ss', 'bob:123\ss', 'CORP\bob:pa/ss', 'bob\x/y', 'bob:12\3/4') {
        my $client = eval { InternetData->new(base_url => "http://$login\@127.0.0.1:1") };
        ok(!$client, "$login: refused");
        like($@, $AT_REFUSAL, "$login: saying what to do");
        unlike($@, qr/bob|ss\b/, "$login: and not the login");
    }
    ok(!eval { InternetData->new(base_url => 'http+unix://CORP\bob:pa-ss@%2Ftmp%2Fx.sock') },
        'a socket URL with a backslash in its login: refused');
    for my $base ('http://bob:pa%2Fss%40x@127.0.0.1:1', 'http://CORP%5Cbob:pa-ss@127.0.0.1:1', 'http://secret@[::1]:1') {
        ok(eval { InternetData->new(base_url => $base) }, "'$base' is taken");
    }
};

# Before a `/` the digits of a password read as a port, and the login's name as the host,
# which was then sent the API key.
subtest 'a password with a raw / ? or # is refused, and an encoded one taken' => sub {
    my $cases = InternetDataTest::corpus()->{baseUrlLogin};
    my @refused = (
        @{ $cases->{refused} }, 'https://alice:123/456@[::1]', 'https://alice:123/v1/@localhost:8080',
        'https://alice:123/a@b', 'https://alice:123/v1/pkg@two', 'https://alice:123/@gateway/v1',
        'https://alice:123/456/@gateway',
    );
    for my $base (@refused) {
        my $client = eval { InternetData->new(base_url => $base, api_key => 'k') };
        ok(!$client, "'$base' is refused");
        (my $message = $@) =~ s/ at \S+ line \d+\.\n\z//;
        like($message, qr{\AInternetData->new: base_url holds an \@ outside its login}, 'saying why');
        unlike($message, qr/alice|123|456|internetdata\.io|localhost|gateway/, 'and no part of the URL');
    }
    for my $base (@{ $cases->{accepted} }, 'https://user:p%40ss@proxy.example.test/', 'https://proxy.example.test/v1/%40edge',
        'http://[::1]:1/%40scope') {
        ok(eval { InternetData->new(base_url => $base) }, "'$base' is taken");
    }
};

# No path, query or fragment is exempt, whatever the host or the segment looks like: each
# exemption fitted some password. A literal `@` there is written `%40`.
subtest 'an @ past the host is refused, every one' => sub {
    my @refused = (
        'https://proxy.example.test/v1/@edge', 'https://proxy.example.test/v1/@a/b', 'https://proxy.example.test/a@b',
        'https://proxy.example.test/@v1', 'http://127.0.0.1:1/@scope', 'http://[::1]:1/@scope', 'http://:1/@x',
        'https://proxy.example.test/v1?to=@edge', 'https://proxy.example.test/v1#@edge', 'https://proxy.example.test/@',
        # A backslash, a tab, `//` or a second `@` moves where the host ends.
        'https://alice:123\@gateway', 'https://alice:12\3/@gateway.example.test', "https://alice:12\t/3\@gateway.example.test",
        'https://alice:12//3@gateway.example.test', 'https://alice:12@34@gateway.example.test',
        "https://alice:123\n/456\@gateway.example.test", 'HTTPS://alice:123/456@gateway.example.test',
        # A host that holds an `@` once it is decoded.
        'https://alice%40gateway.example.test',
        'http+unix://%2Ftmp%2Fx.sock/v1/@edge', 'http+unix://alice:123/456@%2Ftmp%2Fx.sock',
        'http+unix://alice:12@34@%2Ftmp%2Fx.sock',
        # A Mojo::URL is read as the text it prints, which writes a second `@` as `%40`.
        map { Mojo::URL->new($_) } 'https://alice:123/456@gateway.example.test', 'https://alice:123?456@gateway.example.test',
            'https://alice:123#456@gateway.example.test', 'https://alice:12@34@gateway.example.test',
    );
    for my $base (@refused) {
        (my $shown = "$base") =~ s/([\t\n])/sprintf('\\x%02x', ord $1)/ge;
        my $client = eval { InternetData->new(base_url => $base, api_key => 'k') };
        ok(!$client, "'$shown' is refused");
        like($@, $AT_REFUSAL, "$shown: saying what to do");
    }
    # A socket's own path may hold one, percent-encoded as the host it is.
    ok(eval { InternetData->new(base_url => 'http+unix://%2Fhome%2Fa%40b%2Fx.sock') }, 'a socket path holding one is taken');
};

# The system keeps only the low 16 bits of a larger port, so a request to one, API key
# and all, went to another port. Text Mojo cannot read as a port stays in the host, and
# every call of such a client failed.
subtest 'a port that is no number from 1 to 65535 is refused' => sub {
    for my $base ('http://127.0.0.1:65536', 'https://api.example.com:65979', 'http://[::1]:99999999', 'http://:65536',
        'http://user:pass@127.0.0.1:65536', 'http://127.0.0.1:abc', 'http://127.0.0.1:abc/v1', 'http://127.0.0.1:',
        'http://127.0.0.1:0', 'http://:0', 'http://127.0.0.1:-1', 'http://127.0.0.1:+80', 'http://127.0.0.1:80a',
        'http://127.0.0.1: 80', 'http://[::1]:abc', 'http://[::1]:', 'http://[::1]8080', 'http://localhost:80:80',
        'https://user:p%40ss@api.example.com:443x', "http://127.0.0.1:\x{ff18}\x{ff10}", 'http://127.0.0.1%3Aabc') {
        (my $shown = $base) =~ s/([^\x20-\x7e])/sprintf('\\x{%x}', ord $1)/ge;
        my $client = eval { InternetData->new(base_url => $base, api_key => 'k') };
        ok(!$client, "'$shown' is refused");
        like($@, qr{\AInternetData->new: base_url's port must be a number from 1 to 65535 at }, "$shown: saying why");
    }
    for my $base ('http://127.0.0.1:1', 'http://127.0.0.1:65535', 'http://127.0.0.1:000080', 'http://[::1]',
        'http://[::1]:8080/v1', 'https://api.example.com', 'http+unix://%2Ftmp%2Fa%3Ab.sock') {
        ok(eval { InternetData->new(base_url => $base) }, "'$base' is taken");
    }
};

done_testing();
