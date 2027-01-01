# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBD::SQLite::Constants qw/DBD_SQLITE_STRING_MODE_UNICODE_STRICT/;

use Config qw/%Config/;
use DBI;
use POSIX();
use DBIx::QuickORM;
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

    my $record = {name => 't', fields => {}};
    my $map    = DBIx::QuickORM::Map->new(tables => {t => $record});
    my $own    = DBIx::QuickORM::Connection->new(dbh => $dbh, db_map => $map)->db_map;
    ref_is_not($own, $map, "A given map is held as the Connection's own copy");
    ref_is($own->table('t'),     $map->table('t'), "sharing its table objects");
    ref_is($own->table_ref('t'), $record,          "and so their records");
    $own->add_table(extra => {fields => {}});
    ok(!$map->table_ref('extra'), "but not its table hash");
};

subtest lookup => sub {
    my $map    = DBIx::QuickORM::Map->new(tables => {users => {fields => {id => {}}, pk => ['id']}});
    my $conn   = DBIx::QuickORM::Connection->new(dbh => dbh(), db_map => $map);
    my $lookup = $conn->lookup;
    isa_ok($lookup, ['DBIx::QuickORM::LookupTable'], "Built on first use");
    ref_is($conn->lookup, $lookup, "and kept");
    ok(!$lookup->retain, "retain follows retain_cache (off)");

    {
        local @INC = (
            sub {
                return unless $_[1] eq 'My/Late/Lookup.pm';
                my $src = "package My::Late::Lookup; our \@ISA = ('DBIx::QuickORM::LookupTable::Identity'); 1;";
                open(my $fh, '<', \$src) or die "Cannot read a string: $!";
                return $fh;
            },
            @INC
        );
        my $late = DBIx::QuickORM::Connection->new(dbh => dbh(), db_map => $map, lookup_class => 'My::Late::Lookup');
        isa_ok($late->lookup, ['My::Late::Lookup'], "A lookup_class not loaded yet is loaded");
    }
    like(dies { DBIx::QuickORM::Connection->new(dbh => dbh(), db_map => $map, lookup_class => 'DBIx::QuickORM::Map') }, qr/^The lookup table class 'DBIx::QuickORM::Map' does not compose DBIx::QuickORM::Role::LookupTable/, "A class without the role croaks");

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
    my $rows   = sub { my ($conn, $sql) = @_; my $sth = $conn->dbh->prepare($sql); $sth->execute; $conn->_fetch_rows($map->table_ref('files')->{fields}, $sth) };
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

    my $named = sub { my $sth = $conn->dbh->prepare("SELECT id, note FROM files WHERE id = 2"); $sth->execute; $conn->_fetch_rows({}, $sth, @_)->[0] };
    is($named->(['b', 'a']),         {b          => 2, a    => 'two'}, "An arrayref gives the key of each column, in order");
    is($named->({id => 'files.id'}), {'files.id' => 2, note => 'two'}, "A hashref gives the keys of the columns it holds");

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
    like(dies { DBIx::QuickORM::Connection->new(dbh => dbh(), time_zone => 'UTC') }, qr/^The connection has no current schema or database\. Select one in the DSN/, "No namespace croaks");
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

subtest create_temp_needs_setup => sub {
    my $dbh  = dbh();
    my $conn = DBIx::QuickORM::Connection->new(dbh => $dbh, time_zone => 'UTC');

    like(
        dies { $conn->create_temp('scratch', 'table', ['CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY)'], ['DROP TABLE scratch']) },
        qr/create_temp\(\) needs a setup code reference/,
        "croaks without a setup",
    );
    ok(!$dbh->selectrow_array(q{SELECT 1 FROM temp.sqlite_master WHERE name = 'scratch'}), "before creating anything");
};

subtest ended_temps_are_forgotten => sub {
    my $orm  = DBIx::QuickORM->new(dbh => dbh());
    my $conn = $orm->connection;
    my @names;
    for my $job (1 .. 1_001) {
        my $temp = $orm->temp_table(\["SELECT ? AS job", $job]);
        push @names => $temp->name;
        $temp->drop;
        is($conn->temp_gone($names[0]), 'dropped', "The first name is known while there are 1,000") if $job == 1_000;
    }
    is($conn->temp_gone($names[0]),  undef,     "One more, and the connection forgets the old names");
    is($conn->temp_gone($names[-1]), 'dropped', "but not the new one");
};

subtest no_types_without_orm => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, prefs_json TEXT)");

    my $typed = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    is($typed->db_map->field(users => 'prefs_json')->{orm_type}, 'DBIx::QuickORM::Type::JSON', "An ORM's autotyping gives the JSON-named field a type");

    my $conn = DBIx::QuickORM::Connection->new(dbh => $dbh, time_zone => 'UTC');
    ok(!$conn->db_map->field(users => 'prefs_json')->{orm_type}, "A Connection given only a handle gives it none");
    like(
        dies { $conn->deflate(users => {prefs_json => {theme => 'dark'}}) },
        qr/^The field 'prefs_json' of 'users' has no type to deflate a reference with/,
        "so a Perl structure for it croaks",
    );
    is($conn->deflate(users => {prefs_json => '{"a":1}'}), {prefs_json => '{"a":1}'}, "and JSON text is sent as is");

    my $row = $conn->insert(users => {prefs_json => '{"theme":"dark"}'});
    is($row->{prefs_json}, '{"theme":"dark"}', "and read back as text");
};

subtest release_inherited => sub {
    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};
    my $conn = DBIx::QuickORM::Connection->new(dbh => dbh(), time_zone => 'UTC');

    $conn->release_inherited;
    ok(!$conn->dbh->{InactiveDestroy}, "In the process that opened it, release_inherited does nothing");

    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        $conn->release_inherited;
        my $released = $conn->dbh->{InactiveDestroy}        ? 1 : 0;
        my $again    = eval { $conn->release_inherited; 1 } ? 1 : 0;
        POSIX::_exit($released && $again ? 0 : 1);
    }
    waitpid($pid, 0);
    is($?, 0, "In a child it sets InactiveDestroy on the inherited handle at once, and a second call is harmless");
    ok(!$conn->dbh->{InactiveDestroy}, "leaving the parent's handle alone");
    is($conn->dbh->selectrow_array('SELECT 1'), 1, "which still runs queries");
};

subtest txn_caller => sub {
    my $conn = DBIx::QuickORM::Connection->new(dbh => dbh(), time_zone => 'UTC');

    my $line = __LINE__ + 1;
    my $txn  = $conn->txn;
    is($txn->opened_at, __FILE__ . " line $line", "A transaction is opened where txn was called");
    $txn->rollback;

    my $wrap = sub { $conn->txn($_[0], caller => ['Some::Pkg', 'Wrapper.pm', 42]) };
    is($wrap->(sub { $_[0]->opened_at }), 'Wrapper.pm line 42',            "caller => [frame] names another place");
    is($wrap->(sub { $_[0]->caller }),    ['Some::Pkg', 'Wrapper.pm', 42], "kept as the transaction's caller");
};

{
    # Stands in for a database that caps the rows in one INSERT, such as Firebird, which allows one.
    package ConnT::TwoRowDialect;
    use parent -norequire, 'DBIx::QuickORM::Dialect::SQLite';
    sub insert_rows_limit { 2 }
}

subtest insert_rows_limit => sub {
    require DBIx::QuickORM::Dialect::SQLite;
    my $dbh = dbh();
    $dbh->do('CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)');
    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, dialect => 'ConnT::TwoRowDialect');
    my @inserts;
    $dbh->{Callbacks} = {ChildCallbacks => {execute => sub { push @inserts => 1 if $_[0]->{Statement} =~ m/^INSERT/; return }}};

    is($orm->insert_many(t => [map { {id => $_, v => "r$_"} } 1 .. 5], count => 1), 5, "Every row goes in");
    is(scalar(@inserts),                                                            3, "in statements of at most two rows");

    @inserts = ();
    is($orm->insert_many(t => [map { {id => $_, v => DBIx::QuickORM::Value::sql("'s$_'")} } 6 .. 8], count => 1), 3, "Every row with an sql() value goes in");
    is(scalar(@inserts),                                                                                          2, "in statements of at most two rows too");
};

{
    # Stands in for a database with no RETURNING on DELETE, so bulk_write() deletes by the keys it selects.
    package ConnT::NoReturningDelete;
    use parent -norequire, 'DBIx::QuickORM::Dialect::SQLite';
    sub supports_returning_delete { 0 }
}

subtest delete_compound_keys => sub {
    require DBIx::QuickORM::Dialect::SQLite;
    my $dbh = dbh();
    $dbh->do('CREATE TABLE pairs (a INTEGER NOT NULL, b INTEGER NOT NULL, v INTEGER, PRIMARY KEY (a, b))');
    $dbh->do('CREATE TABLE singles (id INTEGER PRIMARY KEY, g INTEGER)');
    $dbh->do('INSERT INTO pairs (a, b, v) VALUES ' . join(', ' => map { "($_, $_, " . ($_ % 2) . ')' } 1 .. 1200));
    $dbh->do('INSERT INTO pairs (a, b, v) VALUES (1, 2, 5)');
    $dbh->do('INSERT INTO singles (id, g) VALUES ' . join(', ' => map { "($_, 1)" } 1 .. 3));

    my $orm  = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, dialect => 'ConnT::NoReturningDelete');
    my $conn = $orm->connection;
    my $held = $conn->insert(pairs => {a => 2000, b => 1, v => 1});

    my @deletes;
    $dbh->{Callbacks} = {prepare => sub { push @deletes => $_[1] if $_[1] =~ m/^DELETE/; return }};

    my $deleted = $conn->bulk_write(
        $orm->handle('pairs')->source,
        'DELETE FROM pairs WHERE v = ?',
        [[v => 1]],
        mark_deleted => 1,
        keys         => ['SELECT a, b FROM pairs WHERE v = ?', [[v => 1]]],
    );

    is($deleted,                                                        601,                  "every matching row is deleted");
    is($dbh->selectrow_array('SELECT COUNT(*) FROM pairs WHERE v = 1'), 0,                    "none is left");
    is($dbh->selectrow_array('SELECT COUNT(*) FROM pairs'),             601,                  "and the others stay, including (1, 2) beside the deleted (1, 1)");
    is($conn->canon_status(pairs => $held),                             {cause => 'deleted'}, "a held row is marked deleted");
    is(scalar(@deletes),                                                2,                    "in statements of at most 500 keys");
    like($deletes[0], qr/^DELETE FROM `pairs` WHERE \(`a` = \? AND `b` = \?\) OR \(`a` = \? AND `b` = \?\)/, "a compound key ORs together groups of ANDs");
    unlike($_, qr/\)\s*IN\s*\(/, "with no row-value IN") for @deletes;

    @deletes = ();
    is(
        $conn->bulk_write(
            $orm->handle('singles')->source,
            'DELETE FROM singles WHERE g = ?',
            [[g => 1]],
            mark_deleted => 1,
            keys         => ['SELECT id FROM singles WHERE g = ?', [[g => 1]]],
        ),
        3,
        "a single-field key deletes its rows",
    );
    is(\@deletes, ['DELETE FROM `singles` WHERE `id` IN (?, ?, ?)'], "with an IN list");
};

subtest key_read_lock => sub {
    my $D    = DBIx::QuickORM::Dialect->for_name('sqlserver');
    my $conn = bless {dialect => $D}, 'DBIx::QuickORM::Connection';
    is(
        $conn->_key_select_sql(posts => ['id', 'title'], {lock => 1}, '"id" = ?'),
        'SELECT "id", "title" FROM "posts" WITH (UPDLOCK, ROWLOCK) WHERE "id" = ?',
        "A locking read by key takes the hint after the table name",
    );
    is(
        $conn->_key_select_sql(posts => ['id'], {lock => 0}, '"id" = ?'),
        'SELECT "id" FROM "posts" WHERE "id" = ?',
        "A read without the lock does not",
    );
};

done_testing;
