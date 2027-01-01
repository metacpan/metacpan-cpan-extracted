# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;
use DBIx::QuickORM::Test::StubConn;

use DBI;
use Scalar::Util qw/weaken/;
use DBIx::QuickORM::Dialect;

my $D = 'DBIx::QuickORM::Dialect';

subtest for_dbh => sub {
    my $dbh     = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    my $dialect = $D->for_dbh($dbh);
    is(ref($dialect), 'DBIx::QuickORM::Dialect::SQLite', "The driver picks the dialect, an object");
    my ($major, $minor, $patch) = split m/\./ => $dbh->selectrow_array('SELECT sqlite_version()');
    is($dialect->server_version,      $major * 1_000_000 + $minor * 1_000 + $patch, "holding the server's version");
    is($D->for_dbh($dbh)->quote_char, '`',                                          "Each call gives a new object, which answers like the class");
    my $err = dies { $D->for_dbh(DBI->connect('dbi:NullP:', '', '', {RaiseError => 1})) };
    like($err, qr/^Unsupported database driver 'DBD::NullP'\. Supported drivers are: DBD::\w+(?:, DBD::\w+)*\. To use this database, pass a dialect of your own, or try DBIx::QuickORM::Dialect::Generic at /, "An unsupported driver croaks, naming the supported ones");
    my @drivers = split m/, / => ($err =~ m/are: (.*?)\. /)[0];
    is(\@drivers, [sort @drivers],                                                         "sorted");
    is(\@drivers, bag { item $_ for qw/DBD::MariaDB DBD::ODBC DBD::Pg DBD::SQLite/; etc }, "including the core ones");

    my $odbc = sub {
        my ($dbms) = @_;
        mock {} => (add => [get_info => sub { $_[1] == 17 ? $dbms : undef }]);
    };
    is($D->_odbc_dialect($odbc->('Microsoft SQL Server')), 'DBIx::QuickORM::Dialect::SQLServer', "A DBD::ODBC handle takes its dialect from the database's name");
    is($D->_odbc_dialect($odbc->('EXASolution')),          'DBIx::QuickORM::Dialect::Exasol',    "for Exasol too");
    like(
        dies { $D->_odbc_dialect($odbc->('No Such DB')) },
        qr/^DBD::ODBC reaches 'No Such DB', which QuickORM does not support\. Through DBD::ODBC it supports: [^\n]*\bMicrosoft SQL Server\b[^\n]* at /,
        "Any other database croaks, naming the supported ones",
    );
};

subtest defaults => sub {
    is($D->name,                                                                                                               'Dialect',                                                         "The name is the last part of the class");
    is($D->new->name,                                                                                                          'Dialect',                                                         "on an object too");
    is($D->dialect_for_dbh(undef),                                                                                             $D,                                                                "A dialect is its own choice by default");
    is($D->quote_char,                                                                                                         '"',                                                               "Double quotes");
    is($D->quote_identifier('users'),                                                                                          '"users"',                                                         "Quotes an identifier");
    is($D->quote_identifier('we"ird'),                                                                                         '"we""ird"',                                                       "Doubles a quote inside it");
    is($D->quote_identifier('0'),                                                                                              '"0"',                                                             "A name of 0 works");
    is([map { $D->$_ } qw/supports_savepoints supports_returning_insert supports_returning_update supports_returning_delete/], [1, 0, 0, 0],                                                      "Savepoints, and no RETURNING without the role");
    is([$D->savepoint_sql('s'), $D->release_savepoint_sql('s'), $D->rollback_to_savepoint_sql('s')],                           ['SAVEPOINT s', 'RELEASE SAVEPOINT s', 'ROLLBACK TO SAVEPOINT s'], "Savepoint statements");
    is($D->supports_second_connection(undef),                                                                                  1,                                                                 "A second connection reaches the same data by default");
    is($D->bind_limit,                                                                                                         999,                                                               "The lowest bind limit");
    is($D->byte_limit,                                                                                                         undef,                                                             "No byte limit");
    like(dies { $D->datetime_format }, qr/must provide datetime_format\(\), which every dialect needs/, "A dialect must name its date formatters");
};

subtest text_columns => sub {
    my $sth = {NAME => [qw/id name data/]};
    is([$D->text_columns($sth, {data => {affinity => 'binary'}})], [], "None while text_from_db is the base one");

    {

        package My::Decoding;
        our @ISA = ('DBIx::QuickORM::Dialect');
        sub text_from_db { }
    }
    is([My::Decoding->text_columns($sth, {data => {affinity => 'binary'}})], [0, 1], "Every non-binary column when a dialect decodes text");
};

{

    package My::Text;
    use overload '""' => sub { "ob\xe9" }, fallback => 1;
}

subtest text_to_db => sub {
    my @values = ("caf\xe9", 'plain', undef, [1], bless({}, 'My::Text'));
    $D->text_to_db(@values);
    is(\@values,                                             ["caf\x{e9}", 'plain', undef, [1], "ob\x{e9}"], "The characters stay the same");
    is([map { utf8::is_utf8($_) ? 1 : 0 } @values[0, 1, 4]], [1, 0, 1],                                      "Text outside ASCII is upgraded");
    is(ref($values[4]),                                      '',                                             "An object that overloads the string operator is replaced by its string");

    my @kept = grep {
        my $text = "caf\xe9";
        $D->for_name($_)->text_to_db($text);
        !utf8::is_utf8($text);
    } qw/duckdb exasol firebird mariadb mysql oracle postgresql sqlite sqlserver/;
    is(\@kept, [qw/mariadb mysql postgresql sqlite/], "A dialect whose driver sends characters does not upgrade it");
};

subtest root_transactions => sub {
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    $D->begin_root($conn);
    $D->commit_root($conn);
    $D->begin_root($conn);
    $D->rollback_root($conn);
    is($conn->log, ['BEGIN (AutoCommit 1)', 'COMMIT (AutoCommit 1)', 'BEGIN (AutoCommit 1)', 'ROLLBACK (AutoCommit 1)'], "A root transaction is opened and ended with SQL");

    $conn->fail->{COMMIT} = 1;
    is(dies { $D->commit_root($conn) }, "COMMIT refused\n", "A failed COMMIT dies with its error");

    like(dies { $D->check_isolation('SERIALIZABLE') }, qr/^The Dialect dialect cannot set a transaction isolation level, and was given 'serializable'\. Use 'server'/, "No isolation level by default, and the error names the level");
    is($D->supports_isolation, 0,  "and supports_isolation says so");
    is([$D->isolation_levels], [], "so it has no levels");
    ok(lives { $D->check_isolation(undef) }, "No level is always fine");
    is($D->session_isolation_level,                 undef, "A session has no level to start at");
    is([$D->session_isolation_sql('SERIALIZABLE')], [],    "and none to set");
};

subtest isolation_levels => sub {
    my $pg = DBIx::QuickORM::Dialect->for_name('postgresql');
    is([$pg->isolation_levels], ['READ UNCOMMITTED', 'READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE'], "A dialect with levels has the standard four");
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    $pg->begin_root($conn, 'REPEATABLE READ');
    is($conn->log, ['BEGIN ISOLATION LEVEL REPEATABLE READ (AutoCommit 1)'], "The base begins at a level");
    like(dies { $pg->check_isolation('SNAPSHOT') }, qr/^The PostgreSQL dialect has no 'snapshot' isolation level\. Use 'read uncommitted', 'read committed', 'repeatable read', 'serializable', or 'server'/, "and croaks for another, naming the level and the database");
};

subtest key_hooks => sub {
    is($D->counted_write_sql({triggers => 1}, 'DELETE FROM t', 'id'), 'DELETE FROM t', "The write is left as it is by default");
};

subtest version_number => sub {
    is($D->version_number('8.0.36'),              8_000_036,  "A dotted version");
    is($D->version_number('10.11.6-MariaDB-log'), 10_011_006, "with a suffix");
    is($D->version_number('v1.1.3'),              1_001_003,  "with a prefix");
    is($D->version_number('3.45'),                3_045_000,  "without a patch");
    ok($D->version_number('9.7.0') > $D->version_number('8.4.12'), "Versions compare as numbers");
    is($D->version_number('unknown'), undef, "A string without a version gives undef");
    is($D->version_number(undef),     undef, "and so does no string");

    my $dbh = mock {} => (add => [selectrow_array => sub { '8.4.2' }]);
    is($D->read_server_version($dbh), 8_004_002,                     "The default reads SELECT version()");
    is({$D->_server_facts($dbh)},     {server_version => 8_004_002}, "and the facts new() takes hold only the version");

    my $garbled = mock {Driver => {Name => 'SQLite'}} => (add => [selectrow_array => sub { 'garbled' }]);
    my $dialect = $D->for_dbh($garbled);
    isa_ok($dialect, ['DBIx::QuickORM::Dialect::SQLite'], "An unreadable version string does not refuse the connection");
    is($dialect->server_version, undef, "and leaves server_version undef");
};

subtest namespace_and_release => sub {
    is($D->namespace({}), undef, "No namespace by default");

    my %h;
    $D->release_inherited(\%h);
    is(\%h, {InactiveDestroy => 1}, "Releasing sets InactiveDestroy");

    my $dbh = {};
    $D->release_inherited($dbh);
    weaken($dbh);
    ok($dbh, "and keeps the handle, since some drivers break the parent's session when it is freed");
};

subtest scan_cache_key => sub {
    my $dbh = {Driver => {Name => 'Pg'}, Name => 'dbname=app;host=db1', Username => 'alice'};
    is($D->scan_cache_key($dbh, 'public'), join("\0" => 'Pg', 'dbname=app;host=db1', 'alice', 'public'), "The key joins the driver, the DSN, the user name, and the namespace");
    isnt($D->scan_cache_key($dbh, 'app'), $D->scan_cache_key($dbh, 'public'), "so another namespace gives another key");
    is($D->scan_cache_key({Driver => {Name => 'Pg'}}, undef), join("\0" => 'Pg', '', '', ''), "A missing part is empty");

    is([$D->_namespace_and_scan_key($dbh)], [undef, undef], "No key without a namespace");
    {

        package Test::DialectT::Spaced;
        use parent -norequire, 'DBIx::QuickORM::Dialect';
        sub namespace { 'public' }
    }
    is([Test::DialectT::Spaced->_namespace_and_scan_key($dbh)], ['public', $D->scan_cache_key($dbh, 'public')], "Connecting gets the namespace and its key");

    {

        package Test::DialectT::Columns;
        use parent -norequire, 'DBIx::QuickORM::Dialect';
        sub namespace_sql    { 'here()' }
        sub scan_key_columns { ('path()', 'role()') }
    }
    my @sql;
    my $live = mock {%$dbh} => (add => [selectrow_array => sub { push @sql => $_[1]; ('main', 'p', undef) }]);
    my @both = Test::DialectT::Columns->_namespace_and_scan_key($live);
    is(\@both, ['main', join("\0" => 'Pg', 'dbname=app;host=db1', 'alice', 'main', 'p', '')], "scan_key_columns() adds its values to the key");
    is(\@sql,  ['SELECT here(), path(), role()'],                                             "one query reads both");
};

subtest binds => sub {
    is($D->binary_bind_attrs,                  {TYPE => DBI::SQL_BLOB()}, "Binary binds are SQL_BLOB");
    is($D->bind_attrs({affinity => 'binary'}), {TYPE => DBI::SQL_BLOB()}, "for a binary field");
    is($D->bind_attrs({affinity => 'string'}), undef,                     "and nothing for others");
    is($D->bind_attrs(undef),                  undef,                     "or for no field");
    my $dbh = mock {} => (add => [last_insert_id => sub { shift; [@_] }]);
    is($D->last_insert_id($dbh, 't', 'id'), [undef, undef, 't', 'id'], "last_insert_id asks DBI for the table and field");
    my $none = mock {} => (add => [last_insert_id => sub { 0 }]);
    is($D->last_insert_id($none, 't', 'id'), undef, "and takes a 0 from the driver to mean no key");
};

subtest error_kind => sub {
    my %states = (
        '40001' => 'serialization_failure',
        '40P01' => 'deadlock',
        '55P03' => 'lock_timeout',
        '23505' => 'unique_violation',
        '23503' => 'foreign_key_violation',
        '23001' => 'foreign_key_violation',
        '23502' => 'not_null_violation',
        '23514' => 'check_violation',
    );
    is($D->error_kind(7,     $_,      'text'), $states{$_}, "SQLSTATE $_ is $states{$_}") for sort keys %states;
    is($D->error_kind(7,     'S1000', 'text'), undef,       "A generic SQLSTATE has no kind");
    is($D->error_kind(undef, undef,   undef),  undef,       "Nothing at all has no kind");
    is($D->native_error_kinds, {}, "No native codes by default");
};

subtest field_facts => sub {
    my %cases = (
        'integer'                     => {type => 'integer',                  affinity => 'numeric'},
        'VARCHAR(255)'                => {type => 'varchar',                  affinity => 'string',  size => 255},
        'character varying(50)'       => {type => 'character varying',        affinity => 'string',  size => 50},
        'numeric(10,2)'               => {type => 'numeric',                  affinity => 'numeric', size => 10},
        'timestamp(3) with time zone' => {type => 'timestamp with time zone', affinity => 'string',  size => 3, time => 'timestamptz'},
        'int(10) unsigned zerofill'   => {type => 'int',                      affinity => 'numeric', size => 10},
        'integer[]'                   => {type => 'integer',                  affinity => 'numeric'},
        'INTEGER[3]'                  => {type => 'integer',                  affinity => 'numeric'},
        "enum('a','b')"               => {type => 'enum',                     affinity => 'string'},
        'STRUCT(a DECIMAL(10,2))'     => {type => 'struct',                   affinity => 'string'},
        'mediumblob'                  => {type => 'mediumblob',               affinity => 'binary'},
        'UBIGINT'                     => {type => 'ubigint',                  affinity => 'numeric'},
        'varbinary(16)'               => {type => 'varbinary',                affinity => 'binary', size => 16},
        'jsonb'                       => {type => 'jsonb',                    affinity => 'string'},
        'bool'                        => {type => 'bool',                     affinity => 'boolean'},
        'bit(8)'                      => {type => 'bit',                      affinity => 'string', size => 8},
        'something_new'               => {type => 'something_new',            affinity => 'string'},
    );
    for my $db_type (sort keys %cases) {
        is($D->field_facts($db_type), {db_type => $db_type, %{$cases{$db_type}}}, "'$db_type'");
    }

    is($D->field_facts('my_domain', 'bytea'),       {db_type => 'my_domain', type => 'my_domain', affinity => 'binary'},                                    "A base type decides the affinity");
    is($D->field_facts('integer', undef, 1, 1),     {db_type => 'integer', type => 'integer', affinity => 'numeric', db_fills => 1, db_refuses_value => 1}, "Fill and refuse facts are set when true");
    is($D->field_facts('integer', undef, 0, undef), {db_type => 'integer', type => 'integer', affinity => 'numeric'},                                       "and absent otherwise");
};

subtest grouping => sub {
    my $keys = $D->_keys_by_table([[t => 1, 'a'], [t => 2, 'b'], [t => 1, 'c'], [u => 1, 'd']]);
    is($keys, {t => {1 => [['a'], ['c']], 2 => [['b']]}, u => {1 => [['d']]}}, "Rows group by table and key, in row order");

    my %tables = (
        t     => {pk => ['id'],     unique => [], fk => {}, fields => {map { $_ => {} } qw/id a b x z/}},
        nopk  => {pk => undef,      unique => [], fk => {}, fields => {a => {}}},
        other => {pk => ['b', 'a'], unique => [], fk => {}},
    );

    $D->_add_unique(
        \%tables,
        $D->_keys_by_table([
            [t    => 'pk_again', 'id'],
            [t    => 'ab',       'b'], [t => 'ab',   'a'],
            [t    => 'ba',       'a'], [t => 'ba',   'b'],
            [t    => 'expr',     'x'], [t => 'expr', undef],
            [t    => 'z',        'z'],
            [t    => 'ghost',    'nope'],
            [nopk => 'k',        'a'],
            [gone => 'k',        'x'],
        ])
    );
    is($tables{t}->{unique}, [['a', 'b'], ['z']], "Unique keys: sorted, deduplicated, without the primary key, a key over an expression, or one naming a field the table lacks");
    is([map { $tables{$_}->{unlisted_unique} } qw/t nopk/], [1, undef], "A table with a key left out is marked");
    ok(!$tables{gone}, "A key on a table not scanned is ignored");

    $D->_add_fks(
        \%tables,
        $D->_keys_by_table([
            [t    => 1, 'o_id', 'other', 'a'],
            [t    => 2, 'o_id', 'other', 'a'],                                     # a duplicate
            [t    => 3, 'x',    'other', undef], [t => 3, 'y', 'other', undef],    # the other table's primary key
            [t    => 4, 'p',    'nopk',  undef],                                   # unusable
            [t    => 5, 'p',    'far',   'id'],                                    # a table outside the map
            [t    => 6, 'id',   't',     'id'],
            [nopk => 1, 'q',    't',     'id'],
        ])
    );
    is(
        $tables{t}->{fk},
        {other => [{o_id => 'a'}, {x => 'b', y => 'a'}], far => [{p => 'id'}], t => [{id => 'id'}]},
        "Foreign keys: grouped by the other table, deduplicated, with implied fields taken from its primary key",
    );
    is($tables{nopk}->{fk}, {t => [{q => 'id'}]}, "Each table gets its own");
};

subtest scan => sub {
    my %rows = (
        tables => [['users'], ['0']],
        fields => [['users', 'id', 'integer', undef], ['users', 'name', 'varchar(5)', undef], ['0', '0', 'int', undef], ['view', 'x', 'int', undef]],
        pk     => [['users', 'id'], ['0', '0']],
        unique => [['users', 'k', 'name']],
        fk     => [['0', 'k', '0', 'users', 'id']],
    );
    my $dbh   = mock {} => (add => [selectall_arrayref => sub { $rows{$_[1]} }]);
    my $guard = mock $D => (
        override => [
            map {
                my $k = $_;
                ("${k}_sql" => sub { $k })
            } keys %rows
        ]
    );

    is(
        $D->scan($dbh),
        {
            users => {
                fields => {id => {table => 'users', name => 'id', db_type => 'integer', type => 'integer', affinity => 'numeric'}, name => {table => 'users', name => 'name', db_type => 'varchar(5)', type => 'varchar', size => 5, affinity => 'string'}},
                pk     => ['id'],
                unique => [['name']],
                fk     => {},
            },
            0 => {fields => {0 => {table => '0', name => '0', db_type => 'int', type => 'int', affinity => 'numeric'}}, pk => ['0'], unique => [], fk => {users => [{0 => 'id'}]}},
        },
        "The scan queries become map data; rows for tables not scanned are ignored",
    );
};

subtest unsupported => sub {
    my $old = DBIx::QuickORM::Dialect->for_name('mariadb', '10.4.3');
    is($old->unsupported,                                                   'QuickORM needs MariaDB 10.5 or later for RETURNING, found 10.4.3', "MariaDB before 10.5 is unsupported");
    is(DBIx::QuickORM::Dialect->for_name('mariadb', '10.5.0')->unsupported, undef,                                                              "10.5 is fine");
    is(DBIx::QuickORM::Dialect->for_name('sqlite', '3.34.1')->unsupported,  'QuickORM needs SQLite 3.35 or later for RETURNING, found 3.34.1',  "SQLite before 3.35 is unsupported");
    is(DBIx::QuickORM::Dialect->for_name('sqlite', '3.35.0')->unsupported,  undef,                                                              "3.35 is fine");
    is(DBIx::QuickORM::Dialect->for_name($_, '1.0.0')->unsupported,         undef,                                                              "$_ has no minimum") for qw/postgresql mysql duckdb/;
    is(DBIx::QuickORM::Dialect::MariaDB->unsupported,                       undef,                                                              "a class has no version to check");

    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    require DBIx::QuickORM::Connection;
    my $mock = mock 'DBIx::QuickORM::Dialect::SQLite' => (override => [unsupported => sub { 'too old' }]);
    like(dies { DBIx::QuickORM::Connection->new(dbh => $dbh) }, qr/^too old/, "connecting croaks with the reason");
};

subtest upsert => sub {
    my $t = {name => 'users', pk => ['id']};
    is($D->supports_upsert($t, undef, []),                                            0,                                                                            "The base has no native upsert");
    is($D->upsert_value_sql('name'),                                                  'excluded."name"',                                                            "The proposed value is read from excluded");
    is($D->upsert_sql($t, ['email'], [['name', 'excluded."name"'], ['visits', '?']]), 'ON CONFLICT ("email") DO UPDATE SET "name" = excluded."name", "visits" = ?', "A conflict sets each field to its SQL");
    is($D->upsert_sql($t, ['a', 'b'], []),                                            'ON CONFLICT ("a", "b") DO NOTHING',                                          "With no updates, a conflict does nothing");
    is($D->upsert_any_key,                                                            0,                                                                            "The conflict clause fires only on the by key");
    is($D->lock_select_sql(t => 'SELECT "id" FROM "t"'),                              'SELECT "id" FROM "t"',                                                       "A locking read is the SELECT unchanged");
};

# The registry is process-wide, so these dialect classes have names no other test uses.
{

    package Test::DialectT::Fast;
    use parent -norequire, 'DBIx::QuickORM::Dialect::PostgreSQL';

    package Test::DialectT::PgCompat;
    use parent -norequire, 'DBIx::QuickORM::Dialect::PostgreSQL';

    sub db_type_keys { ('pgcompat', 'postgresql', 'any') }
}

subtest inherited_keys => sub {
    is([Test::DialectT::Fast->db_type_keys], ['postgresql', 'any'], "A subclass of a shipped dialect keeps its parent's keys under any name");
    ok(lives { DBIx::QuickORM::Registry::Dialect->register(package => 'Test::DialectT::PgCompat') }, "A dialect for a compatible server registers");
    is([Test::DialectT::PgCompat->db_type_keys], ['pgcompat', 'postgresql', 'any'], "and reads its own key first");
    isa_ok($D->for_name('pgcompat'), ['Test::DialectT::PgCompat'], "for_name() finds it by its name");
    ok(DBIx::QuickORM::Registry::Dialect->dialect_pairs('t', [pgcompat => 'x']), "and its key is accepted");
};

subtest column_types => sub {
    my $types = sub { $_[0]->db_type_map->{common_map} };

    my @names = qw/uuid json datetime boolean text indexed_text decimal binary/;
    my %want  = (
        postgresql => ['uuid',              'jsonb',                 'timestamptz',                       'boolean',    'text',                  'text',               'numeric',        'bytea'],
        mysql      => ['binary(16)',        'json',                  'datetime(6)',                       'tinyint(1)', 'longtext',              'varchar(255)',       'decimal(38,10)', 'longblob'],
        mariadb    => ['uuid',              'json',                  'datetime(6)',                       'tinyint(1)', 'longtext',              'varchar(255)',       'decimal(38,10)', 'longblob'],
        sqlite     => ['uuid',              'json',                  'datetime',                          'boolean',    'text',                  'text',               'text',           'blob'],
        duckdb     => ['uuid',              'json',                  'timestamptz',                       'boolean',    'text',                  'text',               'decimal(38,10)', 'blob'],
        oracle     => ['varchar2(36)',      'clob',                  'timestamp with time zone',          'boolean',    'clob',                  'varchar2(255 char)', 'number',         'blob'],
        sqlserver  => ['uniqueidentifier',  'json',                  'datetimeoffset',                    'bit',        'nvarchar(max)',         'nvarchar(450)',      'decimal(38,10)', 'varbinary(max)'],
        firebird   => ['binary(16)',        'blob sub_type text',    'timestamp with time zone',          'boolean',    'blob sub_type text',    'varchar(255)',       'decimal(38,10)', 'blob'],
        exasol     => ['HASHTYPE(16 BYTE)', 'VARCHAR(2000000) UTF8', 'TIMESTAMP(6) WITH LOCAL TIME ZONE', 'boolean',    'VARCHAR(2000000) UTF8', 'VARCHAR(255) UTF8',  'DECIMAL(36,10)', undef],
    );
    for my $name (sort keys %want) {
        is([@{$types->($D->for_name($name))}{@names}], $want{$name}, "The column type for each common name on $name");
    }

    is($D->new->db_type_map, {db_types => {}, common_map => {}}, "The base lists nothing");

    is($types->($D->for_name('postgresql', '9.3'))->{json},  'json',          "PostgreSQL before 9.4 has no jsonb");
    is($types->($D->for_name('postgresql', '9.4'))->{json},  'jsonb',         "from 9.4 it does");
    is($types->($D->for_name('mariadb',    '10.6'))->{uuid}, 'binary(16)',    "MariaDB before 10.7 has no uuid type");
    is($types->($D->for_name('mariadb',    '10.7'))->{uuid}, 'uuid',          "from 10.7 it does");
    is($types->($D->for_name('sqlserver',  '16'))->{json},   'nvarchar(max)', "SQL Server before 2025 has no json type");
    is($types->($D->for_name('sqlserver',  '17'))->{json},   'json',          "from 2025 it does");

    is($types->(Test::DialectT::Fast->new)->{datetime}, 'timestamptz', "A subclass of a shipped dialect keeps its parent's spellings");
};

subtest for_name_object => sub {
    my $dbh  = {};
    my $copy = $D->for_name(DBIx::QuickORM::Dialect::SQLite->new(dbh => $dbh));
    ref_is($copy->dbh, $dbh, "A copy of a dialect object shares its handle");
    undef $dbh;
    is($copy->dbh, undef, "without keeping it alive");
};

done_testing;
