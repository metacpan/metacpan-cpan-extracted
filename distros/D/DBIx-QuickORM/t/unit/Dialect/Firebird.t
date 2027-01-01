# Test origin: AI
use Test2::V0;

use DateTime;
use lib 't/lib';
use DBIx::QuickORM::Test::StubConn;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Dialect::Firebird;

my $D = 'DBIx::QuickORM::Dialect::Firebird';
my $F = DBIx::QuickORM::Dialect->for_name('firebird');

isa_ok($F, [$D], "for_name('firebird') gives the Firebird dialect");
like(dies { $D->check_isolation('READ UNCOMMITTED') }, qr/^The Firebird dialect has no 'read uncommitted' isolation level/, "No read uncommitted");
is($D->supports_isolation,                      1,                                                     "Isolation levels");
is([$D->isolation_levels],                      ['READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE'], "three of them");
is($D->session_isolation_level,                 'REPEATABLE READ',                                     "A new session starts at the driver's snapshot");
is([$D->session_isolation_sql('SERIALIZABLE')], [],                                                    "No statement sets the level");

subtest root_transactions => sub {
    my $d    = $D->new;
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    $d->init_session_level(undef);
    $d->begin_root($conn, 'REPEATABLE READ');
    $d->commit_root($conn);
    is($conn->log, ['guard BEGIN (AutoCommit 1)', 'guard COMMIT (AutoCommit 0)', 'commit() (AutoCommit 0)'], "The driver opens the transaction, and a session starts at repeatable read, so no level is set");

    @{$conn->log} = ();
    $d->begin_root($conn, 'SERIALIZABLE');
    $d->rollback_root($conn);
    is(
        $conn->log,
        [
            'guard BEGIN (AutoCommit 1)',
            'fb_set_tx_param(-isolation_level snapshot_table_stability) (AutoCommit 1)',
            'guard ROLLBACK (AutoCommit 0)',
            'rollback() (AutoCommit 0)',
            'fb_set_tx_param(-isolation_level snapshot) (AutoCommit 1)',
        ],
        "Another level is set before the driver opens the transaction, and the session returns to its baseline after",
    );

    $conn->fail->{'fb_set_tx_param(-isolation_level snapshot) (AutoCommit 1)'} = 1;
    $conn->fail->{'fb_set_tx_param(-isolation_level snapshot)'}                = 1;
    $d->begin_root($conn, 'SERIALIZABLE');
    like(warnings { $d->commit_root($conn) }, [qr/^Could not return the session to its baseline isolation level after the transaction ended: Setting the isolation level failed: driver error/], "A failed return to the baseline only warns");
    is($conn->dbh->{AutoCommit}, 1, "after the transaction ended");
};

subtest _set_tx_isolation => sub {
    my @calls;
    my $dbh = mock {} => (add => [func => sub { shift; push @calls => [@_]; 1 }]);
    $D->_set_tx_isolation($dbh, $_) for 'READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE';
    is(
        \@calls,
        [
            [-isolation_level => ['read_committed', 'record_version'], 'fb_set_tx_param'],
            [-isolation_level => 'snapshot',                           'fb_set_tx_param'],
            [-isolation_level => 'snapshot_table_stability',           'fb_set_tx_param'],
        ],
        "Each level maps to the driver's isolation level"
    );
    like(dies { $D->_set_tx_isolation($dbh, 'READ UNCOMMITTED') }, qr/no 'read uncommitted' isolation level/, "Croaks for an unknown level");
};
is([$D->savepoint_sql('s1'), $D->release_savepoint_sql('s1'), $D->rollback_to_savepoint_sql('s1')],    ['SAVEPOINT s1', 'RELEASE SAVEPOINT s1', 'ROLLBACK TO SAVEPOINT s1'], "The standard savepoints");
is($D->insert_rows_limit,                                                                              1,                                                                    "One row per INSERT");
is($D->bind_limit,                                                                                     32767,                                                                "The parameter limit");
is([map { $D->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [1, 1, 1],                                                            "RETURNING everywhere");
is($D->supports_temp_views,                                                                            0,                                                                    "No temporary views");

subtest version => sub {
    is($F->unsupported, undef, "The newest version is supported");
    is(DBIx::QuickORM::Dialect->for_name('firebird', '5.0.0')->unsupported, undef,                                                             "and 5.0");
    is(DBIx::QuickORM::Dialect->for_name('firebird', '4.0.5')->unsupported, 'QuickORM needs Firebird 5.0 or later for RETURNING, found 4.0.5', "4.0 is not");

    my $dbh = mock {} => (add => [selectrow_array => sub { $_[1] =~ m/ENGINE_VERSION/ ? '5.0.4' : () }]);
    is($D->read_server_version($dbh), 5_000_004, "The version comes from ENGINE_VERSION");
};

subtest limit_sql => sub {
    is($F->limit_sql(10,    20,    1), 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY', "limit and offset");
    is($F->limit_sql(5,     undef, 0), 'FETCH NEXT 5 ROWS ONLY',                 "limit alone");
    is($F->limit_sql(undef, 3,     0), 'OFFSET 3 ROWS',                          "offset alone");
    is($F->limit_sql(undef, undef, 0), '',                                       "neither");
};

subtest init_session => sub {
    my @sql;
    my $dbh = mock {} => (add => [do => sub { push @sql => $_[1]; 1 }, quote => sub { "'$_[1]'" }]);
    $F->init_session($dbh, 'Asia/Tokyo');
    is(\@sql,                                                                 ["SET TIME ZONE 'Asia/Tokyo'"],                                            "The time zone is set");
    is({map { $_ => $dbh->{$_} } qw/fb_enable_utf8 fb_time_all LongReadLen/}, {fb_enable_utf8 => 1, fb_time_all => 'ISO', LongReadLen => 2_147_483_647}, "and the handle's attributes");

    @sql = ();
    $D->init_session($dbh, 'UTC');
    is(\@sql, ["SET TIME ZONE 'UTC'"], "A call on the class works too");
};

subtest namespace => sub {
    my $dbh = mock {} => (add => [selectrow_array => sub { $_[1] =~ m/DB_NAME/ ? '/data/app.fdb' : () }]);
    is($D->namespace($dbh), '/data/app.fdb', "The database is the namespace");
};

subtest text_to_db => sub {
    my $latin = "caf\xe9";
    $D->text_to_db($latin);
    ok(utf8::is_utf8($latin), "A Latin-1 string is upgraded");
    is($latin, "caf\x{e9}", "without changing its characters");

    my @plain = ('plain', undef, [1]);
    $D->text_to_db(@plain);
    is([utf8::is_utf8($plain[0]) ? 1 : 0, @plain[1, 2]], [0, undef, [1]], "ASCII, undef, and references are left alone");
};

subtest datetime => sub {
    is([$D->datetime_format], ['DateTime::Format::Pg', $D], "Pg parses, the dialect formats");

    my $dt = DateTime->new(year => 2026, month => 6, day => 1, hour => 12, minute => 3, second => 4, nanosecond => 123_456_789, time_zone => '+02:00');
    is($D->format_date($dt),        '2026-06-01',                     "a date");
    is($D->format_timestamp($dt),   '2026-06-01 12:03:04.1234',       "a timestamp, cut to four digits");
    is($D->format_timestamptz($dt), '2026-06-01 12:03:04.1234+02:00', "a timestamp with its offset");

    $dt->set_nanosecond(500_000_000);
    is($D->format_timestamp($dt), '2026-06-01 12:03:04.5', "trailing zeros dropped");
    $dt->set_nanosecond(50_000);
    is($D->format_timestamp($dt), '2026-06-01 12:03:04', "a fraction below a ten-thousandth is dropped");

    my $ny = DateTime->new(year => 2026, month => 1, day => 1, time_zone => 'America/New_York');
    is($D->format_timestamptz($ny), '2026-01-01 00:00:00-05:00', "a named zone is written as its offset");
};

subtest errors => sub {
    my %native = (-803 => 'unique_violation', -530 => 'foreign_key_violation', -297 => 'check_violation', -913 => 'deadlock');
    is($D->error_kind($_,    'S1000', 'x'),                                                            $native{$_},          "SQLCODE $_ is $native{$_}") for sort keys %native;
    is($D->error_kind(-625,  'S1000', 'validation error for column "T"."N", value "*** null ***"'),    'not_null_violation', "-625 with a null value is not null");
    is($D->error_kind(-625,  'S1000', 'validation error for column "T"."N", value "-1"'),              'check_violation',    "-625 with another value is a failed domain check");
    is($D->error_kind(1,     'S1000', 'You have not provided a value for non-nullable parameter #0.'), 'not_null_violation', "The driver's own NULL check");
    is($D->error_kind(-104,  'S1000', 'Token unknown'),                                                undef,                "Anything else has no kind");
    is($D->error_kind(undef, undef,   undef),                                                          undef,                "nor does nothing");
};

subtest affinity => sub {
    my %expect = (
        'INTEGER'                         => 'numeric',
        'INT128'                          => 'numeric',
        'DECFLOAT(34)'                    => 'numeric',
        'NUMERIC(10, 2)'                  => 'numeric',
        'DOUBLE PRECISION'                => 'numeric',
        'VARCHAR(30)'                     => 'string',
        'BLOB SUB_TYPE TEXT'              => 'string',
        'BLOB'                            => 'binary',
        'BLOB SUB_TYPE BINARY'            => 'binary',
        'blob sub_type 0 segment size 80' => 'binary',
        'CHAR(16) CHARACTER SET OCTETS'   => 'binary',
        'VARCHAR(8) CHARACTER SET OCTETS' => 'binary',
        'BINARY(16)'                      => 'binary',
        'VARBINARY(9)'                    => 'binary',
        'BOOLEAN'                         => 'boolean',
        'TIMESTAMP WITH TIME ZONE'        => 'string',
    );
    is($F->affinity($_),               $expect{$_},                                                                     "$_ is $expect{$_}") for sort keys %expect;
    is($F->field_facts('VARCHAR(30)'), {db_type => 'VARCHAR(30)', type => 'varchar', size => 30, affinity => 'string'}, "field_facts() reads the size");
};

subtest supports_returning_update => sub {
    my $asks = sub { $F->supports_returning_update({name => 'notes', fields => {id => $F->field_facts('INTEGER'), body => $F->field_facts(@_)}}) };
    is($asks->($_), 1, "An update of a table with $_ uses RETURNING") for 'VARCHAR(20)', 'BINARY(16)', 'NUMERIC(10, 2)', 'TIMESTAMP WITH TIME ZONE';
    is($asks->($_), 0, "$_: no RETURNING") for 'BLOB', 'BLOB SUB_TYPE TEXT', 'blob sub_type 0 segment size 80';
    is($asks->('long_text', 'BLOB SUB_TYPE TEXT'), 0, "nor for a domain that may hold a BLOB");
    is($asks->('amount',    'NUMERIC(12, 2)'),     1, "but for one of numbers");
};

subtest schema_building => sub {
    is($F->identity_sql('t', {name => 'id'}, 0), 'GENERATED BY DEFAULT AS IDENTITY', "identity");
    is($F->generated_sql('a * 2'),               'GENERATED ALWAYS AS (a * 2)',      "a computed column");
    is($F->fk_action_sql('restrict'),            'NO ACTION',                        "restrict is written as NO ACTION");
    is($F->fk_action_sql('Set Null'),            'SET NULL',                         "other actions as the base writes them");
    like(dies { $F->fk_action_sql('bogus') }, qr/'bogus' is not a foreign key action/, "and an unknown one croaks");
    is($F->quote_binary(undef, "\xDE\xAD\x00"),  "x'DEAD00'",            "a binary literal");
    is([$F->create_enum_sql(mood => ['happy'])], [],                     "No enum types");
    is($F->setting_sql('TIME ZONE', 'UTC'),      q{SET TIME ZONE 'UTC'}, "A setting has no =");

    my @sql = $F->create_table_sql(
        names => {
            columns => [
                {name => 'id',   db_type => 'integer',     identity => 1},
                {name => 'name', db_type => 'varchar(20)', collate  => 'UNICODE_CI', default => 'x', not_null => 1, unique => 1},
            ],
            pk => ['id'],
        },
    );
    is(\@sql, [q{CREATE TABLE "names" ("id" integer GENERATED BY DEFAULT AS IDENTITY, "name" varchar(20) DEFAULT 'x' NOT NULL UNIQUE COLLATE UNICODE_CI, PRIMARY KEY ("id"))}], "COLLATE goes at the end of the column");

    my $no_temp = qr/^Firebird has no temporary tables or views that belong to one connection/;
    like(dies { $F->create_table_sql(t => {columns => [{name => 'id', db_type => 'integer'}]}, temp => 1) }, $no_temp,                                         "No temporary tables");
    like(dies { $F->create_table_as_sql(t => 'SELECT 1 FROM rdb$database', temp => 1) },                     $no_temp,                                         "from a query either");
    like(dies { $F->drop_sql('t', 'table', undef, temp => 1) },                                              $no_temp,                                         "nothing temporary to drop");
    like(dies { $F->scan_temp(undef, 't') },                                                                 $no_temp,                                         "or to scan");
    like(dies { $F->create_view_sql(v => 'SELECT 1 FROM rdb$database', temp => 1) },                         qr/^The Firebird dialect has no temporary views/, "No temporary views");
};

subtest scan_sql => sub {
    like($F->tables_sql, qr/RDB\$SYSTEM_FLAG = 0/,  "Scans leave out system tables");
    like($F->fields_sql, qr/STARTING WITH 'RDB\$'/, "and give a domain's name as the type");
    like($_,             qr/^\s+SELECT /,           "Each scan query is a SELECT") for map { $F->$_ } qw/tables_sql fields_sql pk_sql unique_sql fk_sql/;
};

done_testing;
