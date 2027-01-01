# Test origin: AI
use Test2::V0;

use DBI;
use lib 't/lib';
use DBIx::QuickORM::Test::StubConn;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Value qw/sql binary/;
use DBIx::QuickORM::Dialect::SQLServer;

my $D = 'DBIx::QuickORM::Dialect::SQLServer';

isa_ok($D,                                             ['DBIx::QuickORM::Dialect'], "Inherits the defaults");
isa_ok(DBIx::QuickORM::Dialect->for_name('sqlserver'), [$D],                        "for_name('sqlserver')");

subtest facts => sub {
    is($D->quote_identifier('a"b'),                                                                                         '"a""b"',                                           "Double-quote quoting");
    is([map { $D->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/],                  [1, 1, 1],                                          "Writes return rows");
    is([map { $D->$_({triggers => 1}) } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [0, 0, 0],                                          "except on a table with a trigger");
    is([map { $D->supports_returning_insert({triggers => $_}) } 'delete', 'update', 'delete update'],                       [1, 1, 1],                                          "An insert returns its row when only deletes or updates run a trigger of another table");
    is([map { $D->supports_returning_update({triggers => $_}) } 'delete', 'update', 'delete update'],                       [1, 0, 0],                                          "but an update that runs one does not");
    is([map { $D->supports_returning_delete({triggers => $_}) } 'delete', 'update', 'delete update'],                       [0, 1, 0],                                          "nor does a delete");
    is([map { $D->$_ } qw/supports_savepoints supports_isolation/],                                                         [1, 1],                                             "Savepoints, isolation levels");
    is($D->bind_attrs({type => "datetimeoffset"}),                                                                          {TYPE => DBI::SQL_WVARCHAR()},                      "datetimeoffset binds as text");
    is($D->supports_temp_views,                                                                                             0,                                                  "No temporary views");
    is([$D->bind_limit, $D->insert_rows_limit],                                                                             [2000, 1000],                                       "Bind and row limits");
    is($D->reruns_failed_statements,                                                                                        0,                                                  "The ORM keeps no prepared statement after an error");
    is($D->bind_attrs({affinity => 'binary'}),                                                                              undef,                                              "Binary binds take the type the server reports");
    is([$D->datetime_format],                                                                                               ['DateTime::Format::Pg', undef],                    "Pg parses, the type formats");
    is([map { $D->new->field_facts($_)->{time} } qw/datetime2 datetimeoffset date timestamp int/],                          ['timestamp', 'timestamptz', 'date', undef, undef], "The time fact of each column type. TIMESTAMP does not have one");
};

subtest transactions => sub {
    is([$D->isolation_levels], ['READ UNCOMMITTED', 'READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE', 'SNAPSHOT'], "The standard levels and SNAPSHOT");
    like(dies { $D->check_isolation('CHAOS') }, qr/^The SQLServer dialect has no 'chaos' isolation level\. Use 'read uncommitted', 'read committed', 'repeatable read', 'serializable', 'snapshot', or 'server'/, "Another level croaks");
    is([$D->session_isolation_sql('SERIALIZABLE')], ['SET TRANSACTION ISOLATION LEVEL SERIALIZABLE'], "The same SET sets the session's level");
    is($D->session_isolation_level,                 'READ COMMITTED',                                 "A new session starts at read committed");
    is($D->savepoint_sql('qorm_txn_2'),             'SAVE TRANSACTION qorm_txn_2',                    "Savepoint");
    is([$D->release_savepoint_sql('qorm_txn_2')],   [],                                               "No release");
    is($D->rollback_to_savepoint_sql('qorm_txn_2'), 'ROLLBACK TRANSACTION qorm_txn_2',                "Rollback to a savepoint");
};

subtest root_transactions => sub {
    my $d    = $D->new;
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    $d->init_session_level(undef);
    $d->begin_root($conn, 'READ COMMITTED');
    $d->commit_root($conn);
    is($conn->log, ['guard BEGIN (AutoCommit 1)', 'guard COMMIT (AutoCommit 0)', 'commit() (AutoCommit 0)'], "The driver opens the transaction, and a session starts at read committed, so no level is set");

    @{$conn->log} = ();
    $d->begin_root($conn, 'SNAPSHOT');
    $d->rollback_root($conn);
    is(
        $conn->log,
        [
            'guard BEGIN (AutoCommit 1)',
            'execute SET TRANSACTION ISOLATION LEVEL SNAPSHOT {odbc_execdirect} (AutoCommit 1)',
            'guard ROLLBACK (AutoCommit 0)',
            'rollback() (AutoCommit 0)',
            'execute SET TRANSACTION ISOLATION LEVEL READ COMMITTED {odbc_execdirect} (AutoCommit 1)',
        ],
        "Another level is set, unprepared, before the driver opens the transaction, and the session returns to its baseline after",
    );

    $conn->fail->{'execute SET TRANSACTION ISOLATION LEVEL READ COMMITTED {odbc_execdirect}'} = 1;
    $d->begin_root($conn, 'SNAPSHOT');
    like(warnings { $d->commit_root($conn) }, [qr/^Could not return the session to its baseline isolation level after the transaction ended: execute SET/], "A failed return to the baseline only warns");
    is($conn->dbh->{AutoCommit}, 1, "after the transaction ended");
};

subtest lock_select_sql => sub {
    is(
        $D->lock_select_sql(posts => 'SELECT "id" FROM "posts" WHERE "views" > ?'),
        'SELECT "id" FROM "posts" WITH (UPDLOCK, ROWLOCK) WHERE "views" > ?',
        "The hint goes after the table name, and there is no FOR UPDATE",
    );
    is(
        $D->lock_select_sql(posts => 'SELECT "id" FROM "posts"'),
        'SELECT "id" FROM "posts" WITH (UPDLOCK, ROWLOCK)',
        "also with no WHERE",
    );
    is(
        $D->lock_select_sql(posts => 'SELECT "id" FROM "posts" WHERE "id" IN (SELECT "id" FROM "posts" WHERE "views" > ?)'),
        'SELECT "id" FROM "posts" WITH (UPDLOCK, ROWLOCK) WHERE "id" IN (SELECT "id" FROM "posts" WHERE "views" > ?)',
        "only on the outer FROM",
    );
    is($D->lock_select_sql(posts => 'SELECT "id" FROM "other"'), 'SELECT "id" FROM "other"', "A SELECT that does not name the table is unchanged");
};

subtest limit_sql => sub {
    is($D->limit_sql(10,    20,    1), 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY',                        "Limit and offset with an order");
    is($D->limit_sql(10,    undef, 1), 'OFFSET 0 ROWS FETCH NEXT 10 ROWS ONLY',                         "Limit alone");
    is($D->limit_sql(undef, 5,     1), 'OFFSET 5 ROWS',                                                 "Offset alone");
    is($D->limit_sql(10,    20,    0), 'ORDER BY (SELECT NULL) OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY', "No order: an order that changes nothing");
    is($D->limit_sql(undef, undef, 0), '',                                                              "Neither");
    is($D->limit_sql(0,     5,     0), 'ORDER BY (SELECT NULL) OFFSET 9223372036854775807 ROWS',        "A limit of 0 skips every row");
};

subtest session => sub {
    my @sql;
    my $dbh = mock {LongReadLen => 80} => (add => [do => sub { push @sql => $_[1]; 1 }]);
    $D->init_session($dbh, 'Asia/Tokyo');
    is(\@sql,               ['SET DATEFORMAT ymd'], "DATEFORMAT ymd, and no time zone");
    is($dbh->{LongReadLen}, 64 * 1024 * 1024,       "DBI's default LongReadLen is raised");

    $dbh = mock {LongReadLen => 1000} => (add => [do => sub { 1 }]);
    $D->init_session($dbh, 'UTC');
    is($dbh->{LongReadLen}, 1000, "A LongReadLen set by the caller is kept");

    @sql = ();
    $dbh = mock {LongReadLen => 80} => (add => [do => sub { push @sql => $_[1]; 1 }]);
    $D->init_session($dbh, 'UTC', 'SERIALIZABLE');
    is(\@sql, ['SET DATEFORMAT ymd; SET TRANSACTION ISOLATION LEVEL SERIALIZABLE'], "A level goes in the same batch");

    @sql = ();
    $D->new->init_session($dbh, 'UTC');
    is(\@sql, ['SET DATEFORMAT ymd'], "An instance sets up the session the same way");
};

subtest namespace_and_scan_key => sub {
    my @sql;
    my $dbh = mock {Driver => {Name => 'ODBC'}, Name => 'DRIVER={x};Server=db', Username => 'sa'} => (
        add => [
            selectrow_array => sub {
                push @sql => $_[1];
                return $_[1] eq 'SELECT SCHEMA_NAME(), DB_NAME()' ? ('dbo', 'app') : $_[1] eq 'SELECT DB_NAME()' ? 'app' : 'dbo';
            },
        ],
    );
    my $key = join "\0" => 'ODBC', 'DRIVER={x};Server=db', 'sa', 'dbo', 'app';
    is([$D->_namespace_and_scan_key($dbh)], ['dbo', $key],                       "The namespace and the key");
    is(\@sql,                               ['SELECT SCHEMA_NAME(), DB_NAME()'], "in one query");
    is($D->namespace($dbh),                 'dbo',                               "namespace() alone");
    is($D->scan_cache_key($dbh, 'dbo'),     $key,                                "the same key from scan_cache_key()");
};

subtest server_version => sub {
    my $dbh = mock {} => (add => [get_info => sub { $_[1] == 18 ? '17.00.5075' : undef }]);
    is($D->read_server_version($dbh), 17_000_075 + 5000, "SQL_DBMS_VER, with no query");
};

subtest returning => sub {
    is($D->returning_write_sql(insert => 'INSERT INTO "t" ("a")',  ' VALUES (?)',     ['id', 'a"b']), 'INSERT INTO "t" ("a") OUTPUT inserted."id", inserted."a""b" VALUES (?)', "OUTPUT inserted for an insert, before VALUES");
    is($D->returning_write_sql(update => 'UPDATE "t" SET "a" = ?', ' WHERE "id" = ?', ['id']),        'UPDATE "t" SET "a" = ? OUTPUT inserted."id" WHERE "id" = ?',             "and an update, before WHERE");
    is($D->returning_write_sql(delete => 'DELETE FROM "t"',        ' WHERE "id" = ?', ['id']),        'DELETE FROM "t" OUTPUT deleted."id" WHERE "id" = ?',                     "OUTPUT deleted for a delete");
    like(dies { $D->returning_write_sql(delete => '', 'DELETE FROM t2 WHERE x = 1', ['id']) }, qr/^bulk_write\(\) cannot mark deleted rows: the SQLServer dialect needs the DELETE to start with 'DELETE FROM <table>', but it is: DELETE FROM t2 WHERE x = 1/, "A DELETE with no head to put OUTPUT after confesses");
};

subtest upsert => sub {
    my $t  = {name => 'users', fields => {id => {db_refuses_value => 1}, email => {}}};
    my $ok = sub { $D->supports_upsert($_[0], undef, [], $_[1] ? {values => $_[1]} : ()) };
    is($ok->($t),                            1,                      "A table can be written with MERGE");
    is($ok->($t, {email => 'a@x'}),          1,                      "and so can a row without an identity value");
    is($ok->($t, {id => 1, email => 'a@x'}), 0,                      "but not a row with one");
    is($ok->($t, {email => sql('x')}),       0,                      "nor a row with an sql() value");
    is($ok->($t, {email => binary('x')}),    1,                      "but any other marker is a plain value");
    is($ok->({%$t, view => 1}),              0,                      "and not a view");
    is($ok->({%$t, triggers => $_}),         0,                      "nor a table with triggers => '$_'") for qw/1 update delete/;
    is($D->upsert_value_sql('a"b'),          '_qorm_new."new a""b"', "The proposed value is quoted");
};

subtest insert_id => sub {
    is($D->last_insert_id(undef, 'users', 'id'), undef, "No key without the insert's handle");

    my $finished = 0;
    my $sth      = mock {} => (add => [fetchrow_array => sub { (1, 42) }, finish => sub { $finished++ }, rows => sub { 7 }]);
    is($D->last_insert_id(undef, 'users', 'id', $sth), undef, "No key before write_count() reads the write's SELECT");
    is($D->write_count($sth, {}),                      7,     "and its count is the handle's");
    is($D->write_count($sth, {triggers => 1}),         1,     "The count comes from the write's SELECT");
    is($finished,                                      1,     "which is finished");
    is($D->last_insert_id(undef, 'users', 'id', $sth), 42,    "The key comes from the same row");

};

subtest counted_write_sql => sub {
    my $trig = {name => q{my"t'able}, triggers => 1};
    is($D->counted_write_sql($trig, 'UPDATE "t" SET "n" = 1 -- a note'), qq{UPDATE "t" SET "n" = 1 -- a note\n; SELECT \@\@ROWCOUNT}, "A table with a trigger selects its row count, on its own line after a trailing comment");
    is($D->counted_write_sql({name => 't'}, 'DELETE FROM "t"', 'id'), 'DELETE FROM "t"', "Another table is left as it is, even with a key field");
    is(
        $D->counted_write_sql($trig, 'INSERT INTO t VALUES (1)', 'id'),
        qq{INSERT INTO t VALUES (1)\n; SELECT \@\@ROWCOUNT, CASE WHEN COLUMNPROPERTY(OBJECT_ID('"my""t''able"'), 'id', 'IsIdentity') = 1 THEN SCOPE_IDENTITY() END},
        "With a key field, SCOPE_IDENTITY() too, only for an identity column, named by the quoted table",
    );
};

subtest error_kind => sub {
    my $pre      = '[Microsoft][ODBC Driver 18 for SQL Server][SQL Server]';
    my %messages = (
        "${pre}Violation of PRIMARY KEY constraint 'PK__p'. Cannot insert duplicate key in object 'dbo.p'. The duplicate key value is (1). (SQL-23000)"                          => 'unique_violation',
        "${pre}Violation of UNIQUE KEY constraint 'UQ__p'. Cannot insert duplicate key in object 'dbo.p'. (SQL-23000)"                                                           => 'unique_violation',
        "${pre}Cannot insert duplicate key row in object 'dbo.p' with unique index 'p_n'. (SQL-23000)"                                                                           => 'unique_violation',
        "${pre}Cannot insert the value NULL into column 'n', table 'qorm.dbo.p'; column does not allow nulls. INSERT fails. (SQL-23000)"                                         => 'not_null_violation',
        "${pre}The INSERT statement conflicted with the FOREIGN KEY constraint \"FK__ch\". (SQL-23000)"                                                                          => 'foreign_key_violation',
        "${pre}The DELETE statement conflicted with the REFERENCE constraint \"FK__ch\". (SQL-23000)"                                                                            => 'foreign_key_violation',
        "${pre}The UPDATE statement conflicted with the FOREIGN KEY SAME TABLE constraint \"FK__self\". (SQL-23000)"                                                             => 'foreign_key_violation',
        "${pre}The DELETE statement conflicted with the SAME TABLE REFERENCE constraint \"FK__self\". (SQL-23000)"                                                               => 'foreign_key_violation',
        "${pre}The INSERT statement conflicted with the CHECK constraint \"CK__p__c\". (SQL-23000)"                                                                              => 'check_violation',
        "${pre}Transaction (Process ID 52) was deadlocked on lock resources with another process and has been chosen as the deadlock victim. Rerun the transaction. (SQL-40001)" => 'deadlock',
        "${pre}Snapshot isolation transaction aborted due to update conflict. (SQL-HY000)"                                                                                       => 'serialization_failure',
        "${pre}Lock request time out period exceeded. (SQL-HY000)"                                                                                                               => 'lock_timeout',
        "${pre}Invalid object name 'nope'. (SQL-42S02)"                                                                                                                          => undef,
    );
    is($D->error_kind(1, '01000', $_),    $messages{$_}, "Kind from the message: $_") for sort keys %messages;
    is($D->error_kind(1, '01000', undef), undef,         "No message, no kind");
};

subtest affinity => sub {
    is($D->new->affinity('bit'),               'boolean', "bit is boolean");
    is($D->new->affinity('rowversion'),        'binary',  "rowversion is binary");
    is($D->new->affinity('varbinary(max)'),    'binary',  "varbinary is binary");
    is($D->new->affinity('image'),             'binary',  "image is binary");
    is($D->new->affinity('money'),             'numeric', "money is numeric");
    is($D->new->affinity('nvarchar(50)'),      'string',  "nvarchar is a string");
    is($D->new->affinity('datetimeoffset(7)'), 'string',  "datetimeoffset is a string");
    is($D->new->affinity('uniqueidentifier'),  'string',  "uniqueidentifier is a string");

    is($D->new->field_facts('int', undef, 1, undef, undef, 1), {db_type => 'int', type => 'int', affinity => 'numeric', db_fills => 1, db_refuses_value => 1}, "A builder's identity column refuses a value");
};

subtest schema_building => sub {
    is($D->identity_sql('posts', {name => 'id'}, 1), 'IDENTITY(1,1)',             "Identity");
    is($D->generated_sql('views * 2'),               'AS (views * 2) PERSISTED',  "Computed column");
    is($D->quote_binary(undef, "\xDE\xAD"),          '0xdead',                    "Binary literal");
    is($D->quote_binary(undef, ''),                  '0x',                        "Empty binary literal");
    is($D->quote_literal("it's"),                    q{'it''s'},                  "ASCII literal");
    is($D->quote_literal("caf\x{e9}"),               "N'caf\x{e9}'",              "A literal outside ASCII gets N");
    is($D->quote_literal(undef),                     'NULL',                      "NULL");
    is($D->setting_sql(LOCK_TIMEOUT => 5000),        'SET LOCK_TIMEOUT 5000',     "A setting");
    is($D->setting_sql(XACT_ABORT => 'ON'),          'SET XACT_ABORT ON',         "A keyword value is written bare");
    is($D->setting_sql(LANGUAGE => 'us english'),    "SET LANGUAGE 'us english'", "Other text is quoted");
    is($D->fk_action_sql('set null'),                'SET NULL',                  "A foreign key action");
    is($D->fk_action_sql('restrict'),                'NO ACTION',                 "restrict is written as NO ACTION");

    is([$D->create_enum_sql(mood => ['happy', 'sad'])],     [],                                             "No enum types");
    is([$D->enum_column('mood', 'mood', ['happy', 'sad'])], ['nvarchar(5)', q{"mood" IN ('happy', 'sad')}], "An enum is a string with a check");

    my @sql = $D->create_table_sql(
        posts => {
            columns => [
                {name => 'id',      db_type => 'bigint', identity  => 1},
                {name => 'views',   db_type => 'int',    not_null  => 1, default => 0},
                {name => 'doubled', db_type => 'int',    generated => \'views * 2'},
            ],
            pk => ['id'],
        },
    );
    is(\@sql, [q{CREATE TABLE "posts" ("id" bigint IDENTITY(1,1), "views" int DEFAULT '0' NOT NULL, "doubled" AS (views * 2) PERSISTED, PRIMARY KEY ("id"))}], "A computed column has no type");
};

subtest no_temp_tables => sub {
    my $spec = {columns => [{name => 'id', db_type => 'int'}]};
    like(dies { $D->create_table_sql('t', $spec, temp => 1) },         qr/cannot use SQL Server temporary tables/, "create_table_sql(temp)");
    like(dies { $D->create_table_as_sql('t', 'SELECT 1', temp => 1) }, qr/cannot use SQL Server temporary tables/, "create_table_as_sql()");
    like(dies { $D->drop_sql('t', 'table', undef, temp => 1) },        qr/cannot use SQL Server temporary tables/, "drop_sql()");
    like(dies { $D->scan_temp(undef, 't') },                           qr/cannot use SQL Server temporary tables/, "scan_temp()");
    like(dies { $D->create_view_sql('v', 'SELECT 1', temp => 1) },     qr/has no temporary views/,                 "create_view_sql(temp)");
};

subtest scan_sql => sub {
    like($D->$_(undef, undef), qr/SCHEMA_ID\(\)/, "$_ reads the current schema") for qw/tables_sql fields_sql pk_sql unique_sql fk_sql/;
    like($D->fields_sql(undef, undef), qr/WHEN t\.name = 'timestamp' THEN 'rowversion'/,                      "rowversion is not called timestamp");
    like($D->fields_sql(undef, undef), qr/LEFT JOIN sys\.types\s+st ON st\.user_type_id = c\.system_type_id/, "CLR types, which have no system type row, are kept");
    is($D->bind_attrs({type => $_}), {TYPE => DBI::SQL_WVARCHAR()}, "$_ binds as text") for qw/geography geometry hierarchyid decimal numeric money smallmoney sql_variant/;
};

done_testing;
