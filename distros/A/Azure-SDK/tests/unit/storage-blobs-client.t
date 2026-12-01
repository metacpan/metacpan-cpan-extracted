use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use MIME::Base64 qw(encode_base64);

use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Credential::Sas;
use Azure::SDK::Core::Response;
use Azure::SDK::Storage::Blobs;
use Azure::SDK::Storage::Blobs::BlobItem;

class BlobRecordingTransport {
    field $responses :param = [];
    field @seen;

    method send ($request) {
        push @seen, $request;
        return shift $responses->@*
            // Azure::SDK::Core::Response->new(status => 201);
    }

    method seen () { return [@seen]; }
}

my $key = encode_base64('super-secret-key', '');
my $connection_string = join ';',
    'BlobEndpoint=http://127.0.0.1:10000/devstoreaccount1',
    'AccountName=devstoreaccount1',
    "AccountKey=$key";

sub client_with ($transport) {
    return Azure::SDK::Storage::Blobs->new(
        connection_string => $connection_string,
        options => Azure::SDK::Core::ClientOptions->new(
            diagnostics_enabled => 0,
            max_retries         => 0,
            transport           => $transport,
        ),
    );
}

subtest 'create_container sends a signed request through Core' => sub {
    my $transport = BlobRecordingTransport->new;
    my $client    = client_with($transport);

    my $response = $client->create_container('phase3-files');
    my $seen     = $transport->seen->[0];

    is($response->status, 201, 'returns the successful response');
    is($seen->method, 'PUT', 'uses PUT');
    is(
        $seen->url,
        'http://127.0.0.1:10000/devstoreaccount1/phase3-files?restype=container',
        'uses the encoded container URI',
    );
    is($seen->header('x-ms-version'), '2025-11-05', 'uses the pinned service version');
    like(
        $seen->header('x-ms-date'),
        qr/\A[A-Z][a-z]{2}, \d{2} [A-Z][a-z]{2} \d{4} \d{2}:\d{2}:\d{2} GMT\z/,
        'adds an RFC 1123 service date',
    );
    like(
        $seen->header('authorization'),
        qr/\ASharedKey devstoreaccount1:[A-Za-z0-9+\/=]+\z/,
        'adds a Shared Key authorization header',
    );
};

subtest 'SAS inputs authenticate Blob requests without Shared Key' => sub {
    for my $input (
        {
            endpoint => 'http://127.0.0.1:10000/devstoreaccount1',
            credential => Azure::SDK::Core::Credential::Sas->new(token => 'sv=2025&sig=a%2Bb'),
        },
        { endpoint => 'http://127.0.0.1:10000/devstoreaccount1?sv=2025&sig=a%2Bb' },
        { connection_string =>
            'BlobEndpoint=http://127.0.0.1:10000/devstoreaccount1;SharedAccessSignature=sv=2025&sig=a%2Bb' },
    ) {
        my $transport = BlobRecordingTransport->new;
        my $client = Azure::SDK::Storage::Blobs->new(
            $input->%*,
            options => Azure::SDK::Core::ClientOptions->new(
                diagnostics_enabled => 0,
                max_retries => 0,
                transport => $transport,
            ),
        );
        $client->create_container('phase3-files');
        my $seen = $transport->seen->[0];
        is($seen->url,
            'http://127.0.0.1:10000/devstoreaccount1/phase3-files?restype=container&sv=2025&sig=a%2Bb',
            'preserves encoded SAS alongside the service query');
        is($seen->header('authorization'), undef, 'does not send a Shared Key header');
        is($seen->header('x-ms-version'), '2025-11-05', 'sets service version');
    }

    eval { Azure::SDK::Storage::Blobs->new(
        connection_string => $connection_string,
        endpoint => 'http://127.0.0.1:10000/devstoreaccount1?sig=x',
    ) };
    like($@, qr/cannot be combined/, 'ambiguous authentication rejected');
};

subtest 'if_not_exists suppresses only ContainerAlreadyExists' => sub {
    my $body = <<'XML';
<?xml version="1.0" encoding="utf-8"?>
<Error><Code>ContainerAlreadyExists</Code><Message>The container exists.</Message></Error>
XML
    my $transport = BlobRecordingTransport->new(
        responses => [ Azure::SDK::Core::Response->new(status => 409, body => $body) ],
    );

    my $result = client_with($transport)->create_container(
        'phase3-files',
        if_not_exists => 1,
    );

    is($result, undef, 'existing container is an idempotent no-op');
};

subtest 'create_container preserves non-idempotent failures' => sub {
    my $body = '<Error><Code>AuthorizationFailure</Code><Message>Denied.</Message></Error>';
    my $transport = BlobRecordingTransport->new(
        responses => [ Azure::SDK::Core::Response->new(status => 403, body => $body) ],
    );

    eval { client_with($transport)->create_container('phase3-files', if_not_exists => 1); };
    my $error = $@;

    ok(ref $error && $error->isa('Azure::SDK::Core::Error'), 'throws a Core error');
    is($error->code, 'AuthorizationFailure', 'preserves the Blob error code');
};

subtest 'container and blob deletes support idempotent absence' => sub {
    my $container_error = '<Error><Code>ContainerNotFound</Code><Message>Missing.</Message></Error>';
    my $blob_error = '<Error><Code>BlobNotFound</Code><Message>Missing.</Message></Error>';
    my $transport = BlobRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 404, body => $container_error),
            Azure::SDK::Core::Response->new(status => 404, body => $blob_error),
        ],
    );
    my $client = client_with($transport);

    is($client->delete_container('phase3-files', if_exists => 1), undef, 'missing container ignored');
    is($client->delete_blob('phase3-files', 'alpha.txt', if_exists => 1), undef, 'missing blob ignored');
    is($transport->seen->[0]->method, 'DELETE', 'container delete uses DELETE');
    is($transport->seen->[1]->method, 'DELETE', 'blob delete uses DELETE');
};

subtest 'upload_blob sends byte-preserving Block Blob request' => sub {
    my $transport = BlobRecordingTransport->new;
    my $client    = client_with($transport);
    my $payload   = "alpha\x00bytes\xff";

    $client->upload_blob(
        'phase3-files',
        'nested/blob name.bin',
        $payload,
        content_type => 'application/octet-stream',
        overwrite    => 0,
    );
    my $seen = $transport->seen->[0];

    is(
        $seen->url,
        'http://127.0.0.1:10000/devstoreaccount1/phase3-files/nested/blob%20name.bin',
        'blob path segments encoded independently',
    );
    is($seen->body, $payload, 'body bytes preserved');
    is($seen->header('content-length'), length($payload), 'content length set');
    is($seen->header('content-type'), 'application/octet-stream', 'content type set');
    is($seen->header('x-ms-blob-type'), 'BlockBlob', 'Block Blob type set');
    is($seen->header('if-none-match'), '*', 'non-overwrite condition set');
};

subtest 'download and properties expose response body and metadata' => sub {
    my $transport = BlobRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => {
                    etag               => '"0xABC"',
                    'content-length'   => 5,
                    'content-type'     => 'text/plain',
                    'last-modified'    => 'Thu, 01 Jan 1970 00:00:00 GMT',
                    'x-ms-request-id'  => 'request-1',
                },
                body => 'alpha',
            ),
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => { etag => '"0xABC"', 'content-length' => 5 },
            ),
        ],
    );
    my $client = client_with($transport);

    my $download = $client->download_blob('phase3-files', 'alpha.txt', if_match => '0xABC');
    my $properties = $client->get_blob_properties('phase3-files', 'alpha.txt');

    is($download->body, 'alpha', 'download body returned');
    is($download->header('etag'), '"0xABC"', 'download ETag returned');
    is($download->header('x-ms-request-id'), 'request-1', 'request id returned');
    is($transport->seen->[0]->header('if-match'), '"0xABC"', 'strong condition quoted');
    is($transport->seen->[1]->method, 'HEAD', 'properties use HEAD');
    is($properties->header('content-length'), 5, 'properties metadata returned');
};

subtest 'weak validators are rejected before transport' => sub {
    my $transport = BlobRecordingTransport->new;
    my $client    = client_with($transport);
    my $weak = Azure::SDK::Storage::Blobs::BlobItem->new(
        name => 'alpha.txt',
        etag => 'W/"0xABC"',
    );

    eval { $client->download_blob('phase3-files', 'alpha.txt', if_match => $weak); };

    like($@, qr/requires a strong ETag/, 'weak BlobItem rejected clearly');
    is(scalar $transport->seen->@*, 0, 'no request sent');
};

subtest 'conditional download treats an overwrite as a Core error' => sub {
    my $body = '<Error><Code>ConditionNotMet</Code><Message>The condition failed.</Message></Error>';
    my $transport = BlobRecordingTransport->new(
        responses => [ Azure::SDK::Core::Response->new(status => 412, body => $body) ],
    );

    eval {
        client_with($transport)->download_blob(
            'phase3-files',
            'alpha.txt',
            if_match => '0xABC',
        );
    };
    my $error = $@;

    ok(ref $error && $error->isa('Azure::SDK::Core::Error'), 'throws a Core error');
    is($error->status, 412, 'preserves the precondition status');
    is($error->code, 'ConditionNotMet', 'preserves the Blob condition code');
};

subtest 'list_blobs builds paging query and returns typed page' => sub {
    my $xml = <<'XML';
<?xml version="1.0" encoding="utf-8"?>
<EnumerationResults ContainerName="phase3-files">
  <Prefix>a</Prefix>
  <Blobs>
    <Blob><Name>alpha.txt</Name><Properties><Etag>0xABC</Etag><Content-Length>5</Content-Length></Properties></Blob>
  </Blobs>
  <NextMarker>next-token</NextMarker>
</EnumerationResults>
XML
    my $transport = BlobRecordingTransport->new(
        responses => [ Azure::SDK::Core::Response->new(status => 200, body => $xml) ],
    );

    my $page = client_with($transport)->list_blobs(
        'phase3-files',
        prefix      => 'a',
        marker      => 'previous token',
        max_results => 1,
    );

    isa_ok($page, 'Azure::SDK::Storage::Blobs::BlobPage');
    is($page->items->[0]->name, 'alpha.txt', 'listed item parsed');
    is($page->next_marker, 'next-token', 'continuation marker parsed');
    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:10000/devstoreaccount1/phase3-files?comp=list&marker=previous%20token&maxresults=1&prefix=a&restype=container',
        'paging query sorted and encoded',
    );
};

subtest 'list_blobs_pager fetches lazily and resumes from an opaque marker' => sub {
    my $first = <<'XML';
<EnumerationResults ContainerName="phase3-files"><Blobs>
  <Blob><Name>alpha.txt</Name><Properties><Etag>0xA</Etag></Properties></Blob>
</Blobs><NextMarker>next+/= marker</NextMarker></EnumerationResults>
XML
    my $second = <<'XML';
<EnumerationResults ContainerName="phase3-files"><Blobs>
  <Blob><Name>beta.txt</Name><Properties><Etag>0xB</Etag></Properties></Blob>
</Blobs><NextMarker/></EnumerationResults>
XML
    my $transport = BlobRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 200, body => $first),
            Azure::SDK::Core::Response->new(status => 200, body => $second),
        ],
    );
    my $pager = client_with($transport)->list_blobs_pager(
        'phase3-files',
        marker      => 'saved token',
        prefix      => 'a',
        max_results => 1,
    );

    is(scalar $transport->seen->@*, 0, 'constructing pager sends no request');
    is($pager->continuation_token, 'saved token', 'resume marker exposed');
    is($pager->next_item->name, 'alpha.txt', 'first resumed item returned');
    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:10000/devstoreaccount1/phase3-files?comp=list&marker=saved%20token&maxresults=1&prefix=a&restype=container',
        'resume marker and page options sent on first request',
    );
    is($pager->next_item->name, 'beta.txt', 'item traversal fetches next page');
    like(
        $transport->seen->[1]->url,
        qr/[?&]marker=next%2B%2F%3D%20marker(?:&|\z)/,
        'service marker passed opaquely to next request',
    );
    is($pager->next_item, undef, 'pager reports item exhaustion');
    is(scalar $transport->seen->@*, 2, 'one request sent per consumed page');
};

subtest 'list_all_blobs follows opaque markers and returns every item' => sub {
    my $first = <<'XML';
<EnumerationResults ContainerName="phase3-files"><Blobs>
  <Blob><Name>alpha.txt</Name><Properties><Etag>0xA</Etag></Properties></Blob>
</Blobs><NextMarker>opaque+/= marker</NextMarker></EnumerationResults>
XML
    my $second = <<'XML';
<EnumerationResults ContainerName="phase3-files"><Blobs>
  <Blob><Name>beta.txt</Name><Properties><Etag>0xB</Etag></Properties></Blob>
</Blobs><NextMarker/></EnumerationResults>
XML
    my $transport = BlobRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 200, body => $first),
            Azure::SDK::Core::Response->new(status => 200, body => $second),
        ],
    );

    my $items = client_with($transport)->list_all_blobs(
        'phase3-files',
        prefix      => 'a',
        max_results => 1,
    );

    is_deeply([ map { $_->name } $items->@* ], [qw(alpha.txt beta.txt)], 'all pages combined');
    is(scalar $transport->seen->@*, 2, 'one request sent per page');
    like(
        $transport->seen->[1]->url,
        qr/[?&]marker=opaque%2B%2F%3D%20marker(?:&|\z)/,
        'opaque continuation marker encoded without interpretation',
    );
};

subtest 'list_all_blobs rejects a repeated continuation marker' => sub {
    my $page = <<'XML';
<EnumerationResults ContainerName="phase3-files"><Blobs/><NextMarker>same</NextMarker></EnumerationResults>
XML
    my $transport = BlobRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 200, body => $page),
            Azure::SDK::Core::Response->new(status => 200, body => $page),
        ],
    );

    eval { client_with($transport)->list_all_blobs('phase3-files'); };

    like($@, qr/repeated continuation marker/, 'marker cycle fails clearly');
    is(scalar $transport->seen->@*, 2, 'cycle stopped after repeated response');
};

done_testing();