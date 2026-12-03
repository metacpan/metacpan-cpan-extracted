# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/WhereBuilder/RawSQL.pm. Whenever an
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
        use DBIx::QuickORM::Value qw/sql/;

        my $users = $orm->handle('users');

        # Taken
        my $marker = $users->where(sql('id > ?', 10));    # WHERE ( id > ? )
        my $string = $users->where("name LIKE 'B%'");     # WHERE ( name LIKE 'B%' )

        # Declined, left to the next builder
        my $hash = $users->where({name => 'Bob'});

        $marker->all;
        like($statements[-1], qr/ WHERE \( id > \? \)$/, "an sql marker");
        $string->all;
        like($statements[-1], qr/ WHERE \( name LIKE 'B%' \)$/, "a string");
        ok(!DBIx::QuickORM::WhereBuilder::RawSQL->can_build_where($hash->where), "a hashref is declined");
    }

    # can_build_where
    {
        use DBIx::QuickORM::Value qw/sql/;

        my $raw = 'DBIx::QuickORM::WhereBuilder::RawSQL';

        my $yes = $raw->can_build_where(sql('id > ?', 10));    # 1
        my $no  = $raw->can_build_where({name => 'Bob'});      # 0

        is($yes, 1, "an sql marker");
        is($no,  0, "a hashref");
    }

    # build_where
    {
        my ($sql, $binds) = DBIx::QuickORM::WhereBuilder::RawSQL->build_where(
            sql('id > ?', 10),
            $orm->handle('users')->source,
            $orm->connection->dialect,
        );
        # $sql:   ( id > ? )
        # $binds: [[undef, 10]]

        is($sql,   '( id > ? )',  "the SQL");
        is($binds, [[undef, 10]], "the binds");
    }
};

done_testing;
