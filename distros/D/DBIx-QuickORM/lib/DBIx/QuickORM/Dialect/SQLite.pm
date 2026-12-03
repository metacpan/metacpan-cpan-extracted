package DBIx::QuickORM::Dialect::SQLite;
use strict;
use warnings;

our $VERSION = '0.000034';

use DBD::SQLite::Constants qw/DBD_SQLITE_STRING_MODE_UNICODE_STRICT/;

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Dialect';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::SQLite - SQLite dialect.

=head1 DESCRIPTION

The dialect for SQLite, through L<DBD::SQLite>. It gives the ORM the SQL,
binding, and catalog queries SQLite needs.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::SQLite

    my $sqlite = DBIx::QuickORM::Dialect->for_name('sqlite');

B<NOTES:>

=over 4

=item 1.

The examples on this page use the C<$dialect>, C<$dbh>, and C<$sqlite> above.

=item 2.

This dialect keeps most defaults of L<DBIx::QuickORM::Dialect>, and adds strict UTF-8 sessions, enforced foreign keys, SQLite's type affinity rules, and its extended result codes.

=item 3.

SQLite has no session time zone.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $ns = $dialect->namespace($dbh)

Always returns C<main>.

    my $ns = $dialect->namespace($dbh);    # 'main'

B<NOTES:>

=over 4

=item 1.

Attached databases and C<temp> are not part of the namespace.

=back

=item $why = $dialect->unsupported

Returns a reason for SQLite older than 3.35, the first version with
C<RETURNING>, and undef otherwise.

    my $old = DBIx::QuickORM::Dialect->for_name('sqlite', '3.34');
    my $why = $old->unsupported;    # 'QuickORM needs SQLite 3.35 or later for RETURNING, found 3.34.0'

=item ($parser, $formatter) = $dialect->datetime_format

Returns L<DateTime::Format::Pg> as the parser, and undef as the formatter.

    my ($parser, $formatter) = $sqlite->datetime_format;    # ('DateTime::Format::Pg', undef)

B<NOTES:>

=over 4

=item 1.

L<DBIx::QuickORM::Type::DateTime> then writes values itself, keeping the colon in an offset (C<+05:30>) that SQLite's date functions need.

=back

=back

=cut

sub namespace       { 'main' }
sub unsupported     { $_[0]->_too_old(3_035_000, 'SQLite 3.35', 'RETURNING') }
sub datetime_format { ('DateTime::Format::Pg', undef) }

=pod

=over 4

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns undef, since an identity in SQLite is the rowid alias, a single
C<integer> primary key declared on its column. Croaks for any other column.

    my $field = {
        name     => 'id',
        db_type  => 'integer',
        identity => 1,
    };

    my $none = $sqlite->identity_sql('drafts', $field, 1);    # undef: "id" integer PRIMARY KEY is enough

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns a blob literal.

    my $literal = $sqlite->quote_binary($dbh, "\xDE\xAD");    # X'dead'

=item $sql = $dialect->setting_sql($name, $value)

Returns C<PRAGMA $name = $value>, since SQLite's settings are pragmas.

    my $sql = $sqlite->setting_sql(busy_timeout => 5000);    # PRAGMA busy_timeout = 5000

=item $column = $dialect->rowid_alias(\%spec)

Returns the single C<integer> primary key column. That column is the row id,
so SQLite fills it.

    my $spec = {
        pk      => ['id'],
        columns => [
            {
                name    => 'id',
                db_type => 'integer',
            },
        ],
    };

    my $rowid = $sqlite->rowid_alias($spec);    # 'id'

=item @sql = $dialect->create_enum_sql($name, \@values)

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values, temp => $bool)

SQLite has no enum types. An enum column is C<text> with a check that the
value is one of the enum's values, and nothing is created for the enum.

    my @none = $sqlite->create_enum_sql(post_status => ['draft', 'live']);    # ()

    my ($type, $check) = $sqlite->enum_column('status', 'post_status', ['draft', 'live']);
    # 'text' and q{"status" IN ('draft', 'live')}

=item $sql = $dialect->add_foreign_key_sql($table, \%fk)

Croaks, since SQLite cannot add a foreign key to a table already created.

    my $ok = eval { $sqlite->add_foreign_key_sql(posts => {}); 1 };    # croaks

B<NOTES:>

=over 4

=item 1.

As a result, SQLite cannot build tables that reference each other.

=back

=back

=cut

sub identity_sql {
    my $self = shift;
    my ($table, $field, $inline_pk) = @_;
    croak "An identity column in a SQLite table must be its only primary key column, declared 'integer'" unless $inline_pk;
    return undef;
}

sub quote_binary    { "X'" . unpack('H*', $_[2]) . "'" }
sub setting_sql     { "PRAGMA $_[1] = " . $_[0]->_setting_value($_[2]) }
sub create_enum_sql { () }

sub rowid_alias {
    my $self   = shift;
    my ($spec) = @_;
    my $pk     = $spec->{pk};
    return undef unless $pk && @$pk == 1;
    my ($column) = grep { $_->{name} eq $pk->[0] } @{$spec->{columns}};
    return $column && lc($column->{db_type} // '') eq 'integer' ? $pk->[0] : undef;
}

sub enum_column {
    my $self = shift;
    my ($column, $enum, $values) = @_;
    return ('text', $self->_enum_check($column, $values));
}

sub add_foreign_key_sql { croak "SQLite cannot add a foreign key to an existing table, so tables that reference each other cannot be built" }

=pod

=over 4

=item $dialect->init_session($dbh, $time_zone)

Sets C<sqlite_string_mode> to C<DBD_SQLITE_STRING_MODE_UNICODE_STRICT>, turns
on C<sqlite_extended_result_codes>, and turns on foreign keys. The time zone
is not used.

    $dialect->init_session($dbh, 'UTC');

    my ($enforced) = $dbh->selectrow_array('PRAGMA foreign_keys');    # 1

B<NOTES:>

=over 4

=item 1.

In strict mode, the driver croaks if it reads invalid UTF-8 from the database.

=item 2.

Extended result codes tell the constraint errors apart.

=item 3.

SQLite enforces foreign keys only when a connection asks, so every connection the ORM opens or is given asks.

=back

=back

=cut

sub init_session {
    my $self = shift;
    my ($dbh) = @_;
    $dbh->{sqlite_string_mode}           = DBD_SQLITE_STRING_MODE_UNICODE_STRICT;
    $dbh->{sqlite_extended_result_codes} = 1;
    $dbh->do('PRAGMA foreign_keys = ON');
    return;
}

my %NATIVE_KIND = (
    (map { $_ => 'lock_timeout' } 5, 261, 517, 773, 6, 262, 518),
    2067 => 'unique_violation',
    1555 => 'unique_violation',
    787  => 'foreign_key_violation',
    1299 => 'not_null_violation',
    275  => 'check_violation',
);

=pod

=over 4

=item \%kinds = $dialect->native_error_kinds

Returns kinds for SQLite's extended result codes.

    my $kind = $sqlite->error_kind(2067, undef);    # 'unique_violation'

The codes:

=for highlighter language=text

    SQLITE_BUSY (5) and its extended codes    lock_timeout
    SQLITE_LOCKED (6) and its extended codes  lock_timeout
    SQLITE_CONSTRAINT_UNIQUE (2067)           unique_violation
    SQLITE_CONSTRAINT_PRIMARYKEY (1555)       unique_violation
    SQLITE_CONSTRAINT_FOREIGNKEY (787)        foreign_key_violation
    SQLITE_CONSTRAINT_NOTNULL (1299)          not_null_violation
    SQLITE_CONSTRAINT_CHECK (275)             check_violation

=back

=cut

sub native_error_kinds { \%NATIVE_KIND }

=pod

=over 4

=item $bool = $dialect->supports_second_connection($dbh)

Returns true only for a database file.

=for highlighter language=perl

    my $shared = $dialect->supports_second_connection($dbh);    # 0 for an in-memory database

B<NOTES:>

=over 4

=item 1.

Another connection to C<:memory:>, an empty file name, or C<mode=memory> would open a new, empty database.

=item 2.

A shared in-memory database counts as in-memory too.

=back

=back

=cut

sub supports_second_connection {
    my $self  = shift;
    my ($dbh) = @_;
    my $file  = $dbh->sqlite_db_filename;
    return defined($file) && length($file) ? 1 : 0;
}

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns the database file's absolute path, or undef for an in-memory database.

    my $key = $dialect->scan_cache_key($dbh, 'main');    # undef for an in-memory database

B<NOTES:>

=over 4

=item 1.

The scan of an in-memory database is never cached, since its tables can change with no scan to notice.

=back

=back

=cut

sub scan_cache_key {
    my $self  = shift;
    my ($dbh) = @_;
    my $file  = $dbh->sqlite_db_filename;
    return undef unless defined($file) && length($file);
    return join "\0" => 'SQLite', $file;
}

=pod

=over 4

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->tables_sql($dbh, $temp)

These return the scan queries (C<tables_sql()>, C<fields_sql()>,
C<pk_sql()>, C<unique_sql()>, C<fk_sql()>). They read C<main.sqlite_master>
and the table pragmas. With C<$temp> they read C<temp.sqlite_master> for that
one table or view.

    $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, 'scratch'));    # [['scratch', 'id']]

B<NOTES:>

=over 4

=item 1.

SQLite's own C<sqlite_*> tables are left out.

=item 2.

Fields come from C<pragma_table_xinfo>. Generated fields are included, but the hidden columns of virtual tables are not.

=item 3.

The queries mark a field as filled by the database if it has a default, is generated, or is the rowid alias. They mark generated fields as refusing values.

=item 4.

The rowid alias is a key column of a table with no C<pk> index, as SQLite decides it. C<INT PRIMARY KEY>, C<INTEGER PRIMARY KEY DESC>, C<WITHOUT ROWID> tables, and compound keys have no rowid alias.

=back

=back

=cut

sub tables_sql {
    my $self = shift;
    my ($from, $where) = $self->_scope(@_);
    return "SELECT m.name, CASE m.type WHEN 'view' THEN 'view' END\n$from$where";
}

# hidden = 1 marks the hidden columns of virtual tables. Generated columns use 2 and 3.
sub fields_sql {
    my $self = shift;
    my ($from, $where, $schema) = $self->_scope(@_);
    return <<"    EOT";
        SELECT m.name, x.name, x.type, NULL,
               CASE WHEN x.hidden IN (2, 3)
                      OR upper(x.dflt_value) <> 'NULL'
                      OR (x.pk > 0 AND NOT EXISTS (SELECT 1 FROM pragma_index_list(m.name, '$schema') il WHERE il.origin = 'pk'))
                    THEN 1 END,
               CASE WHEN x.hidden IN (2, 3) THEN 1 END
$from
          JOIN pragma_table_xinfo(m.name, '$schema') x
$where
           AND x.hidden != 1
    EOT
}

sub pk_sql {
    my $self = shift;
    my ($from, $where, $schema) = $self->_scope(@_);
    return <<"    EOT";
        SELECT m.name, x.name
$from
          JOIN pragma_table_xinfo(m.name, '$schema') x
$where
           AND x.pk > 0
      ORDER BY m.name, x.pk
    EOT
}

# An expression column has no name.
sub unique_sql {
    my $self = shift;
    my ($from, $where, $schema) = $self->_scope(@_);
    return <<"    EOT";
        SELECT m.name, il.name, ii.name
$from
          JOIN pragma_index_list(m.name, '$schema') il
          JOIN pragma_index_info(il.name, '$schema') ii
$where
           AND il."unique" = 1
           AND il.partial = 0
    EOT
}

sub fk_sql {
    my $self = shift;
    my ($from, $where, $schema) = $self->_scope(@_);
    return <<"    EOT";
        SELECT m.name, fk.id, fk."from", fk."table", fk."to"
$from
          JOIN pragma_foreign_key_list(m.name, '$schema') fk
$where
      ORDER BY m.name, fk.id, fk.seq
    EOT
}

=pod

=over 4

=item $affinity = $dialect->affinity($db_type)

Applies SQLite's own rules to the declared type first, then the inherited
lookup. If neither gives an affinity, it returns C<numeric>.

    my $string = $sqlite->affinity('VARCHAR(20)');    # 'string'
    my $binary = $sqlite->affinity('');               # 'binary'
    my $known  = $sqlite->affinity('boolean');        # 'boolean', from the inherited lookup
    my $other  = $sqlite->affinity('geometry');       # 'numeric'

The rules, in order:

=for highlighter language=text

    INT                 numeric
    CHAR, CLOB, TEXT    string
    BLOB, or no type    binary
    REAL, FLOA, DOUB    numeric

=back

=cut

sub affinity {
    my $self = shift;
    my ($db_type) = @_;

    my $t = uc($db_type);
    return 'numeric' if $t =~ m/INT/;
    return 'string'  if $t =~ m/CHAR|CLOB|TEXT/;
    return 'binary'  if $t =~ m/BLOB/ || $t !~ m/\S/;
    return 'numeric' if $t =~ m/REAL|FLOA|DOUB/;

    return $self->_known_affinity($db_type) // 'numeric';
}

sub _server_version {
    my $class     = shift;
    my ($dbh)     = @_;
    my ($version) = $dbh->selectrow_array('SELECT sqlite_version()');
    return $class->_version_number($version);
}

sub _inline_pk {
    my $self   = shift;
    my ($spec) = @_;
    my $pk     = $spec->{pk};
    return () unless $pk && @$pk == 1;
    my ($column) = grep { $_->{name} eq $pk->[0] } @{$spec->{columns}};
    return () unless $column && $column->{identity} && lc($column->{db_type} // '') eq 'integer';
    return ($pk->[0]);
}

sub _scope {
    my $self = shift;
    my ($dbh, $temp) = @_;
    my $schema = defined($temp) ? 'temp' : 'main';
    my $where  = "         WHERE m.type IN ('table', 'view')\n";
    $where .= defined($temp) ? "           AND m.name = " . $dbh->quote($temp) . "\n" : "           AND m.name NOT LIKE 'sqlite\\_%' ESCAPE '\\'\n";
    return ("          FROM $schema.sqlite_master m\n", $where, $schema);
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
