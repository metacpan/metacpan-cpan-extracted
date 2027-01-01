# Test origin: AI
use Test2::V0;
use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use File::Temp();
use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/on_execute/;

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT, bio TEXT)");
$dbh->do("CREATE TABLE pairs (a INTEGER NOT NULL, b INTEGER NOT NULL, v INTEGER, PRIMARY KEY (a, b))");
$dbh->do("CREATE TABLE codes (code TEXT COLLATE NOCASE PRIMARY KEY, n INTEGER)");
$dbh->do("CREATE TABLE tokens (id TEXT PRIMARY KEY, n INTEGER)");
$dbh->do("CREATE TABLE loose (x INTEGER)");
$dbh->do("INSERT INTO users (id, name, bio) VALUES " . join(', ' => map { "($_, 'u$_', 'bio $_')" } 1 .. 20));
$dbh->do("INSERT INTO pairs (a, b, v) VALUES " . join(', ' => map { "($_, $_, $_)" } 1 .. 1200));
$dbh->do("INSERT INTO codes (code, n) VALUES ('ABC', 1), ('xyz', 2)");
$dbh->do("INSERT INTO tokens (id, n) VALUES ('6f1c2b8e-1d3a-4c5b-9e7f-0a1b2c3d4e5f', 1)");

my $orm   = DBIx::QuickORM->new(dbh => $dbh, types => {tokens => {id => 'UUID'}});
my $users = $orm->handle('users');

# Runs $code and returns the SELECTs it sent, then what it returned.
sub selects {
    my ($code) = @_;
    my @sql;
    my $guard = on_execute { push @sql => $_[0] if $_[0] =~ m/^\s*SELECT\b/i };
    my $out   = $code->();
    return (\@sql, $out);
}

sub ids { [map { defined($_) ? $_->field('id') : undef } @{$_[0]}] }

subtest order_and_misses => sub {
    my ($sql, $rows) = selects(sub { $users->find_many([3, 99, 1, 2]) });
    is(ids($rows),    [3, undef, 1, 2], "one slot per key, in input order, undef for a miss");
    is(scalar(@$sql), 1,                "one query for all the keys");
    like($sql->[0], qr/WHERE `id` IN \(\?, \?, \?, \?\)$/, "an IN list of the keys");

    ($sql, $rows) = selects(sub { $users->find_many([]) });
    is($rows, [], "an empty list returns an empty arrayref");
    is($sql,  [], "and sends no query");
};

subtest duplicates => sub {
    my ($sql, $rows) = selects(sub { $users->no_cache->ignore_cache->find_many([5, 6, 5]) });
    is(ids($rows), [5, 6, 5], "a duplicate key fills each of its slots");
    ref_is($rows->[0], $rows->[2], "with the same row object");
    like($sql->[0], qr/IN \(\?, \?\)$/, "and is read once");
};

subtest cache => sub {
    my $held = $users->find_many([7, 8]);
    my ($sql, $rows) = selects(sub { $users->find_many([7, 8]) });
    is($sql, [], "held rows come from the row cache with no query");
    ref_is($rows->[0]->row_data, $held->[0]->row_data, "the canonical row data");

    ($sql, $rows) = selects(sub { $users->find_many([7, 9, 8, 10]) });
    is(ids($rows), [7, 9, 8, 10], "a mix of held and new keys");
    like($sql->[0], qr/IN \(\?, \?\)$/, "queries only the keys not held");

    ($sql) = selects(sub { $users->find_many([7, 8], cache => 0) });
    is(scalar(@$sql), 1, "cache => 0 reads the database");
    ($sql) = selects(sub { $users->ignore_cache->find_many([7, 8]) });
    is(scalar(@$sql), 1, "and so does an ignore_cache() handle");
    ($sql) = selects(sub { $users->ignore_cache->find_many([7, 8], cache => 1) });
    is($sql, [], "unless the call passes cache => 1");

    ($sql, $rows) = selects(sub { $users->ignore_cache->find_many([7, 11], db => 0) });
    is(ids($rows), [7, undef], "db => 0 returns only the held rows");
    is($sql,       [],         "with no query, even on an ignore_cache() handle");

    like(dies { $users->find_many([1], cache => 0, db => 0) }, qr/^find_many\(\) needs 'cache' or 'db' to be true/, "cache => 0 with db => 0 croaks");
};

subtest fields => sub {
    my $lean = $users->find_many([12], fields => ['name'])->[0];
    is($lean->row_data, {id => 12, name => 'u12'}, "fields reads those fields and the primary key");
    my ($sql) = selects(sub { $users->fields(['name'])->find_many([12]) });
    is($sql, [], "the handle's fields() list is used, and the held row has them");
    ($sql) = selects(sub { $users->find_many([12]) });
    is(scalar(@$sql), 1, "a held row lacking a default field counts as a miss");
    like(dies { $users->fields({n => [count => '*']})->find_many([1]) }, qr/^find_many\(\) reads table rows, so the handle cannot have computed fields/, "croaks on computed fields");
};

subtest row_forms => sub {
    my $data = $users->data_only->find_many([1, 1]);
    is($data->[0]->{name}, 'u1', "data_only() returns hashrefs");
    ok(!$orm->is_canon(users => $data->[0]), "copies, not the row cache's own hash");
    my $canon = $users->data_only(canonical => 1)->find_many([1])->[0];
    ok($orm->is_canon(users => $canon), "canonical => 1 returns the row cache's own hash");
};

subtest compound => sub {
    my $pairs = $orm->handle('pairs');
    my $row   = $pairs->find([4, 4]);
    my ($sql, $rows) = selects(sub { $pairs->find_many([{a => 2, b => 2}, [3, 3], $row, [1, 2]], cache => 0) });
    is([map { $_ && $_->field('v') } @$rows], [2, 3, 4, undef], "every key form, and a miss");
    like($sql->[0], qr/WHERE \(`a` = \? AND `b` = \?\) OR \(`a` = \? AND `b` = \?\)/, "ORed groups of the key fields");

    ($sql, $rows) = selects(sub {
        $pairs->find_many([map { [$_, $_] } 1 .. 1200], cache => 0);
    });
    is(scalar(grep { defined } @$rows), 1200, "1200 compound keys");
    is(scalar(@$sql),                   3,    "in queries of at most 500 groups, which SQLite accepts");
};

subtest chunks => sub {
    no warnings qw/redefine once/;
    is(ref($orm->connection->dialect), 'DBIx::QuickORM::Dialect::SQLite', "the SQLite dialect, whose limits this test replaces");
    {
        local *DBIx::QuickORM::Dialect::SQLite::bind_limit = sub { 3 };
        my ($sql, $rows) = selects(sub { $users->find_many([1 .. 7], cache => 0) });
        is(ids($rows),    [1 .. 7], "every key is read");
        is(scalar(@$sql), 3,        "in chunks of bind_limit() keys");
    }
    {
        local *DBIx::QuickORM::Dialect::SQLite::byte_limit = sub { 40 };
        my ($sql) = selects(sub { $users->find_many([1 .. 4], cache => 0) });
        is(scalar(@$sql), 2, "a chunk also stops at byte_limit()");
    }
};

subtest collation => sub {
    my $codes = $orm->handle('codes');
    my ($sql, $rows) = selects(sub { $codes->find_many(['abc', 'nope'], cache => 0) });
    is([map { $_ && $_->field('code') } @$rows], ['ABC', undef], "a key finds a row the database stores in another form");
    is(scalar(@$sql),                            3,              "each unmatched key is read once more by itself");

    ($sql, $rows) = selects(sub { $codes->find_many(['ABC', 'nope'], cache => 0) });
    is([map { $_ && $_->field('code') } @$rows], ['ABC', undef], "keys in the stored form");
    is(scalar(@$sql),                            1,              "no second read when every row read matches a key");
};

subtest typed_key => sub {
    my $rows = $orm->handle('tokens')->find_many(['6F1C2B8E-1D3A-4C5B-9E7F-0A1B2C3D4E5F']);
    is($rows->[0] && $rows->[0]->field('n'), 1, "a typed key matches in any form its type accepts");
    $rows = $orm->handle('tokens')->find_many(['6F1C2B8E-1D3A-4C5B-9E7F-0A1B2C3D4E5F'], raw => 1, cache => 0);
    is($rows, [undef], "with raw => 1 the key is sent as given, so the upper-case text finds no row");
};

subtest rolled_back => sub {
    my $row;
    $orm->txn(sub { $row = $users->insert({name => 'brief'}); $_[0]->rollback });
    like(dies { $users->find_many([$row]) },           qr/^Cannot fetch the row data for 'users'/, "croaks on a row from a rolled-back transaction");
    like(dies { $users->find_many([$row->row_data]) }, qr/^Cannot fetch the row data for 'users'/, "croaks on row data from a rolled-back transaction");
    like(dies { $orm->find(users => $row->row_data) }, qr/^Cannot fetch the row data for 'users'/, "so does find()");
};

subtest gone => sub {
    my $row = $users->find(20);
    $dbh->do("DELETE FROM users WHERE id = 20");
    is($users->find_many([$row], cache => 0), [undef], "a deleted row is a miss");
    ok($row->was_deleted, "and a row object passed as the key knows its row was deleted");
};

subtest transaction => sub {
    $orm->txn(sub {
        $orm->update_row(users => $users->find(13), {name => 'inside'});
        is($users->find_many([13])->[0]->field('name'), 'inside', "a transaction's own writes");
        $_[0]->rollback;
    });
    is($users->find_many([13])->[0]->field('name'), 'u13', "and not after a rollback");
};

subtest refusals => sub {
    like(dies { $users->find_many(1) },                                      qr/^find_many\(\) takes an arrayref of keys/,                                             "keys must be an arrayref");
    like(dies { $users->find_many([1], 'cache') },                           qr/^Odd number of options to find_many\(\)/,                                              "options come in pairs");
    like(dies { $users->find_many([1], bogus => 1) },                        qr/^Unknown argument\(s\) to find_many\(\): bogus\. It takes: cache, db, fields, raw at/, "croaks on an unknown option");
    like(dies { $users->where({id => 1})->find_many([1]) },                  qr/^find_many\(\) works on the whole table, but the handle has a where/,                  "croaks on a handle with where()");
    like(dies { $users->order_by('id')->find_many([1]) },                    qr/^find_many\(\) works on the whole table, but the handle has a order_by/,               "croaks on a handle with order_by()");
    like(dies { $users->find_many([undef]) },                                qr/missing or undef/,                                                                     "croaks on an undef key");
    like(dies { $orm->handle('loose')->find_many([1]) },                     qr/has no primary key/,                                                                   "croaks on a table without a primary key");
    like(dies { $users->join('pairs', via => {id => 'a'})->find_many([1]) }, qr/^find_many\(\) needs a handle on a table/,                                             "croaks on a join");
};

subtest replica_and_modes => sub {
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $dsn = "dbi:SQLite:dbname=$dir/db.sqlite";
    DBI->connect($dsn, '', '', {RaiseError => 1})->do("CREATE TABLE t (id INTEGER PRIMARY KEY)");
    my $pooled = DBIx::QuickORM->new(pool => [primary => {dsn => $dsn, primary => 1}, copy => {dsn => $dsn, replica => 1}]);
    my $t      = $pooled->handle('t');
    like(dies { $t->replica->find_many([1]) }, qr/^find_many\(\) cannot run on a replica handle\. Call no_replica\(\) on the handle first/,                                   "croaks on a replica handle");
    like(dies { $t->forked->find_many([1]) },  qr/^find_many\(\) returns its rows at once, so it cannot run on a handle with forked\(\)\. Call sync\(\) on the handle first/, "croaks on a handle with a background mode");
};

subtest scoped => sub {
    my $scoped = DBIx::QuickORM->new(dbh => $dbh, lookup => 'Scoped');
    my ($sql, $rows) = selects(sub { $scoped->handle('users')->find_many([1, 2, 1]) });
    is(ids($rows),    [1, 2, 1], "a lookup table that caches nothing");
    is(scalar(@$sql), 1,         "reads every key from the database");
    ref_is($rows->[0], $rows->[2], "and duplicates still share a row object");
};

done_testing;
