# Test origin: AI
use Test2::V0;
use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/on_execute/;

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
$dbh->do("CREATE TABLE posts (id INTEGER PRIMARY KEY, user_id INTEGER REFERENCES users(id))");
$dbh->do("INSERT INTO users (id, name) VALUES (1, 'Ann'), (2, 'Bob')");
$dbh->do("INSERT INTO posts (id, user_id) VALUES (1, 1)");

my $orm = DBIx::QuickORM->new(dbh => $dbh, retain_cache => 1);

# Runs $code and returns how many SELECTs it sent, then what it returned.
sub selects {
    my ($code) = @_;
    my $n      = 0;
    my $guard  = on_execute { $n++ if $_[0] =~ m/^\s*SELECT\b/i };
    my @out    = $code->();
    return ($n, @out);
}

my $users = $orm->handle('users');
my $ann   = $users->find(1);

subtest find => sub {
    my ($n, $row) = selects(sub { $users->find(1) });
    is($n, 0, "find() on a plain handle uses the lookup table");

    ($n, $row) = selects(sub { $users->ignore_cache->find(1) });
    is($n, 1, "find() on an ignore_cache() handle reads the database");
    ref_is($row->row_data, $ann->row_data, "and returns the canonical row");

    ($n) = selects(sub { $users->ignore_cache->find(1, cache => 1) });
    is($n, 0, "a cache argument to find() overrides ignore_cache()");

    ($n) = selects(sub { $users->ignore_cache->read_cache->find(1) });
    is($n, 0, "read_cache() undoes ignore_cache()");

    ($n, $row) = selects(sub { $users->ignore_cache->find(1, db => 0) });
    is($n, 0, "db => 0 passed to find() overrides ignore_cache(), since it can only mean read the cache");
    ref_is($row->row_data, $ann->row_data, "and returns the cached row");

    my $line;
    my $err = dies { $line = __LINE__; $users->ignore_cache->find(1, cache => 0, db => 0) };
    like($err, qr/^find\(\) needs 'cache' or 'db' to be true/, "find() given cache => 0 and db => 0 croaks, naming find()");
    like($err, qr/at \Q${\__FILE__}\E line $line\.$/m,         "at the caller's line");
    $err = dies { $line = __LINE__; $orm->find(users => 1, cache => 0, db => 0) };
    like($err, qr/^find\(\) needs 'cache' or 'db' to be true/, "and so does find() on the ORM");
    like($err, qr/at \Q${\__FILE__}\E line $line\.$/m,         "at the caller's line");

    ($n, $row) = selects(sub { $orm->find(users => 1, cache => undef, db => 0) });
    is($n, 0, "an undef cache means the default, so find() reads the cache");
    ref_is($row->row_data, $ann->row_data, "and returns that cached row");
    ($n) = selects(sub { $orm->find(users => 1, cache => 0, db => undef) });
    is($n, 1, "and an undef db means the default, so find() reads the database");
    ($n) = selects(sub { $users->ignore_cache->find(1, cache => undef) });
    is($n, 1, "an undef cache on an ignore_cache() handle keeps the handle's default");
};

subtest refresh_row => sub {
    my ($n) = selects(sub { $users->refresh_row($ann) });
    is($n, 0, "refresh_row() on a plain handle uses the lookup table");

    ($n) = selects(sub { $users->ignore_cache->refresh_row($ann) });
    is($n, 1, "refresh_row() on an ignore_cache() handle reads the database");

    ($n) = selects(sub { $users->ignore_cache->refresh_row($ann, cache => 1) });
    is($n, 0, "a cache argument to refresh_row() overrides ignore_cache()");

    like(dies { $users->ignore_cache->refresh_row($ann, db => 0) }, qr/^refresh_row\(\) needs 'cache' or 'db' to be true/, "db => 0 does not override ignore_cache() on refresh_row()");
};

subtest follow_fk => sub {
    my $post   = $orm->find(posts => 1);
    my $follow = $post->follow_fk('users');

    for my $read (qw/one only/) {
        my ($n, $row) = selects(sub { $follow->$read });
        is($n, 0, "$read() on a follow_fk() handle uses the lookup table");

        ($n, $row) = selects(sub { $follow->ignore_cache->$read });
        is($n,                  1,     "$read() on an ignore_cache() follow_fk() handle reads the database");
        is($row->field('name'), 'Ann', "and returns the row");

        ($n) = selects(sub { $follow->ignore_cache->read_cache->$read });
        is($n, 0, "read_cache() brings the lookup table back for $read()");
    }
};

subtest arguments => sub {
    like(dies { my $h = $users->ignore_cache(1) }, qr/^ignore_cache\(\) takes no arguments/, "ignore_cache() takes no arguments");
    like(dies { my $h = $users->read_cache(1) },   qr/^read_cache\(\) takes no arguments/,   "read_cache() takes no arguments");
    like(dies { $users->ignore_cache; return }, qr/^ignore_cache\(\) returns a new handle/, "ignore_cache() in void context croaks");
};

subtest unaffected => sub {
    my ($n) = selects(sub { $users->ignore_cache->find_or_insert({id => 1, name => 'Ann'}) });
    is($n, 1, "find_or_insert() reads the database, with or without ignore_cache()");

    my @rows = $users->ignore_cache->order_by('id')->all;
    ref_is($rows[0]->row_data, $ann->row_data, "ignore_cache() leaves reads ingested");
};

done_testing;
