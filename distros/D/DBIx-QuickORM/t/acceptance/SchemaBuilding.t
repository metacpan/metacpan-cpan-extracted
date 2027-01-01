# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM::Test qw/do_for_all_dbs pg_extension_works/;

our ($FAMILY, $IDENTITY);    # each database set runs in its own process, so the schema blocks below read these when they run

BEGIN { $INC{"SBT/$_.pm"} = 1 for qw/ORM Orgs Users Tags Notes Active Senior Busy PgOnly Packed Cycle CycleA CycleB SetDefault Teams Players Ci CiUsers/ }

package SBT::Orgs {
    use DBIx::QuickORM::DSL ':table';
    table orgs => schema {
        column 'id' => sub {
            db_type 'integer';
            primary_key;
            identity if $main::IDENTITY;
        };
        column 'name' => {
            db_type  => {postgresql => 'text', any_mysql => 'varchar(50) CHARACTER SET utf8mb4', sqlite => 'text', duckdb => 'varchar'},
            not_null => 1,
            collate  => {postgresql => 'C', any_mysql => 'utf8mb4_bin', sqlite => 'BINARY', duckdb => 'nocase'},
        };
        unique 'name';
    };
}

package SBT::Users {
    use DBIx::QuickORM::DSL ':table';
    table users => schema {
        my $b = shift;
        column 'id'  => {db_type => 'integer', primary_key => 1};
        column 'org' => sub {
            db_type 'integer';
            not_null;
            references 'orgs', 'id', ($main::FAMILY eq 'DuckDB' ? () : ({on_delete => 'cascade'}));
        };
        column 'level' => sub { db_type 'integer'; default 1; check \'level > 0' };
        column 'mood'  => sub { enum 'mood'; default 'happy' };
        column 'size'  => sub { enum [qw/small large/] };
        $b->add_column('nick', {db_type => 'varchar(20)', default => "it's"});
        check \'id > 0' => {name => 'users_pos_id'};
        add_index 'nick';
        column 'score' => {db_type => 'integer', indexed => 1};
        column 'note'  => \'varchar(40)';
        column 'seen'  => sub { type 'DateTime'; not_null; default \'CURRENT_TIMESTAMP' };    # MySQL needs the default's precision to match
        add_index ['org', 'level'] => {
            name    => 'users_org_level',
            dialect => {postgresql => {using => \'btree (org, level DESC)'}, any_mysql => {using => \'BTREE (org, level DESC)'}, duckdb => undef},
        };
    };
}

package SBT::Tags {
    use DBIx::QuickORM::DSL ':table';
    table tags => schema {
        column 'user' => {db_type => 'integer'};
        column 'org'  => {db_type => 'integer'};
        column 'tag'  => {db_type => 'varchar(20)'};
        primary_key ['user', 'tag'];
        foreign_key 'user' => {table => 'users', columns => 'id', name => 'tags_user_fk'};
        add_index 'tag' => {name => 'tags_tag_lower', dialect => {postgresql => \'CREATE INDEX tags_tag_lower ON tags (lower(tag));', any => undef}};
        add_index ['tag', 'org'] => {unique => 1};
    };
}

package SBT::Notes {
    use DBIx::QuickORM::DSL ':table';
    table notes => sub { schema_sql any => 'CREATE TABLE notes (id integer PRIMARY KEY, tag_user integer, body varchar(100))', depends => ['tags'] };
}

package SBT::Senior {
    use DBIx::QuickORM::DSL ':view';
    view senior => sub {
        pk 'id';
        schema { view_sql any => \'SELECT id, level FROM active WHERE level > 5;', depends => ['active'] };
    };
}

package SBT::Active {
    use DBIx::QuickORM::DSL ':view';
    view active => sub {
        pk 'id';
        schema {
            view_sql postgresql => 'SELECT id, org, level FROM users WHERE level > 0', depends => ['users'];
            view_sql any_mysql => 'SELECT id, org, level FROM users WHERE level > 0', any => 'SELECT id, org, level FROM users WHERE level > 0', depends => ['users'];
        };
    };
}

package SBT::Busy {
    use DBIx::QuickORM::DSL ':view';
    view busy => sub {
        pk 'id';
        schema {
            view_sql any => sub { $_[0]->handle('users')->where({level => {'>' => 5}})->fields({id => 'id', level => 'level', nick => 'nick', double => \'level * 2'}) },
                depends => ['users'], columns => {double => 'integer'};
        };
    };
}

package SBT::PgOnly {
    use DBIx::QuickORM::DSL ':table';
    table pg_only => sub {
        elective;
        schema_sql postgresql => 'CREATE TABLE pg_only (id integer)';
        schema_sql any        => undef;
    };
}

package SBT::Packed {
    use DBIx::QuickORM::DSL ':table';
    table packed => schema {
        column 'id' => {db_type => 'integer', primary_key => 1};
        table_options any_mysql => 'ROW_FORMAT=COMPRESSED', postgresql => 'WITH (fillfactor = 70)';
    };
}

package SBT::ORM {
    use DBIx::QuickORM::DSL qw/:orm enum/;
    enum mood => [qw/happy sad/];
    orm {
        tables [qw/SBT::Orgs SBT::Users SBT::Tags SBT::Notes SBT::Senior SBT::Active SBT::Busy SBT::PgOnly SBT::Packed/];
        schema {
            # Settings differ per database. On SQLite this one makes the ORM's own handle enforce foreign keys.
            my %setting = (SQLite => [foreign_keys => 1], PostgreSQL => [client_min_messages => 'warning'], MySQL => [sql_mode => 'STRICT_ALL_TABLES'], MariaDB => [sql_mode => 'STRICT_ALL_TABLES'], DuckDB => [threads => 2]);
            setting @{$setting{$main::FAMILY}};
            schema_header postgresql => \'CREATE TABLE before_pg (id integer)', sqlite => 'CREATE TABLE before_sqlite (id integer)';
            schema_footer any => 'CREATE INDEX users_mood ON users (mood)';
        };
    };
}

package SBT::CycleA {
    use DBIx::QuickORM::DSL ':table';
    table cycle_a => schema {
        column 'id' => {db_type => 'integer', primary_key => 1};
        column 'b'  => {db_type => 'integer', references  => ['cycle_b', 'id']};
    };
}

package SBT::CycleB {
    use DBIx::QuickORM::DSL ':table';
    table cycle_b => schema {
        column 'id' => {db_type => 'integer', primary_key => 1};
        column 'a'  => {db_type => 'integer', references  => ['cycle_a', 'id']};
    };
}

package SBT::Cycle {
    use DBIx::QuickORM::DSL qw/:orm/;
    orm { tables [qw/SBT::CycleA SBT::CycleB/] };
}

package SBT::Teams {
    use DBIx::QuickORM::DSL ':table';
    table teams => schema {
        column 'id' => {db_type => 'integer', primary_key => 1};
    };
}

package SBT::Players {
    use DBIx::QuickORM::DSL ':table';
    table players => schema {
        column 'id'   => {db_type => 'integer', primary_key => 1};
        column 'team' => sub { db_type 'integer'; default 0; references 'teams', 'id', {on_delete => 'set default'} };
    };
}

package SBT::SetDefault {
    use DBIx::QuickORM::DSL qw/:orm/;
    orm {
        tables [qw/SBT::Teams SBT::Players/];
        schema { setting foreign_keys => 1 if $main::FAMILY eq 'SQLite' };
    };
}

package SBT::CiUsers {
    use DBIx::QuickORM::DSL ':table';
    table ci_users => schema {
        column 'id'    => {db_type => 'integer', primary_key => 1};
        column 'email' => sub { db_type 'citext'; unique };           # the extension's type
    };
}

package SBT::Ci {
    use DBIx::QuickORM::DSL qw/:orm/;
    orm {
        tables [qw/SBT::CiUsers/];
        schema { extension 'citext' };
    };
}

package SBT::OddNames {
    use DBIx::QuickORM::DSL ':orm';

    orm {
        for my $name ('do.t', 'q"uote', "ap'os") {
            table $name => schema {
                column id   => sub { db_type 'integer'; primary_key; identity };
                column note => sub { db_type 'varchar(20)' };
            };
        }
    };
}

package main;

do_for_all_dbs {
    my ($db, $set) = @_;
    local $FAMILY   = $set->{family};
    local $IDENTITY = !($set->{name} =~ m/^postgresql-9\./);    # identity columns need PostgreSQL 10

    my $orm = SBT::ORM->new(dbh => $db->connect, build_schema => 1);
    my $map = $orm->db_map;

    subtest built => sub {
        ok($map->table_ref($_), "The table '$_' was built and scanned") for qw/orgs users tags notes/;
        is($map->pk('tags'), ['user', 'tag'], "with a compound primary key");
        is($map->pk('orgs'), ['id'],          "and a single one");

        my $org = $orm->handle('orgs')->insert({$IDENTITY ? () : (id => 1), name => 'acme'});
        ok($org->field('id'), "The key is filled");
        my $user = $orm->handle('users')->insert({id => 1, org => $org->field('id')});
        is($user->field('level'), 1,      "A default fills in");
        is($user->field('nick'),  "it's", "quoted as a literal");

        like(dies { $orm->handle('orgs')->insert({id => 77, name => 'acme'}) }, qr/./, "The unique constraint holds");
        like(dies { $orm->handle('users')->insert({id => 2}) },             qr/./, "and NOT NULL");
        like(dies { $orm->handle('users')->insert({id => 3, org => 999}) }, qr/./, "and the foreign key, on SQLite through the setting");
        is($user->field('mood'), 'happy', "An enum column takes its default");
        $orm->handle('users')->insert({id => 5, org => $org->field('id'), mood => 'sad'});
        like(dies { $orm->handle('users')->insert({id => 6, org => $org->field('id'), mood => 'angry'}) }, qr/./, "and refuses other values");
        $orm->handle('users')->where({id => 5})->delete;
        my $sized = $orm->handle('users')->insert({id => 7, org => $org->field('id'), size => 'small', note => 'from SQL'});
        is([$sized->field('size'), $sized->field('note')], ['small', 'from SQL'], "A one-off enum column takes its values, and a column given as SQL works");
        like(dies { $orm->handle('users')->insert({id => 8, org => $org->field('id'), size => 'huge'}) }, qr/./, "and the one-off enum refuses other values");
        $orm->handle('users')->where({id => 7})->delete;
        my $mine = {PostgreSQL => 'before_pg', SQLite => 'before_sqlite'}->{$FAMILY};
        ok($map->table_ref($mine),                                                            "Per-database SQL runs on its database") if $mine;
        ok(!grep({ $map->table_ref($_) && $_ ne ($mine // '') } qw/before_pg before_sqlite/), "and nowhere else");
        $orm->handle('tags')->insert({user => 1, tag => 'x'});
        $orm->handle('notes')->insert({id => 1, tag_user => 1, body => 'raw'});
        is($orm->handle('notes')->where({id => 1})->only->field('body'), 'raw', "The raw SQL table works");

        $orm->handle('users')->insert({id => 4, org => $org->field('id'), level => 9});
        ok($orm->db_map->table_ref('active')->{view}, "The view was built and scanned");
        is($orm->handle('active')->find(4)->field('level'),       9,   "and reads through, its declared key working");
        is([map { $_->field('id') } $orm->handle('senior')->all], [4], "A view over a view, built after it");
        is([map { $_->field('id') } $orm->handle('busy')->all],   [4], "A view built from a handle, its binds written in");
        $orm->handle('users')->where({id => 4})->delete;

        if ($FAMILY ne 'DuckDB') {
            $orm->handle('tags')->where({user => 1})->delete;
            $orm->handle('orgs')->where({id   => $org->field('id')})->delete;
            is($orm->handle('users')->count, 0, "ON DELETE CASCADE removes the user with the org");
        }
    };

    subtest offline => sub {
        my $off  = SBT::ORM->offline(dialect => lc($FAMILY));
        my $omap = $off->db_map;
        for my $t (qw/orgs users tags/) {
            is($omap->pk($t),                                                          $map->pk($t),                                                          "$t: the offline primary key matches the scan");
            is([sort map { join ',' => @$_ } @{$omap->table_ref($t)->{unique} // []}], [sort map { join ',' => @$_ } @{$map->table_ref($t)->{unique} // []}], "$t: and the unique keys");
            is($omap->table_ref($t)->{fk},                                             $map->table_ref($t)->{fk} // {},                                       "$t: and the foreign keys");
            for my $f (sort keys %{$map->table_ref($t)->{fields}}) {
                my ($o, $s) = ($omap->field($t, $f), $map->field($t, $f));
                is([map { $o->{$_} ? 1 : 0 } qw/db_fills db_refuses_value/], [map { $s->{$_} ? 1 : 0 } qw/db_fills db_refuses_value/], "$t.$f: and the fill facts");
                is($o->{affinity},                                           $s->{affinity},                                           "$t.$f: and the affinity") unless $f eq 'mood' || $f eq 'size';    # an enum column's affinity varies
            }
        }
        is([sort keys %{$omap->table_ref('busy')->{fields}}], [qw/double id level nick/], "The handle view is in the offline map, with its computed column");
        is($omap->pk('busy'),                                 ['id'],                     "with its declared key");
        ok(!$omap->table_ref($_), "'$_', given as SQL, is not") for qw/notes active senior/;
        like(dies { $off->handle('notes') },      qr/the schema gives it as SQL, which an offline ORM cannot map/, "A handle on it says why");
        like(dies { $off->handle('users')->all }, qr/An offline ORM has no database\./,                            "Queries croak offline");
        like(
            dies {
                SBT::ORM->offline(dialect => lc($FAMILY))->txn(sub { 1 })
            },
            qr/An offline ORM has no database\./,
            "and so does a transaction, also as the first call"
        );
    };

    subtest skipped_on_a_dialect => sub {
        like(dies { $orm->handle('pg_only') }, qr/it is elective, and this database does not have it/, "A handle on an absent elective table says so") unless $FAMILY eq 'PostgreSQL';
        ok(!$map->table_ref('pg_only'), "A table given as undef for this dialect is not built") unless $FAMILY eq 'PostgreSQL';
        ok($map->table_ref('pg_only'), "and built where given") if $FAMILY eq 'PostgreSQL';
    };

    subtest table_options => sub {
        my $dbh = $orm->connection->dbh;
        ok($orm->handle('packed')->insert({id => 1}), "The table with options is built and accepts rows");

        if ($FAMILY eq 'MySQL' || $FAMILY eq 'MariaDB') {
            my ($format) = $dbh->selectrow_array(q{SELECT row_format FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'packed'});
            is(lc($format), 'compressed', "$FAMILY creates it compressed, with no ALTER");
        }
        elsif ($FAMILY eq 'PostgreSQL') {
            my ($opts) = $dbh->selectrow_array(q{SELECT array_to_string(reloptions, ',') FROM pg_class WHERE relname = 'packed'});
            is($opts, 'fillfactor=70', "PostgreSQL gets its own entry");
        }
        elsif ($FAMILY eq 'SQLite') {
            my ($sql) = $dbh->selectrow_array(q{SELECT sql FROM sqlite_master WHERE name = 'packed'});
            like($sql, qr/\)\z/, "SQLite has no entry, so its table gets no options");
        }
        $orm->handle('packed')->where({id => 1})->delete;
    };

    subtest quoting => sub {
        my $dbh     = $orm->connection->dbh;
        my $dialect = $orm->connection->dialect;
        for my $s ("it's", 'back\\slash', qq{line\nbreak\r}, 'dq"', "ctrl\x1az", "nul\0byte", "caf\x{e9} \x{263a}") {
            (my $show = $s) =~ s/([^ -~])/sprintf('\\x{%x}', ord $1)/ge;
            my $mysql = $FAMILY =~ m/^(?:MySQL|MariaDB)$/;
            is($dialect->quote_literal($s), $dbh->quote($s), "quote_literal matches the handle's quote for '$show'") if $mysql;
            # Only MySQL takes a NUL in SQL text, and decoding wide text is the driver's business, not quoting's.
            next if ($s =~ m/\0/ && !$mysql) || $s =~ m/[^\x00-\x7f]/;
            my ($back) = $dbh->selectrow_array("SELECT " . $dialect->quote_literal($s));
            is($back, $s, "and the database reads back '$show'");
        }
    };

    subtest unusual_table_names => sub {
        skip_all "identity columns need PostgreSQL 10" unless $IDENTITY;
        my $orm = SBT::OddNames->new(dbh => $orm->connection->dbh, build_schema => 1);
        for my $name ('do.t', 'q"uote', "ap'os") {
            my $id = $orm->insert($name => {note => 'first'})->field('id');
            is($orm->find($name => $id)->field('note'), 'first', "The database numbers the rows of a table named $name");
        }
    };

    subtest quoting_mysql_session_modes => sub {
        skip_all "MySQL and MariaDB only" unless $FAMILY =~ m/^(?:MySQL|MariaDB)$/;
        require DBIx::QuickORM;
        require DBIx::QuickORM::Dialect;

        # A connected dialect quotes through the handle, which follows the session's sql_mode.
        my $text = "it's C:\\temp";
        my $orm  = DBIx::QuickORM->new(
            connect => sub {
                my $dbh = $db->connect;
                $dbh->do(q{SET SESSION sql_mode = CONCAT(@@sql_mode, ',NO_BACKSLASH_ESCAPES')});
                return $dbh;
            },
        );
        my $dialect = $orm->connection->dialect;
        my $dbh     = $orm->connection->dbh;

        is($dialect->quote_literal($text),                                         q{'it''s C:\\temp'}, "Under NO_BACKSLASH_ESCAPES a quote is doubled and a backslash left alone");
        is(($dbh->selectrow_array('SELECT ' . $dialect->quote_literal($text)))[0], $text,               "and the server reads the literal back as written");

        my $t = $orm->temp_table(sub {
            my $b = shift;
            $b->add_column('id',   {db_type => 'integer',     primary_key => 1});
            $b->add_column('note', {db_type => 'varchar(50)', default     => $text});
            $b->add_column('mood', {enum    => ["it's", 'C:\\'], default => "it's"});
        });
        $dbh->do("INSERT INTO " . $t->name . " (id) VALUES (1)");
        is([$dbh->selectrow_array("SELECT note, mood FROM " . $t->name)], [$text, "it's"], "A temporary table's default and enum values arrive as written");
        ok(lives { $dbh->do("INSERT INTO " . $t->name . " (id, mood) VALUES (2, 'C:\\')") }, "including the enum value with a backslash");
        $t->drop;
    };

    subtest binary_literals_mysql => sub {
        skip_all "MySQL and MariaDB only" unless $FAMILY =~ m/^(?:MySQL|MariaDB)$/;
        require DBIx::QuickORM;
        require DBIx::QuickORM::Dialect;
        my $dbh     = $db->connect;
        my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);
        my $literal = $dialect->quote_binary($dbh, "\x00\xDE\xAD\xFF");
        is($literal,                                      q{X'00deadff'},     "Bytes become a hex literal");
        is(($dbh->selectrow_array("SELECT $literal"))[0], "\x00\xDE\xAD\xFF", "which the server reads back as the bytes");
    };

    subtest cycles => sub {
        if ($FAMILY eq 'DuckDB') {
            like(dies { SBT::Cycle->build_schema(dbh => $db->connect) }, qr/cannot add a foreign key to an existing table/, "Tables that reference each other croak on $FAMILY");
            return;
        }
        SBT::Cycle->build_schema(dbh => $db->connect);
        my $cycle = SBT::Cycle->new(dbh => $db->connect);
        ok($cycle->db_map->table_ref($_), "The table '$_' exists") for qw/cycle_a cycle_b/;
        is([sort keys %{$cycle->db_map->table_ref($_)->{fk}}], [$_ eq 'cycle_a' ? 'cycle_b' : 'cycle_a'], "and '$_' has its key") for qw/cycle_a cycle_b/;
        $cycle->insert(cycle_a => {id => 1});
        $cycle->insert(cycle_b => {id => 1, a => 1});
        is(dies { $cycle->insert(cycle_a => {id => 2, b => 2}) }->kind, 'foreign_key_violation', "The first table's key is enforced");
        is(dies { $cycle->insert(cycle_b => {id => 2, a => 2}) }->kind, 'foreign_key_violation', "and so is the second's");
    };

    subtest set_default => sub {
        my $dbh = $db->connect;
        if ($FAMILY =~ m/^(?:DuckDB|MySQL|MariaDB)\z/) {
            my $why = $FAMILY eq 'DuckDB' ? 'no foreign key actions' : 'no SET DEFAULT action for foreign keys';
            like(dies { SBT::SetDefault->build_schema(dbh => $dbh) }, qr/^$FAMILY has $why/, "Building croaks, since the database cannot set the default");
            ok(!DBIx::QuickORM->new(dbh => $dbh, rescan => 1)->db_map->table_ref('teams'), "and builds nothing");
            return;
        }
        my $sd = SBT::SetDefault->new(dbh => $dbh, build_schema => 1);
        $sd->insert(teams => {id => $_}) for 0, 1;
        $sd->insert(players => {id => 1, team => 1});
        $sd->handle('teams')->where({id => 1})->delete;
        is($sd->handle('players')->find(1)->field('team'), 0, "ON DELETE SET DEFAULT gives the player the default team");
    };

    subtest indexes => sub {
        my $dbh = $orm->connection->dbh;
        my %names =
              $FAMILY eq 'PostgreSQL' ? (map { $_->[0] => 1 } @{$dbh->selectall_arrayref(q{SELECT indexname FROM pg_indexes WHERE tablename IN ('users', 'tags')})})
            : $FAMILY eq 'SQLite'     ? (map { $_->[0] => 1 } @{$dbh->selectall_arrayref(q{SELECT name FROM sqlite_master WHERE type = 'index'})})
            : $FAMILY eq 'DuckDB'     ? (map { $_->[0] => 1 } @{$dbh->selectall_arrayref(q{SELECT index_name FROM duckdb_indexes()})})
            :                           (map { $_->[0] => 1 } @{$dbh->selectall_arrayref(q{SELECT index_name FROM information_schema.statistics WHERE table_schema = DATABASE()})});
        ok($names{users_score_idx},  "A column's indexed => 1 builds its index");
        ok($names{users_org_level},  "add_index with using SQL builds it") unless $FAMILY eq 'DuckDB';
        ok(!$names{users_org_level}, "and undef skips it")                     if $FAMILY eq 'DuckDB';
        ok($names{tags_tag_lower},   "A full statement builds on its dialect") if $FAMILY eq 'PostgreSQL';
        ok(!$names{tags_tag_lower},  "and any => undef leaves it out elsewhere") unless $FAMILY eq 'PostgreSQL';
    };

    subtest again => sub {
        like(dies { SBT::ORM->new(dbh => $db->connect, build_schema => 1) }, qr/^Building the schema failed on this statement:\n.*\n.*from SBT::ORM->new\(\)/s, "Building over an existing schema fails, naming the statement and the caller");

        # The schema assumes nothing exists: the first statement finds its object there, and the database says so.
        my $err = dies { SBT::ORM->build_schema(dbh => $db->connect(undef, RaiseError => 1, PrintError => 0, AutoCommit => 1)) };
        like($err, qr/^Building the schema failed on this statement:/, "$FAMILY: a second build_schema fails");
        like($err, qr/already exists/i,                                "$FAMILY: the database reports the object already exists");
    };

    subtest citext_unique => sub {
        skip_all "PostgreSQL only" unless $FAMILY eq 'PostgreSQL';
        my $dbh = $db->connect;
        skip_all "the server cannot create the citext extension" unless pg_extension_works($dbh, 'citext');

        my $ci = SBT::Ci->new(dbh => $dbh, build_schema => 1);
        ok($ci->insert(ci_users => {id => 1, email => 'Boss@Example.com'}), "A citext UNIQUE column takes a value");
        my $err = dies { $ci->insert(ci_users => {id => 2, email => 'boss@example.com'}) };
        is($err->kind,                                                           'unique_violation',   "and refuses a duplicate that differs only in case");
        is([map { $_->field('email') } $ci->handle('ci_users')->all],            ['Boss@Example.com'], "which never got in");
        is($ci->handle('ci_users')->where({email => 'BOSS@EXAMPLE.COM'})->count, 1,                    "and the column compares without case");
    };
};

done_testing;
