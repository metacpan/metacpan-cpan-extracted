package DBIx::QuickORM::Connection;
use strict;
use warnings;

our $VERSION = '0.000038';

use Carp qw/croak confess/;
use Scalar::Util qw/blessed refaddr weaken/;
use List::Util qw/first/;

use DBIx::QuickORM::Dialect();
use DBIx::QuickORM::Exception::DB();
use DBIx::QuickORM::LookupTable::Identity();
use DBIx::QuickORM::RowState();
use DBIx::QuickORM::Map();
use DBIx::QuickORM::Txn();
use DBIx::QuickORM::Util qw/croak_at is_marker is_sql load_class/;

use Object::HashBase qw{
    <dbh
    <db_map
    <time_zone
    <datetime_parsers
    <retain_cache
    <enforce_canon
    <debug
    <isolation
    <dialect
    <namespace
    <pid
    +lookup
    <txns
    +txn_count
    +busy
    +statements
    +find_keys
    +defaults
    +rescan
    +temps
    +gone_temps
    +row_states
    <lookup_class
    <multi_statements
    +batch
    +batch_error
    +multi
    +multi_asked
    <read_back
};

# Holds each scan as a map, keyed by scan_cache_key() on the dialect. A cached map is only ever cloned (see
# "The scan cache").
my %SCAN_CACHE;

# Connections with an async query pending, so a forked child can release them at exit (see END).
my %PENDING;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Connection - One database handle and the state tied to it.

=head1 DESCRIPTION

A connection holds one database handle, its dialect, its open transactions,
and its lookup table (L<DBIx::QuickORM::Manual::Glossary/"lookup table">). It runs the ORM's CRUD operations on plain
row data, taking hashrefs and returning hashrefs. Most code gets it from
C<< $orm->connection >>.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $conn = $orm->connection;

    my $ann   = $conn->insert(users => {name => 'Ann'});
    my $new   = $conn->update_row(users => $ann, {email => 'ann@example.com'});
    my $found = $conn->refresh_row(users => $new->{id});    # returns $new, the canon entry
    my $count = $conn->delete_row(users => $found);         # 1

B<NOTES:>

=over 4

=item 1.

The ORM replaces the whole connection when it replaces the handle, for example in a forked child. The new connection has no transaction and an empty lookup table.

=item 2.

Every database error on the handle is thrown as a L<DBIx::QuickORM::Exception::DB>.

=item 3.

Rows read by the connection go through C<ingest()> on the lookup table. When the connection writes a row, the new row data replaces the lookup table entry for that row.

=item 4.

If you pass a row object where row data is expected, the connection reads it through C<row_data()>.

=item 5.

The rules shared by every CRUD operation (C<raw>, value markers, C<RETURNING>) are in L<DBIx::QuickORM/"CRUD operations">.

=back

=head2 The scan cache

Each database is scanned once per process. The result of the first scan is
kept. When a later connection is built without C<db_map>, it starts from a
copy of that result.

=over 4

=item * If a table changes after the scan, the cached scan does not have the change. Pass C<< rescan => 1 >> to C<new()>, or restart the process.

=item * The cache key comes from C<scan_cache_key()> on the dialect. It holds the driver, DSN, user, and namespace, plus what the dialect adds (PostgreSQL adds the resolved server, user, and search path, among others).

=item * PostgreSQL caches nothing for a session that already has temporary tables.

=item * An in-memory SQLite or DuckDB database is never cached.

=item * The cache holds no handle, so a forked child uses it too.

=back

=head1 CONSTRUCTION

=over 4

=item $conn = DBIx::QuickORM::Connection->new(dbh => $dbh, %OPTS)

=back

Builds a connection around a DBI handle. Scans the database for its map
unless you pass C<db_map>.

    use DBI;
    use DBIx::QuickORM::Connection;

    my $dbh  = DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1});
    my $solo = DBIx::QuickORM::Connection->new(dbh => $dbh);
    my $row  = $solo->insert(
        users => {
            name  => 'Solo',
            prefs => '{"theme":"dark"}',
        },
    );

B<NOTES:>

=over 4

=item 1.

Without an ORM, no field has a type, so C<prefs> takes JSON text.

=item 2.

C<new()> turns C<PrintError> off and C<AutoInactiveDestroy> on, and the dialect sets up the session.

=item 3.

Croaks if the handle has no current schema or database.

=item 4.

Croaks if C<retain_cache> is true and the lookup table class does not cache.

=back

=head2 dbh => $dbh

Required. A DBI handle with C<RaiseError> and C<AutoCommit> on, and no
transaction open.

=head2 dialect => $class_or_object

Optional. A dialect to use in place of the driver's, in any form accepted by
C<for_dbh()> in L<DBIx::QuickORM::Dialect>. The default is the dialect for the
handle's driver.

=head2 db_map => $map

Optional. A L<DBIx::QuickORM::Map>. Default: the map from scanning the
database.

=head2 rescan => $bool

Optional. Scan the database again and refresh the scan cache. The connection
does not keep this option.

=head2 time_zone => $tz

Optional. The session time zone. Default C<UTC>.

=head2 datetime_parsers => \@parsers

Optional. Parsers for the DateTime type. The default is an empty list.

=head2 retain_cache => $bool

Optional. When true, cached rows are kept even when your code no longer holds them. The default is 0. See C<retain_cache> under L<DBIx::QuickORM/CONSTRUCTION>.

=head2 lookup_class => $class

Optional. The lookup table class. Default
L<DBIx::QuickORM::LookupTable::Identity>.

=head2 enforce_canon => $bool

Optional. When true, C<update_row()> and C<delete_row()> croak outside a
transaction if given row data that is not canonical. The default is 1. A call
can override it with its own C<enforce_canon> argument.

=head2 debug => $debug

Optional. A L<DBIx::QuickORM::Debug> object, which records the call that made
row data stop being canonical, marked it deleted, or cleared a table.

=head2 isolation => $level

Optional. The isolation level used to open a root transaction: C<read
uncommitted>, C<read committed>, C<repeatable read>, C<serializable>, or
C<server>. The default is C<read committed> when the dialect supports
isolation levels, and the server's own default otherwise.

=head2 multi_statements => 1 | 0 | 'auto'

Optional. Controls multi-statement requests on MySQL, Percona and MariaDB.
Other databases ignore it.

=over 4

=item * C<1> - Turn multi-statements on. Croak if that fails.

=item * C<0> - Do not turn them on. C<maybe_enable_multi_statements()> can still turn them on for your own SQL.

=item * C<'auto'> - Turn them on if the server allows it. If not, work without them and do not warn. This is the default when not provided.

=back

When this setting turns multi-statements on, the connection uses them in two places:

=over 4

=item * To read back a row in the same request as the write, when the dialect does not support C<RETURNING>.

=item * To send C<SET TRANSACTION> and C<BEGIN> together when a root transaction starts.

=back

See C<multi_statements> under L<DBIx::QuickORM/CONSTRUCTION> for more.

=head2 read_back => \@entries

Optional, C<[qw/returning batch load_txn/]> by default. Controls how a row
gets updated data after a write, for tables that do not set their own list.
See L<DBIx::QuickORM::Manual::ReadBack>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $dbh = $conn->dbh

Returns the DBI database handle wrapped by the connection.

=item $map = $conn->db_map

Returns the L<DBIx::QuickORM::Map> of the tables visible to this connection.

B<NOTES:>

=over 4

=item 1.

The connection holds its own C<shallow_copy()> of the map, so its temporary tables never reach another connection.

=back

=item $tz = $conn->time_zone

Returns the session time zone as a string. The default is C<UTC>.

=item \@parsers = $conn->datetime_parsers

Returns an arrayref of the parsers tried by the DateTime type. The default is an empty arrayref.

=item $bool = $conn->retain_cache

Returns true if cached rows are kept even when your code no longer holds them.

=item $class = $conn->lookup_class

Returns the name of the lookup table class as a string. The default is L<DBIx::QuickORM::LookupTable::Identity>.

=item $bool = $conn->enforce_canon

Returns true if C<update_row()> and C<delete_row()> croak outside a transaction when given row data that is not canonical.

B<NOTES:>

=over 4

=item 1.

Inside a transaction, C<update_row()> and C<delete_row()> always check, unless you pass C<< enforce_canon => 0 >>.

=back

=item $setting = $conn->multi_statements

Returns the C<multi_statements> setting, C<1>, C<0>, or C<'auto'>.

=item \@entries = $conn->read_back

Returns the C<read_back> list used for tables that do not set it. The default is C<[qw/returning batch load_txn/]>. C<read_back> controls how a row gets updated data after a write. See L<DBIx::QuickORM::Manual::ReadBack>.

=item $level = $conn->isolation

Returns the isolation level used to open a root transaction, as a lowercase string, or undef if it was not set.

B<NOTES:>

=over 4

=item 1.

The default level for a root transaction is C<read committed> when C<supports_isolation()> on the dialect is true. Otherwise the server's own default is used.

=back

=item $debug = $conn->debug

Returns the L<DBIx::QuickORM::Debug> object given to C<new()>, or undef if it was not given.

=item $dialect = $conn->dialect

Returns the L<DBIx::QuickORM::Dialect> object used by the connection.

=item $ns = $conn->namespace

Returns the name of the current schema or database of the handle as a string.

=item $pid = $conn->pid

Returns the ID of the process that opened the connection. It returns 0 after the connection is closed by C<disconnect()> or C<reconnect()> on the ORM, or by a failed ping.

=item \@txns = $conn->txns

Returns an arrayref of the open L<DBIx::QuickORM::Txn> objects, outermost first, held as weak references.

=back

=cut

sub init {
    my $self = shift;

    my $dbh = $self->{+DBH};
    croak "The connection did not produce a DBI database handle" unless blessed($dbh) && $dbh->isa('DBI::db');
    croak "The database handle must have RaiseError on"          unless $dbh->{RaiseError};
    croak "The database handle must have AutoCommit on and no transaction open. The ORM manages transactions"
        unless $dbh->{AutoCommit};

    $self->_init_settings;

    $dbh->{PrintError}          = 0;
    $dbh->{AutoInactiveDestroy} = 1;

    my $dialect = $self->{+DIALECT} = DBIx::QuickORM::Dialect->for_dbh($dbh, $self->{+DIALECT});
    if (my $why = $dialect->unsupported) { croak $why }
    $dbh->{HandleError} = $self->_error_handler($dialect, $self->{+TXNS} = []);
    $dialect->init_session($dbh, $self->{+TIME_ZONE});
    $self->_init_batch($dialect, $dbh);

    my $map = $self->{+DB_MAP};
    my ($ns, $key) = $map ? ($dialect->namespace($dbh)) : $dialect->_namespace_and_scan_key($dbh);
    croak "The connection has no current schema or database. Select one in the DSN" unless defined $ns;
    $self->{+NAMESPACE} = $ns;

    my $rescan = delete $self->{+RESCAN};
    $self->{+DB_MAP} = $map ? $map->shallow_copy : $self->_scanned_map($dialect, $dbh, $key, $rescan);
    $self->{+PID}    = $$;
}

=pod

=over 4

=item $conn->set_enforce_canon($bool)

Sets whether C<update_row()> and C<delete_row()> croak outside a transaction when given row data that is not canonical.

=item $conn->set_datetime_parsers(\@parsers)

Sets the parsers tried by the DateTime type.

B<NOTES:>

=over 4

=item 1.

C<set_datetime_parsers()> stores a copy, loads each class, and croaks on a bad parser.

=item 2.

A DateTime value read before the call keeps the parsers it was read with.

=back

=back

=cut

sub set_enforce_canon { $_[0]->{+ENFORCE_CANON} = $_[1] }

sub set_datetime_parsers {
    my $self = shift;
    my ($parsers) = @_;
    $self->{+DATETIME_PARSERS} = $self->_check_datetime_parsers($parsers);
}

=pod

=over 4

=item $bool = $conn->maybe_enable_multi_statements

Turns multi-statements on for the handle, so your own SQL can hold more than one statement. Returns 1 if they are now on, 0 if not. It never croaks.

    my $multi = $conn->maybe_enable_multi_statements;    # 1 on MySQL, 0 on PostgreSQL

B<NOTES:>

=over 4

=item 1.

C<maybe_enable_multi_statements()> returns 1 at once if multi-statements are already on. By default C<multi_statements> turns them on for MySQL, Percona and MariaDB. On other databases the method always returns 0, but PostgreSQL still runs every statement of SQL that has no binds (L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>).

=item 2.

Calling it does not turn on the C<'batch'> entry of C<read_back>. Under C<< multi_statements => 0 >>, rows are still read back without a batch.

=item 3.

The method returns 0 on a closed connection, in a forked child, or while an async query is pending. If it fails to turn multi-statements on inside a transaction, the transaction is not marked failed.

=item 4.

Multi-statements are turned on for one database handle. Once you have called C<maybe_enable_multi_statements()> on the ORM or its connection, the ORM calls it again on each new connection it opens.

=back

=back

=cut

sub maybe_enable_multi_statements {
    my $self = shift;
    $self->{+MULTI_ASKED} = 1;
    return 0 if $self->{+PID} != $$;
    return 1 if $self->{+MULTI};
    return 0 if $self->{+BUSY};

    my $dbh = $self->{+DBH};
    local $dbh->{HandleError};    # a failed attempt must not fail the caller's transaction
    return $self->{+MULTI} = $self->{+DIALECT}->maybe_enable_multi_statements($dbh);
}

sub _multi_asked { $_[0]->{+MULTI_ASKED} }

=pod

=over 4

=item $lookup = $conn->lookup

Returns the lookup table, an instance of C<lookup_class()>. It is built on first use.

=back

=cut

sub lookup {
    my $self = shift;
    return $self->{+LOOKUP} //= $self->{+LOOKUP_CLASS}->new(connection => $self);
}

=pod

=over 4

=item $rs = $conn->row_states

Returns the L<DBIx::QuickORM::RowState> object that tracks row states. It is built on first use.

=back

=cut

sub row_states { $_[0]->{+ROW_STATES} //= DBIx::QuickORM::RowState->new(debug => $_[0]->{+DEBUG}) }

=pod

=over 4

=item $bool = $conn->is_canon($table, $row_or_data)

Returns true if the row data is the lookup table's entry for its primary key.

    my $ann  = $conn->insert(users => {name => 'Ann'});
    my $copy = {%$ann};

    $conn->is_canon(users => $ann);     # 1: the lookup table's entry
    $conn->is_canon(users => $copy);    # 0: the same row, but another hash

B<NOTES:>

=over 4

=item 1.

Returns false for row data that is deleted, has lost its key, or is not in the database. For any other row data, it croaks if the primary key cannot be found.

=back

=back

=cut

sub is_canon {
    my $self = shift;
    my ($table, $data) = @_;
    return $self->lookup->is_canon($table, $self->_row_data($data));
}

=pod

=over 4

=item $status = $conn->canon_status($table, $row_or_data)

Returns undef while the row data is canonical. Otherwise it returns a hashref with the reason in its C<cause> key.

    my $ann = $conn->insert(users => {name => 'Ann'});
    $conn->canon_status(users => $ann);    # undef: canonical

    my $anne = $conn->update_row(users => $ann, {name => 'Anne'});
    $conn->canon_status(users => $ann);    # {cause => 'replaced'}

=back

=cut

sub canon_status {
    my $self = shift;
    my ($table, $data) = @_;
    return $self->lookup->canon_status($table, $self->_row_data($data));
}

=pod

=over 4

=item $data = $conn->insert($table, \%fields)

=item $data = $conn->insert($table, \%fields, raw => $bool, read_back => \@entries, void => $bool)

Inserts one row and returns its row data, which is now the lookup table's entry.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%fields - Required: The values to insert.

=back

=over 4

=item * raw => $bool - Optional: When true, the values are in database form already and are not deflated, except values wrapped in C<inflated()> and objects with C<qorm_deflate()>.

=item * read_back => \@entries - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=item * void => $bool - Optional: When true, C<insert()> returns nothing, and the row is not read back or cached. Croaks before the write if C<read_back> is also given.

=back

    my $ann = $conn->insert(users => {name => 'Ann'});    # every field, the generated id included

    my $bo = $conn->insert(
        users => {
            name  => 'Bo',
            prefs => '{"theme":"dark"}',
        },
        raw => 1,
    );

    my $cy = $conn->insert(users => {name => 'Cy'}, read_back => ['as_given']);    # {id => $new_id, name => 'Cy'}

    $conn->insert(users => {name => 'Di'}, void => 1);

B<NOTES:>

=over 4

=item 1.

For a table without a primary key, it returns the row without storing it.

=item 2.

C<insert()> on the ORM passes the C<void> option when it is called in void context.

=back

=back

=cut

my %INSERT_ARGS = map { $_ => 1 } qw/raw void read_back/;

# The read_back entries that read the written row by its key with SQL of their own. With `multi` the read goes in one
# multi-statement batch with the write, otherwise in a second statement. With `lock` the read uses SELECT ... FOR
# UPDATE where the dialect has it, and in autocommit the write and the read run in a transaction of their own.
my %KEY_READ = (
    batch    => {multi => 1, lock => 1},
    load_txn => {multi => 0, lock => 1},
    load     => {multi => 0, lock => 0},
);

sub insert {
    my $self = shift;
    my ($table, $fields, %params) = @_;

    # A private param: the entry the ORM already resolved from the call's own list, so it is not walked again.
    # A direct caller may pass it, but it skips the checks, so it is not documented.
    my $entry = delete $params{_read_back_entry};
    $self->_check_params(insert => \%INSERT_ARGS, \%params);
    my $t = $self->_table($table);
    if (my $dead = DBIx::QuickORM::RowState->insert_refused($fields)) { croak "Cannot insert a row: " . $self->_blocked_reason($dead) }
    my $values = $self->_row_data($fields);
    confess "insert() into '$table' needs at least one field" unless %$values;
    my $generated = $self->_generate_keys($t, $values);
    $values = {%{$self->deflate($table, $values, raw => $params{raw})}, %{$self->deflate($table, $generated)}};
    my @names = sort keys %$values;

    my $void      = $params{void};
    my $pk        = $t->{pk} && @{$t->{pk}} ? $t->{pk} : undef;
    my $returning = $self->{+DIALECT}->supports_returning_insert;
    my $given_pk  = $pk && !grep { !defined($values->{$_}) || is_sql($values->{$_}) } @$pk;
    confess "insert() into '$table' needs every primary key field, since the database cannot return a compound key it generates" if $pk && !$given_pk && @$pk > 1 && !$returning && !$void;

    # When the call gives no list, and the table's or the connection's list starts with 'returning', the entry is
    # 'returning' if the database has INSERT RETURNING. This skips the call to _read_back().
    $entry //= 'returning' if !defined($params{read_back}) && $returning && ($t->{read_back} // $self->{+READ_BACK})->[0] eq 'returning';
    unless (defined $entry) {
        ($entry, my $refused) = $self->_read_back(insert => $t, \%params, $values);
        croak $refused if $refused;
    }
    $entry = 'void' if $void;
    my $how = $KEY_READ{$entry};

    # A field the database fills after the insert (SQLite's trigger numbering) never takes the value given for it.
    my @given = $entry eq 'as_given' ? grep { !is_sql($values->{$_}) && !$t->{fields}->{$_}->{db_fills_after_insert} } @names : ();

    my ($stmt, $binds, $cached) = $self->_insert_statement($t, $table, $values, \@names, $entry, $given_pk, $returning);
    my ($sql, $back) = @$stmt;
    # the ORM generated some or all of the key, so the key is new
    my $mine = $pk && grep { exists $generated->{$_} } @$pk;
    my $data;
    if ($how) {
        # The read is by the given key, or else by the key generated by the write.
        ($data, my $key, my $count) = $self->_insert_key_read($t, $table, $how, $stmt, $binds, $given_pk ? {map { $_ => $values->{$_} } @$pk} : undef, $cached);
        return $self->_insert_unsure($t, $table, $values, \@names, $key, $data, $mine)                                              unless $count;
        return ($key ? $self->_insert_gone($t, $table, $values, \@names, $key) : $self->_insert_lost_key($table, $values, \@names)) unless $data;
    }
    else {
        my $sth = $self->_run($t->{fields}, $sql, $binds, undef, $cached);
        return if $void;
        $data = @$back ? $self->_fetch($t->{fields}, $sth)->[0] : undef;

        # RETURNING gives a row, with any generated key, for every row written. Without it, the row count shows whether
        # a row was written, when the driver reports one.
        return $self->_insert_unsure($t, $table, $values, \@names, $given_pk ? {map { $_ => $values->{$_} } @$pk} : undef, undef, $mine)
            if @$back ? !$data || ($pk && !$given_pk && grep { !defined $data->{$_} } @$pk) : !$sth->rows;
    }

    if ($pk && !$data && $given_pk) {
        $data = $self->_plain({map { $_ => $values->{$_} } @$pk});
    }
    elsif ($pk && !$data) {
        # Only a database without RETURNING gets here (MySQL). DBD::MariaDB gives 0 when the insert generated no
        # key, and AUTO_INCREMENT never generates 0, so 0 is "none".
        # A key set with sql() is trusted from the insert id only when the map says the field is AUTO_INCREMENT. Any
        # other id may be another field's, so the row loses its key. So does a row written with no key generated, since
        # the write cannot be taken back.
        my $id = $self->{+DIALECT}->last_insert_id($self->{+DBH}, $table, $pk->[0]);
        return $self->_insert_lost_key($table, $values, \@names) if !$id || (is_sql($values->{$pk->[0]}) && !$t->{fields}->{$pk->[0]}->{auto_increment});
        $data = {$pk->[0] => $id};
    }
    $data = {%{$self->_plain({map { $_ => $values->{$_} } @given})}, %{$data // {}}} if @given;    # the key wins

    my $out = $pk ? $self->lookup->store($table, $data) : $data;
    $self->row_states->mark_inserted($out);
    return $out;
}

# Runs an insert under an entry of %KEY_READ. Returns the row that was read (undef when the row is gone), the key
# used for the read, and the row count reported by the insert. The batch that reads by LAST_INSERT_ID() checks the key
# generated by the insert, since LAST_INSERT_ID() keeps an earlier insert's key when this insert generated no key.
# With no key generated, it returns no row and no key. The ORM cannot take the write back by then, so the batch path
# does not croak when the row is gone or no key was generated.
sub _insert_key_read {
    my $self = shift;
    my ($t, $table, $how, $stmt, $binds, $key, $cached) = @_;

    my $field = $t->{pk}->[0];
    my ($count, $row);
    if ($how->{multi}) {
        ($count, $row, my $id) = $self->_run_batch($t->{fields}, $stmt->[0], [@$binds, $self->_key_binds($key)], $cached, $key ? undef : [$table, $field]);
        return ($row,  $key,  $count) unless $count;
        return (undef, undef, $count) if !$key && !($id && $row && "$row->{$field}" eq "$id");
    }
    else {
        ($count, $row, $key) = $self->_run_roundtrip($t, $table, $stmt, $binds, $key, $cached, $how->{lock});
    }
    return ($row, $key, $count);
}

# The key written is not known. Either it was set with sql() and no insert id can be trusted for it (no insert id
# came back, or the map does not say the field is AUTO_INCREMENT), or no key could be read after the insert. The row
# keeps the plain values given, stays out of the lookup table, and is marked key_lost, so any later attempt to use it
# will croak. The row is also recorded as inserted, so a rollback marks it rolled_back.
sub _insert_lost_key {
    my $self = shift;
    my ($table, $values, $names) = @_;
    my $new    = $self->_plain({map { $_ => $values->{$_} } grep { !is_sql($values->{$_}) } @$names});
    my $debug  = $self->{+DEBUG};
    my $states = $self->row_states;
    $states->mark_inserted($new);
    $states->mark_key_lost($debug ? $debug->caller : undef, $new);
    return $new;
}

# Builds the INSERT, the list of fields read back, and for an entry of %KEY_READ the read by key, once per shape.
# With a marker among the values there is no shape, so the statement is built on every call. Returns the statement
# record, the binds, and whether the statement is cached. The record is [$sql, \@back]. For an entry read in a second
# statement it is [$write, \@back, $read, \@returned], which adds the read and the key fields returned by the write.
sub _insert_statement {
    my $self = shift;
    my ($t, $table, $values, $names, $entry, $given_pk, $returning) = @_;

    my $pk   = $t->{pk};
    my $how  = $KEY_READ{$entry};
    my $open = $how && $how->{multi} && !@{$self->{+TXNS}};
    my ($places, $binds, $marked) = $self->_value_sql($values, @$names);

    my $flags = $entry . ($given_pk ? 'k' : '') . ($returning ? 'r' : '') . ($open ? 'a' : '');
    my $shape = $marked ? undef : join("\0" => 'insert', $table, @$names, "\x01$flags");

    # The cache is checked before _statement(), so no closure is built when the statement is already cached.
    my $cached = defined($shape) ? $self->{+STATEMENTS}->{$shape} : undef;
    my $stmt   = $cached // $self->_statement(
        $shape,
        sub {
            my $dialect = $self->{+DIALECT};
            my $sql     = 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @$names) . ') VALUES (' . join(', ' => @$places) . ')';

            # An entry of %KEY_READ reads the row by its key. The batch finds a generated key with LAST_INSERT_ID(),
            # and a second statement binds the key that came from RETURNING or from the insert id.
            if ($how) {
                my $back = $self->_insert_read_back_fields($table, @$names);
                my $read = $self->_key_read_sql($table, $back, $how, $how->{multi} && !$given_pk ? $dialect->quote_identifier($pk->[0]) . ' = LAST_INSERT_ID()' : undef);
                return [$self->_batch_sql($sql, $read, $open), $back] if $how->{multi};
                my $ret = !$given_pk && $returning ? $pk : [];
                return [(@$ret ? $sql . $self->_returning_sql($ret) : $sql), $back, $read, $ret];
            }

            # Under the 'returning' entry, RETURNING reads the whole row. Under any other entry it reads only a key
            # generated by the insert.
            my $back =
                  $entry eq 'returning'                               ? $self->_insert_read_back_fields($table, @$names)
                : $entry ne 'void' && $pk && !$given_pk && $returning ? $pk
                :                                                       [];
            return [$sql, $back] unless @$back;
            return [$sql . $self->_returning_sql($back), $back];
        }
    );

    return ($stmt, $binds, defined $shape);
}

# The insert reported no row, or no generated key: a trigger skipped it (SQLite's RAISE(IGNORE), a PostgreSQL BEFORE
# trigger that returns NULL), or wrote it somewhere the row count does not include (a view's INSTEAD OF trigger, a
# routing trigger into a child table). The row is read once by a key given by the caller, or by an insert id that the
# dialect trusts after such an insert. If a row is found, it is canonical. If no row is found, the row is marked gone.
# Without a key the row is key_lost. $row is the row already read back by the given key, if any.
sub _insert_unsure {
    my $self = shift;
    my ($t, $table, $values, $names, $key, $row, $drawn) = @_;    # $drawn: the ORM generated the key given

    my $pk = $t->{pk};
    # with no key, the batch read by LAST_INSERT_ID(), which may be an earlier insert's
    $row = undef unless $key;
    if (!$key && $pk && @$pk == 1 && !exists $values->{$pk->[0]}) {
        my ($sql, @values) = $self->{+DIALECT}->insert_id_after_no_row_sql($table, $pk->[0]);
        my ($id) = $sql ? $self->_run(undef, $sql, [map { [undef, $_] } @values])->fetchrow_array : ();
        $key = $drawn = {$pk->[0] => $id} if defined $id;
    }
    return $self->_insert_lost_key($table, $values, $names) unless $key;

    my $fields = $t->{fields};
    my $back   = $self->_insert_read_back_fields($table, @$names);
    $row //= $self->_fetch($fields, $self->_run($fields, $self->_key_read_sql($table, $back, {lock => 0}), [$self->_key_binds($key)], undef, 1))->[0];
    return $self->_insert_gone($t, $table, $values, $names, $key) unless $row;

    # A key given by the caller may belong to a row that was there before, so the row goes through ingest() and is not
    # marked inserted. A key generated by this insert (by the ORM, or drawn from the sequence) belongs to the new row,
    # which is marked inserted.
    return $self->lookup->ingest($table, $row) unless $drawn;
    my $out = $self->lookup->store($table, $row);
    $self->row_states->mark_inserted($out);
    return $out;
}

# No row was found at the key when the inserted row was read back. Another session deleted it or changed its key in
# between, or the insert reported no row and wrote no row there. The row data holds the plain values given and the
# key, is marked deleted and inserted, and is not stored.
sub _insert_gone {
    my $self = shift;
    my ($t, $table, $values, $names, $key) = @_;

    my $fields = $t->{fields};
    my $new    = $self->_plain({(map { $_ => $values->{$_} } grep { !is_sql($values->{$_}) && !$fields->{$_}->{db_fills_after_insert} } @$names), %$key});
    $self->_gone($table, $self->_plain($key), $new);
    $self->row_states->mark_inserted($new);    # so a rollback leaves it rolled_back, not live
    return $new;
}

=pod

=over 4

=item \@data = $conn->insert_many($table, \@rows)

=item $count = $conn->insert_many($table, \@rows, count => 1)

=item $conn->insert_many($table, \@rows, raw => $bool, count => $bool, void => $bool, savepoint => $bool)

Inserts the rows in as few multi-row C<INSERT> statements as the dialect's
bind limit and byte limit allow. Returns the new rows' row data.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\@rows - Required: An arrayref with one hashref of values per row.

=back

=over 4

=item * raw => $bool - Optional: When true, the values are in database form already and are not deflated, except values wrapped in C<inflated()> and objects with C<qorm_deflate()>.

=item * count => $bool - Optional: When true, returns the number of rows inserted. The rows are not read back or cached.

=item * void => $bool - Optional: When true, returns nothing. The rows are not read back or cached.

=item * savepoint => $bool - Optional: Inside a transaction, pass 0 to send the statements without a savepoint. Default 1.

=back

    my $rows  = $conn->insert_many(users => [{name => 'Ed'}, {name => 'Flo'}]);
    my $count = $conn->insert_many(
        users => [{name => 'Gus'}, {name => 'Hal'}],
        count => 1,
    );    # 2

B<NOTES:>

=over 4

=item 1.

If C<\@rows> is empty, it sends nothing and returns C<[]>, or 0 with C<count>.

=item 2.

See L<DBIx::QuickORM/"CRUD operations"> for how the rows are split into statements and which transaction wraps them.

=back

=back

=cut

my %INSERT_MANY_ARGS = map { $_ => 1 } qw/raw count void savepoint/;

sub insert_many {
    my $self = shift;
    my ($table, $rows, %params) = @_;

    $self->_check_params(insert_many => \%INSERT_MANY_ARGS, \%params);
    my $t = $self->_table($table);
    confess "insert_many() needs an arrayref of rows" unless ref($rows) eq 'ARRAY';
    my $returning = !$params{void} && !$params{count};
    return $returning ? [] : 0 unless @$rows;
    if (my $dead = DBIx::QuickORM::RowState->insert_refused(@$rows)) { croak "Cannot insert_many a row: " . $self->_blocked_reason($dead) }
    my @values = map { $self->_row_data($_) } @$rows;
    my @names  = sort keys %{$values[0]};
    confess "insert_many() into '$table' needs at least one field in each row" unless @names;

    for my $i (1 .. $#values) {
        my $v = $values[$i];
        confess "insert_many() into '$table' needs the same fields in every row, but row $i differs from the first" unless keys(%$v) == @names && !grep { !exists $v->{$_} } @names;
    }

    $self->_check_fields($table, $t, @names);
    my $fields  = $t->{fields};
    my $dialect = $self->{+DIALECT};

    # The keys to generate and the column list are decided once, since every row has the first row's fields. A
    # format hint's result is used as it comes, so formatted columns are deflated row by row.
    my @gen  = $self->_key_generators($t, $values[0]);
    my @cols = sort(@names, @gen);
    my $per  = int($dialect->bind_limit / @cols) || 1;

    my $pk      = $t->{pk}   && @{$t->{pk}} ? $t->{pk} : undef;
    my $sql_ret = $returning && $dialect->supports_returning_insert;
    my $into    = 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @cols) . ') VALUES ';
    my $ret     = $sql_ret ? $self->_returning_sql($self->_insert_read_back_fields($table, @cols)) : '';
    my $place   = '(' . join(', ' => ('?') x @cols) . ')';

    # When the database limits the size of a statement (MySQL's packet), $budget is the room left for values after
    # the SQL.
    my $budget = $dialect->byte_limit;
    $budget -= length($into) + length($ret) if defined $budget;

    my ($chunks, $hashes, $marked);
    if (grep { $fields->{$_}->{format} } @cols) {
        $hashes = $self->_insert_many_hashes($table, $t, \@values, \@names, \@gen, $params{raw});
        if (join("\0" => sort keys %{$hashes->[0]}) ne join("\0" => @cols)) {    # a format hint that returned nothing
            @cols   = sort keys %{$hashes->[0]};
            $into   = 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @cols) . ') VALUES ';
            $ret    = $self->_returning_sql($self->_insert_read_back_fields($table, @cols)) if $sql_ret;
            $budget = $dialect->byte_limit - length($into) - length($ret)                   if defined $budget;
        }
    }
    else { ($chunks, $marked) = $self->_insert_many_chunks($table, $t, \@values, \@names, \@gen, \@cols, $per, $params{raw}, $budget) }

    # When a value is a marker, or a column has bind attributes (a binary field), every row is batched by its actual
    # binds through _batches(). Each statement then goes through _run_plain() when it holds only plain values.
    my $binary = grep { defined $dialect->bind_attrs($fields->{$_}) } @cols;
    $hashes //= $self->_insert_many_rows($chunks, \@cols) if $marked || $binary;
    my @keys;
    if ($returning && !$sql_ret) {
        confess "insert_many() into '$table' cannot return rows, since the table has no primary key and the database cannot return them. Pass count => 1 to get the number of rows inserted" unless $pk;
        @keys = map {
            my $row = $_;
            +{map { ($_ => $row->{$_}) } @$pk}
        } @{$hashes // $self->_insert_many_rows($chunks, \@cols)};
        confess "insert_many() into '$table' cannot return rows unless every row carries its whole primary key, since the database cannot return the keys it generates. Pass count => 1 to get the number of rows inserted"
            if grep {
            my $key = $_;
            grep { !defined($_) || is_sql($_) } values %$key
            } @keys;
    }

    my @batches = $hashes
        ? map {
        my ($places, $binds, $marked) = @$_;
        # A marker may leave a placeholder that _run() binds as NULL, or need a bind attribute, so only statements with
        # no marker and no binary column go through _run_plain().
        my $plain = !$binary && !$marked;
        [$plain, $into . join(', ' => @$places) . $ret, $plain ? [map { $_->[1] } @$binds] : $binds]
        } $self->_batches($hashes, \@cols, $budget)
        : map { [1, $into . join(', ' => ($place) x (@$_ / @cols)) . $ret, $_] } @$chunks;

    my $send = sub {
        my ($count, @got) = (0);
        for my $batch (@batches) {
            my ($plain, $sql, $binds) = @$batch;
            my $sth = $plain ? $self->_run_plain($sql, $binds) : $self->_run($fields, $sql, $binds);
            if ($sql_ret) { push @got => @{$self->_fetch($fields, $sth)} }
            else          { $count += $sth->rows }
        }
        return $sql_ret ? \@got : $count;
    };

    my $own_txn = @{$self->{+TXNS}} ? ($params{savepoint} // 1) && $dialect->supports_savepoints : @batches > 1;
    my $out     = $own_txn          ? $self->txn($send)                                          : $send->();
    return $out unless $returning;

    # Without RETURNING, each returned row holds only its primary key, taken from the values written.
    my @got = $sql_ret ? @$out : map { $self->_plain($_) } @keys;

    my $lookup = $self->lookup;
    @got = map { $lookup->store($table, $_) } @got if $pk;
    $self->row_states->mark_inserted(@got);
    return \@got;
}

sub _insert_many_chunks {
    my $self = shift;
    my ($table, $t, $values, $names, $gen, $cols, $per, $raw, $budget) = @_;

    my $fields    = $t->{fields};
    my $width     = @$cols;
    my %slot      = map { ($cols->[$_] => $_) } 0 .. $#$cols;
    my @given     = map { [$_, $fields->{$_}, $fields->{$_}->{orm_type} ? 1 : 0, $slot{$_}] } @$names;
    my @generated = map { [$_, $fields->{$_}, $slot{$_}] } @$gen;

    # A row's estimated size: its values twice over (escaping), a quote pair and separator each, and its parentheses.
    my $row_sql = 4 * $width + 2;
    my ($marked, $in, $used, @chunks) = (0, $per, 0);
    for (@$values) {    # $_ is this call's copy of the row while user code runs
        my $v = $_;
        if ($in == $per) {
            push @chunks => [];
            ($in, $used) = (0, 0);
        }
        my $buf = $chunks[-1];
        my $at  = @$buf;
        my @made;
        for my $name (@$gen) { push @made => scalar $fields->{$name}->{orm_type}->generate_key_value($fields->{$name}, $self) }
        $#$buf = $at + $width - 1;

        # While a type deflates, $_ is the field's name.
        for my $p (@given) {
            my ($name, $field, $typed, $slot) = @$p;
            my $value = $v->{$name};
            if (ref($value) || (defined($value) && !$raw && $typed)) {
                local $_ = $name;
                $value  = $self->_deflate_value($table, $name, $field, $value, $raw);
                $marked = 1 if ref($value) && is_marker($value);
            }
            $buf->[$at + $slot] = $value;
        }

        # insert() deflates generated keys in the keys() order of a hash, so they are deflated in that order here too.
        my @order = 0 .. $#generated;
        if (@order > 1) {
            my %made;
            $made{$gen->[$_]} = $_ for @order;
            @order = map { $made{$_} } keys %made;
        }
        for my $i (@order) {
            my ($name, $field, $slot) = @{$generated[$i]};
            local $_ = $name;
            my $value = $self->_deflate_value($table, $name, $field, $made[$i]);
            $marked = 1 if ref($value) && is_marker($value);
            $buf->[$at + $slot] = $value;
        }

        # The first row of a statement always goes in it, so a row too big alone is sent alone.
        if (defined $budget) {
            # One join is far cheaper than a length() per value. A NULL counts as empty.
            # Rows with markers are batched again by _batches(), which measures their values.
            my $size = do { no warnings 'uninitialized'; $row_sql + 2 * length(join '' => @$buf[$at .. $#$buf]) };
            if ($in && $used + $size > $budget) {
                push @chunks => [splice @$buf, $at];
                ($in, $used) = (0, 0);
            }
            $used += $size;
        }
        $in++;
    }

    return (\@chunks, $marked);
}

sub _insert_many_hashes {
    my $self = shift;
    my ($table, $t, $values, $names, $gen, $raw) = @_;

    my $fields = $t->{fields};
    return [
        map {
            my $v = $_;
            my %generated;
            for my $name (@$gen) { $generated{$name} = $fields->{$name}->{orm_type}->generate_key_value($fields->{$name}, $self) }
            my %out = map { ($_ => $self->_deflate_value($table, $_, $fields->{$_}, $v->{$_}, $raw)) } @$names;
            $out{$_} = $self->_deflate_value($table, $_, $fields->{$_}, $generated{$_}) for keys %generated;
            \%out;
        } @$values
    ];
}

sub _insert_many_rows {
    my $self = shift;
    my ($chunks, $cols) = @_;

    my @rows;
    for my $chunk (@$chunks) {
        for (my $at = 0; $at < @$chunk; $at += @$cols) {
            push @rows => {map { ($cols->[$_] => $chunk->[$at + $_]) } 0 .. $#$cols};
        }
    }

    return \@rows;
}

=pod

=over 4

=item $data = $conn->update_row($table, \%data, \%changes)

=item $data = $conn->update_row($table, \%data, \%changes, cas => \@fields)

=item $data = $conn->update_row($table, \%data, \%changes, %OPTS)

Updates the row by the primary key in C<\%data>. Returns the new row data,
which is now the canon entry. Returns undef when no row matched.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%data - Required: The row data (or a row object).

=item 3.

\%changes - Required: The new values, at least one.

=back

=over 4

=item * cas => \@fields - Optional: Write only if these fields in the database still match their values in C<\%data>.

=item * auto_cas => $bool - Optional: Apply C<cas> to every changed field that C<\%data> holds.

=item * enforce_canon => $bool - Optional: Croak when C<\%data> is not canonical. Default: 1 in a transaction, otherwise the C<enforce_canon> attribute.

=item * raw => $bool - Optional: When true, the values are in database form already and are not deflated, except values wrapped in C<inflated()> and objects with C<qorm_deflate()>.

=item * read_back => \@entries - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    my $ann = $conn->insert(users => {name => 'Ann'});
    my $new = $conn->update_row(users => $ann, {email => 'ann@example.com'});    # $ann is stale now

With C<cas>, if the fields no longer match, it writes nothing and returns undef:

    my $renamed = $conn->update_row(
        users => $new,
        {name => 'Anne'},
        cas => ['name'],
    );
    die "Ann was renamed elsewhere" unless $renamed;

B<NOTES:>

=over 4

=item 1.

Each C<cas> field must be in C<\%data>.

=item 2.

If you set a primary key field with C<sql()> on a database where C<UPDATE> does not support C<RETURNING>, the new key cannot be read back. The update is still written, and C<update_row()> returns new row data without the key fields. Both that row data and C<\%data> are marked C<key_lost> (L<DBIx::QuickORM::RowState>). After that, update, delete, and fetch will croak for either of them. With debug enabled the error message will report the problematic call.

=item 3.

If a transaction around that update rolls back, C<\%data> is usable again. The returned row data stays marked C<key_lost>. To get usable row data, fetch the row again by its old key.

=item 4.

Nothing is read back when no row matched.

=back

=back

=cut

my %UPDATE_ARGS = map { $_ => 1 } qw/enforce_canon cas auto_cas raw read_back/;

sub update_row {
    my $self = shift;
    my ($table, $data, $changes, %params) = @_;

    my $entry = delete $params{_read_back_entry};    # resolved by the ORM already, so the list is not walked again
    $self->_check_params(update_row => \%UPDATE_ARGS, \%params);
    my $t = $self->_table($table);
    $data = $self->_row_data($data);
    confess "update_row() needs a hashref of at least one change" unless ref($changes) eq 'HASH' && %$changes;
    $self->_refuse_blocked(update => $table, $data) if DBIx::QuickORM::RowState->blocked($data);
    my @set = sort keys %$changes;

    my $pk = $self->_pk_values($table, $data, $params{raw}, $t);
    $self->_enforce_canon($table, $data, $params{enforce_canon});
    my %cas   = $self->_cas_values($table, $t, $data, $changes, \%params);
    my $where = %cas ? {%{$self->_deflate($table, $t, \%cas, $params{raw})}, %$pk} : $pk;
    $changes = $self->_deflate($table, $t, $changes, $params{raw});

    my $dialect = $self->{+DIALECT};
    my @sql_pk  = grep { is_sql($changes->{$_}) } keys %$pk;

    # When the call gives no list, and the table's or the connection's list starts with 'returning', the entry is
    # 'returning' if the database has UPDATE RETURNING. This skips the call to _read_back().
    $entry //= 'returning' if !defined($params{read_back}) && ($t->{read_back} // $self->{+READ_BACK})->[0] eq 'returning' && $dialect->supports_returning_update;
    unless (defined $entry) {
        ($entry, my $refused) = $self->_read_back(update_row => $t, \%params, $changes);
        croak $refused if $refused;
    }

    # The fields already in the row are read back too, so the row keeps fields outside the default list (such as its
    # JSON). When the row holds and writes only default fields, the list read back is the default list.
    my $how = $KEY_READ{$entry};
    my $all;
    if ($entry eq 'returning' || $how) {
        my $default = $self->_default_field_set($table);
        $all = defined(first { !$default->{$_} } @set, keys %$data) ? $self->_read_back_fields($table, @set, sort grep { $t->{fields}->{$_} } keys %$data) : $self->_default_fields($table);
    }
    my $open = $how && $how->{multi} && !@{$self->{+TXNS}};

    # The statement is built once per shape, and the fields read back are part of the shape. With a marker in the
    # changes or the WHERE there is no shape, so the statement is built on every call.
    my ($where_sql, $where_binds, $where_marked) = $self->_where_sql($where);
    my ($places,    $set_binds,   $marked)       = $self->_value_sql($changes, @set);
    my $shape = $marked || $where_marked ? undef : join("\0" => 'update', $table, @set, $where_sql, "\x01$entry" . ($open ? 'a' : ''), @{$all // []});

    # The cache is checked before _statement(), so no closure is built when the statement is already cached. An entry
    # of %KEY_READ reads the row by its new key, which comes from RETURNING when the update sets it with sql().
    # Otherwise, without 'returning', RETURNING reads only a new key set with sql().
    my $cached = defined($shape) ? $self->{+STATEMENTS}->{$shape} : undef;
    my $stmt   = $cached // $self->_statement(
        $shape,
        sub {
            my $sql = 'UPDATE ' . $dialect->quote_identifier($table) . ' SET ' . join(', ' => map { $dialect->quote_identifier($set[$_]) . " = $places->[$_]" } 0 .. $#set) . " WHERE $where_sql";
            if ($how) {
                my $read = $self->_key_read_sql($table, $all, $how);
                return [$self->_batch_sql($sql, $read, $open), $all] if $how->{multi};
                my $ret = @sql_pk ? $t->{pk} : [];
                return [(@$ret ? $sql . $self->_returning_sql($ret) : $sql), $all, $read, $ret];
            }
            my $back = $entry eq 'returning' ? $all : @sql_pk && $dialect->supports_returning_update ? $t->{pk} : [];
            return [$sql, $back] unless @$back;
            return [$sql . $self->_returning_sql($back), $back];
        }
    );
    my ($sql, $back) = @$stmt;

    my $new;
    if ($how) {
        my $key = @sql_pk ? undef : {map { $_ => exists($changes->{$_}) ? $changes->{$_} : $pk->{$_} } keys %$pk};
        my ($count, $row, $read_by) = $self->_update_key_read($t, $table, $how, $stmt, [@$set_binds, @$where_binds], $key, defined $shape);
        return undef unless $count > 0;    # the batch's SELECT can find the row on a cas miss, so the count decides
        $new = $row // return $self->_update_gone($table, $pk, $data, $changes, $read_by);
    }
    elsif (@$back) {
        my $sth = $self->_run($t->{fields}, $sql, [@$set_binds, @$where_binds], undef, defined $shape);
        $new = $self->_fetch($t->{fields}, $sth)->[0] or return undef;
    }
    else {
        my $sth = $self->_run($t->{fields}, $sql, [@$set_binds, @$where_binds], undef, defined $shape);
        return undef unless $sth->rows > 0;
        return $self->_lose_key($table, $data, $pk, $changes) if @sql_pk;
        $new = $self->_plain({map { $_ => exists($changes->{$_}) ? $changes->{$_} : $pk->{$_} } keys %$pk});
    }
    # the key wins
    $new = {%{$self->_plain({map { $_ => $changes->{$_} } grep { !is_sql($changes->{$_}) } @set})}, %$new} if $entry eq 'as_given';

    my $out = $self->lookup->update_entry($table, $self->_plain($pk), $data, $new);
    $self->row_states->carry_inserted($data, $out);
    return $out;
}

# Runs an update under an entry of %KEY_READ, and returns the write's row count, the row read, and the key read by.
# When the count is positive and no row is read, the row was gone by then: another session deleted it or changed its
# key under 'load', or a trigger changed its key.
sub _update_key_read {
    my $self = shift;
    my ($t, $table, $how, $stmt, $binds, $key, $cached) = @_;

    return ($self->_run_batch($t->{fields}, $stmt->[0], [@$binds, $self->_key_binds($key)], $cached))[0, 1], $key if $how->{multi};
    return $self->_run_roundtrip($t, $table, $stmt, $binds, $key, $cached, $how->{lock});
}

# The updated row was gone when it was read back (another session deleted it or changed its key in between, or a
# trigger changed the key). The new row data holds the plain changes and the key read by. It and the old row data are
# marked deleted, and the old key leaves the lookup table.
sub _update_gone {
    my $self = shift;
    my ($table, $pk, $data, $changes, $read_by) = @_;

    my $gone = $self->_plain({(map { $_ => $changes->{$_} } grep { !is_sql($changes->{$_}) } keys %$changes), %$read_by});
    $self->_gone($table, $self->_plain($pk), $data, $gone);
    return $gone;
}

=pod

=over 4

=item $count = $conn->delete_row($table, \%data)

=item $count = $conn->delete_row($table, \%data, enforce_canon => $bool, raw => $bool)

Deletes the row by the primary key in C<\%data>. Returns 0 or 1.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%data - Required: The row data (or a row object).

=back

=over 4

=item * enforce_canon => $bool - Optional: Croak when C<\%data> is not canonical. Default: 1 in a transaction, otherwise the C<enforce_canon> attribute.

=item * raw => $bool - Optional: When true, the key is in database form already and is not deflated, unless it is wrapped in C<inflated()> or is an object with C<qorm_deflate()>.

=back

    my $ann   = $conn->insert(users => {name => 'Ann'});
    my $count = $conn->delete_row(users => $ann);    # 1

    # delete by the key alone, which is not the canon row data, so turn the check off
    my $gone = $conn->delete_row(users => {id => $id}, enforce_canon => 0);

B<NOTES:>

=over 4

=item 1.

The row data and its lookup table entry are marked deleted (see L<DBIx::QuickORM::RowState>).

=back

=back

=cut

my %DELETE_ARGS = map { $_ => 1 } qw/enforce_canon raw/;

sub delete_row {
    my $self = shift;
    my ($table, $data, %params) = @_;

    $self->_check_params(delete_row => \%DELETE_ARGS, \%params);
    my $t = $self->_table($table);
    $data = $self->_row_data($data);
    $self->_refuse_blocked(delete => $table, $data) if DBIx::QuickORM::RowState->blocked($data);
    my $pk = $self->_pk_values($table, $data, $params{raw}, $t);
    $self->_enforce_canon($table, $data, $params{enforce_canon});

    my ($where_sql, $where_binds, $marked) = $self->_where_sql($pk);
    my $sql = $self->_statement($marked ? undef : join("\0" => 'delete', $table, $where_sql), sub { 'DELETE FROM ' . $self->{+DIALECT}->quote_identifier($table) . " WHERE $where_sql" });
    my $sth = $self->_run($t->{fields}, $sql, $where_binds, undef, !$marked);

    $self->row_states->mark_deleted($data);
    $self->lookup->gone($table, $self->_plain($pk));
    return $sth->rows;
}

=pod

=over 4

=item $data = $conn->refresh_row($table, $pk)

=item $data = $conn->refresh_row($table, $pk, cache => $bool, db => $bool, fields => \@fields, raw => $bool)

Returns the canon row data for the primary key, or undef when there is no
such row. C<< $orm->find >> calls it.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

$pk - Required: The key: a value, an arrayref, a hashref, or row data.

=back

=over 4

=item * cache => $bool - Optional: Set it to 0 to read the database even when the row is in the lookup table. The default is 1.

=item * db => $bool - Optional: Set it to 0 to read only the lookup table. The default is 1.

=item * fields => \@fields - Optional: Read only these fields and the primary key.

=item * raw => $bool - Optional: When true, the key is in database form already and is not deflated, unless it is wrapped in C<inflated()> or is an object with C<qorm_deflate()>.

=back

    my $found = $conn->refresh_row(users => $id);              # the canon hashref
    my $fresh = $conn->refresh_row(users => $id, cache => 0);  # read from the database

With C<fields> it reads fewer fields, and the result replaces the canon entry:

    my $named = $conn->refresh_row(
        users  => $id,
        cache  => 0,
        fields => ['name'],
    );    # {id => $id, name => 'Ann'}

B<NOTES:>

=over 4

=item 1.

Without C<fields>, it reads the default fields. When C<$pk> is row data, it also reads every field already in that row data, so the refreshed row keeps every field it had.

=item 2.

If the database no longer has the row, the row leaves the lookup table and is marked deleted.

=back

=back

=cut

my %REFRESH_ARGS = map { $_ => 1 } qw/cache db fields raw/;

sub refresh_row {
    my $self = shift;
    my ($table, $data, %params) = @_;

    my ($t, $pk, $given, @select);
    my ($cache, $db) = (1, 1);
    my $lookup = $self->lookup;

    # With a plain value for a single untyped primary key and no options, the lookup key is the value as given.
    # Deflating the key and building the lookup key are skipped, and the SQL is built once per table.
    my $fast = !%params && defined($data) && !ref($data) ? $self->_find_key($table) : undef;
    if ($fast) {
        $t      = $fast->{table};
        $pk     = {$fast->{field} => $data};
        @select = @{$fast->{select}};
    }
    else {
        $self->_check_params(refresh_row => \%REFRESH_ARGS, \%params);
        $t = $self->_table($table);
        $given = blessed($data) && $data->can('row_data') ? $data->row_data : ref($data) eq 'HASH' ? $data : undef;
        $self->_refuse_blocked(fetch => $table, $given, 1) if $given && DBIx::QuickORM::RowState->blocked($given);
        $pk    = $self->_pk_values($table, $data, $params{raw}, $t);
        $cache = $params{cache} // 1;
        $db    = $params{db}    // 1;
        confess "refresh_row() needs 'cache' or 'db' to be true" unless $cache || $db;

        my $fields = $params{fields};
        confess "'fields' must be an arrayref of field names" if defined($fields) && ref($fields) ne 'ARRAY';
        $self->_check_fields($table, $t, @$fields)            if $fields;

        # Without 'fields', the fields already in the given row data are read too, so a refresh keeps fields outside
        # the default list.
        my %seen;
        @select = $fields ? grep { !$seen{$_}++ } sort(@$fields, @{$t->{pk}}) : @{$self->_read_back_fields($table, sort grep { $t->{fields}->{$_} } keys %{$given // {}})};
    }

    if ($cache) {    # a lookup table that does not cache finds nothing
        my $canon = $fast ? $lookup->lookup_value($table, $fast->{field}, $data) : $lookup->lookup($table, $self->_plain($pk));
        return $canon if $canon && (!$db || !grep { !exists $canon->{$_} } @select);
    }
    return undef unless $db;

    my ($sql, $binds, $marked);
    if ($fast) {
        ($sql, $binds) = ($fast->{sql}, [[$fast->{field} => $data]]);
    }
    else {
        my $where_sql;
        ($where_sql, $binds, $marked) = $self->_where_sql($pk);
        $sql = $self->_select_sql($table, \@select, $where_sql, $marked);
    }

    my $row = $self->_fetch($t->{fields}, $self->_run($t->{fields}, $sql, $binds, undef, !$marked))->[0];
    if ($row) {
        my $canon = $lookup->ingest($table, $row);
        $self->row_states->carry_inserted($given, $canon) if $given;
        return $canon;
    }

    $self->_gone($table, $self->_plain($pk), $given ? $given : ());
    return undef;
}

# The row is no longer in the table.
sub _gone {
    my $self = shift;
    my ($table, $key, @data) = @_;
    $self->row_states->mark_deleted(@data) if @data;
    $self->lookup->gone($table, $key);
    return;
}

sub _find_key {
    my $self = shift;
    my ($table) = @_;

    return undef unless defined($table) && length($table);    # refresh_row() croaks on a missing table name later

    my $keys = $self->{+FIND_KEYS} //= {};
    return $keys->{$table} if exists $keys->{$table};

    my $t = $self->_map->table_ref($table) or return undef;    # refresh_row() croaks on an unknown table later

    my $pk     = $t->{pk} // [];
    my $fields = $t->{fields};
    my $field  = @$pk == 1 && ref($fields) eq 'HASH' ? $fields->{$pk->[0]} : undef;
    return $keys->{$table} = undef unless $field && !$t->{pk_types} && !$field->{orm_type};

    my $select = $self->_default_fields($table);
    my ($where_sql) = $self->_where_sql({$pk->[0] => ''});
    return $keys->{$table} = {table => $t, field => $pk->[0], select => [@$select], sql => $self->_select_sql($table, $select, $where_sql)};
}

sub _select_sql {
    my $self = shift;
    my ($table, $fields, $where_sql, $marked) = @_;
    my $dialect = $self->{+DIALECT};
    return $self->_statement(
        $marked ? undef : join("\0" => 'select', $table, @$fields, $where_sql),
        sub {
            'SELECT ' . join(', ' => map { $dialect->quote_identifier($_) } @$fields) . ' FROM ' . $dialect->quote_identifier($table) . " WHERE $where_sql";
        }
    );
}

=pod

=over 4

=item \@rows = $conn->select($source, $sql, \@binds)

=item \%pending = $conn->select($source, $sql, \@binds, async => 1)

Runs SQL built elsewhere for a source and returns the rows as fetched.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source>. The connection uses C<field_records()> on it to decide how to send the binds and read the fields.

=item 2.

$sql - Required: The query.

=item 3.

\@binds - Required: C<[$field, $value]> pairs. The field may be undef.

=back

=over 4

=item * async => $bool - Optional: Start the query and return at once. Only for dialects where C<supports_async()> is true.

=back

    my $source = $orm->handle('users')->source;
    my $rows   = $conn->select($source, 'SELECT id, name FROM users WHERE id = ?', [[id => $id]]);

With C<async> it returns C<ready>, C<collect>, and C<cancel> code references:

    my $pending = $conn->select($source, 'SELECT 1 AS one', [], async => 1);
    my $ready   = $pending->{ready}->();      # true once the result is in
    my $later   = $pending->{collect}->();    # waits, then [{one => 1}]

B<NOTES:>

=over 4

=item 1.

Nothing is added to the lookup table. Call C<results()> on the source to add the rows.

=item 2.

Call the C<collect> or C<cancel> code reference only once.

=item 3.

While an async query is pending, anything that would send SQL croaks, including an explicit rollback.

=item 4.

When an exception or an unfinished L<DBIx::QuickORM::Txn> forces a rollback, the rollback cancels the query first.

=item 5.

On MySQL, Percona, MariaDB and PostgreSQL, text interpolated into C<$sql> can add statements of its own. Bound values cannot. See L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>.

=back

=back

=cut

my %SELECT_ARGS = (async => 1);

sub select {
    my $self = shift;
    my ($source, $sql, $binds, %params) = @_;

    $self->_check_params(select => \%SELECT_ARGS, \%params);
    confess "select() needs a source (a DBIx::QuickORM::Role::Source)" unless blessed($source) && $source->DOES('DBIx::QuickORM::Role::Source');
    confess "'binds' must be an arrayref" if defined($binds) && ref($binds) ne 'ARRAY';

    my $fields = $source->field_records;
    $binds = $self->_resolve_binds($source, $binds);
    unless ($params{async}) {
        my $sth  = $self->_run($fields, $sql, $binds);
        my $rows = eval { $self->_fetch($fields, $sth) } // $self->_fetch_failed($sth, $sql, $@);
        $self->_more_results($sth, $sql);
        return $rows;
    }

    my ($dbh, $dialect) = @{$self}{+DBH, +DIALECT};
    confess "The " . $dialect->name . " dialect has no async queries" unless $dialect->supports_async;
    my $sth = $self->_run($fields, $sql, $binds, $dialect->async_prepare_attrs);
    weaken($PENDING{refaddr($self)} = $self);

    # The statement is freed as soon as the query is over, before another can start beside it. Results left unread
    # after the first one keep the handle from running another statement, so they are read after a failed or canceled
    # query.
    my $multi   = $self->{+MULTI} && index($sql, ';') >= 0;
    my $done    = sub { undef $sth; delete $self->{+BUSY}; delete $PENDING{refaddr($self)} };
    my $pending = {
        ready   => sub { $sth ? $dialect->async_ready($dbh, $sth) : 1 },
        collect => sub {
            die "This async query was cancelled when the transaction it ran in was rolled back, or its connection was closed\n" unless $sth;
            my $rows;
            my $ok = eval {
                $dialect->async_result($dbh, $sth);
                $rows = eval { $self->_fetch($fields, $sth) } // $self->_fetch_failed($sth, $sql, $@);
                $self->_more_results($sth, $sql);
                1;
            };
            my $err = $@;
            eval { 1 while $sth->more_results } if $multi && !$ok;
            $done->();
            die $err unless $ok;
            return $rows;
        },
        cancel => sub {
            return unless $sth;
            my $ok  = eval { $dialect->cancel_async($dbh, $sth); 1 };
            my $err = $@;
            eval { 1 while $sth->more_results } if $multi;
            # finish() is called because the statement may be cached, and disconnect() warns about an active statement.
            eval { $sth->finish };
            $done->();
            die $err unless $ok;
        },
    };
    $self->{+BUSY} = {sth => $sth, cancel => $pending->{cancel}};
    return $pending;
}

# select() for a handle query whose SQL is the same whatever it binds: the statement is prepared once and reused.
sub _select_reused {
    my $self = shift;
    my ($source, $sql, $binds) = @_;
    my $fields = $source->field_records;
    return $self->_fetch($fields, $self->_run($fields, $sql, $self->_resolve_binds($source, $binds), undef, 1));
}

=pod

=over 4

=item $count = $conn->bulk_write($source, $sql, \@binds)

=item $count = $conn->bulk_write($source, $sql, \@binds, mark_deleted => 1, keys => [$select_sql, \@select_binds])

Runs an C<UPDATE> or C<DELETE> built elsewhere for a table source. Returns
the row count reported by the database.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source> with a table.

=item 2.

$sql - Required: The statement.

=item 3.

\@binds - Required: C<[$field, $value]> pairs. The field may be undef.

=back

=over 4

=item * mark_deleted => $bool - Optional: C<$sql> is a C<DELETE>. Tells row data and row objects you already fetched that their row was deleted, so C<< $row->was_deleted >> returns true.

=item * keys => [$select_sql, \@select_binds] - Optional: A C<SELECT> of the key fields with the same C<WHERE>. Required with C<mark_deleted> where C<DELETE> has no C<RETURNING> (MySQL). The rows are then deleted by the keys it selects, and C<$sql> is not sent.

=back

    my $source = $orm->handle('posts')->source;
    my $bumped = $conn->bulk_write($source, 'UPDATE posts SET views = views + 1 WHERE user_id = ?', [[user_id => $id]]);

    my $deleted = $conn->bulk_write(
        $source,
        'DELETE FROM posts WHERE user_id = ?',
        [[user_id => $id]],
        mark_deleted => 1,
        keys         => ['SELECT id FROM posts WHERE user_id = ?', [[user_id => $id]]],    # MySQL only
    );

B<NOTES:>

=over 4

=item 1.

C<bulk_write()> cannot tell which rows changed, so it clears the table's rows from the lookup table.

=item 2.

When the rows are deleted by C<keys>, the C<SELECT> runs C<FOR UPDATE>, then C<DELETE> statements remove the rows with the selected keys. Each C<DELETE> takes as many keys as the bind limit allows. They run in their own transaction unless a transaction is already open.

=item 3.

On MySQL, Percona, MariaDB and PostgreSQL, text interpolated into C<$sql> can add statements of its own. Bound values cannot. See L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>.

=back

=back

=cut

my %BULK_ARGS = map { $_ => 1 } qw/mark_deleted keys/;

sub bulk_write {
    my $self = shift;
    my ($source, $sql, $binds, %params) = @_;

    $self->_check_params(bulk_write => \%BULK_ARGS, \%params);
    confess "bulk_write() needs a source (a DBIx::QuickORM::Role::Source)" unless blessed($source) && $source->DOES('DBIx::QuickORM::Role::Source');
    my $table = $source->table;
    confess "bulk_write() needs a source with a table" unless defined $table;
    confess "'binds' must be an arrayref" if defined($binds) && ref($binds) ne 'ARRAY';

    my $fields = $source->field_records;
    $binds = $self->_resolve_binds($source, $binds);
    my $lookup = $self->lookup;

    unless ($params{mark_deleted}) {
        my $sth = $self->_run($fields, $sql, $binds);
        $lookup->forget($table);
        my $count = $sth->rows;
        $self->_more_results($sth, $sql);
        return $count;
    }

    my $dialect = $self->{+DIALECT};
    if ($dialect->supports_returning_delete) {
        my $returning = join ', ' => map { $dialect->quote_identifier($_) } @{$self->_table($table)->{pk}};
        my $delete    = "$sql RETURNING $returning";
        my $sth       = $self->_run($fields, $delete, $binds);
        my $keys      = $self->_fetch($fields, $sth);
        $lookup->gone($table, $_) for @$keys;
        $lookup->forget($table);
        $self->_more_results($sth, $delete);
        return scalar @$keys;
    }

    my $select = $params{keys};
    confess "bulk_write() needs 'keys' to mark deleted rows: the " . $dialect->name . " dialect has no RETURNING on DELETE" unless ref($select) eq 'ARRAY';
    my $run = sub {
        my $lock = "$select->[0] FOR UPDATE";
        my $sth  = $self->_run($fields, $lock, $self->_resolve_binds($source, $select->[1]));
        my $keys = $self->_fetch($fields, $sth);
        $self->_more_results($sth, $lock);
        my $count = $self->_delete_keys($table, $fields, $keys);
        $lookup->gone($table, $_) for @$keys;
        $lookup->forget($table);
        return $count;
    };
    return @{$self->{+TXNS}} ? $run->() : $self->txn($run);
}

# Deletes the rows with the keys given, in statements that each stay under the bind limit, and returns how many rows
# were deleted. Deleting by the keys selected, not by the original WHERE, deletes exactly the rows that get marked,
# even at READ COMMITTED where a row committed between the SELECT and the DELETE could match the WHERE too.
sub _delete_keys {
    my $self = shift;
    my ($table, $fields, $keys) = @_;

    my $dialect = $self->{+DIALECT};
    my @pk      = @{$self->_table($table)->{pk}};
    my $columns = join(', ' => map { $dialect->quote_identifier($_) } @pk);
    my $place   = @pk > 1 ? '(' . join(', ' => ('?') x @pk) . ')' : '?';
    my $per     = int($dialect->bind_limit / @pk) || 1;

    my ($count, @left) = (0, @$keys);
    while (my @chunk = splice(@left, 0, $per)) {
        my $sql = 'DELETE FROM ' . $dialect->quote_identifier($table) . ' WHERE ' . (@pk > 1 ? "($columns)" : $columns) . ' IN (' . join(', ' => ($place) x @chunk) . ')';
        $count += $self->_run(
            $fields, $sql, [
                map {
                    my $key = $_;
                    map { [$_ => $key->{$_}] } @pk
                } @chunk
            ]
        )->rows;
    }

    return $count;
}

=pod

=over 4

=item $txn = $conn->txn

=item $ret = $conn->txn(sub { my $txn = shift; ... })

=item @ret = $conn->txn(retry => $n, isolation => $level, caller => \@frame, \&block)

Opens a transaction, or a savepoint inside one, and returns its
L<DBIx::QuickORM::Txn>. Given a block, it runs the block inside the
transaction and returns what the block returns.

B<Arguments:>

=over 4

=item 1.

\&block - Optional: The transaction commits when the block returns. When the block dies, the transaction rolls back and the error is rethrown. Give the block first or last.

=back

=over 4

=item * retry => $n - Optional: Run the block up to C<$n> more times after a retriable L<DBIx::QuickORM::Exception::DB>. Only applies to a root transaction.

=item * isolation => $level - Optional: C<read uncommitted>, C<read committed>, C<repeatable read>, C<serializable>, or C<server>. C<server> leaves the level to the server. The default is the C<isolation> given to C<new()>. If that was not given, it is C<read committed>, or C<server> when the dialect does not support isolation levels. Only applies to a root transaction.

=item * caller => \@frame - Optional: Where the transaction was opened, for warnings and errors. Default: the caller.

=back

    my $txn = $conn->txn(isolation => 'repeatable read');
    $conn->insert(users => {name => 'Jo'});
    $txn->commit;

    my $kim = $conn->txn(sub { $conn->insert(users => {name => 'Kim'}) });

    my $id = $conn->txn(
        retry => 3,
        sub { $conn->insert(users => {name => 'Lu'})->{id} },
    );

In a wrapper function, pass the wrapper's caller so warnings and errors point at the code that called the wrapper:

    sub in_txn {
        my ($conn, $code) = @_;
        return $conn->txn(caller => [caller], $code);
    }

B<NOTES:>

=over 4

=item 1.

Croaks if nested on a dialect without savepoints (DuckDB).

=item 2.

The block runs in list context when C<txn()> is called in list context.

=item 3.

If the block commits or rolls back the transaction itself, C<txn()> leaves it alone when the block returns.

=item 4.

Croaks if given an isolation level on a database without settable levels (SQLite, DuckDB).

=back

=back

=cut

my %TXN_ARGS  = map { $_ => 1 } qw/retry isolation caller/;
my @ISOLATION = ('read committed', 'read uncommitted', 'repeatable read', 'serializable', 'server');
my %ISOLATION = map { $_ => 1 } @ISOLATION;

sub txn {
    my $self = shift;
    my $code = ref($_[0]) eq 'CODE' ? shift : (@_ % 2 && ref($_[-1]) eq 'CODE') ? pop : undef;
    confess "txn() takes one block, first or last, and name => value pairs" if @_ % 2;
    my %params = @_;

    $self->_check_params(txn => \%TXN_ARGS, \%params);
    my $caller = $params{caller} // [caller];
    my $retry  = $params{retry}  // 0;
    confess "'retry' must be a count of retries" unless $retry =~ m/^\d+\z/;
    confess "'retry' needs a block: txn(retry => \$n, sub { ... })"                     if $retry && !$code;
    confess "'retry' is only for a root transaction, and a transaction is already open" if $retry && @{$self->{+TXNS}};

    my $level = $params{isolation};
    if (defined $level) {
        $level = $self->_isolation($level);
        confess "'isolation' is only for a root transaction, and a transaction is already open" if @{$self->{+TXNS}};
    }
    return $self->_begin($caller, $level) unless $code;

    my $list = wantarray;
    for (my $tries = 0;; $tries++) {
        my ($ok, $err, @out) = $self->_run_block($code, $caller, $list, $level);
        return $list ? @out : $out[0] if $ok;
        die $err unless $tries < $retry && $self->_retriable($err);
    }
}

=pod

=over 4

=item $conn->commit_txn($txn)

=item $conn->rollback_txn($txn)

Commits or rolls back the given transaction. C<< $txn->commit >> and C<< $txn->rollback >> call these methods.

    my $txn = $conn->txn;
    $conn->insert(users => {name => 'Mo'});
    $conn->commit_txn($txn);    # commits the transaction

B<NOTES:>

=over 4

=item 1.

Both croak if the transaction is not open, or is not the innermost one. They also croak in a process other than the one that opened the transaction, and while an async query is pending.

=item 2.

If C<disconnect()> or C<reconnect()> on the ORM ended the transaction, C<commit_txn()> croaks and C<rollback_txn()> returns 1 without doing anything.

=item 3.

If the transaction has failed, C<commit_txn()> rolls it back, then croaks.

=back

=back

=cut

sub commit_txn {
    my $self = shift;
    my ($txn) = @_;

    $self->_check_open($txn, 'commit');
    $self->_check_idle;    # before the COMMIT, since a failed COMMIT leads to a rollback
    if (defined(my $failed = $txn->failed)) {
        if (defined(my $err = $self->_unwind_or_abandon($txn))) {
            chomp(my $also = "$err");
            chomp($failed);
            $failed .= "\nRolling it back failed too: $also";
        }
        confess "The transaction opened at " . $txn->opened_at . " was rolled back instead of committed, since a statement in it failed.\nThe failure: $failed\n";
    }
    my $sql = $txn->depth == 1 ? 'COMMIT' : 'RELEASE SAVEPOINT ' . $txn->name;
    unless (eval { $self->_do($sql); 1 }) {
        my $err = $@;

        # A server that refused the COMMIT may have ended the transaction, and PostgreSQL then warns at the ROLLBACK.
        die $err if eval { local $self->{+DBH}->{PrintWarn} = 0; $self->_unwind($txn); 1 };
        my $rollback_err = $@;
        $self->_abandon($txn);
        chomp($err, $rollback_err);
        die "The outcome of the transaction opened at " . $txn->opened_at . " is unknown: committing it failed, and so did rolling it back.\nCommit error: $err\nRollback error: $rollback_err\n";
    }

    pop @{$self->{+TXNS}};
    $self->lookup->commit_level;
    $self->row_states->commit_level;
    $self->_temps_committed($txn->depth) if $self->{+TEMPS};
    return 1;
}

sub rollback_txn {
    my $self = shift;
    my ($txn) = @_;
    return 1 if $txn->{closed};    # closing the connection rolled it back
    $self->_check_open($txn, 'roll back');
    $self->_check_idle;
    local $@;                      # a successful rollback leaves the caller's $@ alone
    return 1 if eval { $self->_unwind($txn); 1 };
    my $err = $@;
    $self->_abandon($txn);         # a failed rollback cannot be retried, so the ORM drops its transaction levels
    die $err;
}

# {{{ Temporary tables and views

=pod

=over 4

=item \%record = $conn->create_temp($name, $kind, \@create_sql, \@drop_sql, \&setup)

Creates a temporary table or view, reads it back, and adds it to the map.
Returns its map record.

B<Arguments:>

=over 4

=item 1.

$name - Required: The name of the table or view.

=item 2.

$kind - Required: C<table> or C<view>.

=item 3.

\@create_sql - Required: The statements to run. Give a statement that holds binds as C<[$source, $sql, \@binds]>.

=item 4.

\@drop_sql - Required: The statements that drop it.

=item 5.

\&setup - Required: Called with the record so it can adjust it. Pass it even if it changes nothing.

=back

    my $record = $conn->create_temp(
        'popular', 'view',
        ['CREATE TEMPORARY VIEW popular AS SELECT id, title FROM posts WHERE views > 100'],
        ['DROP VIEW popular'],
        sub { my ($record) = @_; $record->{pk} = ['id'] },    # a view has no primary key of its own
    );

B<NOTES:>

=over 4

=item 1.

If the transaction that created the temporary table or view rolls back, the table or view is gone.

=item 2.

A bind value is deflated when its field's type deflates query values. A bind value wrapped in C<inflated()>, or an object with C<qorm_deflate()>, is always deflated. Other bind values are sent as given.

=item 3.

Croaks when the name is in the map, or was dropped in a transaction still open.

=item 4.

If reading it back or C<setup> fails, the table or view is dropped and the error is rethrown.

=back

=item $conn->drop_temp($name)

Drops a temporary table or view created by this connection.

    $conn->drop_temp('popular');

B<NOTES:>

=over 4

=item 1.

In a transaction, the table or view is hidden at once, and a rollback brings it back. The outermost commit makes the drop final.

=item 2.

Croaks if this connection did not create a temporary table or view with that name.

=back

=item @names = $conn->temp_names

=item $kind = $conn->temp_kind($name)

=item $reason = $conn->temp_gone($name)

C<temp_names()> returns the sorted names of the temporary tables and views in
the map. C<temp_kind()> returns C<'table'> or C<'view'> for one of those names,
or undef. C<temp_gone()> returns the reason a temporary table or view ended, or
undef if it has not ended.

    my @names = $conn->temp_names;              # ('popular')
    my $kind  = $conn->temp_kind('popular');    # 'view', or undef
    my $why   = $conn->temp_gone('popular');    # undef, or 'dropped', 'rolled back', 'outcome unknown'

=back

=cut

sub temp_names {
    sort grep { !defined $_[0]->{+TEMPS}->{$_}->{dropped} } keys %{$_[0]->{+TEMPS} // {}};
}
sub temp_gone { $_[0]->{+GONE_TEMPS}->{$_[1]} }

sub temp_kind {
    my $self   = shift;
    my ($name) = @_;
    my $entry  = $self->{+TEMPS}->{$name} or return undef;
    return defined($entry->{dropped}) ? undef : $entry->{kind};
}

sub create_temp {
    my $self = shift;
    my ($name, $kind, $create, $drop, $setup) = @_;
    croak "create_temp() needs a setup code reference, even one that changes nothing" unless ref($setup) eq 'CODE';

    my $map = $self->{+DB_MAP};
    croak "'$name' is already a table or view in the database map"                                                                                         if $map->table_ref($name);
    croak "The temporary $self->{+TEMPS}->{$name}->{kind} '$name' was dropped in a transaction still open, so the name cannot be used again until it ends" if $self->{+TEMPS}->{$name};

    $self->_create_statement($_) for @$create;

    my $record;
    my $ok = eval {
        $record = $self->{+DIALECT}->scan_temp($self->{+DBH}, $name) or die "The temporary $kind '$name' was created but cannot be found\n";
        $setup->($record);
        1;
    };
    unless ($ok) {
        my $err = $@;
        eval { $self->_do($_) for @$drop; 1 } or warn "Dropping the temporary $kind '$name' after its setup failed also failed: $@";
        die $err;
    }

    $map->add_table($name, $record);
    $self->{+TEMPS}->{$name} = {kind => $kind, created => scalar(@{$self->{+TXNS}}), dropped => undef, drop => [@$drop]};
    delete $self->{+GONE_TEMPS}->{$name};
    return $record;
}

sub drop_temp {
    my $self = shift;
    my ($name) = @_;

    my $entry = $self->{+TEMPS}->{$name};
    croak "'$name' is not a temporary table or view of this connection" unless $entry && !defined $entry->{dropped};

    my $depth = @{$self->{+TXNS}};
    $self->_do($_) for $depth && !$self->{+DIALECT}->temp_ddl_transactional ? () : @{$entry->{drop}};
    return $self->_end_temp($name, 'dropped') unless $depth;

    # Hidden, not ended: a rollback of this level brings it back.
    $entry->{dropped} = $depth;
    $entry->{record}  = $self->{+DB_MAP}->table($name);    # the table object itself, so a rollback restores that object
    $self->{+DB_MAP}->remove_table($name);
    return;
}

=pod

=over 4

=item $sql = $conn->inline_binds($source, $sql, \@binds)

Returns C<$sql> with each C<?> replaced by its bind as a literal. Use it for a
view, which cannot hold placeholders.

B<Arguments:>

=over 4

=item 1.

$source - Required: The L<DBIx::QuickORM::Role::Source> whose fields deflate the binds.

=item 2.

$sql - Required: The SQL.

=item 3.

\@binds - Required: C<[$field, $value]> pairs. The field may be undef.

=back

    # SELECT id, name FROM users WHERE name = 'O''Neil' AND id > '10'
    my $sql = $conn->inline_binds(
        $orm->handle('users')->source,
        'SELECT id, name FROM users WHERE name = ? AND id > ?',
        [[name => "O'Neil"], [id => 10]],
    );

B<NOTES:>

=over 4

=item 1.

Every C<?> counts as a placeholder, even one inside a string literal.

=item 2.

Croaks if the numbers of placeholders and binds differ.

=item 3.

Undef is written as C<NULL>. Binary values are written through C<quote_binary()> on the dialect.

=back

=back

=cut

sub inline_binds {
    my $self = shift;
    my ($source, $sql, $binds) = @_;
    my ($dbh, $dialect) = @{$self}{+DBH, +DIALECT};
    my $fields = $source->field_records;

    my @literals;
    for my $bind (@{$self->_resolve_binds($source, $binds)}) {
        my ($name, $value) = @$bind;
        my $binary = defined($name) && $fields->{$name} && ($fields->{$name}->{affinity} // '') eq 'binary';
        if (ref($value) && is_marker($value)) {
            confess "A " . $value->kind . "() marker cannot be written into a view" unless $value->kind eq 'binary';
            ($binary, $value) = (1, $value->value);
        }
        push @literals => !defined($value) ? 'NULL' : $binary ? $dialect->quote_binary($dbh, $value) : $dialect->quote_literal($value);
    }

    my $count = () = $sql =~ m/\?/g;
    croak "The query has $count placeholder(s) but " . @literals . " bind(s), so its binds cannot be written in" unless $count == @literals;
    $sql =~ s/\?/shift @literals/ge;
    return $sql;
}

# }}} Temporary tables and views

=pod

=over 4

=item \%db_values = $conn->deflate($table, \%values)

=item \%db_values = $conn->deflate($table, \%values, raw => $bool)

Returns the values in database form, in a new hashref. With C<raw>, when no
value is a reference, it returns C<\%values> itself.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%values - Required: Field values.

=back

=over 4

=item * raw => $bool - Optional: Deflate only the values wrapped in markers.

=back

    my $db_form = $conn->deflate(users => {prefs => {theme => 'dark'}});    # {prefs => '{"theme":"dark"}'}

With C<raw>, only an C<inflated()> marker is deflated:

    use DBIx::QuickORM::Value qw/inflated/;

    # {name => 'Ann', prefs => '{"theme":"dark"}'}
    my $mixed = $conn->deflate(
        users => {
            name  => 'Ann',
            prefs => inflated({theme => 'dark'}),
        },
        raw => 1,
    );

B<NOTES:>

=over 4

=item 1.

With C<raw> and no references among the values, it returns the hashref it was given.

=item 2.

C<binary()> and C<sql()> markers are kept for the SQL.

=item 3.

Croaks for an unknown table or field, before deflating anything.

=back

=back

=cut

sub deflate {
    my $self = shift;
    my ($table, $values, %params) = @_;
    return $self->_deflate($table, $self->_table($table), $values, $params{raw});
}

# deflate() for a caller that already holds the table's record.
sub _deflate {
    my $self = shift;
    my ($table, $t, $values, $raw) = @_;
    my $fields = $t->{fields};
    $self->_check_fields($table, $t, sort keys %$values);

    return $values if $raw && !grep { ref($_) } values %$values;

    return {map { $_ => $self->_deflate_value($table, $_, $fields->{$_}, $values->{$_}, $raw) } keys %$values};
}

=pod

=over 4

=item $conn->release_inherited

In a forked child, lets go of the handle inherited from the parent without
touching the parent's session.

    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        $conn->release_inherited;    # the parent's session stays open
        exit 0;
    }
    waitpid($pid, 0);

B<NOTES:>

=over 4

=item 1.

A connection does this by itself when it is freed or still held at exit. C<< $orm->connection >> does it too.

=item 2.

C<release_inherited()> also clears any async query left pending by the parent.

=item 3.

Calling it in the process that opened the connection does nothing.

=back

=back

=cut

sub release_inherited {
    my $self = shift;
    return if $self->{+PID} == $$;
    $self->{+DIALECT}->release_inherited($self->{+DBH});

    my $busy = delete $self->{+BUSY} or return;
    my $sth  = $busy->{sth};
    delete $PENDING{refaddr($self)};
    @{$sth}{qw/InactiveDestroy RaiseError PrintError PrintWarn HandleError/} = (1, 0, 0, 0, sub { 1 });
    local $@;
    eval { $sth->finish; 1 } or warn $@;    # the socket is released, so finish() reads none of the parent's results
    return;
}

# The read_back entries, and the default read_back list. A final entry (2) ends the search whether or not it applies,
# so no entry may follow it.
my %READ_BACK_ENTRY = (returning => 1, batch => 1, load_txn => 2, load => 2, as_given => 2, key_only => 2);
sub _default_read_back { [qw/returning batch load_txn/] }

# The one check of a read_back value, for the ORM, the DSL and rows too. Returns the error, or undef for a good
# value, so each caller croaks at its own level.
sub _bad_read_back {
    my (undef, $value) = @_;
    my $known = ref($value) eq 'ARRAY' && @$value && !grep { !defined($_) || ref($_) || !$READ_BACK_ENTRY{$_} } @$value;
    return undef if $known && !grep { $READ_BACK_ENTRY{$value->[$_]} == 2 } 0 .. $#$value - 1;
    return "'read_back' must be a non-empty arrayref of 'returning', 'batch', 'load_txn', 'load', 'as_given' and 'key_only'. Nothing may follow 'load_txn', 'load', 'as_given' or 'key_only'";
}

sub _init_settings {
    my $self = shift;
    $self->{+TIME_ZONE} //= 'UTC';
    $self->{+DATETIME_PARSERS} = exists($self->{+DATETIME_PARSERS}) ? $self->_check_datetime_parsers($self->{+DATETIME_PARSERS}) : [];
    $self->{+RETAIN_CACHE} //= 0;
    $self->{+LOOKUP_CLASS} //= 'DBIx::QuickORM::LookupTable::Identity';
    $self->_check_lookup_class($self->{+LOOKUP_CLASS});
    croak "'retain_cache' needs a lookup table that caches, and $self->{+LOOKUP_CLASS} does not" if $self->{+RETAIN_CACHE} && !$self->{+LOOKUP_CLASS}->caches;
    $self->{+ENFORCE_CANON} //= 1;
    $self->{+ISOLATION} = $self->_isolation($self->{+ISOLATION}) if defined $self->{+ISOLATION};
    $self->{+MULTI_STATEMENTS} //= 'auto';
    croak "'multi_statements' must be 1, 0, or 'auto'" unless !ref($self->{+MULTI_STATEMENTS}) && $self->{+MULTI_STATEMENTS} =~ m/^(?:1|0|auto)\z/;
    $self->{+READ_BACK} //= $self->_default_read_back;
    if (my $bad = $self->_bad_read_back($self->{+READ_BACK})) { croak $bad }
    return;
}

sub _batch_error { $_[0]->{+BATCH_ERROR} }

# Turns multi-statements on, for a dialect that reads written rows back with a batch, unless multi_statements is 0.
# Under 'auto', if turning them on fails, the 'batch' entry of read_back does not apply. The error goes in batch_error,
# and the ORM warns with it.
sub _init_batch {
    my $self = shift;
    my ($dialect, $dbh) = @_;

    my $want = $self->{+MULTI_STATEMENTS};
    return unless $want && $dialect->supports_write_read_batch;
    return $self->{+BATCH} = $self->{+MULTI} = 1 if eval { $dialect->enable_multi_statements($dbh); 1 };

    my $err = $@;
    croak "Multi-statements could not be enabled on this connection. DBD::MariaDB 1.23 or later is needed, and some hosts and proxies (such as Vitess and PlanetScale) refuse them. Pass multi_statements => 0 to DBIx::QuickORM->new() to write without them, skipping the 'batch' entry of read_back.\nThe error: $err"
        if $want eq '1';
    $self->{+BATCH_ERROR} = $err;
    return;
}

sub _forget_scans { %SCAN_CACHE = (); return }

sub _scanned_map {
    my $self = shift;
    my ($dialect, $dbh, $key, $rescan) = @_;

    return $SCAN_CACHE{$key}->clone if defined($key) && !$rescan && $SCAN_CACHE{$key};

    my $map = DBIx::QuickORM::Map->new(tables => $dialect->scan($dbh));
    $SCAN_CACHE{$key} = $map->clone if defined $key;
    return $map;
}

sub _error_handler {
    my $self = shift;
    my ($dialect, $txns) = @_;

    return sub {
        my ($msg, $h) = @_;
        my ($native, $state, $errstr) = ($h->err, $h->state, $h->errstr);
        $state = undef unless defined($state) && length($state);

        my $txn = $txns->[-1];
        $txn->{failed} //= $errstr // $msg if $txn;

        die DBIx::QuickORM::Exception::DB->new(
            kind      => $dialect->error_kind($native, $state, $errstr),
            state     => $state,
            native    => $native,
            errstr    => $errstr,
            statement => $h->{Statement},
            message   => $msg,
        );
    };
}

sub _generate_keys {
    my $self = shift;
    my ($t, $values) = @_;

    my $fields = $t->{fields};
    my %generated;
    for my $name ($self->_key_generators($t, $values)) { $generated{$name} = $fields->{$name}->{orm_type}->generate_key_value($fields->{$name}, $self) }
    return \%generated;
}

sub _key_generators {
    my $self = shift;
    my ($t, $values) = @_;

    my @names;
    for my $name (@{$t->{pk} // []}) {
        next if exists $values->{$name};
        my $field = $t->{fields}->{$name};
        my $type  = $field->{orm_type};
        next unless $type && $type->can('generate_key_value');

        my $mode = $field->{generate} // 'prefer_db';
        next if $mode eq 'none' || ($mode eq 'prefer_db' && $field->{db_fills} && $self->{+DIALECT}->supports_returning_insert);
        push @names => $name;
    }

    return @names;
}

sub _row_data {
    my $self = shift;
    my ($data) = @_;
    $data = $data->row_data if blessed($data) && $data->can('row_data');
    confess "Expected row data (a hashref) or a row object, got " . ($data // 'undef') unless ref($data) eq 'HASH';
    return $data;
}

sub _deflate_value {
    my $self = shift;
    my ($table, $name, $field, $value, $raw) = @_;
    my $type = $field ? $field->{orm_type} : undef;

    if (ref($value) && is_marker($value)) {
        my $kind = $value->kind;
        return $value if $kind eq 'binary' || $kind eq 'sql';
        $value = $value->value;
        return $value                                              if $kind eq 'raw' || !defined($value);
        return $self->_qorm_deflate($table, $name, $field, $value) if blessed($value) && $value->can('qorm_deflate');
    }
    elsif (ref($value) && blessed($value) && $value->can('qorm_deflate')) {
        return $self->_qorm_deflate($table, $name, $field, $value);
    }
    elsif ($raw || !defined($value)) {
        return $value;
    }
    elsif ($type && !ref($value)) {
        return $value unless $type->can('is_inflated') && $type->is_inflated($value);
    }

    unless ($type) {
        confess "The field '$name' of '$table' has no type to deflate a reference with. Deflate it yourself and pass raw => 1" if ref $value;
        return $value;
    }

    my $out    = $type->deflate($value, $field, $self);
    my $format = $field->{format};
    return $out unless $format && defined($out) && !ref($out) && ($field->{affinity} // '') ne 'binary';
    return $format->($out);
}

# The object deflates itself, even on a typed field. The type only checks the result, when it can.
sub _qorm_deflate {
    my $self = shift;
    my ($table, $name, $field, $value) = @_;
    my $out  = $value->qorm_deflate(field => $field, connection => $self);
    my $type = $field ? $field->{orm_type} : undef;
    return $out unless defined($out) && $type && $type->can('validate_raw');
    return $out if $type->validate_raw($out, field => $field, connection => $self);
    confess "The value from " . blessed($value) . "->qorm_deflate() does not fit the field '$name' of '$table' (" . ($field->{db_type} // $type) . ")";
}

sub _plain {
    my $self = shift;
    my ($values) = @_;
    return {map { my $v = $values->{$_}; ($_ => is_marker($v) ? $v->value : $v) } keys %$values};
}

sub _value_sql {
    my $self = shift;
    my ($values, @names) = @_;

    my (@places, @binds, $marked);
    for my $name (@names) {
        my $value = $values->{$name};
        $marked = 1 if ref($value) && is_marker($value);
        if (ref($value) && is_sql($value)) {
            push @places => $value->value;
            push @binds  => map { [undef, $self->_deflate_value('', '', undef, $_, 1)] } @{$value->binds};
            next;
        }
        push @places => '?';
        push @binds  => [$name => $value];
    }

    return (\@places, \@binds, $marked);
}

sub _batches {
    my $self = shift;
    my ($values, $names, $budget) = @_;

    my $limit   = $self->{+DIALECT}->bind_limit;
    my $plain   = '(' . join(', ' => ('?') x @$names) . ')';
    my @batches = ([[], [], 0, 0]);
    for my $row (@$values) {
        my ($places, $binds, $marked) = $self->_value_sql($row, @$names);
        my $place = $marked          ? '(' . join(', ' => @$places) . ')' : $plain;
        my $size  = defined($budget) ? $self->_row_bytes($place, $binds)  : 0;
        my $last  = $batches[-1];
        my $full  = @{$last->[1]} + @$binds > $limit || (defined($budget) && $last->[3] + $size > $budget);
        push @batches             => [[], [], 0, 0] if @{$last->[0]} && $full;
        push @{$batches[-1]->[0]} => $place;
        push @{$batches[-1]->[1]} => @$binds;
        $batches[-1]->[2] ||= $marked ? 1 : 0;
        $batches[-1]->[3] += $size;
    }

    return @batches;
}

# A row's estimated size in the statement: its values twice over (escaping), a quote pair and separator each,
# and its SQL.
sub _row_bytes {
    my $self = shift;
    my ($place, $binds) = @_;
    my $size = length($place) + 4 * @$binds;
    for my $bind (@$binds) {
        my $value = $bind->[1];
        $value = $value->value if ref($value) && is_marker($value);
        $size += 2 * length($value) if defined($value) && !ref($value);
    }
    return $size;
}

# Maps each type class to whether deflate_in_queries() on it returns true.
my %DEFLATES_IN_QUERIES;

sub _resolve_binds {
    my $self = shift;
    my ($source, $binds) = @_;

    my $table  = $source->table // '';
    my $fields = $source->field_records;
    return [
        map {
            my ($name, $value) = @$_;
            my $field    = defined($name) ? $fields->{$name}   : undef;
            my $type     = $field         ? $field->{orm_type} : undef;
            my $deflates = $type && ($DEFLATES_IN_QUERIES{$type} //= $type->can('deflate_in_queries') && $type->deflate_in_queries ? 1 : 0);
            my $raw      = $deflates ? 0 : 1;
            [$name, $self->_deflate_value($table, $name // '', $field, $value, $raw)]
        } @{$binds // []}
    ];
}

sub _check_params {
    my $self = shift;
    my ($name, $known, $params) = @_;
    my @unknown = sort grep { !$known->{$_} } keys %$params;
    confess "Unknown argument(s) to $name(): " . join(', ' => @unknown) if @unknown;
}

# The ORM checks the options it passes on to these methods first, so the error reports its caller's line.
my %PARAMS = (insert => \%INSERT_ARGS, insert_many => \%INSERT_MANY_ARGS, update_row => \%UPDATE_ARGS, delete_row => \%DELETE_ARGS, refresh_row => \%REFRESH_ARGS);

sub _unknown_params {
    my $self = shift;
    my ($name, $params) = @_;
    my $known = $PARAMS{$name} or return;
    return sort grep { !$known->{$_} } keys %$params;
}

sub _table {
    my $self = shift;
    my ($table) = @_;
    confess "A table name is required" unless defined($table) && length($table);
    return $self->_map->table_ref($table) // confess "The table '$table' is not in the database map" . $self->_gone_note($table);
}

sub _check_fields {
    my $self = shift;
    my ($table, $t, @fields) = @_;    # $t is the table's record
    my $known = $t->{fields};
    for my $field (@fields) {
        confess "The table '$table' has no field '$field'" unless $known->{$field};
    }
}

sub _pk_values {
    my $self = shift;
    my ($table, $pk, $raw, $t) = @_;    # $t, the table's record, when the caller holds it

    my $values = $self->_map->normalize_pk($table, $pk);    # croaks for a table not in the map
    $t //= $self->_map->table_ref($table);
    my $fields = $t->{pk};
    my $out    = $self->_deflate($table, $t, {map { $fields->[$_] => $values->[$_] } 0 .. $#$fields}, $raw);
    for my $field (@$fields) {
        confess "sql() cannot be used in a primary key (the field '$field')" if is_sql($out->{$field});
    }
    return $out;
}

sub _check_datetime_parsers {
    my $self = shift;
    my ($parsers) = @_;

    croak "'datetime_parsers' must be an arrayref of parsers: classes or objects with parse_datetime(), or code references"
        unless ref($parsers) eq 'ARRAY' && !grep { ref($_) ne 'CODE' && !(blessed($_) ? $_->can('parse_datetime') : defined($_) && !ref($_) && m/^\w+(?:::\w+)*\z/) } @$parsers;

    for my $parser (grep { !ref($_) } @$parsers) {
        next if $parser->can('parse_datetime');
        require DBIx::QuickORM;
        load_class("'datetime_parsers' names the class '$parser', which", $parser);
        croak "'datetime_parsers' names the class '$parser', which has no parse_datetime() method" unless $parser->can('parse_datetime');
    }

    return [@$parsers];
}

sub _check_lookup_class {
    my $self = shift;
    my ($class) = @_;

    my $role = 'DBIx::QuickORM::Role::LookupTable';
    unless ($class->can('new')) {
        require DBIx::QuickORM;
        load_class("The lookup table class '$class'", $class);
    }
    croak "The lookup table class '$class' does not compose $role" unless $class->DOES($role);
    return;
}

sub _enforce_canon {
    my $self = shift;
    my ($table, $data, $flag) = @_;

    my $lookup = $self->lookup;
    $flag //= @{$self->{+TXNS}} ? 1 : $self->{+ENFORCE_CANON};
    return unless $flag;
    my $status = $lookup->canon_status($table, $data) or return;
    confess "The row data for '$table' is no longer canonical: " . $lookup->canon_reason($status) . " Refresh the row (\$row->refresh), update it with cas_update(), which writes only while the database still holds what the row read, or pass enforce_canon => 0";
}

sub _cas_values {
    my $self = shift;
    my ($table, $t, $data, $changes, $params) = @_;

    my $cas = $params->{cas} // [];
    confess "'cas' must be an arrayref of field names" unless ref($cas) eq 'ARRAY';
    my @fields = @$cas;
    push @fields => grep { exists $data->{$_} } keys %$changes if $params->{auto_cas};
    $self->_check_fields($table, $t, @fields);

    for my $field (@fields) {
        confess "The 'cas' field '$field' is not in the row data. Read it first (\$row->field('$field')), or select it with fields()" unless exists $data->{$field};
    }

    return map { $_ => $data->{$_} } @fields;
}

sub _map { $_[0]->{+DB_MAP} }

sub _default_fields    { ($_[0]->{+DEFAULTS}->{$_[1]} // $_[0]->_defaults($_[1]))->[0] }
sub _default_field_set { ($_[0]->{+DEFAULTS}->{$_[1]} // $_[0]->_defaults($_[1]))->[1] }

sub _defaults {
    my $self    = shift;
    my ($table) = @_;
    my $t       = $self->_map->table_ref($table);
    my $list    = $t->{default_fields} // [sort keys %{$t->{fields}}];
    return $self->{+DEFAULTS}->{$table} = [$list, {map { $_ => 1 } @$list}];
}

sub _returning_sql {
    my $self     = shift;
    my ($fields) = @_;
    my $dialect  = $self->{+DIALECT};
    return ' RETURNING ' . join(', ' => map { $dialect->quote_identifier($_) } @$fields);
}

# Returns the SELECT that reads a written row by its primary key, for an entry of %KEY_READ. The WHERE uses
# placeholders for the key, or the condition given (LAST_INSERT_ID() in the batch). An entry with `lock` adds FOR
# UPDATE where the dialect has it.
sub _key_read_sql {
    my $self = shift;
    my ($table, $fields, $how, $where_sql) = @_;
    my $dialect = $self->{+DIALECT};
    $where_sql //= ($self->_where_sql({map { $_ => '' } @{$self->_table($table)->{pk}}}))[0];
    my $sql = 'SELECT ' . join(', ' => map { $dialect->quote_identifier($_) } @$fields) . ' FROM ' . $dialect->quote_identifier($table) . " WHERE $where_sql";
    return $how->{lock} && $dialect->supports_select_for_update ? "$sql FOR UPDATE" : $sql;
}

# The binds of a read by key, in the order of the placeholders from _key_read_sql(). With no key, it returns no binds,
# since the batch reads by LAST_INSERT_ID().
sub _key_binds {
    my $self = shift;
    my ($key) = @_;
    return () unless $key;
    return map { [$_ => $key->{$_}] } sort keys %$key;
}

# The write and the read of its row as one multi-statement batch. In autocommit the batch opens and commits a
# transaction of its own, so the read is locked to the write. It sends no SET TRANSACTION: the server's level is
# enough for a locking read by key of a row the write already locked.
sub _batch_sql {
    my $self = shift;
    my ($write, $read, $open) = @_;
    return $open ? "BEGIN; $write; $read; COMMIT" : "$write; $read";
}

# Runs the write and the read of a statement record from _insert_statement() or update_row() as two statements, for
# 'load' and 'load_txn'. The read binds $key, or the key returned by the write, or the insert id. It runs only when the
# write reports a row and a key is known. With $lock, in autocommit both run in a transaction of their own, opened with
# plain SQL and not tracked as a Txn, so the ORM stores nothing before the COMMIT. If either statement fails, that
# transaction is rolled back. Returns the write's row count, the row read, and the key read by.
sub _run_roundtrip {
    my $self = shift;
    my ($t, $table, $stmt, $binds, $key, $cached, $lock) = @_;

    my ($write, undef, $read, $ret) = @$stmt;
    my $fields  = $t->{fields};
    my $dialect = $self->{+DIALECT};
    my $open    = $lock && !@{$self->{+TXNS}};
    $self->_do($_) for $open ? $dialect->begin_sql : ();

    my ($count, $row);
    my $ok = eval {
        my $sth = $self->_run($fields, $write, $binds, undef, $cached);
        if (@$ret) {    # a row count is not reliable before the fetch on every driver
            my $got = $self->_fetch($fields, $sth)->[0];
            $count = $got && !(grep { !defined $got->{$_} } @$ret) ? 1 : 0;    # a view's RETURNING can give a NULL key
            $key   = {map { $_ => $got->{$_} } @$ret} if $count;
        }
        else {
            $count = $sth->rows;
        }
        if ($count > 0) {
            # Only an insert reaches the insert id. For an update, the read binds the new key, which is already known or
            # comes from RETURNING. If an insert generated no key, this returns no row and no key, because the ORM
            # cannot take the insert back. Under 'load' in autocommit the insert is already committed, and inside a
            # caller's transaction the caller decides. The one exception is 'load_txn' in autocommit, which croaks
            # inside its own transaction and so rolls the insert back.
            my $field = $t->{pk}->[0];
            my $id    = $key ? undef : $dialect->last_insert_id($self->{+DBH}, $table, $field);
            $key //= {$field => $id}                                                                                            if $id;
            confess "insert() into '$table' did not give a value for the primary key '$field', and the database generated none" if !$key && $open;
            $row = $self->_fetch($fields, $self->_run($fields, $read, [$self->_key_binds($key)], undef, 1))->[0]                if $key;
        }
        $self->_do('COMMIT') if $open;
        1;
    };
    return ($count, $row, $key) if $ok;

    my $err = $@;
    $self->_end_batch(undef, $open);
    die $err;
}

# Runs a batch from _batch_sql() for the 'batch' entry. Results are walked by position, since NUM_OF_FIELDS on a
# reused handle can still describe the previous run. Returns the write's row count, the row read, and with $id_of =
# [$table, $field] the key generated by the write. The guard runs first, since its failure sends nothing and needs no
# cleanup. After an error in the batch, the unread results are discarded, so a cached handle keeps no unread COMMIT.
# In the autocommit form a ROLLBACK then closes the batch's own transaction, unknown to DBI and the connection.
sub _run_batch {
    my $self = shift;
    my ($fields, $sql, $binds, $cached, $id_of) = @_;

    $self->_run_guard($sql);
    my $open = !@{$self->{+TXNS}};
    my ($sth, $count, $row, $id);
    my $ok = eval {
        $sth = $self->_run($fields, $sql, $binds, $self->{+DIALECT}->batch_prepare_attrs, $cached);
        $sth->more_results if $open;    # past the BEGIN
        $count = $sth->rows;
        $id    = $self->{+DIALECT}->last_insert_id($self->{+DBH}, @$id_of) if $id_of;
        $sth->more_results;
        $row = $self->_fetch($fields, $sth)->[0];
        $sth->more_results if $open;    # the COMMIT
        1;
    };
    return ($count, $row, $id) if $ok;

    my $err = $@;
    $self->_end_batch($sth, $open);
    die $err;
}

# Cleans up when _run_batch(), _run_roundtrip() or _do_batch() fails after sending its SQL. If cleanup fails, it warns
# only while the connection still works, since a lost connection ends the transaction anyway.
sub _end_batch {
    my $self = shift;
    my ($sth, $open) = @_;

    my $dbh = $self->{+DBH};
    if ($sth) {
        unless (eval { 1 while $sth->more_results; $sth->finish; 1 }) {
            my $err = $@;
            warn "Reading the rest of a failed write's results failed: $err" if $dbh->ping;
        }
    }
    return unless $open;

    # A server that refused the COMMIT may have ended the transaction already, and PostgreSQL then warns that no
    # transaction is in progress. PrintWarn stays off for every ROLLBACK sent here, since a write that failed
    # before the COMMIT leaves the transaction open and any warning from its ROLLBACK tells the user nothing new.
    # Errors still raise.
    local $dbh->{PrintWarn} = 0;
    unless (eval { $self->_do('ROLLBACK'); 1 }) {
        my $err = $@;
        warn "Rolling back after a failed write failed: $err" if $dbh->ping;
    }
    return;
}

# Picks the read_back entry for a write ($values for an insert, $changes for an update): the first that applies in one
# list, the call's, else the table's, else the connection's. Any list skips a 'returning' or 'batch' entry that cannot
# apply. A configured list falls back to 'as_given' at a final entry that cannot apply. For a call's list that is bad,
# given to a void insert, or reaching a 'load_txn', 'load' or 'key_only' that cannot apply, it returns undef and the
# error, so the entry point croaks before the write.
sub _read_back {
    my $self = shift;
    my ($method, $t, $params, $values) = @_;    # $t is the table's record, or its name

    my $list = $params->{read_back};
    my $call = defined $list;
    # both checked when set
    if    (!$call)                                 { $t = $self->_table($t) unless ref $t; $list = $t->{read_back} // $self->{+READ_BACK} }
    elsif (my $bad = $self->_bad_read_back($list)) { return (undef, $bad) }
    elsif ($params->{void})                        { return (undef, "An insert in void context, or with void => 1, returns no row, so it cannot take 'read_back'. Nothing was written") }

    # The batch reads the row back by its key, so it cannot apply to a table with no primary key. It cannot follow a
    # key set with sql() either: LAST_INSERT_ID() ignores it on an insert, and an update's new key is not known.
    my $dialect   = $self->{+DIALECT};
    my $returning = $method eq 'insert' ? $dialect->supports_returning_insert : $dialect->supports_returning_update;
    return 'returning' if $returning && $list->[0] eq 'returning';    # the default list, on most databases
    $t = $self->_table($t) unless ref $t;
    my $pk     = $t->{pk} && @{$t->{pk}} ? $t->{pk} : undef;
    my $sql_pk = $pk      && grep { is_sql($values->{$_}) } @$pk;

    # Nothing to read the row by after the write: an update's new key set with sql() comes only from RETURNING, and so
    # does an insert's, unless the map says the field is AUTO_INCREMENT, whose insert id is trusted.
    my $no_key = !$pk || ($sql_pk && !$returning && ($method ne 'insert' || !$t->{fields}->{$pk->[0]}->{auto_increment}));

    # Without RETURNING, the only source for a key set with sql() on an insert is the insert id, and only an
    # AUTO_INCREMENT field has an insert id. When the map says the field is not AUTO_INCREMENT, the insert is refused
    # whatever the list, unless it is void.
    if ($method eq 'insert' && $sql_pk && !$returning && !$params->{void}) {
        my $fields = $t->{fields};
        my ($field) = grep { is_sql($values->{$_}) && defined($fields->{$_}->{auto_increment}) && !$fields->{$_}->{auto_increment} } @$pk;
        return (undef, "insert() into '$t->{name}' sets the primary key field '$field' with sql(), and the database cannot return the key written: it has no RETURNING for INSERT, and the field is not AUTO_INCREMENT. Nothing was written") if defined $field;
    }

    for my $entry (@$list) {
        if    ($entry eq 'returning') { return $entry if $returning }
        elsif ($entry eq 'batch')     { return $entry if $self->{+BATCH} && $pk && !$sql_pk }
        elsif ($KEY_READ{$entry} ? $no_key : $entry eq 'key_only' && !$pk) {
            return 'as_given' unless $call;    # a configured list falls back quietly, a call's own list is refused
            return (undef, "The read_back entry '$entry' cannot apply to this write to '$t->{name}': the table has no primary key. Nothing was written") unless $pk;
            return (undef, "The read_back entry '$entry' cannot apply to this " . ($method eq 'insert' ? 'insert into' : 'update of') . " '$t->{name}': it sets the primary key with sql(), and the database cannot return the " . ($method eq 'insert' ? 'key written' : 'new key') . ". Nothing was written");
        }
        else { return $entry }
    }
    return 'as_given';
}

# An update set a key field with sql(), and the new key cannot be read back. The row leaves the lookup table, and its
# new row data keeps the other fields without the key. The new row data, the given row data, and the canonical copy
# (when it is another hash) are marked key_lost, so any later attempt to use them will croak. A rollback unmarks the
# old hashes, since the old key is back.
sub _lose_key {
    my $self = shift;
    my ($table, $data, $pk, $changes) = @_;

    my $lookup = $self->lookup;
    my $key    = $self->_plain($pk);
    my $canon  = $lookup->lookup($table, $key);
    $lookup->forget($table, $key);

    my @plain = grep { !is_sql($changes->{$_}) } keys %$changes;
    my %new   = %$data;
    delete @new{keys %$changes};
    %new = (%new, %{$self->_plain({map { $_ => $changes->{$_} } @plain})});
    delete @new{keys %$pk};

    my $debug = $self->{+DEBUG};
    $self->row_states->mark_key_lost($debug ? $debug->caller : undef, \%new, $data, ($canon && $canon != $data ? $canon : ()));
    return \%new;
}

# Returns why the row data cannot be written, or undef. Row data from a rolled-back transaction cannot be written
# until a refresh, and if that transaction inserted it, it is not in the database, so it cannot be fetched or
# inserted either. With $read the reason is given only when the row data cannot be read by its key.
sub _blocked_reason {
    my $self = shift;
    my ($data, $read) = @_;
    if (my $kind = DBIx::QuickORM::RowState->rolled_back($data)) {
        return 'it was inserted in a transaction that rolled back, so it is not in the database. Build a new row to insert it again.' if $kind eq 'inserted';
        return 'it is gone from the database, and its data came from a transaction that rolled back. Build a new row to insert it.'
            if DBIx::QuickORM::RowState->_gone_rolled_back($data);
        return $read ? undef : $self->lookup->canon_reason({cause => 'rolled_back'}) . ' Refresh the row ($row->refresh) before writing it.';
    }
    my $by = DBIx::QuickORM::RowState->key_lost_by($data) or return undef;
    return $self->lookup->canon_reason({cause => 'key_lost', ref($by) ? (by => $by) : ()});
}

# A row that lost its key in a write has no key to write or read by, whatever the enforce_canon setting, and a row
# from a rolled-back transaction must not write. Callers check RowState->blocked() first, so the common write pays one
# lookup and no method call here.
sub _refuse_blocked {
    my $self = shift;
    my ($action, $table, $data, $read) = @_;
    my $reason = $self->_blocked_reason($data, $read) // return;
    confess "Cannot $action the row data for '$table': $reason";
}

sub _read_back_fields {
    my $self = shift;
    my ($table, @names) = @_;
    my $default = $self->_default_fields($table);
    my %seen    = map { $_ => 1 } @$default;
    return [@$default, grep { !$seen{$_}++ } @names];
}

# A field filled by the database after the insert would come back with its value from before the fill (SQLite's
# RETURNING runs before its triggers), so it is left out of the fields read back after an insert, and the row fetches
# it when the field is first read.
sub _insert_read_back_fields {
    my $self    = shift;
    my ($table) = @_;
    my $fields  = $self->_table($table)->{fields};
    return [grep { !$fields->{$_}->{db_fills_after_insert} } @{$self->_read_back_fields(@_)}];
}

sub _where_sql {
    my $self = shift;
    my ($pairs) = @_;

    my (@shape, @binds, $marked);
    for my $field (sort keys %$pairs) {
        my $value = $pairs->{$field};
        confess "sql() cannot be used in a primary key or compare-and-swap value (the field '$field')" if is_sql($value);
        $marked = 1                                                                                    if ref($value) && is_marker($value);
        if (defined $value) {
            push @shape => $field;
            push @binds => [$field => $value];
        }
        else {
            push @shape => "\x01$field";
        }
    }

    my $dialect = $self->{+DIALECT};
    my $sql     = $self->_statement(
        join("\0" => 'where', @shape),
        sub {
            join ' AND ' => map { m/^\x01(.*)\z/s ? $dialect->quote_identifier($1) . ' IS NULL' : $dialect->quote_identifier($_) . ' = ?' } @shape;
        }
    );

    return ($sql, \@binds, $marked);
}

sub _statement {
    my $self = shift;
    my ($shape, $build) = @_;
    return $build->() unless defined $shape;
    return $self->{+STATEMENTS}->{$shape} //= $build->();
}

sub _run {
    my $self = shift;
    my ($fields, $sql, $binds, $attrs, $cached) = @_;

    $self->_run_guard($sql);
    my $dialect = $self->{+DIALECT};

    my (@values, @attrs, @text, %attrs_of);
    for my $bind (@$binds) {
        my ($name, $value) = @$bind;
        my $field = defined($name) ? $fields->{$name} : undef;
        # once per field record
        my $attrs = $field ? ($attrs_of{$field} //= [$dialect->bind_attrs($field)])->[0] : undef;
        if (ref($value) && is_marker($value)) {
            confess "A " . $value->kind . "() marker cannot be bound here" unless $value->kind eq 'binary';
            ($field, $value) = ({affinity => 'binary'}, $value->value);
            $attrs = $dialect->bind_attrs($field);
        }
        push @text   => scalar(@values) unless $field && $field->{affinity} eq 'binary';
        push @values => $value;
        push @attrs  => $attrs;
    }
    $dialect->text_to_db($sql, @values[@text]);

    # 3: a cached statement still active is left alone and a new one prepared.
    my $sth = $cached ? $self->{+DBH}->prepare_cached($sql, $attrs, 3) : $self->{+DBH}->prepare($sql, $attrs);
    $sth->bind_param($_ + 1, $values[$_], $attrs[$_]) for 0 .. $#values;
    $sth->execute;

    return $sth;
}

sub _run_plain {
    my $self = shift;
    my ($sql, $values) = @_;

    $self->_run_guard($sql);
    $self->{+DIALECT}->text_to_db($sql, @$values);
    my $sth = $self->{+DBH}->prepare($sql);
    $sth->execute(@$values);

    return $sth;
}

sub _run_guard {
    my $self = shift;
    my ($sql) = @_;

    $self->_check_idle;
    my $txn = $self->{+TXNS}->[-1] or return;

    # RELEASE SAVEPOINT reaches a failed level only after ROLLBACK TO it: commit_txn() rolls a failed level back first.
    confess "A statement in the transaction opened at " . $txn->opened_at . " failed, so the transaction can only be rolled back. To recover from a failure and go on, run the work that may fail in a nested transaction.\nThe failure: " . $txn->failed . "\n"
        if defined($txn->failed) && $sql !~ m/^(?:ROLLBACK|RELEASE SAVEPOINT)\b/;
}

sub _in_use { @{$_[0]->{+TXNS}} || $_[0]->{+BUSY} ? 1 : 0 }

# Ends the session for disconnect(), reconnect(), or a failed ping. Open transactions are rolled back when the
# handle still works, and always end, marked failed and closed with $why. Temporary tables end with the session.
sub _close {
    my $self = shift;
    my ($why) = @_;

    my $pid = $self->{+PID} or return;
    if ($pid != $$) {
        $self->release_inherited;    # a forked child never touches the parent's session
        $self->{+PID} = 0;
        return;
    }

    my $dbh = $self->{+DBH};
    local $@;
    # A dead handle cannot cancel or roll back, and closing the session discards both anyway.
    if (my $busy = $self->{+BUSY}) {
        unless (eval { $busy->{cancel}->(); 1 }) {
            my $err = $@;
            warn "Cancelling the async query pending on the connection failed: $err" if $dbh->ping;
        }
    }
    delete $self->{+TEMPS};    # the session drops them, so no DROP is sent
    if (my $root = $self->{+TXNS}->[0]) {
        for my $txn (@{$self->{+TXNS}}) {
            $txn->{failed} //= $why;
            $txn->{closed} = $why;
        }
        unless (eval { $self->_do('ROLLBACK'); 1 }) {
            my $err = $@;
            warn "Rolling back the transaction opened at " . $root->opened_at . " failed: $err" if $dbh->ping;
        }
        $self->_abandon($root);
    }
    $self->{+PID} = 0;
    eval { $dbh->disconnect; 1 } or warn "Closing the connection failed: $@";
    return;
}

sub _check_idle {
    my $self = shift;
    confess "An async query is still pending on this connection. Collect its iterator first, with ready(), next(), or all()" if $self->{+BUSY};
}

sub _do { $_[0]->_run({}, $_[1], []) }

# After the first result of caller-written SQL is read, reads the rest where multi-statements are on, so an error in a
# later statement is thrown instead of lost. Rows from a later statement cannot be returned. If a later statement is a
# query, even one that returns no rows, this croaks once every result is read and the handle can run the next statement.
sub _more_results {
    my $self = shift;
    my ($sth, $sql) = @_;
    return unless $self->{+MULTI} && index($sql, ';') >= 0;

    my $rows;
    while ($sth->more_results) { $rows ||= $sth->{NUM_OF_FIELDS} }
    confess "Only the first statement of SQL that holds several may be a query, but a later one is. Every statement ran" if $rows;
    return;
}

# Called when reading the first result of caller-written SQL fails. Later results are read first. If the statement
# returns no result set, as an UPDATE does, this croaks with a message that says so. The driver's error is appended,
# and the trace points at the caller's line. Any other error is rethrown as it is.
sub _fetch_failed {
    my $self = shift;
    my ($sth, $sql, $err) = @_;
    my $rows = eval { $sth->{NUM_OF_FIELDS} };
    eval { 1 while $sth->more_results } if $self->{+MULTI} && index($sql, ';') >= 0;    # so the handle can run again
    die $err if $rows;
    chomp(my $why = "$err");
    confess "The SQL returns no result set to read. With several statements, only the first statement's result is read (the last one's on PostgreSQL), and that statement must be a query. Run SQL that writes with bulk_write() on the connection.\nThe database error: $why";
}

# Runs several statements in one call, and reads every result so the next call is in sync.
sub _do_batch {
    my $self = shift;
    my ($sql) = @_;
    my $sth;
    my $ok = eval {
        $sth = $self->_run({}, $sql, [], $self->{+DIALECT}->batch_prepare_attrs);
        1 while $sth->more_results;
        1;
    };
    return if $ok;

    my $err = $@;
    $self->_end_batch($sth, 0);
    die $err;
}

sub _fetch {
    my $self = shift;
    my ($fields, $sth) = @_;

    my $dialect = $self->{+DIALECT};

    my @names = @{$sth->{NAME}};
    $dialect->text_from_db(@names);

    my @text = $dialect->text_columns($sth, $fields);

    # One fetchall_arrayref() (a single XS call) beats a fetchrow_arrayref() method call per row. Each fetched array is
    # replaced by its row's hash in place. A handle of another class, or with callbacks, is fetched a row at a time
    # through its own methods.
    my $rows;
    if (ref($sth) eq 'DBI::st' && !$sth->{Callbacks}) {
        $rows = $sth->fetchall_arrayref // [];
    }
    else {
        $rows = [];
        while (my $row = $sth->fetchrow_arrayref) { push @$rows => [@$row] }
    }
    if (@text) {
        for my $row (@$rows) {
            $dialect->text_from_db(@{$row}[@text]);
            my %row;
            @row{@names} = @$row;
            $row = \%row;
        }
    }
    else {
        for my $row (@$rows) {
            my %row;
            @row{@names} = @$row;
            $row = \%row;
        }
    }

    return $rows;
}

sub _isolation {
    my $self = shift;
    my ($level) = @_;
    return lc $level if defined($level) && !ref($level) && $ISOLATION{lc $level};
    confess "'isolation' must be one of: " . join(', ' => map { "'$_'" } @ISOLATION);
}

sub _begin {
    my $self = shift;
    my ($caller, $level) = @_;

    my $txns    = $self->{+TXNS};
    my $dialect = $self->{+DIALECT};
    my $name    = 'qorm_txn_' . ++$self->{+TXN_COUNT};
    if (@$txns) {
        confess "The " . $dialect->name . " dialect has no savepoints, so transactions cannot be nested" unless $dialect->supports_savepoints;
        $self->_do("SAVEPOINT $name");
        $self->lookup->push_level;
        $self->row_states->push_level;
    }
    else {
        $level //= $self->{+ISOLATION} // ($dialect->supports_isolation ? 'read committed' : 'server');
        my @sql = $dialect->begin_sql($level eq 'server' ? undef : uc $level);

        # When the multi_statements setting turned multi-statements on (only the MySQL family does),
        # the steps go in one call.
        if (@sql > 1 && $self->{+BATCH}) { $self->_do_batch(join '; ' => @sql) }
        else                             { $self->_do($_) for @sql }
        $self->lookup->begin_root;
        $self->row_states->push_level;
    }

    my $txn = DBIx::QuickORM::Txn->new(connection => $self, name => $name, depth => @$txns + 1, caller => $caller);
    weaken($txns->[@$txns] = $txn);
    return $txn;
}

sub _run_block {
    my $self = shift;
    my ($code, $caller, $list, $level) = @_;

    my $txn = eval { $self->_begin($caller, $level) } or return (0, $@);
    my @out;
    my $ok = eval {
        if   ($list) { @out    = $code->($txn) }
        else         { $out[0] = $code->($txn) }
        if ($self->_is_open($txn)) {
            $self->commit_txn($txn);
        }
        elsif (my $why = $txn->{closed}) {
            croak_at($caller, "The transaction of this txn() block ended before the block returned, since $why. What the block did after that ran outside any transaction");
        }
        1;
    };
    return (1, undef, @out) if $ok;

    my $err = $@;
    if ($self->_is_open($txn) && !eval { $self->_unwind($txn); 1 }) {
        warn "Rolling back the transaction opened at " . $txn->opened_at . " after its block threw an exception failed: $@";
        $self->_abandon($txn);
    }
    return (0, $err);
}

sub _retriable {
    my $self = shift;
    my ($err) = @_;
    return 0 unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
    return $err->retriable ? 1 : 0;
}

sub _is_open {
    my $self  = shift;
    my ($txn) = @_;
    my $open  = $self->{+TXNS}->[$txn->depth - 1];
    return $open && $open == $txn ? 1 : 0;
}

sub _check_open {
    my $self = shift;
    my ($txn, $action) = @_;

    my $where = $txn->opened_at;
    unless ($self->_is_open($txn)) {
        confess "Cannot $action the transaction opened at $where: its connection has been closed" if $txn->{closed};
        confess "Cannot $action the transaction opened at $where: it is already finished";
    }
    # closed in a forked child
    confess "Cannot $action the transaction opened at $where: its connection has been closed"                          unless $self->{+PID};
    confess "Cannot $action the transaction opened at $where from process $$, because process $self->{+PID} opened it" unless $self->{+PID} == $$;
    confess "Cannot $action the transaction opened at $where: a transaction opened inside it is still open"            unless $txn->depth == @{$self->{+TXNS}};
}

sub _unwind {
    my $self = shift;
    my ($txn) = @_;

    # A query left pending inside it cannot be collected any more. On PostgreSQL the cancel aborts the transaction.
    if (my $busy = $self->{+BUSY}) {
        local $@;
        eval { $busy->{cancel}->(); 1 } or warn "Cancelling the async query pending in the transaction opened at " . $txn->opened_at . " failed: $@";
    }

    if ($txn->depth == 1) {
        $self->_do('ROLLBACK');
    }
    else {
        $self->_do('ROLLBACK TO SAVEPOINT ' . $txn->name);
        $self->_do('RELEASE SAVEPOINT ' . $txn->name);
    }

    $self->_drop_levels($txn);
}

# Rolls $txn back. When that fails, as on a lost connection, it still leaves the stack, and the error is returned.
sub _unwind_or_abandon {
    my $self = shift;
    my ($txn) = @_;
    local $@;
    return undef if eval { $self->_unwind($txn); 1 };
    my $err = $@;
    $self->_abandon($txn);
    return $err;
}

sub _drop_levels {
    my $self = shift;
    my ($txn, $unknown) = @_;

    my $txns   = $self->{+TXNS};
    my $lookup = $self->lookup;
    while (@$txns >= $txn->depth) {
        my $level = @$txns;
        pop @$txns;
        $lookup->rollback_level;
        $self->row_states->rollback_level;
        $self->_temps_rolled_back($level, $unknown) if $self->{+TEMPS};
    }
}

sub _abandon {
    my $self = shift;
    my ($txn) = @_;
    $self->_drop_levels($txn, 1);
    $self->lookup->clear_txn_levels;
    $self->row_states->clear_levels;
}

sub _temps_committed {
    my $self    = shift;
    my ($depth) = @_;
    my $temps   = $self->{+TEMPS};
    for my $name (sort keys %$temps) {
        my $entry = $temps->{$name};
        $entry->{created} = $depth - 1 if $entry->{created} == $depth;
        next unless defined($entry->{dropped}) && $entry->{dropped} == $depth;
        if ($depth > 1) {
            $entry->{dropped} = $depth - 1;
            next;
        }
        $self->_drop_quietly($name) unless $self->{+DIALECT}->temp_ddl_transactional;
        $self->_end_temp($name, 'dropped');
    }
}

sub _temps_rolled_back {
    my $self = shift;
    my ($level, $unknown) = @_;
    my $temps = $self->{+TEMPS};
    my $dbs   = $self->{+DIALECT}->temp_ddl_transactional;
    for my $name (sort keys %$temps) {
        my $entry   = $temps->{$name};
        my $created = $entry->{created} >= $level;
        next unless $created || (defined($entry->{dropped}) && $entry->{dropped} >= $level);
        if ($unknown || $created) {
            $self->_drop_quietly($name) if $unknown || !$dbs;
            $self->_end_temp($name, $unknown ? 'outcome unknown' : 'rolled back');
            next;
        }
        $self->{+DB_MAP}->add_table($name, delete $entry->{record});
        $entry->{dropped} = undef;
    }
}

sub _create_statement {
    my $self = shift;
    my ($statement) = @_;
    my ($source, $sql, $binds) = ref($statement) ? @$statement : (undef, $statement, []);
    my $sth = $source ? $self->_run($source->field_records, $sql, $self->_resolve_binds($source, $binds)) : $self->_do($sql);
    $self->_more_results($sth, $sql);
    return;
}

sub _end_temp {
    my $self = shift;
    my ($name, $reason) = @_;
    delete $self->{+TEMPS}->{$name};
    $self->{+DB_MAP}->remove_table($name);
    $self->{+GONE_TEMPS}->{$name} = $reason;
    $self->{+LOOKUP}->remove_table($name) if $self->{+LOOKUP};
    delete $self->{+FIND_KEYS}->{$name}   if $self->{+FIND_KEYS};
    delete $self->{+DEFAULTS}->{$name}    if $self->{+DEFAULTS};
    my $statements = $self->{+STATEMENTS} // {};
    delete @{$statements}{grep { (split /\0/ => $_, 3)[1] eq $name } keys %$statements};
    $self->_forget_prepared($name);
    return;
}

# A new table or view under the same name can change a column's type, and PostgreSQL refuses a statement prepared
# against the old one ("cached plan must not change result type"). So this deletes DBI's cached statements that name
# it. The match is by word, so a column or alias of the same name drops a statement too, which only costs a new prepare.
sub _forget_prepared {
    my $self   = shift;
    my ($name) = @_;
    my $dbh    = $self->{+DBH}      or return;
    my $kids   = $dbh->{CachedKids} or return;
    my $word   = qr/(?<![\w\$])\Q$name\E(?![\w\$])/;
    delete @{$kids}{grep { m/$word/ } keys %$kids};
    return;
}

sub _gone_note {
    my $self   = shift;
    my ($name) = @_;
    my $reason = $self->{+GONE_TEMPS} && $self->{+GONE_TEMPS}->{$name} or return '';
    return " (it was a temporary table or view, which ended: $reason)";
}

sub _drop_quietly {
    my $self   = shift;
    my ($name) = @_;
    my $entry  = $self->{+TEMPS}->{$name} or return;
    local $@;
    eval { $self->_do($_) for @{$entry->{drop}}; 1 } or warn "Dropping the temporary $entry->{kind} '$name' failed: $@";
}

sub DESTROY {
    my $self = shift;
    return if !$self->{+PID} || $self->{+PID} == $$;

    # By now DBI has torn its handles down. Any still alive at exit were released before that.
    return if ${^GLOBAL_PHASE} eq 'DESTRUCT';

    $self->release_inherited;
}

# A child that exits with the parent's async query still pending would otherwise free the handle and the
# statement in any order during global destruction. DBD::Pg 3.21.2, freeing the statement after its handle,
# reads freed memory (https://github.com/bucardo/dbdpg/issues/218) and can wait on the query, taking the
# parent's result off the shared socket.
END {
    local ($?, $@, $!);
    $_->release_inherited for grep { $_ } values %PENDING;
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
