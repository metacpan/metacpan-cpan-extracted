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

        my @statements;
        my $guard = on_execute { push @statements => $_[0] };
        my $where = sub { $_[0]->all; $statements[-1] =~ s/^.* WHERE //r };

        # SYNOPSIS
        use DBIx::QuickORM::Value qw/sql/;

        my $users = $orm->handle('users');

        my $like    = $users->where({name => {-like => 'B%'}});              # ( "name" LIKE ? )
        my $range   = $users->where({id   => {'>'   => 10, '<' => 20}});     # ( ( "id" < ? AND "id" > ? ) )
        my $in      = $users->where({id   => {-in   => [1, 2, 3]}});         # ( "id" IN ( ?, ?, ? ) )
        my $ids     = $users->where({id   => [1, 2, 3]});                    # ( "id" IN ( ?, ?, ? ) )
        my $any     = $users->where([{name => 'Bob'}, {email => undef}]);    # ( ( "name" = ? OR "email" IS NULL ) )
        my $marker  = $users->where({id => {'>' => sql('? * 2', 5)}});       # ( "id" > ? * 2 )
        my $literal = $users->where({id => \['> ?', [id => 10]]});           # ( "id" > ? )

        # ( ( ( "id" = ? OR "id" > ? ) AND "name" = ? ) )
        my $mixed = $users->where({
            name => 'Bob',
            -or  => [
                {id => 2},
                {id => {'>' => 10}},
            ],
        });

        is($where->($like),    '( "name" LIKE ? )',                               "-like");
        is($where->($range),   '( ( "id" < ? AND "id" > ? ) )',                   "a range");
        is($where->($in),      '( "id" IN ( ?, ?, ? ) )',                         "-in");
        is($where->($ids),     '( "id" IN ( ?, ?, ? ) )',                         "an arrayref of values is IN");
        is($where->($any),     '( ( "name" = ? OR "email" IS NULL ) )',           "an arrayref is OR");
        is($where->($marker),  '( "id" > ? * 2 )',                                "an sql marker");
        is($where->($literal), '( "id" > ? )',                                    "literal SQL");
        is($where->($mixed),   '( ( ( "id" = ? OR "id" > ? ) AND "name" = ? ) )', "-or under AND");
    }

    # SYNOPSIS: the whole chain
    {
        my $orm = DBIx::QuickORM->new(
            credentials    => \%credentials,
            where_builders => ['DBIx::QuickORM::WhereBuilder::SQLAbstract'],
        );

        is($orm->where_builders, ['DBIx::QuickORM::WhereBuilder::SQLAbstract'], "the only builder");
    }

    my $orm = DBIx::QuickORM->new(credentials => \%credentials);

    # can_build_where
    {
        my $yes = DBIx::QuickORM::WhereBuilder::SQLAbstract->can_build_where({name => 'Bob'});    # 1

        is($yes, 1, "always true");
    }

    # build_where
    {
        my ($sql, $binds) = DBIx::QuickORM::WhereBuilder::SQLAbstract->build_where(
            {name => {-like => 'B%'}},
            $orm->handle('users')->source,
            $orm->connection->dialect,
        );
        # $sql:   ( "name" LIKE ? )
        # $binds: [['name', 'B%']]

        is($sql,   '( "name" LIKE ? )', "the SQL");
        is($binds, [['name', 'B%']],    "the binds");
    }
};

done_testing;
