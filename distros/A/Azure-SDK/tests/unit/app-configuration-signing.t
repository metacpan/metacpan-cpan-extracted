use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Digest::SHA qw(hmac_sha256 sha256);
use MIME::Base64 qw(decode_base64 encode_base64);
use Test::More;

use Azure::SDK::AppConfiguration::Hmac;
use Azure::SDK::Core::Context;
use Azure::SDK::Core::Pipeline;
use Azure::SDK::Core::Policy::Retry;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;

class AppConfigurationRetryTransport {
    field $attempt = 0;
    field @seen;

    method send ($request) {
        push @seen, {
            authorization => $request->header('authorization'),
            date          => $request->header('x-ms-date'),
        };
        $attempt++;
        return Azure::SDK::Core::Response->new(
            status => $attempt == 1 ? 500 : 200,
        );
    }

    method seen () { return [@seen]; }
}

my $secret = encode_base64('app-configuration-signing-key', '');

subtest 'signs exact path query host and body hash' => sub {
    my $policy = Azure::SDK::AppConfiguration::Hmac->new(
        credential_id     => 'test-id',
        credential_secret => $secret,
        clock             => sub { 0 },
    );
    my $body = '{"value":"alpha"}';
    my $request = Azure::SDK::Core::Request->new(
        method => 'PUT',
        url    => 'https://sample.azconfig.io/kv/path%2Fpart?label=prod&api-version=1.0',
        body   => $body,
    );
    my $seen;

    my $response = $policy->send(
        Azure::SDK::Core::Context->new,
        $request,
        sub ($context, $signed) {
            $seen = $signed;
            return Azure::SDK::Core::Response->new(status => 200);
        },
    );

    my $content_hash = encode_base64(sha256($body), '');
    my $string_to_sign = "PUT\n/kv/path%2Fpart?label=prod&api-version=1.0\n"
        . "Thu, 01 Jan 1970 00:00:00 GMT;sample.azconfig.io;$content_hash";
    my $signature = encode_base64(
        hmac_sha256($string_to_sign, decode_base64($secret)),
        '',
    );

    is($response->status, 200, 'next response returned');
    is($seen->header('host'), 'sample.azconfig.io', 'host includes signed authority');
    is($seen->header('x-ms-date'), 'Thu, 01 Jan 1970 00:00:00 GMT', 'date uses invariant HTTP format');
    is($seen->header('x-ms-content-sha256'), $content_hash, 'body hash applied');
    is($policy->string_to_sign($seen), $string_to_sign, 'canonical string is byte-exact');
    is(
        $seen->header('authorization'),
        'HMAC-SHA256 Credential=test-id'
            . '&SignedHeaders=x-ms-date;host;x-ms-content-sha256'
            . "&Signature=$signature",
        'authorization header carries expected signature',
    );
};

subtest 're-signs every retry attempt' => sub {
    my @times = (0, 1);
    my $signer = Azure::SDK::AppConfiguration::Hmac->new(
        credential_id     => 'test-id',
        credential_secret => $secret,
        clock             => sub { shift @times },
    );
    my $transport = AppConfigurationRetryTransport->new;
    my $pipeline = Azure::SDK::Core::Pipeline->new(
        policies => [
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => 1,
                base_delay  => 0,
                sleeper     => sub ($seconds) { },
            ),
            $signer,
        ],
        transport => $transport,
    );

    my $response = $pipeline->send(
        Azure::SDK::Core::Context->new,
        Azure::SDK::Core::Request->new(
            method => 'GET',
            url    => 'https://sample.azconfig.io/kv/key?api-version=1.0',
        ),
    );
    my $seen = $transport->seen;

    is($response->status, 200, 'retry returns success');
    is(scalar $seen->@*, 2, 'transport invoked twice');
    isnt($seen->[0]{date}, $seen->[1]{date}, 'date refreshed');
    isnt($seen->[0]{authorization}, $seen->[1]{authorization}, 'signature refreshed');
};

done_testing();