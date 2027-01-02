use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema connect_db event);
test_schema();
use Net::Nostr::Relay;
use Net::Nostr::RelayStore::Postgres;

my $store = Net::Nostr::RelayStore::Postgres->new(dbh => connect_db());
$store->deploy_schema;
my $relay = Net::Nostr::Relay->new(store => $store);
is($relay->store, $store, 'standalone relay example');

my $dbh = connect_db();
$dbh->do('CREATE TABLE receipts (event_id TEXT PRIMARY KEY)');
my $event = event(1);
my $events = Net::Nostr::RelayStore::Postgres->new(dbh => $dbh);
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
