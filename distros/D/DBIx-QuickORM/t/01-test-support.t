# Test origin: AI
use Test2::Require::AuthorTesting;
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets skip_dbs/;

subtest db_sets => sub {
    # The checks of the full list must not see a narrowing the run was given.
    local $ENV{QORM_TEST_SETS};

    my @sets = db_sets();
    is([map { $_->{name} } @sets[0 .. 5]], [qw/sqlite duckdb postgresql mariadb mysqlcom percona/], "The \$PATH sets come first");
    ok(!(grep { !$_->{family} || !$_->{driver} } @sets), "Every set has a family and a QuickDB driver");

    local $ENV{QORM_TEST_SETS} = 'sqlite, MySQL';
    is([map { $_->{family} } db_sets()], bag { item 'SQLite'; item 'MySQL'; etc }, "QORM_TEST_SETS filters by name or family");
    ok(!(grep { $_->{family} !~ m/^(?:SQLite|MySQL)$/ } db_sets()), "and keeps nothing else");
};

subtest run => sub {
    local $ENV{QORM_TEST_SETS} = 'sqlite,duckdb';

    my $parent = $$;
    do_for_all_dbs {
        my ($db, $set) = @_;
        isnt($$, $parent, "$set->{name} runs in a child process");
        ok($db->connect->do('SELECT 1'), "$set->{name} connects");
    };

    ok(!$INC{'DBIx/QuickDB.pm'}, "The parent never loads DBIx::QuickDB");
};

subtest skip_dbs => sub {
    # Facets, not intercept()'s result object: older Test2 returns a plain array of events.
    my $none = intercept { skip_dbs("no sets") };
    my @none = map { $_->facet_data } @$none;
    my ($plan) = grep { $_->{plan} } @none;
    ok($plan && $plan->{plan}->{skip}, "With nothing run yet, the whole test skips");

    my $some = intercept { ok(1, "ran first"); skip_dbs("no sets"); done_testing };
    my @some = map { $_->facet_data } @$some;
    is([map { $_->{assert}->{details} } grep { $_->{assert} } @some], ['ran first', 'database sets'], "After a result, the sets are one skipped result");
    ok(!(grep { $_->{assert} && !$_->{assert}->{pass} } @some), "none failing");
    ok((grep { $_->{plan} && $_->{plan}->{count} == 2 } @some), "and the plan counts both");
};

done_testing;
