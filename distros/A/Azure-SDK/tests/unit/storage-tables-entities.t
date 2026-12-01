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
use Azure::SDK::Storage::Tables::EntityProperty;
use Azure::SDK::Storage::Tables::Filter;

class EntityRecordingTransport {
    field $responses :param = [];
    field @seen;

    method send ($request) {
        push @seen, $request;
        return shift $responses->@*
            // Azure::SDK::Core::Response->new(status => 204);
    }

    method seen () { return [@seen]; }
}

my $connection_string = join ';',
    'TableEndpoint=http://127.0.0.1:10002/devstoreaccount1',
    'AccountName=devstoreaccount1',
    'AccountKey=' . encode_base64('entity-client-key', '');

sub entity_client ($transport) {
    return Azure::SDK::Storage::Tables->new(
        connection_string => $connection_string,
        options => Azure::SDK::Core::ClientOptions->new(
            diagnostics_enabled => 0,
            max_retries         => 0,
            transport           => $transport,
        ),
    );
}

sub sample_entity (%args) {
    return Azure::SDK::Storage::Tables::Entity->new(
        partition_key => $args{partition_key} // 'north',
        row_key       => $args{row_key} // "row'1",
        etag          => $args{etag},
        properties    => $args{properties} // {
            Name  => 'first',
            Count => Azure::SDK::Storage::Tables::EntityProperty->int32(1),
        },
    );
}

subtest 'inserts and retrieves typed entities' => sub {
    my $insert_etag = q{W/"insert-etag"};
    my $transport = EntityRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 204, headers => { ETag => $insert_etag }),
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => { ETag => q{W/"get-header-etag"} },
                body    => '{"odata.etag":"W/\\"body-etag\\"","PartitionKey":"north","RowKey":"row\u00271","Timestamp":"2026-08-25T12:00:00Z","Name":"first","Count@odata.type":"Edm.Int32","Count":1}',
            ),
        ],
    );
    my $client = entity_client($transport);
    my $inserted = $client->insert_entity('Phase4Table', sample_entity());
    my $insert_request = $transport->seen->[0];

    isa_ok($inserted, 'Azure::SDK::Storage::Tables::Entity');
    is($inserted->etag, $insert_etag, 'insert response ETag attached');
    is($insert_request->method, 'POST', 'insert uses POST');
    is($insert_request->url, 'http://127.0.0.1:10002/devstoreaccount1/Phase4Table', 'insert targets entity set');
    is($insert_request->header('content-type'), 'application/json', 'insert uses JSON');
    is($insert_request->header('prefer'), 'return-no-content', 'insert avoids response echo');
    like($insert_request->body, qr/PartitionKey/, 'insert serializes entity');

    my $retrieved = $client->get_entity('Phase4Table', 'north', "row'1");
    my $get_request = $transport->seen->[1];
    is(
        $get_request->url,
        q{http://127.0.0.1:10002/devstoreaccount1/Phase4Table(PartitionKey='north',RowKey='row''1')},
        'get uses escaped OData key literals',
    );
    is($get_request->header('accept'), 'application/json;odata=fullmetadata', 'get requests ETag metadata');
    is($retrieved->etag, q{W/"body-etag"}, 'body ETag wins over header');
    is($retrieved->properties->{Count}, 1, 'typed property parsed');
};

subtest 'replace merge and delete require explicit optimistic concurrency' => sub {
    my $transport = EntityRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(status => 204, headers => { ETag => q{W/"replaced"} }),
            Azure::SDK::Core::Response->new(status => 204, headers => { ETag => q{W/"merged"} }),
            Azure::SDK::Core::Response->new(status => 204),
        ],
    );
    my $client = entity_client($transport);
    my $entity = sample_entity(etag => q{W/"current"});

    my $replaced = $client->replace_entity('Phase4Table', $entity);
    is($transport->seen->[0]->method, 'PUT', 'replace uses PUT');
    is($transport->seen->[0]->header('if-match'), q{W/"current"}, 'replace defaults to entity ETag');
    is($replaced->etag, q{W/"replaced"}, 'replace returns refreshed ETag');

    my $merged = $client->merge_entity('Phase4Table', $entity, if_match => '*');
    is($transport->seen->[1]->method, 'MERGE', 'merge uses MERGE');
    is($transport->seen->[1]->header('if-match'), '*', 'unconditional merge explicit');
    is($merged->etag, q{W/"merged"}, 'merge returns refreshed ETag');

    is(
        $client->delete_entity('Phase4Table', 'north', "row'1", if_match => q{W/"merged"})->status,
        204,
        'delete succeeds',
    );
    is($transport->seen->[2]->header('if-match'), q{W/"merged"}, 'delete sends ETag');

    my $invalid_transport = EntityRecordingTransport->new;
    my $invalid_client = entity_client($invalid_transport);
    my $without_etag = sample_entity();
    for my $action (
        sub { $invalid_client->replace_entity('Phase4Table', $without_etag) },
        sub { $invalid_client->merge_entity('Phase4Table', $without_etag) },
        sub { $invalid_client->delete_entity('Phase4Table', 'north', 'row') },
    ) {
        eval { $action->() };
        like($@, qr/if_match.*required/, 'missing concurrency condition rejected');
    }
    is(scalar $invalid_transport->seen->@*, 0, 'invalid mutations send no requests');
};

subtest 'queries entity pages with bound filters projection and paired continuation' => sub {
    my $transport = EntityRecordingTransport->new(
        responses => [
            Azure::SDK::Core::Response->new(
                status  => 200,
                headers => {
                    'x-ms-continuation-NextPartitionKey' => 'opaque partition+/=',
                    'x-ms-continuation-NextRowKey'       => "opaque row'2",
                },
                body => '{"value":[{"odata.etag":"W/\\"one\\"","PartitionKey":"north","RowKey":"001","Timestamp":"2026-08-25T12:00:00Z","Name":"Ada"}]}',
            ),
            Azure::SDK::Core::Response->new(
                status => 200,
                body   => '{"value":[{"odata.etag":"W/\\"two\\"","PartitionKey":"north","RowKey":"002","Timestamp":"2026-08-25T12:00:01Z","Name":"Grace"}]}',
            ),
        ],
    );
    my $filter = Azure::SDK::Storage::Tables::Filter->new(
        expression => 'PartitionKey eq @partition',
        parameters => { partition => "O'Brien" },
    );
    my $pager = entity_client($transport)->query_entities_pager(
        'Phase4Table',
        filter      => $filter,
        select      => [qw(Name Timestamp)],
        max_results => 1,
    );

    is(scalar $transport->seen->@*, 0, 'entity pager construction is lazy');
    is($pager->next_item->row_key, '001', 'first entity returned');
    like($transport->seen->[0]->url, qr/%24filter=PartitionKey%20eq%20%27O%27%27Brien%27/, 'bound filter encoded');
    like(
        $transport->seen->[0]->url,
        qr/%24select=Name%2CTimestamp%2CPartitionKey%2CRowKey/,
        'projection retains required entity keys',
    );
    like($transport->seen->[0]->url, qr/%24top=1/, 'page size encoded');
    ok(defined $pager->continuation_token, 'paired continuation exposed as opaque token');
    is($pager->next_item->row_key, '002', 'second entity returned');
    like($transport->seen->[1]->url, qr/NextPartitionKey=opaque%20partition%2B%2F%3D/, 'partition continuation round-tripped');
    like($transport->seen->[1]->url, qr/NextRowKey=opaque%20row%272/, 'row continuation round-tripped');
    is($pager->next_item, undef, 'entity pager exhausted');
};

subtest 'entity operations reject unsafe values before transport' => sub {
    my $transport = EntityRecordingTransport->new;
    my $client = entity_client($transport);
    my $entity = sample_entity(etag => q{W/"etag"});
    my @cases = (
        [ 'unknown insert option', sub { $client->insert_entity('Phase4Table', $entity, surprise => 1) }, qr/Unknown Table operation option/ ],
        [ 'invalid entity object', sub { $client->insert_entity('Phase4Table', {}) }, qr/requires.*Entity/ ],
        [ 'control in ETag', sub { $client->replace_entity('Phase4Table', $entity, if_match => "bad\r\n") }, qr/if_match.*control/ ],
        [ 'invalid select', sub { $client->query_entities('Phase4Table', select => ['has-dash']) }, qr/select property/ ],
        [ 'oversized page', sub { $client->query_entities('Phase4Table', max_results => 1001) }, qr/between 1 and 1000/ ],
        [ 'row continuation alone', sub { $client->query_entities('Phase4Table', next_row_key => 'row') }, qr/next_partition_key/ ],
    );

    for my $case (@cases) {
        my ($label, $action, $pattern) = $case->@*;
        eval { $action->() };
        like($@, $pattern, "rejects $label");
    }
    is(scalar $transport->seen->@*, 0, 'invalid entity calls send no requests');
};

done_testing();