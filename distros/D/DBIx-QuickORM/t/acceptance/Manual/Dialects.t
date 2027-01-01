# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Dialects.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0 '!check';    # the DSL's :temp has a check keyword

use lib 't/lib';

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;
use DBIx::QuickORM::Test::Examples;
use DBIx::QuickORM::Test::SQLite();

# The assertions here check what the examples show. The rest of each behavior is tested in the regular tests. The
# native probes (raw SQL, or a server or driver behavior the ORM passes through) back the manual's claims about the
# databases themselves.

BEGIN {
    $INC{"My/ORM.pm"} = 1;
}

# Turns a version string into the dialect's number: major * 1_000_000 + minor * 1_000 + patch.
sub version_of { my ($maj, $min, $pat) = $_[0] =~ m/(\d+)\.(\d+)(?:\.(\d+))?/; $maj * 1_000_000 + $min * 1_000 + ($pat // 0) }

# FEATURES BY DATABASE: each cell of the table is what the dialect says
{
    my $table = <<'    EOT';
                INSERT     UPDATE     nested  isolation  async(),  temporary  temporary
                RETURNING  RETURNING  txn()   levels     aside()   tables     views
    PostgreSQL  yes        yes        yes     yes        yes       yes        yes
    MySQL       no         no         yes     yes        yes       yes        no
    MariaDB     yes        no         yes     yes        yes       yes        no
    SQLite      yes        yes        yes     no         no        yes        yes
    DuckDB      yes        yes (1)    no      no         no        yes        yes
    Oracle      no         no         yes     yes        no        no         no
    SQL Server  yes (2)    yes (2)    yes     yes        no        no         no
    Firebird    yes        yes (1)    yes     yes        no        no         no
    Exasol      no         no         no      no         no        no         no
    EOT

    my @ask = (
        sub { $_[0]->supports_returning_insert },
        sub { $_[0]->supports_returning_update },
        sub { $_[0]->supports_savepoints },
        sub { $_[0]->supports_isolation },
        sub { $_[0]->supports_async },
        sub { !defined $_[0]->temp_refused },
        sub { $_[0]->supports_temp_views },
    );

    my (undef, undef, @rows) = split m/\n/, $table;
    is(scalar(@rows), 9, "the table has a row for each database");
    for my $row (@rows) {
        my (undef, $name, @cells) = split m/\s{2,}/, $row;
        my $dialect = DBIx::QuickORM::Dialect->for_name(lc($name) =~ s/ //r);
        is([map { m/^yes/ ? 1 : 0 } @cells], [map { $_->($dialect) ? 1 : 0 } @ask], "the features of $name");
    }

    my $sqlserver = DBIx::QuickORM::Dialect->for_name('sqlserver');
    ok(!$sqlserver->supports_returning_insert({triggers => 1}), "SQL Server returns no inserted row of a table with a trigger");
    ok(!$sqlserver->supports_returning_update({triggers => 1}), "and no updated row");
}

# The examples that show no difference run on PostgreSQL alone, when a PostgreSQL set is selected.
do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # ASKING THE DIALECT
    my $dialect = $orm->connection->dialect;
    # 'PostgreSQL', 'MySQL', 'MariaDB', 'SQLite', 'DuckDB',
    # 'Oracle', 'SQLServer', 'Firebird', or 'Exasol'
    my $name = $dialect->name;
    # 170004 for PostgreSQL 17.4 (its own number), and elsewhere
    # major * 1_000_000 + minor * 1_000 + patch: 8000036 for MySQL 8.0.36
    my $version = $dialect->server_version;

    # branch on a capability, not a name
    my $whole = $dialect->supports_returning_update ? 'the row' : 'its key';

    is($name,    'PostgreSQL',                               "the dialect's name");
    is($version, $orm->connection->dbh->{pg_server_version}, "PostgreSQL's own version number");
    is($whole,   'the row',                                  "PostgreSQL returns updated rows");

    # CONNECTION POOLERS
    {
        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn   => $dsn,
                user  => $user,
                pass  => $pass,
                attrs => {pg_server_prepare => 0},
            },
        );

        my $pia = $orm->insert(users => {name => 'Pia'});
        $pia->refresh for 1 .. 3;
        $pia->delete;
        my ($count) = $orm->connection->dbh->selectrow_array('SELECT count(*) FROM pg_prepared_statements');
        is($count, 0, "no prepared statement stays on the server");
    }

    unless (DBIx::QuickORM::Test::SQLite::too_old()) {
        # BACKGROUND QUERIES AND FORKING
        my $memory = DBIx::QuickORM->new(
            connect => sub { DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1}) },
        );
        # croaks, since no second connection can reach this SQLite database
        my $ok = eval { $memory->handle(\'SELECT 1 AS one')->forked->iter; 1 };

        ok(!$ok, "forked croaks on an in-memory SQLite database");
        like($@, qr/No second connection can reach this SQLite database, so forked\(\) cannot run/, "saying why");
    }

    # TIME ZONES
    my $ny = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # a floating DateTime written to a timestamp with time zone is taken to be in it
        time_zone => 'America/New_York',
    );

    is($ny->connection->dbh->selectrow_array('SHOW TIME ZONE'), 'America/New_York', "time_zone sets the session zone");

    # JSON
    my $typed = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # needed where the database has no JSON type, such as Firebird
        types => {users => {prefs => 'JSON'}},
    );

    is($typed->db_map->field(users => 'prefs')->{orm_type}, 'DBIx::QuickORM::Type::JSON', "naming the type is harmless where autotype already chose it");

    $orm->insert(users => {name => 'Cy B'});

    # SQL YOU WRITE
    # "users", or `users` on MySQL, MariaDB, and SQLite
    my $q    = $orm->connection->dialect->quote_identifier('users');
    my @rows = $orm->handle(\"SELECT * FROM $q")->all;

    is($q,                                '"users"', "double quotes on PostgreSQL");
    is([map { $_->field('name') } @rows], ['Cy B'],  "and the SQL runs");
}
if grep { $_->{family} eq 'PostgreSQL' } db_sets();

# SCANNING, a foreign key to another schema
do_for_pg {
    my ($db) = @_;
    my $dbh = $db->connect;
    $dbh->do($_)
        for (
        "CREATE SCHEMA auth",
        "CREATE TABLE auth.users (id INTEGER PRIMARY KEY, name TEXT)",
        "CREATE TABLE sessions (id INTEGER PRIMARY KEY, user_id INTEGER REFERENCES auth.users (id))",
        "INSERT INTO auth.users VALUES (1, 'ann')",
        "INSERT INTO sessions VALUES (7, 1)",
        "CREATE VIEW auth_users AS SELECT * FROM auth.users",
        );

    # CREATE VIEW auth_users AS SELECT * FROM auth.users
    my $orm = DBIx::QuickORM->new(
        connect => sub { $db->connect },
        fks     => {sessions => {auth_users => [{user_id => 'id'}]}},
    );

    my $user = $orm->find(sessions => 7)->follow_fk('auth_users')->one;

    is($user->field('name'),                                'ann',          "follows the foreign key through a view");
    is([keys %{$orm->db_map->table_ref('sessions')->{fk}}], ['auth_users'], "the scan left out the foreign key itself");
}
if grep { $_->{family} eq 'PostgreSQL' } db_sets();

# The examples that show a difference run on every database.
my %AUTO_PK = (
    PostgreSQL => 'SERIAL PRIMARY KEY',
    MySQL      => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    MariaDB    => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    SQLite     => 'INTEGER PRIMARY KEY AUTOINCREMENT',
    DuckDB     => "INTEGER PRIMARY KEY DEFAULT nextval('users_seq')",
);

my %STATE  = (PostgreSQL => '23505',   MySQL => '23000',   MariaDB => '23000',   SQLite => 'S1000',   DuckDB => 'S1000');
my %NATIVE = (PostgreSQL => 7,         MySQL => 1062,      MariaDB => 1062,      SQLite => 2067,      DuckDB => 1);
my %QUOTED = (PostgreSQL => '"users"', MySQL => '`users`', MariaDB => '`users`', SQLite => '`users`', DuckDB => '"users"');

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my $mysql  = $family =~ m/^(?:MySQL|MariaDB)$/;

    # DuckDB sees only its own connection's writes, so the setup connection is closed before the ORM opens.
    my $setup = $db->connect;
    $setup->do("CREATE SEQUENCE users_seq") if $family eq 'DuckDB';
    $setup->do("CREATE TABLE users (id $AUTO_PK{$family}, name VARCHAR(40) NOT NULL, email VARCHAR(80) UNIQUE, prefs JSON)");

    $setup->disconnect;

    my $orm     = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $dialect = $orm->connection->dialect;
    is($dialect->name, $family, "the dialect is named for the server");
    my %version_sql  = (PostgreSQL => 'SHOW server_version', SQLite => 'SELECT sqlite_version()');
    my $version_text = $orm->connection->dbh->selectrow_array($version_sql{$family} // 'SELECT version()');
    is($dialect->server_version, $family eq 'PostgreSQL' ? $orm->connection->dbh->{pg_server_version} : version_of($version_text), "$family: the version number, from '$version_text'");

    # RETURNING
    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            email => 'ann@example.com',
        }
    );
    $ann->update({name => 'Ann B'});
    # every field, on every database
    my @have = sort keys %{$ann->row_data};
    # 'Ann B' everywhere, since a field the row lacks is fetched when read
    my $name = $ann->field('name');

    is(\@have, ['email', 'id', 'name', 'prefs'], "$family: what the row holds after an update");
    is($name,  'Ann B',                          "the field is there when read");

    # SAVEPOINTS
    my $nested = eval {
        $orm->txn(sub {
            # a savepoint. DuckDB and Exasol have none, so this croaks
            $orm->txn(sub { $orm->insert(users => {name => 'Bob'}) });
        });
        1;
    };

    if ($dialect->supports_savepoints) {
        isnt($family, 'DuckDB', "every database but DuckDB has savepoints");
        ok($nested,                                             "a nested transaction works");
        ok($orm->handle('users')->where({name => 'Bob'})->only, "and commits with the outer one");
    }
    else {
        is($family, 'DuckDB', "only DuckDB has none");
        ok(!$nested, "a nested transaction croaks");
        like($@, qr/The DuckDB dialect has no savepoints, so transactions cannot be nested/, "saying so");
    }

    # TIME ZONES: an offset, on the MySQL family
    if ($mysql) {
        my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

        my $maria = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            # MySQL and MariaDB without time zone tables (DuckDB takes names only)
            time_zone => '+05:30',
        );

        is($maria->connection->dbh->selectrow_array('SELECT @@session.time_zone'), '+05:30', "an offset sets the session zone");

        # Native probe: a named zone needs the server's time zone tables.
        my $tables = $orm->connection->dbh->selectrow_array('SELECT COUNT(*) FROM mysql.time_zone_name');
        my $named  = eval { DBIx::QuickORM->new(credentials => {dsn => $dsn, user => $user, pass => $pass}, time_zone => 'America/New_York')->connection; 1 };
        if ($tables) {
            ok($named, "a named zone works with the time zone tables loaded");
        }
        else {
            ok(!$named, "a named zone fails without the time zone tables");
            like($@, qr/Unknown or incorrect time zone/, "with the server's error");
        }

        # JSON on the MySQL family
        is([@{$orm->db_map->field(users => 'prefs')}{qw/db_type orm_type/}], ['json', 'DBIx::QuickORM::Type::JSON'], "$family: a JSON column gets the JSON type");

        # Driver probe: DBD::MariaDB returns a MySQL JSON value as UTF-8 bytes, which the dialect decodes.
        my $zoe = $orm->insert(users => {name => 'Zoe', prefs => {name => "Zo\x{eb}"}});
        $zoe->refresh;
        if ($family eq 'MySQL') {
            my $sth = $orm->connection->dbh->prepare("SELECT prefs FROM users WHERE name = 'Zoe'");
            $sth->execute;
            my ($native) = $sth->fetchrow_array;
            ok(!utf8::is_utf8($native) && $native =~ m/\xc3\xab/, "Native probe: MySQL's raw JSON is UTF-8 bytes");
        }
        like($zoe->raw_field('prefs'), qr/\x{eb}/, "$family: the raw JSON is characters");
        $zoe->delete;
    }

    # ERRORS
    my $ok = eval {
        $orm->insert(
            users => {
                name  => 'Dup',
                email => 'ann@example.com',    # already taken by Ann, in the RETURNING example above
            }
        );
        1;
    };
    my $err  = $@;
    my $kind = $err->kind;    # 'unique_violation' on every database but Exasol, which has no unique keys

    # '23505' on PostgreSQL, '23000' on MySQL and MariaDB, 'S1000' on SQLite and DuckDB
    my $state = $err->state;
    # 7 on PostgreSQL, 1062 on MySQL and MariaDB, 2067 on SQLite, 1 on DuckDB
    my $native = $err->native;

    ok(!$ok, "the duplicate fails");
    is($kind,   'unique_violation', "$family: the same kind everywhere");
    is($state,  $STATE{$family},    "$family: the database's SQLSTATE");
    is($native, $NATIVE{$family},   "$family: the driver's native code");

    # OFFSET without LIMIT
    my @offset_sql;
    my $offset_guard = on_execute { push @offset_sql => $_[0] };
    # ... LIMIT 9223372036854775807 OFFSET 1, or OFFSET 1 ROWS on Oracle, SQL Server, and Firebird
    my @rest = $orm->handle('users')->order_by('id')->offset(1)->all;
    undef $offset_guard;

    my @all = map { $_->field('name') } $orm->handle('users')->order_by('id')->all;
    is([map { $_->field('name') } @rest], [@all[1 .. $#all]], "$family: an offset alone skips the first row");
    like($offset_sql[0], qr/ LIMIT 9223372036854775807 OFFSET 1\z/, "$family: the ORM adds the largest LIMIT");

    # Temporary tables in transactions
    my @drops;
    my $drop_guard = on_execute { push @drops => $_[0] if $_[0] =~ m/^DROP/ };
    use DBIx::QuickORM::DSL ':temp';

    my $scratch = $orm->temp_table(sub { column 'n' => {db_type => 'integer'} });

    my $txn = $orm->txn;
    $scratch->drop;    # on MySQL and MariaDB the DROP waits for the commit
    $txn->rollback;

    my $live = $scratch->is_live;    # true wherever temp_table() works: the drop is undone
    undef $drop_guard;

    ok($live, "$family: the rollback undid the drop");
    is(scalar(@drops), $mysql ? 0 : 1, "$family: " . ($mysql ? 'no DROP was sent' : 'the DROP was sent and rolled back'));
    $scratch->drop;

    # Enums in temporary tables
    {
        my @create;
        my $create_guard = on_execute { push @create => $_[0] if $_[0] =~ m/^CREATE/ };
        my $moods        = $orm->temp_table(sub {
            column 'id'   => {db_type => 'integer', primary_key => 1};
            column 'mood' => sub { enum [qw/happy sad/] };
        });

        # PostgreSQL: "mood" text, ... CHECK ("mood" IN ('happy', 'sad'))
        $moods->handle->insert({id => 1, mood => 'sad'});

        # undef wherever temp_table() works (in strict mode on MySQL and MariaDB), since 'meh' is not one of the values
        my $ok = eval { $moods->handle->insert({id => 2, mood => 'meh'}); 1 };
        undef $create_guard;
        my $strict = !$mysql || $orm->connection->dbh->selectrow_array('SELECT @@session.sql_mode') =~ m/STRICT_(?:TRANS|ALL)_TABLES/;

        is(scalar(@create), 1, "$family: one CREATE, no type");
        if ($mysql) {
            like($create[0], qr/`mood` ENUM\('happy', 'sad'\)/, "$family: an inline ENUM");
        }
        else {
            my $mood = $family eq 'SQLite' ? '`mood`' : '"mood"';
            like($create[0], qr/$mood text, .*CHECK \($mood IN \('happy', 'sad'\)\)/, "$family: text with a CHECK");
        }
        if ($strict) {
            is($ok,                                             undef,   "$family: a value outside the enum is refused");
            is([map { $_->field('mood') } $moods->handle->all], ['sad'], "and never got in");
        }
        else {
            ok($ok, "$family: not in strict mode, a value outside the enum goes in");
            is([sort map { $_->field('mood') } $moods->handle->all], ['', 'sad'], "as an empty string");
        }
        $moods->drop;
    }

    # Native probe: DuckDB takes zone names only.
    if ($family eq 'DuckDB') {
        my $memory = sub { DBI->connect('dbi:DuckDB:dbname=:memory:', '', '', {RaiseError => 1}) };
        ok(!eval { DBIx::QuickORM->new(connect => $memory, time_zone => '+05:30')->connection; 1 }, "DuckDB: an offset time zone fails");
    }

    # Native probe: DuckDB matches quoted names without regard to case
    if ($family eq 'DuckDB') {
        ok(lives { $orm->handle(\'SELECT * FROM "USERS"')->all }, "DuckDB: a quoted name in another case still matches");
    }

    # SQL YOU WRITE
    my $q = $dialect->quote_identifier('users');
    is($q,                                                                                      $QUOTED{$family}, "$family: identifier quoting");
    is([map { $_->field('name') } $orm->handle(\"SELECT * FROM $q WHERE name = 'Ann B'")->all], ['Ann B'],        "the quoted name runs");
};

# DIALECT KEYS: no database needed.
{
    my %db_type = (
        postgresql => 'citext',
        any_mysql  => 'varchar(200)',
        any        => 'text',
    );

    my $pg      = DBIx::QuickORM::Dialect->for_name('postgresql')->pick_value(\%db_type);    # 'citext'
    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb')->pick_value(\%db_type);       # 'varchar(200)'
    my $sqlite  = DBIx::QuickORM::Dialect->for_name('sqlite')->pick_value(\%db_type);        # 'text'

    is($pg,      'citext',       "PostgreSQL uses its own key");
    is($mariadb, 'varchar(200)', "MariaDB uses any_mysql");
    is($sqlite,  'text',         "SQLite uses any");
}

# Enums in schema building and column types: no database needed.
{

    package My::Feelings;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        enum mood => [qw/happy sad/];

        table feelings => schema {
            column id    => sub { db_type 'integer'; primary_key };
            column mood  => sub { enum 'mood';       not_null };
            column level => sub { enum [qw/low high/] };
            column token => sub { type 'UUID' };
        };
    };

    package main;

    # CREATE TYPE "mood" AS ENUM ('happy', 'sad') before the tables,
    # CREATE TYPE "feelings_enum_1" AS ENUM ('low', 'high') just before feelings,
    # then "mood" "mood" NOT NULL and "level" "feelings_enum_1" (DuckDB the same)
    my $pg = My::Feelings->build_sql(dialect => 'postgresql', pretty => 1);

    # no type: `mood` ENUM('happy', 'sad') NOT NULL and `level` ENUM('low', 'high')
    my $mysql = My::Feelings->build_sql(dialect => 'mysql', pretty => 1);

    # `mood` text NOT NULL and `level` text, with
    # CHECK (`mood` IN ('happy', 'sad')) and CHECK (`level` IN ('low', 'high'))
    my $sqlite = My::Feelings->build_sql(dialect => 'sqlite', pretty => 1);

    my $pg_sql = <<'    SQL' =~ s/^    //gmr;
    CREATE TYPE "mood" AS ENUM ('happy', 'sad');

    CREATE TYPE "feelings_enum_1" AS ENUM ('low', 'high');

    CREATE TABLE "feelings" (
        "id"       integer,

        "mood"     "mood"               NOT NULL,
        "level"    "feelings_enum_1",
        "token"    uuid,

        PRIMARY KEY ("id")
    );
    SQL

    my $mysql_sql = <<'    SQL' =~ s/^    //gmr;
    CREATE TABLE `feelings` (
        `id`       integer,

        `mood`     ENUM('happy', 'sad')    NOT NULL,
        `level`    ENUM('low', 'high'),
        `token`    binary(16),

        PRIMARY KEY (`id`)
    );
    SQL

    is($pg,    $pg_sql,    "PostgreSQL: the named enum's type first, the column's own just before its table");
    is($mysql, $mysql_sql, "MySQL: each column holds its enum's values");
    like($sqlite, qr/`mood`\s+text\s+NOT NULL,\n\s+`level`\s+text,.*CHECK \(`mood` IN \('happy', 'sad'\)\),\n\s+CHECK \(`level` IN \('low', 'high'\)\)/s, "SQLite: text with a check");
    is(scalar(My::Feelings->build_sql(dialect => 'duckdb', pretty => 1)), $pg_sql, "DuckDB: the same types as PostgreSQL");

    # COLUMN TYPES
    # `token` uuid
    my $new = My::Feelings->build_sql(dialect => 'mariadb');

    # `token` binary(16), because MariaDB 10.6 has no uuid type
    my $old = My::Feelings->build_sql(dialect => 'mariadb', version => '10.6');

    like($new, qr/`token` uuid/,         "the newest MariaDB has uuid");
    like($old, qr/`token` binary\(16\)/, "MariaDB 10.6 does not");
}

# Adding column types
{
    use DBIx::QuickORM::Dialect::MySQL;
    DBIx::QuickORM::Dialect::MySQL->append_type_info(common_map => {text_uuid => 'varchar(36)'});

    package My::Type::TextUUID;
    use parent 'DBIx::QuickORM::Type::UUID';

    sub db_type_map {
        my $class = shift;
        return {%{$class->SUPER::db_type_map}, common_names => ['text_uuid', 'uuid']};
    }

    1;

    package main;

    require DBIx::QuickORM::Process::TypeMapper;
    my %got;
    for my $name (qw/mysql mariadb postgresql/) {
        my $mapper = DBIx::QuickORM::Process::TypeMapper->new(dialect => DBIx::QuickORM::Dialect->for_name($name));
        $got{$name} = [map { $mapper->db_type_for({name => 'c', type => $_}) } 'My::Type::TextUUID', 'DBIx::QuickORM::Type::UUID'];
    }
    is(\%got, {mysql => ['varchar(36)', 'binary(16)'], mariadb => ['varchar(36)', 'uuid'], postgresql => ['uuid', 'uuid']}, "Only the subclass uses the added column type");
}

# Numbers on SQLite: MySQL has no CAST(? AS INTEGER), so the example runs on SQLite alone.
unless (DBIx::QuickORM::Test::SQLite::too_old()) {
    my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1});
    $dbh->do('CREATE TABLE posts (id INTEGER PRIMARY KEY, views INTEGER, price DECIMAL(10,2), created TEXT)');
    $dbh->do("INSERT INTO posts (id, views, price, created) VALUES (1, 1, 3.5, '2025-01-02'), (2, 5, 4, '2026-01-02'), (3, 10, 5, '2026-05-06')");
    $dbh->do('CREATE VIEW doubles AS SELECT id, views * 2 AS total FROM posts');
    $dbh->do('CREATE VIEW cast_doubles AS SELECT id, CAST(views * 2 AS INTEGER) AS total FROM posts');
    my $orm = DBIx::QuickORM->new(dbh => $dbh);

    use DBIx::QuickORM::Value qw/sql/;

    my $posts = $orm->handle('posts');

    my @low  = $posts->where({views => {'<' => 8}})->all;                       # a field needs no cast
    my @half = $posts->where(sql('views * 2 < CAST(? AS INTEGER)', 8))->all;    # an expression needs a cast
    my @same = $posts->where(sql('views * 2 < 8'))->all;                        # or write the number in the SQL

    my $ids = sub { [sort map { $_->field('id') } @_] };
    is($ids->(@low),  [1, 2], "a field compares with a bound number");
    is($ids->(@half), [1],    "so does an expression with a cast");
    is($ids->(@same), [1],    "and an expression with the number in the SQL");

    # Native probes: what SQLite does with a number bound as text.
    my $match = sub { $ids->($orm->handle($_[1] // 'posts')->where($_[0])->all) };
    is($match->(sql("views * 2 $_ ?", 10)), [1, 2, 3], "without the cast, $_ matches every row") for '<', '<=', '!=';
    is($match->(sql("views * 2 $_ ?", 10)), [],        "without the cast, $_ matches no row") for '=', '>', '>=';
    is($match->(sql('views * 2 IN (?, ?)', 2, 10)), [], "neither does IN");
    my @groups = $orm->handle('posts')->group_by('id')->having(sql('COUNT(*) < ?', 1))->all;
    is(scalar(@groups), 3, "having() matches every group");
    my $counts = $orm->handle('posts')->group_by('id')->fields({id => 'id', posts => [count => '*'], low => [min => 'views']});
    is($ids->($counts->having({posts => {'>' => 0}, low => {'<' => 8}})->all), [1, 2], "but the ORM casts the aggregate of a field spec");

    is($match->({total => {'<' => 8}}, 'doubles'), [1, 2, 3], "a column computed by a view has no type");
    is($match->({total => {'<' => $_}}, 'doubles'), [1], "so it needs the number in the SQL, or a cast") for \'8', sql('CAST(? AS INTEGER)', 8);
    is($match->({total => {'<' => 8}}, 'cast_doubles'), [1], "or a cast in the view");
    is($match->({total => {'<' => 8}}, \'SELECT id, views * 2 AS total FROM posts'), [1, 2, 3], "the same is true for an SQL query");
    is($match->({total => {'<' => 8}}, \'SELECT id, CAST(views * 2 AS INTEGER) AS total FROM posts'), [1], "and its cast");
    is($match->(sql('price * 2 < CAST(? AS INTEGER)', 7.5)), [],  "a cast to an integer cuts off the fraction");
    is($match->(sql('price * 2 < CAST(? AS NUMERIC)', 7.5)), [1], "a cast to NUMERIC keeps it");
    is($match->(sql("strftime('%Y', created) = ?", 2026)), [2, 3], "text needs no cast");
    is($match->(sql('views * 2 < ? + 0', 8)), [1], "and ? + 0 is a number");
    is($orm->handle('posts')->where(sql('views * 2 < ?', 8))->delete, 3, "a delete without the cast removes every row");
}

# OTHER DATABASES
{
    require DBI;
    my $connect = sub {
        my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1});
        $dbh->do('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)');
        return $dbh;
    };

    use DBIx::QuickORM::Dialect::Generic;

    my $orm = DBIx::QuickORM->new(
        connect => $connect,
        dialect => DBIx::QuickORM::Dialect::Generic->new(
            limit    => 'fetch',
            datetime => 'DateTime::Format::Pg',
        ),
    );

    is($orm->connection->dialect->name, 'Generic', "The dialect given is used");
}

done_testing;
