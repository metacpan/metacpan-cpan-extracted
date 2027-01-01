# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::TypeMapper;
use DBIx::QuickORM::Test::StubConn;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Value qw/sql/;
use DBIx::QuickORM::Dialect::Exasol;
use DBIx::QuickORM::Type::Boolean;
use DBIx::QuickORM::Type::DateTime;
use DBIx::QuickORM::Type::JSON;
use DBIx::QuickORM::Type::UUID;

my $D = 'DBIx::QuickORM::Dialect::Exasol';

isa_ok($D,                                          ['DBIx::QuickORM::Dialect'], "Inherits the defaults");
isa_ok(DBIx::QuickORM::Dialect->for_name('exasol'), [$D],                        "for_name('exasol')");

subtest capabilities => sub {
    is($D->supports_savepoints,                                                                            0,         "No savepoints");
    is($D->supports_isolation,                                                                             0,         "No isolation levels");
    is($D->supports_temp_views,                                                                            0,         "No temporary views");
    is($D->bind_limit,                                                                                     10000,     "Bind limit");
    is([map { $D->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [0, 0, 0], "No RETURNING");
    like(dies { $D->check_isolation('SERIALIZABLE') },   qr/^The Exasol dialect cannot set a transaction isolation level, and was given 'serializable'\. Use 'server'\. Every Exasol transaction is serializable/, "No isolation level");
    like(dies { $D->check_isolation('READ COMMITTED') }, qr/^The Exasol dialect .*given 'read committed'.*Every Exasol transaction is serializable/,                                                               "check_isolation() says why, as on connecting");
};

subtest root_transactions => sub {
    my $d    = $D->new;
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    $d->begin_root($conn);
    $d->commit_root($conn);
    is($conn->log,               ['guard BEGIN (AutoCommit 1)', 'guard COMMIT (AutoCommit 0)', 'commit() (AutoCommit 0)'], "The driver opens and commits the transaction");
    is($conn->dbh->{AutoCommit}, 1,                                                                                        "and AutoCommit is back on after it");
};

subtest limit_sql => sub {
    is($D->limit_sql(10,    undef, 0), 'LIMIT 10',                                          "A limit needs no order");
    is($D->limit_sql(10,    20,    1), 'LIMIT 10 OFFSET 20',                                "An ordered offset");
    is($D->limit_sql(10,    20,    0), 'ORDER BY FALSE LIMIT 10 OFFSET 20',                 "An unordered offset gets an ORDER BY");
    is($D->limit_sql(undef, 5,     0), 'ORDER BY FALSE LIMIT 9223372036854775807 OFFSET 5', "An offset alone");
};

subtest upsert => sub {
    my $t = {name => 't', fields => {a => {db_type => 'BOOLEAN'}, b => {}}};
    is($D->supports_upsert($t),               1, "A table can be written with MERGE");
    is($D->supports_upsert({%$t, view => 1}), 0, "but not a view");
    is($D->supports_upsert($t, undef, [], {values => {a => 1, b => sql('x')}}), 0, "nor a row with an sql() value");
    my ($head) = $D->upsert_write_sql($t, ['a', 'b'], ['(?, ?)', '(?, UPPER(?))'], ['a'], []);
    like($head, qr/\Q(SELECT ?, ? FROM DUAL UNION ALL SELECT ?, UPPER(?) FROM DUAL)\E/, "One SELECT for each row");
    like($head, qr/\QSELECT CAST("new a" AS BOOLEAN) AS "new a", "new b" FROM\E/,       "A field without a known type is not cast");
};

subtest counted_write_sql => sub {
    my %fields = map { $_ => {name => $_, affinity => $_ eq 'live' ? 'boolean' : 'numeric'} } qw/id age live a"b/;
    my $t      = {name => 'logs', fields => \%fields};
    my $write  = sub { $D->counted_write_sql($t, $_[0]) };

    for my $where (q{"id" = ?}, q{( "age" = ? )}, q{( ( "age" = ? AND "a""b" = ? ) )}, q{"id" = ? AND "age" = ?;}, q{"age" < 5}, q{"live" = TRUE}) {
        my $sql = qq{DELETE FROM "logs" WHERE $where};
        is($write->($sql), $sql, "Exasol prepares this DELETE: $where");
    }
    for my $where (q{( "age" < ? )}, q{"id" IN (?, ?)}, q{( ( "age" = ? OR "age" = ? ) )}, q{( NOT ( "age" = ? ) )}, q{"live" = ?}, q{"age" > ? -- old}, q{"age" > ? OR "id" = ';'}) {
        is(
            $write->(qq{DELETE FROM "logs" WHERE $where}),
            qq{MERGE INTO "logs" "t" USING (SELECT ROWID AS "row" FROM "logs" WHERE $where\n) "gone" ON "t".ROWID = "gone"."row" WHEN MATCHED THEN DELETE},
            "but not this one: $where",
        );
    }
    is($write->(q{DELETE FROM "logs" WHERE "age" < ?;}), $write->(q{DELETE FROM "logs" WHERE "age" < ?}), "The MERGE leaves out a semicolon at the end");
    for my $sql (q{DELETE FROM "logs"}, q{UPDATE "logs" SET "age" = ? WHERE "age" < ?}, q{INSERT INTO "logs" ("age") VALUES (?)}, q{DELETE FROM "other" WHERE "age" < ?}) {
        is($write->($sql), $sql, "Left alone: $sql");
    }
};

subtest init_session => sub {
    my @sql;
    my $dbh = mock {Driver => {Name => 'Exasol'}} => (add => [do => sub { push @sql => $_[1]; 1 }]);
    $D->init_session($dbh, "Its'zone");
    is(
        \@sql,
        [
            q{ALTER SESSION SET TIME_ZONE = 'Its''zone'},
            q{ALTER SESSION SET NLS_DATE_FORMAT = 'YYYY-MM-DD'},
            q{ALTER SESSION SET NLS_TIMESTAMP_FORMAT = 'YYYY-MM-DD HH24:MI:SS.FF6'},
            q{ALTER SESSION SET HASHTYPE_FORMAT = 'UUID'},
        ],
        "The zone is quoted, then the formats are set",
    );
    is($dbh->{odbc_putdata_start}, undef, "No attribute of DBD::ODBC is set for another driver");

    $dbh->{Driver} = {Name => 'ODBC'};
    $D->init_session($dbh, 'UTC');
    is($dbh->{odbc_putdata_start}, 8_000_001, "DBD::ODBC sends every value whole");
};

subtest session_reads => sub {
    my (@sql, @binds, @cached);
    my %answer = (
        'SELECT CURRENT_SCHEMA'                                                             => 'QORM',
        q{SELECT PARAM_VALUE FROM EXA_METADATA WHERE PARAM_NAME = 'databaseProductVersion'} => '2026.2.0-nano.9',
    );
    my $dbh = mock {AutoCommit => 1} => (
        add => [
            prepare_cached  => sub { push @cached => $_[1]; $_[1] },
            selectrow_array => sub {
                my ($self, $sql, undef, @b) = @_;
                push @sql   => $sql;
                push @binds => \@b;
                return $answer{$sql} // 7;
            },
        ],
    );

    is($D->namespace($dbh),           'QORM',        "The namespace is CURRENT_SCHEMA");
    is($D->read_server_version($dbh), 2_026_002_000, "The version from EXA_METADATA");

    @sql = ();
    is($D->last_insert_id($dbh, 'users', 'id'), undef, "No insert id outside a transaction");
    is(\@sql,                                   [],    "and no query for it");

    $dbh->{AutoCommit} = 0;
    is($D->last_insert_id($dbh, 'users', 'id'), 7, "Inside a transaction, the identity counter");
    like($sql[0], qr/SELECT COLUMN_IDENTITY FROM EXA_ALL_COLUMNS WHERE COLUMN_SCHEMA = CURRENT_SCHEMA AND COLUMN_TABLE = \? AND COLUMN_NAME = \?/, "read from EXA_ALL_COLUMNS");
    is($binds[-1], ['users', 'id'], "for the table and field");
    is(\@cached,   \@sql,           "with a statement that is prepared once");
};

subtest error_kind => sub {
    is($D->error_kind(1, '27001', 'x'), 'not_null_violation',    "27001");
    is($D->error_kind(1, '27002', 'x'), 'unique_violation',      "27002 (primary key)");
    is($D->error_kind(1, '27003', 'x'), 'foreign_key_violation', "27003");

    my %messages = (
        'constraint violation - not null (column name in table par)'                            => 'not_null_violation',
        'constraint violation - primary key (SYS_1 on table par)'                               => 'unique_violation',
        'constraint violation - foreign key (SYS_2 on table chi)'                               => 'foreign_key_violation',
        'GlobalTransactionRollback msg: Transaction collision: automatic transaction rollback.' => 'serialization_failure',
        'GlobalTransactionRollback msg: data exception - string data, right truncation.'        => undef,
        'object "nope" not found'                                                               => undef,
    );
    is($D->error_kind(1,     undef,   $_),                                                                                                          $messages{$_},      "Kind from the message: $_") for sort keys %messages;
    is($D->error_kind(1,     '42X91', 'Exception when finishing statement with handle 1 : constraint violation - primary key (SYS_1 on table pe)'), 'unique_violation', "A second run of a statement reports 42X91, so the message decides");
    is($D->error_kind(1,     '40001', 'GlobalTransactionRollback msg: data exception - string data, right truncation.'),                            undef,              "40001 alone is no serialization failure");
    is($D->error_kind(undef, undef,   undef),                                                                                                       undef,              "Nothing to go on");
};

subtest schema_building => sub {
    my $spec = {
        columns => [
            {name => 'id',    db_type => 'DECIMAL(18,0)', identity => 1},
            {name => 'title', db_type => 'VARCHAR(200)',  not_null => 1, default => "it's"},
        ],
        pk => ['id'],
    };
    is(
        [$D->create_table_sql(drafts => $spec)],
        [q{CREATE TABLE "drafts" ("id" DECIMAL(18,0) IDENTITY, "title" VARCHAR(200) DEFAULT 'it''s' NOT NULL, PRIMARY KEY ("id"))}],
        "A table with an identity key",
    );

    like(dies { $D->create_table_sql(drafts => $spec, temp => 1) }, qr/^Exasol has no temporary tables/, "No temporary tables");
    like(dies { $D->create_table_sql(drafts => {%$spec, uniques => [{columns => ['title']}]}) },                          qr/^Exasol has no unique constraints, so the table 'drafts'/,                              "No unique keys");
    like(dies { $D->create_table_sql(drafts => {%$spec, columns => [{name    => 'a', db_type => 'INT', unique => 1}]}) }, qr/^Exasol has no unique constraints/,                                                     "No unique column");
    like(dies { $D->create_table_sql(drafts => {%$spec, checks  => [{sql     => \'1 = 1'}]}) },                           qr/^Exasol has no check constraints/,                                                      "No checks");
    like(dies { $D->create_table_sql(drafts => {%$spec, indexes => [{columns => ['title']}]}) },                          qr/^Exasol has no CREATE INDEX, so the table 'drafts' cannot have the index on \(title\)/, "No indexes");

    is(
        [$D->create_table_sql(drafts => {%$spec, indexes => [{columns => ['title'], dialect => {exasol => undef}}]})],
        [q{CREATE TABLE "drafts" ("id" DECIMAL(18,0) IDENTITY, "title" VARCHAR(200) DEFAULT 'it''s' NOT NULL, PRIMARY KEY ("id"))}],
        "An index skipped on Exasol",
    );
    is(
        ($D->create_table_sql(drafts => {%$spec, indexes => [{columns => ['title'], dialect => {exasol => \'ENFORCE LOCAL INDEX ON "drafts" ("title");'}}]}))[1],
        'ENFORCE LOCAL INDEX ON "drafts" ("title")',
        "An index given as Exasol's SQL is kept",
    );

    is($D->foreign_key_sql({columns => ['a'], table => 't', their_columns => ['id']}), 'FOREIGN KEY ("a") REFERENCES "t" ("id")', "A foreign key");
    is($D->setting_sql(QUERY_TIMEOUT     => 60),    'ALTER SESSION SET QUERY_TIMEOUT = 60',         "A setting");
    is($D->setting_sql(NLS_DATE_LANGUAGE => 'ENG'), q{ALTER SESSION SET NLS_DATE_LANGUAGE = 'ENG'}, "A text setting");

    like(dies { $D->fk_action_sql('cascade') }, qr/^Exasol has no foreign key actions/, "No foreign key actions");
    is($D->fk_action_sql($_), '', "$_ writes no clause") for 'restrict', 'no action';
    for my $action ('restrict', 'no action') {
        my $fk = {columns => ['a'], table => 't', their_columns => ['id'], on_delete => $action, on_update => $action};
        is($D->foreign_key_sql($fk),            'FOREIGN KEY ("a") REFERENCES "t" ("id")',                       "$action: the foreign key has no ON clause");
        is($D->add_foreign_key_sql(kid => $fk), 'ALTER TABLE "kid" ADD FOREIGN KEY ("a") REFERENCES "t" ("id")', "$action: nor when added to a table");
    }
    like(dies { $D->generated_sql('a * 2') },                          qr/^Exasol has no generated columns/, "No generated columns");
    like(dies { $D->collate_sql('UTF8_BIN') },                         qr/^Exasol has no collations/,        "No collations");
    like(dies { $D->create_enum_sql('mood', ['a']) },                  qr/^Exasol has no enum types/,        "No enum types");
    like(dies { $D->enum_column('mood', 'mood', ['a'], temp => 1) },   qr/^Exasol has no enum types/,        "No enum columns");
    like(dies { $D->create_table_as_sql('t', 'SELECT 1', temp => 1) }, qr/^Exasol has no temporary tables/,  "No CREATE TABLE AS for temporary tables");
    like(dies { $D->drop_sql('t', 'table', undef, temp => 1) },        qr/^Exasol has no temporary tables/,  "No temporary drops");
    like(dies { $D->create_view_sql('v', 'SELECT 1', temp => 1) },     qr/has no temporary views/,           "No temporary views");
    like(dies { $D->quote_binary(undef, "\x00") },                     qr/cannot write a binary value/,      "No binary literals");
};

subtest scan => sub {
    my $dbh = mock {} => ();
    like($D->$_($dbh),                   qr/CURRENT_SCHEMA|WHERE FALSE/,               "$_ reads the current schema") for qw/tables_sql fields_sql pk_sql unique_sql fk_sql/;
    like(dies { $D->scan($dbh, 'tmp') }, qr/^Exasol has no temporary tables or views/, "scan() refuses a temporary name");

    my %facts = (
        'VARCHAR(100) UTF8'                 => {type => 'varchar',                        size     => 100, affinity => 'string'},
        'CHAR(3) ASCII'                     => {type => 'char',                           size     => 3,   affinity => 'string'},
        'DECIMAL(18,0)'                     => {type => 'decimal',                        size     => 18,  affinity => 'numeric'},
        'DOUBLE'                            => {type => 'double',                         affinity => 'numeric'},
        'BOOLEAN'                           => {type => 'boolean',                        affinity => 'boolean'},
        'DATE'                              => {type => 'date',                           affinity => 'string', time     => 'date'},
        'TIMESTAMP(3)'                      => {type => 'timestamp',                      size     => 3,        affinity => 'string', time => 'timestamp'},
        'TIMESTAMP(6) WITH LOCAL TIME ZONE' => {type => 'timestamp with local time zone', size     => 6,        affinity => 'string', time => 'timestamptz_local'},
        'HASHTYPE(16 BYTE)'                 => {type => 'hashtype',                       size     => 16,       affinity => 'string'},
    );
    for my $db_type (sort keys %facts) {
        is($D->new->field_facts($db_type), {db_type => $db_type, %{$facts{$db_type}}}, "Facts for $db_type");
    }
};

subtest datetime => sub {
    is([$D->datetime_format],                                          ['DateTime::Format::MySQL', 'DateTime::Format::MySQL'], "MySQL's formats");
    is($D->new->field_facts('timestamp with local time zone')->{time}, 'timestamptz_local',                                    "A local time zone timestamp holds an instant of the session zone");
};

subtest type_entries => sub {
    my $exasol = DBIx::QuickORM::Dialect->for_name('exasol');
    my $type   = sub { column_for("DBIx::QuickORM::Type::$_[0]", $exasol) };
    is($type->('Boolean'),  'boolean',                           "Boolean");
    is($type->('DateTime'), 'TIMESTAMP(6) WITH LOCAL TIME ZONE', "DateTime");
    is($type->('JSON'),     'VARCHAR(2000000) UTF8',             "JSON");
    is($type->('UUID'),     'HASHTYPE(16 BYTE)',                 "UUID");
    ok(takes('DBIx::QuickORM::Type::DateTime', $exasol, posted => 'timestamp with local time zone'), "DateTime claims local time zone timestamps");
};

done_testing;
