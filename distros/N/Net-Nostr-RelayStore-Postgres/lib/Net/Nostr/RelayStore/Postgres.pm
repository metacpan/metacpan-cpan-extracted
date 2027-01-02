package Net::Nostr::RelayStore::Postgres;

use strictures 2;
use Carp qw(croak);
use DBI ();
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use JSON ();
use Scalar::Util qw(blessed);
use Net::Nostr::Core 1.003001 ();
use Net::Nostr::_ConstructorArgs ();
use Net::Nostr::Event;
use Net::Nostr::Filter;
use subs qw(dbh);
use Class::Tiny qw(dbh);

our $VERSION = '0.001000';

sub _check_handle {
    my ($self, $in_tx) = @_;
    my $db = $self->{dbh};
    croak 'dbh must be an active PostgreSQL connection' unless $db->{Active};
    croak 'dbh requires RaiseError and no error handlers'
        unless $db->{RaiseError} && !$db->{HandleError} && !$db->{HandleSetErr};
    croak 'dbh requires pg_placeholder_dollaronly disabled' if $db->{pg_placeholder_dollaronly};
    if ($in_tx) {
        my $status = $db->pg_ping;
        croak 'aborted PostgreSQL transaction' if $status == 4;
        croak 'PostgreSQL transaction ended early' if $db->{AutoCommit} || $status != 3;
    } else {
        # SQL BEGIN need not change DBI's AutoCommit attribute.
        croak 'dbh must be idle with AutoCommit enabled'
            unless $db->{AutoCommit} && $db->pg_ping == 1;
    }
    # Blossom can switch this handle to byte strings between operations.
    # Ask the driver for the pinned name in its new mode. Neither the
    # caller's settings nor the current search path need to change.
    if (defined $self->{utf8_mode} && $self->{utf8_mode} != $db->{pg_enable_utf8}) {
        my $schema = $db->selectrow_array(q{
            SELECT convert_from(decode(?, 'hex'), getdatabaseencoding())
        }, undef, $self->{schema_hex});
        $self->_cache_tables($schema);
    }
    return $db;
}

sub _cache_tables {
    my ($self, $schema) = @_;
    my $db = $self->{dbh};
    $self->{namespace} = $schema;
    $self->{$_} = $db->quote_identifier($schema, "nostr_$_") for qw(schema events tags);
    $self->{utf8_mode} = $db->{pg_enable_utf8};
}

sub new {
    my $class = shift;
    my %args = Net::Nostr::_ConstructorArgs::normalize(@_);
    croak "dbh and dsn are mutually exclusive" if exists $args{dbh} && exists $args{dsn};
    my $db = delete $args{dbh};
    if (!defined $db && exists $args{dsn}) {
        my $dsn = delete $args{dsn};
        croak 'expected a dbi:Pg: DSN'
            unless defined($dsn) && !ref($dsn) && $dsn =~ /\Adbi:Pg:[^\0]*\z/;
        for my $key (qw(username password)) {
            croak "$key must be a scalar without NUL"
                if exists $args{$key} && (!defined($args{$key}) || ref($args{$key}) || $args{$key} =~ /\0/);
        }
        my ($user, $password) = delete @args{qw(username password)};
        croak 'unexpected connection arguments' if keys %args;
        $db = DBI->connect($dsn, $user, $password, {RaiseError=>1, PrintError=>0, AutoCommit=>1});
    }
    croak 'supply either dbh or dsn with optional username and password' if keys %args;
    croak 'dbh must be a PostgreSQL DBI handle'
        unless blessed($db) && $db->isa('DBI::db') && $db->{Driver}{Name} eq 'Pg';
    my $self = bless {dbh => $db}, $class;
    $self->_check_handle;
    my ($schema, $hex) = $db->selectrow_array(q{
        SELECT current_schema(), encode(convert_to(current_schema(), getdatabaseencoding()), 'hex')
    });
    croak 'PostgreSQL connection has no current schema' unless defined $schema;
    $self->{schema_hex} = $hex;
    $self->_cache_tables($schema);
    return $self;
}

sub dbh {
    croak 'dbh is read-only' unless @_ == 1;
    return $_[0]->{dbh};
}

sub _db {
    my ($self) = @_;
    croak 'call deploy_schema before using the store' unless $self->{ready};
    return $self->_check_handle($self->{writing} || $self->{reading});
}

sub with_transaction {
    my ($self, $code) = @_;
    croak 'transaction callback must be a code reference' unless @_ == 2 && ref($code) eq 'CODE';
    croak 'nested transactions are not supported' if $self->{writing};
    croak 'finish reading cursors before writing' if $self->{reading};
    $self->_db;
    return $self->_transaction($code);
}

sub _transaction {
    my ($self, $code, $deploy) = @_;
    my $db = $self->{dbh};
    my $want = wantarray;
    my (@result, $result);
    local $self->{writing} = {};
    local $self->{failed};
    $db->begin_work or die $db->errstr || 'begin_work failed';
    my $ok = eval {
        # Protect decisions about absent rows as well as existing ones.
        # Deployment instead takes an advisory lock and needs to see the
        # previous deployer's commit after waiting for that lock.
        $db->do($deploy ? 'SET TRANSACTION ISOLATION LEVEL READ COMMITTED'
                        : 'SET TRANSACTION ISOLATION LEVEL SERIALIZABLE');
        if (!defined $want) { $code->() }
        elsif ($want)       { @result = $code->() }
        else                { $result = $code->() }
        die $self->{failed} if defined $self->{failed};
        $self->_check_handle(1);
        $db->commit or die $db->errstr || 'commit failed';
        1;
    };
    if (!$ok) {
        my $error = $@;
        eval { $db->rollback if $db->{Active} && !$db->{AutoCommit} };
        die $error;
    }
    return $want ? @result : $result;
}

sub _write {
    my ($self, $code) = @_;
    return scalar $self->with_transaction($code) unless $self->{writing};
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
    my $db = $self->_check_handle;
    my ($meta, $events, $tags) = @{$self}{qw(schema events tags)};
    $self->{ready} = 0;
    $self->_transaction(sub {
        $db->selectrow_array(q{SELECT pg_advisory_xact_lock(hashtext('Net::Nostr'),hashtext(?))},
            undef, $self->{namespace});
        if (defined $db->selectrow_array('SELECT to_regclass(?)', undef, $meta)) {
            my $versions = $db->selectcol_arrayref("SELECT version FROM $meta");
            croak 'unsupported Nostr schema version' unless @$versions == 1 && $versions->[0] eq '1';
            my @indexes = @{$db->selectcol_arrayref(q{
                SELECT i.relname FROM pg_catalog.pg_index x
                JOIN pg_catalog.pg_class i ON i.oid = x.indexrelid
                WHERE x.indrelid IN (?::regclass, ?::regclass) AND x.indisvalid
            }, undef, $events, $tags)};
            my %valid = map { $_ => 1 } @indexes;
            for my $index (qw(nostr_events_pkey nostr_time nostr_kind nostr_author nostr_coordinate
                              nostr_tag_lookup nostr_tags_pkey)) {
                croak "missing or invalid index $index" unless $valid{$index};
            }
            croak 'missing tag cleanup foreign key' unless $db->selectrow_array(q{
                SELECT 1 FROM pg_catalog.pg_constraint c
                JOIN pg_catalog.pg_attribute t ON t.attrelid = c.conrelid AND c.conkey = ARRAY[t.attnum]
                JOIN pg_catalog.pg_attribute e ON e.attrelid = c.confrelid AND c.confkey = ARRAY[e.attnum]
                WHERE c.conrelid = ?::regclass AND c.confrelid = ?::regclass
                  AND c.contype = 'f' AND c.confdeltype = 'c' AND c.convalidated
                  AND t.attname = 'event_id' AND e.attname = 'id'
            }, undef, $tags, $events);
            $db->do("SELECT id, pubkey, kind, created_at, d_tag, body FROM $events LIMIT 0");
            $db->do("SELECT event_id, token, created_at FROM $tags LIMIT 0");
            return;
        }
        $db->do("CREATE TABLE $meta (version integer NOT NULL)");
        $db->do(qq{CREATE TABLE $events (
            id text COLLATE "C" PRIMARY KEY, pubkey text COLLATE "C" NOT NULL,
            kind integer NOT NULL, created_at bigint NOT NULL CHECK (created_at >= 0),
            d_tag text COLLATE "C", body text NOT NULL
        )});
        $db->do("CREATE INDEX nostr_time ON $events (created_at DESC, id)");
        $db->do("CREATE INDEX nostr_kind ON $events (kind, created_at DESC, id)");
        $db->do("CREATE INDEX nostr_author ON $events (pubkey, created_at DESC, id)");
        $db->do("CREATE INDEX nostr_coordinate ON $events (pubkey, kind, md5(d_tag), created_at DESC, id)");
        $db->do(qq{CREATE TABLE $tags (
            event_id text COLLATE "C" REFERENCES $events(id) ON DELETE CASCADE,
            token text COLLATE "C", created_at bigint NOT NULL, PRIMARY KEY (event_id, token)
        )});
        $db->do("CREATE INDEX nostr_tag_lookup ON $tags (token, created_at DESC, event_id)");
        $db->do("INSERT INTO $meta VALUES (1)");
    }, 1);
    $self->{ready} = 1;
    return 1;
}

sub event_count {
    my ($self) = @_;
    return scalar $self->_db->selectrow_array("SELECT count(*) FROM $self->{events}");
}

# ASCII keeps event bytes independent of pg_enable_utf8. PostgreSQL text
# cannot contain NUL. Use hex for exact coordinates and fixed-size tag
# keys to stay below the B-tree tuple limit even with very large values.
my $json = JSON->new->ascii;
sub _value { return unpack 'H*', encode_utf8($_[0]) }
sub _token { return sha256_hex(encode_utf8("$_[0]\0$_[1]")) }
sub _hex64 { defined($_[0]) && !ref($_[0]) && $_[0] =~ /\A[0-9a-f]{64}\z/ }

sub _time {
    my ($value) = @_;
    $value =~ s/\A0+(?=[0-9])//;
    return undef if length($value) > 19 || (length($value) == 19 && $value gt '9223372036854775807');
    return $value;
}

sub store {
    my ($self, $event) = @_;
    croak 'store requires one Net::Nostr::Event'
        unless @_ == 2 && blessed($event) && $event->isa('Net::Nostr::Event');
    my $time = _time($event->created_at);
    croak 'created_at must fit a non-negative bigint' unless defined $time && $time =~ /\A[0-9]+\z/;
    return $self->_write(sub {
        my $db = $self->_db;
        my $d = $event->is_addressable ? _value($event->d_tag)
              : $event->is_replaceable ? _value('') : undef;
        my $rows = $db->do(qq{
            INSERT INTO $self->{events} (id, pubkey, kind, created_at, d_tag, body)
            VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO NOTHING
        }, undef, $event->id, $event->pubkey, $event->kind, $time, $d, $json->encode($event->to_hash));
        if ($rows == 0) {
            croak 'event insert suppressed' unless $self->get_by_id($event->id);
            return 0;
        }
        my ($insert, %seen);
        for my $tag (@{$event->_tags}) {
            next unless @$tag >= 2 && $tag->[0] =~ /\A[a-zA-Z][a-zA-Z0-9_]*\z/;
            my $token = _token(@$tag);
            next if $seen{$token}++;
            $insert //= $db->prepare("INSERT INTO $self->{tags} (event_id, token, created_at) VALUES (?,?,?)");
            croak 'tag insert suppressed' unless $insert->execute($event->id, $token, $time) == 1;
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
    return undef unless _hex64($id);
    my ($body) = $self->_db->selectrow_array("SELECT body FROM $self->{events} WHERE id = ?", undef, $id);
    return defined $body ? _decode($id, $body) : undef;
}

sub _latest {
    my ($self, $pk, $kind, $d) = @_;
    return undef unless _hex64($pk);
    my $key = _value($d);
    my @row = $self->_db->selectrow_array(qq{
        SELECT id, body FROM $self->{events}
        WHERE pubkey = ? AND kind = ? AND md5(d_tag) = md5(?) AND d_tag = ?
        ORDER BY created_at DESC, id LIMIT 1
    }, undef, $pk, $kind, $key, $key);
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
        my $delete = $self->_delete_set('id = ?');
        croak 'event deletion suppressed' unless $delete->($id) == 1;
        return $event;
    });
}

# A BEFORE DELETE trigger can silently skip individual rows. Check the
# same predicate inside the write transaction to distinguish a skipped
# deletion from an absent, foreign or already-deleted reference.
sub _delete_set {
    my ($self, $predicate) = @_;
    my $dbh = $self->_db;
    my $table = $self->{events};
    my $delete = $dbh->prepare("DELETE FROM $table WHERE $predicate RETURNING id");
    my $remains = $dbh->prepare("SELECT 1 FROM $table WHERE $predicate LIMIT 1");
    # Check the actual cascades in a subsequent statement. A trigger on
    # the tag table can skip a deletion even when the event was removed.
    my $tags = $dbh->prepare("SELECT 1 FROM $self->{tags} WHERE event_id = ANY(?::text[]) LIMIT 1");
    return sub {
        my $ids = $dbh->selectcol_arrayref($delete, undef, @_);
        croak 'event deletion suppressed' if $dbh->selectrow_array($remains, undef, @_);
        croak 'tag deletion suppressed' if @$ids && $dbh->selectrow_array($tags, undef, $ids);
        return scalar @$ids;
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
    return $self->_write(sub {
        my $count = 0;
        my $by_id = $self->_delete_set('id = ? AND pubkey = ? AND kind <> 5');
        $count += $by_id->($_, $pk) for grep { _hex64($_) } @$ids;
        my $cutoff = _time($before) // '9223372036854775807';
        my $by_address = $self->_delete_set(
            'pubkey = ? AND kind = ? AND md5(d_tag) = md5(?) AND d_tag = ? AND created_at <= ?');
        for my $address (@$addresses) {
            next unless defined($address) && !ref($address) && $address =~ /\A(0|[1-9][0-9]{0,4}):\Q$pk\E:(.*)\z/s;
            my ($kind, $key) = ($1, _value($2));
            $count += $by_address->($pk, $kind, $key, $key, $cutoff);
        }
        return $count;
    });
}

sub clear {
    my ($self) = @_;
    return $self->_write(sub {
        my $dbh = $self->_db;
        $dbh->do("DELETE FROM $self->{events}");
        croak 'clear suppressed' if $dbh->selectrow_array("SELECT 1 FROM $self->{events} LIMIT 1");
        croak 'tag deletion suppressed' if $dbh->selectrow_array("SELECT 1 FROM $self->{tags} LIMIT 1");
        return 1;
    });
}

sub _time_bounds {
    my ($args, $column, $where, $bind) = @_;
    for my $bound (qw(since until)) {
        next unless defined $args->{$bound};
        my $time = _time($args->{$bound});
        if (!defined $time) {
            push @$where, 'FALSE' if $bound eq 'since';
            next;
        }
        push @$where, $bound eq 'since' ? "$column >= ?" : "$column <= ?";
        push @$bind, $time;
    }
}

# Filter::matches is authoritative. A very large list or many tag names
# can exceed the protocol bind limit or make planning prohibitively costly.
sub _predicate {
    my ($self, $args) = @_;
    my (@where, @bind);
    _time_bounds($args, 'e.created_at', \@where, \@bind);
    my %columns = (ids => 'id', authors => 'pubkey', kinds => 'kind');
    for my $field (qw(ids authors kinds), sort grep { /^#/ } keys %$args) {
        my $values = $args->{$field} or next;
        next if @bind + @$values > 4096 || @where >= 32;
        my $params = join ',', ('?') x @$values;
        if (my $column = $columns{$field}) {
            push @where, "e.$column IN ($params)";
            push @bind, @$values;
        } else {
            my $name = substr($field, 1);
            push @where, "EXISTS (SELECT 1 FROM $self->{tags} AS t
                          WHERE t.event_id = e.id AND t.token IN ($params))";
            push @bind, map { _token($name, $_) } @$values;
        }
    }
    return (join(' AND ', @where), @bind);
}

# The tag index already has the event timestamp and ID in query order.
# Equality on its leading column lets a cursor start there instead of
# probing tags for each event. Author and kind indexes have the same
# suffix, so overlapping streams can merge before fetching event bodies.
sub _tag_scan_sql {
    my ($self, @filters) = @_;
    my (@parts, @bind, %seen);
    for my $args (@filters) {
        my @keys = grep { /^#/ || /\A(?:ids|authors|kinds)\z/ } keys %$args;
        return unless @keys == 1 && $keys[0] ne 'ids';
        my $key = $keys[0];
        my $values = $args->{$key};
        my $tag = $key =~ /^#/;
        my ($table, $id, $column) = $tag
            ? ($self->{tags}, 'event_id', 'token')
            : ($self->{events}, 'id', $key eq 'authors' ? 'pubkey' : 'kind');
        my @where = ("t.$column = ?");
        my @bounds;
        _time_bounds($args, 't.created_at', \@where, \@bounds);
        my $predicate = join ' AND ', @where;
        for my $value (@$values) {
            my $lookup = $tag ? _token(substr($key, 1), $value) : $value;
            # Bound values are hex or decimal. Share only identical SQL
            # lookups. The original filters still spend independent limits.
            next if $seen{join "\0", $predicate, $lookup, @bounds}++;
            return if @parts == 32;
            push @bind, $lookup, @bounds;
            push @parts, [$table, $id, $predicate];
        }
    }
    if (@parts == 1) {
        # Let the cursor planner consider startup cost for the entire join.
        # An independently ordered subquery can sort every popular tag hit.
        my $where = $parts[0][2];
        return ("SELECT e.id, e.body FROM $self->{tags} AS t
                 JOIN $self->{events} AS e ON e.id = t.event_id
                 WHERE $where ORDER BY t.created_at DESC, t.event_id", @bind);
    }
    my $union = join ' UNION ALL ', map {
        my ($table, $id, $where) = @$_;
        "(SELECT t.created_at, t.$id AS id FROM $table AS t
          WHERE $where ORDER BY t.created_at DESC, t.$id)"
    } @parts;
    my $keys = "SELECT DISTINCT ON (created_at, id) created_at, id FROM ($union) AS u
                ORDER BY created_at DESC, id";
    return ("SELECT k.id, e.body FROM ($keys) AS k JOIN $self->{events} AS e ON e.id = k.id
             ORDER BY k.created_at DESC, k.id", @bind);
}

# One DECLARE gives the entire OR a single snapshot. If a branch has
# no usable predicate, or the combined query exceeds the planning or
# bind budget, scan in order and let the exact Perl filters decide.
sub _scan_sql {
    my ($self, @filters) = @_;
    if (grep { grep { /^#/ } keys %$_ } @filters) {
        my @sql = $self->_tag_scan_sql(@filters);
        return @sql if @sql;
    }
    return $self->_predicate_sql('ORDER BY e.created_at DESC, e.id', @filters);
}

sub _predicate_sql {
    my ($self, $order, @filters) = @_;
    my $select = "SELECT e.id, e.body FROM $self->{events} AS e";
    return "$select $order" if @filters > 32;
    my (@branches, @bind);
    for my $filter (@filters) {
        my ($predicate, @values) = $self->_predicate($filter);
        return "$select $order" if !length($predicate) || @bind + @values > 4096;
        push @branches, "($predicate)";
        push @bind, @values;
    }
    return ("$select WHERE " . join(' OR ', @branches) . " $order", @bind);
}

# A portal retains its own snapshot. READ COMMITTED gives separate access
# checks a fresh snapshot, even when multiple portals share the handle.
sub _open_cursor {
    my ($self, $sql, @bind) = @_;
    my $db = $self->{dbh};
    my $start = !$self->{reading} && !$self->{writing};
    if ($start) {
        $db->begin_work or die $db->errstr || 'begin_work failed';
        $self->{reading} = {count => 0};
    }
    my $name = 'nostr_' . ++$self->{serial};
    my $token = $self->{writing} || $self->{reading};
    $token->{count}++;
    my $cursor = bless {store => $self, name => $name, token => $token},
        'Net::Nostr::RelayStore::Postgres::_Cursor';
    $db->do('SET TRANSACTION ISOLATION LEVEL READ COMMITTED READ ONLY') if $start;
    $db->do("DECLARE $name NO SCROLL CURSOR FOR $sql", undef, @bind);
    $cursor->{open} = 1;
    return $cursor;
}

sub _fetch {
    my ($self, $cursor) = @_;
    # pg_ping itself needs a round trip, so check at FETCH.
    return $self->_db->selectall_arrayref("FETCH FORWARD 32 FROM $cursor->{name}");
}

# Return each candidate once with all the filters that matched it.
# The consumer marks streams done after spending their individual limits.
sub _matching_cursor {
    my ($self, $streams, $history) = @_;
    $self->_db;
    my @active = @$streams;
    my $cursor = $self->_open_cursor($self->_scan_sql(map { $_->{filter}->_copy_args } @active));
    my $rows = [];
    return sub {
        return unless $cursor;
        # The local guard closes the portal even if decoding throws.
        my $guard = $cursor;
        undef $cursor;
        @active = grep { !$_->{done} } @active;
        return unless @active;
        my $token = $self->{writing} || $self->{reading};
        croak 'invalid cursor outside its transaction' unless $token && $guard->{token} == $token;
        while (1) {
            unless (@$rows) {
                $rows = $self->_fetch($guard);
                unless (@$rows) {
                    $guard->_close;
                    return;
                }
            }
            my $event = _decode(@{shift @$rows});
            next if !$history && $event->is_expired;
            my @matched = grep { $_->{filter}->matches($event) } @active;
            next unless @matched;
            $cursor = $guard;
            return ($event, \@matched);
        }
    };
}

sub _selections {
    my ($filters) = @_;
    croak 'filters must be an array reference' unless ref($filters) eq 'ARRAY';
    my @selections;
    for my $filter (@$filters) {
        croak 'expected a Net::Nostr::Filter'
            unless blessed($filter) && $filter->isa('Net::Nostr::Filter');
        push @selections, Net::Nostr::Filter->new($filter->_copy_args);
    }
    return @selections;
}

sub _cursor {
    my ($self, $filters, $history) = @_;
    my @streams;
    for my $selection (_selections($filters)) {
        my $limit = $selection->limit;
        next if defined $limit && !$limit;
        push @streams, {filter => $selection, limit => $limit, n => 0};
    }
    unless (@streams) {
        $self->_db;
        return sub { return undef };
    }
    my $remaining = scalar @streams;
    my $next = $self->_matching_cursor(\@streams, $history);
    return sub {
        return undef unless $next;
        my ($event, $matched) = $next->();
        return undef unless $event;
        for my $stream (@$matched) {
            next unless defined $stream->{limit} && ++$stream->{n} >= $stream->{limit};
            $stream->{done} = 1;
            $remaining--;
        }
        undef $next unless $remaining;
        return $event;
    };
}

sub query_cursor {
    my ($self, $filter) = @_;
    croak 'query_cursor requires one filter' unless @_ == 2;
    return $self->_cursor([$filter], 0);
}

sub history_cursor {
    my ($self, $filter) = @_;
    croak 'history_cursor requires one filter' unless @_ == 2;
    return $self->_cursor([$filter], 1);
}

{
    package Net::Nostr::RelayStore::Postgres::_Cursor;
    use strictures 2;

    sub _close {
        my ($self) = @_;
        my $store = delete $self->{store} or return;
        my $token = $store->{writing} || $store->{reading};
        return unless $token && $token == $self->{token};
        my $db = $store->{dbh};
        $token->{count}--;
        if ($store->{reading} && !$token->{count}) {
            delete $store->{reading};
            # The read-only transaction never owns application writes.
            $db->rollback if $db->{Active} && !$db->{AutoCommit};
        } elsif ($self->{open} && $db->{Active} && $db->pg_ping == 3) {
            $db->do("CLOSE $self->{name}");
        }
    }

    sub DESTROY {
        my ($self) = @_;
        local $@;
        eval { $self->_close };
    }
}

sub all_events {
    my ($self) = @_;
    my $next = $self->history_cursor(Net::Nostr::Filter->new);
    my @events;
    while (my $event = $next->()) { push @events, $event }
    return \@events;
}

sub query {
    my ($self, $filters) = @_;
    my $next = $self->_cursor($filters, 0);
    my @events;
    while (my $event = $next->()) { push @events, $event }
    return \@events;
}

sub count {
    my ($self, $filters) = @_;
    my @selections = _selections($filters);
    $self->_db;
    return 0 unless @selections;

    # The OR predicate yields each candidate once. Counts need no ordering
    # or per-filter limit accounting, but still require exact Perl checks.
    my $cursor = $self->_open_cursor($self->_predicate_sql('', map { $_->_copy_args } @selections));
    my $count = 0;
    while (1) {
        my $rows = $self->_fetch($cursor);
        last unless @$rows;
        for my $row (@$rows) {
            my $event = _decode(@$row);
            next if $event->is_expired;
            $count++ if Net::Nostr::Filter->matches_any($event, @selections);
        }
    }
    $cursor->_close;
    return $count;
}

1;

__END__

=head1 NAME

Net::Nostr::RelayStore::Postgres - Persistent PostgreSQL event storage for Net::Nostr::Relay

=head1 SYNOPSIS

    use Net::Nostr::Relay;
    use Net::Nostr::RelayStore::Postgres;

    my $store = Net::Nostr::RelayStore::Postgres->new(dbh => $dbh);
    $store->deploy_schema;
    my $relay = Net::Nostr::Relay->new(store => $store);

=head1 DESCRIPTION

Install this optional distribution to use L<DBI> and L<DBD::Pg> for
persistent event storage. The default L<Net::Nostr::RelayStore> stays in
memory. The example assumes an idle PostgreSQL handle in C<$dbh>.

The store keeps all versions by ID, without automatic eviction. The
relay decides which versions to replace and when to broadcast. Direct
store calls are for trusted local code. They do not check permissions
or verify signatures. Use L<Net::Nostr::Relay/each_visible> to apply
relay access rules.

=head1 SETUP

=head2 new

Accepts named arguments or a hash reference. Supply exactly one of
C<dbh> or C<dsn>. The constructor checks the arguments, connection and
current schema. Unknown options and invalid connections croak.
Call L</deploy_schema> on each new store before using it.

C<dbh> must be a connected, idle PostgreSQL DBI handle with C<AutoCommit>
and C<RaiseError> enabled and no C<HandleError> or C<HandleSetErr>
callbacks. The store uses question mark placeholders and rejects
C<pg_placeholder_dollaronly> at construction and on subsequent handle
checks. Keep these settings in place. The store uses this handle directly
without taking ownership of its lifetime.

C<dsn> is a DBI connection string beginning with C<dbi:Pg:>. Optional
C<username> and C<password> are accepted only with C<dsn>. All three
must be defined scalars without NUL. Credentials may instead come from
the usual PostgreSQL environment or password file. A new connection
enables C<AutoCommit> and C<RaiseError> and disables C<PrintError>.

=head2 dbh

Returns the same DBI handle used for every operation. This accessor is
read-only. Use one connection per process. Do not disconnect, change
transaction settings or transfer the connection to another user during
a callback or scan.

=head2 deploy_schema

Deploys the tables C<nostr_schema>, C<nostr_events> and C<nostr_tags>
and their indexes in one transaction. Returns 1. The store qualifies
table names with the schema selected by C<current_schema()> at
construction. Set the search path to trusted schemas before construction.
Changing C<pg_enable_utf8> between operations, for example when sharing
an idle handle with Net::Blossom, preserves the original schema even for
non-ASCII names. The store leaves the caller's driver setting unchanged.
The initial deployment requires permission to create tables and indexes
there. Repeated deployments take the same transaction-scoped advisory
lock and check version 1, required columns, index names and the cascading
foreign key that removes tag entries. Conflicting objects or unsupported
versions throw. There is no automatic migration.

Reserve the C<nostr_> names for this store. Keep application tables
separate and use event IDs to associate rows. The table layouts are
private. Back up related data together before upgrading.

=head1 TRANSACTIONS

=head2 with_transaction

Takes a code reference. Calls it once without arguments in the caller's
scalar, list or void context. A normal return, including false, commits
before the result is returned. Exceptions cause a rollback attempt and
are rethrown. Nested and externally managed transactions are rejected.

For example, given an idle C<$dbh>, a trusted C<$event> and a local
C<receipts> table with an C<event_id> column, record the receipt only
if the event was inserted.

    my $events = Net::Nostr::RelayStore::Postgres->new(dbh => $dbh);
    $events->deploy_schema;
    $events->with_transaction(sub {
        return unless $events->store($event);
        $dbh->do('INSERT INTO receipts (event_id) VALUES (?)', undef, $event->id);
    });

All store operations and application SQL on that handle participate
in the same transaction. Standalone mutations start their own transaction.
Writes use PostgreSQL C<SERIALIZABLE> isolation. This protects decisions
about missing events, including two relays attempting to publish the
first version of a coordinate. A conflicting transaction can abort,
including at commit. Use the store for all writes to its tables.

Do not issue transaction control commands, suppress SQL errors, yield
to the event loop or publish external effects inside the callback.
The store rejects an aborted transaction even when the callback caught
the database error. It never replays the callback. A disconnect during
commit can leave the outcome unknown. Check durable state from another
connection before retrying. Discard a handle if recovery fails.

=head1 EVENT STORAGE

=head2 store

Takes one L<Net::Nostr::Event>. Stores its current fields including
ordered tags and any signature. Returns 1 for a new ID or 0 for an
existing ID. Local unsigned events are accepted. C<created_at> must fit
a nonnegative PostgreSQL C<bigint>. Reads construct new events and
check the stored ID field and structure without recomputing IDs.

=head2 get_by_id

Takes an exact event ID and returns the retained event or C<undef>.
Point and coordinate lookups include expired events.

=head2 find_replaceable

Takes a public key and replaceable kind. Returns the newest retained
version, breaking ties by lowest ID, or C<undef>.

=head2 find_addressable

Takes a public key, addressable kind and identifier. Matches the first
C<d> tag or the empty string when absent. Uses the same ordering and
return convention as L</find_replaceable>.

=head2 delete_by_id

Takes an ID. Returns the removed event or C<undef> if absent.
Event deletion also removes its tag index entries.

=head2 delete_matching

Takes a lowercase 64-digit hexadecimal author public key, an array
reference of event IDs, an array reference of coordinates and a
nonnegative integer cutoff. Deletes only matching events by the author,
preserving deletion requests. The inclusive cutoff applies only to
coordinates. Returns the number of distinct events deleted.

=head2 clear

Deletes all retained events and their tag entries. Returns 1. Leaves
other tables alone. If a trigger suppresses an event deletion or leaves
tag entries for a deleted event, this method, L</delete_by_id> and
L</delete_matching> abort the entire write transaction.

=head2 event_count

Returns the number of retained events, including expired events.

=head2 all_events

Returns an array reference of all retained events in history order.
This materializes the entire result. Use L</history_cursor> for large
histories.

=head1 FILTERED READS

=head2 query

Takes an array reference of L<Net::Nostr::Filter> objects. Returns an
array reference of distinct unexpired matches ordered by descending
C<created_at> and ascending ID. Each filter spends its own limit before
deduplication. A zero limit selects nothing. All filters in one query
select candidates from a single PostgreSQL snapshot.

For one tag value the store joins the tag index directly to the event
table in timestamp and ID order. Queries involving tags can merge up
to 32 distinct index lookups when each filter selects one tag name,
authors or kinds. Identical lookups with the same time bounds share a
scan. The store checks the original filters and expiration before
applying each limit independently. More complex combinations use the
general candidate scan.

=head2 count

Takes the same filters and counts distinct unexpired matches ignoring
limits. Uses one snapshot for all filters and reads candidates in
batches without requesting a particular order. Each candidate undergoes
the same stored event checks as in L</query>. The first matching filter
is enough to count an unexpired event. The store does not materialize
the result set.

=head2 query_cursor

Takes one filter and returns a synchronous code reference. Yields
unexpired matches in query order, respecting the filter limit. The
relay supplies an unlimited filter and checks access before counting
an event toward the requested limit. For a multi-filter request the
relay streams all candidates from a single PostgreSQL cursor so that
a concurrent replacement cannot split the result across snapshots.

=head2 history_cursor

Like L</query_cursor>, but includes expired events for trusted local
processing. For example, collect up to ten retained note IDs.

    my $filter = Net::Nostr::Filter->new(kinds => [1], limit => 10);
    my $next = $events->history_cursor($filter);
    my @seen;
    while (my $row = $next->()) { push @seen, $row->id }

Both cursors capture the filter at open. Call with no arguments in
scalar context to read one event or C<undef> at exhaustion. Errors
throw and end the scan. Drop the code reference to close early.

Each PostgreSQL cursor holds a snapshot from its declaration and fetches
up to 32 rows at a time. Outside a write callback, interleaved cursors
share a read-only C<READ COMMITTED> transaction. Separate point reads,
including group authorization checks, see new commits. Independently
opened cursors may see different snapshots. The last cursor releases
the transaction. Finish or drop all cursors before writing or reusing
the handle for application SQL. Inside L</with_transaction>, cursors
use that transaction and cannot escape it.

Keep scans short. Long-lived transactions can delay vacuum cleanup.
The store indexes IDs, authors, kinds, timestamps, coordinates and
first tag values. It checks the full filter in Perl, including search
and exact tag matching. Large lists and broad filters may require a
full scan, and the server may need to sort candidates. Database calls
are synchronous and can block the relay event loop.

=head1 TESTING

Set C<NOSTR_TEST_PG_DSN> to a PostgreSQL DBI DSN for a test database
where the test user may create schemas. The live tests create and drop
their own schemas. Without this setting they are skipped.

=head1 SEE ALSO

L<Net::Nostr::Relay>, L<Net::Nostr::RelayStore>, L<DBI>, L<DBD::Pg>,
L<NIP-01|https://github.com/nostr-protocol/nips/blob/master/01.md>,
L<NIP-09|https://github.com/nostr-protocol/nips/blob/master/09.md>,
L<NIP-29|https://github.com/nostr-protocol/nips/blob/master/29.md>,
L<NIP-40|https://github.com/nostr-protocol/nips/blob/master/40.md>,
L<NIP-45|https://github.com/nostr-protocol/nips/blob/master/45.md>,
L<NIP-50|https://github.com/nostr-protocol/nips/blob/master/50.md>

=cut
