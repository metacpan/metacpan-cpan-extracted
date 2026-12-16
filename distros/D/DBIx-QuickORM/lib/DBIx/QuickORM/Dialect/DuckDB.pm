package DBIx::QuickORM::Dialect::DuckDB;
use strict;
use warnings;

our $VERSION = '0.000038';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Dialect';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::DuckDB - DuckDB dialect.

=head1 DESCRIPTION

The dialect for DuckDB, through L<DBD::DuckDB>. The ORM uses it
to write SQL, bind values, and read the catalog on DuckDB.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::DuckDB

    my $duckdb = DBIx::QuickORM::Dialect->for_name('duckdb');

B<NOTES:>

=over 4

=item 1.

The examples on this page use the C<$dialect>, C<$dbh>, and C<$duckdb> above.

=item 2.

This dialect keeps most defaults of L<DBIx::QuickORM::Dialect>. It differs from the base in these ways:

=over 4

=item * DuckDB has no savepoints.

=item * DuckDB allows no second connection.

=item * The driver exchanges text as bytes, so the dialect converts it.

=item * Errors are classified by their message.

=back

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $bool = $dialect->supports_savepoints

Returns false, so transactions cannot nest.

    my $nests = $duckdb->supports_savepoints;    # 0

=item $bool = $dialect->supports_second_connection($dbh)

Returns false. DuckDB holds an exclusive lock on its database file, and an
in-memory database belongs to its one connection.

    my $shared = $dialect->supports_second_connection($dbh);    # 0

=item $n = $dialect->bind_limit

Returns 7000.

    my $max = $duckdb->bind_limit;    # 7000

B<NOTES:>

=over 4

=item 1.

DuckDB sets no limit, but bulk inserts measured about 30% slower at 65535 binds per statement than at 3,000 to 7,000.

=back

=back

=cut

sub supports_savepoints        { 0 }
sub supports_second_connection { 0 }
sub bind_limit                 { 7000 }

=pod

=over 4

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns C<DEFAULT nextval(...)> on a sequence named for the table and column,
since DuckDB has no identity columns. The name ends with the first 8 hex
digits of the SHA-1 of the table and column names, so no two columns get the
same sequence name.

    my $default = $duckdb->identity_sql('drafts', {name => 'id'}, 0);
    # DEFAULT nextval('drafts_id_seq_6d86f120')

B<NOTES:>

=over 4

=item 1.

C<create_table_sql()> creates the sequence before the table, and C<drop_sql()> drops it after.

=back

=item $sql = $dialect->generated_sql($expression)

Returns C<GENERATED ALWAYS AS ($expression) VIRTUAL>, since DuckDB does not
store generated columns.

    my $sql = $duckdb->generated_sql('views * 2');    # GENERATED ALWAYS AS (views * 2) VIRTUAL

=item $sql = $dialect->fk_action_sql($action)

=item $sql = $dialect->add_foreign_key_sql($table, \%fk)

Both croak. DuckDB has no foreign key actions, and cannot add a foreign key
to a table already created.

    my $ok = eval { $duckdb->fk_action_sql('cascade'); 1 };    # croaks

B<NOTES:>

=over 4

=item 1.

As a result, DuckDB cannot build tables that reference each other.

=back

=item @sql = $dialect->extension_sql($name)

Returns the statements that C<INSTALL> and C<LOAD> the extension.

    my @sql = $duckdb->extension_sql('json');    # ('INSTALL "json"', 'LOAD "json"')

=item @sql = $dialect->drop_sql($name, $kind, \%spec, temp => 1)

Returns the inherited statements, then a C<DROP SEQUENCE> for each identity
column of C<%spec>.

    my $spec = {
        columns => [
            {
                name     => 'id',
                db_type  => 'integer',
                identity => 1,
            },
        ],
        pk => ['id'],
    };

    $dbh->do($_) for $dialect->create_table_sql('drafts', $spec, temp => 1);    # the sequence, then the table

    my @drop = $dialect->drop_sql('drafts', 'table', $spec, temp => 1);
    # ('DROP TABLE "drafts"', 'DROP SEQUENCE "drafts_id_seq_6d86f120"')
    $dbh->do($_) for @drop;

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns a C<BLOB> literal of C<\xHH> escapes.

    my $literal = $duckdb->quote_binary($dbh, "\xDE\xAD");    # '\xDE\xAD'::BLOB

=back

=cut

sub identity_sql        { "DEFAULT nextval('" . ($_[0]->_sequence_name($_[1], $_[2]->{name}) =~ s/'/''/gr) . "')" }
sub generated_sql       { "GENERATED ALWAYS AS ($_[1]) VIRTUAL" }
sub extension_sql       { my $q = $_[0]->quote_identifier($_[1]); ("INSTALL $q", "LOAD $q") }
sub add_foreign_key_sql { croak "DuckDB cannot add a foreign key to an existing table, so tables that reference each other cannot be built" }
sub fk_action_sql       { croak "DuckDB has no foreign key actions, so 'on_delete' and 'on_update' cannot be used" }

sub quote_binary {
    "'" . join('' => map { sprintf('\\x%02X', ord) } split // => $_[2]) . "'::BLOB";
}

sub drop_sql {
    my $self = shift;
    my ($name, $kind, $spec) = @_;
    return ($self->SUPER::drop_sql(@_), map { "DROP SEQUENCE " . $self->quote_identifier($self->_sequence_name($name, $_->{name})) } $self->_identity_columns($spec));
}

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns the database file's path and the namespace. Returns undef for an
in-memory database, so its scan is never cached.

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));    # undef for an in-memory database

=back

=cut

my $PATH_SQL = '(SELECT path FROM duckdb_databases() WHERE database_name = current_database())';

sub scan_cache_key {
    my $self = shift;
    my ($dbh, $namespace) = @_;
    my ($path) = $dbh->selectrow_array("SELECT $PATH_SQL");
    return $self->_scan_key($path, $namespace);
}

# Reads the namespace and the scan cache key in one query when connecting. If a subclass overrides namespace() or
# scan_cache_key(), the two are read separately so the overrides are used.
sub _namespace_and_scan_key {
    my $self = shift;
    my ($dbh) = @_;
    return $self->SUPER::_namespace_and_scan_key($dbh) if $self->can('namespace') != \&DBIx::QuickORM::Dialect::namespace || $self->can('scan_cache_key') != \&scan_cache_key;

    my ($ns, $path) = $dbh->selectrow_array("SELECT current_schema(), $PATH_SQL");
    return (undef, undef) unless defined $ns;
    return ($ns,   $self->_scan_key($path, $ns));
}

sub _scan_key {
    my $self = shift;
    my ($path, $namespace) = @_;
    return undef unless defined($path) && length($path);
    return join "\0" => 'DuckDB', $path, $namespace // '';
}

=pod

=over 4

=item $dialect->init_session($dbh, $time_zone)

Runs C<SET TimeZone>. DuckDB's sessions are UTF-8 already.

    $dialect->init_session($dbh, 'UTC');

    my ($zone) = $dbh->selectrow_array(q{SELECT current_setting('TimeZone')});    # 'UTC'

=back

=cut

sub init_session {
    my $self = shift;
    my ($dbh, $time_zone) = @_;
    return $dbh->do('SET TimeZone = ' . $dbh->quote($time_zone));
}

=pod

=over 4

=item $dialect->text_from_db(@values)

Decodes each value holding non-ASCII bytes from UTF-8, in place.

    my @row = ("caf\xC3\xA9", 'plain', undef);
    $dialect->text_from_db(@row);    # $row[0] is now "caf\x{e9}"

=back

=cut

sub text_from_db {
    my $self = shift;
    for (@_) { utf8::decode($_) if defined($_) && !ref($_) && m/[^\x00-\x7F]/ }
    return;
}

=pod

=over 4

=item $dialect->text_to_db(@values)

Upgrades each value holding non-ASCII characters in place, so its bytes are
UTF-8.

    my @binds = ("caf\xE9");
    $dialect->text_to_db(@binds);    # its internal bytes are now UTF-8

B<NOTES:>

=over 4

=item 1.

DBD::DuckDB sends a string's internal bytes as they are. For a Latin-1 string that was never upgraded those are not UTF-8.

=back

=back

=cut

sub text_to_db {
    my $self = shift;
    for (@_) { utf8::upgrade($_) if defined($_) && !ref($_) && m/[^\x00-\x7F]/ }
    return;
}

=pod

=over 4

=item $kind = $dialect->error_kind($native, $state, $errstr)

Reads the kind from the error message, since DBD::DuckDB reports the same
code and SQLSTATE for every error.

    $dbh->do('CREATE TEMPORARY TABLE notes (body TEXT NOT NULL)');

    eval { $dbh->do('INSERT INTO notes VALUES (NULL)') };
    my $kind = $dialect->error_kind($dbh->err, $dbh->state, $dbh->errstr);    # 'not_null_violation'

B<NOTES:>

=over 4

=item 1.

For a C<Constraint Error> message it returns the matching constraint kind, such as C<not_null_violation>.

=item 2.

For a C<TransactionContext Error> message that reports a conflict it returns C<serialization_failure>.

=item 3.

For any other error it returns undef.

=back

=back

=cut

my @MESSAGE_KIND = (
    [qr/Constraint Error: Duplicate key .* violates (?:primary key|unique) constraint/ => 'unique_violation'],
    [qr/Constraint Error: PRIMARY KEY or UNIQUE constraint violation/                  => 'unique_violation'],
    [qr/Constraint Error: Violates foreign key constraint/                             => 'foreign_key_violation'],
    [qr/Constraint Error: NOT NULL constraint failed/                                  => 'not_null_violation'],
    [qr/Constraint Error: CHECK constraint failed/                                     => 'check_violation'],
    [qr/TransactionContext Error: .*\bconflict\b/i                                     => 'serialization_failure'],
);

sub error_kind {
    my $self = shift;
    my (undef, undef, $errstr) = @_;
    return undef unless defined $errstr;

    for my $pair (@MESSAGE_KIND) {
        return $pair->[1] if $errstr =~ $pair->[0];
    }

    return undef;
}

=pod

=over 4

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

These return the scan queries (C<tables_sql()>, C<fields_sql()>,
C<pk_sql()>, C<unique_sql()>, C<fk_sql()>). They read C<duckdb_tables()>,
C<duckdb_views()>, C<duckdb_columns()>, and C<duckdb_constraints()> in
C<current_database()> and C<current_schema()>. With C<$temp> they read only
the temporary object of that name.

    $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, 'scratch'));    # [['scratch', 'id']]

B<NOTES:>

=over 4

=item 1.

The queries mark a field as filled by the database if it has a default, such as C<nextval('seq')>.

=item 2.

No field gets C<db_refuses_value> on DuckDB, because its catalog does not say which fields are generated.

=item 3.

Unique keys come from C<UNIQUE> constraints, and from unique indexes (see C<unique_index_sql()>).

=back

=back

=cut

sub tables_sql {
    my $self = shift;
    my ($dbh, $temp) = @_;
    my $scope = $self->_scope($dbh, $temp);
    my $views = $self->_scope($dbh, $temp, 'view_name');
    return <<"    EOT";
        SELECT table_name, NULL
          FROM duckdb_tables()
$scope
           AND NOT internal
     UNION ALL
        SELECT view_name, 'view'
          FROM duckdb_views()
$views
           AND NOT internal
    EOT
}

sub fields_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    return <<"    EOT";
        SELECT table_name, column_name, data_type, NULL,
               CASE WHEN upper(column_default) <> 'NULL' THEN 1 END,
               NULL
          FROM duckdb_columns()
$scope
    EOT
}

sub pk_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    return <<"    EOT";
        SELECT table_name, unnest(constraint_column_names)
          FROM duckdb_constraints()
$scope
           AND constraint_type = 'PRIMARY KEY'
    EOT
}

sub unique_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    return <<"    EOT";
        SELECT table_name, constraint_index, unnest(constraint_column_names)
          FROM duckdb_constraints()
$scope
           AND constraint_type = 'UNIQUE'
    EOT
}

=pod

=over 4

=item $sql = $dialect->unique_index_sql($dbh, $temp)

Returns the query for the unique indexes, which reads
C<(table, index, expressions)> rows from C<duckdb_indexes()>.

    $dbh->do('CREATE TEMPORARY TABLE tags (label TEXT)');
    $dbh->do('CREATE UNIQUE INDEX tags_label ON tags (label)');

    my $rows = $dbh->selectall_arrayref($dialect->unique_index_sql($dbh, 'tags'));    # [['tags', 'tags_label', q{['"label"']}]]

B<NOTES:>

=over 4

=item 1.

C<expressions> is a string such as C<['"label"']>. Only a plain list of names is read. If it holds anything else, such as an expression, the index is left out.

=back

=back

=cut

sub unique_index_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    return <<"    EOT";
        SELECT table_name, index_name, expressions
          FROM duckdb_indexes()
$scope
           AND is_unique
    EOT
}

sub fk_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    return <<"    EOT";
        SELECT table_name, constraint_index, unnest(constraint_column_names), referenced_table, unnest(referenced_column_names)
          FROM duckdb_constraints()
$scope
           AND constraint_type = 'FOREIGN KEY'
    EOT
}

# A bracketed list of bare names, or names in '"..."' holding no quote or comma.
my $INDEX_FIELDS = qr/^\[((?:\w+|'"[^"',]+"')(?:, (?:\w+|'"[^"',]+"'))*)\]\z/;

sub _unique_rows {
    my $self = shift;
    my ($dbh, $temp) = @_;

    my @rows = @{$self->SUPER::_unique_rows($dbh, $temp)};
    for my $index (@{$self->_rows($dbh, $self->unique_index_sql($dbh, $temp))}) {
        my ($table, $name, $expressions) = @$index;
        my @fields = $expressions =~ $INDEX_FIELDS ? map { s/^'"(.*)"'\z/$1/r } split /, / => $1 : (undef);
        push @rows => map { [$table, "index $name", $_] } @fields;
    }

    return \@rows;
}

sub _sequence_sql {
    my $self = shift;
    my ($table, $spec, $temp) = @_;
    my $create = $temp ? 'CREATE TEMPORARY SEQUENCE' : 'CREATE SEQUENCE';
    return map { "$create " . $self->quote_identifier($self->_sequence_name($table, $_->{name})) } $self->_identity_columns($spec);
}

sub _sequence_name { $_[0]->_identity_helper_name($_[1], $_[2], 'seq') }

sub _identity_columns {
    grep { $_->{identity} } @{($_[1] // {})->{columns} // []};
}

sub _scope {
    my $self = shift;
    my ($dbh, $temp, $column) = @_;
    return "         WHERE database_name = current_database()\n           AND schema_name   = current_schema()\n" unless defined $temp;
    return "         WHERE database_name = 'temp'\n           AND " . ($column // 'table_name') . " = " . $dbh->quote($temp) . "\n";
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
