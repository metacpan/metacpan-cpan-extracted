# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;
use DBIx::QuickORM::AggregateRow;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Source::Query;
use DBIx::QuickORM::Source::Table;
use DBIx::QuickORM::Value qw/sql/;

my %AUTO_PK = (
    PostgreSQL => 'SERIAL PRIMARY KEY',
    MySQL      => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    MariaDB    => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    SQLite     => 'INTEGER PRIMARY KEY AUTOINCREMENT',
    DuckDB     => "INTEGER PRIMARY KEY DEFAULT nextval('widgets_seq')",
);

my %BLOB = (PostgreSQL => 'BYTEA', MySQL => 'VARBINARY(20)', MariaDB => 'VARBINARY(20)', SQLite => 'BLOB', DuckDB => 'BLOB');

sub build_schema {
    my ($dbh, $family) = @_;
    $dbh->do("CREATE SEQUENCE widgets_seq") if $family eq 'DuckDB';
    $dbh->do("CREATE TABLE widgets (id $AUTO_PK{$family}, name VARCHAR(50) NOT NULL UNIQUE, note VARCHAR(50), qty INTEGER DEFAULT 7)");
    $dbh->do("CREATE TABLE pairs (a INTEGER NOT NULL, b VARCHAR(10) NOT NULL, val VARCHAR(20), PRIMARY KEY (a, b))");
    $dbh->do("CREATE TABLE plain (id INTEGER NOT NULL PRIMARY KEY, val VARCHAR(20))");
    $dbh->do("CREATE TABLE nopk (msg VARCHAR(20))");
    $dbh->do("CREATE TABLE bin (id INTEGER NOT NULL PRIMARY KEY, data $BLOB{$family})");
    $dbh->do("CREATE TABLE uuids (id CHAR(36) NOT NULL PRIMARY KEY, val VARCHAR(20))");
    $dbh->do("CREATE TABLE stays (note VARCHAR(20), n INTEGER NOT NULL, u CHAR(36) NOT NULL, PRIMARY KEY (u, n))");
    $dbh->do("CREATE TABLE links (a INTEGER NOT NULL, b INTEGER NOT NULL, PRIMARY KEY (a, b))");
}

{

    # Deflation prefixes 'x', so a deflated value never equals the stored one under any collation.
    package My::Test::PrefixText;
    use parent 'DBIx::QuickORM::Type::JSON';
    sub inflate             { $_[1] }
    sub deflate             { "x$_[1]" }
    sub is_inflated         { defined $_[1] }
    sub canonical_key_value { $_[1] }
}

{

    package My::ReadOnlyRow;
    sub row_data { $_[0]->{data} }
}

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};

    my $dbh = $db->connect;
    build_schema($dbh, $family);

    my $orm     = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    my $conn    = $orm->connection;
    my $dialect = $conn->dialect;
    my $ret_ins = $dialect->supports_returning_insert;
    my %all     = (id => T(), name => T(), note => E(), qty => T());

    subtest insert => sub {
        my $w = $orm->insert(widgets => {name => 'a'});
        is($w, {id => T(), name => 'a', note => undef, qty => 7}, "The row data is the whole row, defaults included");
        ok($orm->is_canon(widgets => $w), "The inserted row is canon");

        my $given = $orm->insert(widgets => {id => 100, name => 'given'});
        is($given->{id},        100,                    "A given primary key is used");
        is([sort keys %$given], [qw/id name note qty/], "with the whole row");

        my $pair = $orm->insert(pairs => {a => 1, b => 'x', val => 'v'});
        is($pair, {a => 1, b => 'x', val => 'v'}, "A compound primary key");
        ok($orm->is_canon(pairs => $pair), "is canon");

        is($orm->insert(nopk => {msg => 'hi'},       read_back => 'off'), {msg => 'hi'}, "A table without a primary key returns the values written under 'off'");
        is($orm->insert(nopk => {msg => sql("'x'")}, read_back => 'off'), {},            "and an empty hashref when every value is sql()");

        my $err = dies { $orm->insert(widgets => {name => 'a'}) };
        is($err->kind, 'unique_violation', "Database errors are classified");

        like(dies { $orm->insert(widgets => {nope => 1}) },           qr/^The table 'widgets' has no field 'nope'/,                                                                "An unknown field croaks");
        like(dies { $orm->insert(widgets => {name => 'z'}, x => 1) }, qr/^Unknown argument\(s\) to insert\(\): x\. It takes: canonical, data, raw, read_back, row_class, void at/, "An unknown argument croaks");
        like(dies { $orm->insert(widgets => {}) },                    qr/^insert\(\) into 'widgets' needs at least one field/,                                                     "No fields croaks");
        like(dies { my $r = $orm->insert(nopk => {}) },               qr/^insert\(\) into 'nopk' needs at least one field/,                                                        "on every table, in any context");
        like(dies { $orm->insert(nope => {a => 1}) },                 qr/^The table 'nope' is not in the database map/,                                                            "An unknown table croaks");

        if (!$ret_ins) {
            like(dies { my $r = $orm->insert(pairs => {a => 2, val => 'v'}) }, qr/^insert\(\) into 'pairs' can return its row only through RETURNING: the row has no value for 'b'/, "A compound key the database cannot return croaks");
            is($dbh->selectrow_array('SELECT COUNT(*) FROM pairs WHERE a = 2'), 0, "before anything is sent");
        }
    };

    subtest void_insert => sub {
        my $sent;
        my $watch = on_execute { $sent = $_[0] };
        $orm->insert(plain => {id => 50, val => 'v'});
        unlike($sent, qr/RETURNING/i, "In void context insert asks for nothing back");
        is($orm->refresh_row('plain', {id => 50}, db => 0),              undef, "and holds nothing as current");
        is($dbh->selectrow_array('SELECT val FROM plain WHERE id = 50'), 'v',   "but inserts the row");

        $orm->insert(nopk => {msg => 'void'});
        is($dbh->selectrow_array("SELECT COUNT(*) FROM nopk WHERE msg = 'void'"), 1, "A table without a primary key never croaks in void context");
        $orm->insert(pairs => {a => 3, b => 'z'});
        is($dbh->selectrow_array('SELECT COUNT(*) FROM pairs WHERE a = 3'), 1, "nor does a compound key");

        my $h = $orm->handle('plain');
        $h->insert({id => 51, val => 'h'});
        unlike($sent, qr/RETURNING/i, "A table handle's insert in void context asks for nothing back");
        is($orm->refresh_row('plain', {id => 51}, db => 0), undef, "and holds nothing");
        my $row = $h->insert({id => 52, val => 'h'});
        is($row->{id}, 52, "In scalar context it returns the row");
    };

    subtest update_row => sub {
        my $w   = $orm->insert(widgets => {name => 'upd'});
        my $new = $orm->update_row('widgets', $w, {note => 'n1'});
        is($new, {%all, id => $w->{id}, name => 'upd', note => 'n1', qty => 7}, "The new row data is the whole row");
        ok($orm->is_canon(widgets  => $new), "The new row data is canon");
        ok(!$orm->is_canon(widgets => $w),   "The old is not");

        like(
            dies { $orm->update_row('widgets', $w, {note => 'n2'}) },
            qr/^The row data for 'widgets' is no longer canonical/,
            "Stale row data croaks by default"
        );
        my $again = $orm->update_row('widgets', {id => $w->{id}}, {note => 'n2'}, enforce_canon => 0);
        ok($orm->is_canon(widgets => $again), "enforce_canon => 0 updates by primary key alone");

        my $same = $orm->update_row('widgets', $again, {note => 'n2'});
        ok($same && $same != $again, "A write replaces the canon hash even when nothing changed");

        is($orm->update_row('widgets', {id => 99999}, {note => 'x'}, enforce_canon => 0), undef, "No matching row returns undef");

        like(dies { $orm->update_row('widgets', $same, {}) },                  qr/^update_row\(\) needs a hashref of at least one change/,                                                                              "Empty changes croak");
        like(dies { $orm->update_row('widgets', $same, {x => 1}) },            qr/^The table 'widgets' has no field 'x'/,                                                                                               "Unknown changed fields croak");
        like(dies { $orm->update_row('widgets', $same, {note => 1}, y => 1) }, qr/^Unknown argument\(s\) to update_row\(\): y\. It takes: auto_cas, canonical, cas, data, enforce_canon, raw, read_back, row_class at/, "Unknown arguments croak");
        like(dies { $orm->update_row('nopk', {msg => 'hi'}, {msg => 1}) },     qr/^The table 'nopk' has no primary key/,                                                                                                "A table without a primary key croaks");
        like(dies { $orm->update_row('widgets', {name => 'x'}, {note => 1}) }, qr/^The primary key field 'id' of the table 'widgets' is missing or undefined/,                                                          "Row data without the primary key croaks");
    };

    subtest cas => sub {
        my $w = $orm->refresh_row('widgets', $orm->insert(widgets => {name => 'cas', note => 'n1'}), cache => 0);

        my $hit = $orm->update_row('widgets', $w, {note => 'n2'}, cas => ['note']);
        ok($hit, "A compare-and-swap that matches updates");
        $hit = $orm->refresh_row('widgets', $hit);
        is($hit->{note}, 'n2', "and the change is made");

        my $stale = {%$w};
        is($orm->update_row('widgets', $stale, {note => 'n3'}, cas => ['note'], enforce_canon => 0), undef, "A compare-and-swap that misses returns undef");
        ok($orm->is_canon(widgets => $hit), "and leaves the lookup table alone");
        is($dbh->selectrow_array('SELECT note FROM widgets WHERE id = ?', undef, $w->{id}), 'n2', "and the row alone");

        my $null = $orm->refresh_row('widgets', $orm->insert(widgets => {name => 'null'}), cache => 0);
        is($null->{note}, undef, "A NULL field");
        my $null_hit = $orm->update_row('widgets', $null, {note => 'set'}, cas => ['note']);
        ok($null_hit, "An undef compare-and-swap value matches NULL");
        is($orm->update_row('widgets', {id => $null->{id}, note => undef}, {note => 'x'}, cas => ['note'], enforce_canon => 0), undef, "and misses a value");

        $hit = $orm->refresh_row('widgets', $hit);
        ok($orm->update_row('widgets', $hit, {note => 'n4'}, auto_cas => 1), "auto_cas compares the changed fields the row data holds");
        is($orm->update_row('widgets', {%$hit}, {note => 'n5'}, auto_cas => 1, enforce_canon => 0), undef, "and misses on a stale value");

        like(dies { $orm->update_row('widgets', {id => $w->{id}}, {note => 1}, cas => ['note'], enforce_canon => 0) }, qr/^The 'cas' field 'note' is not in the row data/, "A cas field missing from the row data croaks");
    };

    subtest cas_update => sub {
        my $w = $orm->refresh_row('widgets', $orm->insert(widgets => {name => 'casu', note => 'c1'}), cache => 0);

        my $stale = {%$w};    # a plain copy: never canonical
        ok($orm->cas_update(widgets => $stale, {note => 'c2'}), "cas_update writes from a plain hashref that is not canonical");
        is($dbh->selectrow_array('SELECT note FROM widgets WHERE id = ?', undef, $w->{id}), 'c2',  "and the change is made");
        is($orm->cas_update(widgets => $stale, {note => 'c3'}),                             undef, "It returns undef once the compared field changed");
        is($dbh->selectrow_array('SELECT note FROM widgets WHERE id = ?', undef, $w->{id}), 'c2',  "leaving the row alone");

        # Read the row again, so the next compare uses what the database holds.
        my $new = $orm->refresh_row('widgets', $w, cache => 0);
        ok($orm->cas_update(widgets => $new,                             {qty => 8}, cas => ['note']), "cas names the fields to compare");
        is($orm->cas_update(widgets => {id => $w->{id}, note => 'nope'}, {qty => 9}, cas => ['note']), undef, "and misses on another value");

        my ($bare) = $orm->handle('widgets')->where({id => $w->{id}})->bare->all;
        my $back = $orm->cas_update(widgets => $bare, {note => 'c4'});
        is(ref($back),                                                                      'HASH', "a bare hashref works, and gives back row data");
        is($dbh->selectrow_array('SELECT note FROM widgets WHERE id = ?', undef, $w->{id}), 'c4',   "with the change made");

        like(dies { $orm->cas_update(widgets => $bare, {note => 1}, cas => []) }, qr/^cas_update\(\) needs a field to compare/,                                                                "An empty cas list croaks");
        like(dies { $orm->cas_update(widgets => $bare, {note => 1}, data => 1) }, qr/^Unknown argument\(s\) to cas_update\(\): data\. It takes: canonical, cas, raw, read_back, row_class at/, "Unknown options croak");
        like(dies { $orm->cas_update(widgets => $bare, 'x') },                    qr/^cas_update\(\) needs a hashref of at least/,                                                             "The changes must be a hashref");
        like(dies { $orm->cas_update(widgets => $bare, {}) },                     qr/^cas_update\(\) needs a hashref of at least/,                                                             "that is not empty");
        like(dies { $orm->cas_update(widgets => {id => $w->{id}}, {note => 1}) }, qr/^The 'cas' field 'note' is not in the row data/,                                                          "A compared field missing from the row data croaks");

        my $viv = $orm->vivify(widgets => {name => 'viv', note => 'c4'});
        like(dies { $orm->cas_update(widgets => $viv, {note => 1}) }, qr/^Cannot call cas_update\(\) on a row that is not in the database/, "Vivified row data croaks, as a row's cas_update does");

        # The row data is compared as fetched: a type that changes values on deflation must not hide a conflict.
        my $prefixed = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {widgets => {note => '+My::Test::PrefixText'}});
        $dbh->do("INSERT INTO widgets (name, note) VALUES ('prefixed', 'v1')");
        my ($snap) = $prefixed->handle('widgets')->where({name => 'prefixed'})->bare->all;
        $dbh->do("UPDATE widgets SET note = 'xv1' WHERE name = 'prefixed'");
        is($prefixed->cas_update(widgets => $snap, {qty  => 1},   cas => ['note']), undef, "A stale snapshot misses although its value deflates to the new one");
        ok($prefixed->cas_update(widgets => $snap, {note => 'm'}, cas => ['qty']), "The changes are deflated");
        is($dbh->selectrow_array("SELECT note FROM widgets WHERE name = 'prefixed'"), 'xm', "through the field's type");

        # With the default row class a hashref still gives row data back, and a mark that the row was inserted in an
        # open transaction carries over through a bare hashref.
        my $rows = DBIx::QuickORM->new(dbh => $dbh);
        my $replacement;
        $rows->txn(sub {
            my $in = $rows->insert(widgets => {name => 'txn_cas', note => 'a'});
            my ($bare_in) = $rows->handle('widgets')->where({id => $in->field('id')})->bare->all;
            is(ref($rows->cas_update(widgets => $bare_in, {note => 'b'})), 'HASH', "A hashref gives row data back with the default row class");
            $replacement = $rows->find(widgets => $in->field('id'));
            $_[0]->rollback;
        });
        ok(!$replacement->is_in_db, "and after a rollback the row written through a bare hashref is not in the database");
    };

    subtest pk_change => sub {
        my $p   = $orm->insert(plain => {id => 1, val => 'v'});
        my $new = $orm->update_row('plain', $p, {id => 2});
        is($new->{id},                                     2,     "The new row data has the new key");
        is($orm->refresh_row('plain', {id => 1}, db => 0), undef, "The old key is gone from the lookup table");
        ref_is($orm->refresh_row('plain', {id => 2}, db => 0), $new, "and the new key holds the new row data");

        my $pair  = $orm->refresh_row('pairs', {a => 1, b => 'x'});
        my $moved = $orm->update_row('pairs', $pair, {b => 'y'});
        is([@{$moved}{qw/a b/}],                                    [1, 'y'], "A compound key changes too");
        is($orm->refresh_row('pairs', {a => 1, b => 'x'}, db => 0), undef,    "and is re-keyed");
    };

    subtest delete_row => sub {
        my $p = $orm->insert(plain => {id => 10, val => 'v'});
        like(dies { $orm->delete_row('plain', {id => 10}) }, qr/^The row data for 'plain' is no longer canonical/, "Deleting with stale row data croaks");
        is($orm->delete_row('plain', $p),                             1,     "Deletes one row");
        is($orm->refresh_row('plain', {id => 10}, db => 0),           undef, "and removes it from the lookup table");
        is($orm->refresh_row('plain', {id => 10}),                    undef, "and from the database");
        is($orm->delete_row('plain', {id => 10}, enforce_canon => 0), 0,     "Deleting a missing row deletes nothing");
        like(dies { $orm->delete_row('plain', {id => 10}, cas => []) }, qr/^Unknown argument\(s\) to delete_row\(\): cas/, "Unknown arguments croak");
    };

    subtest refresh_row => sub {
        my $p = $orm->insert(plain => {id => 20, val => 'v'});
        ref_is($orm->refresh_row('plain', {id => 20}), $p, "The cache comes first");

        my $kept = $orm->refresh_row('plain', {id => 20}, cache => 0);
        ref_is($kept, $p, "A database read that finds nothing changed keeps the canon hash");
        is($kept, {id => 20, val => 'v'}, "and adds newly fetched fields to it in place");

        $dbh->do("UPDATE plain SET val = 'changed' WHERE id = 20");
        ref_is($orm->refresh_row('plain', {id => 20}), $p, "The cache does not see changes made behind the ORM");
        my $fresh = $orm->refresh_row('plain', {id => 20}, cache => 0);
        ok($fresh != $p, "A database read that finds a difference replaces the canon hash");
        is($fresh, {id => 20, val => 'changed'}, "with the new data");
        ok(!$orm->is_canon(plain => $p), "and the old hash is no longer canon");

        $orm->clear_cache;
        my $part = $orm->refresh_row('widgets', {id => 100}, fields => ['name']);
        is($part, {id => 100, name => 'given'}, "fields reads only those fields and the primary key");
        my $more = $orm->refresh_row('widgets', {id => 100}, fields => ['name', 'qty']);
        ref_is($more, $part, "Asking for a field the cache lacks reads it, and an unchanged row keeps its hash");
        is($more, {id => 100, name => 'given', qty => 7}, "with the field added");
        my $less = $orm->refresh_row('widgets', {id => 100}, fields => ['qty'], cache => 0);
        is($less, {id => 100, qty => 7}, "A read lacking a field the cache holds replaces its hash");
        ok(!$orm->is_canon(widgets => $more), "so the fuller hash is no longer canon");

        is($orm->refresh_row('widgets', {id => 99999}, db => 0), undef, "db => 0 with nothing cached returns undef");
        like(dies { $orm->refresh_row('plain', {id => 20}, cache => 0, db => 0) }, qr/^refresh_row\(\) needs 'cache' or 'db' to be true/, "Both false croaks");
        like(dies { $orm->refresh_row('plain', {id => 20}, fields => ['nope']) }, qr/^The table 'plain' has no field 'nope'/, "Unknown fields croak");
    };

    subtest find_by_key => sub {
        my $queries = 0;
        my $count   = on_execute { $queries++ };
        my $reads   = sub { my ($code) = @_; $queries = 0; my @out = $code->(); return ($queries, @out) };

        $orm->clear_cache;
        my ($n, $miss) = $reads->(sub { $orm->find(plain => 20) });
        is($n,    1,                            "A plain key the cache lacks reads the row");
        is($miss, {id => 20, val => 'changed'}, "and returns it");
        ok($orm->is_canon(plain => $miss), "as the canon hash");

        ($n, my $hit) = $reads->(sub { $orm->find(plain => 20) });
        is($n, 0, "A plain key the cache holds reads nothing");
        ref_is($hit,                                   $miss, "and returns the canon hash");
        ref_is(scalar $orm->handle('plain')->find(20), $miss, "So does a handle's find");

        ($n) = $reads->(sub { $orm->find(plain => 20, cache => 0) });
        is($n, 1, "cache => 0 still reads");
        is($orm->find(plain => 20, db => 0), $miss, "db => 0 takes the cache");
        is($orm->find(plain => 99999),       undef, "A key with no row finds nothing");

        my $part = $orm->refresh_row('widgets', {id => 100}, fields => ['name'], cache => 0);
        ($n, my $full) = $reads->(sub { $orm->find(widgets => 100) });
        is($n,    1,                                  "A cached row lacking a default field is read again");
        is($full, {%all, id => 100, name => 'given'}, "with every default field");

        my $gone = $orm->insert(plain => {id => 21, val => 'g'});
        $orm->delete_row('plain', $gone);
        ($n, my $none) = $reads->(sub { $orm->find(plain => 21) });
        is([$n, $none], [1, undef], "A deleted row is looked for in the database, and is not there");

        my $viv = $orm->vivify(plain => {id => 22, val => 'v'});    # held, so a cache entry for it would show
        is($orm->find(plain => 22), undef, "A vivified row is not found before its insert");

        my $txn = $orm->txn;
        $orm->insert(plain => {id => 23, val => 't'});
        my $new = $orm->find(plain => 23);
        ($n, my $in) = $reads->(sub { $orm->find(plain => 23) });
        is($n, 0, "Inside a transaction, a row it wrote and read comes from the cache");
        ref_is($in, $new, "as its canon hash");
        $txn->rollback;
        ($n, my $after) = $reads->(sub { $orm->find(plain => 23) });
        is([$n, $after], [1, undef], "After a rollback it is looked for in the database, and is not there");

        $orm->insert(pairs => {a => 5, b => 'k', val => 'p'});
        my $held = $orm->find(pairs => {a => 5, b => 'k'});    # read once (no RETURNING keeps only the key), and held
        ($n, my $pair) = $reads->(sub { $orm->find(pairs => {a => 5, b => 'k'}) });
        is($n, 0, "A compound key the cache holds reads nothing");
        ref_is($pair, $held, "and returns the canon hash");
        like(dies { $orm->find(pairs => 5) }, qr/has a compound primary key/, "A plain value for a compound key croaks");

        my $typed = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {uuids => {id => 'UUID'}});
        my $uuid  = '0D8F5A2E-3C1B-4B7A-9E2F-6A1D4C3B2A10';
        $typed->insert(uuids => {id => lc($uuid), val => 'u'});
        my $u     = $typed->find(uuids => lc($uuid));
        my $hits  = 0;
        my $check = on_execute { $hits++ };
        ref_is($typed->find(uuids => $uuid), $u, "A typed key in another form finds the cached row");
        is($hits, 0, "without reading");

        like(dies { $orm->find(plain => [1, 2]) }, qr/primary key field\(s\)/, "A key of the wrong shape still croaks");
        like(dies { $orm->find(plain => undef) },  qr/missing or undefined/,   "So does an undefined key");
    };

    subtest key_forms => sub {
        my $uuid = '0d8f5a2e-3c1b-4b7a-9e2f-6a1d4c3b2a10';
        my $o    = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {stays => {u => 'UUID'}});
        $o->insert(stays => {u => $uuid, n => $_, note => "n$_"}) for 1, 2;

        my %keys = (
            plain => [20, [20], {id => 20}, {id => 20, val => 'other'}],
            stays => [[uc($uuid), 2], {n => 2, u => uc($uuid)}, {n => 2, u => $uuid, note => 'other'}],    # the key is (u, n)
        );
        my %row     = (plain => {id => 20, val => 'changed'}, stays => {u => $uuid, n => 2, note => 'n2'});
        my $queries = 0;
        my $count   = on_execute { $queries++ };
        for my $table (sort keys %keys) {
            for my $i (0 .. $#{$keys{$table}}) {
                my $key = $keys{$table}->[$i];
                $o->clear_cache;
                $queries = 0;
                my $found = $o->find($table => $key);
                is([$found, $queries], [$row{$table}, 1], "$table, key form $i: one query reads the row");
                ref_is($o->find($table => $key), $found, "and then the row cache has it");
                is($queries, 1, "without another query");
            }
        }

        is($o->find(stays => [$uuid, 3]), undef, "A key with no row finds nothing");
        like(dies { $o->find(stays => [$uuid]) },        qr/^The table 'stays' has 2 primary key field\(s\) \(u, n\), but the arrayref holds 1/, "Too few values croak");
        like(dies { $o->find(stays => [$uuid, undef]) }, qr/^The primary key field 'n' of the table 'stays' is missing or undefined/,            "An undefined value croaks");
        like(dies { $o->find(plain => {id => [20]}) },   qr/^The field 'id' of 'plain' has no type to deflate a reference with/,                 "An arrayref in a hashref is a value, not a key");

        my $link = $o->insert(links => {a => 1, b => 2});
        ref_is($o->find(links => $link), $link, "Row data with only key fields finds itself in the row cache");
        $dbh->do('DELETE FROM links');
        is($o->refresh_row(links => $link, cache => 0), undef,     "refresh_row() with it finds nothing when the row is gone");
        is(DBIx::QuickORM::RowState->state($link),      'deleted', "and marks it deleted");
    };

    subtest select => sub {
        $orm->clear_cache;
        my $plain = DBIx::QuickORM::Source::Table->new(table => 'plain', db_map => $orm->db_map);
        my $raw   = $conn->select($plain, "SELECT id, val FROM plain WHERE id = ?", [[id => 20]]);
        is($raw, [{id => 20, val => 'changed'}], "select returns the rows");
        ok(!$orm->is_canon(plain => $raw->[0]), "as fetched, not ingested");
        my ($first) = @{($plain->results($orm, $raw, 1))[0]};
        ok($orm->is_canon(plain => $first), "The table source's results ingests them");
        my ($second) = @{($plain->results($orm, $conn->select($plain, "SELECT id, val FROM plain WHERE id = ?", [[id => 20]]), 1))[0]};
        ref_is($second, $first, "An unchanged row keeps its canon hash");
        my ($third) = @{($plain->results($orm, $conn->select($plain, "SELECT id FROM plain WHERE id = ?", [[id => 20]]), 1))[0]};
        ref_is_not($third, $first, "A read of fewer fields replaces it");

        my $query = DBIx::QuickORM::Source::Query->new(sql => 'SELECT id FROM plain WHERE id = ?', binds => [20]);
        my $rows  = $conn->select($query, $query->query_sql);
        is($rows, [{id => 20}], "A query source's SQL runs as written");

        like(dies { $conn->select(plain                     => 'SELECT 1') }, qr/^select\(\) needs a source/,                                   "The source must be a source object");
        like(dies { $conn->select($plain, 'SELECT 1', [], x => 1) },          qr/^Unknown argument\(s\) to select\(\): x\. It takes: async at/, "Unknown arguments croak");
    };

    subtest binary => sub {
        my $bytes = "\x00\xff\xe9 \x01";
        my $row   = $orm->insert(bin => {id => 1, data => $bytes});
        $orm->clear_cache;
        is($orm->refresh_row('bin', {id => 1})->{data}, $bytes, "Binary fields are bound as binary and round-trip");
        my $new = $orm->update_row('bin', {id => 1, data => $bytes}, {data => "\x00\x00"}, cas => ['data'], enforce_canon => 0);
        ok($new, "and compare as binary");
    };

    subtest deflation => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {plain => {val => '+DBIx::QuickORM::Test::Type::Box'}});
        my $row = $orm->insert(plain => {id => 40, val => ['a', 'b']});
        is($dbh->selectrow_array('SELECT val FROM plain WHERE id = 40'), 'a,b', "Inserted values are deflated");
        ok($orm->update_row('plain', {id => 40, val => 'box:a,b'}, {val => ['c']}, cas => ['val'], enforce_canon => 0), "Compare-and-swap values and changes are deflated");
        is($dbh->selectrow_array('SELECT val FROM plain WHERE id = 40'), 'c', "and the change is stored");
        like(dies { $orm->insert(plain => {id => 41, val => 'x', nope => 1}) }, qr/has no field 'nope'/, "Fields are checked first");
    };

    # The type stores 'k' as 'xk'. A key deflated a second time, 'xxk', names no row.
    subtest row_object_with_a_typed_key => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, types => {pairs => {b => '+My::Test::PrefixText', val => '+My::Test::PrefixText'}});
        $orm->insert(pairs => {a => 90, b => 'k', val => 'old'});
        my $row = sub { $orm->find(pairs => {a => 90, b => 'k'}) };
        is($row->()->row_data, {a => 90, b => 'xk', val => 'xold'}, "The row data holds the database form");

        ok($orm->refresh_row(pairs => $row->(), cache => 0),                   "refresh_row() finds the row of a row object");
        ok($orm->find(pairs => $row->(), cache => 0),                          "and so does find()");
        ok($orm->handle('pairs')->find_many([$row->()], cache => 0)->[0],      "and find_many()");
        ok($orm->update_row(pairs => $row->(), {val => 'new'}, auto_cas => 1), "update_row() writes it, comparing the old value as stored");
        is($dbh->selectrow_array('SELECT val FROM pairs WHERE a = 90'), 'xnew', "and stores the change");

        my $held = $row->();
        $orm->clear_cache(pairs => $held);
        ok(!$orm->find(pairs => {a => 90, b => 'k'}, db => 0), "clear_cache() forgets it");
        is($orm->delete_row(pairs => $row->()), 1, "delete_row() deletes it");
    };

    subtest row_objects => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => 'DBIx::QuickORM::Test::Row', row_classes => {pairs => undef});
        require DBIx::QuickORM::Test::Row;

        my $row = $orm->insert(plain => {id => 30, val => 'r'});
        isa_ok($row, ['DBIx::QuickORM::Test::Row'], "Rows come back as the ORM's row class");
        ref_is($row->orm, $orm, "built with the ORM");
        is($row->table, 'plain', "and the table");
        ok($orm->is_canon(plain => $row), "A row object is accepted as row data");

        my $old = $row->row_data;
        my $new = $orm->update_row('plain', $row, {val => 's'});
        ref_is($new, $row, "update_row returns the row object it was given");
        ok(!$orm->is_canon(plain => $old), "the old row data is no longer canon");
        ok($orm->is_canon(plain  => $row), "and the row holds the new canon data");

        my $pair = $orm->refresh_row('pairs', {a => 1, b => 'y'});
        is(ref($pair), 'HASH', "A table's row_class of undef means hashrefs");

        is($orm->delete_row('plain', $new), 1, "delete_row takes a row object");
    };

    subtest return_rule => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh);

        my $row = $orm->insert(plain => {id => 60, val => 'a'});
        isa_ok($row, ['DBIx::QuickORM::Row'], "insert returns a row");
        my $data = $orm->insert(plain => {id => 61, val => 'b'}, data => 1);
        is(ref($data), 'HASH', "and the row data with data => 1");
        ok(!$orm->is_canon(plain => $data), "as a copy, not the cache's own hash");
        my $canon = $orm->insert(plain => {id => 69, val => 'c'}, data => 1, canonical => 1);
        ok($orm->is_canon(plain => $canon), "canonical => 1 gives the cache's own hash");

        my $rows = $orm->insert_many(plain => [{id => 62}, {id => 63}]);
        is([map { ref } @$rows], [('DBIx::QuickORM::Row') x 2], "insert_many returns an arrayref of rows");
        my $many = $orm->insert_many(plain => [{id => 64}, {id => 65}], data => 1);
        is([map { ref } @$many], ['HASH', 'HASH'], "and of the row data with data => 1");

        my $old = $row->row_data;
        ref_is($orm->update_row(plain => $row, {val => 'a2'}), $row, "update_row returns the row object it was given");
        ref_is_not($row->row_data, $old, "holding the new row data");
        my $new = $orm->update_row(plain => $row->row_data, {val => 'a3'});
        isa_ok($new, ['DBIx::QuickORM::Row'], "Given row data it returns a new row");
        ref_is_not($new, $row, "not the earlier one");

        is(ref($orm->update_row(plain => $new, {val => 'a4'}, data => 1)), 'HASH', "data => 1 returns the row data");
        ok($orm->is_canon(plain => $new), "and a given row still takes it");
        $orm->update_row(plain => $new, {val => 'a5'});
        ok($orm->is_canon(plain => $new), "In void context a given row takes the new row data too");
        is($new->raw_field('val'), 'a5', "after the update");

        my $r = $orm->insert(plain => {id => 67, val => 'r'});
        ref_is($orm->refresh_row(plain => $r), $r, "refresh_row returns the row object it was given");
        isa_ok($orm->refresh_row(plain => {id => 67}), ['DBIx::QuickORM::Row'], "a new row for row data");
        is(ref($orm->refresh_row(plain => {id => 67}, data => 1)), 'HASH', "and the row data with data => 1");
        $dbh->do("UPDATE plain SET val = 'r2' WHERE id = 67");
        $orm->refresh_row(plain => $r, cache => 0);
        is($r->raw_field('val'), 'r2', "In void context a given row takes the new row data too");

        my $gone      = $orm->insert(plain => {id => 66, val => 'g'});
        my $gone_data = $gone->row_data;
        $dbh->do('DELETE FROM plain WHERE id = 66');
        is($orm->update_row(plain => $gone, {val => 'h'}), undef, "update_row returns undef when no row matched");
        ref_is($gone->row_data, $gone_data, "leaving the given row alone");
        is($orm->refresh_row(plain => $gone, cache => 0), undef, "and so does refresh_row");
        ref_is($gone->row_data, $gone_data, "leaving it alone too");

        my $h = $orm->handle('plain');
        ref_is($h->update_row($r, {val => 'r3'}), $r, "A handle's update_row returns the row it was given");
        ref_is($h->refresh_row($r),               $r, "and so does its refresh_row");
        is(ref($h->find(67, data => 1)), 'HASH', "find takes data => 1");

        my $bare = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
        is(ref($bare->update_row(plain => {id => 67}, {val => 'r4'}, enforce_canon => 0)), 'HASH', "With no row class it returns the row data");
    };

    subtest row_takes_new_data => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
        $orm->insert(plain => {id => 68, val => 'keep'});

        my $ro  = bless {data => {id => 68, val => 'keep'}}, 'My::ReadOnlyRow';
        my $agg = DBIx::QuickORM::AggregateRow->new(orm => $orm, columns => {}, row_data => {id => 68, val => 'keep'});

        for my $case ([read_only => $ro], [aggregate => $agg]) {
            my ($name, $row) = @$case;
            my $data = $row->row_data;
            my $want = qr/^A row object passed to update_row\(\) must take new data with set_row_data\(\)\. Pass \$row->row_data instead/;

            like(dies { my $x = $orm->update_row(plain => $row, {val => 'gone'}, enforce_canon => 0) }, $want, "$name: update_row croaks in scalar context");
            like(dies { $orm->update_row(plain => $row, {val => 'gone'}, enforce_canon => 0) },         $want, "$name: and in void context");
            is(ref($orm->refresh_row(plain => $row)),                        'HASH', "$name: refresh_row only reads the row's key values, so it returns new row data");
            is($dbh->selectrow_array('SELECT val FROM plain WHERE id = 68'), 'keep', "$name: before anything is written");
            ref_is($row->row_data, $data, "$name: the row is left alone");
        }

        ok($orm->update_row(plain => $ro->row_data, {val => 'new'}, enforce_canon => 0), "Its row_data can be passed instead");
        is($dbh->selectrow_array('SELECT val FROM plain WHERE id = 68'), 'new', "and is written");
    };

    subtest off => sub {
        my $sent;
        my $watch = on_execute { $sent = $_[0] };
        my $orm   = DBIx::QuickORM->new(dbh => $dbh, types => {plain => {val => '+DBIx::QuickORM::Test::Type::Box'}});

        my %fields = (id => 70, val => ['a', 'b']);
        my $row    = $orm->insert(plain => \%fields, read_back => 'off');
        isa_ok($row, ['DBIx::QuickORM::Row'], "'off' returns a row");
        ref_is_not($row->row_data, \%fields, "over a copy of the fields");
        is($row->row_data, {id => 70, val => 'a,b'},      "deflated to database form, with the given key");
        is(\%fields,       {id => 70, val => ['a', 'b']}, "leaving the caller's hash alone");
        ok($row->is_canon, "The row is canon, since its key is known");
        ref_is($orm->refresh_row(plain => {id => 70}, db => 0)->row_data, $row->row_data, "and held as current");

        my $w = $orm->insert(widgets => {name => 'ag', note => sql('?', 'n')}, read_back => 'off', data => 1);
        if ($ret_ins) { like($sent, qr/RETURNING\s+\W?id\W?\s*$/i, "With RETURNING the insert reads back only the generated key") }
        else          { unlike($sent, qr/RETURNING/i, "The insert reads nothing back") }
        is($w, {id => T(), name => 'ag'}, "data => 1 returns the values given, with the generated key");
        ok(!exists $w->{note}, "A field given as sql() is left out, not undef");
        is($dbh->selectrow_array('SELECT note FROM widgets WHERE id = ?', undef, $w->{id}), 'n', "The sql() value is inserted");

        my $wr = $orm->insert(widgets => {name => 'ag2'}, read_back => 'off');
        is($wr->field('qty'), 7, "A missing field is fetched by primary key");
        ok($wr->is_canon, "and the row stays canon");

        ok($row->update({val => ['c']}), "A row of the values given updates like any canon row");

        my $n = $orm->insert(nopk => {msg => 'ag'}, read_back => 'off');
        is($n->row_data, {msg => 'ag'}, "A table without a primary key returns the copy");
        like(dies { $n->update({msg => 'x'}, enforce_canon => 0) },                   qr/^Cannot update a row without a primary key/,  "which cannot be updated, even with enforce_canon => 0");
        like(dies { $orm->update_row(nopk => $n, {msg => 'x'}, enforce_canon => 0) }, qr/^The table 'nopk' has no primary key/,        "nor through update_row");
        like(dies { $n->delete },                                                     qr/^Cannot delete a row without a primary key/,  "deleted");
        like(dies { $n->refresh },                                                    qr/^Cannot refresh a row without a primary key/, "or refreshed");

        my %raw  = (id => 73, val => 'r,s');
        my $copy = $orm->insert(plain => \%raw, read_back => 'off', raw => 1, data => 1);
        ref_is_not($copy, \%raw, "With raw => 1 the caller's hash is still not the row data");
        is($copy, {id => 73, val => 'r,s'}, "but a copy of it, as sent");

        $orm->insert(plain => {id => 71, val => ['v']});
        unlike($sent, qr/RETURNING/i, "In void context nothing is read back");
        is($dbh->selectrow_array('SELECT val FROM plain WHERE id = 71'), 'v', "the row is inserted");

        like(dies { $orm->insert_many(plain => [{id => 72}], as_given => 1) }, qr/^Unknown argument\(s\) to insert_many\(\): as_given/, "insert_many has no as_given");
    };

    subtest find_or_insert => sub {
        my $new = $orm->find_or_insert(widgets => {name => 'foi', note => 'n1'}, by => ['name']);
        ok($new->{id}, "A missing row is inserted");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM widgets WHERE name = 'foi'"), 1, "once");

        my $found = $orm->find_or_insert(widgets => {name => 'foi', note => 'n2'}, by => ['name']);
        is($found->{id},   $new->{id}, "An existing row is found by the 'by' fields");
        is($found->{note}, 'n1',       "and returned as it is, not changed");
        ok($orm->is_canon(widgets => $found), "The found row is held as current");

        my $plain = $orm->find_or_insert(plain => {id => 80, val => 'a'});
        is($plain->{id},                                                 80,  "'by' defaults to the primary key");
        is($orm->find_or_insert(plain => {id => 80, val => 'b'})->{val}, 'a', "and finds by it");

        like(dies { $orm->find_or_insert(widgets => {name => 'x'}) },                         qr/looks for the row by its primary key, unless 'by' names other fields, and the given fields have no 'id'/,       "A 'by' field missing from the fields croaks");
        like(dies { $orm->find_or_insert(widgets => {name => 'x'}, by => 'name') },           qr/^'by' must be a non-empty arrayref of field names/,                                                             "'by' must be an arrayref");
        like(dies { $orm->find_or_insert(widgets => {name => 'x'}, by => ['name'], x => 1) }, qr/^Unknown argument\(s\) to find_or_insert\(\): x\. It takes: by, canonical, data, raw, read_back, row_class at/, "Unknown arguments croak");
        like(dies { $orm->find_or_insert(nopk => {msg => 'x'}) },                             qr/^find_or_insert\(\) needs 'by': the table 'nopk' has no primary key/,                                           "A table without a primary key needs 'by'");
        my $line = __LINE__ + 1;
        like(dies { $orm->find_or_insert(nope => {name => 'x'}, by => ['name']) },                   qr/^The table 'nope' is not in the database map at \Q${\__FILE__}\E line $line\./, "An unknown table croaks at the caller's line");
        like(dies { $orm->find_or_insert(undef, {name => 'x'}, by => ['name']) },                    qr/^find_or_insert\(\) needs a table name/,                                        "A table name is required");
        like(dies { $orm->find_or_insert(widgets => {name => 'foi', bogus => 1}, by => ['name']) },  qr/^The table 'widgets' has no field 'bogus'/,                                     "An unknown field croaks when the row exists");
        like(dies { $orm->find_or_insert(widgets => {name => 'nope', bogus => 1}, by => ['name']) }, qr/^The table 'widgets' has no field 'bogus'/,                                     "and when it does not");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM widgets WHERE name = 'nope'"), 0, "before anything is inserted");

        my $usable = qr/^find_or_insert\(\) needs a defined value that is not sql\(\) for each 'by' field: \(note\) at \Q${\__FILE__}\E/;
        like(dies { $orm->find_or_insert(widgets => {name => 'nullnote', note => undef}, by => ['note']) },                 $usable, "An undef 'by' value croaks");
        like(dies { $orm->handle('widgets')->find_or_insert({name => 'nullnote', note => undef}, by => ['name', 'note']) }, $usable, "and from a handle");
        like(dies { $orm->find_or_insert(widgets => {name => 'nullnote', note => sql("LOWER('X')")}, by => ['note']) },     $usable, "and so does sql()");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM widgets WHERE name = 'nullnote'"), 0, "and nothing is inserted");

        $orm->insert(widgets => {name => "dup$_", note => 'dup'}) for 1, 2;
        like(dies { $orm->find_or_insert(widgets => {name => 'dup3', note => 'dup'}, by => ['note']) }, qr/^find_or_insert\(\) found more than one row in 'widgets' by \(note\)/, "More than one match croaks");

        # Another process inserting the row between the find and the insert: the insert fails, the row is found.
        my $race;
        my $mock = mock 'DBIx::QuickORM' => (
            around => [
                txn => sub {
                    my $orig = shift;
                    $orm->insert(widgets => {name => $race, note => 'racer'}) if defined $race;
                    $race = undef;
                    return $orig->(@_);
                },
            ],
        );

        $race = 'raced';
        my $raced = $orm->find_or_insert(widgets => {name => 'raced', note => 'mine'}, by => ['name']);
        is($raced->{note}, 'racer', "A row inserted first elsewhere is returned without an error");

        $race = 'other';
        isa_ok(dies { $orm->find_or_insert(widgets => {id => $new->{id}, name => 'other2'}, by => ['name']) }, ['DBIx::QuickORM::Exception::DB'], "An insert that fails with nothing to find rethrows its error");

        my $in_txn = $orm->txn(sub {
            my $row = $orm->find_or_insert(widgets => {name => 'in_txn'}, by => ['name']);
            $orm->find_or_insert(widgets => {name => 'in_txn'}, by => ['name'])->{id} == $row->{id} or die "not found again\n";
            return $row;
        });
        ok($in_txn->{id}, "It works inside an open transaction");

        if ($family eq 'DuckDB') {
            ok(!$dialect->supports_savepoints, "DuckDB has no savepoints, so a raced insert inside a transaction cannot be recovered");
            return;
        }

        my $after = $orm->txn(sub {
            $race = 'txn_race';
            my $row = $orm->find_or_insert(widgets => {name => 'txn_race', note => 'mine'}, by => ['name']);
            die "the race was not recovered\n" unless $row->{note} eq 'racer';
            return $orm->insert(widgets => {name => 'after_race'});
        });
        ok($after->{id}, "A failed insert inside an open transaction leaves it usable");
    };
};

done_testing;
