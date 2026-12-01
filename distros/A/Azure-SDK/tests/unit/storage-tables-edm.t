use v5.36;

use FindBin qw($Bin);
use lib "$Bin/../../src/lib";

use Test::More;
use JSON::PP ();

use Azure::SDK::Storage::Tables::Entity;
use Azure::SDK::Storage::Tables::EntityProperty;
use Azure::SDK::Storage::Tables::Filter;
use Azure::SDK::Storage::Tables::Serializer;

subtest 'serializes every supported EDM property type' => sub {
    my $entity = Azure::SDK::Storage::Tables::Entity->new(
        partition_key => 'north',
        row_key       => "o'clock",
        properties    => {
            Name       => "Ada's device",
            Active     => Azure::SDK::Storage::Tables::EntityProperty->boolean(1),
            Age        => Azure::SDK::Storage::Tables::EntityProperty->int32(42),
            Balance    => Azure::SDK::Storage::Tables::EntityProperty->double(12.5),
            Sequence   => Azure::SDK::Storage::Tables::EntityProperty->int64('9223372036854775807'),
            CustomerId => Azure::SDK::Storage::Tables::EntityProperty->guid('c9da6455-213d-42c9-9a79-3e9149a57833'),
            Created    => Azure::SDK::Storage::Tables::EntityProperty->datetime('2026-08-25T12:34:56.1234567Z'),
            Payload    => Azure::SDK::Storage::Tables::EntityProperty->binary("\x00\xff"),
            Removed    => undef,
        },
    );
    my $serializer = Azure::SDK::Storage::Tables::Serializer->new;
    my $document = $serializer->decode_json($serializer->serialize_entity($entity));

    is($document->{PartitionKey}, 'north', 'partition key serialized');
    is($document->{RowKey}, "o'clock", 'row key serialized');
    is($document->{Name}, "Ada's device", 'plain scalar defaults to string');
    ok(JSON::PP::is_bool($document->{Active}) && $document->{Active}, 'boolean is a JSON literal');
    is($document->{'Active@odata.type'}, 'Edm.Boolean', 'boolean annotation serialized');
    is($document->{Age}, 42, 'Int32 is a JSON number');
    is($document->{'Age@odata.type'}, 'Edm.Int32', 'Int32 annotation serialized');
    is($document->{Balance}, 12.5, 'Double is a JSON number');
    is($document->{Sequence}, '9223372036854775807', 'Int64 remains lossless string');
    is($document->{'Sequence@odata.type'}, 'Edm.Int64', 'Int64 annotation serialized');
    is($document->{'CustomerId@odata.type'}, 'Edm.Guid', 'Guid annotation serialized');
    is($document->{'Created@odata.type'}, 'Edm.DateTime', 'DateTime annotation serialized');
    is($document->{Payload}, 'AP8=', 'binary base64 encoded');
    is($document->{'Payload@odata.type'}, 'Edm.Binary', 'binary annotation serialized');
    ok(!exists $document->{Removed}, 'null property omitted');
};

subtest 'parses typed entity metadata without interpreting ETags' => sub {
    my $serializer = Azure::SDK::Storage::Tables::Serializer->new;
    my $entity = $serializer->parse_entity(<<'JSON');
{"odata.etag":"W/\"datetime'2026-08-25T12%3A34%3A56.0000000Z'\"","PartitionKey":"north","RowKey":"001","Timestamp":"2026-08-25T12:34:56Z","Sequence@odata.type":"Edm.Int64","Sequence":"9223372036854775807","Payload@odata.type":"Edm.Binary","Payload":"AP8=","Active@odata.type":"Edm.Boolean","Active":true}
JSON

    isa_ok($entity, 'Azure::SDK::Storage::Tables::Entity');
    is($entity->partition_key, 'north', 'partition key parsed');
    is($entity->row_key, '001', 'row key parsed');
    is($entity->timestamp, '2026-08-25T12:34:56Z', 'timestamp parsed');
    is($entity->etag, q{W/"datetime'2026-08-25T12%3A34%3A56.0000000Z'"}, 'opaque ETag preserved');
    is($entity->properties->{Sequence}, '9223372036854775807', 'Int64 preserved');
    is($entity->property_type('Sequence'), 'Edm.Int64', 'Int64 type preserved');
    is($entity->properties->{Payload}, "\x00\xff", 'binary decoded');
    is($entity->properties->{Active}, 1, 'boolean normalized');
    is_deeply($entity->properties, $entity->properties, 'property accessor returns stable snapshot');
};

subtest 'renders bound OData filter values by EDM type' => sub {
    my $filter = Azure::SDK::Storage::Tables::Filter->new(
        expression => 'PartitionKey eq @partition and Age ge @age and CustomerId eq @customer',
        parameters => {
            partition => "O'Brien",
            age       => Azure::SDK::Storage::Tables::EntityProperty->int32(21),
            customer  => Azure::SDK::Storage::Tables::EntityProperty->guid('c9da6455-213d-42c9-9a79-3e9149a57833'),
        },
    );

    is(
        $filter->to_string,
        "PartitionKey eq 'O''Brien' and Age ge 21 and CustomerId eq guid'c9da6455-213d-42c9-9a79-3e9149a57833'",
        'values escaped and typed without changing expression structure',
    );
};

subtest 'rejects invalid EDM values and entity shapes' => sub {
    my @cases = (
        [ 'invalid Int32', sub { Azure::SDK::Storage::Tables::EntityProperty->int32(2147483648) }, qr/Int32/ ],
        [ 'invalid Int64', sub { Azure::SDK::Storage::Tables::EntityProperty->int64('9223372036854775808') }, qr/Int64/ ],
        [ 'invalid Guid', sub { Azure::SDK::Storage::Tables::EntityProperty->guid('not-guid') }, qr/Guid/ ],
        [ 'invalid DateTime', sub { Azure::SDK::Storage::Tables::EntityProperty->datetime('yesterday') }, qr/DateTime/ ],
        [ 'large binary', sub { Azure::SDK::Storage::Tables::EntityProperty->binary('x' x (64 * 1024 + 1)) }, qr/64 KiB/ ],
        [ 'invalid property name', sub { Azure::SDK::Storage::Tables::Entity->new(partition_key => 'p', row_key => 'r', properties => { 'has-dash' => 1 }) }, qr/property name/ ],
        [ 'reserved property', sub { Azure::SDK::Storage::Tables::Entity->new(partition_key => 'p', row_key => 'r', properties => { Timestamp => 1 }) }, qr/reserved/ ],
        [ 'too many properties', sub { Azure::SDK::Storage::Tables::Entity->new(partition_key => 'p', row_key => 'r', properties => +{ map { ("P$_" => $_) } 1 .. 253 }) }, qr/252 custom properties/ ],
        [ 'unbound filter', sub { Azure::SDK::Storage::Tables::Filter->new(expression => 'Age gt @age', parameters => {}) }, qr/has no bound value/ ],
        [ 'later unbound filter', sub { Azure::SDK::Storage::Tables::Filter->new(expression => 'Age gt @age and Name eq @name', parameters => { age => 2 }) }, qr/parameter 'name' has no bound value/ ],
        [ 'unused filter parameter', sub { Azure::SDK::Storage::Tables::Filter->new(expression => 'Age gt 1', parameters => { age => 2 }) }, qr/not used/ ],
    );

    for my $case (@cases) {
        my ($label, $action, $pattern) = $case->@*;
        eval { $action->() };
        like($@, $pattern, "rejects $label");
    }
};

done_testing();