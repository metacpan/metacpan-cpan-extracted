package DBIx::QuickORM::Manual::Dialects;
use strict;
use warnings;

our $VERSION = '0.000033';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Dialects - What differs between PostgreSQL, MySQL, MariaDB, SQLite, and DuckDB, and what it means for your code.

=head1 DESCRIPTION

The ORM hides most database differences. Here is what still affects your
code, at a glance:

=over 4

=item PostgreSQL

PostgreSQL is the baseline, so everything on these pages works as shown.
Compare-and-swap fails on a C<json> column, which has no C<=> (C<jsonb>
has). Behind a pooler in transaction mode, such as PgBouncer, set
C<< pg_server_prepare => 0 >> in the attributes of the connection: the ORM
reuses prepared statements.

=item MySQL and MariaDB

Both connect through L<DBD::MariaDB>. L<DBD::mysql> is not supported. MySQL
has no C<RETURNING>, and QuickORM uses MariaDB's on C<INSERT> and C<DELETE>
only (L</RETURNING>). Neither has temporary views, and a rollback does not
undo creating or dropping a temporary table, which the ORM makes up for.
Named time zones need the server's time zone tables. MySQL compares a
C<JSON> column with a text bind as a JSON string, and MariaDB stores
C<JSON> as C<longtext> (L</JSON>).

=item SQLite

No C<async> or C<aside>, no isolation levels to set, and no session time
zone. Values are bound as text. QuickORM opens no second connection to an
in-memory database. Schema building croaks for tables that reference each
other.

=item DuckDB

No savepoints, no C<async> or C<aside>, no isolation levels to set, and no
foreign key actions. QuickORM opens no second connection. Errors are
classified from their message, and time zones work by name only. Schema
building croaks for tables that reference each other.

=back

L</DIFFERENCES THE ORM HIDES> lists what the ORM makes the same everywhere,
and how.

=head1 SCHEMA

The examples use PostgreSQL and this schema:

=for highlighter language=sql

    CREATE TABLE users (
        id          SERIAL PRIMARY KEY,
        name        TEXT NOT NULL,
        email       TEXT UNIQUE,
        prefs       JSON,
        referred_by INTEGER REFERENCES users (id),
        created     TIMESTAMP NOT NULL DEFAULT now()
    );

    CREATE TABLE posts (
        id      SERIAL PRIMARY KEY,
        user_id INTEGER NOT NULL REFERENCES users (id),
        title   TEXT NOT NULL,
        views   INTEGER NOT NULL DEFAULT 0
    );

=head1 ASKING THE DIALECT

=for highlighter language=perl

    my $dialect = $orm->connection->dialect;

    # 'PostgreSQL', 'MySQL', 'MariaDB', 'SQLite', or 'DuckDB'
    my $name = $dialect->name;

    # 170004 for PostgreSQL 17.4 (its own number), and elsewhere
    # major * 1_000_000 + minor * 1_000 + patch: 8000036 for MySQL 8.0.36
    my $version = $dialect->server_version;

    # branch on a capability, not a name
    my $whole = $dialect->supports_returning_update ? 'the row' : 'its key';

The capabilities: C<supports_returning_insert>, C<supports_returning_update>,
C<supports_returning_delete>, C<supports_savepoints>, C<supports_isolation>,
C<supports_async>, C<supports_second_connection($dbh)>,
C<supports_temp_views>, C<temp_ddl_transactional>, C<having_uses_alias>, and
C<bind_limit>. The dialect tells MySQL from MariaDB by the server's version
string, which names MariaDB.

=head1 RETURNING

With C<RETURNING>, C<insert> and a row's C<update> hand back the written row
(its default fields and the fields written, and for an update the fields the
row held), so the row object holds them. QuickORM uses it on every statement
on PostgreSQL, SQLite, and DuckDB, and on C<INSERT> and C<DELETE> on MariaDB
(L</Rows written without RETURNING>). MySQL has none.

    my $ann = $orm->insert(users => {
        name  => 'Ann',
        email => 'ann@example.com',
    });
    $ann->update({name => 'Ann B'});

    # every field, but on MySQL, and on MariaDB after an update, only id
    my @have = sort keys %{$ann->row_data};

    # 'Ann B' everywhere: a field the row lacks is fetched when read
    my $name = $ann->field('name');

Without C<RETURNING> a written row holds only its primary key, and fetches a
missing field when first read (C<< $row->fields(@names) >> fetches several in
one query). So:

=over 4

=item *

C<cas_update> croaks after an update (on MySQL, after an insert too) until
the fields it compares are read again (L<DBIx::QuickORM::Role::Row>).

=item *

C<insert> on MySQL, unless in void context: a table with no primary key
needs C<< as_given => 1 >>. A compound key must be given whole, after any
UUID key fields the ORM generates. A single-field key comes from the last
insert id, which only C<AUTO_INCREMENT> sets. When there is none, the insert
croaks after the row is written.

=item *

C<insert_many> on MySQL needs every row to carry its whole primary key to
return the rows, unless called with C<< count => 1 >> or in void context
(L<DBIx::QuickORM::Manual::BulkInsert>).

=item *

A row's C<update> that sets a primary key field to C<sql()> croaks on MySQL
and MariaDB, since the new key could not be read back.

=item *

C<< $h->delete(mark_deleted => 1) >> on MySQL runs a C<SELECT ... FOR UPDATE>
of the keys, then the C<DELETE>, in a transaction of its own when none is
open. At C<read committed> a row another session commits between the two
may be deleted unmarked (L<DBIx::QuickORM::Handle/Writing>).

=back

QuickORM needs MariaDB 10.5 or later (C<INSERT ... RETURNING>) and an SQLite
library of 3.35 or later. Connecting to an older one croaks, naming the
version found. The DBD::SQLite QuickORM requires bundles a newer SQLite, but a
DBD::SQLite built against an older system library (as some operating system
packages are) is refused.

=head1 TRANSACTIONS

DuckDB has no savepoints, so a transaction inside another croaks there.
C<insert_many> and C<find_or_insert> inside a transaction use that
transaction as it is (on the other databases they take a savepoint), so a
failed insert leaves it unusable.

    my $nested = eval {
        $orm->txn(sub {
            # a savepoint. DuckDB has none, so this croaks
            $orm->txn(sub { $orm->insert(users => {name => 'Bob'}) });
        });
        1;
    };

On PostgreSQL, MySQL, and MariaDB every root transaction states its level,
C<read committed> unless the ORM or the C<txn> call names another
(L</Isolation level>). On SQLite and DuckDB a level croaks
(L<DBIx::QuickORM::Manual::Transactions/ISOLATION>).

With C<binlog_format=STATEMENT>, the MySQL family refuses writes at C<read
committed>: switch the server to C<ROW> or C<MIXED>, or give the ORM
C<< isolation => 'repeatable read' >>. Under C<< isolation => 'server' >>
they run at the server's default, usually C<repeatable read>, where
C<find_or_insert> may not see a row another session committed after its
transaction began.

After a statement fails, the transaction can only be rolled back, on every
database (L</Failed statements in a transaction>).

=head1 BACKGROUND QUERIES AND FORKING

C<async> and C<aside> need PostgreSQL, MySQL, or MariaDB. C<aside>,
C<forked>, and a forked child using the ORM at all need a second connection
to the same data, and QuickORM opens one only to a server or a database file:
not to DuckDB, not to an in-memory SQLite database (a shared-cache
C<file::memory:> URI included), and not for an ORM given a C<dbh>.

    my $memory = DBIx::QuickORM->new(
        connect => sub { DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1}) },
    );

    # croaks: no second connection can reach this SQLite database
    my $ok = eval { $memory->handle(\'SELECT 1 AS one')->forked->iter; 1 };

C<can_async>, C<can_aside>, and C<can_forked> say whether a mode can run
here. A forked child reconnects on its first use of the ORM and leaves the
parent's session alone (L</Forked children>,
L<DBIx::QuickORM::Manual::Background>).

Cancelling an async query aborts the enclosing transaction on PostgreSQL,
and blocks until the query ends on MySQL and MariaDB
(L</Cancelling an async query>). On some platforms a child forked while a
PostgreSQL async query is pending may crash on exit
(L<https://github.com/bucardo/dbdpg/issues/218>).

=head1 TEMPORARY TABLES AND VIEWS

Temporary tables and views (L<DBIx::QuickORM::Manual::TempTables>) work the
same everywhere, with these differences:

=over 4

=item *

MySQL and MariaDB have no temporary views, so C<temp_view> croaks there.

=item *

Creating and dropping roll back with the transaction everywhere
(L</Temporary tables in transactions>).

=item *

An enum column is C<text> with a C<CHECK>, except on MySQL and MariaDB
(L</Enums in temporary tables>).

=item *

Foreign keys declared through the builder are links in the ORM's map only
(L</Foreign keys of temporary tables>).

=item *

MySQL cannot open one temporary table twice in a query, so a self-join of
one fails with "Can't reopen table". MariaDB can.

=item *

Identity columns, generated columns, and C<using> differ as in schema
building (L</SCHEMA BUILDING>).

=item *

Dropping a temporary table that a temporary view reads from: PostgreSQL
refuses, while SQLite and DuckDB leave a view that fails when used.

=back

=head1 SCANNING

The scan (see C<new> in L<DBIx::QuickORM>) reads one schema:
C<current_schema()> on PostgreSQL, C<DATABASE()> on MySQL and MariaDB (the
connection croaks when none is selected), C<main> on SQLite (not attached
databases), and the current database and schema on DuckDB. It finds views
everywhere, and PostgreSQL's materialized views. Beyond that:

=over 4

=item *

Unique keys it cannot use are left out: partial and expression indexes,
MySQL prefix indexes, and DuckDB indexes over expressions.

=item *

SQLite applies its affinity rules: a column with no declared type has
C<binary> affinity, and an unknown type name C<numeric>. A temporary table
made from a query on SQLite keeps few column types.

=item *

DuckDB's catalog does not mark generated columns, so the ORM does not know
the database computes them.

=item *

Array fields (PostgreSQL arrays, DuckDB lists) are never autotyped, and
MariaDB's C<JSON> is autotyped by name only (L</JSON>).

=back

The ORM reads each catalog into the same map (L</Schema scanning>).

=head1 SCHEMA BUILDING

Schema building (L<DBIx::QuickORM::Manual::SchemaBuilding>) writes one
definition for every database. What differs:

=over 4

=item *

Enums (L</Enums in schema building>).

=item *

Tables that reference each other get their keys after, with C<ALTER TABLE>.
SQLite and DuckDB cannot add a key to a table, so they croak there. Foreign
key actions croak on DuckDB, which has none.

=item *

C<identity>: PostgreSQL 10 or later. On MySQL and MariaDB the column must be
a key, and on SQLite the sole primary key, declared C<integer>
(L</Identity columns>). C<generated> is stored, except on DuckDB, which
computes it on read, and PostgreSQL needs 12 or later.

=item *

C<using> (the index type) works on PostgreSQL, MySQL, and MariaDB, and croaks
on SQLite and DuckDB. On MySQL and MariaDB the index declarations go inside
C<CREATE TABLE>, and an index given as a whole statement runs after it.

=item *

C<extension> works on PostgreSQL and DuckDB only (L</Settings and extensions>).

=item *

Collation names differ on every database. PostgreSQL's is quoted, the others
are written as given.

=item *

A per-database value (C<db_type>, C<collate>, C<indexed>, C<schema_sql>,
C<view_sql>) is looked up by the exact dialect, then C<any_mysql> (MySQL and
MariaDB), then C<any>. So C<mysql> is MySQL's alone, and C<mariadb>
MariaDB's alone.

=back

=head1 COLUMN TYPES

The types pick a column type per database, for schema building and
temporary tables:

=over 4

=item UUID

C<uuid>, or C<binary(16)> on MySQL and on MariaDB before 10.7 (L</UUIDs>).

=item JSON

C<jsonb> on PostgreSQL 9.4 and later, C<json> elsewhere.

=item DateTime

C<timestamptz> on PostgreSQL and DuckDB, which holds an instant. On MySQL and
MariaDB C<datetime(6)>, and on SQLite C<datetime>: wall clocks with no zone.
For an instant there, give C<db_type> (C<timestamp> on MySQL and MariaDB).

=back

C<build_sql> with no C<version> writes for the newest server. Give the
version you run (My::ORM is the one in L</Enums in schema building>):

    # `token` uuid
    my $new = My::ORM->build_sql(dialect => 'mariadb');

    # `token` binary(16): MariaDB 10.6 has no uuid type
    my $old = My::ORM->build_sql(dialect => 'mariadb', version => '10.6');

Booleans are not converted. A C<BOOLEAN> reads back as 1 when true, and as 0
when false, except on DuckDB, which gives an empty string. MySQL and MariaDB
store it as C<tinyint(1)>, so the scan sees a number there.

=head1 TIME ZONES

The ORM's C<time_zone> (default C<UTC>) becomes the session time zone on
PostgreSQL, MySQL, MariaDB, and DuckDB (L</Session time zone>). SQLite has
none.

    my $ny = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # a floating DateTime written to a timestamp with time zone is taken to be in it
        time_zone   => 'America/New_York',
    );

On MySQL and MariaDB a named zone needs the server's time zone tables
(C<mysql_tzinfo_to_sql>). Without them the connection fails with C<Unknown
or incorrect time zone>. An offset always works there. DuckDB is the
reverse: names only, and an offset fails.

    my $maria = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # MySQL and MariaDB without time zone tables (DuckDB takes names only)
        time_zone   => '+05:30',
    );

Which columns hold an instant, and the exceptions, are in L</Instants>.

=head1 JSON

PostgreSQL C<json>:

    my $cy = $orm->insert(users => {
        name  => 'Cy',
        prefs => {theme => 'dark'},
    });

    # undef: json has no = operator, so the database raises an error ($@)
    my $compared = eval { $cy->update({name => 'Cy B'}, cas => ['prefs']) };
    $cy->update({name => 'Cy B'}, cas => ['name']);    # compare a plain field instead

Compare-and-swap (C<cas_update>, or C<cas> on C<update>, see
L<DBIx::QuickORM::Manual::Caching>) compares with C<=>. PostgreSQL C<json>
has no C<=> (C<jsonb> does). MySQL takes a text bind compared with a C<JSON>
column as a JSON string, not as parsed JSON, so a stored object or array
never equals it, and the C<cas> misses and returns undef.

MariaDB stores C<JSON> as C<longtext> with a validity check, so autotype
claims such a column by name only (C<json> as a word of the name, such as
C<prefs_json>). Name the type yourself:

    my $maria_json = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # MariaDB: a JSON column is longtext to the scan
        types       => {users => {prefs => 'JSON'}},
    );

L<DBD::MariaDB> returns a MySQL C<JSON> column as UTF-8 bytes. The JSON type
decodes them, but C<raw_field>, or a C<JSON> column left untyped, sees the
bytes.

=head1 ERRORS

    my $ok = eval {
        $orm->insert(users => {
            name  => 'Dup',
            email => 'ann@example.com',    # taken: Ann's, from RETURNING above
        });
        1;
    };
    my $err  = $@;
    my $kind = $err->kind;    # 'unique_violation' on every database

    # '23505' on PostgreSQL, '23000' on MySQL and MariaDB, 'S1000' on SQLite and DuckDB
    my $state = $err->state;

    # 7 on PostgreSQL, 1062 on MySQL and MariaDB, 2067 on SQLite, 1 on DuckDB
    my $native = $err->native;

Code against C<kind> and C<retriable>, not C<state> or C<native>
(L</Error kinds>, L<DBIx::QuickORM::Manual::Errors>).

=head1 SQL YOU WRITE

    # "users", or `users` on MySQL and MariaDB
    my $q    = $orm->connection->dialect->quote_identifier('users');
    my @rows = $orm->handle(\"SELECT * FROM $q")->all;

The ORM quotes every name it writes, and uses the names the scan reports.
Use the map's spelling: a quoted name matches only that spelling on most
databases (PostgreSQL stores an unquoted C<Users> as C<users>). DuckDB
matches names without regard to case, quoted or not.

SQLite binds values as text. A column comparison still works, through the
column's affinity, but a bound number never compares as a number with an
expression such as a count: C<< sql('COUNT(*) > ?', 1) >> in C<having>
matches nothing there. Write the number into the SQL, C<sql('COUNT(*) > 1')>,
or cast the bind: C<< sql('COUNT(*) > CAST(? AS INTEGER)', $min) >>.

A C<having> may name a computed column everywhere (L</A computed column in HAVING>).
On MySQL and MariaDB give it a name no grouped column has, since a grouped
column of the same name can win.

On MySQL and MariaDB, values the ORM writes into SQL (an enum value, a
default, a view's bind) are quoted by the connection's handle, which follows
the session's SQL mode, C<NO_BACKSLASH_ESCAPES> included. SQL built with no
connection (C<build_sql>) escapes with backslashes, as the default mode does,
so it is wrong on a server running C<NO_BACKSLASH_ESCAPES>.

=head1 BULK INSERTS

C<insert_many> puts as many rows in one statement as the dialect's
C<bind_limit> allows (L</Bind limits>, L<DBIx::QuickORM::Manual::BulkInsert>).

=head1 DUCKDB

DuckDB locks its database file for one connection. Close any other handle on
the file before the ORM opens it: a second connection in the same process
does not see tables the first created.

=head1 DIFFERENCES THE ORM HIDES

Where the databases differ natively but the ORM behaves the same on all of
them. Each entry says what the databases do, then what QuickORM does.

=head2 Temporary tables in transactions

PostgreSQL, SQLite, and DuckDB undo creating or dropping a temporary table
when the transaction rolls back. On MySQL and MariaDB a temporary table's
rows roll back, but creating and dropping it do not: C<CREATE TEMPORARY
TABLE> and C<DROP TEMPORARY TABLE> stand after a rollback (and do not commit
the open transaction). C<CREATE INDEX>, and a C<DROP TABLE> without
C<TEMPORARY>, commit it.

QuickORM gives every database the transactional behavior. On MySQL and
MariaDB it drops a table created in a rolled-back transaction or savepoint
itself. A drop inside a transaction hides the table from the map at once,
and QuickORM sends the C<DROP> only when the outermost transaction commits.
It declares indexes inside C<CREATE TEMPORARY TABLE> and drops with
C<DROP TEMPORARY TABLE>, so neither commits the transaction.

    use DBIx::QuickORM::DSL ':temp';

    my $scratch = $orm->temp_table(sub { column 'n' => {db_type => 'integer'} });

    my $txn = $orm->txn;
    $scratch->drop;    # on MySQL and MariaDB the DROP waits for the commit
    $txn->rollback;

    my $live = $scratch->is_live;    # true on every database: the drop is undone

On every database, a name dropped inside a transaction cannot be used for a
new temporary table or view until that transaction ends.

=head2 Enums in schema building

PostgreSQL enums must be named types, created with C<CREATE TYPE ... AS
ENUM>. DuckDB has named types and inline C<ENUM(...)>. MySQL and MariaDB have
only the inline C<ENUM(...)>, so an enum cannot be named and shared. SQLite
has no enums.

The schema builder takes a named enum (the DSL's C<enum>) and a column's own
values on every database:

    package My::ORM::Feelings;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'feelings' };

    schema {
        column 'id'    => sub { db_type 'integer'; primary_key };
        column 'mood'  => sub { enum 'mood'; not_null };
        column 'level' => sub { enum [qw/low high/] };
        column 'token' => sub { type 'UUID' };
    };

    package My::ORM;
    use DBIx::QuickORM::DSL qw/:orm enum/;

    enum mood => [qw/happy sad/];
    orm { tables ['My::ORM::Feelings'] };

    package main;

    # CREATE TYPE "mood" AS ENUM ('happy', 'sad') before the tables,
    # CREATE TYPE "feelings_enum_1" AS ENUM ('low', 'high') just before feelings,
    # then "mood" "mood" NOT NULL and "level" "feelings_enum_1" (DuckDB the same)
    my $pg = My::ORM->build_sql(dialect => 'postgresql', pretty => 1);

    # no type: `mood` ENUM('happy', 'sad') NOT NULL and `level` ENUM('low', 'high')
    my $mysql = My::ORM->build_sql(dialect => 'mysql', pretty => 1);

    # "mood" text NOT NULL and "level" text, with
    # CHECK ("mood" IN ('happy', 'sad')) and CHECK ("level" IN ('low', 'high'))
    my $sqlite = My::ORM->build_sql(dialect => 'sqlite', pretty => 1);

A type for a column's own values is named for its table, numbered by the
table's columns with values of their own, in column order. On DuckDB the
named types are QuickORM's choice, to match PostgreSQL.

What stays different: a native enum sorts by its values' order, while
C<text> with a C<CHECK> sorts as text. MySQL and MariaDB refuse a value
outside the enum only in strict mode (the default C<sql_mode>), and
otherwise store an empty string with a warning. QuickORM leaves C<sql_mode>
alone.

=head2 Enums in temporary tables

PostgreSQL needs a named type for an enum column, and DuckDB can use one or
an inline C<ENUM(...)>. Neither forbids either in a temporary table. But a
type made for the table would outlive it, and a named enum's type may not
exist in the database at all (nothing built the schema).

So QuickORM makes a temporary table's enum column, named or not, C<text>
with a C<CHECK> listing the values on PostgreSQL, DuckDB, and SQLite. No type
is created or needed. MySQL and MariaDB get C<ENUM(...)>.

    my $moods = $orm->temp_table(sub {
        column 'id'   => {db_type => 'integer', primary_key => 1};
        column 'mood' => sub { enum [qw/happy sad/] };
    });

    # PostgreSQL: "mood" text, ... CHECK ("mood" IN ('happy', 'sad'))
    $moods->handle->insert({id => 1, mood => 'sad'});

    # undef on every database (in strict mode on MySQL and MariaDB): 'meh' is not one of the values
    my $ok = eval { $moods->handle->insert({id => 2, mood => 'meh'}); 1 };

=head2 Foreign keys of temporary tables

PostgreSQL, MariaDB, DuckDB, and recent MySQL refuse a foreign key from a
temporary table to an ordinary one. PostgreSQL says "constraints on temporary
tables may reference only temporary tables".

QuickORM never writes one from the builder. A temporary table's
C<references> and C<foreign_key> are links in the ORM's map on every
database: C<follow_fk> and joins use them, the database enforces nothing,
and C<on_delete> or C<on_update> croaks. A table created from your own
C<CREATE> statement keeps whatever constraints that statement declares.

=head2 Reading a temporary table back

MySQL's catalog tables do not list temporary tables. Recent MariaDB releases
list them, with C<TEMPORARY> as their type.

QuickORM reads a new temporary table back with C<SHOW COLUMNS> and
C<SHOW INDEX> on both, and from each other database's temporary catalog, so
its fields, types, and keys are in the map as a scanned table's would be.

=head2 Rows written without RETURNING

MySQL has no C<RETURNING>. MariaDB has it, but QuickORM does not use its
C<UPDATE ... RETURNING>, which leaves out rows that matched without changing
(MDEV-41113).

QuickORM takes a new key from the given values or the last insert id, and a
row fetches any field it lacks when read. It generates a UUID key the
database would fill (L<DBIx::QuickORM::Manual::Keys>). C<mark_deleted>
selects the keys C<FOR UPDATE> before deleting. L</RETURNING> lists what
still differs.

=head2 Failed statements in a transaction

PostgreSQL and DuckDB refuse every statement after one fails, until the
transaction rolls back. MySQL, MariaDB, and SQLite undo only the failed
statement, and the transaction goes on.

QuickORM marks the transaction failed after any error on every database.
Later statements croak, and a commit rolls back instead, then croaks. To go
on after a failure, run the work that may fail in a nested transaction.

QuickORM also sends C<BEGIN>, C<SAVEPOINT>, C<COMMIT>, and C<ROLLBACK> as
SQL on every database, not through DBI's C<begin_work>, whose behavior
differs by driver.

=head2 Isolation level

A transaction's default level is C<read committed> on PostgreSQL and
C<repeatable read> on MySQL and MariaDB. PostgreSQL runs C<read uncommitted>
as C<read committed>. SQLite transactions are serializable (unless a shared
cache turns on C<read_uncommitted>), and DuckDB's use snapshot isolation.

QuickORM states C<read committed> for every root transaction on PostgreSQL,
MySQL, and MariaDB, unless the ORM or the C<txn> call names another, so they
start alike. On SQLite and DuckDB it sends a plain C<BEGIN>.

=head2 OFFSET without LIMIT

MySQL, MariaDB, and SQLite reject an C<OFFSET> without a C<LIMIT>.
PostgreSQL and DuckDB take one.

QuickORM adds the largest signed 64-bit integer, 9223372036854775807, as the
C<LIMIT> of an offset given alone:

    # ... LIMIT 9223372036854775807 OFFSET 1, on every database
    my @rest = $orm->handle('users')->order_by('id')->offset(1)->all;

=head2 A computed column in HAVING

MySQL and MariaDB take a select alias in C<HAVING>. PostgreSQL rejects it,
and SQLite takes a table column of the same name over it.

QuickORM sends the alias to MySQL and MariaDB, and writes the computed
column's SQL in its place on PostgreSQL, SQLite, and DuckDB
(L<DBIx::QuickORM::Manual::Aggregates/HAVING>).

=head2 Bind limits

The binds one statement may hold: 65535 on PostgreSQL, MySQL, and MariaDB
(their protocols' limit), 32766 on SQLite since 3.32.0 and 999 before, and no
fixed limit on DuckDB.

C<insert_many> splits its rows into statements under the dialect's
C<bind_limit>, and runs them in one transaction, so all the rows go in or
none. That is 65535 on PostgreSQL, MySQL, and MariaDB, 999 on SQLite (so
older libraries work), and 7000 on DuckDB, where bulk inserts ran about 30%
slower at 65535.

=head2 Error kinds

PostgreSQL reports a useful SQLSTATE, MySQL, MariaDB, and SQLite a native
code, and DuckDB only a message. A failed C<CHECK> is 3819 on MySQL but 4025
on MariaDB.

QuickORM maps each to the same C<kind> and C<retriable>. It turns on
SQLite's extended result codes, which tell a unique violation from other
constraint failures.

=head2 Text encoding

The drivers hand back text as Perl characters or as UTF-8 bytes, depending
on their settings.

QuickORM sets each connection up so text goes in and comes out as
characters: C<client_encoding> C<UTF8> and C<pg_enable_utf8> on PostgreSQL,
C<SET NAMES utf8mb4> on MySQL and MariaDB, the strict Unicode string mode on
SQLite, and on DuckDB it encodes and decodes each value itself. The JSON
type decodes either.

What stays different: SQLite's strict mode croaks on reading text that is
not valid UTF-8, and a MySQL C<JSON> column read raw is bytes (L</JSON>).

=head2 Session time zone

Each server starts a session in its own configured zone. MySQL and MariaDB
know a named zone only when the server's time zone tables are loaded.

QuickORM sets the session zone to its C<time_zone>, C<UTC> by default. It
sends C<UTC> to MySQL and MariaDB as C<+00:00>, which needs no time zone
tables. On PostgreSQL it also sets C<DateStyle> to C<ISO, YMD>, the form it
parses, whatever the server's setting.

=head2 Instants

PostgreSQL and DuckDB have C<TIMESTAMP WITH TIME ZONE>. On MySQL and MariaDB
C<TIMESTAMP> holds an instant, read and written in the session zone. SQLite
stores text.

QuickORM treats as instants: C<timestamptz> or C<timestamp with time zone>
columns everywhere, and C<TIMESTAMP> on MySQL and MariaDB. It converts a
DateTime to the session zone before writing one on MySQL and MariaDB, and on
SQLite writes the offset after the time, with a colon, as SQLite's date
functions need. Other date columns hold wall clocks.

The exceptions: on MySQL and MariaDB a C<TIMESTAMP> in the repeated hour of a
daylight saving C<time_zone> may read back an hour off (keep C<time_zone> at
C<UTC>, and convert for display with
C<< $row->field($name)->datetime->set_time_zone($zone) >>). L<DBD::DuckDB>
drops the leading zeros of a fractional second (500 microseconds come back as
C<.500>), so such a timestamp key does not find its held row
(L<DBIx::QuickORM::Manual::Keys/"TYPED KEYS">). L<DateTime::Format::MySQL>
0.08 ignores an offset after fractional seconds when reading text
(L<DBIx::QuickORM::Type::DateTime>).

=head2 UUIDs

MySQL, and MariaDB before 10.7, have no C<uuid> type, so a UUID column is
C<binary(16)> there.

The UUID type stores the 16 bytes in a C<binary> column and hands back the
lower-case 36-character string. Any other column stores and returns the
string as given. The row cache keys UUIDs in lower case, but a query binds
the spelling given: a native C<uuid> column matches any case, a text column
only the stored one. For a text UUID key, a C<format> hint can fix the case
(L<DBIx::QuickORM::Role::Type/Field hints>).

=head2 SQLite foreign keys

SQLite enforces foreign keys only on a connection that asks for it.

QuickORM sends C<PRAGMA foreign_keys = ON> on every SQLite connection it
opens or is given.

=head2 Binary values

Each driver needs its own bind type for bytes, and each database its own
literal form.

QuickORM binds a field of C<binary> affinity, or a C<binary()> marker, with
the driver's type (C<bytea> on PostgreSQL, C<SQL_BLOB> elsewhere). A view
writes bytes as PostgreSQL's C<'\x...'::bytea>, C<X'...'> on SQLite, MySQL,
and MariaDB, or DuckDB's C<'\xAB\xCD'::BLOB>.

=head2 Identity columns

PostgreSQL numbers a column with an identity, MySQL and MariaDB with
C<AUTO_INCREMENT>, SQLite with its rowid, and DuckDB with a sequence.

C<< identity => 1 >> writes the right one: C<GENERATED BY DEFAULT AS
IDENTITY>, C<AUTO_INCREMENT>, an inline C<integer PRIMARY KEY>, or
C<CREATE SEQUENCE> and a C<DEFAULT nextval(...)>. On DuckDB, dropping a
temporary table drops its sequences too.

=head2 Schema scanning

Each database describes its tables in its own catalog, in its own terms.

QuickORM reads each into the same map. A PostgreSQL domain keeps its name as
the field's type and takes its base type's affinity. A MySQL integer's
display width (C<int(11)>) is dropped. A MariaDB default reported as the
text C<NULL> counts as none. SQLite's rowid alias is marked as filled by the
database. DuckDB's unique indexes join its unique constraints. A SQLite
foreign key that names no column on the other table points at its primary
key. The scan cache key is per database (the server and session, or the
file's path), and an in-memory SQLite or DuckDB database is never cached.

=head2 Quoting

PostgreSQL, SQLite, and DuckDB quote names with double quotes, MySQL and
MariaDB with backticks. A string literal doubles a quote, but MySQL and
MariaDB by default escape with a backslash, and with C<NO_BACKSLASH_ESCAPES>
double it too.

QuickORM quotes and escapes for the dialect in use. On a connection to MySQL
or MariaDB it quotes through the handle, so it follows the session's SQL mode
(L</SQL YOU WRITE>).

=head2 Settings and extensions

A session setting is C<SET> on most databases and C<PRAGMA> on SQLite. An
extension is C<CREATE EXTENSION> on PostgreSQL, C<INSTALL> then C<LOAD> on
DuckDB, and a loadable library on SQLite.

The schema builder's C<setting> writes C<SET> or C<PRAGMA>. Its C<extension>
writes PostgreSQL's and DuckDB's statements, and croaks on MySQL, MariaDB,
and SQLite.

=head2 Version numbers

PostgreSQL numbers its versions its own way (C<170004> for 17.4). The others
give a version string.

C<server_version> is PostgreSQL's own number there, and
C<major * 1_000_000 + minor * 1_000 + patch> elsewhere (L</ASKING THE DIALECT>).

=head2 Forked children

A child process that uses or frees a database handle it inherited can break
the parent's session.

A forked child opens its own connection on first use. On PostgreSQL, MySQL,
and MariaDB QuickORM points the inherited socket at C</dev/null>, and since
L<DBD::MariaDB> closes the session at exit even so, it disconnects inherited
MySQL family handles in an C<END> block after pointing their sockets away.

=head2 Cancelling an async query

MySQL and MariaDB can stop a running query with C<KILL QUERY> from another
connection. PostgreSQL's driver cancels it directly.

What QuickORM makes the same: a cancelled query's iterators throw when read.
What still differs: on PostgreSQL QuickORM cancels the query, which aborts
the transaction it runs in. On MySQL and MariaDB it sends no C<KILL QUERY>:
it waits for the result and discards it.

=cut

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
