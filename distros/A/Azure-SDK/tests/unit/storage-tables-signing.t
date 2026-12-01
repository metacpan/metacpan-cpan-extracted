use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use MIME::Base64 qw(encode_base64);

use Azure::SDK::Core::Context;
use Azure::SDK::Core::Credential::SharedKey;
use Azure::SDK::Core::Pipeline;
use Azure::SDK::Core::Policy::Retry;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;
use Azure::SDK::Storage::Tables::SharedKey;

class TableRetrySigningTransport {
    field $attempt = 0;
    field @seen;

    method send ($request) {
        push @seen, {
            authorization => $request->header('authorization'),
            date          => $request->header('x-ms-date'),
        };
        $attempt++;
        return Azure::SDK::Core::Response->new(status => $attempt == 1 ? 500 : 204);
    }

    method seen () { return [@seen]; }
}

my $credential = Azure::SDK::Core::Credential::SharedKey->new(
    account_name => 'devstoreaccount1',
    account_key  => encode_base64('table-signing-key', ''),
);

subtest 'uses the Table Shared Key canonical string' => sub {
    my $policy = Azure::SDK::Storage::Tables::SharedKey->new(
        credential => $credential,
    );
    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'http://127.0.0.1:10002/devstoreaccount1/Phase4Table()'
            . '?%24filter=PartitionKey%20eq%20%27north%27&NextPartitionKey=opaque',
        headers => {
            'Content-Type' => 'application/json',
            'x-ms-date'    => 'Thu, 01 Jan 1970 00:00:00 GMT',
            'x-ms-version' => '2025-11-05',
        },
    );
    my $expected = "GET\n\napplication/json\n"
        . "Thu, 01 Jan 1970 00:00:00 GMT\n"
        . '/devstoreaccount1/devstoreaccount1/Phase4Table()';

    is($policy->string_to_sign($request), $expected, 'Table canonical string is byte-exact');
};

subtest 'includes only comp query in the Table canonical resource' => sub {
    my $policy = Azure::SDK::Storage::Tables::SharedKey->new(
        credential => $credential,
    );
    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'http://127.0.0.1:10002/devstoreaccount1/Tables?timeout=20&comp=metadata',
        headers => { 'x-ms-date' => 'Thu, 01 Jan 1970 00:00:00 GMT' },
    );

    is(
        $policy->string_to_sign($request),
        "GET\n\n\nThu, 01 Jan 1970 00:00:00 GMT\n"
            . '/devstoreaccount1/devstoreaccount1/Tables?comp=metadata',
        'comp retained and unrelated query excluded',
    );
};

subtest 'applies Table date version and authorization' => sub {
    my $policy = Azure::SDK::Storage::Tables::SharedKey->new(
        credential => $credential,
        clock      => sub { 0 },
    );
    my $request = Azure::SDK::Core::Request->new(
        method => 'POST',
        url    => 'http://127.0.0.1:10002/devstoreaccount1/Tables',
        headers => { 'Content-Type' => 'application/json' },
        body    => '{"TableName":"Phase4Table"}',
    );
    my $seen;

    my $response = $policy->send(
        Azure::SDK::Core::Context->new,
        $request,
        sub ($context, $signed) {
            $seen = $signed;
            return Azure::SDK::Core::Response->new(status => 204);
        },
    );

    is($response->status, 204, 'next response returned');
    is($seen->header('x-ms-date'), 'Thu, 01 Jan 1970 00:00:00 GMT', 'date applied');
    is($seen->header('x-ms-version'), '2025-11-05', 'version applied');
    is(
        $seen->header('authorization'),
        $credential->authorization_header($policy->string_to_sign($seen)),
        'authorization signs final Table request',
    );
};

subtest 're-signs each retry attempt' => sub {
    my @times = (0, 1);
    my $signer = Azure::SDK::Storage::Tables::SharedKey->new(
        credential => $credential,
        clock      => sub { shift @times },
    );
    my $transport = TableRetrySigningTransport->new;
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
            method => 'DELETE',
            url    => "http://127.0.0.1:10002/devstoreaccount1/Tables('Phase4Table')",
        ),
    );
    my $seen = $transport->seen;

    is($response->status, 204, 'retry returns success');
    is(scalar $seen->@*, 2, 'transport invoked twice');
    isnt($seen->[0]{date}, $seen->[1]{date}, 'date refreshed');
    isnt($seen->[0]{authorization}, $seen->[1]{authorization}, 'signature refreshed');
};

done_testing();