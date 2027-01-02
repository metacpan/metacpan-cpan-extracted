use strictures 2;
use Test::More;
use File::Temp qw(tempdir);
use lib 't/lib';
use TestFixtures qw(connect_db store_for event);

my $dir = tempdir(CLEANUP => 1);
my $file = "$dir/store.db";
my $reader = store_for(connect_db($file));
my $event = event(1, tags => [['t','one']]);

for my $committed (0, 1) {
    subtest "disconnect at commit, durable = $committed" => sub {
        my $db = connect_db($file);
        my $store = store_for($db);
        my ($calls, $rollbacks) = (0, 0);
        $db->{Callbacks} = {
            commit => sub {
                my ($writer) = @_;
                delete $writer->{Callbacks}{commit};
                $writer->commit if $committed;
                $writer->disconnect;
                die "lost commit response\n";
            },
            rollback => sub { $rollbacks++; return },
        };
        my $result = eval {
            $store->with_transaction(sub { $calls++; $store->store($event) });
        };
        is($@, "lost commit response\n", 'propagate original error');
        is($result, undef, 'no success result');
        is($calls, 1, 'no callback replay');
        is($rollbacks, 0, 'no rollback on dead connection');
        is($reader->event_count, $committed, 'independent reader sees actual outcome');
        eval { $store->with_transaction(sub { $calls++ }) };
        like($@, qr/active/, 'reject disconnected handle before native calls');
        is($calls, 1, 'no more callbacks');
    };
}

my $dbh = connect_db($file);
my $store = store_for($dbh);
$dbh->do('PRAGMA foreign_keys = ON');
$dbh->do('CREATE TABLE parent (id INTEGER PRIMARY KEY)');
$dbh->do('CREATE TABLE child (id INTEGER REFERENCES parent DEFERRABLE INITIALLY DEFERRED)');
eval {
    $store->with_transaction(sub {
        $store->clear;
        $dbh->do('INSERT INTO child VALUES (42)');
    });
};
like($@, qr/foreign key/i, 'real deferred failure at commit');
ok($dbh->{AutoCommit} && $dbh->sqlite_get_autocommit, 'both layers returned to autocommit');
is($store->event_count, 1, 'clear rolled back on writer');
is($reader->event_count, 1, 'clear rolled back for independent reader');
is($dbh->selectrow_array('SELECT count(*) FROM child'), 0, 'failed application write rolled back');

eval {
    $store->with_transaction(sub {
        $store->clear;
        $dbh->do('INSERT INTO parent VALUES (1)');
        eval { $dbh->do('INSERT OR ROLLBACK INTO parent VALUES (1)') };
    });
};
like($@, qr/ended before commit/, 'caught automatic rollback cannot report success');
is($reader->event_count, 1, 'automatic rollback restored event');

$dbh->do(q{CREATE TRIGGER break_tags BEFORE INSERT ON nostr_tags
           BEGIN SELECT RAISE(ABORT,'broken index'); END});
my $bad = event(2, tags => [['t','two']]);
eval { $store->store($bad) };
like($@, qr/broken index/, 'standalone tag insert error propagates');
is($store->event_count, 1, 'standalone store rolls back partial body');
eval {
    $store->with_transaction(sub {
        $store->clear;
        eval { $store->store($bad) };
    });
};
like($@, qr/broken index/, 'caught partial mutation still aborts outer transaction');
ok($reader->get_by_id($event->id), 'original event retained');
is($reader->event_count, 1, 'no partial body retained');

subtest 'failed cleanup cannot expose uncommitted rows' => sub {
    my $other = store_for();
    my $db = $other->dbh;
    $db->{Callbacks} = { rollback => sub { die "rollback failed\n" } };
    eval {
        $other->with_transaction(sub {
            $other->store($event);
            die "original failure\n";
        });
    };
    is($@, "original failure\n", 'preserves callback exception');
    eval { $other->get_by_id($event->id) };
    like($@, qr/transaction|AutoCommit/, 'refuse dirty read until caller recovers handle');
    $db->{Callbacks} = {};
    $db->rollback;
    is($other->event_count, 0, 'clean after explicit recovery');
};

subtest 'changes to the borrowed handle cannot corrupt tag indexes' => sub {
    my $store = store_for();
    my $db = $store->dbh;
    $store->store($event);
    $db->do('PRAGMA count_changes = ON');
    plan skip_all => 'SQLite omits count_changes' unless $db->selectrow_array('PRAGMA count_changes');
    eval { $store->store($bad) };
    like($@, qr/count_changes/, 'standalone insert refused');
    eval { $store->delete_matching($event->pubkey, [$event->id], [], 0) };
    like($@, qr/count_changes/, 'bulk delete refused');
    $db->do('PRAGMA count_changes = OFF');
    is($store->get_by_id($bad->id), undef, 'no orphan body');
    ok($store->get_by_id($event->id), 'no unreported deletion');
    eval {
        $store->with_transaction(sub {
            $store->clear;
            $db->do('PRAGMA count_changes = ON');
            $store->store($bad);
        });
    };
    like($@, qr/count_changes/, 'recheck settings within transaction');
    $db->do('PRAGMA count_changes = OFF');
    is($store->count([Net::Nostr::Filter->new('#t' => ['one'])]), 1, 'original tag restored');
    is($store->event_count, 1, 'original body restored');
};

subtest 'ignored deletes must abort a mutation' => sub {
    my $store = store_for();
    my $second = event(2, kind => 0);
    $store->store($_) for $event, $second;
    $store->dbh->do(q{CREATE TRIGGER keep_metadata BEFORE DELETE ON nostr_events
                      WHEN OLD.kind = 0 BEGIN SELECT RAISE(IGNORE); END});
    for my $case (
        ['single', sub { $store->delete_by_id($second->id) }],
        ['explicit IDs', sub { $store->delete_matching($event->pubkey, [$event->id, $second->id], [], 0) }],
        ['coordinate', sub { $store->delete_matching($event->pubkey, [$event->id],
            ['0:' . $second->pubkey . ':'], 2) }],
        ['clear', sub { $store->clear }],
    ) {
        eval { $case->[1]->() };
        like($@, qr/delet|clear/i, "$case->[0] detects suppression");
        is($store->event_count, 2, "$case->[0] rolled back in full");
    }
};
done_testing;
