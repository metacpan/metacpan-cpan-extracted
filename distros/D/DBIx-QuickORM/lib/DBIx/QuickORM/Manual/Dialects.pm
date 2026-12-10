package DBIx::QuickORM::Manual::Dialects;
use strict;
use warnings;

our $VERSION = '0.000035';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Dialects - What differs between PostgreSQL, MySQL, MariaDB, SQLite, and DuckDB.

=head1 DESCRIPTION

What still differs between the supported databases, and what the ORM makes
the same on all of them. PostgreSQL is the baseline: everything in the other
pages works on it as shown.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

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

The capability methods are:

=over 4

=item * C<supports_returning_insert()>

=item * C<supports_returning_update()>

=item * C<supports_returning_delete()>

=item * C<supports_savepoints()>

=item * C<supports_isolation()>

=item * C<supports_async()>

=item * C<supports_second_connection($dbh)>

=item * C<supports_temp_views()>

=item * C<temp_ddl_transactional()>

=item * C<having_uses_alias()>

=item * C<bind_limit()>

=back

B<NOTES:>

=over 4

=item 1.

The ORM tells MySQL and MariaDB apart by the server's version string, which names MariaDB.

=back

=head1 AT A GLANCE

=over 4

=item * Drivers

L<DBD::Pg>, L<DBD::MariaDB> for both MySQL and MariaDB (L<DBD::mysql> is not
supported), L<DBD::SQLite>, L<DBD::DuckDB>.

=item * Minimum versions

MariaDB 10.5 (for C<INSERT ... RETURNING>) and SQLite library 3.35. With an
older version, connecting croaks and names the version found. The ORM refuses
a DBD::SQLite built against an older system library.

=item * C<RETURNING>

PostgreSQL, SQLite, and DuckDB support it on every statement, MariaDB on
C<INSERT> and C<DELETE>, and MySQL on none (L</RETURNING>).

=item * Savepoints (nested transactions)

Every database except DuckDB (L</TRANSACTIONS>).

=item * Isolation levels

PostgreSQL, MySQL, and MariaDB. SQLite and DuckDB croak if you name a level.

=item * C<async> and C<aside>

PostgreSQL, MySQL, and MariaDB (L</BACKGROUND QUERIES AND FORKING>).

=item * Second connection (C<aside>, C<forked>, a forked child)

Servers and database files, but not DuckDB, an in-memory SQLite database, or
an ORM given a C<dbh>.

=item * Temporary views

Every database except MySQL and MariaDB.

=item * Session time zone

Every database except SQLite. MySQL and MariaDB need time zone tables for
zone names. DuckDB takes zone names only (L</TIME ZONES>).

=item * Foreign key actions

Every database except DuckDB.

=item * Tables that reference each other, in schema building

Croaks on SQLite and DuckDB.

=item * Errors

PostgreSQL gives a SQLSTATE. MySQL, MariaDB, and SQLite give a native code,
and DuckDB gives only a message (L</ERRORS>).

=item * Values bound as text

SQLite binds values as text (L</SQL YOU WRITE>).

=back

=head1 RETURNING

    my $ann = $orm->insert(users => {
        name  => 'Ann',
        email => 'ann@example.com',
    });
    $ann->update({name => 'Ann B'});

    # every field, but on MySQL, and on MariaDB after an update, only id
    my @have = sort keys %{$ann->row_data};

    # 'Ann B' everywhere, since a field the row lacks is fetched when read
    my $name = $ann->field('name');

With C<RETURNING>, C<insert()> and C<update()> on a row read back the default
fields and the fields written. An update also reads back the fields the row
held. Without C<RETURNING>, a written row holds only its primary key, and
fetches a missing field when your code reads it (C<< $row->fields(@names) >>
fetches several in one query).

B<NOTES:>

=over 4

=item 1.

QuickORM does not use MariaDB's C<UPDATE ... RETURNING>, which leaves out rows that matched without changing (MDEV-41113).

=item 2.

C<cas_update()> croaks after an update (on MySQL after an insert too) until the compared fields are read again (L<DBIx::QuickORM::Role::Row>).

=item 3.

On MySQL, C<insert()> into a table with no primary key needs C<< as_given => 1 >>, unless you call it in void context.

=item 4.

On MySQL, C<insert()> needs the whole compound key. UUID key fields the ORM generates count as given.

=item 5.

On MySQL, C<insert()> takes a single-field key from the last insert id, which only C<AUTO_INCREMENT> sets. Without C<AUTO_INCREMENT>, the insert croaks after the row is written.

=item 6.

On MySQL, C<insert_many()> returns rows only when every row carries its whole primary key, unless called with C<< count => 1 >> or in void context (L<DBIx::QuickORM::Manual::BulkInsert>).

=item 7.

On MySQL and MariaDB, C<update()> on a row croaks if it sets a primary key field to C<sql()>, since the new key could not be read back.

=item 8.

On MySQL, C<< $h->delete(mark_deleted => 1) >> runs C<SELECT ... FOR UPDATE> for the keys, then the C<DELETE>, in its own transaction if none is open. At C<read committed>, if another session commits a row between the two statements, that row may be deleted without being marked (L<DBIx::QuickORM::Handle>).

=item 9.

Without C<RETURNING>, QuickORM generates a UUID key that the database would otherwise fill (L<DBIx::QuickORM::Manual::Keys>).

=back

=head1 TRANSACTIONS

    my $nested = eval {
        $orm->txn(sub {
            # a savepoint. DuckDB has none, so this croaks
            $orm->txn(sub { $orm->insert(users => {name => 'Bob'}) });
        });
        1;
    };

B<NOTES:>

=over 4

=item 1.

On DuckDB, C<insert_many()> and C<find_or_insert()> inside a transaction run in it directly, where other databases take a savepoint. A failed insert leaves the transaction unusable.

=item 2.

On PostgreSQL, MySQL, and MariaDB, every root transaction states its isolation level. The level is C<read committed> unless the ORM or the C<txn()> call names another (L</Isolation level>, L<DBIx::QuickORM::Manual::Transactions>).

=item 3.

MySQL and MariaDB with C<binlog_format=STATEMENT> refuse writes at C<read committed>. Switch the server to C<ROW> or C<MIXED>, or give the ORM C<< isolation => 'repeatable read' >>.

=item 4.

MySQL and MariaDB under C<< isolation => 'server' >> run at the server's default, usually C<repeatable read>. At that level, C<find_or_insert()> may miss a row another session committed after its transaction began.

=item 5.

After a statement fails, every database can only roll back the transaction (L</Failed statements in a transaction>).

=back

=head1 BACKGROUND QUERIES AND FORKING

    my $memory = DBIx::QuickORM->new(
        connect => sub { DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1}) },
    );

    # croaks, since no second connection can reach this SQLite database
    my $ok = eval { $memory->handle(\'SELECT 1 AS one')->forked->iter; 1 };

C<can_async()>, C<can_aside()>, and C<can_forked()> on a handle say whether a
mode can run (L<DBIx::QuickORM::Manual::Background>).

B<NOTES:>

=over 4

=item 1.

C<async()> and C<aside()> need PostgreSQL, MySQL, or MariaDB.

=item 2.

C<aside()>, C<forked()>, and a forked child using the ORM need a second connection to the same data. The ORM opens no second connection to DuckDB, to in-memory SQLite (including a shared-cache C<file::memory:> URI), or for an ORM given a C<dbh>.

=item 3.

A forked child reconnects on its first use of the ORM and leaves the parent's session alone (L</Forked children>).

=item 4.

Cancelling an async query aborts the enclosing transaction on PostgreSQL, and blocks until the query ends on MySQL and MariaDB (L</Cancelling an async query>).

=item 5.

On some platforms a child forked while a PostgreSQL async query is pending may crash on exit (L<https://github.com/bucardo/dbdpg/issues/218>).

=back

=head1 TEMPORARY TABLES AND VIEWS

See L<DBIx::QuickORM::Manual::TempTables>. These parts differ between
databases:

=over 4

=item * MySQL and MariaDB have no temporary views, so C<temp_view()> croaks there.

=item * Creating and dropping a temporary table roll back with the transaction on every database (L</Temporary tables in transactions>).

=item * An enum column is C<text> with a C<CHECK>, except on MySQL and MariaDB (L</Enums in temporary tables>).

=item * Foreign keys declared through the builder are links in the ORM's map only (L</Foreign keys of temporary tables>).

=item * MySQL cannot open one temporary table twice in a query, so a self-join of a temporary table fails with "Can't reopen table". MariaDB can.

=item * Identity columns, generated columns, and C<using> differ as in schema building (L</SCHEMA BUILDING>).

=item * If you drop a temporary table that a temporary view reads from, PostgreSQL refuses. SQLite and DuckDB drop it and leave a view that fails when used.

=back

=head1 SCANNING

What the scan (C<new()> in L<DBIx::QuickORM>) reads:

=over 4

=item * PostgreSQL: C<current_schema()>, with views and materialized views.

=item * MySQL and MariaDB: C<DATABASE()>, with views. The connection croaks when no database is selected.

=item * SQLite: C<main>, with views. Attached databases are not read.

=item * DuckDB: the current database and schema, with views.

=back

B<NOTES:>

=over 4

=item 1.

The scan leaves out unique keys it cannot use: partial and expression indexes, MySQL prefix indexes, and DuckDB indexes over expressions.

=item 2.

On SQLite, a field with no declared type gets C<binary> affinity, and a field with an unknown type name gets C<numeric>.

=item 3.

If a SQLite temporary table is made from a query, few of its fields keep their types.

=item 4.

DuckDB's catalog does not mark generated columns, so the ORM does not know the database computes them.

=item 5.

Array fields (PostgreSQL arrays, DuckDB lists) are never autotyped.

=item 6.

MariaDB's C<JSON> is autotyped by name only (L</JSON>).

=item 7.

The scan reads each database's catalog into the same map (L</Schema scanning>).

=back

=head1 SCHEMA BUILDING

See L<DBIx::QuickORM::Manual::SchemaBuilding>. These parts differ between
databases:

=over 4

=item * Enums differ (L</Enums in schema building>).

=item * Tables that reference each other get their foreign keys afterwards, through C<ALTER TABLE>. SQLite and DuckDB cannot add a key to a table, so they croak.

=item * Foreign key actions croak on DuckDB.

=item * C<identity> needs PostgreSQL 10 or later. On MySQL and MariaDB the column must be a key. On SQLite a key column must be the sole primary key, declared C<integer>, and any other column gets a trigger and cannot be C<NOT NULL> (L</Identity columns>).

=item * A C<generated> column is stored, except on DuckDB, which computes it on read. It needs PostgreSQL 12 or later.

=item * C<using> (the index type) works on PostgreSQL, MySQL, and MariaDB, and croaks on SQLite and DuckDB.

=item * On MySQL and MariaDB, index declarations go inside C<CREATE TABLE>, and an index given as a whole statement runs after it.

=item * C<extension> works on PostgreSQL and DuckDB only (L</Settings and extensions>).

=item * Collation names differ on every database. PostgreSQL quotes them, and the others write them as given.

=item * The ORM looks up a per-database value (C<db_type>, C<identity>, C<collate>, C<indexed>, C<schema_sql>, C<view_sql>) by the exact dialect first, then C<any_mysql> (MySQL and MariaDB), then C<any>. So a C<mysql> value applies to MySQL alone, and a C<mariadb> value to MariaDB alone.

=back

=head1 COLUMN TYPES

    # `token` uuid
    my $new = My::Feelings->build_sql(dialect => 'mariadb');

    # `token` binary(16), because MariaDB 10.6 has no uuid type
    my $old = My::Feelings->build_sql(dialect => 'mariadb', version => '10.6');

C<build_sql()> with no C<version> writes for the newest server. C<My::Feelings> is
the one in L</Enums in schema building>.

=over 4

=item * UUID

C<uuid>, or C<binary(16)> on MySQL and on MariaDB before 10.7 (L</UUIDs>).

=item * JSON

C<jsonb> on PostgreSQL 9.4 and later, C<json> elsewhere.

=item * DateTime

C<timestamptz> on PostgreSQL and DuckDB (an instant). C<datetime(6)> on MySQL
and MariaDB, C<datetime> on SQLite (wall clocks with no zone). For an instant
there, give C<db_type> (C<timestamp> on MySQL and MariaDB).

=item * Boolean

C<boolean>, or C<tinyint(1)> on MySQL and MariaDB, which store a C<BOOLEAN>
that way. The databases return 1 for true and 0 for false, except DuckDB,
which returns an empty string for false. The Boolean type reads each as
C<JSON::PP::true> or C<JSON::PP::false>, and writes 1 or 0.

The type also claims C<tinyint(1)> fields on MySQL and MariaDB. To leave
those numbers, use L<DBIx::QuickORM::Type::Boolean::Strict>.

=back

=head1 TIME ZONES

    my $ny = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # a floating DateTime written to a timestamp with time zone is taken to be in it
        time_zone   => 'America/New_York',
    );

An offset works without the server's time zone tables:

    my $maria = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # MySQL and MariaDB without time zone tables (DuckDB takes names only)
        time_zone   => '+05:30',
    );

C<time_zone> (default C<UTC>) becomes the session time zone on PostgreSQL,
MySQL, MariaDB, and DuckDB.

B<NOTES:>

=over 4

=item 1.

SQLite has no session time zone.

=item 2.

On MySQL and MariaDB, a named zone needs the server's time zone tables (C<mysql_tzinfo_to_sql>). Without them the connection fails with C<Unknown or incorrect time zone>. An offset always works.

=item 3.

DuckDB takes zone names only. An offset fails.

=item 4.

L</Instants> says which fields hold an instant, and lists the exceptions.

=back

=head1 JSON

    my $maria_json = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # on MariaDB, the scan sees a JSON column as longtext
        types       => {users => {prefs => 'JSON'}},
    );

B<NOTES:>

=over 4

=item 1.

MariaDB stores C<JSON> as C<longtext> with a validity check. Autotype claims it by name only (C<json> as a word of the name, such as C<prefs_json>), so name the type yourself.

=item 2.

Compare-and-swap (C<cas_update()>, or C<cas> on C<update()>) compares with C<=>. PostgreSQL C<json> has no C<=> (C<jsonb> does), so the database raises an error. Compare a plain field instead.

=item 3.

MySQL compares a text bind with a C<JSON> column as a JSON string, so a stored object or array never equals it. The C<cas> misses and returns undef.

=back

=head1 ERRORS

    my $ok = eval {
        $orm->insert(users => {
            name  => 'Dup',
            email => 'ann@example.com',    # already taken by Ann, in the RETURNING example above
        });
        1;
    };
    my $err  = $@;
    my $kind = $err->kind;    # 'unique_violation' on every database

    # '23505' on PostgreSQL, '23000' on MySQL and MariaDB, 'S1000' on SQLite and DuckDB
    my $state = $err->state;

    # 7 on PostgreSQL, 1062 on MySQL and MariaDB, 2067 on SQLite, 1 on DuckDB
    my $native = $err->native;

Code against C<kind()> and C<retriable()>, not C<state()> or C<native()>
(L</Error kinds>, L<DBIx::QuickORM::Manual::Errors>).

=head1 SQL YOU WRITE

    # "users", or `users` on MySQL and MariaDB
    my $q    = $orm->connection->dialect->quote_identifier('users');
    my @rows = $orm->handle(\"SELECT * FROM $q")->all;

B<NOTES:>

=over 4

=item 1.

The ORM quotes every name it writes, spelled as the scan reports it. A quoted name matches only that spelling on most databases (PostgreSQL stores an unquoted C<Users> as C<users>).

=item 2.

DuckDB matches names without regard to case, quoted or not.

=item 3.

SQLite binds values as text. Column comparisons still work through affinity, but C<< sql('COUNT(*) > ?', 1) >> in C<having()> matches nothing. Write C<sql('COUNT(*) > 1')> or C<< sql('COUNT(*) > CAST(? AS INTEGER)', $min) >>.

=item 4.

C<having()> may name a computed field on every database (L</A computed field in HAVING>). On MySQL and MariaDB, give the computed field a name no grouped field has, since a grouped field of that name takes precedence.

=item 5.

On MySQL and MariaDB, the connection's handle quotes the values the ORM writes into SQL (an enum value, a default, a view's bind). The handle follows the session's SQL mode, C<NO_BACKSLASH_ESCAPES> included.

=item 6.

SQL built with no connection (C<build_sql()>) escapes with backslashes, as MySQL's default mode does. That SQL is wrong on a server running C<NO_BACKSLASH_ESCAPES>.

=back

=head1 BULK INSERTS

C<insert_many()> puts as many rows in one statement as C<bind_limit()> on the
dialect allows (L</Bind limits>, L<DBIx::QuickORM::Manual::BulkInsert>).

=head1 DUCKDB

DuckDB locks its database file for one connection. Close any other handle on
the file before the ORM opens it. A second connection in the same process does
not see tables the first created.

=head1 DIFFERENCES THE ORM HIDES

Each section says what the databases do natively, then what QuickORM does on
all of them.

=head2 Temporary tables in transactions

    use DBIx::QuickORM::DSL ':temp';

    my $scratch = $orm->temp_table(sub { column 'n' => {db_type => 'integer'} });

    my $txn = $orm->txn;
    $scratch->drop;    # on MySQL and MariaDB the DROP waits for the commit
    $txn->rollback;

    my $live = $scratch->is_live;    # true on every database: the drop is undone

=over 4

=item * Natively

PostgreSQL, SQLite, and DuckDB roll back creating and dropping a temporary
table. On MySQL and MariaDB only its rows roll back: C<CREATE TEMPORARY TABLE>
and C<DROP TEMPORARY TABLE> stand after a rollback (without committing the open
transaction). C<CREATE INDEX>, and C<DROP TABLE> without C<TEMPORARY>, commit
it.

=item * QuickORM

With QuickORM, every database rolls them back. On MySQL and MariaDB, QuickORM
itself drops a table created in a rolled-back transaction or savepoint. A drop
inside a transaction hides
the table from the map at once and sends the C<DROP> when the outermost
transaction commits. Indexes are declared inside C<CREATE TEMPORARY TABLE>, and
drops use C<DROP TEMPORARY TABLE>, so neither commits.

=item * Everywhere

A name dropped inside a transaction cannot be reused for a new temporary table
or view until that transaction ends.

=back

=head2 Enums in schema building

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

    # "mood" text NOT NULL and "level" text, with
    # CHECK ("mood" IN ('happy', 'sad')) and CHECK ("level" IN ('low', 'high'))
    my $sqlite = My::Feelings->build_sql(dialect => 'sqlite', pretty => 1);

=over 4

=item * Natively

PostgreSQL enums are named types (C<CREATE TYPE ... AS ENUM>). DuckDB has
named types and inline C<ENUM(...)>. MySQL and MariaDB have only inline
C<ENUM(...)>, so an enum cannot be shared. SQLite has no enums.

=item * QuickORM

Both a named enum and a column's own list of values work on every database. A
type made for a column's own values is named after its table and numbered in
column order. QuickORM uses the same named types on DuckDB as on PostgreSQL.

=item * Still different

A native enum sorts in the order of its values. A C<text> column with a
C<CHECK> sorts as text. MySQL and MariaDB refuse a value outside the enum only in strict mode
(the default C<sql_mode>), and otherwise store an empty string with a warning.
QuickORM leaves C<sql_mode> alone.

=back

=head2 Enums in temporary tables

    my $moods = $orm->temp_table(sub {
        column 'id'   => {db_type => 'integer', primary_key => 1};
        column 'mood' => sub { enum [qw/happy sad/] };
    });

    # PostgreSQL: "mood" text, ... CHECK ("mood" IN ('happy', 'sad'))
    $moods->handle->insert({id => 1, mood => 'sad'});

    # undef on every database (in strict mode on MySQL and MariaDB), since 'meh' is not one of the values
    my $ok = eval { $moods->handle->insert({id => 2, mood => 'meh'}); 1 };

=over 4

=item * Natively

PostgreSQL needs a named type, and DuckDB needs a named type or an inline
C<ENUM(...)>. A type made for the temporary table would outlive it, and a
named enum's type may not exist if nothing built the schema.

=item * QuickORM

On PostgreSQL, DuckDB, and SQLite the column is C<text> with a C<CHECK>
listing the values, named enum or not. No type is created or needed. MySQL and
MariaDB get C<ENUM(...)>.

=back

=head2 Foreign keys of temporary tables

=over 4

=item * Natively

PostgreSQL, MariaDB, DuckDB, and recent MySQL refuse a foreign key from a
temporary table to an ordinary one ("constraints on temporary tables may
reference only temporary tables").

=item * QuickORM

A temporary table's C<references> and C<foreign_key> are links in the map only,
on every database. C<follow_fk()> and joins use them, the database enforces
nothing, and C<on_delete> or C<on_update> croaks. A table made from your own
C<CREATE> keeps whatever constraints it declares.

=back

=head2 Reading a temporary table back

=over 4

=item * Natively

MySQL's catalog does not list temporary tables. Recent MariaDB lists them, with
C<TEMPORARY> as their type.

=item * QuickORM

QuickORM reads a temporary table back with C<SHOW COLUMNS> and C<SHOW INDEX>
on MySQL and MariaDB, and from the temporary catalog on the other databases,
so its fields, types, and keys are in the map.

=back

=head2 Rows written without RETURNING

=over 4

=item * Natively

MySQL has no C<RETURNING>. MariaDB has it, but its C<UPDATE ... RETURNING>
leaves out rows that matched without changing (MDEV-41113), so QuickORM does
not use it.

=item * QuickORM

QuickORM takes a new key from the given values or the last insert id, and a
row fetches any field it lacks when your code reads it. QuickORM generates a
UUID key that the database would otherwise fill
(L<DBIx::QuickORM::Manual::Keys>). C<mark_deleted> selects the keys
C<FOR UPDATE> before deleting. L</RETURNING> lists what still differs.

=back

=head2 Failed statements in a transaction

=over 4

=item * Natively

PostgreSQL and DuckDB refuse every statement after one fails, until rollback.
MySQL, MariaDB, and SQLite undo only the failed statement and go on.

=item * QuickORM

QuickORM marks the transaction failed after any error, on every database.
Later statements croak, and a commit rolls back, then croaks. To go on after
work that may fail, run that work in a nested transaction.

=item * Also

C<BEGIN>, C<SAVEPOINT>, C<COMMIT>, and C<ROLLBACK> are sent as SQL everywhere,
not through C<begin_work()> in DBI, which behaves differently on each driver.

=back

=head2 Isolation level

=over 4

=item * Natively

The default is C<read committed> on PostgreSQL and C<repeatable read> on MySQL
and MariaDB. PostgreSQL runs C<read uncommitted> as C<read committed>. SQLite
is serializable (unless a shared cache turns on C<read_uncommitted>). DuckDB
uses snapshot isolation.

=item * QuickORM

QuickORM states C<read committed> for every root transaction on PostgreSQL,
MySQL, and MariaDB, unless the ORM or the C<txn()> call names another level. On SQLite and DuckDB
it sends a plain C<BEGIN>.

=back

=head2 OFFSET without LIMIT

    # ... LIMIT 9223372036854775807 OFFSET 1, on every database
    my @rest = $orm->handle('users')->order_by('id')->offset(1)->all;

=over 4

=item * Natively

MySQL, MariaDB, and SQLite reject C<OFFSET> without C<LIMIT>. PostgreSQL and
DuckDB take it.

=item * QuickORM

QuickORM adds the largest signed 64-bit integer as the C<LIMIT>.

=back

=head2 A computed field in HAVING

=over 4

=item * Natively

MySQL and MariaDB take a select alias in C<HAVING>. PostgreSQL rejects it.
SQLite prefers a table column of the same name.

=item * QuickORM

QuickORM sends the alias to MySQL and MariaDB. On PostgreSQL, SQLite, and
DuckDB it sends the computed field's SQL in its place
(L<DBIx::QuickORM::Manual::Aggregates>).

=back

=head2 Bind limits

=over 4

=item * Natively

PostgreSQL, MySQL, and MariaDB allow 65535 binds per statement (their
protocols' limit). SQLite allows 32766 since 3.32.0, and 999 before that.
DuckDB has no fixed limit. L<DBD::MariaDB> also writes the binds into the
statement, which must fit in the server's C<max_allowed_packet>.

=item * QuickORM

C<insert_many()> splits rows into statements under C<bind_limit()>, in one
transaction, so all go in or none. C<bind_limit()> returns 65535 on PostgreSQL,
MySQL, and MariaDB, 32766 on SQLite, and 7000 on DuckDB, where bulk inserts ran
about 30% slower at 65535. On MySQL and MariaDB a statement also ends before
its values pass C<byte_limit()>, half of C<max_allowed_packet>, which the ORM
reads when it connects. If a row is too big to share a statement, it goes alone.

=back

=head2 Error kinds

=over 4

=item * Natively

PostgreSQL reports a useful SQLSTATE. MySQL, MariaDB, and SQLite report a
native code, and DuckDB reports only a message. A failed C<CHECK> is 3819 on
MySQL but 4025 on MariaDB.

=item * QuickORM

QuickORM maps each error to the same C<kind()> and C<retriable()>. It
classifies DuckDB errors from their message. It turns on SQLite's extended
result codes, which tell a unique violation from other constraint failures.

=back

=head2 Text encoding

=over 4

=item * Natively

Drivers hand back text as characters or as UTF-8 bytes, depending on their
settings.

=item * QuickORM

Text goes in and comes out as characters: C<client_encoding> C<UTF8> and
C<pg_enable_utf8> on PostgreSQL, C<SET NAMES utf8mb4> on MySQL and MariaDB,
the strict Unicode string mode on SQLite. On DuckDB, QuickORM encodes and
decodes each value itself. MySQL sends C<JSON> values as bytes even so, and
QuickORM decodes them too.

=item * Still different

SQLite's strict mode croaks on reading text that is not valid UTF-8.

=back

=head2 Session time zone

=over 4

=item * Natively

Each server starts a session in its configured zone. MySQL and MariaDB know a
named zone only with the time zone tables loaded.

=item * QuickORM

QuickORM sets the session zone to C<time_zone>, which defaults to C<UTC>. It
sends C<UTC> to
MySQL and MariaDB as C<+00:00>, which needs no time zone tables. On PostgreSQL
it also sets C<DateStyle> to C<ISO, YMD>, the form it parses.

=back

=head2 Instants

=over 4

=item * Natively

PostgreSQL and DuckDB have C<TIMESTAMP WITH TIME ZONE>. On MySQL and MariaDB
C<TIMESTAMP> holds an instant, read and written in the session zone. SQLite
stores text.

=item * QuickORM

QuickORM treats C<timestamptz> and C<timestamp with time zone> fields as
instants on every database, and C<TIMESTAMP> fields too on MySQL and MariaDB.
Other date fields hold wall clocks. On MySQL and MariaDB, QuickORM converts a
DateTime to the session zone before writing it to an instant field. On SQLite the offset is written after the time, with a colon, as
SQLite's date functions need.

=item * Still different

On MySQL and MariaDB a C<TIMESTAMP> in the repeated hour of a daylight saving
C<time_zone> may read back an hour off. Keep C<time_zone> at C<UTC>, and
convert for display with
C<< $row->field($name)->datetime->set_time_zone($zone) >>.

L<DBD::DuckDB> drops the leading zeros of a fractional second (500
microseconds come back as C<.500>), so such a timestamp key does not find its
held row (L<DBIx::QuickORM::Manual::Keys>).

L<DateTime::Format::MySQL> 0.08 ignores an offset after fractional seconds
when reading text (L<DBIx::QuickORM::Type::DateTime>).

=back

=head2 UUIDs

=over 4

=item * Natively

MySQL, and MariaDB before 10.7, have no C<uuid> type.

=item * QuickORM

The UUID type stores 16 bytes in a C<binary> column and hands back the
lower-case 36-character string. A UUID string given to C<where()> is sent as
the 16 bytes too. Other columns store and return the string as given.

=item * Still different

The row cache keys UUIDs in lower case, but a query binds the spelling given.
A native C<uuid> column matches any case, while a text column matches only
the stored case.
For a text UUID key, a C<format> hint can fix the case in writes and queries
alike (L<DBIx::QuickORM::Role::Type>).

=back

=head2 SQLite foreign keys

=over 4

=item * Natively

SQLite enforces foreign keys only on a connection that asks.

=item * QuickORM

QuickORM sends C<PRAGMA foreign_keys = ON> on every SQLite connection it opens or is
given.

=back

=head2 Binary values

=over 4

=item * Natively

Each driver has its own bind type for bytes, and each database its own
literal.

=item * QuickORM

QuickORM binds a field of C<binary> affinity, or a C<binary()> marker, with the
driver's type (C<bytea> on PostgreSQL, C<SQL_BLOB> elsewhere). A view writes
bytes as C<'\x...'::bytea> on PostgreSQL, C<X'...'> on SQLite, MySQL, and
MariaDB, and C<'\xAB\xCD'::BLOB> on DuckDB.

=back

=head2 Identity columns

=over 4

=item * Natively

PostgreSQL uses an identity column, MySQL and MariaDB use C<AUTO_INCREMENT>,
SQLite uses its rowid, and DuckDB uses a sequence.

=item * QuickORM

C<< identity => 1 >> writes C<GENERATED BY DEFAULT AS IDENTITY>,
C<AUTO_INCREMENT>, an inline C<integer PRIMARY KEY>, or C<CREATE SEQUENCE>
with C<DEFAULT nextval(...)>. On SQLite any other column gets an
C<AUTOINCREMENT> helper table and a trigger that numbers new rows from it, so a
number is never reused. Its C<RETURNING> reports the row before the trigger
runs, so an inserted row does not hold the number, and the first read of the
column fetches it. Each such column is fetched by its own query, even when
you gave its value. On DuckDB and SQLite, dropping a temporary table drops its
sequences or helper tables too. The names of DuckDB's sequences and SQLite's
helper tables and triggers end with a hash of the table and column names
(C<runs_ord_seq_34b4440c>), so two columns never share one.

=back

=head2 Schema scanning

=over 4

=item * Natively

Each database describes its tables in its own catalog, in its own terms.

=item * QuickORM

=over 4

=item * A PostgreSQL domain keeps its name as the field's type and takes its base type's affinity.

=item * A MySQL integer's display width (C<int(11)>) is dropped.

=item * A MariaDB default reported as the text C<NULL> counts as none.

=item * SQLite's rowid alias, and a column numbered by the trigger QuickORM builds for an identity, are marked as filled by the database. The trigger's helper table is left out of the scan.

=item * A SQLite foreign key that names no column on the other table points at its primary key.

=item * DuckDB's unique indexes join its unique constraints.

=item * The scan cache key is per database (the server and session, or the file's path). An in-memory SQLite or DuckDB database is never cached.

=back

=back

=head2 Quoting

=over 4

=item * Natively

PostgreSQL, SQLite, and DuckDB quote names with double quotes, MySQL and
MariaDB with backticks. A string literal doubles a quote. MySQL and MariaDB by
default escape with a backslash, and double it too under
C<NO_BACKSLASH_ESCAPES>.

=item * QuickORM

QuickORM quotes names and escapes strings for the dialect. On a MySQL or
MariaDB connection it quotes through the handle, following the session's SQL mode (L</SQL YOU WRITE>).

=back

=head2 Settings and extensions

=over 4

=item * Natively

A session setting is C<SET>, or C<PRAGMA> on SQLite. An extension is
C<CREATE EXTENSION> on PostgreSQL, C<INSTALL> then C<LOAD> on DuckDB, and a
loadable library on SQLite.

=item * QuickORM

The schema builder's C<setting> keyword writes C<SET> or C<PRAGMA>. Its
C<extension> keyword writes PostgreSQL's and DuckDB's statements, and croaks
on MySQL, MariaDB, and SQLite.

=back

=head2 Version numbers

=over 4

=item * Natively

PostgreSQL has its own number (C<170004> for 17.4). The others give a version
string.

=item * QuickORM

On PostgreSQL, C<server_version()> returns PostgreSQL's own number. Elsewhere
it returns C<major * 1_000_000 + minor * 1_000 + patch> (L</ASKING THE DIALECT>).

=back

=head2 Forked children

=over 4

=item * Natively

A child that uses or frees a database handle it inherited can break the
parent's session.

=item * QuickORM

A forked child opens its own connection on first use. On PostgreSQL, MySQL,
and MariaDB the inherited socket is pointed at C</dev/null>. L<DBD::MariaDB>
closes the session at exit even so, so inherited MySQL family handles are also
disconnected in an C<END> block after their sockets are pointed away.

=back

=head2 Cancelling an async query

=over 4

=item * Natively

MySQL and MariaDB stop a running query with C<KILL QUERY> from another
connection. PostgreSQL's driver cancels it directly.

=item * QuickORM

On every database, reading the iterators of a cancelled query throws.

=item * Still different

On PostgreSQL the query is cancelled, which aborts its transaction. On MySQL
and MariaDB, QuickORM sends no C<KILL QUERY>. It waits for the result and
discards it.

=back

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
