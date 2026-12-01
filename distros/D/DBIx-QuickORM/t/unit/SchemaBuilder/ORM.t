# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::SchemaBuilder::ORM;

my $new = sub { DBIx::QuickORM::SchemaBuilder::ORM->new };

subtest spec => sub {
    my $b = $new->();
    ref_is($b->setting(search_path => 'app'), $b, "Describing methods return the builder");
    $b->extension('pgcrypto')->extension('pgcrypto')->extension('uuid-ossp');
    $b->schema_sql(any        => \'CREATE FUNCTION f ...');
    $b->schema_sql(postgresql => 'x', any_mysql => \'y', after => 1);
    is(
        $b->spec,
        {
            settings   => [['search_path', 'app']],
            extensions => ['pgcrypto',                                             'uuid-ossp'],
            sql        => [{sql => {any => \'CREATE FUNCTION f ...'}, after => 0}, {sql => {postgresql => 'x', any_mysql => \'y'}, after => 1}],
        },
        "spec() gives the description as plain data, an extension once, and no enums"
    );
};

subtest no_enum => sub {
    ok(!DBIx::QuickORM::SchemaBuilder::ORM->can('enum'), "Enums are defined with the DSL's enum outside any block, not on this builder");
};

subtest croaks => sub {
    like(dies { $new->()->schema_sql('x') },           qr/schema_sql\(\) takes dialect => \$sql pairs/,                    "schema_sql() takes pairs");
    like(dies { $new->()->schema_sql(oracle => 'x') }, qr/got 'oracle', which is not a dialect .* or an option \(after\)/, "keyed by known dialects");
    like(dies { $new->()->setting('bad name' => 1) },  qr/setting\(\) takes a name and a value/,                           "A setting needs a plain name");
    like(dies { $new->()->setting(a => [1]) },         qr/setting\('a'\) takes a plain value/,                             "and a plain value");
    like(dies { $new->()->extension('a b') },          qr/extension\(\) takes one extension name/,                         "An extension takes a name");
};

done_testing;
