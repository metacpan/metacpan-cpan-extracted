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

    my @statements;
    my $guard = on_execute { push @statements => $_[0] };

    # SYNOPSIS
    {
        my $users = $orm->handle('users');

        # Taken
        my $bob  = $users->where({name         => 'Bob'});                    # WHERE ( "name" = ? )
        my $both = $users->where({name         => 'Bob', email => undef});    # WHERE ( ( "email" IS NULL AND "name" = ? ) )
        my $qual = $users->where({'users.name' => 'Bob'});                    # WHERE ( "users"."name" = ? )

        # Declined, left to the next builder
        my $like = $users->where({name => {-like => 'B%'}});                  # a value is a reference
        my $or   = $users->where({-or  => [{name => 'Bob'}]});                # a key is not a field name

        $bob->all;
        like($statements[-1], qr/ WHERE \( "name" = \? \)$/, "one field");
        $both->all;
        like($statements[-1], qr/ WHERE \( \( "email" IS NULL AND "name" = \? \) \)$/, "two fields, one undef");
        $qual->all;
        like($statements[-1], qr/ WHERE \( "users"\."name" = \? \)$/, "a qualified field");

        ok(!DBIx::QuickORM::WhereBuilder::Simple->can_build_where($like->where), "a reference value is declined");
        ok(!DBIx::QuickORM::WhereBuilder::Simple->can_build_where($or->where),   "-or is declined");
    }

    # can_build_where
    {
        my $simple = 'DBIx::QuickORM::WhereBuilder::Simple';

        my $yes = $simple->can_build_where({'users.name' => 'Bob'});                # 1
        my $no  = $simple->can_build_where({-or          => [{name => 'Bob'}]});    # 0

        is($yes, 1, "a qualified key");
        is($no,  0, "-or");
    }

    # build_where
    {
        my ($sql, $binds) = DBIx::QuickORM::WhereBuilder::Simple->build_where(
            {name => 'Bob', email => undef},
            $orm->handle('users')->source,
            $orm->connection->dialect,
        );
        # $sql:   ( ( "email" IS NULL AND "name" = ? ) )
        # $binds: [['name', 'Bob']]

        is($sql,   '( ( "email" IS NULL AND "name" = ? ) )', "the SQL");
        is($binds, [['name', 'Bob']],                        "the binds");
    }
};

done_testing;
