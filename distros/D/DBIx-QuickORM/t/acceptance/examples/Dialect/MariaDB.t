# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/MariaDB.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

my @names = map { $_->{name} } grep { $_->{family} eq 'MariaDB' } db_sets();
skip_all "No MariaDB database set to run the examples on" unless @names;
local $ENV{QORM_TEST_SETS} = join ',' => @names;

do_for_all_dbs {
    my ($db) = @_;
    my $dbh = $db->connect;

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for a MariaDB server

    isa_ok($dialect, ['DBIx::QuickORM::Dialect::MariaDB'], "the dialect for a MariaDB server");
};

done_testing;
