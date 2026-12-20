use Test::Lib;
use Test::JSON::API::v1;

my $json = JSON::XS->new->utf8(0)->convert_blessed->canonical;
sub text { $json->encode($_[0]) }

like(
    text(new_resource(id => 12, type => 'bills')),
    qr/"id":"12"/,
    "An id is always a string, also when it is given as a number",
);

like(
    text(new_resource(id => 0, type => 'bills')),
    qr/"id":"0"/,
    ".. and 0 is a valid id",
);

cmp_object_json(
    new_resource(
        id    => 1,
        type  => 'bills',
        links => new_link(uri => 'https://example.com/bills/1'),
    ),
    {
        id    => 1,
        type  => 'bills',
        links => { self => 'https://example.com/bills/1' },
    },
    "A resource has links",
);

cmp_object_json(
    new_resource(
        id            => 1,
        type          => 'bills',
        relationships => {
            creditor => new_relationship(
                data  => { type => 'creditors', id => 'ACME' },
                links => new_link(related => 'https://example.com/creditors/ACME'),
            ),
        },
    ),
    {
        id            => 1,
        type          => 'bills',
        relationships => {
            creditor => {
                data  => { type => 'creditors', id => 'ACME' },
                links => { related => 'https://example.com/creditors/ACME' },
            },
        },
    },
    ".. and relationships",
);

done_testing;
