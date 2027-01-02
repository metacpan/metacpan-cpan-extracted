use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(store_for);
use Net::Nostr::RelayStore::Test qw(run_storage_contract_tests);

run_storage_contract_tests(name => 'SQLite', factory => sub { store_for() });
done_testing;
