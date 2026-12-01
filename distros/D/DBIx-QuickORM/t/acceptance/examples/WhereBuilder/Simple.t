# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/WhereBuilder/Simple.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
    $orm->insert(users => {name => 'Bob'});
    $orm->insert(users => {name => 'Bob', email => 'bob@example.com'});

    my @statements;
    my $guard = on_execute { push @statements => $_[0] };

    # SYNOPSIS
    # SELECT ... FROM "users" WHERE ( ( "email" IS NULL AND "name" = ? ) )
    my @rows = $orm->handle('users')
        ->where({
            name  => 'Bob',
            email => undef,
        })
        ->all;

    # declined, left to the next builder: a value is a reference
    my $like = $orm->handle('users')->where({name => {-like => 'B%'}});

    like($statements[-1], qr/ FROM "users" WHERE \( \( "email" IS NULL AND "name" = \? \) \)$/, "the WHERE");
    is(scalar(@rows), 1, "only the Bob without an email");

    ok(!DBIx::QuickORM::WhereBuilder::Simple->can_build_where($like->where), "declined");
    is($like->count, 2, "the next builder built it");

    # can_build_where / build_where
    my $simple = 'DBIx::QuickORM::WhereBuilder::Simple';

    my $yes = $simple->can_build_where({'users.name' => 'Bob'});       # 1: table.field keys too
    my $no  = $simple->can_build_where({-or => [{name => 'Bob'}]});    # 0

    my ($sql, $binds) = $simple->build_where(
        {
            name  => 'Bob',
            email => undef,
        },
        $orm->handle('users')->source,
        $orm->connection->dialect,
    );
    # $sql:   ( ( "email" IS NULL AND "name" = ? ) )
    # $binds: [['name', 'Bob']]    # IS NULL takes no bind

    is($yes,   1,                                          "a qualified key");
    is($no,    0,                                          "-or is declined");
    is($sql,   '( ( "email" IS NULL AND "name" = ? ) )',   "the SQL");
    is($binds, [['name', 'Bob']],                          "the binds");
};

done_testing;
