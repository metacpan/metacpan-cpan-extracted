# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Source::Table::Temp;

my $orm = DBIx::QuickORM->new(dbh => DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1}), row_class => undef);

subtest construction => sub {
    like(dies { DBIx::QuickORM::Source::Table::Temp->new(name => 'x',  kind => 'table') }, qr/'orm' is required/,      "The ORM is required");
    like(dies { DBIx::QuickORM::Source::Table::Temp->new(orm  => $orm, kind => 'table') }, qr/A 'db_map' is required/, "and a map and table");
    like(dies { DBIx::QuickORM::Source::Table::Temp->new(orm => $orm, name => 'x', kind => 'index') }, qr/'kind' must be 'table' or 'view'/, "and a kind");
};

subtest life => sub {
    my $t = $orm->temp_table(sub { $_[0]->add_column('id', {db_type => 'integer', primary_key => 1}) });
    ok($t->is_live, "It is live once created");
    isa_ok($t->handle, ['DBIx::QuickORM::Handle'], "handle() gives a handle over it");
    my $again = DBIx::QuickORM::Source::Table::Temp->new(orm => $orm, table => $t->name, db_map => $orm->db_map, kind => 'table');
    ok($again->is_live, "Another object for the same name works the same");
    $again->drop;
    ok(!$t->is_live, "Dropped through either, it is gone for both");
    like(dies { $t->handle }, qr/The temporary table '\w+' no longer exists: dropped/, "handle() then croaks, saying why");
    like(dies { $t->drop },   qr/no longer exists: dropped/,                           "and so does drop()");
};

done_testing;
