# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Value qw/sql/;

my %D = map { ($_ => DBIx::QuickORM::Dialect->for_name($_)) } qw/postgresql mysql mariadb sqlite duckdb/;

subtest for_name => sub {
    isa_ok($D{postgresql},                              ['DBIx::QuickORM::Dialect::PostgreSQL'], "A dialect by name");
    isa_ok($D{mariadb},                                 ['DBIx::QuickORM::Dialect::MariaDB'],    "MariaDB has its own");
    isa_ok(DBIx::QuickORM::Dialect->for_name('SQLite'), ['DBIx::QuickORM::Dialect::SQLite'],     "in any case");
    is($D{sqlite}->server_version, DBIx::QuickORM::Dialect::NEWEST_VERSION(), "No version assumes the newest server");

    is(DBIx::QuickORM::Dialect->for_name('mysql',      '8.0.36')->server_version, 8_000_036,  "A version string becomes the number");
    is(DBIx::QuickORM::Dialect->for_name('postgresql', '17.4')->server_version,   170004,     "PostgreSQL numbers its own way");
    is(DBIx::QuickORM::Dialect->for_name('postgresql', '9.6.3')->server_version,  90603,      "including before 10");
    is(DBIx::QuickORM::Dialect->for_name('mariadb',    '10')->server_version,     10_000_000, "Missing parts are 0");

    like(dies { DBIx::QuickORM::Dialect->for_name('oracle') },                                                                                                               qr/Unknown dialect 'oracle'\. Use one of: duckdb, mariadb, mysql, postgresql, sqlite/, "An unknown name croaks");
    like(dies { DBIx::QuickORM::Dialect->for_name('mysql', 'new') },                                                                                                         qr/Cannot read the version 'new'/,                                                "as does an unreadable version");
    like(dies { DBIx::QuickORM::Dialect::PostgreSQL->new(server_version => DBIx::QuickORM::Dialect->for_name('postgresql', '9.6')->server_version)->identity_sql('t', {}) }, qr/Identity columns need PostgreSQL 10/,                                          "Versions gate features offline too");
};

subtest quote_literal => sub {
    is($D{postgresql}->quote_literal("it's \\ x"),           q{'it''s \\ x'},               "Single quotes double");
    is($D{sqlite}->quote_literal(undef),                     'NULL',                        "undef is NULL");
    is($D{mysql}->quote_literal(qq{a\0b\nc\rd\\e'f"g\x1ah}), q{'a\0b\nc\rd\\\\e\'f\"g\Zh'}, "MySQL escapes as mysql_real_escape_string does");
    is($D{mariadb}->quote_literal("a\\b"),                   q{'a\\\\b'},                   "as does MariaDB");
    is($D{mysql}->quote_literal("caf\x{e9} \x{263a}"),       "'caf\x{e9} \x{263a}'",        "Other characters pass through");
};

subtest dialect_values => sub {
    is($D{postgresql}->pick_value('x'),                              'x',   "A plain value as given");
    is($D{mariadb}->pick_value({any_mysql => 'm'}),                  'm',   "MariaDB reads any_mysql");
    is($D{mariadb}->pick_value({mysql => 'm'}),                      undef, "but not mysql, which is MySQL's alone");
    is($D{mariadb}->pick_value({any_mysql => 'm', mariadb => 'mb'}), 'mb',  "and prefers its own");
    is($D{sqlite}->pick_value({mysql => 'm', any => 'a'}),           'a',   "any is the fallback");
    is($D{sqlite}->pick_value({mysql => 'm'}),                       undef, "undef when none fits");

    is([$D{sqlite}->pick_entry({sqlite => undef, any => 'a'})], [1, undef], "pick_entry() finds an undef entry");
    is([$D{sqlite}->pick_entry({mysql  => 'm'})],               [],         "and nothing when none fits");

    is([DBIx::QuickORM::Dialect->dialect_keys], [qw/postgresql mysql mariadb sqlite duckdb any_mysql any/], "The dialect keys");
    is(
        [DBIx::QuickORM::Dialect->dialect_pairs('t', [postgresql => 'a', after => 1, any => undef], options => ['after'])],
        [{postgresql => 'a', any => undef}, {after => 1}],
        "dialect_pairs() splits pairs from options"
    );
    like(dies { DBIx::QuickORM::Dialect->dialect_pairs('t', ['x']) }, qr/t takes dialect => \$sql pairs/, "pairs only");
    like(dies { DBIx::QuickORM::Dialect->dialect_pairs('t', [oracle => 'x']) },             qr/t got 'oracle', which is not a dialect \(postgresql, mysql, mariadb, sqlite, duckdb, any_mysql, any\) at /, "a known dialect key only");
    like(dies { DBIx::QuickORM::Dialect->dialect_pairs('t', [any    => 'a', any => 'b']) }, qr/t gives 'any' twice/,                                                                                       "each key once");
    like(
        dies {
            DBIx::QuickORM::Dialect->dialect_pairs('t', [any => sub { }])
        },
        qr/the 'any' entry must be SQL/,
        "code only when allowed"
    );
    ok(DBIx::QuickORM::Dialect->dialect_pairs('t', [any => sub { }], code => 1), "and allowed when asked");
};

subtest default_precision => sub {
    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my $col   = sub { $mysql->_column_sql('t', {name => 'at', @_}, {}) };
    is($col->(db_type => 'datetime(6)', default => \'CURRENT_TIMESTAMP'),                                                                                '`at` datetime(6) DEFAULT CURRENT_TIMESTAMP(6)', "MySQL gives a CURRENT_TIMESTAMP default its column's precision");
    is($col->(db_type => 'timestamp(3)', default => \'now()'),                                                                                           '`at` timestamp(3) DEFAULT NOW(3)',              "and NOW()");
    is($col->(db_type => 'datetime', default => \'CURRENT_TIMESTAMP'),                                                                                   '`at` datetime DEFAULT CURRENT_TIMESTAMP',       "a column with no precision keeps it as given");
    is($col->(db_type => 'datetime(6)', default => \'CURRENT_TIMESTAMP(6)'),                                                                             '`at` datetime(6) DEFAULT CURRENT_TIMESTAMP(6)', "and so does a default with its own");
    is(DBIx::QuickORM::Dialect->for_name('mariadb')->_column_sql('t', {name => 'at', db_type => 'datetime(6)', default => \'CURRENT_TIMESTAMP'}, {}),    '`at` datetime(6) DEFAULT CURRENT_TIMESTAMP(6)', "MariaDB too");
    is(DBIx::QuickORM::Dialect->for_name('postgresql')->_column_sql('t', {name => 'at', db_type => 'timestamptz', default => \'CURRENT_TIMESTAMP'}, {}), '"at" timestamptz DEFAULT CURRENT_TIMESTAMP',    "Other databases keep it as given");
};

subtest create_table => sub {
    my $spec = {
        columns => [
            {name => 'id',   db_type => 'integer', primary_key => 1},
            {name => 'name', db_type => 'text',    not_null    => 1, collate => 'C', check => \'length(name) > 0'},
            {name => 'n',    db_type => 'integer', check       => sql('n > ?', 5)},
            {name => 'org',  db_type => 'integer'},
            {name => 'note', sql     => \'text NOT NULL'},
        ],
        pk      => ['id'],
        uniques => [{columns => ['name', 'org']}, {columns => ['n'],      name => 'one_n'}],
        checks  => [{sql     => \'n < 100'},      {sql     => \'org > 0', name => 'pos_org'}],
    };
    my $fks = [{columns => ['org'], table => 'orgs', their_columns => ['id'], on_delete => 'Cascade', on_update => 'set null'}, {columns => ['n', 'org'], table => 'p', their_columns => ['a', 'b'], name => 'np'}];

    is(
        [$D{postgresql}->create_table_sql('t', $spec, foreign_keys => $fks)],
        [q{CREATE TABLE "t" ("id" integer, "name" text COLLATE "C" NOT NULL CHECK (length(name) > 0), "n" integer CHECK (n > '5'), "org" integer, "note" text NOT NULL, PRIMARY KEY ("id"), UNIQUE ("name", "org"), CONSTRAINT "one_n" UNIQUE ("n"), CHECK (n < 100), CONSTRAINT "pos_org" CHECK (org > 0), FOREIGN KEY ("org") REFERENCES "orgs" ("id") ON DELETE CASCADE ON UPDATE SET NULL, CONSTRAINT "np" FOREIGN KEY ("n", "org") REFERENCES "p" ("a", "b"))}],
        "PostgreSQL: an ordinary table with constraints and real foreign keys, the collation quoted, a column given as SQL after its name",
    );
    like(
        [$D{mysql}->create_table_sql('t', $spec)]->[0],
        qr/^CREATE TABLE `t` \(`id` integer, `name` text COLLATE C NOT NULL/,
        "MySQL writes the collation as a bare name",
    );
    like(dies { $D{sqlite}->create_table_sql('t', $spec, foreign_keys => [{%{$fks->[0]}, on_delete => 'explode'}]) }, qr/'explode' is not a foreign key action\. Use one of: 'cascade', 'no action', 'restrict', 'set default', 'set null'/, "An unknown action croaks");
};

subtest duckdb => sub {
    my $spec = {columns => [{name => 'id', db_type => 'integer', identity => 1, primary_key => 1}], pk => ['id']};
    is(
        [$D{duckdb}->create_table_sql('t', $spec)],
        [q{CREATE SEQUENCE "t_id_seq_0dccdc9e"}, q{CREATE TABLE "t" ("id" integer DEFAULT nextval('t_id_seq_0dccdc9e'), PRIMARY KEY ("id"))}],
        "DuckDB: an identity on an ordinary table makes an ordinary sequence",
    );
    like(dies { $D{duckdb}->create_table_sql('t', {columns => [{name => 'o', db_type => 'integer'}]}, foreign_keys => [{columns => ['o'], table => 'x', their_columns => ['id'], on_delete => 'cascade'}]) }, qr/DuckDB has no foreign key actions/, "DuckDB has no foreign key actions");
};

subtest pretty => sub {
    my $spec = {columns => [{name => 'id', db_type => 'integer'}, {name => 'n', db_type => 'text', not_null => 1}], pk => ['id'], indexes => [{columns => ['n']}]};
    is(
        [$D{postgresql}->create_table_sql('t', $spec, pretty => 1)],
        [qq{CREATE TABLE "t" (\n    "id"    integer,\n\n    "n"     text       NOT NULL,\n\n    PRIMARY KEY ("id")\n)}, q{CREATE INDEX "t_idx_1" ON "t" ("n")}],
        "pretty aligns the columns, sets the leading key apart, and puts the constraints after a blank line"
    );
};

subtest table_options => sub {
    my $spec = {
        columns       => [{name => 'id', db_type => 'integer'}],
        pk            => ['id'],
        indexes       => [{columns   => ['id']}],
        table_options => [{any_mysql => 'ROW_FORMAT=COMPRESSED', postgresql => undef, any => "WITHOUT ROWID;\n"}, {mysql => \' ENGINE=InnoDB'}, {duckdb => 'X'}],
    };
    is([$D{mysql}->create_table_sql('t', $spec)]->[0],   'CREATE TABLE `t` (`id` integer, PRIMARY KEY (`id`), INDEX `t_idx_1` (`id`)) ROW_FORMAT=COMPRESSED ENGINE=InnoDB', "Each entry's SQL for the dialect follows the parenthesis, in order, trimmed");
    is([$D{mariadb}->create_table_sql('t', $spec)]->[0], 'CREATE TABLE `t` (`id` integer, PRIMARY KEY (`id`), INDEX `t_idx_1` (`id`)) ROW_FORMAT=COMPRESSED',               "an entry for another dialect is skipped");
    is([$D{postgresql}->create_table_sql('t', $spec)],   [q{CREATE TABLE "t" ("id" integer, PRIMARY KEY ("id"))}, q{CREATE INDEX "t_idx_1" ON "t" ("id")}],                 "If the entry is undef, nothing is added, and the index follows the table");
    is([$D{sqlite}->create_table_sql('t', $spec)]->[0],  'CREATE TABLE "t" ("id" integer, PRIMARY KEY ("id")) WITHOUT ROWID',                                               "any covers the rest");
    is(
        [$D{mysql}->create_table_sql('t', $spec, pretty => 1)]->[0],
        qq{CREATE TABLE `t` (\n    `id`    integer,\n\n    PRIMARY KEY (`id`),\n    INDEX `t_idx_1` (`id`)\n) ROW_FORMAT=COMPRESSED ENGINE=InnoDB},
        "pretty puts them after the closing parenthesis too",
    );
    is([$D{mariadb}->create_table_sql('t', {%$spec, indexes => []}, temp => 1)]->[0],         'CREATE TEMPORARY TABLE `t` (`id` integer, PRIMARY KEY (`id`)) ROW_FORMAT=COMPRESSED', "A temporary table gets them too");
    is([$D{duckdb}->create_table_sql('t', {%$spec, table_options => [{duckdb => ''}]})]->[0], 'CREATE TABLE "t" ("id" integer, PRIMARY KEY ("id"))',                                 "If the entry is empty, nothing is added");
};

subtest pretty_layout => sub {
    my $spec = {
        columns => [
            {name => 'id',     db_type => 'integer', identity => 1},
            {name => 'org_id', db_type => 'integer', not_null => 1},
            {name => 'role',   db_type => 'text',    default  => 'member', not_null => 1, unique => 1},
            {name => 'note',   sql     => \q{text COLLATE "C" NOT NULL}},
            {name => 'level',  db_type => 'integer', check => \'level > 0'},
        ],
        pk     => ['id'],
        checks => [{sql => \'level < 100'}],
    };
    my ($sql) = $D{postgresql}->create_table_sql('u', $spec, pretty => 1);
    is(
        $sql,
        join(
            "\n",
            'CREATE TABLE "u" (',
            '    "id"        integer    GENERATED BY DEFAULT AS IDENTITY,',
            '',
            '    "org_id"    integer                        NOT NULL,',
            q{    "role"      text       DEFAULT 'member'    NOT NULL    UNIQUE,},
            q{    "note"      text COLLATE "C" NOT NULL,},
            '    "level"     integer                                    CHECK (level > 0),',
            '',
            '    PRIMARY KEY ("id"),',
            '    CHECK (level < 100)',
            ')'
        ),
        "Columns line up per table, the leading key set apart, a column given as SQL aligned by name only, its SQL in the type position without widening it"
    );

    my ($plain) = $D{postgresql}->create_table_sql('p', {columns => [{name => 'a', db_type => 'integer', not_null => 1}, {name => 'bb', db_type => 'text'}], pk => undef}, pretty => 1);
    is($plain, qq{CREATE TABLE "p" (\n    "a"     integer    NOT NULL,\n    "bb"    text\n)}, "A column no row uses takes no room, and no key means no blank line");

    my ($long) = $D{postgresql}->create_table_sql('l', {columns => [{name => 'a', db_type => 'integer'}, {name => 'long_name', sql => \'text'}], pk => undef}, pretty => 1);
    is($long, qq{CREATE TABLE "l" (\n    "a"            integer,\n    "long_name"    text\n)}, "A column given as SQL takes part in the name width");
};

subtest indexes => sub {
    my $spec = {
        columns => [
            {name => 'id', db_type => 'integer'},
            {name => 'c',  db_type => 'integer', indexed => 1},
            {name => 'g',  db_type => 'text',    indexed => {postgresql => {using => \'gin (g gin_trgm_ops)'}, any_mysql => {using => \'BTREE (g(10))'}, sqlite => undef}},
        ],
        pk      => ['id'],
        indexes => [
            {columns => ['c', 'g']},
            {columns => ['g'], name => 'g_raw', dialect => {postgresql => \'CREATE INDEX g_raw ON t (lower(g));', any => undef}},
        ],
    };
    is(
        [$D{postgresql}->create_table_sql('t', $spec)],
        [
            'CREATE TABLE "t" ("id" integer, "c" integer, "g" text, PRIMARY KEY ("id"))',
            'CREATE INDEX "t_c_idx" ON "t" ("c")',
            'CREATE INDEX "t_g_idx" ON "t" USING gin (g gin_trgm_ops)',
            'CREATE INDEX "t_idx_1" ON "t" ("c", "g")',
            'CREATE INDEX g_raw ON t (lower(g))',
        ],
        "PostgreSQL: column indexes named for the column, using SQL as the whole tail, a full statement as given"
    );
    is(
        [$D{mysql}->create_table_sql('t', $spec)],
        ['CREATE TABLE `t` (`id` integer, `c` integer, `g` text, PRIMARY KEY (`id`), INDEX `t_c_idx` (`c`), INDEX `t_g_idx` USING BTREE (g(10)), INDEX `t_idx_1` (`c`, `g`))'],
        "MySQL: the indexes inside the table, using SQL there too, the undef entry skipping the raw one"
    );
    is(
        [$D{sqlite}->create_table_sql('t', $spec)],
        ['CREATE TABLE "t" ("id" integer, "c" integer, "g" text, PRIMARY KEY ("id"))', 'CREATE INDEX "t_c_idx" ON "t" ("c")', 'CREATE INDEX "t_idx_1" ON "t" ("c", "g")'],
        "SQLite: undef skips, a missing entry is a plain index"
    );
    is([$D{mysql}->create_table_sql('t', {columns => [{name => 'g', db_type => 'text', indexed => {mysql => \'CREATE INDEX z ON t (g(5))'}}]})], ['CREATE TABLE `t` (`g` text)', 'CREATE INDEX z ON t (g(5))'], "MySQL writes a full statement after the table");
    like(dies { $D{postgresql}->create_table_sql('t', $spec, temp => 1) }, qr/An index of the table 't' gives the PostgreSQL dialect the index's SQL, which a temporary table cannot take/, "Temporary tables refuse full statements");
};

subtest add_foreign_key => sub {
    my $fk = {columns => ['a'], table => 'o', their_columns => ['id'], on_delete => 'restrict'};
    is($D{postgresql}->add_foreign_key_sql('t', $fk), q{ALTER TABLE "t" ADD FOREIGN KEY ("a") REFERENCES "o" ("id") ON DELETE RESTRICT}, "A key added later");
    like(dies { $D{sqlite}->add_foreign_key_sql('t', $fk) }, qr/SQLite cannot add a foreign key to an existing table/, "not on SQLite");
    like(dies { $D{duckdb}->add_foreign_key_sql('t', $fk) }, qr/DuckDB cannot add a foreign key to an existing table/, "nor DuckDB");
};

subtest views => sub {
    is($D{mysql}->create_view_sql('v', 'SELECT 1'),             'CREATE VIEW `v` AS SELECT 1',           "An ordinary view, even where there are no temporary ones");
    is($D{sqlite}->create_view_sql('v', 'SELECT 1', temp => 1), 'CREATE TEMPORARY VIEW "v" AS SELECT 1', "and a temporary one");
};

subtest orm_level => sub {
    is($D{postgresql}->setting_sql(search_path => 'app'),   q{SET search_path = 'app'},       "A setting, quoted");
    is($D{mysql}->setting_sql(max_heap_table_size => 1024), 'SET max_heap_table_size = 1024', "a number as is");
    is($D{sqlite}->setting_sql(foreign_keys => 1),          'PRAGMA foreign_keys = 1',        "SQLite's settings are pragmas");

    is([$D{postgresql}->extension_sql('pgcrypto')], ['CREATE EXTENSION IF NOT EXISTS "pgcrypto"'], "PostgreSQL adds an extension unless it is there");
    is([$D{duckdb}->extension_sql('json')],         ['INSTALL "json"', 'LOAD "json"'],             "DuckDB installs and loads it");
    like(dies { $D{$_}->extension_sql('x') }, qr/dialect has no extensions/, "$_ has none") for qw/mysql mariadb sqlite/;

    is([$D{postgresql}->create_enum_sql(mood => ["happy", "it's"])], [q{CREATE TYPE "mood" AS ENUM ('happy', 'it''s')}], "PostgreSQL creates an enum type");
    is([$D{duckdb}->create_enum_sql(mood => ['a'])],                 [q{CREATE TYPE "mood" AS ENUM ('a')}],              "as does DuckDB");
    is([$D{$_}->create_enum_sql(mood => ['a'])],                     [],                                                 "$_ creates none") for qw/mysql mariadb sqlite/;

    is([$D{postgresql}->enum_column('m', 'mood', ['a', 'b'])], ['"mood"',          undef],                "An enum column of the named type");
    is([$D{mariadb}->enum_column('m', 'mood', ['a', 'b'])],    [q{ENUM('a', 'b')}, undef],                "an inline ENUM on the MySQL family");
    is([$D{sqlite}->enum_column('m', 'mood', ['a', 'b'])],     ['text',            q{"m" IN ('a', 'b')}], "text and a check on SQLite");

    is([$D{$_}->enum_column('m', 'mood', ['a', 'b'], temp => 1)], ['text',            q{"m" IN ('a', 'b')}], "$_: a temporary table's enum column is text and a check, since a type would outlive the table") for qw/postgresql duckdb sqlite/;
    is([$D{$_}->enum_column('m', 'mood', ['a', 'b'], temp => 1)], [q{ENUM('a', 'b')}, undef],                "$_: an inline ENUM, temporary or not")                                                          for qw/mysql mariadb/;
    is([DBIx::QuickORM::Dialect->enum_column('m', 'mood', ['a'], temp => 1)], ['text',   q{"m" IN ('a')}], "The base dialect does the same");
    is([$D{duckdb}->enum_column('m', 'mood', ['a'])],                         ['"mood"', undef],           "DuckDB has the named type otherwise");
};

subtest column_type => sub {
    is($D{sqlite}->column_type({name => 'n', db_type => {postgresql => 'text', any => 'blob'}}), 'blob', "A column's db_type, picked for the dialect");
    like(dies { $D{sqlite}->column_type({name => 'n', db_type => {postgresql => 'text'}}) }, qr/The column 'n' has no type for SQLite\. Give it a 'db_type'/, "croaks when none fits and no type gives one");
};

subtest rowid_alias => sub {
    my $spec = {columns => [{name => 'id', db_type => 'INTEGER'}, {name => 'b', db_type => 'bigint'}], pk => ['id']};
    is($D{sqlite}->rowid_alias($spec),                       'id',  "SQLite's single integer key is the row id");
    is($D{sqlite}->rowid_alias({%$spec, pk => ['b']}),       undef, "not a bigint one");
    is($D{sqlite}->rowid_alias({%$spec, pk => ['id', 'b']}), undef, "nor a compound one");
    is($D{postgresql}->rowid_alias($spec),                   undef, "Other databases have none");
};

done_testing;
