# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/WhereBuilder/SQLAbstract.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    {
        my $orm = DBIx::QuickORM->new(credentials => \%credentials);
        my $add = sub { $orm->insert(users => {name => $_[0], email => $_[1]}) };
        $add->('Ann', undef);                # 1
        $add->('Bob', 'bob@example.com');    # 2
        $add->('Bea', undef);                # 3
        $add->('Cal', 'cal@example.com');    # 4
        $add->('Bob', 'bob5@example.com');   # 5
        $db->connect->do("SELECT setval('users_id_seq', 14)");
        $add->('Bob', 'bob15@example.com');  # 15
        $add->('Fay', 'fay@example.com');    # 16
        $db->connect->do("SELECT setval('users_id_seq', 24)");
        $add->('Gus', 'gus@example.com');    # 25

        # SYNOPSIS
        use DBIx::QuickORM::Value qw/sql/;

        my $users = $orm->handle('users');

        my $like  = $users->where({name => {-like => 'B%'}});
        my $range = $users->where({
            id => {
                '>' => 10,
                '<' => 20,
            },
        });
        my $in    = $users->where({id => {-in => [1, 2, 3]}});
        my $any   = $users->where([{name => 'Bob'}, {email => undef}]);    # an arrayref is OR
        my $mixed = $users->where({
            name => 'Bob',
            -or  => [
                {id => 2},
                {id => {'>' => 10}},
            ],
        });

        # value markers anywhere, and SQL::Abstract's literal SQL
        my $marker  = $users->where({id => {'>' => sql('? * 2', 5)}});
        my $literal = $users->where({id => \['> ?', [id => 10]]});    # binds as [$field, $value]

        my $ids = sub { [sort { $a <=> $b } map { $_->field('id') } $_[0]->all] };
        is($ids->($like),    [2, 3, 5, 15],    "-like");
        is($ids->($range),   [15, 16],         "both bounds of the range");
        is($ids->($in),      [1, 2, 3],        "-in");
        is($ids->($any),     [1, 2, 3, 5, 15], "an arrayref is OR: Bobs with an email, and others without one");
        is($ids->($mixed),   [2, 15],          "-or nested under AND: not Bob 5, not Fay or Gus");
        is($ids->($marker),  [15, 16, 25],     "an sql marker as a value");
        is($ids->($literal), [15, 16, 25],     "literal SQL");

        # SYNOPSIS: the whole chain
        {
            my $orm = DBIx::QuickORM->new(
                credentials    => \%credentials,
                where_builders => ['DBIx::QuickORM::WhereBuilder::SQLAbstract'],
            );

            is($orm->where_builders, ['DBIx::QuickORM::WhereBuilder::SQLAbstract'], "the only builder");
            is($orm->handle('users')->where({name => 'Bob'})->count, 3, "a hashref goes through it");
        }

        # build_where
        my ($sql, $binds) = DBIx::QuickORM::WhereBuilder::SQLAbstract->build_where(
            {name => {-like => 'B%'}},
            $orm->handle('users')->source,
            $orm->connection->dialect,
        );
        # $sql:   ( "name" LIKE ? )
        # $binds: [['name', 'B%']]

        is($sql,   '( "name" LIKE ? )', "the SQL");
        is($binds, [['name', 'B%']], "the binds");
    }
};

done_testing;
