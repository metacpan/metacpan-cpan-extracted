# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::SchemaBuilder::View;

my $class = 'DBIx::QuickORM::SchemaBuilder::View';

subtest spec => sub {
    my $code = sub { };
    my $v    = $class->new(name => 'v');
    ref_is($v->add_sql(postgresql => 'SELECT 1', any_mysql => \'SELECT 2', depends => ['t']), $v, "add_sql() returns the builder");
    $v->add_sql(sqlite => undef, duckdb => $code, columns => {n => 'integer'});
    is(
        $v->spec,
        {entries => [{sql => {postgresql => 'SELECT 1', any_mysql => \'SELECT 2'}, depends => ['t'], columns => {}}, {sql => {sqlite => undef, duckdb => exact_ref($code)}, depends => [], columns => {n => 'integer'}}]},
        "One entry per call, each with its own depends and columns"
    );
};

subtest croaks => sub {
    like(dies { $class->new() },                                                             qr/A view needs a 'name'/,                      "A name is required");
    like(dies { $class->new(name => 'v')->add_sql() },                                       qr/takes dialect => \$sql pairs, and got none/, "add_sql() needs pairs");
    like(dies { $class->new(name => 'v')->add_sql(oracle => 'x') },                          qr/got 'oracle', which is not a dialect/,       "known dialects");
    like(dies { $class->new(name => 'v')->add_sql(any => ['x']) },                           qr/the 'any' entry must be SQL/,                "each a string, a reference, code, or undef");
    like(dies { $class->new(name => 'v')->add_sql(depends => ['t']) },                       qr/gives no dialect, only options/,             "at least one dialect");
    like(dies { $class->new(name => 'v')->add_sql(any => 'x', depends => 't') },             qr/takes 'depends' as an arrayref/,             "depends is a list");
    like(dies { $class->new(name => 'v')->add_sql(any => 'x', columns => ['t']) },           qr/takes 'columns' as a hashref/,               "columns a hash of types");
    like(dies { $class->new(name => 'v')->add_sql(any => 'x', fields => {n => 'integer'}) }, qr/got 'fields', which is not a dialect/,       "The old fields option is gone");
    like(dies { $class->new(name => 'v')->add_sql(any => 'x')->add_sql(any => 'y') },        qr/gives 'any' in two view_sql calls/,          "a dialect once across calls");
};

done_testing;
