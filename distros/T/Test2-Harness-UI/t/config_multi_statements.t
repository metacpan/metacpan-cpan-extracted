# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;

# Batching is off unless the multi_statements setting turns it on, and writes work either way.

do_for_all_dbs {
    my ($db) = @_;

    my $built = new_database($db, 'multi_statements');
    my %creds = (dbi_dsn => $built->dbi_dsn, dbi_user => $built->dbi_user, dbi_pass => $built->dbi_pass);

    require Test2::Harness::UI::Config;

    my $orm = Test2::Harness::UI::Config->new(%creds)->orm;
    is($orm->multi_statements, 0, "With multi_statements unset, batching is off");
    my $session = $orm->txn(sub { $orm->insert(sessions => {active => 1}) });
    ok($orm->find(sessions => $session->field('session_id')), "and a transaction inserts a row");

    $orm = Test2::Harness::UI::Config->new(%creds, multi_statements => 'auto')->orm;
    is($orm->multi_statements, 'auto', "The setting reaches the ORM");
    $session = $orm->txn(sub { $orm->insert(sessions => {active => 1}) });
    ok($orm->find(sessions => $session->field('session_id')), "and a transaction inserts a row with batching on");
};

done_testing;
