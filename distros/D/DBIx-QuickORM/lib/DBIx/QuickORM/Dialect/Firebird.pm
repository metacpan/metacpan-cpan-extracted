package DBIx::QuickORM::Dialect::Firebird;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Dialect';
use DBIx::QuickORM::Registry::Dialect;
use Role::Tiny::With qw/with/;
# Returning supplies the supports_returning_*() answers and returning_write_sql().
# DriverTransactions supplies begin_root(), commit_root(), rollback_root(), init_session_level() and
# reset_session_level().
with 'DBIx::QuickORM::Role::Dialect::Returning', 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::Firebird - Firebird dialect.

=head1 DESCRIPTION

The dialect for Firebird 5.0 and later, through L<DBD::Firebird>. The ORM
uses it to write SQL, bind values, and read the catalog on Firebird.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::Firebird

    my $firebird = DBIx::QuickORM::Dialect->for_name('firebird');

B<NOTES:>

=over 4

=item 1.

The examples on this page use the C<$dialect>, C<$dbh>, and C<$firebird> above.

=item 2.

The DSN must hold C<ib_charset=UTF8>, such as C<dbi:Firebird:db=/data/app.fdb;host=localhost;ib_charset=UTF8>. Without it, C<init_session()> croaks.

=item 3.

This dialect differs from L<DBIx::QuickORM::Dialect> in these ways:

=over 4

=item * Transactions open and end through the driver, which also sets their isolation level.

=item * One C<INSERT> writes one row, since Firebird has no multi-row C<VALUES>.

=item * Firebird has no temporary tables or views that belong to one connection, so the ORM cannot make them.

=item * The database file is the namespace, since Firebird 5 has no schemas.

=back

=item 4.

If a bound string is longer than the C<VARCHAR> column it is compared with or written to, DBD::Firebird croaks with "String truncation", even in a C<WHERE>.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 LOCK TIMEOUT AND OTHER TRANSACTION PARAMETERS

To set a lock timeout or another transaction parameter, pass
C<< isolation => 'server' >> to C<new()>, and set the parameters in your
C<connect> sub:

    my $orm = DBIx::QuickORM->new(
        isolation => 'server',    # the ORM sets no parameters
        connect   => sub {
            my $dbh = DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1});
            $dbh->func(
                -isolation_level => ['read_committed', 'record_version'],
                -lock_resolution => {wait => 7},    # wait up to 7 seconds for a lock
                'fb_set_tx_param',
            ) or die $dbh->errstr;
            return $dbh;
        },
    );

Every transaction then runs with these parameters, unless you give a level to
C<txn()>:

=over 4

=item * C<read committed> or C<serializable> - The ORM sets the level with C<fb_set_tx_param()>, which replaces all of your parameters. After the transaction, the session is at C<snapshot> with no lock timeout. To restore your parameters, call C<< $orm->connection->dbh->func(..., 'fb_set_tx_param') >> again.

=item * C<repeatable read> - The ORM sets nothing, because a Firebird session starts at that level. The transaction runs with your parameters, whatever level they set.

=back

C<< isolation => 'repeatable read' >> leaves your parameters alone in the same
way. With any other C<isolation>, the default included, the ORM replaces them
when it connects. Do not call C<fb_set_tx_param()> yourself then, because the
ORM does not see the change and may skip setting a level.

Under C<AutoCommit>, DBD::Firebird commits the open autocommit transaction
when the level changes.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $why = $dialect->unsupported

Returns undef if QuickORM can use the server. If the server is older than
Firebird 5.0, it returns a string that says why QuickORM cannot use it.
Firebird 5.0 is the first version whose C<UPDATE> and C<DELETE> return several
rows with C<RETURNING>.

    my $old = DBIx::QuickORM::Dialect->for_name('firebird', '4.0.5');
    my $why = $old->unsupported;    # 'QuickORM needs Firebird 5.0 or later for RETURNING, found 4.0.5'

=item $dialect->begin_root($conn, $level)

Firebird has no C<BEGIN>, so transactions open and end through the driver (see
L<DBIx::QuickORM::Role::Dialect::DriverTransactions>). If the session is at
another level, C<begin_root()> first sets the level with the driver method
C<fb_set_tx_param()>. After the transaction, the session returns to the
C<isolation> given to C<new()>. The default is C<read committed>. With
C<'server'>, the session returns to C<snapshot>.

For your own transaction parameters, see
L</"LOCK TIMEOUT AND OTHER TRANSACTION PARAMETERS">.

The levels map to these Firebird isolation levels:

=over 4

=item * C<READ COMMITTED> - C<read_committed> with C<record_version>. Firebird 4 and later run it as C<READ CONSISTENCY> unless the server sets C<ReadConsistency = 0>. With C<ReadConsistency = 0> it runs as C<record_version>, which the ORM's tests do not cover.

=item * C<REPEATABLE READ> - C<snapshot>.

=item * C<SERIALIZABLE> - C<snapshot_table_stability>, which keeps other transactions from writing the tables this one reads.

=back

=item $bool = $dialect->supports_isolation

Returns true.

    my $levels = $firebird->supports_isolation;    # 1

=item @levels = $dialect->isolation_levels

Returns C<READ COMMITTED>, C<REPEATABLE READ>, and C<SERIALIZABLE>. Firebird
has no C<READ UNCOMMITTED>.

    my @levels = $firebird->isolation_levels;    # ('READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE')

=item $level = $dialect->session_isolation_level

Returns C<REPEATABLE READ>. A new session starts at DBD::Firebird's default
level, C<snapshot>, which the ORM calls C<REPEATABLE READ>.

    my $start = $firebird->session_isolation_level;    # 'REPEATABLE READ'

=item @sql = $dialect->session_isolation_sql($level)

Returns an empty list. Firebird has no statement that sets the level.

    my @set = $firebird->session_isolation_sql('SERIALIZABLE');    # ()

=item $dialect->set_session_level($conn, $level)

Sets the isolation level of the connection's next transactions with the driver
method C<fb_set_tx_param()>. Returns nothing. Croaks if the level is not one
of C<isolation_levels()>, or if the driver fails.

=item $rows = $dialect->insert_rows_limit

Returns 1.

    my $rows = $firebird->insert_rows_limit;    # 1

=item $n = $dialect->bind_limit

Returns 32767, the most parameters Firebird takes in one statement.

    my $max = $firebird->bind_limit;    # 32767

=item $bool = $dialect->reruns_failed_statements

Returns false. A C<CREATE>, C<ALTER>, or C<DROP> on a connection ends all of
its prepared statements, and L<DBD::Firebird> refuses to run them again. So the
ORM prepares its statements again after an error.

    my $reruns = $firebird->reruns_failed_statements;    # 0

=item $bool = $dialect->supports_returning_update(\%table)

Returns false for a table that has a C<BLOB> field, or a field whose type is
a domain that does not hold numbers or booleans. Otherwise it returns true.
When it returns false, the ORM reads an updated row back with a C<SELECT> in
the same transaction.

    my $notes = {
        name   => 'notes',
        fields => {body => $firebird->field_facts('BLOB SUB_TYPE TEXT')},
    };
    my $returning = $firebird->supports_returning_update($notes);    # 0

B<NOTES:>

=over 4

=item 1.

DBD::Firebird 1.68 croaks when a C<BLOB> value is bound in C<UPDATE ... RETURNING>.

=item 2.

The map does not say whether a domain holds a C<BLOB>, so a domain counts as one unless it holds numbers or booleans.

=back

=back

=cut

sub db_type_keys             { ('firebird', 'any') }
sub supports_isolation       { 1 }
sub isolation_levels         { ('READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE') }
sub session_isolation_level  { 'REPEATABLE READ' }
sub session_isolation_sql    { $_[0]->check_isolation($_[1]); return () }
sub insert_rows_limit        { 1 }
sub reruns_failed_statements { 0 }
sub bind_limit               { 32767 }
sub unsupported              { $_[0]->_too_old(5_000_000, 'Firebird 5.0', 'RETURNING') }

# Firebird keeps the base lock_select_sql(), which adds no lock, and the base supports_upsert(), so upsert() takes the
# composed path and reads the row without a lock. If another session changes the row before the update, Firebird
# raises an update conflict (-913), which error_kind() reports as a retriable deadlock.

# DBD::Firebird 1.68 commits an INSERT ... RETURNING only at finish(), not after the last fetch. And while the handle is
# active, DBI's cache prepares the statement again for the next insert.
sub commits_at_finish { 1 }

# While a handle is open, other connections cannot change or drop its table. DDL on the same connection ends it.
sub keeps_handles { 0 }

# Firebird 5 runs UPDATE ... RETURNING as a query, and DBD::Firebird 1.68 refuses to bind a BLOB to a query. The type of
# a domain is not listed in db_type_map(), and may be a BLOB when its affinity is that of a BLOB.
sub supports_returning_update {
    my $self = shift;
    my ($table) = @_;
    return 1 unless $table;
    my @fields = grep { $_->{affinity} =~ m/^(?:string|binary)\z/ } values %{$table->{fields}};
    return (grep { $_->{type} =~ m/^blob\b/ || !$self->type_facts($_->{type}) } @fields) ? 0 : 1;
}

my %TX_ISOLATION = (
    'READ COMMITTED'  => ['read_committed', 'record_version'],
    'REPEATABLE READ' => 'snapshot',
    'SERIALIZABLE'    => 'snapshot_table_stability',
);

sub set_session_level {
    my $self = shift;
    my ($conn, $level) = @_;
    $self->_set_tx_isolation($conn->dbh, $level);
    return;
}

sub _set_tx_isolation {
    my $self = shift;
    my ($dbh, $level) = @_;
    $self->check_isolation($level);
    $dbh->func(-isolation_level => $TX_ISOLATION{$level}, 'fb_set_tx_param') or croak "Setting the isolation level failed: " . $dbh->errstr;
    return;
}

=pod

=over 4

=item $sql = $dialect->limit_sql($limit, $offset, $ordered)

Returns C<OFFSET $offset ROWS FETCH NEXT $limit ROWS ONLY>. A part is left
out when its argument is undef. C<$ordered> is not used.

    my $page  = $firebird->limit_sql(10, 20, 1);       # 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY'
    my $first = $firebird->limit_sql(5, undef, 0);     # 'FETCH NEXT 5 ROWS ONLY'

=back

=cut

sub limit_sql {
    my $self = shift;
    my ($limit, $offset) = @_;
    return join ' ' => (defined($offset) ? "OFFSET $offset ROWS" : ()), (defined($limit) ? "FETCH NEXT $limit ROWS ONLY" : ());
}

=pod

=over 4

=item $dialect->init_session($dbh, $time_zone, $level)

Sets the session's time zone with C<SET TIME ZONE>, sets the isolation level
of later transactions with C<fb_set_tx_param()> when given C<$level>, and
sets three attributes on the handle:

=over 4

=item * C<fb_enable_utf8> to 1, so text is exchanged as characters.

=item * C<fb_time_all> to C<ISO>, so dates and times come back as ISO text.

=item * C<LongReadLen> to 2147483647, so a C<BLOB> is read whole.

=back

    $dialect->init_session($dbh, 'UTC');

    my ($zone) = $dbh->selectrow_array(q{SELECT rdb$get_context('SYSTEM', 'SESSION_TIMEZONE') FROM rdb$database});    # 'UTC'

B<NOTES:>

=over 4

=item 1.

C<LongReadLen> caps how many bytes of a C<BLOB> DBD::Firebird reads, and the driver's default is 80. The large value costs no memory up front, because DBD::Firebird does not allocate the buffer ahead of time.

=back

=back

=cut

sub init_session {
    my $self = shift;
    my ($dbh, $time_zone, $level) = @_;
    $dbh->{fb_enable_utf8} = 1;
    $dbh->{fb_time_all}    = 'ISO';
    $dbh->{LongReadLen}    = 2_147_483_647;
    $self->_set_tx_isolation($dbh, $level) if $level;
    return $dbh->do('SET TIME ZONE ' . $dbh->quote($time_zone));
}

=pod

=over 4

=item $ns = $dialect->namespace($dbh)

Returns the path of the database on the server, since Firebird 5 has no
schemas.

    my $ns = $dialect->namespace($dbh);    # '/data/app.fdb'

=back

=cut

sub namespace {
    my $self  = shift;
    my ($dbh) = @_;
    my ($ns)  = $dbh->selectrow_array(q{SELECT rdb$get_context('SYSTEM', 'DB_NAME') FROM rdb$database});
    return $ns;
}

sub read_server_version {
    my $class     = shift;
    my ($dbh)     = @_;
    my ($version) = $dbh->selectrow_array(q{SELECT rdb$get_context('SYSTEM', 'ENGINE_VERSION') FROM rdb$database});
    return $class->version_number($version);
}

=pod

=over 4

=item ($parser, $formatter) = $dialect->datetime_format

Returns L<DateTime::Format::Pg> as the parser, and this class as the
formatter.

    my ($parser, $formatter) = $firebird->datetime_format;    # ('DateTime::Format::Pg', 'DBIx::QuickORM::Dialect::Firebird')

=item $text = $dialect->format_date($dt)

=item $text = $dialect->format_timestamp($dt)

=item $text = $dialect->format_timestamptz($dt)

Return the DateTime as text that Firebird reads: C<YYYY-MM-DD>, then
C<HH:MM:SS> with up to four digits of fractional seconds, then the offset
for a timestamp with time zone.

    use DateTime;

    my $dt = DateTime->new(year => 2026, month => 6, day => 1, hour => 12, nanosecond => 123_456_789, time_zone => '+02:00');

    my $date = $firebird->format_date($dt);           # '2026-06-01'
    my $when = $firebird->format_timestamptz($dt);    # '2026-06-01 12:00:00.1234+02:00'

B<NOTES:>

=over 4

=item 1.

Firebird keeps time to a ten-thousandth of a second, and refuses text with more fractional digits. A finer fraction is cut to four digits.

=item 2.

QuickORM always writes an offset, never a zone name. A value can still hold a zone name, such as C<Europe/Paris>, if SQL wrote it or if C<CURRENT_TIMESTAMP> ran in a session with a named zone. You get such a value back in UTC at the same instant, because DBD::Firebird cannot turn a zone name into an offset.

=back

=back

=cut

sub datetime_format { ('DateTime::Format::Pg', __PACKAGE__) }

sub format_date { $_[1]->ymd }

sub format_timestamp {
    my $self     = shift;
    my ($dt)     = @_;
    my $fraction = int($dt->nanosecond / 100_000);
    return $dt->ymd . ' ' . $dt->hms . ($fraction ? sprintf('.%04d', $fraction) =~ s/0+$//r : '');
}

sub format_timestamptz {
    my $self = shift;
    my ($dt) = @_;
    require DateTime::TimeZone;
    return $self->format_timestamp($dt) . DateTime::TimeZone->offset_as_string($dt->offset, ':');
}

=pod

=over 4

=item \%kinds = $dialect->native_error_kinds

Returns a hashref that maps Firebird SQLCODEs to error kinds. DBD::Firebird
reports the SQLCODE as the native error code. Firebird reports C<S1000> as the SQLSTATE of every error.

    my $kind = $firebird->error_kind(-803, 'S1000');    # 'unique_violation'

The codes:

=for highlighter language=text

    -803  unique_violation
    -530  foreign_key_violation
    -625  not_null_violation
    -297  check_violation
    -913  deadlock               (also an update conflict)

=back

=cut

my %NATIVE_KIND = (
    -803 => 'unique_violation',
    -530 => 'foreign_key_violation',
    -625 => 'not_null_violation',      # also a failed domain CHECK, which error_kind() tells apart
    -297 => 'check_violation',
    -913 => 'deadlock',
);

sub native_error_kinds { \%NATIVE_KIND }

=pod

=over 4

=item $kind = $dialect->error_kind($native, $state, $errstr)

Returns the kind from C<native_error_kinds()>. Firebird also reports a failed
domain C<CHECK> with code -625. For that code, C<error_kind()> returns
C<not_null_violation> only when the message shows a null value, and
C<check_violation> otherwise.

DBD::Firebird itself refuses a NULL bound to a C<NOT NULL> column, before the
server sees it, and reports native code 1. C<error_kind()> recognizes that
error by its message and returns C<not_null_violation>.

    eval { $dbh->do(q{INSERT INTO "users" ("name") VALUES (?)}, undef, undef) };
    my $kind = $dialect->error_kind($dbh->err, $dbh->state, $dbh->errstr);    # 'not_null_violation'

=back

=cut

sub error_kind {
    my $self = shift;
    my ($native, $state, $errstr) = @_;
    my $kind = $self->SUPER::error_kind(@_);
    return $errstr =~ m/\*\*\* null \*\*\*/ ? $kind : 'check_violation' if defined($kind) && $kind eq 'not_null_violation' && defined($errstr);
    return $kind                                                        if defined $kind;
    return 'not_null_violation'                                         if defined($errstr) && $errstr =~ m/^You have not provided a value for non-nullable parameter/;
    return undef;
}

=pod

=over 4

=item $affinity = $dialect->affinity($db_type)

Returns the affinity of C<$db_type>. Besides the common SQL types, it maps
these Firebird types: C<INT128> and C<DECFLOAT> are C<numeric>,
C<BLOB SUB_TYPE TEXT> is C<string>, and C<BINARY>, C<VARBINARY>, C<BLOB>,
C<BLOB SUB_TYPE BINARY> (or C<0>), and any type with C<CHARACTER SET OCTETS>
are C<binary>.

    my $text = $firebird->affinity('BLOB SUB_TYPE TEXT');    # 'string'
    my $int  = $firebird->affinity('INT128');                # 'numeric'

=back

=cut

sub affinity {
    my $self      = shift;
    my ($db_type) = @_;
    my ($type)    = $self->base_type($db_type);
    return 'binary' if $type =~ m/\bcharacter set octets\b/ || $type =~ m/^blob sub_type (?:binary|0)\b/;
    return $self->SUPER::affinity($db_type);
}

=pod

=over 4

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns C<GENERATED BY DEFAULT AS IDENTITY>.

    my $sql = $firebird->identity_sql('posts', {name => 'id'}, 0);    # GENERATED BY DEFAULT AS IDENTITY

=item $sql = $dialect->generated_sql($expression)

Returns C<GENERATED ALWAYS AS ($expression)>. Firebird computes such a
column when it is read, and does not store it.

    my $sql = $firebird->generated_sql('views * 2');    # GENERATED ALWAYS AS (views * 2)

=item $sql = $dialect->fk_action_sql($action)

Returns the SQL for a foreign key action, and writes C<restrict> as
C<NO ACTION>. Firebird has no C<RESTRICT>. It checks foreign keys
immediately, so C<NO ACTION> refuses the same changes that C<RESTRICT>
would.

    my $sql = $firebird->fk_action_sql('restrict');    # NO ACTION

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns a hexadecimal string literal.

    my $literal = $firebird->quote_binary($dbh, "\xDE\xAD");    # x'DEAD'

=item $sql = $dialect->setting_sql($name, $value)

Returns C<SET $name $value>, with no C<=>. A number is written as is, and any
other value is quoted, so a setting that takes a keyword, such as
C<SET TIME ZONE LOCAL>, cannot be written this way.

    my $sql = $firebird->setting_sql('TIME ZONE', 'UTC');    # SET TIME ZONE 'UTC'

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values)

Returns C<VARCHAR(n)>, sized for the longest value, and a check that allows
only the values. C<create_enum_sql()> returns nothing, since Firebird has no
enum types.

    my ($type, $check) = $firebird->enum_column('mood', 'mood', ['happy', 'sad']);    # 'VARCHAR(5)'

=back

=cut

sub identity_sql    { 'GENERATED BY DEFAULT AS IDENTITY' }
sub generated_sql   { "GENERATED ALWAYS AS ($_[1])" }
sub quote_binary    { "x'" . uc(unpack('H*', $_[2])) . "'" }
sub create_enum_sql { () }
sub setting_sql     { "SET $_[1] " . $_[0]->_setting_value($_[2]) }

sub enum_column {
    my $self = shift;
    my ($column, $enum, $values) = @_;
    my $size = 1;
    length($_) > $size and $size = length($_) for @$values;
    return ("VARCHAR($size)", $self->_enum_check($column, $values));
}

sub fk_action_sql {
    my $self = shift;
    my ($action) = @_;
    return 'NO ACTION' if lc($action // '') eq 'restrict';
    return $self->SUPER::fk_action_sql($action);
}

# Firebird takes COLLATE at the end of a column, after DEFAULT, NOT NULL, and the column's constraints.
sub column_parts {
    my $self = shift;
    my ($table, $field, $inline) = @_;
    return $self->SUPER::column_parts(@_) unless defined $field->{collate};
    my %plain   = %$field;
    my $collate = delete $plain{collate};
    my $parts   = $self->SUPER::column_parts($table, \%plain, $inline);
    push @{$parts->{rest}} => $self->collate_sql($collate);
    return $parts;
}

=pod

=over 4

=item $why = $dialect->temp_refused

Returns a string that says why the ORM cannot make temporary tables or views
on Firebird.

    my $ok = eval { $firebird->create_table_as_sql(busy => 'SELECT 1 FROM rdb$database', temp => 1); 1 };    # croaks with the reason

B<NOTES:>

=over 4

=item 1.

Firebird 5 has only global temporary tables. Their definition is a permanent part of the database that every connection shares, so they cannot be the ORM's temporary tables, which belong to one connection.

=back

=back

=cut

sub temp_refused { "Firebird has no temporary tables or views that belong to one connection. Its global temporary tables are permanent and shared by every connection" }

=pod

=over 4

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

These return the scan queries. Firebird's own system tables are left out of
the results. C<$temp> is not used, since the ORM makes no
temporary tables on Firebird.

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh));    # [['posts', 'id'], ['users', 'id']]

B<NOTES:>

=over 4

=item 1.

Field types are written in Firebird's own form, such as C<VARCHAR(30)>, C<NUMERIC(10, 2)>, and C<BLOB SUB_TYPE TEXT>. A field of a C<CHARACTER SET OCTETS> type is C<BINARY(n)> or C<VARBINARY(n)>. A field of a domain has the domain's name as its type.

=item 2.

The scan marks a field as filled by the database if it has a default, is an identity, or is computed. If the field is computed or a C<GENERATED ALWAYS> identity, the scan also marks it as refusing a value.

=item 3.

Unique keys come from unique constraints and unique indexes. Indexes on an expression or with a condition are left out.

=item 4.

Global temporary tables are scanned as tables, since their definitions are permanent.

=back

=back

=cut

my $TYPE_SQL = <<'EOT';
TRIM(CASE
           WHEN f.RDB$FIELD_TYPE IN (7, 8, 16, 26) AND f.RDB$FIELD_SUB_TYPE = 1 THEN 'NUMERIC(' || TRIM(CAST(f.RDB$FIELD_PRECISION AS VARCHAR(12))) || ', ' || TRIM(CAST(0 - f.RDB$FIELD_SCALE AS VARCHAR(12))) || ')'
           WHEN f.RDB$FIELD_TYPE IN (7, 8, 16, 26) AND f.RDB$FIELD_SUB_TYPE = 2 THEN 'DECIMAL(' || TRIM(CAST(f.RDB$FIELD_PRECISION AS VARCHAR(12))) || ', ' || TRIM(CAST(0 - f.RDB$FIELD_SCALE AS VARCHAR(12))) || ')'
           WHEN f.RDB$FIELD_TYPE = 7   THEN 'SMALLINT'
           WHEN f.RDB$FIELD_TYPE = 8   THEN 'INTEGER'
           WHEN f.RDB$FIELD_TYPE = 16  THEN 'BIGINT'
           WHEN f.RDB$FIELD_TYPE = 26  THEN 'INT128'
           WHEN f.RDB$FIELD_TYPE = 10  THEN 'FLOAT'
           WHEN f.RDB$FIELD_TYPE = 27  THEN 'DOUBLE PRECISION'
           WHEN f.RDB$FIELD_TYPE = 24  THEN 'DECFLOAT(16)'
           WHEN f.RDB$FIELD_TYPE = 25  THEN 'DECFLOAT(34)'
           WHEN f.RDB$FIELD_TYPE = 23  THEN 'BOOLEAN'
           WHEN f.RDB$FIELD_TYPE = 12  THEN 'DATE'
           WHEN f.RDB$FIELD_TYPE = 13  THEN 'TIME'
           WHEN f.RDB$FIELD_TYPE = 28  THEN 'TIME WITH TIME ZONE'
           WHEN f.RDB$FIELD_TYPE = 35  THEN 'TIMESTAMP'
           WHEN f.RDB$FIELD_TYPE = 29  THEN 'TIMESTAMP WITH TIME ZONE'
           WHEN f.RDB$FIELD_TYPE = 14 AND f.RDB$CHARACTER_SET_ID = 1 THEN 'BINARY(' || TRIM(CAST(f.RDB$CHARACTER_LENGTH AS VARCHAR(12))) || ')'
           WHEN f.RDB$FIELD_TYPE = 14  THEN 'CHAR(' || TRIM(CAST(f.RDB$CHARACTER_LENGTH AS VARCHAR(12))) || ')'
           WHEN f.RDB$FIELD_TYPE = 37 AND f.RDB$CHARACTER_SET_ID = 1 THEN 'VARBINARY(' || TRIM(CAST(f.RDB$CHARACTER_LENGTH AS VARCHAR(12))) || ')'
           WHEN f.RDB$FIELD_TYPE = 37  THEN 'VARCHAR(' || TRIM(CAST(f.RDB$CHARACTER_LENGTH AS VARCHAR(12))) || ')'
           WHEN f.RDB$FIELD_TYPE = 261 THEN IIF(f.RDB$FIELD_SUB_TYPE = 1, 'BLOB SUB_TYPE TEXT', 'BLOB')
           ELSE 'UNKNOWN'
       END)
EOT
chomp $TYPE_SQL;

sub tables_sql {
    return <<'    EOT';
        SELECT TRIM(r.RDB$RELATION_NAME), IIF(r.RDB$VIEW_BLR IS NULL, NULL, 'view')
          FROM RDB$RELATIONS r
         WHERE r.RDB$SYSTEM_FLAG = 0
    EOT
}

sub fields_sql {
    return <<"    EOT";
        SELECT TRIM(rf.RDB\$RELATION_NAME), TRIM(rf.RDB\$FIELD_NAME),
               IIF(rf.RDB\$FIELD_SOURCE STARTING WITH 'RDB\$', $TYPE_SQL, TRIM(rf.RDB\$FIELD_SOURCE)),
               IIF(rf.RDB\$FIELD_SOURCE STARTING WITH 'RDB\$', NULL, $TYPE_SQL),
               IIF(rf.RDB\$DEFAULT_SOURCE IS NOT NULL OR f.RDB\$DEFAULT_SOURCE IS NOT NULL OR rf.RDB\$IDENTITY_TYPE IS NOT NULL OR f.RDB\$COMPUTED_BLR IS NOT NULL, 1, NULL),
               IIF(rf.RDB\$IDENTITY_TYPE = 0 OR f.RDB\$COMPUTED_BLR IS NOT NULL, 1, NULL)
          FROM RDB\$RELATION_FIELDS rf
          JOIN RDB\$FIELDS          f ON f.RDB\$FIELD_NAME     = rf.RDB\$FIELD_SOURCE
          JOIN RDB\$RELATIONS       r ON r.RDB\$RELATION_NAME  = rf.RDB\$RELATION_NAME
         WHERE r.RDB\$SYSTEM_FLAG = 0
    EOT
}

sub pk_sql {
    return <<'    EOT';
        SELECT TRIM(c.RDB$RELATION_NAME), TRIM(s.RDB$FIELD_NAME)
          FROM RDB$RELATION_CONSTRAINTS c
          JOIN RDB$INDEX_SEGMENTS       s ON s.RDB$INDEX_NAME = c.RDB$INDEX_NAME
         WHERE c.RDB$CONSTRAINT_TYPE = 'PRIMARY KEY'
      ORDER BY c.RDB$RELATION_NAME, s.RDB$FIELD_POSITION
    EOT
}

sub unique_sql {
    return <<'    EOT';
        SELECT TRIM(i.RDB$RELATION_NAME), TRIM(i.RDB$INDEX_NAME), TRIM(s.RDB$FIELD_NAME)
          FROM RDB$INDICES        i
          JOIN RDB$INDEX_SEGMENTS s ON s.RDB$INDEX_NAME = i.RDB$INDEX_NAME
          JOIN RDB$RELATIONS      r ON r.RDB$RELATION_NAME = i.RDB$RELATION_NAME
         WHERE i.RDB$UNIQUE_FLAG = 1
           AND r.RDB$SYSTEM_FLAG = 0
           AND i.RDB$EXPRESSION_BLR IS NULL
           AND i.RDB$CONDITION_BLR IS NULL
           AND NOT EXISTS (
                   SELECT 1
                     FROM RDB$RELATION_CONSTRAINTS c
                    WHERE c.RDB$INDEX_NAME      = i.RDB$INDEX_NAME
                      AND c.RDB$CONSTRAINT_TYPE = 'PRIMARY KEY'
               )
    EOT
}

sub fk_sql {
    return <<'    EOT';
        SELECT TRIM(i.RDB$RELATION_NAME), TRIM(i.RDB$INDEX_NAME), TRIM(s.RDB$FIELD_NAME), TRIM(o.RDB$RELATION_NAME), TRIM(os.RDB$FIELD_NAME)
          FROM RDB$RELATION_CONSTRAINTS c
          JOIN RDB$INDICES              i  ON i.RDB$INDEX_NAME  = c.RDB$INDEX_NAME
          JOIN RDB$INDICES              o  ON o.RDB$INDEX_NAME  = i.RDB$FOREIGN_KEY
          JOIN RDB$INDEX_SEGMENTS       s  ON s.RDB$INDEX_NAME  = i.RDB$INDEX_NAME
          JOIN RDB$INDEX_SEGMENTS       os ON os.RDB$INDEX_NAME = o.RDB$INDEX_NAME AND os.RDB$FIELD_POSITION = s.RDB$FIELD_POSITION
         WHERE c.RDB$CONSTRAINT_TYPE = 'FOREIGN KEY'
      ORDER BY i.RDB$RELATION_NAME, i.RDB$INDEX_NAME, s.RDB$FIELD_POSITION
    EOT
}

# The largest CHAR and VARCHAR are counted in bytes. The numbers here are for UTF8, at 4 bytes a character.
sub db_type_map {
    my $self = shift;

    my %types = (
        smallint           => {category => 'integer', affinity => 'numeric', bits => 16},
        integer            => {category => 'integer', affinity => 'numeric', bits => 32},
        bigint             => {category => 'integer', affinity => 'numeric', bits => 64},
        int128             => {category => 'integer', affinity => 'numeric', bits => 128},
        decimal            => {category => 'decimal', affinity => 'numeric', args => [qw/precision scale/], max_size => 38},
        numeric            => {category => 'decimal', affinity => 'numeric', args => [qw/precision scale/], max_size => 38},
        decfloat           => {category => 'decimal', affinity => 'numeric', args => ['precision'],         max_size => 34},
        float              => {category => 'float',   affinity => 'numeric', bits => 32},
        'double precision' => {category => 'float',   affinity => 'numeric', bits => 64},
        int                => {alias_of => 'integer'},
        real               => {alias_of => 'float'},

        char                 => {category => 'string', affinity => 'string', args   => ['size'], needs => 1, max_size => 8191},
        varchar              => {category => 'string', affinity => 'string', args   => ['size'], needs => 1, max_size => 8191},
        'blob sub_type text' => {category => 'string', affinity => 'string', no_key => 1},
        'blob sub_type 1'    => {alias_of => 'blob sub_type text'},
        'character'          => {alias_of => 'char'},
        'character varying'  => {alias_of => 'varchar'},

        binary                         => {category => 'binary', affinity => 'binary', args   => ['size'], needs => 1, max_size => 32_767},
        varbinary                      => {category => 'binary', affinity => 'binary', args   => ['size'], needs => 1, max_size => 32_767},
        blob                           => {category => 'binary', affinity => 'binary', no_key => 1},
        'blob sub_type binary'         => {alias_of => 'blob'},
        'blob sub_type 0'              => {alias_of => 'blob'},
        'binary varying'               => {alias_of => 'varbinary'},
        'char character set octets'    => {alias_of => 'binary'},
        'varchar character set octets' => {alias_of => 'varbinary'},

        boolean                       => {category => 'boolean', affinity => 'boolean'},
        date                          => {category => 'time',    affinity => 'string', time => 'date'},
        time                          => {category => 'time',    affinity => 'string', time => 'time'},
        timestamp                     => {category => 'time',    affinity => 'string', time => 'timestamp'},
        'time with time zone'         => {category => 'time',    affinity => 'string', time => 'time'},
        'timestamp with time zone'    => {category => 'time',    affinity => 'string', time => 'timestamptz'},
        'time without time zone'      => {alias_of => 'time'},
        'timestamp without time zone' => {alias_of => 'timestamp'},
    );

    my %common = (
        uuid         => 'binary(16)',
        json         => 'blob sub_type text',
        datetime     => 'timestamp with time zone',
        boolean      => 'boolean',
        text         => 'blob sub_type text',
        indexed_text => 'varchar(255)',
        decimal      => 'decimal(38,10)',
        binary       => 'blob',
    );
    return {db_types => \%types, common_map => \%common};
}

DBIx::QuickORM::Registry::Dialect->register(drivers => ['Firebird']);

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
