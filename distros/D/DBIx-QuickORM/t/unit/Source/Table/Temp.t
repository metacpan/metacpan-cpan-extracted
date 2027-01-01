# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Source::Table::Temp;

my $orm = DBIx::QuickORM->new(dbh => DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1}), row_class => undef);

subtest life => sub {
    my $t = $orm->temp_table(sub { $_[0]->add_column('id', {db_type => 'integer', primary_key => 1}) });
    ok($t->is_live, "It is live once created");
    isa_ok($t->handle, ['DBIx::QuickORM::Handle'], "handle() gives a handle over it");
    like(dies { $t->handle({id => 1}) }, qr/^handle\(\) takes no arguments\. Put a condition in where\(\), such as \$temp->handle->where\(\{id => 1\}\) at \Q${\__FILE__}\E line/, "handle() croaks for a condition");
    my $again = DBIx::QuickORM::Source::Table::Temp->new(orm => $orm, table => $t->name, db_map => $orm->db_map, kind => 'table');
    ok($again->is_live, "Another object for the same name works the same");
    $again->drop;
    ok(!$t->is_live, "Dropped through either, it is gone for both");
    like(dies { $t->handle }, qr/The temporary table '\w+' no longer exists: dropped/, "handle() then croaks, saying why");
    like(dies { $t->drop },   qr/no longer exists: dropped/,                           "and so does drop()");
};

done_testing;
