# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::SchemaBuilder::Table::Temp;

my $orm = bless {}, 'My::FakeORM';
my $new = sub { DBIx::QuickORM::SchemaBuilder::Table::Temp->new(orm => $orm, name => 't') };

isa_ok($new->(), ['DBIx::QuickORM::SchemaBuilder::Table'], "A temporary table builder is a table builder");
like(dies { $new->()->build }, qr/^The table '\w+' needs at least one column at/, "build() needs a column");

subtest build => sub {
    my @built;
    no warnings 'once';
    local *My::FakeORM::_build_temp_table = sub { push @built => $_[1]; 'the temp' };
    my $b = $new->()->add_column('a', {db_type => 'integer'});
    is($b->build, 'the temp', "build() has the ORM create the table");
    ref_is($built[0], $b, "from this builder");
    like(dies { $b->build },                                qr/was built already/,             "only once");
    like(dies { $b->primary_key('a') },                     qr/primary_key\(\) cannot change/, "and nothing changes after");
    like(dies { $b->add_column('b', {db_type => 'text'}) }, qr/add_column\(\) cannot change/,  "not even a column");
};

subtest links => sub {
    my $b = $new->();
    $b->add_column('org', {db_type => 'integer', references => 'orgs'});
    $b->add_column('user', {db_type => 'integer', references => ['users', 'id']});
    $b->add_foreign_key(['org', 'user'], {table => 'pairs', columns => ['o', 'u'], name => 'pair'});
    my $spec = $b->spec;
    is([map { $_->{references} } @{$spec->{columns}}], [{table => 'orgs', column => 'org'}, {table => 'users', column => 'id'}], "References without actions are links");
    is($spec->{foreign_keys}, [{columns => ['org', 'user'], table => 'pairs', their_columns => ['o', 'u'], name => 'pair'}], "as are foreign keys without them");

    like(
        dies { $new->()->add_column('o', {db_type => 'integer', references => ['orgs', 'id', {on_delete => 'cascade'}]}) },
        qr/column 'o': 'references': a temporary table's foreign keys are links in the map only, so they take no 'on_delete'/,
        "A reference's actions croak"
    );
    like(
        dies { $new->()->add_column('o', {db_type => 'integer', references => ['orgs', {on_delete => 'cascade', on_update => 'cascade'}]}) },
        qr/so they take no 'on_delete' or 'on_update'/,
        "naming each one given"
    );
    like(
        dies { $new->()->add_column('o', {db_type => 'integer'})->add_foreign_key('o', {table => 'orgs', on_update => 'restrict'}) },
        qr/add_foreign_key\(\): a temporary table's foreign keys are links in the map only, so they take no 'on_update'/,
        "as do a foreign key's"
    );
};

subtest enum => sub {
    my $b = $new->();
    $b->add_column('mood', {enum => 'mood', not_null => 1});
    $b->add_column('lvl',  {enum => ['low', 'high']});
    is([map { $_->{enum} } @{$b->spec->{columns}}], ['mood', ['low', 'high']], "A temporary table takes enum columns");
};

done_testing;
