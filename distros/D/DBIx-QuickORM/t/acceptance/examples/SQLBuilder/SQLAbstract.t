# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/SQLBuilder/SQLAbstract.pm. Whenever
# an example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    # SYNOPSIS
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        sql_builder => 'DBIx::QuickORM::SQLBuilder::SQLAbstract',    # the default
    );

    my $builder = $orm->sql_builder;
    my $users   = $orm->handle('users')->source;
    my $dialect = $orm->connection->dialect;

    my ($sql, $binds) = $builder->select(
        $users,
        $dialect,
        where => {name => 'bob'},
        limit => 10,
    );
    # $sql:   SELECT * FROM "users" WHERE ( "name" = ? ) LIMIT 10
    # $binds: [['name', 'bob']]

    is($sql,   'SELECT * FROM "users" WHERE ( "name" = ? ) LIMIT 10', "SYNOPSIS: the SQL");
    is($binds, [['name', 'bob']],                                     "SYNOPSIS: the binds");

    # new
    {
        my $builder = DBIx::QuickORM::SQLBuilder::SQLAbstract->new;

        isa_ok($builder, ['DBIx::QuickORM::SQLBuilder::SQLAbstract'], "a builder");
    }

    # sqla
    {
        my ($sql, @binds) = $builder->sqla($dialect)->where({name => 'bob'});
        # $sql:   ' WHERE ( "name" = ? )'
        # @binds: (['name', 'bob'])

        is($sql,    ' WHERE ( "name" = ? )', "sqla: the SQL");
        is(\@binds, [['name', 'bob']],       "sqla: the binds");
    }

    # convert_where
    {
        use DBIx::QuickORM::Value qw/sql inflated raw/;

        my $where = $builder->convert_where({
            name  => sql('= lower(?)', 'BOB'),
            email => inflated(undef),
            id    => raw(5),
        });
        # {
        #     name  => \['= lower(?)', [undef, 'BOB']],
        #     email => undef,
        #     id    => {-value => raw(5)},
        # }

        is(
            $where,
            {
                name  => \['= lower(?)', [undef, 'BOB']],
                email => undef,
                id    => {-value => raw(5)},
            },
            "convert_where: markers in SQL::Abstract's forms",
        );
    }
};

done_testing;
