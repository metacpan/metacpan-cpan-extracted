package DBIx::QuickORM::Dialect;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak confess/;
use overload ();
use List::Util();
use Scalar::Util qw/blessed weaken/;
use DBIx::QuickORM::Util qw/croak_at is_sql load_class/;
use DBIx::QuickORM::Registry::Dialect;
use DBI();
use mro();
use POSIX();

use Object::HashBase qw{
    <server_version
    <dbh
};

use Role::Tiny::With qw/with/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect - Base class for the per-database dialects.

=head1 DESCRIPTION

A dialect holds what QuickORM needs to know about one database: quoting,
capabilities, the SQL it writes, error kinds, session setup, and how to scan
the schema. Each supported database has a subclass under
C<DBIx::QuickORM::Dialect::> that overrides only what differs from this base.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $dialect = $orm->connection->dialect;    # DBIx::QuickORM::Dialect::PostgreSQL
    my $dbh     = $orm->connection->dbh;

    my $sql = 'SELECT * FROM ' . $dialect->quote_identifier('users');

    # Writing SQL needs no database
    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql', '8.0');
    my $users = $mysql->quote_identifier('users');    # `users`

A dialect overrides only what differs from the base:

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    sub quote_char { '`' }
    sub bind_limit { 65535 }

B<NOTES:>

=over 4

=item 1.

The examples on this page run on PostgreSQL, with the C<$dialect> and C<$dbh> above.

=item 2.

To use a dialect of your own, often a subclass of a shipped dialect, pass it to C<new()> as C<< dialect => 'My::Dialect' >> (see L<DBIx::QuickORM>). If a dialect lacks a method that every dialect needs, the base version croaks with a message that includes the method's name.

=item 3.

Methods that need no facts about the server can also be called on the class. C<affinity()>, C<field_facts()> and C<type_facts()> need an object.

=item 4.

To list the column types of your database, and the ones that schema building uses, define C<db_type_map()>.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

To write a dialect of your own, start with two lists in the manual:

=over 4

=item * L<DBIx::QuickORM::Manual::CustomDialect/METHODS YOU MUST DEFINE> - The methods needed by every dialect.

=item * L<DBIx::QuickORM::Manual::CustomDialect/METHODS YOU MAY NEED TO OVERRIDE> - Other methods by topic, such as quoting, row limits, transactions, and generated keys.

=back

=head2 ATTRIBUTES

=over 4

=item $version = $dialect->server_version

Returns the database server's version as an integer, read from the handle when the dialect was built.

B<NOTES:>

=over 4

=item 1.

The version is one integer, C<major * 1_000_000 + minor * 1_000 + patch>, so versions compare with C<< >= >> (C<8.0.36> is C<8000036>).

=item 2.

The PostgreSQL dialect holds the server's own number, C<pg_server_version>, instead (C<110000> is 11.0).

=item 3.

The version is undef if the server's version string cannot be read.

=back

=item $dbh = $dialect->dbh

Returns the L<DBI> database handle the dialect was built for.

B<NOTES:>

=over 4

=item 1.

The dialect does not keep the handle open. C<dbh()> returns undef once the rest of your code has released the handle.

=item 2.

The handle is undef for a dialect that C<for_name()> made from a dialect name or class name.

=back

=back

=cut

# Checks a column_types argument: a hashref of common names to column types. A column type is a non-empty string, a
# hashref of dialect keys to non-empty strings, or undef. The ORM and the ORM class's class methods both call it.
sub _check_column_types {
    my $class = shift;
    my ($map) = @_;
    my $str   = sub { defined($_[0]) && !ref($_[0]) && length($_[0]) };
    my $shape = "'column_types' must be a hashref of common name => column type, common name => {dialect key => column type}, or common name => undef";
    croak $shape unless ref($map) eq 'HASH';
    for my $name (sort keys %$map) {
        my $value = $map->{$name};
        croak "$shape, and got an empty name" unless length $name;
        next if !defined($value) || $str->($value);
        croak "$shape ('$name')" unless ref($value) eq 'HASH' && !grep { !$str->($_) } values %$value;
        if (my $why = DBIx::QuickORM::Registry::Dialect->_unknown_key("'column_types' for '$name'", keys %$value)) { croak $why }
    }
    return;
}

=pod

=head2 CHOOSING A DIALECT

=over 4

=item $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh)

=item $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh, $class_or_object)

Returns the dialect object for a connected handle. The dialect is chosen by
the name of the handle's driver, and the server's version is read from the
handle.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: A connected L<DBI> handle.

=item 2.

$class_or_object - Optional: A dialect class, which is loaded if needed, or a dialect object. If given an object, its settings are copied into a new dialect built for this handle. Pass undef to use the dialect for the handle's driver.

=back

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);
    $dialect->init_session($dbh, 'UTC');

    my $modern = $dialect->server_version >= 110000;    # PostgreSQL 11 or later

B<NOTES:>

=over 4

=item 1.

L<DBIx::QuickORM::Manual::Dialects/AT A GLANCE> lists the supported drivers. A loaded dialect of your own adds its drivers (see C<register()> in L<DBIx::QuickORM::Registry::Dialect>). Croaks for any other driver.

=item 2.

L<DBD::ODBC> reaches several databases, so the dialect comes from the database's name as the driver reports it: Microsoft SQL Server or Exasol. Croaks for any other database.

=item 3.

C<DBD::Exasol> is not on CPAN. A private driver of that name gets the Exasol dialect. A driver of another name can be given the dialect by name (see C<for_name()>).

=item 4.

The dialect can also depend on the server. For example, a MariaDB server gets the MariaDB dialect, with L<DBD::MariaDB> and with L<DBD::mysql> (see C<dialect_for_dbh()>).

=back

=back

=cut

my $TRY_GENERIC = "To use this database, pass a dialect of your own, or try DBIx::QuickORM::Dialect::Generic";

sub for_dbh {
    my $class = shift;
    my ($dbh, $given) = @_;
    return $class->_given_dialect($dbh, $given) if defined $given;

    my $driver = $dbh->{Driver}->{Name};
    my $found  = $driver eq 'ODBC' ? $class->_odbc_dialect($dbh) : DBIx::QuickORM::Registry::Dialect->class_for_driver($driver);
    croak "Unsupported database driver 'DBD::$driver'. Supported drivers are: " . join(', ' => map { "DBD::$_" } sort(DBIx::QuickORM::Registry::Dialect->_drivers, 'ODBC')) . ". $TRY_GENERIC" unless $found;

    my ($dialect, %facts) = $found->_dialect_and_facts($dbh);
    my $self = $dialect->new(%facts, dbh => $dbh);
    weaken($self->{+DBH});
    return $self;
}

# The dialect for a DBD::ODBC handle, from the name the database reports.
sub _odbc_dialect {
    my $class = shift;
    my ($dbh) = @_;
    my $dbms  = $dbh->get_info(17) // 'an unnamed database';    # SQL_DBMS_NAME
    return DBIx::QuickORM::Registry::Dialect->class_for_odbc($dbms) // croak "DBD::ODBC reaches '$dbms', which QuickORM does not support. Through DBD::ODBC it supports: " . join(', ' => DBIx::QuickORM::Registry::Dialect->_odbc_names) . ". $TRY_GENERIC";
}

=pod

=over 4

=item $dialect = DBIx::QuickORM::Dialect->for_name($name)

=item $dialect = DBIx::QuickORM::Dialect->for_name($name, $version)

Returns a dialect object with no database handle, for writing SQL.

B<Arguments:>

=over 4

=item 1.

$name - Required: The name of a shipped dialect, such as C<postgresql>, or of a loaded dialect of your own (see C<register()> in L<DBIx::QuickORM::Registry::Dialect>). Upper and lower case do not matter. The shipped names are the keys for one database in L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>. You can also pass a dialect class, which is loaded if needed, or a dialect object.

=item 2.

$version - Optional: A version string such as C<'10.6'>.

=back

    my $newest = DBIx::QuickORM::Dialect->for_name('postgresql');
    my $pg96   = DBIx::QuickORM::Dialect->for_name('PostgreSQL', '9.6');

    my $version = $pg96->server_version;    # 90600

    # Identity columns need PostgreSQL 10, so only $newest writes one
    my $identity = $newest->identity_sql('posts', {name => 'id'}, 0);

B<NOTES:>

=over 4

=item 1.

The default C<$version> is the newest server version, so no feature is refused because of the server's age.

=item 2.

A class name needs a C<::>. If the name has no C<::>, it is read as a dialect name.

=item 3.

If given an object, C<for_name()> returns a shallow copy of it, not the object itself. If the object holds a handle, the copy shares it. C<server_version()> on the copy returns the number for C<$version>, or for the newest version if C<$version> is not given.

=item 4.

Croaks if the name is unknown, or if C<version_number()> cannot read the version.

=back

=item $number = $dialect->read_server_version($dbh)

Asks the server for its version and returns it as a number, or undef when it
cannot be read. By default it passes the result of C<SELECT version()> to
C<version_number()>. Override it for a database that reports its version
another way.

    my $number = $dialect->read_server_version($dbh);    # 170004 on PostgreSQL 17.4

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=back

=item $number = $dialect->version_number($string)

Converts a version string to a number in the form returned by C<server_version()>. Returns
undef if the string does not start with a number. A C<v> before the number is
allowed, as in C<'v1.4.2'>.

B<Arguments:>

=over 4

=item 1.

$string - Required: A version string such as C<'10.6.2'>.

=back

    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb');

    my $full  = $mariadb->version_number('10.6.2');    # 10006002
    my $short = $mariadb->version_number('8');         # 8000000
    my $none  = $mariadb->version_number('beta');      # undef

B<NOTES:>

=over 4

=item 1.

If the minor or patch part is missing, it counts as 0.

=item 2.

L<DBIx::QuickORM::Dialect::PostgreSQL> returns numbers in the server's own form, such as C<110000> for 11.0.

=back

=back

=cut

use constant NEWEST_VERSION => 999_999_999;

sub for_name {
    my $class = shift;
    my ($key, $version) = @_;

    # The key may be a dialect class or object of your own, in place of a name.
    my $given   = blessed($key) || (defined($key) && $key =~ m/::/);
    my $dialect = $given ? $class->_given_class($key) : DBIx::QuickORM::Registry::Dialect->class_for_name($key);
    croak "Unknown dialect '" . ($key // 'undef') . "'. Use one of: " . join(', ' => DBIx::QuickORM::Registry::Dialect->_names) unless $dialect;

    my $number = defined($version) ? ($dialect->version_number($version) // croak "Cannot read the version '$version'. Write a number, such as 17 or 10.6") : NEWEST_VERSION;
    my $self   = $dialect->new((blessed($key) ? %$key : ()), server_version => $number);
    weaken($self->{+DBH}) if $self->{+DBH};
    return $self;
}

sub version_number {
    my $class = shift;
    my ($string) = @_;
    my ($major, $minor, $patch) = ($string // '') =~ m/^\s*v?(\d+)(?:\.(\d+))?(?:\.(\d+))?/ or return undef;
    return $major * 1_000_000 + ($minor // 0) * 1_000 + ($patch // 0);
}

=pod

=over 4

=item $name = $dialect->name

Returns the last part of the class name, for use in messages.

    my $name = $dialect->name;    # 'PostgreSQL'

=item $class = $dialect->dialect_for_dbh($dbh)

Returns the dialect class to use for the handle. By default it returns the
class it was called on.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: A connected handle.

=back

    my $class = DBIx::QuickORM::Dialect::PostgreSQL->dialect_for_dbh($dbh);    # 'DBIx::QuickORM::Dialect::PostgreSQL'

B<NOTES:>

=over 4

=item 1.

C<for_dbh()> builds the dialect from the class returned by this method. L<DBIx::QuickORM::Dialect::MySQL> returns the MariaDB dialect for a MariaDB server.

=back

=item $why = $dialect->unsupported

Returns a string that says why QuickORM cannot use this server, or undef if it
can. The base always returns undef.

    my $why = $dialect->unsupported;    # undef

B<NOTES:>

=over 4

=item 1.

If it returns a reason, connecting croaks with that reason.

=back

=back

=head2 CAPABILITIES

=over 4

=item $char = $dialect->quote_char

Returns the character that quotes identifiers, C<"> by default.

    my $char = $dialect->quote_char;    # '"'

=item $bool = $dialect->supports_savepoints

Returns true if the database has savepoints, so transactions can nest. The
default is true.

    my $nests = $dialect->supports_savepoints;    # 1

=item $bool = $dialect->supports_isolation

Returns true if a root transaction can be opened at a chosen isolation level.
The default is false.

    my $levels = $dialect->supports_isolation;    # 1 on PostgreSQL

B<NOTES:>

=over 4

=item 1.

When it is true, every root transaction runs at an isolation level that the ORM chose, unless the transaction's isolation is C<server> (see L<DBIx::QuickORM::Manual::Transactions>).

=back

=item $bool = $dialect->restates_isolation

Returns true if the Connection passes the isolation level to C<begin_root()>
for every root transaction, although the session already has the ORM's level.
The default is true. If your database needs a statement of its own for the
level, return false. The Connection then passes a level only for a C<txn()>
call that gives one.

    my $always = $dialect->restates_isolation;    # 1 on PostgreSQL, whose BEGIN takes the level

The dialects for MySQL and MariaDB return false.

=item @levels = $dialect->isolation_levels

Returns the upper-case isolation levels that the dialect accepts. When
C<supports_isolation()> is true, the default returns the four standard
levels: C<READ UNCOMMITTED>, C<READ COMMITTED>, C<REPEATABLE READ>, and
C<SERIALIZABLE>. Otherwise it returns an empty list.

    my @levels = $dialect->isolation_levels;    # the four standard levels on PostgreSQL

B<NOTES:>

=over 4

=item 1.

A dialect overrides it to add levels (SQL Server's C<SNAPSHOT>) or to drop some (Oracle has only C<READ COMMITTED> and C<SERIALIZABLE>).

=back

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

=item $bool = $dialect->supports_returning_insert(\%table)

=item $bool = $dialect->supports_returning_update(\%table, $map)

=item $bool = $dialect->supports_returning_delete(\%table)

Each returns true if its statement (C<INSERT>, C<UPDATE>, or C<DELETE>)
can return the rows it writes. The default is false. Dialects that compose
L<DBIx::QuickORM::Role::Dialect::Returning> return true. That role provides
C<returning_write_sql()>, which a dialect needs whenever one of these returns
true.

B<Arguments:>

=over 4

=item 1.

\%table - Optional: The table's record (L<DBIx::QuickORM::Map/TABLE RECORDS>). Pass it to ask about writes to that table.

=item 2.

$map - Optional: The L<DBIx::QuickORM::Map>, for the foreign keys that reference the table. Pass it with C<\%table>.

=back

    my $returning = $dialect->supports_returning_insert;    # 1 on PostgreSQL

    my $map    = $orm->connection->db_map;
    my $update = $dialect->supports_returning_update($map->table_ref('users'), $map);    # 1 on PostgreSQL

B<NOTES:>

=over 4

=item 1.

On SQL Server, each returns false for a table with an enabled trigger. If the updates or deletes of a table can run a trigger of another table through a foreign key action, the method for that write also returns false.

=item 2.

On DuckDB, C<supports_returning_update()> returns false for a table that is referenced by a foreign key, in another table or in the table itself. On Firebird, it returns false for a table that has a C<BLOB> field, or a field whose type is a domain that does not hold numbers or booleans. The ORM then reads the row back with a C<SELECT> after an update or upsert.

=back

=item $sql = $dialect->lock_select_sql($table, $select_sql)

Returns C<$select_sql> rewritten so that it locks the rows it reads until the
transaction ends. The default returns C<$select_sql> unchanged. The ORM uses
it for three queries:

=over 4

=item * The query that reads a row back after a write.

=item * The reads of C<upsert()> that lock the row.

=item * The query that selects the keys for C<mark_deleted>.

=back

B<Arguments:>

=over 4

=item 1.

$table - Required: The name of the table the query reads, for a dialect that puts its lock next to the table, such as SQL Server.

=item 2.

$select_sql - Required: The C<SELECT> to lock.

=back

    my $sql = $dialect->lock_select_sql(posts => 'SELECT "id" FROM "posts" WHERE "views" > ?');
    # 'SELECT "id" FROM "posts" WHERE "views" > ? FOR UPDATE' on PostgreSQL, MySQL, and Oracle

=item ($sql, @binds) = $dialect->insert_id_after_no_row_sql($table, $field)

Returns a query that reads the key generated for C<$field> by the last insert
into C<$table>, and the query's binds. The ORM runs it if that insert reported
no row, which a trigger can cause. The query returns one row with the key. It
returns NULL or no row if the key is not known. The default returns an empty
list, which means that the dialect cannot find the key.

    my ($sql, @binds) = $dialect->insert_id_after_no_row_sql('orders', 'id');    # () on SQLite and MySQL

B<NOTES:>

=over 4

=item 1.

The PostgreSQL dialect returns a query here. See L<DBIx::QuickORM::Dialect::PostgreSQL>.

=back

=item $sql = $dialect->counted_write_sql(\%table, $sql, $key_field)

Returns the SQL to send for a write that returns no rows. The default returns
C<$sql> unchanged. If the driver cannot report the row count or the generated
key by itself, a dialect adds SQL that selects them. C<write_count()> and
C<last_insert_id()> then read them from the statement handle.

B<Arguments:>

=over 4

=item 1.

\%table - Required: The table's record (L<DBIx::QuickORM::Map/TABLE RECORDS>).

=item 2.

$sql - Required: A write that returns no rows.

=item 3.

$key_field - Optional: The key field an insert generates, when the ORM reads that key after the insert.

=back

    my $users = $orm->db_map->table_ref('users');
    my $sql   = $dialect->counted_write_sql($users, 'DELETE FROM "users" WHERE "id" = ?');
    # 'DELETE FROM "users" WHERE "id" = ?'

B<NOTES:>

=over 4

=item 1.

On SQL Server it adds C<SELECT @@ROWCOUNT> for a table with an enabled trigger. See L<DBIx::QuickORM::Dialect::SQLServer>.

=item 2.

On Exasol it returns a C<MERGE> in place of a C<DELETE> that Exasol cannot prepare. See L<DBIx::QuickORM::Dialect::Exasol>.

=back

=item $dialect->bind_output($sth, $n)

Called before an insert whose generated key the ORM reads. C<$n> is the number
of the placeholder after the values. The default does nothing. A dialect whose
C<counted_write_sql()> adds an output placeholder for the key binds it here,
and C<last_insert_id()> returns it. See L<DBIx::QuickORM::Dialect::Oracle>.

    my $sth = $dbh->prepare('INSERT INTO users (name) VALUES (?)');
    $dialect->bind_output($sth, 2);    # does nothing by default

=item $count = $dialect->write_count($sth, \%table)

Returns the row count of a write that returns no rows. The default returns
C<< $sth->rows >>. A dialect whose C<counted_write_sql()> selects the count
reads it from C<$sth>, and then calls C<finish()> on it, because the ORM runs
the same handle again for the next write.

    my $users = $orm->db_map->table_ref('users');
    my $sth   = $dbh->prepare(q{UPDATE users SET name = 'Ann' WHERE name = 'Alice'});
    $sth->execute;
    my $count = $dialect->write_count($sth, $users);    # 1

B<NOTES:>

=over 4

=item 1.

When the statement also selected a key, C<last_insert_id()> receives the same handle after C<write_count()>.

=back

=item $bool = $dialect->having_uses_alias

Returns true if a C<having> clause that uses a computed field sends the
field's name to the database. The default is false.

    my $alias = $dialect->having_uses_alias;    # 0

B<NOTES:>

=over 4

=item 1.

When it is false, the SQL builder writes the field's SQL in place of the name, which works everywhere.

=back

=item $sql = $dialect->having_number_sql($sql)

Returns the SQL that C<having()> compares for a computed field that holds a
number or a boolean. By default it returns C<$sql> unchanged. The SQLite
dialect adds a cast to C<NUMERIC>, because SQLite gets bound numbers as text
and sorts every number before any text.

    my $count = $dialect->having_number_sql('COUNT(*)');    # 'COUNT(*)', or 'CAST(COUNT(*) AS NUMERIC)' on SQLite

B<Arguments:>

=over 4

=item 1.

$sql - Required: The SQL of the computed field.

=back

=item $n = $dialect->bind_limit

Returns the most binds one statement may hold. The default is 999, a
cautious value for a database whose limit is unknown.

    my $max = $dialect->bind_limit;    # 65535 on PostgreSQL

=item $bytes = $dialect->byte_limit

Returns how many bytes of values one statement should hold, or undef when the
database has no such limit. The default is undef.

    my $bytes = $dialect->byte_limit;    # undef on PostgreSQL

=item $rows = $dialect->insert_rows_limit

Returns the most rows one C<INSERT> may write. Undef means there is no row
cap, and only C<bind_limit()> and C<byte_limit()> limit the statement. The
default is undef.

    my $rows = $dialect->insert_rows_limit;    # undef on PostgreSQL

The Firebird dialect returns 1, because Firebird has no multi-row C<VALUES>.

=item $bool = $dialect->reruns_failed_statements

Returns true if the ORM can keep a prepared statement after it failed. The
default is true. If it returns false, the ORM empties its cache of prepared
statements after an error, and prepares each statement again the next time.
After a serialization failure, it removes only the statement that failed.

    my $reruns = $dialect->reruns_failed_statements;    # 1 on PostgreSQL

The Exasol dialect returns false, because Exasol's ODBC driver refuses to run
a statement again after it failed. The SQL Server dialect returns false,
because the statement of a failed write can keep the connection busy. The
Firebird dialect returns false, because DDL such as C<CREATE TABLE> ends every
prepared statement of its connection.

=item $bool = $dialect->keeps_handles

Returns true if the statement handles of savepoints, C<insert_many()> and
C<upsert_many()> may stay open for the next call. The default is true. The
Firebird and generic dialects return false, because an open handle can block
other connections.

    my $keeps = $dialect->keeps_handles;    # 1 on PostgreSQL

=item $bool = $dialect->rereads_types

Returns true if a prepared C<SELECT> that runs again uses the types that the
columns have by then. The default is true. If it returns false, the ORM does
not keep the handles of statements that return rows and have no bind values.
The PostgreSQL dialect returns false, because DBD::Pg goes on using the first
types after a column's type has changed.

    my $rereads = $dialect->rereads_types;    # 0 on PostgreSQL

=item $bool = $dialect->commits_at_finish

Returns true if the driver commits a write with C<RETURNING> only when its
statement handle is finished. The ORM then calls C<finish()> right after it
reads the row. The default is false, and the Firebird dialect returns true.

    my $at_finish = $dialect->commits_at_finish;    # 0 on PostgreSQL

=item ($parser, $formatter) = $dialect->datetime_format

Returns the L<DateTime::Format> classes that read and write the database's
dates and times. Every dialect must define this method. The version in this
class croaks.

    my ($parser, $formatter) = $dialect->datetime_format;    # DateTime::Format::Pg twice

    require DateTime::Format::Pg;
    my $when = $parser->parse_timestamp('2026-11-30 12:34:56');
    my $sent = $formatter->format_timestamp($when);    # '2026-11-30 12:34:56'

A dialect of your own returns the classes for its database:

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    sub datetime_format { ('DateTime::Format::MySQL', 'DateTime::Format::MySQL') }

B<NOTES:>

=over 4

=item 1.

C<$formatter> may be undef. L<DBIx::QuickORM::Type::DateTime> then formats values itself.

=back

=item $why = $dialect->temp_refused

Returns a string that says why the ORM cannot make temporary tables or views
on this database, or undef if it can. The default is undef. C<temp_table()>
and the dialect's methods for temporary tables croak with this string.

    my $why = $dialect->temp_refused;    # undef on PostgreSQL

=item $bool = $dialect->supports_temp_views

Returns true if the database has temporary views. The default is true if
C<temp_refused()> returns undef, and false otherwise.

    my $views = $dialect->supports_temp_views;    # 1

=item $bool = $dialect->supports_early_fks

Returns true if C<CREATE TABLE> accepts a foreign key to a table that does
not exist yet. The default is false.

    my $early = $dialect->supports_early_fks;    # 0

When it is true, schema building creates tables that reference each other
with their keys. Otherwise it adds keys with C<add_foreign_key_sql()> after
every table is created. The SQLite dialect returns true.

=item $bool = $dialect->temp_ddl_transactional

Returns true if a rollback undoes creating or dropping a temporary table. The
default is true.

    my $undone = $dialect->temp_ddl_transactional;    # 1

B<NOTES:>

=over 4

=item 1.

When it is false, the Connection drops a rolled-back temporary table itself, and holds back a drop until the outermost transaction commits.

=back

=item @keys = $dialect->db_type_keys

Returns the keys used to look up a per-database value (C<db_type>,
C<collate>, C<schema_sql>, C<view_sql>), in the order they are tried. By default they are
the lowercased C<name()>, then C<any>. C<register()> in L<DBIx::QuickORM::Registry::Dialect>
calls it on the class, so it must not depend on facts about the server.

A subclass that tweaks a shipped dialect inherits its parent's keys. A dialect
for a compatible server overrides C<db_type_keys()> to put its own key first,
then the keys it shares with its parent, then C<any>. MariaDB returns
C<mariadb>, C<any_mysql>, C<any>. Such a dialect also registers
itself with C<register()>, so that its own key is accepted.

    my @keys = $dialect->db_type_keys;    # ('postgresql', 'any')

    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb');
    my @mariadb = $mariadb->db_type_keys;    # ('mariadb', 'any_mysql', 'any')

=item $case = $dialect->uuid_case

Returns C<lower> or C<upper>, the letter case that the database prefers for
UUID text. The default is C<lower>. L<DBIx::QuickORM::Type::UUID> uses this
letter case for the keys it generates, and for the UUID text it writes or
makes from 16 bytes.

    my $case = $dialect->uuid_case;    # 'lower'

The SQL Server dialect returns C<upper>.

=back

=cut

sub name                       { ((ref($_[0]) || $_[0]) =~ m/(\w+)$/)[0] }
sub dialect_for_dbh            { $_[0] }
sub unsupported                { undef }
sub quote_char                 { '"' }
sub supports_savepoints        { 1 }
sub supports_limit             { 1 }
sub supports_isolation         { 0 }
sub restates_isolation         { 1 }
sub supports_returning_insert  { 0 }
sub supports_returning_update  { 0 }
sub supports_returning_delete  { 0 }
sub lock_select_sql            { $_[2] }
sub insert_id_after_no_row_sql { () }
sub counted_write_sql          { $_[2] }
sub bind_output                { }
sub write_count                { $_[1]->rows }
sub having_uses_alias          { 0 }
sub bind_limit                 { 999 }
sub byte_limit                 { undef }
sub insert_rows_limit          { undef }
sub reruns_failed_statements   { 1 }
sub keeps_handles              { 1 }
sub rereads_types              { 1 }
sub commits_at_finish          { 0 }
sub error_is_bytes             { 0 }
sub temp_refused               { undef }
sub supports_temp_views        { defined($_[0]->temp_refused) ? 0 : 1 }
sub supports_early_fks         { 0 }
sub temp_ddl_transactional     { 1 }
sub having_number_sql          { $_[1] }
sub db_type_keys               { (lc $_[0]->name, 'any') }
sub uuid_case                  { 'lower' }

# Prepares a statement of insert_many() or upsert_many(). The server must not keep it for DBD::Pg, which rolls back a
# failed transaction when it frees a statement that the server keeps. With pg_server_prepare => 0, DBD::Pg would write
# the values into the SQL text. That is slow for bytes, and the text of many rows gets too long for the server.
sub _prepare_bulk {
    my $self = shift;
    my ($dbh, $sql) = @_;
    my $sth = $dbh->prepare($sql);
    $sth->{pg_switch_prepared} = 0 if $dbh->{Driver}->{Name} eq 'Pg';
    return $sth;
}

=pod

=head2 TRANSACTIONS AND QUOTING

=over 4

=item $dialect->begin_root($conn, $level)

=item $dialect->commit_root($conn)

=item $dialect->rollback_root($conn)

The L<DBIx::QuickORM::Connection> calls these to open, commit, and roll back
a root transaction. Savepoints do not reach them. Each returns nothing, and
dies with the database's error unchanged, so its C<kind> and C<retriable()>
still decide whether C<< txn(retry => $n) >> runs the block again.

The base versions send C<BEGIN> (C<BEGIN ISOLATION LEVEL $level> with a
level), C<COMMIT>, and C<ROLLBACK> through C<< $conn->execute() >>, with a
cached statement.

    sub begin_root {
        my $self = shift;
        my ($conn, $level) = @_;
        $conn->do($level ? "START TRANSACTION ISOLATION LEVEL $level" : 'START TRANSACTION');
        return;
    }

B<Arguments:>

=over 4

=item 1.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=item 2.

$level - Optional: An upper-case isolation level that C<check_isolation()> accepted. When C<supports_isolation()> is true, the Connection passes a level for every root transaction, except under C<< isolation => 'server' >>. When C<restates_isolation()> is false, it passes only a level named in the C<txn()> call. When the ORM opens a transaction only to read one row back after a write, it passes no level.

=back

B<NOTES:>

=over 4

=item 1.

An override sends SQL through C<do()> or C<execute()> on the Connection (L<DBIx::QuickORM::Connection/FOR DIALECTS>). Before it calls a method on the handle directly, such as C<< $dbh->commit >>, it calls C<guard_statement()> with C<'BEGIN'>, C<'COMMIT'>, or C<'ROLLBACK'>.

=item 2.

C<begin_root()> leaves a transaction open, or dies with none open. C<commit_root()> and C<rollback_root()> leave none open, and the handle back in autocommit.

=item 3.

When C<commit_root()> dies, the Connection calls C<rollback_root()>. When C<rollback_root()> dies, the Connection drops its transaction levels. It then dies, or only warns if a C<txn()> block had already died. After a failed commit, the error says that the outcome is unknown.

=item 4.

A failed driver rollback may leave the transaction open on the server. If your override rolls back through the driver, it must call C<lose_session()> on the Connection before it dies.

=item 5.

The Connection keeps the transaction stack, savepoints, the lookup table's levels, and temporary tables. An override must not change them.

=item 6.

If a database has no C<BEGIN> that works while the handle commits each statement, its dialect composes L<DBIx::QuickORM::Role::Dialect::DriverTransactions>, which opens and ends transactions through the driver. Oracle, SQL Server, Firebird, Exasol, and Generic compose it.

=item 7.

If given a level, MySQL and MariaDB get C<SET TRANSACTION ISOLATION LEVEL $level>, then C<BEGIN>.

=back

=item @sql = $dialect->begin_sql($level)

Returns the statements that open a root transaction, at C<$level> if one is
given. C<begin_root()> runs them in order. Override it for a database that sets
the level another way. Croaks if C<check_isolation()> refuses the
level.

    my @sql = $dialect->begin_sql('SERIALIZABLE');    # BEGIN ISOLATION LEVEL SERIALIZABLE

B<Arguments:>

=over 4

=item 1.

$level - Optional: An isolation level, in upper case.

=back

=item $dialect->init_session_level($level)

Records the isolation level of a new session, for a dialect whose level lasts
for the session. The L<DBIx::QuickORM::Connection> calls it after
C<init_session()>. Returns nothing. The version in this class does nothing.
The version in L<DBIx::QuickORM::Role::Dialect::DriverTransactions> records
the level.

B<Arguments:>

=over 4

=item 1.

$level - Optional: The session's level after C<init_session()>, in upper case. Under C<< isolation => 'server' >> it is the level from C<session_isolation_level()>, which may be undef.

=back

=item $text = $dialect->no_isolation_error($level)

Returns the error that C<check_isolation()> croaks with when the dialect has
no isolation levels. A dialect can override it to add the reason. The Exasol
dialect does this.

    my $text = DBIx::QuickORM::Dialect->for_name('exasol')->no_isolation_error('SERIALIZABLE');

B<Arguments:>

=over 4

=item 1.

$level - Required: The level that was asked for, in upper case.

=back

=item $dialect->check_isolation($level)

=item $dialect->check_isolation($level, \@caller)

Croaks unless C<$level> is undef or one of C<isolation_levels()>. The message
includes the level and the dialect's name. Returns nothing.

The Connection calls it when C<txn()> is given a level, and on connecting for
the ORM-wide level, so an unknown level croaks before anything is sent.

B<Arguments:>

=over 4

=item 1.

$level - Required: The level in upper case, or undef.

=item 2.

\@caller - Optional: A frame from C<caller()>. When given, the error reports that file and line.

=back

    $dialect->check_isolation('SERIALIZABLE');    # croaks on SQLite

=item $level = $dialect->session_isolation_level

Returns the isolation level a new session starts at, in upper case, or undef
when it is not known. The default is C<READ COMMITTED> when
C<supports_isolation()> is true, and undef otherwise.

    my $start = $dialect->session_isolation_level;    # undef on PostgreSQL, 'READ COMMITTED' on Oracle

B<NOTES:>

=over 4

=item 1.

When the ORM connects, it sets the session to the ORM's own isolation level, which is C<isolation> in C<new()>, or C<read committed>. It skips this if C<session_isolation_level()> returns the same level, or under C<< isolation => 'server' >>.

=item 2.

PostgreSQL, MySQL, and MariaDB return undef, since their servers may be configured to start sessions at any level.

=back

=item @sql = $dialect->session_isolation_sql($level)

Returns the statement that sets the session's isolation level, so statements
outside a transaction run at it too. The default is C<SET SESSION
CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL $level>, or an empty list when
C<supports_isolation()> is false.

B<Arguments:>

=over 4

=item 1.

$level - Required: An upper-case isolation level, such as C<SERIALIZABLE>.

=back

    my @set = $dialect->session_isolation_sql('SERIALIZABLE');
    # ('SET SESSION CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL SERIALIZABLE')

B<NOTES:>

=over 4

=item 1.

C<session_isolation_sql()> croaks through C<check_isolation()> for a level the dialect does not have.

=item 2.

C<init_session()> runs it when given a level. On MySQL and MariaDB, the statement that sets up the session also sets the level.

=back

=back

=cut

# These statements are the same every time, so their prepared handles are cached.
sub begin_root {
    my $self = shift;
    my ($conn, $level) = @_;
    $conn->execute({}, $_, [], undef, 1) for $self->begin_sql($level);
    return;
}

sub commit_root   { $_[1]->execute({}, 'COMMIT',   [], undef, 1); return }
sub rollback_root { $_[1]->execute({}, 'ROLLBACK', [], undef, 1); return }

sub begin_sql {
    my $self = shift;
    my ($level) = @_;
    $self->check_isolation($level);
    return $level ? ("BEGIN ISOLATION LEVEL $level") : ('BEGIN');
}

# The standard levels. A dialect adds to them or narrows them in isolation_levels().
my @STANDARD_LEVELS = ('READ UNCOMMITTED', 'READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE');

sub isolation_levels { $_[0]->supports_isolation ? @STANDARD_LEVELS : () }

sub check_isolation {
    my $self = shift;
    my ($level, $caller) = @_;
    return unless $level;
    my @levels = $self->isolation_levels;
    return if grep { $_ eq $level } @levels;

    my $err =
        @levels
        ? "The " . $self->name . " dialect has no '" . lc($level) . "' isolation level. Use " . join(', ' => map { "'" . lc($_) . "'" } @levels) . ", or 'server'"
        : $self->no_isolation_error($level);
    $caller ? croak_at($caller, $err) : croak($err);
}

sub no_isolation_error {
    my $self = shift;
    my ($level) = @_;
    return "The " . $self->name . " dialect cannot set a transaction isolation level, and was given '" . lc($level) . "'. Use 'server'";
}

sub session_isolation_level { $_[0]->supports_isolation ? 'READ COMMITTED' : undef }

sub session_isolation_sql {
    my $self = shift;
    my ($level) = @_;
    return () unless $self->supports_isolation;
    $self->check_isolation($level);
    return ("SET SESSION CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL $level");
}

=pod

=over 4

=item $sql = $dialect->savepoint_sql($name)

=item @sql = $dialect->release_savepoint_sql($name)

=item $sql = $dialect->rollback_to_savepoint_sql($name)

Return the statements for a nested transaction: C<SAVEPOINT $name>,
C<RELEASE SAVEPOINT $name>, and C<ROLLBACK TO SAVEPOINT $name> by default.

B<Arguments:>

=over 4

=item 1.

$name - Required: The savepoint's name, a plain word.

=back

    my $open  = $dialect->savepoint_sql('qorm_txn_2');                # 'SAVEPOINT qorm_txn_2'
    my @done  = $dialect->release_savepoint_sql('qorm_txn_2');        # ('RELEASE SAVEPOINT qorm_txn_2')
    my $undo  = $dialect->rollback_to_savepoint_sql('qorm_txn_2');    # 'ROLLBACK TO SAVEPOINT qorm_txn_2'

B<NOTES:>

=over 4

=item 1.

C<release_savepoint_sql()> returns a list, which is empty for a database that has no statement to release a savepoint, such as Oracle. A savepoint there ends with its transaction.

=back

=back

=cut

sub savepoint_sql             { "SAVEPOINT $_[1]" }
sub release_savepoint_sql     { ("RELEASE SAVEPOINT $_[1]") }
sub rollback_to_savepoint_sql { "ROLLBACK TO SAVEPOINT $_[1]" }

=pod

=over 4

=item $bool = $dialect->supports_limit

Returns true if C<limit_sql()> can limit a query's rows. The default is true.
When it is false, C<one()>, C<only()>, and C<find_or_insert()> send their query without a limit.

    my $can = $dialect->supports_limit;    # 1

=item $sql = $dialect->limit_sql($limit, $offset, $ordered)

Returns the clause that limits a query's rows, C<LIMIT $limit OFFSET $offset>
by default. With both undef it returns an empty string. With only C<$limit>
undef, the limit is still written (see NOTE 1).

B<Arguments:>

=over 4

=item 1.

$limit - Required: The most rows to return, or undef for no limit.

=item 2.

$offset - Required: The number of rows to skip, or undef.

=item 3.

$ordered - Required: True when the query has an C<ORDER BY>.

=back

    my $page = $dialect->limit_sql(10, 20, 1);       # 'LIMIT 10 OFFSET 20'
    my $skip = $dialect->limit_sql(undef, 5, 0);     # 'LIMIT 9223372036854775807 OFFSET 5'

B<NOTES:>

=over 4

=item 1.

When C<$offset> is given without C<$limit>, the default clause uses the largest signed 64-bit integer as the limit. PostgreSQL, MySQL, MariaDB, SQLite, and DuckDB all accept it.

=item 2.

C<$ordered> is for databases that refuse an offset in a query without C<ORDER BY>, such as SQL Server.

=back

=back

=cut

my $NO_LIMIT = '9223372036854775807';

sub limit_sql {
    my $self = shift;
    my ($limit, $offset) = @_;
    $limit //= $NO_LIMIT if defined $offset;
    return join ' ' => (defined($limit) ? "LIMIT $limit" : ()), (defined($offset) ? "OFFSET $offset" : ());
}

=pod

=over 4

=item $sql = $dialect->quote_identifier($name)

Returns C<$name> quoted with C<quote_char()>, doubling any quote character
inside it.

B<Arguments:>

=over 4

=item 1.

$name - Required: A table, column, or other name.

=back

    my $users = $dialect->quote_identifier('users');       # "users"
    my $odd   = $dialect->quote_identifier('say "hi"');    # "say ""hi"""

=back

=cut

sub quote_identifier {
    my $self = shift;
    my ($name) = @_;

    my $q = $self->quote_char;
    $name =~ s/\Q$q\E/$q$q/g;
    return "$q$name$q";
}

=pod

=head2 UPSERT

C<upsert()> uses these methods to write a row in one statement. Where
C<supports_upsert()> returns false, C<upsert()> reads the row first, then
updates or inserts it.

=over 4

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates)

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates, \%row)

Returns true if C<upsert()> can write to the table in one statement. With
C<\%row>, it also checks whether that row can be written in one statement.
The default is false.

B<Arguments:>

=over 4

=item 1.

\%table - Required: The table's record (L<DBIx::QuickORM::Map/TABLE RECORDS>).

=item 2.

$map - Required: The L<DBIx::QuickORM::Map>, for the foreign keys that reference the table.

=item 3.

\@updates - Required: An arrayref of C<[$field, $sql]> pairs, one per field that a conflict changes. It is empty when a conflict changes nothing.

=item 4.

\%row - Optional: The row to write, as C<< {by => \@by, values => \%values, generated => \%generated} >>. C<\@by> holds the fields of the unique key that detects the conflict, C<\%values> the fields to insert, and C<\%generated> the fields whose values the ORM generated.

=back

    my $map    = $orm->connection->db_map;
    my $native = $dialect->supports_upsert($map->table_ref('users'), $map, [['name', 'excluded."name"']]);    # 1 on PostgreSQL 9.5 and later

B<NOTES:>

=over 4

=item 1.

C<supports_upsert()> returns false for a view on every dialect. For a table, it returns true on PostgreSQL 9.5 and later, SQLite, DuckDB, MySQL, and MariaDB, except in the cases below. It also returns true on SQL Server and Exasol, which use C<MERGE>.

=item 2.

On DuckDB, C<supports_upsert()> returns false when a conflict changes fields of a table that is referenced by a foreign key, in another table or in the table itself. DuckDB can raise a foreign key error for that statement, even when no key field changes.

=item 3.

A dialect may use C<\%row> to refuse rows it cannot write in one statement. L<DBIx::QuickORM::Dialect::MySQL> refuses a row that could conflict on a unique key other than C<\@by>. L<DBIx::QuickORM::Dialect::SQLServer> refuses a row with a value for an identity field.

=back

=item ($head, $tail) = $dialect->upsert_write_sql(\%table, \@fields, \@rows, \@by, \@updates)

Returns the statement that writes the rows, in two parts. The default is an
C<INSERT> that ends with the clause from C<upsert_sql()>. Override it if your
database needs another statement, such as C<MERGE>.

B<Arguments:>

=over 4

=item 1.

\%table - Required: The table's record (L<DBIx::QuickORM::Map/TABLE RECORDS>).

=item 2.

\@fields - Required: The names of the fields to insert.

=item 3.

\@rows - Required: One string of SQL per row, such as C<(?, ?)>, with the values in the order of C<\@fields>.

=item 4.

\@by - Required: The fields of the unique key that detects the conflict.

=item 5.

\@updates - Required: The C<[$field, $sql]> pairs, as for C<upsert_sql()>.

=back

    my $table = $orm->connection->db_map->table_ref('users');
    my ($head, $tail) = $dialect->upsert_write_sql($table, ['email', 'name'], ['(?, ?)'], ['email'], []);
    # 'INSERT INTO "users" ("email", "name")' and ' VALUES (?, ?) ON CONFLICT ("email") DO NOTHING'

B<NOTES:>

=over 4

=item 1.

If the write returns rows, both parts are passed to C<returning_write_sql()>. Otherwise the ORM joins them.

=item 2.

The placeholders must stay in the order of the rows, followed by those in C<\@updates>.

=back

=item $sql = $dialect->upsert_sql(\%table, \@by, \@updates)

Returns the clause that follows C<VALUES (...)> in the C<INSERT>. If the row
conflicts on the C<\@by> fields, the clause sets the fields in C<\@updates>.

B<Arguments:>

=over 4

=item 1.

\%table - Required: The table's record (L<DBIx::QuickORM::Map/TABLE RECORDS>).

=item 2.

\@by - Required: The fields of the unique key that detects the conflict.

=item 3.

\@updates - Required: An arrayref of C<[$field, $sql]> pairs, sorted by field name. A conflict sets each field to its SQL. If it is empty, a conflict changes nothing.

=back

    my $users = $orm->connection->db_map->table_ref('users');
    my $sql   = $dialect->upsert_sql($users, ['email'], [['name', $dialect->upsert_value_sql('name')]]);
    # ON CONFLICT ("email") DO UPDATE SET "name" = excluded."name"

    my $none = $dialect->upsert_sql($users, ['email'], []);    # ON CONFLICT ("email") DO NOTHING

B<NOTES:>

=over 4

=item 1.

On MySQL and MariaDB, C<upsert_sql()> returns an C<ON DUPLICATE KEY UPDATE> clause instead. When a conflict changes nothing, the clause sets the first primary key field to itself, or the first C<\@by> field on a table without a primary key.

=back

=item $sql = $dialect->upsert_value_sql($field)

Returns the SQL for the value proposed for C<$field> by the C<INSERT>, for
use in the C<\@updates> pairs passed to C<upsert_write_sql()> and C<upsert_sql()>.

    my $name = $dialect->upsert_value_sql('name');    # excluded."name"

B<NOTES:>

=over 4

=item 1.

MySQL 8.0.19 and later use a row alias, C<_qorm_new.`name`>. Older MySQL and every MariaDB use C<VALUES(`name`)>.

=back

=item $bool = $dialect->upsert_any_key

Returns true if the clause from C<upsert_sql()> fires on a conflict with any
unique key, not only the C<\@by> key. The default is false.

    my $any = $dialect->upsert_any_key;    # 0

B<NOTES:>

=over 4

=item 1.

C<upsert_any_key()> returns true on MySQL and MariaDB, where C<ON DUPLICATE KEY UPDATE> fires on a conflict with any unique key.

=item 2.

MySQL and MariaDB report 0 rows for a row that the conflict left unchanged. If C<upsert_any_key()> returns true, C<upsert()> therefore treats the row as written, even when the statement reports no row. It does not retry, and it does not croak. It then reads the row back. If that read finds no row, C<was_deleted()> is true for the returned row.

=back

=back

=cut

sub supports_upsert  { 0 }
sub upsert_value_sql { 'excluded.' . $_[0]->quote_identifier($_[1]) }
sub upsert_any_key   { 0 }

sub upsert_write_sql {
    my $self = shift;
    my ($t, $names, $rows, $by, $updates) = @_;
    my $head = 'INSERT INTO ' . $self->quote_identifier($t->{name}) . ' (' . join(', ' => map { $self->quote_identifier($_) } @$names) . ')';
    return ($head, ' VALUES ' . join(', ' => @$rows) . ' ' . $self->upsert_sql($t, $by, $updates));
}

# For databases with MERGE. $source is a table expression that holds the new rows, each field under the name that
# upsert_value_sql() gives it.
sub _merge_sql {
    my $self = shift;
    my ($t, $hint, $source, $names, $by, $updates) = @_;
    my $q   = sub { $self->quote_identifier($_[0]) };
    my $on  = join ' AND ' => map { $q->($t->{name}) . '.' . $q->($_) . ' = ' . $self->upsert_value_sql($_) } @$by;
    my $sql = 'MERGE INTO ' . $q->($t->{name}) . "$hint USING $source ON ($on)";
    $sql .= ' WHEN MATCHED THEN UPDATE SET ' . join(', ' => map { $q->($_->[0]) . " = $_->[1]" } @$updates) if @$updates;
    return "$sql WHEN NOT MATCHED THEN INSERT (" . join(', ' => map { $q->($_) } @$names) . ') VALUES (' . join(', ' => map { $self->upsert_value_sql($_) } @$names) . ')';
}

sub upsert_sql {
    my $self = shift;
    my ($t, $by, $updates) = @_;
    my $target = 'ON CONFLICT (' . join(', ' => map { $self->quote_identifier($_) } @$by) . ')';
    return "$target DO NOTHING" unless @$updates;
    return "$target DO UPDATE SET " . join(', ' => map { $self->quote_identifier($_->[0]) . " = $_->[1]" } @$updates);
}

=pod

=head2 SESSIONS AND HANDLES

=over 4

=item $dialect->init_session($dbh, $time_zone)

=item $dialect->init_session($dbh, $time_zone, $level)

Sets up a new session. It turns on UTF-8, sets the time zone if the
database has session time zones, and sets the session's isolation level when
given one.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=item 2.

$time_zone - Required: A zone name such as C<UTC> or C<America/New_York>.

=item 3.

$level - Optional: An upper-case isolation level for the session, such as C<SERIALIZABLE>. Dialects without settable levels ignore it.

=back

    $dialect->init_session($dbh, 'UTC');

    my ($zone) = $dbh->selectrow_array('SHOW TIME ZONE');    # 'UTC'

B<NOTES:>

=over 4

=item 1.

Every dialect must define this method. The version in this class croaks.

=item 2.

The Connection calls it on every handle it opens or is given.

=item 3.

A dialect whose C<supports_isolation()> is true must set C<$level> when given one, since the Connection then records the session as at that level.

=back

=item $ns = $dialect->namespace($dbh)

Returns the namespace the connection works in, such as the current schema on
PostgreSQL, or undef if it has none. The version in this class selects
C<namespace_sql()>. The ORM croaks when it connects and gets undef, so every
dialect overrides one of the two.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=back

    my $ns = $dialect->namespace($dbh);    # 'public'

=item $sql = $dialect->namespace_sql

Returns the SQL expression that gives the namespace of a session, or undef if
the dialect overrides C<namespace()> instead. The version in this class
returns undef.

    my $sql = $dialect->namespace_sql;    # 'current_schema()'

=item @sql = $dialect->scan_key_columns

Returns SQL expressions whose values in the session change which tables a
scan finds, such as a search path. C<scan_cache_key()> adds the values to the
key. The version in this class returns an empty list.

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    sub namespace_sql    { 'current_schema()' }
    sub scan_key_columns { "current_setting('search_path')" }

B<NOTES:>

=over 4

=item 1.

The Connection reads C<namespace_sql()> and C<scan_key_columns()> in one query when it connects. If a dialect overrides C<namespace()> or C<scan_cache_key()>, it calls those two instead.

=back

=back

=cut

sub namespace_sql    { undef }
sub scan_key_columns { () }

sub namespace {
    my $self  = shift;
    my ($dbh) = @_;
    my $sql   = $self->namespace_sql // return undef;
    my ($ns)  = $dbh->selectrow_array("SELECT $sql");
    return $ns;
}

=pod

=over 4

=item $dialect->release_inherited($dbh)

Releases a handle inherited by a forked child, without closing the parent's
session. By default it sets C<InactiveDestroy> on the handle, and keeps the
handle until the child ends.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The inherited handle.

=back

    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        $dialect->release_inherited($dbh);    # leaves the parent's session alone
        exit 0;
    }
    waitpid($pid, 0);

    my ($still) = $dbh->selectrow_array('SELECT 1');    # the parent's handle still works

B<NOTES:>

=over 4

=item 1.

Some drivers, such as L<DBD::ODBC>, tell the server when a statement is freed, and break the parent's session with it. This is why the handle is kept.

=item 2.

A dialect that cuts the child off from the parent's socket does not need to keep the handle.

=back

=back

=cut

my @INHERITED;

sub release_inherited {
    my $self = shift;
    my ($dbh) = @_;
    $dbh->{InactiveDestroy} = 1;

    # DBD::ODBC and DBD::Firebird tell the server that a statement handle is freed, and break the parent's session with
    # it. DBD::ODBC does not do so when the process ends, so the handles are kept until then.
    push @INHERITED => $dbh;
    return;
}

=pod

=over 4

=item $bool = $dialect->supports_second_connection($dbh)

Returns true if another connection, from this process or a forked child,
reaches the same data as this handle. The default is true.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=back

    my $shared = $dialect->supports_second_connection($dbh);    # 1

B<NOTES:>

=over 4

=item 1.

When it is false, C<aside()> and C<forked()> on a handle croak, and C<maybe_aside()> and C<maybe_forked()> leave the handle as it was.

=back

=item $bool = $dialect->supports_async

Returns true if a query can run on the handle without waiting for it. The
default is false.

    my $async = $dialect->supports_async;    # 1 on PostgreSQL

B<NOTES:>

=over 4

=item 1.

If it returns true, the dialect must also provide C<async_prepare_attrs()>, C<async_ready()>, C<async_result()>, and C<cancel_async()>.

=back

=item $attrs = $dialect->async_prepare_attrs

Returns the attributes to pass to C<prepare()> for an async statement.

    my $sth = $dbh->prepare('SELECT count(*) FROM users', $dialect->async_prepare_attrs);
    $sth->execute;    # returns at once

B<NOTES:>

=over 4

=item 1.

The ORM prepares each async statement fresh and executes it once.

=back

=item $bool = $dialect->async_ready($dbh, $sth)

=item $dialect->async_result($dbh, $sth)

=item $dialect->cancel_async($dbh, $sth)

C<async_ready()> returns true once the result of the async statement has
arrived. C<async_result()> waits for the result. C<cancel_async()> cancels the
statement.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=item 2.

$sth - Required: A statement prepared with C<async_prepare_attrs()> and executed.

=back

    my $done = $dialect->async_ready($dbh, $sth);    # true once the result is in

    $dialect->async_result($dbh, $sth);              # waits for it
    my ($count) = $sth->fetchrow_array;

    my $slow = $dbh->prepare('SELECT pg_sleep(10)', $dialect->async_prepare_attrs);
    $slow->execute;
    $dialect->cancel_async($dbh, $slow);             # cancels it

=back

=cut

sub supports_second_connection { 1 }

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns a string that identifies the database scanned through this handle.
Returns undef if no other connection could see the same tables. By default it joins
the driver, the DSN, the user name, and the namespace.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=item 2.

$namespace - Required: The value returned by C<namespace()>.

=back

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

If your database has a setting that changes which tables a scan finds, name it
in C<scan_key_columns()>. Override C<scan_cache_key()> only for a value that
SQL cannot give.

B<NOTES:>

=over 4

=item 1.

The Connection keys its scan cache by it (see L<DBIx::QuickORM::Connection>).

=item 2.

If it returns undef, the scan is never cached.

=back

=back

=cut

sub scan_cache_key {
    my $self = shift;
    my ($dbh, $namespace) = @_;
    my @columns = $self->scan_key_columns;
    return $self->_scan_key($dbh, $namespace, @columns ? $dbh->selectrow_array('SELECT ' . join(', ' => @columns)) : ());
}

# Returns the key, given the values that the columns of scan_key_columns() have in this session.
sub _scan_key {
    my $self = shift;
    my ($dbh, $namespace, @session) = @_;
    return join "\0" => map { $_ // '' } $dbh->{Driver}->{Name}, $dbh->{Name}, $dbh->{Username}, $namespace, @session;
}

sub supports_async     { 0 }
sub init_session_level { }

# A dialect must provide these methods, the async ones only when it supports async queries. The base versions croak
# with the method's name.
for my $method (qw/init_session datetime_format async_prepare_attrs async_ready async_result cancel_async tables_sql fields_sql pk_sql unique_sql fk_sql/) {
    my $when = $method =~ m/async/ ? ' when it supports async queries' : '';
    no strict 'refs';
    *{$method} = sub { croak((ref($_[0]) || $_[0]) . " must provide $method(), which every dialect needs$when") };
}

# The class of a dialect given by class name (loaded when missing) or object.
sub _given_class {
    my $class   = shift;
    my ($given) = @_;
    my $dialect = blessed($given) ? ref($given) : $given;
    croak "'dialect' must be a class name or object" unless defined($dialect) && !ref($dialect) && $dialect =~ m/^\w+(?:::\w+)*\z/;
    load_class("'dialect' names the class '$dialect', which", $dialect)      unless $dialect->can('new');
    croak "'dialect' names $dialect, which is not a DBIx::QuickORM::Dialect" unless $dialect->isa('DBIx::QuickORM::Dialect');
    return $dialect;
}

# new() can take a dialect to use in place of the driver's dialect, as a class name (loaded when missing) or an
# object. Returns that dialect, built for this handle.
sub _given_dialect {
    my $class = shift;
    my ($dbh, $given) = @_;
    my $dialect = $class->_given_class($given);
    my $self    = $dialect->new((blessed($given) ? %$given : ()), $dialect->_server_facts($dbh), dbh => $dbh);
    weaken($self->{+DBH});
    return $self;
}

=pod

=over 4

=item $bool = $dialect->error_is_bytes

Returns true if the driver returns the text of a database error as UTF-8
bytes. The ORM then changes it into characters. The default is false.

    my $bytes = $dialect->error_is_bytes;    # 0 on PostgreSQL

=item $dialect->text_from_db(@values)

=item $dialect->text_to_db(@values)

C<text_from_db()> converts text in place as it is fetched. It does nothing by
default. A dialect overrides it for a driver that returns UTF-8 bytes.

C<text_to_db()> prepares text in place before it is sent. By default it calls
C<utf8::upgrade()> on each value that has characters outside ASCII, because
many drivers send a string's internal bytes. It also replaces an object that
overloads C<""> by its string. A dialect whose driver sends characters can
override it to do nothing, which saves time.

B<Arguments:>

=over 4

=item 1.

@values - Required: The text values, changed in place.

=back

A dialect for a driver that returns UTF-8 bytes converts them (a sketch):

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    sub text_from_db { shift; utf8::decode($_) for grep { defined } @_; return }

    package main;

    my @row = ("caf\xC3\xA9", undef);
    My::Dialect->new->text_from_db(@row);    # $row[0] is now "caf\x{e9}"

B<NOTES:>

=over 4

=item 1.

Callers pass only text, never values of binary fields.

=back

=back

=cut

sub text_from_db { }

# A driver that sends a string's internal bytes also misreads an object that overloads "", so its string replaces it.
sub text_to_db {
    my $self = shift;
    for (@_) {
        next unless defined $_;
        if (ref $_) {
            next unless blessed($_) && overload::Method($_, '""');
            $_ = "$_";
        }
        utf8::upgrade($_) if m/[^\x00-\x7F]/;
    }
    return;
}

# Changes the message and error text of a failed statement into characters, in place, for a driver that returns bytes.
# DBI's message holds the same bytes among other text, so they are replaced there by the decoded text.
sub _decode_error {
    my $self = shift;
    return unless $self->error_is_bytes && defined($_[1]) && !utf8::is_utf8($_[1]);
    my $bytes = $_[1];
    return unless $bytes =~ m/[^\x00-\x7F]/ && utf8::decode($_[1]);
    my $at = defined($_[0]) ? index($_[0], $bytes) : -1;
    substr($_[0], $at, length($bytes), $_[1]) if $at >= 0;
    return;
}

# Sets only the text encoding of a session, for building a schema before init_session() or without it.
sub _init_text { }

=pod

=over 4

=item @indexes = $dialect->text_columns($sth, \%fields)

Returns the indexes of the fetched columns that C<text_from_db()> converts.
By default it returns every column whose field is not binary. It returns an
empty list when the dialect does not override C<text_from_db()>.

    my @text = $dialect->text_columns($sth, $fields);
    $dialect->text_from_db(@values[@text]);

B<Arguments:>

=over 4

=item 1.

$sth - Required: The executed statement.

=item 2.

\%fields - Required: The fields selected by the query, keyed by name.

=back

=back

=cut

sub text_columns {
    my $self = shift;
    my ($sth, $fields) = @_;

    # Most dialects keep the base text_from_db(), which does nothing, so no column needs the call.
    return () if $self->can('text_from_db') == \&text_from_db;

    my $names = $sth->{NAME};
    return grep { (($fields->{$names->[$_]} // {})->{affinity} // '') ne 'binary' } 0 .. $#$names;
}

=pod

=over 4

=item $attrs = $dialect->binary_bind_attrs

Returns the attributes to pass to C<bind_param()> for a binary value,
C<< {TYPE => SQL_BLOB} >> by default.

    my $sth = $dbh->prepare('SELECT octet_length(?)');
    $sth->bind_param(1, "\x00\xFF", $dialect->binary_bind_attrs);
    $sth->execute;
    my ($length) = $sth->fetchrow_array;    # 2

=back

=cut

sub binary_bind_attrs { {TYPE => DBI::SQL_BLOB()} }

=pod

=over 4

=item $attrs = $dialect->bind_attrs(\%field)

Returns the attributes to pass to C<bind_param()> for a value going to the
field. For a field of C<binary> affinity it returns C<binary_bind_attrs()>,
otherwise undef. If the attributes depend on the value, a dialect may return a
sub instead. The ORM calls the sub with each value. The sub returns the
attributes, or undef.

B<Arguments:>

=over 4

=item 1.

\%field - Required: The field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>), or undef.

=back

    my $blob = $dialect->bind_attrs({affinity => 'binary'});    # binary_bind_attrs
    my $text = $dialect->bind_attrs({affinity => 'string'});    # undef

=back

=cut

sub bind_attrs {
    my $self = shift;
    my ($field) = @_;
    return undef unless $field && ($field->{affinity} // '') eq 'binary';
    return $self->binary_bind_attrs;
}

=pod

=over 4

=item $id = $dialect->last_insert_id($dbh, $table, $field, $sth, \%table)

Returns the value generated by the database for the field in the last insert,
or undef when the insert generated no key. The default asks the driver, and
reads a 0 as no key.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle that ran the insert.

=item 2.

$table - Required: The table name.

=item 3.

$field - Required: The generated field's name.

=item 4.

$sth - Optional: The insert's statement handle. The default ignores it. A dialect whose C<counted_write_sql()> selects the key reads the key from this handle.

=item 5.

\%table - Optional: The table's record (L<DBIx::QuickORM::Map/TABLE RECORDS>). Use it to check the field, such as C<< $table->{fields}->{$field}->{affinity} >>. The default ignores it.

=back

    $dbh->do(q{INSERT INTO users (name) VALUES ('Bob')});
    my $id = $dialect->last_insert_id($dbh, 'users', 'id');

=back

=cut

sub last_insert_id {
    my $self = shift;
    my ($dbh, $table, $field) = @_;
    return $dbh->last_insert_id(undef, undef, $table, $field) || undef;    # DBD::MariaDB gives 0 when there is no key
}

=pod

=head2 ERRORS

=over 4

=item \%kinds = $dialect->native_error_kinds

Returns a hash of native error codes mapped to error kinds. The base returns
an empty hash.

A dialect whose database reports a generic SQLSTATE maps its own codes (a
sketch):

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    my %KIND = (
        1062 => 'unique_violation',
        1213 => 'deadlock',
    );

    sub native_error_kinds { \%KIND }

    package main;

    my $kind = My::Dialect->new->error_kind(1062, 'HY000');    # 'unique_violation'

=back

=cut

my %STATE_KIND = (
    '40001' => 'serialization_failure',
    '40P01' => 'deadlock',
    '55P03' => 'lock_timeout',
    '23505' => 'unique_violation',
    '23503' => 'foreign_key_violation',
    '23001' => 'foreign_key_violation',    # ON DELETE RESTRICT, on PostgreSQL 18 and later
    '23502' => 'not_null_violation',
    '23514' => 'check_violation',
);

sub native_error_kinds { {} }

=pod

=over 4

=item $kind = $dialect->error_kind($native, $state, $errstr)

Returns the kind of a database error (see L<DBIx::QuickORM::Exception::DB>),
or undef. It looks up the native code in C<native_error_kinds()> first, then
the SQLSTATE.

B<Arguments:>

=over 4

=item 1.

$native - Required: The driver's error code, or undef.

=item 2.

$state - Required: The SQLSTATE, or undef.

=item 3.

$errstr - Optional: The error message, for dialects that read it.

=back

    eval { $dbh->do('INSERT INTO users (name) VALUES (NULL)') };
    my $kind = $dialect->error_kind($dbh->err, $dbh->state, $dbh->errstr);    # 'not_null_violation'

The SQLSTATEs that the base maps to a kind:

=for highlighter language=text

    40001  serialization_failure
    40P01  deadlock
    55P03  lock_timeout
    23505  unique_violation
    23503  foreign_key_violation
    23001  foreign_key_violation
    23502  not_null_violation
    23514  check_violation

=back

=cut

sub error_kind {
    my $self = shift;
    my ($native, $state) = @_;

    my $kind = defined($native) ? $self->native_error_kinds->{$native} : undef;
    $kind //= $STATE_KIND{$state} if defined $state;
    return $kind;
}

# For the dialects that read the kind from the text of the error. $pairs lists [$pattern, $kind], and the first pattern
# that matches decides.
sub _kind_from_text {
    my $self = shift;
    my ($errstr, $pairs) = @_;
    return undef unless defined $errstr;

    for my $pair (@$pairs) {
        return $pair->[1] if $errstr =~ $pair->[0];
    }

    return undef;
}

# {{{ Schema building

=pod

=head2 SCHEMA BUILDING

=over 4

=item @sql = $dialect->create_table_sql($name, \%spec)

=item @sql = $dialect->create_table_sql($name, \%spec, temp => $bool, foreign_keys => \@fks, pretty => $bool)

Returns the statements that create a table, each without a closing semicolon.

B<Arguments:>

=over 4

=item 1.

$name - Required: The table name.

=item 2.

\%spec - Required: A table spec returned by C<spec()> on L<DBIx::QuickORM::SchemaBuilder::Table>, with each column's C<db_type> and C<collate> resolved to a string.

=back

=over 4

=item * temp => $bool - Optional: Create a temporary table.

=item * foreign_keys => \@fks - Optional: Foreign keys to declare in the table. Each is a hashref with the keys C<columns>, C<table>, and C<their_columns>. It may also hold the optional keys listed under C<add_foreign_key_sql()>.

=item * pretty => $bool - Optional: Put each column and constraint on its own line, with the columns aligned.

=back

=for highlighter language=perl

    my @sql = $dialect->create_table_sql(
        drafts => {
            columns => [
                {
                    name    => 'id',
                    db_type => 'serial',
                },
                {
                    name     => 'title',
                    db_type  => 'text',
                    not_null => 1,
                },
                {
                    name     => 'views',
                    db_type  => 'integer',
                    not_null => 1,
                    default  => 0,
                },
                {
                    name => 'note',
                    sql  => \'text',
                },
            ],
            pk      => ['id'],
            uniques => [{columns => ['title']}],
            indexes => [{columns => ['views']}],
            checks  => [
                {
                    name => 'counted',
                    sql  => \'views >= 0',
                },
            ],
        },
        temp   => 1,
        pretty => 1,
    );

    $dbh->do($_) for @sql;

C<@sql> holds these two statements:

=for highlighter language=sql

    CREATE TEMPORARY TABLE "drafts" (
        "id"       serial,

        "title"    text                      NOT NULL,
        "views"    integer    DEFAULT '0'    NOT NULL,
        "note"     text,

        PRIMARY KEY ("id"),
        UNIQUE ("title"),
        CONSTRAINT "counted" CHECK (views >= 0)
    )

    CREATE INDEX "drafts_idx_1" ON "drafts" ("views")

B<NOTES:>

=over 4

=item 1.

A column's C<default> is a plain value, a reference to literal SQL, or an C<sql()> marker. Its C<generated> and C<check> are literal SQL in the same forms.

=item 2.

For a column given as C<sql>, the statement holds the column's name, then that SQL as is.

=item 3.

Indexes follow as C<CREATE INDEX> statements, named C<${name}_idx_N> unless given a name.

=item 4.

Croaks if given foreign keys for a temporary table. The references of a temporary table exist only as links in the map.

=item 5.

When tables reference each other, add their keys afterward with C<add_foreign_key_sql()>. SQLite cannot add a key to an existing table, but it accepts a key to a table that does not exist yet, so pass the keys as C<foreign_keys> there. DuckDB supports neither, so such tables cannot be built there.

=item 6.

A spec's C<table_options> is a list of C<< {dialect => $sql} >> hashes, built by C<table_options()> on L<DBIx::QuickORM::SchemaBuilder::Table>. For each one, the SQL for this dialect is added after the closing parenthesis.

=back

=back

=cut

sub create_table_sql {
    my $self = shift;
    my ($name, $spec, %opts) = @_;
    my $temp = $opts{temp} ? 1 : 0;
    my $fks  = $opts{foreign_keys} // [];
    $self->_refuse_temp                                                                        if $temp;
    croak "A temporary table writes no foreign keys. Its references are links in the map only" if $temp && @$fks;

    my $q      = $self->quote_identifier($name);
    my %inline = map { $_ => 1 } $self->inline_pk($spec);
    my @constraints;
    push @constraints => 'PRIMARY KEY (' . join(', ' => map { $self->quote_identifier($_) } @{$spec->{pk}}) . ')' if $spec->{pk} && !%inline;
    push @constraints => map {
        $self->_constraint_sql($_->{name}, 'UNIQUE (' . join(', ' => map { $self->quote_identifier($_) } @{$_->{columns}}) . ')')
    } @{$spec->{uniques} // []};
    push @constraints => map { $self->_constraint_sql($_->{name}, 'CHECK (' . $self->_literal_sql($_->{sql}) . ')') } @{$spec->{checks} // []};
    push @constraints => map { $self->foreign_key_sql($_) } @$fks;

    my @indexes = $self->index_sql($name, [$self->_dialect_indexes($name, $spec, $temp)]);
    push @constraints => @{shift @indexes} if ref($indexes[0]);

    my $create = $temp ? 'CREATE TEMPORARY TABLE' : 'CREATE TABLE';
    my $body =
          $opts{pretty}
        ? $self->_pretty_table_body($name, $spec, \%inline, \@constraints)
        : "(" . join(', ' => (map { $self->_column_sql($name, $_, \%inline) } @{$spec->{columns}}), @constraints) . ")";
    return ($self->sequence_sql($name, $spec, $temp), "$create $q $body" . $self->_table_options_sql($spec), @indexes);
}

sub _table_options_sql {
    my $self   = shift;
    my ($spec) = @_;
    my @sql    = grep { length } map {
        my (undef, $sql) = $self->pick_entry($_);
        defined($sql) ? (ref($sql) ? $$sql : $sql) =~ s/^\s+|\s*;?\s*\z//gr : ();
    } @{$spec->{table_options} // []};
    return @sql ? ' ' . join(' ' => @sql) : '';
}

=pod

=over 4

=item $sql = $dialect->foreign_key_sql(\%fk)

=item $sql = $dialect->add_foreign_key_sql($table, \%fk)

C<foreign_key_sql()> returns a C<FOREIGN KEY> constraint.
C<add_foreign_key_sql()> returns the C<ALTER TABLE> statement that adds the
constraint to an existing table.

B<Arguments:>

=over 4

=item 1.

$table - Required for C<add_foreign_key_sql()> only: The table to add the key to.

=item 2.

\%fk - Required: C<< {columns => [...], table => $other, their_columns => [...]} >>, optionally with C<name>, C<on_delete>, and C<on_update>.

=back

=for highlighter language=perl

    my $fk = {
        columns       => ['user_id'],
        table         => 'users',
        their_columns => ['id'],
        on_delete     => 'cascade',
    };

    my $inline = $dialect->foreign_key_sql($fk);
    # FOREIGN KEY ("user_id") REFERENCES "users" ("id") ON DELETE CASCADE

    my $later = $dialect->add_foreign_key_sql(posts => {%$fk, name => 'post_author'});
    # ALTER TABLE "posts" ADD CONSTRAINT "post_author" FOREIGN KEY ("user_id") ...

B<NOTES:>

=over 4

=item 1.

C<on_delete> and C<on_update> each take C<cascade>, C<set null>, C<set default>, C<restrict>, or C<no action>, in upper or lower case.

=back

=item $sql = $dialect->fk_action_sql($action)

Returns a foreign key action as SQL. The actions are C<cascade>, C<set null>, C<set default>, C<restrict>, and C<no action>, in upper or lower case. Croaks for any other value. A subclass may return an empty string, and C<foreign_key_sql()> then leaves the clause out.

B<Arguments:>

=over 4

=item 1.

$action - Required: An action, such as C<set null>.

=back

    my $action = $dialect->fk_action_sql('set null');    # SET NULL

=item @sql = $dialect->index_sql($table, \@indexes)

Returns the statements that create a table's indexes. If the database declares
indexes inside C<CREATE TABLE>, the first value is instead an arrayref of
clauses. C<create_table_sql()> puts them in the table body. The MySQL dialect
returns such an arrayref.

    my @sql = $dialect->index_sql(posts => [{columns => ['views']}]);
    # CREATE INDEX "posts_idx_1" ON "posts" ("views")

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\@indexes - Required: The indexes, each a hashref with C<columns> and optionally C<name>, C<unique>, and C<using>. An index given as literal SQL has the key C<sql> instead, which holds the whole statement.

=back

=item \%parts = $dialect->column_parts($table, \%column, \%inline)

Returns the pieces of a column's definition in C<CREATE TABLE>.
C<create_table_sql()> joins them in the order below. A dialect overrides this
method to move or change a piece.

    my $parts = $dialect->column_parts(
        'posts',
        {
            name     => 'views',
            db_type  => 'integer',
            not_null => 1,
            default  => 0,
        },
        {},
    );
    # {name => '"views"', type => 'integer', value => ["DEFAULT '0'"], null => 'NOT NULL', rest => []}

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%column - Required: A column of the table spec, with C<db_type> resolved to a string.

=item 3.

\%inline - Required: The columns from C<inline_pk()>, each mapped to 1.

=back

B<The pieces:>

=over 4

=item * name - The quoted column name.

=item * type - The column type, with its collation.

=item * value - An arrayref of C<PRIMARY KEY>, identity, generated, and default clauses.

=item * null - C<NOT NULL>, or an empty string.

=item * rest - An arrayref of the C<UNIQUE> and C<CHECK> clauses.

=back

=item $sql = $dialect->default_sql(\%column)

Returns the value of a column's C<DEFAULT> clause: a quoted literal for a plain
value, or literal SQL as given.

    my $zero = $dialect->default_sql({default => 0});          # '0', with the quotes
    my $now  = $dialect->default_sql({default => \'NOW()'});    # NOW()

B<Arguments:>

=over 4

=item 1.

\%column - Required: A column of the table spec that has a C<default>.

=back

=item @sql = $dialect->sequence_sql($table, \%spec, $temp)

Returns the statements to run before C<CREATE TABLE>, such as the sequences that
DuckDB needs for identity columns. By default there are none.

    my @sql = $dialect->sequence_sql('posts', {columns => []}, 0);    # ()

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%spec - Required: The table spec.

=item 3.

$temp - Optional: True for a temporary table.

=back

=item @columns = $dialect->inline_pk(\%spec)

Returns the primary key column when the database needs C<PRIMARY KEY> inside the
column's own definition. By default the list is empty, and the key is a
constraint of the table. SQLite returns the key column when it is a single
C<integer> identity column.

    my @columns = $dialect->inline_pk({pk => ['id'], columns => []});    # ()

=item @columns = $dialect->fills_after_insert(\%spec)

Returns the columns that the database fills after the insert, such as with a
trigger, too late for C<RETURNING> to report them. By default the list is
empty.

    my @columns = $dialect->fills_after_insert({columns => []});    # ()

=item \%map = $dialect->db_type_map

Returns a hashref that lists the column types of the database, and the column
type to use for each common name. It may differ between server versions. In the
base class both sections are empty. The ORM reads the map through
C<type_info()>, which includes the entries that other modules added
(L<DBIx::QuickORM::Role::TypeInfo>).

    package My::Dialect::Compact;
    use parent 'DBIx::QuickORM::Dialect::PostgreSQL';

    sub db_type_map {
        my $self = shift;
        my $map  = $self->SUPER::db_type_map;
        $map->{common_map}->{json} = 'json';    # PostgreSQL's own map has 'jsonb'
        return $map;
    }

The map has two sections:

=over 4

=item * db_types - A hashref of column types to facts about each. See below.

=item * common_map - A hashref of common names, such as C<json> (always lower case), to the column type that this database normally uses for each. See L<DBIx::QuickORM::Manual::Dialects/"COLUMN TYPES">.

=back

The names in C<db_types> are in the form that C<base_type()> returns. The
facts describe what the database does, not what the column type is good for.
If a fact does not apply, it is left out:

=over 4

=item * category - One of C<string>, C<integer>, C<decimal>, C<float>, C<boolean>, C<bit>, C<binary>, C<time>, C<interval>, C<json>, C<uuid>, C<xml>, C<network>, C<geometry>, C<range>, C<search>, C<enum>, C<vector>, C<container> or C<other>.

=item * affinity - The sort of data in the column: C<string>, C<numeric>, C<binary>, or C<boolean>. See C<affinity()>.

=item * args - An arrayref of the arguments that it takes, in order: C<size>, C<precision>, C<scale>, C<fraction> (the digits of a second), C<values>, C<bytes> (a size written with C<BYTE> after it), C<fields> or C<subtype>.

=item * needs - The number of arguments that must be written. The default is 0. Set it too for a column type that can be written without a size but should not be, such as C<CHAR> on most databases. Without a size, such a type holds a single character or bit, or becomes another type.

=item * max_size - The largest value of the first argument.

=item * inexact - True for a C<decimal> column type whose values may come back changed, because the database or its driver uses floating point numbers. Do not store money in such a column.

=item * no_key - True if a whole column of this type cannot be a primary key.

=item * bits - The size of an integer or a float, in bits.

=item * unsigned - True if an integer column type has no negative values.

=item * unicode - 0 if the column type cannot hold every character.

=item * time - For dates and times, one of:

=over 4

=item * C<date>

=item * C<time>

=item * C<timestamp> - A wall clock time with no zone.

=item * C<timestamptz> - An instant, read and written with an offset.

=item * C<timestamptz_local> - An instant, read and written as a wall clock time in the session's time zone, with no offset.

=back

=item * alias_of - The column type that this is another name for. An alias has no other facts. The column type it names must not be an alias itself.

=back

=item \%facts = $dialect->type_facts($type)

Returns the facts about a column type, or undef if the dialect does not list it.
For an alias, these are the facts about the column type that it names.

    my $facts = $dialect->type_facts('varchar');
    my $sort  = $facts->{category};    # 'string'

B<Arguments:>

=over 4

=item 1.

$type - Required: A column type in the form that C<base_type()> returns.

=back

=item $value = $dialect->pick_value($value)

=item $value = $dialect->pick_value(\%by_dialect)

Returns a plain value as given. For a hashref of values by dialect key, it
tries the keys from C<db_type_keys()> in order, and returns the first defined
value. Returns undef if no value is defined.

B<Arguments:>

=over 4

=item 1.

$value or \%by_dialect - Required: A plain value, or a hashref of values by dialect key (see L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>).

=back

    my $plain = $dialect->pick_value('text');    # 'text'

    my $json = $dialect->pick_value({
        postgresql => 'jsonb',
        any_mysql  => 'json',
        any        => 'text',
    });    # 'jsonb' on PostgreSQL, 'json' on MySQL and MariaDB, 'text' elsewhere

=item ($found, $value) = $dialect->pick_entry(\%by_dialect)

Returns a true C<$found> and the value of the first key from
C<db_type_keys()> that exists in the hash, even if the value is undef. Returns
an empty list if no such entry exists.

B<Arguments:>

=over 4

=item 1.

\%by_dialect - Required: Values by dialect key, where undef means "not on this database".

=back

    my %by_dialect = (
        postgresql => undef,
        any        => 'CREATE INDEX posts_views ON posts (views)',
    );

    my ($found, $sql) = $dialect->pick_entry(\%by_dialect);    # (1, undef): skip it on PostgreSQL
    my @none = $dialect->pick_entry({sqlite => 'VACUUM'});      # (): no entry for PostgreSQL

=item $sql = $dialect->setting_sql($name, $value)

Returns the statement that changes a session setting, C<SET $name = $value>.
A number is written as is, and any other value is quoted.

B<Arguments:>

=over 4

=item 1.

$name - Required: The setting.

=item 2.

$value - Required: Its value.

=back

    my $timeout = $dialect->setting_sql(statement_timeout => 5000);    # SET statement_timeout = 5000
    my $path    = $dialect->setting_sql(search_path => 'app');         # SET search_path = 'app'

=item @sql = $dialect->extension_sql($name)

Returns the statements that add an extension. The base croaks.

B<Arguments:>

=over 4

=item 1.

$name - Required: The extension.

=back

    my @sql = $dialect->extension_sql('citext');    # ('CREATE EXTENSION IF NOT EXISTS "citext"')

=item @sql = $dialect->create_enum_sql($name, \@values)

Returns the statements that create an enum type, C<CREATE TYPE ... AS ENUM>
by default.

B<Arguments:>

=over 4

=item 1.

$name - Required: The enum's name.

=item 2.

\@values - Required: Its values.

=back

    my @sql = $dialect->create_enum_sql(mood => ['happy', 'sad']);
    # CREATE TYPE "mood" AS ENUM ('happy', 'sad')

B<NOTES:>

=over 4

=item 1.

If the dialect writes enums into the column definition, C<create_enum_sql()> returns an empty list.

=back

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values)

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values, temp => $bool)

Returns the type for a column of the enum, and a check expression. The check
is undef when the column type already allows only the enum's values.

B<Arguments:>

=over 4

=item 1.

$column - Required: The column's name.

=item 2.

$enum - Required: The enum's name.

=item 3.

\@values - Required: Its values.

=back

=over 4

=item * temp => $bool - Optional: The column is in a temporary table.

=back

    # the column 'status' of the enum type 'post_status'
    my ($type, $check) = $dialect->enum_column('status', 'post_status', ['draft', 'live']);
    # '"post_status"' and undef

    my ($temp_type, $temp_check) = $dialect->enum_column('status', 'post_status', ['draft', 'live'], temp => 1);
    # 'text' and q{"status" IN ('draft', 'live')}

B<NOTES:>

=over 4

=item 1.

By default a column in a temporary table gets C<text> and a check, since a type created for it would outlive the table.

=back

=item $field = $dialect->rowid_alias(\%spec)

Returns the column of a table spec that the database fills as its row id, or
undef. The base always returns undef.

B<Arguments:>

=over 4

=item 1.

\%spec - Required: A table spec.

=back

    my $rowid = $dialect->rowid_alias({
        pk      => ['id'],
        columns => [
            {
                name    => 'id',
                db_type => 'integer',
            },
        ],
    });    # undef

=item $sql = $dialect->collate_sql($collation)

Returns C<COLLATE> followed by the collation's name.

B<Arguments:>

=over 4

=item 1.

$collation - Required: The collation's name.

=back

    my $sql = $dialect->collate_sql('C');    # COLLATE "C" on PostgreSQL, which quotes the name

=item $sql = $dialect->quote_literal($value)

Returns C<$value> as an SQL string literal, or C<NULL> for undef. By default
it doubles single quotes.

B<Arguments:>

=over 4

=item 1.

$value - Required: A string, or undef.

=back

    my $text = $dialect->quote_literal("it's");    # 'it''s'
    my $null = $dialect->quote_literal(undef);     # NULL

=back

=cut

my %FK_ACTION = map { $_ => 1 } ('cascade', 'set null', 'set default', 'restrict', 'no action');

sub foreign_key_sql {
    my $self = shift;
    my ($fk) = @_;
    my $q    = sub {
        join ', ' => map { $self->quote_identifier($_) } @_;
    };
    my $sql = "FOREIGN KEY (" . $q->(@{$fk->{columns}}) . ") REFERENCES " . $self->quote_identifier($fk->{table}) . " (" . $q->(@{$fk->{their_columns}}) . ")";
    # An empty action is the database's default, so the clause is left out.
    for my $on (['DELETE', $fk->{on_delete}], ['UPDATE', $fk->{on_update}]) {
        my $action = defined($on->[1]) ? $self->fk_action_sql($on->[1]) : '';
        $sql .= " ON $on->[0] $action" if length $action;
    }
    return $self->_constraint_sql($fk->{name}, $sql);
}

sub add_foreign_key_sql {
    my $self = shift;
    my ($table, $fk) = @_;
    return "ALTER TABLE " . $self->quote_identifier($table) . " ADD " . $self->foreign_key_sql($fk);
}

sub fk_action_sql {
    my $self     = shift;
    my ($action) = @_;
    my $want     = lc($action // '');
    croak "'$want' is not a foreign key action. Use one of: " . join(', ' => map { "'$_'" } sort keys %FK_ACTION) unless $FK_ACTION{$want};
    return uc $want;
}

sub collate_sql { "COLLATE $_[1]" }

sub setting_sql {
    my $self = shift;
    my ($name, $value) = @_;
    return "SET $name = " . $self->_setting_value($value);
}

sub _setting_value { defined($_[1]) && $_[1] =~ m/^-?[0-9]+(?:\.[0-9]+)?\z/ ? $_[1] : $_[0]->quote_literal($_[1]) }

sub extension_sql { croak "The " . $_[0]->name . " dialect has no extensions" }

sub create_enum_sql {
    my $self = shift;
    my ($name, $values) = @_;
    return "CREATE TYPE " . $self->quote_identifier($name) . " AS ENUM (" . join(', ' => map { $self->quote_literal($_) } @$values) . ")";
}

sub enum_column {
    my $self = shift;
    my ($column, $enum, $values, %opts) = @_;
    return ('text',                         $self->_enum_check($column, $values)) if $opts{temp};
    return ($self->quote_identifier($enum), undef);
}

sub _enum_check {
    my $self = shift;
    my ($column, $values) = @_;
    return $self->quote_identifier($column) . ' IN (' . join(', ' => map { $self->quote_literal($_) } @$values) . ')';
}

sub rowid_alias { undef }

# The columns of a table spec that the database fills after the insert, such as by a trigger. None by default.
sub fills_after_insert { () }

sub db_type_map { {db_types => {}, common_map => {}} }

# DBIx::QuickORM::Role::TypeInfo calls these two methods. _type_info_shape() returns the sections of the type map.
# _type_info_classes() returns the classes whose additions apply, the nearest first.
sub _type_info_shape   { {db_types => 'HASH', common_map => 'HASH'} }
sub _type_info_classes { @{mro::get_linear_isa(ref($_[0]) || $_[0])} }

with 'DBIx::QuickORM::Role::TypeInfo';

sub type_facts {
    my $self   = shift;
    my ($type) = @_;
    my $types  = $self->type_info->{db_types};
    my $facts  = $types->{$type // ''} or return undef;
    return defined($facts->{alias_of}) ? $types->{$facts->{alias_of}} : $facts;
}

sub pick_value {
    my $self = shift;
    my ($value) = @_;
    return $value unless ref($value) eq 'HASH';
    defined($value->{$_}) and return $value->{$_} for $self->db_type_keys;
    return undef;
}

sub pick_entry {
    my $self = shift;
    my ($hash) = @_;
    exists($hash->{$_}) and return (1, $hash->{$_}) for $self->db_type_keys;
    return;
}

sub quote_literal { defined($_[1]) ? "'" . ($_[1] =~ s/'/''/gr) . "'" : 'NULL' }

=pod

=over 4

=item $sql = $dialect->create_view_sql($name, $select_sql)

=item $sql = $dialect->create_view_sql($name, $select_sql, temp => 1)

Returns C<CREATE VIEW>, or C<CREATE TEMPORARY VIEW> with C<< temp => 1 >>.

B<Arguments:>

=over 4

=item 1.

$name - Required: The view's name.

=item 2.

$select_sql - Required: The view's query.

=back

=over 4

=item * temp => 1 - Optional: Create a temporary view. Croaks unless C<supports_temp_views()> is true.

=back

    my $view = $dialect->create_view_sql(popular => 'SELECT * FROM posts WHERE views > 10');
    # CREATE VIEW "popular" AS SELECT * FROM posts WHERE views > 10

    my $temp = $dialect->create_view_sql(
        recent => 'SELECT * FROM posts ORDER BY id DESC LIMIT 10',
        temp   => 1,
    );
    $dbh->do($temp);

=item $sql = $dialect->create_table_as_sql($name, $select_sql, temp => 1)

=item $sql = $dialect->insert_select_sql($name, $select_sql, \@columns)

C<create_table_as_sql()> returns C<CREATE TEMPORARY TABLE ... AS> the query.
C<insert_select_sql()> returns the C<INSERT INTO> that fills the table from
the query.

B<Arguments:>

=over 4

=item 1.

$name - Required: The table's name.

=item 2.

$select_sql - Required: The query, placeholders and all.

=item 3.

\@columns - Optional, C<insert_select_sql()> only: The columns to insert into.

=back

=over 4

=item * temp => 1 - Required: C<create_table_as_sql()> croaks without it.

=back

    my $create = $dialect->create_table_as_sql(
        busy => 'SELECT id, title FROM posts WHERE views > ?',
        temp => 1,
    );
    $dbh->do($create, undef, 100);

    my $add = $dialect->insert_select_sql('busy', 'SELECT id, title FROM posts WHERE user_id = ?', ['id', 'title']);
    $dbh->do($add, undef, 1);

=item @sql = $dialect->drop_sql($name, $kind, \%spec, temp => 1)

Returns the statements that drop a temporary table or view. By default it
returns one C<DROP>.

B<Arguments:>

=over 4

=item 1.

$name - Required: The table or view.

=item 2.

$kind - Required: C<table> or C<view>.

=item 3.

\%spec - Required: The table's spec when a builder made it, or undef.

=back

=over 4

=item * temp => 1 - Required: Croaks without it.

=back

    my @table = $dialect->drop_sql('busy', 'table', undef, temp => 1);    # ('DROP TABLE "busy"')
    my @view  = $dialect->drop_sql('recent', 'view', undef, temp => 1);   # ('DROP VIEW "recent"')

B<NOTES:>

=over 4

=item 1.

The statements do not qualify the name. Run them on the handle that created the temporary objects, so no permanent table of the same name is dropped.

=back

=back

=cut

sub create_table_as_sql {
    my $self = shift;
    my ($name, $select, %opts) = @_;
    $self->_only_temp(create_table_as_sql => %opts);
    return "CREATE TEMPORARY TABLE " . $self->quote_identifier($name) . " AS $select";
}

sub insert_select_sql {
    my $self = shift;
    my ($name, $select, $columns) = @_;
    my $list = $columns ? ' (' . join(', ' => map { $self->quote_identifier($_) } @$columns) . ')' : '';
    return "INSERT INTO " . $self->quote_identifier($name) . "$list $select";
}

sub create_view_sql {
    my $self = shift;
    my ($name, $select, %opts) = @_;
    return "CREATE VIEW " . $self->quote_identifier($name) . " AS $select" unless $opts{temp};
    croak "The " . $self->name . " dialect has no temporary views"         unless $self->supports_temp_views;
    return "CREATE TEMPORARY VIEW " . $self->quote_identifier($name) . " AS $select";
}

sub drop_sql {
    my $self = shift;
    my ($name, $kind, $spec, %opts) = @_;
    $self->_only_temp(drop_sql => %opts);
    return "DROP " . uc($kind) . " " . $self->quote_identifier($name);
}

=pod

=over 4

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns C<$bytes> as a literal for a view's SQL. The base croaks.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=item 2.

$bytes - Required: The bytes.

=back

    my $literal = $dialect->quote_binary($dbh, "\xDE\xAD");    # '\xdead'::bytea
    my ($bytes) = $dbh->selectrow_array("SELECT $literal");    # "\xDE\xAD"

=back

=cut

sub quote_binary {
    my $self = shift;
    croak "The " . $self->name . " dialect cannot write a binary value into SQL";
}

=pod

=over 4

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns the clause that makes a column an identity, or undef if declaring
the column is enough. The base croaks.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table's name.

=item 2.

\%field - Required: The column, from the table spec.

=item 3.

$inline_pk - Required: True when the column declares the primary key itself.

=back

    my $field = {
        name     => 'id',
        db_type  => 'integer',
        identity => 1,
    };

    my $pg = DBIx::QuickORM::Dialect->for_name('postgresql');
    my $pg_sql = $pg->identity_sql('posts', $field, 0);          # GENERATED BY DEFAULT AS IDENTITY

    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my $mysql_sql = $mysql->identity_sql('posts', $field, 0);    # AUTO_INCREMENT

=item $sql = $dialect->generated_sql($expression)

Returns the clause that makes a column generated from C<$expression>,
C<GENERATED ALWAYS AS ($expression) STORED> by default.

B<Arguments:>

=over 4

=item 1.

$expression - Required: The expression, as SQL.

=back

    my $sql = DBIx::QuickORM::Dialect->generated_sql('views * 2');    # GENERATED ALWAYS AS (views * 2) STORED

=item $sql = $dialect->index_using_sql($type)

Returns the C<USING> clause for the C<using> option of an index. The
base croaks.

B<Arguments:>

=over 4

=item 1.

$type - Required: An index type, or a reference to SQL written after C<USING> in place of the column list.

=back

    my $gin = $dialect->index_using_sql('gin');    # USING gin

    # A reference is SQL written after USING, in place of the column list
    my @sql = $dialect->create_table_sql(
        docs => {
            columns => [
                {
                    name    => 'body',
                    db_type => 'text',
                },
            ],
            indexes => [{using => \"gin (to_tsvector('english', body))"}],
        },
        temp => 1,
    );
    # $sql[1]: CREATE INDEX "docs_idx_1" ON "docs" USING gin (to_tsvector('english', body))

=back

=cut

sub identity_sql {
    my $self = shift;
    croak "The " . $self->name . " dialect cannot make an identity column in a temporary table";
}

sub generated_sql { "GENERATED ALWAYS AS ($_[1]) STORED" }

sub index_using_sql {
    my $self = shift;
    croak "The " . $self->name . " dialect has no index types, so add_index() cannot take 'using'";
}

# }}} Schema building

=pod

=head2 SCANNING

=over 4

=item \%tables = $dialect->scan($dbh)

=item \%tables = $dialect->scan($dbh, $temp)

Scans the tables and views of the connection's namespace. Returns a hashref of
their names to their records. L<DBIx::QuickORM::Map/TABLE RECORDS> lists the
keys of a record.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=item 2.

$temp - Optional: The name of a temporary table or view to scan instead.

=back

    my $tables = $dialect->scan($dbh);
    my $posts  = $tables->{posts};

C<$tables> holds this, with only some fields shown:

    {
        posts => {
            fields => {
                id => {
                    table    => 'posts',
                    name     => 'id',
                    db_type  => 'integer',
                    type     => 'integer',
                    affinity => 'numeric',
                    db_fills => 1,    # the database fills it
                },
                title => {
                    table    => 'posts',
                    name     => 'title',
                    db_type  => 'text',
                    type     => 'text',
                    affinity => 'string',
                },
            },
            pk     => ['id'],    # in key order, or undef if there is no key
            unique => [],        # the primary key is not repeated
            fk     => {users => [{user_id => 'id'}]},
        },
        users => {
            fields => {
                email => {
                    table    => 'users',
                    name     => 'email',
                    db_type  => 'character varying(255)',
                    type     => 'character varying',
                    size     => 255,
                    affinity => 'string',
                },
            },
            pk     => ['id'],
            unique => [['email'], ['uuid']],
            fk     => {},
        },
    }

B<NOTES:>

=over 4

=item 1.

The fields of a view never have C<db_fills>, C<db_refuses_value>, C<db_fills_after_insert>, or C<auto_increment>.

=item 2.

Temporary tables, system tables, and partial or expression unique indexes are left out. If C<unique_sql()> returns a key with an undef field, the key is left out, and the table's record has C<unlisted_unique> set to 1.

=back

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

These return the queries run by C<scan()>, one for each kind of metadata. A
dialect must define them, unless it has its own C<scan()>. The versions in
this class croak.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=item 2.

$temp - Required: The name of a temporary table or view to scan instead, or undef.

=back

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, undef));    # [['posts', 'id'], ['users', 'id']]

The queries and the rows they return:

=over 4

=item * C<tables_sql()> - C<(table, kind)>. The kind is undef for a table, otherwise C<view>, C<materialized>, or C<partition> (a partition of another table). A dialect may add a third column, the C<triggers> of the table's record.

=item * C<fields_sql()> - C<(table, field, db_type, base_db_type, db_fills, db_refuses_value)>. A dialect may add C<db_fills_after_insert> and C<identity> at the end. The columns from C<db_type> on are the arguments of C<field_facts()>.

=item * C<pk_sql()> - C<(table, field)> in key order.

=item * C<unique_sql()> - C<(table, key, field)>. The field is undef for a key that does not cover whole fields.

=item * C<fk_sql()> - C<(table, key, field, other_table, other_field)> in key order. The other field is undef for a key on the other table's primary key.

=back

=back

=cut

sub scan {
    my $self = shift;
    my ($dbh, $temp) = @_;
    $self->_refuse_temp if defined $temp;

    my %tables;
    for my $row (@{$self->_rows($dbh, $self->tables_sql($dbh, $temp))}) {
        my ($name, $kind, $triggers) = @$row;
        my $t = $tables{$name} = {fields => {}, pk => undef, unique => [], fk => {}};
        $t->{triggers} = $triggers if $triggers;
        next unless $kind;
        $t->{partition}    = 1 if $kind eq 'partition';
        $t->{view}         = 1 if $kind ne 'partition';
        $t->{materialized} = 1 if $kind eq 'materialized';
    }

    my %facts;    # by type, since many fields share one
    for my $row (@{$self->_rows($dbh, $self->fields_sql($dbh, $temp))}) {
        my ($table, $field, @types) = @$row;
        my $t     = $tables{$table} or next;
        my $facts = $facts{join "\0" => map { $_ // "\1" } @types} //= $self->field_facts(@types);
        my $f     = $t->{fields}->{$field} = {%$facts, table => $table, name => $field};
        # a base table's default shows through a view
        delete @{$f}{qw/db_fills db_refuses_value db_fills_after_insert auto_increment/} if $t->{view};
    }

    for my $row (@{$self->_rows($dbh, $self->pk_sql($dbh, $temp))}) {
        my ($table, $field) = @$row;
        my $t = $tables{$table} or next;
        push @{$t->{pk} //= []} => $field;
    }

    $self->_add_unique(\%tables, $self->_keys_by_table($self->_rows($dbh, $self->unique_sql($dbh, $temp))));
    $self->_add_fks(\%tables, $self->_keys_by_table($self->_rows($dbh, $self->fk_sql($dbh, $temp))));

    return \%tables;
}

=pod

=over 4

=item \%table = $dialect->scan_temp($dbh, $name)

Returns the record of the temporary table or view C<$name>, with C<temp> set
to 1 (L<DBIx::QuickORM::Map/TABLE RECORDS>). Returns undef if the session has
no temporary table or view with that name. By default it calls C<scan()> with
C<$name>.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle that created it.

=item 2.

$name - Required: Its name.

=back

    $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

    my $scratch = $dialect->scan_temp($dbh, 'scratch');    # its record, with temp => 1
    my $none    = $dialect->scan_temp($dbh, 'missing');    # undef

=back

=cut

sub scan_temp {
    my $self = shift;
    my ($dbh, $name) = @_;
    my $t = $self->scan($dbh, $name)->{$name} or return undef;
    $t->{temp} = 1;
    return $t;
}

=pod

=over 4

=item \%field = $dialect->field_facts($db_type)

=item \%field = $dialect->field_facts($db_type, $base_db_type, $db_fills, $db_refuses_value, $db_fills_after_insert, $identity)

Returns the map's facts about a field, built from a scan row.

B<Arguments:>

=over 4

=item 1.

$db_type - Required: The field's type as the database names it.

=item 2.

$base_db_type - Optional: For a user-defined type, such as a domain, the type that it is based on.

=item 3.

$db_fills - Optional: True when the database fills the field when an insert leaves it out.

=item 4.

$db_refuses_value - Optional: True when the database rejects an explicit value for it.

=item 5.

$db_fills_after_insert - Optional: True when the database fills the field after the insert, too late for C<RETURNING> to report it.

=item 6.

$identity - Optional: True for an identity column, such as an C<AUTO_INCREMENT> column on MySQL. The version in this class ignores it. On MySQL and MariaDB it is stored as C<auto_increment>, and on SQL Server it sets C<db_refuses_value>.

=back

    my $title = $dialect->field_facts('character varying(255)');
    # type 'character varying', size 255, affinity 'string'

    my $id = $dialect->field_facts('integer', undef, 1);
    # type 'integer', affinity 'numeric', db_fills 1

    my $quantity = $dialect->field_facts('quantity', 'integer');
    # a domain over integer: type 'quantity', affinity 'numeric' from its base type

The facts:

=over 4

=item * C<db_type> - The type as given.

=item * C<type> - The lowercased base name, without sizes, array markers, C<unsigned>, or C<zerofill>.

=item * C<size> - The leading number inside the first parentheses, when a number is there.

=item * C<time> - The C<time> fact (see C<db_type_map()>) of C<$base_db_type>, or of C<$db_type> when no base type is given. It is absent if the column type does not have that fact.

=item * C<affinity> - The result of C<affinity()> for C<$base_db_type>, or for C<$db_type> when no base type is given.

=item * C<db_fills>, C<db_refuses_value>, C<db_fills_after_insert> - 1 when given true, and absent otherwise.

=back

=back

=cut

sub field_facts {
    my $self = shift;
    my ($db_type, $base, $fills, $refuses, $after) = @_;

    my ($type, $size) = $self->base_type($db_type);
    my $holds = defined($base) ? $base : $db_type;
    my $time  = $self->_time_fact($holds);
    my %field = (db_type => $db_type, type => $type, affinity => $self->affinity($holds));
    $field{size}                  = $size if defined $size;
    $field{time}                  = $time if defined $time;
    $field{db_fills}              = 1     if $fills;
    $field{db_refuses_value}      = 1     if $refuses;
    $field{db_fills_after_insert} = 1     if $after;

    return \%field;
}

# The time fact of column types that a dialect does not list.
my %TIME = (
    'date'                           => 'date',
    'datetime'                       => 'timestamp',
    'timestamp'                      => 'timestamp',
    'timestamp without time zone'    => 'timestamp',
    'timestamptz'                    => 'timestamptz',
    'timestamp with time zone'       => 'timestamptz',
    'timestamp with local time zone' => 'timestamptz_local',
);

# The time fact of a column type, or undef.
sub _time_fact {
    my $self   = shift;
    my ($type) = $self->base_type($_[0]);
    my $facts  = $self->type_facts($type);
    return $facts ? $facts->{time} : $TIME{$type};
}

# The affinity of column types that a dialect does not list.
my %AFFINITY = (
    (map { $_ => 'string' } qw/bit char character string text bpchar clob nchar nvarchar enum set json jsonb money uuid xml citext name/),
    (map { $_ => 'string' } 'character varying', 'national character', 'national character varying'),
    (map { $_ => 'string' } qw/date datetime interval time timestamp timestamptz timetz year/),
    (map { $_ => 'string' } 'time with time zone', 'time without time zone', 'timestamp with time zone', 'timestamp without time zone'),
    (map { $_ => 'binary' } qw/binary blob bytea/),
    (map { $_ => 'numeric' } qw/dec decimal double float float4 float8 hugeint int int2 int4 int8 integer tinyint smallint mediumint bigint number numeric real serial serial4 serial8 uhugeint/),
    (map { $_ => 'numeric' } 'double precision'),
    (map { $_ => 'boolean' } qw/bool boolean/),
);

=pod

=over 4

=item ($type, $size) = $dialect->base_type($db_type)

Returns the C<type> and C<size> described under C<field_facts()>. The size is
undef when the type has none. A dialect whose type names need other handling
overrides this method.

    my ($type, $size) = $dialect->base_type('character varying(255)');    # ('character varying', 255)

B<Arguments:>

=over 4

=item 1.

$db_type - Required: A type as the database names it.

=back

=item $affinity = $dialect->affinity($db_type)

Returns the type's affinity, which is the sort of data in a column of that
type: C<string>, C<numeric>, C<binary>, or C<boolean>. The ORM sends and reads
C<binary> values as bytes. The other affinities do not change a value.

B<Arguments:>

=over 4

=item 1.

$db_type - Required: A type as the database names it.

=back

    my $string  = $dialect->affinity('varchar(20)');    # 'string'
    my $numeric = $dialect->affinity('bigint');         # 'numeric'
    my $binary  = $dialect->affinity('bytea');          # 'binary'
    my $unknown = $dialect->affinity('point');          # 'string'

B<NOTES:>

=over 4

=item 1.

Dates, times, JSON, UUIDs, and any type that the dialect does not list are C<string>.

=item 2.

C<bit> is C<string>, because PostgreSQL's bit strings and MySQL's raw bytes do not compare as numbers.

=item 3.

The ORM never does arithmetic on a C<numeric> value, and never converts it to a Perl number.

=item 4.

Under C<autotype>, a type takes a field by its name only if the affinity fits. A C<numeric> column named C<uuid_count> is not a UUID.

=back

=back

=cut

sub affinity {
    my $self = shift;
    my ($db_type) = @_;
    return $self->_known_affinity($db_type) // 'string';
}

# A dialect that can choose and read its facts in one query overrides this.
sub _dialect_and_facts {
    my $class   = shift;
    my ($dbh)   = @_;
    my $dialect = $class->dialect_for_dbh($dbh);
    return ($dialect, $dialect->_server_facts($dbh));
}

# The attributes new() takes from the server: its version, and anything else a dialect reads in the same query.
sub _server_facts { (server_version => $_[0]->read_server_version($_[1])) }

# Reads the namespace and the scan cache key in one query when connecting. If a subclass overrides namespace() or
# scan_cache_key(), the two are read separately so the overrides are used.
sub _namespace_and_scan_key {
    my $self  = shift;
    my ($dbh) = @_;
    my $sql   = $self->namespace_sql;

    if (!defined($sql) || $self->can('namespace') != \&namespace || $self->can('scan_cache_key') != \&scan_cache_key) {
        my $ns = $self->namespace($dbh);
        return ($ns, defined($ns) ? $self->scan_cache_key($dbh, $ns) : undef);
    }

    my ($ns, @session) = $dbh->selectrow_array('SELECT ' . join(', ' => $sql, $self->scan_key_columns));
    return ($ns, defined($ns) ? $self->_scan_key($dbh, $ns, @session) : undef);
}

sub read_server_version {
    my $class     = shift;
    my ($dbh)     = @_;
    my ($version) = $dbh->selectrow_array('SELECT version()');
    return $class->version_number($version);
}

sub _null_socket {
    my $self = shift;
    my ($fd) = @_;
    return unless defined($fd) && $fd >= 0;
    open(my $null, '+<', '/dev/null') or die "Could not open /dev/null: $!";
    POSIX::dup2(fileno($null), $fd) // die "Could not redirect the inherited database socket: $!";
}

sub _known_affinity {
    my $self = shift;
    my ($db_type) = @_;

    my ($type) = $self->base_type($db_type);
    my $facts = $self->type_facts($type);
    return $facts->{affinity} if $facts && $facts->{affinity};
    return $AFFINITY{$type}   if $AFFINITY{$type};
    return $AFFINITY{$1}      if $type =~ m/^(?:tiny|small|medium|big|long|var|u)(.+)$/ && $AFFINITY{$1};
    return undef;
}

sub _rows {
    my $self = shift;
    my ($dbh, $sql) = @_;
    $self->text_to_db($sql);    # it may hold the name of a temporary table
    my $rows = $dbh->selectall_arrayref($sql);
    $self->text_from_db(@$_) for @$rows;
    return $rows;
}

sub base_type {
    my $self = shift;
    my ($db_type) = @_;

    my $type   = lc($db_type);
    my ($size) = $type =~ m/^[^(]*\(\s*(\d+)/;
    1 while $type =~ s/\([^()]*\)//g;
    $type         =~ s/\[\d*\]//g;
    $type         =~ s/\b(?:unsigned|zerofill)\b//g;
    $type         =~ s/\s+/ /g;
    $type         =~ s/^ | $//g;

    return ($type, defined($size) ? $size + 0 : undef);
}

sub _keys_by_table {
    my $self = shift;
    my ($rows) = @_;

    my %keys;
    for my $row (@$rows) {
        my ($table, $key, @rest) = @$row;
        push @{$keys{$table}->{$key}} => \@rest;
    }

    return \%keys;
}

sub _add_unique {
    my $self = shift;
    my ($tables, $keys) = @_;

    for my $table (keys %$keys) {
        my $t    = $tables->{$table} or next;
        my %seen = $t->{pk} ? (join("\0" => sort @{$t->{pk}}) => 1) : ();

        my @unique;
        for my $rows (values %{$keys->{$table}}) {
            my @fields = map { $_->[0] } @$rows;
            if (grep { !defined($_) || !$t->{fields}->{$_} } @fields) {
                $t->{unlisted_unique} = 1;
                next;
            }
            @fields = sort @fields;
            push @unique => \@fields unless $seen{join "\0" => @fields}++;
        }

        $t->{unique} = [sort { join("\0" => @$a) cmp join("\0" => @$b) } @unique];
    }
}

sub _add_fks {
    my $self = shift;
    my ($tables, $keys) = @_;

    for my $table (keys %$keys) {
        my $t = $tables->{$table} or next;

        my %links;
        for my $rows (values %{$keys->{$table}}) {
            my $other = $rows->[0]->[1];

            # An undef other field means the other table's primary key, in key order. Such a foreign key is usable only
            # when the other table's primary key has as many columns as the foreign key.
            my $other_pk = $tables->{$other} ? $tables->{$other}->{pk} : undef;
            my $usable   = !grep { !defined $_->[2] } @$rows;
            $usable ||= $other_pk && @$other_pk == @$rows;
            next unless $usable;

            my %link = map { $rows->[$_]->[0] => $rows->[$_]->[2] // $other_pk->[$_] } 0 .. $#$rows;
            $links{$other}->{join "\0" => map { "$_\0$link{$_}" } sort keys %link} = \%link;
        }

        $t->{fk} = {map { my $l = $links{$_}; ($_ => [@{$l}{sort keys %$l}]) } keys %links};
    }
}

sub inline_pk { () }

# Replaces a column's db_type, identity, and collate with the values for this dialect, in place. Each may be one
# value for every dialect, or a hash of values per dialect. $what identifies the column in error messages. $mapper is
# the DBIx::QuickORM::Process::TypeMapper that chooses the column type.
sub _resolve_column {
    my $self = shift;
    my ($column, $what, $mapper) = @_;
    $column->{db_type} = $mapper->db_type_for($column, $what);

    if (ref $column->{identity}) {
        my ($found, $identity) = $self->pick_entry($column->{identity});
        croak "$what has no identity entry for " . $self->name . ". Give it a true or false value" unless $found;
        $column->{identity} = $identity ? 1 : 0;
    }

    return unless ref $column->{collate};

    # An undef entry means no collation on this dialect, but a missing entry is a mistake.
    my ($found, $collate) = $self->pick_entry($column->{collate});
    croak "$what has no collation for " . $self->name . ". Give one, or undef for none" unless $found;
    if (defined $collate) { $column->{collate} = $collate }
    else                  { delete $column->{collate} }
}

sub _too_old {
    my $self = shift;
    my ($minimum, $needs, $for) = @_;
    my $version = ref($self) ? $self->{+SERVER_VERSION} : undef;
    return undef if !defined($version) || $version >= $minimum;
    my $have = join '.' => int($version / 1_000_000), int($version / 1_000) % 1_000, $version % 1_000;
    return "QuickORM needs $needs or later for $for, found $have";
}

sub _refuse_temp {
    my $self = shift;
    my $why  = $self->temp_refused // return;
    croak $why;
}

sub _only_temp {
    my $self = shift;
    my ($method, %opts) = @_;
    $self->_refuse_temp;
    croak "$method() is for temporary tables and views only (pass temp => 1)" unless $opts{temp};
}

sub _column_sql {
    my $self = shift;
    return join ' ' => grep { length } $self->_column_cells(@_);
}

# The parts of a column's line in CREATE TABLE: name, type, value, NOT NULL, and the rest. A column given as SQL has
# only its name and the SQL.
sub _column_cells {
    my $self = shift;
    my ($table, $field, $inline) = @_;
    return ($self->quote_identifier($field->{name}), $self->_literal_sql($field->{sql})) if exists $field->{sql};
    my $parts = $self->column_parts($table, $field, $inline);
    return ($parts->{name}, $parts->{type}, join(' ' => @{$parts->{value}}), $parts->{null}, join(' ' => @{$parts->{rest}}));
}

sub column_parts {
    my $self = shift;
    my ($table, $field, $inline) = @_;

    my $type = $field->{db_type};
    $type .= ' ' . $self->collate_sql($field->{collate}) if defined $field->{collate};

    my @value;
    push @value => 'PRIMARY KEY' if $inline->{$field->{name}};
    if ($field->{identity}) {
        my $identity = $self->identity_sql($table, $field, $inline->{$field->{name}} ? 1 : 0);
        push @value => $identity if defined $identity;
    }
    push @value => $self->generated_sql($self->_literal_sql($field->{generated})) if defined $field->{generated};
    push @value => 'DEFAULT ' . $self->default_sql($field)                        if exists $field->{default};

    my @rest;
    push @rest => 'UNIQUE'                                               if $field->{unique};
    push @rest => 'CHECK (' . $self->_literal_sql($field->{check}) . ')' if defined $field->{check};

    return {
        name  => $self->quote_identifier($field->{name}),
        type  => $type,
        value => \@value,
        null  => $field->{not_null} ? 'NOT NULL' : '',
        rest  => \@rest,
    };
}

sub _pretty_table_body {
    my $self = shift;
    my ($table, $spec, $inline, $constraints) = @_;

    # The leading key columns get their own lines, aligned by name and type only.
    my %key = map { $_ => 1 } @{$spec->{pk} // []}, keys %$inline;
    my (@lead, @rows);
    for my $field (@{$spec->{columns}}) {
        my ($name, $type, @rest) = $self->_column_cells($table, $field, $inline);
        my $leading = !@rows && @rest && $key{$field->{name}};
        push @{$leading ? \@lead : \@rows} => [$name, $type, $leading ? join(' ' => grep { length } @rest) : @rest];
    }

    # Pads the cells to line them up. The last cell of a line needs no padding, and does not widen the others.
    for my $i (0 .. 3) {
        my @cells = map { $i < $#$_ ? \$_->[$i] : () } @lead, @rows;
        my $width = List::Util::max(map { length $$_ } @cells) or next;
        $$_ = sprintf("%-*s    ", $width, $$_) for @cells;
    }

    my @groups = map { [map { join('' => @$_) =~ s/ +\z//r } @$_] } \@lead, \@rows;
    return "(\n    " . join(",\n\n    " => map { join ",\n    " => @$_ } grep { @$_ } @groups, $constraints) . "\n)";
}

sub _constraint_sql {
    my $self = shift;
    my ($name, $sql) = @_;
    return defined($name) ? "CONSTRAINT " . $self->quote_identifier($name) . " $sql" : $sql;
}

sub index_sql {
    my $self = shift;
    my ($table, $indexes) = @_;
    my $on = ' ON ' . $self->quote_identifier($table);
    my $i  = 0;
    return map { $_->{sql} // 'CREATE ' . $self->_index_def($_, $_->{name} // "${table}_idx_" . ++$i, $on) } @$indexes;
}

# The definition of one index, for CREATE INDEX, or for CREATE TABLE when $on is empty.
sub _index_def {
    my $self = shift;
    my ($index, $name, $on) = @_;
    my $using = defined($index->{using}) ? ' ' . $self->index_using_sql($index->{using}) : '';
    my $cols  = ref($index->{using})     ? ''                                            : ' (' . join(', ' => map { $self->quote_identifier($_) } @{$index->{columns}}) . ')';
    return ($index->{unique} ? 'UNIQUE ' : '') . 'INDEX ' . $self->quote_identifier($name) . "$on$using$cols";
}

sub _dialect_indexes {
    my $self = shift;
    my ($table, $spec, $temp) = @_;

    my $entry = sub {
        my ($base, $by, $what) = @_;
        my ($found, $value) = $self->pick_entry($by);
        return $base unless $found;
        return       unless defined $value;
        return {%$base, %$value}                                                                                                                 if ref($value) eq 'HASH';
        croak "$what has SQL as its entry for " . $self->name . ", which does not work for a temporary table. Use a hashref of options or undef" if $temp;
        return {sql => $$value =~ s/;\s*\z//r};
    };

    my @indexes;
    for my $column (@{$spec->{columns}}) {
        my $index = $column->{indexed} or next;
        my $base  = {columns => [$column->{name}], name => "${table}_$column->{name}_idx"};
        push @indexes => ref($index) ? $entry->($base, $index, "The column '$column->{name}'") : $base;
    }
    for my $index (@{$spec->{indexes} // []}) {
        my %base = %$index;
        my $by   = delete $base{dialect};
        push @indexes => $by ? $entry->(\%base, $by, "An index of the table '$table'") : \%base;
    }
    return @indexes;
}

sub sequence_sql { () }

# Names the table, trigger, or sequence that a dialect writes for an identity column. The name ends in a hash of the
# table and the column. Two pairs that join to the same text, such as run.x_ord and run_x.ord, then get different names,
# and the same pair always gets the same name.
sub _identity_helper_name {
    my $self = shift;
    my ($table, $column, $kind) = @_;
    my $key = "$table\0$column";
    utf8::encode($key);
    require Digest::SHA;
    return "${table}_${column}_${kind}_" . substr(Digest::SHA::sha1_hex($key), 0, 8);
}

sub default_sql {
    my $self = shift;
    my ($field) = @_;
    return ref($field->{default}) ? $self->_literal_sql($field->{default}) : $self->quote_literal($field->{default});
}

sub _literal_sql {
    my $self = shift;
    my ($what) = @_;
    return $$what if ref($what) eq 'SCALAR';
    croak "Literal SQL must be a reference to a string or an sql() marker" unless is_sql($what);
    my ($sql, @binds) = ($what->value, @{$what->binds // []});
    $sql =~ s/\?/@binds ? $self->quote_literal(shift @binds) : croak "The sql() marker has fewer binds than placeholders"/ge;
    croak "The sql() marker has more binds than placeholders" if @binds;
    return $sql;
}

no Importer;    # imported functions are not methods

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
