package DBIx::QuickORM::Dialect::DuckDB;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Dialect';
use DBIx::QuickORM::Registry::Dialect;
use Role::Tiny::With qw/with/;
# Returning supplies the supports_returning_*() answers and returning_write_sql().
with 'DBIx::QuickORM::Role::Dialect::Returning';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::DuckDB - DuckDB dialect.

=head1 DESCRIPTION

The dialect for DuckDB, through L<DBD::DuckDB>. The ORM uses it
to write SQL, bind values, and read the catalog on DuckDB.

=head1 WARNING: EXTRA EXPERIMENTAL

B<Consider this dialect more experimental than the others.> L<DBD::DuckDB> 0.16
has flaws that QuickORM cannot fully work around. Some of them change your data
without an error.

=over 4

=item * B<Long decimals are read wrong.> A C<DECIMAL> with more than about 15 digits comes back with its last digits changed. An C<update()> or C<delete()> on a row with such a key may then match no row, without an error. If the changed key belongs to another row, that row is updated or deleted instead.

=item * B<Fractions of a second may be read wrong.> The driver drops the leading zeros of the fraction, so 500 microseconds are read as C<.500>, which is half a second. A time before 1970 that has a fraction is read wrong too, usually one second late. If the primary key holds such a time, C<update()> and C<delete()> change nothing in the database, and give no error. If the changed time is another row's key, that row is updated or deleted instead.

=item * B<cas_update() may never succeed.> If a field it compares holds a long decimal, or a time that is read wrong, C<cas_update()> writes nothing and returns undef, even when nobody else changed the row. A loop that retries until it succeeds never ends.

=item * B<Values in your own SQL may change.> The driver guesses a bind's type from its text, even for a text column. C<'02134'> is stored as C<'2134.0'>, and C<'False'> as C<'true'>. Long decimals and whole numbers above 9007199254740992 lose digits. To insert such a value exactly, prepare the statement on the database handle, and pass C<< {TYPE => DBI::SQL_VARCHAR()} >> as the third argument of C<bind_param()>. The ORM's own inserts and updates are not affected.

=item * B<Conditions in your own SQL may match the wrong rows.> This can happen with or without C<SQL_VARCHAR>, so use C<where()> on a handle.

=item * B<Some where() conditions may match the wrong rows too.> This can happen when one condition holds a number of more than 15 digits together with a fraction, or together with a number that is too large for the column. In a subquery (a handle given as a value), conditions on numbers, or on text that looks like a number, may match the wrong rows or croak.

=back

Do not use a C<DECIMAL>, or a time with a fraction, as a key. For decimals that must
stay exact, use C<VARCHAR>. For C<cas_update()>, use the C<cas> argument to compare a whole
number, such as a version counter, instead of a time or a long decimal.

Decimals that are read wrong, and numbers that change when they are bound, are reported at
L<https://github.com/giterlizzi/perl-DBD-DuckDB/issues/61>.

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

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates)

Returns false for a view, and when C<\@updates> is not empty and another
table's foreign key references the table. Otherwise it returns true.

    my $map   = $orm->connection->db_map;
    my $posts = $duckdb->supports_upsert($map->table_ref('posts'), $map, [['title', 'excluded."title"']]);    # 1
    my $users = $duckdb->supports_upsert($map->table_ref('users'), $map, [['name', 'excluded."name"']]);      # 0, posts references users
    my $kept  = $duckdb->supports_upsert($map->table_ref('users'), $map, []);                                 # 1

B<NOTES:>

=over 4

=item 1.

DuckDB 2.0 raises a foreign key error for C<ON CONFLICT DO UPDATE> on a row that another table references, even when no key field changes. C<ON CONFLICT DO NOTHING> works. Where this returns false, C<upsert()> reads the row first, then updates or inserts it.

=item 2.

DuckDB also refuses C<UPDATE ... RETURNING> on such a row. So C<update_row()> and C<upsert()> on such a table read the row back with a second query in the same transaction.

=back

=item $bool = $dialect->update_returning_refused(\%table, $map)

Returns true when another table's foreign key references the table, and
false otherwise.

    my $refused = $duckdb->update_returning_refused($map->table_ref('users'), $map);    # 1, posts references users

=back

=cut

sub db_type_keys               { ('duckdb', 'any') }
sub supports_savepoints        { 0 }
sub supports_second_connection { 0 }
sub bind_limit                 { 7000 }
sub datetime_format            { ('DateTime::Format::Pg', 'DateTime::Format::Pg') }
sub namespace                  { ($_[1]->selectrow_array('SELECT current_schema()'))[0] }

sub supports_upsert {
    my $self = shift;
    my ($t, $map, $updates) = @_;
    return 0 if $t->{view};
    return 1 unless @$updates;
    return $self->_referenced($t, $map) ? 0 : 1;
}

# DuckDB 2.0 runs an UPDATE as a DELETE then an INSERT, and checks foreign keys before it can see the INSERT, so it
# raises a foreign key error on a referenced row. DuckDB documents this as "over-eager constraint checking"
# (https://duckdb.org/docs/current/sql/indexes). So UPDATE ... RETURNING is refused on a referenced table. Drop this
# and the check in supports_upsert() once DuckDB fixes that check.
sub update_returning_refused { $_[0]->_referenced($_[1], $_[2]) }

# True when another table's foreign key in the map references the table.
sub _referenced {
    my $self = shift;
    my ($t, $map) = @_;
    my $name = $t->{name};
    return (grep { ($_->fk // {})->{$name} } values %{$map->tables}) ? 1 : 0;
}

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
    return $self->SUPER::_namespace_and_scan_key($dbh) if $self->can('namespace') != \&namespace || $self->can('scan_cache_key') != \&scan_cache_key;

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

=item $attrs = $dialect->bind_attrs(\%field)

Makes DBD::DuckDB store text and numbers as given. The driver sends a value that
looks like a number as a floating point number, so C<'02134'> in a C<VARCHAR>
column would be stored as C<'2134.0'>, and C<9007199254740993> in a C<BIGINT>
column as C<9007199254740992>.

=over 4

=item * For text, enum, JSON, and bit string fields, returns C<< {TYPE => SQL_VARCHAR} >>.

=item * For integer fields of 64 bits or more, returns a sub that takes a value. It returns C<< {TYPE => SQL_VARCHAR} >> for a whole number, and undef for anything else.

=item * For decimal fields, returns a sub that takes a value. It returns C<< {TYPE => SQL_VARCHAR} >> for a number that the column can hold exactly, or that has more than 15 digits. For any other 0 or 1 it returns C<< {TYPE => SQL_DOUBLE} >>. For anything else it returns undef.

=item * For smaller integer fields and floating point fields, returns a sub that takes a value. It returns C<< {TYPE => SQL_DOUBLE} >> for 0 and 1, which the driver would send as booleans, and undef for anything else.

=back

    my $attrs = $duckdb->bind_attrs({type => 'varchar', affinity => 'string'});    # {TYPE => SQL_VARCHAR}

    my $pick  = $duckdb->bind_attrs({type => 'bigint', affinity => 'numeric'});
    my $large = $pick->('9007199254740993');    # {TYPE => SQL_VARCHAR}
    my $other = $pick->('2.4');                 # undef

B<NOTES:>

=over 4

=item 1.

If a number is sent as text and is too large for the column, DuckDB croaks.

=item 2.

DuckDB converts text to the column's type before it compares values. A decimal with more than 15 digits is therefore rounded to the column's scale, both when it is stored and in a C<where()>.

=back

=back

=cut

# DBD::DuckDB 0.16 guesses a value's type from its text (giterlizzi/perl-DBD-DuckDB#61).
my $AS_TEXT   = {TYPE => DBI::SQL_VARCHAR()};
my $AS_DOUBLE = {TYPE => DBI::SQL_DOUBLE()};
my %TEXT      = map { $_ => 1 } qw/string enum json bit/;

sub bind_attrs {
    my $self     = shift;
    my ($field)  = @_;
    my $facts    = $field && $self->type_facts($field->{type} // '');
    my $category = $facts ? $facts->{category} // '' : '';

    return $AS_TEXT                                       if $TEXT{$category};
    return \&_integer_attrs                               if $category eq 'integer' && ($facts->{bits} // 64) >= 64;
    return \&_number_attrs                                if $category eq 'integer' || $category eq 'float';
    return $self->_decimal_attrs($field->{db_type} // '') if $category eq 'decimal';
    return $self->SUPER::bind_attrs(@_);
}

# The driver sends 0 and 1 as booleans, which DuckDB refuses to compare with a floating point number.
sub _number_attrs { defined($_[0]) && $_[0] =~ m/^[01]\z/ ? $AS_DOUBLE : undef }

# Every whole number goes as text, small ones too: in a list that mixes text and floating point numbers, DuckDB compares
# all of them as floating point. A fraction does not, since DuckDB would round '2.4' to 2 before it compares it with an
# integer column, and n < 2.4 would miss 2. A column of fewer bits needs none of this.
sub _integer_attrs { defined($_[0]) && $_[0] =~ m/^[-+]?\d+\z/ ? $AS_TEXT : undef }

# A decimal goes as text when the column can hold it exactly, or when it has too many digits for a floating point
# number. DuckDB would round any other value to the column's scale before comparing it, if it went as text.
sub _decimal_attrs {
    my $self = shift;
    my ($db_type) = @_;
    my ($precision, $scale) = $db_type =~ m/\(\s*(\d+)\s*(?:,\s*(\d+)\s*)?\)/ ? ($1, $2 // 0) : (18, 3);    # DuckDB's default

    return sub {
        my ($int, $fraction) = ($_[0] // '') =~ m/^[-+]?(?=\.?\d)0*(\d*)(?:\.(\d*))?\z/ or return undef;
        $fraction //= '';
        my $fits = length($int) <= $precision - $scale && length($fraction) <= $scale;
        $fraction =~ s/^0+// unless length $int;                                                            # 0.0333 has 3 digits
        return $AS_TEXT if $fits || length($int) + length($fraction) > 15;
        return $_[0] =~ m/^[01]\z/ ? $AS_DOUBLE : undef;    # as in _number_attrs()
    };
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
    return $self->_upgrade_text(@_);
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

sub unique_rows {
    my $self = shift;
    my ($dbh, $temp) = @_;

    my @rows = @{$self->SUPER::unique_rows($dbh, $temp)};
    for my $index (@{$self->_rows($dbh, $self->unique_index_sql($dbh, $temp))}) {
        my ($table, $name, $expressions) = @$index;
        my @fields = $expressions =~ $INDEX_FIELDS ? map { s/^'"(.*)"'\z/$1/r } split /, / => $1 : (undef);
        push @rows => map { [$table, "index $name", $_] } @fields;
    }

    return \@rows;
}

sub sequence_sql {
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

# Not listed: NULL, TYPE and TUPLE, which no table column can have. DuckDB accepts the size of a VARCHAR and ignores it.
# DECIMAL is exact in the database, but DBD::DuckDB 0.16 reads it through a double (giterlizzi/perl-DBD-DuckDB#61).
# This sub is long because it is one table, with a line for each column type.
sub db_type_map {
    my %types = (
        tinyint   => {category => 'integer', affinity => 'numeric', bits => 8},
        smallint  => {category => 'integer', affinity => 'numeric', bits => 16},
        integer   => {category => 'integer', affinity => 'numeric', bits => 32},
        bigint    => {category => 'integer', affinity => 'numeric', bits => 64},
        hugeint   => {category => 'integer', affinity => 'numeric', bits => 128},
        utinyint  => {category => 'integer', affinity => 'numeric', bits => 8,   unsigned => 1},
        usmallint => {category => 'integer', affinity => 'numeric', bits => 16,  unsigned => 1},
        uinteger  => {category => 'integer', affinity => 'numeric', bits => 32,  unsigned => 1},
        ubigint   => {category => 'integer', affinity => 'numeric', bits => 64,  unsigned => 1},
        uhugeint  => {category => 'integer', affinity => 'numeric', bits => 128, unsigned => 1},
        bignum    => {category => 'integer', affinity => 'string'},
        decimal   => {category => 'decimal', affinity => 'numeric', inexact => 1, args => [qw/precision scale/], max_size => 38},
        float     => {category => 'float',   affinity => 'numeric', bits    => 32},
        double    => {category => 'float',   affinity => 'numeric', bits    => 64},

        (map { $_ => {alias_of => 'tinyint'} } qw/int1/),
        (map { $_ => {alias_of => 'smallint'} } qw/int2 int16 short/),
        (map { $_ => {alias_of => 'integer'} } qw/int int4 int32 signed integral/),
        (map { $_ => {alias_of => 'bigint'} } qw/int8 int64 long oid/),
        int128  => {alias_of => 'hugeint'},
        uint8   => {alias_of => 'utinyint'},
        uint16  => {alias_of => 'usmallint'},
        uint32  => {alias_of => 'uinteger'},
        uint64  => {alias_of => 'ubigint'},
        uint128 => {alias_of => 'uhugeint'},
        varint  => {alias_of => 'bignum'},
        numeric => {alias_of => 'decimal'},
        dec     => {alias_of => 'decimal'},
        real    => {alias_of => 'float'},
        float4  => {alias_of => 'float'},
        float8  => {alias_of => 'double'},

        varchar => {category => 'string', affinity => 'string', args => ['size']},
        (map { $_ => {alias_of => 'varchar'} } qw/text char nvarchar string bpchar/),
        blob => {category => 'binary', affinity => 'binary'},
        (map { $_ => {alias_of => 'blob'} } qw/binary varbinary bytea/),

        boolean   => {category => 'boolean', affinity => 'boolean'},
        bool      => {alias_of => 'boolean'},
        logical   => {alias_of => 'boolean'},
        bit       => {category => 'bit', affinity => 'string'},
        bitstring => {alias_of => 'bit'},
        uuid      => {category => 'uuid', affinity => 'string'},
        guid      => {alias_of => 'uuid'},
        json      => {category => 'json', affinity => 'string'},

        date           => {category => 'time',     affinity => 'string', time   => 'date'},
        time           => {category => 'time',     affinity => 'string', time   => 'time'},
        timetz         => {category => 'time',     affinity => 'string', time   => 'time'},
        time_ns        => {category => 'time',     affinity => 'string', time   => 'time'},
        timestamp      => {category => 'time',     affinity => 'string', time   => 'timestamp'},
        timestamp_s    => {category => 'time',     affinity => 'string', time   => 'timestamp'},
        timestamp_ms   => {category => 'time',     affinity => 'string', time   => 'timestamp'},
        timestamp_ns   => {category => 'time',     affinity => 'string', time   => 'timestamp'},
        timestamptz    => {category => 'time',     affinity => 'string', time   => 'timestamptz'},
        timestamptz_ns => {category => 'time',     affinity => 'string', time   => 'timestamptz'},
        interval       => {category => 'interval', affinity => 'string', no_key => 1},

        datetime                   => {alias_of => 'timestamp'},
        timestamp_us               => {alias_of => 'timestamp'},
        'time with time zone'      => {alias_of => 'timetz'},
        'timestamp with time zone' => {alias_of => 'timestamptz'},

        enum     => {category => 'enum', affinity => 'string', args => ['values'], needs => 1},
        struct   => {category => 'container', affinity => 'string', args => ['fields'], needs => 1, no_key => 1},
        row      => {alias_of => 'struct'},
        map      => {category => 'container', affinity => 'string', args   => [qw/subtype subtype/], needs => 2, no_key => 1},
        union    => {category => 'container', affinity => 'string', args   => ['fields'],            needs => 1, no_key => 1},
        variant  => {category => 'other',     affinity => 'string', no_key => 1},
        geometry => {category => 'geometry',  affinity => 'string'},
    );

    my %common = (
        uuid         => 'uuid',
        json         => 'json',
        datetime     => 'timestamptz',
        boolean      => 'boolean',
        text         => 'text',
        indexed_text => 'text',
        decimal      => 'decimal(38,10)',
        binary       => 'blob',
    );
    return {db_types => \%types, common_map => \%common};
}

DBIx::QuickORM::Registry::Dialect->register(drivers => ['DuckDB']);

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
