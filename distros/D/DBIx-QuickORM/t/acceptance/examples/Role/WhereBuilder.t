# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/WhereBuilder.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    $db->connect->do("INSERT INTO users (name) VALUES ('Ann'), ('Bob'), ('Cal')");
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    my @statements;
    my $guard = on_execute { push @statements => $_[0] };

    # SYNOPSIS
    package My::WhereBuilder::Ids;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::WhereBuilder';

    sub can_build_where {
        my ($class, $where) = @_;
        return 0 unless ref($where) eq 'HASH' && keys(%$where) == 1 && ref($where->{ids}) eq 'ARRAY';
        return !grep { !defined($_) || ref($_) || !m/^\d+\z/ } @{$where->{ids}};    # every id a plain integer
    }

    sub build_where {
        my ($class, $where, $source, $dialect) = @_;
        my @ids = @{$where->{ids}};
        return ('1 = 0', []) unless @ids;    # no ids match no rows, never every row

        my $id = $dialect->quote_identifier('id');    # assumes the key field is named id
        my $in = join ', ' => map { '?' } @ids;
        return ("$id IN ($in)", [map { ['id', $_] } @ids]);    # each bound as the id field
    }

    package main;

    # first in the ORM's chain, the defaults after it
    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        where_builders => [
            'My::WhereBuilder::Ids',
            'DBIx::QuickORM::WhereBuilder::RawSQL',
            'DBIx::QuickORM::WhereBuilder::Simple',
            'DBIx::QuickORM::WhereBuilder::SQLAbstract',
        ],
    );

    # SELECT ... FROM "users" WHERE "id" IN (?, ?)
    my @users = $orm->handle('users')
        ->where({ids => [1, 3]})
        ->all;

    # any other where falls through to the defaults
    my @bobs = $orm->handle('users')
        ->where({name => 'Bob'})
        ->all;

    like($statements[-2], qr/ FROM "users" WHERE "id" IN \(\?, \?\)$/, "the builder rendered the WHERE");
    is([sort map { $_->field('name') } @users], ['Ann', 'Cal'], "the rows with those ids");

    is([map { $_->field('name') } @bobs], ['Bob'], "a hashref falls through to the defaults");
    ok(!My::WhereBuilder::Ids->can_build_where({ids => [1, 'x']}), "it declines what it cannot build");
    {
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings => @_ };
        ok(!My::WhereBuilder::Ids->can_build_where({ids => [1, undef]}), "it declines an undef element");
        is(\@warnings, [], "without a warning");
    }

    is(
        [My::WhereBuilder::Ids->build_where({ids => [1, 3]}, $orm->handle('users')->source, $orm->connection->dialect)],
        ['"id" IN (?, ?)', [['id', 1], ['id', 3]]],
        "the builder's SQL and binds",
    );

    # no ids: no rows, through the configured chain
    is($orm->handle('users')->where({ids => []})->count, 0, "an empty id list matches no rows");
    is($orm->handle('users')->where({ids => []})->delete, 0, "and deletes none");
    is($orm->handle('users')->count, 3, "every row is still there");

    # handle chain
    my $by_id = $orm->handle('users')->where_builders(['My::WhereBuilder::Ids']);

    my @rows = $by_id->where({ids => [1, 3]})->all;

    is([sort map { $_->field('name') } @rows], ['Ann', 'Cal'], "a handle's own chain");
};

done_testing;
