use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use MIME::Base64 qw(encode_base64);

use Azure::SDK::Storage::Tables::ConnectionString;
use Azure::SDK::Storage::Tables::Serializer;
use Azure::SDK::Storage::Tables::Uri;

my $account_key = encode_base64('table-protocol-key', '');
my $connection_string = join ';',
    'DefaultEndpointsProtocol=http',
    'AccountName=devstoreaccount1',
    "AccountKey=$account_key",
    'TableEndpoint=http://127.0.0.1:58356/devstoreaccount1';

subtest 'parses and redacts Aspire Table connection strings' => sub {
    my $connection = Azure::SDK::Storage::Tables::ConnectionString->parse(
        $connection_string,
    );

    is($connection->account_name, 'devstoreaccount1', 'account name parsed');
    is(
        $connection->table_endpoint,
        'http://127.0.0.1:58356/devstoreaccount1',
        'TableEndpoint parsed',
    );
    is($connection->endpoint_path, '/devstoreaccount1', 'emulator path retained');
    isa_ok($connection->credential, 'Azure::SDK::Core::Credential::SharedKey');
    is($connection->credential, $connection->credential, 'credential memoized');
    like($connection->to_string, qr/AccountKey=\[REDACTED\]/, 'key redacted');
    unlike($connection->to_string, qr/table-protocol-key/, 'key bytes not exposed');

    my $derived = Azure::SDK::Storage::Tables::ConnectionString->parse(
        "DefaultEndpointsProtocol=https;AccountName=myaccount;AccountKey=$account_key",
    );
    is(
        $derived->table_endpoint,
        'https://myaccount.table.core.windows.net',
        'standard Table endpoint derived',
    );
};

subtest 'Table SAS connection strings redact and reject mixed credentials' => sub {
    my $connection = Azure::SDK::Storage::Tables::ConnectionString->parse(
        'TableEndpoint=https://account.table.core.windows.net;SharedAccessSignature=sp=r&sig=secret-value'
    );
    isa_ok($connection->credential, 'Azure::SDK::Core::Credential::Sas');
    unlike($connection->to_string, qr/secret-value/, 'SAS omitted from string representation');

    my $derived = Azure::SDK::Storage::Tables::ConnectionString->parse(
        'AccountName=account;SharedAccessSignature=sp=r&sig=secret-value'
    );
    is($derived->table_endpoint, 'https://account.table.core.windows.net',
        'SAS connection string derives the HTTPS service endpoint');

    eval { Azure::SDK::Storage::Tables::ConnectionString->parse(
        "TableEndpoint=https://account.table.core.windows.net;AccountName=account;AccountKey=$account_key;SharedAccessSignature=sp=r&sig=secret-value"
    ) };
    like($@, qr/cannot be combined/, 'key plus SAS rejected');
    unlike($@, qr/secret-value/, 'rejection does not reveal the SAS');
};

subtest 'connection string rejects ambiguous and unsafe input' => sub {
    my %invalid = (
        'missing key' => [
            'AccountName=devstoreaccount1;TableEndpoint=http://127.0.0.1:1/devstoreaccount1',
            qr/missing the required 'accountkey' field/,
        ],
        'duplicate endpoint' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key;TableEndpoint=http://127.0.0.1:1/dev;tableendpoint=http://127.0.0.1:2/dev",
            qr/repeats the 'tableendpoint' field/i,
        ],
        'development shorthand' => [
            'UseDevelopmentStorage=true',
            qr/UseDevelopmentStorage is not supported/,
        ],
        'unsafe suffix' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key;EndpointSuffix=example.test/path",
            qr/EndpointSuffix must be a bare DNS suffix/,
        ],
        'userinfo endpoint' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key;TableEndpoint=http://user:pass\@127.0.0.1:1/dev",
            qr/must not include userinfo/,
        ],
        'endpoint traversal' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key;TableEndpoint=http://127.0.0.1:1/dev/../other",
            qr/must not contain relative segments/,
        ],
        'control character' => [
            "AccountName=devstoreaccount1;AccountKey=$account_key\nTableEndpoint=http://127.0.0.1:1/dev",
            qr/contains control characters/,
        ],
    );

    for my $label (sort keys %invalid) {
        my ($value, $pattern) = $invalid{$label}->@*;
        eval { Azure::SDK::Storage::Tables::ConnectionString->parse($value) };
        like($@, $pattern, "rejects $label");
    }
};

subtest 'builds Table and OData entity URIs safely' => sub {
    my $connection = Azure::SDK::Storage::Tables::ConnectionString->parse(
        $connection_string,
    );
    my $uri = Azure::SDK::Storage::Tables::Uri->from_connection_string($connection);

    is(
        $uri->for_tables({ '$top' => 2, NextTableName => "O'Brien" })->{url},
        'http://127.0.0.1:58356/devstoreaccount1/Tables?%24top=2&NextTableName=O%27Brien',
        'table listing and continuation query encoded',
    );
    is(
        $uri->for_table('Phase4Table')->{canonical_path},
        "/devstoreaccount1/Tables('Phase4Table')",
        'single table path preserves OData syntax',
    );
    is(
        $uri->for_entities(
            'Phase4Table',
            { '$filter' => "PartitionKey eq 'north'" },
        )->{url},
        'http://127.0.0.1:58356/devstoreaccount1/Phase4Table()?%24filter=PartitionKey%20eq%20%27north%27',
        'entity query filter encoded as one query value',
    );
    is(
        $uri->for_insert('Phase4Table')->{url},
        'http://127.0.0.1:58356/devstoreaccount1/Phase4Table',
        'insert targets entity set without query parentheses',
    );
    is(
        $uri->for_entity('Phase4Table', "north's", 'row (1)')->{url},
        "http://127.0.0.1:58356/devstoreaccount1/Phase4Table(PartitionKey='north''s',RowKey='row%20%281%29')",
        'entity key literals escape apostrophes and encode data characters',
    );
    is(
        $uri->for_entity('Phase4Table', '', '')->{url},
        "http://127.0.0.1:58356/devstoreaccount1/Phase4Table(PartitionKey='',RowKey='')",
        'empty keys remain valid OData strings',
    );
};

subtest 'rejects invalid Table names keys and queries' => sub {
    my $connection = Azure::SDK::Storage::Tables::ConnectionString->parse(
        $connection_string,
    );
    my $uri = Azure::SDK::Storage::Tables::Uri->from_connection_string($connection);

    for my $name ('ab', '1StartsNumeric', 'has-hyphen', 'Tables', 'x' x 64) {
        eval { $uri->for_table($name) };
        like($@, qr/Table name must be/, "rejects invalid table name: $name");
    }

    for my $key ("slash/value", "back\\slash", 'hash#value', 'what?', "bad\x7f") {
        eval { $uri->for_entity('Phase4Table', $key, 'row') };
        like($@, qr/PartitionKey contains a character/, "rejects invalid partition key");
    }

    eval { $uri->for_entity('Phase4Table', 'partition', 'x' x 1025) };
    like($@, qr/RowKey must not exceed 1024 characters/, 'rejects oversized row key');
    eval { $uri->for_entities('Phase4Table', { '$top' => 1, '$TOP' => 2 }) };
    like($@, qr/repeated/i, 'rejects case-colliding query names');
    eval { $uri->for_entities('Phase4Table', { 'bad name' => 'value' }) };
    like($@, qr/Query parameter names/, 'rejects malformed query name');
};

subtest 'serializes table names and parses bounded table pages' => sub {
    my $serializer = Azure::SDK::Storage::Tables::Serializer->new;
    my $body = $serializer->serialize_table('Phase4Table');

    is_deeply(
        $serializer->decode_json($body),
        { TableName => 'Phase4Table' },
        'table request body is JSON',
    );

    my $page = $serializer->parse_table_list(
        '{"value":[{"TableName":"Phase4Alpha"},{"TableName":"Phase4Beta"}]}',
        'opaque+/= token',
    );
    isa_ok($page, 'Azure::SDK::Storage::Tables::TablePage');
    isa_ok($page, 'Azure::SDK::Core::Page');
    is_deeply(
        [ map { $_->name } $page->items->@* ],
        [qw(Phase4Alpha Phase4Beta)],
        'table items parsed',
    );
    is($page->next_table_name, 'opaque+/= token', 'continuation header preserved');
    ok($page->has_more, 'page reports continuation');

    my $terminal = $serializer->parse_table_list('{"value":[]}', '');
    is($terminal->count, 0, 'empty page parsed');
    is($terminal->next_table_name, undef, 'empty continuation normalized');
};

subtest 'rejects malformed or excessive table JSON' => sub {
    my $serializer = Azure::SDK::Storage::Tables::Serializer->new(max_bytes => 64);
    my @cases = (
        [ 'invalid JSON', '{', qr/valid JSON/ ],
        [ 'array root', '[]', qr/JSON object/ ],
        [ 'missing value', '{}', qr/value array/ ],
        [ 'non-array value', '{"value":{}}', qr/value array/ ],
        [ 'non-object item', '{"value":[1]}', qr/table item must be a JSON object/ ],
        [ 'missing table name', '{"value":[{}]}', qr/missing TableName/ ],
        [ 'oversized response', '{"value":[]}' . (' ' x 100), qr/exceeds 64 bytes/ ],
    );

    for my $case (@cases) {
        my ($label, $body, $pattern) = $case->@*;
        eval { $serializer->parse_table_list($body) };
        like($@, $pattern, "rejects $label");
    }
};

done_testing();