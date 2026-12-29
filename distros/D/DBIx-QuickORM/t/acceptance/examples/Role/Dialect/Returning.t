# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/Dialect/Returning.pm. Whenever
# an example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use DBIx::QuickORM::Dialect;

# SYNOPSIS
{

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Dialect::Returning';

    package main;

    my $sql = My::Dialect->returning_write_sql(insert => 'INSERT INTO "users" ("name")', ' VALUES (?)', ['id']);
    # 'INSERT INTO "users" ("name") VALUES (?) RETURNING "id"'

    is($sql, 'INSERT INTO "users" ("name") VALUES (?) RETURNING "id"', "RETURNING at the end");
}

# supports_returning_insert
{
    my $returning = My::Dialect->supports_returning_insert;    # 1

    is($returning, 1, "INSERT returns rows");
}

# returning_write_sql
{
    my $sql = My::Dialect->returning_write_sql(delete => 'DELETE FROM "users"', ' WHERE "id" = ?', ['id']);
    # 'DELETE FROM "users" WHERE "id" = ? RETURNING "id"'

    is($sql, 'DELETE FROM "users" WHERE "id" = ? RETURNING "id"', "a DELETE that returns its keys");
}

done_testing;
