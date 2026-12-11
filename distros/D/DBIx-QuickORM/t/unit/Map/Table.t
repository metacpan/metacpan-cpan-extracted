# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Map::Table;

my %record = (
    name   => 'users',
    fields => {id => {type => 'integer'}},
    pk     => ['id'],
    unique => [['id']],
    fk     => {orgs => [{org_id => 'id'}]},
);

my $table = DBIx::QuickORM::Map::Table->new(\%record);

subtest getters => sub {
    isa_ok($table, ['DBIx::QuickORM::Map::Table'], "new() gives a table object");
    ref_is($table->table_data, \%record, "table_data() returns the record, not a copy");
    ref_is($table->(),         \%record, "calling the object returns the same record");
    is($table->name, 'users', "name()");
    ref_is($table->fields, $record{fields}, "fields()");
    ref_is($table->pk,     $record{pk},     "pk()");
    ref_is($table->unique, $record{unique}, "unique()");
    ref_is($table->fk,     $record{fk},     "fk()");
    is($table->is_temp, 0, "is_temp() is 0 without a temp mark");
    is($table->is_view, 0, "is_view() is 0 without a view mark");

    my $temp = DBIx::QuickORM::Map::Table->new({name => 'scratch', temp => 'yes', view => 1});
    is($temp->is_temp, 1, "is_temp() is 1 with a temp mark");
    is($temp->is_view, 1, "is_view() is 1 with a view mark");
};

subtest overloads => sub {
    is("$table", 'DBIx::QuickORM::Map::Table(users)', "stringifies with its class and table name");
    my $zero = DBIx::QuickORM::Map::Table->new({name => '0'});
    ok($zero, "is true even for a table named 0");
    is("$zero", 'DBIx::QuickORM::Map::Table(0)', "and names it");
};

subtest new_errors => sub {
    my $want = qr/^A map table needs a record hashref with its name at /;
    like(dies { DBIx::QuickORM::Map::Table->new() },                $want, "croaks without a record");
    like(dies { DBIx::QuickORM::Map::Table->new([]) },              $want, "croaks given an arrayref");
    like(dies { DBIx::QuickORM::Map::Table->new({fields => {}}) },  $want, "croaks if the record has no name");
    like(dies { DBIx::QuickORM::Map::Table->new({name => undef}) }, $want, "croaks if the name is undef");
};

done_testing;
