# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;

# The connection keeps the SQL of a read that holds only names. These tests check that two reads share a text only when
# their SQL is the same, and that each read sends its own values. An ORM with an SQL builder of its own keeps no text.

package My::SQLBuilder {
    use parent -norequire, 'DBIx::QuickORM::SQLBuilder::SQLAbstract';
}

package My::WhereBuilder {
    use parent -norequire, 'DBIx::QuickORM::WhereBuilder::Simple';
    sub build_where { ("'v$_[1]->{id}' = 'v1'", []) }
}

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, PrintError => 0});
$dbh->do('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT, age INTEGER)');
$dbh->do('CREATE TABLE pets (id INTEGER PRIMARY KEY, name TEXT, age INTEGER)');
$dbh->do('INSERT INTO users VALUES (?, ?, ?)', undef, $_, "user $_", $_ == 3 ? undef : 20 + $_) for 1 .. 5;
$dbh->do('INSERT INTO pets VALUES (?, ?, ?)',  undef, $_, "pet $_",  $_)                        for 1 .. 5;

my $orm   = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
my $fresh = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, sql_builder => 'My::SQLBuilder');
my $users = $orm->handle('users');
my $kept  = $orm->connection->{statements} //= {};

subtest same_as_the_builder => sub {
    my @sent;
    my $mock  = mock 'DBIx::QuickORM::Connection' => (before => [execute => sub { push @sent => [@_[2, 3]] }]);
    my @where = (undef, {}, {id => 1}, {id => undef}, {id => 1, name => 'user 1'}, {id => 1, name => undef}, {'users.id' => 2}, {id => {'>' => 3}}, {id => [1, 2]}, 'id > 3');
    my @order = (undef, 'id', 'name', {-asc => 'id'}, {-desc => 'id'}, {-desc => 'users.id'}, ['name', 'id'], \'id DESC');
    my %read  = (
        all  => sub { [$_[0]->all] },
        one  => sub { $_[0]->one },
        only => sub {
            eval { $_[0]->only }
        },
        limit     => sub { [$_[0]->limit(2)->all] },
        limit_one => sub { $_[0]->limit(1)->only },
        count     => sub { $_[0]->count }
    );

    # Twice, so that the second pass reads the texts that the first pass kept.
    for my $pass (1, 2) {
        for my $where (@where) {
            for my $order (@order) {
                for my $fields (undef, [], ['id'], ['age', 'name'], {n => [count => '*']}) {
                    for my $how (sort keys %read) {
                        my @got = map {
                            my $h = $_->handle('users');
                            $h    = $h->where($where)    if defined $where;
                            $h    = $h->order_by($order) if defined $order;
                            $h    = $h->fields($fields)  if $fields;
                            @sent = ();
                            my $rows = $read{$how}->($h);
                            [$rows, @sent];
                        } $orm, $fresh;
                        next unless Test2::Compare::compare(@got, \&Test2::Compare::strict_convert);
                        is($got[0], $got[1], "pass $pass: $got[1]->[1]->[0]");
                    }
                }
            }
        }
    }
    ok(scalar(keys %$kept), "The ORM kept texts");
    is($fresh->connection->{statements}, undef, "and the one with its own SQL builder kept none");
};

subtest own_values => sub {
    is([map { $users->where({id => $_})->first->{name} } 1 .. 3], ['user 1', 'user 2', 'user 3'], "Each read sends its own value");
    is($orm->handle('pets')->where({id => 2})->first->{name},     'pet 2',                        "Another table with the same fields has its own text");
    is($users->where({age => undef})->count,                      1,                              "NULL is a condition of its own");
    is($users->where({age => 21})->count,                         1,                              "and a value is another");

    my $where = {id => 1};
    is($users->where($where)->first->{name}, 'user 1', "A condition that the caller keeps");
    $where->{id} = 2;
    is($users->where($where)->first->{name}, 'user 2', "and gives another value");
    $where->{age} = 21;
    is($users->where($where)->first, undef, "or another field, is read again on each call");
};

subtest own_where_builder => sub {
    my $own = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, where_builders => ['My::WhereBuilder']);
    is([map { $own->handle('users')->where({id => $_})->count } 1, 2], [5, 0], "A where builder of the ORM may write values into the SQL");
    is([map { $users->where({id => $_})->where_builders(['My::WhereBuilder'])->count } 1, 2], [5, 0], "and so may one of a handle");
    is([map { $users->where({id => $_})->count } 1, 2], [1, 1], "The other handles do not read their texts");
};

subtest undef_order => sub {
    my $error;
    my $warnings = warnings {
        $error = dies { $users->order_by({-desc => undef})->first }
    };
    like($error, qr/no such column: DESC/, "An order without a field name gives the error of the database");
    is($warnings, [], "and no warning");
};

subtest temporary_tables => sub {
    my $make = sub { $orm->temp_table(name => 'short', pk => ['id'], {id => {db_type => 'integer'}, @_}) };
    my $old  = $make->(a => {db_type => 'integer'});
    $old->handle->insert({id => 1, a => 5});
    my $h = $old->handle;
    is([$h->where({id => 1})->all], [{id => 1, a => 5}], "A temporary table");
    is($h->where({id => 1})->count, 1,                   "is counted");
    $old->drop;

    my $new = $make->(b => {db_type => 'text'});
    $new->handle->insert({id => 1, b => 'x'});
    is([$orm->handle('short')->where({id => 1})->all], [{id => 1, b => 'x'}], "One that takes its name is read with its own fields");
    is($orm->handle('short')->where({id => 1})->count, 1,                     "and counted");
    like(dies { $h->where({id => 1})->count }, qr/The temporary table 'short' no longer exists: it was replaced/, "A handle of the first one still refuses to count the second");
    $new->drop;
};

subtest bounded => sub {
    $users->where({id => 1})->order_by('id')->first;
    my $before = keys %$kept;
    $users->where({id => $_})->order_by('id')->first for 100 .. 140;
    $users->where({id => {'>' => $_}})->first        for 100 .. 140;
    $users->order_by('id')->limit($_)->all           for 100 .. 140;
    eval { $users->order_by("nope$_")->first; 1 }    for 100 .. 140;
    is(scalar(keys %$kept), $before, "Values, limits, and names that are not fields add no text");
};

# This one is last, since it changes a table. Names are in backticks, because SQLite reads an unknown name in double
# quotes as a string.
subtest field_gone => sub {
    my $pet = sub { $orm->handle('pets')->where({id => 1})->first };
    is($pet->()->{age}, 1, "The first read keeps its SQL");
    $dbh->do($_) for 'DROP TABLE pets', 'CREATE TABLE pets (id INTEGER PRIMARY KEY, name TEXT)', "INSERT INTO pets VALUES (1, 'pet 1')";
    like(dies { $pet->() }, qr/no such column: age/, "When the table has lost a field, the same read dies");
};

done_testing;
