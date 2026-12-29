# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/Oracle.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test::Docker;

my $db  = docker_db('oracle');
my $dbh = $db->connect;

# SYNOPSIS
{
    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::Oracle

    my $oracle = DBIx::QuickORM::Dialect->for_name('oracle');

    my $page = $oracle->limit_sql(10, 20, 1);                # 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY'

    isa_ok($dialect, ['DBIx::QuickORM::Dialect::Oracle'], "for_dbh picks the Oracle dialect");
    isa_ok($oracle,  ['DBIx::QuickORM::Dialect::Oracle'], "for_name gives it by name");
    is($page, 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY', "the limit clause");
}

# datetime_format
{
    my $oracle = DBIx::QuickORM::Dialect->for_name('oracle');

    my ($parser, $formatter) = $oracle->datetime_format;     # ('DateTime::Format::Pg', undef)

    is([$parser, $formatter], ['DateTime::Format::Pg', undef], "the formats");
}

done_testing;
