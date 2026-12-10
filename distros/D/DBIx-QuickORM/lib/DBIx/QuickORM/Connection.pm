package DBIx::QuickORM::Connection;
use strict;
use warnings;

our $VERSION = '0.000035';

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
};

# Scans by scan_cache_key, as maps that are only ever cloned (see "The scan cache").
my %SCAN_CACHE;

# Connections with an async query pending, so a forked child can release them at exit (see END).
my %PENDING;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Connection - One database handle and the state tied to it.

=head1 DESCRIPTION

A connection holds one database handle, its dialect, its open transactions,
and the lookup table of canon rows. It runs the ORM's CRUD operations on plain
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

The ORM replaces the whole connection when it replaces the handle, as in a forked child. The new connection has no transaction and an empty lookup table.

=item 2.

Every database error on the handle is thrown as a L<DBIx::QuickORM::Exception::DB>.

=item 3.

Rows the connection reads go through C<ingest()> on the lookup table. A row it writes replaces that row's lookup table entry.

=item 4.

If you pass a row object where row data is expected, the connection reads it through C<row_data()>.

=item 5.

The rules every CRUD operation shares (C<raw>, value markers, C<RETURNING>) are in L<DBIx::QuickORM/"CRUD operations">.

=back

=head2 The scan cache

The first scan of a database in a process is kept. A later connection built
without C<db_map> starts from a copy, so each database is scanned once per
process.

=over 4

=item * The cache does not see a table changed after the scan. Pass C<< rescan => 1 >> to C<new()>, or restart the process.

=item * The cache key comes from C<scan_cache_key()> on the dialect. It holds the driver, DSN, user, and namespace, plus what the dialect adds (PostgreSQL adds the resolved server, user, and search path, among others).

=item * PostgreSQL caches nothing for a session that already has temporary tables.

=item * An in-memory SQLite or DuckDB database is never cached.

=item * The cache holds no handle, so a forked child uses it too.

=back

=head1 ATTRIBUTES AND METHODS

=over 4

=item $conn = DBIx::QuickORM::Connection->new(dbh => $dbh)

=item $conn = DBIx::QuickORM::Connection->new(dbh => $dbh, %OPTS)

Builds a connection around a DBI handle. Scans the database for its map
unless given one.

B<Arguments:>

=over 4

=item * dbh => $dbh - Required: A DBI handle with C<RaiseError> and C<AutoCommit> on, and no transaction open.

=item * dialect => $class_or_object - Optional: A dialect to use in place of the driver's, in any form C<for_dbh()> in L<DBIx::QuickORM::Dialect> takes.

=item * db_map => $map - Optional: A L<DBIx::QuickORM::Map>. Default: the map from scanning the database.

=item * rescan => $bool - Optional: Scan the database again and refresh the scan cache. The connection does not keep this option.

=item * time_zone => $tz - Optional: The session time zone. Default C<UTC>.

=item * datetime_parsers => \@parsers - Optional: Parsers for the DateTime type. Default none.

=item * retain_cache => $bool - Optional: Passed to the lookup table as C<retain>. Default 0.

=item * lookup_class => $class - Optional: The lookup table class. Default L<DBIx::QuickORM::LookupTable::Identity>.

=item * enforce_canon => $bool - Optional: The default for C<enforce_canon> in C<update_row()> and C<delete_row()> outside a transaction. Default 1.

=item * debug => $debug - Optional: A L<DBIx::QuickORM::Debug>.

=item * isolation => $level - Optional: The level a root transaction opens at, as C<txn()> takes it.

=back

    use DBI;
    use DBIx::QuickORM::Connection;

    my $dbh  = DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1});
    my $solo = DBIx::QuickORM::Connection->new(dbh => $dbh);
    my $row  = $solo->insert(users => {name => 'Solo', prefs => '{"theme":"dark"}'});

B<NOTES:>

=over 4

=item 1.

Without an ORM, no field has a type, so C<prefs> takes JSON text.

=item 2.

C<new()> turns C<PrintError> off and C<AutoInactiveDestroy> on, and the dialect sets up the session.

=item 3.

Croaks if the handle has no current schema or database.

=item 4.

Croaks if given C<retain_cache> with a lookup table class that does not cache.

=back

=item $dbh = $conn->dbh

Returns the DBI database handle the connection wraps.

=item $map = $conn->db_map

Returns the L<DBIx::QuickORM::Map> of the tables this connection sees.

B<NOTES:>

=over 4

=item 1.

The connection holds its own C<shallow_copy()> of the map, so its temporary tables never reach another connection.

=back

=item $tz = $conn->time_zone

Returns the session time zone as a string, C<UTC> unless another was given.

=item \@parsers = $conn->datetime_parsers

Returns an arrayref of the parsers the DateTime type tries, empty unless some were given.

=item $bool = $conn->retain_cache

Returns true if the lookup table keeps canon rows outside a transaction after nothing else holds them.

=item $class = $conn->lookup_class

Returns the name of the lookup table class as a string, L<DBIx::QuickORM::LookupTable::Identity> unless another was given.

=item $bool = $conn->enforce_canon

Returns true if C<update_row()> and C<delete_row()> croak outside a transaction when given row data that is not canonical.

B<NOTES:>

=over 4

=item 1.

Inside a transaction, C<update_row()> and C<delete_row()> always check, unless you pass C<< enforce_canon => 0 >>.

=back

=item $level = $conn->isolation

Returns the level a root transaction opens at as a lowercase string, or undef if none was given.

B<NOTES:>

=over 4

=item 1.

When no level was given, a root transaction opens at C<read committed> if the dialect C<supports_isolation()>, and at the server's default otherwise.

=back

=item $debug = $conn->debug

Returns the L<DBIx::QuickORM::Debug> given to C<new()>, or undef if none was given.

=item $dialect = $conn->dialect

Returns the L<DBIx::QuickORM::Dialect> object the connection uses.

=item $ns = $conn->namespace

Returns the name of the current schema or database of the handle as a string.

=item $pid = $conn->pid

Returns the ID of the process that opened the connection, or 0 once C<disconnect()> or C<reconnect()> on the ORM, or a failed ping, has closed it.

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

Sets the parsers the DateTime type tries.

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

=item $lookup = $conn->lookup

Returns the lookup table, an instance of C<lookup_class()>, building it on first use.

=back

=cut

sub lookup {
    my $self = shift;
    return $self->{+LOOKUP} //= $self->{+LOOKUP_CLASS}->new(connection => $self);
}

=pod

=over 4

=item $rs = $conn->row_states

Returns the L<DBIx::QuickORM::RowState> that tracks row states, building it on first use.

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

Croaks when the primary key cannot be found, unless the row is deleted or not in the database.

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

Returns undef while the row data is canonical. Otherwise it returns a hashref saying why it is not.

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

=item $data = $conn->insert($table, \%fields, raw => $bool, as_given => $bool, void => $bool)

Inserts one row and returns its row data, which is now the lookup table's entry.

B<Arguments:>

=over 4

=item 1.

$table - Required: The table name.

=item 2.

\%fields - Required: The values to insert.

=back

=over 4

=item * raw => $bool - Optional: The values are already in database form.

=item * as_given => $bool - Optional: Return the values given plus the generated key, without reading the row back.

=item * void => $bool - Optional: Send no C<RETURNING>, and store and return nothing.

=back

    my $ann = $conn->insert(users => {name => 'Ann'});    # every field, the generated id included

    my $bo = $conn->insert(
        users => {
            name  => 'Bo',
            prefs => '{"theme":"dark"}',
        },
        raw => 1,
    );

    my $cy = $conn->insert(users => {name => 'Cy'}, as_given => 1);    # {id => $new_id, name => 'Cy'}

    $conn->insert(users => {name => 'Di'}, void => 1);

B<NOTES:>

=over 4

=item 1.

For a table without a primary key, it returns the row without storing it.

=item 2.

With C<as_given> the result is never stored.

=item 3.

C<void> is what the ORM passes in void context.

=back

=back

=cut

my %INSERT_ARGS = map { $_ => 1 } qw/raw void as_given/;

sub insert {
    my $self = shift;
    my ($table, $fields, %params) = @_;

    $self->_check_params(insert => \%INSERT_ARGS, \%params);
    my $t      = $self->_table($table);
    my $values = $self->_row_data($fields);
    confess "insert() into '$table' needs at least one field" unless %$values;
    my $generated = $self->_generate_keys($t, $values);
    $values = {%{$self->deflate($table, $values, raw => $params{raw})}, %{$self->deflate($table, $generated)}};
    my @names = sort keys %$values;

    my $void      = $params{void};
    my $as_given  = $params{as_given};
    my $dialect   = $self->{+DIALECT};
    my $pk        = $t->{pk} && @{$t->{pk}} ? $t->{pk} : undef;
    my $returning = !$void   && ($pk || !$as_given) && $dialect->supports_returning_insert;
    my $given_pk  = $pk      && !grep { !defined($values->{$_}) || is_sql($values->{$_}) } @$pk;
    unless ($void || $returning) {
        confess "insert() into '$table' has nothing to return, since the table has no primary key and the database cannot return the row. Call it in void context" unless $pk || $as_given;
        confess "insert() into '$table' needs every primary key field, since the database cannot return a compound key it generates" if $pk && !$given_pk && @$pk > 1;
    }

    my ($places, $binds, $marked) = $self->_value_sql($values, @names);
    my $shape = $marked ? undef : join("\0" => 'insert', $table, ($returning ? ($as_given ? 'pk' : 'all') : ''), @names);
    my $sql   = $self->_statement(
        $shape,
        sub {
            my $sql = 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @names) . ') VALUES (' . join(', ' => @$places) . ')';
            $returning ? $sql . $self->_returning_sql($as_given ? $pk : $self->_insert_read_back_fields($table, @names)) : $sql;
        }
    );
    my $sth = $self->_run($t->{fields}, $sql, $binds, undef, defined $shape);
    return if $void;

    my $data = $returning ? $self->_fetch($t->{fields}, $sth)->[0] : undef;
    if ($pk && !$data && $given_pk) {
        $data = $self->_plain({map { $_ => $values->{$_} } @$pk});
    }
    elsif ($pk && !$data) {
        # Only MySQL gets here (no RETURNING). DBD::MariaDB gives 0 when the insert
        # generated no key, and AUTO_INCREMENT never generates 0, so 0 is "none".
        my $id = $dialect->last_insert_id($self->{+DBH}, $table, $pk->[0]) or confess "insert() into '$table' did not give a value for the primary key '$pk->[0]', and the database generated none";
        $data = {$pk->[0] => $id};
    }

    my $lookup = $self->lookup;
    my $out;
    if ($as_given) {
        my %copy = map { $_ => $values->{$_} } grep { !is_sql($values->{$_}) } @names;
        $out = {%{$self->_plain(\%copy)}, %{$data // {}}};
    }
    else {
        $out = $pk ? $lookup->store($table, $data) : $data;
    }

    $self->row_states->mark_inserted($out);
    return $out;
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

\@rows - Required: A hashref of values per row.

=back

=over 4

=item * raw => $bool - Optional: The values are already in database form.

=item * count => $bool - Optional: Return how many rows went in, and store nothing.

=item * void => $bool - Optional: Return and store nothing.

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

The batching and the transaction around it are as L<DBIx::QuickORM/"CRUD operations"> describes.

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
    my @values = map { $self->_row_data($_) } @$rows;
    my @names  = sort keys %{$values[0]};
    confess "insert_many() into '$table' needs at least one field in each row" unless @names;

    for my $i (1 .. $#values) {
        my $v = $values[$i];
        confess "insert_many() into '$table' needs the same fields in every row, but row $i differs from the first" unless keys(%$v) == @names && !grep { !exists $v->{$_} } @names;
    }

    $self->_check_fields($table, @names);
    my $fields  = $t->{fields};
    my $dialect = $self->{+DIALECT};

    # The keys to generate and the column list are decided once, since every row has the first row's fields. A
    # format hint's result is used as it comes, so formatted columns keep the per-row deflate exactly as it was.
    my @gen  = $self->_key_generators($t, $values[0]);
    my @cols = sort(@names, @gen);
    my $per  = int($dialect->bind_limit / @cols) || 1;

    my $pk      = $t->{pk}   && @{$t->{pk}} ? $t->{pk} : undef;
    my $sql_ret = $returning && $dialect->supports_returning_insert;
    my $into    = 'INSERT INTO ' . $dialect->quote_identifier($table) . ' (' . join(', ' => map { $dialect->quote_identifier($_) } @cols) . ') VALUES ';
    my $ret     = $sql_ret ? $self->_returning_sql($self->_insert_read_back_fields($table, @cols)) : '';
    my $place   = '(' . join(', ' => ('?') x @cols) . ')';

    # The bytes of values a statement may hold, where the database limits them (MySQL's packet), less its SQL.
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

    # A marker or a column with bind attributes (a binary field) batches every row by its actual binds, through
    # _batches as before. Each statement then goes through _run_plain when it holds only plain values.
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
        # A marker may leave a placeholder for _run's binding to treat as NULL, or need a bind attribute, so only
        # statements without one go through _run_plain.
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

    # Without RETURNING each row is its primary key, taken from the given values.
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
    for (@$values) {    # $_ is this call's copy of the row while user code runs, as it was under the old map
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

        # While a type deflates, $_ is the field's name, as it was under the old map over the names.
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

        # Generated keys deflate in the order of a hash built as _generate_keys builds one, as they always did.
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
            # One join is far cheaper than a length() per value. A NULL counts as empty. Rows with markers are batched again by _batches(), which measures their values.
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

=item * cas => \@fields - Optional: Write only while the database still holds these fields' values from C<\%data>.

=item * auto_cas => $bool - Optional: Apply C<cas> to every changed field that C<\%data> holds.

=item * enforce_canon => $bool - Optional: Croak when C<\%data> is not canonical. Default: 1 in a transaction, otherwise the C<enforce_canon> attribute.

=item * raw => $bool - Optional: The values are already in database form.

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

Croaks if you set a primary key field with C<sql()> on a database where C<UPDATE> has no C<RETURNING>.

=back

=back

=cut

my %UPDATE_ARGS = map { $_ => 1 } qw/enforce_canon cas auto_cas raw/;

sub update_row {
    my $self = shift;
    my ($table, $data, $changes, %params) = @_;

    $self->_check_params(update_row => \%UPDATE_ARGS, \%params);
    my $t = $self->_table($table);
    $data = $self->_row_data($data);
    confess "update_row() needs a hashref of at least one change" unless ref($changes) eq 'HASH' && %$changes;
    my @set = sort keys %$changes;

    my $pk = $self->_pk_values($table, $data, $params{raw});
    $self->_enforce_canon($table, $data, $params{enforce_canon});
    my $where = {%{$self->deflate($table, {$self->_cas_values($table, $data, $changes, \%params)}, raw => $params{raw})}, %$pk};
    $changes = $self->deflate($table, $changes, raw => $params{raw});

    my $dialect   = $self->{+DIALECT};
    my $returning = $dialect->supports_returning_update;
    my @sql_pk    = grep { is_sql($changes->{$_}) } keys %$pk;
    confess "update_row() cannot set the primary key of '$table' with sql() on a database without RETURNING for UPDATE, since the new key could not be known" if @sql_pk && !$returning;

    # Fields the row already holds come back too, so an update keeps what the row read (its JSON, say). When the
    # row holds and writes only default fields, that is the default list itself.
    my $back = [];
    if ($returning) {
        my $default = $self->_default_field_set($table);
        $back = defined(first { !$default->{$_} } @set, keys %$data) ? $self->_read_back_fields($table, @set, sort grep { $t->{fields}->{$_} } keys %$data) : $self->_default_fields($table);
    }

    my ($where_sql, $where_binds, $where_marked) = $self->_where_sql($where);
    my ($places, $set_binds, $marked)            = $self->_value_sql($changes, @set);
    my $shape = $marked || $where_marked ? undef : join("\0" => 'update', $table, @set, $where_sql, 'returning', @$back);
    my $sql   = $self->_statement(
        $shape,
        sub {
            my $sql = 'UPDATE ' . $dialect->quote_identifier($table) . ' SET ' . join(', ' => map { $dialect->quote_identifier($set[$_]) . " = $places->[$_]" } 0 .. $#set) . " WHERE $where_sql";
            $returning ? $sql . $self->_returning_sql($back) : $sql;
        }
    );
    my $sth = $self->_run($t->{fields}, $sql, [@$set_binds, @$where_binds], undef, defined $shape);

    my $new;
    if ($returning) {
        $new = $self->_fetch($t->{fields}, $sth)->[0] or return undef;
    }
    else {
        return undef unless $sth->rows > 0;
        $new = $self->_plain({map { $_ => exists($changes->{$_}) ? $changes->{$_} : $pk->{$_} } keys %$pk});
    }

    my $out = $self->lookup->update_entry($table, $self->_plain($pk), $data, $new);
    $self->row_states->carry_inserted($data, $out);
    return $out;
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

=item * enforce_canon => $bool - Optional: As for C<update_row()>.

=item * raw => $bool - Optional: The key is already in database form.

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
    my $pk = $self->_pk_values($table, $data, $params{raw});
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

=item * cache => $bool - Optional: Set it to 0 to read the database even when the lookup table holds the row.

=item * db => $bool - Optional: Set it to 0 to read only the lookup table.

=item * fields => \@fields - Optional: Read only these fields and the primary key.

=item * raw => $bool - Optional: The key is already in database form.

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

Without C<fields> it reads the default fields plus the fields C<$pk> holds, so a refreshed row keeps what it read.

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

    # A plain value for a single untyped primary key, with no options: the lookup key is the value as given, so
    # deflating the key, building the lookup key and building the SQL are skipped.
    my $fast = !%params && defined($data) && !ref($data) ? $self->_find_key($table) : undef;
    if ($fast) {
        $t      = $fast->{table};
        $pk     = {$fast->{field} => $data};
        @select = @{$fast->{select}};
    }
    else {
        $self->_check_params(refresh_row => \%REFRESH_ARGS, \%params);
        $t     = $self->_table($table);
        $pk    = $self->_pk_values($table, $data, $params{raw});
        $cache = $params{cache} // 1;
        $db    = $params{db}    // 1;
        confess "refresh_row() needs 'cache' or 'db' to be true" unless $cache || $db;

        my $fields = $params{fields};
        confess "'fields' must be an arrayref of field names" if defined($fields) && ref($fields) ne 'ARRAY';
        $self->_check_fields($table, @$fields)                if $fields;

        # Without 'fields', the fields the given row data holds are read too, so a refresh keeps what the row read.
        $given = blessed($data) && $data->can('row_data') ? $data->row_data : ref($data) eq 'HASH' ? $data : undef;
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

    $self->row_states->mark_deleted($given) if $given;
    $lookup->gone($table, $self->_plain($pk));
    return undef;
}

sub _find_key {
    my $self = shift;
    my ($table) = @_;

    return undef unless defined($table) && length($table);    # refresh_row's own checks report it

    my $keys = $self->{+FIND_KEYS} //= {};
    return $keys->{$table} if exists $keys->{$table};

    my $t = $self->_map->table_ref($table) or return undef;    # so does an unknown table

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

$source - Required: A L<DBIx::QuickORM::Role::Source>. C<field_records()> on it decides how binds are sent and fields read.

=item 2.

$sql - Required: The query.

=item 3.

\@binds - Required: C<[$field, $value]> pairs. The field may be undef.

=back

=over 4

=item * async => $bool - Optional: Start the query and return at once, where the dialect C<supports_async()>.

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

Nothing is added to the lookup table. C<results()> on the source does that.

=item 2.

Call the C<collect> or C<cancel> code reference only once.

=item 3.

While an async query is pending, anything that would send SQL croaks, including an explicit rollback.

=item 4.

When an exception or an unfinished L<DBIx::QuickORM::Txn> forces a rollback, the rollback cancels the query first.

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
    return $self->_fetch($fields, $self->_run($fields, $sql, $binds)) unless $params{async};

    my ($dbh, $dialect) = @{$self}{+DBH, +DIALECT};
    confess "The " . $dialect->name . " dialect has no async queries" unless $dialect->supports_async;
    my $sth = $self->_run($fields, $sql, $binds, $dialect->async_prepare_attrs);
    weaken($PENDING{refaddr($self)} = $self);

    # The statement is freed as soon as the query is over, before another can start beside it.
    my $done    = sub { undef $sth; delete $self->{+BUSY}; delete $PENDING{refaddr($self)} };
    my $pending = {
        ready   => sub { $sth ? $dialect->async_ready($dbh, $sth) : 1 },
        collect => sub {
            die "This async query was cancelled when the transaction it ran in was rolled back, or its connection was closed\n" unless $sth;
            my $rows;
            my $ok  = eval { $dialect->async_result($dbh, $sth); $rows = $self->_fetch($fields, $sth); 1 };
            my $err = $@;
            $done->();
            die $err unless $ok;
            return $rows;
        },
        cancel => sub {
            return unless $sth;
            # finish(): the statement may be cached, and an active one makes disconnect() warn.
            my $ok  = eval { $dialect->cancel_async($dbh, $sth); 1 };
            my $err = $@;
            eval { $sth->finish };
            $done->();
            die $err unless $ok;
        },
    };
    $self->{+BUSY} = {sth => $sth, cancel => $pending->{cancel}};
    return $pending;
}

=pod

=over 4

=item $count = $conn->bulk_write($source, $sql, \@binds)

=item $count = $conn->bulk_write($source, $sql, \@binds, mark_deleted => 1, keys => [$select_sql, \@select_binds])

Runs an C<UPDATE> or C<DELETE> built elsewhere for a table source. Returns
the row count the database reports.

B<Arguments:>

=over 4

=item 1.

$source - Required: A L<DBIx::QuickORM::Role::Source> with a table.

=item 2.

$sql - Required: The statement.

=item 3.

\@binds - Required: As for C<select()>.

=back

=over 4

=item * mark_deleted => $bool - Optional: C<$sql> is a C<DELETE>, and held rows for the deleted keys are marked deleted.

=item * keys => [$select_sql, \@select_binds] - Optional: A C<SELECT> of the key fields with the same C<WHERE>. Required with C<mark_deleted> where C<DELETE> has no C<RETURNING> (MySQL).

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

With C<keys>, the C<SELECT> runs C<FOR UPDATE> before the C<DELETE>. Both run in a transaction of their own when none is open.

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
        return $sth->rows;
    }

    my $dialect = $self->{+DIALECT};
    if ($dialect->supports_returning_delete) {
        my $returning = join ', ' => map { $dialect->quote_identifier($_) } @{$self->_table($table)->{pk}};
        my $keys      = $self->_fetch($fields, $self->_run($fields, "$sql RETURNING $returning", $binds));
        $lookup->gone($table, $_) for @$keys;
        $lookup->forget($table);
        return scalar @$keys;
    }

    my $select = $params{keys};
    confess "bulk_write() needs 'keys' to mark deleted rows: the " . $dialect->name . " dialect has no RETURNING on DELETE" unless ref($select) eq 'ARRAY';
    my $run = sub {
        my $keys = $self->_fetch($fields, $self->_run($fields, "$select->[0] FOR UPDATE", $self->_resolve_binds($source, $select->[1])));
        my $sth  = $self->_run($fields, $sql, $binds);
        $lookup->gone($table, $_) for @$keys;
        $lookup->forget($table);
        return $sth->rows;
    };
    return @{$self->{+TXNS}} ? $run->() : $self->txn($run);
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

=item * retry => $n - Optional: Run the block up to C<$n> more times after a retriable L<DBIx::QuickORM::Exception::DB>. Root transaction only.

=item * isolation => $level - Optional: C<read uncommitted>, C<read committed>, C<repeatable read>, C<serializable>, or C<server>. Root transaction only.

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

A wrapper names its own caller:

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
    my $code = ref($_[0]) eq 'CODE' ? shift : (@_ % 2 && ref($_[-1]) eq 'CODE') ? pop : undef;    # the block comes first or last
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

These are the methods C<< $txn->commit >> and C<< $txn->rollback >> call.

    my $txn = $conn->txn;
    $conn->insert(users => {name => 'Mo'});
    $conn->commit_txn($txn);    # the same as $txn->commit

B<NOTES:>

=over 4

=item 1.

Both croak unless the transaction is open and innermost, in the process that opened it, with no async query pending.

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
    $self->_check_idle;    # Before the commit, whose failure would roll back.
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
        die $err if eval { $self->_unwind($txn); 1 };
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
    $self->_abandon($txn);         # as on a lost connection: no retry could succeed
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

The temporary table or view follows the transactions. If a transaction that rolls back created it, it is gone.

=item 2.

Bind values are deflated as C<where()> values are: by their field's type when it deflates query values, or when wrapped in C<inflated()>.

=item 3.

Croaks when the name is in the map, or was dropped in a transaction still open.

=item 4.

If reading it back or C<setup> fails, the table or view is dropped and the error is rethrown.

=back

=item $conn->drop_temp($name)

Drops a temporary table or view this connection created.

    $conn->drop_temp('popular');

B<NOTES:>

=over 4

=item 1.

In a transaction, the table or view is hidden at once, and a rollback brings it back. The outermost commit makes the drop final.

=item 2.

Croaks for a name this connection did not create.

=back

=item @names = $conn->temp_names

=item $kind = $conn->temp_kind($name)

=item $reason = $conn->temp_gone($name)

C<temp_names()> returns the temporary tables and views in the map, sorted.
C<temp_kind()> returns the kind of one, and C<temp_gone()> returns why one
ended.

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
    $entry->{record}  = $self->{+DB_MAP}->table($name);    # the object, so a rollback restores the same one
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

\@binds - Required: C<[$field, $value]> pairs, as for C<select()>.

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

Returns the values in database form, in a new hashref.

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
    my $fields = $self->_table($table)->{fields};
    $self->_check_fields($table, sort keys %$values);

    my $raw = $params{raw};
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

C<release_inherited()> also clears an async query the parent left pending.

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
    eval { $sth->finish; 1 } or warn $@;    # Against the released socket: it reads nothing of the parent's.
    return;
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

# A row's estimated size in the statement: its values twice over (escaping), a quote pair and separator each, and its SQL.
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

sub _resolve_binds {
    my $self = shift;
    my ($source, $binds) = @_;

    my $table  = $source->table // '';
    my $fields = $source->field_records;
    return [
        map {
            my ($name, $value) = @$_;
            my $field = defined($name) ? $fields->{$name} : undef;
            [$name, $self->_deflate_value($table, $name // '', $field, $value, _query_raw($field))]
        } @{$binds // []}
    ];
}

# Keyed by type class: whether its deflate_in_queries() is true.
my %DEFLATES_IN_QUERIES;

sub _query_raw {
    my ($field) = @_;
    my $type = $field ? $field->{orm_type} : undef;
    return 1 unless $type;
    return ($DEFLATES_IN_QUERIES{$type} //= $type->can('deflate_in_queries') && $type->deflate_in_queries ? 1 : 0) ? 0 : 1;
}

sub _check_params {
    my $self = shift;
    my ($name, $known, $params) = @_;
    my @unknown = sort grep { !$known->{$_} } keys %$params;
    confess "Unknown argument(s) to $name(): " . join(', ' => @unknown) if @unknown;
}

sub _table {
    my $self = shift;
    my ($table) = @_;
    confess "A table name is required" unless defined($table) && length($table);
    return $self->_map->table_ref($table) // confess "The table '$table' is not in the database map" . $self->_gone_note($table);
}

sub _check_fields {
    my $self = shift;
    my ($table, @fields) = @_;
    my $known = $self->_map->table_ref($table)->{fields};
    for my $field (@fields) {
        confess "The table '$table' has no field '$field'" unless $known->{$field};
    }
}

sub _pk_values {
    my $self = shift;
    my ($table, $pk, $raw) = @_;

    my $map    = $self->_map;
    my $values = $map->normalize_pk($table, $pk);
    my $fields = $map->pk($table);
    my $out    = $self->deflate($table, {map { $fields->[$_] => $values->[$_] } 0 .. $#$fields}, raw => $raw);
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
    my ($table, $data, $changes, $params) = @_;

    my $cas = $params->{cas} // [];
    confess "'cas' must be an arrayref of field names" unless ref($cas) eq 'ARRAY';
    my @fields = @$cas;
    push @fields => grep { exists $data->{$_} } keys %$changes if $params->{auto_cas};
    $self->_check_fields($table, @fields);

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

sub _read_back_fields {
    my $self = shift;
    my ($table, @names) = @_;
    my $default = $self->_default_fields($table);
    my %seen    = map { $_ => 1 } @$default;
    return [@$default, grep { !$seen{$_}++ } @names];
}

# A field the database fills after the insert would come back as it was before (SQLite's RETURNING runs before its
# triggers), so an insert leaves it out and the row reads it when first asked.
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
        my $field = defined($name) ? $fields->{$name}                                            : undef;
        my $attrs = $field         ? ($attrs_of{$field} //= [$dialect->bind_attrs($field)])->[0] : undef;    # once per field record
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

    # RELEASE SAVEPOINT reaches a failed level only after ROLLBACK TO it: commit_txn rolls a failed level back first.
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

sub _fetch {
    my $self = shift;
    my ($fields, $sth) = @_;

    my $dialect = $self->{+DIALECT};

    my @names = @{$sth->{NAME}};
    $dialect->text_from_db(@names);

    my @text = $dialect->text_columns($sth, $fields);

    # One fetchall_arrayref (a single XS call) beats a fetchrow_arrayref method call per row. Each fetched array is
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
        $self->_do($_) for $dialect->begin_sql($level eq 'server' ? undef : uc $level);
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
    confess "Cannot $action the transaction opened at $where: its connection has been closed"                          unless $self->{+PID};                      # closed in a forked child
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
    return $self->_do($statement) unless ref($statement);
    my ($source, $sql, $binds) = @$statement;
    $self->_run($source->field_records, $sql, $self->_resolve_binds($source, $binds));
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
