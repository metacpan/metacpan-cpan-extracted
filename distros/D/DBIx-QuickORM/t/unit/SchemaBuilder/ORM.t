# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::SchemaBuilder::ORM;

my $new = sub { DBIx::QuickORM::SchemaBuilder::ORM->new };

subtest spec => sub {
    my $b = $new->();
    ref_is($b->setting(search_path => 'app'), $b, "Describing methods return the builder");
    $b->extension('pgcrypto')->extension('pgcrypto')->extension('uuid-ossp');
    $b->schema_header(any => \'CREATE FUNCTION f ...');
    ref_is($b->schema_footer(postgresql => 'x', any_mysql => \'y'), $b, "schema_footer() returns the builder too");
    is(
        $b->spec,
        {
            settings   => [['search_path', 'app']],
            extensions => ['pgcrypto', 'uuid-ossp'],
            header     => [{any        => \'CREATE FUNCTION f ...'}],
            footer     => [{postgresql => 'x', any_mysql => \'y'}],
        },
        "spec() gives the description as plain data, an extension once, and no enums"
    );
};

subtest no_enum => sub {
    ok(!DBIx::QuickORM::SchemaBuilder::ORM->can('enum'), "Enums are defined with the DSL's enum outside any block, not on this builder");
};

subtest croaks => sub {
    like(dies { $new->()->schema_header('x') }, qr/schema_header\(\) takes dialect => \$sql pairs/, "schema_header() takes pairs");
    like(dies { $new->()->schema_footer(no_such_db => 'x') },             qr/schema_footer\(\) got 'no_such_db', which is not a dialect/, "keyed by known dialects");
    like(dies { $new->()->schema_footer(any        => 'x', after => 1) }, qr/got 'after', which is not a dialect/,                        "and takes no options");
    ok(!DBIx::QuickORM::SchemaBuilder::ORM->can('schema_sql'), "schema_sql() is for tables and views only");
    like(dies { $new->()->setting('bad name' => 1) },   qr/setting\(\) takes a name and a value/, "A setting needs a plain name");
    like(dies { $new->()->setting(a          => [1]) }, qr/setting\('a'\) takes a plain value/,   "and a plain value");
    like(dies { $new->()->extension('a b') }, qr/extension\(\) takes one extension name/, "An extension takes a name");
};

done_testing;
