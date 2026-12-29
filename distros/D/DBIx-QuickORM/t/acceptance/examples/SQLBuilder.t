# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/SQLBuilder.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);
    $db->connect->do("INSERT INTO users (name) VALUES ('Bob')");

    # SYNOPSIS
    {
        my @statements;
        my $guard = on_execute { push @statements => $_[0] };

        package My::SQLBuilder;
        use parent 'DBIx::QuickORM::SQLBuilder';

        sub having_sql {
            my ($self, $dialect, $having, %opts) = @_;
            return ("HAVING ($having)");
        }

        sub order_by_sql {
            my ($self, $dialect, $order) = @_;
            my @fields = ref($order) ? @$order : ($order);
            return ('') unless @fields;
            return ('ORDER BY ' . join(', ' => map { $dialect->quote_identifier($_) } @fields));
        }

        package main;

        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            sql_builder => 'My::SQLBuilder',
        );

        # SELECT ... FROM "users" WHERE ( "name" = ? ) ORDER BY "name"
        my @bobs = $orm->handle('users')->where({name => 'Bob'})->order_by(['name'])->all;

        is(scalar(@bobs), 1, "SYNOPSIS: the handle found the row through it");
        like($statements[-1], qr{^SELECT .* FROM "users" WHERE \( "name" = \? \) ORDER BY "name"$}, "SYNOPSIS: the SELECT went through the builder");
    }

    my $orm = DBIx::QuickORM->new(credentials => \%credentials);

    # ATTRIBUTES AND METHODS
    my $builder = $orm->sql_builder;               # DBIx::QuickORM::SQLBuilder::SQLAbstract
    my $users   = $orm->handle('users')->source;
    my $dialect = $orm->connection->dialect;

    # select
    {
        my $posts = $orm->handle('posts')->source;

        my ($sql, $binds) = $builder->select(
            $posts,
            $dialect,
            fields => {
                user_id => 'user_id',
                posts   => ['count', 'id'],
            },
            group_by => ['user_id'],
            having   => {posts => {'>' => 1}},
            order_by => {-desc => 'posts'},
            offset   => 5,
        );
        # $sql: SELECT count("id") AS "posts", "user_id" AS "user_id" FROM "posts"
        #       GROUP BY "user_id" HAVING ( count("id") > ? ) ORDER BY "posts" DESC
        #       LIMIT 9223372036854775807 OFFSET 5
        # $binds: [['posts', 1]]

        is(
            $sql,
            'SELECT count("id") AS "posts", "user_id" AS "user_id" FROM "posts" GROUP BY "user_id" HAVING ( count("id") > ? ) ORDER BY "posts" DESC LIMIT 9223372036854775807 OFFSET 5',
            "select: the SQL",
        );
        is($binds, [['posts', 1]], "select: the binds");
    }

    # count
    {
        my ($sql, $binds) = $builder->count($users, $dialect, where => {name => 'bob'});
        # $sql:   SELECT COUNT(*) AS "count" FROM "users" WHERE ( "name" = ? )
        # $binds: [['name', 'bob']]

        is($sql,   'SELECT COUNT(*) AS "count" FROM "users" WHERE ( "name" = ? )', "count: the SQL");
        is($binds, [['name', 'bob']],                                              "count: the binds");
    }

    # update
    {
        use DBIx::QuickORM::Value qw/sql/;

        my ($sql, $binds) = $builder->update(
            $orm->handle('posts')->source,
            $dialect,
            {views => sql('views + ?', 1)},
            where => {id => 7},
        );
        # $sql:   UPDATE "posts" SET "views" = views + ? WHERE ( "id" = ? )
        # $binds: [[undef, 1], ['id', 7]]

        is($sql,   'UPDATE "posts" SET "views" = views + ? WHERE ( "id" = ? )', "update: the SQL");
        is($binds, [[undef, 1], ['id', 7]],                                     "update: the binds");
    }

    # delete
    {
        my ($sql, $binds) = $builder->delete($users, $dialect, where => {name => 'bob'});
        # $sql:   DELETE FROM "users" WHERE ( "name" = ? )
        # $binds: [['name', 'bob']]

        is($sql,   'DELETE FROM "users" WHERE ( "name" = ? )', "delete: the SQL");
        is($binds, [['name', 'bob']],                          "delete: the binds");
    }

    # combine_where
    {
        my $both = $builder->combine_where(
            op    => 'and',
            left  => {name => 'Bob'},
            right => 'id > 10 OR id < 5',
        );
        # {-and => [{name => 'Bob'}, \['( id > 10 OR id < 5 )']]}

        my $any = $builder->combine_where(
            op    => 'or',
            left  => {name => 'Bob'},
            right => {},
        );
        # {}

        is($both, {-and => [{name => 'Bob'}, \['( id > 10 OR id < 5 )']]}, "combine_where: a string side is grouped");
        is($any,  {},                                                      "combine_where: an empty side under or");
    }

};

done_testing;
