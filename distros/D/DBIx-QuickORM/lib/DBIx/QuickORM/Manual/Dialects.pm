package DBIx::QuickORM::Manual::Dialects;
use strict;
use warnings;

our $VERSION = '0.000042';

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
as shown. MySQL includes Percona Server, which uses the same dialect.

Each database has a section that lists what is different there: L</POSTGRESQL>,
L</MYSQL AND MARIADB>, L</SQLITE>, L</DUCKDB>, L</ORACLE>, L</SQL SERVER>,
L</FIREBIRD>, and L</EXASOL>. For any other database, see L</OTHER DATABASES>.
L</AT A GLANCE> names the drivers and the minimum versions. The database's
dialect module, such as L<DBIx::QuickORM::Dialect::Oracle>, has the details that
this page leaves out.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 FEATURES BY DATABASE

=for highlighter language=text

                INSERT     UPDATE     nested  isolation  async(),  temporary  temporary
                RETURNING  RETURNING  txn()   levels     aside()   tables     views
    PostgreSQL  yes        yes        yes     yes        yes       yes        yes
    MySQL       no         no         yes     yes        yes       yes        no
    MariaDB     yes        no         yes     yes        yes       yes        no
    SQLite      yes        yes        yes     no         no        yes        yes
    DuckDB      yes        yes (1)    no      no         no        yes        yes
    Oracle      no         no         yes     yes        no        no         no
    SQL Server  yes (2)    yes (2)    yes     yes        no        no         no
    Firebird    yes        yes (1)    yes     yes        no        no         no
    Exasol      no         no         no      no         no        no         no

=for highlighter language=perl

=over 4

=item 1.

On DuckDB, not on a table that is referenced by a foreign key, in another table or in the table itself. On Firebird, not on a table that may have a C<BLOB> field.

=item 2.

Through the C<OUTPUT> clause, and not on a table with an enabled trigger.

=back

Without C<RETURNING>, the ORM reads the written row back with a C<SELECT>, and
croaks only if it cannot know the row's key (L</RETURNING>). If you use any of
the other features on a database that does not have it, the ORM croaks.

=head1 ASKING THE DIALECT

    my $dialect = $orm->connection->dialect;

    # 'PostgreSQL', 'MySQL', 'MariaDB', 'SQLite', 'DuckDB',
    # 'Oracle', 'SQLServer', 'Firebird', or 'Exasol'
    my $name = $dialect->name;

    # 170004 for PostgreSQL 17.4 (its own number), and elsewhere
    # major * 1_000_000 + minor * 1_000 + patch: 8000036 for MySQL 8.0.36
    my $version = $dialect->server_version;

    # branch on a capability, not a name
    my $whole = $dialect->supports_returning_update ? 'the row' : 'its key';

These are the capability methods. L<DBIx::QuickORM::Dialect> documents each one.

=over 4

=item * C<supports_returning_insert()>

=item * C<supports_returning_update()>

=item * C<supports_returning_delete()>

=item * C<supports_savepoints()>

=item * C<supports_limit()>

=item * C<supports_isolation()>

=item * C<restates_isolation()>

=item * C<isolation_levels()>

=item * C<supports_async()>

=item * C<supports_second_connection($dbh)>

=item * C<temp_refused()>

=item * C<supports_temp_views()>

=item * C<supports_early_fks()>

=item * C<temp_ddl_transactional()>

=item * C<having_uses_alias()>

=item * C<supports_upsert(\%table, $map, \@updates)>

=item * C<upsert_any_key()>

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

QuickORM checks no minimum for the other databases. The oldest versions tested
are PostgreSQL 9.3, MySQL 8.0, Percona 8.0, SQL Server 2025, Exasol 2026.2,
and L<DBD::DuckDB> 0.16. SQL Server needs 2012 or later for
C<OFFSET ... FETCH>.

The Firebird dialect needs DBD::Firebird 1.49 or later, which has the C<fb_>
attribute names it sets. QuickORM does not check this. The tested version is
DBD::Firebird 1.68. A DBD::Firebird older than 1.49 ignores those attributes
without an error, so text comes back as undecoded bytes.

=item * C<RETURNING>

PostgreSQL and SQLite support it on every statement. DuckDB does too, except for
an update of a table that is referenced by a foreign key, in another table or in
the table itself. Firebird does too, except for an update of a table that may
have a C<BLOB> field. MariaDB supports it on C<INSERT> and C<DELETE>. SQL Server returns the
written row through its C<OUTPUT> clause, except on a table with an enabled
trigger. MySQL, Oracle, and Exasol do not support it. Where it is missing, the
ORM reads a written row back by its key (L</RETURNING>).

=item * Savepoints (nested transactions)

Every database except DuckDB and Exasol (L</TRANSACTIONS>). Oracle and SQL
Server have no statement to release a savepoint, so a savepoint ends with its
transaction.

=item * Isolation levels

PostgreSQL, MySQL, MariaDB, Oracle, SQL Server, and Firebird. Oracle takes
only C<read committed> and C<serializable>. Firebird has no
C<read uncommitted>. Only SQL Server takes C<snapshot>. SQLite, DuckDB, and
Exasol croak if you name a level.

=item * Second connection (C<aside()>, C<forked()>, a forked child)

Servers and database files, but not DuckDB, an in-memory SQLite database, or
an ORM given a C<dbh>.

=item * Temporary tables

Every database except Oracle, SQL Server, Firebird, and Exasol. There, and
with the generic dialect, C<temp_table()> croaks
(L</TEMPORARY TABLES AND VIEWS>).

=item * Session time zone

Every database except SQLite and SQL Server. MySQL and MariaDB need time zone
tables for zone names. DuckDB takes zone names only (L</TIME ZONES>).

=item * Foreign key actions

Every database except DuckDB and Exasol. Oracle has only C<ON DELETE CASCADE>
and C<ON DELETE SET NULL>. MySQL and MariaDB have no C<SET DEFAULT>.
C<restrict> and C<no action> work everywhere but DuckDB, since they ask only
that the change be refused (L</SCHEMA BUILDING>).

=item * Tables that reference each other, in schema building

Croaks on DuckDB.

=item * Errors

PostgreSQL gives a SQLSTATE. MySQL, MariaDB, SQLite, Oracle, and Firebird give
a native code. Exasol gives a SQLSTATE for the common errors, and DuckDB and
SQL Server give only a message that QuickORM can use (L</ERRORS>).

=item * SQL with several statements

PostgreSQL runs them all when the SQL has no binds. MySQL and MariaDB refuse them. SQLite runs the first statement, and DuckDB croaks. QuickORM promises nothing for Oracle, SQL Server, Firebird, and Exasol (L</SQL WITH SEVERAL STATEMENTS>).

=item * Numbers in your own SQL

On SQLite, cast a bound number that your own SQL compares with an expression or
an aggregate. Without the cast, the condition can match every row
(L</Numbers on SQLite>).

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

On MySQL, Oracle, and Exasol, and on SQL Server tables with triggers, give C<insert()> the whole compound key. UUID key fields generated by the ORM count as given.

=item 5.

On MySQL, C<insert()> can only read back a key generated by the database when the column is C<AUTO_INCREMENT>. For any other column, give the key yourself. See L<DBIx::QuickORM::Manual::ReadBack/READING THE KEY> for what happens when the key cannot be read.

=item 6.

C<update()> croaks if it sets a primary key field to C<sql()> and the database cannot return the updated row. This is the case on MySQL, MariaDB, Oracle, and Exasol, on SQL Server tables with triggers, on DuckDB tables that are referenced by a foreign key, in another table or in the table itself, and on Firebird tables that may have a C<BLOB> field. Under the C<read_back> mode C<'off'> it does not croak. The update is written, and the row loses its key. After that, fetch, update, and delete will croak for that row (C<update_row()> in L<DBIx::QuickORM>).

=item 7.

On MySQL, Oracle, and Exasol, and on SQL Server tables with triggers, C<< $h->delete(mark_deleted => 1) >> first selects the keys, then deletes the rows with those keys. The C<SELECT> locks the rows with C<FOR UPDATE> on MySQL and Oracle, and with C<WITH (UPDLOCK, ROWLOCK)> on SQL Server. Both run in one transaction, which the ORM opens unless one is already open. Every row it deletes is reported to row objects you already fetched, at any isolation level (L<DBIx::QuickORM::Handle>).

=item 8.

Without C<RETURNING>, QuickORM generates a UUID key that the database would otherwise fill (L<DBIx::QuickORM::Manual::Keys>).

=item 9.

DuckDB refuses C<UPDATE ... RETURNING> on a row referenced by a foreign key, in another table or in the same table. L<DBD::Firebird> refuses to bind a C<BLOB> in it. On such a DuckDB table, and on a Firebird table that may have a C<BLOB> field, the ORM reads an updated row back with a C<SELECT>. A field whose type is a domain may be a C<BLOB>, unless the domain holds numbers or booleans.

=item 10.

On Exasol, and on SQL Server tables with triggers, a key the database generates is read from the identity column after the insert. If a trigger fills the key, the ORM does not find it. L<DBIx::QuickORM::Manual::ReadBack/READING THE KEY> says what happens then.

=item 11.

On a SQL Server table with an enabled trigger, the key comes from C<SCOPE_IDENTITY()>, sent in the same statement as the insert. The scan finds the triggers, so scan again after adding or removing one (C<< rescan => 1 >>).

=item 12.

On Exasol, the generated key can be read only inside a transaction. The ORM opens one around the insert, except under the C<read_back> mode C<'off'>, where the row comes back without its key.

=item 13.

On SQL Server, some updates and deletes can run a trigger of another table through a foreign key action, such as C<ON DELETE CASCADE>. The ORM sends them without C<OUTPUT>, because the server would skip that trigger. They then need a second query to return a row or to mark rows deleted (L<DBIx::QuickORM::Dialect::SQLServer/"TABLES WITH TRIGGERS">).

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

On DuckDB and Exasol, C<insert_many()> and C<find_or_insert()> inside a transaction run in it directly, where other databases take a savepoint. After a failed insert, every later statement in the transaction croaks, and you can only roll it back.

=item 2.

On PostgreSQL, MySQL, MariaDB, Oracle, SQL Server, and Firebird, QuickORM sets the isolation level for root transactions and for statements outside transactions, unless the isolation is C<server>. The default level is C<read committed>. You can set a different level on the ORM, or for one transaction in the C<txn()> call (L</Isolation level>, L<DBIx::QuickORM::Manual::Transactions>).

=item 3.

MySQL and MariaDB with C<binlog_format=STATEMENT> refuse writes at C<read committed>, outside transactions too. Switch the server to C<ROW> or C<MIXED>, or give the ORM C<< isolation => 'repeatable read' >>.

=item 4.

On MySQL and MariaDB, an ORM-wide C<< isolation => 'server' >> leaves the session at the server's default, usually C<repeatable read>. A C<< txn(isolation => 'server') >> runs at the session's level, which the ORM set. At C<repeatable read>, C<find_or_insert()> does not see a row that another session inserted after the transaction's snapshot was taken, and dies with the unique key error. C<upsert()> and C<upsert_many()> read the row back with C<SELECT ... FOR UPDATE>, which sees that row. On MariaDB with C<innodb_snapshot_isolation> on, the upsert raises error 1020 instead (L<DBIx::QuickORM::Manual::Upsert/CONCURRENT UPSERTS>).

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

=item * On Oracle, SQL Server, Firebird, and Exasol, and with the generic dialect, C<temp_table()> and C<temp_view()> croak. Exasol has no temporary tables, and the ORM cannot use those of the other three (each dialect's documentation says why). On SQL Server this is a known limitation. Lifting it needs the ORM to run those statements through ODBC's direct execution.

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

On SQLite, a field with no declared type gets C<binary> affinity, and a field with an unknown type name gets C<numeric>. A computed field of a view has no declared type either, and gets C<string> unless a type class takes it. To store or find bytes in a field with C<numeric> or C<string> affinity, use the C<binary()> marker of L<DBIx::QuickORM::Value>.

=item 3.

If a SQLite temporary table is made from a query, few of its fields keep their types.

=item 4.

DuckDB's catalog does not mark generated columns, so the ORM does not know the database computes them.

=item 5.

Array fields (PostgreSQL arrays, DuckDB lists) are never autotyped.

=item 6.

MariaDB stores C<JSON> as C<longtext> with a C<json_valid()> check. The scan finds the field by that check and gives it the type C<json> (L</JSON>).

=item 7.

Oracle, Firebird, and Exasol store a name written without quotes in upper case, so the map holds it that way (L</SQL YOU WRITE>).

=item 8.

The scan reads each database's catalog into the same map (L</Schema scanning>).

=item 9.

A foreign key to a table outside of the scanned schema is left out, so C<follow_fk()> croaks for it. To follow it, create a view of that table and name the view in C<fks> (L<DBIx::QuickORM::Manual::ScanOverrides>):

    # CREATE VIEW auth_users AS SELECT * FROM auth.users
    my $orm = DBIx::QuickORM->new(
        connect => sub { $db->connect },
        fks     => {sessions => {auth_users => [{user_id => 'id'}]}},
    );

    my $user = $orm->find(sessions => 7)->follow_fk('auth_users')->one;

=back

=head1 SCHEMA BUILDING

See L<DBIx::QuickORM::Manual::SchemaBuilding>. These parts differ between
databases:

=over 4

=item * Enums differ (L</Enums in schema building>).

=item * Tables that reference each other get their foreign keys afterward, through C<ALTER TABLE>. On SQLite the keys are part of C<CREATE TABLE>, which accepts a key to a table that does not exist yet. DuckDB supports neither, so building croaks there.

=item * Schema building croaks for a foreign key action that the database lacks:

=over 4

=item * MySQL and MariaDB take every action except C<set default>. Their servers accept it in a table definition, but then refuse the delete or the update instead of setting the default.

=item * Oracle takes C<cascade>, C<set null>, C<restrict>, and C<no action> for C<on_delete>, and only C<restrict> and C<no action> for C<on_update>.

=item * Exasol always refuses the change, so it takes only C<restrict> and C<no action>.

=item * DuckDB takes none of the actions.

=item * PostgreSQL, SQLite, SQL Server, and Firebird take every action. SQL Server and Firebird write C<restrict> as C<NO ACTION>, which refuses the same changes.

=back

=item * C<identity> needs PostgreSQL 10 or later. On MySQL and MariaDB the column must be a key. On SQLite, an identity column in the primary key must be the only primary key column and must be declared C<integer>. An identity column outside the primary key is numbered by a trigger and cannot be C<NOT NULL> (L</Identity columns>).

=item * A C<generated> column is stored on PostgreSQL, MySQL, MariaDB, SQLite, and SQL Server. DuckDB, Oracle, and Firebird compute it on read, and Exasol croaks. It needs PostgreSQL 12 or later.

=item * C<using> (the index type) works on PostgreSQL, MySQL, and MariaDB, and croaks on the other databases.

=item * On MySQL and MariaDB, index declarations go inside C<CREATE TABLE>, and an index given as a whole statement runs after it.

=item * Exasol has no unique keys, checks, or indexes of your own, so schema building croaks for them. An index given as Exasol's own SQL is kept, and one given as C<< dialect => {exasol => undef} >> is skipped (L<DBIx::QuickORM::Dialect::Exasol>).

=item * C<extension> works on PostgreSQL and DuckDB only (L</Settings and extensions>).

=item * Collation names differ on every database. PostgreSQL quotes them, Exasol croaks, and the others write them as given.

=item * C<db_type>, C<identity>, C<collate>, C<indexed>, C<schema_sql>, and C<view_sql> can take a value for each database (L</DIALECT KEYS>). A C<mysql> value applies to MySQL alone, and a C<mariadb> value to MariaDB alone.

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

B<Reading a column:> With C<autotype>, the ORM tries the types of its list in
order, and a field gets the first one that fits. A type fits if it claims the
field's column type. It also fits if one of its patterns matches the field's
name and the column can hold its values.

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

    my $typed = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        # needed where the database has no JSON type, such as Firebird
        types       => {users => {prefs => 'JSON'}},
    );

B<NOTES:>

=over 4

=item 1.

On Oracle, Firebird, and Exasol, and on SQL Server before 2025, the JSON type stores text (L</COLUMN TYPES>). Autotype claims such a field by name only (C<json> as a word of the name, such as C<prefs_json>), so name the type yourself. QuickORM does not use Oracle's C<JSON> type, since L<DBD::Oracle> 1.95 cannot read it.

=item 2.

On MariaDB, name the type of a JSON field in a view. The scan sees it as C<longtext> there, as it does for an account with grants on single tables only.

=item 3.

Compare-and-swap (C<cas_update()>, or C<cas> on C<update()>) compares with C<=>. PostgreSQL C<json> has no C<=> (C<jsonb> does), so the database raises an error. Compare a version number that every write raises instead.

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

=head1 CONNECTION POOLERS

On PostgreSQL, the ORM keeps prepared statements on the server for single-row
operations, and for handle reads by a whole primary or unique key. Behind a
pooler in transaction mode, such as PgBouncer, the next query may run on another
server connection, which may not have those statements. Turn off server-side
prepares there:

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn   => $dsn,
            user  => $user,
            pass  => $pass,
            attrs => {pg_server_prepare => 0},
        },
    );

=head1 SQL YOU WRITE

    # "users", or `users` on MySQL, MariaDB, and SQLite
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

C<having()> may name a computed field on every database (L</A computed field in HAVING>). On MySQL and MariaDB, give the computed field a name that no grouped field has, since a grouped field of that name takes precedence.

=item 5.

On MySQL and MariaDB, the connection's handle quotes the values the ORM writes into SQL (an enum value, a default, a view's bind). The handle follows the session's SQL mode, C<NO_BACKSLASH_ESCAPES> included.

=item 6.

SQL built with no connection (C<build_sql()>) escapes with backslashes, which MySQL's default mode reads as escapes. On a server running C<NO_BACKSLASH_ESCAPES>, that SQL writes the wrong strings.

=item 7.

Never put untrusted input into the text of an SQL statement. Pass it as a bound value. Text in the SQL can change what the statement does. On PostgreSQL and SQL Server it can also add more statements, and on MySQL and MariaDB if your connection turns multi-statements on (L</SQL WITH SEVERAL STATEMENTS>). Bound values can do neither. The rule covers C<sql()>, C<where()> text, SQL given to C<do()>, and SQL given to C<select()> or C<bulk_write()> on the connection.

=back

=head2 Numbers on SQLite

    use DBIx::QuickORM::Value qw/sql/;

    my $posts = $orm->handle('posts');

    my @low  = $posts->where({views => {'<' => 8}})->all;                       # a field needs no cast
    my @half = $posts->where(sql('views * 2 < CAST(? AS INTEGER)', 8))->all;    # an expression needs a cast
    my @same = $posts->where(sql('views * 2 < 8'))->all;                        # or write the number in the SQL

B<On SQLite, cast a bound number that your own SQL compares with an expression
or an aggregate.> Otherwise the condition is wrong, and you get no error.
C<update()> on the handle can then change every row of the table, and
C<delete()> can remove them all.

L<DBD::SQLite> binds a number as text, and SQLite sorts every number before any
text. So without the cast:

=over 4

=item * C<< < >>, C<< <= >>, C<!=>, and C<NOT IN> match every row where the expression is not NULL.

=item * C<=>, C<IN>, C<< > >>, and C<< >= >> match no row.

=back

This is true in C<where()>, in C<having()>, and in SQL that you pass to
C<do()>. The other databases need no cast for a whole number.

B<NOTES:>

=over 4

=item 1.

A field needs no cast if its column has a declared type, because SQLite then converts the number to that type. A computed column of a view, of a temporary table made from a query, or of an SQL query given to C<handle()> has no type. Cast it where it is computed, as in C<CAST(COUNT(*) AS INTEGER) AS posts>. Or write the number in the condition, such as C<< {total => {'<' => \'8'}} >>, or cast it there with C<< {total => {'<' => sql('CAST(? AS INTEGER)', 8)}} >>.

=item 2.

In C<having()>, the ORM adds the cast for a field spec such as C<< posts => [count => '*'] >>, so C<< {posts => {'>' => 1}} >> works. It does this for C<count>, C<sum>, C<avg>, and C<total>, and for C<min> and C<max> of a field with a numeric or boolean type.

=item 3.

C<CAST(? AS INTEGER)> cuts off a fraction. For a number that has a fraction, use C<CAST(? AS NUMERIC)>.

=item 4.

A comparison with text needs no cast, such as C<< sql("strftime('%Y', created) = ?", 2026) >>.

=item 5.

On MySQL, C<CAST(? AS INTEGER)> is a syntax error. C<? + 0> works there and on SQLite.

=item 6.

Do not turn on C<sqlite_see_if_its_a_number> in L<DBD::SQLite> for this. It makes such comparisons work, but it also changes text that looks like a number. The text C<007> is then stored as C<7>, and C<1.10> as C<1.1>.

=back

=head1 SQL WITH SEVERAL STATEMENTS

Send one statement at a time. When you write SQL with several statements, the
result depends on the database:

=over 4

=item * MySQL and MariaDB

The query croaks. If your C<connect> sub turns on the driver's multi-statements attribute, every statement runs, and the ORM reads only the first result. An error in a later statement may go unnoticed. With L<DBD::MariaDB>, after an async query with several statements, every later query on the connection croaks until you call C<reconnect()> or C<ensure_connected()>.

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
SQLite, and DuckDB, C<INSERT ... ON DUPLICATE KEY UPDATE> on MySQL and
MariaDB, and C<MERGE> on SQL Server and Exasol. Elsewhere it reads the row first, then updates or inserts it
(L<DBIx::QuickORM::Manual::Upsert/"HOW EACH DATABASE RUNS AN UPSERT">).

=head1 POSTGRESQL

=over 4

=item * Before version 9.5, C<upsert()> reads the row first (L</UPSERT>). In schema building, C<identity> needs version 10, and a C<generated> column needs version 12 (L</SCHEMA BUILDING>).

=item * Before version 12, a C<DOUBLE PRECISION> value arrives with only 15 digits (L</NUMBERS>).

=item * Behind a connection pooler in transaction mode, turn off server-side prepares (L</CONNECTION POOLERS>).

=item * PostgreSQL may choose one plan for all values once a query has run five times. That plan can be slow for a value that few rows have. If this happens to you, run C<SET plan_cache_mode = force_custom_plan> in your C<connect> sub. PostgreSQL then plans every query for its own values, which takes 10 to 15 µs more for one table and up to 80 for a join. It needs version 12.

=item * Restart your programs after a column changes its type. Until then, a query can die with "cached plan must not change result type", or return values cut to the old type, such as 12 for 12.50.

=item * C<cas_update()> cannot compare a C<json> field, only a C<jsonb> field (L</JSON>).

=back

=head1 MYSQL AND MARIADB

=over 4

=item * MySQL never returns the written row, and MariaDB returns only an inserted one. The ORM then reads the row back by its key, and croaks if it cannot know the key (L</RETURNING>).

=item * A server with C<binlog_format=STATEMENT> refuses writes at C<read committed>, which is the ORM's default isolation level (L</TRANSACTIONS>).

=item * A zone name in C<time_zone> needs the server's time zone tables. An offset such as C<+05:30> does not (L</TIME ZONES>).

=item * C<temp_view()> croaks. On MySQL, a query cannot use the same temporary table twice (L</TEMPORARY TABLES AND VIEWS>).

=item * On MySQL, C<cas_update()> always returns undef if you compare a C<JSON> field that holds an object or an array. On MariaDB, name the type of a JSON field in a view (L</JSON>).

=item * A C<tinyint(1)> field gets the Boolean type (L</Common names>). A C<FLOAT> value arrives with about 6 digits (L</NUMBERS>).

=item * C<upsert_many()> writes the rows one at a time if a second unique key could match a stored row (L<DBIx::QuickORM::Manual::Upsert/HOW EACH DATABASE RUNS AN UPSERT>).

=item * In schema building, an identity column must be a key, and the foreign key action C<set default> croaks (L</SCHEMA BUILDING>).

=back

=head1 SQLITE

=over 4

=item * B<Cast a bound number that your own SQL compares with an expression or an aggregate.> Without the cast, the condition can match every row (L</Numbers on SQLite>).

=item * There is no exact decimal type. Store exact decimals as C<TEXT> (L</NUMBERS>).

=item * C<forked()> needs a database file, because no second connection can reach an in-memory database (L</BACKGROUND QUERIES AND FORKING>).

=item * When SQL holds several statements, only the first one runs, and you get no error (L</SQL WITH SEVERAL STATEMENTS>).

=item * There is no session time zone (L</TIME ZONES>).

=item * In schema building, an identity column that is not the primary key gets its numbers from a trigger (L</Identity columns>).

=back

=head1 DUCKDB

B<Consider this dialect more experimental than the others.> L<DBD::DuckDB> has
flaws that QuickORM cannot fully work around, and some of them change your data
without an error. Read L<DBIx::QuickORM::Dialect::DuckDB/WARNING: EXTRA EXPERIMENTAL>
before you use it.

DuckDB locks its database file for one connection. Close any other handle on
the file before the ORM opens it. A second connection in the same process does
not see tables created by the first.

C<forked()> croaks (L</BACKGROUND QUERIES AND FORKING>), C<time_zone> takes zone
names only (L</TIME ZONES>), and schema building croaks for foreign key actions
and for tables that reference each other (L</SCHEMA BUILDING>).

=head1 ORACLE

See L<DBIx::QuickORM::Dialect::Oracle>.

=over 4

=item * Set C<NLS_LANG> to C<AMERICAN_AMERICA.AL32UTF8> before the first connect, or pass C<< ora_charset => 'AL32UTF8' >> in the connect attributes. Without either, L<DBD::Oracle> mangles text that is not ASCII.

=item * Oracle stores an empty string as NULL. A row written with C<''> in a field reads back with undef there, and a C<NOT NULL> column refuses C<''>.

=item * An Oracle C<DATE> holds a time of day, to the second, and refuses fractional seconds.

=item * A table made with C<CREATE TABLE users> is C<USERS> in calls to the ORM (L</SQL YOU WRITE>).

=item * A statement that creates, changes, or drops a table commits the open transaction (L</TRANSACTIONS>).

=item * The JSON type stores text (L</JSON>). Schema building takes only some of the foreign key actions (L</SCHEMA BUILDING>).

=back

=head1 SQL SERVER

See L<DBIx::QuickORM::Dialect::SQLServer>.

=over 4

=item * QuickORM reaches SQL Server through L<DBD::ODBC> and Microsoft's ODBC driver. L<DBIx::QuickORM::Dialect::SQLServer/CONNECTING> shows a full DSN. Use a L<DBD::ODBC> built with Unicode support, which is the default on Linux, and store text in C<nvarchar>.

=item * Use C<nvarchar(max)> for a column that can hold more than 2,000 characters. With a longer text for C<sql_variant>, or for a type with a length such as C<nvarchar(4000)>, L<DBD::ODBC> 1.61 can croak with "Invalid precision value", even in a C<WHERE>.

=item * L<DBD::ODBC> 1.61 can cut a text at its first NUL character, without an error. Store data with NUL characters in C<varbinary>.

=item * The error kinds come from SQL Server's English messages. For a login whose language is not English, C<kind()> is undef, and C<txn()> with C<retry> does not run its block again after a deadlock. To fix both, set the language in the C<connect> sub: C<< $dbh->do('SET LANGUAGE us_english') >>.

=item * A C<UNIQUE> constraint allows only one row with a NULL.

=item * On a table with an enabled trigger, the ORM reads the written row back by its key, and croaks if it cannot know the key (L</RETURNING>).

=item * There is no session time zone (L</TIME ZONES>).

=item * L<DBD::ODBC> cannot fetch C<geography> or C<geometry> values. The scan finds those fields, and they take WKT text, but reads must leave them out (L<DBIx::QuickORM::Dialect::SQLServer/"GEOGRAPHY, GEOMETRY, AND HIERARCHYID FIELDS">).

=back

=head1 FIREBIRD

See L<DBIx::QuickORM::Dialect::Firebird>.

=over 4

=item * The DSN must hold C<ib_charset=UTF8>, or connecting croaks.

=item * If a bound string is longer than the C<VARCHAR> column it is compared with or written to, L<DBD::Firebird> croaks with "String truncation", even in a C<WHERE>.

=item * A table made with C<CREATE TABLE users> is C<USERS> in calls to the ORM (L</SQL YOU WRITE>).

=item * The JSON type stores text (L</JSON>).

=item * If you fork, end the child with C<POSIX::_exit()> or call C<disconnect()> before the fork (L<DBIx::QuickORM::Manual::Background/"FORKING YOUR OWN PROCESS">).

=item * After DDL such as C<CREATE INDEX> on the ORM's connection, a call such as C<insert()> or C<all()> can die once with "statement handle is no longer valid". Run DDL on a handle of its own.

=item * By default the ORM replaces the transaction parameters of the handle, such as a lock timeout. L<DBIx::QuickORM::Dialect::Firebird/"LOCK TIMEOUT AND OTHER TRANSACTION PARAMETERS"> shows how to keep yours.

=back

=head1 EXASOL

See L<DBIx::QuickORM::Dialect::Exasol>.

=over 4

=item * Exasol has no unique keys, checks, indexes of your own, temporary tables, or binary type. Schema building croaks for a unique key, a check, or an index not given as Exasol's own SQL, and C<temp_table()> croaks.

=item * The dialect uses only plain DBI calls, except for one attribute that it sets for L<DBD::ODBC>. So any DBI driver that reaches Exasol works. A handle from L<DBD::ODBC> or from a private C<DBD::Exasol> gets the dialect on its own. For a driver of another name, pass C<< dialect => 'DBIx::QuickORM::Dialect::Exasol' >> to C<new()> in L<DBIx::QuickORM>.

=item * Through L<DBD::ODBC>, add C<CHARACTERDISPLAYSIZE=2> to the DSN. Without it, fetching some timestamps, and text with characters outside the Basic Multilingual Plane, fails with "String data, right truncated". Do not add C<ENCODING=UTF-8>, which the driver refuses.

=item * L<DBD::ODBC> 1.61 can cut a text at its first NUL character, without an error. Encode data with NUL characters first, for example as hex digits.

=item * L<DBIx::QuickORM::Dialect::Exasol/CONNECTING> shows a full DSN for Exasol's ODBC driver.

=item * A table made with C<CREATE TABLE users> is C<USERS> in calls to the ORM (L</SQL YOU WRITE>).

=item * If your transaction reads a table and then upserts into it, it can die with a transaction collision when another session writes the table. That is a serialization failure, so pass C<< retry => $n >> to C<txn()> (L<DBIx::QuickORM::Manual::Upsert/CONCURRENT UPSERTS>). Use a high number, such as C<< retry => 40 >>, because a transaction can collide many times in a row.

=back

=head1 OTHER DATABASES

L<DBIx::QuickORM::Dialect::Generic> is a basic dialect for a database that has
no dialect of its own. It works through L<DBI>'s own methods, and you turn on
what your database can do:

    use DBIx::QuickORM::Dialect::Generic;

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
all of them. If a difference remains, the item "Still different" describes it.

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

    # `mood` text NOT NULL and `level` text, with
    # CHECK (`mood` IN ('happy', 'sad')) and CHECK (`level` IN ('low', 'high'))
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
own values is named after its table and numbered in column order. On PostgreSQL
and DuckDB, QuickORM creates a named type for each enum. On SQLite, Oracle, SQL Server,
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
not use it. Oracle returns values only into output binds, which QuickORM uses
only for the key of an insert. SQL Server's C<OUTPUT> clause returns rows, but a table with an
enabled trigger refuses it. Exasol has nothing like it.

=item * QuickORM

QuickORM sends the write, then reads the row back with a C<SELECT> in the same
transaction, by the given key or by the key the database generated. The
C<SELECT> locks the row where the database can. On MySQL the generated key is
C<LAST_INSERT_ID()>, on Oracle the insert returns it, and on Exasol it comes
from the identity column. On SQL Server, the generated key comes from C<SCOPE_IDENTITY()> in the insert's own statement. QuickORM
generates a UUID key that the database would otherwise fill
(L<DBIx::QuickORM::Manual::Keys>). On MySQL, Oracle, and Exasol, and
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

=item * How a transaction opens and ends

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
C<repeatable read> on MySQL, MariaDB, and Firebird. PostgreSQL runs
C<read uncommitted> as C<read committed>. Oracle has only C<read committed> and
C<serializable>. SQLite is serializable (unless a shared cache turns on
C<read_uncommitted>). DuckDB uses snapshot isolation. Every Exasol transaction
is serializable. On SQL Server, a level set by a prepared statement ends with
that statement, and a level set for the session outlives the transaction. SQL
Server also has C<snapshot>, when the database allows it. Firebird has no
statement for the level, and its own names are C<snapshot> for
C<repeatable read> and C<snapshot table stability> for C<serializable>.

=item * QuickORM

The default level is C<read committed>. You can set a different level on the ORM
or in the C<txn()> call. Unless the ORM's isolation is C<server>, QuickORM sets
the session's level, the baseline, to the ORM's level when it connects, so
statements outside transactions run at it too. An outermost transaction then
starts like this:

=over 4

=item * PostgreSQL - C<BEGIN ISOLATION LEVEL READ COMMITTED>.

=item * MySQL, MariaDB - C<BEGIN>. A level named in the C<txn()> call takes a statement of its own, C<SET TRANSACTION ISOLATION LEVEL>, before it.

=item * Oracle - The driver opens the transaction. If the C<txn()> call names a level, QuickORM then sends C<SET TRANSACTION ISOLATION LEVEL>.

=item * SQL Server - The driver opens the transaction. Before that, QuickORM sends C<SET TRANSACTION ISOLATION LEVEL> if the session is at another level. After the transaction it returns the session to the baseline.

=item * Firebird - The driver opens the transaction. If the session is at another level, QuickORM sets the level through the driver, and returns the session to the baseline afterward.

=item * SQLite, DuckDB - C<BEGIN>.

=item * Exasol - The driver opens the transaction, and QuickORM sends nothing.

=back

QuickORM does not see a level that you set for the session yourself on MySQL,
MariaDB, Oracle, SQL Server, or Firebird. On MySQL, MariaDB, and Oracle, SQL of
your own such as C<SET SESSION TRANSACTION ISOLATION LEVEL SERIALIZABLE> then
applies to every later transaction that names no level, until the ORM connects
again. A level named in the C<txn()> call always ends with its transaction.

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
request, some of which the driver uses. Oracle accepts up to 65535 values in
one C<IN> list, but the time per value grows with the length of the list.
Exasol's ODBC driver crashes on a statement with more than 32767 binds.
L<DBD::MariaDB> and L<DBD::mysql> also write the binds into the statement,
which must fit in the server's C<max_allowed_packet>.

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
C<JSON> values as bytes, and QuickORM decodes them too. On Oracle, Firebird,
SQL Server, and Exasol, and with L<DBD::mysql>, QuickORM upgrades a Latin-1 string before binding it, since those
drivers can send a string's internal bytes as they are. On SQL Server, QuickORM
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

Not every database returns an instant in the session zone. For the zone used
by each database, see
L<DBIx::QuickORM::Type::DateTime/"Fields with a time zone">.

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
when reading text (L<DBIx::QuickORM::Type::DateTime/"WRITING VALUES">).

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
C<autotype> gives C<uniqueidentifier> fields the UUID type. C<uuid_case()> on
the dialect returns the letter case (L<DBIx::QuickORM::Dialect>).

=item * Still different

The ORM sends a UUID in the letter case of its dialect, both when it writes a
UUID field and when it queries one. A native C<uuid> or C<uniqueidentifier>
column matches it in upper or lower case. On PostgreSQL, SQLite, DuckDB,
Oracle, Firebird, and Exasol, a text column matches only rows stored in lower
case, so upper-case text written by other code is not found. On MySQL,
MariaDB, and SQL Server, a text column with the default collation matches rows
stored in upper or lower case. For a text UUID key, a C<format> hint can set
the letter case in writes and queries alike (L<DBIx::QuickORM::Role::Type>).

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
column fetches it. Each such column is fetched by its own query.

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
double quotes. SQLite takes both, but it reads a name in double quotes as a
string if no column has that name. A string literal doubles a quote. MySQL and
MariaDB by default also escape with a backslash. Under
C<NO_BACKSLASH_ESCAPES>, a backslash is an ordinary character.

=item * QuickORM

QuickORM quotes names and escapes strings for the dialect. On SQLite it quotes
names with backticks, so a misspelled field name is an error. On a MySQL or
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
the inherited handles of MySQL and MariaDB in an C<END> block, after pointing
their sockets away. On the other databases, the child keeps the inherited
handles until it ends, because on SQL Server and Firebird a freed statement
breaks the parent's session.

=item * Still different

On Firebird, a child that ends with C<exit()> still breaks the parent's
connection (L<DBIx::QuickORM::Manual::Background/"FORKING YOUR OWN PROCESS">).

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
