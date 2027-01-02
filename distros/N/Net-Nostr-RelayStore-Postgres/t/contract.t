use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema store_for);
test_schema();
use Net::Nostr::RelayStore::Test qw(run_storage_contract_tests);

run_storage_contract_tests(name => 'Postgres', factory => sub { store_for() });
done_testing;
