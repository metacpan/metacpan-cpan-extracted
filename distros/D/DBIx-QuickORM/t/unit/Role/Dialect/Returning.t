# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Registry::Dialect;

# Only a lookup loads the core dialects, and these tests name the classes directly, so this file loads them here.
DBIx::QuickORM::Registry::Dialect->load_core_dialects;
use DBIx::QuickORM::Role::Dialect::Returning;

my $ROLE = 'DBIx::QuickORM::Role::Dialect::Returning';
my @ON   = qw/PostgreSQL SQLite DuckDB Firebird MariaDB/;

ok("DBIx::QuickORM::Dialect::$_"->DOES($ROLE),  "$_ composes the role")         for @ON;
ok(!"DBIx::QuickORM::Dialect::$_"->DOES($ROLE), "$_ does not compose the role") for qw/MySQL Oracle Exasol SQLServer/;

{

    package My::Returning;
    use parent 'DBIx::QuickORM::Dialect';
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Dialect::Returning';
}

is([map { My::Returning->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [1, 1, 1], "RETURNING on every statement");
is(My::Returning->returning_write_sql(insert => 'INSERT INTO "t" ("a")', ' VALUES (?)',               ['id', 'a"b']), 'INSERT INTO "t" ("a") VALUES (?) RETURNING "id", "a""b"', "RETURNING and the quoted fields at the end");
is(My::Returning->returning_write_sql(delete => '',                      'DELETE FROM t WHERE x = 1', ['id']),        'DELETE FROM t WHERE x = 1 RETURNING "id"',                "An empty head is fine");

is(DBIx::QuickORM::Dialect::MariaDB->supports_returning_update,                                                                                         0,         "MariaDB keeps its own answer for UPDATE over the role's");
is([map { DBIx::QuickORM::Dialect::SQLServer->$_({triggers => 1}) } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [0, 0, 0], "and SQL Server its answers per table");

BEGIN { $INC{"RetT/$_.pm"} = 1 for qw/Tickets ORM/ }

package RetT::Tickets {
    use DBIx::QuickORM::DSL ':table';
    table tickets => schema {
        column ord => sub { db_type 'integer'; unique; identity };
    };
}

package RetT::ORM {
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['RetT::Tickets'] };
}

package main;

subtest only_a_numbered_field => sub {
    # A keyless table whose only field a SQLite trigger numbers after the insert, too late for RETURNING.
    require DBI;
    my $orm  = RetT::ORM->new(connect => sub { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0}) }, build_schema => 1);
    my $conn = $orm->connection;
    ok(lives { $conn->insert(tickets => {ord => undef}, read_back => 'full') }, "The insert runs") or note $@;
    is($conn->dbh->selectall_arrayref('SELECT ord FROM tickets'), [[1]], "and the trigger numbered the row");

    is($conn->insert_many(tickets => [{ord => undef}, {ord => undef}], read_back => 'full'),       [{}, {}],             "The rows do not hold the NULL that the trigger replaced");
    is($orm->handle('tickets')->insert_many([{ord => undef}], read_back => 'full')->[0]->row_data, {},                   "nor does a row from a handle");
    is($conn->dbh->selectall_arrayref('SELECT ord FROM tickets ORDER BY ord'),                     [[1], [2], [3], [4]], "and the trigger numbered the rows");
    is($conn->insert(tickets => {ord => 9}, read_back => 'full'),                                  {ord => 9},           "A given number is in the row at once");
};

# The upsert reads back its 'by' field even when the trigger numbers it, so it sends no bare RETURNING or SELECT.
subtest upsert_by_a_numbered_field => sub {
    require DBI;
    my $orm  = RetT::ORM->new(connect => sub { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0}) }, build_schema => 1);
    my $conn = $orm->connection;

    for my $entry (qw/full txn/) {
        is($conn->upsert(tickets => {ord => 5}, by => ['ord'], read_back => $entry), {ord => 5}, "An upsert under '$entry' inserts the row and reads it back");
        is($conn->upsert(tickets => {ord => 5}, by => ['ord'], read_back => $entry), {ord => 5}, "and reads the stored row back on a conflict");
    }

    is($conn->upsert_many(tickets => [{ord => 6}, {ord => 5}], by => ['ord']),   [{ord => 6}, {ord => 5}], "upsert_many() matches the returned rows by the field");
    is($orm->handle('tickets')->upsert({ord => 7}, by => ['ord'])->field('ord'), 7,                        "An upsert through the ORM works too");

    my $mock = mock 'DBIx::QuickORM::Dialect::SQLite' => (override => [supports_upsert => sub { 0 }]);
    is($conn->upsert(tickets => {ord => 8}, by => ['ord']), {ord => 8}, "The composed upsert inserts the row and reads it back");
    is($conn->upsert(tickets => {ord => 8}, by => ['ord']), {ord => 8}, "and reads the stored row back on a conflict");

    is($conn->dbh->selectall_arrayref('SELECT ord FROM tickets ORDER BY ord'), [[5], [6], [7], [8]], "Each value was stored once");
};

done_testing;
