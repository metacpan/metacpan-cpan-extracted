use Test::Lib;
use Test::JSON::API::v1;

cmp_object_json(
    new_link(
        self    => 'https://example.com/bills?page=2',
        first   => 'https://example.com/bills?page=1',
        prev    => 'https://example.com/bills?page=1',
        next    => 'https://example.com/bills?page=3',
        last    => 'https://example.com/bills?page=3',
        about   => 'https://example.com/about',
    ),
    {
        self  => 'https://example.com/bills?page=2',
        first => 'https://example.com/bills?page=1',
        prev  => 'https://example.com/bills?page=1',
        next  => 'https://example.com/bills?page=3',
        last  => 'https://example.com/bills?page=3',
        about => 'https://example.com/about',
    },
    "Links has the members the specification names",
);

cmp_object_json(
    new_link(
        self => new_link(uri => 'https://example.com/x', meta => { note => 'n' }),
        next => undef,
    ),
    {
        self => { href => 'https://example.com/x', meta => { note => 'n' } },
        next => undef,
    },
    ".. a member is a link object when it has meta, and null is allowed",
);

use URI;
my $uri = URI->new('https://example.com/u');
foreach my $links (
    [ uri => new_link(uri => $uri) ],
    [ self => new_link(self => $uri) ],
    [ next => new_link(next => $uri) ],
    [ related => new_link(related => $uri) ],
) {
    my ($name, $link) = @$links;
    my $got = $link->TO_JSON;
    my ($value) = grep { defined } values %$got;
    is(ref $value, '', "$name: a URI object is turned into a string");
    is($value, 'https://example.com/u', ".. with its address");
}

done_testing;
