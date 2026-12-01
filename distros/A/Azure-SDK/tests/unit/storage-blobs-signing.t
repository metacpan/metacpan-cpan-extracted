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
use Azure::SDK::Storage::Blobs::SharedKey;

class RetrySigningTransport {
    field $attempt = 0;
    field @seen;

    method send ($request) {
        push @seen, {
            authorization => $request->header('authorization'),
            date          => $request->header('x-ms-date'),
        };
        $attempt++;
        return Azure::SDK::Core::Response->new(status => $attempt == 1 ? 500 : 200);
    }

    method seen () { return [@seen]; }
}

my $credential = Azure::SDK::Core::Credential::SharedKey->new(
    account_name => 'devstoreaccount1',
    account_key  => encode_base64('super-secret-key', ''),
);

my $policy = Azure::SDK::Storage::Blobs::SharedKey->new(
    credential => $credential,
    clock      => sub { 0 },
);

subtest 'matches the published Azure Shared Key canonical string fixture' => sub {
    my $documented_credential = Azure::SDK::Core::Credential::SharedKey->new(
        account_name => 'myaccount',
        account_key  => encode_base64('fixture-key', ''),
    );
    my $documented_policy = Azure::SDK::Storage::Blobs::SharedKey->new(
        credential => $documented_credential,
    );
    my $request = Azure::SDK::Core::Request->new(
        method  => 'GET',
        url     => 'http://myaccount.blob.core.windows.net/mycontainer'
            . '?restype=container&comp=metadata&timeout=20',
        headers => {
            'x-ms-date'    => 'Fri, 26 Jun 2015 23:39:12 GMT',
            'x-ms-version' => '2015-02-21',
        },
    );
    my $expected = "GET\n\n\n\n\n\n\n\n\n\n\n\n"
        . "x-ms-date:Fri, 26 Jun 2015 23:39:12 GMT\n"
        . "x-ms-version:2015-02-21\n"
        . "/myaccount/mycontainer\n"
        . "comp:metadata\nrestype:container\ntimeout:20";

    is(
        $documented_policy->string_to_sign($request),
        $expected,
        'canonical string matches the Microsoft Learn fixture',
    );
};

subtest 'canonicalizes the encoded path and decoded sorted query' => sub {
    my $request = Azure::SDK::Core::Request->new(
        method  => 'GET',
        url     => 'http://127.0.0.1:10000/devstoreaccount1/c/%C3%A5.txt?restype=container&comp=list',
        headers => {
            'x-ms-date'    => 'Thu, 01 Jan 1970 00:00:00 GMT',
            'x-ms-version' => '2025-11-05',
        },
    );

    my $expected = "GET\n\n\n\n\n\n\n\n\n\n\n\n"
        . "x-ms-date:Thu, 01 Jan 1970 00:00:00 GMT\n"
        . "x-ms-version:2025-11-05\n"
        . "/devstoreaccount1/devstoreaccount1/c/%C3%A5.txt\n"
        . "comp:list\nrestype:container";

    is($policy->string_to_sign($request), $expected, 'canonical string matches Blob rules');
};

subtest 'canonicalizes a UTF-8 continuation marker as decoded octets once' => sub {
    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'http://127.0.0.1:10000/devstoreaccount1/phase3-files'
            . '?comp=list&marker=client%2Fnested%20name%2F%E6%96%91%E9%BB%9E.txt'
            . '&maxresults=1&prefix=client%2F&restype=container',
    );
    my $marker = "client/nested name/\x{6591}\x{9ede}.txt";
    utf8::encode($marker);

    like(
        $policy->string_to_sign($request),
        qr/\nmarker:\Q$marker\E\nmaxresults:1\n/,
        'marker contributes one UTF-8 encoding to the signature',
    );
};

subtest 'applies date, version, and authorization before transport' => sub {
    my $request = Azure::SDK::Core::Request->new(
        method => 'PUT',
        url    => 'http://127.0.0.1:10000/devstoreaccount1/phase3-files?restype=container',
    );
    my $seen;

    my $response = $policy->send(
        Azure::SDK::Core::Context->new,
        $request,
        sub ($context, $signed) {
            $seen = $signed;
            return Azure::SDK::Core::Response->new(status => 201);
        },
    );

    is($response->status, 201, 'next handler response returned');
    is($seen->header('x-ms-date'), 'Thu, 01 Jan 1970 00:00:00 GMT', 'date applied');
    is($seen->header('x-ms-version'), '2025-11-05', 'service version applied');
    is(
        $seen->header('authorization'),
        $credential->authorization_header( $policy->string_to_sign($seen) ),
        'authorization signs the final request',
    );
};

subtest 're-signs the request on every retry attempt' => sub {
    my @times = (0, 1);
    my $signer = Azure::SDK::Storage::Blobs::SharedKey->new(
        credential => $credential,
        clock      => sub { shift @times },
    );
    my $transport = RetrySigningTransport->new;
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
    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'http://127.0.0.1:10000/devstoreaccount1/phase3-files/alpha.txt',
    );

    my $response = $pipeline->send(Azure::SDK::Core::Context->new, $request);
    my $seen = $transport->seen;

    is($response->status, 200, 'retry returns the successful response');
    is(scalar $seen->@*, 2, 'transport called twice');
    isnt($seen->[0]{date}, $seen->[1]{date}, 'service date refreshed');
    isnt($seen->[0]{authorization}, $seen->[1]{authorization}, 'authorization recalculated');
};

done_testing();