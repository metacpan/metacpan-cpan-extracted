use v5.36;
use feature 'class';
no warnings 'experimental::class';

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use MIME::Base64 qw(encode_base64);

use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Response;
use Azure::SDK::Storage::Tables;
use Azure::SDK::Storage::Tables::Entity;
use Azure::SDK::Storage::Tables::Transaction;

class BatchRecordingTransport {
    field $responses :param = [];
    field @seen;

    method send ($request) {
        push @seen, $request;
        return shift $responses->@*
            // Azure::SDK::Core::Response->new(status => 202);
    }

    method seen () { return [@seen]; }
}

my $connection_string = join ';',
    'TableEndpoint=http://127.0.0.1:10002/devstoreaccount1',
    'AccountName=devstoreaccount1',
    'AccountKey=' . encode_base64('batch-client-key', '');

sub batch_client ($transport) {
    return Azure::SDK::Storage::Tables->new(
        connection_string => $connection_string,
        options => Azure::SDK::Core::ClientOptions->new(
            diagnostics_enabled => 0,
            max_retries         => 0,
            transport           => $transport,
        ),
    );
}

sub entity ($row, %args) {
    return Azure::SDK::Storage::Tables::Entity->new(
        partition_key => $args{partition} // 'batch-partition',
        row_key       => $row,
        etag          => $args{etag},
        properties    => $args{properties} // { Name => "row-$row" },
    );
}

sub fixture ($name) {
    my $path = "$Bin/../fixtures/table/$name";
    open my $handle, '<:raw', $path
        or die "Unable to read Table fixture '$path': $!";
    my $body = do { local $/; <$handle> };
    close $handle or die "Unable to close Table fixture '$path': $!";
    return $body;
}

sub success_response () {
    my $body = <<'MIME';
--batchresponse_test
Content-Type: multipart/mixed; boundary=changesetresponse_test

--changesetresponse_test
Content-Type: application/http
Content-Transfer-Encoding: binary

HTTP/1.1 204 No Content
Content-ID: 1
ETag: W/"one"

--changesetresponse_test
Content-Type: application/http
Content-Transfer-Encoding: binary

HTTP/1.1 204 No Content
Content-ID: 2
ETag: W/"two"

--changesetresponse_test
Content-Type: application/http
Content-Transfer-Encoding: binary

HTTP/1.1 204 No Content
Content-ID: 3

--changesetresponse_test--
--batchresponse_test--
MIME
    $body =~ s/\\r/\r/g;
    $body =~ s/\\n/\n/g;
    return Azure::SDK::Core::Response->new(
        status  => 202,
        headers => { 'Content-Type' => 'multipart/mixed; boundary=batchresponse_test' },
        body    => $body,
    );
}

subtest 'submits one atomic multipart changeset and parses typed results' => sub {
    my $transport = BatchRecordingTransport->new(responses => [ success_response() ]);
    my $transaction = Azure::SDK::Storage::Tables::Transaction->new
        ->insert(entity('001'))
        ->replace(entity('002', etag => q{W/"old"}))
        ->delete(entity('003'), if_match => '*');
    my $result = batch_client($transport)->submit_transaction(
        'Phase4Table',
        $transaction,
    );
    my $request = $transport->seen->[0];

    isa_ok($result, 'Azure::SDK::Storage::Tables::TransactionResult');
    is($result->count, 3, 'one result per operation');
    is_deeply([ map { $_->status } $result->items->@* ], [204, 204, 204], 'inner statuses parsed');
    is($result->items->[0]->etag, q{W/"one"}, 'first ETag preserved');
    is($result->items->[1]->content_id, 2, 'content id parsed');

    is($request->method, 'POST', 'batch uses POST');
    is($request->url, 'http://127.0.0.1:10002/devstoreaccount1/$batch', 'batch targets account endpoint');
    like($request->header('content-type'), qr/\Amultipart\/mixed; boundary=batch_[a-f0-9]{32}\z/, 'batch boundary declared');
    is($request->header('content-length'), length($request->body), 'batch byte length set');
    unlike($request->body, qr/(?<!\r)\n/, 'batch uses CRLF exclusively');
    like($request->body, qr/POST http:\/\/127\.0\.0\.1:10002\/devstoreaccount1\/Phase4Table HTTP\/1\.1\r\n/, 'insert embedded request serialized');
    like($request->body, qr/PUT http:\/\/127\.0\.0\.1:10002\/devstoreaccount1\/Phase4Table\(PartitionKey='batch-partition',RowKey='002'\) HTTP\/1\.1/, 'replace embedded request serialized');
    like($request->body, qr/If-Match: W\/"old"/, 'replace ETag serialized');
    like($request->body, qr/DELETE .*RowKey='003'.*\r\nIf-Match: \*/s, 'delete condition serialized');
};

subtest 'promotes failed inner operation from accepted outer response' => sub {
    my $body = <<'MIME';
--batchresponse_error
Content-Type: multipart/mixed; boundary=changesetresponse_error

--changesetresponse_error
Content-Type: application/http
Content-Transfer-Encoding: binary

HTTP/1.1 409 Conflict
Content-ID: 2
Content-Type: application/json

{"odata.error":{"code":"EntityAlreadyExists","message":{"value":"1:The entity already exists."}}}
--changesetresponse_error--
--batchresponse_error--
MIME
    $body =~ s/\\r/\r/g;
    $body =~ s/\\n/\n/g;
    my $transport = BatchRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 202,
                headers => { 'Content-Type' => 'multipart/mixed; boundary=batchresponse_error' },
                body    => $body,
            ),
        ],
    );
    my $transaction = Azure::SDK::Storage::Tables::Transaction->new
        ->insert(entity('001'))
        ->insert(entity('002'));

    eval { batch_client($transport)->submit_transaction('Phase4Table', $transaction) };
    my $error = $@;
    isa_ok($error, 'Azure::SDK::Storage::Tables::TransactionError');
    isa_ok($error, 'Azure::SDK::Core::Error');
    is($error->status, 409, 'inner status preserved');
    is($error->code, 'EntityAlreadyExists', 'inner service code preserved');
    is($error->operation_index, 1, 'zero-based failing operation exposed');
};

subtest 'parses sanitized Aspire Azurite multipart fixtures' => sub {
    my $serializer = batch_client(BatchRecordingTransport->new)->serializer;
    my $result = $serializer->parse_transaction_response(
        fixture('transaction-success.mime'),
        'multipart/mixed; boundary=batchresponse_fixture',
        2,
    );
    is_deeply([map { $_->status } $result->items->@*], [204, 204], 'captured success statuses parsed');
    is_deeply([map { $_->etag } $result->items->@*], [q{W/"fixture-etag"}, q{W/"fixture-etag"}], 'captured ETags parsed');

    eval {
        $serializer->parse_transaction_response(
            fixture('transaction-error.mime'),
            'multipart/mixed; boundary=batchresponse_fixture',
            2,
        );
    };
    my $error = $@;
    isa_ok($error, 'Azure::SDK::Storage::Tables::TransactionError');
    is($error->code, 'EntityAlreadyExists', 'captured inner error parsed');
    is($error->operation_index, 1, 'captured operation index parsed');
};

subtest 'transaction rejects non-atomic shapes before transport' => sub {
    my $transport = BatchRecordingTransport->new;
    my $client = batch_client($transport);

    my @cases = (
        [ 'empty transaction', sub { $client->submit_transaction('Phase4Table', Azure::SDK::Storage::Tables::Transaction->new) }, qr/at least one operation/ ],
        [ 'different partition', sub { Azure::SDK::Storage::Tables::Transaction->new->insert(entity('001'))->insert(entity('002', partition => 'other')) }, qr/same partition/ ],
        [ 'duplicate row', sub { Azure::SDK::Storage::Tables::Transaction->new->insert(entity('001'))->merge(entity('001', etag => '*')) }, qr/only once/ ],
        [ 'missing replace ETag', sub { Azure::SDK::Storage::Tables::Transaction->new->replace(entity('001')) }, qr/if_match.*required/ ],
        [ 'missing delete ETag', sub { Azure::SDK::Storage::Tables::Transaction->new->delete(entity('001')) }, qr/if_match.*required/ ],
        [ 'more than 100', sub {
            my $transaction = Azure::SDK::Storage::Tables::Transaction->new;
            $transaction->insert(entity(sprintf '%03d', $_)) for 1 .. 101;
        }, qr/100 operations/ ],
        [ 'payload over 4 MiB', sub {
            my $transaction = Azure::SDK::Storage::Tables::Transaction->new;
            my %properties = map { ("Payload$_" => 'x' x 60_000) } 1 .. 15;
            $transaction->insert(entity(
                sprintf('%03d', $_),
                properties => \%properties,
            )) for 1 .. 5;
            $client->submit_transaction('Phase4Table', $transaction);
        }, qr/payload exceeds 4 MiB/ ],
    );

    for my $case (@cases) {
        my ($label, $action, $pattern) = $case->@*;
        eval { $action->() };
        like($@, $pattern, "rejects $label");
    }
    is(scalar $transport->seen->@*, 0, 'invalid transactions send no requests');
};

done_testing();