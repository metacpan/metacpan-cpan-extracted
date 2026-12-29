# Test origin: AI
use Test2::V0;
use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/raw/;

# A row passed as a key to find(), find_many(), or refresh_row() changes state only when it belongs to the ORM and
# table that read it. Rows of another table or ORM are only a source of key values.

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
$dbh->do("CREATE TABLE user_ext (id INTEGER PRIMARY KEY, note TEXT)");
$dbh->do("INSERT INTO users (id, name) VALUES (1, 'a'), (2, 'b'), (3, 'c')");
$dbh->do("INSERT INTO user_ext (id, note) VALUES (1, 'x')");

my $orm       = DBIx::QuickORM->new(dbh => $dbh);
my $other_dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$other_dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
my $other = DBIx::QuickORM->new(dbh => $other_dbh);

my %calls = (
    find      => sub { my ($o, $table, $key) = @_; $o->handle($table)->find($key, cache => 0) },
    find_many => sub { my ($o, $table, $key) = @_; $o->handle($table)->find_many([$key], cache => 0)->[0] },
    refresh   => sub { my ($o, $table, $key) = @_; $o->refresh_row($table, $key, cache => 0) },
    h_refresh => sub { my ($o, $table, $key) = @_; $o->handle($table)->refresh_row($key, cache => 0) },
);

for my $name (sort keys %calls) {
    my $call = $calls{$name};

    subtest "$name, another table" => sub {
        my ($ann, $bob) = map { $orm->find(users => $_) } 1, 2;
        is($call->($orm, user_ext => $ann)->field('note'), 'x',   "a row of another table is a source of key values");
        is($call->($orm, user_ext => $bob),                undef, "a miss");
        ok(!$bob->was_deleted,                     "leaves the row of the other table alone");
        ok(lives { $bob->update({name => 'b2'}) }, "so it can still be updated") or note($@);
        is($ann->field('name'), 'a',     "and a hit leaves its data alone");
        is($ann->table,         'users', "and its table");
    };

    subtest "$name, another ORM" => sub {
        my $cat = $orm->find(users => 3);
        is($call->($other, users => $cat), undef, "a row of another ORM misses in this one");
        ok(!$cat->was_deleted, "and keeps its state");
        is($call->($other, users => $cat->row_data), undef, "so does its row data");
        ok(!$cat->was_deleted, "which also keeps its state");
    };

    subtest "$name, this ORM and table" => sub {
        my $row = $orm->insert(users => {name => "gone $name"});
        $dbh->do("DELETE FROM users WHERE id = ?", undef, $row->field('id'));
        is($call->($orm, users => $row), undef, "a deleted row is a miss");
        ok($row->was_deleted, "and a row object of this ORM and table knows its row was deleted");

        my $data = $orm->insert(users => {name => "gone data $name"}, data => 1, canonical => 1);
        $dbh->do("DELETE FROM users WHERE id = ?", undef, $data->{id});
        is($call->($orm, users => $data), undef, "canonical row data misses too");
        ok($orm->connection->row_states->state($data), "and is marked deleted");

        my $copy = $orm->insert(users => {name => "copy $name"}, data => 1);
        $dbh->do("DELETE FROM users WHERE id = ?", undef, $copy->{id});
        is($call->($orm, users => $copy), undef, "a copy of row data misses");
        ok(!$orm->connection->row_states->state($copy), "and is only a source of key values");
    };
}

subtest marker_keys => sub {
    is($orm->find(users => {id => raw('1')})->field('id'),                     1, "find() takes a hash key holding a raw() marker");
    is($orm->refresh_row(users => {id => raw('1')})->field('id'),              1, "so does refresh_row()");
    is($orm->handle('users')->find_many([{id => raw('1')}])->[0]->field('id'), 1, "so does find_many()");
};

subtest user_ext => sub {
    my @users = map { $orm->find(users => $_) } 1 .. 3;
    my $ext   = $orm->handle('user_ext')->find_many(\@users);
    is([map { $_ && $_->field('id') } @$ext], [1, undef, undef], "find_many() reads the rows of another table for a list of rows");
    ok(!(grep { $_->was_deleted } @users),                                 "and marks none of them deleted");
    ok(lives { $_->update({name => $_->field('name') . '!'}) for @users }, "so every one can still be updated") or note($@);
};

done_testing;
