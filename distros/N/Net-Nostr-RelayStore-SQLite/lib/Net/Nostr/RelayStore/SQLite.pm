package Net::Nostr::RelayStore::SQLite;

use strictures 2;
use Carp qw(croak);
use DBI ();
use JSON ();
use Scalar::Util qw(blessed);
use Net::Nostr::Core 1.003001 ();
use Net::Nostr::_ConstructorArgs ();
use Net::Nostr::Event;
use Net::Nostr::Filter;
use Net::Nostr::RelayStore ();
use subs qw(dbh);
use Class::Tiny qw(dbh);

our $VERSION = '0.001000';

sub _check_handle {
    my ($dbh, $writing) = @_;
    croak 'dbh must be an active SQLite handle' unless $dbh->{Active};
    croak 'dbh requires RaiseError and no error handlers'
        unless $dbh->{RaiseError} && !$dbh->{HandleError} && !$dbh->{HandleSetErr};
    if ($writing) {
        croak 'SQLite transaction ended before commit'
            if $dbh->{AutoCommit} || $dbh->sqlite_get_autocommit;
    } else {
        # This also blocks reads of uncommitted data if cleanup failed.
        croak 'dbh must have AutoCommit enabled and no active transaction'
            unless $dbh->{AutoCommit} && $dbh->sqlite_get_autocommit;
    }
    return $dbh;
}

# With count_changes enabled SQLite returns a result set for DML.
# DBI can then report zero affected rows for a successful insert.
sub _check_row_counts {
    my ($dbh) = @_;
    croak 'SQLite PRAGMA count_changes must be OFF'
        if $dbh->selectrow_array('PRAGMA count_changes');
}

sub new {
    my $class = shift;
    my %args = Net::Nostr::_ConstructorArgs::normalize(@_);
    my @unknown = grep { $_ ne 'database' && $_ ne 'dbh' } keys %args;
    croak 'unknown argument(s): ' . join(', ', sort @unknown) if @unknown;
    croak 'supply exactly one of database or dbh' unless keys(%args) == 1;

    my $dbh = $args{dbh};
    if (exists $args{database}) {
        my $file = $args{database};
        croak 'database must be a nonempty SQLite filename without NUL or semicolon'
            unless defined($file) && !ref($file) && length($file) && $file !~ /[\0;]/;
        $dbh = DBI->connect("dbi:SQLite:dbname=$file", '', '',
            { RaiseError => 1, PrintError => 0, AutoCommit => 1 });
    }
    croak 'dbh must be a SQLite DBI handle'
        unless blessed($dbh) && $dbh->isa('DBI::db') && $dbh->{Driver}{Name} eq 'SQLite';
    _check_handle($dbh);
    _check_row_counts($dbh);
    return bless { dbh => $dbh, writing => 0 }, $class;
}

sub dbh {
    croak 'dbh is read-only' unless @_ == 1;
    return $_[0]->{dbh};
}

sub _db {
    my ($self) = @_;
    croak 'call deploy_schema before using the store' unless $self->{ready};
    return _check_handle($self->{dbh}, $self->{writing});
}

sub with_transaction {
    my ($self, $code) = @_;
    croak 'transaction callback must be a code reference' unless @_ == 2 && ref($code) eq 'CODE';
    croak 'nested transactions are not supported' if $self->{writing};
    $self->_db;
    return $self->_transaction($code);
}

sub _transaction {
    my ($self, $code) = @_;
    my $dbh = $self->{dbh};
    my $want = wantarray;
    my (@result, $result);
    local @{$dbh}{qw(RaiseError PrintError HandleError sqlite_use_immediate_transaction)}
        = (1, 0, undef, 1);
    local $self->{writing} = {};  # unique to this transaction, including across rollback
    local $self->{failed};
    $dbh->begin_work or die $dbh->errstr || 'begin_work failed';
    my $ok = eval {
        # DBD::SQLite starts BEGIN IMMEDIATE lazily. Acquire the writer
        # lock before any application decisions, even on an empty store.
        $dbh->selectrow_array('SELECT 1');
        croak 'SQLite transaction did not start' if $dbh->sqlite_get_autocommit;
        if (!defined $want) { $code->() }
        elsif ($want)       { @result = $code->() }
        else                { $result = $code->() }
        die $self->{failed} if defined $self->{failed};
        _check_handle($dbh, 1);
        $dbh->commit or die $dbh->errstr || 'commit failed';
        1;
    };
    if (!$ok) {
        my $error = $@;
        # DBI may reset AutoCommit on a failed commit while SQLite still
        # owns the write lock. Native methods require a live handle.
        if ($dbh->{Active}) {
            eval {
                if (!$dbh->{AutoCommit}) { $dbh->rollback }
                elsif (!$dbh->sqlite_get_autocommit) { $dbh->do('ROLLBACK') }
            };
        }
        die $error;
    }
    return $want ? @result : $result;
}

sub _write {
    my ($self, $code) = @_;
    my $dbh = $self->_db;
    _check_row_counts($dbh);
    return scalar $self->with_transaction($code) unless $self->{writing};
    # A caught failure in a multi-statement operation must still abort
    # the transaction, e.g. after inserting the body but before its tags.
    my $result;
    my $ok = eval { $result = $code->(); 1 };
    if (!$ok) {
        $self->{failed} = $@;
        die $self->{failed};
    }
    return $result;
}

sub deploy_schema {
    my ($self) = @_;
    my $dbh = $self->{dbh};
    _check_handle($dbh);
    _check_row_counts($dbh);
    $self->{ready} = 0;
    $self->_transaction(sub {
        if ($dbh->selectrow_array(q{SELECT 1 FROM sqlite_master WHERE name = 'nostr_schema'})) {
            my $versions = $dbh->selectcol_arrayref('SELECT version FROM nostr_schema');
            croak 'unsupported Nostr schema version' unless @$versions == 1 && $versions->[0] eq '1';
            my %objects = map { $_->[0] => $_->[1] } @{$dbh->selectall_arrayref(
                q{SELECT name, type FROM sqlite_master WHERE name GLOB 'nostr_*'})};
            for my $index (qw(nostr_time nostr_kind nostr_author nostr_coordinate nostr_event_tags)) {
                croak "missing index $index" unless ($objects{$index} // '') eq 'index';
            }
            croak 'missing trigger nostr_delete_tags' unless ($objects{nostr_delete_tags} // '') eq 'trigger';
            $dbh->do('SELECT id, pubkey, kind, created_at, d_tag, body FROM nostr_events LIMIT 0');
            $dbh->do('SELECT name, value, created_at, event_id FROM nostr_tags LIMIT 0');
            return;
        }

        $dbh->do('CREATE TABLE nostr_schema (version INTEGER NOT NULL)');
        $dbh->do(q{CREATE TABLE nostr_events (
            id TEXT NOT NULL PRIMARY KEY, pubkey TEXT NOT NULL, kind INTEGER NOT NULL,
            created_at INTEGER NOT NULL CHECK(typeof(created_at) = 'integer'),
            d_tag TEXT, body TEXT NOT NULL
        )});
        $dbh->do('CREATE INDEX nostr_time ON nostr_events (created_at DESC, id)');
        $dbh->do('CREATE INDEX nostr_author ON nostr_events (pubkey, created_at DESC, id)');
        $dbh->do('CREATE INDEX nostr_kind ON nostr_events (kind, created_at DESC, id)');
        $dbh->do('CREATE INDEX nostr_coordinate ON nostr_events (pubkey, kind, d_tag, created_at DESC, id)');
        $dbh->do(q{CREATE TABLE nostr_tags (
            name TEXT NOT NULL, value TEXT NOT NULL,
            created_at INTEGER NOT NULL, event_id TEXT NOT NULL,
            PRIMARY KEY (name, value, created_at DESC, event_id)
        ) WITHOUT ROWID});
        $dbh->do('CREATE INDEX nostr_event_tags ON nostr_tags (event_id)');
        # Do not change the connection-wide foreign_keys setting.
        $dbh->do(q{CREATE TRIGGER nostr_delete_tags AFTER DELETE ON nostr_events
            BEGIN DELETE FROM nostr_tags WHERE event_id = OLD.id; END});
        $dbh->do('INSERT INTO nostr_schema (version) VALUES (1)');
    });
    $self->{ready} = 1;
    return 1;
}

sub event_count {
    return scalar $_[0]->_db->selectrow_array('SELECT count(*) FROM nostr_events');
}

# ASCII JSON is independent of the borrower's sqlite_string_mode. Encode
# indexed strings too, preserving embedded NULs and exact Unicode equality.
my $json = JSON->new->ascii->allow_nonref;
sub _value { return $json->encode("$_[0]") }

sub store {
    my ($self, $event) = @_;
    croak 'store requires one Net::Nostr::Event'
        unless @_ == 2 && blessed($event) && $event->isa('Net::Nostr::Event');
    my $time = $event->created_at;
    $time =~ s/\A0+(?=[0-9])//;
    croak 'created_at must fit a non-negative SQLite integer'
        unless $time =~ /\A[0-9]{1,19}\z/ && (length($time) < 19 || $time le '9223372036854775807');
    my $dbh = $self->_db;
    return $self->_write(sub {
        my $d = $event->is_addressable ? _value($event->d_tag)
              : $event->is_replaceable ? _value('') : undef;
        # Older SQLite versions evaluate the CHECK on a text-bound
        # parameter before applying the column's integer affinity.
        my $rows = $dbh->do(q{
            INSERT INTO nostr_events (id, pubkey, kind, created_at, d_tag, body)
            VALUES (?, ?, ?, CAST(? AS NUMERIC), ?, ?) ON CONFLICT(id) DO NOTHING
        }, undef, $event->id, $event->pubkey, $event->kind, $time,
            $d, $json->encode($event->to_hash));
        return 0 if $rows == 0;

        my $insert;
        for my $tag (@{$event->_tags}) {
            next unless @$tag >= 2 && $tag->[0] =~ /\A[a-zA-Z][a-zA-Z0-9_]*\z/;
            $insert //= $dbh->prepare(q{
                INSERT INTO nostr_tags (name, value, created_at, event_id)
                VALUES (?, ?, ?, ?) ON CONFLICT DO NOTHING
            });
            $insert->execute($tag->[0], _value($tag->[1]), $time, $event->id);
        }
        return 1;
    });
}

sub _decode {
    my ($id, $body) = @_;
    my $fields = $json->decode($body);
    croak 'invalid stored event' unless ref($fields) eq 'HASH'
        && !grep { !exists $fields->{$_} } qw(id pubkey kind created_at content tags sig);
    croak 'inconsistent stored event' unless defined $fields->{id} && $fields->{id} eq $id
        && defined $fields->{created_at} && defined $fields->{tags};
    return Net::Nostr::Event->new($fields);
}

sub get_by_id {
    my ($self, $id) = @_;
    my ($body) = $self->_db->selectrow_array('SELECT body FROM nostr_events WHERE id = ?', undef, $id);
    return defined $body ? _decode($id, $body) : undef;
}

sub _latest {
    my ($self, $pk, $kind, $d) = @_;
    my $dbh = $self->_db;
    # An application SELECT on a borrowed handle can pin an old WAL
    # snapshot even with AutoCommit enabled. Never authorize from it.
    croak 'active statement may hold an obsolete SQLite snapshot'
        if !$self->{writing} && $dbh->{ActiveKids};
    my @row = $dbh->selectrow_array(q{
        SELECT id, body FROM nostr_events WHERE pubkey = ? AND kind = ? AND d_tag = ?
        ORDER BY created_at DESC, id LIMIT 1
    }, undef, $pk, $kind, _value($d));
    return @row ? _decode(@row) : undef;
}

sub find_replaceable {
    my ($self, $pk, $kind) = @_;
    return undef unless $kind == 0 || $kind == 3 || ($kind >= 10000 && $kind < 20000);
    return $self->_latest($pk, $kind, '');
}

sub find_addressable {
    my ($self, $pk, $kind, $d) = @_;
    return undef unless $kind >= 30000 && $kind < 40000;
    return $self->_latest($pk, $kind, $d);
}

sub delete_by_id {
    my ($self, $id) = @_;
    return $self->_write(sub {
        my $event = $self->get_by_id($id) or return undef;
        my $rows = $self->_db->do('DELETE FROM nostr_events WHERE id = ?', undef, $id);
        croak 'event deletion suppressed' unless $rows == 1;
        return $event;
    });
}

# A BEFORE DELETE trigger can silently skip individual rows. Check the
# same predicate inside the write transaction to distinguish a skipped
# deletion from an absent, foreign or already-deleted reference.
sub _delete_set {
    my ($dbh, $predicate) = @_;
    my $delete = $dbh->prepare("DELETE FROM nostr_events WHERE $predicate");
    my $remains = $dbh->prepare("SELECT 1 FROM nostr_events WHERE $predicate LIMIT 1");
    return sub {
        my $rows = $delete->execute(@_);
        croak 'event deletion suppressed' if $dbh->selectrow_array($remains, undef, @_);
        return 0 + $rows;
    };
}

sub delete_matching {
    my ($self, $pk, $ids, $addresses, $before) = @_;
    croak 'delete_matching requires a pubkey'
        unless defined($pk) && !ref($pk) && $pk =~ /\A[0-9a-f]{64}\z/;
    croak 'delete_matching requires a non-negative integer cutoff'
        unless defined($before) && !ref($before) && $before =~ /\A[0-9]+\z/;
    croak 'delete_matching requires ID and address arrays'
        unless ref($ids) eq 'ARRAY' && ref($addresses) eq 'ARRAY';
    my $dbh = $self->_db;
    return $self->_write(sub {
        my $count = 0;
        my $by_id = _delete_set($dbh, 'id = ? AND pubkey = ? AND kind <> 5');
        $count += $by_id->($_, $pk) for @$ids;
        my $by_address = _delete_set($dbh, 'pubkey = ? AND kind = ? AND d_tag = ? AND created_at <= ?');
        for my $address (@$addresses) {
            next unless defined($address) && !ref($address) && $address =~ /\A(0|[1-9][0-9]{0,4}):\Q$pk\E:(.*)\z/s;
            $count += $by_address->($pk, $1, _value($2), $before);
        }
        return $count;
    });
}

sub clear {
    my ($self) = @_;
    return $self->_write(sub {
        my $dbh = $self->_db;
        $dbh->do('DELETE FROM nostr_events');
        croak 'clear suppressed' if $dbh->selectrow_array('SELECT 1 FROM nostr_events LIMIT 1');
        return 1;
    });
}

# Choose an ordered driving index so SQLite need not sort an unbounded
# result set before yielding its first row. Only an explicit, bounded ID
# list can require a temporary sort. The filter remains the final check.
use constant _PAGE_SIZE => 32;

sub _scan_sql {
    my ($args, $after) = @_;
    my (@where, @bind);
    my @tags = sort grep { /^#/ } keys %$args;
    my ($tag) = grep { @{$args->{$_}} == 1 } @tags;
    my $source = 'nostr_events AS e';
    my ($time, $id) = ('e.created_at', 'e.id');
    my $by_id = $args->{ids} && @{$args->{ids}} <= 900;
    if ($by_id) {
        # Exact IDs have their own unique index.
        $tag = undef;
    } elsif ($tag) {
        $source = 'nostr_tags AS t CROSS JOIN nostr_events AS e';
        push @where, 't.name = ?', 't.value = ?', 'e.id = t.event_id';
        push @bind, substr($tag, 1), _value($args->{$tag}[0]);
        ($time, $id) = ('t.created_at', 't.event_id');
    }
    for my $bound (qw(since until)) {
        next unless defined $args->{$bound};
        my $op = $bound eq 'since' ? '>=' : '<=';
        push @where, "$time $op ?";
        push @bind, $args->{$bound};
    }

    # Reserve the bounded ID list or single-value index predicates
    # before spending the bind budget on other lists.
    # Stay below the 999-variable limit of older SQLite builds. Large
    # lists and search use Filter::matches on the streamed candidates.
    my %columns = (ids => 'id', authors => 'pubkey', kinds => 'kind');
    my @fields = grep { exists $args->{$_} } qw(ids authors kinds);
    @fields = sort { @{$args->{$a}} <=> @{$args->{$b}} } @fields unless $by_id;
    my $index;
    for my $field (@fields, @tags) {
        next if defined $tag && $field eq $tag;
        my $values = $args->{$field};
        next if @bind + @$values + 1 > 950 || @where > 100;
        my $list = join ',', ('?') x @$values;
        if (my $column = $columns{$field}) {
            push @where, "e.$column IN ($list)";
            push @bind, @$values;
            $index //= $field eq 'authors' ? 'nostr_author' : 'nostr_kind'
                if @$values == 1 && $field ne 'ids';
        } else {
            push @where, "EXISTS (SELECT 1 FROM nostr_tags AS x WHERE x.event_id = e.id
                          AND x.name = ? AND x.value IN ($list))";
            push @bind, substr($field, 1), map { _value($_) } @$values;
        }
    }
    unless (defined $tag || $by_id) {
        $source .= ' INDEXED BY ' . ($index // 'nostr_time');
    }
    if ($after) {
        push @where, "$time <= ? AND ($time < ? OR $id > ?)";
        push @bind, $after->[0], @$after;
    }
    my $where = @where ? ' WHERE ' . join(' AND ', @where) : '';
    my $sql = "SELECT e.id, e.body, e.created_at FROM $source$where ORDER BY $time DESC, $id";
    return ("$sql LIMIT " . _PAGE_SIZE, @bind);
}

sub _filter {
    my ($filter) = @_;
    croak 'expected a Net::Nostr::Filter'
        unless blessed($filter) && $filter->isa('Net::Nostr::Filter');
    return $filter;
}

sub _cursor {
    my ($self, $filter, $history, $unlimited) = @_;
    my $dbh = $self->_db;
    my $args = _filter($filter)->_copy_args;
    my $selection = Net::Nostr::Filter->new($args);
    my $limit = $unlimited ? undef : $selection->limit;
    return sub { return undef } if defined $limit && !$limit;

    my $changes = $dbh->selectrow_array('SELECT total_changes()');
    my $version = $dbh->selectrow_array('PRAGMA main.data_version');
    my $transaction = $self->{writing};
    my ($page, $after, $emitted) = ([], undef, 0);

    # Never leave a SELECT open across an authorization lookup or callback.
    # Buffer one bounded page of raw rows, then resume after its final key.
    return sub {
        return undef unless $page;
        # Only save state on success. An exception closes the cursor.
        my $rows = $page;
        undef $page;
        $self->_db;
        croak 'database changed during cursor scan'
            if $transaction != $self->{writing}
            || $changes != $dbh->selectrow_array('SELECT total_changes()');

        while (1) {
            unless (@$rows) {
                my ($sql, @bind) = _scan_sql($args, $after);
                $rows = $dbh->selectall_arrayref($sql, undef, @bind);
                # Check after the statement closes, so a concurrent commit
                # cannot slip between the check and the start of the page.
                croak 'database changed during cursor scan'
                    if $version != $dbh->selectrow_array('PRAGMA main.data_version');
                return undef unless @$rows;
                $after = @$rows == _PAGE_SIZE ? [@{$rows->[-1]}[2, 0]] : undef;
            }
            my ($id, $body) = @{shift @$rows};
            my $event = _decode($id, $body);
            my $last = !@$rows && !$after;
            if ((!$history && $event->is_expired) || !$selection->matches($event)) {
                return undef if $last;
                next;
            }
            $emitted++;
            $page = $rows unless $last || (defined $limit && $emitted >= $limit);
            return $event;
        }
    };
}

sub query_cursor {
    my ($self, $filter) = @_;
    croak 'query_cursor requires one filter' unless @_ == 2;
    return $self->_cursor($filter, 0, 0);
}

sub history_cursor {
    my ($self, $filter) = @_;
    croak 'history_cursor requires one filter' unless @_ == 2;
    return $self->_cursor($filter, 1, 0);
}

sub all_events {
    my ($self) = @_;
    my $next = $self->history_cursor(Net::Nostr::Filter->new);
    my @events;
    while (my $event = $next->()) { push @events, $event }
    return \@events;
}

sub _union {
    my ($self, $filters, $results) = @_;
    croak 'filters must be an array reference' unless ref($filters) eq 'ARRAY';
    $self->_db;
    return Net::Nostr::RelayStore::_merge_cursors(
        $results, map { $self->_cursor($_, 0, !$results) } @$filters
    );
}

sub query {
    my ($self, $filters) = @_;
    my @events;
    $self->_union($filters, \@events);
    return \@events;
}

sub count {
    my ($self, $filters) = @_;
    return $self->_union($filters, undef);
}

1;

__END__

=head1 NAME

Net::Nostr::RelayStore::SQLite - Persistent SQLite event store for Net::Nostr::Relay

=head1 SYNOPSIS

    use Net::Nostr::Relay;
    use Net::Nostr::RelayStore::SQLite;

    my $store = Net::Nostr::RelayStore::SQLite->new(database => 'relay.sqlite');
    $store->deploy_schema;
    my $relay = Net::Nostr::Relay->new(store => $store);

=head1 DESCRIPTION

Install this optional distribution to use SQLite with L<Net::Nostr::Relay>.
The relay still defaults to L<Net::Nostr::RelayStore> in memory. Both
stores keep events by ID, including older versions at one coordinate.
The relay decides which versions to replace and which events to publish.
This backend has no automatic eviction or C<max_events> setting.

The store is for trusted local code. It performs no access checks and
does not verify signatures. Use L<Net::Nostr::Relay/each_visible> for
authorized reads. Treat the SQLite file and connection as trusted.

=head1 SETUP

=head2 new

Accepts a list of named arguments or a hash reference. Supply exactly one
of C<database> or C<dbh>. Unknown arguments and invalid options croak.

C<database> is a nonempty SQLite filename or C<:memory:>. NUL and semicolon
are rejected. A new connection uses C<RaiseError> and C<AutoCommit> with
C<PrintError> disabled. SQLite can create the file at connection time.

C<dbh> must be a connected L<DBD::SQLite> database handle with
C<AutoCommit> and C<RaiseError> enabled, no active transaction, and no
C<HandleError> or C<HandleSetErr> callbacks. Keep these settings in place.
C<PRAGMA count_changes> must be off. Construction, schema deployment and
event mutations reject it when enabled because it changes how SQLite
reports affected rows. The store leaves this setting and the caller's
C<FetchHashKeyName> convention unchanged.

The store uses the supplied connection directly and never disconnects it.
DBI releases a connection when the last reference goes away. The caller
owns any busy timeout, journal mode, durability and foreign key settings.

Construction checks the connection. Call L</deploy_schema> before using
each new store, including after reopening an existing database.

=head2 dbh

Returns the same DBI handle used by the store. The accessor is read-only.
Do not replace, disconnect or change transaction settings on this handle
during an operation. Finish application queries before relay reads.
An active statement on this connection can keep an old snapshot visible
even with C<AutoCommit> enabled. Open a separate connection in each process.

=head2 deploy_schema

Run before serving requests on an idle writable handle. Creates the
C<nostr_events>, C<nostr_tags> and C<nostr_schema> tables, indexes and
tag cleanup trigger in one transaction. Returns 1. Repeating deployment
checks schema version 1 and required objects without loading events.
Conflicting unversioned tables and unsupported versions cause an error.
There is no automatic migration from other formats.

Reserve the C<nostr_> namespace for this store. Table layouts are private.
Use separate application tables keyed by event ID. The store leaves
C<PRAGMA user_version> and other applications' tables alone. Back up
the database using a consistent SQLite snapshot before upgrades.

=head1 TRANSACTIONS

=head2 with_transaction

Pass one code reference. The callback runs once without arguments after
SQLite acquires its write lock. It receives the caller's scalar, list or
void context. A normal return, including a false value, commits before
the result reaches the caller. An exception causes a rollback attempt
and is rethrown unchanged. A database error partway through
a store mutation aborts the transaction even if the callback catches it.

For example, given an idle C<$dbh>, a trusted C<$event> and an application
table C<receipts> with an C<event_id> column, record both writes together.

    my $events = Net::Nostr::RelayStore::SQLite->new(dbh => $dbh);
    $events->deploy_schema;
    $events->with_transaction(sub {
        return unless $events->store($event);
        $dbh->do('INSERT INTO receipts (event_id) VALUES (?)', undef, $event->id);
    });

Standalone mutations open their own transaction. Within the callback,
operations on this store participate in its transaction and see earlier
writes. Use this exact handle for application SQL. Nested transactions
and transactions started elsewhere are rejected. Do not call transaction
control methods, catch and suppress application SQL errors, or yield to
the event loop inside the callback.

SQLite allows one writer at a time. This store requests immediate
transactions for the duration of the operation. Busy errors propagate.
A failed commit throws and can have an unknown outcome if the connection
was lost. The store never retries the callback. Check durable state from
a fresh connection before retrying. If rollback fails, recover or discard
the handle before reuse.

=head1 EVENT STORAGE

=head2 store

Takes one L<Net::Nostr::Event>. Returns 1 for a new ID or 0 for a
duplicate. Stores the complete event, including ordered tags and any
signature. Local unsigned events are permitted. Timestamps must fit a
SQLite signed 64-bit integer and use ASCII decimal digits. The store
takes a snapshot at insertion.
Reads construct new event objects, checking their structure and stored
ID field without recomputing the ID or verifying a signature.

=head2 get_by_id

Takes an exact event ID and returns the retained event or C<undef>.
Point and coordinate lookups include expired events.

=head2 find_replaceable

Takes a public key and replaceable kind. Returns the newest retained
version or C<undef>. Equal timestamps favor the lowest event ID.

Outside a store transaction both coordinate lookups throw if the handle
has an active statement. This prevents a relay from using stale group
metadata to grant access. Inside a transaction the lookups see its writes.

=head2 find_addressable

Takes a public key, addressable kind and identifier. Uses the first C<d>
tag, defaulting to the empty string. Returns the newest retained version
with the same tie rule and active statement restriction as
L</find_replaceable>, or C<undef>.

=head2 delete_by_id

Takes an ID. Removes its event and tag index entries and returns the
removed event, or C<undef> if absent. If a trigger suppresses deletion
of the event, the operation throws and aborts the transaction.

=head2 delete_matching

Takes a lowercase 64-digit hexadecimal author public key, an array
reference of IDs, an array reference of coordinates and a nonnegative
integer cutoff. Returns the number of distinct deleted events. Follows
L<Net::Nostr::RelayStore/delete_matching> for ownership, preservation
of deletion requests and inclusive coordinate cutoffs. Explicit IDs have
no cutoff. Duplicate and unmatched references have no additional effect.
If a matching event remains after deletion, the operation throws and
aborts the whole transaction, including earlier deletions.

=head2 clear

Deletes all retained Nostr events and their tag entries. Returns 1.
If any event remains, throws and aborts the transaction.

=head2 event_count

Returns the number of retained events, including expired events.

=head2 all_events

Returns an array reference of all retained events in history order.
This materializes the entire history. Prefer L</history_cursor> for
large stores.

=head1 FILTERED READS

=head2 query

Takes an array reference of L<Net::Nostr::Filter> objects. Returns an
array reference of distinct, unexpired matches, newest first and then
lowest ID first. Filters are combined by union. Each filter spends its
limit independently before deduplication. A zero limit selects nothing.
Queries, counts and cursors preserve decimal filter bounds and limits
without converting them to floating point when copying the filter.

=head2 count

Takes the same filters as L</query> and counts distinct unexpired matches
ignoring limits. The merge keeps one pending event per filter.

=head2 query_cursor

Takes one L<Net::Nostr::Filter> and returns a synchronous code reference.
Reads unexpired matches in query order. The relay supplies an unlimited
filter so authorization happens before it spends a limit. Direct callers
can supply a limit.

=head2 history_cursor

Like L</query_cursor>, but includes expired events for trusted local
processing. For example, collect up to ten retained note IDs.

    my $filter = Net::Nostr::Filter->new(kinds => [1], limit => 10);
    my $next = $events->history_cursor($filter);
    my @seen;
    while (my $row = $next->()) { push @seen, $row->id }

Both cursors capture the filter at open. Call with no arguments in scalar
context to read one event or C<undef> at exhaustion. Errors throw and
close the cursor. Drop the code reference to close early.

Each cursor buffers up to 32 raw rows and decodes events on demand.
Cursors can be interleaved with other cursors and point reads.
Each closes its SQL statement before returning an event so relay access
checks can see newly committed group metadata during a history scan.

A commit on another connection can leave buffered rows available.
Before using a new page, the cursor checks SQLite's C<data_version>
and throws if the database changed since the cursor opened. This can
interrupt a query, count or history scan even after partial delivery.
Changes to unrelated application tables can also invalidate the scan.
Finish reading before writing on the same connection or leaving the
transaction. Either can make the next cursor call throw.

SQLite indexes IDs, authors, kinds, timestamps, coordinates and first
tag values. The full filter is checked in Perl to preserve search and
tag semantics. Broad searches, counts, multi-value filters and lists
too large for SQL parameter limits may scan the entire store. Database
operations are synchronous and can block the relay event loop.

=head1 SEE ALSO

L<Net::Nostr::Relay>, L<Net::Nostr::RelayStore>, L<DBI>, L<DBD::SQLite>,
L<NIP-01|https://github.com/nostr-protocol/nips/blob/master/01.md>,
L<NIP-09|https://github.com/nostr-protocol/nips/blob/master/09.md>,
L<NIP-29|https://github.com/nostr-protocol/nips/blob/master/29.md>,
L<NIP-40|https://github.com/nostr-protocol/nips/blob/master/40.md>,
L<NIP-45|https://github.com/nostr-protocol/nips/blob/master/45.md>,
L<NIP-50|https://github.com/nostr-protocol/nips/blob/master/50.md>

=cut
