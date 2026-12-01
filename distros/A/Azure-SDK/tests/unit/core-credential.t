use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use MIME::Base64 qw(encode_base64 decode_base64);
use Digest::SHA qw(hmac_sha256);

use Data::Dumper;

use Azure::SDK::Core::Request;
use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Context;
use Azure::SDK::Core::Response;
use_ok('Azure::SDK::Core::Credential::StaticToken');
use_ok('Azure::SDK::Core::Credential::Sas');
use_ok('Azure::SDK::Core::Credential::SharedKey');

sub make_request ($url = 'https://example.test/resource') {
    return Azure::SDK::Core::Request->new(method => 'GET', url => $url);
}

class SasRetryTransport {
    field @urls;

    method send ($request) {
        push @urls, $request->url;
        return @urls == 1
            ? Azure::SDK::Core::Response->new(
                status => 503,
                headers => { 'retry-after-ms' => '0' },
            )
            : Azure::SDK::Core::Response->new(status => 200);
    }

    method urls () { return [@urls]; }
}

subtest 'static token applies bearer header' => sub {
    my $credential = Azure::SDK::Core::Credential::StaticToken->new(token => 'abc123');
    my $request = make_request();
    $credential->apply($request);

    is($request->header('authorization'), 'Bearer abc123', 'bearer header set');

    eval { Azure::SDK::Core::Credential::StaticToken->new(token => ''); };
    like($@, qr/requires a token/, 'empty token rejected');
};

subtest 'sas appends token to query string' => sub {
    my $credential = Azure::SDK::Core::Credential::Sas->new(token => '?sv=2025&sig=xyz');

    my $no_query = make_request('https://example.test/c');
    $credential->apply($no_query);
    is($no_query->url, 'https://example.test/c?sv=2025&sig=xyz', 'uses ? when no query present');

    my $with_query = make_request('https://example.test/c?comp=list');
    $credential->apply($with_query);
    is($with_query->url, 'https://example.test/c?comp=list&sv=2025&sig=xyz', 'uses & when query present');
};

subtest 'sas apply is idempotent across retries' => sub {
    my $credential = Azure::SDK::Core::Credential::Sas->new(token => 'sv=2025&sig=xyz');

    my $request = make_request('https://example.test/c?comp=list');
    $credential->apply($request);
    $credential->apply($request);  # simulates retry re-apply

    my ($query) = $request->url =~ /\?(.*)/;
    my @sigs = $query =~ /(sig=)/g;
    is(scalar @sigs, 1, 'sig appears exactly once after double apply');
    like($request->url, qr/comp=list/, 'non-SAS query param preserved');
};

subtest 'sas rejects repeated decoded parameters without exposing the token' => sub {
    my $secret = 'very-secret-signature';
    my $error = eval {
        Azure::SDK::Core::Credential::Sas->new(
            token => "sv=2025&sig=$secret&%53IG=other",
        );
        '';
    } // $@;

    like($error, qr/duplicate|repeated/i, 'encoded, case-insensitive duplicate is rejected');
    unlike($error, qr/$secret/, 'error does not disclose the signature');
};

subtest 'sas preserves encoded query bytes and rejects unsafe inputs' => sub {
    my $credential = Azure::SDK::Core::Credential::Sas->new(
        token => 'sp=r%2Fw&sig=a%2Bb%2Fc%3D',
    );
    my $request = make_request('https://example.test/c?marker=a%2Fb');
    $credential->apply($request);
    is($request->url, 'https://example.test/c?marker=a%2Fb&sp=r%2Fw&sig=a%2Bb%2Fc%3D',
        'raw encoded service and signature values preserved');
    $credential->apply($request);
    is($request->url, 'https://example.test/c?marker=a%2Fb&sp=r%2Fw&sig=a%2Bb%2Fc%3D',
        'second application does not duplicate parameters');

    for my $token ('sig=x&sig=y', 'sig=x&%73ig=y', 'sig=x&', 'sig=x&sp=%ZZ',
                   'sig=x#fragment', 'sp=r', 'sig=', 'sig=x&bad',
                   'sig=' . ('x' x 8193)) {
        eval { Azure::SDK::Core::Credential::Sas->new(token => $token) };
        ok($@, 'invalid SAS query rejected');
        unlike($@, qr/\Q$token\E/, 'invalid token omitted from error');
    }

    for my $url ('https://example.test/c?sp=w', 'https://example.test/c#part',
                 'http://example.test/c', 'http://127.0.0.2/c',
                 'https://other@evil.test/c') {
        eval { $credential->apply(make_request($url)) };
        ok($@, 'unsafe SAS target rejected');
    }
};

subtest 'bound SAS is confined to the service endpoint' => sub {
    my $credential = Azure::SDK::Core::Credential::Sas->new(token => 'sig=secret')
        ->bound_to('http://127.0.0.1:10000/devstoreaccount1');

    for my $url (
        'http://127.0.0.1:10001/devstoreaccount1/container',
        'http://127.0.0.1:10000/otheraccount/container',
        'http://example.test/devstoreaccount1/container',
    ) {
        my $request = make_request($url);
        eval { $credential->apply($request) };
        like($@, qr/does not belong|HTTPS outside loopback/, 'foreign target rejected');
        is($request->url, $url, 'rejection does not modify the request');
        unlike($@, qr/secret/, 'failure does not disclose the SAS');
    }
};

subtest 'pipeline retries reapply SAS without duplication or diagnostic disclosure' => sub {
    my $transport = SasRetryTransport->new;
    my @logs;
    my $options = Azure::SDK::Core::ClientOptions->new(
        credential => Azure::SDK::Core::Credential::Sas->new(token => 'sig=secret-signature')
            ->bound_to('https://example.test'),
        transport => $transport,
        logger => sub ($line) { push @logs, $line },
        max_retries => 1,
    );
    my $response = $options->build_pipeline->send(
        Azure::SDK::Core::Context->new,
        make_request('https://example.test/c?comp=list'),
    );

    is($response->status, 200, 'second attempt succeeds');
    is_deeply($transport->urls, [
        'https://example.test/c?comp=list&sig=secret-signature',
        'https://example.test/c?comp=list&sig=secret-signature',
    ], 'retry applies SAS once to each attempt');
    unlike(join('\n', @logs), qr/secret-signature/, 'diagnostics never include the signature');
};

subtest 'shared key signs and builds authorization header' => sub {
    my $key = encode_base64('super-secret-key', '');
    my $credential = Azure::SDK::Core::Credential::SharedKey->new(
        account_name => 'devstoreaccount1',
        account_key  => $key,
    );

    my $string_to_sign = "GET\n\n\n\n";
    my $expected = encode_base64(hmac_sha256($string_to_sign, decode_base64($key)), '');

    is($credential->sign($string_to_sign), $expected, 'sign matches HMAC-SHA256 base64');
    is(
        $credential->authorization_header($string_to_sign),
        "SharedKey devstoreaccount1:$expected",
        'authorization header formatted correctly',
    );

    eval { $credential->apply(make_request()); };
    like($@, qr/cannot canonicalize/, 'apply throws directing to service client');
};

subtest 'credentials advertise whether the pipeline can auto-apply them' => sub {
    my $static = Azure::SDK::Core::Credential::StaticToken->new(token => 'abc');
    my $sas    = Azure::SDK::Core::Credential::Sas->new(token => 'sv=2025&sig=xyz');
    my $shared = Azure::SDK::Core::Credential::SharedKey->new(
        account_name => 'devstoreaccount1',
        account_key  => encode_base64('super-secret-key', ''),
    );

    ok($static->applies_to_request, 'static token can be auto-applied');
    ok($sas->applies_to_request,    'sas can be auto-applied');
    ok(!$shared->applies_to_request, 'shared key is not auto-applied (needs service canonicalization)');
};

# CWE-522 (Option C): secrets are wrapped in Azure::SDK::Core::SecretString.
# The raw secret must not be reachable through a public reader and must not leak
# via stringification (interpolation, warn, log lines) or Data::Dumper.
subtest 'credentials no longer expose secrets through public readers' => sub {
    my $static = Azure::SDK::Core::Credential::StaticToken->new(token => 'topsecret-token');
    my $sas    = Azure::SDK::Core::Credential::Sas->new(token => 'sv=2025&sig=topsecret-sig');
    my $shared = Azure::SDK::Core::Credential::SharedKey->new(
        account_name => 'devstoreaccount1',
        account_key  => encode_base64('super-secret-key', ''),
    );

    ok(!$static->can('token'),       'StaticToken has no token reader');
    ok(!$sas->can('token'),          'Sas has no token reader');
    ok(!$shared->can('account_key'), 'SharedKey has no account_key reader');
    ok($shared->can('account_name'), 'SharedKey keeps the non-secret account_name reader');
    is($shared->account_name, 'devstoreaccount1', 'account_name is still readable');
};

subtest 'secrets do not leak via stringification or dumping' => sub {
    my $static = Azure::SDK::Core::Credential::StaticToken->new(token => 'topsecret-token');
    my $shared = Azure::SDK::Core::Credential::SharedKey->new(
        account_name => 'devstoreaccount1',
        account_key  => encode_base64('super-secret-key', ''),
    );

    unlike("$static", qr/topsecret-token/, 'stringified StaticToken hides the token');

    # Data::Dumper cannot introspect core class fields and warns while trying;
    # silence that expected noise so it does not clutter the test output.
    my ($static_dump, $shared_dump);
    {
        local $SIG{__WARN__} = sub {};
        $static_dump = Dumper($static);
        $shared_dump = Dumper($shared);
    }
    unlike($static_dump, qr/topsecret-token/, 'Dumper(StaticToken) hides the token');
    unlike($shared_dump, qr/super-secret-key/, 'Dumper(SharedKey) hides the account key');

    # The credential still authenticates correctly using the wrapped secret.
    my $request = make_request();
    $static->apply($request);
    is($request->header('authorization'), 'Bearer topsecret-token', 'wrapped token still authenticates');
};

done_testing();
