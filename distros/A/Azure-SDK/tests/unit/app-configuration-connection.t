use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use MIME::Base64 qw(encode_base64);
use Test::More;

use Azure::SDK::AppConfiguration::ConnectionString;
use Azure::SDK::AppConfiguration::Hmac;

my $secret = encode_base64('app-configuration-test-secret', '');

subtest 'parses emulator and Azure connection strings without exposing credentials' => sub {
    my $emulator = Azure::SDK::AppConfiguration::ConnectionString->parse(
        "Endpoint=http://127.0.0.1:8483;Id=test-id;Secret=$secret",
    );
    is($emulator->endpoint, 'http://127.0.0.1:8483', 'emulator endpoint parsed');
    ok($emulator->is_emulator, 'loopback HTTP recognized as emulator');
    is($emulator->signer, undef, 'anonymous emulator uses no HMAC signer');
    is(
        $emulator->to_string,
        'Endpoint=http://127.0.0.1:8483;Id=[REDACTED];Secret=[REDACTED]',
        'connection summary redacts both credential fields',
    );
    unlike($emulator->to_string, qr/test-id|app-configuration-test-secret/, 'credential material not exposed');

    my $azure = Azure::SDK::AppConfiguration::ConnectionString->parse(
        "Endpoint=https://sample.azconfig.io;Id=test-id;Secret=$secret",
    );
    ok(!$azure->is_emulator, 'Azure HTTPS endpoint is not emulator');
    isa_ok($azure->signer, 'Azure::SDK::AppConfiguration::Hmac');
    is($azure->signer, $azure->signer, 'Azure HMAC signer memoized');
};

subtest 'rejects ambiguous credentials and unsafe endpoints' => sub {
    my %invalid = (
        'missing endpoint' => [
            "Id=test-id;Secret=$secret",
            qr/missing the required 'endpoint'/,
        ],
        'missing id' => [
            "Endpoint=https://sample.azconfig.io;Secret=$secret",
            qr/missing the required 'id'/,
        ],
        'missing secret' => [
            'Endpoint=https://sample.azconfig.io;Id=test-id',
            qr/missing the required 'secret'/,
        ],
        'duplicate endpoint' => [
            "Endpoint=https://sample.azconfig.io;Endpoint=https://other.azconfig.io;Id=test-id;Secret=$secret",
            qr/repeats the 'Endpoint' field/,
        ],
        'invalid base64' => [
            'Endpoint=https://sample.azconfig.io;Id=test-id;Secret=not-base64',
            qr/not valid base64/,
        ],
        'userinfo endpoint' => [
            "Endpoint=https://user:pass\@sample.azconfig.io;Id=test-id;Secret=$secret",
            qr/must not include userinfo/,
        ],
        'query endpoint' => [
            "Endpoint=https://sample.azconfig.io?x=1;Id=test-id;Secret=$secret",
            qr/must not include a query string/,
        ],
        'fragment endpoint' => [
            "Endpoint=https://sample.azconfig.io#fragment;Id=test-id;Secret=$secret",
            qr/must not include a fragment/,
        ],
        'path endpoint' => [
            "Endpoint=https://sample.azconfig.io/store;Id=test-id;Secret=$secret",
            qr/must not include a path/,
        ],
        'remote plaintext endpoint' => [
            "Endpoint=http://sample.azconfig.io;Id=test-id;Secret=$secret",
            qr/Plain HTTP App Configuration endpoints must be loopback/,
        ],
        'control character' => [
            "Endpoint=https://sample.azconfig.io;Id=test-id\n;Secret=$secret",
            qr/contains control characters/,
        ],
    );

    for my $label (sort keys %invalid) {
        my ($value, $pattern) = $invalid{$label}->@*;
        eval { Azure::SDK::AppConfiguration::ConnectionString->parse($value) };
        like($@, $pattern, "rejects $label");
    }
};

done_testing();