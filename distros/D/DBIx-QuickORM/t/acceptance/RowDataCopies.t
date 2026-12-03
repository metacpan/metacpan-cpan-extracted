# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Test qw/do_for_all_dbs/;

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE items (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $dbh->do("CREATE TABLE parts (id INTEGER NOT NULL PRIMARY KEY, item_id INTEGER NOT NULL, label VARCHAR(20), FOREIGN KEY (item_id) REFERENCES items(id))");
    $dbh->do("CREATE TABLE notes (msg VARCHAR(20))");

    my $orm = DBIx::QuickORM->new(dbh => $dbh);

    # Each check holds a row object, so the row cache keeps the canonical hash it is compared with. Without
    # RETURNING (MySQL) a write holds only the key until a read replaces it, so only shared fields are compared.
    my $copy_ok = sub {
        my ($table, $got, $row, $name) = @_;
        my $canon = $row->row_data;
        ref_is_not($got, $canon, "$name: a copy");
        is({map { $_ => $got->{$_} } keys %$got}, {map { $_ => $canon->{$_} } keys %$got}, "$name: holding the canonical values");
        ok(!$orm->is_canon($table => $got), "$name: not canonical");
    };

    subtest data_only => sub {
        my $row  = $orm->insert(items => {id => 1, name => 'a'});
        my $data = $orm->handle('items')->data_only->where({id => 1})->only;
        $copy_ok->(items => $data, $row, 'data_only');

        $data->{name} = 'changed';
        is($row->row_data->{name},                                    'a', "Changing the copy leaves the cache alone");
        is($orm->find(items => 1, data => 1, canonical => 1)->{name}, 'a', "and what later reads get");

        my $canon = $orm->handle('items')->data_only(canonical => 1)->where({id => 1})->only;
        ref_is($canon,                                                    $row->row_data, "data_only(canonical => 1) gives the cache's own hash");
        ref_is($orm->handle('items')->data_only(canonical => 1)->find(1), $row->row_data, "and so does find() through it");
        $copy_ok->(items => $orm->handle('items')->data_only->find(1),                       $row, 'find() through data_only');
        $copy_ok->(items => $orm->handle('items')->row_class(undef)->where({id => 1})->only, $row, 'row_class(undef)');

        my $h = $orm->handle('items')->data_only(canonical => 1);
        ok($h->row_class('DBIx::QuickORM::Row')->row_class(undef)->where({id => 1})->only != $row->row_data, "row_class() drops canonical");
        $copy_ok->(items => $h->bare->cache->where({id => 1})->only, $row, 'bare() drops it too');

        like(dies { my $x = $orm->handle('items')->data_only(1) },                      qr/^data_only\(\) takes only 'canonical => \$bool'/, "data_only croaks on other arguments");
        like(dies { my $x = $orm->handle('items')->data_only(canonical => 1, x => 1) }, qr/^data_only\(\) takes only 'canonical => \$bool'/, "even beside canonical");
    };

    subtest data_option => sub {
        my $row = $orm->find(items => 1);

        $copy_ok->(items => $orm->find(items => 1, data => 1),                   $row, 'find');
        $copy_ok->(items => $orm->find(items => 1, row_class => undef),          $row, 'find with row_class => undef');
        $copy_ok->(items => $orm->refresh_row(items => {id => 1}, data => 1),    $row, 'refresh_row');
        $copy_ok->(items => $orm->find_or_insert(items => {id => 1}, data => 1), $row, 'find_or_insert');
        ref_is($orm->find(items => 1, data => 1, canonical => 1),                   $row->row_data, "find with canonical => 1 gives the canonical hash");
        ref_is($orm->find(items => 1, row_class => undef, canonical => 1),          $row->row_data, "and with row_class => undef");
        ref_is($orm->refresh_row(items => {id => 1}, data => 1, canonical => 1),    $row->row_data, "refresh_row too");
        ref_is($orm->find_or_insert(items => {id => 1}, data => 1, canonical => 1), $row->row_data, "find_or_insert too");

        my $new = $orm->update_row(items => $row, {name => 'b'}, data => 1);
        $copy_ok->(items => $new, $row, 'update_row');
        ref_is($orm->update_row(items => $row, {name => 'c'}, data => 1, canonical => 1), $row->row_data, "update_row with canonical => 1");

        # A cas_update on a hashref that is not canonical writes a new canonical hash.
        my $data = $orm->cas_update(items => {id => 1, name => 'c'}, {name => 'd'});
        $copy_ok->(items => $data, $orm->find(items => 1), 'cas_update on a hashref');
        my $canon = $orm->cas_update(items => {id => 1, name => 'd'}, {name => 'e'}, canonical => 1);
        ref_is($canon, $orm->find(items => 1)->row_data, "cas_update with canonical => 1");

        my $ins = $orm->insert(items => {id => 2, name => 'i'}, data => 1);
        my $two = $orm->find(items => 2);
        $copy_ok->(items => $ins, $two, 'insert');
        $canon = $orm->insert(items => {id => 3, name => 'j'}, data => 1, canonical => 1);
        ok($orm->is_canon(items => $canon), "insert with canonical => 1 gives the canonical hash");

        my $many = $orm->insert_many(items => [{id => 4, name => 'k'}, {id => 5, name => 'l'}], data => 1);
        ok(!grep({ $orm->is_canon(items => $_) } @$many), "insert_many gives copies");
        my $kept = $orm->insert_many(items => [{id => 6, name => 'm'}, {id => 7, name => 'n'}], data => 1, canonical => 1);
        ok(!grep({ !$orm->is_canon(items => $_) } @$kept), "and the canonical hashes with canonical => 1");

        # A parent no other check writes, since DuckDB refuses to update a row that a foreign key references.
        my $parent = $orm->insert(items => {id => 8, name => 'p'});
        my $part   = $orm->insert_fk(items => $parent, parts => {id => 1, label => 'x'}, data => 1);
        $copy_ok->(parts => $part, $orm->find(parts => 1), 'insert_fk');
        ok($orm->is_canon(parts => $orm->insert_fk(items => $parent, parts => {id => 2, label => 'y'}, data => 1, canonical => 1)), "insert_fk with canonical => 1");
        my $parts = $orm->insert_many_fk(items => $parent, parts => {id => 3, label => 'z'}, data => 1);
        ok(!$orm->is_canon(parts => $parts->[0]), "insert_many_fk gives copies");
        $parts = $orm->insert_many_fk(items => $parent, parts => {id => 4, label => 'w'}, data => 1, canonical => 1);
        ok($orm->is_canon(parts => $parts->[0]), "and the canonical hashes with canonical => 1");
    };

    subtest canonical_needs_data => sub {
        my $want = qr/^'canonical' applies only to row data, so it needs 'data => 1'/;
        like(dies { $orm->find(items => 1, canonical => 1) },                                     $want, "find");
        like(dies { $orm->find(items => 1, canonical => 1, row_class => 'DBIx::QuickORM::Row') }, $want, "find with a row class");
        like(dies { $orm->insert(items => {id => 90}, canonical => 1) },                          $want, "insert");
        is($orm->find(items => 90), undef, "before anything is written");
        like(dies { $orm->find_or_insert(items => {id => 1}, canonical => 1) },                         $want, "find_or_insert");
        like(dies { $orm->cas_update(items => $orm->find(items => 1), {name => 'q'}, canonical => 1) }, $want, "cas_update on a row object");
        like(dies { $orm->handle('items')->find(1, canonical => 1) },                                   $want, "a handle's find");
        ok(lives { $orm->find(items => 1, data => 1, canonical => 0) }, "canonical => 0 is fine");
    };

    subtest writes => sub {
        my $row  = $orm->find(items => 1);
        my $copy = $orm->find(items => 1, data => 1);
        like(dies { $orm->update_row(items => $copy, {name => 'x'}) }, qr/is no longer canonical/, "Writing with a copy croaks under enforce_canon");
        like(dies { $orm->delete_row(items => $copy) },                qr/is no longer canonical/, "and so does deleting with one");
        ok($orm->update_row(items => $orm->find(items => 1, data => 1, canonical => 1), {name => 'x'}), "The canonical hash writes");
        ok($orm->cas_update(items => $copy, {name => 'y'}, cas => ['id']),                              "cas_update takes a copy");
    };

    subtest bare => sub {
        my $row  = $orm->find(items => 1);
        my $bare = $orm->handle('items')->bare->where({id => 1})->only;
        ref_is_not($bare, $row->row_data, "bare() still gives fresh hashes");
        ok(!$orm->is_canon(items => $bare), "that are not canonical");
    };

    subtest not_copied => sub {
        my $viv = $orm->vivify(items => {id => 50}, row_class => undef);
        is(DBIx::QuickORM::RowState->state($viv), 'vivified', "vivify with row_class => undef gives the vivified hash itself");

        $orm->insert(notes => {msg => 'hi'});
        my ($note) = $orm->handle('notes')->data_only->all;
        is($note, {msg => 'hi'}, "A table without a primary key gives the rows as fetched");
        ok(lives { $orm->handle('notes')->data_only(canonical => 1)->all }, "and accepts canonical => 1");

        my $plain = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
        my $data  = $plain->find(items => 1);
        ok($plain->is_canon(items  => $data),                               "An ORM whose row class is undef hands out the canonical hash");
        ok(!$plain->is_canon(items => $plain->find(items => 1, data => 1)), "unless the call asks for row data");
    };

    for my $lookup (qw/Scoped Unchecked/) {
        subtest $lookup => sub {
            my $o = DBIx::QuickORM->new(dbh => $dbh, lookup => $lookup);
            my $a = $o->find(items => 1, data => 1);
            my $b = $o->find(items => 1, data => 1, canonical => 1);
            ref_is_not($a, $b, "Every read gives new row data");
            ok($o->is_canon(items => $a) && $o->is_canon(items => $b), "all of it canonical");
            ok($o->update_row(items => $a, {name => 'z'}),             "so it writes");
            my $h = $o->handle('items')->data_only(canonical => 1)->where({id => 1})->only;
            ok($o->is_canon(items => $h), "data_only(canonical => 1) is accepted");
        };
    }
};

done_testing;
