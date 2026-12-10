# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/raw inflated binary sql/;

# Records each request a handle sends, then builds it as the default builder does.
package My::Recorder {
    use parent 'DBIx::QuickORM::SQLBuilder::SQLAbstract';
    our @CALLS;
    for my $method (qw/select count update delete combine_where/) {
        no strict 'refs';
        my $super = "DBIx::QuickORM::SQLBuilder::SQLAbstract::$method";
        *{$method} = sub { my $self = shift; push @CALLS => [$method, @_]; $self->$super(@_) };
    }
}

# Takes only {ids => [...]}, so a where reaches it only through the chain.
package My::WhereIds {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::WhereBuilder';
    sub can_build_where { ref($_[1]) eq 'HASH' && keys(%{$_[1]}) == 1 && ref($_[1]->{ids}) eq 'ARRAY' }

    sub build_where {
        my ($class, $where, $source, $dialect) = @_;
        my @ids = @{$where->{ids}};
        return ('1 = 0',                                                                           []) unless @ids;
        return ($dialect->quote_identifier('id') . ' IN (' . join(', ' => map { '?' } @ids) . ')', [map { ['id', $_] } @ids]);
    }
}

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT, kind TEXT, prefs TEXT)");
$dbh->do("INSERT INTO t (id, name, kind) VALUES ($_, 'n$_', 'k" . ($_ % 2) . "')") for 1 .. 4;

my $orm = DBIx::QuickORM->new(
    dbh            => $dbh,
    row_class      => undef,
    sql_builder    => 'My::Recorder',
    types          => {t => {prefs => 'JSON'}},
    where_builders => ['My::WhereIds', map { "DBIx::QuickORM::WhereBuilder::$_" } qw/RawSQL Simple SQLAbstract/],
);

# The request (everything after source and dialect) of the first call to $method.
sub sent {
    my ($method) = @_;
    my ($call)   = grep { $_->[0] eq $method } @My::Recorder::CALLS;
    return $call;
}

subtest select => sub {
    local @My::Recorder::CALLS;
    my @rows = $orm->handle('t')->fields(['name'])->where({name => 'n1'})->all;
    my $call = sent('select');
    is({@{$call}[3 .. $#$call]}, {fields => ['name', 'id'], where => {name => 'n1'}, where_builders => $orm->where_builders, arrays_as => 'in'}, "A table handle adds the primary key to its fields, and sends the ORM's where builders with its where");

    @My::Recorder::CALLS = ();
    my @q = $orm->handle(\'SELECT id FROM t')->where({id => 1})->all;
    $call = sent('select');
    is({@{$call}[3 .. $#$call]}, {where => {id => 1}, where_builders => $orm->where_builders, arrays_as => 'in'}, "A query source with no fields set sends no fields");
    is([map { $_->{id} } @q],    [1],                                                                             "and its where applies");

    @My::Recorder::CALLS = ();
    my @g = $orm->handle('t')->group_by('kind')->order_by('kind')->all;
    $call = sent('select');
    my %request = @{$call}[3 .. $#$call];
    is($request{fields},   {kind => 'kind'},                 "A grouped handle sends its group_by fields as computed fields");
    is($request{group_by}, ['kind'],                         "with the group_by");
    is(\@g,                [{kind => 'k0'}, {kind => 'k1'}], "which select the groups");
};

subtest update_values => sub {
    local @My::Recorder::CALLS;
    my $h = $orm->handle('t')->where({id => 1});

    is($h->update({name => raw('r'), prefs => inflated({a => 1})}), 1, "The update runs");
    my $values = sent('update')->[3];
    is($values->{name},  'r',       "A raw() marker arrives unwrapped");
    is($values->{prefs}, '{"a":1}', "An inflated() marker arrives deflated by the field's type");

    @My::Recorder::CALLS = ();
    $h->update({prefs => {b => 2}});
    is(sent('update')->[3]->{prefs},                              '{"b":2}', "An inflated value arrives deflated too");
    is($dbh->selectrow_array('SELECT prefs FROM t WHERE id = 1'), '{"b":2}', "and is written");

    @My::Recorder::CALLS = ();
    my ($s, $b) = (sql('name || ?', '!'), binary('B'));
    $h->update({name => $s, kind => $b});
    $values = sent('update')->[3];
    ref_is($values->{name}, $s, "An sql() marker arrives as given");
    ref_is($values->{kind}, $b, "and so does a binary() marker");
    is($dbh->selectrow_array('SELECT name FROM t WHERE id = 1'), 'r!', "The sql() marker runs as SQL");

    my $where = sent('update');
    is({@{$where}[4 .. $#$where]}, {where => {id => 1}, where_builders => $orm->where_builders, arrays_as => 'in'}, "The handle's where goes with its where builders");
};

subtest chain_on_count_and_delete => sub {
    local @My::Recorder::CALLS;
    my $ids = $orm->handle('t')->where({ids => [2, 3]});
    is($ids->count, 2, "count renders its where through the chain");
    my $count = sent('count');
    is({@{$count}[3 .. $#$count]}->{where_builders}, $orm->where_builders, "sending the chain");

    is($orm->handle('t')->where({ids => []})->delete,   0, "delete renders its where through the chain too");
    is($dbh->selectrow_array('SELECT COUNT(*) FROM t'), 4, "so a where matching nothing deletes nothing");

    is($ids->delete,                                             2,      "and a where matching rows deletes them");
    is($dbh->selectcol_arrayref('SELECT id FROM t ORDER BY id'), [1, 4], "only them");
};

done_testing;
