package DBIx::QuickORM::Dialect::Exasol;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Dialect';
use DBIx::QuickORM::Registry::Dialect;
use DBIx::QuickORM::Util qw/is_sql/;
use Role::Tiny::With qw/with/;
# DriverTransactions supplies begin_root(), commit_root(), rollback_root(), init_session_level() and
# reset_session_level().
with 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::Exasol - Exasol dialect.

=head1 DESCRIPTION

The dialect for Exasol, through any DBI driver that reaches it, such as
L<DBD::ODBC> with Exasol's ODBC driver. The ORM uses it to write SQL, bind
values, and read the catalog on Exasol.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for Exasol through DBD::ODBC

    my $exasol = DBIx::QuickORM::Dialect->for_name('exasol');

B<NOTES:>

=over 4

=item 1.

The examples on this page use the C<$dialect>, C<$dbh>, and C<$exasol> above.

=item 2.

This dialect keeps most defaults of L<DBIx::QuickORM::Dialect>. It differs from the base in these ways:

=over 4

=item * Transactions open and end through the driver, and cannot nest, since Exasol has no savepoints.

=item * Exasol has no C<RETURNING>. A generated key is read from the identity column's counter, inside a transaction.

=item * A C<DELETE> that Exasol cannot prepare is sent as a C<MERGE>, which deletes the same rows.

=item * Exasol has no unique or check constraints, no C<CREATE INDEX>, no temporary tables or views, and no binary type.

=item * Errors are classified by their SQLSTATE or message.

=back

=item 3.

The dialect uses only plain DBI calls, except for one attribute that C<init_session()> sets on a handle of L<DBD::ODBC>. So any DBI driver for Exasol works. The dialect is tested through L<DBD::ODBC>.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 CONNECTING

QuickORM reaches Exasol through L<DBD::ODBC> and Exasol's own ODBC driver.
That driver is not on CPAN. It is a separate download from Exasol, and its
library is F<libexaodbc.so>. Build the DSN like this:

    my $driver = '/opt/exasol/odbc/lib/libexaodbc.so';
    my $host   = 'exasol.example.com/93CE58F7FC874232324B33F9B0CBD03C2EF13812667CA4DBB0100A7B4B132395:8563';
    my $dsn    = "dbi:ODBC:DRIVER={$driver};EXAHOST=$host;EXASCHEMA=app;CHARACTERDISPLAYSIZE=2";
    my $user   = 'app_user';
    my $pass   = 'app_password';

Then give the ORM a sub that connects, and run a query:

    my $orm = DBIx::QuickORM->new(
        connect => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1}) },
    );

    my $count = $orm->handle('users')->count;

The DSN parts:

=over 4

=item * C<DRIVER> - The path of the driver's library. If the driver is registered in F<odbcinst.ini>, give the name it has there, such as C<DRIVER={Exasol}>.

=item * C<EXAHOST> - The host, a slash, the SHA-256 fingerprint of the server's TLS certificate in hex, a colon, and the port. Exasol listens on 8563 by default. With a self-signed certificate, the driver refuses to connect without the fingerprint, and its error message shows the fingerprint.

=item * C<EXAHOST> with C<nocertcheck> - For a local test server only, write C<nocertcheck> in place of the fingerprint, such as C<EXAHOST=127.0.0.1/nocertcheck:8563>. This turns the certificate check off.

=item * C<EXASCHEMA> - The schema the session opens in.

=item * C<CHARACTERDISPLAYSIZE=2> - Required. Without it, the ODBC driver's buffers are too small for some values, and fetching such a value fails with "String data, right truncated". This happens with a C<TIMESTAMP> whose precision is not 6. It also happens with text that almost fills its column and holds characters outside the Basic Multilingual Plane, such as emoji.

=back

Do not add C<ENCODING=UTF-8>. The driver refuses it, and text is Unicode without it.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $dialect->begin_root($conn, $level)

Exasol has no C<BEGIN> statement, so transactions open and end
through the driver (see L<DBIx::QuickORM::Role::Dialect::DriverTransactions>).
Every Exasol transaction is serializable, so C<txn()> croaks if given an
isolation level other than C<server>.

=item $bool = $dialect->supports_savepoints

Returns false, so transactions cannot nest.

    my $nests = $exasol->supports_savepoints;    # 0

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

All three return false. After a write, the ORM reads the row back by its key
in a second statement.

    my $returning = $exasol->supports_returning_insert;    # 0

=item $why = $dialect->temp_refused

Returns a string that says why the ORM cannot make temporary tables or views
on Exasol.

    my $why = $exasol->temp_refused;    # 'Exasol has no temporary tables or views'

=item $n = $dialect->bind_limit

Returns 10000.

    my $max = $exasol->bind_limit;    # 10000

B<NOTES:>

=over 4

=item 1.

Exasol's ODBC driver crashes on a statement with more than 32767 binds. Above 10,000 binds, inserts were no faster when measured.

=back

=item $bool = $dialect->reruns_failed_statements

Returns false. Exasol's ODBC driver refuses to run a prepared statement again
after it failed, so the ORM prepares its statements again after an error.
After a transaction collision, it prepares only the failed statement again.
The dialect returns false whatever driver reaches Exasol. With a driver that
can run a failed statement again, the cost is one extra prepare of each
statement after an error.

    my $reruns = $exasol->reruns_failed_statements;    # 0

=back

=cut

sub db_type_keys             { ('exasol', 'any') }
sub reruns_failed_statements { 0 }
sub supports_savepoints      { 0 }
sub temp_refused             { 'Exasol has no temporary tables or views' }
sub bind_limit               { 10000 }

sub no_isolation_error {
    my $self = shift;
    return $self->SUPER::no_isolation_error(@_) . ". Every Exasol transaction is serializable";
}

=pod

=over 4

=item $sql = $dialect->limit_sql($limit, $offset, $ordered)

Returns C<LIMIT $limit OFFSET $offset>. Exasol refuses an
offset in a query without C<ORDER BY>, so for such a query the clause starts
with C<ORDER BY FALSE>, which keeps the rows in no particular order.

    my $page = $exasol->limit_sql(10, 20,    1);    # 'LIMIT 10 OFFSET 20'
    my $any  = $exasol->limit_sql(10, 20,    0);    # 'ORDER BY FALSE LIMIT 10 OFFSET 20'
    my $top  = $exasol->limit_sql(10, undef, 0);    # 'LIMIT 10'

=back

=cut

sub limit_sql {
    my $self = shift;
    my ($limit, $offset, $ordered) = @_;
    my $sql = $self->SUPER::limit_sql($limit, $offset);
    return $sql if $ordered || !defined($offset);
    return "ORDER BY FALSE $sql";
}

=pod

=over 4

=item $sql = $dialect->counted_write_sql(\%table, $sql)

Exasol cannot prepare a C<DELETE> that compares a placeholder with anything
but C<=>. For such a C<DELETE>, returns a C<MERGE> that deletes the same rows.
Returns any other write unchanged.

    my $users = $orm->db_map->table_ref('users');
    my $same  = $dialect->counted_write_sql($users, 'DELETE FROM "users" WHERE "id" = ?');    # unchanged
    my $merge = $dialect->counted_write_sql($users, 'DELETE FROM "users" WHERE "id" < ?');
    # MERGE INTO "users" "t" USING (SELECT ROWID AS "row" FROM "users" WHERE "id" < ?
    # ) "gone" ON "t".ROWID = "gone"."row" WHEN MATCHED THEN DELETE

B<NOTES:>

=over 4

=item 1.

A C<MERGE> takes about 5 milliseconds longer than a C<DELETE>. So a C<DELETE> stays as it is when all its conditions have the form C<"id" = ?>, are joined by C<AND>, and compare no C<BOOLEAN> field, since Exasol can prepare that.

=back

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates)

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates, \%row)

=item $sql = $dialect->upsert_value_sql($field)

=item ($head, $tail) = $dialect->upsert_write_sql(\%table, \@fields, \@rows, \@by, \@updates)

Exasol writes an upsert as one C<MERGE>. C<supports_upsert()> returns false
for a view, and for a row that gives a value with C<sql()>. C<upsert()> then
reads the row first.

    my $name = $dialect->upsert_value_sql('name');    # "_qorm_new"."new name"
    my ($head, $tail) = $dialect->upsert_write_sql($users, ['id', 'name'], ['(?, ?)'], ['id'], [['name', $name]]);
    # $head:
    # MERGE INTO "users"
    #     USING (WITH "rows" ("new id", "new name") AS (SELECT ?, ? FROM DUAL)
    #         SELECT CAST("new id" AS DECIMAL(18,0)) AS "new id",
    #             CAST("new name" AS VARCHAR(50) UTF8) AS "new name" FROM "rows") "_qorm_new"
    #     ON ("users"."id" = "_qorm_new"."new id")
    #     WHEN MATCHED THEN UPDATE SET "name" = "_qorm_new"."new name"
    #     WHEN NOT MATCHED THEN INSERT ("id", "name")
    #         VALUES ("_qorm_new"."new id", "_qorm_new"."new name")
    # $tail is empty

B<NOTES:>

=over 4

=item 1.

Exasol treats a placeholder in this C<SELECT> as text, and cannot compare text with every type, such as C<HASHTYPE>. So each value is cast to the type of its field.

=back

=back

=cut

sub upsert_value_sql { '"_qorm_new".' . $_[0]->quote_identifier("new $_[1]") }

# The SELECTs of all rows must have the same types, which an sql() value can break, and they refuse sql('DEFAULT').
sub supports_upsert {
    my $self = shift;
    my ($t, undef, undef, $row) = @_;
    return 0 if $t->{view};
    return $row && (grep { is_sql($_) } values %{$row->{values}}) ? 0 : 1;
}

# Exasol takes every placeholder in the SELECT as text, and does not compare text to some types, such as HASHTYPE. So each
# value is cast to the type of its field.
sub upsert_write_sql {
    my $self = shift;
    my ($t, $names, $rows, $by, $updates) = @_;
    my $new  = join ' UNION ALL ' => map { 'SELECT ' . substr($_, 1, -1) . ' FROM DUAL' } @$rows;
    my $as   = join ', '          => map { $self->quote_identifier("new $_") } @$names;
    my $to   = sub { my ($name, $sql) = @_; my $type = $t->{fields}->{$name}->{db_type}; defined $type ? "CAST($sql AS $type)" : undef };
    my $cast = join ', '          => map { my $n = $self->quote_identifier("new $_"); my $c = $to->($_, $n); $c ? "$c AS $n" : $n } @$names;
    $updates = [map { my ($name, $sql) = @$_; [$name, ($sql eq '?' ? $to->($name, $sql) : undef) // $sql] } @$updates];
    return ($self->_merge_sql($t, '', qq{(WITH "rows" ($as) AS ($new) SELECT $cast FROM "rows") "_qorm_new"}, $names, $by, $updates), '');
}

sub counted_write_sql {
    my $self = shift;
    my ($t, $sql) = @_;

    my $name = $self->quote_identifier($t->{name});
    my ($where) = $sql =~ m/^DELETE FROM \Q$name\E WHERE (.*\?.*?);?\s*\z/s or return $sql;

    my $fields = $t->{fields};
    my $equal  = join '|' => map { quotemeta $self->quote_identifier($_) } grep { $fields->{$_}->{affinity} ne 'boolean' } keys %$fields;
    return $sql if $where =~ m/\A(?:(?:$equal) = \?|AND|[() ])+\z/;

    # The line break ends a comment that the condition may hold.
    return qq{MERGE INTO $name "t" USING (SELECT ROWID AS "row" FROM $name WHERE $where\n) "gone" ON "t".ROWID = "gone"."row" WHEN MATCHED THEN DELETE};
}

=pod

=over 4

=item $dialect->init_session($dbh, $time_zone)

Sets the session's time zone, the formats of dates and timestamps, and the
format of 16-byte C<HASHTYPE> values, each with C<ALTER SESSION>. On a handle
of L<DBD::ODBC>, it also sets C<odbc_putdata_start>.

    $dialect->init_session($dbh, 'UTC');

    my ($zone) = $dbh->selectrow_array('SELECT SESSIONTIMEZONE');    # 'UTC'

B<NOTES:>

=over 4

=item 1.

Dates read as C<YYYY-MM-DD>, and timestamps as C<YYYY-MM-DD HH24:MI:SS.FF6>. A C<TIMESTAMP(9)> value reads back with 6 digits of fraction.

=item 2.

A 16-byte C<HASHTYPE> reads as a UUID, such as C<550e8400-e29b-41d4-a716-446655440000>, which is how the UUID type stores its values. Other sizes read as hex.

=item 3.

C<odbc_putdata_start> is set to 8000001, so that L<DBD::ODBC> sends every text whole. When DBD::ODBC 1.61 sends a long text in pieces, Exasol's ODBC driver can store the text of an earlier row, without an error.

=back

=back

=cut

my @SESSION = (
    q{NLS_DATE_FORMAT = 'YYYY-MM-DD'},
    q{NLS_TIMESTAMP_FORMAT = 'YYYY-MM-DD HH24:MI:SS.FF6'},
    q{HASHTYPE_FORMAT = 'UUID'},
);

sub init_session {
    my $self = shift;
    my ($dbh, $time_zone) = @_;
    # When DBD::ODBC 1.61 sends a long value in pieces and the statement runs again, Exasol's driver stores the value of
    # the first run. This makes DBD::ODBC send each value whole. The longest VARCHAR takes 8,000,000 bytes.
    $dbh->{odbc_putdata_start} = 8_000_001 if $dbh->{Driver}->{Name} eq 'ODBC';
    $dbh->do("ALTER SESSION SET $_") for 'TIME_ZONE = ' . $self->quote_literal($time_zone), @SESSION;
    return;
}

=pod

=over 4

=item $ns = $dialect->namespace($dbh)

Returns C<CURRENT_SCHEMA>, the schema the session opened, or undef when it
opened none.

    my $ns = $dialect->namespace($dbh);    # 'QORM'

=back

=cut

sub namespace_sql { 'CURRENT_SCHEMA' }

sub read_server_version {
    my $class     = shift;
    my ($dbh)     = @_;
    my ($version) = $dbh->selectrow_array(q{SELECT PARAM_VALUE FROM EXA_METADATA WHERE PARAM_NAME = 'databaseProductVersion'});
    return $class->version_number($version);
}

=pod

=over 4

=item $id = $dialect->last_insert_id($dbh, $table, $field)

Returns the counter of the identity column C<$field>, which is the value
drawn by the last insert into it. Returns undef outside a transaction, or for a field that is
not an identity column.

    my $id = $dialect->last_insert_id($dbh, 'users', 'id');    # undef: no transaction is open

B<NOTES:>

=over 4

=item 1.

An insert locks its table until the transaction ends, so inside the transaction the counter holds this session's last value. Outside one, another session may have moved it.

=item 2.

If no transaction is open, the ORM opens one around the insert and this read. Under the C<read_back> mode C<'off'> it does not open one. If you then insert outside a transaction and the database generates the key, the returned row has no primary key.

=back

=back

=cut

my $IDENTITY_SQL = 'SELECT COLUMN_IDENTITY FROM EXA_ALL_COLUMNS WHERE COLUMN_SCHEMA = CURRENT_SCHEMA AND COLUMN_TABLE = ? AND COLUMN_NAME = ?';

sub last_insert_id {
    my $self = shift;
    my ($dbh, $table, $field) = @_;
    return undef if $dbh->{AutoCommit};
    my ($id) = $dbh->selectrow_array($dbh->prepare_cached($IDENTITY_SQL), undef, $table, $field);
    return $id;
}

=pod

=over 4

=item ($parser, $formatter) = $dialect->datetime_format

Returns L<DateTime::Format::MySQL> as both the parser and the formatter.

    my ($parser, $formatter) = $exasol->datetime_format;    # DateTime::Format::MySQL twice

B<NOTES:>

=over 4

=item 1.

Exasol takes no offset in a timestamp. A C<TIMESTAMP WITH LOCAL TIME ZONE> value is written and read in the session's time zone, which is the ORM's C<time_zone>.

=item 2.

In a time zone with daylight saving time, a wall clock time that happens twice reads back as standard time. Keep C<time_zone> at C<UTC> for exact instants.

=back

=back

=cut

sub datetime_format { ('DateTime::Format::MySQL', 'DateTime::Format::MySQL') }

=pod

=over 4

=item $kind = $dialect->error_kind($native, $state, $errstr)

Returns the kind from the SQLSTATE, or else from the message, so a driver
that reports no SQLSTATE is covered too.

    eval { $dbh->do('INSERT INTO "users" ("name") VALUES (NULL)') };
    my $kind = $dialect->error_kind($dbh->err, $dbh->state, $dbh->errstr);    # 'not_null_violation'

B<NOTES:>

=over 4

=item 1.

C<27001> is C<not_null_violation>, C<27002> (a primary key) is C<unique_violation>, and C<27003> is C<foreign_key_violation>. A statement that already ran once may report its error as C<42X91> instead, and C<error_kind()> then uses the message.

=item 2.

A transaction collision is C<serialization_failure>. Exasol rolls the whole transaction back. Other errors with SQLSTATE C<40001> also roll it back, but have no kind.

=item 3.

Any other statement that fails leaves Exasol's transaction open. The ORM still marks the transaction failed.

=back

=back

=cut

my %STATE_KIND = (
    27001 => 'not_null_violation',
    27002 => 'unique_violation',
    27003 => 'foreign_key_violation',
);

my @MESSAGE_KIND = (
    [qr/constraint violation - not null\b/    => 'not_null_violation'],
    [qr/constraint violation - primary key\b/ => 'unique_violation'],
    [qr/constraint violation - foreign key\b/ => 'foreign_key_violation'],
    [qr/Transaction collision/                => 'serialization_failure'],
);

sub error_kind {
    my $self = shift;
    my (undef, $state, $errstr) = @_;
    return $STATE_KIND{$state // ''} // $self->_kind_from_text($errstr, \@MESSAGE_KIND);
}

=pod

=over 4

=item @sql = $dialect->create_table_sql($name, \%spec, foreign_keys => \@fks, pretty => $bool)

Returns the statements that create the table. Croaks for what Exasol cannot create: a
temporary table, a unique key, a check, or an index not given as Exasol's own
SQL.

    my @sql = $exasol->create_table_sql(
        drafts => {
            columns => [
                {
                    name     => 'id',
                    db_type  => 'DECIMAL(18,0)',
                    identity => 1,
                },
                {
                    name     => 'title',
                    db_type  => 'VARCHAR(200)',
                    not_null => 1,
                },
            ],
            pk => ['id'],
        },
    );
    # ('CREATE TABLE "drafts" ("id" DECIMAL(18,0) IDENTITY, "title" VARCHAR(200) NOT NULL, PRIMARY KEY ("id"))')

B<NOTES:>

=over 4

=item 1.

To skip an index on Exasol, give it C<< dialect => {exasol => undef} >>. To keep one, give Exasol's SQL, such as C<< dialect => {exasol => \'ENFORCE LOCAL INDEX ON "drafts" ("title")'} >>.

=back

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns C<IDENTITY>.

    my $identity = $exasol->identity_sql('drafts', {name => 'id'}, 0);    # 'IDENTITY'

=item $sql = $dialect->setting_sql($name, $value)

Returns C<ALTER SESSION SET $name = $value>.

    my $sql = $exasol->setting_sql(QUERY_TIMEOUT => 60);    # 'ALTER SESSION SET QUERY_TIMEOUT = 60'

=item $sql = $dialect->fk_action_sql($action)

Returns an empty string for C<restrict> or C<no action>, so no clause is
written: Exasol always refuses the change. Croaks for any other action.

    my $sql = $exasol->fk_action_sql('restrict');    # ''

=item $sql = $dialect->generated_sql($expression)

=item $sql = $dialect->collate_sql($collation)

=item @sql = $dialect->create_enum_sql($name, \@values)

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values)

Each croaks, naming what Exasol lacks: generated columns, collations, and enum types and checks.

    my $ok = eval { $exasol->generated_sql('"a" + 1'); 1 };    # croaks

=back

=cut

sub identity_sql { 'IDENTITY' }
sub setting_sql  { "ALTER SESSION SET $_[1] = " . $_[0]->_setting_value($_[2]) }

sub fk_action_sql {
    my $self = shift;
    my ($action) = @_;
    # Exasol always refuses the change, which is what these two ask for.
    return '' if lc($action // '') =~ m/^(?:restrict|no action)\z/;
    croak "Exasol has no foreign key actions, so 'on_delete' and 'on_update' can only be 'restrict' or 'no action'";
}
sub generated_sql   { croak "Exasol has no generated columns" }
sub collate_sql     { croak "Exasol has no collations, so a column cannot take 'collate'" }
sub create_enum_sql { croak "Exasol has no enum types or check constraints, so a column cannot be an enum" }
sub enum_column     { croak "Exasol has no enum types or check constraints, so a column cannot be an enum" }

sub create_table_sql {
    my $self = shift;
    my ($name, $spec, %opts) = @_;
    $self->_refuse_temp if $opts{temp};

    my @columns = grep { !exists $_->{sql} } @{$spec->{columns}};
    croak "Exasol has no unique constraints, so the table '$name' cannot have a unique key" if @{$spec->{uniques} // []} || grep { $_->{unique} } @columns;
    croak "Exasol has no check constraints, so the table '$name' cannot have a check"       if @{$spec->{checks}  // []} || grep { defined $_->{check} } @columns;

    return $self->SUPER::create_table_sql(@_);
}

# Exasol makes its own indexes, and has no CREATE INDEX. An index given as Exasol's SQL is kept.
sub index_sql {
    my $self = shift;
    my ($table, $indexes) = @_;
    return map { $_->{sql} // croak "Exasol has no CREATE INDEX, so the table '$table' cannot have the index on (" . join(', ' => @{$_->{columns} // []}) . "). Give it the dialect entry exasol => undef to skip it, or Exasol's SQL"; } @$indexes;
}

=pod

=over 4

=item $sql = $dialect->tables_sql($dbh)

=item $sql = $dialect->fields_sql($dbh)

=item $sql = $dialect->pk_sql($dbh)

=item $sql = $dialect->unique_sql($dbh)

=item $sql = $dialect->fk_sql($dbh)

These return the scan queries. They read C<EXA_ALL_TABLES>, C<EXA_ALL_VIEWS>,
C<EXA_ALL_COLUMNS>, and C<EXA_ALL_CONSTRAINT_COLUMNS> in C<CURRENT_SCHEMA>.

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh));    # [['users', 'id'], ...]

B<NOTES:>

=over 4

=item 1.

A field is filled by the database if it has a default or is an identity column.

=item 2.

C<unique_sql()> returns a query that finds no rows, since Exasol has no unique keys.

=item 3.

Primary and foreign keys are read whether or not they are enabled.

=item 4.

A foreign key to a table in another schema is left out.

=back

=back

=cut

sub tables_sql {
    return <<"    EOT";
        SELECT TABLE_NAME, NULL
          FROM EXA_ALL_TABLES
         WHERE TABLE_SCHEMA = CURRENT_SCHEMA
     UNION ALL
        SELECT VIEW_NAME, 'view'
          FROM EXA_ALL_VIEWS
         WHERE VIEW_SCHEMA = CURRENT_SCHEMA
    EOT
}

sub fields_sql {
    return <<"    EOT";
        SELECT COLUMN_TABLE, COLUMN_NAME, COLUMN_TYPE, NULL,
               CASE WHEN COLUMN_DEFAULT IS NOT NULL OR COLUMN_IDENTITY IS NOT NULL THEN 1 END,
               NULL
          FROM EXA_ALL_COLUMNS
         WHERE COLUMN_SCHEMA = CURRENT_SCHEMA
    EOT
}

sub pk_sql {
    return <<"    EOT";
        SELECT CONSTRAINT_TABLE, COLUMN_NAME
          FROM EXA_ALL_CONSTRAINT_COLUMNS
         WHERE CONSTRAINT_SCHEMA = CURRENT_SCHEMA
           AND CONSTRAINT_TYPE   = 'PRIMARY KEY'
      ORDER BY CONSTRAINT_TABLE, ORDINAL_POSITION
    EOT
}

sub unique_sql { 'SELECT NULL, NULL, NULL FROM DUAL WHERE FALSE' }

sub fk_sql {
    return <<"    EOT";
        SELECT CONSTRAINT_TABLE, CONSTRAINT_NAME, COLUMN_NAME, REFERENCED_TABLE, REFERENCED_COLUMN
          FROM EXA_ALL_CONSTRAINT_COLUMNS
         WHERE CONSTRAINT_SCHEMA = CURRENT_SCHEMA
           AND CONSTRAINT_TYPE   = 'FOREIGN KEY'
           AND REFERENCED_SCHEMA = CURRENT_SCHEMA
      ORDER BY CONSTRAINT_TABLE, CONSTRAINT_NAME, ORDINAL_POSITION
    EOT
}

# Exasol names a text type with its character set, as in 'VARCHAR(20) UTF8'. The set is not part of the type.
sub base_type {
    my $self = shift;
    my ($type, $size) = $self->SUPER::base_type(@_);
    $type =~ s/ (?:utf8|ascii)\z//;
    return ($type, $size);
}

# The integer types are names for a DECIMAL with no scale. Exasol has no binary column type but HASHTYPE.
sub db_type_map {
    my $self = shift;

    my %types = (
        decimal => {category => 'decimal', affinity => 'numeric', args => [qw/precision scale/], max_size => 36},
        double  => {category => 'float',   affinity => 'numeric', bits => 64},
        number  => {category => 'decimal', affinity => 'numeric', args => [qw/precision scale/], needs => 1, max_size => 36},    # with no precision, a DOUBLE
        (map { $_ => {alias_of => 'decimal'} } qw/dec numeric integer int bigint smallint tinyint shortint/),
        (map { $_ => {alias_of => 'double'} } 'double precision', qw/float real/),

        char                => {category => 'string', affinity => 'string', args => ['size'], needs => 1, max_size => 2000},
        varchar             => {category => 'string', affinity => 'string', args => ['size'], needs => 1, max_size => 2_000_000},
        'character'         => {alias_of => 'char'},
        nchar               => {alias_of => 'char'},
        'character varying' => {alias_of => 'varchar'},
        varchar2            => {alias_of => 'varchar'},
        nvarchar            => {alias_of => 'varchar'},
        nvarchar2           => {alias_of => 'varchar'},
        'long varchar'      => {category => 'string', affinity => 'string'},
        clob                => {alias_of => 'long varchar'},

        boolean  => {category => 'boolean', affinity => 'boolean'},
        bool     => {alias_of => 'boolean'},
        hashtype => {category => 'binary',   affinity => 'string', args => ['bytes'], max_size => 1024},
        geometry => {category => 'geometry', affinity => 'string', args => ['size']},

        date                             => {category => 'time',     affinity => 'string', time => 'date'},
        timestamp                        => {category => 'time',     affinity => 'string', time => 'timestamp',         args => ['fraction'], max_size => 9},
        'timestamp with local time zone' => {category => 'time',     affinity => 'string', time => 'timestamptz_local', args => ['fraction'], max_size => 9},
        'interval year to month'         => {category => 'interval', affinity => 'string'},
        'interval day to second'         => {category => 'interval', affinity => 'string'},
    );

    my %common = (
        uuid         => 'HASHTYPE(16 BYTE)',
        json         => 'VARCHAR(2000000) UTF8',
        datetime     => 'TIMESTAMP(6) WITH LOCAL TIME ZONE',
        boolean      => 'boolean',
        text         => 'VARCHAR(2000000) UTF8',
        indexed_text => 'VARCHAR(255) UTF8',
        decimal      => 'DECIMAL(36,10)',
    );
    return {db_types => \%types, common_map => \%common};
}

DBIx::QuickORM::Registry::Dialect->register(drivers => ['Exasol'], odbc => ['EXASolution']);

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
