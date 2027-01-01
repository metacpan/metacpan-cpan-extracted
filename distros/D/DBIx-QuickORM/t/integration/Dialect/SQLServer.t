# Test origin: AI
use Test2::V0;
use Test2::Tools::Mock qw/mock/;
use lib 't/lib';

use DBIx::QuickORM::Test::Docker;
use DBIx::QuickORM::Test::Upsert;
use DBIx::QuickORM::Test::FindMany;
use DBIx::QuickORM::Test::Fork;
use DBIx::QuickORM::Test::ColumnTypes;
use DBIx::QuickORM::Test::Numbers;
use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/sql/;

BEGIN { $INC{"SST/$_.pm"} = 1 for qw/ORM Authors Posts Kinds Busy/ }

package SST::Authors {
    use DBIx::QuickORM::DSL ':table';
    table authors => schema {
        column 'id'     => sub { db_type 'int';           primary_key; identity };
        column 'name'   => sub { db_type 'nvarchar(100)'; not_null;    unique };
        column 'active' => sub { type 'Boolean';          not_null;    default 1 };
    };
}

package SST::Posts {
    use DBIx::QuickORM::DSL ':table';
    table posts => schema {
        column 'id'        => sub { db_type 'bigint';        primary_key; identity };
        column 'author_id' => sub { db_type 'int';           not_null;    references 'authors', 'id', {on_delete => 'cascade'} };
        column 'title'     => sub { db_type 'nvarchar(200)'; not_null };
        column 'views'     => sub { db_type 'int';           not_null; default 0; check \'views >= 0' };
        column 'doubled'   => sub { db_type 'int';           generated \'views * 2' };
        add_index 'title';
    };
}

package SST::Kinds {
    use DBIx::QuickORM::DSL ':table';
    table kinds => schema {
        column 'id'    => sub { db_type 'int'; primary_key; identity };
        column 'flag'  => sub { type 'Boolean' };
        column 'at'    => sub { type 'DateTime' };
        column 'day'   => sub { db_type 'date';         type 'DateTime' };
        column 'local' => sub { db_type 'datetime2(6)'; type 'DateTime' };
        column 'token' => sub { type 'UUID' };
        column 'meta'  => sub { type 'JSON' };
        column 'body'  => sub { db_type 'nvarchar(max)' };
        column 'data'  => sub { db_type 'varbinary(max)' };
        column 'mood'  => sub { enum [qw/happy sad/] };
    };
}

package SST::Busy {
    use DBIx::QuickORM::DSL ':view';
    view busy => sub {
        pk 'id';
        schema { view_sql any => 'SELECT id, title, views FROM posts WHERE views > 5', depends => ['posts'] };
    };
}

package SST::ORM {
    use DBIx::QuickORM::DSL qw/:orm/;
    orm {
        tables [qw/SST::Authors SST::Posts SST::Kinds SST::Busy/];
        schema { setting LOCK_TIMEOUT => 10000 };
    };
}

package main;

my $db = docker_db('sqlserver');

# Runs the code and returns the statements it sent that are not reads by the scan.
sub capture_sql {
    my ($orm, $code) = @_;
    my $dbh = $orm->connection->dbh;
    my @sql;
    my $cb = sub { push @sql => $_[1] if $_[1] =~ m/^(?:INSERT|UPDATE|DELETE|SELECT)/; return };
    local $dbh->{Callbacks} = {prepare => $cb, prepare_cached => $cb};
    my $got = $code->();    # not in void context, which reads nothing back
    return wantarray ? @sql : $sql[0];
}

subtest connect_and_scan => sub {
    my $dbh = $db->connect;
    $dbh->do($_)
        for (
        'CREATE TYPE email FROM nvarchar(200) NOT NULL',
        'CREATE TABLE scan_users (id bigint IDENTITY(1,1) PRIMARY KEY, email email UNIQUE, name nvarchar(50) NOT NULL DEFAULT N\'x\', code char(3), price decimal(10,2), at datetime2(3), atz datetimeoffset, flag bit, g uniqueidentifier DEFAULT NEWID(), raw varbinary(16), rv rowversion, twice AS (id * 2))',
        'CREATE TABLE scan_posts (a int NOT NULL, b int NOT NULL, uid bigint REFERENCES scan_users (id), title nvarchar(10), PRIMARY KEY (b, a), CONSTRAINT scan_posts_t UNIQUE (title, a))',
        'CREATE TABLE scan_refs (id int PRIMARY KEY, pa int, pb int, FOREIGN KEY (pb, pa) REFERENCES scan_posts (b, a))',
        'CREATE UNIQUE INDEX scan_refs_pa ON scan_refs (pa) WHERE pa IS NOT NULL',
        'CREATE UNIQUE INDEX scan_refs_pb ON scan_refs (pb) INCLUDE (pa)',
        'CREATE VIEW scan_names AS SELECT id, name FROM scan_users',
        'CREATE SCHEMA other',
        'CREATE TABLE other.scan_elsewhere (id int)',
        'CREATE TABLE other.scan_users (id bigint PRIMARY KEY)',
        'CREATE TABLE scan_away (id int PRIMARY KEY, uid bigint REFERENCES other.scan_users (id))',
        );

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
    isa_ok($orm->connection->dialect, ['DBIx::QuickORM::Dialect::SQLServer'], "DBD::ODBC on SQL Server gets the SQLServer dialect");
    ok($orm->connection->dialect->server_version >= 16_000_000, "The server version is read");

    my $map = $orm->db_map;
    ok($map->table_ref($_),                   "Found $_") for qw/scan_users scan_posts scan_refs scan_names/;
    ok(!$map->table_ref('scan_elsewhere'),    "A table of another schema is left out");
    ok($map->table_ref('scan_names')->{view}, "A view is marked");

    my $users = $map->table_ref('scan_users');
    is($users->{pk},     ['id'],      "Primary key");
    is($users->{unique}, [['email']], "Unique key on an alias type");
    is(
        $users->{fields},
        hash {
            field id    => hash { field db_type  => 'bigint';            field db_fills => 1;        field db_refuses_value => 1; field affinity => 'numeric'; etc };
            field email => hash { field db_type  => 'email';             field affinity => 'string'; etc };
            field name  => hash { field db_type  => 'nvarchar(50)';      field size     => 50;       field db_fills => 1; field db_refuses_value => DNE; etc };
            field code  => hash { field db_type  => 'char(3)';           etc };
            field price => hash { field db_type  => 'decimal(10,2)';     field affinity         => 'numeric';        etc };
            field at    => hash { field db_type  => 'datetime2(3)';      field type             => 'datetime2';      etc };
            field atz   => hash { field db_type  => 'datetimeoffset(7)'; field type             => 'datetimeoffset'; etc };
            field flag  => hash { field db_type  => 'bit';               field affinity         => 'boolean';        etc };
            field g     => hash { field db_type  => 'uniqueidentifier';  field db_fills         => 1;                etc };
            field raw   => hash { field db_type  => 'varbinary(16)';     field affinity         => 'binary';         etc };
            field rv    => hash { field db_type  => 'rowversion';        field affinity         => 'binary';         field db_refuses_value => 1; etc };
            field twice => hash { field db_fills => 1;                   field db_refuses_value => 1;                etc };
            end;
        },
        "Fields, with types as declared",
    );

    is($map->pk('scan_posts'),                                 ['b', 'a'],                               "Compound primary key in key order");
    is($map->table_ref('scan_posts')->{unique},                [['a', 'title']],                         "A named unique constraint");
    is($map->table_ref('scan_posts')->{fk},                    {scan_users => [{uid => 'id'}]},          "Foreign key");
    is($map->table_ref('scan_refs')->{fk},                     {scan_posts => [{pa => 'a', pb => 'b'}]}, "Compound foreign key");
    is($map->table_ref('scan_away')->{fk},                     {},                                       "A foreign key to another schema's table is left out");
    is($map->table_ref('scan_refs')->{unique},                 [['pb']],                                 "A filtered index is left out, an INCLUDE column too");
    is([sort keys %{$map->table_ref('scan_names')->{fields}}], ['id', 'name'],                           "View fields");
    ok(!$map->field(scan_names => 'id')->{db_fills}, "A view's field is never filled by the database");

    my $row = $orm->handle('scan_users')->insert({email => 'a@example.com'});
    ok($row->field('id'), "Insert into a scanned table gets its identity key");
    is($row->field('name'),       'x',                   "and its default");
    is($row->field('twice'),      $row->field('id') * 2, "and its computed column");
    is(length($row->field('rv')), 8,                     "and its rowversion");

    $dbh->do($_) for 'DROP VIEW scan_names', 'DROP TABLE scan_refs', 'DROP TABLE scan_posts', 'DROP TABLE scan_users', 'DROP TYPE email', 'DROP TABLE other.scan_elsewhere', 'DROP TABLE scan_away', 'DROP TABLE other.scan_users', 'DROP SCHEMA other';
};

subtest triggers => sub {
    my $dbh = $db->connect;
    $dbh->do($_)
        for (
        'CREATE TABLE trig_log (id int IDENTITY(500,1) PRIMARY KEY, what nvarchar(20))',
        'CREATE TABLE trig_items (id int IDENTITY(1,1) PRIMARY KEY, name nvarchar(20) NOT NULL, note nvarchar(20) DEFAULT N\'new\')',
        'CREATE TRIGGER trig_items_log ON trig_items AFTER INSERT, DELETE AS INSERT INTO trig_log (what) SELECT name FROM inserted UNION ALL SELECT name FROM deleted',
        'CREATE TABLE trig_off (id int IDENTITY(1,1) PRIMARY KEY, name nvarchar(20))',
        'CREATE TRIGGER trig_off_t ON trig_off AFTER INSERT AS RETURN',
        'DISABLE TRIGGER trig_off_t ON trig_off',
        'CREATE TABLE trig_zero (id int IDENTITY(0,1) PRIMARY KEY, name nvarchar(20))',
        'CREATE TRIGGER trig_zero_t ON trig_zero AFTER INSERT AS SET NOCOUNT ON',
        );

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $map = $orm->db_map;
    is($map->table_ref('trig_items')->{triggers}, 1,     "The scan marks a table with a trigger");
    is($map->table_ref('trig_off')->{triggers},   undef, "but not one whose trigger is disabled");

    my $items = $orm->handle('trig_items');
    my @sql;
    my $row = do {
        my $dbh2 = $orm->connection->dbh;
        my $cb   = sub { push @sql => $_[1]; return };
        local $dbh2->{Callbacks} = {prepare => $cb, prepare_cached => $cb};
        $items->insert({name => 'one'});
    };
    like($sql[0], qr/^INSERT INTO "trig_items" \("name"\) VALUES \(\?\)\n; SELECT \@\@ROWCOUNT, CASE .*SCOPE_IDENTITY\(\) END$/, "The insert selects its row count and SCOPE_IDENTITY() in its own statement");
    unlike(join("\n" => @sql), qr/OUTPUT|\@\@IDENTITY/, "with no OUTPUT and no \@\@IDENTITY");
    is($row->field('id'),                                1,     "The key is the table's, not the one generated by the trigger");
    is($row->field('note'),                              'new', "and the row is read back by it");
    is($dbh->selectrow_array('SELECT id FROM trig_log'), 500,   "The trigger ran");

    for my $entry (qw/compat txn off/) {
        my $got = $items->insert({name => "by $entry"}, read_back => $entry);
        is($items->find($got->field('id'))->field('name'), "by $entry", "read_back $entry: the key is right");
    }

    # The read by key locks the row, for upsert, whose write may leave it unlocked.
    my @read_sql;
    {
        my $h  = $orm->connection->dbh;
        my $cb = sub { push @read_sql => $_[1] if $_[1] =~ m/^SELECT/; return };
        local $h->{Callbacks} = {prepare => $cb, prepare_cached => $cb};
        my $locked = $items->insert({name => 'locked'}, read_back => 'txn');
    }
    like($read_sql[0], qr/^SELECT .* FROM "trig_items" WITH \(UPDLOCK, ROWLOCK\) WHERE "id" = \?$/, "'txn' reads the row back with the lock hint");

    my $other = $orm->handle('trig_off')->insert({name => 'x'});
    ok($other->field('id'), "A table whose trigger is disabled uses OUTPUT");

    my @zero = map { $orm->insert(trig_zero => {name => $_}) } qw/first second/;
    is([map { [$_->field('id'), $_->field('name')] } @zero], [[0, 'first'], [1, 'second']], "A generated key may be 0");

    $row->update({name => 'renamed'});
    is($items->find($row->field('id'))->field('name'), 'renamed', "An update reads the row back by its key");

    my @up_sql;
    my $up = do {
        my $h  = $orm->connection->dbh;
        my $cb = sub { push @up_sql => $_[1]; return };
        local $h->{Callbacks} = {prepare => $cb, prepare_cached => $cb};
        $orm->upsert(trig_items => {id => $row->field('id'), name => 'upserted'}, data => 1, read_back => 'compat');
    };
    is($up->{name}, 'upserted', "upsert() updates a row of a table with a trigger");
    ok((grep { m/^UPDATE / } @up_sql), "the upsert's UPDATE was prepared");
    unlike(join("\n" => @up_sql), qr/OUTPUT/, "upsert() on a table with a trigger sends no OUTPUT clause");

    my $gone = $items->insert({name => 'gone'});
    my ($count, @keys_sql);
    {
        my $h  = $orm->connection->dbh;
        my $cb = sub { push @keys_sql => $_[1] if $_[1] =~ m/^SELECT/; return };
        local $h->{Callbacks} = {prepare => $cb};
        $count = $items->where({name => 'gone'})->delete(mark_deleted => 1);
    }
    is($count, 1, "mark_deleted selects the keys on a table with a trigger");
    like($keys_sql[0], qr/^SELECT "id" FROM "trig_items" WITH \(UPDLOCK, ROWLOCK\) WHERE /, "with the lock hint after the table name");
    ok($gone->was_deleted, "and marks the row deleted");

    $dbh->do($_) for 'DROP TABLE trig_items', 'DROP TABLE trig_log', 'DROP TABLE trig_off', 'DROP TABLE trig_zero';
};

# Triggers that SET NOCOUNT ON, which send no row counts of their own. trigger_counts covers triggers without it.
# One DML statement touches no rows, the other two.
subtest trigger_nocount => sub {
    my $dbh = $db->connect;
    $dbh->do($_)
        for (
        'CREATE TABLE nc_log (id int IDENTITY(1,1) PRIMARY KEY, n int NOT NULL)',
        'INSERT INTO nc_log (n) VALUES (0), (0)',
        'CREATE TABLE nc_items (id int IDENTITY(1,1) PRIMARY KEY, name nvarchar(20) NOT NULL)',
        'CREATE TRIGGER nc_items_t ON nc_items AFTER INSERT, UPDATE, DELETE AS BEGIN SET NOCOUNT ON; UPDATE nc_log SET n = n + 1 WHERE 1 = 0; UPDATE nc_log SET n = n + 1 END',
        );

    my $orm   = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $items = $orm->handle('nc_items');

    my $one = $items->insert({name => 'one'});
    is($one->field('id'),                                                         1,       "An insert reads its generated key");
    is($items->insert({name => "by $_"}, read_back => $_)->field('name'),         "by $_", "read_back $_ reads the row back") for qw/compat txn/;
    is($orm->insert_many(nc_items => [{name => 'a'}, {name => 'b'}], count => 1), 2,       "insert_many() counts the rows inserted");

    ok($orm->update_row(nc_items => $one, {name => 'uno'}), "update_row() returns the row");
    is($items->where({name => 'uno'})->update({name => 'one'}), 1, "A handle update counts the rows updated");

    my $gone = $items->where({name => 'a'})->one;
    is($items->where({name => 'a'})->delete(mark_deleted => 1), 1, "delete(mark_deleted => 1) counts the rows deleted");
    ok($gone->was_deleted, "and marks the row deleted");
    is($items->where({name => 'b'})->delete, 1, "A plain delete counts the rows deleted");

    $dbh->do($_) for 'DROP TABLE nc_items', 'DROP TABLE nc_log';
};

subtest trigger_counts => sub {
    my $dbh = $db->connect;
    $dbh->do($_) for 'CREATE TABLE tc_log (id int IDENTITY(1,1) PRIMARY KEY, n int NOT NULL)', 'INSERT INTO tc_log (n) VALUES (0), (0)';

    # Triggers without SET NOCOUNT ON send their own row counts before the write's.
    my %touch = (zero => 'WHERE 1 = 0', two => '');
    for my $kind (sort keys %touch) {
        my $table = "tc_$kind";
        $dbh->do($_)
            for (
            "CREATE TABLE $table (id int IDENTITY(1,1) PRIMARY KEY, name nvarchar(20) NOT NULL)",
            "CREATE TRIGGER ${table}_t ON $table AFTER INSERT, UPDATE, DELETE AS BEGIN UPDATE tc_log SET n = n + 1 $touch{$kind} END",
            );

        my $orm   = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
        my $items = $orm->handle($table);

        my $one = $items->insert({name => 'one'});
        is($one->field('id'), 1, "$kind: an insert reads its generated key");
        my $id = 2;
        for my $entry (qw/compat txn off/) {
            my $got = $items->insert({name => $entry}, read_back => $entry);
            is($got->field('id'), $id++, "$kind: read_back $entry reads the generated key");
        }
        is($orm->insert_many($table => [{name => 'a'}, {name => 'b'}], count => 1), 2, "$kind: insert_many() counts the rows inserted");

        my $uno = $orm->update_row($table => $one, {name => 'uno'});
        is($uno->field('name'), 'uno', "$kind: update_row() returns the row");
        my $loaded = $orm->update_row($table => $uno, {name => 'one'}, read_back => 'txn');
        is($loaded->field('name'),                                                                                   'one', "$kind: update_row() with read_back 'txn' returns the row");
        is($orm->update_row($table => {id => 99}, {name => 'x'}, enforce_canon => 0),                                undef, "$kind: update_row() of no row returns undef");
        is($orm->update_row($table => {id => 99}, {name => 'x'}, enforce_canon => 0, read_back => 'txn'),            undef, "$kind: and so it does with read_back 'txn'");
        is($orm->connection->bulk_write($items->source, "UPDATE $table SET name = name WHERE id = 1 -- a note", []), 1,     "$kind: bulk_write() counts the rows after SQL ending in a comment");

        is($items->where({name => 'one'})->update({name => 'uno'}),  1, "$kind: a handle update counts the rows updated");
        is($items->where({name => 'nobody'})->update({name => 'x'}), 0, "$kind: and counts no rows");

        my $gone = $items->where({name => 'a'})->one;
        is($items->where({name => ['a', 'b']})->delete(mark_deleted => 1), 2, "$kind: delete(mark_deleted => 1) counts the rows deleted");
        ok($gone->was_deleted, "$kind: and marks the row deleted");
        is($items->where({name => 'uno'})->delete,                                1, "$kind: a plain delete counts the rows deleted");
        is($orm->connection->delete_row($table => {id => 2}, enforce_canon => 0), 1, "$kind: delete_row() counts the row deleted");
    }

    $dbh->do($_) for 'DROP TABLE tc_zero', 'DROP TABLE tc_two', 'DROP TABLE tc_log';
};

# When a DELETE or UPDATE has an OUTPUT clause, SQL Server does not run the triggers of the tables that its foreign key
# actions change, so the ORM must leave OUTPUT out. The trigger here has no SET NOCOUNT ON, so it sends a count too.
subtest cascade_triggers => sub {
    my $dbh = $db->connect;
    $dbh->do($_)
        for (
        'CREATE TABLE ct_log (id int IDENTITY(1,1) PRIMARY KEY, what nvarchar(20))',
        'CREATE TABLE ct_orgs (id int PRIMARY KEY, name nvarchar(20))',
        'CREATE TABLE ct_users (id int IDENTITY(1,1) PRIMARY KEY, login nvarchar(20) NOT NULL UNIQUE, org_id int REFERENCES ct_orgs (id) ON DELETE CASCADE)',
        'CREATE TABLE ct_tags (id int PRIMARY KEY)',
        'CREATE TABLE ct_posts (id int PRIMARY KEY, login nvarchar(20) REFERENCES ct_users (login) ON UPDATE CASCADE ON DELETE CASCADE, tag_id int REFERENCES ct_tags (id) ON DELETE SET NULL)',
        'CREATE TRIGGER ct_posts_log ON ct_posts AFTER UPDATE, DELETE AS INSERT INTO ct_log (what) SELECT login FROM deleted',
        # Two tables that reference each other. This is allowed if one key acts on deletes and the other on updates.
        'CREATE TABLE ct_a (id int PRIMARY KEY, b_id int)',
        'CREATE TABLE ct_b (id int PRIMARY KEY, a_id int REFERENCES ct_a (id) ON DELETE CASCADE)',
        'ALTER TABLE ct_a ADD CONSTRAINT ct_a_b FOREIGN KEY (b_id) REFERENCES ct_b (id) ON UPDATE CASCADE',
        'CREATE TRIGGER ct_b_t ON ct_b AFTER DELETE AS RETURN',
        );
    my $reset = sub {
        $dbh->do($_)
            for (
            'DELETE FROM ct_orgs',
            'DELETE FROM ct_tags',
            'DELETE FROM ct_log',
            "INSERT INTO ct_orgs (id, name) VALUES (1, 'one')",
            "INSERT INTO ct_users (login, org_id) VALUES ('ann', 1)",
            'INSERT INTO ct_tags (id) VALUES (1)',
            "INSERT INTO ct_posts (id, login, tag_id) VALUES (1, 'ann', 1), (2, 'ann', 1), (3, 'ann', 1)",
            );
    };

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $map = $orm->db_map;
    is(
        {map { ($_ => $map->table_ref($_)->{triggers}) } qw/ct_posts ct_users ct_orgs ct_tags ct_log ct_a ct_b/},
        {ct_posts => 1, ct_users => 'delete update', ct_orgs => 'delete', ct_tags => 'delete', ct_log => undef, ct_a => 'delete', ct_b => 1},
        "The scan finds the writes that run a trigger of another table, also through several foreign keys",
    );

    my ($users, $ann) = ($orm->handle('ct_users'), {login => 'ann'});
    my @writes = (
        ['delete(mark_deleted => 1)',            1,     sub { $users->where($ann)->delete(mark_deleted => 1) }],
        ['a delete of the grandparent',          1,     sub { $orm->handle('ct_orgs')->where({id => 1})->delete(mark_deleted => 1) }],
        ['a delete that sets the child to NULL', 1,     sub { $orm->handle('ct_tags')->where({id => 1})->delete(mark_deleted => 1) }],
        ['update() on a row',                    'bea', sub { $users->where($ann)->one->update({login => 'bea'})->field('login') }],
        ['cas_update()',                         'bea', sub { $users->where($ann)->one->cas_update({login => 'bea'}, cas => ['org_id'])->field('login') }],
        ['update_row() that reads nothing back', 'bea', sub { $orm->update_row(ct_users => $users->where($ann)->one, {login => 'bea'}, read_back => 'off')->field('login') }],
        ['a plain delete',                       1,     sub { $users->where($ann)->delete }],
        ['an update through a handle',           1,     sub { $users->where($ann)->update({login => 'bea'}) }],
    );
    for my $write (@writes) {
        my ($name, $want, $code) = @$write;
        $reset->();
        $orm->clear_cache;
        is($code->(),                                            $want, "$name returns the result of the write itself");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM ct_log'), 3,     "$name runs the trigger of the child table");
    }

    $reset->();
    my $rows = $users->insert_many([{login => 'cid'}, {login => 'dee'}], read_back => 'full');
    is([map { $_->field('login') } @$rows], ['cid', 'dee'], "insert_many() still returns rows whose keys the database generates");
    my $org = $orm->handle('ct_orgs')->find(1);
    my $sql = capture_sql($orm, sub { $org->update({name => 'uno'}) });
    like($sql, qr/^UPDATE "ct_orgs" .* OUTPUT /, "An update that runs no trigger still uses OUTPUT");

    $dbh->do('ALTER TABLE ct_a DROP CONSTRAINT ct_a_b');
    $dbh->do("DROP TABLE $_") for qw/ct_b ct_a ct_posts ct_tags ct_users ct_orgs ct_log/;
};

# By default SQL Server stops a recursive query with an error after 100 steps.
subtest long_chain => sub {
    my $dbh = $db->connect;
    $dbh->do(join "\n" => 'CREATE TABLE lc_0 (id int PRIMARY KEY)', map { "CREATE TABLE lc_$_ (id int PRIMARY KEY REFERENCES lc_@{[$_ - 1]} (id) ON DELETE CASCADE)" } 1 .. 101);
    $dbh->do('CREATE TRIGGER lc_t ON lc_101 AFTER DELETE AS RETURN');

    # The tables are dropped first, so that a failed scan does not break the scans of the other tests.
    my $got = eval {
        DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->db_map->table_ref('lc_0')->{triggers};
    } // $@;
    $dbh->do('DROP TABLE ' . join ', ' => map { "lc_$_" } reverse 0 .. 101);
    is($got, 'delete', "The scan follows more than 100 foreign keys to a trigger");
};

# If a write that also selects @@ROWCOUNT fails, its statement handle keeps the connection busy until it is destroyed.
subtest refused_writes => sub {
    my $dbh = $db->connect;
    $dbh->do($_)
        for (
        'CREATE TABLE rw_users (id int PRIMARY KEY)',
        'CREATE TABLE rw_posts (id int PRIMARY KEY, user_id int REFERENCES rw_users (id) ON DELETE CASCADE)',
        'CREATE TRIGGER rw_posts_t ON rw_posts AFTER DELETE AS RETURN',
        'CREATE TABLE rw_notes (user_id int REFERENCES rw_users (id), post_id int REFERENCES rw_posts (id))',
        'INSERT INTO rw_users (id) VALUES (1)',
        'INSERT INTO rw_posts (id) VALUES (1)',
        'INSERT INTO rw_notes (user_id, post_id) VALUES (1, 1)',
        );

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    for my $table (qw/rw_users rw_posts/) {
        my $row     = $orm->find($table => 1);
        my $refused = sub { $row->delete };
        is(dies { $refused->() }->kind, 'foreign_key_violation', "$table: the server refuses the delete");
        is($orm->handle($table)->count, 1,                       "$table: and the next query works");

        $orm->txn(sub {
            ok(dies { $orm->txn($refused) }, "$table: the server refuses it in a nested transaction");
            $orm->insert($table => {id => 2});
        });
        is($orm->handle($table)->count, 2, "$table: and the outer transaction commits");
    }

    $dbh->do("DROP TABLE $_") for qw/rw_notes rw_posts rw_users/;
};

# INSTEAD OF triggers on an updatable view. Their last statements touch three rows and none, yet @@ROWCOUNT gives the
# view statement's count. SCOPE_IDENTITY() is NULL in the view's scope, so an insert cannot read its generated key.
subtest view_instead_of => sub {
    my $dbh = $db->connect;
    $dbh->do($_)
        for (
        'CREATE TABLE io_base (id int IDENTITY(1,1) PRIMARY KEY, name nvarchar(20) NOT NULL)',
        'CREATE TABLE io_log (id int IDENTITY(1,1) PRIMARY KEY, n int)',
        "INSERT INTO io_base (name) VALUES (N'one'), (N'two')",
        'CREATE VIEW io_view AS SELECT id, name FROM io_base',
        'CREATE TRIGGER io_view_ins ON io_view INSTEAD OF INSERT AS BEGIN INSERT INTO io_base (name) SELECT name FROM inserted; INSERT INTO io_log (n) VALUES (1), (1), (1) END',
        'CREATE TRIGGER io_view_upd ON io_view INSTEAD OF UPDATE AS BEGIN UPDATE b SET name = i.name FROM io_base b JOIN inserted i ON b.id = i.id; UPDATE io_log SET n = n WHERE 1 = 0 END',
        );

    my $orm  = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1, pks => {io_view => ['id']});
    my $view = $orm->handle('io_view');
    is($orm->db_map->table_ref('io_view')->{triggers}, 1, "The scan marks a view with a trigger");

    is($orm->update_row(io_view => {id => 1}, {name => 'uno'}, enforce_canon => 0)->field('name'), 'uno', "update_row() reads the row back");
    is($orm->update_row(io_view => {id => 99}, {name => 'x'}, enforce_canon => 0),                 undef, "update_row() of no row returns undef");
    is($view->where({name => ['uno', 'two']})->update({name => 'both'}),                           2,     "A handle update counts the view's rows, not the trigger's");
    is($orm->insert_many(io_view => [{name => 'a'}, {name => 'b'}], count => 1),                   2,     "insert_many() counts the rows inserted");

    like(dies { my $row = $view->insert({name => 'c'}) }, qr/got no value for the primary key 'id', and the database generated none/, "An insert cannot read its generated key");
    is($dbh->selectrow_array("SELECT COUNT(*) FROM io_base WHERE name = N'c'"), 0, "and writes nothing");

    $dbh->do($_) for 'DROP VIEW io_view', 'DROP TABLE io_base', 'DROP TABLE io_log';
};

subtest clr_types => sub {
    my $dbh = $db->connect;
    $dbh->do('CREATE TABLE places (id int IDENTITY(1,1) PRIMARY KEY, name nvarchar(20), loc geography, shape geometry, node hierarchyid)');

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1, omit => {places => [qw/loc shape/]});
    is(
        $orm->db_map->table_ref('places')->{fields},
        hash {
            field loc   => hash { field db_type => 'geography';   field affinity => 'string'; etc };
            field shape => hash { field db_type => 'geometry';    field affinity => 'string'; etc };
            field node  => hash { field db_type => 'hierarchyid'; field affinity => 'string'; etc };
            etc;
        },
        "The scan finds geography, geometry, and hierarchyid fields",
    );

    my $places = $orm->handle('places');
    my $row    = $places->insert({name => 'here', loc => 'POINT(1 2)', shape => 'POINT(3 4)', node => '/1/2/'}, read_back => 'off');
    ok($row->field('id'), "WKT and hierarchyid text are written");

    $orm->clear_cache;    # so the reads below do not find the values as given
    my ($got) = $places->where({id => $row->field('id')})->fields({wkt => \'loc.STAsText()', box => \'shape.STAsText()', path => \'node.ToString()'})->all;
    is($got->field('wkt'),  'POINT (1 2)', "geography reads back as WKT through SQL");
    is($got->field('box'),  'POINT (3 4)', "and geometry");
    is($got->field('path'), '/1/2/',       "and hierarchyid as text");

    is($places->find($row->field('id'))->field('name'), 'here', "With the spatial fields omitted, a find works");
    is($places->find($row->field('id'))->field('node'), '5B40', "hierarchyid reads as the hex of its bytes");
    like(dies { $places->find($row->field('id'))->field('loc') }, qr/right truncation/, "A geography value itself cannot be fetched through DBD::ODBC");

    $dbh->do('DROP TABLE places');
};

my $orm = SST::ORM->new(connect => sub { $db->connect }, build_schema => 1, read_back => 'full', autotype => ['DateTime', 'UUID', 'JSON', 'Boolean']);
my $map = $orm->db_map;

subtest schema_building => sub {
    ok($map->table_ref($_), "Built and scanned $_") for qw/authors posts kinds busy/;
    is($map->pk('posts'),                    ['id'],                             "Primary key");
    is($map->table_ref('authors')->{unique}, [['name']],                         "Unique key");
    is($map->table_ref('posts')->{fk},       {authors => [{author_id => 'id'}]}, "Foreign key");
    ok($map->field(posts => 'id')->{db_fills},              "Identity column is filled by the database");
    ok($map->field(posts => 'doubled')->{db_refuses_value}, "A computed column refuses a value");
    ok($map->table_ref('busy')->{view}, "The view was built");

    my $off = SST::ORM->offline(dialect => 'sqlserver');
    for my $t (qw/authors posts/) {
        is($off->db_map->pk($t), $map->pk($t), "$t: the offline primary key matches the scan");
        for my $f (sort keys %{$map->table_ref($t)->{fields}}) {
            my ($o, $s) = ($off->db_map->field($t, $f), $map->field($t, $f));
            is([map { $o->{$_} ? 1 : 0 } qw/db_fills db_refuses_value/], [map { $s->{$_} ? 1 : 0 } qw/db_fills db_refuses_value/], "$t.$f: and the fill facts");
            is($o->{affinity},                                           $s->{affinity},                                           "$t.$f: and the affinity");
        }
    }

    my ($timeout) = $orm->connection->dbh->selectrow_array('SELECT @@LOCK_TIMEOUT');
    is($timeout, 10000, "A setting runs as SET name value");
};

subtest insert_and_read_back => sub {
    my $authors = $orm->handle('authors');
    my $kim     = $authors->insert({name => 'Kim'});
    ok($kim->field('id'), "The generated key comes back");
    is($kim->field('active'), T(), "and the default, read back");

    for my $entry (qw/compat txn off/) {
        my $row = $authors->insert({name => "by $entry"}, read_back => $entry);
        ok($row->field('id'), "read_back $entry: the key comes back");
        is($authors->find($row->field('id'))->field('name'), "by $entry", "read_back $entry: and finds the row");
    }

    my $txn = $orm->txn;
    my $in  = $authors->insert({name => 'in a txn'}, read_back => 'txn');
    ok($in->field('id'), "Inside a transaction the key comes back too");
    $txn->rollback;
    ok(!$authors->where({name => 'in a txn'})->count, "and the rollback removes the row");
};

subtest output => sub {
    my $authors = $orm->handle('authors');
    my $sql     = capture_sql($orm, sub { $authors->insert({name => 'Out'}) });
    like($sql, qr/^INSERT INTO "authors" \("name"\) OUTPUT inserted\."active", inserted\."id", inserted\."name" VALUES \(\?\)$/, "An insert returns its row with OUTPUT");

    my $row = $authors->where({name => 'Out'})->one;
    $sql = capture_sql($orm, sub { $row->update({name => 'Out 2'}) });
    like($sql, qr/^UPDATE "authors" SET "name" = \? OUTPUT inserted\..* WHERE "id" = \?$/, "An update too");
    is($row->field('name'), 'Out 2', "and the row has the new value");

    $sql = capture_sql($orm, sub { $authors->where({name => 'Out 2'})->delete(mark_deleted => 1) });
    like($sql, qr/^DELETE FROM "authors" OUTPUT deleted\."id" WHERE/, "mark_deleted reads the deleted keys with OUTPUT");
    ok($row->was_deleted, "and marks the row deleted");
};

subtest queries => sub {
    my $author = $orm->handle('authors')->insert({name => 'Writer'});
    my $posts  = $orm->handle('posts');
    $posts->insert({author_id => $author->field('id'), title => "post $_", views => $_}) for 1 .. 10;

    is($posts->where({views => {'>' => 7}})->count,                                       3,         "count with where");
    is([map { $_->field('views') } $posts->order_by('views')->limit(3)->all],             [1, 2, 3], "order_by and limit");
    is([map { $_->field('views') } $posts->order_by('views')->limit(3)->offset(4)->all],  [5, 6, 7], "and offset");
    is([map { $_->field('views') } $posts->order_by({-desc => 'views'})->offset(8)->all], [2, 1],    "an offset alone");
    is(scalar(my @rows = $posts->limit(4)->all),                                          4,         "a limit with no order");
    is(scalar(@rows = $posts->offset(7)->all),                                            3,         "an offset with no order");

    my $one = $posts->where({views => 4})->one;
    is($one->field('doubled'),                          8,        "A computed column is read back");
    is($posts->find($one->field('id'))->field('title'), 'post 4', "find by key");

    is($posts->where({views => {'<' => 3}})->update({title => 'low'}), 2, "update by where");
    is($posts->where({title => 'low'})->count,                         2, "updated");

    my $row = $posts->where({views => 10})->one;
    $row->update({views => 11});
    is($posts->find($row->field('id'))->field('views'), 11, "update a row");
    is($row->field('doubled'),                          22, "and read it back");

    is([map { $_->field('id') } $orm->handle('busy')->order_by('views')->all], [map { $_->field('id') } $posts->where({views => {'>' => 5}})->order_by('views')->all], "The view reads through");

    $row->delete;
    ok(!$posts->find($row->field('id')), "delete a row");
    is($posts->where({views => 1})->delete, 1, "delete by where");
    my $marked = $posts->insert({author_id => $author->field('id'), title => 'marked', views => 77});
    is($posts->where({views => 77})->delete(mark_deleted => 1), 1, "delete with mark_deleted");
    ok($marked->was_deleted, "marks the fetched row deleted");
    is([$posts->limit(0)->all],                               [], "limit(0)");
    is([$posts->order_by('views')->limit(0)->offset(2)->all], [], "limit(0) with an order and an offset");

    my $many = $posts->insert_many([map { {author_id => $author->field('id'), title => "many $_"} } 1 .. 2]);
    is([map { $_->field('title') } @$many], ['many 1', 'many 2'], "insert_many returns the rows through OUTPUT");
    ok(!(grep { !$_->field('id') } @$many), "with their generated keys");
    is($posts->insert_many([map { {author_id => $author->field('id'), title => "many $_", views => 100 + $_} } 1 .. 5], count => 1), 5,            "insert_many with count");
    is([map { $_->field('views') } $posts->where({views => {'>' => 100}})->order_by('views')->all],                                  [101 .. 105], "writes the rows");

    my $big = $posts->insert_many([map { {author_id => $author->field('id'), title => "bulk $_", views => 1000 + $_} } 1 .. 2500], count => 1);
    is($posts->where({views => {'>' => 1000}})->count, 2500, "insert_many writes more rows than one INSERT takes, and more binds than one statement takes");

    $orm->handle('authors')->where({id => $author->field('id')})->delete;
    is($posts->where({author_id => $author->field('id')})->count, 0, "ON DELETE CASCADE");
};

subtest transactions => sub {
    my $authors = $orm->handle('authors');

    $orm->txn(sub { $authors->insert({name => 'committed'}) });
    ok($authors->where({name => 'committed'})->count, "commit");

    ok(
        !eval {
            $orm->txn(sub { $authors->insert({name => 'rolled back'}); die "oops\n" });
            1;
        },
        "A dying block"
    );
    ok(!$authors->where({name => 'rolled back'})->count, "rolls back");

    $orm->txn(sub {
        $authors->insert({name => 'outer'});
        ok(
            !eval {
                $orm->txn(sub { $authors->insert({name => 'inner'}); die "inner\n" });
                1;
            },
            "A nested block dies"
        );
        $orm->txn(sub { $authors->insert({name => 'inner kept'}) });
    });
    ok($authors->where({name  => 'outer'})->count,      "the outer transaction commits");
    ok(!$authors->where({name => 'inner'})->count,      "without the rolled back savepoint");
    ok($authors->where({name  => 'inner kept'})->count, "with the committed savepoint");

    my $err = dies {
        $orm->txn(sub {
            $authors->insert({name => 'before the failure'});
            $authors->insert({name => 'outer'});
        });
    };
    is($err && $err->kind, 'unique_violation', "A failed statement throws");
    ok(!$authors->where({name => 'before the failure'})->count, "and the transaction rolls back");

};

subtest isolation => sub {
    my $dbh     = $orm->connection->dbh;
    my $level   = sub { ($dbh->selectrow_array('SELECT transaction_isolation_level FROM sys.dm_exec_sessions WHERE session_id = @@SPID'))[0] };
    my $authors = $orm->handle('authors');
    $dbh->do('ALTER DATABASE qorm SET ALLOW_SNAPSHOT_ISOLATION ON');

    my %code = ('read uncommitted' => 1, 'read committed' => 2, 'repeatable read' => 3, 'serializable' => 4, 'snapshot' => 5);
    for my $name (sort keys %code) {
        my $in = $orm->txn(isolation => $name, sub { $authors->count; $level->() });
        is($in,        $code{$name}, "$name: the transaction runs at the level");
        is($level->(), 2,            "$name: and the session is back at read committed after the commit");

        ok(
            !eval {
                $orm->txn(isolation => $name, sub { die "oops\n" });
                1;
            },
            "$name: a block that dies"
        );
        is($level->(), 2, "$name: the session is back at read committed after the rollback");
    }

    my $failing = sub { $orm->do('SELECT id FROM no_such_table') };
    my $error;
    is(
        warnings {
            $error = dies { $orm->txn(isolation => 'serializable', $failing) }
        },
        [],
        "A failed statement ends a transaction with no warning"
    );
    like($error, qr/no_such_table/, "but with its error");
    is($level->(), 2, "and the session is back at read committed");

    is($orm->txn(sub { $level->() }), 2, "The default is read committed");

    # The ORM sends a SET only when the level differs from the session's.
    for my $end (qw/commit rollback/) {
        for my $step (['default', 2], ['serializable', 4], ['default', 2], ['snapshot', 5], ['default', 2]) {
            my ($name, $code) = @$step;
            my @level = $name eq 'default' ? () : (isolation => $name);
            my $in;
            $orm->txn(@level, sub { $authors->count; $in = $level->(); $_[0]->rollback if $end eq 'rollback' });
            is($in, $code, "$end: $name runs at its level");
        }
        is($level->(), 2, "$end: the session ends at read committed");
    }
    like(
        dies {
            $orm->txn(isolation => 'chaos', sub { 1 })
        },
        qr/^The SQLServer dialect has no 'chaos' isolation level\. Use 'read uncommitted', 'read committed', 'repeatable read', 'serializable', 'snapshot', or 'server'/,
        "Another level croaks, naming the level and the database"
    );

    $dbh->do('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE');
    is($orm->txn(isolation => 'server', sub { $level->() }), 4, "'server' keeps the session's level");
    is($level->(),                                           4, "and leaves it alone");
    is($orm->txn(sub { $level->() }),                        4, "A level set through the raw handle is not seen");
    $dbh->do('SET TRANSACTION ISOLATION LEVEL READ COMMITTED');
};

subtest isolation_baseline => sub {
    my $strict  = DBIx::QuickORM->new(connect => sub { $db->connect }, isolation => 'serializable');
    my $dbh     = $strict->connection->dbh;
    my $level   = sub { ($dbh->selectrow_array('SELECT transaction_isolation_level FROM sys.dm_exec_sessions WHERE session_id = @@SPID'))[0] };
    my $authors = $strict->handle('authors');

    is($level->(), 4, "An ORM-wide level is set for the session when connecting");
    my @sets;
    $dbh->{Callbacks} = {prepare => sub { push @sets => $_[1] if $_[1] =~ m/^SET TRANSACTION/; return }};
    my $in = $strict->txn(sub { $authors->count; $level->() });
    is($in,    4,  "A transaction at the baseline runs at it");
    is(\@sets, [], "and sends no SET");

    $in = $strict->txn(isolation => 'snapshot', sub { $authors->count; $level->() });
    is($in,        5,                                                                                            "A transaction at another level runs at it");
    is($level->(), 4,                                                                                            "and the session returns to the baseline after");
    is(\@sets,     ['SET TRANSACTION ISOLATION LEVEL SNAPSHOT', 'SET TRANSACTION ISOLATION LEVEL SERIALIZABLE'], "with one SET each way");
    delete $dbh->{Callbacks};

    $authors->insert({name => 'baseline'});
    is($level->(), 4, "A statement outside a transaction runs at the baseline");
};

subtest error_kinds => sub {
    my $authors = $orm->handle('authors');
    my $kind    = sub {
        my ($code) = @_;
        my $err = dies { $code->() };
        ref($err) ? $err->kind : "not an exception: " . ($err // 'none');
    };
    $authors->insert({name => 'unique'});
    is($kind->(sub { $authors->insert({name => 'unique'}) }), 'unique_violation',   "unique");
    is($kind->(sub { $authors->insert({name => undef}) }),    'not_null_violation', "not null");
    is($kind->(sub { $orm->handle('posts')->insert({author_id => 999999, title => 'x'}) }), 'foreign_key_violation', "foreign key");
    my $author = $authors->insert({name => 'checked'});
    is($kind->(sub { $orm->handle('posts')->insert({author_id => $author->field('id'), title => 'x', views => -1}) }), 'check_violation', "check");
};

subtest joins => sub {
    my $writer = $orm->insert(authors => {name => 'Joiner'});
    my $quiet  = $orm->insert(authors => {name => 'Quiet'});
    $orm->insert(posts => {author_id => $writer->field('id'), title => "joined $_"}) for 1, 2;

    my @rows = $orm->handle('posts')->join('authors', as => 'writer')->where({'writer.name' => 'Joiner'})->order_by('posts.title')->all;
    is([map { $_->data->{'posts.title'} } @rows], ['joined 1', 'joined 2'], "An inner join with an alias");
    is($rows[0]->row('writer')->field('id'),      $writer->field('id'),     "returns the joined row");

    my @left = $orm->handle('authors')->left_join('posts')->where({'authors.name' => ['Joiner', 'Quiet']})->order_by('authors.name')->all;
    is(scalar(grep { !$_->row('posts') } @left), 1, "A left join keeps the author with no posts");
};

subtest types => sub {
    my $kinds = $orm->handle('kinds');

    my $true  = $kinds->insert({flag => 1});
    my $false = $kinds->insert({flag => 0});
    is($kinds->find($true->field('id'))->field('flag'),  T(), "Boolean true");
    is($kinds->find($false->field('id'))->field('flag'), F(), "Boolean false");
    is($kinds->where({flag => 1})->count,                1,   "Boolean in a where");

    require DateTime;
    my $when = DateTime->new(year => 2026, month => 3, day => 4, hour => 5, minute => 6, second => 7, nanosecond => 123_456_700, time_zone => 'America/New_York');
    my $row  = $kinds->insert({at => $when, day => $when, local => $when});
    my $back = $kinds->find($row->field('id'));
    my $at   = $back->field('at')->datetime;
    is($at->epoch,                                             $when->epoch,                 "datetimeoffset keeps the instant");
    is($at->nanosecond,                                        $when->nanosecond,            "and the fraction");
    is($at->offset,                                            $when->offset,                "and the offset");
    is($back->field('day')->datetime->ymd,                     '2026-03-04',                 "date");
    is($back->field('local')->datetime->strftime('%F %T.%6N'), '2026-03-04 05:06:07.123457', "datetime2(6) keeps the wall clock, rounded to its scale");
    is($kinds->where({at => $when})->count,                    1,                            "A DateTime in a where matches");

    my $text = "caf\x{e9} \x{4e2d}\x{6587} \x{1F600}";
    $row = $kinds->insert({body => $text});
    is($kinds->find($row->field('id'))->field('body'), $text, "Unicode text, astral too");
    is($kinds->where({body => $text})->count,          1,     "and in a where");
    my $long = "\x{1F600}x" x 50_000;
    $row = $kinds->insert({body => $long});
    is($kinds->find($row->field('id'))->field('body'), $long, "Long text");

    my $bytes = join '' => map { chr } 0 .. 255;
    $row = $kinds->insert({data => $bytes x 100});
    is($kinds->find($row->field('id'))->field('data'), $bytes x 100, "Binary data");
    is($kinds->where({data => $bytes x 100})->count,   1,            "and in a where");
    $kinds->insert_many([{data => $bytes}, {data => "caf\xc3\xa9"}], count => 1);
    is([map { $_->field('data') } $kinds->order_by({-desc => 'id'})->limit(2)->all], ["caf\xc3\xa9", $bytes], "and through insert_many()");

    my $uuid     = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $explicit = SST::ORM->new(connect => sub { $db->connect }, types => {kinds => {token => 'UUID'}})->handle('kinds');
    $row = $explicit->insert({token => $uuid});
    is($explicit->find($row->field('id'))->field('token'), uc($uuid), "An explicit UUID type reads in upper case, as SQL Server sends it");
    is($explicit->where({token => $uuid})->count,          1,         "and matches in a where");

    my $dbh = $db->connect;
    $dbh->do('CREATE TABLE scan_kinds (id int IDENTITY(1,1) PRIMARY KEY, g uniqueidentifier, on_off bit, small smalldatetime)');
    $dbh->do('CREATE TABLE scan_keys (id uniqueidentifier PRIMARY KEY, name nvarchar(20))');
    my $scan_orm = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    is($scan_orm->db_map->field(scan_kinds => 'g')->{orm_type}, 'DBIx::QuickORM::Type::UUID', "autotype gives a scanned uniqueidentifier UUID");
    my $scanned = $scan_orm->handle('scan_kinds');
    $row = $scanned->insert({g => $uuid});
    is($row->field('g'),                                               uc($uuid), "A lower-case UUID comes back from the insert in upper case");
    is($scanned->find($row->field('id'))->field('g'),                  uc($uuid), "and reads in upper case");
    is($scanned->where({g => $uuid})->count,                           1,         "and matches a lower-case UUID in a where");
    is($scanned->insert({g => $uuid}, read_back => 'off')->field('g'), uc($uuid), "Under 'off' the row holds the upper-case UUID it wrote");

    my $keys = $scan_orm->handle('scan_keys');
    is($scan_orm->db_map->field(scan_keys => 'id')->{orm_type}, 'DBIx::QuickORM::Type::UUID', "A uniqueidentifier key gets UUID");
    my $UPPER = qr/^[0-9A-F]{8}-[0-9A-F]{4}-7[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}\z/;
    my $made  = $keys->insert({name => 'made'});
    like($made->field('id'), $UPPER, "The generated key is an upper-case version 7 UUID");
    is($keys->find($made->field('id'))->field('name'), 'made', "which finds the row");
    like($keys->insert({name => 'given'}, read_back => 'off')->field('id'), $UPPER, "Under 'off' the generated key is upper case too");
    $dbh->do('DROP TABLE scan_keys');

    is($scan_orm->db_map->field(scan_kinds => 'on_off')->{orm_type}, 'DBIx::QuickORM::Type::Boolean', "autotype gives a scanned bit Boolean");
    $row = $scanned->insert({on_off => 'true'});
    is($scanned->find($row->field('id'))->field('on_off'), T(), "which reads as a boolean");

    $row = $scanned->insert({small => $when});
    is($scanned->find($row->field('id'))->field('small')->string, '2026-03-04T05:06:00', "A scanned smalldatetime takes a DateTime and reads as one, to the minute");
    is($scanned->where({small => {'<=' => $when}})->count,        1,                     "and where() takes one too");
    $dbh->do('DROP TABLE scan_kinds');

    $row = $kinds->insert({meta => {a => [1, 2], s => "\x{e9}\x{1F600}"}});
    is($kinds->find($row->field('id'))->field('meta'), {a => [1, 2], s => "\x{e9}\x{1F600}"}, "JSON");

    $row = $kinds->insert({mood => 'sad'});
    is($kinds->find($row->field('id'))->field('mood'), 'sad', "An enum column");
    my $err = dies { $kinds->insert({mood => 'angry'}) };
    is($err && $err->kind, 'check_violation', "refuses other values");
};

# DBD::ODBC sends a string without Perl's UTF-8 flag as bytes, and the server then stores ? for each one outside ASCII.
subtest latin1_text => sub {
    $db->connect->do('CREATE TABLE narrow (id int IDENTITY(1,1) PRIMARY KEY, name varchar(20), notes varchar(max), data sql_variant)');
    my $narrow = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->handle('narrow');
    my $row    = $narrow->insert({name => "Ren\xe9"});
    $narrow->insert_many([{name => "Zo\xeb"}, {name => "Andr\xe9"}], count => 1);
    is([map { $_->field('name') } $narrow->order_by('id')->all], ["Ren\xe9", "Zo\xeb", "Andr\xe9"], "A varchar field keeps Latin-1 text");
    $row->update({name => "Andr\xe9"});
    is($narrow->where({name => "Andr\xe9"})->count, 2, "that update() writes and where() finds");

    my $long = "\xe9" x 20_000;
    $row->update({notes => $long, data => "Ren\xe9"});
    is($narrow->where({notes => $long})->count,               1, "A varchar(max) field keeps long text");
    is($narrow->where(\q{data = N'Ren' + NCHAR(233)})->count, 1, "A sql_variant field keeps Latin-1 text");
    is($narrow->where({data => "Ren\xe9"})->count,            1, "that where() finds");
};

subtest temp_tables => sub {
    like(dies { $orm->handle('authors')->temp_table }, qr/cannot use SQL Server temporary tables/, "Temporary tables croak");
    like(dies { $orm->handle('authors')->temp_view },  qr/no temporary views/,                     "Temporary views croak");
};

subtest second_connection => sub {
    my $other = SST::ORM->new(connect => sub { $db->connect });
    my $row   = $orm->handle('authors')->insert({name => 'shared'});
    is($other->handle('authors')->find($row->field('id'))->field('name'), 'shared', "Another connection sees the row");
};

subtest find_many    => sub { find_many_checks($db) };
subtest column_types => sub { column_type_checks($db) };
subtest listed_types => sub { listed_type_checks($db) };
subtest numbers      => sub { number_checks($db) };
subtest money        => sub { money_checks($db) };
subtest forks        => sub { fork_checks($db) };

# race_at leaves out serializable. At that level the locked read takes a key-range lock, so the other session's insert
# waits, and the staged race cannot run.
subtest upsert => sub {
    $db->connect->do('ALTER DATABASE qorm SET ALLOW_SNAPSHOT_ISOLATION ON');
    upsert_checks($db, native => 1, identity => 'INT IDENTITY PRIMARY KEY', lock => qr{ WITH \(UPDLOCK, ROWLOCK\) }, race_at => {snapshot => 'serialization_failure'});
};

subtest upsert_statement => sub {
    my $dbh = $db->connect;
    $dbh->do('CREATE TABLE merge_users (id INT IDENTITY PRIMARY KEY, email VARCHAR(50) NOT NULL UNIQUE, name NVARCHAR(40))');
    $dbh->do('CREATE TABLE merge_big (id BIGINT PRIMARY KEY, name NVARCHAR(40))');
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);

    my @sql;
    my $guard = mock 'DBI::st' => (around => [execute => sub { my $orig = shift; push @sql => $_[0]->{Statement} =~ m/^(\w+)/; $orig->(@_) }]);

    my $id = $orm->upsert(merge_users => {email => 'a@x', name => 'A'}, by => ['email'])->field('id');
    is(\@sql, ['MERGE'], "by a unique key, a new row takes one statement");
    @sql = ();
    is($orm->upsert(merge_users => {email => 'a@x', name => 'B'}, by => ['email'])->field('id'), $id,       "a stored row keeps its key");
    is(\@sql,                                                                                    ['MERGE'], "and takes one statement too");

    # MERGE refuses a value for an identity column, even when the row is stored.
    @sql = ();
    is($orm->upsert(merge_users => {id => $id, email => 'a@x', name => 'C'}, data => 1)->{name}, 'C', "an upsert by an identity key works");
    ok(!(grep { $_ eq 'MERGE' } @sql), "it reads the row first");

    # A MERGE gives each column one type for all rows, which would change the plain values beside an sql() value.
    $dbh->do("CREATE TABLE merge_mix (id INT PRIMARY KEY, code VARCHAR(10) DEFAULT 'none', price DECIMAL(10,4), at DATETIMEOFFSET)");
    my $mix = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    $mix->upsert_many(merge_mix => [{id => 1, code => sql('5')}, {id => 2, code => '007'}]);
    $mix->upsert_many(merge_mix => [{id => 1, price => sql('CAST(5 AS DECIMAL(10,2))')}, {id => 2, price => '2.7512'}]);
    is($dbh->selectrow_array('SELECT code FROM merge_mix WHERE id = 2'),  '007',    "text beside a number from sql() is stored as given");
    is($dbh->selectrow_array('SELECT price FROM merge_mix WHERE id = 2'), '2.7512', "and a number keeps its digits");
    $mix->upsert(merge_mix => {id => 3, code => sql('DEFAULT')});
    is($dbh->selectrow_array('SELECT code FROM merge_mix WHERE id = 3'), 'none', "sql('DEFAULT') works");

    my @ids = ('9007199254740992', '9007199254740993');
    $orm->upsert(merge_big => {id => $_, name => $_}) for @ids;
    is([map { $orm->find(merge_big => $_)->field('name') } @ids], \@ids, "two large keys that differ in the last digit are two rows");
};

# A snapshot update conflict ends the whole transaction, even inside a savepoint, and the driver opens a new one at the
# next statement.
subtest snapshot_conflict_ends_the_transaction => sub {
    my $dbh = $db->connect;
    $dbh->do('ALTER DATABASE qorm SET ALLOW_SNAPSHOT_ISOLATION ON');
    $dbh->do('CREATE TABLE snap_items (id INT PRIMARY KEY, name NVARCHAR(40))');
    $dbh->do("INSERT INTO snap_items VALUES (1, 'start')");
    my $orm   = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $other = $db->connect;
    my $items = $orm->handle('snap_items')->data_only;

    my ($caught, $next, $warnings);
    my $err = dies {
        $orm->txn(
            isolation => 'snapshot',
            sub {
                $orm->insert(snap_items => {id => 2, name => 'before'});
                $items->find(1);
                $other->do("UPDATE snap_items SET name = 'other' WHERE id = 1");
                $warnings = warnings {
                    $caught = dies {
                        $orm->txn(sub { $items->where({id => 1})->update({name => 'mine'}) })
                    }
                };
                $next = dies { $orm->insert(snap_items => {id => 3, name => 'after'}) };
            }
        );
    };
    is(ref($caught) && $caught->kind, 'serialization_failure', "The nested transaction dies with the conflict");
    is($warnings,                     [],                      "with no warning");
    like($next, qr/^A statement in the transaction opened at .* failed, so the transaction can only be rolled back\./, "The outer transaction refuses the next statement");
    like($err,  qr/was rolled back instead of committed/,                                                              "and its commit croaks");
    is($dbh->selectall_arrayref('SELECT id, name FROM snap_items ORDER BY id'), [[1, 'other']], "Nothing the transaction wrote was stored");
};

done_testing;
