use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;

use Azure::SDK::Core;
use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Error;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Response;

# Transport that returns full Response objects with optional body/headers.
class BodyMockTransport {
    field $responses :param = [];

    method send ($request) {
        my $r = shift @{$responses} // { status => 200 };
        return Azure::SDK::Core::Response->new(
            status  => $r->{status},
            headers => $r->{headers} // {},
            body    => $r->{body},
        );
    }
}

# Records the request as seen by the transport at the end of the pipeline.
class RecordingTransport {
    field $seen :reader = undef;
    field $responses :param = [];

    method send ($request) {
        $seen = {
            user_agent => $request->header('user-agent'),
            request_id => $request->header('x-ms-client-request-id'),
        };
        my $status = shift @{$responses} // 200;
        return Azure::SDK::Core::Response->new(status => $status);
    }
}

subtest 'core composes a working pipeline' => sub {
    my $transport = RecordingTransport->new;

    my $options = Azure::SDK::Core::ClientOptions->new(
        diagnostics_enabled => 0,
        user_agent          => 'azure-sdk-perl/test',
        transport           => $transport,
    );

    my $core = Azure::SDK::Core->new(
        endpoint => 'https://example.test',
        options  => $options,
    );

    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => $core->endpoint . '/resource',
    );

    my $response = $core->send($request);

    is($response->status, 200, 'pipeline returned success');
    is($transport->seen->{user_agent}, 'azure-sdk-perl/test', 'telemetry policy applied user-agent');
    like($transport->seen->{request_id}, qr/\A[0-9a-f-]{36}\z/, 'diagnostics policy applied request id');
};

subtest 'core preserves legacy accessors' => sub {
    my $core = Azure::SDK::Core->new(endpoint => 'https://example.test');

    is($core->endpoint, 'https://example.test', 'endpoint accessor');
    ok($core->diagnostics_enabled, 'diagnostics enabled by default');
    ok(length $core->api_version, 'api_version has a default');
    is_deeply(
        [ sort keys $core->as_hashref->%* ],
        [ sort qw(endpoint api_version diagnostics_enabled) ],
        'as_hashref keeps its shape',
    );
};

subtest 'core rejects a non-request argument' => sub {
    my $core = Azure::SDK::Core->new(endpoint => 'https://example.test');
    eval { $core->send({ not => 'a request' }); };
    like($@, qr/requires an Azure::SDK::Core::Request/, 'send validates its argument');
};

subtest 'send throws Azure::SDK::Core::Error for non-success responses' => sub {
    my $transport = BodyMockTransport->new(responses => [
        { status => 404 },
    ]);

    my $core = Azure::SDK::Core->new(
        endpoint => 'https://example.test',
        options  => Azure::SDK::Core::ClientOptions->new(
            transport           => $transport,
            diagnostics_enabled => 0,
        ),
    );

    my $request = Azure::SDK::Core::Request->new(method => 'GET', url => 'https://example.test/res');

    eval { $core->send($request); };
    my $err = $@;
    ok(ref $err && $err->isa('Azure::SDK::Core::Error'), 'throws Azure::SDK::Core::Error');
    is($err->status, 404, 'error captures HTTP status');
    like($err->message, qr/404/, 'message includes status code');
};

subtest 'send parses JSON error envelope from response body' => sub {
    my $body = '{"error":{"code":"BlobNotFound","message":"The blob does not exist."}}';

    my $transport = BodyMockTransport->new(responses => [
        { status => 404, headers => { 'content-type' => 'application/json' }, body => $body },
    ]);

    my $core = Azure::SDK::Core->new(
        endpoint => 'https://example.test',
        options  => Azure::SDK::Core::ClientOptions->new(
            transport           => $transport,
            diagnostics_enabled => 0,
        ),
    );

    my $request = Azure::SDK::Core::Request->new(method => 'GET', url => 'https://example.test/res');

    eval { $core->send($request); };
    my $err = $@;
    ok(ref $err && $err->isa('Azure::SDK::Core::Error'), 'throws Azure::SDK::Core::Error');
    is($err->status,  404,            'status captured');
    is($err->code,    'BlobNotFound', 'code parsed from error envelope');
    is($err->message, 'The blob does not exist.', 'message parsed from error envelope');
};

subtest 'send parses App Configuration problem details' => sub {
    my $body = '{"type":"https://azconfig.io/errors/invalid-argument",'
        . '"title":"Invalid request parameter label",'
        . '"name":"label","detail":"label(2): Invalid character","status":422}';
    my $transport = BodyMockTransport->new(responses => [
        {
            status  => 400,
            headers => { 'content-type' => 'application/problem+json' },
            body    => $body,
        },
    ]);
    my $core = Azure::SDK::Core->new(
        endpoint => 'https://example.test',
        options  => Azure::SDK::Core::ClientOptions->new(
            transport           => $transport,
            diagnostics_enabled => 0,
        ),
    );
    my $request = Azure::SDK::Core::Request->new(
        method => 'GET',
        url    => 'https://example.test/kv?label=bad',
    );

    eval { $core->send($request); };
    my $err = $@;

    isa_ok($err, 'Azure::SDK::Core::Error');
    is($err->status, 400, 'HTTP status remains authoritative');
    is(
        $err->code,
        'https://azconfig.io/errors/invalid-argument',
        'problem type retained as the error code',
    );
    is(
        $err->message,
        'Invalid request parameter label: label(2): Invalid character',
        'problem title and detail retained in the error message',
    );
};

subtest 'send parses OData JSON error envelope from Table Storage' => sub {
    my $body = '{"odata.error":{"code":"TableAlreadyExists","message":{"lang":"en-US","value":"The table already exists."}}}';

    my $transport = BodyMockTransport->new(responses => [
        { status => 409, headers => { 'content-type' => 'application/json' }, body => $body },
    ]);
    my $core = Azure::SDK::Core->new(
        endpoint => 'https://example.test',
        options  => Azure::SDK::Core::ClientOptions->new(
            transport           => $transport,
            diagnostics_enabled => 0,
        ),
    );
    my $request = Azure::SDK::Core::Request->new(
        method => 'POST',
        url    => 'https://example.test/Tables',
    );

    eval { $core->send($request); };
    my $err = $@;
    isa_ok($err, 'Azure::SDK::Core::Error');
    is($err->status, 409, 'status captured');
    is($err->code, 'TableAlreadyExists', 'OData error code parsed');
    is($err->message, 'The table already exists.', 'nested OData message parsed');
};

subtest 'send parses Blob XML error envelope from response body' => sub {
    my $body = <<'XML';
<?xml version="1.0" encoding="utf-8"?>
<Error>
  <Code>BlobNotFound</Code>
    <Message>The specified blob does not exist&#x2E;
RequestId:abc
Time:2026-06-29T00:00:00.0000000Z</Message>
</Error>
XML
    my $body_with_dtd = <<'XML';
<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE Error [<!ENTITY injected "ForgedCode">]>
<Error>
  <Code>&injected;</Code>
  <Message>untrusted</Message>
</Error>
XML

    my $transport = BodyMockTransport->new(responses => [
        { status => 404, headers => { 'content-type' => 'application/xml' }, body => $body },
        { status => 400, headers => { 'content-type' => 'application/xml' }, body => $body_with_dtd },
    ]);

    my $core = Azure::SDK::Core->new(
        endpoint => 'https://example.test',
        options  => Azure::SDK::Core::ClientOptions->new(
            transport           => $transport,
            diagnostics_enabled => 0,
        ),
    );

    my $request = Azure::SDK::Core::Request->new(method => 'GET', url => 'https://example.test/res');

    eval { $core->send($request); };
    my $err = $@;
    ok(ref $err && $err->isa('Azure::SDK::Core::Error'), 'throws Azure::SDK::Core::Error');
    is($err->status, 404, 'status captured');
    is($err->code, 'BlobNotFound', 'code parsed from XML error envelope');
    like(
        $err->message,
        qr/The specified blob does not exist\./,
        'numeric XML entities are decoded in the error message',
    );

    eval { $core->send($request); };
    $err = $@;
    ok(ref $err && $err->isa('Azure::SDK::Core::Error'), 'DTD response still becomes an SDK error');
    is($err->status, 400, 'DTD response preserves HTTP status');
    is($err->code, undef, 'DTD entity is not trusted as an error code');
    is($err->message, 'HTTP 400 error', 'DTD envelope falls back to the HTTP status');
};

done_testing();
