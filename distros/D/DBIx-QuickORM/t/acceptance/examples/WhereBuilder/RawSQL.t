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
    $orm->insert(users => {name => $_}) for qw/Ann Bob Bea/;
    $db->connect->do("SELECT setval('users_id_seq', 20)");
    $orm->insert(users => {name => 'Zed'});

    my @statements;
    my $guard = on_execute { push @statements => $_[0] };

    # SYNOPSIS
    {
        use DBIx::QuickORM::Value qw/sql/;

        # SELECT ... FROM "users" WHERE ( id > ? )
        my @rows = $orm->handle('users')
            ->where(sql('id > ?', 10))
            ->all;

        # A plain string is SQL with no binds. Pass values through sql() as above,
        # and never put untrusted input in a string like this one.
        my @named = $orm->handle('users')
            ->where("name LIKE 'B%'")
            ->all;

        like($statements[-2], qr/ FROM "users" WHERE \( id > \? \)$/, "an sql marker's SQL, in parentheses");
        is([map { $_->field('name') } @rows], ['Zed'], "its binds bound");

        is([sort map { $_->field('name') } @named], ['Bea', 'Bob'], "a plain string is SQL");
    }

    # can_build_where / build_where
    {
        use DBIx::QuickORM::Value qw/sql/;

        my $raw = 'DBIx::QuickORM::WhereBuilder::RawSQL';

        my $yes = $raw->can_build_where(sql('id > ?', 10));    # 1
        my $no  = $raw->can_build_where({name => 'Bob'});      # 0

        my ($sql, $binds) = $raw->build_where(
            sql('id > ?', 10),
            $orm->handle('users')->source,
            $orm->connection->dialect,
        );
        # $sql:   ( id > ? )
        # $binds: [[undef, 10]]

        is($yes,   1,             "an sql marker");
        is($no,    0,             "a hashref is declined");
        is($sql,   '( id > ? )',  "the SQL");
        is($binds, [[undef, 10]], "the binds");
    }
};

done_testing;
