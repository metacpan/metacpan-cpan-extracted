# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Comparisons.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $connect = sub { $db->connect };

    subtest lookup_tables => sub {
        # LOOKUP TABLES
        my $orm = DBIx::QuickORM->new(connect => $connect, lookup => 'Scoped');

        is($orm->insert(users => {name => 'Ann'})->field('name'), 'Ann', "a Scoped ORM writes rows");
    };

    subtest read_back => sub {
        # NON-DEFAULT SETTINGS, read_back
        my $orm = DBIx::QuickORM->new(connect => $connect, read_back => 'off');

        is($orm->insert(users => {name => 'Bob'})->field('name'), 'Bob', "an ORM under 'off' writes rows");
    };
};

done_testing;
