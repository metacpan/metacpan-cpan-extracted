# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/Exasol.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test::Docker;

# The examples that need no database.
{
    my $exasol = DBIx::QuickORM::Dialect->for_name('exasol');

    # supports_savepoints
    {
        my $nests = $exasol->supports_savepoints;    # 0

        is($nests, 0, "no savepoints");
    }

    # supports_returning_insert
    {
        my $returning = $exasol->supports_returning_insert;    # 0

        is($returning, 0, "no RETURNING");
    }

    # temp_refused
    {
        my $why = $exasol->temp_refused;                       # 'Exasol has no temporary tables or views'

        is($why, 'Exasol has no temporary tables or views', "no temporary tables");
    }

    # reruns_failed_statements
    {
        my $reruns = $exasol->reruns_failed_statements;        # 0

        is($reruns, 0, "a failed statement is prepared again");
    }

    # bind_limit
    {
        my $max = $exasol->bind_limit;                         # 10000

        is($max, 10000, "the bind limit");
    }

    # limit_sql
    {
        my $page = $exasol->limit_sql(10, 20,    1);           # 'LIMIT 10 OFFSET 20'
        my $any  = $exasol->limit_sql(10, 20,    0);           # 'ORDER BY FALSE LIMIT 10 OFFSET 20'
        my $top  = $exasol->limit_sql(10, undef, 0);           # 'LIMIT 10'

        is([$page, $any, $top], ['LIMIT 10 OFFSET 20', 'ORDER BY FALSE LIMIT 10 OFFSET 20', 'LIMIT 10'], "the limit clauses");
    }

    # datetime_format
    {
        my ($parser, $formatter) = $exasol->datetime_format;    # DateTime::Format::MySQL twice

        is([$parser, $formatter], ['DateTime::Format::MySQL', 'DateTime::Format::MySQL'], "the formats");
    }

    # create_table_sql
    {
        my @sql = $exasol->create_table_sql(
            drafts => {
                columns => [
                    {
                        name     => 'id',
                        db_type  => 'DECIMAL(18,0)',
                        identity => 1,
                    },
                    {
                        name     => 'title',
                        db_type  => 'VARCHAR(200)',
                        not_null => 1,
                    },
                ],
                pk => ['id'],
            },
        );
        # ('CREATE TABLE "drafts" ("id" DECIMAL(18,0) IDENTITY, "title" VARCHAR(200) NOT NULL, PRIMARY KEY ("id"))')

        is(\@sql, ['CREATE TABLE "drafts" ("id" DECIMAL(18,0) IDENTITY, "title" VARCHAR(200) NOT NULL, PRIMARY KEY ("id"))'], "the table");
    }

    # identity_sql
    {
        my $identity = $exasol->identity_sql('drafts', {name => 'id'}, 0);    # 'IDENTITY'

        is($identity, 'IDENTITY', "an identity column");
    }

    # setting_sql
    {
        my $sql = $exasol->setting_sql(QUERY_TIMEOUT => 60);                  # 'ALTER SESSION SET QUERY_TIMEOUT = 60'

        is($sql, 'ALTER SESSION SET QUERY_TIMEOUT = 60', "a session setting");
    }

    # fk_action_sql
    {
        my $sql = $exasol->fk_action_sql('restrict');                         # ''

        is($sql, '', "restrict writes no clause");
    }

    # the others that croak
    {
        my $ok = eval { $exasol->generated_sql('"a" + 1'); 1 };               # croaks

        ok(!$ok, "no generated columns");
    }
}

my $db  = docker_db('exasol');
my $dbh = $db->connect;

# SYNOPSIS
my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for Exasol through DBD::ODBC

my $exasol = DBIx::QuickORM::Dialect->for_name('exasol');

isa_ok($dialect, ['DBIx::QuickORM::Dialect::Exasol'], "the dialect for Exasol through DBD::ODBC");

# init_session
{
    $dialect->init_session($dbh, 'UTC');

    my ($zone) = $dbh->selectrow_array('SELECT SESSIONTIMEZONE');    # 'UTC'

    is($zone, 'UTC', "the session's time zone");
}

# namespace
{
    my $ns = $dialect->namespace($dbh);                              # 'QORM'

    is($ns, 'QORM', "the current schema");
}

$dbh->do('CREATE TABLE "users" ("id" DECIMAL(18,0) IDENTITY PRIMARY KEY, "name" VARCHAR(50) NOT NULL)');
my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

# counted_write_sql
{
    my $users = $orm->db_map->table_ref('users');
    my $same  = $dialect->counted_write_sql($users, 'DELETE FROM "users" WHERE "id" = ?');    # unchanged
    my $merge = $dialect->counted_write_sql($users, 'DELETE FROM "users" WHERE "id" < ?');
    # MERGE INTO "users" "t" USING (SELECT ROWID AS "row" FROM "users" WHERE "id" < ?
    # ) "gone" ON "t".ROWID = "gone"."row" WHEN MATCHED THEN DELETE

    my $join = qq{\n) "gone" ON "t".ROWID = "gone"."row" WHEN MATCHED THEN DELETE};
    is($same,  'DELETE FROM "users" WHERE "id" = ?',                                                     "the DELETE");
    is($merge, qq{MERGE INTO "users" "t" USING (SELECT ROWID AS "row" FROM "users" WHERE "id" < ?$join}, "the MERGE");
}

# upsert_value_sql, upsert_write_sql
{
    my $users = $orm->db_map->table_ref('users');

    my $name = $dialect->upsert_value_sql('name');    # "_qorm_new"."new name"
    my ($head, $tail) = $dialect->upsert_write_sql($users, ['id', 'name'], ['(?, ?)'], ['id'], [['name', $name]]);
    # $head:
    # MERGE INTO "users"
    #     USING (WITH "rows" ("new id", "new name") AS (SELECT ?, ? FROM DUAL)
    #         SELECT CAST("new id" AS DECIMAL(18,0)) AS "new id",
    #             CAST("new name" AS VARCHAR(50) UTF8) AS "new name" FROM "rows") "_qorm_new"
    #     ON ("users"."id" = "_qorm_new"."new id")
    #     WHEN MATCHED THEN UPDATE SET "name" = "_qorm_new"."new name"
    #     WHEN NOT MATCHED THEN INSERT ("id", "name")
    #         VALUES ("_qorm_new"."new id", "_qorm_new"."new name")
    # $tail is empty

    my $row = 'WITH "rows" ("new id", "new name") AS (SELECT ?, ? FROM DUAL) SELECT CAST("new id" AS DECIMAL(18,0)) AS "new id", CAST("new name" AS VARCHAR(50) UTF8) AS "new name" FROM "rows"';
    is(
        $head,
        join(
            ' ',
            qq{MERGE INTO "users" USING ($row) "_qorm_new" ON ("users"."id" = "_qorm_new"."new id")},
            'WHEN MATCHED THEN UPDATE SET "name" = "_qorm_new"."new name"',
            'WHEN NOT MATCHED THEN INSERT ("id", "name") VALUES ("_qorm_new"."new id", "_qorm_new"."new name")',
        ),
        "the MERGE"
    );
    is([$name, $tail], ['"_qorm_new"."new name"', ''], "the proposed value, and an empty tail");
}

# last_insert_id
{
    my $id = $dialect->last_insert_id($dbh, 'users', 'id');    # undef: no transaction is open

    is($id, undef, "no insert id outside a transaction");
}

# error_kind
{
    local $dbh->{PrintError} = 0;

    eval { $dbh->do('INSERT INTO "users" ("name") VALUES (NULL)') };
    my $kind = $dialect->error_kind($dbh->err, $dbh->state, $dbh->errstr);    # 'not_null_violation'

    is($kind, 'not_null_violation', "the kind");
}

# pk_sql
{
    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh));              # [['users', 'id'], ...]

    is($rows, [['users', 'id']], "the primary keys");
}

# CONNECTING: the DSN is built as shown, then the docker server's DSN takes its place.
{
    my $driver = '/opt/exasol/odbc/lib/libexaodbc.so';
    my $host   = 'exasol.example.com/93CE58F7FC874232324B33F9B0CBD03C2EF13812667CA4DBB0100A7B4B132395:8563';
    my $dsn    = "dbi:ODBC:DRIVER={$driver};EXAHOST=$host;EXASCHEMA=app;CHARACTERDISPLAYSIZE=2";
    my $user   = 'app_user';
    my $pass   = 'app_password';

    is($dsn, "dbi:ODBC:DRIVER={/opt/exasol/odbc/lib/libexaodbc.so};EXAHOST=$host;EXASCHEMA=app;CHARACTERDISPLAYSIZE=2", "the DSN");
    ($dsn, $user, $pass) = $db->{spec}->{dsn}->($db->{port}, $db->{lib}, 1);

    my $orm = DBIx::QuickORM->new(
        connect => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1}) },
    );

    my $count = $orm->handle('users')->count;

    is($count, 0, "connected and queried");
}

done_testing;
