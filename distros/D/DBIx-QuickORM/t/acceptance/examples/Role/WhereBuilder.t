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

    # SYNOPSIS: the default chain
    {
        my $orm = DBIx::QuickORM->new(credentials => \%credentials);

        use DBIx::QuickORM::Value qw/sql/;

        my $users = $orm->handle('users');

        my $marker = $users->where(sql('id > ?', 10));                  # RawSQL
        my $string = $users->where("name LIKE 'B%'");                   # RawSQL
        my $equal  = $users->where({name => 'Bob', email => undef});    # Simple
        my $like   = $users->where({name => {-like => 'B%'}});          # SQLAbstract
        my $any    = $users->where([{name => 'Bob'}, {id => 1}]);       # SQLAbstract

        my $taker = sub {
            my ($where) = @_;
            my ($wb)    = grep { $_->can_build_where($where) } @{$orm->where_builders};
            return $wb =~ s/^.*:://r;
        };
        is($taker->($marker->where), 'RawSQL',      "an sql marker");
        is($taker->($string->where), 'RawSQL',      "a string");
        is($taker->($equal->where),  'Simple',      "plain values");
        is($taker->($like->where),   'SQLAbstract', "an operator");
        is($taker->($any->where),    'SQLAbstract', "an arrayref");
    }

    my @statements;
    my $guard = on_execute { push @statements => $_[0] };

    # SYNOPSIS: a builder
    package My::WhereBuilder::Ids;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::WhereBuilder';

    sub can_build_where {
        my ($class, $where) = @_;
        return 0 unless ref($where) eq 'HASH' && keys(%$where) == 1 && ref($where->{ids}) eq 'ARRAY';
        return !grep { !defined($_) || ref($_) || !m/^[0-9]+\z/ } @{$where->{ids}};    # true only if every id is a plain integer
    }

    sub build_where {
        my ($class, $where, $source, $dialect) = @_;
        my @ids = @{$where->{ids}};
        return ('1 = 0', []) unless @ids;                                              # with no ids, match no rows, never every row

        my $id = $dialect->quote_identifier('id');
        my $in = join ', ' => map { '?' } @ids;
        return ("$id IN ($in)", [map { ['id', $_] } @ids]);
    }

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        where_builders => [
            'My::WhereBuilder::Ids',
            'DBIx::QuickORM::WhereBuilder::RawSQL',
            'DBIx::QuickORM::WhereBuilder::Simple',
            'DBIx::QuickORM::WhereBuilder::SQLAbstract',
        ],
    );

    my @users = $orm->handle('users')->where({ids  => [1, 3]})->all;    # WHERE "id" IN (?, ?)
    my @bobs  = $orm->handle('users')->where({name => 'Bob'})->all;     # Simple takes it

    like($statements[-2], qr/ WHERE "id" IN \(\?, \?\)$/, "the builder rendered the WHERE");
    is([sort map { $_->field('name') } @users], ['Ann', 'Cal'], "the rows with those ids");
    is([map { $_->field('name') } @bobs],       ['Bob'],        "a hashref falls through to the defaults");

    # SYNOPSIS: a handle's own chain
    {
        my @rows = $orm->handle('users')->where_builders(['My::WhereBuilder::Ids'])->where({ids => [1, 3]})->all;

        is([sort map { $_->field('name') } @rows], ['Ann', 'Cal'], "a handle's own chain");
    }

    # can_build_where
    {
        my $yes = My::WhereBuilder::Ids->can_build_where({ids  => [1, 3]});    # true
        my $no  = My::WhereBuilder::Ids->can_build_where({name => 'Bob'});     # false

        ok($yes, "true for its form");
        ok(!$no, "false for another");
    }

    # build_where
    {
        my ($sql, $binds) = My::WhereBuilder::Ids->build_where(
            {ids => [1, 3]},
            $orm->handle('users')->source,
            $orm->connection->dialect,
        );
        # $sql:   "id" IN (?, ?)
        # $binds: [['id', 1], ['id', 3]]

        is($sql,   '"id" IN (?, ?)',       "the SQL");
        is($binds, [['id', 1], ['id', 3]], "the binds");
    }
};

done_testing;
