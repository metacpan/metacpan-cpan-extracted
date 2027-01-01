# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Connection;
use DBIx::QuickORM::Dialect::SQLite;
use DBIx::QuickORM::Map;
use DBIx::QuickORM::Source::Table;

# Row classes are loaded at construction unless they already have a new().
{

    package My::Default;
    sub new { bless {}, shift }
}
{

    package My::Trimmed;
    sub new { bless {}, shift }
}

sub orm {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE things (id INTEGER PRIMARY KEY, name TEXT, other TEXT)");
    $dbh->do("CREATE TABLE trimmed (id INTEGER PRIMARY KEY, a TEXT, b TEXT)");
    return DBIx::QuickORM->new(dbh => $dbh, row_class => undef, default_fields => {trimmed => ['a']}, @_);
}

subtest where_sql => sub {
    my $conn = orm()->connection;
    my ($sql, $binds) = $conn->_where_sql({b => 2, a => undef, c => 'x'});
    is($sql,   '`a` IS NULL AND `b` = ? AND `c` = ?', "Fields in order; undef becomes IS NULL");
    is($binds, [[b => 2], [c => 'x']],                "Binds carry their field");
};

subtest statement_cache => sub {
    my $orm    = orm();
    my $conn   = $orm->connection;
    my $cached = sub { [sort map { m/^(?!SELECT 1)(.*)!\001/s ? $1 : () } keys %{$conn->dbh->{CachedKids} // {}}] };    # only those of prepare_cached()

    $orm->insert(things => {id => 1, name => 'a'});
    $orm->insert(things => {id => 2, name => 'b'});
    $orm->update_row(things => {id => 1}, {name => 'c'}, enforce_canon => 0);
    $orm->refresh_row(things => {id => 2}, cache => 0);
    $orm->delete_row(things => {id => 2}, enforce_canon => 0);
    is(
        $cached->(),
        [
            'DELETE FROM `things` WHERE `id` = ?',
            'INSERT INTO `things` (`id`, `name`) VALUES (?, ?)',
            'SELECT `id`, `name`, `other` FROM `things` WHERE `id` = ?',
            'UPDATE `things` SET `name` = ? WHERE `id` = ? RETURNING `id`, `name`, `other`',
        ],
        "Each single-row primitive's statement is prepared once per shape and reused"
    );

    my %shapes = %{$conn->{statements}};
    $orm->insert(things => {id => 3, name => 'd'});
    is($conn->{statements}, \%shapes, "A shape seen before builds no new SQL");

    $orm->insert(things => {id => 4, name => DBIx::QuickORM::Value::sql("'e' || ?", 'f')});
    $orm->update_row(things => {id => 4}, {name => DBIx::QuickORM::Value::sql("'g'")}, enforce_canon => 0);
    $orm->insert_many(things => [{id => 5}, {id => 6}]);
    is(scalar(@{$cached->()}), 4,        "Neither SQL holding sql() text nor a bulk insert goes through prepare_cached()");
    is($conn->{statements},    \%shapes, "nor is their SQL kept");
};

subtest failed_statement_leaves_cache => sub {
    {

        package ConnPrimT::NoRerun;
        our @ISA = ('DBIx::QuickORM::Dialect::SQLite');
        our $KIND;
        sub reruns_failed_statements { 0 }
        sub error_kind               { my $self = shift; $KIND // $self->SUPER::error_kind(@_) }
    }
    my $orm    = orm(dialect => 'ConnPrimT::NoRerun');
    my $conn   = $orm->connection;
    my $insert = 'INSERT INTO `things` (`id`, `name`) VALUES (?, ?)';
    my $held   = sub {
        scalar grep { (split m/!\001/)[0] eq $insert } keys %{$conn->dbh->{CachedKids} // {}};
    };

    $orm->insert(things => {id => 1, name => 'a'});
    is($held->(), 1, "The insert is cached");

    my $bulk = sub {
        scalar grep { !m/!\001/ } keys %{$conn->dbh->{CachedKids} // {}};    # prepare_cached() puts this mark in its keys
    };
    $orm->insert_many(things => [{id => 20, name => 'h'}, {id => 21, name => 'i'}]);
    is($bulk->(), 1, "and a bulk insert is kept for the next call");

    like(dies { $orm->insert(things => {id => 1, name => 'b'}) }, qr/UNIQUE/, "A failing insert dies with the driver's error");
    is([$held->(), $bulk->()], [0, 0], "and both are dropped when the driver cannot run a failed statement again");

    $orm->insert(things => {id => 2, name => 'c'});
    is($held->(), 1, "The next insert prepares it again");

    eval { die "earlier\n" };
    $orm->insert(things => {id => 3, name => 'd'});
    is($@, "earlier\n", "A statement that runs leaves an earlier \$\@ alone");

    $conn->dbh->do('PRAGMA foreign_keys = ON');
    $conn->dbh->do('CREATE TABLE links (id INTEGER PRIMARY KEY, thing INTEGER REFERENCES things (id) DEFERRABLE INITIALLY DEFERRED)');
    my $fails_late = sub {
        $orm->insert(things => {id => 4, name => 'e'});
        $orm->do('INSERT INTO links (id, thing) VALUES (1, 77)');
    };
    like(dies { $orm->txn($fails_late) }, qr/FOREIGN KEY/, "A constraint that is checked at the COMMIT fails there");
    is($held->(), 0, "and the insert leaves the cache too, since Exasol reports its own failure that late");

    {
        local $ConnPrimT::NoRerun::KIND = 'serialization_failure';
        $orm->insert(things => {id => 5, name => 'f'});
        $orm->insert_many(things => [{id => 22, name => 'j'}, {id => 23, name => 'k'}]);
        ok(dies { $conn->dbh->do('SELECT * FROM nowhere') }, "A collision with another transaction fails a statement");
        is([$held->(), $bulk->()], [1, 1], "and the other statements stay for the retry");
        ok(dies { $orm->insert(things => {id => 5, name => 'g'}) }, "but the statement that failed");
        is($held->(), 0, "leaves it");
    }

    my $keeps = orm();
    $keeps->insert(things => {id => 1, name => 'a'});
    ok(dies { $keeps->insert(things => {id => 1, name => 'b'}) }, "A failing insert on a driver that can run it again");
    is(scalar(grep { (split m/!\001/)[0] eq $insert } keys %{$keeps->connection->dbh->{CachedKids}}), 1, "keeps its statement cached");
};

subtest handle_statement_cache => sub {
    my $orm    = orm();
    my $conn   = $orm->connection;
    my $cached = sub { [sort grep { !m/^SELECT 1/ } map { (split m/!\001/)[0] } keys %{$conn->dbh->{CachedKids} // {}}] };
    $orm->insert(things => {id => $_, name => "n$_"}) for 1 .. 6;
    my $before = $cached->();
    my $added  = sub {
        my %seen = map { $_ => 1 } @$before;
        [grep { !$seen{$_} } @{$cached->()}];
    };

    is([map { $_->{name} } $orm->handle('things')->where({id => $_})->all], ["n$_"], "A handle read by plain equality returns its row ($_)") for 1, 2;
    is($orm->handle('things')->where({id   => 3})->one->{name}, 'n3', "one() too");
    is($orm->handle('things')->where({name => undef})->count,   0,    "and count() with IS NULL");
    is(
        $added->(),
        [
            'SELECT COUNT(*) AS `count` FROM `things` WHERE ( `name` IS NULL )',
            'SELECT `id`, `name`, `other` FROM `things` WHERE ( `id` = ? )',
            'SELECT `id`, `name`, `other` FROM `things` WHERE ( `id` = ? ) LIMIT 1',
        ],
        "Each shape is prepared once and reused for new values",
    );

    $before = $cached->();
    my $page = $orm->handle('things')->order_by('id');
    is([map { $_->{id} } $page->limit(2)->offset($_ * 2)->all], [$_ * 2 + 1, $_ * 2 + 2], "Page $_ reads its rows") for 0 .. 2;
    is(scalar(() = $orm->handle('things')->where({id => [1 .. $_]})->all), $_,     "An IN list of $_ reads its rows") for 1 .. 3;
    is(scalar(() = $orm->handle('things')->where("id > $_")->all),         6 - $_, "A raw where holding a value reads its rows") for 1, 2;
    is(scalar(() = $orm->handle('things')->where({id => DBIx::QuickORM::Value::sql('> ?', 4)})->all), 2, "and sql()");
    is($added->(), [], "Pagination, IN lists, raw SQL and sql() add no cached statement");

    my $sql  = 'SELECT `id`, `name`, `other` FROM `things` WHERE ( `id` = ? )';
    my $held = $conn->dbh->prepare_cached($sql);
    $held->execute(1);
    is([map { $_->{name} } $orm->handle('things')->where({id => 2})->all], ['n2'], "A cached statement left active is not reused by a handle read of the same SQL");
    is($held->fetchrow_hashref->{name},                                    'n1',   "and still returns its own row");
    $held->finish;

    my @its = map { $orm->handle('things')->where({id => $_})->iter } 4, 5;
    is([map { $_->next->{id} } reverse @its], [5, 4], "Two iterators on the same SQL each return their own row");
    is($_->next,                              undef,  "and then end") for @its;

    $orm->txn(sub {
        my $txn = shift;
        is($orm->handle('things')->where({id => 6})->one->{name}, 'n6', "A reused statement reads inside a transaction");
        $orm->handle('things')->where({id => 6})->update({name => 'gone'});
        $txn->rollback;
    });
    $orm->clear_cache;
    is($orm->handle('things')->where({id => 6})->one->{name}, 'n6', "and again after the transaction rolls back");
};

subtest default_fields => sub {
    my $orm  = orm();
    my $conn = $orm->connection;
    is($conn->_default_fields('trimmed'), ['a', 'id'], "A table's default_fields");
    is($conn->_default_fields('things'), ['id', 'name', 'other'], "or every field");

    my $row = $orm->insert(trimmed => {id => 1, a => 'x', b => 'y'});
    is($row, {id => 1, a => 'x', b => 'y'}, "RETURNING lists the default fields and the written ones");
    my $two = $orm->insert(trimmed => {id => 2, a => 'z'});
    is($two, {id => 2, a => 'z'}, "and no field the write left alone");

    my $more = $orm->refresh_row('trimmed', {id => 2}, fields => ['a', 'b'], cache => 0);
    ref_is($more, $two, "A read of every field the canon hash holds, and more, adds to it");
    is($two, {id => 2, a => 'z', b => undef}, "with the new field");

    my $less = $orm->refresh_row('trimmed', {id => 2}, fields => ['b'], cache => 0);
    is($less, {id => 2, b => undef}, "A read lacking a field the canon hash holds replaces it");
    ok(!$orm->is_canon(trimmed => $two), "leaving the old hash, with its fields, not canon");
};

subtest update_read_back => sub {
    my $orm  = orm();
    my $conn = $orm->connection;
    my @sql;
    $conn->dbh->{Callbacks} = {ChildCallbacks => {}, prepare => sub { push @sql => $_[1] if $_[1] =~ m/^UPDATE/; return }, prepare_cached => sub { push @sql => $_[1] if $_[1] =~ m/^UPDATE/; return }};

    ref_is($conn->_default_fields('trimmed'), $conn->_default_fields('trimmed'), "The default fields are worked out once per table");
    is($conn->_default_field_set('trimmed'), {a => 1, id => 1}, "with a set of them");

    my $plain = $orm->insert(trimmed => {id => 10, a => 'x'});
    $orm->update_row(trimmed => $plain, {a => 'y'});
    is($sql[-1], 'UPDATE `trimmed` SET `a` = ? WHERE `id` = ? RETURNING `a`, `id`', "An update of a row holding only default fields reads back the default fields");

    my $wide = $orm->insert(trimmed => {id => 11, a => 'x', b => 'held'});
    $orm->update_row(trimmed => $wide, {a => 'y'});
    is($sql[-1], 'UPDATE `trimmed` SET `a` = ? WHERE `id` = ? RETURNING `a`, `id`, `b`', "One holding a field beyond them reads it back too");

    my $writes = $orm->insert(trimmed => {id => 12, a => 'x'});
    $orm->update_row(trimmed => $writes, {b => 'new'});
    is($sql[-1], 'UPDATE `trimmed` SET `b` = ? WHERE `id` = ? RETURNING `a`, `id`, `b`', "And so does one writing such a field");

    my $other = orm(default_fields => {trimmed => ['b']});
    is($other->connection->_default_fields('trimmed'), ['b', 'id'], "Each ORM's Connection keeps its own default fields");
    is($conn->_default_fields('trimmed'),              ['a', 'id'], "leaving the others' alone");
};

subtest enforce_canon_defaults => sub {
    my $orm = orm(enforce_canon => 0);
    my $row = $orm->insert(things => {id => 1, name => 'a'});

    ok($orm->update_row('things', {id => 1}, {name => 'b'}), "With the ORM's enforce_canon off, stale row data is accepted outside a transaction");
    like(dies { $orm->update_row('things', {id => 1}, {name => 'c'}, enforce_canon => 1) }, qr/^The row data for 'things' is no longer canonical/, "enforce_canon => 1 overrides it");

    my $txn = $orm->txn;
    like(dies { $orm->update_row('things', {id => 1}, {name => 'c'}) }, qr/^The row data for 'things' is no longer canonical/, "Inside a transaction the default is to enforce");
    ok($orm->update_row('things', {id => 1}, {name => 'c'}, enforce_canon => 0), "enforce_canon => 0 still bypasses it");
    like(dies { $orm->delete_row('things', {id => 1}) }, qr/^The row data for 'things' is no longer canonical/, "delete_row too");
    $txn->rollback;
};

subtest arguments => sub {
    my $orm = orm();
    like(dies { $orm->update_row(undef, {id => 1}, {name => 1}) },                                                                          qr/^A table name is required/,                               "A table is required");
    like(dies { $orm->update_row('things', 'x', {name => 1}) },                                                                             qr/^Expected row data \(a hashref\) or a row object, got x/, "row_data must be row data");
    like(dies { $orm->update_row('things', {id => 1}, {name => 1}, cas => 'name', enforce_canon => 0) },                                    qr/^'cas' must be an arrayref of field names/,               "cas must be an arrayref");
    like(dies { $orm->update_row('things', {id => 1}, {name => 1}, cas => 0, enforce_canon => 0) },                                         qr/^'cas' must be an arrayref of field names/,               "and a false value is no way to leave it out");
    like(dies { $orm->refresh_row('things', {id => 1}, fields => 'name') },                                                                 qr/^'fields' must be an arrayref of field names/,            "fields must be an arrayref");
    like(dies { $orm->connection->select(DBIx::QuickORM::Source::Table->new(table => 'things', db_map => $orm->db_map), 'SELECT 1', 'x') }, qr/^'binds' must be an arrayref/,                            "binds must be an arrayref");
};

subtest refresh_missing_row => sub {
    my $orm = orm();
    my $row = $orm->insert(things => {id => 1, name => 'a'});
    $orm->connection->dbh->do('DELETE FROM things');
    is($orm->refresh_row('things', {id => 1}, cache => 0), undef, "A row the database no longer has is undef");
    is($orm->refresh_row('things', {id => 1}, db    => 0), undef, "and is dropped from the lookup table");
};

# A plain value for a single key field takes a shorter way than the same key in a hash.
subtest refresh_by_value => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE $_ (id TEXT PRIMARY KEY, name TEXT)") for qw/plain typed/;
    my $conn = DBIx::QuickORM->new(dbh => $dbh, types => {typed => {id => 'UUID'}})->connection;

    my %key = (plain => 'x', typed => '01a2c013-8b4d-7c59-80cc-620bb924b48c');
    for my $table (sort keys %key) {
        my $key = $key{$table};
        my $row = $conn->insert($table => {id => $key, name => 'a'});
        ref_is($conn->refresh_row($table, $key), $row, "$table: a plain value finds the cached row");
        ref_is($conn->refresh_row($table, $key, raw => 1), $row, "$table: with raw");
        ref_is($conn->refresh_row($table, $key, db  => 0), $row, "$table: and with db => 0");
        like(dies { $conn->refresh_row($table, $key, casche => 0) }, qr/^Unknown argument\(s\) to refresh_row\(\): casche\. It takes: cache, db, fields, raw at/, "$table: an unknown argument croaks");

        $dbh->do("UPDATE $table SET name = 'b'");
        is($conn->refresh_row($table, $key, cache => 0), {id => $key, name => 'b'}, "$table: cache => 0 reads the database");
        $dbh->do("DELETE FROM $table");
        is($conn->refresh_row($table, $key, cache => 0), undef, "$table: a row the database no longer has is undef");
        is($conn->refresh_row($table, $key, db    => 0), undef, "$table: and leaves the lookup table");
    }
};

subtest row_class_resolution => sub {
    my $orm = orm(row_class => 'My::Default', row_classes => {trimmed => 'My::Trimmed'});
    is($orm->_row_class('things'),  'My::Default', "The ORM's row class by default");
    is($orm->_row_class('trimmed'), 'My::Trimmed', "A table's row class wins");

    $orm = orm(row_class => 'My::Default', row_classes => {trimmed => undef});
    is($orm->_row_class('trimmed'),  undef, "A table's undef means hashrefs");
    is($orm->_row('trimmed', undef), undef, "No row data, no row");
};

subtest key_field_not_in_map => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)");
    my $map  = DBIx::QuickORM::Map->new(tables => {t => {name => 't', pk => ['id'], fields => {name => {name => 'name', type => 'text'}}}});
    my $conn = DBIx::QuickORM::Connection->new(dbh => $dbh, db_map => $map);
    like(dies { $conn->refresh_row(t => 1) }, qr/^The table 't' has no field 'id'/, "A key field missing from a given map croaks for a plain key too");
    is([sort keys %{$map->table_ref('t')->{fields}}], ['name'], "and adds no field record for it");

    for my $case ([absent => {}], [undef => {fields => undef}]) {
        my ($name, $extra) = @$case;
        my $bare = DBIx::QuickORM::Map->new(tables => {t => {name => 't', pk => ['id'], %$extra}});
        my $c    = DBIx::QuickORM::Connection->new(dbh => $dbh, db_map => $bare);
        like(dies { $c->refresh_row(t => 1) }, qr/^The table 't' has no field 'id'/, "A table record with its fields $name croaks for a plain key");
        is($bare->table_ref('t'), {name => 't', pk => ['id'], %$extra}, "and is left as it was");
    }
};

# The ORM still knows a column that another program dropped. SQLite reads an unknown name in double quotes as a string,
# and find() gives each column its name itself, so it would return the name as the value.
subtest dropped_column => sub {
    my $orm = orm();
    $orm->insert(things => {id => 1, name => 'x'});
    $orm->clear_cache;
    $orm->connection->dbh->do('ALTER TABLE things DROP COLUMN name');
    like(dies { $orm->find(things => 1) }, qr/no such column: name/, "find() fails when the table no longer has a column that it reads");
};

done_testing;
