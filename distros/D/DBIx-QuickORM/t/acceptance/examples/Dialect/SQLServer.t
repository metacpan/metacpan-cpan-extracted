# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/SQLServer.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;
use utf8;

use lib 't/lib';

use DBI;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test::Docker;

my $db = docker_db('sqlserver');    # skips the test when the server cannot run

# The examples that need no database.
{
    my $sqlserver = DBIx::QuickORM::Dialect->for_name('sqlserver');

    # session_isolation_sql
    {
        my @sql = $sqlserver->session_isolation_sql('SERIALIZABLE');    # ('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE')

        is(\@sql, ['SET TRANSACTION ISOLATION LEVEL SERIALIZABLE'], "the session's level");
    }

    # supports_isolation
    {
        my $levels = $sqlserver->supports_isolation;                    # 1

        is($levels, 1, "levels");
    }

    # isolation_levels
    {
        my @levels = $sqlserver->isolation_levels;                      # ('READ UNCOMMITTED', 'READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE', 'SNAPSHOT')

        is(\@levels, ['READ UNCOMMITTED', 'READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE', 'SNAPSHOT'], "the standard levels and SNAPSHOT");
    }

    # savepoint_sql, rollback_to_savepoint_sql
    {
        my $open = $sqlserver->savepoint_sql('qorm_txn_2');                # 'SAVE TRANSACTION qorm_txn_2'
        my $undo = $sqlserver->rollback_to_savepoint_sql('qorm_txn_2');    # 'ROLLBACK TRANSACTION qorm_txn_2'

        is([$open, $undo], ['SAVE TRANSACTION qorm_txn_2', 'ROLLBACK TRANSACTION qorm_txn_2'], "the savepoint statements");
    }

    # supports_returning_insert, returning_write_sql
    {
        my $returning = $sqlserver->supports_returning_insert;                                                         # 1
        my $sql       = $sqlserver->returning_write_sql(delete => 'DELETE FROM "users"', ' WHERE "id" = ?', ['id']);
        # 'DELETE FROM "users" OUTPUT deleted."id" WHERE "id" = ?'

        is([$returning, $sql], [1, 'DELETE FROM "users" OUTPUT deleted."id" WHERE "id" = ?'], "writes return rows with OUTPUT");
    }

    # upsert_value_sql, upsert_write_sql
    {
        my $table = {name => 'users', fields => {email => {}, name => {}}};
        my $name  = $sqlserver->upsert_value_sql('name');    # _qorm_new."new name"
        my ($head, $tail) = $sqlserver->upsert_write_sql($table, ['email', 'name'], ['(?, ?)'], ['email'], [['name', $name]]);
        # $head:
        # MERGE INTO "users" WITH (HOLDLOCK)
        #     USING (VALUES (?, ?)) AS _qorm_new ("new email", "new name")
        #     ON ("users"."email" = _qorm_new."new email")
        #     WHEN MATCHED THEN UPDATE SET "name" = _qorm_new."new name"
        #     WHEN NOT MATCHED THEN INSERT ("email", "name")
        #         VALUES (_qorm_new."new email", _qorm_new."new name")
        # $tail: ;

        my ($same) = $sqlserver->upsert_write_sql($table, ['email'], ['(?)'], ['email'], []);
        is($name, '_qorm_new."new name"', "the proposed value");
        is(
            $head,
            join(
                ' ',
                'MERGE INTO "users" WITH (HOLDLOCK) USING (VALUES (?, ?)) AS _qorm_new ("new email", "new name") ON ("users"."email" = _qorm_new."new email")',
                'WHEN MATCHED THEN UPDATE SET "name" = _qorm_new."new name"',
                'WHEN NOT MATCHED THEN INSERT ("email", "name") VALUES (_qorm_new."new email", _qorm_new."new name")',
            ),
            "the MERGE"
        );
        is($tail, ';', "the end");
        unlike($same, qr/WHEN MATCHED/, "nothing changes a stored row without updates");
    }

    # lock_select_sql
    {
        my $sql = $sqlserver->lock_select_sql(posts => 'SELECT "id" FROM "posts" WHERE "views" > ?');
        # 'SELECT "id" FROM "posts" WITH (UPDLOCK, ROWLOCK) WHERE "views" > ?'

        is($sql, 'SELECT "id" FROM "posts" WITH (UPDLOCK, ROWLOCK) WHERE "views" > ?', "the lock hint after the table name");
    }

    # counted_write_sql
    {
        my $users = {name => 'users', triggers => 1};
        my $sql   = $sqlserver->counted_write_sql($users, 'DELETE FROM "users" WHERE "id" = ?');
        # DELETE FROM "users" WHERE "id" = ?
        # ; SELECT @@ROWCOUNT

        is($sql, qq{DELETE FROM "users" WHERE "id" = ?\n; SELECT \@\@ROWCOUNT}, "the row count for a table with a trigger");
    }

    # uuid_case
    {
        my $case = $sqlserver->uuid_case;    # 'upper'

        is($case, 'upper', "UUIDs in upper case");
    }

    # bind_limit, insert_rows_limit
    {
        my $binds = $sqlserver->bind_limit;           # 2000
        my $rows  = $sqlserver->insert_rows_limit;    # 1000

        is([$binds, $rows], [2000, 1000], "the limits");
    }

    # reruns_failed_statements
    {
        my $reruns = $sqlserver->reruns_failed_statements;    # 0

        is($reruns, 0, "a statement that failed is not run again");
    }

    # limit_sql
    {
        my $page = $sqlserver->limit_sql(10, 20,    1);    # 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY'
        my $any  = $sqlserver->limit_sql(10, undef, 0);
        # 'ORDER BY (SELECT NULL) OFFSET 0 ROWS FETCH NEXT 10 ROWS ONLY'

        is($page, 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY',                       "a page");
        is($any,  'ORDER BY (SELECT NULL) OFFSET 0 ROWS FETCH NEXT 10 ROWS ONLY', "an order that keeps the database's");
    }

    # error_kind
    {
        my $pre  = '[Microsoft][ODBC Driver 18 for SQL Server][SQL Server]';
        my $kind = $sqlserver->error_kind(1, '01000', "${pre}Cannot insert the value NULL into column 'name'");
        # 'not_null_violation'

        is($kind, 'not_null_violation', "the kind from the message");
    }

    # datetime_format
    {
        my ($parser, $formatter) = $sqlserver->datetime_format;    # ('DateTime::Format::Pg', undef)

        is([$parser, $formatter], ['DateTime::Format::Pg', undef], "the parser, and no formatter");
    }

    # db_type_map
    {
        my $time = $sqlserver->type_facts('datetimeoffset')->{time};    # 'timestamptz'

        is($time, 'timestamptz', "an instant");
    }

    # bind_attrs
    {
        my $attrs = $sqlserver->bind_attrs({type => 'datetimeoffset'});    # {TYPE => SQL_WVARCHAR}

        is($attrs, {TYPE => DBI::SQL_WVARCHAR()}, "datetimeoffset binds as text");
    }

    # binary_bind_attrs
    {
        my $attrs = $sqlserver->binary_bind_attrs;                         # undef

        is($attrs, undef, "no type for binary binds");
    }

    # affinity
    {
        my $flag = $sqlserver->affinity('bit');                            # 'boolean'
        my $raw  = $sqlserver->affinity('rowversion');                     # 'binary'

        is([$flag, $raw], ['boolean', 'binary'], "SQL Server's types");
    }

    # field_facts
    {
        my $id = $sqlserver->field_facts('int', undef, 1, undef, undef, 1);
        # db_fills 1, db_refuses_value 1

        is([@{$id}{qw/db_fills db_refuses_value/}], [1, 1], "an identity column refuses a value");
    }

    # identity_sql
    {
        my $sql = $sqlserver->identity_sql('posts', {name => 'id'}, 0);    # IDENTITY(1,1)

        is($sql, 'IDENTITY(1,1)', "identity");
    }

    # generated_sql
    {
        my $sql = $sqlserver->generated_sql('views * 2');                  # AS (views * 2) PERSISTED

        is($sql, 'AS (views * 2) PERSISTED', "a computed column");
    }

    # quote_binary
    {
        my $literal = $sqlserver->quote_binary(undef, "\xDE\xAD");         # 0xdead

        is($literal, '0xdead', "a binary literal");
    }

    # quote_literal
    {
        my $text = $sqlserver->quote_literal("caf\x{e9}");                 # N'café'

        is($text, "N'café'", "the N prefix");
    }

    # fk_action_sql
    {
        my $sql = $sqlserver->fk_action_sql('restrict');                   # NO ACTION

        is($sql, 'NO ACTION', "restrict is written as NO ACTION");
    }

    # setting_sql
    {
        my $sql = $sqlserver->setting_sql(LOCK_TIMEOUT => 5000);           # SET LOCK_TIMEOUT 5000

        is($sql, 'SET LOCK_TIMEOUT 5000', "SET with no =");
    }

    # enum_column
    {
        my ($type, $check) = $sqlserver->enum_column('mood', 'mood', ['happy', 'sad']);
        # 'nvarchar(5)' and q{"mood" IN ('happy', 'sad')}

        is([$type, $check], ['nvarchar(5)', q{"mood" IN ('happy', 'sad')}], "a string with a check");
    }

    # temp_refused
    {
        my $ok = eval { $sqlserver->create_table_as_sql(busy => 'SELECT 1', temp => 1); 1 };    # croaks with the reason

        ok(!$ok, "no temporary tables");
    }
}

my $dbh = $db->connect;
$dbh->do($_) for 'CREATE TABLE users (id int IDENTITY PRIMARY KEY, name nvarchar(50))', 'CREATE TABLE posts (id int PRIMARY KEY, user_id int REFERENCES users (id))';

# SYNOPSIS
my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::ODBC on SQL Server

my $sqlserver = DBIx::QuickORM::Dialect->for_name('sqlserver');

isa_ok($dialect, ['DBIx::QuickORM::Dialect::SQLServer'], "the dialect for DBD::ODBC on SQL Server");

# init_session
{
    $dialect->init_session($dbh, 'UTC');

    my $long = $dbh->{LongReadLen};    # 67108864

    is($long, 67108864, "LongReadLen is raised");
}

# namespace
{
    my $ns = $dialect->namespace($dbh);    # 'dbo'

    is($ns, 'dbo', "the default schema");
}

# scan_cache_key
{
    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

    like($key, qr/\0dbo\0qorm\z/, "the key ends with the schema and the database");
}

# write_count
{
    my $sqlserver = $dialect;
    my $table     = {triggers => 1};
    my $sth       = $dbh->prepare(q{INSERT INTO users (name) VALUES ('Ann'); SELECT @@ROWCOUNT, SCOPE_IDENTITY()});
    $sth->execute;

    my $count = $sqlserver->write_count($sth, $table);

    is($count, 1, "the row count the write selected");
    ok($sqlserver->last_insert_id($dbh, 'users', 'id', $sth), "and the key, kept for last_insert_id()");
}

# last_insert_id
{
    my $sqlserver = $dialect;
    my $id        = $sqlserver->last_insert_id($dbh, 'users', 'id');    # undef

    is($id, undef, "no key after the insert's own statement");
}

# pk_sql
{
    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, undef));    # [['posts', 'id'], ['users', 'id']]

    is([sort { $a->[0] cmp $b->[0] } @$rows], [['posts', 'id'], ['users', 'id']], "the primary keys");
}

# CONNECTING: the DSN is built as shown, then the docker server's DSN takes its place.
{
    require DBIx::QuickORM;

    my $driver = 'ODBC Driver 18 for SQL Server';
    my $dsn    = "dbi:ODBC:DRIVER={$driver};Server=sql.example.com,1433;Database=app;Encrypt=yes";
    my $user   = 'app_user';
    my $pass   = 'app_password';

    is($dsn, 'dbi:ODBC:DRIVER={ODBC Driver 18 for SQL Server};Server=sql.example.com,1433;Database=app;Encrypt=yes', "the DSN");
    ($dsn, $user, $pass) = $db->{spec}->{dsn}->($db->{port}, $db->{lib}, 1);

    my $orm = DBIx::QuickORM->new(
        connect => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1}) },
    );

    my $count = $orm->handle('users')->count;

    ok($count >= 0, "connected and queried");
}

# TABLES WITH TRIGGERS. The scan also finds the table of the next example.
{
    my $connect = sub { $db->connect };
    $dbh->do('CREATE TABLE places (id int IDENTITY PRIMARY KEY, name nvarchar(50), loc geography, node hierarchyid)');
    $dbh->do('CREATE TRIGGER users_upper ON users AFTER INSERT AS UPDATE users SET name = UPPER(name) WHERE id IN (SELECT id FROM inserted)');

    my $orm = DBIx::QuickORM->new(
        connect => $connect,
        rescan  => 1,
    );

    is($orm->db_map->table_ref('users')->{triggers},          1,     "the scan finds the trigger");
    is($orm->insert(users => {name => 'Bob'})->field('name'), 'BOB', "the row is read back after the trigger ran");
}

# GEOGRAPHY, GEOMETRY, AND HIERARCHYID FIELDS
{
    my $connect = sub { $db->connect };

    my $orm = DBIx::QuickORM->new(
        connect   => $connect,
        auto_omit => {db_types => ['geography', 'geometry']},
    );

    # reading the row back would fetch loc
    my $office = $orm->insert(places => {name => 'Office', loc => 'POINT(1 2)', node => '/1/2/'}, read_back => 'off');

    my $text = $orm->handle('places')->where({name => 'Office'})->fields({
        wkt  => \'loc.STAsText()',     # 'POINT (1 2)'
        path => \'node.ToString()',    # '/1/2/'
    })->only;

    ok($office->field('id'), "the insert returns the row with its key");
    is([$text->field('wkt'), $text->field('path')],                            ['POINT (1 2)', '/1/2/'], "the values as text");
    is($orm->handle('places')->where({name => 'Office'})->only->field('node'), '5B40',                   "a plain read returns the hex of the path");
}

done_testing;
