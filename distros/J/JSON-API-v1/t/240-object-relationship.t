use Test::Lib;
use Test::JSON::API::v1;

my $object = new_relationship();

throws_ok(
    sub {
        $object->TO_JSON
    },
    qr/Unable to continue, you don't have data, links or meta set/,
    "Unable to create an object without any required data",
);

$object = new_relationship(
    data => { type => 'example', id => 'foo' },
);

cmp_object_json(
    $object,
    { data => { type => 'example', id => 'foo' } },
    "Serializes correctly"
);

$object = new_relationship(
    links => new_link(
        uri     => 'https://example',
        related => new_link(uri => 'https://example.com/related'),
    )
);

cmp_object_json(
    $object,
    {
        links => {
            self    => 'https://example',
            related => { self => 'https://example.com/related' }
        }
    },
    ".. also works with links",
);

$object = new_relationship(
    meta => { foo => 'bar' },
);

cmp_object_json($object, { meta => { foo => 'bar', } }, ".. and with meta",);

my $json = JSON::XS->new->utf8(0)->convert_blessed->canonical;

like(
    $json->encode(new_relationship(data => { type => 'example', id => 12 })),
    qr/"id":"12"/,
    "The id of a resource identifier is a string",
);

cmp_object_json(
    new_relationship(data => [ { type => 'example', id => 1 }, { type => 'example', id => 2 } ]),
    { data => [ { type => 'example', id => 1 }, { type => 'example', id => 2 } ] },
    "A to-many relationship has a list of identifiers",
);

cmp_object_json(
    new_relationship(data => []),
    { data => [] },
    ".. also when it is empty",
);

throws_ok(
    sub { new_relationship(data => [ { type => 'example' } ])->TO_JSON },
    qr/id/,
    "An identifier without an id is refused",
);

cmp_object_json(
    new_relationship(data => undef),
    { data => undef },
    "An empty to-one relationship says data is null",
);

done_testing;
