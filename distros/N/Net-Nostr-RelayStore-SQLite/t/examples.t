use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(connect_db event);
use Net::Nostr::Relay;
use Net::Nostr::RelayStore::SQLite;

my $store = Net::Nostr::RelayStore::SQLite->new(database => ':memory:');
$store->deploy_schema;
my $relay = Net::Nostr::Relay->new(store => $store);
is($relay->store, $store, 'standalone relay example');

my $dbh = connect_db(':memory:');
$dbh->do('CREATE TABLE receipts (event_id TEXT PRIMARY KEY)');
my $event = event(1);
my $events = Net::Nostr::RelayStore::SQLite->new(dbh => $dbh);
$events->deploy_schema;
$events->with_transaction(sub {
    return unless $events->store($event);
    $dbh->do('INSERT INTO receipts (event_id) VALUES (?)', undef, $event->id);
});
is($dbh->selectrow_array('SELECT event_id FROM receipts'), $event->id, 'receipt example');
my $filter = Net::Nostr::Filter->new(kinds => [1], limit => 10);
my $next = $events->history_cursor($filter);
my @seen;
while (my $row = $next->()) { push @seen, $row->id }
is_deeply(\@seen, [$event->id], 'local history example');

done_testing;
