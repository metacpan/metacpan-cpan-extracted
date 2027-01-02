use strictures 2;
use Test::More;
use File::Temp qw(tempdir);
use lib 't/lib';
use TestFixtures qw(connect_db store_for event);
use Net::Nostr::Filter;

my $dir = tempdir(CLEANUP => 1);
my $file = "$dir/relay.db";
my $dbh = connect_db($file, sqlite_use_immediate_transaction => 0);
my $reader = connect_db($file);
$dbh->do('CREATE TABLE receipts (event_id TEXT PRIMARY KEY)');
my $store = store_for($dbh);
my $second = store_for($reader);
my $original = event(10, kind => 0, content => "signed \x{2603}\0", tags => [['t', 'one']]);
my $newer = event(20, kind => 0);
my $insert = sub {
    my ($event) = @_;
    $store->store($event);
    $dbh->do('INSERT INTO receipts (event_id) VALUES (?)', undef, $event->id);
};
sub receipts { return $_[0]->selectcol_arrayref('SELECT event_id FROM receipts') }

is($store->dbh, $dbh, 'preserves the supplied connection');
my $error = bless {}, 'Local::Error';
eval {
    $store->with_transaction(sub {
        $insert->($original);
        is_deeply(receipts($dbh), [$original->id], 'application sees its own writes');
        my $next = $store->query_cursor(Net::Nostr::Filter->new);
        is($next->()->id, $original->id, 'cursor reads uncommitted write on this handle');
        is($second->event_count, 0, 'other handle cannot see uncommitted event');
        is_deeply(receipts($reader), [], 'other handle cannot see receipt');
        die $error;
    });
};
is($@, $error, 'exception rethrown unchanged');
is($second->event_count, 0, 'event rolled back');
is_deeply(receipts($reader), [], 'receipt rolled back');

is(scalar $store->with_transaction(sub { $insert->($original); return 0 }), 0, 'false commits');
is($second->event_count, 1, 'commit visible elsewhere');
is_deeply(receipts($reader), [$original->id], 'receipt committed with event');
eval {
    $store->with_transaction(sub {
        $store->delete_by_id($original->id);
        $dbh->do('DELETE FROM receipts');
        $insert->($newer);
        die "undo replacement\n";
    });
};
is($@, "undo replacement\n", 'replacement aborted');
is_deeply(receipts($reader), [$original->id], 'original receipt restored');
is($second->find_replaceable($original->pubkey, 0)->id, $original->id, 'old version restored');
undef $store;
ok($dbh->{Active}, 'store destruction leaves a borrowed handle open');
$dbh->disconnect;
$reader->disconnect;
my $reopened = Net::Nostr::RelayStore::SQLite->new(database => $file);
$reopened->deploy_schema;
my $roundtrip = $reopened->get_by_id($original->id);
is_deeply($roundtrip->to_hash, $original->to_hash, 'exact signed event survives reopening');
ok($roundtrip->validate, 'reloaded signature verifies');
is_deeply(receipts($reopened->dbh), [$original->id], 'receipt survives reopening');
$reopened->clear;
is_deeply(receipts($reopened->dbh), [$original->id], 'clear leaves application data alone');

subtest 'acquire the writer lock before the first decision' => sub {
    my $writer = connect_db($file, sqlite_use_immediate_transaction => 0);
    my $a = store_for($writer);
    my $b = store_for(connect_db($file));
    $b->dbh->sqlite_busy_timeout(10);
    my $calls = 0;
    $a->with_transaction(sub {
        eval { $b->with_transaction(sub { $calls++; $b->store($newer) }) };
        like($@, qr/busy|locked/i, 'second writer cannot race absent coordinate');
        is($calls, 0, 'busy writer callback never starts');
        ok(!$a->find_replaceable($original->pubkey, 0), 'coordinate absent');
        $a->store($original);
    });
    ok(!$writer->{sqlite_use_immediate_transaction}, 'restore caller locking preference');
    is($b->with_transaction(sub { $b->find_replaceable($original->pubkey, 0)->id }),
        $original->id, 'next writer observes committed decision');
};

subtest 'external transactions are never committed or joined implicitly' => sub {
    my $db = $reopened->dbh;
    $db->begin_work;
    $db->do('DELETE FROM receipts');
    for my $operation (sub { $reopened->clear }, sub { $reopened->deploy_schema },
                        sub { $reopened->with_transaction(sub { fail('nested callback') }) }) {
        eval { $operation->() };
        like($@, qr/transaction|AutoCommit/i, 'external transaction rejected');
    }
    $db->rollback;
    is_deeply(receipts($db), [$original->id], 'application still controlled rollback');
};

subtest 'an independent writer cannot change a running WAL snapshot' => sub {
    my $path = "$dir/snapshot.db";
    my $writer = store_for(connect_db($path));
    my $mode = $writer->dbh->selectrow_array('PRAGMA journal_mode = WAL');
    plan skip_all => 'WAL unavailable' unless $mode eq 'wal';
    my $reader = store_for(connect_db($path));
    $writer->store($original);
    $writer->store($newer);
    my $next = $reader->history_cursor(Net::Nostr::Filter->new);
    is($next->()->id, $newer->id, 'first row');
    $writer->delete_by_id($original->id);
    is($next->()->id, $original->id, 'active snapshot preserved');
    is(scalar $next->(), undef, 'snapshot exhausted');
    is($reader->event_count, 1, 'subsequent read sees new state');
};

subtest 'large history never mixes WAL versions' => sub {
    my $path = "$dir/pages.db";
    my $writer = store_for(connect_db($path));
    plan skip_all => 'WAL unavailable' unless $writer->dbh->selectrow_array('PRAGMA journal_mode = WAL') eq 'wal';
    my $reader = store_for(connect_db($path));
    $writer->with_transaction(sub {
        for (1..256) {
            $writer->store(Net::Nostr::Event->new(
                pubkey => $original->pubkey, kind => 1, created_at => $_, content => "event $_",
            ));
        }
    });
    my $next = $reader->history_cursor(Net::Nostr::Filter->new);
    is($next->()->created_at, 256, 'started original scan');
    $writer->clear;
    $writer->store(event(0));
    my @times;
    eval { while (my $e = $next->()) { push @times, $e->created_at } };
    like($@, qr/changed|invalidated/, 'stop before reading from a changed database');
    is_deeply(\@times, [reverse((256 - @times)..255)], 'only original contiguous rows returned');
    is(scalar $next->(), undef, 'invalidation releases the cursor');
};
done_testing;
