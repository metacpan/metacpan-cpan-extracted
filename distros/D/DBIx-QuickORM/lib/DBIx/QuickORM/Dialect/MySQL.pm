package DBIx::QuickORM::Dialect::MySQL;
use strict;
use warnings;

our $VERSION = '0.000039';

use DBI();

use parent 'DBIx::QuickORM::Dialect';

# MYSQL_TYPE_JSON in the client protocol
use constant MYSQL_TYPE_JSON => 245;

# This query runs on connecting. The MySQL or MariaDB dialect is chosen from the version string, and the packet
# size limits a statement's binds.
use constant SERVER_SQL => 'SELECT version(), @@max_allowed_packet';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::MySQL - MySQL dialect, and base for MariaDB.

=head1 DESCRIPTION

The dialect for MySQL (Community, Percona), through L<DBD::MariaDB>, and the
base of L<DBIx::QuickORM::Dialect::MariaDB>. The ORM uses it
to write SQL, bind values, and read the catalog on MySQL.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    # this class, or MariaDB for a MariaDB server
    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);

    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');

B<NOTES:>

=over 4

=item 1.

The examples on this page use the C<$dialect>, C<$dbh>, and C<$mysql> above.

=item 2.

This dialect changes much of L<DBIx::QuickORM::Dialect>: backtick quoting, no C<RETURNING> but a batch that reads a written row back, native error codes, and C<DATABASE()> as the namespace.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $char = $dialect->quote_char

Returns a backtick.

    my $users = $mysql->quote_identifier('users');    # `users`

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

All return false, since MySQL has no C<RETURNING>.

    my $returning = $mysql->supports_returning_insert;    # 0

=item $bool = $dialect->supports_write_read_batch

Returns true. Where C<RETURNING> is not supported, the row is read back with a
C<SELECT ... FOR UPDATE> sent in the same multi-statement batch as the write.

    my $batch = $mysql->supports_write_read_batch;    # 1

=item $dialect->enable_multi_statements($dbh)

Sets C<mariadb_multi_statements> on the handle, then runs C<SELECT 1; SELECT 2>
and reads both results. Croaks if either fails, after turning the attribute
off again.

    $dialect->enable_multi_statements($dbh);

B<NOTES:>

=over 4

=item 1.

L<DBD::MariaDB> 1.23 is the first release that can turn multi-statements on for a connected handle.

=back

=item $attrs = $dialect->batch_prepare_attrs

Returns C<< {mariadb_server_prepare => 0} >>, since the server cannot prepare
a multi-statement batch. Other statements keep the handle's setting.

    my $attrs = $mysql->batch_prepare_attrs;    # {mariadb_server_prepare => 0}

=item $bool = $dialect->supports_select_for_update

=item $bool = $dialect->supports_isolation

=item $bool = $dialect->supports_async

All three return true.

    my $levels = $mysql->supports_isolation;    # 1
    my $async  = $mysql->supports_async;        # 1

=item @sql = $dialect->begin_sql($level)

Returns C<SET TRANSACTION ISOLATION LEVEL $level>, then C<BEGIN>. Without a
level it returns only C<BEGIN>.

    my @sql = $mysql->begin_sql('SERIALIZABLE');    # ('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE', 'BEGIN')

B<NOTES:>

=over 4

=item 1.

Without C<SESSION>, the level applies to the next transaction only.

=item 2.

When multi-statements are on, the Connection sends both statements in one call.

=back

=item $bool = $dialect->having_uses_alias

Returns true, since the server resolves the alias in C<HAVING> and computes
the field once.

    my $alias = $mysql->having_uses_alias;    # 1

=item $n = $dialect->bind_limit

Returns 65535, the most placeholders a prepared statement may hold.

    my $max = $mysql->bind_limit;    # 65535

=item $bytes = $dialect->byte_limit

Returns half of the server's C<max_allowed_packet>, read once when the
dialect is made for a connection. Returns undef for a dialect made without a
connection.

    my $bytes = $dialect->byte_limit;    # 33554432 with a 64 MB packet
    my $none  = $mysql->byte_limit;      # undef

B<NOTES:>

=over 4

=item 1.

L<DBD::MariaDB> writes the binds into the statement, which must fit in one packet. Only half of the packet is used, which leaves room for escaping.

=item 2.

C<insert_many()> estimates a value's size from its length in characters, and doubles it. With the packet halved, that allows 4 bytes per character. Only a single row bigger than the packet is refused.

=back

=item ($parser, $formatter, \%instants) = $dialect->datetime_format

Returns L<DateTime::Format::MySQL> as both the parser and the formatter, and
lists C<TIMESTAMP> as a type that stores an instant.

    my ($parser, $formatter, $instants) = $mysql->datetime_format;    # $instants is {timestamp => 1}

B<NOTES:>

=over 4

=item 1.

The server converts a C<TIMESTAMP> from and to the session time zone. It leaves a C<DATETIME> alone.

=back

=item $attrs = $dialect->async_prepare_attrs

Returns C<< {mariadb_async => 1} >>.

    my $attrs = $mysql->async_prepare_attrs;    # {mariadb_async => 1}

=item $bool = $dialect->async_ready($dbh, $sth)

=item $dialect->async_result($dbh, $sth)

=item $dialect->cancel_async($dbh, $sth)

These call C<mariadb_async_ready()> and C<mariadb_async_result()> on the
statement. C<cancel_async()> waits for the result and discards it.

    my $sth = $dbh->prepare('SELECT 1', $dialect->async_prepare_attrs);
    $sth->execute;
    $dialect->async_result($dbh, $sth);
    my ($one) = $sth->fetchrow_array;

B<NOTES:>

=over 4

=item 1.

The driver cannot cancel a query on its own connection.

=item 2.

These driver methods work against every server of the family, despite the C<mariadb_> prefix.

=back

=item $bool = $dialect->supports_temp_views

=item $bool = $dialect->temp_ddl_transactional

Both return false.

    my $views  = $mysql->supports_temp_views;       # 0
    my $undone = $mysql->temp_ddl_transactional;    # 0

B<NOTES:>

=over 4

=item 1.

A rollback neither removes a temporary table created in the transaction nor restores one dropped in it.

=back

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns C<AUTO_INCREMENT>. The column must be a key.

    my $sql = $mysql->identity_sql('posts', {name => 'id'}, 0);    # AUTO_INCREMENT

=item @sql = $dialect->create_enum_sql($name, \@values)

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values, temp => $bool)

MySQL has no separate enum types. An enum column is C<ENUM('a', 'b')>, in a temporary
table or not, and nothing is created for the enum.

    my @none = $mysql->create_enum_sql(post_status => ['draft', 'live']);    # ()

    my ($type, $check) = $mysql->enum_column('status', 'post_status', ['draft', 'live']);
    # "ENUM('draft', 'live')" and undef

=item @keys = $dialect->db_type_keys

Returns C<mysql>, then C<any_mysql>, then C<any>.

    my @keys = $mysql->db_type_keys;    # ('mysql', 'any_mysql', 'any')

=item $sql = $dialect->quote_literal($value)

Returns a string literal. On a connected dialect it calls C<quote()> on the
handle, so the literal follows the session's SQL mode. Otherwise it uses
backslash escapes, as the default SQL mode reads them.

    my $text = $mysql->quote_literal("it's C:\\temp");    # 'it\'s C:\\temp'

B<NOTES:>

=over 4

=item 1.

C<build_sql()> uses a dialect from C<for_name()>, which has no handle. Its SQL escapes with backslashes, so on a server running C<NO_BACKSLASH_ESCAPES> the string values it writes come out wrong.

=back

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns a hex literal, which every SQL mode reads the same way.

    my $literal = $mysql->quote_binary($dbh, "\xDE\xAD");    # X'dead'

=item $sql = $dialect->index_using_sql($type)

Returns C<USING> and the type in upper case. Given a reference, it returns
the reference's SQL as is.

    my $using = $mysql->index_using_sql('hash');    # USING HASH

B<NOTES:>

=over 4

=item 1.

C<create_table_sql()> declares indexes inside the C<CREATE TABLE>, since a separate C<CREATE INDEX> would commit the open transaction.

=back

=back

=cut

=pod

=over 4

=item @indexes = $dialect->text_columns($sth, \%fields)

=item $dialect->text_from_db(@values)

MySQL sends C<JSON> values, from a column or a JSON function, with the binary
character set, so L<DBD::MariaDB> returns them as UTF-8 bytes.
C<text_columns()> returns the indexes of those columns, which have the
driver's type 245. C<text_from_db()> decodes their values in place, so the
values are characters, which is how other text values already arrive.

    my @row = ("{\"name\":\"Zo\xC3\xAB\"}");
    $dialect->text_from_db(@row);    # $row[0] is now "{\"name\":\"Zo\x{eb}\"}"

B<NOTES:>

=over 4

=item 1.

C<text_from_db()> leaves a value that is already characters alone. MariaDB's
C<JSON> is a C<LONGTEXT> and never has type 245, so its values are never
decoded twice.

=back

=back

=cut

sub text_columns {
    my $self  = shift;
    my ($sth) = @_;
    my $types = $sth->{mariadb_type} or return ();
    return grep { ($types->[$_] // 0) == MYSQL_TYPE_JSON } 0 .. $#$types;
}

sub text_from_db {
    my $self = shift;
    for (@_) { utf8::decode($_) if defined($_) && !ref($_) && !utf8::is_utf8($_) }
    return;
}

sub quote_char                 { '`' }
sub supports_returning_insert  { 0 }
sub supports_returning_update  { 0 }
sub supports_returning_delete  { 0 }
sub supports_write_read_batch  { 1 }
sub supports_select_for_update { 1 }
sub batch_prepare_attrs        { {mariadb_server_prepare => 0} }
sub supports_isolation         { 1 }
sub begin_sql                  { $_[1] ? ("SET TRANSACTION ISOLATION LEVEL $_[1]", 'BEGIN') : ('BEGIN') }
sub having_uses_alias          { 1 }
sub bind_limit                 { 65535 }
# also works as a class method, and returns undef there
sub byte_limit             { ref($_[0]) ? $_[0]->{byte_limit} : undef }
sub datetime_format        { ('DateTime::Format::MySQL', 'DateTime::Format::MySQL', {timestamp => 1}) }
sub supports_async         { 1 }
sub supports_temp_views    { 0 }
sub temp_ddl_transactional { 0 }
sub db_type_keys           { ('mysql', 'any_mysql', 'any') }
sub identity_sql           { 'AUTO_INCREMENT' }

# MySQL rejects a CURRENT_TIMESTAMP default whose precision differs from its column's, for example in datetime(6).
sub _default_sql {
    my $self    = shift;
    my ($field) = @_;
    my $sql     = $self->SUPER::_default_sql(@_);
    return $sql unless ref $field->{default};
    my ($fsp) = ($field->{db_type} // '') =~ m/^\s*(?:datetime|timestamp)\s*\(\s*(\d)\s*\)/i or return $sql;
    return $sql =~ s/^\s*(CURRENT_TIMESTAMP|NOW)\s*(?:\(\s*\))?\s*\z/\U$1\E($fsp)/ir;
}
sub index_using_sql { ref($_[1]) ? "USING ${$_[1]}" : "USING \U$_[1]" }
sub create_enum_sql { () }
sub enum_column     { ('ENUM(' . join(', ' => map { $_[0]->quote_literal($_) } @{$_[3]}) . ')', undef) }
my %ESCAPE = ("\0" => '\\0', "\n" => '\\n', "\r" => '\\r', "\\" => '\\\\', "'" => "\\'", '"' => '\\"', "\x1a" => '\\Z');

# quote() on the handle follows the session's sql_mode (NO_BACKSLASH_ESCAPES), so use it when there is an active handle.
sub quote_literal {
    my $self = shift;
    my ($value) = @_;
    return 'NULL' unless defined $value;
    my $dbh = ref($self) && $self->dbh;
    return $dbh->quote($value) if $dbh && $dbh->{Active};
    return "'" . ($value =~ s/([\0\n\r\\'"\x1a])/$ESCAPE{$1}/gr) . "'";
}

sub quote_binary { "X'" . unpack('H*', $_[2]) . "'" }

sub async_prepare_attrs { {mariadb_async => 1} }
sub async_ready         { $_[2]->mariadb_async_ready }
sub async_result        { $_[2]->mariadb_async_result }
sub cancel_async        { $_[2]->mariadb_async_result }

sub enable_multi_statements {
    my $self = shift;
    my ($dbh) = @_;

    my @got;
    my $ok = eval {
        $dbh->{mariadb_multi_statements} = 1;
        my $sth = $dbh->prepare('SELECT 1; SELECT 2', $self->batch_prepare_attrs);
        $sth->execute;
        do {
            push @got => map { $_->[0] } @{$sth->fetchall_arrayref};
        } while $sth->more_results;
        1;
    };
    my $err = $ok ? "The batch 'SELECT 1; SELECT 2' returned (@got), not (1 2)\n" : $@;
    return if $ok && "@got" eq '1 2';

    # A driver too old to set the attribute refuses to clear it as well, which changes nothing.
    eval { $dbh->{mariadb_multi_statements} = 0; 1 };
    die $err;
}

=pod

=over 4

=item $class = DBIx::QuickORM::Dialect::MySQL->dialect_for_dbh($dbh)

Returns L<DBIx::QuickORM::Dialect::MariaDB> if the result of
C<SELECT version()> contains C<MariaDB>. Otherwise it returns this class.

    my $class = DBIx::QuickORM::Dialect::MySQL->dialect_for_dbh($dbh);
    # DBIx::QuickORM::Dialect::MariaDB on a MariaDB server

=back

=cut

sub dialect_for_dbh { ($_[0]->_dialect_and_facts($_[1]))[0] }

# The version string is read with SQL, not from the handshake: MariaDB before 11 reports itself there as
# "5.5.5-10.x", which only some client libraries strip, and a proxy may answer the handshake with its own version.
sub _dialect_and_facts {
    my $class = shift;
    my ($dbh) = @_;

    my ($version, $packet) = $dbh->selectrow_array(SERVER_SQL);
    my $dialect = $class;
    if ($version =~ m/mariadb/i) {
        require DBIx::QuickORM::Dialect::MariaDB;
        $dialect = 'DBIx::QuickORM::Dialect::MariaDB';
    }

    return ($dialect, $dialect->_facts($version, $packet));
}

sub _server_facts {
    my $class = shift;
    my ($dbh) = @_;
    return $class->_facts($dbh->selectrow_array(SERVER_SQL));
}

# DBD::MariaDB writes the binds into the statement, which must fit in one packet. The byte limit is half the packet
# size, to leave room for escaping.
sub _facts {
    my $class = shift;
    my ($version, $packet) = @_;
    return (server_version => $class->_version_number($version), byte_limit => $packet ? int($packet / 2) : undef);
}

=pod

=over 4

=item \%kinds = $dialect->native_error_kinds

Returns MySQL's native codes, since MySQL reports a generic SQLSTATE for most
errors.

    my $kind = $mysql->error_kind(1062, 'HY000');    # 'unique_violation'

The codes:

=for highlighter language=text

    1205                    lock_timeout           (lock wait timeout)
    1213                    deadlock
    1062, 1169, 1586        unique_violation       (duplicate key)
    1216, 1217, 1451, 1452  foreign_key_violation  (missing or still-referenced parent row)
    1048, 1364              not_null_violation     (NULL, or no value and no default)
    3819                    check_violation        (failed CHECK)

=back

=cut

my %NATIVE_KIND = (
    1205 => 'lock_timeout',
    1213 => 'deadlock',
    3819 => 'check_violation',
    (map { $_ => 'unique_violation' } 1062,      1169, 1586),
    (map { $_ => 'foreign_key_violation' } 1216, 1217, 1451, 1452),
    (map { $_ => 'not_null_violation' } 1048,    1364),
);

sub native_error_kinds { \%NATIVE_KIND }

=pod

=over 4

=item $ns = $dialect->namespace($dbh)

Returns C<DATABASE()>, or undef if the connection has no database selected.

=for highlighter language=perl

    my $ns = $dialect->namespace($dbh);    # the database the DSN selects

=back

=cut

sub namespace {
    my $self  = shift;
    my ($dbh) = @_;
    my ($ns)  = $dbh->selectrow_array('SELECT DATABASE()');
    return $ns;
}

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns the base key, plus these values from the server and the session:

=over 4

=item * The host name, port, and socket.

=item * The account returned by C<CURRENT_USER()>.

=item * The session's C<sql_select_limit>.

=item * The active roles, from MySQL 8.0 on.

=item * Whether the catalog shows generated invisible primary keys, from MySQL 8.0.30 on.

=back

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

=back

=cut

sub scan_cache_key {
    my $self = shift;
    my ($dbh, $namespace) = @_;
    return $self->_scan_key($dbh, $namespace, $dbh->selectrow_array($self->_scan_key_sql));
}

# Reads the namespace and the scan cache key in one query when connecting. If a subclass overrides namespace() or
# scan_cache_key(), the two are read separately so the overrides are used.
sub _namespace_and_scan_key {
    my $self = shift;
    my ($dbh) = @_;
    return $self->SUPER::_namespace_and_scan_key($dbh) if $self->can('namespace') != \&namespace || $self->can('scan_cache_key') != \&scan_cache_key;

    my ($ns, @session) = $dbh->selectrow_array($self->_scan_key_sql('DATABASE()'));
    return (undef, undef) unless defined $ns;
    return ($ns,   $self->_scan_key($dbh, $ns, @session));
}

sub _scan_key_sql {
    my $self = shift;
    return 'SELECT ' . join(', ' => @_, '@@hostname', '@@port', '@@socket', 'CURRENT_USER()', '@@session.sql_select_limit', $self->_scan_key_columns);
}

sub _scan_key {
    my $self = shift;
    my ($dbh, $namespace, @session) = @_;
    return join "\0" => map { $_ // '' } $self->SUPER::scan_cache_key($dbh, $namespace), @session;
}

sub _scan_key_columns {
    my $self    = shift;
    my $version = $self->server_version;
    return (
        ($version >= 8_000_000 ? 'CURRENT_ROLE()'                                             : ()),
        ($version >= 8_000_030 ? '@@session.show_gipk_in_create_table_and_information_schema' : ()),
    );
}

=pod

=over 4

=item $dialect->init_session($dbh, $time_zone)

Runs C<SET NAMES utf8mb4>, and sets C<time_zone> and C<sql_mode> in the same statement, sending C<UTC> as C<+00:00>.

    $dialect->init_session($dbh, 'UTC');

    my ($zone) = $dbh->selectrow_array('SELECT @@session.time_zone');    # '+00:00'
    my ($mode) = $dbh->selectrow_array('SELECT @@session.sql_mode');     # ends in NO_AUTO_VALUE_ON_ZERO

B<NOTES:>

=over 4

=item 1.

The session always gets an explicit time zone, so QuickORM knows how to convert times. C<+HH:MM> offsets, C<+00:00> among them, work without the server's time zone tables. Any other zone name needs them.

=item 2.

The statement adds C<NO_AUTO_VALUE_ON_ZERO> to the session's C<sql_mode> and keeps the modes already set. Then 0 written to an C<AUTO_INCREMENT> column is stored as 0, as on every other database, rather than generating a new value.

=item 3.

C<init_session()> also records the process that owns the handle, for C<release_inherited()>.

=item 4.

C<init_session()> sets DBD::MariaDB's C<mariadb_auto_reconnect> to 0, even if you turned it on. The ORM reconnects through C<ping_after> and C<reconnect()> instead, so every new session gets the setup above.

=back

=back

=cut

sub init_session {
    my $self = shift;
    my ($dbh, $time_zone) = @_;

    $dbh->{private_DBIx_QuickORM_pid} = $$;

    # The ORM reconnects through ping_after and reconnect(). The driver's own reconnect would silently lose this setup.
    $dbh->{mariadb_auto_reconnect} = 0;

    $time_zone = '+00:00' if $time_zone eq 'UTC';
    return $dbh->do('SET NAMES utf8mb4, time_zone = ' . $dbh->quote($time_zone) . ", sql_mode = CONCAT_WS(',', NULLIF(\@\@session.sql_mode, ''), 'NO_AUTO_VALUE_ON_ZERO')");
}

=pod

=over 4

=item $dialect->release_inherited($dbh)

Points the child's copy of the handle's socket at F</dev/null>, then
disconnects. Does nothing for an inactive handle.

    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        $dialect->release_inherited($dbh);
        exit 0;
    }
    waitpid($pid, 0);

B<NOTES:>

=over 4

=item 1.

DBD::MariaDB closes every handle it holds when a process exits, C<InactiveDestroy> or not.

=item 2.

At exit C<release_inherited()> runs for every active handle inherited by a forked child, so a child that exits normally leaves the parent's session open.

=back

=back

=cut

sub release_inherited {
    my $self = shift;
    my ($dbh) = @_;

    return unless $dbh->{Active};

    $self->_null_socket($dbh->{mariadb_sockfd});

    # Statements still open on the handle are the parent's.
    $dbh->{Warn} = 0;
    $dbh->disconnect;
    return;
}

=pod

=over 4

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

These return the scan queries (C<tables_sql()>, C<fields_sql()>,
C<pk_sql()>, C<unique_sql()>, C<fk_sql()>). They read C<information_schema>
for base tables and views in C<DATABASE()>, and ignore C<$temp>.

    $dbh->do('CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)');

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, undef));    # [['notes', 'id']]

B<NOTES:>

=over 4

=item 1.

C<information_schema> does not list temporary tables. See C<scan_temp()>.

=item 2.

Field types come from C<COLUMN_TYPE>.

=item 3.

The queries mark a field as filled by the database if it is auto-increment, generated, or has a default. They mark generated fields as refusing values, and set C<auto_increment> to 1 or 0 on every field.

=item 4.

MariaDB reports a nullable field with no default as having the text C<NULL> as its default. On MySQL a string default of C<'NULL'> looks the same in the catalog. A nullable field with that default is therefore not marked C<db_fills>.

=item 5.

The queries leave out a unique index over a column prefix or an expression.

=back

=back

=cut

sub tables_sql {
    return <<"    EOT";
        SELECT TABLE_NAME, CASE TABLE_TYPE WHEN 'VIEW' THEN 'view' END
          FROM information_schema.TABLES
         WHERE TABLE_SCHEMA = DATABASE()
           AND TABLE_TYPE  IN ('BASE TABLE', 'VIEW')
    EOT
}

sub fields_sql {
    return <<"    EOT";
        SELECT TABLE_NAME, COLUMN_NAME, COLUMN_TYPE, NULL,
               CASE WHEN EXTRA LIKE '%auto_increment%'
                      OR COALESCE(GENERATION_EXPRESSION, '') <> ''
                      OR (COLUMN_DEFAULT IS NOT NULL AND NOT (COLUMN_DEFAULT = 'NULL' AND IS_NULLABLE = 'YES'))
                    THEN 1 END,
               CASE WHEN COALESCE(GENERATION_EXPRESSION, '') <> '' THEN 1 END,
               NULL,
               CASE WHEN EXTRA LIKE '%auto_increment%' THEN 1 ELSE 0 END
          FROM information_schema.COLUMNS
         WHERE TABLE_SCHEMA = DATABASE()
    EOT
}

sub pk_sql {
    return <<"    EOT";
        SELECT TABLE_NAME, COLUMN_NAME
          FROM information_schema.STATISTICS
         WHERE TABLE_SCHEMA = DATABASE()
           AND INDEX_NAME   = 'PRIMARY'
      ORDER BY TABLE_NAME, SEQ_IN_INDEX
    EOT
}

sub unique_sql {
    return <<"    EOT";
        SELECT TABLE_NAME, INDEX_NAME, CASE WHEN SUB_PART IS NULL THEN COLUMN_NAME END
          FROM information_schema.STATISTICS
         WHERE TABLE_SCHEMA = DATABASE()
           AND NON_UNIQUE   = 0
           AND INDEX_NAME  <> 'PRIMARY'
    EOT
}

sub fk_sql {
    return <<"    EOT";
        SELECT TABLE_NAME, CONSTRAINT_NAME, COLUMN_NAME, REFERENCED_TABLE_NAME, REFERENCED_COLUMN_NAME
          FROM information_schema.KEY_COLUMN_USAGE
         WHERE TABLE_SCHEMA = DATABASE()
           AND REFERENCED_TABLE_NAME IS NOT NULL
      ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION
    EOT
}

=pod

=over 4

=item @sql = $dialect->drop_sql($name, $kind, \%spec, temp => 1)

Returns C<DROP TEMPORARY TABLE>, which, unlike C<DROP TABLE>, does not commit
the open transaction.

    my @sql = $mysql->drop_sql('busy', 'table', undef, temp => 1);    # ('DROP TEMPORARY TABLE `busy`')

=back

=cut

sub drop_sql {
    my $self = shift;
    my ($name, $kind, $spec, %opts) = @_;
    $self->_only_temp(drop_sql => %opts);
    return "DROP TEMPORARY TABLE " . $self->quote_identifier($name);
}

=pod

=over 4

=item \%table = $dialect->scan_temp($dbh, $name)

Returns the record of the temporary table C<$name>, in the form documented
under C<scan_temp()> in L<DBIx::QuickORM::Dialect>. This dialect reads it
from C<SHOW COLUMNS> and C<SHOW INDEX>.

    $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

    my $scratch = $dialect->scan_temp($dbh, 'scratch');    # its record, with temp => 1

B<NOTES:>

=over 4

=item 1.

C<scan_temp()> also finds a permanent table, and croaks if no table has the name. Pass only a temporary table created on this handle.

=item 2.

The record has no foreign keys, since the MySQL family refuses them on temporary tables.

=back

=back

=cut

sub scan_temp {
    my $self = shift;
    my ($dbh, $name) = @_;
    my $q = $self->quote_identifier($name);
    my $t = {fields => {}, pk => undef, unique => [], fk => {}, temp => 1};

    for my $col (@{$self->_rows($dbh, "SHOW COLUMNS FROM $q")}) {
        my ($field, $type, $null, undef, $default, $extra) = @$col;
        my $generated = ($extra // '') =~ m/\b(?:VIRTUAL|STORED|PERSISTENT)\b/i ? 1 : undef;
        my $auto      = ($extra // '') =~ m/auto_increment/i                    ? 1 : 0;
        my $fills     = $generated || $auto ? 1 : undef;
        $fills = 1 if defined($default) && !($default eq 'NULL' && $null eq 'YES');
        $t->{fields}->{$field} = {%{$self->field_facts($type, undef, $fills, $generated, undef, $auto)}, table => $name, name => $field};
    }

    my (@pk, @unique);
    for my $index (@{$self->_rows($dbh, "SHOW INDEX FROM $q")}) {
        my (undef, $non_unique, $key, $seq, $field, undef, undef, $sub_part) = @$index;
        if ($key eq 'PRIMARY') { $pk[$seq - 1] = $field; next }
        push @unique => [$name, $key, defined($sub_part) ? undef : $field] unless $non_unique;
    }
    $t->{pk} = \@pk if @pk;
    $self->_add_unique({$name => $t}, $self->_keys_by_table(\@unique));
    return $t;
}

=pod

=over 4

=item \%field = $dialect->field_facts($db_type)

=item \%field = $dialect->field_facts($db_type, $base_db_type, $db_fills, $db_refuses_value, $db_fills_after_insert, $auto_increment)

Returns the field's facts, in the form documented under C<field_facts()> in
L<DBIx::QuickORM::Dialect>. A type whose name ends in C<int> has no C<size>. When C<$auto_increment> is defined, the field also gets
C<auto_increment>, 1 or 0. The scan passes it for every field, and a declared schema passes 1 for an identity field.

    my $count = $mysql->field_facts('int(11) unsigned');    # no size
    my $title = $mysql->field_facts('varchar(255)');        # size 255

B<NOTES:>

=over 4

=item 1.

In C<int(11)> the number is a display width.

=back

=back

=cut

sub field_facts {
    my $self  = shift;
    my $field = $self->SUPER::field_facts(@_[0 .. 4]);
    delete $field->{size}                    if $field->{type} =~ m/int$/;
    $field->{auto_increment} = $_[5] ? 1 : 0 if defined $_[5];
    return $field;
}

sub _index_sql {
    my $self = shift;
    my ($table, $indexes) = @_;
    my $i = 0;
    my (@inline, @after);
    for my $index (@$indexes) {
        if (defined $index->{sql}) {
            push @after => $index->{sql};
            next;
        }
        my $name  = $index->{name} // "${table}_idx_" . ++$i;
        my $using = defined($index->{using}) ? ' ' . $self->index_using_sql($index->{using}) : '';
        my $cols  = ref($index->{using})     ? ''                                            : " (" . join(', ' => map { $self->quote_identifier($_) } @{$index->{columns}}) . ")";
        push @inline => ($index->{unique} ? 'UNIQUE ' : '') . "INDEX " . $self->quote_identifier($name) . "$using$cols";
    }
    return (\@inline, @after);
}

# Runs before DBI's END block (DBI is loaded first), which would close the parent's session.
END {
    local ($?, $@, $!);
    my %drivers = DBI->installed_drivers;
    my $drh     = $drivers{MariaDB};
    for my $dbh (grep { $_ && $_->{Active} } $drh ? @{$drh->{ChildHandles} // []} : ()) {
        my $pid = $dbh->{private_DBIx_QuickORM_pid};
        __PACKAGE__->release_inherited($dbh) if $pid && $pid != $$;
    }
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
