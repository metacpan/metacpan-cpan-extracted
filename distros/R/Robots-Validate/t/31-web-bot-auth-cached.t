#!perl

use v5.24;

use Test2::V0 -no_srand;
use Test2::Require::Module 'CHI';

use HTTP::Response;
use Module::Load qw( autoload );
use Test::LWP::UserAgent;

autoload "CHI";

use Robots::Validate;

use experimental qw( signatures );

my $ua = Test::LWP::UserAgent->new;

$ua->network_fallback(
    sub($req) {
        return HTTP::Response->new( 404, 'Not Found', [ 'content-type' => 'text/plain' ], '' );
    }
);

$ua->map_response(
    qr{signature-agent\.test/\.well-known/http-message-signatures-directory} => HTTP::Response->new(
        200, 'Ok',
        [
            'content-type'  => 'application/http-message-signatures-directory+json',
            'cache-control' => 'max-age=300',
        ],
'{"keys":[ { "kty": "OKP","crv": "Ed25519", "kid": "poqkLGiymh_W0uP6PZFw-dvez3QJT5SolqXBCW38r0U", "d": "n4Ni-HpISpVObnQMW0wOhCKROaIKqKtW_2ZYb2p9KcU", "x": "JrQLj5P_89iXES9-vFgrIy29clF9CC_oPPsw3c5D0bs" } ]}'
    )
);

my %store;
my $cache = CHI->new(
    driver         => 'Memory',
    datastore      => \%store,
    key_digester   => 'SHA-256',
    max_key_length => 0,
);

ok my $v = Robots::Validate->new(
    user_agent => $ua,
    cache      => $cache,
    cache_options => '8 hours',
    config     => [
        {
            name   => 'crawler',
            agents => ['test-crawler'],
            auth   => 'signature-agent.test',
        }
    ]
);

ok !%store || !$store{Default}->%*, 'empty cache';

my $env = {
    REMOTE_ADDR          => '10.9.8.7',
    METHOD               => 'GET',
    PATH_INFO            => '/robots.txt',
    HTTP_HOST            => 'example.com',
    HTTP_USER_AGENT      => 'test-crawler/1.0 https://signature-agent.test/bot',
    HTTP_SIGNATURE_AGENT => "\"https://signature-agent.test\"",
    HTTP_SIGNATURE_INPUT =>
"sig1=(\"\@authority\");created=1735689600;keyid=\"poqkLGiymh_W0uP6PZFw-dvez3QJT5SolqXBCW38r0U\";alg=\"ed25519\";expires=4889289600;nonce=\"zIW8+cdmA3vdYagbxojpONwa/l0EKJ/O3/wD486VvsQjO/RxPaSt6ZxvQaMcQzNnqKN/mQ6hpGiFro2L2qkz5A==\";tag=\"web-bot-auth\"",
    HTTP_SIGNATURE => "sig1=:QKN4fTdIYfh82fvoZCQiQA1weuozfCS/Led2zTMbewMMqH8PI2Wsy/5c4ao6B6D09nraNQdBNOADg8aM1MqfCg==:",
};

my %opts;

ok $v->validate( $env, \%opts ), "validated";

is $opts{expires_at}, 4889289600, "expires_at set";

ok !!%store && scalar(keys $store{Default}->%*) == 1, 'non-empty cache';

my $key = join( $;, $env->{REMOTE_ADDR}, $env->{HTTP_USER_AGENT} );

is $cache->get($key), [ 'crawler', 'signature-agent.test', 'signature-agent' ], "cached";

# The expiration will always be min( time + expires_in, expires_at )

ok $cache->get_expires_at($key), 'expiration';

my $env2 = {
    REMOTE_ADDR          => '10.9.8.7',
    METHOD               => 'GET',
    PATH_INFO            => '/',
    HTTP_HOST            => 'example.com',
    HTTP_USER_AGENT      => 'test-crawler/1.0 https://signature-agent.test/bot',
};

ok $v->validate( $env2, {} ), "validated (cached)";

done_testing;
