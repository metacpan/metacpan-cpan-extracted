# Test origin: AI
use Test2::V0;

use DBD::SQLite::Constants qw/DBD_SQLITE_STRING_MODE_UNICODE_STRICT/;

use Config qw/%Config/;
use DBI;
use POSIX();
use DBIx::QuickORM::Connection;
use DBIx::QuickORM::Map;

package Fake::Row {
    sub row_data { $_[0]->{data} }
}

sub dbh { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, @_}) }

subtest handle_checks => sub {
    my $dbh  = dbh(PrintError => 1);
    my $conn = DBIx::QuickORM::Connection->new(dbh => $dbh, time_zone => 'UTC');

    ref_is($conn->dbh, $dbh, "Holds the handle");
    isa_ok($conn->dialect, ['DBIx::QuickORM::Dialect::SQLite'], "Dialect from the driver");
    ok($conn->dialect->server_version > 3_000_000, "holding the server version");
    is($conn->namespace, 'main', "Namespace from the dialect");
    is($conn->pid,       $$,     "Records the pid");
    ok(!$dbh->{PrintError},         "PrintError turned off");
    ok($dbh->{AutoInactiveDestroy}, "AutoInactiveDestroy turned on");
    is($dbh->{sqlite_string_mode}, DBD_SQLITE_STRING_MODE_UNICODE_STRICT, "The dialect set up the session");

    like(dies { DBIx::QuickORM::Connection->new(dbh => dbh(RaiseError => 0), time_zone => 'UTC') }, qr/^The database handle must have RaiseError on/,                         "RaiseError off croaks");
    like(dies { DBIx::QuickORM::Connection->new(dbh => dbh(AutoCommit => 0), time_zone => 'UTC') }, qr/^The database handle must have AutoCommit on and no transaction open/, "AutoCommit off croaks");
    like(dies { DBIx::QuickORM::Connection->new(dbh => {}, time_zone => 'UTC') }, qr/^The connection did not produce a DBI database handle/, "A non-handle croaks");
    $conn = DBIx::QuickORM::Connection->new(dbh => dbh());
    is([$conn->time_zone, $conn->retain_cache, $conn->enforce_canon], ['UTC', 0, 1], "Settings default to UTC, not retaining, enforcing canon");
};

subtest scan => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
    my $conn = DBIx::QuickORM::Connection->new(dbh => $dbh);
    isa_ok($conn->db_map, ['DBIx::QuickORM::Map'], "Without a map the database is scanned into one");
    is($conn->db_map->pk('users'), ['id'], "with the tables");

    my $map = DBIx::QuickORM::Map->new(tables => {});
    ref_is(DBIx::QuickORM::Connection->new(dbh => $dbh, db_map => $map)->db_map, $map, "A given map is used as is");
};

subtest lookup => sub {
    my $map    = DBIx::QuickORM::Map->new(tables => {users => {fields => {id => {}}, pk => ['id']}});
    my $conn   = DBIx::QuickORM::Connection->new(dbh => dbh(), db_map => $map);
    my $lookup = $conn->lookup;
    isa_ok($lookup, ['DBIx::QuickORM::LookupTable'], "Built on first use");
    ref_is($conn->lookup, $lookup, "and kept");
    ok(!$lookup->retain, "retain follows retain_cache (off)");

    my $row = $lookup->ingest(users => {id => 1});
    ok($conn->is_canon(users  => $row),                               "Primary keys come from the map");
    ok(!$conn->is_canon(users => {id => 1}),                          "A copy is not canon");
    ok($conn->is_canon(users  => bless({data => $row}, 'Fake::Row')), "A row object is checked through its row_data");
    like(dies { $conn->is_canon(users => 1) },         qr/^Expected row data \(a hashref\) or a row object, got 1/, "A plain value croaks");
    like(dies { $conn->is_canon(nope  => {id => 1}) }, qr/^The table 'nope' is not in the database map/,            "An unknown table croaks");

    $conn = DBIx::QuickORM::Connection->new(dbh => dbh(), time_zone => 'UTC', db_map => $map, retain_cache => 1);
    ok($conn->lookup->retain, "retain follows retain_cache (on)");
};

subtest fetch => sub {
    my $map    = DBIx::QuickORM::Map->new(tables => {files => {fields => {id => {}, data => {affinity => 'binary'}}, pk => ['id']}});
    my $rows   = sub { my ($conn, $sql) = @_; my $sth = $conn->dbh->prepare($sql); $sth->execute; $conn->_fetch($map->table('files')->{fields}, $sth) };
    my $bytes  = "\xc3\xa9\xff";
    my $seeded = sub {
        my $conn = DBIx::QuickORM::Connection->new(dbh => dbh(@_), time_zone => 'UTC', db_map => $map);
        $conn->dbh->do("CREATE TABLE files (id INTEGER PRIMARY KEY, data BLOB, note TEXT)");
        $conn->dbh->do("INSERT INTO files (id, data, note) VALUES (1, X'C3A9FF', NULL), (2, NULL, 'two')");
        return $conn;
    };

    my $conn = $seeded->();
    my $got  = $rows->($conn, "SELECT id, data, note FROM files ORDER BY id");
    is($got, [{id => 1, data => $bytes, note => undef}, {id => 2, data => undef, note => 'two'}], "Rows come back keyed by column name, with NULL as undef");
    ok(!utf8::is_utf8($got->[0]->{data}), "and bytes as bytes");
    is($rows->($conn, "SELECT 1 AS a, 2 AS a"),        [{a => 2}], "With two columns of one name, the last wins");
    is($rows->($conn, "SELECT id FROM files WHERE 0"), [],         "No rows is an empty list");

    is($rows->($seeded->(FetchHashKeyName => 'NAME_lc'), "SELECT id AS Id FROM files WHERE id = 1"), [{Id => 1}], "Keys are the column names as given, whatever the handle's FetchHashKeyName");

    my $fetched = 0;
    my $called  = $seeded->(Callbacks => {ChildCallbacks => {fetchrow_arrayref => sub { $fetched++; return }}});
    is($rows->($called, "SELECT id FROM files ORDER BY id"), [{id => 1}, {id => 2}], "A handle with fetch callbacks gets the same rows");
    is($fetched,                                             3,                      "fetched one at a time, so the callbacks run");

    {

        package My::Test::DBI;
        our @ISA = ('DBI');

        package My::Test::DBI::db;
        our @ISA = ('DBI::db');

        package My::Test::DBI::st;
        our @ISA = ('DBI::st');

        sub fetchrow_arrayref {
            my $row = shift->SUPER::fetchrow_arrayref(@_) or return undef;
            [map { "custom:$_" } @$row];
        }
    }
    is($rows->($seeded->(RootClass => 'My::Test::DBI'), "SELECT id FROM files WHERE id = 1"), [{id => 'custom:1'}], "A statement handle of another class is fetched through its own methods");

    # A stand-in that marks the values it converts, and leaves the column names (plain ASCII here) as they are.
    my $mock = mock 'DBIx::QuickORM::Dialect::SQLite' => (
        add => [
            text_from_db => sub {
                shift;
                $_ = "<$_>" for grep { defined($_) && !m/^(?:id|data|note)\z/ } @_;
                return;
            }
        ]
    );
    is($rows->($seeded->(), "SELECT id, data, note FROM files WHERE id = 1"), [{id => '<1>', data => $bytes, note => undef}], "A dialect that converts text gets every value but binary ones");
};

subtest no_namespace => sub {
    my $mock = mock 'DBIx::QuickORM::Dialect::SQLite' => (override => [namespace => sub { undef }]);
    like(dies { DBIx::QuickORM::Connection->new(dbh => dbh(), time_zone => 'UTC') }, qr/^The connection has no current schema or database; select one in the DSN/, "No namespace croaks");
};

subtest release_in_child => sub {
    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};
    my $released = 0;
    my $mock     = mock 'DBIx::QuickORM::Dialect::SQLite' => (override => [release_inherited => sub { $released++ }]);

    my $conn = DBIx::QuickORM::Connection->new(dbh => dbh(), time_zone => 'UTC');
    my $pid  = fork // die "Could not fork: $!";
    unless ($pid) {
        undef $conn;
        POSIX::_exit($released == 1 ? 0 : 1);
    }
    waitpid($pid, 0);
    is($?, 0, "Freed in a child, the Connection releases its inherited handle");

    undef $conn;
    is($released, 0, "Freed in the process that opened it, it does not");
};

done_testing;
