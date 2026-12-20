use Test::Lib;
use Test::JSON::API::v1;

cmp_object_json(
    new_link(
        href     => 'https://example.com/x',
        rel      => 'describedby',
        title    => 'About x',
        type     => 'application/schema+json',
        hreflang => [ 'en', 'nl' ],
        describedby => 'https://example.com/schema',
        meta     => { n => 1 },
    ),
    {
        href     => 'https://example.com/x',
        rel      => 'describedby',
        title    => 'About x',
        type     => 'application/schema+json',
        hreflang => [ 'en', 'nl' ],
        describedby => 'https://example.com/schema',
        meta     => { n => 1 },
    },
    "A link object has href and the members the specification names",
);

cmp_object_json(
    new_link(href => 'https://example.com/x'),
    { href => 'https://example.com/x' },
    ".. and href alone is a link object",
);

cmp_object_json(
    new_link(self => 'https://example.com/s', describedby => 'https://example.com/d'),
    { self => 'https://example.com/s', describedby => 'https://example.com/d' },
    "A links object has describedby",
);

cmp_object_json(
    new_link(about => 'https://example.com/a', type => 'https://example.com/errors/bad'),
    { about => 'https://example.com/a', type => 'https://example.com/errors/bad' },
    ".. and the about and type of an error",
);

use URI;
my $got = new_link(href => URI->new('https://example.com/u'), describedby => URI->new('https://example.com/d'))->TO_JSON;
is(ref $got->{href}, '', "A URI in a link object is a string");
is(ref $got->{describedby}, '', ".. also for describedby");

done_testing;
