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
use Azure::SDK::Storage::Tables;

class TableRecordingTransport {
    field $responses :param = [];
    field @seen;

    method send ($request) {
        push @seen, $request;
        return shift $responses->@*
            // Azure::SDK::Core::Response->new(status => 204);
    }

    method seen () { return [@seen]; }
}

my $account_key = encode_base64('table-client-key', '');
my $connection_string = join ';',
    'TableEndpoint=http://127.0.0.1:10002/devstoreaccount1',
    'AccountName=devstoreaccount1',
    "AccountKey=$account_key";

sub client_with ($transport) {
    return Azure::SDK::Storage::Tables->new(
        connection_string => $connection_string,
        options => Azure::SDK::Core::ClientOptions->new(
            diagnostics_enabled => 0,
            max_retries         => 0,
            transport           => $transport,
        ),
    );
}

subtest 'creates a signed table with JSON and OData headers' => sub {
    my $transport = TableRecordingTransport->new;
    my $response = client_with($transport)->create_table('Phase4Table');
    my $request = $transport->seen->[0];

    is($response->status, 204, 'successful response returned');
    is($request->method, 'POST', 'create uses POST');
    is(
        $request->url,
        'http://127.0.0.1:10002/devstoreaccount1/Tables',
        'create targets Tables collection',
    );
    like($request->body, qr/Phase4Table/, 'table name serialized');
    is($request->header('content-type'), 'application/json', 'JSON content type set');
    is($request->header('accept'), 'application/json;odata=nometadata', 'JSON response requested');
    is($request->header('prefer'), 'return-no-content', 'response echo disabled');
    is($request->header('dataserviceversion'), '3.0;NetFx', 'OData version set');
    is($request->header('maxdataserviceversion'), '3.0;NetFx', 'maximum OData version set');
    is($request->header('content-length'), length($request->body), 'byte length set');
    is($request->header('x-ms-version'), '2025-11-05', 'service version pinned');
    like(
        $request->header('authorization'),
        qr/\ASharedKey devstoreaccount1:[A-Za-z0-9+\/=]+\z/,
        'request signed',
    );
};

subtest 'SAS inputs authenticate Table requests without Shared Key' => sub {
    for my $input (
        {
            endpoint => 'http://127.0.0.1:10002/devstoreaccount1',
            credential => Azure::SDK::Core::Credential::Sas->new(token => 'sv=2025&sig=a%2Bb'),
        },
        { endpoint => 'http://127.0.0.1:10002/devstoreaccount1?sv=2025&sig=a%2Bb' },
        { connection_string =>
            'TableEndpoint=http://127.0.0.1:10002/devstoreaccount1;SharedAccessSignature=sv=2025&sig=a%2Bb' },
    ) {
        my $transport = TableRecordingTransport->new;
        my $client = Azure::SDK::Storage::Tables->new(
            $input->%*,
            options => Azure::SDK::Core::ClientOptions->new(
                diagnostics_enabled => 0,
                max_retries => 0,
                transport => $transport,
            ),
        );
        $client->create_table('Phase4Table');
        my $seen = $transport->seen->[0];
        is($seen->url,
            'http://127.0.0.1:10002/devstoreaccount1/Tables?sv=2025&sig=a%2Bb',
            'preserves the encoded SAS');
        is($seen->header('authorization'), undef, 'does not send a Shared Key header');
        is($seen->header('x-ms-version'), '2025-11-05', 'sets service version');
    }
    eval { Azure::SDK::Storage::Tables->new(
        connection_string => $connection_string,
        endpoint => 'http://127.0.0.1:10002/devstoreaccount1?sig=x',
    ) };
    like($@, qr/cannot be combined/, 'ambiguous authentication rejected');
};

subtest 'table lifecycle suppresses only requested conflict or absence' => sub {
    my $exists = '<Error><Code>TableAlreadyExists</Code><Message>Exists.</Message></Error>';
    my $missing = '<Error><Code>TableNotFound</Code><Message>Missing.</Message></Error>';
    my $azurite_missing = '{"odata.error":{"code":"ResourceNotFound","message":{"value":"Missing."}}}';
    my $transport = TableRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 409, body => $exists),
            Azure::SDK::Core::Response->new(status => 404, body => $missing),
            Azure::SDK::Core::Response->new(status => 404, body => $azurite_missing),
        ],
    );
    my $client = client_with($transport);

    is($client->create_table('Phase4Table', if_not_exists => 1), undef, 'existing table ignored');
    is($client->delete_table('Phase4Table', if_exists => 1), undef, 'missing table ignored');
    is(
        $client->delete_table('Phase4Table', if_exists => 1),
        undef,
        'Azurite missing table ignored',
    );
    is($transport->seen->[1]->method, 'DELETE', 'delete uses DELETE');
    is($transport->seen->[1]->header('content-type'), 'application/json',
        'delete includes the Azure Table contract content type');
    is(
        $transport->seen->[1]->url,
        "http://127.0.0.1:10002/devstoreaccount1/Tables('Phase4Table')",
        'delete targets OData table resource',
    );

    my $denied = '<Error><Code>AuthorizationFailure</Code><Message>Denied.</Message></Error>';
    my $failing = TableRecordingTransport->new(
        responses => [ Azure::SDK::Core::Response->new(status => 403, body => $denied) ],
    );
    eval { client_with($failing)->delete_table('Phase4Table', if_exists => 1) };
    my $error = $@;
    isa_ok($error, 'Azure::SDK::Core::Error');
    is($error->code, 'AuthorizationFailure', 'unrelated service error preserved');
};

subtest 'lists typed table pages and resumes lazily' => sub {
    my $transport = TableRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => { 'x-ms-continuation-NextTableName' => 'opaque+/= next' },
                body    => '{"value":[{"TableName":"Phase4Alpha"}]}',
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"value":[{"TableName":"Phase4Beta"}]}',
            ),
        ],
    );
    my $pager = client_with($transport)->list_tables_pager(
        next_table_name => 'saved marker',
        filter          => "TableName ge 'Phase4'",
        max_results     => 1,
    );

    is(scalar $transport->seen->@*, 0, 'pager construction is lazy');
    is($pager->next_item->name, 'Phase4Alpha', 'first table returned');
    is(
        $transport->seen->[0]->url,
        'http://127.0.0.1:10002/devstoreaccount1/Tables?%24filter=TableName%20ge%20%27Phase4%27&%24top=1&NextTableName=saved%20marker',
        'query and saved continuation encoded',
    );
    is($pager->continuation_token, 'opaque+/= next', 'service continuation exposed');
    is($pager->next_item->name, 'Phase4Beta', 'continuation page fetched');
    like(
        $transport->seen->[1]->url,
        qr/NextTableName=opaque%2B%2F%3D%20next/,
        'opaque continuation round-tripped',
    );
    is($pager->next_item, undef, 'pager exhausts');
    is(scalar $transport->seen->@*, 2, 'one request per page');
};

subtest 'list_all_tables eagerly combines pages' => sub {
    my $transport = TableRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => { 'x-ms-continuation-nexttablename' => 'next' },
                body    => '{"value":[{"TableName":"Phase4Alpha"}]}',
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"value":[{"TableName":"Phase4Beta"}]}',
            ),
        ],
    );

    my $items = client_with($transport)->list_all_tables(max_results => 1);
    is_deeply(
        [ map { $_->name } $items->@* ],
        [qw(Phase4Alpha Phase4Beta)],
        'all pages combined',
    );
    is(scalar $transport->seen->@*, 2, 'eager helper consumes both pages');
};

subtest 'rejects invalid lifecycle options before transport' => sub {
    my $transport = TableRecordingTransport->new;
    my $client = client_with($transport);
    my @cases = (
        [ 'unknown create option', sub { $client->create_table('Phase4Table', surprise => 1) }, qr/Unknown Table operation option/ ],
        [ 'invalid table name', sub { $client->create_table('has-hyphen') }, qr/Table name must be/ ],
        [ 'zero page size', sub { $client->list_tables(max_results => 0) }, qr/max_results must be between 1 and 1000/ ],
        [ 'large page size', sub { $client->list_tables(max_results => 1001) }, qr/max_results must be between 1 and 1000/ ],
        [ 'reference filter', sub { $client->list_tables(filter => []) }, qr/filter must be a scalar/ ],
        [ 'control in filter', sub { $client->list_tables(filter => "x\n") }, qr/must not contain control characters/ ],
    );

    for my $case (@cases) {
        my ($label, $action, $pattern) = $case->@*;
        eval { $action->() };
        like($@, $pattern, "rejects $label");
    }
    is(scalar $transport->seen->@*, 0, 'invalid calls send no requests');
};

done_testing();