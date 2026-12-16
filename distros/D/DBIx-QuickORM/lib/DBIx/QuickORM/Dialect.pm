package DBIx::QuickORM::Dialect;
use strict;
use warnings;

our $VERSION = '0.000038';

use Carp qw/croak/;
use Scalar::Util qw/blessed weaken/;
use DBIx::QuickORM::Util qw/is_sql load_class/;
use DBI();
use POSIX();
use Digest::SHA qw/sha1_hex/;

use Object::HashBase qw{
    <server_version
    <dbh
};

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

Methods that need no facts about the server can also be called on the class.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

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

The dialect holds the handle weakly.

=item 2.

The handle is undef for a dialect that C<for_name()> made from a dialect name or class name.

=back

=back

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

$class_or_object - Optional: A dialect class (loaded when missing) or object to use in place of the driver's. If given an object, its settings are copied into a new dialect built for this handle.

=back

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);
    $dialect->init_session($dbh, 'UTC');

    my $modern = $dialect->server_version >= 110000;    # PostgreSQL 11 or later

B<NOTES:>

=over 4

=item 1.

The supported drivers are L<DBD::Pg>, L<DBD::MariaDB>, L<DBD::SQLite>, and L<DBD::DuckDB>. Croaks for any other driver.

=item 2.

The driver's dialect may pick another dialect after checking the server (see C<dialect_for_dbh()>).

=back

=back

=cut

my %DRIVERS = (
    Pg      => 'PostgreSQL',
    MariaDB => 'MySQL',
    SQLite  => 'SQLite',
    DuckDB  => 'DuckDB',
);

sub for_dbh {
    my $class = shift;
    my ($dbh, $given) = @_;
    return $class->_given_dialect($dbh, $given) if defined $given;

    my $driver = $dbh->{Driver}->{Name};
    my $name   = $DRIVERS{$driver} or croak "Unsupported database driver 'DBD::$driver'. Supported drivers are: " . join(', ' => map { "DBD::$_" } sort keys %DRIVERS);

    require "DBIx/QuickORM/Dialect/$name.pm";
    my ($dialect, %facts) = "DBIx::QuickORM::Dialect::$name"->_dialect_and_facts($dbh);
    my $self = $dialect->new(%facts, dbh => $dbh);
    weaken($self->{+DBH});
    return $self;
}

=pod

=over 4

=item $dialect = DBIx::QuickORM::Dialect->for_name($name)

=item $dialect = DBIx::QuickORM::Dialect->for_name($name, $version)

Returns a dialect object with no database handle, for writing SQL.

B<Arguments:>

=over 4

=item 1.

$name - Required: C<postgresql>, C<mysql>, C<mariadb>, C<sqlite>, or C<duckdb>, in any case. It may instead be a dialect class (loaded when missing) or object of your own.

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

Given an object, C<for_name()> returns a shallow copy of it, not the object itself. If the object holds a handle, the copy shares it. C<server_version()> on the copy returns the number for C<$version>, or for the newest version when C<$version> is not given.

=item 4.

Croaks if the name is unknown, or if C<version_number()> cannot read the version.

=back

=item $number = $dialect->version_number($string)

Converts a version string to a number in the form returned by C<server_version()>. Returns
undef if the string does not start with a number.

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

my %NAMES = (postgresql => 'PostgreSQL', mysql => 'MySQL', mariadb => 'MariaDB', sqlite => 'SQLite', duckdb => 'DuckDB');

use constant NEWEST_VERSION => 999_999_999;

sub for_name {
    my $class = shift;
    my ($key, $version) = @_;

    # A dialect class or object of your own, in place of a name.
    if (blessed($key) || (defined($key) && $key =~ m/::/)) {
        my $dialect = $class->_given_class($key);
        my $number  = defined($version) ? ($dialect->version_number($version) // croak "Cannot read the version '$version'") : NEWEST_VERSION;
        return $dialect->new((blessed($key) ? %$key : ()), server_version => $number);
    }

    my $name = $NAMES{lc($key // '')} or croak "Unknown dialect '" . ($key // 'undef') . "'. Use one of: " . join(', ' => sort keys %NAMES);
    require "DBIx/QuickORM/Dialect/$name.pm";
    my $dialect = "DBIx::QuickORM::Dialect::$name";
    return $dialect->new(server_version => NEWEST_VERSION) unless defined $version;
    my $number = $dialect->version_number($version) // croak "Cannot read the version '$version'";
    return $dialect->new(server_version => $number);
}

sub version_number {
    my $class = shift;
    my ($string) = @_;
    my ($major, $minor, $patch) = ($string // '') =~ m/^\s*(\d+)(?:\.(\d+))?(?:\.(\d+))?/ or return undef;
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

Returns why QuickORM cannot use this server, or undef if it can. The base
always returns undef.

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

Returns true if C<begin_sql()> can set a transaction isolation level. The
default is false.

    my $levels = $dialect->supports_isolation;    # 1 on PostgreSQL

B<NOTES:>

=over 4

=item 1.

When it is true, the ORM sets an isolation level on every root transaction, unless the transaction's isolation is C<server> (see L<DBIx::QuickORM::Manual::Transactions>).

=back

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

Each returns true if its statement (C<INSERT>, C<UPDATE>, or C<DELETE>)
takes a C<RETURNING> clause. The default is true.

    my $returning = $dialect->supports_returning_insert;    # 1

=item $bool = $dialect->supports_write_read_batch

Returns true if the dialect can read a row back in the same request as the
write, by sending the write and a C<SELECT ... FOR UPDATE> as one
multi-statement batch. The default is false.

    my $batch = $dialect->supports_write_read_batch;    # 1 on MySQL

B<NOTES:>

=over 4

=item 1.

If it returns true, the dialect must also provide C<enable_multi_statements()> and C<batch_prepare_attrs()>.

=item 2.

With the default C<read_back> list, the batch is used only for writes where the dialect does not support C<RETURNING>.

=back

=item $bool = $dialect->supports_select_for_update

Returns true if C<SELECT ... FOR UPDATE> locks the rows it reads. The default
is false. When true, the ORM adds C<FOR UPDATE> to the read-back query under
the C<'batch'> and C<'load_txn'> entries of C<read_back>.

    my $lock = $dialect->supports_select_for_update;    # 1 on PostgreSQL and MySQL

=item ($sql, @binds) = $dialect->insert_id_after_no_row_sql($table, $field)

Returns a query and its binds. The query reads the key generated for C<$field>
by an insert into C<$table> that reported no row, which a trigger can cause.
The query returns one row with the key. It returns NULL or no row if the key
is not known. The default returns an empty list, which means the dialect
cannot know the key.

    my ($sql, @binds) = $dialect->insert_id_after_no_row_sql('orders', 'id');    # () on SQLite and MySQL

B<NOTES:>

=over 4

=item 1.

The PostgreSQL dialect returns a query here. See L<DBIx::QuickORM::Dialect::PostgreSQL>.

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

=item $n = $dialect->bind_limit

Returns the most binds one statement may hold. The default is 999, a
cautious value for a database whose limit is unknown.

    my $max = $dialect->bind_limit;    # 65535 on PostgreSQL

=item $bytes = $dialect->byte_limit

Returns how many bytes of values one statement should hold, or undef when the
database has no such limit. The default is undef.

    my $bytes = $dialect->byte_limit;    # undef on PostgreSQL

=item ($parser, $formatter) = $dialect->datetime_format

=item ($parser, $formatter, \%instants) = $dialect->datetime_format

Returns the L<DateTime::Format> classes that read and write the database's
dates and times, followed by the base types that store an instant. By default
both classes are L<DateTime::Format::Pg>.

    my ($parser, $formatter) = $dialect->datetime_format;    # DateTime::Format::Pg twice

    require DateTime::Format::Pg;
    my $when = $parser->parse_timestamp('2026-11-30 12:34:56');
    my $sent = $formatter->format_timestamp($when);    # '2026-11-30 12:34:56'

If some of the database's base types store an instant but have no zone in
their name, the dialect lists them:

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    # TIMESTAMP stores an instant, DATETIME does not
    sub datetime_format { ('DateTime::Format::MySQL', 'DateTime::Format::MySQL', {timestamp => 1}) }

B<NOTES:>

=over 4

=item 1.

C<$formatter> may be undef. L<DBIx::QuickORM::Type::DateTime> then formats values itself.

=back

=item $bool = $dialect->supports_temp_views

Returns true if the database has temporary views. The default is true.

    my $views = $dialect->supports_temp_views;    # 1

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
the lowercased C<name()>, then C<any>.

    my @keys = $dialect->db_type_keys;    # ('postgresql', 'any')

    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb');
    my @mariadb = $mariadb->db_type_keys;    # ('mariadb', 'any_mysql', 'any')

=back

=cut

sub name                       { ((ref($_[0]) || $_[0]) =~ m/(\w+)$/)[0] }
sub dialect_for_dbh            { $_[0] }
sub unsupported                { undef }
sub quote_char                 { '"' }
sub supports_savepoints        { 1 }
sub supports_isolation         { 0 }
sub supports_returning_insert  { 1 }
sub supports_returning_update  { 1 }
sub supports_returning_delete  { 1 }
sub supports_write_read_batch  { 0 }
sub supports_select_for_update { 0 }
sub insert_id_after_no_row_sql { () }
sub having_uses_alias          { 0 }
sub bind_limit                 { 999 }
sub byte_limit                 { undef }
sub datetime_format            { ('DateTime::Format::Pg', 'DateTime::Format::Pg') }
sub supports_temp_views        { 1 }
sub temp_ddl_transactional     { 1 }
sub db_type_keys               { (lc $_[0]->name, 'any') }

=pod

=head2 TRANSACTIONS AND QUOTING

=over 4

=item @sql = $dialect->begin_sql

=item @sql = $dialect->begin_sql($level)

Returns the statements that open a root transaction, C<BEGIN> by default.

B<Arguments:>

=over 4

=item 1.

$level - Optional: An upper-case isolation level, such as C<SERIALIZABLE>.

=back

    my @plain = $dialect->begin_sql;                    # ('BEGIN')
    my @level = $dialect->begin_sql('SERIALIZABLE');    # ('BEGIN ISOLATION LEVEL SERIALIZABLE')

    # MySQL sets the level in a statement of its own
    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my @steps = $mysql->begin_sql('SERIALIZABLE');      # ('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE', 'BEGIN')

B<NOTES:>

=over 4

=item 1.

When C<supports_isolation()> is true, the Connection passes a level for every root transaction, except with C<< isolation => 'server' >>.

=item 2.

The base croaks if given a level.

=back

=back

=cut

sub begin_sql {
    my $self = shift;
    my ($level) = @_;
    croak "The " . $self->name . " dialect cannot set a transaction isolation level" if $level;
    return ('BEGIN');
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

=head2 SESSIONS AND HANDLES

=over 4

=item $dialect->init_session($dbh, $time_zone)

Sets up a new session. It turns on UTF-8, and sets the time zone if the
database has session time zones.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=item 2.

$time_zone - Required: A zone name such as C<UTC> or C<America/New_York>.

=back

    $dialect->init_session($dbh, 'UTC');

    my ($zone) = $dbh->selectrow_array('SHOW TIME ZONE');    # 'UTC'

B<NOTES:>

=over 4

=item 1.

Each dialect provides C<init_session()>. The base does not.

=item 2.

The Connection calls it on every handle it opens or is given.

=back

=item $ns = $dialect->namespace($dbh)

Returns the namespace the connection works in, or undef if the connection has no namespace. By
default it returns C<current_schema()>.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=back

    my $ns = $dialect->namespace($dbh);    # 'public'

=back

=cut

sub namespace {
    my $self  = shift;
    my ($dbh) = @_;
    my ($ns)  = $dbh->selectrow_array('SELECT current_schema()');
    return $ns;
}

=pod

=over 4

=item $dialect->release_inherited($dbh)

Releases a handle inherited by a forked child, without closing the parent's
session. By default it sets C<InactiveDestroy> on the handle.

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

=back

=cut

sub release_inherited {
    my $self = shift;
    my ($dbh) = @_;
    $dbh->{InactiveDestroy} = 1;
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

C<async_ready()> returns whether the async statement's result is in.
C<async_result()> waits for the result. C<cancel_async()> cancels the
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

If your dialect has a setting that changes which tables a scan finds, add it to the key (a sketch):

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    # Sessions with different search paths see different tables
    sub scan_cache_key {
        my $self = shift;
        my ($dbh, $namespace) = @_;
        my ($path) = $dbh->selectrow_array('SHOW search_path');
        return join "\0" => $self->SUPER::scan_cache_key($dbh, $namespace), $path;
    }

B<NOTES:>

=over 4

=item 1.

The Connection keys its scan cache by it (see L<DBIx::QuickORM::Connection>).

=item 2.

If it returns undef, the scan is never cached.

=item 3.

If a subclass of a built-in dialect overrides C<namespace()> or C<scan_cache_key()>, the Connection calls the two separately instead of reading both in one combined query.

=back

=back

=cut

sub scan_cache_key {
    my $self = shift;
    my ($dbh, $namespace) = @_;
    return join "\0" => map { $_ // '' } $dbh->{Driver}->{Name}, $dbh->{Name}, $dbh->{Username}, $namespace;
}
sub supports_async { 0 }

=pod

=over 4

=item $dialect->enable_multi_statements($dbh)

Turns multi-statements on for the handle, then checks that a batch of two
statements runs. Croaks if either fails.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle.

=back

    $dialect->enable_multi_statements($dbh);

B<NOTES:>

=over 4

=item 1.

The Connection calls it on each new handle where C<supports_write_read_batch()> on the dialect returns true, unless C<multi_statements> is 0.

=item 2.

If the check fails, multi-statements are turned off again before it croaks.

=back

=item $bool = $dialect->maybe_enable_multi_statements($dbh)

Turns multi-statements on for the handle where the dialect and server allow
it. Returns 1 if they are now on, 0 if not. It never croaks.

    my $multi = $dialect->maybe_enable_multi_statements($dbh);    # 1 on MySQL

B<NOTES:>

=over 4

=item 1.

If C<enable_multi_statements()> croaks, this returns 0, discards the error, and leaves C<$@> as it was. To see the error, call C<enable_multi_statements()> in an C<eval>.

=item 2.

For a dialect that does not provide its own C<enable_multi_statements()>, this always returns 0.

=back

=back

=cut

sub maybe_enable_multi_statements {
    my $self = shift;
    my ($dbh) = @_;
    local $@;
    return eval { $self->enable_multi_statements($dbh); 1 } ? 1 : 0;
}

=pod

=over 4

=item $attrs = $dialect->batch_prepare_attrs

Returns the attributes to pass to C<prepare()> for a multi-statement batch.

    my $sth = $dbh->prepare('SELECT 1; SELECT 2', $dialect->batch_prepare_attrs);

=back

=cut

# A dialect must provide these methods, the async and batch ones only when it supports that feature. The base
# versions croak with the method's name.
my %NEEDED_WHEN = (async => ' when it supports async queries', batch => ' when it supports the write and read batch');
for my $method (qw/init_session async_prepare_attrs async_ready async_result cancel_async enable_multi_statements batch_prepare_attrs tables_sql fields_sql pk_sql unique_sql fk_sql/) {
    my $when = $method =~ m/async/ ? $NEEDED_WHEN{async} : $method =~ m/batch|multi/ ? $NEEDED_WHEN{batch} : '';
    no strict 'refs';
    *{$method} = sub { croak((ref($_[0]) || $_[0]) . " must provide $method(), which every dialect needs$when") };
}

# The class of a dialect given by class name (loaded when missing) or object.
sub _given_class {
    my $class   = shift;
    my ($given) = @_;
    my $dialect = blessed($given) ? ref($given) : $given;
    croak "'dialect' must be a class name or object" unless defined($dialect) && !ref($dialect) && $dialect =~ m/^\w+(?:::\w+)*\z/;
    unless ($dialect->can('new')) {
        require DBIx::QuickORM;
        load_class("'dialect' names the class '$dialect', which", $dialect);
    }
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

=item $dialect->text_from_db(@values)

=item $dialect->text_to_db(@values)

C<text_from_db()> converts text in place as it is fetched, and
C<text_to_db()> converts it in place before it is sent. A dialect uses them
for a driver that does not exchange character strings itself. Both do
nothing by default.

B<Arguments:>

=over 4

=item 1.

@values - Required: The text values, changed in place.

=back

A dialect for a driver that exchanges UTF-8 bytes converts them (a sketch):

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    # The driver returns UTF-8 bytes, and sends a string's internal buffer as is

    sub text_from_db { shift; utf8::decode($_) for grep { defined } @_; return }
    sub text_to_db   { shift; utf8::upgrade($_) for grep { defined } @_; return }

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
sub text_to_db   { }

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
otherwise undef.

B<Arguments:>

=over 4

=item 1.

\%field - Required: A field record from the scan (see C<field_facts()>), or undef.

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

=item $id = $dialect->last_insert_id($dbh, $table, $field)

Returns the value generated by the database for the field in the last insert.

B<Arguments:>

=over 4

=item 1.

$dbh - Required: The handle that ran the insert.

=item 2.

$table - Required: The table name.

=item 3.

$field - Required: The generated field's name.

=back

    $dbh->do(q{INSERT INTO users (name) VALUES ('Bob')});
    my $id = $dialect->last_insert_id($dbh, 'users', 'id');

=back

=cut

sub last_insert_id {
    my $self = shift;
    my ($dbh, $table, $field) = @_;
    return $dbh->last_insert_id(undef, undef, $table, $field);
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

When tables reference each other, add their keys afterward with C<add_foreign_key_sql()>.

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
    croak "A temporary table writes no foreign keys. Its references are links in the map only" if $temp && @$fks;

    my $q      = $self->quote_identifier($name);
    my %inline = map { $_ => 1 } $self->_inline_pk($spec);
    my @constraints;
    push @constraints => 'PRIMARY KEY (' . join(', ' => map { $self->quote_identifier($_) } @{$spec->{pk}}) . ')' if $spec->{pk} && !%inline;
    push @constraints => map {
        $self->_constraint_sql($_->{name}, 'UNIQUE (' . join(', ' => map { $self->quote_identifier($_) } @{$_->{columns}}) . ')')
    } @{$spec->{uniques} // []};
    push @constraints => map { $self->_constraint_sql($_->{name}, 'CHECK (' . $self->_literal_sql($_->{sql}) . ')') } @{$spec->{checks} // []};
    push @constraints => map { $self->foreign_key_sql($_) } @$fks;

    my @indexes = $self->_index_sql($name, [$self->_dialect_indexes($name, $spec, $temp)]);
    push @constraints => @{shift @indexes} if ref($indexes[0]);

    my $create = $temp ? 'CREATE TEMPORARY TABLE' : 'CREATE TABLE';
    my $body =
          $opts{pretty}
        ? $self->_pretty_table_body($name, $spec, \%inline, \@constraints)
        : "(" . join(', ' => (map { $self->_column_sql($name, $_, \%inline) } @{$spec->{columns}}), @constraints) . ")";
    return ($self->_sequence_sql($name, $spec, $temp), "$create $q $body" . $self->_table_options_sql($spec), @indexes);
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
C<add_foreign_key_sql()> returns the C<ALTER TABLE> that adds one to a table
already created.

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

C<on_delete> and C<on_update> each take C<cascade>, C<set null>, C<set default>, C<restrict>, or C<no action>, in any case.

=back

=item $sql = $dialect->fk_action_sql($action)

Returns a foreign key action as SQL. The actions are C<cascade>, C<set null>, C<set default>, C<restrict>, and C<no action>, in any case. Croaks for any other value.

B<Arguments:>

=over 4

=item 1.

$action - Required: An action, such as C<set null>.

=back

    my $action = $dialect->fk_action_sql('set null');    # SET NULL

=item $db_type = $dialect->column_type(\%column)

Returns a builder column's type on this database. It passes the column's
C<db_type> through C<pick_value()>. If that returns undef, it calls
C<db_type_for()> on the column's C<type>.

B<Arguments:>

=over 4

=item 1.

\%column - Required: A column of a table spec.

=back

    my $body = $dialect->column_type({
        name    => 'body',
        db_type => {
            postgresql => 'jsonb',
            any        => 'text',
        },
    });    # 'jsonb'

    require DBIx::QuickORM::Type::UUID;
    my $token = $dialect->column_type({
        name => 'token',
        type => 'DBIx::QuickORM::Type::UUID',
    });    # 'uuid'

B<NOTES:>

=over 4

=item 1.

Croaks if the column has no C<db_type> for this database and its C<type> has no column type either.

=back

=item $value = $dialect->pick_value($value)

=item $value = $dialect->pick_value(\%by_dialect)

Returns a plain value as given. Given a per-database hash, it tries the keys
from C<db_type_keys()> in order and returns the first defined value. It
returns undef if no value is defined.

B<Arguments:>

=over 4

=item 1.

$value or \%by_dialect - Required: A plain value, or a hashref of values by dialect key (see C<dialect_keys()>).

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

=item @keys = DBIx::QuickORM::Dialect->dialect_keys

Returns the keys a per-database value may use.

    my @keys = DBIx::QuickORM::Dialect->dialect_keys;
    # ('postgresql', 'mysql', 'mariadb', 'sqlite', 'duckdb', 'any_mysql', 'any')

B<NOTES:>

=over 4

=item 1.

C<any_mysql> covers MySQL and MariaDB. C<any> covers every database.

=back

=item (\%sql, \%options) = DBIx::QuickORM::Dialect->dialect_pairs($what, \@args)

=item (\%sql, \%options) = DBIx::QuickORM::Dialect->dialect_pairs($what, \@args, options => \@names, code => $bool)

Splits C<< dialect => $sql >> pairs from named options, and checks them.

B<Arguments:>

=over 4

=item 1.

$what - Required: The caller's name, for errors.

=item 2.

\@args - Required: The pairs and options.

=back

=over 4

=item * options => \@names - Optional: The option names allowed among the pairs.

=item * code => $bool - Optional: Allow a code reference as a value.

=back

    my ($sql, $options) = DBIx::QuickORM::Dialect->dialect_pairs(
        'schema_sql',
        [
            postgresql => 'CREATE EXTENSION citext',
            any        => undef,
            depends    => ['users'],
        ],
        options => ['depends'],
    );

    my $pg      = $sql->{postgresql};     # 'CREATE EXTENSION citext'
    my $depends = $options->{depends};    # ['users']

B<NOTES:>

=over 4

=item 1.

Croaks if a dialect key is given twice.

=item 2.

A value must be a string, a reference to a string, or undef. With C<< code => 1 >> it may also be a code reference. Croaks for any other value.

=back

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
    $sql .= " ON DELETE " . $self->fk_action_sql($fk->{on_delete}) if defined $fk->{on_delete};
    $sql .= " ON UPDATE " . $self->fk_action_sql($fk->{on_update}) if defined $fk->{on_update};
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

sub _setting_value { defined($_[1]) && $_[1] =~ m/^-?\d+(?:\.\d+)?\z/ ? $_[1] : $_[0]->quote_literal($_[1]) }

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
sub _fills_after_insert { () }

sub column_type {
    my $self    = shift;
    my ($field) = @_;
    my $given   = defined($field->{db_type}) ? $self->pick_value($field->{db_type}) : undef;
    return $given if defined $given;
    my $type    = $field->{type};
    my $db_type = $type ? $type->db_type_for($self) : undef;
    return $db_type if defined $db_type;
    croak "The column '$field->{name}' has no type for " . $self->name . ($type ? " ($type names none)" : '') . ". Give it a 'db_type'";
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

my @DIALECT_KEYS = qw/postgresql mysql mariadb sqlite duckdb any_mysql any/;
my %DIALECT_KEY  = map { $_ => 1 } @DIALECT_KEYS;

sub dialect_keys { @DIALECT_KEYS }

sub dialect_pairs {
    my $class = shift;
    my ($what, $args, %opts) = @_;
    my ($options, $code) = @opts{qw/options code/};
    my %ok = map { $_ => 1 } @{$options // []};

    croak "$what takes dialect => \$sql pairs" . (@$args ? '' : ', and got none') unless @$args && !(@$args % 2);
    my (%sql, %given);
    my @list = @$args;
    while (my ($key, $value) = splice(@list, 0, 2)) {
        croak "$what got an undefined key" unless defined $key;
        if ($ok{$key}) {
            $given{$key} = $value;
            next;
        }
        croak "$what got '$key', which is not a dialect (" . join(', ' => @DIALECT_KEYS) . ")" . (%ok ? " or an option (" . join(', ' => sort keys %ok) . ")" : '') unless $DIALECT_KEY{$key};
        croak "$what gives '$key' twice" if exists $sql{$key};
        my $type = ref($value);
        croak "$what: the '$key' entry must be SQL (a string or a reference to one)" . ($code ? ", a code reference," : '') . " or undef"
            unless !$type || $type eq 'SCALAR' || ($code && $type eq 'CODE');
        $sql{$key} = $value;
    }
    croak "$what gives no dialect, only options" unless %sql;
    return (\%sql, \%given);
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

Scans the tables and views of the connection's namespace, and returns them as
plain map data.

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

The record of a view also has C<view> set to 1. The record of a materialized view has C<materialized> set to 1 as well. The fields of a view never have C<db_fills>, C<db_refuses_value>, C<db_fills_after_insert>, or C<auto_increment>.

=item 2.

Temporary tables, system tables, and partial or expression unique indexes are left out.

=item 3.

See C<field_facts()> for the keys of a field.

=back

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

These return the queries run by C<scan()>, one per kind of metadata:
C<tables_sql()>, C<fields_sql()>, C<pk_sql()>, C<unique_sql()>, and
C<fk_sql()>. Each dialect provides them. The base does not.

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

=item * C<tables_sql()>: C<(table, kind)>. The kind is undef for a table, otherwise C<view> or C<materialized>.

=item * C<fields_sql()>: C<(table, field, db_type, base_db_type, db_fills, db_refuses_value)>. The last four are the arguments of C<field_facts()>. A dialect may add a seventh column, C<db_fills_after_insert>.

=item * C<pk_sql()>: C<(table, field)> in key order.

=item * C<unique_sql()>: C<(table, key, field)>. The field is undef for a key that does not cover whole fields.

=item * C<fk_sql()>: C<(table, key, field, other_table, other_field)> in key order. The other field is undef for a key on the other table's primary key.

=back

=back

=cut

sub scan {
    my $self = shift;
    my ($dbh, $temp) = @_;

    my %tables;
    for my $row (@{$self->_rows($dbh, $self->tables_sql($dbh, $temp))}) {
        my ($name, $kind) = @$row;
        my $t = $tables{$name} = {fields => {}, pk => undef, unique => [], fk => {}};
        next unless $kind;
        $t->{view}         = 1;
        $t->{materialized} = 1 if $kind eq 'materialized';
    }

    for my $row (@{$self->_rows($dbh, $self->fields_sql($dbh, $temp))}) {
        my ($table, $field, @types) = @$row;
        my $t = $tables{$table} or next;
        my $f = $t->{fields}->{$field} = {%{$self->field_facts(@types)}, table => $table, name => $field};
        # a base table's default shows through a view
        delete @{$f}{qw/db_fills db_refuses_value db_fills_after_insert auto_increment/} if $t->{view};
    }

    for my $row (@{$self->_rows($dbh, $self->pk_sql($dbh, $temp))}) {
        my ($table, $field) = @$row;
        my $t = $tables{$table} or next;
        push @{$t->{pk} //= []} => $field;
    }

    $self->_add_unique(\%tables, $self->_keys_by_table($self->_unique_rows($dbh, $temp)));
    $self->_add_fks(\%tables, $self->_keys_by_table($self->_rows($dbh, $self->fk_sql($dbh, $temp))));

    return \%tables;
}

=pod

=over 4

=item \%table = $dialect->scan_temp($dbh, $name)

Returns the map record of the temporary table or view C<$name>, with C<temp>
set to 1. Returns undef if the session has no temporary table or view with
that name. By default it calls
C<scan()> with C<$name>.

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

=item \%field = $dialect->field_facts($db_type, $base_db_type, $db_fills, $db_refuses_value, $db_fills_after_insert)

Returns the map's facts about a field, built from a scan row.

B<Arguments:>

=over 4

=item 1.

$db_type - Required: The field's type as the database names it.

=item 2.

$base_db_type - Optional: The type a user-defined type (such as a domain) stands for.

=item 3.

$db_fills - Optional: True when the database fills the field when an insert leaves it out.

=item 4.

$db_refuses_value - Optional: True when the database rejects an explicit value for it.

=item 5.

$db_fills_after_insert - Optional: True when the database fills the field after the insert, too late for C<RETURNING> to report it.

=back

    my $title = $dialect->field_facts('character varying(255)');
    # type 'character varying', size 255, affinity 'string'

    my $id = $dialect->field_facts('integer', undef, 1);
    # type 'integer', affinity 'numeric', db_fills 1

    my $quantity = $dialect->field_facts('quantity', 'integer');
    # a domain over integer: type 'quantity', affinity 'numeric' from its base type

The facts:

=over 4

=item * C<db_type>: as given.

=item * C<type>: the lowercased base name, without sizes, array markers, C<unsigned>, or C<zerofill>.

=item * C<size>: the leading number inside the first parentheses, when a number is there.

=item * C<affinity>: the result of C<affinity()> for C<$base_db_type>, or for C<$db_type> when no base type is given.

=item * C<db_fills>, C<db_refuses_value>, C<db_fills_after_insert>: 1 when given true, and absent otherwise.

=back

=back

=cut

sub field_facts {
    my $self = shift;
    my ($db_type, $base, $fills, $refuses, $after) = @_;

    my ($type, $size) = $self->_base_type($db_type);
    my %field = (db_type => $db_type, type => $type, affinity => $self->affinity(defined($base) ? $base : $db_type));
    $field{size}                  = $size if defined $size;
    $field{db_fills}              = 1     if $fills;
    $field{db_refuses_value}      = 1     if $refuses;
    $field{db_fills_after_insert} = 1     if $after;

    return \%field;
}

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

=item $affinity = $dialect->affinity($db_type)

Returns the type's affinity: C<string>, C<numeric>, C<binary>, or C<boolean>.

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

Dates, times, JSON, UUIDs, and any type it does not know are C<string>.

=item 2.

C<bit> is C<string>: neither PostgreSQL's bit strings nor MySQL's raw bytes compare as numbers.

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
sub _server_facts { (server_version => $_[0]->_server_version($_[1])) }

# A dialect that can read the namespace and the scan cache key in one query overrides this.
sub _namespace_and_scan_key {
    my $self  = shift;
    my ($dbh) = @_;
    my $ns    = $self->namespace($dbh);
    return (undef, undef) unless defined $ns;
    return ($ns,   $self->scan_cache_key($dbh, $ns));
}

sub _server_version {
    my $class     = shift;
    my ($dbh)     = @_;
    my ($version) = $dbh->selectrow_array('SELECT version()');
    return $class->_version_number($version);
}

sub _version_number {
    my $class = shift;
    my ($string) = @_;
    my ($major, $minor, $patch) = ($string // '') =~ m/(\d+)\.(\d+)(?:\.(\d+))?/ or return undef;
    return $major * 1_000_000 + $minor * 1_000 + ($patch // 0);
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

    my ($type) = $self->_base_type($db_type);
    return $AFFINITY{$type} if $AFFINITY{$type};
    return $AFFINITY{$1}    if $type =~ m/^(?:tiny|small|medium|big|long|var|u)(.+)$/ && $AFFINITY{$1};
    return undef;
}

sub _rows {
    my $self = shift;
    my ($dbh, $sql) = @_;
    my $rows = $dbh->selectall_arrayref($sql);
    $self->text_from_db(@$_) for @$rows;
    return $rows;
}

sub _base_type {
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

sub _unique_rows {
    my $self = shift;
    my ($dbh, $temp) = @_;
    return $self->_rows($dbh, $self->unique_sql($dbh, $temp));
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
            next if grep { !defined($_) || !$t->{fields}->{$_} } @fields;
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

sub _inline_pk { () }

# Replaces a column's db_type, identity, and collate with the values for this dialect, in place. Each may be one
# value for every dialect, or a hash of values per dialect. $what identifies the column in error messages.
sub _resolve_column {
    my $self = shift;
    my ($column, $what) = @_;
    $column->{db_type} = $self->column_type($column);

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

sub _only_temp {
    my $self = shift;
    my ($method, %opts) = @_;
    croak "$method() is for temporary tables and views only (pass temp => 1)" unless $opts{temp};
}

sub _column_sql {
    my $self = shift;
    my ($table, $field, $inline) = @_;
    return $self->quote_identifier($field->{name}) . ' ' . $self->_literal_sql($field->{sql}) if exists $field->{sql};
    my $parts = $self->_column_parts($table, $field, $inline);
    return join ' ' => grep { length } $parts->{name}, $parts->{type}, @{$parts->{value}}, $parts->{null}, @{$parts->{rest}};
}

sub _column_parts {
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
    push @value => 'DEFAULT ' . $self->_default_sql($field)                       if exists $field->{default};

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
    my $spacer = '    ';

    # The leading key columns get their own lines, aligned by name and type only.
    my %key = map { $_ => 1 } @{$spec->{pk} // []}, keys %$inline;
    my (@lead, @rows);
    for my $field (@{$spec->{columns}}) {
        my $row     = exists($field->{sql}) ? {name => $self->quote_identifier($field->{name}), literal => $self->_literal_sql($field->{sql})} : $self->_column_parts($table, $field, $inline);
        my $leading = !@rows && !$row->{literal} && $key{$field->{name}};
        push @{$leading ? \@lead : \@rows} => $row;
    }

    my @parts   = grep { !$_->{literal} } @lead, @rows;
    my $w       = sub { my $max = 0; length($_) > $max and $max = length($_) for @_; $max };
    my $name_w  = $w->(map { $_->{name} } @lead, @rows);
    my $type_w  = $w->(map { $_->{type} } @parts);
    my $value_w = $w->(map { join ' ' => @{$_->{value}} } grep { !$_->{literal} } @rows);
    my $null_w  = $w->(map { $_->{null} } grep { !$_->{literal} } @rows);
    my $pad     = sub { my ($text, $width) = @_; $width ? sprintf("%-*s", $width, $text) . $spacer : '' };

    my $line = sub {
        my ($row, $lead) = @_;
        return $pad->($row->{name}, $name_w) . $row->{literal} if $row->{literal};
        my $start = $pad->($row->{name}, $name_w) . $pad->($row->{type}, $type_w);
        return ($start . join ' ' => grep { length } @{$row->{value}}, $row->{null}, @{$row->{rest}}) =~ s/\s+\z//r if $lead;
        return ($start . $pad->(join(' ' => @{$row->{value}}), $value_w) . $pad->($row->{null}, $null_w) . join(' ' => @{$row->{rest}})) =~ s/\s+\z//r;
    };

    my @groups = grep { @$_ } [map { $line->($_, 1) } @lead], [map { $line->($_, 0) } @rows], [@$constraints];
    my @lines;
    for my $g (0 .. $#groups) {
        push @lines => '' if $g;
        for my $i (0 .. $#{$groups[$g]}) {
            my $last = $g == $#groups && $i == $#{$groups[$g]};
            push @lines => '    ' . $groups[$g]->[$i] . ($last ? '' : ',');
        }
    }
    return "(\n" . join("\n" => map { length($_) ? $_ : '' } @lines) . "\n)";
}

sub _constraint_sql {
    my $self = shift;
    my ($name, $sql) = @_;
    return defined($name) ? "CONSTRAINT " . $self->quote_identifier($name) . " $sql" : $sql;
}

sub _index_sql {
    my $self = shift;
    my ($table, $indexes) = @_;
    my $i = 0;
    return map {
        my $index = $_;
        $index->{sql} // do {
            my $name  = $index->{name} // "${table}_idx_" . ++$i;
            my $using = defined($index->{using}) ? ' ' . $self->index_using_sql($index->{using}) : '';
            my $cols  = ref($index->{using})     ? ''                                            : " (" . join(', ' => map { $self->quote_identifier($_) } @{$index->{columns}}) . ")";
            "CREATE " . ($index->{unique} ? 'UNIQUE ' : '') . "INDEX " . $self->quote_identifier($name) . " ON " . $self->quote_identifier($table) . "$using$cols";
        };
    } @$indexes;
}

sub _dialect_indexes {
    my $self = shift;
    my ($table, $spec, $temp) = @_;

    my $entry = sub {
        my ($base, $by, $what) = @_;
        my ($found, $value) = $self->pick_entry($by);
        return $base unless $found;
        return       unless defined $value;
        return {%$base, %$value}                                                                                                           if ref($value) eq 'HASH';
        croak "$what gives the " . $self->name . " dialect the index's SQL, which a temporary table cannot take. Give it options or undef" if $temp;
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

sub _sequence_sql { () }

# Names the table, trigger, or sequence a dialect writes for an identity column. The hash of the table and column keeps
# two pairs that join to the same text apart (run.x_ord and run_x.ord), and stays the same for the same pair.
sub _identity_helper_name {
    my $self = shift;
    my ($table, $column, $kind) = @_;
    my $key = "$table\0$column";
    utf8::encode($key);
    return "${table}_${column}_${kind}_" . substr(sha1_hex($key), 0, 8);
}

sub _default_sql {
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
