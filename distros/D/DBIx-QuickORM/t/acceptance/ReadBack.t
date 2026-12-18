# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Value qw/sql/;

# A write reads its row back by the first read_back entry that applies: 'returning' where the dialect has RETURNING
# for the write, 'batch' where the connection has the MySQL-family batch and the write can use it, and 'as_given',
# 'load' and 'key_only' always. 'as_given' is the last resort. Each rule is checked once. The MySQL family runs every check
# with multi_statements => 1, and again with multi_statements => 0, which leaves it without the batch.

my %AUTO_PK = (
    PostgreSQL => 'SERIAL PRIMARY KEY',
    MySQL      => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    MariaDB    => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    SQLite     => 'INTEGER PRIMARY KEY AUTOINCREMENT',
    DuckDB     => "INTEGER PRIMARY KEY DEFAULT nextval('items_seq')",
);

BEGIN { $INC{'RB/ORM.pm'} = 1 }

package RB::ORM {
    use DBIx::QuickORM::DSL ':orm';
    orm {
        read_back 'key_only';
        override(read_back => {notes => ['load']});
        table tags  => sub { read_back 'load' };
        table notes => sub { read_back 'as_given' };
    };
}

BEGIN { $INC{"RB/$_.pm"} = 1 for qw/Codes IdentORM/ }

package RB::Codes {
    use DBIx::QuickORM::DSL ':table';
    table codes => schema {
        column id  => sub { db_type 'integer'; primary_key; identity };
        column val => sub { db_type 'varchar(20)' };
    };
}

package RB::IdentORM {
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['RB::Codes'] };
}

package main;

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my $dbh    = $db->connect;
    my $mysql  = $family eq 'MySQL' || $family eq 'MariaDB';

    run_checks($dbh, $family, $mysql ? 1 : undef);
    subtest 'multi_statements => 0' => sub { run_checks($dbh, $family, 0) }
        if $mysql;
};

done_testing;

sub run_checks {
    my ($dbh, $family, $multi) = @_;
    my @ms = defined($multi) ? (multi_statements => $multi) : ();

    $dbh->do("DROP TABLE IF EXISTS $_") for defined($multi) && !$multi ? qw/items logs dkids kids tags notes marks moves amounts bumps nokeys/ : ();    # the first pass made them
    $dbh->do("CREATE SEQUENCE items_seq") if $family eq 'DuckDB';
    $dbh->do("CREATE TABLE items (id $AUTO_PK{$family}, name VARCHAR(40) NOT NULL, note VARCHAR(40), qty INTEGER DEFAULT 7, body VARCHAR(200))");
    $dbh->do("CREATE TABLE logs (msg VARCHAR(40))");
    $dbh->do("CREATE TABLE $_ (id INTEGER NOT NULL PRIMARY KEY, val VARCHAR(20), extra VARCHAR(20) DEFAULT 'x')") for qw/tags notes marks moves/;
    $dbh->do("CREATE TABLE kids (id INTEGER NOT NULL PRIMARY KEY, tag_id INTEGER, val VARCHAR(20), FOREIGN KEY (tag_id) REFERENCES tags(id))");
    $dbh->do("CREATE TABLE amounts (id INTEGER NOT NULL PRIMARY KEY, amount DECIMAL(5,2), extra VARCHAR(20) DEFAULT 'x')")                                   if $family eq 'MySQL';
    $dbh->do("CREATE TABLE dkids (id INTEGER NOT NULL PRIMARY KEY, tag_id INTEGER, FOREIGN KEY (tag_id) REFERENCES tags(id) DEFERRABLE INITIALLY DEFERRED)") if $family eq 'PostgreSQL' || $family eq 'SQLite';

    # Tables whose inserts report no row. skips writes no row for the name 'skip', and dedup none for a key it holds.
    # vt_view writes into vt through an INSTEAD OF trigger. The routed tables move every row into a child table:
    # routed_other's key default draws a sequence the column does not own, and routed_ident has an identity key.
    my @routed = qw/routed routed_text routed_other routed_uuid routed_cuuid/;
    if ($family eq 'SQLite') {
        $dbh->do("CREATE TABLE skips (id INTEGER PRIMARY KEY AUTOINCREMENT, name VARCHAR(20))");
        $dbh->do("CREATE TRIGGER skip_ins BEFORE INSERT ON skips WHEN NEW.name = 'skip' BEGIN SELECT RAISE(IGNORE); END");
        $dbh->do("CREATE TABLE dedup (id INTEGER PRIMARY KEY, name VARCHAR(20))");
        $dbh->do("CREATE TRIGGER dedup_ins BEFORE INSERT ON dedup WHEN EXISTS (SELECT 1 FROM dedup WHERE id = NEW.id) BEGIN SELECT RAISE(IGNORE); END");
        $dbh->do("CREATE TABLE vt (id INTEGER PRIMARY KEY, name VARCHAR(20))");
        $dbh->do("CREATE VIEW vt_view AS SELECT id, name FROM vt");
        $dbh->do("CREATE TRIGGER vt_ins INSTEAD OF INSERT ON vt_view BEGIN INSERT INTO vt (id, name) VALUES (NEW.id, NEW.name); END");
    }
    elsif ($family eq 'PostgreSQL') {
        $dbh->do("CREATE TABLE skips (id SERIAL PRIMARY KEY, name VARCHAR(20))");
        $dbh->do("CREATE FUNCTION skip_fn() RETURNS trigger AS \$\$ BEGIN IF NEW.name = 'skip' THEN RETURN NULL; END IF; RETURN NEW; END \$\$ LANGUAGE plpgsql");
        $dbh->do("CREATE TRIGGER skip_ins BEFORE INSERT ON skips FOR EACH ROW EXECUTE PROCEDURE skip_fn()");
        $dbh->do("CREATE TABLE routed (id SERIAL PRIMARY KEY, name VARCHAR(20), extra VARCHAR(20) DEFAULT 'x')");
        $dbh->do("CREATE TABLE routed_text (id VARCHAR(40) PRIMARY KEY DEFAULT md5(random()::text), name VARCHAR(20), extra VARCHAR(20) DEFAULT 'x')");
        $dbh->do("CREATE TABLE routed_other (id SERIAL PRIMARY KEY, name VARCHAR(20), extra VARCHAR(20) DEFAULT 'x')");
        $dbh->do("CREATE TABLE routed_uuid (key_uuid VARCHAR(36) NOT NULL PRIMARY KEY, name VARCHAR(20), extra VARCHAR(20) DEFAULT 'x')");
        $dbh->do("CREATE TABLE routed_cuuid (tenant INTEGER NOT NULL, key_uuid VARCHAR(36) NOT NULL, name VARCHAR(20), PRIMARY KEY (tenant, key_uuid))");
        $dbh->do("CREATE SEQUENCE routed_other_alt START 5000");
        $dbh->do("ALTER TABLE routed_other ALTER COLUMN id SET DEFAULT nextval('routed_other_alt')");

        if ($dbh->{pg_server_version} >= 100000) {
            $dbh->do("CREATE TABLE routed_ident (id INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, name VARCHAR(20), extra VARCHAR(20) DEFAULT 'x')");
            push @routed => 'routed_ident';
        }
        for my $parent (@routed) {
            $dbh->do("CREATE TABLE ${parent}_kid () INHERITS ($parent)");
            $dbh->do("CREATE FUNCTION ${parent}_fn() RETURNS trigger AS \$\$ BEGIN INSERT INTO ${parent}_kid VALUES (NEW.*); RETURN NULL; END \$\$ LANGUAGE plpgsql");
            $dbh->do("CREATE TRIGGER ${parent}_route BEFORE INSERT ON $parent FOR EACH ROW EXECUTE PROCEDURE ${parent}_fn()");
        }
    }

    my $orm     = DBIx::QuickORM->new(dbh => $dbh, omit => {items => ['body']}, @ms);
    my $dialect = $orm->connection->dialect;
    my $ret_ins = $dialect->supports_returning_insert;
    my $ret_upd = $dialect->supports_returning_update;
    my $batch   = $dialect->supports_write_read_batch && $multi;

    # Runs the code, and returns the SQL of each statement it sent.
    my $sent = sub {
        my ($code) = @_;
        my @sql;
        my $guard = on_execute { push @sql => $_[0] };
        $code->();
        return \@sql;
    };
    my $selects = sub {
        scalar grep { m/^\s*SELECT\b/i } @{$sent->(@_)};
    };
    my $keys  = sub { [sort keys %{$_[0]->row_data}] };
    my $full  = [qw/id name note qty/];
    my $given = [qw/id name/];
    my $tag   = 0;

    subtest default_list => sub {
        is($orm->read_back,             [qw/returning batch load_txn/], "The default list is returning, batch, load_txn");
        is($orm->connection->read_back, [qw/returning batch load_txn/], "and the connection takes it");

        # Without RETURNING or the batch (MySQL with multi_statements => 0), load_txn reads the row with a SELECT ... FOR UPDATE.
        my $row;
        my $sql = $sent->(sub { $row = $orm->insert(items => {name => 'def'}) });
        is(scalar(grep { m/^\s*SELECT\b.*\bFOR UPDATE\b/is } @$sql), $ret_ins || $batch ? 0 : 1, "The default insert reads with RETURNING or the batch, else with load_txn");
        is($keys->($row),                                            $full,                      "and the row holds every default field");
        $sql = $sent->(sub { $row->update({name => 'def2'}) });
        is(scalar(grep { m/^\s*SELECT\b.*\bFOR UPDATE\b/is } @$sql), $ret_upd || $batch ? 0 : 1, "The default update reads the same way");
        is($keys->($row),                                            $full,                      "and the row holds every default field");

        # A table with no primary key has nothing for load_txn to read by, so the default list falls back to as_given.
        my $nopk;
        ok(lives { $nopk = $orm->insert(logs => {msg => 'np'}) }, "The default list on a table with no primary key does not croak");
        is([sort keys %{$nopk->row_data}], ['msg'], "and the row holds the values given") if $nopk;
    };

    subtest entries => sub {
        my %insert = (returning => $ret_ins ? $full : $given, batch => $batch ? $full : $given, as_given => $given, load => $full, load_txn => $full, key_only => ['id']);
        my %update = (returning => $ret_upd ? $full : $given, batch => $batch ? $full : $given, as_given => $given, load => $full, load_txn => $full, key_only => ['id']);

        for my $entry (qw/returning batch as_given load load_txn key_only/) {
            my $row;
            is($selects->(sub { $row = $orm->insert(items => {name => "e_$entry", note => sql('?', 'n')}, read_back => [$entry]) }), $entry =~ m/^load/ ? 1 : 0, "'$entry': the insert makes the expected queries");
            is($keys->($row),                                                                                                        $insert{$entry},            "'$entry': the inserted row holds the expected fields");
            ok(defined $row->row_data->{id}, "'$entry': the generated key is read");
            is($row->field('note'), 'n', "'$entry': a value written with sql() is stored");

            $row->load;
            is($selects->(sub { $row->update({name => "u_$entry"}, read_back => [$entry]) }), $entry =~ m/^load/ ? 1 : 0, "'$entry': the update makes the expected queries");
            is($keys->($row),                                                                 $update{$entry},            "'$entry': the updated row holds the expected fields");
        }
    };

    subtest order_and_skipping => sub {
        my $ins = sub { $keys->($orm->insert(items => {name => 'ord'}, read_back => [@_])) };
        is($selects->(sub { $ins->(qw/returning batch load/) }), $ret_ins || $batch ? 0     : 1,      "An earlier entry that applies wins over a later one");
        is($ins->(qw/returning key_only/),                       $ret_ins           ? $full : ['id'], "'returning' is skipped where the dialect has no RETURNING for the write");
        is($ins->(qw/batch key_only/),                           $batch             ? $full : ['id'], "'batch' is skipped where the connection has no batch");
        is($ins->(qw/returning batch/),                          $ret_ins || $batch ? $full : $given, "When no entry applies, as_given is the last resort");
    };

    subtest cannot_apply => sub {
        my $count   = sub { $dbh->selectrow_array('SELECT COUNT(*) FROM logs') };
        my $before  = $count->();
        my $keyless = sub { qr/^\QThe read_back entry '$_[0]' cannot apply to this write to 'logs': the table has no primary key. Nothing was written\E at \Q${\__FILE__}\E line $_[1]\.$/ };
        for my $entry (qw/load load_txn key_only/) {
            my $list = [$entry];
            like(dies { my $out = $orm->insert(logs => {msg => 'no'}, read_back => $list) },              $keyless->($entry, __LINE__), "A call's own '$entry' croaks on a table with no primary key, from insert()");
            like(dies { $orm->vivify(logs => {msg => 'no'})->insert(read_back => $list) },                $keyless->($entry, __LINE__), "from a row's insert()");
            like(dies { $orm->find_or_insert(logs => {msg => 'no'}, by => ['msg'], read_back => $list) }, $keyless->($entry, __LINE__), "from find_or_insert()");
            like(dies { my $out = $orm->connection->insert(logs => {msg => 'no'}, read_back => $list) },  $keyless->($entry, __LINE__), "and from the connection's insert()");
        }
        is($count->(), $before, "Nothing is written");

        for my $entry (qw/load key_only/) {
            my $o = DBIx::QuickORM->new(dbh => $dbh, read_back => [$entry], @ms);
            is($o->insert(logs => {msg => "d_$entry"})->row_data, {msg => "d_$entry"}, "A default '$entry' falls back to as_given on a table with no primary key");
            like(
                dies { DBIx::QuickORM->new(dbh => $dbh, read_back => {logs => [$entry]}, @ms) },
                qr/^The read_back of the table 'logs' asks for '$entry', which needs a primary key, and the table has none/,
                "A table list asking '$entry' for that table croaks in new()",
            );
        }

        unless ($ret_upd) {
            my $row = $orm->insert(items => {name => 'real_lost'});
            my $id  = $row->field('id');
            my $at  = __LINE__ + 1;
            my $err = dies { $orm->update_row(items => $row, {id => sql('id + 7000'), name => 'moved'}, read_back => ['load']) };
            like($err, qr/^\QThe read_back entry 'load' cannot apply to this update of 'items'\E.* at \Q${\__FILE__}\E line $at\.$/, "Without UPDATE RETURNING, update_row() refuses a 'load' on an update that sets the key with sql()");
            is([$dbh->selectrow_array('SELECT id, name FROM items WHERE id = ?', undef, $id)], [$id, 'real_lost'], "and the row in the database is unchanged");
        }

        my $mock  = mock(ref($dialect) => (override => [supports_returning_update => sub { 0 }]));
        my $row   = $orm->insert(items => {name => 'lost'});
        my $old   = $row->field('id');
        my $moved = sub { qr/^\QThe read_back entry 'load' cannot apply to this update of 'items': it sets the primary key with sql(), and the database cannot return the new key. Nothing was written\E at \Q${\__FILE__}\E line $_[0]\.$/ };
        like(dies { $row->update({id => sql('id + 5000')}, read_back => ['load']) },                    $moved->(__LINE__), "A call's own 'load' croaks on an update that sets the key with sql() without UPDATE RETURNING");
        like(dies { $orm->update_row(items => $row, {id => sql('id + 5000')}, read_back => ['load']) }, $moved->(__LINE__), "from update_row()");
        like(dies { $orm->cas_update(items => $row, {id => sql('id + 5000')}, read_back => ['load']) }, $moved->(__LINE__), "from the ORM's cas_update()");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM items WHERE id = ?', undef, $old), 1, "Nothing is written");

        my $o    = DBIx::QuickORM->new(dbh => $dbh, read_back => {items => ['load']}, @ms);
        my $kept = $o->handle('items')->where({id => $old})->first;
        my $data = $kept->row_data;
        ok(lives { $kept->update({id => sql('id + 5000')}) }, "A table list's 'load' falls back to as_given on that update");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM items WHERE id = ?', undef, $old + 5000), 1,          "which is written");
        is(DBIx::QuickORM::RowState->state($data),                                               'key_lost', "and marks the row key_lost");
    };

    subtest load_all => sub {
        my $row = $orm->insert(items => {name => 'all', body => 'b'}, read_back => ['key_only']);
        $row->load;
        is($keys->($row),                      $full,                       "load() fetches the missing fields that are not omitted");
        is($selects->(sub { $row->load_all }), 1,                           "load_all() fetches the rest in one query");
        is($keys->($row),                      [qw/body id name note qty/], "omitted fields included");
        is($selects->(sub { $row->load_all }), 0,                           "and makes no query when the row holds every field");
        like(dies { $row->load_all('body') }, qr/^load_all\(\) takes no arguments/, "load_all() takes no fields");
    };

    subtest load_update_shape => sub {
        my $cache   = $orm->connection->{statements};
        my $updates = sub {
            scalar grep { m/^update\0items\0/ } keys %$cache;
        };
        my $full_row = $orm->insert(items => {name => 'sh1'});
        my $key_row  = $orm->insert(items => {name => 'sh2'}, read_back => ['key_only']);
        $full_row->update({qty => 1}, read_back => ['load']);
        my $before = $updates->();
        $key_row->update({qty => 2}, read_back => ['load']);
        ok($before, "The update statement is cached");
        is($updates->(), $before, "Under 'load', rows holding different fields share one UPDATE statement");
    };

    subtest precedence => sub {
        my $o = DBIx::QuickORM->new(dbh => $dbh, read_back => {'-default' => ['key_only'], tags => ['load']}, @ms);
        is($o->read_back,                                                                      ['key_only'],       "read_back() returns the -default");
        is($o->connection->read_back,                                                          ['key_only'],       "which the connection takes");
        is($keys->($o->insert(marks => {id => 1, val => 'm'})),                                ['id'],             "A table without its own list takes the -default");
        is($keys->($o->insert(tags => {id => ++$tag, val => 't'})),                            [qw/extra id val/], "a table's list wins over it");
        is($keys->($o->insert(tags => {id => ++$tag, val => 't'}, read_back => ['as_given'])), [qw/id val/],       "and the call's list wins over both");
    };

    subtest pass_through => sub {
        my $k   = ['key_only'];
        my $row = $orm->insert(items => {name => 'p1'}, read_back => $k);
        is($keys->($row),                                                                           ['id'], "insert() on the ORM passes read_back to the connection");
        is($keys->($orm->update_row(items => $row->load, {name => 'p2'}, read_back => $k)),         ['id'], "and so does update_row()");
        is($keys->($orm->cas_update(items => $row->load, {name => 'p3'}, read_back => $k)),         ['id'], "and cas_update()");
        is($keys->($row->load->update({name => 'p4'}, read_back => $k)),                            ['id'], "update() on a row passes it to the ORM");
        is($keys->($row->load->cas_update({name => 'p5'}, read_back => $k)),                        ['id'], "and so does cas_update() on a row");
        is($keys->($orm->vivify(items => {name => 'p6'})->insert(read_back => $k)),                 ['id'], "and insert() on a row");
        is($keys->($orm->find_or_insert(items => {name => 'p7'}, by => ['name'], read_back => $k)), ['id'], "find_or_insert() passes it to its insert");
        is($keys->($orm->find_or_insert(items => {name => 'p7'}, by => ['name'], read_back => $k)), $full,  "and returns a row it finds as found");

        my $parent = $orm->insert(tags => {id => ++$tag, val => 'parent'});
        is($keys->($orm->insert_fk(tags => $parent, 'kids', read_back => $k, {id => 1, val => 'kid'})), ['id'], "insert_fk() passes it on too");
    };

    subtest bad_values => sub {
        my $bad   = qr/^'read_back' must be a non-empty arrayref of 'returning', 'batch', 'load_txn', 'load', 'as_given' and 'key_only'\. Nothing may follow 'load_txn', 'load', 'as_given' or 'key_only'/;
        my $here  = sub { qr/$bad at \Q${\__FILE__}\E line $_[0]\.$/ };
        my $nope  = ['nope'];
        my $ok    = $orm->insert(items => {name => 'ok'});
        my $draft = $orm->vivify(items => {name => 'draft'});
        my $par   = $orm->insert(tags => {id => ++$tag, val => 'par'});

        like(dies { $orm->insert(items => {name => 'no'}, read_back => $nope) },                           $here->(__LINE__), "A bad list croaks at the caller's line, from insert()");
        like(dies { $orm->insert(items => {name => 'no'}, read_back => 'load') },                          $here->(__LINE__), "and so does a value that is not an arrayref");
        like(dies { $orm->insert(items => {name => 'no'}, read_back => []) },                              $here->(__LINE__), "and an empty list");
        like(dies { $orm->insert(items => {name => 'no'}, read_back => [qw/as_given load/]) },             $here->(__LINE__), "and an entry after a final one");
        like(dies { $orm->update_row(items => $ok, {name => 'no'}, read_back => $nope) },                  $here->(__LINE__), "from update_row()");
        like(dies { $orm->cas_update(items => $ok, {name => 'no'}, read_back => $nope) },                  $here->(__LINE__), "from the ORM's cas_update()");
        like(dies { $orm->find_or_insert(items => {name => 'nope'}, by => ['name'], read_back => $nope) }, $here->(__LINE__), "from find_or_insert()");
        like(dies { $orm->insert_fk(tags => $par, 'kids', read_back => $nope, {id => 99}) },               $here->(__LINE__), "from insert_fk()");
        like(dies { $ok->update({name => 'no'}, read_back => $nope) },                                     $here->(__LINE__), "from a row's update()");
        like(dies { $ok->cas_update({name => 'no'}, read_back => $nope) },                                 $here->(__LINE__), "from a row's cas_update()");
        like(dies { $draft->insert(read_back => $nope) },                                                  $here->(__LINE__), "from a row's insert()");
        like(dies { $orm->connection->insert(items => {name => 'no'}, read_back => $nope) },               $here->(__LINE__), "and from the connection's insert()");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM items WHERE name IN ('no', 'nope', 'draft')"), 0, "Nothing is written");

        like(dies { DBIx::QuickORM->new(dbh => $dbh, read_back => ['nope']) },          qr/^'read_back' must be a non-empty arrayref/, "new() croaks on a bad list");
        like(dies { DBIx::QuickORM->new(dbh => $dbh, read_back => {items => 'load'}) }, qr/^'read_back' must be a non-empty arrayref/, "and on a bad table list");

        my $map = DBIx::QuickORM->new(dbh => $dbh, @ms)->db_map;
        $map->table_ref('items')->{read_back} = ['nope'];
        like(dies { DBIx::QuickORM->new(dbh => $dbh, db_map => $map, @ms) },                   qr/^'read_back' must be a non-empty arrayref.* \(the read_back of the table 'items'\)/, "A list in the table record of a database map given to new() is checked too");
        like(dies { $orm->insert_many(items => [{name => 'no'}], read_back => ['key_only']) }, qr/^Unknown argument\(s\) to insert_many\(\): read_back/,                               "insert_many() takes no read_back");
        like(dies { $orm->refresh_row(items => $ok, read_back => ['key_only']) },              qr/^Unknown argument\(s\) to refresh_row\(\): read_back/,                               "and neither does refresh_row()");
    };

    subtest removed_options => sub {
        my $ok = $orm->insert(items => {name => 'rm'});
        like(dies { $orm->insert(items => {name => 'no'}, as_given => 1) },          qr/^Unknown argument\(s\) to insert\(\): as_given/,               "insert() has no as_given");
        like(dies { $orm->update_row(items => $ok, {name => 'no'}, load => 1) },     qr/^Unknown argument\(s\) to update_row\(\): load/,               "update_row() has no load");
        like(dies { $orm->cas_update(items => $ok, {name => 'no'}, as_given => 1) }, qr/^Unknown argument\(s\) to cas_update\(\): as_given/,           "cas_update() has no as_given");
        like(dies { $orm->find_or_insert(items => {name => 'no'}, load => 1) },      qr/^Unknown argument\(s\) to find_or_insert\(\): load/,           "find_or_insert() has no load");
        like(dies { $ok->update({name => 'no'}, load => ['qty']) },                  qr/^Unknown argument\(s\) to update\(\): load/,                   "update() on a row has no load");
        like(dies { $ok->cas_update({name => 'no'}, as_given => 1) },                qr/^cas_update\(\) takes only the 'cas' and 'read_back' options/, "cas_update() on a row has no as_given");
        like(dies { $orm->vivify(items => {name => 'no'})->insert(load => 1) },      qr/^insert\(\) takes only the 'read_back' option/,                "insert() on a row has no load");
    };

    subtest cas_load_takes_no_lock => sub {
        skip_all "needs the MySQL-family batch" unless $batch;
        my $row = $orm->insert(items => {name => 'cl'});
        my $id  = $row->field('id');

        $orm->txn(sub {
            $dbh->do("UPDATE items SET name = 'moved' WHERE id = ?", undef, $id);
            my $got;
            my $sql = $sent->(sub { $got = $row->cas_update({name => 'cx'}, read_back => ['load']) });
            is($got,          undef, "Inside a transaction, a cas_update() with ['load'] misses");
            is(scalar(@$sql), 1,     "and sends only the UPDATE");
            unlike($sql->[0], qr/FOR UPDATE/i, "with no SELECT ... FOR UPDATE, so it takes no lock on the row");

            $row->refresh;
            $sql = $sent->(sub { $got = $row->cas_update({name => 'cy'}, read_back => ['load']) });
            ok($got, "A hit writes");
            like($sql->[1], qr/^\s*SELECT\b/i, "and reads the row with a second query");
            unlike(join("\n" => @$sql), qr/FOR UPDATE/i, "which takes no lock either");
        });
    };

    subtest key_read_sql => sub {
        my $lock  = $dialect->supports_select_for_update;
        my $kinds = sub {                                   # each statement sent, as its first word, with +LOCK for a SELECT ... FOR UPDATE
            [map { (m/^\s*(\w+)/ ? uc $1 : '?') . (m/FOR UPDATE\s*\z/i ? '+LOCK' : '') } @{$sent->(@_)}];
        };
        my $read = $lock ? 'SELECT+LOCK' : 'SELECT';
        my $row;

        is($kinds->(sub { $row = $orm->insert(items => {name => 'k1'}, read_back => ['load']) }), [qw/INSERT SELECT/], "'load' sends the insert, then a plain SELECT by key");
        is($keys->($row),                                                                         $full,               "and the row holds what the database stored");
        ok($row->is_canon, "and is canonical");
        is($kinds->(sub { $row->update({name => 'k2'}, read_back => ['load']) }), [qw/UPDATE SELECT/], "an update under 'load' does the same");
        is($row->field('name'),                                                   'k2',                "and reads the new value");

        is($kinds->(sub { $row = $orm->insert(items => {name => 'k3'}, read_back => ['load_txn']) }), ['BEGIN', 'INSERT', $read, 'COMMIT'], "'load_txn' in autocommit runs the insert and the read in a transaction of its own");
        is($keys->($row),                                                                             $full,                                "and the row holds what the database stored");
        ok($row->is_canon, "and is canonical");
        is($kinds->(sub { $row->update({name => 'k4'}, read_back => ['load_txn']) }), ['BEGIN', 'UPDATE', $read, 'COMMIT'], "and so does an update");

        $orm->txn(sub {
            is($kinds->(sub { $row = $orm->insert(items => {name => 'k5'}, read_back => ['load_txn']) }), ['INSERT', $read],   "Inside a transaction, 'load_txn' opens none of its own");
            is($kinds->(sub { $row->update({name => 'k6'}, read_back => ['load']) }),                     [qw/UPDATE SELECT/], "and 'load' reads with a plain SELECT");
        });

        my $id = ++$tag;
        is($kinds->(sub { $row = $orm->insert(tags => {id => $id, val => 'k7'}, read_back => ['load']) }), [qw/INSERT SELECT/], "A key given is read by the value given");
        is($row->field('extra'),                                                                           'x',                 "and the row holds the default the database set");
        my $miss;
        is($kinds->(sub { $miss = $orm->cas_update(tags => {id => $id, val => 'other'}, {val => 'k8'}, read_back => ['load']) }), ['UPDATE'], "A cas miss under 'load' sends no read");
        is($miss,                                                                                                                 undef,      "and returns undef");

        if ($ret_upd) {
            for my $entry (qw/load load_txn/) {
                my $moved = $orm->insert(tags => {id => ++$tag, val => "uk_$entry"});
                my $old   = $moved->field('id');
                is(
                    $kinds->(sub { $moved->update({id => sql('id + 7000')}, read_back => [$entry]) }),
                    $entry eq 'load' ? [qw/UPDATE SELECT/] : ['BEGIN', 'UPDATE', $read, 'COMMIT'],
                    "'$entry': an update that sets the key with sql() reads the new key with RETURNING, then the row by it",
                );
                is($moved->field('id'),       $old + 7000, "'$entry': the row holds the new key");
                is($moved->row_data->{extra}, 'x',         "'$entry': and the fields read");
                ok($moved->is_canon, "'$entry': and is canonical");
            }
        }

        my $dup = ++$tag;
        $orm->insert(tags => {id => $dup, val => 'dup'});
        ok(dies { my $out = $orm->insert(tags => {id => $dup, val => 'dup2'}, read_back => ['load_txn']) },     "A 'load_txn' insert that fails in autocommit croaks");
        ok($dbh->{AutoCommit},                                                                                  "and AutoCommit is still on");
        ok(lives { my $out = $orm->insert(tags => {id => ++$tag, val => 'after'}, read_back => ['load_txn']) }, "and the next write works");
        ok(
            lives {
                $orm->txn(sub { my $out = $orm->insert(tags => {id => ++$tag, val => 'in'}) })
            },
            "and so does a transaction"
        );

        return unless $batch;
        my $sql = $sent->(sub { $row = $orm->insert(items => {name => 'k9'}, read_back => ['batch']) });
        is(scalar(@$sql), 1, "'batch' sends one statement");
        like($sql->[0], qr/^BEGIN; INSERT .*; SELECT .* = LAST_INSERT_ID\(\) FOR UPDATE; COMMIT\z/s, "which in autocommit wraps the insert and a locking read in a transaction of its own");
        $orm->txn(sub {
            $row = $orm->insert(items => {name => 'k10'});
            $sql = $sent->(sub { $row->update({name => 'k11'}, read_back => ['batch']) });
            like($sql->[0], qr/^UPDATE .*; SELECT .* FOR UPDATE\z/s, "and inside a transaction sends the write and the read alone");
        });
    };

    subtest zero_row_inserts => sub {
        return pass("No trigger here makes an insert report no row on $family") unless $family eq 'SQLite' || $family eq 'PostgreSQL';
        my $o      = DBIx::QuickORM->new(dbh => $dbh, debug => 1);
        my $states = 'DBIx::QuickORM::RowState';
        my $lost   = sub { qr/\Q${\__FILE__}\E at line $_[0]\./ };
        my $n      = 100;

        # Each case: the table, the values, and what the insert returns: canon (a stored row holding the fields read),
        # gone (the values given, marked deleted) or key_lost (the values given, no key).
        my @cases = (
            [skips => sub { {id   => ++$n, name => 'skip'} }, 'gone'],
            [skips => sub { {name => 'skip'} },               $family eq 'PostgreSQL' ? 'gone' : 'key_lost'],
        );
        push @cases => (
            [routed       => sub { {id   => ++$n, name => 'r'} },       'canon'],
            [routed       => sub { {name => 'r'} },                     'canon'],
            [routed_text  => sub { {id   => "t" . ++$n, name => 'r'} }, 'canon'],
            [routed_text  => sub { {name => 'r'} },                     'key_lost'],
            [routed_other => sub { {name => 'r'} },                     'key_lost'],
        ) if $family eq 'PostgreSQL';
        push @cases => (
            [routed_ident => sub { {id   => ++$n, name => 'r'} }, 'canon'],
            [routed_ident => sub { {name => 'r'} },               'canon'],
        ) if grep { $_ eq 'routed_ident' } @routed;

        for my $case (@cases) {
            my ($table, $make, $want) = @$case;
            for my $entry (qw/returning load load_txn as_given key_only/) {
                my $values = $make->();
                my $name   = "$table, " . ($values->{id} ? 'key given' : 'key generated') . ", '$entry'";
                my ($row, $sql, $line);
                ok(
                    lives {
                        $sql = $sent->(sub { $line = __LINE__; $row = $o->insert($table => {%$values}, read_back => [$entry]) })
                    },
                    "$name: the insert does not croak"
                ) or next;
                my $data  = $row->row_data;
                my $state = $states->state($data);
                if ($want eq 'canon') {
                    ok($row->is_canon, "$name: the row is canonical");
                    is($state, undef, "$name: and in no special state");
                    ok(defined $data->{id}, "$name: it holds the key");
                    is($data->{id},                                                                       $values->{id}, "$name: the key given") if $values->{id};
                    is($data->{extra},                                                                    'x',           "$name: and the fields the database set");
                    is($dbh->selectrow_array("SELECT name FROM $table WHERE id = ?", undef, $data->{id}), 'r',           "$name: the row is there by that key");
                    like($sql->[-1], qr/^SELECT .* WHERE /s, "$name: the last statement reads the row by key");
                }
                elsif ($want eq 'gone') {
                    is($state, 'deleted', "$name: the row is marked deleted");
                    ok(!$row->is_canon, "$name: and is not canonical");
                    is([sort keys %$data],                                            [qw/id name/], "$name: it holds the values given and the key");
                    is($o->connection->lookup->lookup($table => {id => $data->{id}}), undef,         "$name: and is not stored");
                }
                else {
                    is($state, 'key_lost',                "$name: the row is key_lost");
                    is($data,  {name => $values->{name}}, "$name: it holds the values given, with no key");
                    like(dies { $row->update({name => 'x'}) }, $lost->($line), "$name: a write croaks, naming the insert's line");
                    like(dies { $row->refresh },               $lost->($line), "$name: so does refresh()");
                    like(dies { $row->field('id') },           $lost->($line), "$name: and fetching a field it does not hold");
                }
            }
        }

        my $before = $dbh->selectrow_array('SELECT COUNT(*) FROM skips');
        $o->txn(sub {
            my $row = $o->insert(skips => {id => ++$n, name => 'skip'}, read_back => ['load_txn']);
            is($states->state($row->row_data), 'deleted', "Inside a transaction a skipped insert gives the gone state too");
            ok(lives { my $out = $o->insert(skips => {name => 'kept'}) }, "and the transaction stays usable");
        });
        is($dbh->selectrow_array('SELECT COUNT(*) FROM skips'), $before + 1, "which commits the next insert");

        my $gone;
        $o->txn(sub { $gone = $o->insert(skips => {id => ++$n, name => 'skip'}); $_[0]->rollback });
        is($states->state($gone->row_data), 'rolled_back', "A gone row from a skipped insert is rolled_back after the rollback, not live");
        ok(!$gone->is_in_db, "and not in the database");

        if ($family eq 'PostgreSQL') {
            # A new session has drawn no sequence, so reading currval() of one the insert did not draw would fail.
            my $fresh = DBIx::QuickORM->new(dbh => $dbh->clone, debug => 1);
            my $count = $dbh->selectrow_array('SELECT COUNT(*) FROM routed_other');
            $fresh->txn(sub {
                my $row = $fresh->insert(routed_other => {name => 'fresh'});
                is($states->state($row->row_data), 'key_lost', "A new session: a key default that draws another sequence gives key_lost");
                my $next;
                ok(lives { $next = $fresh->insert(routed => {name => 'r'}) }, "and the transaction stays usable");
                ok($next->is_canon,                                           "a SERIAL key read after it gives a canonical row");
            });
            is($dbh->selectrow_array('SELECT COUNT(*) FROM routed_other'), $count + 1, "and the transaction commits the row written");

            # A routed row with a key this insert drew is its own, so a rollback leaves it inserted, not in the database.
            my $mine;
            $o->txn(sub { $mine = $o->insert(routed => {name => 'mine'}); $_[0]->rollback });
            is($states->rolled_back($mine->row_data), 'inserted', "A routed row with a generated key, rolled back, counts as inserted");
            ok(!$mine->is_in_db, "and is not in the database");

            # So does one whose key the ORM generated (a UUID here).
            my $uuid = $o->insert(routed_uuid => {name => 'u'});
            ok($uuid->is_canon, "A routed row with a key the ORM generated is canonical");
            $o->txn(sub { $mine = $o->insert(routed_uuid => {name => 'mine'}); $_[0]->rollback });
            is($states->rolled_back($mine->row_data), 'inserted', "and, rolled back, counts as inserted");
            ok(!$mine->is_in_db, "and is not in the database");

            # So does one whose compound key the ORM generated in part (the caller gives tenant).
            $o->txn(sub { $mine = $o->insert(routed_cuuid => {tenant => 1, name => 'mine'}); $_[0]->rollback });
            is($states->rolled_back($mine->row_data), 'inserted', "A routed row with a compound key the ORM generated in part, rolled back, counts as inserted");
            ok(!$mine->is_in_db, "and is not in the database");

            # currval() checks the sequence privilege, which an identity draw does not.
            if (grep { $_ eq 'routed_ident' } @routed) {
                my $role = "qorm_lim_$$";
                $dbh->do("CREATE ROLE $role");
                $dbh->do("GRANT SELECT, INSERT ON routed_ident, routed_ident_kid, routed TO $role");
                my $lim = $dbh->clone;
                $lim->do("SET ROLE $role");
                my $limited = DBIx::QuickORM->new(dbh => $lim);
                my $row;
                ok(lives { $row = $limited->insert(routed_ident => {name => 'lim'}) }, "Without the sequence privilege the insert does not croak");
                is($row ? $states->state($row->row_data) : undef, 'key_lost', "and the row is key_lost");    # undef $row must not skip the cleanup
                ok(
                    lives {
                        $limited->txn(sub { my $in = $limited->insert(routed_ident => {name => 'lim2'}); my $next = $limited->insert(routed_ident => {name => 'lim3'}) })
                    },
                    "Inside a transaction too, which stays usable"
                );
                $lim->disconnect;
                $dbh->do("REVOKE ALL ON routed_ident, routed_ident_kid, routed FROM $role");
                $dbh->do("DROP ROLE $role");
            }
            return;
        }

        return unless $family eq 'SQLite';

        # dedup skips an insert of a key it already holds, so the row read by that key is the one already there.
        $dbh->do("INSERT INTO dedup (id, name) VALUES (1, 'first')");
        my $dup = $o->insert(dedup => {id => 1, name => 'second'});
        ok($dup->is_canon, "A skipped insert of a key already held reads that row as canonical");
        is($states->state($dup->row_data), undef,   "not marked inserted");
        is($dup->row_data->{name},         'first', "holding the row already there");
        my $in;
        $o->txn(sub { $in = $o->insert(dedup => {id => 1, name => 'third'}); $_[0]->rollback });
        ok(lives { $in->refresh }, "After a rollback the row refreshes, since it was there before");
        is($in->field('name'), 'first', "and still holds the row already there");
        my $row  = $o->insert(vt_view => {id => 7, name => 'v'}, read_back => ['as_given']);
        my $line = __LINE__ - 1;
        is($states->state($row->row_data),                            'key_lost', "An insert through a view, which has no primary key, is key_lost when it reports no row");
        is($dbh->selectrow_array('SELECT name FROM vt WHERE id = 7'), 'v',        "though the row was written");
        $row = $o->insert(vt_view => {id => 8, name => 'w'}, read_back => ['returning']);
        is($row->row_data, {id => 8, name => 'w'}, "Under 'returning' the view's RETURNING row comes back");
    };

    subtest gone_rows => sub {
        return pass("No second connection can reach this $family database") unless $dialect->supports_second_connection($dbh);
        my $other = $dbh->clone;
        my $busy;

        # Runs $code while another connection runs $sql (with @binds) just before this connection's read.
        my $racing = sub {
            my ($code, $sql, @binds) = @_;
            my $guard = on_execute {
                return if $busy || $_[0] !~ m/^\s*SELECT\b/i;
                $busy = 1;
                $other->do($sql, undef, @binds);
                $busy = 0;
            };
            return $code->();
        };
        my $gone = sub {
            my ($data, $name) = @_;
            is(DBIx::QuickORM::RowState->state($data), 'deleted', "$name: the row data is marked deleted");
        };

        my $id  = ++$tag;
        my $row = $racing->(sub { $orm->insert(tags => {id => $id, val => 'g1'}, read_back => ['load']) }, 'DELETE FROM tags WHERE id = ?', $id);
        is($row->row_data, {id => $id, val => 'g1'}, "An insert whose row is deleted before the read holds the values given, without the defaults");
        $gone->($row->row_data, 'deleted insert');
        ok(!$row->is_canon, "and is not canonical");
        is($orm->connection->lookup->lookup(tags => {id => $id}), undef, "and is not in the lookup table");

        $row = $racing->(sub { $orm->insert(items => {name => 'g2', note => sql('?', 'n')}, read_back => ['load']) }, 'DELETE FROM items WHERE name = ?', 'g2');
        is($keys->($row), [qw/id name/], "A generated key is kept, and a value written with sql() is left out");
        $gone->($row->row_data, 'generated key');

        $id  = ++$tag;
        $row = $racing->(sub { $orm->insert(tags => {id => $id, val => 'g3'}, read_back => ['load']) }, 'UPDATE tags SET id = ? WHERE id = ?', $id + 5000, $id);
        is($row->row_data, {id => $id, val => 'g3'}, "A row whose key another session changed is treated the same");
        $gone->($row->row_data, 're-keyed insert');

        $id = ++$tag;
        my $kept = $orm->insert(tags => {id => $id, val => 'g4'});
        my $old  = $kept->row_data;
        $racing->(sub { $kept->update({val => 'g5'}, read_back => ['load']) }, 'DELETE FROM tags WHERE id = ?', $id);
        is($kept->row_data, {id => $id, val => 'g5'}, "An update whose row is deleted before the read holds the changes and the key");
        $gone->($kept->row_data, 'deleted update');
        $gone->($old,            'the row data before the update');
        is($orm->connection->lookup->lookup(tags => {id => $id}), undef, "and the key leaves the lookup table");
    };

    subtest committed_writes_never_croak => sub {
        return pass("Only the MySQL family runs these triggers") unless $family eq 'MySQL' || $family eq 'MariaDB';

        # A committed write does not croak when its read-back finds no row, or when an insert gets no key. bumps'
        # triggers move the key, so the read by the key written finds no row. nokeys has a key default but no
        # AUTO_INCREMENT, so an insert without the key gives no insert id.
        $dbh->do("CREATE TABLE bumps (id INTEGER NOT NULL PRIMARY KEY, val VARCHAR(20))");
        $dbh->do("CREATE TRIGGER bump_upd BEFORE UPDATE ON bumps FOR EACH ROW SET NEW.id = OLD.id + 1000");
        $dbh->do("CREATE TRIGGER bump_ins BEFORE INSERT ON bumps FOR EACH ROW SET NEW.id = NEW.id + 500");
        $dbh->do("CREATE TABLE nokeys (id INTEGER NOT NULL PRIMARY KEY DEFAULT 7, name VARCHAR(20))");
        my $count = sub { $dbh->selectrow_array("SELECT COUNT(*) FROM $_[0]") };
        my $state = sub { DBIx::QuickORM::RowState->state($_[0]->row_data) };
        my $orm   = DBIx::QuickORM->new(dbh => $dbh, rescan => 1, @ms);

        my @locked = ($batch ? ['batch'] : (), ['load_txn']);
        for my $rb (@locked) {
            $dbh->do('DELETE FROM bumps');
            $dbh->do('INSERT INTO bumps (id, val) VALUES (1, ?)', undef, 'x');    # stored as 501
            my $row = $orm->find(bumps => 501);
            ok(lives { $row->update({val => 'y'}, read_back => $rb) }, "$rb->[0]: an update whose read finds no row does not croak") or note $@;
            is($row->row_data,    {id => 501, val => 'y'}, "$rb->[0]: the row holds the changes and the key");
            is($state->($row),    'deleted',               "$rb->[0]: the row is marked deleted");
            is($count->('bumps'), 1,                       "$rb->[0]: the update stays written");
            like(dies { $row->update({val => 'z'}) }, qr/not in the database/, "$rb->[0]: a later write says the row is not in the database");

            my $ins;
            ok(lives { $ins = $orm->insert(bumps => {id => 2, val => 'i'}, read_back => $rb) }, "$rb->[0]: an insert whose read finds no row does not croak") or note $@;
            is($ins && $state->($ins), 'deleted', "$rb->[0]: the inserted row is marked deleted");
        }

        # Without a key generated, the batch and 'load' have committed the insert, so the row comes back key_lost.
        # 'load_txn' croaks inside its own transaction, which rolls the insert back. MariaDB's RETURNING gives the key
        # outside the batch.
        for my $rb (($batch ? ['batch'] : ()), ($ret_ins ? () : (['load'], ['as_given'], ['key_only']))) {
            $dbh->do('DELETE FROM nokeys');
            my $row;
            ok(lives { $row = $orm->insert(nokeys => {name => 'x'}, read_back => $rb) }, "$rb->[0]: an insert that generated no key does not croak") or note $@;
            is($row && $row->row_data, {name => 'x'}, "$rb->[0]: the row holds the values given, without a key");
            is($row && $state->($row), 'key_lost',    "$rb->[0]: the row is key_lost");
            is($count->('nokeys'), 1, "$rb->[0]: the insert stays written");
        }
        return if $ret_ins;
        $dbh->do('DELETE FROM nokeys');
        like(dies { my $row = $orm->insert(nokeys => {name => 'x'}, read_back => ['load_txn']) }, qr/the database generated none/, "load_txn: an insert that generated no key croaks");
        is($count->('nokeys'), 0, "load_txn: and nothing is written");

        # Inside a caller's transaction or savepoint, 'load_txn' opens no transaction of its own, so nothing would take
        # the insert back. It returns the row key_lost, and the caller's transaction decides.
        for my $depth (1, 2) {
            $dbh->do('DELETE FROM nokeys');
            my $row;
            my $insert = sub {
                ok(lives { $row = $orm->insert(nokeys => {name => 'x'}, read_back => ['load_txn']) }, "load_txn at depth $depth: an insert that generated no key does not croak") or note $@;
            };
            $orm->txn(sub { $depth == 1 ? $insert->() : $orm->txn($insert) });
            is($row && $state->($row), 'key_lost', "load_txn at depth $depth: the row is key_lost");
            is($count->('nokeys'),     1,          "load_txn at depth $depth: the insert is committed with the transaction");
        }
    };

    subtest after_insert_trigger_moves_key => sub {
        return pass("These triggers run on PostgreSQL and SQLite") unless $family eq 'PostgreSQL' || $family eq 'SQLite';

        # An AFTER INSERT trigger moves the key, so 'load_txn' and 'load' read by the key written and find no row.
        $dbh->do("CREATE TABLE abumps (id INTEGER NOT NULL PRIMARY KEY, val VARCHAR(20))");
        if ($family eq 'SQLite') {
            $dbh->do("CREATE TRIGGER abump AFTER INSERT ON abumps WHEN NEW.id < 500 BEGIN UPDATE abumps SET id = NEW.id + 500 WHERE id = NEW.id; END");
        }
        else {
            $dbh->do(q{CREATE FUNCTION abump_fn() RETURNS trigger AS $$ BEGIN IF NEW.id < 500 THEN UPDATE abumps SET id = NEW.id + 500 WHERE id = NEW.id; END IF; RETURN NULL; END $$ LANGUAGE plpgsql});
            $dbh->do("CREATE TRIGGER abump AFTER INSERT ON abumps FOR EACH ROW EXECUTE PROCEDURE abump_fn()");
        }
        my $orm = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);
        for my $rb (['load_txn'], ['load']) {
            $dbh->do('DELETE FROM abumps');
            my $row;
            ok(lives { $row = $orm->insert(abumps => {id => 2, val => 'i'}, read_back => $rb) }, "$rb->[0]: an insert whose read finds no row does not croak") or note $@;
            is($row && $row->row_data,                                  {id => 2, val => 'i'}, "$rb->[0]: the row holds the values given and the key");
            is($row && DBIx::QuickORM::RowState->state($row->row_data), 'deleted',             "$rb->[0]: the row is marked deleted");
            is($dbh->selectrow_array('SELECT id FROM abumps'), 502, "$rb->[0]: the insert stays written");
        }
    };

    subtest store_after_commit => sub {
        my $id = ++$tag;
        {
            my $mock = mock 'DBIx::QuickORM::Connection' => (around => [_do => sub { my $orig = shift; die "no commit\n" if $_[1] eq 'COMMIT'; $orig->(@_) }]);
            is(dies { my $out = $orm->insert(tags => {id => $id, val => 'nc'}, read_back => ['load_txn']) }, "no commit\n", "A 'load_txn' insert whose COMMIT fails dies with that error");
        }
        is($orm->connection->lookup->lookup(tags => {id => $id}),                       undef, "and stores nothing");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM tags WHERE id = ?', undef, $id), 0,     "and the write is rolled back");

        return pass("No deferred constraints on $family") unless $family eq 'PostgreSQL' || $family eq 'SQLite';
        my $parent = $orm->insert(tags => {id => ++$tag, val => 'dp'});
        my $lookup = $orm->connection->lookup;

        my $warned = warnings {
            like(dies { my $out = $orm->insert(dkids => {id => 1, tag_id => 999999}, read_back => ['load_txn']) }, qr/foreign key/i, "An insert whose COMMIT fails croaks");
        };
        is($warned,                                             [],    "with no warning from the ROLLBACK after it");
        is($lookup->lookup(dkids => {id => 1}),                 undef, "and stores nothing");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM dkids'), 0,     "and writes nothing");

        my $kid = $orm->insert(dkids => {id => 2, tag_id => $parent->field('id')}, read_back => ['load_txn']);
        my $was = $kid->row_data;
        $warned = warnings {
            ok(dies { $kid->update({tag_id => 999999}, read_back => ['load_txn']) }, "An update whose COMMIT fails croaks")
        };
        is($warned,                             [],   "with no warning");
        is($lookup->lookup(dkids => {id => 2}), $was, "and the lookup table still holds the row data from before");
        $warned = warnings {
            like(
                dies {
                    $orm->txn(sub { my $out = $orm->insert(dkids => {id => 4, tag_id => 999999}) })
                },
                qr/foreign key/i,
                "A txn() whose COMMIT fails croaks"
            )
        };
        is($warned, [], "with no warning from the ROLLBACK after it either");
        ok(
            lives {
                $orm->txn(sub { $orm->insert(dkids => {id => 3, tag_id => $parent->field('id')}) })
            },
            "and the connection still runs transactions"
        );
    };

    subtest void => sub {
        my $o   = DBIx::QuickORM->new(dbh => $dbh, read_back => {'-default' => ['load'], logs => ['returning']}, @ms);
        my $sql = $sent->(sub { $o->insert(items => {name => 'void'}); return });
        is(scalar(@$sql), 1, "An insert in void context sends only the insert, whatever the configured list says");
        unlike($sql->[0], qr/RETURNING/i, "and reads nothing back");

        my $count  = sub { $dbh->selectrow_array("SELECT COUNT(*) FROM $_[0]") };
        my %before = map { $_ => $count->($_) } qw/items logs/;
        my $here   = sub { qr/^\QAn insert in void context, or with void => 1, returns no row, so it cannot take 'read_back'. Nothing was written\E at \Q${\__FILE__}\E line $_[0]\.$/ };
        like(dies { $orm->insert(items => {name => 'void'}, read_back => ['as_given']);  1 }, $here->(__LINE__), "A list given to an insert in void context croaks at the caller's line");
        like(dies { $orm->insert(logs  => {msg  => 'void'}, read_back => ['returning']); 1 }, $here->(__LINE__), "on a table with no primary key too");
        is({map { $_ => $count->($_) } qw/items logs/}, \%before, "Nothing is written");

        my $draft = $orm->vivify(items => {name => 'void_row'});
        ok(lives { $draft->insert(read_back => ['load']); 1 }, "A row's insert() in void context takes the list, since it takes the new row data");
        ok($draft->is_in_db,                                   "and the row is inserted");

        my $par  = $orm->insert(tags => {id => ++$tag, val => 'vpar'});
        my $many = sub { qr/^Unknown argument(?:\(s\))? to $_[0]\(\): read_back at \Q${\__FILE__}\E line $_[1]\.$/ };
        like(dies { $orm->insert_many(items => [{name => 'no'}], read_back => ['as_given']) },           $many->('insert_many',    __LINE__), "insert_many() refuses read_back at the caller's line");
        like(dies { $orm->insert_many_fk(tags => $par, 'kids', read_back => ['as_given'], {id => 98}) }, $many->('insert_many_fk', __LINE__), "and so does insert_many_fk()");
        my %was = map { $_ => $count->($_) } qw/items kids/;
        like(dies { $orm->connection->insert(items => {name => 'cvoid'}, void => 1, read_back => ['as_given']) }, qr/^\QAn insert in void context, or with void => 1, returns no row, so it cannot take 'read_back'. Nothing was written\E/, "The connection's insert() with void => 1 refuses a list too");
        like(dies { $orm->insert_fk(tags => $par, 'kids', read_back => ['as_given'], {id => 97}); 1 },            $here->(__LINE__),                                                                                                         "and so does insert_fk() in void context, at the caller's line");
        like(dies { $par->insert_fk('kids', read_back => ['as_given'], {id => 96}); 1 },                          $here->(__LINE__),                                                                                                         "and a row's insert_fk()");
        like(dies { my $n = $par->insert_many_fk('kids', count => 1, data => 1, {id => 95}) },                    qr/^Unknown argument\(s\) to insert_many_fk\(\): data at \Q${\__FILE__}\E line ${\__LINE__}\.$/,                           "A row's insert_many_fk() names itself in an option error, at the caller's line");
        is({map { $_ => $count->($_) } qw/items kids/}, \%was, "Nothing is written");

        my $del = $orm->insert(items => {name => 'del'});
        like(dies { $orm->delete_row(items => $del, nope => 1) }, qr/^Unknown argument\(s\) to delete_row\(\): nope at \Q${\__FILE__}\E line ${\__LINE__}\.$/, "delete_row() reports an unknown option at the caller's line");
        my $odd = sub { qr/^Odd number of options to delete_row\(\) at \Q${\__FILE__}\E line $_[0]\.$/ };
        like(dies { $orm->delete_row(items => $del, 'nope') }, $odd->(__LINE__), "and an odd list of options");
        like(dies { $orm->delete_row(items => $del, 'raw') },  $odd->(__LINE__), "even when the lone option is a known one");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM items WHERE id = ?', undef, $del->field('id')), 1, "and the row is not deleted");
        like(dies { $orm->handle('items')->delete_row($del, nope => 1) }, qr/^Unknown argument\(s\) to delete_row\(\): nope at \Q${\__FILE__}\E line ${\__LINE__}\.$/, "A handle's delete_row() reports it at the caller's line too");
        like(dies { $orm->handle('items')->delete_row($del, 'raw') },     $odd->(__LINE__),                                                                            "and an odd list from a handle's delete_row()");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM items WHERE id = ?', undef, $del->field('id')), 1, "which leaves the row in place");
        is($orm->handle('items')->delete_row($del),                                                    1, "A handle's delete_row() deletes the row");

    };

    subtest no_primary_key => sub {
        my $log = $orm->insert(logs => {msg => 'hi'});
        is($log->row_data, {msg => 'hi'}, "An insert into a table with no primary key returns the values");
    };

    subtest key_set_with_sql => sub {
        my $row  = $orm->insert(items => {name => 'pat', note => 'p'});
        my $old  = $row->field('id');
        my $data = $row->row_data;
        my $line = __LINE__ + 1;
        $row->update({id => sql('id + 1000'), name => 'pam'}, read_back => ['as_given']);

        is($dbh->selectrow_array('SELECT name FROM items WHERE id = ?', undef, $old + 1000), 'pam', "The update is written");

        if ($ret_upd) {
            is($row->row_data, {id => $old + 1000, name => 'pam'}, "With RETURNING the new key is read back, even under as_given");
            ok($row->is_canon, "and the row stays canonical");
            return;
        }

        my %want = (%$data, name => 'pam');
        delete $want{id};
        is($row->row_data,                                          \%want, "Without RETURNING the key fields are cleared, and the other fields stay");
        is($orm->connection->lookup->lookup(items => {id => $old}), undef,  "The row leaves the lookup table");
        ok($row->is_in_db,  "The row still reads as in the database");
        ok(!$row->is_canon, "but not canonical");
        is($orm->canon_status(items => $data), {cause => 'key_lost'}, "Without debug the old row data does not name the update");

        my $reason = qr/its primary key is unknown: a write set it with sql\(\) that the database could not return, or an insert reported no row and may or may not have written it\. Construct the ORM with debug => 1 to record which call did it\./;
        my $at     = sub { qr/$reason at \Q${\__FILE__}\E line $_[0]\.$/ };
        like(dies { $row->field('body') },                                                 $at->(__LINE__),                                     "A fetch croaks with the reason, and the location of the update and of the fetch");
        like(dies { $row->update({name => 'x'}) },                                         $at->(__LINE__),                                     "and so does an update");
        like(dies { $row->delete },                                                        $at->(__LINE__),                                     "and a delete");
        like(dies { $row->refresh },                                                       $at->(__LINE__),                                     "and a refresh");
        like(dies { $row->cas_update({name => 'x'}) },                                     $at->(__LINE__),                                     "and a cas_update");
        like(dies { $orm->update_row(items => $data, {name => 'x'}, enforce_canon => 0) }, qr/Cannot update the row data for 'items': $reason/, "The ORM refuses the old row data, whatever enforce_canon says");
        like(dies { $orm->delete_row(items => $data, enforce_canon => 0) },                qr/Cannot delete the row data for 'items': $reason/, "and so does a delete");
        like(dies { $orm->refresh_row(items => $data) },                                   qr/Cannot fetch the row data for 'items': $reason/,  "and a fetch");

        my $debug = DBIx::QuickORM->new(dbh => $dbh, omit => {items => ['body']}, debug => 1, @ms);
        my $drow  = $debug->insert(items => {name => 'dee'});
        my $ddata = $drow->row_data;
        $line = __LINE__ + 1;
        $drow->update({id => sql('id + 1000')}, read_back => ['as_given']);
        like($debug->canon_status(items => $ddata), {cause => 'key_lost', by => [__PACKAGE__, __FILE__, $line, T()]}, "With debug the old row data names the update");
        like(
            dies { $drow->field('body') },
            qr/Written by \S+ call in \Q${\__FILE__}\E at line $line\./,
            "and so does the error",
        );
    };

    subtest insert_key_set_with_sql => sub {
        return ok(1, "With INSERT RETURNING the key written is read back") if $ret_ins;

        # tags.id is not AUTO_INCREMENT, and the scan says so.
        is($orm->db_map->field(tags  => 'id')->{auto_increment}, 0, "The scan marks a field that is not AUTO_INCREMENT");
        is($orm->db_map->field(items => 'id')->{auto_increment}, 1, "and one that is");
        my $refused = sub { qr/^\Qinsert() into 'tags' sets the primary key field 'id' with sql(), and the database cannot return the key written: it has no RETURNING for INSERT, and the field is not AUTO_INCREMENT. Nothing was written\E at \Q${\__FILE__}\E line $_[0]\.$/ };
        like(dies { my $r = $orm->insert(tags => {id => sql('40 + 2'), val => 'x'}) },                        $refused->(__LINE__), "An insert that sets a key the database cannot return croaks at the caller");
        like(dies { my $r = $orm->insert(tags => {id => sql('40 + 2'), val => 'x'}, read_back => ['load']) }, $refused->(__LINE__), "whatever the list");
        like(dies { $orm->vivify(tags => {id => sql('40 + 2'), val => 'x'})->insert },                        $refused->(__LINE__), "and from a row's insert()");
        like(dies { my $r = $orm->find_or_insert(tags => {id => sql('40 + 2'), val => 'x'}, by => ['val']) }, $refused->(__LINE__), "and from find_or_insert()");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM tags WHERE id = 42'), 0, "Nothing was written");
        $dbh->do("INSERT INTO tags (id, val) VALUES (41, 'found')");
        like(dies { my $r = $orm->find_or_insert(tags => {id => sql('40 + 2'), val => 'found'}, by => ['val']) }, $refused->(__LINE__), "find_or_insert() checks before the find, so it croaks even when the row is there");
        ok(lives { $orm->insert(tags => {id => sql('40 + 4'), val => 'v'}); 1 }, "An insert in void context reads no key, so it is written");
        is($dbh->selectrow_array('SELECT val FROM tags WHERE id = 44'), 'v', "and the row is there");

        # A map that does not say whether the field is AUTO_INCREMENT, as a declared schema.
        my $map = $orm->db_map->clone;
        delete $map->table_ref('tags')->{fields}->{id}->{auto_increment};
        my $declared = DBIx::QuickORM->new(dbh => $dbh, db_map => $map, @ms);
        my $row      = $declared->insert(tags => {id => sql('40 + 3'), val => 'y'});
        is($dbh->selectrow_array('SELECT val FROM tags WHERE id = 43'), 'y', "When the map does not know, the insert is written");
        is($row->row_data,                                  {val   => 'y'},        "and the row keeps the plain values given, without the key");
        is($declared->canon_status(tags => $row->row_data), {cause => 'key_lost'}, "It is marked key_lost");
        like(dies { $row->update({val => 'z'}) }, qr/its primary key is unknown: a write set it with sql\(\)/, "so a later use croaks");

        my $undone;
        $declared->txn(sub { $undone = $declared->insert(tags => {id => sql('40 + 5'), val => 'u'}); $_[0]->rollback });
        is(DBIx::QuickORM::RowState->state($undone->row_data),               'rolled_back', "A rollback marks that row rolled_back, as for any insert");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM tags WHERE id = 45'), 0,             "and the insert is undone");
        like(dies { $undone->insert }, qr/inserted in a transaction that rolled back/, "so it cannot be inserted again, with or without its sql() values");

        my $kept;
        $declared->txn(sub { $kept = $declared->insert(tags => {id => sql('40 + 6'), val => 'k'}) });
        is(DBIx::QuickORM::RowState->state($kept->row_data), 'key_lost', "A key_lost insert stays key_lost after a commit");

        # Another field of seqs is AUTO_INCREMENT, so an insert id comes back, but it is not the key.
        $dbh->do("DROP TABLE IF EXISTS seqs");
        $dbh->do("CREATE TABLE seqs (id INTEGER NOT NULL PRIMARY KEY, seq INTEGER NOT NULL AUTO_INCREMENT UNIQUE, val VARCHAR(20))");
        my $seq_map = DBIx::QuickORM->new(dbh => $dbh, rescan => 1, @ms)->db_map->clone;
        delete $seq_map->table_ref('seqs')->{fields}->{id}->{auto_increment};
        my $seqs = DBIx::QuickORM->new(dbh => $dbh, db_map => $seq_map, @ms)->insert(seqs => {id => sql('60 + 1'), val => 's'});
        is($dbh->selectrow_array('SELECT val FROM seqs WHERE id = 61'), 's',        "Without the AUTO_INCREMENT fact, the insert is written");
        is(DBIx::QuickORM::RowState->state($seqs->row_data),            'key_lost', "and the row loses its key even though an insert id came back");

        # A declared schema says the key is AUTO_INCREMENT with identity.
        $dbh->do("DROP TABLE IF EXISTS codes");
        $dbh->do("CREATE TABLE codes (id INTEGER AUTO_INCREMENT PRIMARY KEY, val VARCHAR(20))");
        my $ident = RB::IdentORM->db_map_from_schema(dialect => lc $family);
        is($ident->field(codes => 'id')->{auto_increment}, 1, "identity in a declared schema sets the AUTO_INCREMENT fact");
        my $code = DBIx::QuickORM->new(dbh => $dbh, db_map => $ident, @ms)->insert(codes => {id => sql('80 + 1'), val => 'c'});
        is($code->field('id'), 81, "so an insert with an sql() key reads the key written");

        # items.id is AUTO_INCREMENT: the insert id is the key written, even after an earlier insert on the connection.
        $orm->insert(items => {name => 'prior'});
        for my $rb (undef, ['load'], ['as_given']) {
            my $id  = 9000 + ++$tag;
            my $new = $orm->insert(items => {id => sql("$id + 0"), name => 'ai'}, $rb ? (read_back => $rb) : ());
            is($new->field('id'), $id, "An AUTO_INCREMENT key set with sql() comes back right (" . ($rb ? $rb->[0] : 'default') . ")");
        }
    };

    subtest key_lost_rollback => sub {
        my $mock  = $ret_upd ? mock(ref($dialect) => (override => [supports_returning_update => sub { 0 }])) : undef;
        my $state = sub { DBIx::QuickORM::RowState->state($_[0]) };
        $orm->insert(moves => {id => $_, val => 'v'}) for 10, 11;

        # Savepoints: DuckDB has none, so its transactions do not nest.
        $orm->txn(sub {
            my $row  = $orm->find(moves => 10);
            my $data = $row->row_data;
            my $inside;
            my $err = dies {
                $orm->txn(sub {
                    $row->update({id => sql('20')});
                    $inside = $state->($data);
                    die "rollback\n";
                });
            };
            is($err,                     "rollback\n", "An update that loses the key, in a savepoint that rolls back");
            is($inside,                  'key_lost',   "marks the old row data key_lost inside the savepoint");
            is($state->($row->row_data), 'key_lost',   "The row data without the key stays key_lost");
            is($state->($data),          undef,        "The old row data is no longer key_lost");

            my $found = $orm->find(moves => 10);
            ok(lives { $found->update({val => 'w'}) }, "The row found again by its old key can be updated") or note $@;
            is($dbh->selectrow_array('SELECT val FROM moves WHERE id = 10'), 'w', "and the update is written");
        }) if $dialect->supports_savepoints;

        my ($data, $inside);
        my $err = dies {
            $orm->txn(sub {
                my $row = $orm->find(moves => 11);
                $data = $row->row_data;
                $row->update({id => sql('21')});
                $inside = $state->($data);
                die "rollback\n";
            });
        };
        is($err,            "rollback\n",  "An update that loses the key, in a transaction that rolls back");
        is($inside,         'key_lost',    "marks the old row data key_lost inside the transaction");
        is($state->($data), 'rolled_back', "Another reference to the old row data is rolled_back, no longer key_lost");
        ok(lives { $orm->refresh_row(moves => $data) }, "and the row can be fetched with it") or note $@;
    };

    subtest stored_differently => sub {
        skip_all "MySQL stores DECIMAL(5,2) 1.5 as 1.50, and this checks what as_given does then" unless $family eq 'MySQL';

        if ($batch) {
            is($orm->insert(amounts => {id => 1, amount => '1.5'})->row_data->{amount}, '1.50', "The batch reads the value back as stored");
            return;
        }

        is($orm->insert(amounts => {id => 2, amount => '1.5'})->row_data->{amount}, '1.50', "Without the batch, the default list reads the value back as stored with load_txn");

        my $row  = $orm->insert(amounts => {id => 1, amount => '1.5'}, read_back => ['as_given']);
        my $data = $row->row_data;
        is($data->{amount}, '1.5', "as_given leaves the row holding the value given");

        is($row->field('extra'),     'x',    "Reading a field the row lacks fetches it");
        is($row->row_data->{amount}, '1.50', "and reads back the stored value too");
        ok($row->row_data != $data,           "which replaces the row data");
        ok(!$orm->is_canon(amounts => $data), "so the old row data is no longer canonical");
    };

    subtest dsl => sub {
        my $n    = 100;
        my $dsl  = RB::ORM->new(dbh => $dbh, @ms);
        my $sign = sub { $keys->($dsl->insert($_[0] => {id => ++$n, val => 'v'})) };

        is($sign->('marks'), ['id'],             "The orm block sets -default");
        is($sign->('tags'),  [qw/extra id val/], "and a table block sets its table");
        is($sign->('notes'), [qw/id val/],       "A table block wins over override()");
        is($dsl->read_back,  ['key_only'],       "read_back() returns the -default");

        my $plain = RB::ORM->new(dbh => $dbh, read_back => ['load'], @ms);
        is($sign->('marks'),                               ['id'],   "Each ORM object keeps its own settings");
        is($plain->read_back,                              ['load'], "A plain list given to new() replaces only -default");
        is($plain->connection->read_back,                  ['load'], "and the connection takes the -default");
        is($plain->db_map->table_ref('tags')->{read_back}, ['load'], "while the table entries stay in the map");

        like(dies { DBIx::QuickORM::DSL::read_back('nope') }, qr/^'read_back' must be a non-empty arrayref/, "The keyword checks its list");
    };
}
