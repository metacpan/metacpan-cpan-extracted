package DBIx::QuickORM::Dialect::MySQL;
use strict;
use warnings;

our $VERSION = '0.000033';

use DBI();

use parent 'DBIx::QuickORM::Dialect';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::MySQL - MySQL dialect, and base for MariaDB.

=head1 DESCRIPTION

MySQL through L<DBD::MariaDB>, the only supported driver for the MySQL family.
Backtick quoting, no C<RETURNING>, native error codes, and async queries
through the driver. The namespace is C<DATABASE()>.

Which dialect a handle gets is a server fact: a server whose version names
MariaDB gets L<DBIx::QuickORM::Dialect::MariaDB>. Any other server (MySQL
Community, Percona) gets this one.

=head1 SYNOPSIS

    # this class or MariaDB for DBD::MariaDB
    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);

=head1 PUBLIC METHODS

=over 4

=item $char = $dialect->quote_char

A backtick.

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

All false: MySQL has no C<RETURNING>.

=item $bool = $dialect->supports_isolation

True.

=item @sql = $dialect->begin_sql($level)

C<SET TRANSACTION ISOLATION LEVEL $level> then C<BEGIN> when given a level,
otherwise C<BEGIN>. Without C<SESSION>, the level applies to the next
transaction only.

=item $bool = $dialect->having_uses_alias

True: the server resolves the alias in C<HAVING> and computes the column
once, but it computes a repeated expression a second time.

=item $n = $dialect->bind_limit

65535, the most placeholders a prepared statement may hold.

=item ($parser, $formatter, \%instants) = $dialect->datetime_format

L<DateTime::Format::MySQL> for both. C<TIMESTAMP> stores an instant: the
server converts it from and to the session time zone. C<DATETIME> does not.

=item $bool = $dialect->supports_async

True.

=item $attrs = $dialect->async_prepare_attrs

C<< {mariadb_async => 1} >>.

=item $bool = $dialect->async_ready($dbh, $sth)

=item $dialect->async_result($dbh, $sth)

C<mariadb_async_ready> and C<mariadb_async_result> on the statement. The
C<mariadb_> prefix names the driver, but they work against every server of
the family.

=item $dialect->cancel_async($dbh, $sth)

Waits for the result and discards it: the driver cannot cancel a query on its
own connection.

=item $bool = $dialect->supports_temp_views

False: MySQL and MariaDB have no temporary views.

=item $bool = $dialect->temp_ddl_transactional

False: a rollback neither removes a temporary table created in the
transaction nor restores one dropped in it.

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

C<AUTO_INCREMENT>. The column must be a key.

=item @sql = $dialect->create_enum_sql($name, \@values)

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values, temp => $bool)

No enum types: an enum column is C<ENUM('a', 'b')>, temporary or not, and
nothing is created for the enum.

    my @none = $dialect->create_enum_sql(post_status => ['draft', 'live']);    # ()

    my ($type, $check) = $dialect->enum_column('status', 'post_status', ['draft', 'live']);
    # "ENUM('draft', 'live')" and undef


=item @keys = $dialect->db_type_keys

C<mysql>, then C<any_mysql>, then C<any>.

=item $sql = $dialect->quote_literal($value)

A string literal: the handle's C<quote> on a connected dialect, so it follows
the session's SQL mode, including C<NO_BACKSLASH_ESCAPES>.

    my $text = $dialect->quote_literal("it's C:\\temp");    # 'it\'s C:\\temp'

A dialect with no live handle (one from C<for_name>, for C<build_sql>)
escapes as the default SQL mode does: C<\0>, C<\n>, C<\r>, C<\\>, C<\'>,
C<\">, and C<\Z>. SQL built that way is wrong on a server running
C<NO_BACKSLASH_ESCAPES>, which treats a backslash as an ordinary character.

=item $sql = $dialect->quote_binary($dbh, $bytes)

A hex literal, which every SQL mode reads the same way.

    my $literal = $dialect->quote_binary($dbh, "\xDE\xAD");    # X'dead'

=item $sql = $dialect->index_using_sql($type)

C<USING> and the type in upper case (C<BTREE>, C<HASH>), or a reference's
SQL as is, placed after the index name inside C<CREATE TEMPORARY TABLE>.

    my $using = $dialect->index_using_sql('hash');    # USING HASH


=back

=cut

sub quote_char                { '`' }
sub supports_returning_insert { 0 }
sub supports_returning_update { 0 }
sub supports_returning_delete { 0 }
sub supports_isolation        { 1 }
sub begin_sql                 { $_[1] ? ("SET TRANSACTION ISOLATION LEVEL $_[1]", 'BEGIN') : ('BEGIN') }
sub having_uses_alias         { 1 }
sub bind_limit                { 65535 }
sub datetime_format           { ('DateTime::Format::MySQL', 'DateTime::Format::MySQL', {timestamp => 1}) }
sub supports_async            { 1 }
sub supports_temp_views       { 0 }
sub temp_ddl_transactional    { 0 }
sub db_type_keys              { ('mysql', 'any_mysql', 'any') }
sub identity_sql              { 'AUTO_INCREMENT' }
sub index_using_sql           { ref($_[1]) ? "USING ${$_[1]}" : "USING \U$_[1]" }
sub create_enum_sql           { () }
sub enum_column               { ('ENUM(' . join(', ' => map { $_[0]->quote_literal($_) } @{$_[3]}) . ')', undef) }
my %ESCAPE = ("\0" => '\\0', "\n" => '\\n', "\r" => '\\r', "\\" => '\\\\', "'" => "\\'", '"' => '\\"', "\x1a" => '\\Z');

# The handle's quote follows the session's sql_mode (NO_BACKSLASH_ESCAPES), so prefer it when there is one.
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

=pod

=over 4

=item $class = DBIx::QuickORM::Dialect::MySQL->dialect_for_dbh($dbh)

L<DBIx::QuickORM::Dialect::MariaDB> when C<SELECT version()> names MariaDB,
otherwise this class.

    my $class = DBIx::QuickORM::Dialect::MySQL->dialect_for_dbh($dbh);
    # DBIx::QuickORM::Dialect::MariaDB on a MariaDB server

=back

=cut

sub dialect_for_dbh {
    my $class = shift;
    my ($dbh) = @_;

    my ($version) = $dbh->selectrow_array('SELECT version()');
    return $class unless $version =~ m/mariadb/i;

    require DBIx::QuickORM::Dialect::MariaDB;
    return 'DBIx::QuickORM::Dialect::MariaDB';
}

=pod

=over 4

=item \%kinds = $dialect->native_error_kinds

The native codes, since MySQL reports a generic SQLSTATE for most errors:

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

C<DATABASE()>, or undef when the connection has no database selected.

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

The base key, plus what else decides what the scan sees: the server's host
name, port, and socket (connection attributes outside the DSN can pick the
server), the account the session resolved to, its C<sql_select_limit> (which
truncates the catalog queries), its active roles where the
server has roles (they can change which tables the catalog shows), and, on
MySQL 8.0.30 and later, whether the catalog shows generated invisible primary
keys.

=back

=cut

sub scan_cache_key {
    my $self = shift;
    my ($dbh, $namespace) = @_;
    my @session = $dbh->selectrow_array('SELECT ' . join(', ' => '@@hostname', '@@port', '@@socket', 'CURRENT_USER()', '@@session.sql_select_limit', $self->_scan_key_columns));
    return join "\0" => map { $_ // '' } $self->SUPER::scan_cache_key($dbh, $namespace), @session;
}

=pod

=over 4

=item @sql = $dialect->_scan_key_columns

The server-specific session values C<scan_cache_key> adds: C<CURRENT_ROLE()>
from MySQL 8.0, and the generated invisible primary key setting from 8.0.30.

=back

=cut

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

C<SET NAMES utf8mb4>, then C<SET time_zone>. Also records the pid that owns
the handle, for C<release_inherited>.

C<UTC> is sent as C<+00:00>, which works without the server's time zone
tables. Any other zone name needs them.

=back

=cut

sub init_session {
    my $self = shift;
    my ($dbh, $time_zone) = @_;

    $dbh->do('SET NAMES utf8mb4');
    $dbh->{private_DBIx_QuickORM_pid} = $$;

    $time_zone = '+00:00' if $time_zone eq 'UTC';
    return $dbh->do('SET time_zone = ' . $dbh->quote($time_zone));
}

=pod

=over 4

=item $dialect->release_inherited($dbh)

Points the child's copy of the handle's socket at F</dev/null>, then
disconnects, so the parent's session is untouched. Does nothing for an
inactive handle.

DBD::MariaDB closes every handle it holds when a process exits,
C<InactiveDestroy> or not, so a forked child that exits normally would
otherwise end the parent's session. At exit this runs for every still-active
handle whose recorded pid is not this process.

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

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

The scan queries (see L<C<scan>|DBIx::QuickORM::Dialect/"PUBLIC METHODS">),
over C<information_schema> for base tables and views in C<DATABASE()>.
They take C<$dbh> and C<$temp> as every dialect's do, but use neither:
C<information_schema> does not list temporary tables, so C<scan_temp> reads
C<SHOW COLUMNS> and C<SHOW INDEX> instead.

Field types are C<COLUMN_TYPE>.

A column the database fills is auto-increment, generated, or has a default.
Generated columns refuse values.

MariaDB reports the default of a nullable column without one as the text
C<NULL>, which is not a default. On MySQL that text is also how a string
default C<'NULL'> appears, so such a nullable column misses C<db_fills>.
Key columns are never nullable.

A unique index over a column prefix or an
expression is left out.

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
               CASE WHEN COALESCE(GENERATION_EXPRESSION, '') <> '' THEN 1 END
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

C<DROP TEMPORARY TABLE>, which, unlike C<DROP TABLE>, does not commit the open
transaction.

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

As inherited, from C<SHOW COLUMNS> and C<SHOW INDEX>, read with the same rules
as the scan queries. Those also find a permanent table, and croak for a
missing name, so pass only a temporary table created on this handle. A temporary table has no foreign keys here: the MySQL
family refuses them.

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
        my $fills     = $generated || ($extra // '') =~ m/auto_increment/i ? 1 : undef;
        $fills = 1 if defined($default) && !($default eq 'NULL' && $null eq 'YES');
        $t->{fields}->{$field} = {%{$self->field_facts($type, undef, $fills, $generated)}, table => $name, name => $field};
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

As inherited, but a type whose name ends in C<int> has no C<size>:
C<int(11)> is a display width.

=for highlighter language=perl

    my $count = $dialect->field_facts('int(11) unsigned');    # no size
    my $title = $dialect->field_facts('varchar(255)');        # size 255

=back

=cut

sub field_facts {
    my $self  = shift;
    my $field = $self->SUPER::field_facts(@_);
    delete $field->{size} if $field->{type} =~ m/int$/;
    return $field;
}

=pod

=over 4

=item [@definitions] = $dialect->_index_sql($table, \@indexes)

The indexes as definitions inside the C<CREATE TEMPORARY TABLE>: a separate
C<CREATE INDEX> would commit the open transaction.

=back

=cut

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
