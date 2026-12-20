use Test::Lib;
use Test::JSON::API::v1;


throws_ok(
    sub { new_error()->TO_JSON },
    qr/Unable to represent an error object, it needs at least one member/,
    "An error object without any member is refused",
);

foreach my $member (
    [ id     => 'x' ],
    [ links  => new_link(about => 'https://example.com/a') ],
    [ status => 400 ],
    [ code   => 'e1' ],
    [ title  => 'Bad' ],
    [ detail => 'Worse' ],
    [ source => { pointer => '/data' } ],
    [ meta   => { a => 1 } ],
) {
    lives_ok(sub { new_error(@$member)->TO_JSON }, "$member->[0] alone is an error object");
}

cmp_object_json(
    new_error(
        id     => 'foo',
        links  => new_link(uri => 'https://example.com'),
        status => '200',
        code   => '123',
        title  => 'Some error',
        detail => 'Some localized error',
        source => {
            pointer   => '/data',
            parameter => 'some params',
        },
        meta => "im very meta-ish",
    ),
    {
        id     => 'foo',
        links  => { self => 'https://example.com' },
        status => '200',
        code   => '123',
        title  => 'Some error',
        detail => 'Some localized error',
        source => {
            pointer   => '/data',
            parameter => 'some params',
        },
        meta => "im very meta-ish",

    },
    "All the items of a test object",
);


done_testing();
