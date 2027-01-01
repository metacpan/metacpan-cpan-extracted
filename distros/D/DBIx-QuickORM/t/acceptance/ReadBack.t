# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Value qw/sql raw/;

# The read_back mode decides how a write gets its row back. 'compat', 'strict' and 'full' use RETURNING where the
# database has it for the write, and a SELECT in the same transaction elsewhere. 'txn' always uses that SELECT. 'off'
# reads nothing back. The modes also differ in what they do with a write that only RETURNING can read back.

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
        read_back 'off';
        override(read_back => {notes => 'compat'});
        table tags  => sub { read_back 'txn' };
        table notes => sub { read_back 'off' };
    };
}

BEGIN { $INC{"RB/$_.pm"} = 1 for qw/Codes IdentORM Numbered SeqORM/ }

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

package RB::Numbered {
    use DBIx::QuickORM::DSL ':table';
    table numbered => schema {
        column val => sub { db_type 'varchar(20)' };
        column seq => sub { db_type 'integer'; identity };
    };
}

package RB::SeqORM {
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['RB::Numbered'] };
}

# A key type whose generated keys are SQL, so the ORM cannot know them.
BEGIN { $INC{'RB/SQLKey.pm'} = 1 }

package RB::SQLKey {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';
    my $next = 7000;
    sub inflate             { $_[1] }
    sub deflate             { $_[1] }
    sub canonical_key_value { $_[1] }
    sub generate_key_value  { $next++; DBIx::QuickORM::Value::sql("$next + 0") }
}

package main;

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my $dbh    = $db->connect;

    run_checks($dbh, $family);
};

done_testing;

sub run_checks {
    my ($dbh, $family) = @_;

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

    my $orm     = DBIx::QuickORM->new(dbh => $dbh, omit => {items => ['body']});
    my $dialect = $orm->connection->dialect;
    my $ret_ins = $dialect->supports_returning_insert;
    my $ret_upd = $dialect->supports_returning_update;

    my $here = sub { qr/ at \Q${\__FILE__}\E line $_[0]\.$/ };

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

    my @modes = qw/compat strict txn full off/;

    subtest modes => sub {
        is($orm->read_back,             'compat', "The default mode is 'compat'");
        is($orm->connection->read_back, 'compat', "which the connection takes");

        my $lock  = $dialect->lock_select_sql(items => 'SELECT 1') =~ m/FOR UPDATE/ ? 'SELECT+LOCK' : 'SELECT';
        my $kinds = sub { [map { (m/^\s*(\w+)/ ? uc $1 : '?') . (m/FOR UPDATE\s*\z/i ? '+LOCK' : '') } @{$sent->(@_)}] };
        my $reads = sub { my ($op, $mode, $ret) = @_; $mode eq 'off' || ($ret && $mode ne 'txn') ? [$op] : ['BEGIN', $op, $lock, 'COMMIT'] };

        for my $mode (@modes) {
            my $row;
            is($kinds->(sub { $row = $orm->insert(items => {name => "i_$mode", note => sql('?', 'n')}, read_back => $mode) }), $reads->('INSERT', $mode, $ret_ins), "'$mode': the insert sends the expected statements");
            is($keys->($row),                                                                                                  $mode eq 'off' ? $given : $full,     "'$mode': the inserted row holds the expected fields");
            ok(defined $row->row_data->{id}, "'$mode': the generated key is read");
            ok($row->is_canon,               "'$mode': the row is canonical");
            is($row->field('note'), 'n', "'$mode': a value written with sql() is stored");

            $row->load;
            is($kinds->(sub { $row->update({name => "u_$mode"}, read_back => $mode) }), $reads->('UPDATE', $mode, $ret_upd), "'$mode': the update sends the expected statements");
            is($keys->($row),                                                           $mode eq 'off' ? $given : $full,     "'$mode': the updated row holds the expected fields");

            $orm->txn(sub {
                my $want = [grep { !m/^(?:BEGIN|COMMIT)$/ } @{$reads->('INSERT', $mode, $ret_ins)}];
                is($kinds->(sub { $row = $orm->insert(items => {name => "t_$mode"}, read_back => $mode) }), $want, "'$mode': inside a transaction, a write opens none of its own");
            });
        }
    };

    # RETURNING gives the row as it was before an AFTER trigger changed it, so 'txn' is the mode for such a table.
    subtest after_trigger => sub {
        return pass("These triggers run on PostgreSQL and SQLite") unless $family eq 'PostgreSQL' || $family eq 'SQLite';

        $dbh->do("CREATE TABLE posts (id $AUTO_PK{$family}, slug VARCHAR(20))");
        if ($family eq 'SQLite') {
            $dbh->do("CREATE TRIGGER posts_$_ AFTER $_ ON posts WHEN NEW.slug <> lower(NEW.slug) BEGIN UPDATE posts SET slug = lower(NEW.slug) WHERE id = NEW.id; END") for qw/INSERT UPDATE/;
        }
        else {
            $dbh->do(q{CREATE FUNCTION posts_fn() RETURNS trigger AS $$ BEGIN IF NEW.slug <> lower(NEW.slug) THEN UPDATE posts SET slug = lower(NEW.slug) WHERE id = NEW.id; END IF; RETURN NULL; END $$ LANGUAGE plpgsql});
            $dbh->do("CREATE TRIGGER posts_low AFTER INSERT OR UPDATE ON posts FOR EACH ROW EXECUTE PROCEDURE posts_fn()");
        }

        my %writes = (
            insert      => sub { $_[0]->insert(posts => {slug => 'ONE'})->row_data->{slug} },
            update      => sub { $_[0]->insert(posts => {slug => 'one'})->update({slug => 'ONE'})->row_data->{slug} },
            insert_many => sub { $_[0]->insert_many(posts => [{id => $_[1], slug => 'ONE'}])->[0]->row_data->{slug} },
            upsert      => sub { $_[0]->upsert(posts => {id => $_[1], slug => 'ONE'})->row_data->{slug} },
            upsert_many => sub { $_[0]->upsert_many(posts => [{id => $_[1], slug => 'ONE'}])->[0]->row_data->{slug} },
        );
        my $id   = 1000;
        my $full = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);
        my $txn  = DBIx::QuickORM->new(dbh => $dbh, rescan => 1, read_back => {posts => 'txn'});
        for my $write (sort keys %writes) {
            is($writes{$write}->($full, ++$id), 'ONE', "$write(): RETURNING gives the value from before the trigger")
                unless $write =~ m/^upsert/;    # PostgreSQL before 9.5 has no native upsert, and reads the row with a SELECT
            is($writes{$write}->($txn, ++$id), 'one', "$write(): 'txn' gives the stored value");
        }
    };

    # DBD::DuckDB 0.16 destroys the prepared statement in finish() (giterlizzi/perl-DBD-DuckDB#62). If an update that
    # finds no row finished its cached handle, every later update with the same SQL on the connection would die.
    subtest missed_update_keeps_cached_handle => sub {
        for my $mode (@modes) {
            my ($gone, $kept) = map { $orm->insert(items => {name => "m_${mode}_$_"}) } 1, 2;
            $dbh->do("DELETE FROM items WHERE id = ?", undef, $gone->field('id'));
            ok(lives { $gone->update({name => "mg_$mode"}, read_back => $mode) }, "'$mode': an update of a row deleted elsewhere does not die");
            ok(lives { $kept->update({name => "mk_$mode"}, read_back => $mode) }, "'$mode': and the next update with the same SQL does not die either") or note $@;
            is($dbh->selectrow_array("SELECT name FROM items WHERE id = ?", undef, $kept->field('id')), "mk_$mode", "'$mode': and it writes");
        }
    };

    # Each write here can get its row back only through RETURNING. On a database with it, 'compat' warns on every call,
    # 'full' does not, and 'strict' and 'txn' refuse. On one without it, all four refuse. 'off' always writes.
    subtest needs_returning => sub {
        my $n     = 200;
        my $table = sub { my $id = ++$n; $dbh->do('INSERT INTO marks (id, val) VALUES (?, ?)', undef, $id, 'v'); $orm->find(marks => $id) };
        my @cases = (
            ['insert(), no key',             $ret_ins, "insert() into 'logs'",         sub { my $r = $orm->insert(logs => {msg => 'x'}, @_) }],
            ['insert(), sql() key',          $ret_ins, "insert() into 'marks'",        sub { my $r = $orm->insert(marks => {id => sql(++$n . ' + 0'), val => 'x'}, @_) }],
            ['insert_many(), no key',        $ret_ins, "insert_many() into 'logs'",    sub { my $r = $orm->insert_many(logs => [{msg => 'x'}], @_) }],
            ['insert_many(), generated key', $ret_ins, "insert_many() into 'items'",   sub { my $r = $orm->insert_many(items => [{name => 'x'}, {name => 'y'}], @_) }],
            ["a row's insert()",             $ret_ins, "insert() into 'logs'",         sub { $orm->vivify(logs => {msg => 'x'})->insert(@_) }],
            ["a handle's insert()",          $ret_ins, "insert() into 'logs'",         sub { my $r = $orm->handle('logs')->insert({msg => 'x'}, @_) }],
            ['find_or_insert()',             $ret_ins, "find_or_insert() into 'logs'", sub { my $r = $orm->find_or_insert(logs => {msg => 'f' . ++$n}, by => ['msg'], @_) }],
            ['update(), sql() key',          $ret_upd, "update() of 'marks'",          sub { $table->()->update({id => sql('id + 5000')}, @_) }],
            ['update_row(), sql() key',      $ret_upd, "update_row() of 'marks'",      sub { $orm->update_row(marks => $table->(), {id => sql('id + 5000')}, @_) }],
        );
        my $count = sub {
            join '/' => map { $dbh->selectrow_array("SELECT COUNT(*) FROM $_") } qw/logs items/;
        };
        for my $case (@cases) {
            my ($name, $ret, $what, $code) = @$case;
            for my $mode (@modes) {
                my $before = $count->();
                my ($err, $line);
                my $warned = warnings {
                    $line = __LINE__;
                    $err  = dies { $code->(read_back => $mode) }
                };
                if ($mode eq 'off' || ($ret && ($mode eq 'full' || $mode eq 'compat'))) {
                    is($err, undef, "$name, '$mode': the write runs");
                    if ($mode eq 'compat') { like($warned, [qr/^\Q$what works here only because this database has RETURNING\E.* at \Q${\__FILE__}\E line \d+\.$/s], "$name, '$mode': with one warning") }
                    else                   { is($warned, [], "$name, '$mode': with no warning") }
                }
                else {
                    like($err, qr/^\Q$what can return its row\Es? only through RETURNING: .*Nothing was written.* at \Q${\__FILE__}\E line \d+\.$/s, "$name, '$mode': refused at the caller's line");
                    is($count->(), $before, "$name, '$mode': nothing is written");
                }
            }
        }

        for (1, 2) {    # the first call inserts, the second finds
            is(warnings { $orm->find_or_insert(logs => {msg => 'f_void'}, by => ['msg']); 1 }, [], "find_or_insert() in void context does not warn");
            is($orm->handle('logs')->where({msg => 'f_void'})->count,                          1,  "and leaves one row");
        }

        return unless $ret_ins;
        my $warned = warnings { my $r = $orm->insert(logs => {msg => 'x'}) for 1, 2 };
        is(scalar(@$warned), 2, "The warning comes on every call, not once");
        my $line = __LINE__ + 1;
        $warned = warnings { my $r = $orm->insert(logs => {msg => 'x'}) };
        like($warned->[0], $here->($line), "and names the line of the call");
        is(warnings { $orm->insert(logs => {msg => 'x'}); $orm->insert_many(items => [{name => 'c'}], count => 1); $orm->insert_many(items => [{name => 'v'}]); 1 }, [], "A write that returns no row does not warn");
    };

    subtest no_field_to_return => sub {
        my $row    = 'not run';
        my $insert = sub { $row = $orm->insert(logs => {msg => sql("'by sql'")}, read_back => 'off') };
        is(warnings { $orm->txn($insert) },                       [], "An insert into a keyless table with only an sql() value does not warn in a transaction under 'off'");
        is($row->row_data,                                        {}, "it returns an empty row, since it knows no value");
        is($orm->handle('logs')->where({msg => 'by sql'})->count, 1,  "and it writes the row");
    };

    subtest supports_returning => sub {
        is($orm->supports_returning(insert => 'logs'),  $ret_ins             ? 1 : 0, "supports_returning() answers for an insert");
        is($orm->supports_returning(update => 'items'), $ret_upd             ? 1 : 0, "an update");
        is($orm->supports_returning(upsert => 'items'), $ret_ins && $ret_upd ? 1 : 0, "and an upsert, which needs both");
        like(dies { $orm->supports_returning(nope   => 'items') }, $here->(__LINE__), "An unknown operation croaks at the caller's line");
        like(dies { $orm->supports_returning(insert => 'nope') },  $here->(__LINE__), "and so does an unknown table");
    };

    subtest precedence => sub {
        my $o   = DBIx::QuickORM->new(dbh => $dbh, read_back => {'-default' => 'off', tags => 'txn'});
        my $new = sub { ++$tag; ({id => $tag, val => 't'}) };
        is($o->read_back,                          'off',              "read_back() returns the -default");
        is($o->connection->read_back,              'off',              "which the connection takes");
        is($keys->($o->insert(marks => $new->())), [qw/id val/],       "A table without its own mode takes the -default");
        is($keys->($o->insert(tags => $new->())),  [qw/extra id val/], "a table's mode wins over it");

        my $parent = $orm->insert(tags => {id => ++$tag, val => 'held'});
        my $kid    = $orm->insert_fk(tags => $parent, 'kids', {id => ++$tag, val => 'kid'});
        is($selects->(sub { $kid->follow_fk('tags')->read_back('txn')->only }), 0, "a handle's mode does not stop a cached row from being reused");

        my $h = $o->handle('tags')->read_back('off');
        is($keys->($h->insert($new->())),                     [qw/id val/],       "a handle's mode wins over the table's");
        is($keys->($h->insert($new->(), read_back => 'txn')), [qw/extra id val/], "and the write's mode wins over the handle's");
        is($h->read_back,                                     'off',              "A handle's read_back() returns its mode");
        is($o->handle('tags')->read_back,                     undef,              "and undef when it has none");
        is($keys->($o->insert(tags => $new->())),             [qw/extra id val/], "Another handle is not affected");
        like(dies { $o->handle('tags')->read_back('nope') }, $here->(__LINE__), "A bad mode for a handle croaks at the caller's line");

        for my $false (0, '', undef) {
            is($keys->($orm->insert(tags => $new->(), read_back => $false)), [qw/id val/], "A false value is 'off'");
        }
        is(DBIx::QuickORM->new(dbh => $dbh, read_back => undef)->read_back, 'off', "for the ORM too");
    };

    subtest pass_through => sub {
        my @off = (read_back => 'off');
        my $row = $orm->insert(items => {name => 'p1'}, @off);
        is($keys->($row),                                                                $given, "insert() on the ORM takes read_back");
        is($keys->($orm->update_row(items => $row->load, {name => 'p2'}, @off)),         $given, "and so does update_row()");
        is($keys->($orm->cas_update(items => $row->load, {name => 'p3'}, @off)),         $given, "and cas_update()");
        is($keys->($row->load->update({name => 'p4'}, @off)),                            $given, "and a row's update()");
        is($keys->($row->load->cas_update({name => 'p5'}, @off)),                        $given, "and its cas_update()");
        is($keys->($orm->vivify(items => {name => 'p6'})->insert(@off)),                 $given, "and its insert()");
        is($keys->($orm->find_or_insert(items => {name => 'p7'}, by => ['name'], @off)), $given, "find_or_insert() uses it for its insert");
        is($keys->($orm->find_or_insert(items => {name => 'p7'}, by => ['name'], @off)), $full,  "and returns a row it finds as found");

        my $parent = $orm->insert(tags => {id => ++$tag, val => 'parent'});
        is($keys->($orm->insert_fk(tags => $parent, 'kids', @off, {id => 1, val => 'kid'})), [qw/id tag_id val/], "insert_fk() takes it too");
        my ($many) = @{$orm->insert_many(tags => [{id => ++$tag, val => 'many'}], @off)};
        is($keys->($many), [qw/id val/], "and insert_many()");
        ($many) = @{$orm->insert_many(items => [{name => 'p8'}, {name => 'p9'}], @off)};
        is($keys->($many), $dialect->supports_returning_insert ? $given : ['name'], "which reads back only a generated key, where the database can return it");
    };

    subtest bad_values => sub {
        my $bad   = sub { qr/^'read_back' takes a mode by name, 'off', 'compat', 'strict', 'txn' or 'full', or a false value for 'off'\. It got .* at \Q${\__FILE__}\E line $_[0]\.$/ };
        my @nope  = (read_back => 'nope');
        my $ok    = $orm->insert(items => {name => 'ok'});
        my $draft = $orm->vivify(items => {name => 'draft'});
        my $par   = $orm->insert(tags => {id => ++$tag, val => 'par'});

        like(dies { my $r = $orm->insert(items => {name => 'no'}, @nope) },                 $bad->(__LINE__), "An unknown mode croaks at the caller's line, from insert()");
        like(dies { my $r = $orm->insert(items => {name => 'no'}, read_back => 1) },        $bad->(__LINE__), "and so does a true number");
        like(dies { my $r = $orm->insert(items => {name => 'no'}, read_back => ['txn']) },  $bad->(__LINE__), "and a list");
        like(dies { my $r = $orm->insert_many(items => [{name => 'no'}], @nope) },          $bad->(__LINE__), "from insert_many()");
        like(dies { my $r = $orm->upsert(items => {id => 1, name => 'no'}, @nope) },        $bad->(__LINE__), "from upsert()");
        like(dies { my $r = $orm->upsert_many(items => [{id => 1, name => 'no'}], @nope) }, $bad->(__LINE__), "from upsert_many()");
        like(dies { $orm->update_row(items => $ok, {name => 'no'}, @nope) },                        $bad->(__LINE__), "from update_row()");
        like(dies { $orm->cas_update(items => $ok, {name => 'no'}, @nope) },                        $bad->(__LINE__), "from the ORM's cas_update()");
        like(dies { my $r = $orm->find_or_insert(items => {name => 'no'}, by => ['name'], @nope) }, $bad->(__LINE__), "from find_or_insert()");
        like(dies { my $r = $orm->insert_fk(tags => $par, 'kids', @nope, {id => 99}) },             $bad->(__LINE__), "from insert_fk()");
        like(dies { $ok->update({name => 'no'}, @nope) },                                           $bad->(__LINE__), "from a row's update()");
        like(dies { $ok->cas_update({name => 'no'}, @nope) },                                       $bad->(__LINE__), "from a row's cas_update()");
        like(dies { $draft->insert(@nope) },                                                        $bad->(__LINE__), "from a row's insert()");
        like(dies { my $r = $orm->connection->insert(items => {name => 'no'}, @nope) },             $bad->(__LINE__), "and from the connection's insert()");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM items WHERE name IN ('no', 'draft')"), 0, "Nothing is written");

        like(dies { DBIx::QuickORM->new(dbh => $dbh, @nope) },                          $bad->(__LINE__),                                         "new() croaks on a bad mode");
        like(dies { DBIx::QuickORM->new(dbh => $dbh, read_back => ['load']) },          $bad->(__LINE__),                                         "and on a list");
        like(dies { DBIx::QuickORM->new(dbh => $dbh, read_back => {items => 'nope'}) }, qr/^'read_back' takes a mode by name/,                    "and on a bad mode for a table");
        like(dies { $orm->refresh_row(items => $ok, read_back => 'off') },              qr/^Unknown argument\(s\) to refresh_row\(\): read_back/, "refresh_row() takes no read_back");
    };

    subtest load_all => sub {
        my $row = $orm->insert(items => {name => 'all'}, read_back => 'off');
        $row->load;
        is($keys->($row),                      $full,                       "load() fetches the missing fields that are not omitted");
        is($selects->(sub { $row->load_all }), 1,                           "load_all() fetches the rest in one query");
        is($keys->($row),                      [qw/body id name note qty/], "omitted fields included");
        is($selects->(sub { $row->load_all }), 0,                           "and makes no query when the row holds every field");
        like(dies { $row->load_all('body') }, qr/^load_all\(\) takes no arguments/, "load_all() takes no fields");
    };

    subtest failed_write => sub {
        my $dup = ++$tag;
        $orm->insert(tags => {id => $dup, val => 'dup'});
        ok(dies { my $out = $orm->insert(tags => {id => $dup, val => 'dup2'}, read_back => 'txn') },     "A 'txn' insert that fails in autocommit croaks");
        ok($dbh->{AutoCommit},                                                                           "and AutoCommit is still on");
        ok(lives { my $out = $orm->insert(tags => {id => ++$tag, val => 'after'}, read_back => 'txn') }, "and the next write works");
        ok(
            lives {
                $orm->txn(sub { my $out = $orm->insert(tags => {id => ++$tag, val => 'in'}) })
            },
            "and so does a transaction"
        );
        my $miss;
        is(scalar(@{$sent->(sub { $miss = $orm->cas_update(tags => {id => $dup, val => 'other'}, {val => 'k8'}, read_back => 'txn') })}), 3,     "A cas miss under 'txn' sends the update in its transaction, and no read");
        is($miss,                                                                                                                         undef, "and returns undef");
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
            for my $entry (qw/compat txn off/) {
                my $values = $make->();
                my $name   = "$table, " . ($values->{id} ? 'key given' : 'key generated') . ", '$entry'";
                my ($row, $sql, $line);
                ok(
                    lives {
                        $sql = $sent->(sub { $line = __LINE__; $row = $o->insert($table => {%$values}, read_back => $entry) })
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
            my $row = $o->insert(skips => {id => ++$n, name => 'skip'}, read_back => 'txn');
            is($states->state($row->row_data), 'deleted', "Inside a transaction a skipped insert gives the gone state too");
            ok(lives { my $out = $o->insert(skips => {name => 'kept'}) }, "and the transaction stays usable");
        });
        is($dbh->selectrow_array('SELECT COUNT(*) FROM skips'), $before + 1, "which commits the next insert");

        my $gone;
        $o->txn(sub { $gone = $o->insert(skips => {id => ++$n, name => 'skip'}); $_[0]->rollback });
        is($states->state($gone->row_data), 'rolled_back', "A gone row from a skipped insert is rolled_back after the rollback, not live");
        ok(!$gone->is_in_db, "and not in the database");

        # Under 'off', insert_many() looks for a skipped row by its key. The other rows are written by then, so it must
        # not croak when a type or a marker left the keys unknown.
        my $typed = DBIx::QuickORM->new(dbh => $dbh, types => {skips => {id => '+RB::SQLKey'}});
        for my $case (['keys from a type that returns sql()', $typed, {}], $family eq 'SQLite' ? ['raw(undef) as the key', $o, {id => raw(undef)}] : ()) {
            my ($name, $writer, $key) = @$case;
            my @data  = map { +{%$key, name => $_} } qw/one skip two/;
            my $count = $dbh->selectrow_array('SELECT COUNT(*) FROM skips');
            my $rows;
            is(dies { $rows = $writer->insert_many(skips => \@data, read_back => 'off') }, undef,              "insert_many() with a skipped row and $name does not croak");
            is([map { $states->state($_->row_data) } @{$rows // []}],                      [('key_lost') x 3], "and its rows are key_lost");
            is($dbh->selectrow_array('SELECT COUNT(*) FROM skips'),                        $count + 2,         "and the other two are written");
        }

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
                $dbh->do("GRANT SELECT, INSERT ON routed_ident, routed_ident_kid, routed, skips TO $role");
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
                my $skipped;
                ok(lives { ($skipped) = @{$limited->insert_many(skips => [{id => 9002, name => 'skip'}], read_back => 'off')} }, "Without the update privilege, insert_many() looks for a skipped row without a lock") or note $@;
                ok($skipped && $skipped->was_deleted,                                                                            "and marks it deleted");
                $lim->disconnect;
                $dbh->do("REVOKE ALL ON routed_ident, routed_ident_kid, routed, skips FROM $role");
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

        for my $mode (qw/off txn/) {
            my ($held, $new) = @{$o->insert_many(dedup => [{id => 1, name => 'fourth'}, {id => 10, name => 'new'}], read_back => $mode)};
            is([map { $_->row_data->{name} } $held, $new], ['first', 'new'], "Under '$mode', insert_many() returns the stored values of a row it skipped");
            ok($held->is_canon, "and the row is canonical");
            $new->delete;
            my ($gone) = @{$o->insert_many(skips => [{id => 9001, name => 'skip'}], read_back => $mode)};
            ok($gone->was_deleted && !$gone->is_in_db, "Under '$mode', a skipped row that is not in the database is marked deleted");
            my $many;
            $o->txn(sub { $many = $o->insert_many(dedup => [{id => 1, name => 'fourth'}, {id => 2, name => 'new'}], read_back => $mode); $_[0]->rollback });
            ok(lives { $many->[0]->refresh }, "Under '$mode', a row that insert_many() skipped still refreshes after a rollback") or note $@;
            is($many->[0]->field('name'), 'first', "with the values already there");
            like(dies { $many->[1]->refresh }, qr/^The row is no longer in the table 'dedup'/, "and the row that was inserted is gone");
        }
        my $row  = $o->insert(vt_view => {id => 7, name => 'v'}, read_back => 'off');
        my $line = __LINE__ - 1;
        is($states->state($row->row_data),                            'key_lost', "An insert through a view, which has no primary key, is key_lost when it reports no row");
        is($dbh->selectrow_array('SELECT name FROM vt WHERE id = 7'), 'v',        "though the row was written");
        $row = $o->insert(vt_view => {id => 8, name => 'w'}, read_back => 'full');
        is($row->row_data, {id => 8, name => 'w'}, "Under 'full' the view's RETURNING row comes back");

        my $keyed   = DBIx::QuickORM->new(dbh => $dbh, rescan => 1, pks => {vt_view => ['id']});
        my $unkeyed = $keyed->insert_many(vt_view => [{name => 'm'}, {name => undef}], read_back => 'full');
        is([map { $states->state($_->row_data) } @$unkeyed], ['key_lost', 'key_lost'], "insert_many() marks rows key_lost when the view's trigger gives no key");
        is([map { $_->row_data } @$unkeyed], [{name => 'm'}, {name => undef}], "and they hold the values given");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM vt WHERE name = 'm' OR name IS NULL"), 2, "The rows were written");

        $dbh->do("CREATE TABLE nullkey (code VARCHAR(20) PRIMARY KEY, name VARCHAR(20))");
        $dbh->do("CREATE TABLE nullkeys (code VARCHAR(20), part VARCHAR(20), name VARCHAR(20), PRIMARY KEY (code, part))");
        my $null = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);
        for my $mode (qw/off compat full/) {
            for my $case ([nullkey => {code => 'k'}], [nullkeys => {code => 'k', part => 'p'}]) {
                my ($table, $key) = @$case;
                $dbh->do("DELETE FROM $table");
                my $rows;
                my $warned = warnings { $rows = $null->insert_many($table => [{%$key, name => 'a'}, {%$key, code => undef, name => 'b'}], read_back => $mode) };
                is(scalar(@$warned), $mode eq 'compat' ? 1 : 0, "Only 'compat' warns that the key can only come from RETURNING");
                is([map { $states->state($_->row_data) } @$rows], [undef, 'key_lost'], "Under '$mode', only the row stored with a NULL key in '$table' is key_lost");
                ok($rows->[0]->is_canon, "and the other row is canonical");
                is($rows->[1]->row_data, {%$key, code => undef, name => 'b'}, "and the row with no key holds the NULL given for it");
                like(dies { $rows->[1]->update({name => 'c'}) }, qr/an insert stored it as NULL/, "and refuses an update");
                is($dbh->selectrow_array("SELECT COUNT(*) FROM $table"), 2, "Both rows were written");
            }
            $dbh->do("DELETE FROM nullkey");
            my $left_out;
            my $warned = warnings { $left_out = $null->insert_many(nullkey => [{name => 'a'}, {name => 'b'}], read_back => $mode) };
            is(scalar(@$warned), $mode eq 'compat' ? 1 : 0, "Under '$mode', the warnings are the same when the key is left out");
            is([map { $states->state($_->row_data) } @$left_out], ['key_lost', 'key_lost'], "Under '$mode', rows that leave the key out are key_lost");
        }
        for my $mode (qw/strict txn/) {
            $dbh->do("DELETE FROM nullkey");
            like(dies { my $rows = $null->insert_many(nullkey => [{name => 'a'}], read_back => $mode) }, qr/can return its rows only through RETURNING/, "Under '$mode', a missing key croaks");
            is($dbh->selectrow_array("SELECT COUNT(*) FROM nullkey"), 0, "before anything is written");
        }

        my $has_key = $null->insert(nullkey => {code => 'k', name => 'a'});
        $dbh->do("INSERT INTO nullkey (code, name) VALUES (NULL, 'a')");
        is($null->handle('nullkey')->where({name => 'a'})->delete(mark_deleted => 1), 2, "delete(mark_deleted => 1) also deletes a row stored with a NULL key");
        ok($has_key->was_deleted, "and marks the row that has a key");

        # The identity trigger numbers seq after the insert, and only when it is NULL, so a seq that was given is known.
        $dbh->do($_) for RB::SeqORM->build_sql(dialect => 'sqlite');
        my $seqs = DBIx::QuickORM->new(dbh => $dbh, rescan => 1, pks => {numbered => ['seq']});
        my $num  = 50;
        for my $mode (qw/off compat strict txn full/) {
            for my $how (qw/insert insert_many/) {
                my %row = (seq => $num++, val => 'a');
                my $got = $how eq 'insert' ? $seqs->insert(numbered => {%row}, read_back => $mode) : $seqs->insert_many(numbered => [{%row}], read_back => $mode)->[0];
                ok($got->is_canon, "Under '$mode', $how() returns a canonical row when the caller gives a key the identity trigger can fill");
                is($got->field('seq'), $row{seq}, "with the key given");
            }

            for my $how (qw/insert insert_many/) {
                next if $how eq 'insert_many' && ($mode eq 'strict' || $mode eq 'txn');    # it refuses a NULL key before writing
                my %row = (seq => undef, val => 'a');
                my $row;
                my $warned = warnings { $row = $how eq 'insert' ? $seqs->insert(numbered => {%row}, read_back => $mode) : $seqs->insert_many(numbered => [{%row}], read_back => $mode)->[0] };
                is(scalar(@$warned), $mode eq 'compat' ? 1 : 0, "Only 'compat' warns that the key can only come from RETURNING") if $how eq 'insert_many';
                is($states->state($row->row_data), 'key_lost', "Under '$mode', $how() marks the row key_lost when the identity trigger replaced its NULL key");
                is($row->row_data, {val => 'a'}, "Under '$mode', the row from $how() does not hold the replaced NULL");
            }
        }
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
        my $orm   = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);

        for my $rb ('txn') {
            $dbh->do('DELETE FROM bumps');
            $dbh->do('INSERT INTO bumps (id, val) VALUES (1, ?)', undef, 'x');    # stored as 501
            my $row = $orm->find(bumps => 501);
            ok(lives { $row->update({val => 'y'}, read_back => $rb) }, "$rb: an update whose read finds no row does not croak") or note $@;
            is($row->row_data,    {id => 501, val => 'y'}, "$rb: the row holds the changes and the key");
            is($state->($row),    'deleted',               "$rb: the row is marked deleted");
            is($count->('bumps'), 1,                       "$rb: the update stays written");
            like(dies { $row->update({val => 'z'}) }, qr/not in the database/, "$rb: a later write says the row is not in the database");

            my $ins;
            ok(lives { $ins = $orm->insert(bumps => {id => 2, val => 'i'}, read_back => $rb) }, "$rb: an insert whose read finds no row does not croak") or note $@;
            is($ins && $state->($ins), 'deleted', "$rb: the inserted row is marked deleted");
        }

        # An insert that generated no key croaks under 'txn' inside its own transaction, which rolls the insert back.
        # Under 'off' the insert is committed already, so the row comes back key_lost.
        return if $ret_ins;
        $dbh->do('DELETE FROM nokeys');
        my $kept;
        ok(lives { $kept = $orm->insert(nokeys => {name => 'x'}, read_back => 'off') }, "off: an insert that generated no key does not croak") or note $@;
        is($kept && $kept->row_data, {name => 'x'}, "off: the row holds the values given, without a key");
        is($kept && $state->($kept), 'key_lost',    "off: the row is key_lost");
        is($count->('nokeys'), 1, "off: the insert stays written");
        $dbh->do('DELETE FROM nokeys');
        like(dies { my $row = $orm->insert(nokeys => {name => 'x'}, read_back => 'txn') }, qr/the database generated none/, "txn: an insert that generated no key croaks");
        is($count->('nokeys'), 0, "txn: and nothing is written");

        # Inside a caller's transaction or savepoint, 'txn' opens no transaction of its own, so nothing would take
        # the insert back. It returns the row key_lost, and the caller's transaction decides.
        for my $depth (1, 2) {
            $dbh->do('DELETE FROM nokeys');
            my $row;
            my $insert = sub {
                ok(lives { $row = $orm->insert(nokeys => {name => 'x'}, read_back => 'txn') }, "txn at depth $depth: an insert that generated no key does not croak") or note $@;
            };
            $orm->txn(sub { $depth == 1 ? $insert->() : $orm->txn($insert) });
            is($row && $state->($row), 'key_lost', "txn at depth $depth: the row is key_lost");
            is($count->('nokeys'),     1,          "txn at depth $depth: the insert is committed with the transaction");
        }
    };

    subtest after_insert_trigger_moves_key => sub {
        return pass("These triggers run on PostgreSQL and SQLite") unless $family eq 'PostgreSQL' || $family eq 'SQLite';

        # An AFTER INSERT trigger moves the key, so 'txn' reads by the key written and finds no row.
        $dbh->do("CREATE TABLE abumps (id INTEGER NOT NULL PRIMARY KEY, val VARCHAR(20))");
        if ($family eq 'SQLite') {
            $dbh->do("CREATE TRIGGER abump AFTER INSERT ON abumps WHEN NEW.id < 500 BEGIN UPDATE abumps SET id = NEW.id + 500 WHERE id = NEW.id; END");
        }
        else {
            $dbh->do(q{CREATE FUNCTION abump_fn() RETURNS trigger AS $$ BEGIN IF NEW.id < 500 THEN UPDATE abumps SET id = NEW.id + 500 WHERE id = NEW.id; END IF; RETURN NULL; END $$ LANGUAGE plpgsql});
            $dbh->do("CREATE TRIGGER abump AFTER INSERT ON abumps FOR EACH ROW EXECUTE PROCEDURE abump_fn()");
        }
        my $orm = DBIx::QuickORM->new(dbh => $dbh, rescan => 1);
        for my $rb ('txn') {
            $dbh->do('DELETE FROM abumps');
            my $row;
            ok(lives { $row = $orm->insert(abumps => {id => 2, val => 'i'}, read_back => $rb) }, "$rb: an insert whose read finds no row does not croak") or note $@;
            is($row && $row->row_data,                                  {id => 2, val => 'i'}, "$rb: the row holds the values given and the key");
            is($row && DBIx::QuickORM::RowState->state($row->row_data), 'deleted',             "$rb: the row is marked deleted");
            is($dbh->selectrow_array('SELECT id FROM abumps'), 502, "$rb: the insert stays written");
        }
    };

    subtest store_after_commit => sub {
        my $id = ++$tag;
        {
            my $mock = mock ref($orm->connection->dialect) => (override => [commit_root => sub { die "no commit\n" }]);
            is(dies { my $out = $orm->insert(tags => {id => $id, val => 'nc'}, read_back => 'txn') }, "no commit\n", "A 'txn' insert whose COMMIT fails dies with that error");
        }
        is($orm->connection->lookup->lookup(tags => {id => $id}),                       undef, "and stores nothing");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM tags WHERE id = ?', undef, $id), 0,     "and the write is rolled back");

        return pass("No deferred constraints on $family") unless $family eq 'PostgreSQL' || $family eq 'SQLite';
        my $parent = $orm->insert(tags => {id => ++$tag, val => 'dp'});
        my $lookup = $orm->connection->lookup;

        my $warned = warnings {
            like(dies { my $out = $orm->insert(dkids => {id => 1, tag_id => 999999}, read_back => 'txn') }, qr/foreign key/i, "An insert whose COMMIT fails croaks");
        };
        is($warned,                                             [],    "with no warning from the ROLLBACK after it");
        is($lookup->lookup(dkids => {id => 1}),                 undef, "and stores nothing");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM dkids'), 0,     "and writes nothing");

        my $kid = $orm->insert(dkids => {id => 2, tag_id => $parent->field('id')}, read_back => 'txn');
        my $was = $kid->row_data;
        $warned = warnings {
            ok(dies { $kid->update({tag_id => 999999}, read_back => 'txn') }, "An update whose COMMIT fails croaks")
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
        my $o   = DBIx::QuickORM->new(dbh => $dbh, read_back => 'txn');
        my $sql = $sent->(sub { $o->insert(items => {name => 'void'}); return });
        is(scalar(@$sql), 1, "An insert in void context sends only the insert, whatever the mode");
        unlike($sql->[0], qr/RETURNING/i, "and reads nothing back");
        ok(lives { $orm->insert(logs => {msg => 'void'}, read_back => 'strict'); 1 }, "so no mode refuses it");

        my $draft = $orm->vivify(items => {name => 'void_row'});
        ok(lives { $draft->insert(read_back => 'txn'); 1 }, "A row's insert() in void context still reads back, since the row takes the new data");
        is($keys->($draft), $full, "with every default field");

        my $del = $orm->insert(items => {name => 'del'});
        like(dies { $orm->delete_row(items => $del, nope => 1) }, qr/^Unknown argument\(s\) to delete_row\(\): nope\. It takes: enforce_canon, raw at \Q${\__FILE__}\E line ${\__LINE__}\.$/, "delete_row() reports an unknown option at the caller's line");
        my $odd = sub { qr/^Odd number of options to delete_row\(\) at \Q${\__FILE__}\E line $_[0]\.$/ };
        like(dies { $orm->delete_row(items => $del, 'nope') }, $odd->(__LINE__), "and an odd list of options");
        like(dies { $orm->handle('items')->delete_row($del, nope => 1) }, qr/^Unknown argument\(s\) to delete_row\(\): nope\. It takes: enforce_canon, raw at \Q${\__FILE__}\E line ${\__LINE__}\.$/, "A handle's delete_row() reports it at the caller's line too");
        like(dies { $orm->handle('items')->delete_row($del, 'raw') },     $odd->(__LINE__),                                                                                                           "and an odd list");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM items WHERE id = ?', undef, $del->field('id')), 1, "which leaves the row in place");
        is($orm->handle('items')->delete_row($del),                                                    1, "A handle's delete_row() deletes the row");
    };

    subtest key_set_with_sql => sub {
        my $row  = $orm->insert(items => {name => 'pat', note => 'p'});
        my $old  = $row->field('id');
        my $data = $row->row_data;
        my $line = __LINE__ + 1;
        $row->update({id => sql('id + 1000'), name => 'pam'}, read_back => 'off');

        is($dbh->selectrow_array('SELECT name FROM items WHERE id = ?', undef, $old + 1000), 'pam', "The update is written");

        if ($ret_upd) {
            is($row->row_data, {id => $old + 1000, name => 'pam'}, "With RETURNING the new key is read back, even under 'off'");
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

        my $reason = qr/its primary key is unknown: a write set it with sql\(\) that the database could not return, an insert stored it as NULL, or an insert reported no row and may or may not have written it\. Construct the ORM with debug => 1 to record which call did it\./;
        my $at     = sub { qr/$reason at \Q${\__FILE__}\E line $_[0]\.$/ };
        like(dies { $row->field('body') },                                                 $at->(__LINE__),                                     "A fetch croaks with the reason, and the location of the update and of the fetch");
        like(dies { $row->update({name => 'x'}) },                                         $at->(__LINE__),                                     "and so does an update");
        like(dies { $row->delete },                                                        $at->(__LINE__),                                     "and a delete");
        like(dies { $row->refresh },                                                       $at->(__LINE__),                                     "and a refresh");
        like(dies { $row->cas_update({name => 'x'}) },                                     $at->(__LINE__),                                     "and a cas_update");
        like(dies { $orm->update_row(items => $data, {name => 'x'}, enforce_canon => 0) }, qr/Cannot update the row data for 'items': $reason/, "The ORM refuses the old row data, whatever enforce_canon says");
        like(dies { $orm->delete_row(items => $data, enforce_canon => 0) },                qr/Cannot delete the row data for 'items': $reason/, "and so does a delete");
        like(dies { $orm->refresh_row(items => $data) },                                   qr/Cannot fetch the row data for 'items': $reason/,  "and a fetch");

        my $debug = DBIx::QuickORM->new(dbh => $dbh, omit => {items => ['body']}, debug => 1);
        my $drow  = $debug->insert(items => {name => 'dee'});
        my $ddata = $drow->row_data;
        $line = __LINE__ + 1;
        $drow->update({id => sql('id + 1000')}, read_back => 'off');
        like($debug->canon_status(items => $ddata), {cause => 'key_lost', by => [__PACKAGE__, __FILE__, $line, T()]}, "With debug the old row data names the update");
        like(
            dies { $drow->field('body') },
            qr/Written by \S+ call in \Q${\__FILE__}\E at line $line\./,
            "and so does the error",
        );
    };

    subtest insert_key_set_with_sql => sub {
        # tags.id is not AUTO_INCREMENT, and the scan says so.
        if ($family eq 'MySQL' || $family eq 'MariaDB') {
            is($orm->db_map->field(tags  => 'id')->{auto_increment}, 0, "The scan marks a field that is not AUTO_INCREMENT");
            is($orm->db_map->field(items => 'id')->{auto_increment}, 1, "and one that is");
            my $ident = RB::IdentORM->db_map_from_schema(dialect => lc $family);
            is($ident->field(codes => 'id')->{auto_increment}, 1, "identity in a declared schema sets the AUTO_INCREMENT fact");
        }
        my $id  = 7000 + ++$tag;
        my $row = $orm->insert(tags => {id => sql("$id + 0"), val => 'y'}, read_back => 'off');
        is($dbh->selectrow_array('SELECT val FROM tags WHERE id = ?', undef, $id), 'y', "Under 'off' the insert is written");
        return is($row->field('id'), $id, "and with INSERT RETURNING the key written is read back") if $ret_ins;

        is($row->row_data,                             {val   => 'y'},        "and the row keeps the plain values given, without the key");
        is($orm->canon_status(tags => $row->row_data), {cause => 'key_lost'}, "It is marked key_lost");
        like(dies { $row->update({val => 'z'}) }, qr/its primary key is unknown: a write set it with sql\(\)/, "so a later use croaks");

        my $undone;
        $orm->txn(sub { $undone = $orm->insert(tags => {id => sql('40 + 5'), val => 'u'}, read_back => 'off'); $_[0]->rollback });
        is(DBIx::QuickORM::RowState->state($undone->row_data),               'rolled_back', "A rollback marks that row rolled_back, as for any insert");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM tags WHERE id = 45'), 0,             "and the insert is undone");
        like(dies { $undone->insert }, qr/inserted in a transaction that rolled back/, "so it cannot be inserted again");

        my $kept;
        $orm->txn(sub { $kept = $orm->insert(tags => {id => sql('40 + 6'), val => 'k'}, read_back => 'off') });
        is(DBIx::QuickORM::RowState->state($kept->row_data), 'key_lost', "A key_lost insert stays key_lost after a commit");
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
                    $row->update({id => sql('20')}, read_back => 'off');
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
                $row->update({id => sql('21')}, read_back => 'off');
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
        skip_all "MySQL stores DECIMAL(5,2) 1.5 as 1.50, and this checks what 'off' does then" unless $family eq 'MySQL';

        is($orm->insert(amounts => {id => 2, amount => '1.5'})->row_data->{amount}, '1.50', "The default mode reads the value back as stored");

        my $row  = $orm->insert(amounts => {id => 1, amount => '1.5'}, read_back => 'off');
        my $data = $row->row_data;
        is($data->{amount}, '1.5', "'off' leaves the row holding the value given");

        is($row->field('extra'),     'x',    "Reading a field the row lacks fetches it");
        is($row->row_data->{amount}, '1.50', "and reads back the stored value too");
        ok($row->row_data != $data,           "which replaces the row data");
        ok(!$orm->is_canon(amounts => $data), "so the old row data is no longer canonical");
    };

    subtest dsl => sub {
        my $n    = 100;
        my $dsl  = RB::ORM->new(dbh => $dbh);
        my $sign = sub { my $o = shift; $keys->($o->insert($_[0] => {id => ++$n, val => 'v'})) };

        is($sign->($dsl, 'marks'), [qw/id val/],       "The orm block sets -default");
        is($sign->($dsl, 'tags'),  [qw/extra id val/], "and a table block sets its table");
        is($sign->($dsl, 'notes'), [qw/id val/],       "A table block wins over override()");
        is($dsl->read_back, 'off', "read_back() returns the -default");

        my $plain = RB::ORM->new(dbh => $dbh, read_back => 'full');
        is($sign->($dsl, 'marks'),                         [qw/id val/], "Each ORM object keeps its own settings");
        is($plain->read_back,                              'full',       "A plain mode given to new() replaces only -default");
        is($plain->connection->read_back,                  'full',       "and the connection takes the -default");
        is($plain->db_map->table_ref('tags')->{read_back}, 'txn',        "while the table entries stay in the map");

        like(dies { DBIx::QuickORM::DSL::read_back('nope') }, qr/^'read_back' takes a mode by name/, "The keyword checks its mode");
    };
}
