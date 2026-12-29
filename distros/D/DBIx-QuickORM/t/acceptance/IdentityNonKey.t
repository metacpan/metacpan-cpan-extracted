# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM::Test qw/do_for_all_dbs/;

# A plain identity on a column beside the primary key numbers new rows on every database, and never reuses a number.
# SQLite does it with a trigger, the others natively.

BEGIN { $INC{"INK/$_.pm"} = 1 for qw/ORM Runs Run RunX Clash/ }

package INK::Runs {
    use DBIx::QuickORM::DSL ':table';
    table runs => schema {
        column id   => sub { db_type 'varchar(36)'; primary_key };
        column ord  => sub { db_type 'integer';     unique; identity };
        column name => sub { db_type 'varchar(20)' };
    };
}

package INK::ORM {
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['INK::Runs'] };
}

# run.x_ord and run_x.ord join to the same text, so only the hash in their generated names tells them apart.
package INK::Run {
    use DBIx::QuickORM::DSL ':table';
    table run => schema {
        column id => sub { db_type 'varchar(36)'; primary_key };
        column x_ord => sub { db_type 'integer'; unique; identity };
    };
}

package INK::RunX {
    use DBIx::QuickORM::DSL ':table';
    table run_x => schema {
        column id => sub { db_type 'varchar(36)'; primary_key };
        column ord => sub { db_type 'integer'; unique; identity };
    };
}

package INK::Clash {
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['INK::Run', 'INK::RunX'] };
}

package main;

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    skip_all "identity columns need PostgreSQL 10" if $set->{name} =~ m/^postgresql-9\./;

    my $orm = INK::ORM->new(connect => sub { $db->connect }, build_schema => 1);
    my $dbh = $orm->connection->dbh;
    my $ord = sub { $dbh->selectall_arrayref('SELECT id, ord FROM runs ORDER BY ord') };

    my $first = $orm->insert(runs => {id => 'a', name => 'x'});
    $orm->insert_many(runs => [{id => 'b'}, {id => 'c'}]);
    is($ord->(), [['a', 1], ['b', 2], ['c', 3]], "$family: new rows are numbered in order");

    $orm->handle('runs')->where({id => 'c'})->delete;
    $orm->insert(runs => {id => 'd'});
    is($ord->()->[-1], ['d', 4], "$family: a deleted newest number is not reused");

    $orm->insert(runs => {id => 'e', ord => 100});
    is($ord->()->[-1], ['e', 100], "$family: a given number wins");

    # A SQLite trigger numbers the row after the insert, so the row data under 'off' has no ord there, even when the insert
    # gives a value for it.
    my $given = $orm->insert(runs => {id => 'e2', ord => 101, name => 'x'}, read_back => 'off', data => 1);
    is([sort keys %$given], [$family eq 'SQLite' ? qw/id name/ : qw/id name ord/], "$family: row data under 'off' holds the given fields, except ord where a trigger numbers it after the insert");

    is($first->field('ord'), 1, "$family: the inserted row reads its number");

    # SELECTs sent by the inserts, and then by the reads below. SQLite's RETURNING runs before the trigger, so it leaves
    # the number out and the row reads it on first use. MySQL has no RETURNING, so each insert reads its rows back with
    # one SELECT. The others return every field with the insert.
    my ($own, $after_one, $after_many) = @{{SQLite => [0, 1, 3], MySQL => [2, 2, 2]}->{$family} // [0, 0, 0]};

    my $selects = 0;
    my $guard   = DBIx::QuickORM::Test::on_execute(sub { $selects++ if $_[0] =~ m/^\s*SELECT/i });
    my $one     = $orm->insert(runs => {id => 'f', name => 'y'});
    my $many    = $orm->insert_many(runs => [{id => 'g'}, {id => 'h'}]);
    is($selects,                      $own,          "$family: the inserts send $own SELECTs of their own");
    is([sort keys %{$one->row_data}], [qw/id name/], "SQLite: the inserted row holds every field but the number") if $family eq 'SQLite';

    my @got = ($one->field('ord'), $one->field('name'));
    is($selects, $after_one, "$family: after insert() rows read their fields, $after_one queries were sent");
    push @got => map { $_->field('ord') } @$many;
    is($selects, $after_many, "$family: insert_many() rows read the number in one query each only where RETURNING left it out");
    push @got => $one->field('ord');
    is($selects, $after_many, "$family: a second read sends nothing");
    undef $guard;

    $one->refresh;
    is([sort keys %{$one->row_data}], [qw/id name ord/], "$family: refresh() reads the number back with the row");

    my %db = map { @$_ } @{$ord->()};
    is(\@got, [$db{f}, 'y', $db{g}, $db{h}, $db{f}], "$family: insert() and insert_many() give the real numbers");
    ok($db{f} && $db{g} > $db{f} && $db{h} > $db{g}, "$family: the numbers are set and in order");

    # An upsert by the numbered field whose row is gone at the read-back keeps that field in the gone row, even where a
    # SQLite trigger numbers it after the insert.
    {
        my ($busy, $wrote);
        my $vanish = DBIx::QuickORM::Test::on_execute(sub {
            return if $busy;
            $busy  = 1;
            $wrote = 1 if $_[0] =~ m/^\s*(?:INSERT|UPDATE)/i;
            if ($wrote && $_[0] =~ m/^\s*SELECT/i) {
                $dbh->do('DELETE FROM runs WHERE ord = 500');
                $wrote = 0;
            }
            $busy = 0;
        });
        my $gone = $orm->upsert(runs => {id => 'gone', ord => 500, name => 'g'}, by => ['ord'], read_back => 'txn');
        undef $vanish;
        ok($gone->was_deleted, "$family: an upsert whose row is gone at the read-back returns it deleted");
        is($gone->field('ord'), 500, "$family: and the gone row keeps the 'by' field");
    }

    my $scan    = $orm->db_map->field('runs', 'ord');
    my $offline = INK::ORM->db_map_from_schema(dialect => lc $family)->field('runs', 'ord');
    is($scan->{db_fills}    ? 1 : 0, 1, "$family: the scan marks the column as filled by the database");
    is($offline->{db_fills} ? 1 : 0, 1, "$family: and so does the offline map");

    my $after = $family eq 'SQLite' ? 1 : 0;
    is($scan->{db_fills_after_insert}    ? 1 : 0, $after, "$family: the scan marks whether it is filled after the insert");
    is($offline->{db_fills_after_insert} ? 1 : 0, $after, "$family: and so does the offline map");

    my $scanned = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->db_map;
    my $tables  = [sort keys %{INK::ORM->db_map_from_schema(dialect => lc $family)->tables}];
    is([sort keys %{$scanned->tables}], $tables, "$family: a scan lists the same tables as the offline map, leaving out SQLite's helper table");

    my $clash = INK::Clash->new(connect => sub { $db->connect }, build_schema => 1, rescan => 1);
    $clash->insert(run   => {id => 'a'});
    $clash->insert(run_x => {id => $_}) for qw/b c/;
    my $clash_dbh = $clash->connection->dbh;
    is($clash_dbh->selectall_arrayref('SELECT x_ord FROM run'),              [[1]],                     "$family: run.x_ord builds and numbers its rows");
    is($clash_dbh->selectall_arrayref('SELECT ord FROM run_x ORDER BY ord'), [[1], [2]],                "$family: run_x.ord builds and numbers its own rows");
    is([sort keys %{$clash->db_map->tables}],                                [sort qw/runs run run_x/], "$family: the scan leaves out both helper tables");

    return unless $family eq 'SQLite';

    $dbh->do('CREATE TABLE "runs_name_seq_a64a9ff3" ("n" integer)');
    my $mine = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->db_map;
    ok($mine->table('runs_name_seq_a64a9ff3'), "SQLite: a table named like a helper, with no identity trigger beside it, is scanned");

    $dbh->do('CREATE TABLE "runs_ord_seq_00000000" ("n" integer)');
    my $wrong = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->db_map;
    ok($wrong->table('runs_ord_seq_00000000'),  "SQLite: a helper-like table whose hash differs from the real trigger's is scanned");
    ok(!$wrong->table('runs_ord_seq_34b4440c'), "SQLite: the real helper table is still left out");

    my $temp = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column(id => {db_type => 'text',    primary_key => 1});
        $t->add_column(n  => {db_type => 'integer', identity    => 1});
    });
    my $name = $temp->name;
    $orm->insert(runs => {id => 'z'});    # the main table's helper must not number the temporary one
    $dbh->do("INSERT INTO \"$name\" (id) VALUES ('p'), ('q')");
    is($dbh->selectall_arrayref("SELECT id, n FROM \"$name\" ORDER BY n"), [['p', 1], ['q', 2]], "SQLite: a temporary table is numbered too");
    $temp->drop;
    is($dbh->selectall_arrayref("SELECT name FROM temp.sqlite_master WHERE name LIKE ?", {}, "${name}%"), [], "and dropping it drops its helper");
};

done_testing;
