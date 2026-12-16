# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test;

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE people (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $dbh->do("INSERT INTO people (id, name) VALUES ($_, 'p$_')") for 1 .. 9;

    subtest scoped => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, lookup => 'Scoped');

        my $one = $orm->find(people => 1);
        my $two = $orm->find(people => 1);
        ok($one->row_data != $two->row_data, "Each read gives new row data");
        ok($one->is_canon && $two->is_canon, "and every copy is canonical outside a transaction");
        $two->update({name => 'two'});
        ok(lives { $one->update({name => 'one'}) }, "so a stale copy writes without a croak");

        is($orm->find(people => 1, cache => 1, db => 0), undef, "A cache-only find finds nothing");
        ok(lives { $orm->clear_cache; $orm->clear_cache('people') }, "clear_cache has nothing to clear");

        my $before = $orm->find(people => 2);
        my $inside;
        $orm->txn(sub {
            like(dies { $before->update({name => 'x'}) }, qr/is no longer canonical: it was read before the open transaction began/, "A row from before a transaction cannot write in it");
            $inside = $orm->find(people => 2);
            $inside->update({name => 'in'});
            ok($inside->is_canon, "A row read in the transaction can");
        });
        ok($before->is_canon && $inside->is_canon, "After a commit both are canonical outside");

        my $lost;
        $orm->txn(sub {
            $lost = $orm->find(people => 3);
            $_[0]->rollback;
        });
        is($lost->canon_status, {cause => 'rolled_back'}, "A row read in a transaction that rolled back is not canonical");
        like(dies { $lost->update({name => 'x'}) }, qr/Cannot update the row: it was read or written in a transaction that rolled back\. Refresh the row/, "and cannot write");
        ok(lives { $lost->refresh->update({name => 'x'}) }, "until a refresh");

        like(dies { DBIx::QuickORM->new(dbh => $db->connect, lookup => 'Scoped', retain_cache => 1) }, qr/'retain_cache' needs a lookup table that caches/, "retain_cache croaks");
    };

    subtest unchecked => sub {
        my $orm = DBIx::QuickORM->new(dbh => $dbh, lookup => 'Unchecked');

        my $before = $orm->find(people => 4);
        my $lost;
        $orm->txn(sub {
            ok(lives { $before->update({name => 'in'}) }, "A row from before a transaction writes in it");
            $lost = $orm->find(people => 5);
            $_[0]->rollback;
        });
        ok(lives { $lost->update({name => 'after'}) }, "A row read in a transaction that rolled back writes after it");
        is($orm->find(people => 5)->field('name'), 'after', "and the write lands");

        my $made;
        $orm->txn(sub {
            $made = $orm->insert(people => {id => 20, name => 'new'});
            $_[0]->rollback;
        });
        ok(!$made->is_in_db, "Row state still follows a rolled-back insert");
        like(dies { $made->update({name => 'x'}) }, qr/not in the database/, "so updating it croaks");

        my $gone = $orm->find(people => 6);
        $gone->delete;
        ok($orm->is_canon(people => $gone->row_data), "Deleted row data is still canonical to the lookup table");
        ok(!$gone->is_canon && $gone->was_deleted,    "though the row, which was deleted, is not canonical itself");
    };
};

done_testing;
