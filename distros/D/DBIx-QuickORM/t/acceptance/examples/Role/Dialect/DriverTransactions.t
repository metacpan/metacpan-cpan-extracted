# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/Dialect/DriverTransactions.pm. Whenever
# an example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use DBIx::QuickORM::Dialect;

# SYNOPSIS
{

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

    package main;

    ok(Role::Tiny::does_role('My::Dialect', 'DBIx::QuickORM::Role::Dialect::DriverTransactions'), "The dialect composes the role");
}

done_testing;
