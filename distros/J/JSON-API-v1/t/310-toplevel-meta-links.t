use Test::Lib;
use Test::JSON::API::v1;

my $json = JSON::XS->new->utf8(0)->convert_blessed->canonical;
sub text { $json->encode($_[0]) }

my $resource = new_resource(id => 1, type => 'bills');
my $meta = new_meta();
$meta->set_member(dry_run => JSON::XS::true);

cmp_object_json(
    new_toplevel(
        data  => $resource,
        meta  => $meta,
        links => new_link(uri => 'https://example.com/bills/1'),
    ),
    {
        data  => { id => 1, type => 'bills' },
        meta  => { dry_run => JSON::XS::true },
        links => { self => 'https://example.com/bills/1' },
    },
    "A document carries its own meta and links",
);

cmp_object_json(
    new_toplevel(meta => { deleted => 1 }),
    { meta => { deleted => 1 } },
    "A document with only meta has no data member",
);

cmp_object_json(
    new_toplevel(is_set => 1, meta => { total => 0 }),
    { data => [], meta => { total => 0 } },
    ".. but a set that is empty still says so",
);

cmp_object_json(
    new_toplevel(),
    { data => undef },
    "A document with nothing is still data null",
);

my $errors = new_toplevel(
    errors  => [ new_error(status => 400, title => 'Bad') ],
    meta    => { request => 'x' },
    jsonapi => { version => '1.0' },
);
cmp_object_json(
    $errors,
    {
        errors  => [ { status => '400', title => 'Bad' } ],
        meta    => { request => 'x' },
        jsonapi => { version => '1.0' },
    },
    "An error document carries meta and jsonapi too",
);

cmp_object_json(
    new_toplevel(data => $resource, errors => [ new_error(title => 'Bad') ], meta => { m => 1 }),
    { errors => [ { title => 'Bad' } ], meta => { m => 1 } },
    "Data and errors never go together, the errors win",
);

cmp_object_json(
    new_toplevel(meta => { a => 1 }, jsonapi => new_jsonapi()),
    { meta => { a => 1 }, jsonapi => { version => '1.1' } },
    "The jsonapi member can be a JSONAPI object",
);

my $without = new_toplevel(meta => { a => 1 });
$without->add_included(new_resource(id => 1, type => 'x'));
cmp_object_json($without, { meta => { a => 1 } }, "Without data there is no included");

my $constructed = new_toplevel(meta => { a => 1 }, included => [ new_resource(id => 1, type => 'x') ]);
cmp_object_json($constructed, { meta => { a => 1 } }, ".. also when it was given to the constructor");

cmp_object_json(
    new_toplevel(data => new_resource(id => 1, type => 'x'),
        included => [ new_resource(id => 2, type => 'y'), new_resource(id => 3, type => 'y') ]),
    { data => { id => 1, type => 'x' }, included => [ { id => 2, type => 'y' }, { id => 3, type => 'y' } ] },
    ".. with data there is",
);

done_testing;
