use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;

use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;
use Azure::SDK::Core::Context;
use Azure::SDK::Core::Credential::SharedKey;
use Azure::SDK::Core::Credential::StaticToken;
use MIME::Base64 qw(encode_base64);

# NOTE: this file intentionally does NOT `use Azure::SDK`, so the version-wiring
# test below can observe whether ClientOptions makes the SDK version available on
# its own.

class RecordingTransport {
    field $seen :reader = undef;

    method send ($request) {
        $seen = {
            authorization => $request->header('authorization'),
            user_agent    => $request->header('user-agent'),
        };
        return Azure::SDK::Core::Response->new(status => 200);
    }
}

subtest 'build_pipeline applies telemetry and auto-applies a token credential' => sub {
    my $transport = RecordingTransport->new;
    my $options = Azure::SDK::Core::ClientOptions->new(
        diagnostics_enabled => 0,
        user_agent          => 'azure-sdk-perl/test',
        transport           => $transport,
        credential          => Azure::SDK::Core::Credential::StaticToken->new(token => 'tok'),
    );

    $options->build_pipeline->send(
        Azure::SDK::Core::Context->new,
        Azure::SDK::Core::Request->new(method => 'GET', url => 'https://example.test/x'),
    );

    is($transport->seen->{user_agent},    'azure-sdk-perl/test', 'telemetry user-agent applied');
    is($transport->seen->{authorization}, 'Bearer tok',          'token credential auto-applied');
};

subtest 'a shared-key credential is not auto-applied by the default pipeline' => sub {
    # Protects the item 7 contract: a credential that cannot authenticate a
    # request on its own (SharedKey needs service-specific canonicalization)
    # must not be wired into the pipeline, so its apply() is never called.
    my $transport = RecordingTransport->new;
    my $options = Azure::SDK::Core::ClientOptions->new(
        diagnostics_enabled => 0,
        transport           => $transport,
        credential          => Azure::SDK::Core::Credential::SharedKey->new(
            account_name => 'devstoreaccount1',
            account_key  => encode_base64('super-secret-key', ''),
        ),
    );

    my $ok = eval {
        $options->build_pipeline->send(
            Azure::SDK::Core::Context->new,
            Azure::SDK::Core::Request->new(method => 'GET', url => 'https://example.test/x'),
        );
        1;
    };

    ok($ok, 'pipeline runs without invoking SharedKey->apply');
    is($transport->seen->{authorization}, undef, 'no Authorization header added for shared key');
};

# Item 4: the default user-agent reflects the real SDK version. ClientOptions
# loads Azure::SDK, so $Azure::SDK::VERSION is defined wherever the UA is built
# instead of silently falling back to a hard-coded '0.001'.
{
    ok(defined $Azure::SDK::VERSION, 'SDK version is defined after loading ClientOptions');

    my $ua = Azure::SDK::Core::ClientOptions->new->user_agent;
    is(
        $ua,
        'azure-sdk-perl/' . ($Azure::SDK::VERSION // 'UNDEF'),
        'default user-agent reflects the loaded SDK version',
    );
}

subtest 'default transport receives the configured response byte cap' => sub {
    my $options = Azure::SDK::Core::ClientOptions->new(max_response_bytes => 123);

    isa_ok($options->transport, 'Azure::SDK::Core::Transport::Default');
    is($options->max_response_bytes, 123, 'client option exposes the configured cap');
    is($options->transport->max_response_bytes, 123, 'default transport is created with the cap');
};

done_testing();
