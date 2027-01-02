use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema connect_db store_for event);
test_schema();
use Net::Nostr::Filter;

my $dbh = connect_db();
my $reader = connect_db();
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
my $reopened = Net::Nostr::RelayStore::Postgres->new(dbh => connect_db());
$reopened->deploy_schema;
my $roundtrip = $reopened->get_by_id($original->id);
is_deeply($roundtrip->to_hash, $original->to_hash, 'exact signed event survives reopening');
ok($roundtrip->validate, 'reloaded signature verifies');
is_deeply(receipts($reopened->dbh), [$original->id], 'receipt survives reopening');
$reopened->clear;
is_deeply(receipts($reopened->dbh), [$original->id], 'clear leaves application data alone');

done_testing;
