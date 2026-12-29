package DBIx::QuickORM::Connection;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/carp croak confess/;
use Scalar::Util qw/blessed refaddr weaken/;
use List::Util qw/first/;

use DBIx::QuickORM::Dialect();
use DBIx::QuickORM::Exception::DB();
use DBIx::QuickORM::LookupTable::Identity();
use DBIx::QuickORM::RowState();
use DBIx::QuickORM::Map();
use DBIx::QuickORM::Txn();
use DBIx::QuickORM::Util qw/croak_at is_marker is_sql load_class rethrow_at/;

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
    +given_dialect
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
    +scan_from
    +scan_key
    +temps
    +gone_temps
    +row_states
    <lookup_class
    <read_back
    +uuid_upper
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

Optional. The isolation level used to open a root transaction, and the
session's level for statements outside one: one of the dialect's
C<isolation_levels()> in any case, such as C<read committed>, or C<server>.
The default is C<read committed> when the dialect supports isolation levels,
and the server's own default otherwise. C<server> leaves the session's level
alone. Croaks on connecting for a level the dialect does not have.

=head2 read_back => $mode

Optional. Controls how a row gets updated data after a write, for tables that
do not set their own mode. The default is C<'compat'>. See L<DBIx::QuickORM::Manual::ReadBack>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $dbh = $conn->dbh

Returns the DBI database handle wrapped by the connection.

B<NOTES:>

=over 4

=item 1.

The ORM does not track changes made through the handle directly, such as changed rows, session settings, or a transaction opened with C<BEGIN>. You may use it, but if the ORM then misbehaves, that is your responsibility.

=back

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

=item $mode = $conn->read_back

Returns the C<read_back> mode used for tables that do not set one, C<'compat'> by default. See L<DBIx::QuickORM::Manual::ReadBack>.

=item $level = $conn->isolation

Returns the isolation level used to open a root transaction and set for the session, as a lowercase string, or undef if it was not set.

B<NOTES:>

=over 4

=item 1.

The default level for a root transaction is C<read committed> when C<supports_isolation()> on the dialect is true. Otherwise the server's own default is used.

=back

=item $debug = $conn->debug

Returns the L<DBIx::QuickORM::Debug> object given to C<new()>, or undef if it was not given.

=item $dialect = $conn->dialect

Returns the L<DBIx::QuickORM::Dialect> object used by the connection. Each
connection builds its own.

=item $ns = $conn->namespace

Returns the name of the current schema or database of the handle as a string.

=item $pid = $conn->pid

Returns the ID of the process that opened the connection. It returns 0 after the connection is closed by C<disconnect()> or C<reconnect()> on the ORM, or by a failed ping. On a dialect that composes L<DBIx::QuickORM::Role::Dialect::DriverTransactions>, a failed rollback closes it too. The shipped ones are Oracle, SQL Server, Firebird, Exasol, and Generic.

=item \@txns = $conn->txns

Returns an arrayref of the open L<DBIx::QuickORM::Txn> objects, outermost first, held as weak references.

=back

=cut

sub init {
    my $self = shift;

    my $dbh = $self->{+DBH};
    if (my $why = $self->_dbh_problem($dbh)) { croak $why }

    $self->_init_settings;

    $dbh->{PrintError}          = 0;
    $dbh->{AutoInactiveDestroy} = 1;

    # The dialect is built afresh from the caller's own arguments, so a new connection never inherits another's state.
    my $given   = $self->{+GIVEN_DIALECT} = $self->{+DIALECT};
    my $dialect = $self->{+DIALECT}       = DBIx::QuickORM::Dialect->for_dbh($dbh, $given);
    if (my $why = $dialect->unsupported) { croak $why }
    $self->{+UUID_UPPER} = $dialect->uuid_case eq 'upper' ? 1 : 0;
    $dbh->{HandleError} = $self->_error_handler($dialect, $self->{+TXNS} = []);
    $self->_init_session($dialect, $dbh);

    my $map = $self->{+DB_MAP};
    my ($ns, $key) = $map ? ($dialect->namespace($dbh)) : $dialect->_namespace_and_scan_key($dbh);
    croak "The connection has no current schema or database. Select one in the DSN" unless defined $ns;
    $self->{+NAMESPACE} = $ns;

    my $rescan = delete $self->{+RESCAN};
    my $from   = delete $self->{+SCAN_FROM};
    $self->{+DB_MAP} = $map ? $map->shallow_copy : $self->_scanned_map($dialect, $dbh, $key, $rescan, $from);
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

sub _given_dialect { $_[0]->{+GIVEN_DIALECT} }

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

=item $data = $conn->insert($table, \%fields, raw => $bool, read_back => $mode, void => $bool)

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

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=item * void => $bool - Optional: When true, C<insert()> returns nothing, and the row is not read back or cached, whatever C<read_back> says.

=back

    my $ann = $conn->insert(users => {name => 'Ann'});    # every field, the generated id included

    my $bo = $conn->insert(
        users => {
            name  => 'Bo',
            prefs => '{"theme":"dark"}',
        },
        raw => 1,
    );

    my $cy = $conn->insert(users => {name => 'Cy'}, read_back => 'off');    # {id => $new_id, name => 'Cy'}

    $conn->insert(users => {name => 'Di'}, void => 1);

B<NOTES:>

=over 4

=item 1.

For a table without a primary key, it returns the row without storing it.

=item 2.

C<insert()> on the ORM passes the C<void> option when it is called in void context.

=item 3.

It returns undef when no field can be read back, as when a SQLite trigger numbers the only field of a keyless table.

=back

=back

=cut

my %INSERT_ARGS = map { $_ => 1 } qw/raw void read_back/;

sub insert {
    my $self = shift;
    my ($table, $fields, %params) = @_;

    my $how = delete $params{_read_back_how};    # decided by the ORM already, for a write that goes through it
    $self->_check_params(insert => \%INSERT_ARGS, \%params);
    my $t = $self->_table($table);
    if (my $dead = DBIx::QuickORM::RowState->insert_refused($fields)) { croak "Cannot insert a row: " . $self->_blocked_reason($dead) }
    my $values = $self->_row_data($fields);
    confess "insert() into '$table' needs at least one field" unless %$values;
    my $generated = $self->_generate_keys($t, $values);
    $values = {%{$self->deflate($table, $values, raw => $params{raw})}, %{$self->deflate($table, $generated)}};
    my @names = sort keys %$values;

    $how //= $self->_read_back_how(insert => $t, \%params, [$fields]);
    my $pk       = $t->{pk} && @{$t->{pk}} ? $t->{pk} : undef;
    my $given_pk = $pk      && !grep { !defined($values->{$_}) || is_sql($values->{$_}) } @$pk;

    my ($plan, $binds, $cached) = $self->_insert_plan($t, $table, $values, \@names, $how, $given_pk);
    if ($how eq 'void') {
        $self->execute($t->{fields}, $plan->{write}, $binds, undef, $cached);
        return;
    }
    # The read-back needs a key to find the row after the write: the key given, or else the key generated by the write.
    # Under 'returning' the row comes back with the write, so the given key is needed only when no row comes back.
    my $key = $given_pk && $how ne 'returning' ? {map { $_ => $values->{$_} } @$pk} : undef;
    my ($count, $data, $got) = $self->_run_write($plan, $binds, $key, $cached);

    # the ORM generated some or all of the key, so the key is new
    my $mine = $pk && grep { exists $generated->{$_} } @$pk;
    unless ($count) {
        $got //= {map { $_ => $values->{$_} } @$pk} if $given_pk;
        return $self->_insert_unsure($t, $table, $values, \@names, $got, $data, $mine);
    }
    if (!$data && $plan->{read}) {
        return $got ? $self->_insert_gone($t, $table, $values, \@names, $got) : $self->_insert_lost_key($table, $values, \@names);
    }
    elsif (!$data && $pk) {
        # No row came back, so the write had no RETURNING. The key is the one given, or else the insert id. When the
        # database can give neither, as for a key set with sql(), the row loses its key.
        return $self->_insert_lost_key($table, $values, \@names) unless $got;
        $data = $given_pk ? $self->_plain($got) : $got;
    }
    if ($plan->{given} && @{$plan->{given}}) {
        # Under 'as_given', the plan lists the given fields that go into the row data. Without a marker among the
        # values the plan is cached and the values are plain already.
        my %row = map { $_ => $values->{$_} } @{$plan->{given}};
        %row              = %{$self->_plain(\%row)} unless $cached;
        @row{keys %$data} = values %$data if $data;                   # a returned key replaces the given value
        $data             = \%row;
    }

    my $out = $pk ? $self->lookup->store($table, $data) : $data;
    $self->row_states->mark_inserted($out);
    return $out;
}

# The key written is not known, since the database could not return it. The row keeps the plain values given, except a
# NULL that the identity trigger replaced with a number (SQLite). It stays out of the lookup table, and is marked
# key_lost, so any later attempt to use it will croak. The row is also recorded as inserted, so a rollback marks it
# rolled_back.
sub _insert_lost_key {
    my $self = shift;
    my ($table, $values, $names) = @_;
    my $fields = $self->_table($table)->{fields};
    my @known  = grep { !is_sql($values->{$_}) && (defined $values->{$_} || !$fields->{$_}->{db_fills_after_insert}) } @$names;
    my $new    = $self->_plain({map { $_ => $values->{$_} } @known});
    my $debug  = $self->{+DEBUG};
    my $states = $self->row_states;
    $states->mark_inserted($new);
    $states->mark_key_lost($debug ? $debug->caller : undef, $new);
    return $new;
}

# Returns the plan of the insert, its binds, and whether the plan is cached. The plan is built once per shape. With a
# marker among the values there is no shape, so it is built on every call.
sub _insert_plan {
    my $self = shift;
    my ($t, $table, $values, $names, $how, $given_pk) = @_;

    my ($places, $binds, $marked) = $self->_value_sql($values, @$names);

    my $shape = $marked ? undef : join("\0" => 'insert', $table, @$names, "\x01$how", $given_pk ? 'k' : '');

    # The cache is checked first, so no spec is built when the plan is already cached.
    my $cached = defined($shape) ? $self->{+STATEMENTS}->{$shape} : undef;
    my $plan   = $cached // $self->_write_plan($shape, $how, $self->_insert_spec($t, $table, $values, $names, $places, $how, $given_pk));
    return ($plan, $binds, defined $shape);
}

# Returns the spec of an insert, for _write_plan(). When the insert gives no key, the spec names the key fields to read
# from RETURNING, and the field whose insert id is the key. Under 'as_given' the row data keeps the values given, except
# values set with sql() and a field that a SQLite trigger numbers after the insert.
sub _insert_spec {
    my $self = shift;
    my ($t, $table, $values, $names, $places, $how, $given_pk) = @_;
    my $dialect = $self->{+DIALECT};
    my $pk      = !$given_pk && $t->{pk} && @{$t->{pk}} ? $t->{pk} : [];
    my $fields  = $t->{fields};
    my $given   = [grep { !is_sql($values->{$_}) && !$fields->{$_}->{db_fills_after_insert} } @$names];
    return {
        op       => 'insert',
        t        => $t,
        table    => $table,
        head     => 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @$names) . ')',
        tail     => ' VALUES (' . join(', ' => @$places) . ')',
        back     => $how eq 'returning' || $how eq 'load_txn' ? $self->_insert_read_back_fields($table, @$names) : undef,
        ret_key  => $pk,
        id_field => @$pk == 1 && !is_sql($values->{$pk->[0]}) ? $pk->[0] : undef,
        given    => $given,
    };
}

# Builds the plan of a write from its spec, and caches it under $shape when there is one. The spec holds the write as
# head and tail, since some databases put RETURNING between them. In the plan, ret lists the generated key fields the
# returned row must hold. A view's INSTEAD OF trigger can return NULL for one (SQLite), and the write then counts as
# reporting no row. id_of is the table and field whose insert id is the key. given lists the fields whose given values
# go into the row data under 'as_given'.
sub _write_plan {
    my $self = shift;
    my ($shape, $how, $spec) = @_;

    my ($op, $t, $table, $head, $tail, $back) = @{$spec}{qw/op t table head tail back/};
    my $dialect = $self->{+DIALECT};
    my $upsert  = $op eq 'upsert';
    my $ret_key = $spec->{ret_key} // [];
    my $plan    = {op => $op, t => $t};

    if ($how eq 'void') {
        $plan->{write} = "$head$tail";
    }
    else {
        # 'returning' has no field to read back on a keyless table whose only field a trigger fills after the insert
        my $want = $how eq 'returning' ? $back : @$ret_key && $self->_supports_returning($op => $t) ? $ret_key : [];
        my $id   = @$want ? undef : $spec->{id_field};

        $plan->{fetch} = @$want          ? 1        : 0;
        $plan->{ret}   = $op eq 'insert' ? $ret_key : [];
        $plan->{id_of} = [$table, $id]                                                           if defined $id;
        $plan->{given} = $spec->{given}                                                          if $how eq 'as_given';
        $plan->{txn}   = 1                                                                       if $how eq 'load_txn';
        $plan->{read}  = $self->_key_select_sql($table, $back, {lock => 1}, $spec->{read_where}) if $upsert || $plan->{txn};
        # The dialect may add SQL to a write with no RETURNING, so that write_count() and last_insert_id() can read the
        # count and the key. An upsert reads its row back whatever the count, so its write is sent as it is.
        $plan->{write} =
              @$want  ? $dialect->returning_write_sql(($upsert ? 'insert' : $op), $head, $tail, $want)
            : $upsert ? "$head$tail"
            :           $dialect->counted_write_sql($t, "$head$tail", $id);
    }

    $self->{+STATEMENTS}->{$shape} = $plan if defined $shape;
    return $plan;
}

# Runs the plan of a write. Returns the count of rows written, the row that came back, if any, and the key it was read
# by or written under. Under 'load_txn' in autocommit, the write and the read run in a transaction opened by
# begin_root() and not tracked as a Txn, so nothing is stored before the COMMIT. An error rolls it back.
sub _run_write {
    my $self = shift;
    my ($plan) = @_;
    return $self->_write_and_read(@_) unless $plan->{txn} && !@{$self->{+TXNS}};

    my $dialect = $self->{+DIALECT};
    $dialect->begin_root($self);
    my @out;
    return @out if eval { @out = $self->_write_and_read(@_, 1); $dialect->commit_root($self); 1 };
    my $err = $@;
    $self->_abort_write;
    die $err;
}

sub _write_and_read {
    my $self = shift;
    my ($plan, $binds, $key, $cached, $own_txn) = @_;

    my ($op, $t, $read) = @{$plan}{qw/op t read/};
    my $dialect = $self->{+DIALECT};
    my $fields  = $t->{fields};
    my $sth     = $self->execute($fields, $plan->{write}, $binds, undef, $cached);

    my ($row, $count);
    if ($plan->{fetch}) {
        $row   = $self->_fetch_rows($fields, $sth)->[0];
        $row   = undef if $row && grep { !defined $row->{$_} } @{$plan->{ret}};
        $count = $row ? 1 : 0;
    }
    else { $count = $dialect->write_count($sth, $t) }

    unless ($count) {
        # When nothing was written, only an insert's handle is finished. The dialect's write_count() may leave a result
        # of counted_write_sql() unread, which the next run of the cached handle would read. DBD::DuckDB 0.16 destroys
        # the prepared statement in finish(), so an update's cached handle could not run again
        # (giterlizzi/perl-DBD-DuckDB#62).
        $sth->finish if $op eq 'insert';
        return ($count, undef, $key) unless $op eq 'upsert';
    }
    return ($count, $row, $key) if $row && !$plan->{txn};

    # The key is the one given, or the one the write returned, or the insert id. DBD::MariaDB gives 0 when the insert
    # generated no key. AUTO_INCREMENT never generates 0, so 0 means no key.
    $key = $row if $row;
    if (my $id_of = $plan->{id_of}) {
        my $id = $dialect->last_insert_id($self->{+DBH}, @$id_of, $sth, $t);
        $key = {$id_of->[1] => $id} if $id;
    }
    return ($count, undef, $key) unless $read;

    # In a transaction of its own, an insert that left no key is taken back. Inside the caller's transaction, the
    # caller decides.
    unless ($key) {
        confess "insert() into '$t->{name}' did not give a value for the primary key '$plan->{id_of}->[1]', and the database generated none" if $own_txn;
        return ($count);
    }
    return ($count, $self->_fetch_rows($fields, $self->execute($fields, $read, [$self->_key_binds($key)], undef, 1))->[0], $key);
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
    if (!$key && $pk && @$pk == 1 && !exists $values->{$pk->[0]}) {
        my ($sql, @values) = $self->{+DIALECT}->insert_id_after_no_row_sql($table, $pk->[0]);
        my ($id) = $sql ? $self->execute(undef, $sql, [map { [undef, $_] } @values])->fetchrow_array : ();
        $key = $drawn = {$pk->[0] => $id} if defined $id;
    }
    return $self->_insert_lost_key($table, $values, $names) unless $key;

    my $fields = $t->{fields};
    my $back   = $self->_insert_read_back_fields($table, @$names);
    $row //= $self->_fetch_rows($fields, $self->execute($fields, $self->_key_select_sql($table, $back, {lock => 0}), [$self->_key_binds($key)], undef, 1))->[0];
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

=item $data = $conn->upsert($table, \%fields)

=item $data = $conn->upsert($table, \%fields, %opts)

Writes a row by a unique key. If no row has the C<by> values, it inserts the
row. Otherwise it updates the stored row. Returns the row data of the stored
row, which is now the entry in the lookup table, unless the read-back found
no row (see NOTES).

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%fields - Required: The values to insert, including every C<by> field.

=back

=over 4

=item * by => \@fields - Optional: The fields of the primary key or of one unique key, in any order. The default is the primary key.

=item * update => \@fields | \%values | [] - Optional: The fields to change when a row with the C<by> values already exists. An arrayref of field names changes those fields to their values in C<\%fields>. A hashref sets fields to its values, which may be C<sql()>. C<[]> changes nothing. The default is every field in C<\%fields> except the C<by> fields and the primary key.

=item * raw => $bool - Optional: When true, the values are in database form already and are not deflated, except values wrapped in C<inflated()> and objects with C<qorm_deflate()>. This covers the values of a hashref C<update> too.

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=item * void => $bool - Optional: Return nothing. The row is still read back, unless the C<update> option sets a primary key field with C<sql()>.

=item * retry => $count - Optional: Sends the C<INSERT> again, up to C<$count> more times, when a conflict changes nothing and the row is then not found when read back. Another session may have deleted it, or a trigger may have skipped the insert. On MySQL, Percona and MariaDB, the statement always locks the stored row, so C<retry> never applies there. The default is 0. For more details see L<DBIx::QuickORM/upsert>.

=back

    my $ann = $conn->upsert(users => {email => 'ann@example.com', name => 'Ann'}, by => ['email']);

    # the same email, so this updates the name of the row above
    my $new = $conn->upsert(users => {email => 'ann@example.com', name => 'Ann B'}, by => ['email']);

B<NOTES:>

=over 4

=item 1.

Croaks before writing in these cases:

=over 4

=item * No fields are given.

=item * The C<by> fields are not the primary key or a unique key.

=item * A C<by> value is missing, undef, or C<sql()>.

=item * The C<update> option includes a C<by> field, or is an empty hashref.

=item * An arrayref C<update> names a field missing from C<\%fields>.

=item * The C<update> option sets a primary key field with C<sql()>, without C<< void => 1 >>.

=item * The C<retry> option is not a whole number of 0 or more.

=back

=item 2.

C<upsert()> reads the stored row back, using the C<by> values to find it, except as item 5 says.

=item 3.

Nothing reports whether the row was inserted or updated.

=item 4.

For a table without a primary key, the returned row data is not added to the lookup table.

=item 5.

With C<< void => 1 >>, the C<update> option may set a primary key field with C<sql()>. The row is then not read back, and the lookup table forgets the table's rows.

=item 6.

If the row was written but the read-back finds no row by the C<by> values, the row data comes back marked deleted and is kept out of the lookup table. It holds the values given. After the composed update of a table with no primary key, it holds the stored row with the changes.

=back

=back

=cut

my %UPSERT_ARGS = map { $_ => 1 } qw/by update raw read_back void retry/;

sub upsert {
    my $self = shift;
    my ($table, $fields, %params) = @_;

    my $how = delete $params{_read_back_how};    # decided by the ORM already, for a write that goes through it
    $self->_check_params(upsert => \%UPSERT_ARGS, \%params);
    my $retry = $params{retry} // 0;
    confess "'retry' must be a count of retries" unless $retry =~ m/^[0-9]+\z/;
    my $t = $self->_table($table);
    if (my $dead = DBIx::QuickORM::RowState->insert_refused($fields)) { croak "Cannot upsert a row: " . $self->_blocked_reason($dead) }
    my $given = $self->_row_data($fields);
    confess "upsert() into '$table' needs at least one field" unless %$given;

    my $u = $self->_upsert_plan('upsert', $table, $t, $given, \%params);
    $u->{how}   = $how // $self->_read_back_how(upsert => $t, \%params);
    $u->{retry} = $retry;

    my ($row, $stored) = $self->_upsert_native_ok($u) ? $self->_upsert_native($u) : $self->_upsert_composed($u);
    if ($u->{blind}) {
        $self->lookup->forget($table);    # the row is not read back, so no entry can be trusted
        return;
    }
    $row = $self->_upsert_store($u, $row, $stored);
    return if $params{void};
    return $row;
}

# Checks the options of an upsert and the values of its row, and returns the plan shared by the native and composed paths: the table, the
# deflated values and their names, the sorted 'by' fields and their values, the update set, and the fields read back.
sub _upsert_plan {
    my $self = shift;
    my ($name, $table, $t, $given, $params) = @_;

    my $by      = $self->_upsert_by($name, $table, $t, $params->{by});
    my @missing = grep { !exists $given->{$_} } @$by;
    confess "$name() into '$table' writes by (" . join(', ' => @missing) . "), which the fields do not give" if @missing;

    my $generated = $self->_generate_keys($t, $given);
    my $values    = {%{$self->_deflate($table, $t, $given, $params->{raw})}, %{$self->_deflate($table, $t, $generated)}};
    my @bad       = grep { !defined($values->{$_}) || is_sql($values->{$_}) } @$by;
    confess "$name() into '$table' needs a defined value that is not sql() for each 'by' field: (" . join(', ' => @bad) . ")" if @bad;

    my $updates = $self->_upsert_updates($name, $table, $t, $params->{update}, $given, $by, $params->{raw});
    my %pk      = map { $_ => 1 } @{$t->{pk} // []};
    my $blind;
    for my $update (grep { $pk{$_->[0]} } @$updates) {
        my $value = $update->[1] ? $values->{$update->[0]} : $update->[2];
        next unless is_sql($value);
        $blind = 1;
        next if $params->{void} || $params->{count};
        my $where = $name eq 'upsert_many' ? 'with count, with void => 1, or in void context' : 'in void context or with void => 1';
        confess "$name() into '$table' can set the primary key field '$update->[0]' with sql() on a conflict only $where, since the row is not read back then";
    }

    # The fields read back keep the 'by' fields, even one that a SQLite trigger numbers after the insert. The upsert
    # gives each a value, which the trigger leaves alone, and it finds the row by them, so they always hold the given
    # values. upsert_many() matches the returned rows by them. The list is then never empty, so the upsert never sends
    # a bare RETURNING or SELECT.
    my @names = sort keys %$values;
    my %by    = map { $_ => 1 } @$by;
    my %u     = (
        t         => $t,
        table     => $table,
        values    => $values,
        names     => \@names,
        generated => $generated,
        by        => $by,
        key       => {map { $_ => $values->{$_} } @$by},
        updates   => $updates,
        pk_update => (grep { $pk{$_->[0]} } @$updates) ? 1 : 0,
        blind     => $blind,
        back      => [grep { $by{$_} || !$t->{fields}->{$_}->{db_fills_after_insert} } @{$self->_read_back_fields($table, @names, map { $_->[0] } @$updates)}],
    );
    @u{qw/set set_binds marked/} = $self->_upsert_set_sql($updates);
    return \%u;
}

# Returns the 'by' fields, sorted. They must be the primary key or one unique key of the table, in any order.
sub _upsert_by {
    my $self = shift;
    my ($name, $table, $t, $by) = @_;

    my $pk = $t->{pk} && @{$t->{pk}} ? $t->{pk} : undef;
    $by //= $pk // confess "$name() into '$table' needs 'by': the table has no primary key";
    confess "'by' must be a non-empty arrayref of field names" unless ref($by) eq 'ARRAY' && @$by && !grep { !defined($_) || ref($_) } @$by;

    my $want = join "\0" => sort @$by;
    my @keys = (($pk ? ($pk) : ()), @{$t->{unique} // []});
    return [sort @$by] if grep { join("\0" => sort @$_) eq $want } @keys;

    my $known = @keys ? join(', ' => map { '(' . join(', ' => @$_) . ')' } @keys) : 'none';
    confess "$name() into '$table' needs 'by' to be the primary key or a unique key, and (" . join(', ' => @$by) . ") is neither. The table's keys: $known";
}

# Returns the update set as [$field, 1] for a field set to the value proposed by the insert, or [$field, 0, $value]
# for a field set to a value of its own, sorted by field.
sub _upsert_updates {
    my $self = shift;
    my ($name, $table, $t, $update, $given, $by, $raw) = @_;

    my %by = map { $_ => 1 } @$by;
    unless (defined $update) {
        my %skip = (%by, map { $_ => 1 } @{$t->{pk} // []});
        return [map { [$_, 1] } sort grep { !$skip{$_} } keys %$given];
    }

    my @names;
    if (ref($update) eq 'ARRAY') {
        confess "'update' must be an arrayref of field names or a hashref of field names to values" if grep { !defined($_) || ref($_) } @$update;
        my %seen;
        @names = sort grep { !$seen{$_}++ } @$update;
        my @missing = grep { !exists $given->{$_} } @names;
        confess "$name() into '$table' updates (" . join(', ' => @missing) . "), which the fields do not give" if @missing;
    }
    elsif (ref($update) eq 'HASH') {
        confess "'update' must not be an empty hashref. Pass [] for an upsert that changes nothing on a conflict" unless %$update;
        @names = sort keys %$update;
    }
    else {
        confess "'update' must be an arrayref of field names or a hashref of field names to values";
    }

    my @by = grep { $by{$_} } @names;
    confess "$name() into '$table' reads the row back by its 'by' values, so 'update' cannot change the 'by' field(s): " . join(', ' => @by) if @by;
    return [map { [$_, 1] } @names]                                                                                                          if ref($update) eq 'ARRAY';

    my $values = $self->_deflate($table, $t, $update, $raw);
    return [map { [$_, 0, $values->{$_}] } @names];
}

# Returns the update set as [$field, $sql] pairs for upsert_sql(), their binds, and true when a value is a marker.
sub _upsert_set_sql {
    my $self = shift;
    my ($updates) = @_;

    my $dialect = $self->{+DIALECT};
    my (@pairs, @binds, $marked);
    for my $update (@$updates) {
        my ($field, $proposed, $value) = @$update;
        if ($proposed) {
            push @pairs => [$field, $dialect->upsert_value_sql($field)];
            next;
        }
        my ($places, $binds, $mark) = $self->_value_sql({$field => $value}, $field);
        push @pairs => [$field, $places->[0]];
        push @binds => @$binds;
        $marked ||= $mark;
    }

    return (\@pairs, \@binds, $marked);
}

# True when the dialect can write this row in one statement.
sub _upsert_native_ok {
    my $self = shift;
    my ($u)  = @_;
    my %row  = map { $_ => $u->{$_} } qw/by values generated/;
    return $self->{+DIALECT}->supports_upsert($u->{t}, $self->_map, $u->{set}, \%row);
}

# Returns the SELECT that reads the row by its 'by' values, with the dialect's lock (lock_select_sql()). On the MySQL
# family at REPEATABLE READ, a plain SELECT reads the transaction's snapshot, which can lack a row that another session
# inserted and the upsert left unchanged. With lock => 0 there is no lock.
sub _upsert_read_sql {
    my $self = shift;
    my ($u, %opts) = @_;
    my ($where) = $self->_where_sql($u->{key});
    return $self->_key_select_sql($u->{table}, $u->{back}, {lock => $opts{lock} // 1}, $where);
}

sub _upsert_read {
    my $self = shift;
    my ($u, $sql) = @_;
    my $fields = $u->{t}->{fields};
    return $self->_fetch_rows($fields, $self->execute($fields, $sql, [$self->_key_binds($u->{key})], undef, 1))->[0];
}

# Sends one INSERT with the dialect's conflict clause, then reads the row back by its 'by' values. Under 'returning'
# the row comes back with the write, or from a SELECT when the statement skipped the row. Under 'load_txn' the row is
# read after the write, even when the write reports no row, as MySQL does for an unchanged row.
# When the update sets the primary key with sql(), the INSERT is sent alone and nothing is read back.
sub _upsert_native {
    my $self = shift;
    my ($u) = @_;

    my ($t, $table, $how, $names) = @{$u}{qw/t table how names/};
    my ($places, $binds, $marked) = $self->_value_sql($u->{values}, @$names);
    my $dialect = $self->{+DIALECT};
    my $head    = 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @$names) . ')';
    my $tail    = ' VALUES (' . join(', ' => @$places) . ') ' . $dialect->upsert_sql($t, $u->{by}, $u->{set});

    if ($u->{blind}) {
        $self->execute($t->{fields}, "$head$tail", [@$binds, @{$u->{set_binds}}]);
        return;
    }

    my $shape  = $marked || $u->{marked} ? undef                          : join("\0" => 'upsert', $table, @$names, "\x01", @{$u->{by}}, "\x01", (map { $_->[0] . ($_->[1] ? '=' : '?') } @{$u->{updates}}), "\x01$how");
    my $cached = defined($shape)         ? $self->{+STATEMENTS}->{$shape} : undef;
    my $plan   = $cached // $self->_write_plan(
        $shape, $how,
        {
            op         => 'upsert',
            t          => $t,
            table      => $table,
            head       => $head,
            tail       => $tail,
            back       => $u->{back},
            read_where => ($self->_where_sql($u->{key}))[0],
        }
    );

    my @binds = (@$binds, @{$u->{set_binds}});
    # If the statement wrote nothing (0 rows affected, or an empty RETURNING) and the read then finds no row:
    #   - With an empty update set (DO NOTHING), either a stored row was skipped and then deleted, or a trigger
    #     skipped the insert. Send it again, up to the retry count more times, then croak.
    #   - With an update set, DO UPDATE has no WHERE, so only a trigger can have skipped the insert. Croak.
    # None of this applies to the MySQL family, which reports 0 rows affected for an unchanged row.
    my $any_key = $dialect->upsert_any_key;
    my $nothing = !@{$u->{updates}} && !$any_key;
    my $tries   = $u->{retry};
    while (1) {
        my ($count, $row) = $self->_run_write($plan, \@binds, $u->{key}, defined $shape);
        return $row if $row;
        last unless defined($count) && $count == 0 && !$any_key;
        next if $nothing && $tries-- > 0;
        my $by = join(', ' => @{$u->{by}});
        confess "upsert() into '$table' found no row by ($by) after its statement. Either the stored row was deleted before the read-back, or a trigger skipped the insert" if $nothing;
        confess "upsert() into '$table' found no row by ($by) after its statement. A trigger may have skipped the insert";
    }

    return $self->_upsert_gone($u);
}

# Reads the row by its 'by' values with the dialect's lock (lock_select_sql()), then updates it, or inserts the row when
# it is not there. If the insert fails, the row is read again, since another session may have inserted it first. The
# work runs in a transaction, or in a savepoint when one is open. The insert gets a savepoint of its own. DuckDB and
# Exasol have no savepoints, so there the work runs directly in an open transaction. Returns the row, and true when it
# is stored. When the update sets the primary key with sql(), nothing is read back after the write.
sub _upsert_composed {
    my $self = shift;
    my ($u) = @_;

    my $savepoints = $self->{+DIALECT}->supports_savepoints;
    my $read       = $self->_upsert_read_sql($u);
    my $work       = sub {
        my $found = $self->_upsert_read($u, $read);
        return $self->_upsert_change($u, $found, $read) if $found;

        my $insert = sub { $self->insert($u->{table}, $u->{values}, raw => 1, void => 1); return };
        my $ok     = eval { $savepoints ? $self->txn($insert) : $insert->(); 1 };
        my $err    = $@;
        unless ($ok) {
            $found = eval { $self->_upsert_read($u, $read) } or die($self->_retriable($@) ? $@ : $err);
            return $self->_upsert_change($u, $found, $read);
        }

        return if $u->{blind};
        my $row = $self->_upsert_read($u, $read) or return $self->_upsert_gone($u);
        return $row;
    };

    return $work->() if @{$self->{+TXNS}} && !$savepoints;
    return $self->txn($work);
}

# Applies the update set to the row found by the composed path. A table with a primary key goes through update_row(),
# which stores the row. A table without a primary key gets an UPDATE by the 'by' values, then a read. An update that
# sets the primary key with sql() gets the same UPDATE, but no read.
sub _upsert_change {
    my $self = shift;
    my ($u, $found, $read) = @_;

    my $updates = $u->{updates};
    return $found unless @$updates;

    my ($t, $table) = @{$u}{qw/t table/};
    my %changes = map { $_->[0] => ($_->[1] ? $u->{values}->{$_->[0]} : $_->[2]) } @$updates;
    if ($t->{pk} && @{$t->{pk}} && !$u->{blind}) {
        $self->lookup->forget($table) if $u->{pk_update};
        my $new = $self->update_row($table, $found, \%changes, raw => 1, enforce_canon => 0, _read_back_how => $u->{how});
        return ($new, 1) if $new;
        confess "upsert() into '$table' found the row by (" . join(', ' => @{$u->{by}}) . "), but updating it matched no row";
    }

    my $dialect = $self->{+DIALECT};
    my @set     = map { $_->[0] } @$updates;
    my ($places, $set_binds)  = $self->_value_sql(\%changes, @set);
    my ($where, $where_binds) = $self->_where_sql($u->{key});
    my $sql = 'UPDATE ' . $dialect->quote_identifier($table) . ' SET ' . join(', ' => map { $dialect->quote_identifier($set[$_]) . " = $places->[$_]" } 0 .. $#set) . " WHERE $where";
    $self->execute($t->{fields}, $sql, [@$set_binds, @$where_binds]);
    return if $u->{blind};
    my $row = $self->_upsert_read($u, $read) or return $self->_upsert_gone($u, {%$found, %changes});
    return $row;
}

# Stores the row read back by the upsert, unless update_row() stored it. A table without a primary key gets the row as
# read. The ORM may not know whether the row was inserted, so it never marks the row inserted.
sub _upsert_store {
    my $self = shift;
    my ($u, $row, $stored) = @_;
    return $row if $stored;
    my $t = $u->{t};
    return $row unless $t->{pk} && @{$t->{pk}};
    my $lookup = $self->lookup;
    $lookup->forget($u->{table}) if $u->{pk_update};    # the entry under the old key would stay canon
    return $lookup->store($u->{table}, $row);
}

# Called when the upsert wrote, but reading the row back by its 'by' values found no row. A trigger may have changed
# them, or another session deleted the row or changed them in between. The row data holds the plain values given (or
# \%values), is marked deleted, and is not stored. It keeps the 'by' fields, even one the database fills after an
# insert, since the upsert gave each a value. When the 'by' fields are the primary key, that key leaves the lookup
# table. Returns the row data and true, so _upsert_store() leaves it alone.
sub _upsert_gone {
    my $self = shift;
    my ($u, $values) = @_;

    my ($t, $table) = @{$u}{qw/t table/};
    my $fields = $t->{fields};
    my %by     = map                            { $_ => 1 } @{$u->{by}};
    my @names  = $values ? keys %$values : grep { $by{$_} || !$fields->{$_}->{db_fills_after_insert} } keys %{$u->{values}};
    $values //= $u->{values};
    my $gone = $self->_plain({map { $_ => $values->{$_} } grep { !is_sql($values->{$_}) } @names});

    my $pk = $t->{pk} && @{$t->{pk}} ? $t->{pk} : undef;
    $self->lookup->forget($table) if $u->{pk_update};    # the entry under the old key would stay canon
    if ($pk && join("\0" => sort @$pk) eq join("\0" => @{$u->{by}})) {
        $self->_gone($table, {map { $_ => $gone->{$_} } @$pk}, $gone);
    }
    else {
        $self->row_states->mark_deleted($gone);
    }
    return ($gone, 1);
}

=pod

=over 4

=item \@data = $conn->upsert_many($table, \@rows)

=item \@data = $conn->upsert_many($table, \@rows, %opts)

=item $count = $conn->upsert_many($table, \@rows, count => 1)

Writes many rows by a unique key. For each row, it inserts the row if no
stored row has the same C<by> values. Otherwise it updates the stored row.
Returns the row data of the stored rows, in input order. A row the read-back
does not find comes back marked deleted (see NOTES).

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\@rows - Required: The rows to write, as hashrefs or rows. Every row gives the same fields, including every C<by> field.

=back

=over 4

=item * by => \@fields - Optional: The fields of the primary key or of one unique key, in any order. The default is the primary key.

=item * update => \@fields | \%values | [] - Optional: The fields to change when a row with the C<by> values already exists. An arrayref names fields to set to each row's own values. A hashref sets fields to its values, the same for every row. C<[]> leaves stored rows unchanged. The default is every given field except the C<by> fields and the primary key.

=item * raw => $bool - Optional: When true, the values are in database form already and are not deflated, except values wrapped in C<inflated()> and objects with C<qorm_deflate()>. This covers the values of a hashref C<update> too.

=item * count => $bool - Optional: Return the number of rows given instead of the rows.

=item * void => $bool - Optional: Return nothing.

=item * savepoint => $bool - Optional: Inside an open transaction, write the rows in a savepoint. The default is 1.

=item * read_back => $mode - Optional: Controls how the rows get updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

=back

    my $users = $conn->upsert_many(
        users => [
            {email => 'ann@example.com', name => 'Ann'},
            {email => 'bo@example.com',  name => 'Bo'},
        ],
        by => ['email'],
    );

B<NOTES:>

=over 4

=item 1.

Croaks before writing in these cases:

=over 4

=item * The rows give different fields.

=item * Two rows have the same C<by> values.

=item * The C<by> fields are not the primary key or a unique key.

=item * A C<by> value is missing, undef, or C<sql()>.

=item * The C<update> option includes a C<by> field, or is an empty hashref.

=item * An arrayref C<update> names a field missing from the rows.

=item * The C<update> option sets a primary key field with C<sql()>, without C<count> or C<< void => 1 >>.

=back

=item 2.

With C<count> or C<void>, the lookup table forgets the table's rows, since any of them may have been updated.

=item 3.

When the call returns rows, or sends more than one statement, it runs in one transaction.

=item 4.

C<< savepoint => 0 >> is safe only if you roll back the whole transaction when the write fails. Without the savepoint a failure can leave some rows written, and PostgreSQL aborts the transaction.

=item 5.

If the read-back finds no row by a row's C<by> values, that row data comes back marked deleted and is kept out of the lookup table. It holds the values given.

=back

=back

=cut

my %UPSERT_MANY_ARGS = map { $_ => 1 } qw/by update raw count void savepoint read_back/;

sub upsert_many {
    my $self = shift;
    my ($table, $rows, %params) = @_;

    my $how = delete $params{_read_back_how};
    $self->_check_params(upsert_many => \%UPSERT_MANY_ARGS, \%params);
    my $t = $self->_table($table);
    confess "upsert_many() needs an arrayref of rows" unless ref($rows) eq 'ARRAY';
    my $returning = !$params{void} && !$params{count};
    unless (@$rows) {
        $self->_upsert_by('upsert_many', $table, $t, $params{by});
        return $returning ? [] : 0;
    }
    if (my $dead = DBIx::QuickORM::RowState->insert_refused(@$rows)) { croak "Cannot upsert_many a row: " . $self->_blocked_reason($dead) }

    my @given = map { $self->_row_data($_) } @$rows;
    my @names = sort keys %{$given[0]};
    for my $i (1 .. $#given) {
        my $v = $given[$i];
        confess "upsert_many() into '$table' needs the same fields in every row, but the row at index $i differs from the row at index 0" unless keys(%$v) == @names && !grep { !exists $v->{$_} } @names;
    }

    my @plans = map { $self->_upsert_plan('upsert_many', $table, $t, $_, \%params) } @given;
    my %seen;
    for my $i (0 .. $#plans) {
        my $key = $plans[$i]->{key_string} = $self->_upsert_key($t, $plans[$i]->{by}, $plans[$i]->{values});
        confess "upsert_many() into '$table' has the rows at index $seen{$key} and $i with the same 'by' values" if exists $seen{$key};
        $seen{$key} = $i;
    }

    # Every row gives the same fields, so one path serves them all. If any row fails the MySQL any-key check, every row
    # is written one at a time with upsert().
    my $native = !grep { !$self->_upsert_native_ok($_) } @plans;
    $how //= $self->_read_back_how(upsert_many => $t, \%params);
    my ($send, $statements) = $native ? $self->_upsert_many_native($t, \@plans, $returning, $how) : $self->_upsert_many_composed($table, \@given, \%params, $returning, $how);

    my $dialect = $self->{+DIALECT};
    my $own_txn = @{$self->{+TXNS}} ? ($params{savepoint} // 1) && $dialect->supports_savepoints : $statements > 1;
    my $out     = $own_txn          ? $self->txn($send)                                          : $send->();

    return $out if $returning;
    $self->lookup->forget($table);
    return if $params{void};
    return scalar @$rows;
}

# The 'by' values of a row as one string, with canonical_key_value() for a field whose type has it, so two forms of
# one value give the same string.
sub _upsert_key {
    my $self = shift;
    my ($t, $by, $row) = @_;

    my $fields = $t->{fields};
    return join '' => map {
        my $type  = $fields->{$_}->{orm_type};
        my $value = $type && $type->can('canonical_key_value') ? $type->canonical_key_value($row->{$_}, $fields->{$_}, $self) : $row->{$_};
        length($value) . ":$value";
    } @$by;
}

# Returns the code that sends the native statements and reads the rows back, and the number of statements it may send,
# counting the reads. Each statement holds as many rows as bind_limit() and byte_limit() allow, counting the conflict clause and its binds.
sub _upsert_many_native {
    my $self = shift;
    my ($t, $plans, $returning, $how) = @_;

    my $first   = $plans->[0];
    my $table   = $first->{table};
    my @cols    = @{$first->{names}};
    my $dialect = $self->{+DIALECT};
    my $sql_ret = $returning && $how eq 'returning';
    my $head    = 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @cols) . ')';
    my $clause  = ' ' . $dialect->upsert_sql($t, $first->{by}, $first->{set});
    my $render  = sub { $sql_ret ? $dialect->returning_write_sql(insert => $head, " VALUES $_[0]$clause", $first->{back}) : "$head VALUES $_[0]$clause" };
    my $extra   = $first->{set_binds};

    my $budget = $dialect->byte_limit;
    $budget -= length($render->('')) + $self->_row_bytes('', $extra) if defined $budget;
    my @batches = $self->_batches([map { $_->{values} } @$plans], \@cols, $budget, $dialect->bind_limit - @$extra);

    # Any row missing from RETURNING is read after the write, so a call that returns rows counts one read, which puts
    # even one batch in a transaction with its reads.
    my $reads  = $returning ? 1 : 0;
    my $fields = $t->{fields};
    my $send   = sub {
        my @got;
        for my $batch (@batches) {
            my ($places, $binds) = @$batch;
            my $sth = $self->execute($fields, $render->(join(', ' => @$places)), [@$binds, @$extra]);
            push @got => @{$self->_fetch_rows($fields, $sth)} if $sql_ret;
        }
        return $returning ? $self->_upsert_many_read($t, $plans, \@got) : undef;
    };

    return ($send, @batches + $reads);
}

# Matches the rows read back to the input by their 'by' values, reads the rows missing from $got by those values with the
# dialect's lock (lock_select_sql()), and stores the rows. Returns them in input order.
sub _upsert_many_read {
    my $self = shift;
    my ($t, $plans, $got, %opts) = @_;

    my $first = $plans->[0];
    my ($table, $by, $back) = @{$first}{qw/table by back/};
    my %found   = map  { ($self->_upsert_key($t, $by, $_) => $_) } @$got;
    my @missing = grep { !$found{$_->{key_string}} } @$plans;

    my $fields = $t->{fields};
    for my $query ($self->_key_queries($by, [map { $_->{values} } @missing])) {
        my ($where, $binds) = @$query;
        my $sth = $self->execute($fields, $self->_key_select_sql($table, $back, {lock => $opts{lock} // 1}, $where), $binds);
        $found{$self->_upsert_key($t, $by, $_)} = $_ for @{$self->_fetch_rows($fields, $sth)};
    }

    # If the database matched a row under another form of its 'by' values, such as through a case-blind collation, the
    # Perl match misses it. The row is then read by its own 'by' values, so the database's comparison decides.
    my %gone;
    my @rows = map {
        $found{$_->{key_string}} // $self->_upsert_read($_, $self->_upsert_read_sql($_, %opts))
            // do { my ($row) = $self->_upsert_gone($_); $gone{$row} = 1; $row }
    } @$plans;
    return \@rows unless $t->{pk} && @{$t->{pk}};

    my $lookup = $self->lookup;
    $lookup->forget($table) if $first->{pk_update};    # the entries under the old keys would stay canon
    return [map { $gone{$_} ? $_ : $lookup->store($table, $_) } @rows];
}

# Returns the code that writes the rows one at a time with upsert(), and a count of two statements per row (a read
# and a write), so the rows always run in one transaction.
sub _upsert_many_composed {
    my $self = shift;
    my ($table, $given, $params, $returning, $how) = @_;

    my %one = (_read_back_how => $how, map { exists($params->{$_}) ? ($_ => $params->{$_}) : () } qw/by update raw/);
    $one{void} = 1 unless $returning;
    return (sub { [map { $self->upsert($table, $_, %one) } @$given] }, 2 * @$given);
}

=pod

=over 4

=item \@data = $conn->insert_many($table, \@rows)

=item $count = $conn->insert_many($table, \@rows, count => 1)

=item $conn->insert_many($table, \@rows, raw => $bool, count => $bool, void => $bool, savepoint => $bool, read_back => $mode)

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

=item * read_back => $mode - Optional: Controls how the rows get updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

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

=item 3.

It returns undef for each row when no field can be read back, as when a SQLite trigger numbers the only field of a keyless table.

=item 4.

If the database generates the keys, only C<RETURNING> can read the rows back. The C<read_back> mode decides whether the call then warns or croaks (L<DBIx::QuickORM::Manual::ReadBack>).

=back

=back

=cut

my %INSERT_MANY_ARGS = map { $_ => 1 } qw/raw count void savepoint read_back/;

sub insert_many {
    my $self = shift;
    my ($table, $rows, %params) = @_;

    my $how = delete $params{_read_back_how};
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
    $how //= $self->_read_back_how(insert_many => $t, \%params, \@values);
    my @gen  = $self->_key_generators($t, $values[0], $how eq 'load_txn' || $how eq 'as_given');
    my @cols = sort(@names, @gen);
    my $per  = int($dialect->bind_limit / @cols) || 1;
    my $max  = $dialect->insert_rows_limit;
    $per = $max if defined($max) && $per > $max;

    my $pk    = $t->{pk} && @{$t->{pk}} ? $t->{pk} : undef;
    my %is_pk = map { $_ => 1 } $pk ? @$pk : ();
    # Under 'as_given', RETURNING still gives the keys that the database generates. It returns the fields given too, since
    # the order of its rows does not say which row each key belongs to.
    my $lacks   = $how eq 'as_given' && $pk && $self->_needs_returning(insert_many => $t, \@values);
    my $sql_ret = $how eq 'returning' || ($lacks && $self->_supports_returning(insert => $t));
    my $back    = sub {
        return undef unless $sql_ret;
        return $self->_insert_read_back_fields($table, @cols) if $how eq 'returning';
        my %seen;
        return [grep { !$seen{$_}++ && ($is_pk{$_} || !$fields->{$_}->{db_fills_after_insert}) } @$pk, @cols];
    };
    # With no field to read back, such as on a keyless table whose only field a trigger fills after the insert, the
    # statement has no RETURNING, and undef is returned for each row.
    my $nothing = $sql_ret && !@{$back->()};
    $sql_ret = 0 if $nothing;
    my $render = $self->_insert_many_sql($table, $t, $back->(), @cols);
    my $place  = '(' . join(', ' => ('?') x @cols) . ')';

    # When the database limits the size of a statement (MySQL's packet), $budget is the room left for values after
    # the SQL.
    my $budget = $dialect->byte_limit;
    $budget -= length($render->('')) if defined $budget;

    my ($chunks, $hashes, $marked);
    if (grep { $fields->{$_}->{format} } @cols) {
        $hashes = $self->_insert_many_hashes($table, $t, \@values, \@names, \@gen, $params{raw});
        if (join("\0" => sort keys %{$hashes->[0]}) ne join("\0" => @cols)) {    # a format hint that returned nothing
            @cols   = sort keys %{$hashes->[0]};
            $render = $self->_insert_many_sql($table, $t, $back->(), @cols);
            $budget = $dialect->byte_limit - length($render->('')) if defined $budget;
        }
    }
    else { ($chunks, $marked) = $self->_insert_many_chunks($table, $t, \@values, \@names, \@gen, \@cols, $per, $params{raw}, $budget) }

    # When a value is a marker, or a column has bind attributes (a binary field), every row is batched by its actual
    # binds through _batches(). Each statement then goes through _run_plain() when it holds only plain values.
    my $binary  = grep { defined $dialect->bind_attrs($fields->{$_}) } @cols;
    my $by_hand = $returning && !$sql_ret && !$nothing;                         # the rows come from the values, or from a SELECT
    $hashes //= $self->_insert_many_rows($chunks, \@cols) if $marked || $binary || $by_hand;
    my @batches = $hashes
        ? map {
        my ($places, $binds, $marked) = @$_;
        # A marker may leave a placeholder that execute() binds as NULL, or need a bind attribute, so only statements with
        # no marker and no binary column go through _run_plain().
        my $plain = !$binary && !$marked;
        [$plain, $render->(join(', ' => @$places)), $plain ? [map { $_->[1] } @$binds] : $binds]
        } $self->_batches($hashes, \@cols, $budget)
        : map { [1, $render->(join(', ' => ($place) x (@$_ / @cols))), $_] } @$chunks;

    my $skipped;
    my $send = sub {
        my ($count, @got) = (0);
        for my $batch (@batches) {
            my ($plain, $sql, $binds) = @$batch;
            my $sth = $plain ? $self->_run_plain($sql, $binds) : $self->execute($fields, $sql, $binds);
            if ($sql_ret) { push @got => @{$self->_fetch_rows($fields, $sth)} }
            else          { $count += $dialect->write_count($sth, $t) }
        }
        $skipped = !$sql_ret && $count < @$rows;
        return $sql_ret ? \@got : $how eq 'load_txn' ? $self->_insert_many_read($table, $t, $hashes, \@cols) : $count;
    };

    my $own_txn = @{$self->{+TXNS}} ? ($params{savepoint} // 1) && $dialect->supports_savepoints : @batches > 1 || $how eq 'load_txn';
    my $out     = $own_txn          ? $self->txn($send)                                          : $send->();
    return $out unless $returning;
    return [(undef) x @$rows] if $nothing;

    # Under 'as_given', a skipped row may not be in the database, or may differ from the values given. When every key is
    # known, the rows are read to find out. The insert may be committed already, and a lock would need more privileges.
    my $read = $how eq 'load_txn';
    if ($skipped && $pk && !$read) {
        my @unknown = grep {
            my $field = $_;
            grep { !defined($_->{$field}) || is_sql($_->{$field}) } @$hashes
        } @$pk;
        unless (@unknown) {
            $out  = $self->_insert_many_read($table, $t, $hashes, \@cols, lock => 0);
            $read = 1;
        }
    }

    my (@got, %lost);
    if (ref $out) {
        @got = @$out;
        # A view's INSTEAD OF trigger can leave the key NULL in RETURNING. A SQLite table can store a NULL key, unless the
        # key is its INTEGER PRIMARY KEY, and so can a nullable column that the 'pks' argument makes the key. The row
        # keeps a NULL that the caller gave for a key field, unless _insert_lost_key() finds that the identity trigger
        # replaced it.
        my %given = map { $_ => 1 } @cols;
        for my $row ($pk ? @got : ()) {
            my @null = grep { !defined $row->{$_} } @$pk or next;
            my %no   = map { $_ => 1 } grep { !$given{$_} } @null;
            $row = $self->_insert_lost_key($table, $row, [grep { !$no{$_} } keys %$row]);
            $lost{$row} = 1;
        }
    }
    else {    # 'as_given': a row whose key is not known is marked key_lost
        my @keep = grep { $is_pk{$_} || !$fields->{$_}->{db_fills_after_insert} } @cols;
        @got = map {
            my $row  = $_;
            my $lost = $pk && grep { !defined($row->{$_}) || is_sql($row->{$_}) } @$pk;
            my $data = $lost ? $self->_insert_lost_key($table, $row, \@cols) : $self->_plain({map { $_ => $row->{$_} } grep { !is_sql($row->{$_}) } @keep});
            $lost{$data} = 1 if $lost;
            $data;
        } @$hashes;
    }

    my $lookup = $self->lookup;
    @got = map { $lost{$_} ? $_ : $lookup->store($table, $_) } @got if $pk && !$read;    # the read stored them

    # When a trigger skips a row and the caller gave the keys, the ORM cannot tell which rows this insert wrote. Marking
    # an older row inserted would make refresh() report it gone after a rollback, so these rows are not marked. Rows in
    # the 'deleted' state are still marked, so that a rollback makes them rolled_back and not live.
    my $unsure = $skipped && $pk && !grep {
        my $field = $_;
        grep { $_ eq $field } @gen
    } @$pk;
    $self->row_states->mark_inserted($unsure ? grep { (DBIx::QuickORM::RowState->state($_) // '') eq 'deleted' } @got : @got);
    return \@got;
}

# Reads the rows of an insert_many() back by their keys. The option lock => 0 reads them without a lock.
sub _insert_many_read {
    my $self = shift;
    my ($table, $t, $rows, $cols, %opts) = @_;
    my $by    = [sort @{$t->{pk}}];
    my %by    = map { $_ => 1 } @$by;
    my $back  = [grep { $by{$_} || !$t->{fields}->{$_}->{db_fills_after_insert} } @{$self->_read_back_fields($table, @$cols)}];
    my @plans = map {
        my $row = $_;
        +{t => $t, table => $table, values => $row, by => $by, key => {map { $_ => $row->{$_} } @$by}, back => $back, key_string => $self->_upsert_key($t, $by, $row)};
    } @$rows;
    return $self->_upsert_many_read($t, \@plans, [], %opts);
}

# Returns the code that writes a multi-row insert around the SQL of its rows. With $back, the statement returns those
# fields read back after an insert.
sub _insert_many_sql {
    my $self = shift;
    my ($table, $t, $back, @cols) = @_;
    my $dialect = $self->{+DIALECT};
    my $head    = 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @cols) . ')';
    return sub { $dialect->counted_write_sql($t, "$head VALUES $_[0]") }
        unless $back;
    return sub { $dialect->returning_write_sql(insert => $head, " VALUES $_[0]", $back) };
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

=item * read_back => $mode - Optional: Controls how the row gets updated data after the write, for this call only. See L<DBIx::QuickORM::Manual::ReadBack>.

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

If you set a primary key field with C<sql()> on a database where C<UPDATE> does not support C<RETURNING>, the new key cannot be read back. The call then croaks before it writes, unless C<read_back> is C<'off'>. Under C<'off'> the update is written, and C<update_row()> returns new row data without the key fields. Both that row data and C<\%data> are marked C<key_lost> (L<DBIx::QuickORM::RowState>). After that, update, delete, and fetch will croak for either of them. With debug enabled the error message will report the problematic call.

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

    my $how = delete $params{_read_back_how};    # decided by the ORM already, for a write that goes through it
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

    $how //= $self->_read_back_how(update_row => $t, \%params, [$changes]);

    # The fields already in the row are read back too, so the row keeps fields outside the default list (such as its
    # JSON). When the row holds and writes only default fields, the list read back is the default list.
    my $all;
    if ($how ne 'as_given') {
        my $default = $self->_default_field_set($table);
        $all = defined(first { !$default->{$_} } @set, keys %$data) ? $self->_read_back_fields($table, @set, sort grep { $t->{fields}->{$_} } keys %$data) : $self->_default_fields($table);
    }

    # The plan is built once per shape, and the fields read back are part of the shape. With a marker in the changes or
    # the WHERE there is no shape, so the plan is built on every call.
    my ($where_sql, $where_binds, $where_marked) = $self->_where_sql($where);
    my ($places,    $set_binds,   $marked)       = $self->_value_sql($changes, @set);
    my $shape = $marked || $where_marked ? undef : join("\0" => 'update', $table, @set, $where_sql, "\x01$how", @{$all // []});

    # The cache is checked first, so no spec is built when the plan is already cached. A new key set with sql() can only
    # come back through RETURNING.
    my $cached = defined($shape) ? $self->{+STATEMENTS}->{$shape} : undef;
    my $plan   = $cached // $self->_write_plan(
        $shape, $how,
        {
            op      => 'update',
            t       => $t,
            table   => $table,
            head    => 'UPDATE ' . $dialect->quote_identifier($table) . ' SET ' . join(', ' => map { $dialect->quote_identifier($set[$_]) . " = $places->[$_]" } 0 .. $#set),
            tail    => " WHERE $where_sql",
            back    => $all,
            ret_key => @sql_pk ? $t->{pk} : [],
            given   => [grep { !is_sql($changes->{$_}) } @set],
        }
    );

    # The row is read by its new key. A write under 'returning' reads its row itself, so it needs no key.
    my $key   = @sql_pk || $how eq 'returning' ? undef : {map { $_ => exists($changes->{$_}) ? $changes->{$_} : $pk->{$_} } keys %$pk};
    my @binds = (@$set_binds, @$where_binds);
    my ($count, $new, $read_by) = $self->_run_write($plan, \@binds, $key, defined $shape);
    return undef unless $count > 0;

    # No row read by key means the row was gone by then: a trigger changed its key. Otherwise no row came back because
    # the write had no RETURNING.
    unless ($new) {
        return $self->_update_gone($table, $pk, $data, $changes, $read_by) if $plan->{read};
        return $self->_lose_key($table, $data, $pk, $changes)              if @sql_pk && !$read_by;
        $new = $self->_plain($read_by);
    }
    # Under 'as_given' the row data takes the plain changes listed in the plan, and the key wins.
    $new = {%{$self->_plain({map { $_ => $changes->{$_} } @{$plan->{given}}})}, %$new} if $plan->{given};

    my $out = $self->lookup->update_entry($table, $self->_plain($pk), $data, $new);
    $self->row_states->carry_inserted($data, $out);
    return $out;
}

# The updated row was gone when it was read back (a trigger changed the key). The new row data holds the plain changes
# and the key read by. It and the old row data are marked deleted, and the old key leaves the lookup table.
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
    my $sql   = $self->_statement($marked ? undef : join("\0" => 'delete', $table, $where_sql), sub { $self->{+DIALECT}->counted_write_sql($t, 'DELETE FROM ' . $self->{+DIALECT}->quote_identifier($table) . " WHERE $where_sql") });
    my $sth   = $self->execute($t->{fields}, $sql, $where_binds, undef, !$marked);
    my $count = $self->{+DIALECT}->write_count($sth, $t);

    $self->row_states->mark_deleted($data);
    $self->lookup->gone($table, $self->_plain($pk));
    return $count;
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

    my $row = $self->_fetch_rows($t->{fields}, $self->execute($t->{fields}, $sql, $binds, undef, !$marked))->[0];
    if ($row) {
        my $canon = $lookup->ingest($table, $row);
        $self->row_states->carry_inserted($given, $canon) if $given;
        return $canon;
    }

    $self->_gone($table, $self->_plain($pk), $given ? $given : ());
    return undef;
}

my %FIND_MANY_ARGS = map { $_ => 1 } qw/cache db fields raw/;

# Returns an arrayref with the canon row data for each key in @$keys, in order, or undef where no row has the key. Each
# distinct key is read once, rows in the lookup table are not queried, and the rest are read in chunks.
sub _find_many {
    my $self = shift;
    my ($table, $keys, %params) = @_;

    $self->_check_params(find_many => \%FIND_MANY_ARGS, \%params);
    confess "find_many() takes an arrayref of keys" unless ref($keys) eq 'ARRAY';
    my $t     = $self->_table($table);
    my $pk    = $t->{pk};
    my $cache = $params{cache} // 1;
    my $db    = $params{db}    // 1;
    confess "find_many() needs 'cache' or 'db' to be true" unless $cache || $db;

    my $fields = $params{fields};
    confess "'fields' must be an arrayref of field names" if defined($fields) && ref($fields) ne 'ARRAY';
    $self->_check_fields($table, $t, @$fields)            if $fields;
    my %seen;
    my @select = $fields ? grep { !$seen{$_}++ } sort(@$fields, @{$pk // []}) : @{$self->_default_fields($table)};

    # With one untyped key field, a plain value is its own key text and needs no deflating.
    my $fast   = $self->_find_key($table);
    my $field  = $fast ? $fast->{field}            : undef;
    my $text   = $fast ? sub { "$_[0]->{$field}" } : sub { $self->_upsert_key($t, $pk, $_[0]) };
    my $lookup = $self->lookup;

    my (@slots, %found, %want, %given, @order);
    for my $key (@$keys) {
        my ($values, $plain, $data);
        if ($fast && defined($key) && !ref($key)) {
            $values = $plain = {$field => $key};
        }
        else {
            $data = blessed($key) && $key->can('row_data') ? $key->row_data : ref($key) eq 'HASH' ? $key : undef;
            $self->_refuse_blocked(fetch => $table, $data, 1) if $data && DBIx::QuickORM::RowState->blocked($data);
            $values = $self->_pk_values($table, $key, $params{raw}, $t);
            $plain  = $self->_plain($values);
        }

        my $k = $text->($plain);
        push @slots => $k;
        push @{$given{$k}} => $data if $data;
        next if $found{$k} || $want{$k};

        if ($cache) {    # a lookup table that does not cache finds nothing
            my $canon = $fast && !ref($key) ? $lookup->lookup_value($table, $field, $key) : $lookup->lookup($table, $plain);
            if ($canon && (!$db || !grep { !exists $canon->{$_} } @select)) {
                $found{$k} = $canon;
                next;
            }
        }

        next unless $db;
        $want{$k} = $values;
        push @order => $k;
    }

    if (@order) {
        my $orphans = 0;
        for my $canon (@{$lookup->ingest_many($table, $self->_find_many_read($t, \@select, [@want{@order}]))}) {
            my $k = $text->($canon);
            if ($want{$k}) { $found{$k} = $canon }
            else           { $orphans++ }
        }

        # If the database matched a row under another form of its key, such as through a case-blind collation, the
        # Perl match misses it. Each key still unmatched is then read by itself, so the database's comparison decides.
        for my $k (grep { !$found{$_} } @order) {
            my ($canon) = $orphans ? @{$lookup->ingest_many($table, $self->_find_many_read($t, \@select, [$want{$k}]))} : ();
            if ($canon) {
                $found{$k} = $canon;
                next;
            }
            $self->_gone($table, $self->_plain($want{$k}), @{$given{$k} // []});
        }

        for my $k (grep { $found{$_} } keys %given) {
            $self->row_states->carry_inserted($_, $found{$k}) for @{$given{$k}};
        }
    }

    return [map { $found{$_} } @slots];
}

# Reads the rows for the deflated keys in @$wanted, in as few queries as _key_queries() allows.
sub _find_many_read {
    my $self = shift;
    my ($t, $select, $wanted) = @_;

    my $dialect = $self->{+DIALECT};
    my $fields  = $t->{fields};
    my $head    = 'SELECT ' . join(', ' => map { $dialect->quote_identifier($_) } @$select) . ' FROM ' . $dialect->quote_identifier($t->{name}) . ' WHERE ';
    return [map { @{$self->_fetch_rows($fields, $self->execute($fields, $head . $_->[0], $_->[1]))} } $self->_key_queries($t->{pk}, $wanted)];
}

# Returns [$where, \@binds] pairs that together match the values of the @$names fields in every row of @$rows, split so
# each statement stays under bind_limit() and byte_limit(). A single field uses an IN list. Several fields use groups of
# ANDs joined by OR, since SQL Server and Firebird have no row-value IN. A statement holds at most 500 groups, since
# SQLite refuses an expression nested deeper than 1000.
sub _key_queries {
    my $self = shift;
    my ($names, $rows) = @_;

    my $dialect = $self->{+DIALECT};
    my $budget  = $dialect->byte_limit;
    my @quoted  = map { $dialect->quote_identifier($_) } @$names;
    my $group   = '(' . join(' AND ' => map { "$_ = ?" } @quoted) . ')';
    my $per     = int($dialect->bind_limit / @$names) || 1;
    $per = 500 if @$names > 1 && $per > 500;

    my ($bytes, @sets) = (0);    # each set holds the [$field, $value] pairs of one row in each entry
    for my $row (@$rows) {
        my @pairs = map { [$_ => $row->{$_}] } @$names;
        my $size  = defined($budget) ? $self->_row_bytes($group, \@pairs) : 0;
        if (!@sets || @{$sets[-1]} == $per || (defined($budget) && $bytes + $size > $budget)) {
            push @sets => [];
            $bytes = 0;
        }
        push @{$sets[-1]} => \@pairs;
        $bytes += $size;
    }

    return map {
        my $set = $_;
        [@$names == 1 ? "$quoted[0] IN (" . join(', ' => ('?') x @$set) . ')' : join(' OR ' => ($group) x @$set), [map { @$_ } @$set]];
    } @sets;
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

Text interpolated into C<$sql> can add more statements on PostgreSQL and SQL Server, and on MySQL, Percona and MariaDB if your connection turns multi-statements on. Bound values cannot. See L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>.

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
        my $sth  = $self->execute($fields, $sql, $binds);
        my $rows = eval { $self->_fetch_rows($fields, $sth) } // $self->_fetch_failed($sth, $sql, $@);
        return $rows;
    }

    my ($dbh, $dialect) = @{$self}{+DBH, +DIALECT};
    confess "The " . $dialect->name . " dialect has no async queries" unless $dialect->supports_async;
    my $sth = $self->execute($fields, $sql, $binds, $dialect->async_prepare_attrs);
    weaken($PENDING{refaddr($self)} = $self);

    # The statement is freed as soon as the query is over, before another can start beside it. Results left unread
    # after the first one keep the handle from running another statement, so they are read after a failed or canceled
    # query.
    my $done    = sub { undef $sth; delete $self->{+BUSY}; delete $PENDING{refaddr($self)} };
    my $pending = {
        ready   => sub { $sth ? $dialect->async_ready($dbh, $sth) : 1 },
        collect => sub {
            die "This async query was cancelled when the transaction it ran in was rolled back, or its connection was closed\n" unless $sth;
            my $rows;
            my $ok = eval {
                $dialect->async_result($dbh, $sth);
                $rows = eval { $self->_fetch_rows($fields, $sth) } // $self->_fetch_failed($sth, $sql, $@);
                1;
            };
            my $err = $@;
            $done->();
            die $err unless $ok;
            return $rows;
        },
        cancel => sub {
            return unless $sth;
            my $ok  = eval { $dialect->cancel_async($dbh, $sth); 1 };
            my $err = $@;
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
    return $self->_fetch_rows($fields, $self->execute($fields, $sql, $self->_resolve_binds($source, $binds), undef, 1));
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

=item * keys => [$select_sql, \@select_binds] - Optional: A C<SELECT> of the key fields with the same C<WHERE>. Required with C<mark_deleted> where C<DELETE> has no C<RETURNING>. The rows are then deleted by the keys it selects, and C<$sql> is not sent.

=back

    my $source = $orm->handle('posts')->source;
    my $bumped = $conn->bulk_write($source, 'UPDATE posts SET views = views + 1 WHERE user_id = ?', [[user_id => $id]]);

    my $deleted = $conn->bulk_write(
        $source,
        'DELETE FROM posts WHERE user_id = ?',
        [[user_id => $id]],
        mark_deleted => 1,
        keys         => ['SELECT id FROM posts WHERE user_id = ?', [[user_id => $id]]],    # where DELETE has no RETURNING
    );

B<NOTES:>

=over 4

=item 1.

C<bulk_write()> cannot tell which rows changed, so it clears the table's rows from the lookup table.

=item 2.

When the rows are deleted by C<keys>, the C<SELECT> locks the rows through C<lock_select_sql()> on the dialect, then C<DELETE> statements remove the rows with the selected keys. Each C<DELETE> takes as many keys as the bind limit allows. They run in their own transaction unless a transaction is already open.

=item 3.

Text interpolated into C<$sql> can add more statements on PostgreSQL and SQL Server, and on MySQL, Percona and MariaDB if your connection turns multi-statements on. Bound values cannot. See L<DBIx::QuickORM::Manual::Dialects/SQL WITH SEVERAL STATEMENTS>.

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

    my $dialect = $self->{+DIALECT};
    my $t       = $self->_table($table);
    unless ($params{mark_deleted}) {
        my $sth = $self->execute($fields, $dialect->counted_write_sql($t, $sql), $binds);
        $lookup->forget($table);
        my $count = $dialect->write_count($sth, $t);
        return $count;
    }

    if ($dialect->supports_returning_delete($t)) {
        my $delete = $self->_returning_delete($table, $t, $sql);
        my $sth    = $self->execute($fields, $delete, $binds);
        my $keys   = $self->_fetch_rows($fields, $sth);
        $lookup->gone($table, $_) for @$keys;
        $lookup->forget($table);
        return scalar @$keys;
    }

    my $select = $params{keys};
    confess "bulk_write() needs 'keys' to mark deleted rows: the " . $dialect->name . " dialect has no RETURNING on DELETE" unless ref($select) eq 'ARRAY';
    my $run = sub {
        my $lock  = $dialect->lock_select_sql($table, $select->[0]);
        my $sth   = $self->execute($fields, $lock, $self->_resolve_binds($source, $select->[1]));
        my $keys  = $self->_fetch_rows($fields, $sth);
        my $count = $self->_delete_keys($table, $fields, $keys);
        $lookup->gone($table, $_) for @$keys;
        $lookup->forget($table);
        return $count;
    };
    return @{$self->{+TXNS}} ? $run->() : $self->txn($run);
}

# Adds the clause that returns the deleted keys to a DELETE written by the SQL builder. The DELETE is split after
# 'DELETE FROM <table>', where SQL Server puts OUTPUT. When it does not start that way, the head is empty, and a
# dialect that needs the split confesses.
sub _returning_delete {
    my $self = shift;
    my ($table, $t, $sql) = @_;
    my $dialect = $self->{+DIALECT};
    my $head    = 'DELETE FROM ' . $dialect->quote_identifier($table);
    return $dialect->returning_write_sql(delete => $head, substr($sql, length $head), $t->{pk}) if index($sql, $head) == 0;
    return $dialect->returning_write_sql(delete => '',    $sql,                       $t->{pk});
}

# Deletes the rows with the keys given and returns how many were deleted. Deleting by the keys selected, not by the
# original WHERE, deletes exactly the rows that get marked, even at READ COMMITTED where a row committed between the
# SELECT and the DELETE could match the WHERE too.
sub _delete_keys {
    my $self = shift;
    my ($table, $fields, $keys) = @_;

    my $dialect = $self->{+DIALECT};
    my $t       = $self->_table($table);
    my $count   = 0;
    for my $query ($self->_key_queries($t->{pk}, $keys)) {
        my ($where, $binds) = @$query;
        my $sth = $self->execute($fields, $dialect->counted_write_sql($t, 'DELETE FROM ' . $dialect->quote_identifier($table) . ' WHERE ' . $where), $binds);
        $count += $dialect->write_count($sth, $t);
    }

    return $count;
}

=pod

=over 4

=item $rows = $conn->do($sql)

=item $rows = $conn->do($sql, \@binds)

=item $rows = $conn->do($sql, \@binds, %options)

Sends SQL that returns no rows, and returns the number of rows affected. It
returns C<'0E0'> if no row was affected, and -1 if the database does not
report a count. C<do()> in L<DBIx::QuickORM> has the details.

B<Arguments:>

=over 4

=item 1.

$sql - Required: The SQL to send.

=item 2.

\@binds - Optional: The values to bind, sent as given. Pass undef or C<[]> for none.

=back

B<Options:>

=over 4

=item * caller => \@frame - A frame from C<caller()>. If the error is not an exception object, C<(from do() at FILE line N)> is appended to it, naming that frame's file and line, unless the error already ends with C<at FILE line N.> for that frame.

=item * attrs => \%attrs - Attributes for C<prepare()>, such as C<< {odbc_execdirect => 1} >>.

=back

    my $rows = $conn->do('UPDATE posts SET views = 0 WHERE user_id = ?', [$id]);

B<NOTES:>

=over 4

=item 1.

C<do()> croaks if given an unknown option, an option list of odd length, or binds that are not an arrayref.

=back

=back

=cut

sub do {
    my $self = shift;
    croak "do() takes its binds as an arrayref and its options as name => value pairs" if @_ > 2 && @_ % 2;
    my ($sql, $binds, %opts) = @_;
    croak 'do() takes its binds as an arrayref' if defined($binds) && ref($binds) ne 'ARRAY';
    my ($caller, $attrs) = delete @opts{qw/caller attrs/};
    croak "do() got unknown option(s): " . join(', ' => sort keys %opts) if %opts;

    if ($caller) {
        my $rows;
        eval { $rows = $self->do($sql, $binds, attrs => $attrs); 1 } or rethrow_at($caller, 'do()', $@);
        return $rows;
    }

    my $sth  = $self->execute({}, $sql, [map { [undef, $_] } @{$binds // []}], $attrs);
    my $rows = $sth->rows;
    return $rows == 0 ? '0E0' : $rows;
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

=item * isolation => $level - Optional: one of the dialect's C<isolation_levels()> in any case, such as C<read committed>, or C<server>. C<server> leaves the level at the session's level. The default is the C<isolation> given to C<new()>. If that was not given, it is C<read committed>, or C<server> when the dialect does not support isolation levels. Only applies to a root transaction.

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

Croaks if nested on a dialect without savepoints (DuckDB, Exasol).

=item 2.

The block runs in list context when C<txn()> is called in list context.

=item 3.

If the block commits or rolls back the transaction itself, C<txn()> leaves it alone when the block returns.

=item 4.

Croaks if given an isolation level on a database without settable levels (SQLite, DuckDB, Exasol).

=back

=back

=cut

my %TXN_ARGS = map { $_ => 1 } qw/retry isolation caller/;

sub txn {
    my $self = shift;
    my $code = ref($_[0]) eq 'CODE' ? shift : (@_ % 2 && ref($_[-1]) eq 'CODE') ? pop : undef;
    confess "txn() takes one block, first or last, and name => value pairs" if @_ % 2;
    my %params = @_;

    $self->_check_params(txn => \%TXN_ARGS, \%params);
    my $caller = $params{caller} // [caller];
    my $retry  = $params{retry}  // 0;
    confess "'retry' must be a count of retries" unless $retry =~ m/^[0-9]+\z/;
    confess "'retry' needs a block: txn(retry => \$n, sub { ... })"                     if $retry && !$code;
    confess "'retry' is only for a root transaction, and a transaction is already open" if $retry && @{$self->{+TXNS}};

    my $level = $params{isolation};
    if (defined $level) {
        $level = $self->_isolation($level);
        confess "'isolation' is only for a root transaction, and a transaction is already open" if @{$self->{+TXNS}};
        $self->{+DIALECT}->check_isolation(uc($level), $caller) unless $level eq 'server';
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
    my $ok = eval {
        if   ($txn->depth == 1) { $self->{+DIALECT}->commit_root($self) }
        else                    { $self->_do($_) for $self->{+DIALECT}->release_savepoint_sql($txn->name) }
        1;
    };
    unless ($ok) {
        my $err = $@;

        # A server that refused the COMMIT may have ended the transaction, and PostgreSQL then warns at the ROLLBACK.
        die $err if eval { local $self->{+DBH}->{PrintWarn} = 0; $self->_unwind($txn); 1 };
        my $rollback_err = $@;
        $self->_abandon($txn, $rollback_err);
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
    local $@;                       # a successful rollback leaves the caller's $@ alone
    return 1 if eval { $self->_unwind($txn); 1 };
    my $err = $@;
    $self->_abandon($txn, $err);    # a failed rollback cannot be retried, so the ORM drops its transaction levels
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

=pod

=head2 FOR DIALECTS

A dialect's step hooks, such as C<begin_root()> in
L<DBIx::QuickORM::Dialect>, send their SQL through these methods. Your own
code should use C<select()>, C<bulk_write()> and C<do()>.

=over 4

=item $conn->guard_statement($sql)

Croaks if the connection cannot send C<$sql> now. Returns nothing. Call it
before sending SQL through C<dbh()> directly, such as a driver C<commit()>.
C<execute()> and C<do()> call it themselves.

B<Arguments:>

=over 4

=item 1.

$sql - Required: The SQL about to be sent, or a word that stands for it, such as C<'COMMIT'>.

=back

    $conn->guard_statement('COMMIT');
    $conn->dbh->commit;

B<NOTES:>

=over 4

=item 1.

C<guard_statement()> croaks while an async query is pending on the connection.

=item 2.

C<guard_statement()> croaks after a statement in the open transaction failed, unless C<$sql> starts with C<ROLLBACK> or C<RELEASE SAVEPOINT>.

=back

=back

=cut

sub guard_statement {
    my $self = shift;
    my ($sql) = @_;

    $self->_check_idle;
    my $txn = $self->{+TXNS}->[-1] or return;

    # RELEASE SAVEPOINT reaches a failed level only after ROLLBACK TO it: commit_txn() rolls a failed level back first.
    confess "A statement in the transaction opened at " . $txn->opened_at . " failed, so the transaction can only be rolled back. To recover from a failure and go on, run the work that may fail in a nested transaction.\nThe failure: " . $txn->failed . "\n"
        if defined($txn->failed) && $sql !~ m/^(?:ROLLBACK|RELEASE SAVEPOINT)\b/;
}

=pod

=over 4

=item $conn->lose_session

Ends the session: closes the handle, ignoring errors, and marks the
connection closed, so the ORM opens a new connection on its next use. Returns
nothing. Call it when a driver rollback fails, which may leave the
transaction open on the server with C<AutoCommit> off.

    unless (eval { $conn->dbh->rollback; 1 }) {
        my $err = $@;
        $conn->lose_session;
        die $err;
    }

=back

=cut

sub lose_session {
    my $self = shift;
    $self->{+PID} = 0;
    eval { $self->{+DBH}->disconnect; 1 };
    return;
}

=pod

=over 4

=item $sth = $conn->execute(\%fields, $sql, \@binds)

=item $sth = $conn->execute(\%fields, $sql, \@binds, \%attrs, $cached)

Runs a statement and returns the executed statement handle, ready to fetch.
Each value is bound with C<bind_attrs()> on the dialect for its field. C<$sql>
and the text values are encoded with C<text_to_db()>. C<execute()> calls
C<guard_statement()> first. C<do()> runs a statement too, but returns the row
count and sends its binds as given.

B<Arguments:>

=over 4

=item 1.

\%fields - Required: The field records by name, such as C<< $t->{fields} >> of a table's record. Pass C<{}> when no bind names a field.

=item 2.

$sql - Required: The SQL.

=item 3.

\@binds - Required: C<[$field, $value]> pairs. The field may be undef. A C<binary()> marker may wrap a value.

=item 4.

\%attrs - Optional: Attributes for C<prepare()>.

=item 5.

$cached - Optional: True to reuse a statement handle through C<prepare_cached()>.

=back

    my $sth = $conn->execute($t->{fields}, 'SELECT id, name FROM users WHERE id = ?', [[id => $id]]);

=back

=cut

sub execute {
    my $self = shift;
    my ($fields, $sql, $binds, $attrs, $cached) = @_;

    $self->guard_statement($sql);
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
        $attrs = $attrs->($value) if ref($attrs) eq 'CODE';
        push @text   => scalar(@values) unless $field && $field->{affinity} eq 'binary';
        push @values => $value;
        push @attrs  => $attrs;
    }
    $dialect->text_to_db($sql, @values[@text]);

    # 3: a cached statement still active is left alone and a new one prepared.
    my $sth = $cached ? $self->{+DBH}->prepare_cached($sql, $attrs, 3) : $self->{+DBH}->prepare($sql, $attrs);
    $sth->bind_param($_ + 1, $values[$_], $attrs[$_]) for 0 .. $#values;
    if ($cached && !$dialect->reruns_failed_statements) {
        my $err;
        {
            local $@;    # a caller may still be reading $@ from an earlier failure
            return $sth if eval { $sth->execute; 1 };
            $err = $@;
        }

        # Exasol's ODBC driver (26) refuses to run a prepared statement again after it failed. Left in the cache, the
        # statement would fail every later call, so it leaves the cache and the next call prepares it again.
        my $kids = $self->{+DBH}->{CachedKids} // {};
        delete $kids->{$_} for grep { $kids->{$_} == $sth } keys %$kids;
        die $err;
    }

    $sth->execute;
    return $sth;
}

# Fetches every row left on $sth, and returns them as hashrefs keyed by column name. The column names and the text
# columns are decoded with text_from_db() on the dialect. $fields holds the field records by name.
sub _fetch_rows {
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

# Returns a SELECT of @$fields that reads one row by its primary key, with a placeholder for each key field in sorted
# order, or by $where_sql instead. With {lock => 1} it takes the dialect's lock (lock_select_sql()).
sub _key_select_sql {
    my $self = shift;
    my ($table, $fields, $how, $where_sql) = @_;
    my $dialect = $self->{+DIALECT};
    $where_sql //= ($self->_where_sql({map { $_ => '' } @{$self->_table($table)->{pk}}}))[0];
    my $sql = 'SELECT ' . join(', ' => map { $dialect->quote_identifier($_) } @$fields) . ' FROM ' . $dialect->quote_identifier($table) . " WHERE $where_sql";
    return $how->{lock} ? $dialect->lock_select_sql($table, $sql) : $sql;
}

# Returns the [$field, $value] pairs of the key in the order of the placeholders from _key_select_sql().
sub _key_binds {
    my $self = shift;
    my ($key) = @_;
    return () unless $key;
    return map { [$_ => $key->{$_}] } sort keys %$key;
}

# Cleans up after a write whose transaction _run_write() opened and which failed, so the connection stays usable. Call
# it before rethrowing the error.
sub _abort_write {
    my $self = shift;
    my $dbh  = $self->{+DBH};

    # A server that refused the COMMIT may have ended the transaction already, and PostgreSQL then warns that no
    # transaction is in progress. PrintWarn stays off for every ROLLBACK sent here, since a write that failed
    # before the COMMIT leaves the transaction open and any warning from its ROLLBACK tells the user nothing new.
    # Errors still raise.
    local $dbh->{PrintWarn} = 0;
    unless (eval { $self->{+DIALECT}->rollback_root($self); 1 }) {
        my $err = $@;
        warn "Rolling back after a failed write failed: $err" if $self->_ping;
    }
    return;
}

my %READ_BACK_MODE = map { $_ => 1 } qw/off compat strict txn full/;

# Checks a read_back value, for the ORM and the DSL too. Returns the mode, or undef and the error, so each caller croaks
# at its own level. Any false value is 'off'.
sub _read_back_mode {
    my $class = shift;
    my ($value) = @_;
    return 'off' unless $value;
    return $value if !ref($value) && $READ_BACK_MODE{$value};
    my $got = ref($value) ? 'a reference' : "'$value'";
    return (undef, "'read_back' takes a mode by name, 'off', 'compat', 'strict', 'txn' or 'full', or a false value for 'off'. It got $got" . (!ref($value) && $value =~ m/^[0-9]+\z/ ? ', and it is not a boolean' : ''));
}

# Returns why a handle cannot be used for a Connection, or undef when it can. The ORM also checks a pool node's handle
# with this before it builds the Connection, so the error is not mistaken for a failed connect.
sub _dbh_problem {
    my $class = shift;
    my ($dbh) = @_;
    return "The connection did not produce a DBI database handle"                                              unless blessed($dbh) && $dbh->isa('DBI::db');
    return "The database handle must have RaiseError on"                                                       unless $dbh->{RaiseError};
    return "The database handle must have AutoCommit on and no transaction open. The ORM manages transactions" unless $dbh->{AutoCommit};
    return undef;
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

    ($self->{+READ_BACK}, my $bad) = exists($self->{+READ_BACK}) ? $self->_read_back_mode($self->{+READ_BACK}) : 'compat';
    croak $bad if $bad;
    return;
}

# Sets up the session, and its isolation baseline: the level statements outside a transaction run at, and the level
# the session returns to after a transaction at another level. The baseline is the ORM-wide isolation level, or READ
# COMMITTED. init_session() on the dialect sets it only when a new session starts at another level, or at a level the
# dialect does not know. Under 'server' the session keeps the level it starts at.
sub _init_session {
    my $self = shift;
    my ($dialect, $dbh) = @_;

    my $level = $self->{+ISOLATION} // ($dialect->supports_isolation ? 'read committed' : 'server');
    my $base  = $level eq 'server' ? undef : uc $level;
    $dialect->check_isolation($base);
    my $start = $dialect->session_isolation_level;
    $dialect->init_session($dbh, $self->{+TIME_ZONE}, defined($base) && $base ne ($start // '') ? $base : undef);

    # Seeded here, not in init_session(), so a subclass that overrides init_session() keeps the tracking.
    $dialect->init_session_level($base // $start);
    return;
}

sub _forget_scans { %SCAN_CACHE = (); return }

# Returns the map from the scan cache, or scans and caches it. When $from is given, it is looked up before this
# connection's own key, so a clone can reuse its original's scan. _scan_key() then returns the cache key of the map.
sub _scanned_map {
    my $self = shift;
    my ($dialect, $dbh, $key, $rescan, $from) = @_;

    unless ($rescan) {
        for my $try (grep { defined } $from, $key) {
            next unless $SCAN_CACHE{$try};
            $self->{+SCAN_KEY} = $try;
            return $SCAN_CACHE{$try}->clone;
        }
    }

    my $map = DBIx::QuickORM::Map->new(tables => $dialect->scan($dbh));
    $SCAN_CACHE{$self->{+SCAN_KEY} = $key} = $map->clone if defined $key;
    return $map;
}

# Returns the scan cache key for this connection's map. Returns undef when the connection was given a map, or when the
# dialect has no scan key for the database. The ORM keeps the key, so a clone can look up the same scan.
sub _scan_key { $_[0]->{+SCAN_KEY} }

sub _error_handler {
    my $self = shift;
    my ($dialect, $txns) = @_;

    return sub {
        my ($msg, $h) = @_;
        my ($native, $state, $errstr) = ($h->err, $h->state, $h->errstr);
        $state = undef unless defined($state) && length($state);
        $dialect->_decode_error($msg, $errstr);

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
    my ($t, $values, $all) = @_;    # $all: the database's own default will not fill the key

    my @names;
    for my $name (@{$t->{pk} // []}) {
        next if exists $values->{$name};
        my $field = $t->{fields}->{$name};
        my $type  = $field->{orm_type};
        next unless $type && $type->can('generate_key_value');

        my $mode = $field->{generate} // 'prefer_db';
        next if $mode eq 'none' || (!$all && $mode eq 'prefer_db' && $field->{db_fills} && $self->{+DIALECT}->supports_returning_insert($t));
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
    my ($values, $names, $budget, $limit) = @_;

    $limit //= $self->{+DIALECT}->bind_limit;
    my $rows    = $self->{+DIALECT}->insert_rows_limit;
    my $plain   = '(' . join(', ' => ('?') x @$names) . ')';
    my @batches = ([[], [], 0, 0]);
    for my $row (@$values) {
        my ($places, $binds, $marked) = $self->_value_sql($row, @$names);
        my $place = $marked          ? '(' . join(', ' => @$places) . ')' : $plain;
        my $size  = defined($budget) ? $self->_row_bytes($place, $binds)  : 0;
        my $last  = $batches[-1];
        my $full  = @{$last->[1]} + @$binds > $limit || (defined($budget) && $last->[3] + $size > $budget) || (defined($rows) && @{$last->[0]} >= $rows);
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
my %PARAMS = (insert => \%INSERT_ARGS, insert_many => \%INSERT_MANY_ARGS, update_row => \%UPDATE_ARGS, delete_row => \%DELETE_ARGS, refresh_row => \%REFRESH_ARGS, find_many => \%FIND_MANY_ARGS, upsert => \%UPSERT_ARGS, upsert_many => \%UPSERT_MANY_ARGS);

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

my %RETURNING_OP = (
    insert      => 'insert',
    update      => 'update',
    upsert      => 'upsert',
    delete      => 'delete',
    insert_many => 'insert',
    update_row  => 'update',
    upsert_many => 'upsert',
);

# True when the database can return the rows of the write. An upsert needs it for both an insert and an update. $t is
# the table's record.
sub _supports_returning {
    my $self = shift;
    my ($op, $t) = @_;
    my $dialect = $self->{+DIALECT};
    $op = $RETURNING_OP{$op};
    return $dialect->supports_returning_delete($t) ? 1 : 0 if $op eq 'delete';
    return 0                                               if $op ne 'update' && !$dialect->supports_returning_insert($t);
    return 1                                               if $op eq 'insert';
    return $dialect->supports_returning_update($t) && !$dialect->update_returning_refused($t, $self->_map) ? 1 : 0;
}

# Decides how a write gets its rows back. Returns one of:
#   returning, load_txn (a SELECT by key in the write's transaction), as_given (not read back), void (no rows returned)
# If only RETURNING can read the write back, it may instead return (undef, $error), or ($how, undef, $warning).
# $rows are the rows given, or the changes of an update.
sub _read_back {
    my $self = shift;
    my ($name, $method, $table, $params, $rows) = @_;

    my $t    = ref($table) ? $table : $self->_table($table);
    my $mode = $t->{read_back} // $self->{+READ_BACK};
    if (exists $params->{read_back}) {
        ($mode, my $bad) = $self->_read_back_mode($params->{read_back});
        return (undef, $bad) if $bad;
    }
    my $op = $RETURNING_OP{$method};

    # Return 'returning' directly when all of these hold, as they do for most writes:
    #   - insert() or update_row() writes one row and returns it, and the mode is not 'off' or 'txn'
    #   - the key is one field, and its value is not sql() or another reference
    #   - the database has RETURNING for this write
    # The rest of this method would return the same, so this only saves time: about 5% of a write on SQLite.
    if (($method eq 'insert' || $method eq 'update_row') && $mode ne 'off' && $mode ne 'txn' && !$params->{void}) {
        my ($pk, $row) = ($t->{pk}, $rows->[0]);
        return 'returning' if $pk && @$pk == 1 && @$rows == 1 && ref($row) eq 'HASH' && !ref($row->{$pk->[0]}) && $self->_supports_returning($op => $t);
    }

    # An upsert always reads its row, since the row stored may hold more than the values given.
    if ($op ne 'upsert') {
        return 'void'     if $params->{void} || $params->{count};
        return 'as_given' if $mode eq 'off';
    }

    my $returning = $mode ne 'txn' && $self->_supports_returning($op => $t);
    my $why       = $self->_needs_returning($method, $t, $rows) or return $returning ? 'returning' : 'load_txn';
    my $what      = "$name() " . ($op eq 'insert' ? 'into' : 'of') . " '$t->{name}'";

    if ($returning && $mode ne 'strict') {
        return 'returning' if $mode eq 'full';
        return ('returning', undef, "$what works here only because this database has RETURNING: $why.\nread_back is 'compat', so this would croak on a database without it. Pass read_back => 'full' to allow it without this warning");
    }

    my $instead = "read_back => 'off' to get back the values as given" . ($method eq 'insert_many' ? ", or count => 1 to get the number of rows" : '');
    my $cause   = $mode eq 'strict' || $mode eq 'txn' ? "read_back is '$mode', which refuses that on every database" : "This database does not have it, and read_back is '$mode'";
    return (undef, "$what can return " . ($method eq 'insert_many' ? 'its rows' : 'its row') . " only through RETURNING: $why.\n$cause. Nothing was written. Pass $instead");
}

# Returns why only RETURNING can read the write's rows back, or undef when a SELECT by key can. The answer is the same
# on every database, so the code that warns on one is the code that croaks on another.
sub _needs_returning {
    my $self = shift;
    my ($method, $t, $rows) = @_;
    return undef if $RETURNING_OP{$method} eq 'upsert';

    # The write itself refuses bad or empty rows, and an update of a table with no primary key.
    my $pk   = $t->{pk};
    my @rows = map { blessed($_) && $_->can('row_data') ? $_->row_data : $_ } ref($rows) eq 'ARRAY' ? @$rows : ();
    return undef if !@rows || grep { ref($_) ne 'HASH' || !%$_ } @rows;
    return $method eq 'update_row' ? undef : 'the table has no primary key' unless $pk && @$pk;

    my $many = $method eq 'insert_many';

    for my $field (@$pk) {
        return "the primary key field '$field' is set with sql()" if grep { is_sql($_->{$field}) } @rows;
    }
    return undef if $method eq 'update_row' || (@$pk == 1 && !$many);

    my %made = map { $_ => 1 } $self->_key_generators($t, $rows[0], 1);
    for my $field (grep { !$made{$_} } @$pk) {
        next unless grep { !defined $_->{$field} } @rows;
        return $many ? "a row does not give the primary key field '$field'" : "the row does not give '$field', a field of the compound primary key";
    }
    return undef;
}

# Calls _read_back() when user code calls the Connection directly, and croaks or warns at that code's line. The ORM
# calls _read_back() itself, so it can report its own caller's line.
sub _read_back_how {
    my $self = shift;
    my ($method, @args) = @_;
    my ($how, $refused, $warning) = $self->_read_back($method, $method, @args);
    croak $refused if $refused;
    carp $warning  if $warning;
    return $how;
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
# it when the field is first read. A primary key field is not left out: a key that was given is not filled, and one that
# was not given comes back as NULL.
sub _insert_read_back_fields {
    my $self    = shift;
    my ($table) = @_;
    my $t       = $self->_table($table);
    my $fields  = $t->{fields};
    my %is_pk   = map { $_ => 1 } @{$t->{pk} // []};
    return [grep { $is_pk{$_} || !$fields->{$_}->{db_fills_after_insert} } @{$self->_read_back_fields(@_)}];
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

sub _run_plain {
    my $self = shift;
    my ($sql, $values) = @_;

    $self->guard_statement($sql);
    $self->{+DIALECT}->text_to_db($sql, @$values);
    my $sth = $self->{+DBH}->prepare($sql);
    $sth->execute(@$values);

    return $sth;
}

# True when the dialect writes UUIDs in upper case, cached at open for the UUID type (see uuid_case() on the dialect).
sub _uuid_upper { $_[0]->{+UUID_UPPER} }

# DBD::mysql's ping() opens a new session on a handle that was disconnected, and returns true.
sub _ping { my $dbh = $_[0]->{+DBH}; $dbh->{Active} && $dbh->ping }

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
            warn "Cancelling the async query pending on the connection failed: $err" if $self->_ping;
        }
    }
    delete $self->{+TEMPS};    # the session drops them, so no DROP is sent
    if (my $root = $self->{+TXNS}->[0]) {
        for my $txn (@{$self->{+TXNS}}) {
            $txn->{failed} //= $why;
            $txn->{closed} = $why;
        }
        unless (eval { $self->{+DIALECT}->rollback_root($self); 1 }) {
            my $err = $@;
            warn "Rolling back the transaction opened at " . $root->opened_at . " failed: $err" if $self->_ping;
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

sub _do { $_[0]->execute({}, $_[1], []) }

# Called when reading the first result of caller-written SQL fails. Later results are read first. If the statement
# returns no result set, as an UPDATE does, this croaks with a message that says so. The driver's error is appended,
# and the trace points at the caller's line. Any other error is rethrown as it is.
sub _fetch_failed {
    my $self = shift;
    my ($sth, $sql, $err) = @_;
    my $rows = eval { $sth->{NUM_OF_FIELDS} };
    die $err if $rows;
    chomp(my $why = "$err");
    confess "The SQL returns no result set to read. With several statements, only the first statement's result is read (the last one's on PostgreSQL), and that statement must be a query. Run SQL that writes with bulk_write() on the connection.\nThe database error: $why";
}

# The dialect checks the level itself, with check_isolation(). 'server' leaves the level at the session's level.
sub _isolation {
    my $self = shift;
    my ($level) = @_;
    return lc $level if defined($level) && !ref($level) && length $level;
    confess "'isolation' must be a level name, such as 'read committed', or 'server'";
}

sub _begin {
    my $self = shift;
    my ($caller, $level) = @_;

    my $txns    = $self->{+TXNS};
    my $dialect = $self->{+DIALECT};
    my $name    = 'qorm_txn_' . ++$self->{+TXN_COUNT};
    if (@$txns) {
        confess "The " . $dialect->name . " dialect has no savepoints, so transactions cannot be nested" unless $dialect->supports_savepoints;
        $self->_do($dialect->savepoint_sql($name));
        $self->lookup->push_level;
        $self->row_states->push_level;
    }
    else {
        $level //= $self->{+ISOLATION} // ($dialect->supports_isolation ? 'read committed' : 'server');
        $dialect->begin_root($self, $level eq 'server' ? undef : uc $level);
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
        my $rb_err = $@;
        warn "Rolling back the transaction opened at " . $txn->opened_at . " after its block threw an exception failed: $rb_err" if $txn->depth == 1;
        $self->_abandon($txn, $rb_err);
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
        $self->{+DIALECT}->rollback_root($self);
    }
    else {
        my $dialect = $self->{+DIALECT};
        $self->_do($_) for $dialect->rollback_to_savepoint_sql($txn->name), $dialect->release_savepoint_sql($txn->name);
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
    $self->_abandon($txn, $err);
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

# $err is the error from the failed rollback. When a savepoint's rollback fails, the enclosing levels are marked
# failed, because the database may have ended the whole transaction, as SQL Server, MySQL and MariaDB do on a deadlock,
# and opened a new one at the next statement.
sub _abandon {
    my $self = shift;
    my ($txn, $err) = @_;
    $self->_drop_levels($txn, 1);
    if (defined $err) {
        chomp(my $why = "$err");
        $_->{failed} //= "Rolling back the transaction opened at " . $txn->opened_at . " failed: $why" for @{$self->{+TXNS}};
    }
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
    my $sth = $source ? $self->execute($source->field_records, $sql, $self->_resolve_binds($source, $binds)) : $self->_do($sql);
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
