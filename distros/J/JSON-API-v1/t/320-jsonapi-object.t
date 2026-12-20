use Test::Lib;
use Test::JSON::API::v1;

cmp_object_json(
    new_jsonapi(),
    { version => '1.1' },
    "The jsonapi object names the highest version supported",
);

cmp_object_json(
    new_jsonapi(version => '1.0'),
    { version => '1.0' },
    ".. which can be set",
);

cmp_object_json(
    new_jsonapi(
        ext     => [ 'https://example.com/ext/atomic' ],
        profile => [ 'https://example.com/profile/a', 'https://example.com/profile/b' ],
        meta    => { build => 7 },
    ),
    {
        version => '1.1',
        ext     => [ 'https://example.com/ext/atomic' ],
        profile => [ 'https://example.com/profile/a', 'https://example.com/profile/b' ],
        meta    => { build => 7 },
    },
    ".. and has ext, profile and meta",
);

cmp_object_json(
    new_jsonapi(ext => []),
    { version => '1.1', ext => [] },
    ".. an empty list is still a list",
);

done_testing;
