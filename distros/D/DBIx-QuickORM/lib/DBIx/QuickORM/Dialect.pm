package DBIx::QuickORM::Dialect;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;
use Scalar::Util qw/blessed weaken/;
use DBI();
use POSIX();

use Object::HashBase qw{
    <server_version
    <dbh
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect - Base for the per-database facts and session setup.

=head1 DESCRIPTION

A dialect holds what the ORM needs to know about one database: quoting,
savepoints, C<RETURNING>, bind limits, error codes, session setup, and how to
scan the schema. Each supported database has one under
C<DBIx::QuickORM::Dialect::>. C<for_dbh> picks the one for a handle.

C<for_dbh> returns a dialect object for one connection. It holds the
server's version (C<server_version>), read once at connect, so a method can
depend on it, and a weak reference to the handle (C<dbh>). Methods that need no server fact also work on the class.

This base class holds the defaults most databases share: double-quoted
identifiers, savepoints, C<RETURNING> on every statement, and
C<current_schema()> as the namespace. A subclass overrides only what differs.

Every dialect provides C<init_session($dbh, $time_zone)>, which turns on
UTF-8 for the session and sets the session time zone where the database has
one. C<$time_zone> is a zone name such as C<UTC> or C<America/New_York>,
passed to the database as given, except that MySQL and MariaDB get C<UTC> as
C<+00:00>.

=head1 SYNOPSIS

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);
    $dialect->init_session($dbh, 'UTC');

    my $modern = $dialect->server_version >= 110000;    # PostgreSQL 11 or later

    my $sql = 'SELECT * FROM ' . $dialect->quote_identifier('users');

=head1 ATTRIBUTES

=over 4

=item $version = $dialect->server_version

The server's version as one integer, so versions compare with C<< >= >>:

=over 4

=item *

PostgreSQL: its own number, C<pg_server_version> (C<110000> is 11.0, C<90603>
is 9.6.3).

=item *

MySQL, MariaDB, SQLite, DuckDB: C<major * 1_000_000 + minor * 1_000 + patch>,
from the server's version string (C<8.0.36> is C<8000036>).

=back

Undef when the server's version string cannot be read.

=item $dbh = $dialect->dbh

The handle C<for_dbh> was given, held weakly. Undef for a dialect from
C<for_name>, which has no connection.

=back

=head1 PUBLIC METHODS

The examples use a Connection's dialect and handle, on PostgreSQL with the
C<users> and C<posts> tables of L<DBIx::QuickORM::Manual::Quickstart>:

    my $dialect = $orm->connection->dialect;
    my $dbh     = $orm->connection->dbh;

The C<My::Dialect> sketches show what a dialect overrides, as when a database
is added to the distribution. A subclass of your own cannot be registered:
C<for_dbh> picks only from the dialects that ship here.

=over 4

=item $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh)

The dialect object for a connected handle, chosen by driver name, with the
server's version read from the handle.

The chosen class may refine the choice from the server (C<dialect_for_dbh>).
L<DBD::MariaDB> gives the MariaDB dialect for a MariaDB server, the MySQL one
otherwise. An unsupported driver croaks, naming the supported ones.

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
    my ($dbh) = @_;

    my $driver = $dbh->{Driver}->{Name};
    my $name   = $DRIVERS{$driver} or croak "Unsupported database driver 'DBD::$driver', supported drivers are: " . join(', ' => map { "DBD::$_" } sort keys %DRIVERS);

    require "DBIx/QuickORM/Dialect/$name.pm";
    my $dialect = "DBIx::QuickORM::Dialect::$name"->dialect_for_dbh($dbh);
    my $self = $dialect->new(server_version => $dialect->_server_version($dbh), dbh => $dbh);
    weaken($self->{+DBH});
    return $self;
}

=pod

=over 4

=item $dialect = DBIx::QuickORM::Dialect->for_name($name)

=item $dialect = DBIx::QuickORM::Dialect->for_name($name, $version)

A dialect object with no database, for writing SQL.

    my $newest = DBIx::QuickORM::Dialect->for_name('postgresql');
    my $pg96   = DBIx::QuickORM::Dialect->for_name('PostgreSQL', '9.6');

    my $version = $pg96->server_version;    # 90600

    # Identity columns need PostgreSQL 10, so only $newest writes one
    my $identity = $newest->identity_sql('posts', {name => 'id'}, 0);

C<$name> is one of
C<postgresql>, C<mysql>, C<mariadb>, C<sqlite>, or C<duckdb> (any case), and
C<$version> a version string such as C<'10.6'>, read by C<version_number>.
Without a version, the newest server is assumed, so no feature is refused
for age. Croaks for another name or an unreadable version.

=item $number = $dialect->version_number($string)

A version string as C<server_version> holds it.

    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb');

    my $full  = $mariadb->version_number('10.6.2');    # 10006002
    my $short = $mariadb->version_number('8');         # 8000000
    my $none  = $mariadb->version_number('beta');      # undef

C<major * 1_000_000 + minor * 1_000 + patch> by default, missing parts 0.
Undef when the string starts with no number. PostgreSQL numbers its versions
its own way (see L<DBIx::QuickORM::Dialect::PostgreSQL>).

=back

=cut

my %NAMES = (postgresql => 'PostgreSQL', mysql => 'MySQL', mariadb => 'MariaDB', sqlite => 'SQLite', duckdb => 'DuckDB');

use constant NEWEST_VERSION => 999_999_999;

sub for_name {
    my $class = shift;
    my ($key, $version) = @_;
    my $name = $NAMES{lc($key // '')} or croak "Unknown dialect '" . ($key // 'undef') . "', one of: " . join(', ' => sort keys %NAMES);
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

The dialect's short name, the last part of its class, such as C<PostgreSQL>,
for messages.

=item $class = $dialect->dialect_for_dbh($dbh)

The dialect to use for this handle: the dialect itself, unless a subclass
looks at the server.

=item $char = $dialect->quote_char

The character that quotes identifiers. C<"> by default.

=item $bool = $dialect->supports_savepoints

Whether the database has savepoints, so transactions can nest. True by
default.

=item $bool = $dialect->supports_isolation

Whether C<begin_sql> can set a transaction isolation level. False by default
(SQLite, DuckDB). Where it is true, a transaction states a level every time it
opens (see L<DBIx::QuickORM::Manual::Transactions/ISOLATION>).

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

Whether C<INSERT>, C<UPDATE>, and C<DELETE> take a C<RETURNING> clause. True
by default.

=item $bool = $dialect->having_uses_alias

Whether a C<having> naming a computed column sends that name to the database.
False by default: the SQL builder writes the column's SQL in its place, which
works everywhere (PostgreSQL rejects a select alias in C<HAVING>, and SQLite
lets a table column of the same name win over it).

=item $n = $dialect->bind_limit

The most binds one statement may hold. 999 by default, the lowest limit of
the supported databases (SQLite before 3.32.0).

=item ($parser, $formatter) = $dialect->datetime_format

=item ($parser, $formatter, \%instants) = $dialect->datetime_format

How the database's dates and timestamps are read and written: a parser and a
formatter, then an optional map of instant types.

    my ($parser, $formatter, $instants) = $dialect->datetime_format;
    # $parser:    'DateTime::Format::Pg', the class that parses values read
    # $formatter: 'DateTime::Format::Pg', the class that formats values sent
    # $instants:  undef: PostgreSQL returns only the first two

    require DateTime::Format::Pg;
    my $when = $parser->parse_timestamp('2026-11-30 12:34:56');
    my $sent = $formatter->format_timestamp($when);    # '2026-11-30 12:34:56'

A dialect overrides it to name its own (a sketch):

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    # TIMESTAMP stores an instant, DATETIME does not
    sub datetime_format { ('DateTime::Format::MySQL', 'DateTime::Format::MySQL', {timestamp => 1}) }

C<$parser> and C<$formatter> are L<DateTime::Format> class names,
L<DateTime::Format::Pg> for both by default. C<$formatter> may be undef:
L<DBIx::QuickORM::Type::DateTime> then formats values itself (SQLite).

The third value is returned only by a dialect with base types that have no
zone in their name but still store an instant (MySQL's
C<< {timestamp => 1} >>). None by default.

=item $bool = $dialect->supports_temp_views

Whether the database has temporary views. True by default.

=item $bool = $dialect->temp_ddl_transactional

Whether a rollback undoes creating or dropping a temporary table, as it does
other work. True by default. Where it is false (the MySQL family) the
Connection drops a rolled-back temporary table itself, and holds back a drop
until the outermost transaction commits.

=item @keys = $dialect->db_type_keys

The keys a per-database value (a field's C<db_type> or C<collate>, a
C<schema_sql> or C<view_sql> entry) is looked up by, in order.

    my @keys = $dialect->db_type_keys;    # ('postgresql', 'any')

    my $mariadb = DBIx::QuickORM::Dialect->for_name('mariadb');
    my @mariadb = $mariadb->db_type_keys;    # ('mariadb', 'any_mysql', 'any')

The lowercased C<name>, then C<any> by default. The MySQL family puts
C<any_mysql> between.

=item $why = $dialect->unsupported

Why QuickORM cannot use this server, or undef when it can. Connecting croaks
with it.

    my $why = $dialect->unsupported;    # undef

MariaDB needs 10.5 and SQLite 3.35, the first versions with C<RETURNING>.
Undef for every other database, and for a dialect with no server version.

=back

=cut

sub name                      { ((ref($_[0]) || $_[0]) =~ m/(\w+)$/)[0] }
sub dialect_for_dbh           { $_[0] }
sub unsupported               { undef }
sub quote_char                { '"' }
sub supports_savepoints       { 1 }
sub supports_isolation        { 0 }
sub supports_returning_insert { 1 }
sub supports_returning_update { 1 }
sub supports_returning_delete { 1 }
sub having_uses_alias         { 0 }
sub bind_limit                { 999 }
sub datetime_format           { ('DateTime::Format::Pg', 'DateTime::Format::Pg') }
sub supports_temp_views       { 1 }
sub temp_ddl_transactional    { 1 }
sub db_type_keys              { (lc $_[0]->name, 'any') }

=pod

=over 4

=item @sql = $dialect->begin_sql

=item @sql = $dialect->begin_sql($level)

The statements that open a root transaction: C<BEGIN> by default.

    my @plain = $dialect->begin_sql;                    # ('BEGIN')
    my @level = $dialect->begin_sql('SERIALIZABLE');    # ('BEGIN ISOLATION LEVEL SERIALIZABLE')

    # MySQL sets the level in a statement of its own
    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my @steps = $mysql->begin_sql('SERIALIZABLE');      # ('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE', 'BEGIN')

C<$level> is an upper-case isolation level, such as C<SERIALIZABLE>. The
Connection passes one for every root transaction where the dialect
C<supports_isolation>, and none for C<< isolation => 'server' >>. The base
croaks when one is given: the database has no level to set (SQLite, DuckDB).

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

C<$name> quoted with C<quote_char>, doubling any quote character inside it.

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

=over 4

=item $ns = $dialect->namespace($dbh)

The namespace the connection works in, or undef when it has none.
C<current_schema()> by default.

    my $ns = $dialect->namespace($dbh);    # 'public' in a new PostgreSQL database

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

Lets go of a handle a forked child inherited without closing the parent's
session.

    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        $dialect->release_inherited($dbh);    # leaves the parent's session alone
        exit 0;
    }
    waitpid($pid, 0);

    my ($still) = $dbh->selectrow_array('SELECT 1');    # the parent's handle still works

Sets C<InactiveDestroy> by default.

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

Whether another connection, from this process or a forked child, reaches the
same data as this handle. True by default.

=item $bool = $dialect->supports_async

Whether a query can run on the handle without waiting for it. False by
default.

A dialect that says true also provides C<async_prepare_attrs> (the C<prepare>
attributes for such a statement, which is executed once),
C<async_ready($dbh, $sth)>, C<async_result($dbh, $sth)> (waits for the
result), and C<cancel_async($dbh, $sth)>:

    my $async = $dialect->supports_async;    # true on PostgreSQL

    my $sth = $dbh->prepare('SELECT count(*) FROM users', $dialect->async_prepare_attrs);
    $sth->execute;    # returns at once

    my $done = $dialect->async_ready($dbh, $sth);    # true once the result is in

    $dialect->async_result($dbh, $sth);              # waits for it
    my ($count) = $sth->fetchrow_array;

    my $slow = $dbh->prepare('SELECT pg_sleep(10)', $dialect->async_prepare_attrs);
    $slow->execute;
    $dialect->cancel_async($dbh, $slow);             # gives up on it

On PostgreSQL, cancelling a query inside a transaction aborts the transaction.

=back

=cut

sub supports_second_connection { 1 }

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Which database a scan of this handle describes, as a string, or undef when no
other connection could see the same tables. The Connection keys its scan cache
by it (see L<DBIx::QuickORM::Connection/"The scan cache">).

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

By default it joins the driver, the DSN (C<< $dbh->{Name} >>, holding the host,
port or socket, and database), the user name, and the namespace. A dialect
adds whatever else changes what its scan sees (a sketch):

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    # Sessions with different search paths see different tables
    sub scan_cache_key {
        my $self = shift;
        my ($dbh, $namespace) = @_;
        my ($path) = $dbh->selectrow_array('SHOW search_path');
        return join "\0" => $self->SUPER::scan_cache_key($dbh, $namespace), $path;
    }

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

=item $dialect->text_from_db(@values)

=item $dialect->text_to_db(@values)

Convert text in place, as it is fetched from the database and before it is
sent, for drivers that do not exchange character strings themselves. Both do
nothing by default.

A dialect for a driver that exchanges UTF-8 bytes converts them (a sketch,
as DuckDB's does):

    package My::Dialect;
    use parent 'DBIx::QuickORM::Dialect';

    # The driver returns UTF-8 bytes, and sends a string's internal buffer as is

    sub text_from_db { shift; utf8::decode($_) for grep { defined } @_; return }
    sub text_to_db   { shift; utf8::upgrade($_) for grep { defined } @_; return }

    package main;

    my @row = ("caf\xC3\xA9", undef);
    My::Dialect->new->text_from_db(@row);    # $row[0] is now "caf\x{e9}"

Callers pass only text, never values of binary fields.

=back

=cut

sub text_from_db { }
sub text_to_db   { }

=pod

=over 4

=item $attrs = $dialect->binary_bind_attrs

The C<bind_param> attributes for a binary value. C<< {TYPE => SQL_BLOB} >> by
default.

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

The C<bind_param> attributes for a value going to the field (a map field
record, or undef): C<binary_bind_attrs> for a field of C<binary> affinity,
otherwise undef.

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

The value the database generated for the field by the last insert.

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

=over 4

=item \%kinds = $dialect->native_error_kinds

Native error codes mapped to error kinds. Empty by default.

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

The kind of a database error (see L<DBIx::QuickORM::Exception::DB>), or undef.

    eval { $dbh->do('INSERT INTO users (name) VALUES (NULL)') };
    my $kind = $dialect->error_kind($dbh->err, $dbh->state, $dbh->errstr);    # 'not_null_violation'

The native code is looked up in C<native_error_kinds> first, then the
SQLSTATE. C<$errstr> is unused here. The SQLSTATEs known:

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

# {{{ Temporary tables and views

=pod

=over 4

=item @sql = $dialect->create_table_sql($name, \%spec, temp => $bool, foreign_keys => \@fks, pretty => $bool)

The statements that create a table, temporary with C<< temp => 1 >>.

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

C<@sql> holds these two statements, each without a closing semicolon:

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

C<%spec> is a L<DBIx::QuickORM::SchemaBuilder::Table> spec with every
column's C<db_type> and C<collate> resolved to a string. C<pk> is undef for
no primary key. Each index takes C<columns>, and may take C<name>, C<unique>,
C<using> (see C<index_using_sql>), and C<dialect> (per-database options or
SQL). A column's C<indexed> adds an index on it. Each unique key takes
C<columns> and each check C<sql>, and both may take a C<name>. See
L<DBIx::QuickORM::SchemaBuilder::Table/add_index> for the index options.

With C<< pretty => 1 >>, each column and table constraint is on a line of its
own, and the columns line up within the table: name, type, the value
(default, identity, or generated), C<NOT NULL>, then the rest. A part no
column has takes no room. The leading key or identity columns line up only
by name and type, with a blank line after them, and a blank line comes
before the table constraints. A column given as SQL is its name, then the
SQL as given, which takes no part in the alignment past the name.

A column's C<default> is a plain value (quoted by C<quote_literal>), a
reference to literal SQL, or an C<sql()> marker (its binds written in as
literals). A column's C<generated> and C<check> are literal SQL in the same
forms. Its C<not_null> makes it C<NOT NULL>.

C<@fks> are the foreign keys to declare in the table, as C<foreign_key_sql>
takes them. A temporary table takes none: its references are links in the
map only, so it croaks when given some. Keys between tables that reference
each other are added afterwards with C<add_foreign_key_sql>.

Indexes follow the C<CREATE TABLE> as C<CREATE INDEX> statements, named
C<${name}_idx_N> unless given a name.

=back

=cut

sub create_table_sql {
    my $self = shift;
    my ($name, $spec, %opts) = @_;
    my $temp = $opts{temp} ? 1 : 0;
    my $fks  = $opts{foreign_keys} // [];
    croak "A temporary table writes no foreign keys; its references are links in the map only" if $temp && @$fks;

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
    return ($self->_sequence_sql($name, $spec, $temp), "$create $q $body", @indexes);
}

=pod

=over 4

=item $sql = $dialect->foreign_key_sql(\%fk)

=item $sql = $dialect->add_foreign_key_sql($table, \%fk)

A C<FOREIGN KEY> constraint, and the C<ALTER TABLE> that adds one to a table
already created (for keys between tables that reference each other).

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

C<%fk> is C<< {columns => [...], table => $other, their_columns => [...],
name => $name, on_delete => $action, on_update => $action} >>, the name and
actions optional. An action is C<cascade>, C<set null>, C<set default>, C<restrict>,
or C<no action>, in any case.

=item $sql = $dialect->fk_action_sql($action)

An action as SQL, upper case. Croaks for any other.

=item $db_type = $dialect->column_type(\%column)

A builder column's type on this database: its C<db_type> through
C<pick_value>, else its loaded C<type>'s C<db_type_for>. Croaks when neither
gives one.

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


=item $value = $dialect->pick_value($value)

=item $value = $dialect->pick_value({postgresql => $v, any_mysql => $v, any => $v, ...})

A value as given, or from a per-database hash the first defined entry
C<db_type_keys> names, or undef when it has none. Column types and
collations are chosen this way.

    my $plain = $dialect->pick_value('text');    # 'text'

    my $json = $dialect->pick_value({
        postgresql => 'jsonb',
        any_mysql  => 'json',
        any        => 'text',
    });    # 'jsonb' on PostgreSQL, 'json' on MySQL and MariaDB, 'text' elsewhere


=item ($found, $value) = $dialect->pick_entry(\%by_dialect)

The first entry C<db_type_keys> names that exists, even undef, and a true
C<$found>, or an empty list when none does. Per-database SQL is chosen this
way, where undef means "not on this database".

    my %by_dialect = (
        postgresql => undef,
        any        => 'CREATE INDEX posts_views ON posts (views)',
    );

    my ($found, $sql) = $dialect->pick_entry(\%by_dialect);    # (1, undef): skip it on PostgreSQL
    my @none = $dialect->pick_entry({sqlite => 'VACUUM'});      # (): no entry for PostgreSQL


=item @keys = DBIx::QuickORM::Dialect->dialect_keys

The keys a per-database value may use: C<postgresql>, C<mysql>, C<mariadb>,
C<sqlite>, C<duckdb>, C<any_mysql> (MySQL and MariaDB), and C<any> (every
database).

=item (\%sql, \%options) = DBIx::QuickORM::Dialect->dialect_pairs($what, \@args, options => \@names, code => $bool)

C<@args> as C<< dialect => $sql >> pairs mixed with the named options,
checked.

    my ($sql, $options) = DBIx::QuickORM::Dialect->dialect_pairs(
        'schema_sql()',
        [
            postgresql => 'CREATE EXTENSION citext',
            any        => undef,
            after      => 1,
        ],
        options => ['after'],
    );

    my $pg    = $sql->{postgresql};    # 'CREATE EXTENSION citext'
    my $after = $options->{after};     # 1

Each dialect key may come once, and each value must be a string, a
reference to one, undef, or with C<code> a code reference. Anything else
croaks. C<$what> names the caller in errors.

=item $sql = $dialect->setting_sql($name, $value)

A session setting: C<SET $name = $value>, a number as is and anything else
quoted.

    my $timeout = $dialect->setting_sql(statement_timeout => 5000);    # SET statement_timeout = 5000
    my $path    = $dialect->setting_sql(search_path => 'app');         # SET search_path = 'app'


=item @sql = $dialect->extension_sql($name)

The statements that add an extension. Croaks by default: only PostgreSQL and
DuckDB have extensions.

=item @sql = $dialect->create_enum_sql($name, \@values)

The statements that create an enum type: C<CREATE TYPE ... AS ENUM> by
default, none where enums are written into the column.

    my @sql = $dialect->create_enum_sql(mood => ['happy', 'sad']);
    # CREATE TYPE "mood" AS ENUM ('happy', 'sad')


=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values, temp => $bool)

A column of the enum's type: its column type, and the check expression when
the column is constrained text (temporary tables, SQLite), otherwise undef.

    # the column 'status' of the enum type 'post_status'
    my ($type, $check) = $dialect->enum_column('status', 'post_status', ['draft', 'live']);
    # '"post_status"' and undef

    my ($temp_type, $temp_check) = $dialect->enum_column('status', 'post_status', ['draft', 'live'], temp => 1);
    # 'text' and q{"status" IN ('draft', 'live')}

By default the named type, or for a temporary table C<text> with the check,
since a type created for it would outlive the table.

=item $field = $dialect->rowid_alias(\%spec)

The field of a built table spec that the database fills as its row id, or
undef: SQLite's single C<integer> primary key. Undef by default.

=item $sql = $dialect->collate_sql($collation)

C<COLLATE> and the name. PostgreSQL quotes it as an identifier.

=item $sql = $dialect->quote_literal($value)

C<$value> as an SQL string literal, or C<NULL> for undef, with no database
handle.

    my $text = $dialect->quote_literal("it's");    # 'it''s'
    my $null = $dialect->quote_literal(undef);     # NULL

Single quotes are doubled by default. The MySQL family escapes with
backslashes instead, as its default mode reads them (see
L<DBIx::QuickORM::Dialect::MySQL>).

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
    croak "'$want' is not a foreign key action, use one of: " . join(', ' => map { "'$_'" } sort keys %FK_ACTION) unless $FK_ACTION{$want};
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

sub column_type {
    my $self    = shift;
    my ($field) = @_;
    my $given   = defined($field->{db_type}) ? $self->pick_value($field->{db_type}) : undef;
    return $given if defined $given;
    my $type    = $field->{type};
    my $db_type = $type ? $type->db_type_for($self) : undef;
    return $db_type if defined $db_type;
    croak "The column '$field->{name}' has no type for " . $self->name . ": give it a 'db_type'" . ($type ? " ($type names none)" : '');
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

C<CREATE VIEW>, or C<CREATE TEMPORARY VIEW> with C<< temp => 1 >>, which
croaks where the database has no temporary views.

    my $view = $dialect->create_view_sql(popular => 'SELECT * FROM posts WHERE views > 10');
    # CREATE VIEW "popular" AS SELECT * FROM posts WHERE views > 10

    my $temp = $dialect->create_view_sql(
        recent => 'SELECT * FROM posts ORDER BY id DESC LIMIT 10',
        temp   => 1,
    );
    $dbh->do($temp);


=item $sql = $dialect->create_table_as_sql($name, $select_sql, temp => 1)

=item $sql = $dialect->insert_select_sql($name, $select_sql, \@columns)

C<CREATE TEMPORARY TABLE ... AS> the query (croaking without
C<< temp => 1 >>), and C<INSERT INTO> the table from it, into C<@columns>
when given. The query keeps its placeholders: both take binds.

    my $create = $dialect->create_table_as_sql(
        busy => 'SELECT id, title FROM posts WHERE views > ?',
        temp => 1,
    );
    $dbh->do($create, undef, 100);

    my $add = $dialect->insert_select_sql('busy', 'SELECT id, title FROM posts WHERE user_id = ?', ['id', 'title']);
    $dbh->do($add, undef, 1);


=item @sql = $dialect->drop_sql($name, $kind, \%spec, temp => 1)

The statements that drop a temporary table (C<$kind> C<table>, with its
builder's spec when it had one, or undef) or view (C<view>): one C<DROP> by
default. Croaks without C<< temp => 1 >>.

    my @table = $dialect->drop_sql('busy', 'table', undef, temp => 1);    # ('DROP TABLE "busy"')
    my @view  = $dialect->drop_sql('recent', 'view', undef, temp => 1);   # ('DROP VIEW "recent"')

The name is not qualified: run them on the handle that created the temporary
objects, right after, so no permanent table of the same name is dropped.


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

C<$bytes> as a literal for a view's SQL. The base croaks: each
dialect provides its own.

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

The clause that makes a column an identity (C<identity> in its spec), or
undef when declaring the column is enough.

    my $field = {
        name     => 'id',
        db_type  => 'integer',
        identity => 1,
    };

    my $pg = DBIx::QuickORM::Dialect->for_name('postgresql');
    my $pg_sql = $pg->identity_sql('posts', $field, 0);          # GENERATED BY DEFAULT AS IDENTITY

    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my $mysql_sql = $mysql->identity_sql('posts', $field, 0);    # AUTO_INCREMENT

C<$inline_pk> is true when the column declares the primary key itself (see
C<_inline_pk>). Croaks by default.

=item $sql = $dialect->generated_sql($expression)

The clause that makes a column generated from C<$expression>:
C<GENERATED ALWAYS AS ($expression) STORED> by default.

=item $sql = $dialect->index_using_sql($type)

The clause that picks an index type, for C<add_index>'s C<using>. Croaks by
default: SQLite and DuckDB have no index types.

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

PostgreSQL writes a name as given, MySQL in upper case (C<USING BTREE>).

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

# }}} Temporary tables and views

=pod

=over 4

=item \%tables = $dialect->scan($dbh)

=item \%tables = $dialect->scan($dbh, $temp)

Scans the tables and views of the connection's namespace and returns them as
plain map data.

    my $tables = $dialect->scan($dbh);
    my $posts  = $tables->{posts};

With C<$temp>, PostgreSQL, SQLite, and DuckDB scan only the temporary table
or view of that name instead (see C<scan_temp>). The MySQL family ignores
C<$temp> and scans the namespace. Every table's record has C<fields>, C<pk>, C<unique>,
and C<fk>. For the C<users> and C<posts> tables, C<$tables> holds this, with
only some of each table's fields shown:

    {
        posts => {
            fields => {
                id => {
                    table    => 'posts',
                    name     => 'id',
                    affinity => 'numeric',
                    db_type  => 'integer',
                    type     => 'integer',
                    db_fills => 1,    # SERIAL: the database fills it
                },
                title => {
                    table    => 'posts',
                    name     => 'title',
                    affinity => 'string',
                    db_type  => 'text',
                    type     => 'text',
                },
            },
            pk     => ['id'],    # key order, or undef when there is none
            unique => [],        # each sorted, and the primary key is not repeated
            fk     => {users => [{user_id => 'id'}]},
        },
        users => {
            fields => {
                email => {
                    table    => 'users',
                    name     => 'email',
                    affinity => 'string',
                    db_type  => 'text',
                    type     => 'text',
                },
            },
            pk     => ['id'],
            unique => [['email']],
            fk     => {users => [{referred_by => 'id'}]},
        },
    }

A view's record also has C<view> set to 1, and a materialized view's
C<materialized> too. A view's fields never have C<db_fills> or
C<db_refuses_value>. Temporary tables and system tables are left out. So are
partial and expression unique indexes, since they do not make their columns
unique across all rows.

The scan runs one query per kind of metadata (DuckDB two for unique keys).
Each dialect provides the SQL through these methods, each given the handle
and C<$temp> (undef for the namespace scan):

=over 4

=item C<tables_sql>: C<(table, kind)> rows. C<kind> is undef for a table, C<view>, or C<materialized>.

=item C<fields_sql>: C<(table, field, db_type, base_db_type, db_fills, db_refuses_value)> rows. C<base_db_type> is the type a user-defined type stands for, or undef. The last two are true or undef (see C<field_facts>).

=item C<pk_sql>: C<(table, field)> rows in key order.

=item C<unique_sql>: C<(table, key, field)> rows, with an undef field for a key that does not cover whole columns.

=item C<fk_sql>: C<(table, key, field, other_table, other_field)> rows in key order, with an undef other field for a key on the other table's primary key.

=back

Each runs as is:

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, undef));
    # [['posts', 'id'], ['users', 'id']]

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
        delete @{$f}{qw/db_fills db_refuses_value/} if $t->{view};    # a base table's default shows through a view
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

The map record of the temporary table or view C<$name>, marked C<temp>, or
undef when the session has none by that name.

    $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

    my $scratch = $dialect->scan_temp($dbh, 'scratch');    # its record, with temp => 1
    my $none    = $dialect->scan_temp($dbh, 'missing');    # undef

By default it is C<scan> given C<$name>.

The MySQL family reads C<SHOW COLUMNS> instead, which also finds a permanent
table and croaks for a missing name. Pass it only the name of a temporary
table created on that handle.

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

=item \%field = $dialect->field_facts($db_type, $base_db_type, $db_fills, $db_refuses_value)

The map's facts about a field.

    my $title = $dialect->field_facts('character varying(255)');
    # type 'character varying', size 255, affinity 'string'

    my $id = $dialect->field_facts('integer', undef, 1);
    # type 'integer', affinity 'numeric', db_fills 1

    my $quantity = $dialect->field_facts('quantity', 'integer');
    # a domain over integer: type 'quantity', affinity 'numeric' from its base type

The facts:

=over 4

=item C<db_type>: as given.

=item C<type>: the lowercased base name, without sizes, array markers, C<unsigned>, or C<zerofill>.

=item C<size>: the number the first parentheses start with, when they do.

=item C<affinity>: from C<$base_db_type> when given, otherwise from C<$db_type>.

=item C<db_fills>: 1 when the database fills the column when an insert leaves it out (a default, identity, serial, auto-increment, rowid alias, or generated column). Absent otherwise.

=item C<db_refuses_value>: 1 when the database rejects an explicit value for the column (PostgreSQL C<GENERATED ALWAYS AS IDENTITY>, generated columns). Absent otherwise.

=back

=back

=cut

sub field_facts {
    my $self = shift;
    my ($db_type, $base, $fills, $refuses) = @_;

    my ($type, $size) = $self->_base_type($db_type);
    my %field = (db_type => $db_type, type => $type, affinity => $self->affinity(defined($base) ? $base : $db_type));
    $field{size}             = $size if defined $size;
    $field{db_fills}         = 1     if $fills;
    $field{db_refuses_value} = 1     if $refuses;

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

C<string>, C<numeric>, C<binary>, or C<boolean>.

    my $string  = $dialect->affinity('varchar(20)');    # 'string'
    my $numeric = $dialect->affinity('bigint');         # 'numeric'
    my $binary  = $dialect->affinity('bytea');          # 'binary'
    my $unknown = $dialect->affinity('point');          # 'string'

Dates, times, JSON, and UUIDs are C<string>, and so is any type this does not
know. C<bit> is C<string>: PostgreSQL returns bit strings and MySQL raw
bytes, neither of which compares as a number.

=back

=cut

sub affinity {
    my $self = shift;
    my ($db_type) = @_;
    return $self->_known_affinity($db_type) // 'string';
}

=head1 PRIVATE METHODS

=over 4

=item $version = $class->_server_version($dbh)

The server's version for C<server_version>. By default C<SELECT version()>,
through C<_version_number>.

=item $version = $class->_version_number($string)

The first C<major.minor[.patch]> in the string as
C<major * 1_000_000 + minor * 1_000 + patch>, or undef when it has none, so
an unreadable version string does not refuse the connection.

=back

=cut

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

=pod

=over 4

=item $dialect->_null_socket($fd)

Points the file descriptor at F</dev/null>, so nothing this process does with
an inherited socket reaches the parent's session. Does nothing for undef or a
negative descriptor.

=back

=cut

sub _null_socket {
    my $self = shift;
    my ($fd) = @_;
    return unless defined($fd) && $fd >= 0;
    open(my $null, '+<', '/dev/null') or die "Could not open /dev/null: $!";
    POSIX::dup2(fileno($null), $fd) // die "Could not redirect the inherited database socket: $!";
}

=pod

=over 4

=item $affinity = $dialect->_known_affinity($db_type)

The affinity of a known type, ignoring case, sizes, and a C<tiny>, C<small>,
C<medium>, C<big>, C<long>, C<var>, or C<u> prefix, or undef for any other.

=back

=cut

sub _known_affinity {
    my $self = shift;
    my ($db_type) = @_;

    my ($type) = $self->_base_type($db_type);
    return $AFFINITY{$type} if $AFFINITY{$type};
    return $AFFINITY{$1}    if $type =~ m/^(?:tiny|small|medium|big|long|var|u)(.+)$/ && $AFFINITY{$1};
    return undef;
}

=pod

=over 4

=item \@rows = $dialect->_rows($dbh, $sql)

Every row of a scan query, as arrayrefs, each value passed through
C<text_from_db>.

=back

=cut

sub _rows {
    my $self = shift;
    my ($dbh, $sql) = @_;
    my $rows = $dbh->selectall_arrayref($sql);
    $self->text_from_db(@$_) for @$rows;
    return $rows;
}

=pod

=over 4

=item ($type, $size) = $dialect->_base_type($db_type)

The C<type> and C<size> of C<field_facts>.

=back

=cut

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

=pod

=over 4

=item \@rows = $dialect->_unique_rows($dbh, $temp)

The C<(table, key, field)> rows of the unique keys: C<unique_sql>'s rows by
default.

=back

=cut

sub _unique_rows {
    my $self = shift;
    my ($dbh, $temp) = @_;
    return $self->_rows($dbh, $self->unique_sql($dbh, $temp));
}

=pod

=over 4

=item \%keys = $dialect->_keys_by_table(\@rows)

Groups C<(table, key, ...)> rows as C<< {table => {key => [[...], ...]}} >>,
keeping row order within each key.

=back

=cut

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

=pod

=over 4

=item $dialect->_add_unique(\%tables, \%keys)

=item $dialect->_add_fks(\%tables, \%keys)

Turn grouped C<unique_sql> and C<fk_sql> rows into each table's C<unique> and
C<fk>, sorted and without duplicates.

A unique key with an undef field, or a field the table does not have, is left
out. A foreign key with undef other fields is used only when the other table
was scanned and its primary key has as many fields. It then points at that
key.

=back

=cut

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

            # An undef other field means the other table's primary key, in key order.
            # A key on a table with none is unusable.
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

=pod

=over 4

=item @columns = $dialect->_inline_pk(\%spec)

The primary key columns to declare on their column instead of in a
C<PRIMARY KEY> clause. None by default.

=item $dialect->_only_temp($method, %opts)

Croaks unless C<%opts> has a true C<temp>: C<create_table_as_sql> and
C<drop_sql> are for temporary tables and views only.

=item $why = $dialect->_too_old($minimum, $needs, $for)

For C<unsupported>: a message when C<server_version> is below C<$minimum>
(C<$needs> names that version, C<$for> the reason), otherwise undef. Undef
when the version is unknown.

=item $sql = $dialect->_column_sql($table, \%column, \%inline)

One column of C<create_table_sql>, or a column given as SQL (C<sql>, a
reference to SQL or an C<sql()> marker): its name, then the SQL as given.
C<%inline> holds the columns C<_inline_pk> named.

=item $sql = $dialect->_enum_check($column, \@values)

The check that a column holds one of the values, for databases or tables
without an enum type.

=item @sql = $dialect->_index_sql($table, \@indexes)

The index statements that follow the C<CREATE TABLE>. A dialect that declares
indexes inside it returns one arrayref of the definitions instead.

=item @sql = $dialect->_sequence_sql($table, \%spec, $temp)

Statements to run before the C<CREATE TABLE>: none by default.

=item \%parts = $dialect->_column_parts($table, \%column, \%inline)

A column's parts, for C<_column_sql> to join and the pretty layout to line
up: C<name>, C<type> (with its collation), C<value> (inline key, identity,
generated, default), C<null>, and C<rest> (unique, check).

=item $body = $dialect->_pretty_table_body($table, \%spec, \%inline, \@constraints)

The parenthesized body of a pretty C<CREATE TABLE>, as C<create_table_sql>
describes it.

=item $sql = $dialect->_constraint_sql($name, $sql)

C<$sql> as a named constraint (C<CONSTRAINT name ...>), or as is for an
undef name.

=item $sql = $dialect->_literal_sql($what)

Literal SQL from a reference to a string or an C<sql()> marker (its binds
written in as literals through C<quote_literal>), for a column's C<default>,
C<generated>, or C<check>, or the SQL of a column given as SQL.

=back

=cut

sub _inline_pk { () }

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
    push @value => $self->generated_sql($self->_literal_sql($field->{generated}))                                                           if defined $field->{generated};
    push @value => 'DEFAULT ' . (ref($field->{default}) ? $self->_literal_sql($field->{default}) : $self->quote_literal($field->{default})) if exists $field->{default};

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

    # The leading key or identity columns get their own lines, aligned by name and type only.
    my %key = map { $_ => 1 } @{$spec->{pk} // []}, keys %$inline;
    my (@lead, @rows);
    for my $field (@{$spec->{columns}}) {
        my $row     = exists($field->{sql}) ? {name => $self->quote_identifier($field->{name}), literal => $self->_literal_sql($field->{sql})} : $self->_column_parts($table, $field, $inline);
        my $leading = !@rows && !$row->{literal} && ($key{$field->{name}} || $field->{identity});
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
        croak "$what gives the " . $self->name . " dialect the index's SQL, which a temporary table cannot take: give it options or undef" if $temp;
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

sub _literal_sql {
    my $self = shift;
    my ($what) = @_;
    return $$what if ref($what) eq 'SCALAR';
    croak "Literal SQL must be a reference to a string or an sql() marker" unless blessed($what) && $what->isa('DBIx::QuickORM::Value') && $what->kind eq 'sql';
    my ($sql, @binds) = ($what->value, @{$what->binds // []});
    $sql =~ s/\?/@binds ? $self->quote_literal(shift @binds) : croak "The sql() marker has fewer binds than placeholders"/ge;
    croak "The sql() marker has more binds than placeholders" if @binds;
    return $sql;
}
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
