# Test origin: AI
use Test2::V0;
use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use File::Temp qw/tempdir/;
use DBIx::QuickORM;

my $dir   = tempdir(CLEANUP => 1);
my $dsn   = "dbi:SQLite:dbname=$dir/db.sqlite";
my $setup = DBI->connect($dsn, '', '', {RaiseError => 1});
$setup->do('CREATE TABLE t (id INTEGER PRIMARY KEY)');
$setup->do('CREATE TABLE k (id TEXT PRIMARY KEY, name TEXT)');
$setup->do("INSERT INTO k (id, name) VALUES ('x1', 'a')");

sub dbh { DBI->connect($dsn, '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0}) }

subtest recovery => sub {
    my $tries = 0;
    my $orm   = DBIx::QuickORM->new(pool => [primary => {dsn => $dsn, primary => 1}, flaky => {replica => 1, connect => sub { die "not yet\n" unless $tries++; dbh() }}]);

    my $w = warnings { is($orm->handle('t')->replica->count, 0, "a replica that cannot connect falls back to the primary") };
    is(scalar(@$w), 1, "with a warning");
    ok($orm->{replicas}->[0]->{down_until}, "and marks the replica down");

    is([$orm->ensure_connected], [], "ensure_connected() connects the replica once it is up");
    ok(!$orm->{replicas}->[0]->{down_until}, "and clears its down mark");
    $w = warnings { $orm->handle('t')->replica->count };
    is($w,     [], "so queries use it again without a warning");
    is($tries, 2,  "on the connection ensure_connected() opened");

    my $n   = 0;
    my $one = DBIx::QuickORM->new(pool => [primary => {dsn => $dsn, primary => 1}, one => {replica => 1, connect => sub { die "not yet\n" unless $n++; dbh() }}]);
    like(dies { $one->handle('t')->replica('one')->count }, qr/^The replica 'one' could not connect: not yet/, "a replica chosen alone croaks while it is down");
    is($one->handle('t')->replica('one')->count, 0, "and is used once it connects");
    ok(!$one->{replicas}->[0]->{down_until}, "which clears its down mark");
};

subtest failed_pings => sub {
    my $orm = DBIx::QuickORM->new(pool => [primary => {dsn => $dsn, primary => 1}, r => {replica => 1, connect => \&dbh}]);
    $orm->ensure_connected;
    my ($primary, $replica) = ($orm->connection, $orm->{replicas}->[0]->{connection});
    {
        no warnings 'redefine';
        local *DBD::SQLite::db::ping = sub { 0 };
        is([$orm->ensure_connected], [], "ensure_connected() replaces connections that fail their ping");
    }
    ok($orm->connection != $primary,                    "the primary's");
    ok($orm->{replicas}->[0]->{connection} != $replica, "and the replica's");
    ok($orm->{replicas}->[0]->{connection}->dbh->ping,  "with a working one");

    my $pinged = DBIx::QuickORM->new(pool => [primary => {dsn => $dsn, primary => 1}, r => {replica => 1, connect => \&dbh}], ping_after => 0);
    is($pinged->handle('t')->replica->count, 0, "a replica read under ping_after");
    my $old = $pinged->{replicas}->[0]->{connection};
    $primary = $pinged->connection;
    $old->dbh->disconnect;
    is($pinged->handle('t')->replica->count, 0, "still works after the replica's connection drops");
    ok($pinged->{replicas}->[0]->{connection} != $old, "on a new replica connection");
    ok($pinged->connection == $primary,                "and the primary's connection is kept");
};

subtest find_typed_key => sub {
    my $orm = DBIx::QuickORM->new(pool => [primary => {dsn => $dsn, primary => 1}, r => {replica => 1, connect => \&dbh}], types => {k => {id => '+QORMT::Prefixed'}});
    my $row = $orm->handle('k')->replica->find(1, cache => 0);
    ok($row, "find() on a replica takes a key whose type deflates it");
    is($row && $row->field('name'), 'a', "and finds the row");
};

package QORMT::Prefixed {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub matches                         { 0 }
    sub inflate                         { $_[1] =~ s/^x//r }
    sub deflate                         { "x$_[1]" }
    sub canonical_key_value             { $_[1] }
    sub is_inflated                     { 1 }
    sub inflated_is_immutable_for_cache { 1 }
}

done_testing;
