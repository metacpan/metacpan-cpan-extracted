package DBIx::QuickORM::Manual::Dialects;
use strict;
use warnings;

our $VERSION = '0.000041';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Dialects - What differs between the supported databases.

=head1 DESCRIPTION

This page covers what still differs between the supported databases, and what
the ORM makes the same on all of them. The supported databases are PostgreSQL,
MySQL, MariaDB, SQLite, DuckDB, Oracle, Microsoft SQL Server, Firebird, and
Exasol. PostgreSQL is the baseline: everything in the other pages works on it
as shown.

Each database's dialect module, such as L<DBIx::QuickORM::Dialect::Oracle>,
has the details this page leaves out.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 ASKING THE DIALECT

=for highlighter language=perl

    my $dialect = $orm->connection->dialect;

    # 'PostgreSQL', 'MySQL', 'MariaDB', 'SQLite', 'DuckDB',
    # 'Oracle', 'SQLServer', 'Firebird', or 'Exasol'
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

=item * C<supports_limit()>

=item * C<supports_isolation()>

=item * C<isolation_levels()>

=item * C<supports_async()>

=item * C<supports_second_connection($dbh)>

=item * C<supports_temp_views()>

=item * C<temp_ddl_transactional()>

=item * C<having_uses_alias()>

=item * C<supports_upsert(\%table, $map, \@updates)>

=item * C<upsert_any_key()>

=item * C<update_returning_refused(\%table, $map)>

=item * C<bind_limit()>

=item * C<insert_rows_limit()>

=item * C<reruns_failed_statements()>

=back

B<NOTES:>

=over 4

=item 1.

The ORM tells MySQL and MariaDB apart by the server's version string, which names MariaDB.

=item 2.

Through L<DBD::ODBC>, the ORM picks the dialect from the name the database reports, so one driver reaches both SQL Server and Exasol.

=back

=head1 AT A GLANCE

=over 4

=item * Drivers

L<DBD::Pg>, L<DBD::MariaDB> or L<DBD::mysql> for both MySQL and MariaDB
(L<DBIx::QuickORM::Dialect::MySQL/DBD::mysql>), L<DBD::SQLite>, L<DBD::DuckDB>, L<DBD::Oracle>, L<DBD::Firebird>,
and L<DBD::ODBC> for SQL Server and Exasol. Exasol also works through any other
DBI driver that reaches it (L</EXASOL>).

=item * Minimum versions

MariaDB 10.5 (for C<INSERT ... RETURNING>), SQLite library 3.35, Oracle 23ai,
and Firebird 5.0. With an older version, connecting croaks and names the
version found. The ORM refuses a DBD::SQLite built against an older system
library.

SQL Server, Exasol, and DBD::Firebird have no minimum that QuickORM checks.
Tested were SQL Server 2025 and Exasol 2026.2. SQL Server needs 2012 or later
for C<OFFSET ... FETCH>. The Firebird dialect needs DBD::Firebird 1.49 or
later, which has the C<fb_> attribute names it sets. The tested version is
DBD::Firebird 1.68. A DBD::Firebird older than 1.49 ignores those attributes
without an error, so text comes back as undecoded bytes.

=item * C<RETURNING>

PostgreSQL, SQLite, DuckDB, and Firebird support it on every statement.
MariaDB supports it on C<INSERT> and C<DELETE>. SQL Server's C<OUTPUT> clause
does the same job, except on a table with an enabled trigger. MySQL, Oracle,
and Exasol do not support it. Where it is missing, the ORM reads a written row
back by its key (L</RETURNING>).

=item * Transactions

Oracle, SQL Server, Firebird, and Exasol open and end the root transaction
through the driver, since none of them can run C<BEGIN> while the handle
commits each statement (L</Failed statements in a transaction>).

=item * Savepoints (nested transactions)

Every database except DuckDB and Exasol (L</TRANSACTIONS>). Oracle and SQL
Server have no statement to release a savepoint, so a savepoint ends with its
transaction.

=item * Isolation levels

PostgreSQL, MySQL, MariaDB, Oracle, SQL Server, and Firebird. Oracle takes
only C<read committed> and C<serializable>. Firebird has no
C<read uncommitted>. Only SQL Server takes C<snapshot>. SQLite, DuckDB, and
Exasol croak if you name a level.

=item * C<async()> and C<aside()>

PostgreSQL, MySQL, and MariaDB (L</BACKGROUND QUERIES AND FORKING>).

=item * Second connection (C<aside()>, C<forked()>, a forked child)

Servers and database files, but not DuckDB, an in-memory SQLite database, or
an ORM given a C<dbh>.

=item * Temporary tables

Every database except Oracle, SQL Server, Firebird, and Exasol, where
C<temp_table()> croaks (L</TEMPORARY TABLES AND VIEWS>).

=item * Temporary views

PostgreSQL, SQLite, and DuckDB.

=item * Session time zone

Every database except SQLite and SQL Server. MySQL and MariaDB need time zone
tables for zone names. DuckDB takes zone names only (L</TIME ZONES>).

=item * Foreign key actions

Every database except DuckDB and Exasol. Oracle has only C<ON DELETE CASCADE>
and C<ON DELETE SET NULL>. C<restrict> and C<no action> work everywhere but
DuckDB, since they ask only that the change be refused (L</SCHEMA BUILDING>).

=item * Tables that reference each other, in schema building

Croaks on SQLite and DuckDB.

=item * Errors

PostgreSQL gives a SQLSTATE. MySQL, MariaDB, SQLite, Oracle, and Firebird give
a native code. Exasol gives a SQLSTATE for the common errors, and DuckDB and
SQL Server give only a message that QuickORM can use (L</ERRORS>).

=item * SQL with several statements

PostgreSQL runs them all when the SQL has no binds. MySQL, Percona and MariaDB refuse them. SQLite runs the first statement, and DuckDB croaks. QuickORM promises nothing for Oracle, SQL Server, Firebird, and Exasol (L</SQL WITH SEVERAL STATEMENTS>).

=item * Values bound as text

SQLite binds values as text (L</SQL YOU WRITE>).

=back

=head1 DIALECT KEYS

A per-database value, such as a C<db_type> or C<schema_sql>, is a hash keyed
by dialect key. For each database, the ORM uses one entry.

    my %db_type = (
        postgresql => 'citext',
        any_mysql  => 'varchar(200)',
        any        => 'text',
    );

    my $pg      = DBIx::QuickORM::Dialect->for_name('postgresql')->pick_value(\%db_type);    # 'citext'
    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb')->pick_value(\%db_type);       # 'varchar(200)'
    my $sqlite  = DBIx::QuickORM::Dialect->for_name('sqlite')->pick_value(\%db_type);        # 'text'

The keys are:

=over 4

=item * C<postgresql>, C<mysql>, C<mariadb>, C<sqlite>, C<duckdb>, C<oracle>, C<sqlserver>, C<firebird>, C<exasol> - One database each. These are also the dialect names, as C<for_name()> and the C<dialect> argument take them.

=item * C<any_mysql> - MySQL and MariaDB.

=item * C<any> - Every database.

=back

The ORM looks for the database's own key first, then C<any_mysql> on MySQL and
MariaDB, then C<any>.

A dialect of your own adds its keys when its module is loaded (see
C<register()> in L<DBIx::QuickORM::Registry::Dialect>, and
L<DBIx::QuickORM::Manual::CustomDialect> on writing one). Schema building croaks
if a key's dialect is not loaded yet, so load the module before declaring a
schema that uses its keys.

=head1 RETURNING

    my $ann = $orm->insert(users => {
        name  => 'Ann',
        email => 'ann@example.com',
    });
    $ann->update({name => 'Ann B'});

    # every field, on every database
    my @have = sort keys %{$ann->row_data};

    # 'Ann B' everywhere, since a field the row lacks is fetched when read
    my $name = $ann->field('name');

With C<RETURNING>, C<insert()> and C<update()> on a row read back the default
fields and the fields that were written. After an update, the ORM also reads
back the fields already in the row. Where C<RETURNING> is not supported, a C<SELECT>
in the same transaction reads the row back by its key
(L</Rows written without RETURNING>).

B<NOTES:>

=over 4

=item 1.

QuickORM does not use MariaDB's C<UPDATE ... RETURNING>, which leaves out rows that matched without changing (MDEV-41113).

=item 2.

After a write under the C<read_back> mode C<'off'>, C<cas_update()> compares with the values you gave. If the database stored something else, it reports a conflict.

=item 3.

On MySQL, Oracle, and Exasol, and on SQL Server tables with triggers, the ORM reads a row back by its key. If it cannot know the key, it croaks before it writes, unless C<read_back> is C<'off'>. This happens when you insert into a table with no primary key, set a key with C<sql()>, or call C<insert_many()> without giving the keys. An insert that returns no rows works (L<DBIx::QuickORM::Manual::ReadBack/WRITES THAT NEED RETURNING>).

=item 4.

On MySQL, C<insert()> needs the whole compound key. UUID key fields generated by the ORM count as given.

=item 5.

On MySQL, C<insert()> can only read back a key generated by the database when the column is C<AUTO_INCREMENT>. For any other column, give the key yourself. See L<DBIx::QuickORM::Manual::ReadBack/READING THE KEY> for what happens when the key cannot be read.

=item 6.

On MySQL and MariaDB, C<update()> croaks if it sets a primary key field to C<sql()>. Under the C<read_back> mode C<'off'> it does not croak. The update is written, and the row loses its key. After that, fetch, update, and delete will croak for that row (C<update_row()> in L<DBIx::QuickORM>).

=item 7.

On MySQL, Percona, Oracle, and Exasol, and on SQL Server tables with triggers, C<< $h->delete(mark_deleted => 1) >> first selects the keys, then deletes the rows with those keys. The C<SELECT> locks the rows with C<FOR UPDATE> on MySQL, Percona, and Oracle, and with C<WITH (UPDLOCK, ROWLOCK)> on SQL Server. Both run in one transaction, which the ORM opens unless one is already open. Every row it deletes is reported to row objects you already fetched, at any isolation level (L<DBIx::QuickORM::Handle>).

=item 8.

Without C<RETURNING>, QuickORM generates a UUID key that the database would otherwise fill (L<DBIx::QuickORM::Manual::Keys>).

=item 9.

DuckDB refuses C<UPDATE ... RETURNING> on a row referenced by a foreign key in another table. On such a table the ORM reads an updated row back with a C<SELECT>.

=item 10.

On Oracle, Exasol, and SQL Server tables with triggers, a key the database generates is read from the identity column after the insert. If a trigger fills the key, the ORM does not find it. L<DBIx::QuickORM::Manual::ReadBack/READING THE KEY> says what happens then.

=item 11.

On a SQL Server table with an enabled trigger, the key comes from C<SCOPE_IDENTITY()>, sent in the same statement as the insert. The scan finds the triggers, so scan again after adding or removing one (C<< rescan => 1 >>).

=item 12.

On Exasol, the generated key can be read only inside a transaction. The ORM opens one around the insert, except under the C<read_back> mode C<'off'>, where the row comes back without its key.

=back

=head1 TRANSACTIONS

    my $nested = eval {
        $orm->txn(sub {
            # a savepoint. DuckDB and Exasol have none, so this croaks
            $orm->txn(sub { $orm->insert(users => {name => 'Bob'}) });
        });
        1;
    };

B<NOTES:>

=over 4

=item 1.

On DuckDB and Exasol, C<insert_many()> and C<find_or_insert()> inside a transaction run in it directly, where other databases take a savepoint. A failed insert leaves the transaction unusable.

=item 2.

On PostgreSQL, MySQL, MariaDB, Oracle, and SQL Server, QuickORM sets the isolation level of every root transaction, and the session's level for statements outside transactions, unless the isolation is C<server>. The default level is C<read committed>. You can set a different level on the ORM, or for one transaction in the C<txn()> call (L</Isolation level>, L<DBIx::QuickORM::Manual::Transactions>).

=item 3.

MySQL and MariaDB with C<binlog_format=STATEMENT> refuse writes at C<read committed>, outside transactions too. Switch the server to C<ROW> or C<MIXED>, or give the ORM C<< isolation => 'repeatable read' >>.

=item 4.

On MySQL and MariaDB, an ORM-wide C<< isolation => 'server' >> leaves the session at the server's default, usually C<repeatable read>. A C<< txn(isolation => 'server') >> runs at the session's level, which the ORM set. At C<repeatable read>, C<find_or_insert()> does not see a row that another session inserted after the transaction's snapshot was taken, and dies with the unique key error. C<upsert()> and C<upsert_many()> read the row back with C<SELECT ... FOR UPDATE>, which sees that row. On MariaDB with C<innodb_snapshot_isolation> on, the upsert raises error 1020 instead (L<DBIx::QuickORM::Manual::Upsert/"HOW EACH DATABASE RUNS AN UPSERT">).

=item 5.

On every database, after a statement fails in a transaction, later statements croak and a commit rolls back instead (L</Failed statements in a transaction>).

=item 6.

Oracle commits before and after each statement that creates, changes, or drops a table, even inside a transaction.

=item 7.

SQL Server ends the whole transaction when it picks the transaction as a deadlock victim, even inside a nested one. Exasol rolls the whole transaction back after a transaction collision.

=back

=head1 BACKGROUND QUERIES AND FORKING

    my $memory = DBIx::QuickORM->new(
        connect => sub { DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1}) },
    );

    # croaks, since no second connection can reach this SQLite database
    my $ok = eval { $memory->handle(\'SELECT 1 AS one')->forked->iter; 1 };

C<can_async()>, C<can_aside()>, and C<can_forked()> on a handle return true if
that mode can run (L<DBIx::QuickORM::Manual::Background>).

B<NOTES:>

=over 4

=item 1.

C<async()> and C<aside()> need PostgreSQL, MySQL, or MariaDB.

=item 2.

C<aside()>, C<forked()>, and a forked child using the ORM need a second connection to the same data. The ORM opens no second connection to DuckDB, to in-memory SQLite (including a shared-cache C<file::memory:> URI), or for an ORM given a C<dbh>.

=item 3.

A forked child reconnects on its first use of the ORM and leaves the parent's session alone (L</Forked children>).

=item 4.

Canceling an async query aborts the enclosing transaction on PostgreSQL, and blocks until the query ends on MySQL and MariaDB (L</Canceling an async query>).

=item 5.

On some platforms a child forked while a PostgreSQL async query is pending may crash on exit (L<https://github.com/bucardo/dbdpg/issues/218>).

=back

=head1 TEMPORARY TABLES AND VIEWS

See L<DBIx::QuickORM::Manual::TempTables>. These parts differ between
databases:

=over 4

=item * On Oracle, SQL Server, Firebird, and Exasol, C<temp_table()> and C<temp_view()> croak. Exasol has no temporary tables, and the ORM cannot use those of the other three (each dialect's documentation says why). On SQL Server this is a known limitation. Lifting it needs the ORM to run those statements through ODBC's direct execution.

=item * MySQL and MariaDB have no temporary views, so C<temp_view()> croaks there.

=item * Creating and dropping a temporary table roll back with the transaction on every database where C<temp_table()> works (L</Temporary tables in transactions>).

=item * An enum column is C<text> with a C<CHECK>, except on MySQL and MariaDB (L</Enums in temporary tables>).

=item * Foreign keys declared through the builder are known to the ORM only, and the database does not enforce them (L</Foreign keys of temporary tables>).

=item * MySQL cannot open one temporary table twice in a query, so a self-join of a temporary table fails with "Can't reopen table". MariaDB can.

=item * Identity columns, generated columns, and the C<using> option of an index differ between databases in the ways listed under L</SCHEMA BUILDING>.

=item * If you drop a temporary table that a temporary view reads from, PostgreSQL refuses. SQLite and DuckDB drop it and leave a view that fails when used.

=back

=head1 SCANNING

What the scan (C<new()> in L<DBIx::QuickORM>) reads:

=over 4

=item * PostgreSQL: C<current_schema()>, with views and materialized views.

=item * MySQL and MariaDB: C<DATABASE()>, with views. The connection croaks when no database is selected.

=item * SQLite: C<main>, with views. Attached databases are not read.

=item * DuckDB: the current database and schema, with views.

=item * Oracle: the session's current schema, with views and materialized views.

=item * SQL Server: the session's default schema in the current database, with views.

=item * Firebird: the whole database, with views, since Firebird 5 has no schemas.

=item * Exasol: C<CURRENT_SCHEMA>, with views.

=back

B<NOTES:>

=over 4

=item 1.

The scan leaves out unique keys it cannot use: partial and expression indexes, MySQL prefix indexes, DuckDB indexes over expressions, and SQL Server filtered indexes. Exasol has no unique keys.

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

Oracle, Firebird, and Exasol store a name written without quotes in upper case, so the map holds it that way (L</SQL YOU WRITE>).

=item 8.

The scan reads each database's catalog into the same map (L</Schema scanning>).

=back

=head1 SCHEMA BUILDING

See L<DBIx::QuickORM::Manual::SchemaBuilding>. These parts differ between
databases:

=over 4

=item * Enums differ (L</Enums in schema building>).

=item * Tables that reference each other get their foreign keys afterward, through C<ALTER TABLE>. SQLite and DuckDB cannot add a key to a table, so they croak.

=item * On DuckDB, schema building croaks if a foreign key declares an action. Exasol takes only C<restrict> and C<no action>, and writes no clause for them, since it always refuses the change. Oracle takes C<on_delete> of C<cascade>, C<set null>, C<restrict>, or C<no action>, and C<on_update> of C<restrict> or C<no action>. SQL Server and Firebird write C<restrict> as C<NO ACTION>, which refuses the same changes.

=item * C<identity> needs PostgreSQL 10 or later. On MySQL and MariaDB the column must be a key. On SQLite, an identity column in the primary key must be the only primary key column and must be declared C<integer>. An identity column outside the primary key is numbered by a trigger and cannot be C<NOT NULL> (L</Identity columns>).

=item * A C<generated> column is stored on PostgreSQL, MySQL, MariaDB, SQLite, and SQL Server. DuckDB, Oracle, and Firebird compute it on read, and Exasol croaks. It needs PostgreSQL 12 or later.

=item * C<using> (the index type) works on PostgreSQL, MySQL, and MariaDB, and croaks on the other databases.

=item * On MySQL and MariaDB, index declarations go inside C<CREATE TABLE>, and an index given as a whole statement runs after it.

=item * Exasol has no unique keys, checks, or indexes of your own, so schema building croaks for them. An index given as Exasol's own SQL is kept, and one given as C<< dialect => {exasol => undef} >> is skipped (L<DBIx::QuickORM::Dialect::Exasol>).

=item * C<extension> works on PostgreSQL and DuckDB only (L</Settings and extensions>).

=item * Collation names differ on every database. PostgreSQL quotes them, Exasol croaks, and the others write them as given.

=item * The ORM looks up a per-database value (C<db_type>, C<identity>, C<collate>, C<indexed>, C<schema_sql>, C<view_sql>) by the exact dialect first, then C<any_mysql> (MySQL and MariaDB), then C<any>. So a C<mysql> value applies to MySQL alone, and a C<mariadb> value to MariaDB alone.

=back

=head1 COLUMN TYPES

    # `token` uuid
    my $new = My::Feelings->build_sql(dialect => 'mariadb');

    # `token` binary(16), because MariaDB 10.6 has no uuid type
    my $old = My::Feelings->build_sql(dialect => 'mariadb', version => '10.6');

With no C<version>, C<build_sql()> writes SQL for the newest server.
C<My::Feelings> is defined in L</Enums in schema building>.

Each dialect lists the column types of its database, with facts such as their
largest size. It also has a map of common names, such as C<json> or C<text>, to
the column type that its database normally uses for each. A type says which
common names it looks for, so it can work on any database without knowing how
that database spells its column types.

B<Writing a column:> When a column has a C<type> and no C<db_type>, schema
building and temporary tables use the first of these that has a column type for
the database:

=over 4

=item 1.

The ORM's C<column_types>, for one of the type's common names (L<DBIx::QuickORM/CONSTRUCTION>).

=item 2.

The type's own column type for this dialect.

=item 3.

The dialect's column type for one of the type's common names.

=item 4.

The first column type in the type's C<db_types> that the database has.

=back

For example, the JSON type looks for the common name C<json>. PostgreSQL's
column type for it is C<jsonb>, so the column is C<jsonb>.

B<Reading a column:> Under C<autotype>, a type takes a field if it claims the
field's column type, or if the field's name matches one of its patterns and the
column can hold its values.

See L<DBIx::QuickORM::Role::Type> for the entries of a type's map, and
L<DBIx::QuickORM::Dialect> for the entries of a dialect's map.

=head2 Adding column types

C<append_type_info()> adds what a dialect or a type lacks. To store UUIDs as
text on MySQL, add a common name of your own, and a type that looks for it:

    use DBIx::QuickORM::Dialect::MySQL;
    DBIx::QuickORM::Dialect::MySQL->append_type_info(common_map => {text_uuid => 'varchar(36)'});

    package My::Type::TextUUID;
    use parent 'DBIx::QuickORM::Type::UUID';

    sub db_type_map {
        my $class = shift;
        return {%{$class->SUPER::db_type_map}, common_names => ['text_uuid', 'uuid']};
    }

    1;

A column with the type C<+My::Type::TextUUID> is C<varchar(36)> on MySQL and
MariaDB. Other databases have no C<text_uuid>, so the column gets the column
type for C<uuid> there. The UUID type and every other ORM in the program do not
change.

B<NOTES:>

=over 4

=item 1.

C<append_type_info()> cannot replace an entry. Suppose you add C<uuid> to a dialect that does not have it. If a later version of the dialect adds its own C<uuid>, your entry is no longer used. A name of your own, such as C<text_uuid>, avoids that.

=item 2.

What you add applies to the whole program. See L<DBIx::QuickORM::Role::TypeInfo>.

=back

=head2 Common names

The core dialects have a column type for each of these common names:

=over 4

=item * C<uuid> - Used by the UUID type.

C<uuid> on PostgreSQL, SQLite, DuckDB, and MariaDB 10.7 and later.
C<binary(16)> on MySQL, older MariaDB, and Firebird. C<varchar2(36)> on
Oracle, C<uniqueidentifier> on SQL Server, and C<HASHTYPE(16 BYTE)> on Exasol
(L</UUIDs>).

=item * C<json> - Used by the JSON type, which falls back to C<text>.

C<jsonb> on PostgreSQL 9.4 and later. C<clob> on Oracle, C<blob sub_type text>
on Firebird, and C<VARCHAR(2000000) UTF8> on Exasol. C<nvarchar(max)> on SQL
Server before 2025. C<json> elsewhere (L</JSON>).

=item * C<datetime> - Used by the DateTime type.

Instants: C<timestamptz> on PostgreSQL and DuckDB, C<timestamp with time zone>
on Oracle and Firebird, C<datetimeoffset> on SQL Server, and
C<TIMESTAMP(6) WITH LOCAL TIME ZONE> on Exasol. Wall clocks with no zone:
C<datetime(6)> on MySQL and MariaDB, and C<datetime> on SQLite. For an instant
on those three, give C<db_type> (C<timestamp> on MySQL and MariaDB).

=item * C<boolean> - Used by the Boolean type.

C<boolean>, C<tinyint(1)> on MySQL and MariaDB, which store a C<BOOLEAN> that
way, or C<bit> on SQL Server. The databases return true and false in
different forms. DuckDB returns an empty string for false, and Oracle returns
C<TRUE> for true. The Boolean type reads each as C<JSON::PP::true> or
C<JSON::PP::false>, and writes 1 or 0.

The Boolean type also takes fields of the column types that some databases use in place
of C<boolean>: C<tinyint(1)> on MySQL and MariaDB, and C<bit> on SQL Server. To keep those fields as plain numbers, use
L<DBIx::QuickORM::Type::Boolean::Strict>.

=item * C<text> - Text of any length.

C<text> on PostgreSQL, SQLite, and DuckDB. C<longtext> on MySQL and MariaDB,
C<clob> on Oracle, C<nvarchar(max)> on SQL Server, C<blob sub_type text> on
Firebird, and C<VARCHAR(2000000) UTF8> on Exasol.

=item * C<indexed_text> - Text that fits whole in an index or a unique key.

C<text> on PostgreSQL, SQLite, and DuckDB, which index text of any length.
C<varchar(255)> on MySQL, MariaDB, and Firebird, C<varchar2(255 char)> on
Oracle, and C<VARCHAR(255) UTF8> on Exasol. C<nvarchar(450)> on SQL Server,
which is 900 bytes, the largest key of a clustered index.

=item * C<decimal> - An exact decimal number.

C<numeric> on PostgreSQL and C<number> on Oracle, both of any precision.
C<decimal(38,10)> on MySQL, MariaDB, DuckDB, SQL Server, and Firebird, and
C<DECIMAL(36,10)> on Exasol, which has no larger precision. C<text> on
SQLite, since a numeric column there may store a decimal as a floating point
number.

=item * C<binary> - Bytes of any length.

C<bytea> on PostgreSQL, C<longblob> on MySQL and MariaDB, C<varbinary(max)>
on SQL Server, and C<blob> on SQLite, DuckDB, Oracle, and Firebird. Exasol
has no type for bytes, so it has no C<binary>.

=back

=head1 NUMBERS

The ORM never does arithmetic on values from the database, and never converts
them to numbers. A field with no type has the value that the driver returned.
A decimal is a string, so it keeps every digit until your code uses it in
arithmetic.

These column types and drivers may still lose digits:

=over 4

=item * SQLite has no decimal type. It stores a C<DECIMAL> or C<NUMERIC> value as a floating point number, unless it is a whole number of at most 18 digits. Use C<TEXT> for exact decimals.

=item * DBD::DuckDB reads C<DECIMAL> as a floating point number, so a decimal with more than about 15 digits changes when it is read. The ORM still stores every digit that fits the column. Do not use such a column as a key (L<DBIx::QuickORM::Dialect::DuckDB/WARNING: EXTRA EXPERIMENTAL>). See L<https://github.com/giterlizzi/perl-DBD-DuckDB/issues/61>.

=item * In SQL that you write yourself, DBD::DuckDB can change a bind that looks like a number or a boolean. See L<DBIx::QuickORM::Dialect::DuckDB/WARNING: EXTRA EXPERIMENTAL>.

=item * MySQL and MariaDB send a C<FLOAT> with about 6 digits, so 16777216 arrives as 16777200. Use C<DOUBLE>.

=item * L<DBD::MariaDB> and L<DBD::mysql> turn a C<DOUBLE> into a number with Perl's own conversion. Before Perl 5.30, that conversion gets the last few bits of some numbers wrong, mostly very large and very small ones.

=item * PostgreSQL before version 12 sends a C<DOUBLE PRECISION> with 15 digits and a C<REAL> with 6. To get all of them, run C<SET extra_float_digits = 3> in your C<connect> sub.

=item * The Exasol ODBC driver sends a C<DOUBLE> with about 9 digits, although the database stores all of them. Use C<DECIMAL>, or select the value with C<CAST(... AS VARCHAR(60))>, which returns 15 digits.

=item * Most drivers send a Perl floating point number with 15 digits, so C<0.1 + 0.2> is stored as 0.3 even in a C<DOUBLE> column. To store all of its digits, pass C<sprintf('%.17g', $number)>.

=back

See L<DBIx::QuickORM::Manual::MoneyTypes> before you store money.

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
MySQL, MariaDB, DuckDB, Oracle, Firebird, and Exasol.

B<NOTES:>

=over 4

=item 1.

SQLite and SQL Server have no session time zone. On SQL Server, a C<datetimeoffset> value keeps its own offset.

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

On Oracle, Firebird, and Exasol, and on SQL Server before 2025, the JSON type stores text (L</COLUMN TYPES>), so autotype claims those fields by name only too. QuickORM does not use Oracle's C<JSON> type, since L<DBD::Oracle> 1.95 cannot read it.

=item 3.

Compare-and-swap (C<cas_update()>, or C<cas> on C<update()>) compares with C<=>. PostgreSQL C<json> has no C<=> (C<jsonb> does), so the database raises an error. Compare a plain field instead.

=item 4.

MySQL compares a text bind with a C<JSON> column as a JSON string, so a stored object or array never equals it, and C<cas_update()> returns undef.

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
    my $kind = $err->kind;    # 'unique_violation' on every database but Exasol, which has no unique keys

    # '23505' on PostgreSQL, '23000' on MySQL and MariaDB, 'S1000' on SQLite and DuckDB
    my $state = $err->state;

    # 7 on PostgreSQL, 1062 on MySQL and MariaDB, 2067 on SQLite, 1 on DuckDB
    my $native = $err->native;

Code against C<kind()> and C<retriable()>, not C<state()> or C<native()>
(L</Error kinds>, L<DBIx::QuickORM::Manual::Errors>).

B<NOTES:>

=over 4

=item 1.

Oracle and Firebird report C<S1000> as the SQLSTATE of every error. The native code is the C<ORA-> number on Oracle (1 for a unique violation), and the SQLCODE on Firebird (-803).

=item 2.

Through L<DBD::ODBC>, SQL Server reports the same native code for every error, and a SQLSTATE that often belongs to a later message.

=item 3.

Exasol reports SQLSTATE C<27002> for a duplicate primary key.

=back

=head1 SQL YOU WRITE

    # "users", or `users` on MySQL and MariaDB
    my $q    = $orm->connection->dialect->quote_identifier('users');
    my @rows = $orm->handle(\"SELECT * FROM $q")->all;

B<NOTES:>

=over 4

=item 1.

The ORM quotes every name it writes, spelled as the scan reports it. A quoted name matches only that spelling on most databases (PostgreSQL stores an unquoted C<Users> as C<users>).

=item 2.

Oracle, Firebird, and Exasol store a name written without quotes in upper case. A table made with C<CREATE TABLE users> is C<USERS>, so name it C<USERS> in calls to the ORM.

=item 3.

DuckDB matches names without regard to case, quoted or not. On SQL Server the database's collation decides, and the default collation ignores case.

=item 4.

SQLite binds values as text. Column comparisons still work through affinity, but C<< sql('COUNT(*) > ?', 1) >> in C<having()> matches nothing. Write C<sql('COUNT(*) > 1')> or C<< sql('COUNT(*) > CAST(? AS INTEGER)', $min) >>.

=item 5.

C<having()> may name a computed field on every database (L</A computed field in HAVING>). On MySQL and MariaDB, give the computed field a name that no grouped field has, since a grouped field of that name takes precedence.

=item 6.

On MySQL and MariaDB, the connection's handle quotes the values the ORM writes into SQL (an enum value, a default, a view's bind). The handle follows the session's SQL mode, C<NO_BACKSLASH_ESCAPES> included.

=item 7.

SQL built with no connection (C<build_sql()>) escapes with backslashes, which MySQL's default mode reads as escapes. On a server running C<NO_BACKSLASH_ESCAPES>, that SQL writes the wrong strings.

=item 8.

Text interpolated into the SQL can add more statements on PostgreSQL and SQL Server, and on MySQL, Percona and MariaDB if your connection turns multi-statements on (L</SQL WITH SEVERAL STATEMENTS>). Bound values cannot. This covers C<sql()>, C<where()> text, SQL given to C<do()>, and SQL given to C<select()> or C<bulk_write()> on the connection.

=back

=head1 SQL WITH SEVERAL STATEMENTS

Send one statement at a time. When you write SQL with several statements, the
result depends on the database:

=over 4

=item * MySQL, Percona and MariaDB

The query croaks. If your C<connect> sub turns on the driver's multi-statements attribute, every statement runs, and the ORM reads only the first result. An error in a later statement may go unnoticed.

=item * PostgreSQL

If the SQL has no binds, every statement runs in one implicit transaction, so a failure undoes them all. Only the last statement's rows come back. If the SQL has binds, the query croaks.

=item * SQLite

Only the first statement runs. The rest are ignored without an error.

=item * DuckDB

The query croaks.

=item * Oracle, SQL Server, Firebird, and Exasol

The result is not tested, and QuickORM promises nothing. Send one statement at a time.

=back

=head1 BULK INSERTS

C<insert_many()> puts as many rows in one statement as C<bind_limit()> and
C<insert_rows_limit()> on the dialect allow (L</Bind limits>,
L<DBIx::QuickORM::Manual::BulkInsert>). On Oracle and Firebird each
C<INSERT> writes one row, and on SQL Server at most 1000.

=head1 UPSERT

C<upsert()> sends C<INSERT ... ON CONFLICT> on PostgreSQL 9.5 and later,
SQLite, and DuckDB, and C<INSERT ... ON DUPLICATE KEY UPDATE> on MySQL and
MariaDB. Elsewhere it reads the row first, then updates or inserts it
(L<DBIx::QuickORM::Manual::Upsert/"HOW EACH DATABASE RUNS AN UPSERT">).

=head1 DUCKDB

B<Consider this dialect more experimental than the others.> L<DBD::DuckDB> has
flaws that QuickORM cannot fully work around, and some of them change your data
without an error. Read L<DBIx::QuickORM::Dialect::DuckDB/WARNING: EXTRA EXPERIMENTAL>
before you use it.

DuckDB locks its database file for one connection. Close any other handle on
the file before the ORM opens it. A second connection in the same process does
not see tables created by the first.

=head1 ORACLE

See L<DBIx::QuickORM::Dialect::Oracle>.

=over 4

=item * Set C<NLS_LANG> to C<AMERICAN_AMERICA.AL32UTF8> before the first connect, or pass C<< ora_charset => 'AL32UTF8' >> in the connect attributes. Without either, L<DBD::Oracle> mangles text that is not ASCII.

=item * Oracle stores an empty string as NULL. A row written with C<''> in a field reads back with undef there, and a C<NOT NULL> column refuses C<''>.

=item * An Oracle C<DATE> holds a time of day, to the second, and refuses fractional seconds.

=back

=head1 SQL SERVER

See L<DBIx::QuickORM::Dialect::SQLServer>.

=over 4

=item * QuickORM reaches SQL Server through L<DBD::ODBC> and Microsoft's ODBC driver. L<DBIx::QuickORM::Dialect::SQLServer/CONNECTING> shows a full DSN. Use a L<DBD::ODBC> built with Unicode support, which is the default on Linux, and store text in C<nvarchar>.

=item * The error kinds come from SQL Server's English messages. For a login whose language is not English, C<kind()> is undef.

=item * A C<UNIQUE> constraint allows only one row with a NULL.

=item * L<DBD::ODBC> cannot fetch C<geography> or C<geometry> values. The scan finds those fields, and they take WKT text, but reads must leave them out (L<DBIx::QuickORM::Dialect::SQLServer>, note 9).

=back

=head1 FIREBIRD

See L<DBIx::QuickORM::Dialect::Firebird>.

=over 4

=item * The DSN must hold C<ib_charset=UTF8>, or connecting croaks.

=item * If a bound string is longer than the C<VARCHAR> column it is compared with or written to, L<DBD::Firebird> croaks with "String truncation", even in a C<WHERE>.

=back

=head1 EXASOL

See L<DBIx::QuickORM::Dialect::Exasol>.

=over 4

=item * Exasol has no unique keys, checks, indexes of your own, temporary tables, or binary type. Schema building croaks for a unique key, a check, or an index not given as Exasol's own SQL, and C<temp_table()> croaks.

=item * The dialect uses only plain DBI calls, so any DBI driver that reaches Exasol works. A handle from L<DBD::ODBC> or from a private C<DBD::Exasol> gets the dialect on its own. For a driver of another name, pass C<< dialect => 'DBIx::QuickORM::Dialect::Exasol' >> to C<new()> in L<DBIx::QuickORM>.

=item * Through L<DBD::ODBC>, add C<CHARACTERDISPLAYSIZE=2> to the DSN. Without it, fetching some timestamps, and text with characters outside the Basic Multilingual Plane, fails with "String data, right truncated". Do not add C<ENCODING=UTF-8>, which the driver refuses.

=item * L<DBIx::QuickORM::Dialect::Exasol/CONNECTING> shows a full DSN for Exasol's ODBC driver.

=item * If two sessions upsert the same row at once, one of them can die with a transaction collision, which is a serialization failure. The ORM does not retry it, so wrap those upserts in C<< txn(retry => $n) >> (L<DBIx::QuickORM::Manual::Upsert/"HOW EACH DATABASE RUNS AN UPSERT">).

=back

=head1 OTHER DATABASES

L<DBIx::QuickORM::Dialect::Generic> is a basic dialect for a database that has
no dialect of its own. It works through L<DBI>'s own methods, and you turn on
what your database can do:

    my $orm = DBIx::QuickORM->new(
        connect => $connect,
        dialect => DBIx::QuickORM::Dialect::Generic->new(
            limit    => 'fetch',
            datetime => 'DateTime::Format::Pg',
        ),
    );

=over 4

=item * The dialect is untested on your database. Test your application against it first.

=item * The ORM never chooses this dialect. If the database is not supported and you do not pass C<dialect>, connecting croaks.

=item * The ORM cannot create tables or views through this dialect, temporary ones included.

=item * To change what the dialect does, write a subclass (L<DBIx::QuickORM::Manual::CustomDialect/STARTING FROM THE GENERIC DIALECT>).

=back

=head1 DIFFERENCES THE ORM HIDES

Each section says what the databases do natively, then what QuickORM does on
all of them.

=head2 Temporary tables in transactions

    use DBIx::QuickORM::DSL ':temp';

    my $scratch = $orm->temp_table(sub { column 'n' => {db_type => 'integer'} });

    my $txn = $orm->txn;
    $scratch->drop;    # on MySQL and MariaDB the DROP waits for the commit
    $txn->rollback;

    my $live = $scratch->is_live;    # true wherever temp_table() works: the drop is undone

=over 4

=item * Natively

PostgreSQL, SQLite, and DuckDB roll back creating and dropping a temporary
table. On MySQL and MariaDB only its rows roll back: C<CREATE TEMPORARY TABLE>
and C<DROP TEMPORARY TABLE> survive a rollback (without committing the open
transaction). C<CREATE INDEX>, and C<DROP TABLE> without C<TEMPORARY>, commit
the open transaction.

=item * QuickORM

With QuickORM, every database where C<temp_table()> works rolls them back. On MySQL and MariaDB, QuickORM
itself drops a table created in a rolled-back transaction or savepoint. If you
drop a table inside a transaction, the ORM stops using the table at once, and
sends the C<DROP> when the outermost transaction commits. Indexes are declared inside C<CREATE TEMPORARY TABLE>, and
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
C<ENUM(...)>, so an enum cannot be shared. SQLite, Oracle, SQL Server,
Firebird, and Exasol have no enums.

=item * QuickORM

Both a named enum and a column's own list of values work on PostgreSQL, MySQL,
MariaDB, SQLite, DuckDB, Oracle, SQL Server, and Firebird. A type made for a column's
own values is named after its table and numbered in column order. QuickORM
uses the same named types on DuckDB as on PostgreSQL. On SQLite, Oracle, SQL Server,
and Firebird, the column holds text with a C<CHECK>. Oracle, SQL Server, and
Firebird size the text for the longest value. Exasol has no checks, so an enum croaks.

=item * Still different

A native enum sorts in the order of its values. A C<text> column with a
C<CHECK> sorts as text. MySQL and MariaDB refuse a value outside the enum only in strict mode
(the default C<sql_mode>), and otherwise store an empty string with a warning.
QuickORM keeps the server's strict mode setting. It only adds C<NO_AUTO_VALUE_ON_ZERO> to C<sql_mode> (L</Identity columns>).

=back

=head2 Enums in temporary tables

    my $moods = $orm->temp_table(sub {
        column 'id'   => {db_type => 'integer', primary_key => 1};
        column 'mood' => sub { enum [qw/happy sad/] };
    });

    # PostgreSQL: "mood" text, ... CHECK ("mood" IN ('happy', 'sad'))
    $moods->handle->insert({id => 1, mood => 'sad'});

    # undef wherever temp_table() works (in strict mode on MySQL and MariaDB), since 'meh' is not one of the values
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

A temporary table's C<references> and C<foreign_key> are known to the ORM
only, on every database. C<follow_fk()> and joins use them. The database does
not enforce them, and C<on_delete> or C<on_update> croaks. A table made from your own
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
not use it. Oracle returns values only into output binds, which QuickORM does
not use. SQL Server's C<OUTPUT> clause returns rows, but a table with an
enabled trigger refuses it. Exasol has nothing like it.

=item * QuickORM

QuickORM sends the write, then reads the row back with a C<SELECT> in the same
transaction, by the given key or by the key the database generated. The
C<SELECT> locks the row where the database can. On MySQL the generated key is
C<LAST_INSERT_ID()>, and on Oracle and Exasol it comes from the identity column. On SQL Server, the generated key
comes from C<SCOPE_IDENTITY()> in the insert's own statement. QuickORM
generates a UUID key that the database would otherwise fill
(L<DBIx::QuickORM::Manual::Keys>). On MySQL, Percona, Oracle, and Exasol, and
on SQL Server tables with triggers, deleting with C<mark_deleted> adds a
query. On SQL Server, the ORM writes C<OUTPUT> in place of C<RETURNING>. L</RETURNING> lists what
still differs.

=back

=head2 Failed statements in a transaction

=over 4

=item * Natively

PostgreSQL and DuckDB refuse every statement after one fails, until rollback.
MySQL, MariaDB, SQLite, Oracle, SQL Server, Firebird, and Exasol undo only the
failed statement and go on, except after a few errors that end the whole
transaction, such as a deadlock on SQL Server or a transaction collision on
Exasol.

=item * QuickORM

QuickORM marks the transaction failed after any error, on every database.
Later statements croak, and a commit rolls back, then croaks. To go on after
work that may fail, run that work in a nested transaction. When the database
ends the whole transaction, such as after a deadlock on SQL Server, MySQL, or
MariaDB, the outer transaction is marked failed too
(L<DBIx::QuickORM::Manual::Transactions/A FAILED STATEMENT>).

=item * Also

On PostgreSQL, MySQL, MariaDB, SQLite, and DuckDB, C<BEGIN>, C<COMMIT>, and
C<ROLLBACK> are sent as SQL, not through C<begin_work()> in DBI, which behaves
differently on each driver. Oracle, SQL Server, Firebird, and Exasol cannot run
C<BEGIN> while the handle commits each statement, so there the root
transaction opens by turning C<AutoCommit> off and ends through C<commit()> or
C<rollback()> on the handle. Savepoints are SQL everywhere.

=back

=head2 Isolation level

=over 4

=item * Natively

The default is C<read committed> on PostgreSQL, Oracle, and SQL Server, and
C<repeatable read> on MySQL and MariaDB. PostgreSQL runs C<read uncommitted> as
C<read committed>. Oracle has only C<read committed> and C<serializable>.
SQLite is serializable (unless a shared cache turns on C<read_uncommitted>).
DuckDB uses snapshot isolation. Every Exasol transaction is serializable. On
SQL Server, a level set by a prepared statement ends with that statement, and
a level set for the session outlives the transaction. SQL Server also has
C<snapshot>, when the database allows it.

=item * QuickORM

On PostgreSQL, MySQL, MariaDB, and Oracle, QuickORM states the isolation level
for every root transaction, unless the isolation is C<server>. The default
level is C<read committed>. You can set a different level on the ORM or in the
C<txn()> call. Unless the ORM's isolation is C<server>, QuickORM also sets the
session's level, the baseline, to the ORM's level when it connects, so
statements outside transactions run at it too. On SQL Server and Firebird,
QuickORM sets the session's level only before a transaction at another level
than the one it tracks, and returns the session to the baseline when the
transaction ends. On Firebird it sets the level through the driver, since
Firebird has no statement for it. A level set through the raw handle is not
seen on either. On SQLite and DuckDB it sends a plain C<BEGIN>. On Exasol the
transaction takes the level the session already has, and naming a level
croaks.

=back

=head2 OFFSET without LIMIT

    # ... LIMIT 9223372036854775807 OFFSET 1, or OFFSET 1 ROWS on Oracle, SQL Server, and Firebird
    my @rest = $orm->handle('users')->order_by('id')->offset(1)->all;

=over 4

=item * Natively

MySQL, MariaDB, SQLite, and Exasol reject C<OFFSET> without C<LIMIT>.
PostgreSQL and DuckDB take it. Oracle, SQL Server, and Firebird page with
C<OFFSET ... ROWS FETCH NEXT ... ROWS ONLY>, which needs no limit. SQL Server
and Exasol refuse an offset in a query without C<ORDER BY>.

=item * QuickORM

Where C<LIMIT> is needed, QuickORM adds the largest signed 64-bit integer as
the C<LIMIT>. On SQL Server and Exasol, a query with an offset and no order
gets an order that keeps the database's row order (C<ORDER BY (SELECT NULL)>
and C<ORDER BY FALSE>).

=back

=head2 A computed field in HAVING

=over 4

=item * Natively

MySQL and MariaDB take a select alias in C<HAVING>. PostgreSQL rejects it.
SQLite prefers a table column of the same name.

=item * QuickORM

QuickORM sends the alias to MySQL and MariaDB. On the other databases it sends
the computed field's SQL in its place
(L<DBIx::QuickORM::Manual::Aggregates>).

=back

=head2 Bind limits

=over 4

=item * Natively

PostgreSQL, MySQL, and MariaDB allow 65535 binds per statement (their
protocols' limit). SQLite allows 32766 since 3.32.0, and 999 before that.
DuckDB has no fixed limit. Firebird allows 32767, and SQL Server 2100 per
request, some of which the driver uses. Oracle takes at most 1000 values in one
C<IN> list. Exasol's ODBC driver crashes on a statement with more than 32767
binds. L<DBD::MariaDB> and L<DBD::mysql> also write the binds into the statement, which must fit
in the server's C<max_allowed_packet>.

=item * QuickORM

C<insert_many()> splits the rows into statements that each stay under
C<bind_limit()>. The statements run in one transaction, so either every row is
inserted or no row is. C<bind_limit()> returns 65535 on PostgreSQL, MySQL, and
MariaDB, 32766 on SQLite, 7000 on DuckDB, 1000 on Oracle, 2000 on SQL Server,
32767 on Firebird, and 10000 on Exasol. On DuckDB, bulk inserts ran about 30%
slower at 65535, and on Exasol they were no faster above 10000. On MySQL and MariaDB a statement also ends before
its values pass C<byte_limit()>, half of C<max_allowed_packet>, which the ORM
reads when it connects. If a row is too big to share a statement, it goes alone.

=back

=head2 Error kinds

=over 4

=item * Natively

PostgreSQL reports a useful SQLSTATE. MySQL, MariaDB, SQLite, Oracle, and
Firebird report a native code. Exasol reports a SQLSTATE for the common
errors. DuckDB, and SQL Server through L<DBD::ODBC>, report only a message
that tells errors apart. A failed C<CHECK> is 3819 on
MySQL but 4025 on MariaDB. MariaDB 11.6.2 and later report 1020 ("Record has
changed since last read") at C<repeatable read> when a write finds the row
changed since the transaction's snapshot.

=item * QuickORM

QuickORM maps each error to the same C<kind()> and C<retriable()>. MariaDB's
1020 is a C<serialization_failure>, so C<< txn(retry => $n) >> runs the block
again for it. QuickORM classifies DuckDB and SQL Server errors from their
message, and Exasol errors from their SQLSTATE or message. It turns on
SQLite's extended result codes, which tell a unique violation from other
constraint failures. A transaction collision on Exasol, and a snapshot update
conflict on SQL Server, are each a C<serialization_failure>.

=back

=head2 Text encoding

=over 4

=item * Natively

Drivers hand back text as characters or as UTF-8 bytes, depending on their
settings.

=item * QuickORM

Text goes in and comes out as characters: C<client_encoding> C<UTF8> and
C<pg_enable_utf8> on PostgreSQL, C<SET NAMES utf8mb4> on MySQL and MariaDB,
the strict Unicode string mode on SQLite, and C<fb_enable_utf8> on Firebird.
On DuckDB, QuickORM encodes and decodes each value itself. MySQL still sends
C<JSON> values as bytes, and QuickORM decodes them too. On Oracle and
Firebird, and with L<DBD::mysql>, QuickORM upgrades a Latin-1 string before binding it, since those
drivers send a string's internal bytes as they are. On SQL Server, QuickORM
writes a string literal that holds characters outside ASCII with the C<N>
prefix.

=item * Still different

SQLite's strict mode croaks on reading text that is not valid UTF-8. Oracle
needs C<NLS_LANG> or C<ora_charset> (L</ORACLE>), Firebird needs
C<ib_charset=UTF8> in the DSN (L</FIREBIRD>), and SQL Server needs a Unicode
build of L<DBD::ODBC> (L</SQL SERVER>).

=back

=head2 Session time zone

=over 4

=item * Natively

Each server starts a session in its configured zone. MySQL and MariaDB know a
named zone only with the time zone tables loaded. SQL Server has no session
zone.

=item * QuickORM

QuickORM sets the session zone to C<time_zone>, which defaults to C<UTC>, on
every database that has one. It
sends C<UTC> to
MySQL and MariaDB as C<+00:00>, which needs no time zone tables. On PostgreSQL
it also sets C<DateStyle> to C<ISO, YMD>, the form it parses. On Oracle and
Exasol it sets the session's date and timestamp formats, and on SQL Server it
runs C<SET DATEFORMAT ymd>, so dates are read the same way in every language.

=back

=head2 Instants

=over 4

=item * Natively

PostgreSQL, DuckDB, Oracle, and Firebird have C<TIMESTAMP WITH TIME ZONE>, and
SQL Server has C<datetimeoffset>. On MySQL and MariaDB C<TIMESTAMP> holds an
instant, read and written in the session zone, and so does
C<TIMESTAMP WITH LOCAL TIME ZONE> on Oracle and Exasol. SQLite stores text.

=item * QuickORM

QuickORM treats C<timestamptz> and C<timestamp with time zone> fields as
instants on every database, C<TIMESTAMP> fields too on MySQL and MariaDB,
C<datetimeoffset> on SQL Server, and C<TIMESTAMP WITH LOCAL TIME ZONE> on
Oracle and Exasol. Other date fields hold wall clocks. QuickORM converts a
DateTime to the session zone, and writes it with no offset, for a C<TIMESTAMP>
field on MySQL and MariaDB and a C<TIMESTAMP WITH LOCAL TIME ZONE> field on
Oracle and Exasol. On SQLite the offset is written after the time, with a colon, as
SQLite's date functions need.

=item * Still different

On MySQL and MariaDB a C<TIMESTAMP> in the repeated hour of a daylight saving
C<time_zone> may read back an hour off. Keep C<time_zone> at C<UTC>, and
convert for display with
C<< $row->field($name)->datetime->set_time_zone($zone) >>.

L<DBD::DuckDB> drops the leading zeros of a fractional second (500
microseconds come back as C<.500>). With such a timestamp in the primary key, C<find()>
does not find the row in the row cache, and sends a query even for a row you
already fetched. C<update()> and C<delete()> on such a row may change nothing, or change
a different row (L<DBIx::QuickORM::Dialect::DuckDB/WARNING: EXTRA EXPERIMENTAL>).

L<DateTime::Format::MySQL> 0.08 ignores an offset after fractional seconds
when reading text (L<DBIx::QuickORM::Type::DateTime>).

On Oracle and Exasol, a C<TIMESTAMP WITH LOCAL TIME ZONE> in the repeated
hour of a daylight saving C<time_zone> reads back as standard time. Keep
C<time_zone> at C<UTC> there too.

Firebird keeps time to a ten-thousandth of a second, so QuickORM cuts a finer
fraction to four digits. SQL Server rounds a fraction to the column's scale,
at most 7 digits. A Firebird value stored with a zone name, rather than an
offset, comes back in UTC at the same instant.

=back

=head2 UUIDs

=over 4

=item * Natively

MySQL, MariaDB before 10.7, Oracle, Firebird, and Exasol have no C<uuid>
type. SQL Server's C<uniqueidentifier> returns UUIDs in upper case.

=item * QuickORM

The UUID type stores 16 bytes in a C<binary> column (on MySQL, older MariaDB,
and Firebird) and returns the lower-case 36-character string. A UUID string
given to C<where()> is sent as the 16 bytes too. On Exasol it uses a 16-byte
C<HASHTYPE>, which the session reads as the lower-case string. On other
columns, the type writes the string in lower case, and returns the text as
stored. On SQL Server it writes and generates UUIDs in upper case, and
C<autotype> gives C<uniqueidentifier> fields the UUID type. The case comes
from the dialect's C<uuid_case()> (L<DBIx::QuickORM::Dialect>).

=item * Still different

The ORM sends a UUID in its dialect's case, both when it writes a UUID field
and when it queries one. A native C<uuid> or C<uniqueidentifier> column
matches it in any case. On PostgreSQL, SQLite, DuckDB, Oracle, Firebird, and Exasol, a text
column matches only rows stored in lower case, so upper-case text written by
other code is not found. On MySQL, Percona, MariaDB, and SQL Server, a text
column with the default collation matches any case. For a text UUID key, a C<format> hint can fix the case in writes and queries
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
driver's type: C<bytea> on PostgreSQL, C<ORA_RAW> on Oracle, and C<SQL_BLOB>
elsewhere, except SQL Server, where L<DBD::ODBC> asks the server for the type.
A view writes bytes as C<'\x...'::bytea> on PostgreSQL, C<X'...'> on SQLite,
MySQL, MariaDB, and Firebird, C<'\xAB\xCD'::BLOB> on DuckDB, C<HEXTORAW('...')>
on Oracle, and C<0x...> on SQL Server. Exasol has no binary type.

=back

=head2 Identity columns

=over 4

=item * Natively

PostgreSQL, Oracle, Firebird, SQL Server, and Exasol use an identity column,
MySQL and MariaDB use C<AUTO_INCREMENT>, SQLite uses its rowid, and DuckDB
uses a sequence. MySQL and MariaDB generate
a new value when 0 is written to an C<AUTO_INCREMENT> column, unless
C<NO_AUTO_VALUE_ON_ZERO> is in the session's C<sql_mode>.

=item * QuickORM

QuickORM adds C<NO_AUTO_VALUE_ON_ZERO> to every MySQL and MariaDB session,
keeping the modes already set, so 0 is an ordinary key value on every
database.

C<< identity => 1 >> declares the column this way on each database:

=over 4

=item * PostgreSQL: C<GENERATED BY DEFAULT AS IDENTITY>.

=item * MySQL and MariaDB: C<AUTO_INCREMENT>.

=item * SQLite: an inline C<integer PRIMARY KEY>. Any other identity column gets an C<AUTOINCREMENT> helper table and a trigger that numbers new rows from it, so a number is never reused.

=item * DuckDB: C<CREATE SEQUENCE> with C<DEFAULT nextval(...)>.

=item * Oracle and Firebird: C<GENERATED BY DEFAULT AS IDENTITY>.

=item * SQL Server: C<IDENTITY(1,1)>. The column refuses a value you give it, unless C<IDENTITY_INSERT> is on.

=item * Exasol: C<IDENTITY>. A key you give does not move the counter.

=back

On SQLite, C<RETURNING> reports the row before the trigger runs. So an
inserted row does not hold the trigger's number, and the first read of the
column fetches it. Each such column is fetched by its own query, even when
you gave its value.

On DuckDB and SQLite, dropping a temporary table drops its sequences or helper
tables too. The names of DuckDB's sequences and SQLite's helper tables and
triggers end with a hash of the table and column names
(C<runs_ord_seq_34b4440c>), so no two columns get the same name.

=back

=head2 Schema scanning

=over 4

=item * Natively

Each database describes its tables in its own catalog, in its own terms.

=item * QuickORM

=over 4

=item * A PostgreSQL domain keeps its name as the field's type and takes its base type's affinity.

=item * A MySQL integer's display width (C<int(11)>) is dropped.

=item * If MariaDB reports a default as the text C<NULL>, the field is treated as having no default.

=item * SQLite's rowid alias, and a column numbered by the trigger QuickORM builds for an identity, are marked as filled by the database. The trigger's helper table is left out of the scan.

=item * A SQLite foreign key that names no column on the other table points at its primary key.

=item * On DuckDB, Oracle, SQL Server, and Firebird, unique indexes are reported as unique keys along with unique constraints.

=item * A SQL Server alias type, or a Firebird domain, keeps its name as the field's type and takes its base type's affinity. SQL Server's catalog names the C<rowversion> type C<timestamp>, and the scan calls it C<rowversion>, so it is not taken for a date and time.

=item * On Oracle, SQL Server, and Firebird, identity and computed fields are marked as filled by the database, and as refusing a value when the database refuses one.

=item * The scan cache key is per database (the server and session, or the file's path). An in-memory SQLite or DuckDB database is never cached.

=back

=back

=head2 Quoting

=over 4

=item * Natively

MySQL and MariaDB quote names with backticks, and the other databases with
double quotes. A string literal doubles a quote. MySQL and MariaDB by
default also escape with a backslash. Under C<NO_BACKSLASH_ESCAPES>, a
backslash is an ordinary character.

=item * QuickORM

QuickORM quotes names and escapes strings for the dialect. On a MySQL or
MariaDB connection it quotes through the handle, following the session's SQL mode (L</SQL YOU WRITE>).
On SQL Server it gives a string literal that holds characters outside ASCII
the C<N> prefix, so SQL Server keeps them.

=back

=head2 Settings and extensions

=over 4

=item * Natively

A session setting is C<SET>, C<PRAGMA> on SQLite, C<ALTER SESSION SET> on
Oracle and Exasol, and C<SET name value> with no C<=> on SQL Server and
Firebird. An extension is
C<CREATE EXTENSION> on PostgreSQL, C<INSTALL> then C<LOAD> on DuckDB, and a
loadable library on SQLite.

=item * QuickORM

The schema builder's C<setting> keyword writes each database's form. Its
C<extension> keyword writes PostgreSQL's and DuckDB's statements, and croaks
on the other databases.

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
still closes the session when the process exits, so QuickORM also disconnects
inherited MySQL family handles in an C<END> block, after pointing their
sockets away.

=back

=head2 Canceling an async query

=over 4

=item * Natively

MySQL and MariaDB stop a running query with C<KILL QUERY> from another
connection. PostgreSQL's driver cancels it directly.

=item * QuickORM

On every database, reading the iterators of a canceled query throws an error.

=item * Still different

On PostgreSQL the query is canceled, which aborts its transaction. On MySQL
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
