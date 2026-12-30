use strict;
use warnings;

use lib 't/lib';

use Mojo::Promise;
use Mojo::UserAgent;
use Mojo::Util qw(b64_encode);
use Test::More;
use InternetData;
use InternetDataTest;
use InternetDataTest::Origin;

# A base URL may hold a login of its own. Beside an API key the key is what every API
# request carries, once; without one the login goes as Basic.

# What each sign-in path answers.
my %OAUTH = (
    '/.well-known/oauth-authorization-server' => {
        issuer => 'http://x.test', authorization_endpoint => 'http://x.test/a', token_endpoint => 'http://x.test/t',
    },
    '/oauth/device_authorization' => {
        device_code => 'd', user_code => 'u', verification_uri => 'http://x.test/d', expires_in => 600, interval => 1,
    },
    '/oauth/token' => { access_token => 'a', token_type => 'Bearer', expires_in => 3600 },
    '/oauth/revoke' => {},
    '/oauth/register' => {
        client_id => 'c', client_id_issued_at => 1, client_name => 'n', redirect_uris => ['http://127.0.0.1/cb'],
        token_endpoint_auth_method => 'none',
    },
);

# The Authorization lines of each request, by path.
my %sent;
my $origin;
$origin = InternetDataTest::Origin->new(sub {
    my ($c) = @_;
    my $path = $c->req->url->path->to_string;
    push @{ $sent{$path} }, $c->req->headers->every_header('authorization');
    return $c->render(json => InternetDataTest::Origin::batch_body($c)) if $path eq '/batch';
    return $c->render(json => InternetDataTest::asn()) if $path eq '/asn/9009';
    return $c->render(json => InternetDataTest::domain()) if $path eq '/domain/example.com';
    return $c->render(data => 'the file') if $path eq '/file';
    return $c->render(json => $OAUTH{$path}) if $OAUTH{$path};
    return $c->render(json => { databases => [] }) if $path eq '/api/v2/database/list';
    if ($path eq '/api/v2/database/download') {
        $c->res->headers->location($origin->url . '/file');
        return $c->rendered(302);
    }
    $c->render(json => InternetDataTest::lookup());
});

(my $base = $origin->url) =~ s{//}{//bob:s3cret\@};

my @calls = (
    ['/9.9.9.9' => sub { $_[0]->lookup('9.9.9.9') }],
    ['/myip' => sub { $_[0]->my_ip }],
    ['/asn/9009' => sub { $_[0]->lookup_asn(9009) }],
    ['/domain/example.com' => sub { $_[0]->lookup_domain('example.com') }],
    ['/batch' => sub { $_[0]->lookup_batch(['1.1.1.1', '8.8.8.8']) }],
    ['/api/v2/database/list' => sub { $_[0]->database->list }],
    ['/api/v2/database/download' => sub { $_[0]->database->download_url('bogon_ip_v1', 'csvgz') }],
);

for my $case (
    ['with an API key', 'Bearer k', api_key => 'k'],
    ['without one', 'Basic ' . b64_encode('bob:s3cret', '')],
) {
    my ($label, $want, %key) = @$case;
    subtest $label => sub {
        my $client = InternetData->new(base_url => $base, retries => 0, cache_size => 0, %key);
        for my $call (@calls) {
            my ($path, $run) = @$call;
            %sent = ();
            ok(eval { $run->($client); 1 }, "$path: answered") or diag("$@");
            is_deeply($sent{$path}, [[$want]], "$path: one Authorization header");
        }
        %sent = ();
        is($client->database->download_bytes('bogon_ip_v1', 'csvgz'), 'the file', 'a download arrives');
        is_deeply($sent{'/file'}, [[]], 'and its transfer carries no Authorization header');
    };
}

# Every sign-in call, none of which carries the API key, so each sends the login.
my @sign_in = (
    ['metadata' => '/.well-known/oauth-authorization-server', sub { $_[0]->metadata }],
    ['device_authorization' => '/oauth/device_authorization', sub { $_[0]->device_authorization('c') }],
    ['exchange_device_code' => '/oauth/token', sub { $_[0]->exchange_device_code('c', 'd') }],
    ['exchange_refresh_token' => '/oauth/token', sub { $_[0]->exchange_refresh_token('c', 'r') }],
    ['exchange_authorization_code' => '/oauth/token', sub {
        $_[0]->exchange_authorization_code('c', 'code', 'verifier', 'http://127.0.0.1/cb');
    }],
    ['poll_device_token' => '/oauth/token', sub {
        $_[0]{sleep_p} = sub { Mojo::Promise->resolve };
        $_[0]->poll_device_token('c', { device_code => 'd', interval => 1, expires_in => 600 });
    }],
    ['revoke' => '/oauth/revoke', sub { $_[0]->revoke('c', 't') }],
    ['register' => '/oauth/register', sub { $_[0]->register(['http://127.0.0.1/cb']) }],
);

sub upgraded {
    my ($text) = @_;
    utf8::upgrade($text);
    return $text;
}

# A login that is not ASCII goes as its UTF-8, whether the base URL is a character string
# or those bytes; a byte written percent-encoded goes as that byte.
my @logins = (
    ['characters', "bob:p\x{e4}ss\x{20ac}", "bob:p\xc3\xa4ss\xe2\x82\xac"],
    ['characters of a byte each', "bob:p\xe4ss", "bob:p\xc3\xa4ss"],
    ['the same upgraded', upgraded("bob:p\xe4ss"), "bob:p\xc3\xa4ss"],
    ['its UTF-8 bytes', "bob:p\xc3\xa4ss\xe2\x82\xac", "bob:p\xc3\xa4ss\xe2\x82\xac"],
    ['those bytes upgraded', upgraded("bob:p\xc3\xa4ss"), "bob:p\xc3\xa4ss"],
    ['a user name', "b\x{f6}b:s3cret", "b\xc3\xb6b:s3cret"],
    ['percent-encoded UTF-8', 'bob:p%C3%A4ss%E2%82%AC', "bob:p\xc3\xa4ss\xe2\x82\xac"],
    ['a percent-encoded byte', 'bob:p%E4ss', "bob:p\xe4ss"],
    ['characters beside an encoded @', "bob:\x{20ac}%40", "bob:\xe2\x82\xac\@"],
);

for my $case (@logins) {
    my ($label, $login, $bytes) = @$case;
    subtest "a login of $label" => sub {
        my $want = 'Basic ' . b64_encode($bytes, '');
        (my $at = $origin->url) =~ s{//}{//$login\@};
        for my $key ([], [api_key => 'k']) {
            my $client = InternetData->new(base_url => $at, retries => 0, cache_size => 0, timeout => 2, @$key);
            for my $call (@sign_in) {
                my ($name, $path, $run) = @$call;
                %sent = ();
                ok(eval { $run->($client->oauth); 1 }, "$name: answered") or diag("$@");
                is_deeply($sent{$path}, [[$want]], "$name: the login as its bytes");
            }
            for my $call (@calls) {
                my ($path, $run) = @$call;
                %sent = ();
                ok(eval { $run->($client); 1 }, "$path: answered") or diag("$@");
                is_deeply($sent{$path}, [[@$key ? 'Bearer k' : $want]], "$path: what it carries");
            }
        }
    };
}

# The sign-in of an `api.` host goes to the apex, on a URL the client rebuilds. Reached
# through a proxy, since neither name resolves.
subtest 'a login on a base URL the sign-in calls rebuild' => sub {
    for my $case (['bob:p%E4ss', "bob:p\xe4ss"], ["bob:p\x{20ac}", "bob:p\xe2\x82\xac"]) {
        my ($login, $bytes) = @$case;
        my $ua = Mojo::UserAgent->new;
        $ua->proxy->http($origin->url);
        my $client = InternetData->new(base_url => "http://$login\@api.example.test", retries => 0, ua => $ua);
        %sent = ();
        ok(eval { $client->oauth->revoke('c', 't'); 1 }, 'answered') or diag("$@");
        is_deeply($sent{'/oauth/revoke'}, [['Basic ' . b64_encode($bytes, '')]], 'the bytes as written');
    }
};

done_testing();
