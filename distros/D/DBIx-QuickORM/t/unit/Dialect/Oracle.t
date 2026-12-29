# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::TypeMapper;
use DBIx::QuickORM::Test::StubConn;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Dialect::Oracle;
use DateTime;

my $D = 'DBIx::QuickORM::Dialect::Oracle';

isa_ok($D, ['DBIx::QuickORM::Dialect'], "Inherits the defaults");
is([map { $D->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [0, 0, 0],                         "No RETURNING");
is([map { $D->$_ } qw/supports_savepoints supports_isolation/],                                        [1, 1],                            "Savepoints, isolation levels");
is($D->lock_select_sql(t => 'SELECT "id" FROM "t"'),                                                   'SELECT "id" FROM "t" FOR UPDATE', "A locking read adds FOR UPDATE");
is($D->supports_temp_views,                                                                            0,                                 "No temporary views");
is($D->bind_limit,                                                                                     1000,                              "Bind limit fits an IN list");
is($D->insert_rows_limit,                                                                              1,                                 "One row per INSERT");

subtest transactions => sub {
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    my $d    = $D->new;
    $d->begin_root($conn);
    $d->commit_root($conn);
    $d->begin_root($conn, 'SERIALIZABLE');
    is(
        $conn->log,
        [
            'guard BEGIN (AutoCommit 1)', 'guard COMMIT (AutoCommit 0)', 'commit() (AutoCommit 0)',
            'guard BEGIN (AutoCommit 1)', 'SET TRANSACTION ISOLATION LEVEL SERIALIZABLE (AutoCommit 0)',
        ],
        "The driver opens the transaction, then the level is set inside it",
    );

    $conn = DBIx::QuickORM::Test::StubConn->new;
    $conn->fail->{'SET TRANSACTION ISOLATION LEVEL SERIALIZABLE'} = 1;
    {
        local $@ = "earlier\n";
        is(dies { $d->begin_root($conn, 'SERIALIZABLE') }, "SET TRANSACTION ISOLATION LEVEL SERIALIZABLE refused\n", "A failed SET dies with its error");
    }
    is($conn->log->[-1],         'rollback() (AutoCommit 0)', "after the driver rolls the transaction back");
    is($conn->dbh->{AutoCommit}, 1,                           "and AutoCommit is on again");

    $conn->fail->{'rollback()'} = 1;
    is(dies { $d->begin_root($conn, 'SERIALIZABLE') }, "SET TRANSACTION ISOLATION LEVEL SERIALIZABLE refused\n", "When the rollback fails too, the SET's error is thrown");
    is($conn->log->[-1],                               'lose session (AutoCommit 0)',                            "after the session is closed");

    is($D->session_isolation_level,                 'READ COMMITTED',                                     "A new session starts at read committed");
    is([$D->session_isolation_sql('SERIALIZABLE')], ['ALTER SESSION SET ISOLATION_LEVEL = SERIALIZABLE'], "The session's level");
    like(dies { $D->session_isolation_sql('REPEATABLE READ') }, qr/^The Oracle dialect has no 'repeatable read' isolation level/,                                                     "only for its levels");
    like(dies { $D->check_isolation('REPEATABLE READ') },       qr/^The Oracle dialect has no 'repeatable read' isolation level\. Use 'read committed', 'serializable', or 'server'/, "Other levels croak");
    is($D->savepoint_sql('s1'),             'SAVEPOINT s1',             "savepoint");
    is([$D->release_savepoint_sql('s1')],   [],                         "No release");
    is($D->rollback_to_savepoint_sql('s1'), 'ROLLBACK TO SAVEPOINT s1', "rollback to savepoint");
};

subtest limit_sql => sub {
    is($D->limit_sql(10,    20,    1), 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY', "Both");
    is($D->limit_sql(10,    undef, 0), 'FETCH NEXT 10 ROWS ONLY',                "Limit only");
    is($D->limit_sql(undef, 5,     0), 'OFFSET 5 ROWS',                          "Offset only");
};

subtest versions => sub {
    is(DBIx::QuickORM::Dialect->for_name('oracle')->unsupported, undef, "The newest version is supported");
    like(DBIx::QuickORM::Dialect->for_name('oracle', '19.3')->unsupported, qr/^QuickORM needs Oracle 23ai or later .* found 19\.3\.0/, "19c is refused");
    is(DBIx::QuickORM::Dialect->for_name('oracle', '23.26.4')->unsupported, undef, "23ai is supported");

    my $dbh = mock {} => (add => [func => sub { $_[1] eq 'ora_server_version' ? [23, 26, 4, 0, 0] : die "unexpected func" }]);
    is($D->read_server_version($dbh), 23_026_004, "The version comes from DBD::Oracle");
};

subtest init_session => sub {
    my @sql;
    my $dbh = mock {LongReadLen => 80} => (add => [do => sub { push @sql => $_[1]; 1 }, quote => sub { "'$_[1]'" }]);
    $D->init_session($dbh, 'America/New_York');
    is($dbh->{LongReadLen}, 16 * 1024 * 1024, "LongReadLen is raised from DBI's default");
    like(\@sql, [qr/^ALTER SESSION SET TIME_ZONE = 'America\/New_York' NLS_DATE_FORMAT = 'YYYY-MM-DD HH24:MI:SS' .*NLS_NUMERIC_CHARACTERS = '\.,'\z/], "One statement");

    $dbh->{LongReadLen} = 1000;
    $D->init_session($dbh, 'UTC');
    is($dbh->{LongReadLen}, 1000, "A LongReadLen set by the user stays");

    @sql = ();
    $D->init_session($dbh, 'UTC', 'SERIALIZABLE');
    is($sql[-1], 'ALTER SESSION SET ISOLATION_LEVEL = SERIALIZABLE', "A level is set after the session's settings");
};

subtest types => sub {
    is($D->new->field_facts('DATE'),                                                                 {db_type => 'DATE', type => 'date', time => 'timestamp', affinity => 'string'},         "A DATE holds a time");
    is($D->new->field_facts('TIMESTAMP(6) WITH TIME ZONE')->{type},                                  'timestamp with time zone',                                                             "Timestamp precision is stripped");
    is($D->new->field_facts('VARCHAR2(50 CHAR)'),                                                    {db_type => 'VARCHAR2(50 CHAR)', type => 'varchar2', size => 50, affinity => 'string'}, "VARCHAR2");
    is($D->new->field_facts('NUMBER(10,2)'),                                                         {db_type => 'NUMBER(10,2)', type => 'number', size => 10, affinity => 'numeric'},       "NUMBER");
    is([map { $D->new->affinity($_) } 'BINARY_DOUBLE', 'BINARY_FLOAT', 'NUMBER(*,0)', 'FLOAT(126)'], [('numeric') x 4],                                                                      "Numeric types");
    is([map { $D->new->affinity($_) } 'BLOB', 'LONG RAW'],                                           ['binary', 'binary'],                                                                   "Binary types");
    is([map { $D->new->affinity($_) } 'RAW(16)', 'CLOB', 'NCLOB'],                                   [('string') x 3],                                                                       "RAW reads as hexadecimal text");
    is($D->new->affinity('BOOLEAN'),                                                                 'boolean',                                                                              "BOOLEAN");
    is([$D->datetime_format],                                                                        ['DateTime::Format::Pg', undef],                                                        "Parse with DateTime::Format::Pg, format in ISO form");
    is($D->new->field_facts('timestamp with local time zone')->{time},                               'timestamptz_local',                                                                    "A local time zone timestamp holds an instant of the session zone");
    is($D->new->field_facts('TIMESTAMP(6) WITH LOCAL TIME ZONE')->{type},                            'timestamp with local time zone',                                                       "A local time zone timestamp's type");

    require DBIx::QuickORM::Type::DateTime;
    require DBIx::QuickORM::Type::JSON;
    require DBIx::QuickORM::Type::UUID;
    require DBIx::QuickORM::Type::Boolean;
    my $dialect = DBIx::QuickORM::Dialect->for_name('oracle');
    is(
        [map { column_for("DBIx::QuickORM::Type::$_", $dialect) } qw/Boolean DateTime JSON UUID/],
        ['boolean', 'timestamp with time zone', 'clob', 'varchar2(36)'],
        "Column types of the built-in types",
    );

    my $T     = 'DBIx::QuickORM::Type::DateTime';
    my $conn  = mock {} => (add => [dialect => sub { $dialect }, time_zone => sub { 'America/New_York' }]);
    my $local = {type => 'timestamp with local time zone'};
    my $tz    = {type => 'timestamp with time zone'};
    my $dt    = DateTime->new(year => 2026, month => 3, day => 4, hour => 12, nanosecond => 250_000_000, time_zone => 'UTC');
    is($T->deflate($dt, $local, $conn), '2026-03-04 07:00:00.25',       "A local time zone timestamp is written in the session zone, with no offset");
    is($T->deflate($dt, $tz,    $conn), '2026-03-04 12:00:00.25+00:00', "A timestamp with time zone keeps its offset");
};

subtest errors => sub {
    my %kinds = (
        1     => 'unique_violation',
        1400  => 'not_null_violation',
        1407  => 'not_null_violation',
        2290  => 'check_violation',
        2291  => 'foreign_key_violation',
        2292  => 'foreign_key_violation',
        60    => 'deadlock',
        8177  => 'serialization_failure',
        54    => 'lock_timeout',
        30006 => 'lock_timeout',
        942   => undef,
    );
    is($D->error_kind($_, 'S1000'), $kinds{$_}, "ORA-$_") for sort { $a <=> $b } keys %kinds;
};

subtest schema_building => sub {
    is($D->identity_sql('t', {name => 'id'}, 0),            'GENERATED BY DEFAULT AS IDENTITY',                  "Identity");
    is($D->generated_sql('a * 2'),                          'GENERATED ALWAYS AS (a * 2) VIRTUAL',               "Generated columns are virtual");
    is($D->quote_binary(undef, "\xDE\xAD"),                 "HEXTORAW('dead')",                                  "Binary literal");
    is($D->setting_sql(NLS_SORT => 'BINARY'),               "ALTER SESSION SET NLS_SORT = 'BINARY'",             "Settings");
    is([$D->create_enum_sql(mood => ['happy'])],            [],                                                  "No enum types");
    is([$D->enum_column('mood', 'mood', ['happy', 'sad'])], ['VARCHAR2(5 CHAR)', q{"mood" IN ('happy', 'sad')}], "An enum column is text with a check");

    my $fk = {columns => ['a'], table => 't', their_columns => ['id']};
    is($D->foreign_key_sql({%$fk, on_delete => 'cascade'}),   'FOREIGN KEY ("a") REFERENCES "t" ("id") ON DELETE CASCADE',  "on_delete cascade");
    is($D->foreign_key_sql({%$fk, on_delete => 'SET NULL'}),  'FOREIGN KEY ("a") REFERENCES "t" ("id") ON DELETE SET NULL', "on_delete set null");
    is($D->foreign_key_sql({%$fk, on_delete => 'no action'}), 'FOREIGN KEY ("a") REFERENCES "t" ("id")',                    "no action is the default");
    like(dies { $D->foreign_key_sql({%$fk, on_delete => 'set default'}) }, qr/^Oracle has no ON DELETE SET DEFAULT/, "Other delete actions croak");
    unlike($D->foreign_key_sql({%$fk, on_delete => 'restrict', on_update => 'no action'}), qr/ ON /, "restrict and no action write nothing, on update too");
    like(dies { $D->foreign_key_sql({%$fk, on_update => 'cascade'}) }, qr/^Oracle has no ON UPDATE actions/, "Other update actions croak");

    my $spec = {columns => [{name => 'id', db_type => 'NUMBER', identity => 1}], pk => ['id']};
    is([$D->create_table_sql('t', $spec)], ['CREATE TABLE "t" ("id" NUMBER GENERATED BY DEFAULT AS IDENTITY, PRIMARY KEY ("id"))'], "A table");

    my $no_temp = qr/^Oracle has no session temporary tables or views that QuickORM can use/;
    like(dies { $D->create_table_sql('t', $spec, temp => 1) },         $no_temp, "No temporary tables");
    like(dies { $D->create_table_as_sql('t', 'SELECT 1', temp => 1) }, $no_temp, "No temporary tables from a query");
    like(dies { $D->drop_sql('t', 'table', undef, temp => 1) },        $no_temp, "Nothing temporary to drop");
    like(dies { $D->scan(undef, 't') },                                $no_temp, "Nothing temporary to scan");
};

subtest text => sub {
    my $latin  = "caf\xe9";
    my @values = ($latin, undef, 'plain', [1]);
    $D->text_to_db(@values);
    ok(utf8::is_utf8($values[0]), "A Latin-1 string is upgraded in place");
    is($values[0], "caf\x{e9}", "without changing its characters");
    ok(!utf8::is_utf8($values[2]), "ASCII is left alone");
};

done_testing;
