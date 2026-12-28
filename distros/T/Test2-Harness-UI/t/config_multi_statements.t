# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;

# The multi_statements setting does nothing: off is silent, on warns, and writes work either way.

do_for_all_dbs {
    my ($db) = @_;

    my $built = new_database($db, 'multi_statements');
    my %creds = (dbi_dsn => $built->dbi_dsn, dbi_user => $built->dbi_user, dbi_pass => $built->dbi_pass);

    require Test2::Harness::UI::Config;

    for my $case (['unset'], ['off', 0], ['on', 1], ['auto', 'auto']) {
        my ($name, @value) = @$case;

        my ($orm, $session);
        my $warnings = warnings {
            $orm     = Test2::Harness::UI::Config->new(%creds, @value ? (multi_statements => $value[0]) : ())->orm;
            $session = $orm->txn(sub { $orm->insert(sessions => {active => 1}) });
        };

        is($warnings, $value[0] ? [match qr/'multi_statements' setting no longer does anything/] : [], "$name: warns only when turned on");
        is($orm->multi_statements, 0, "$name: the ORM never batches");
        ok($orm->find(sessions => $session->field('session_id')), "$name: a transaction inserts a row");
    }
};

done_testing;
