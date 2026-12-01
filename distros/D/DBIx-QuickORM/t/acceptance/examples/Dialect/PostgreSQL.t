# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/PostgreSQL.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    my $dbh = $db->connect;

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::Pg

    isa_ok($dialect, ['DBIx::QuickORM::Dialect::PostgreSQL'], "the dialect for DBD::Pg");
};

{
    my $pg = DBIx::QuickORM::Dialect->for_name('postgresql');

    my $old = $pg->version_number('9.6.3');    # 90603
    my $new = $pg->version_number('17.4');     # 170004

    is($old, 90603,  "before 10: major, minor, and patch");
    is($new, 170004, "from 10: major and minor");
}

done_testing;
