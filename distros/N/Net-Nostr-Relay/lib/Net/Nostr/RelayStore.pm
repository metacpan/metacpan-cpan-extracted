package Net::Nostr::RelayStore;

use strictures 2;

use Net::Nostr::Core 1.003001 ();
use Net::Nostr::_ConstructorArgs ();

use Carp qw(croak);
use Scalar::Util qw(blessed);
use Net::Nostr::Event ();
use Net::Nostr::Filter;

sub new {
    my $class = shift;
    my %args = Net::Nostr::_ConstructorArgs::normalize(@_);

    my %known = map { $_ => 1 } qw(max_events);
    my @unknown = grep { !$known{$_} } keys %args;
    croak "unknown argument(s): " . join(', ', sort @unknown) if @unknown;

    if (defined $args{max_events}) {
        croak "max_events must be a positive integer"
            unless $args{max_events} =~ /^\d+$/ && $args{max_events} > 0;
    }

    my $self = bless {
        max_events          => $args{max_events},
        _by_id              => {},
        _by_pubkey_kind     => {},
        _by_pubkey_kind_dtag => {},
        _by_kind            => {},
        _by_pubkey          => {},
        _by_tag             => {},
        _ordered            => [],
        _generation         => 0,
    }, $class;

    return $self;
}

sub max_events { $_[0]->{max_events} }

sub event_count { scalar @{$_[0]->{_ordered}} }

# Subclasses can have additional indexes or durable side effects that the
# base journal cannot undo. Only an explicit override opts them in.
sub _transaction_method {
    my ($store) = @_;
    my $method = $store->can('with_transaction') or return;
    return if ref($store) ne __PACKAGE__ && $method == \&with_transaction;
    return $method;
}

sub with_transaction {
    my ($self, $code) = @_;
    croak "transaction callback must be a code reference" unless ref($code) eq 'CODE';
    croak "RelayStore subclasses must implement with_transaction explicitly"
        unless _transaction_method($self);
    croak "nested transactions are not supported" if $self->{_undo};

    # Journal only changes, not a copy of the entire relay on every EVENT.
    my @undo;
    local $self->{_undo} = \@undo;
    my $want = wantarray;
    my (@result, $result);
    my $ok = eval {
        if (!defined $want) { $code->() }
        elsif ($want)       { @result = $code->() }
        else                { $result = $code->() }
        1;
    };
    if (!$ok) {
        my $error = $@;
        # Undo eviction before the insertion which caused it. Temporarily
        # exceeding capacity here must not evict another event.
        local $self->{_undo};
        local $self->{max_events};
        $_->($self) for reverse @undo;
        die $error;
    }
    return $want ? @result : $result;
}

sub store {
    my ($self, $event) = @_;

    my $id = $event->id;
    return 0 if exists $self->{_by_id}{$id};

    push @{$self->{_undo}}, sub { delete_by_id($_[0], $id) } if $self->{_undo};

    $self->{_generation}++;
    # primary index
    $self->{_by_id}{$id} = $event;

    # kind index
    $self->{_by_kind}{$event->kind}{$id} = $event;

    # pubkey index
    $self->{_by_pubkey}{$event->pubkey}{$id} = $event;

    # replaceable index: only update if this event is newer (or no current entry)
    if ($event->is_replaceable) {
        my $key = $event->pubkey . ':' . $event->kind;
        my $current = $self->{_by_pubkey_kind}{$key};
        if (!$current || _is_newer($event, $current)) {
            $self->{_by_pubkey_kind}{$key} = $event;
        }
    }

    # addressable index: only update if this event is newer (or no current entry)
    if ($event->is_addressable) {
        my $key = $event->pubkey . ':' . $event->kind . ':' . $event->d_tag;
        my $current = $self->{_by_pubkey_kind_dtag}{$key};
        if (!$current || _is_newer($event, $current)) {
            $self->{_by_pubkey_kind_dtag}{$key} = $event;
        }
    }

    # tag index
    for my $tag (@{$event->_tags}) {
        next unless defined $tag->[0] && defined $tag->[1];
        my $key = $tag->[0] . ':' . $tag->[1];
        $self->{_by_tag}{$key}{$id} = $event;
    }

    # ordered list: insert in sorted position (created_at DESC, id ASC)
    $self->_insert_ordered($event);

    # eviction
    if (defined $self->{max_events} && $self->event_count > $self->{max_events}) {
        my $oldest = $self->{_ordered}[-1];
        $self->delete_by_id($oldest->id);
    }

    return 1;
}

sub get_by_id {
    my ($self, $id) = @_;
    return $self->{_by_id}{$id};
}

sub find_replaceable {
    my ($self, $pubkey, $kind) = @_;
    $kind = Net::Nostr::Event::_normalize_kind($kind);
    return undef unless defined $kind;
    my $key = join ':', $pubkey, $kind;
    return $self->{_by_pubkey_kind}{$key};
}

sub find_addressable {
    my ($self, $pubkey, $kind, $d_tag) = @_;
    $kind = Net::Nostr::Event::_normalize_kind($kind);
    return undef unless defined $kind;
    my $key = join ':', $pubkey, $kind, $d_tag;
    return $self->{_by_pubkey_kind_dtag}{$key};
}

sub delete_by_id {
    my ($self, $id) = @_;

    my $event = delete $self->{_by_id}{$id};
    return undef unless $event;
    $self->{_generation}++;
    push @{$self->{_undo}}, sub { store($_[0], $event) } if $self->{_undo};

    # kind index
    delete $self->{_by_kind}{$event->kind}{$id};

    # pubkey index
    delete $self->{_by_pubkey}{$event->pubkey}{$id};

    # replaceable index: promote next best candidate if we removed the current entry
    if ($event->is_replaceable) {
        my $key = $event->pubkey . ':' . $event->kind;
        if ($self->{_by_pubkey_kind}{$key}
            && $self->{_by_pubkey_kind}{$key}->id eq $id) {
            delete $self->{_by_pubkey_kind}{$key};
            my $best = $self->_find_best_replaceable($event->pubkey, $event->kind);
            $self->{_by_pubkey_kind}{$key} = $best if $best;
        }
    }

    # addressable index: promote next best candidate if we removed the current entry
    if ($event->is_addressable) {
        my $key = $event->pubkey . ':' . $event->kind . ':' . $event->d_tag;
        if ($self->{_by_pubkey_kind_dtag}{$key}
            && $self->{_by_pubkey_kind_dtag}{$key}->id eq $id) {
            delete $self->{_by_pubkey_kind_dtag}{$key};
            my $best = $self->_find_best_addressable($event->pubkey, $event->kind, $event->d_tag);
            $self->{_by_pubkey_kind_dtag}{$key} = $best if $best;
        }
    }

    # tag index
    for my $tag (@{$event->_tags}) {
        next unless defined $tag->[0] && defined $tag->[1];
        my $key = $tag->[0] . ':' . $tag->[1];
        delete $self->{_by_tag}{$key}{$id};
    }

    # ordered list: binary search for exact position, then single splice
    my $ordered = $self->{_ordered};
    my $cat = $event->created_at;
    my $eid = $event->id;
    my ($lo, $hi) = (0, scalar @$ordered);
    while ($lo < $hi) {
        my $mid = int(($lo + $hi) / 2);
        my $cmp = $cat <=> $ordered->[$mid]->created_at;
        if ($cmp == 0) {
            $cmp = $ordered->[$mid]->id cmp $eid;
        }
        if ($cmp > 0) {
            $hi = $mid;
        } else {
            $lo = $mid + 1;
        }
    }
    # $lo is the insertion point; scan nearby for exact match
    # (binary search lands at or near the element)
    if ($lo > 0 && $ordered->[$lo - 1]->id eq $eid) {
        splice @$ordered, $lo - 1, 1;
    } elsif ($lo < @$ordered && $ordered->[$lo]->id eq $eid) {
        splice @$ordered, $lo, 1;
    } else {
        # fallback linear scan (shouldn't happen with consistent data)
        for my $i (0 .. $#$ordered) {
            if ($ordered->[$i]->id eq $eid) {
                splice @$ordered, $i, 1;
                last;
            }
        }
    }

    return $event;
}

sub delete_matching {
    my ($self, $pubkey, $ids, $addresses, $before_ts) = @_;
    my $count = 0;

    # delete by event id
    for my $id (@$ids) {
        my $event = $self->{_by_id}{$id};
        next unless $event;
        next unless $event->pubkey eq $pubkey;
        next if $event->kind == 5;
        $self->delete_by_id($id);
        $count++;
    }

    return $count unless @$addresses;

    # Coordinate deletion covers all versions, including those hidden by a
    # newer version in the replaceable/addressable indexes.
    my %wanted = map { $_ => 1 } @$addresses;
    my $by_pubkey = $self->{_by_pubkey}{$pubkey} // {};
    for my $event (values %$by_pubkey) {
        next unless $event->is_replaceable || $event->is_addressable;
        my $d_tag = $event->is_addressable ? $event->d_tag : '';
        my $coordinate = join ':', $event->kind, $event->pubkey, $d_tag;
        next unless $wanted{$coordinate};
        next if $event->created_at > $before_ts;
        $self->delete_by_id($event->id);
        $count++;
    }

    return $count;
}

sub query {
    my ($self, $filters) = @_;

    my %last_filter;
    my @results;
    my $number = 0;

    for my $filter (@$filters) {
        $number++;
        my $limit = $filter->limit;
        next if defined $limit && !$limit;
        my ($candidates, $selected) = $self->_candidates_for($filter, $limit);
        # Only a truncating limit needs ordering before the final union.
        if (defined $limit && $limit < @$candidates && $candidates != $self->{_ordered}) {
            $candidates = $self->_sort_events($candidates);
        }
        my $count = 0;

        for my $event (@$candidates) {
            last if defined $limit && $count >= $limit;
            my $id = $event->id;
            next if ($last_filter{$id} // 0) == $number;
            unless ($selected) {
                next if $event->is_expired;
                next unless $filter->matches($event);
            }
            # Charge a match to every filter, but emit it only once.
            push @results, $event unless exists $last_filter{$id};
            $last_filter{$id} = $number;
            $count++;
        }
    }

    # final sort: created_at DESC, id ASC
    @results = sort {
        $b->created_at <=> $a->created_at
        || $a->id cmp $b->id
    } @results;

    return \@results;
}

sub count {
    my ($self, $filters) = @_;

    my %seen;
    my $total = 0;

    for my $filter (@$filters) {
        my ($candidates) = $self->_candidates_for($filter);
        for my $event (@$candidates) {
            next if $event->is_expired;
            next if $seen{$event->id};
            next unless $filter->matches($event);
            $seen{$event->id} = 1;
            $total++;
        }
    }

    return $total;
}

# A subclass may need to block reads even when its memory index is intact.
sub _check_history_read {
    croak 'RelayStore subclasses must implement history_cursor or _check_history_read'
        unless ref($_[0]) eq __PACKAGE__;
}

sub history_cursor {
    my ($self, $filter) = @_;
    croak 'history_cursor requires one Net::Nostr::Filter'
        unless @_ == 2 && blessed($filter) && $filter->isa('Net::Nostr::Filter');
    $self->_check_history_read;
    my $selection = Net::Nostr::Filter->new($filter->_copy_args);
    my $limit = $selection->limit;
    my $emitted = 0;
    my $generation = $self->{_generation};
    my $i = 0;

    # Walk the existing sorted index. A splice during iteration would
    # otherwise silently repeat or skip events.
    return sub {
        return if defined $limit && $emitted >= $limit;
        $self->_check_history_read;
        croak 'store changed during history scan' if $self->{_generation} != $generation;
        my $rows = $self->{_ordered};
        while ($i < @$rows) {
            my $event = $rows->[$i++];
            next unless $selection->matches($event);
            $emitted++;
            return $event;
        }
        $limit = 0;
        return;
    };
}

sub all_events {
    my ($self) = @_;
    return [@{$self->{_ordered}}];
}

sub clear {
    my ($self) = @_;
    $self->{_generation}++;
    if ($self->{_undo}) {
        my @indexes = qw(_by_id _by_pubkey_kind _by_pubkey_kind_dtag _by_kind _by_pubkey _by_tag _ordered);
        my @saved = @{$self}{@indexes};
        push @{$self->{_undo}}, sub {
            @{$_[0]}{@indexes} = @saved;
            $_[0]->{_generation}++;
        };
    }
    $self->{_by_id}              = {};
    $self->{_by_pubkey_kind}     = {};
    $self->{_by_pubkey_kind_dtag} = {};
    $self->{_by_kind}            = {};
    $self->{_by_pubkey}          = {};
    $self->{_by_tag}             = {};
    $self->{_ordered}            = [];
}

# --- private helpers ---

sub _insert_ordered {
    my ($self, $event) = @_;
    my $ordered = $self->{_ordered};

    # binary search for insertion point
    # sorted: created_at DESC, id ASC
    my ($lo, $hi) = (0, scalar @$ordered);
    while ($lo < $hi) {
        my $mid = int(($lo + $hi) / 2);
        # does $event come before $ordered->[$mid]?
        my $cmp = $event->created_at <=> $ordered->[$mid]->created_at;
        if ($cmp == 0) {
            $cmp = $ordered->[$mid]->id cmp $event->id;
        }
        # cmp > 0: event is newer (or same time, lower id) -- goes before mid
        if ($cmp > 0) {
            $hi = $mid;
        } else {
            $lo = $mid + 1;
        }
    }
    splice @$ordered, $lo, 0, $event;
}

# Try the newest rows first when the expected scan for a limit is
# cheaper than enumerating the bucket. Bound the work even when matches
# cluster in older history or other filter conditions exclude most rows.
sub _bucket_candidates {
    my ($self, $bucket, $filter, $limit) = @_;
    return [] unless $bucket;
    my $size = keys %$bucket;
    my $ordered = $self->{_ordered};
    if (defined $limit && $limit < $size && $limit * @$ordered <= $size * $size) {
        my @recent;
        for my $i (0 .. $size - 1) {
            my $event = $ordered->[$i];
            next unless exists $bucket->{$event->id};
            next if $event->is_expired || !$filter->matches($event);
            push @recent, $event;
            return (\@recent, 1) if @recent == $limit;
        }
        return (\@recent, 1) if $size == @$ordered;
    }
    return [values %$bucket];
}

# The optional second return value marks a completed selection. Rechecking
# expiration after truncation could lose a slot with no way to refill it.
# COUNT and unlimited queries can consume index buckets in any order.
sub _candidates_for {
    my ($self, $filter, $limit) = @_;

    # 1. ids -- tightest
    if ($filter->ids) {
        my @events;
        for my $id (@{$filter->ids}) {
            my $e = $self->{_by_id}{$id};
            push @events, $e if $e;
        }
        return \@events;
    }

    # 2. authors + kinds -- intersect
    if ($filter->authors && $filter->kinds) {
        my %by_author;
        for my $pk (@{$filter->authors}) {
            my $idx = $self->{_by_pubkey}{$pk} // {};
            $by_author{$_} = 1 for keys %$idx;
        }
        my @events;
        for my $k (@{$filter->kinds}) {
            my $idx = $self->{_by_kind}{$k} // {};
            for my $id (keys %$idx) {
                push @events, $idx->{$id} if $by_author{$id};
            }
        }
        return \@events;
    }

    # 3. authors or kinds
    if ($filter->authors || $filter->kinds) {
        my ($index, $values) = $filter->authors
            ? ($self->{_by_pubkey}, $filter->authors)
            : ($self->{_by_kind}, $filter->kinds);
        return $self->_bucket_candidates($index->{$values->[0]}, $filter, $limit)
            if @$values == 1;
        my @events;
        for my $value (@$values) {
            push @events, values %{$index->{$value} // {}};
        }
        return \@events;
    }

    # 4. tag filters
    if ($filter->_tag_filters) {
        my @letters = keys %{$filter->_tag_filters};
        if (@letters) {
            my $letter = $letters[0];
            my $values = $filter->_tag_filters->{$letter};
            if (@$values > 1) {
                my %seen_value;
                $values = [grep { !$seen_value{$_}++ } @$values];
            }
            return $self->_bucket_candidates($self->{_by_tag}{"$letter:$values->[0]"}, $filter, $limit)
                if @$values == 1;
            my @events;
            my %seen;
            for my $val (@$values) {
                my $key = "$letter:$val";
                my $idx = $self->{_by_tag}{$key} // {};
                for my $id (keys %$idx) {
                    next if $seen{$id}++;
                    push @events, $idx->{$id};
                }
            }
            return \@events;
        }
    }

    # 5. fallback -- use pre-sorted ordered list
    return $self->{_ordered};
}

sub _find_best_replaceable {
    my ($self, $pubkey, $kind) = @_;
    my $pk_idx = $self->{_by_pubkey}{$pubkey} // {};
    my $best;
    for my $event (values %$pk_idx) {
        next unless $event->kind == $kind && $event->is_replaceable;
        $best = $event if !$best || _is_newer($event, $best);
    }
    return $best;
}

sub _find_best_addressable {
    my ($self, $pubkey, $kind, $d_tag) = @_;
    my $pk_idx = $self->{_by_pubkey}{$pubkey} // {};
    my $best;
    for my $event (values %$pk_idx) {
        next unless $event->kind == $kind && $event->is_addressable;
        next unless $event->d_tag eq $d_tag;
        $best = $event if !$best || _is_newer($event, $best);
    }
    return $best;
}

sub _is_newer {
    my ($new, $existing) = @_;
    return 1 if $new->created_at > $existing->created_at;
    return 1 if $new->created_at == $existing->created_at
             && $new->id lt $existing->id;
    return 0;
}

# Merge one head per filter. Each cursor spends its own limit before
# deduplication. COUNT needs neither a result array nor a seen-ID set.
sub _merge_cursors {
    my ($results, @cursors) = @_;
    my @streams;
    for my $next (@cursors) {
        my $head = $next->();
        push @streams, [$head, $next] if $head;
    }
    my $n = 0;
    while (@streams) {
        my $first = $streams[0][0];
        for my $stream (@streams) {
            my $event = $stream->[0];
            $first = $event if $event->created_at > $first->created_at
                || ($event->created_at == $first->created_at && $event->id lt $first->id);
        }
        push @$results, $first if $results;
        $n++;
        for my $i (reverse 0..$#streams) {
            my $stream = $streams[$i];
            next unless $stream->[0]->id eq $first->id;
            $stream->[0] = $stream->[1]->();
            splice @streams, $i, 1 unless $stream->[0];
        }
    }
    return $n;
}

sub _sort_events {
    my ($self, $events) = @_;
    return [sort {
        $b->created_at <=> $a->created_at
        || $a->id cmp $b->id
    } @$events];
}

1;

__END__

=head1 NAME

Net::Nostr::RelayStore - Indexed in-memory event storage for Nostr relays

=head1 SYNOPSIS

    use Net::Nostr::RelayStore;

    my $store = Net::Nostr::RelayStore->new(max_events => 10000);

    $store->store($event);                          # returns 1 (new) or 0 (duplicate)
    my $event = $store->get_by_id($id);             # or undef
    my $old   = $store->find_replaceable($pk, $k);  # or undef
    my $addr  = $store->find_addressable($pk, $k, $d);  # or undef
    $store->delete_by_id($id);                      # returns removed event or undef
    $store->delete_matching($pk, \@ids, \@addrs, $ts);  # NIP-09

    my $results = $store->query(\@filters);          # sorted, deduped, limit-aware
    my $count   = $store->count(\@filters);          # deduped count

    my $all = $store->all_events;                    # snapshot copy, sorted
    my $n   = $store->event_count;
    $store->clear;

=head1 DESCRIPTION

Provides indexed in-memory event storage for L<Net::Nostr::Relay>. Events
are indexed by id, pubkey, kind, pubkey+kind (replaceable), pubkey+kind+d_tag
(addressable), and tag values. Queries select candidates from these indexes
or walk the time index directly for small limits on common authors,
kinds and tag values. L<Net::Nostr::Filter/matches> checks the conditions.

This is the default storage backend. Third-party backends (SQLite, LMDB, etc.)
can implement the same method interface and be passed to L<Net::Nostr::Relay>
via the C<store> constructor option.

=head1 CONSTRUCTOR

=head2 new

Accepts named arguments as either a flat list or a single hash reference.

    my $store = Net::Nostr::RelayStore->new;
    my $store = Net::Nostr::RelayStore->new(max_events => 5000);

Strict constructor. Creates a new empty store. All arguments are optional.
Croaks on unknown arguments or invalid C<max_events> values.

=over

=item max_events

Maximum number of events to retain. When exceeded, the oldest event (by
C<created_at>) is evicted. Must be a positive integer. Defaults to unlimited.

=back

=head1 METHODS

=head2 with_transaction

    my $stored = $store->with_transaction(sub { $store->store($event) });

Runs a code reference once, synchronously, with no arguments. Reads on
this store see earlier writes in the callback. A normal return commits,
even for a false value. The callback receives the caller's scalar, list
or void context and its return value passes through unchanged.

A missing or non-code argument or a nested transaction croaks. If the
callback dies, the in-memory store undoes insertions, deletions, evictions
and C<clear>, restores its indexes and rethrows the original exception.
This does not validate events or undo changes to event objects themselves.
Use trusted events and do not yield to the event loop inside a transaction.

The journal covers only this class's indexes. A subclass must override
C<with_transaction> to opt in. Calling the inherited method directly on a
subclass croaks before invoking the callback. An override can delegate to
C<SUPER::with_transaction> for the in-memory indexes and must also cover
any additional state or persistent writes.

=head2 store

    my $ok = $store->store($event);

Stores an event. Returns 1 on success, 0 if the event is a duplicate (same
id already stored). Updates all indexes. If C<max_events> is set and the
store exceeds capacity after insertion, the oldest event is evicted.

For replaceable events (kind 0, 3, 10000-19999), the C<find_replaceable>
index always points to the newest event by C<created_at>, with lowest C<id>
as tiebreak. Storing an older replaceable event adds it to the store but
does not overwrite the index entry. The same applies to addressable events
(kind 30000-39999) via C<find_addressable>.

    $store->store($event);  # 1
    $store->store($event);  # 0 (duplicate)

=head2 get_by_id

    my $event = $store->get_by_id($event_id);

Returns the event with the given id, or C<undef> if not found.

=head2 find_replaceable

    my $event = $store->find_replaceable($pubkey, $kind);

Returns the newest stored replaceable event for the given pubkey and kind,
or C<undef> if none exists. When the store holds multiple versions (e.g.
an older event not yet cleaned up by the relay), this always returns the
one with the highest C<created_at> (lowest C<id> as tiebreak).
Replaceable kinds are 0, 3, and 10000-19999. A decimal C<$kind> string
with leading zeros matches the same kind as the integer value.
Invalid kinds return C<undef>.

=head2 find_addressable

    my $event = $store->find_addressable($pubkey, $kind, $d_tag);

Returns the newest stored addressable event for the given pubkey, kind,
and d tag, or C<undef> if none exists. When the store holds multiple
versions, this always returns the one with the highest C<created_at>
(lowest C<id> as tiebreak). Addressable kinds are 30000-39999. Leading
zeros in a decimal C<$kind> string are ignored. The C<$d_tag> value
must match exactly, including any leading zeros. Invalid kinds return C<undef>.

=head2 delete_by_id

    my $removed = $store->delete_by_id($event_id);

Removes the event with the given id from all indexes. Returns the removed
event, or C<undef> if not found. If the removed event was the current entry
in the replaceable or addressable index, the next best candidate (by
C<created_at> DESC, C<id> ASC) is promoted. If no candidates remain, the
index entry is cleared.

=head2 delete_matching

    my $count = $store->delete_matching($pubkey, \@ids, \@addresses, $before_ts);

NIP-09 bulk deletion. Deletes events owned by C<$pubkey> by event id or by
coordinate. Addressable events (kinds 30000-39999) use
C<"kind:pubkey:d_tag">, including an empty identifier when the first C<d>
tag is empty or missing. Replaceable events (kinds 0, 3, and 10000-19999)
use C<"kind:pubkey:"> regardless of any C<d> tags on the event. Coordinates
are matched exactly, preserving any colons or Unicode in the identifier.

Coordinate deletion removes B<all stored versions> with
C<created_at E<lt>= $before_ts>, including all versions at the cutoff.
Newer versions remain stored and do not prevent older versions from being
deleted. The cutoff does not apply to explicit event ids. Both forms skip
events belonging to a different pubkey, and kind 5 (deletion request)
events are never deleted. Unmatched references have no effect.
Returns the number of distinct events deleted; duplicate references or
overlap between ids and coordinates do not count an event more than once.

    $store->delete_matching($pk, [$event_id], [], 9999);
    $store->delete_matching($pk, [], ["30023:$pk:slug"], $deletion_ts);
    $store->delete_matching($pk, [], ["30023:$pk:"], $deletion_ts);  # empty identifier
    $store->delete_matching($pk, [], ["10000:$pk:"], $deletion_ts);  # replaceable

=head2 query

    my $events = $store->query(\@filters);

Returns an arrayref of events matching any of the given filters (OR across
filters, AND within each filter). Results are sorted by C<created_at> DESC
then C<id> ASC. The store checks expiration (NIP-40) when selecting
each match, before charging it to the filter's limit. Events matching
multiple filters are deduplicated. Each filter's C<limit> is respected
independently. An event matching two filters counts toward both limits
even though it appears only once. A C<limit> of 0 returns no events for
that filter. The store can stop scanning an ordered index as soon as it
has enough matches for that filter.

    my $results = $store->query([
        Net::Nostr::Filter->new(kinds => [1], limit => 10),
        Net::Nostr::Filter->new(authors => [$pk]),
    ]);

=head2 count

    my $n = $store->count(\@filters);

Counts distinct matching events across filters. Ignores filter limits
and excludes expired events. Counting does not require sorting candidates.

=head2 history_cursor

    my $next = $store->history_cursor($filter);
    my $event = $next->();

Opens a local scan of retained events, B<including expired events>. Use
this only for trusted local processing. It performs no authorization or
signature checks. Use L<Net::Nostr::Relay/each_visible> for reads subject
to relay access rules.

Requires exactly one L<Net::Nostr::Filter> object, otherwise croaks. The
cursor captures the filter at open, matches the same fields as L</query>
and applies its limit, including zero. Copying the filter preserves decimal
bounds and limits beyond the native integer range. Results are ordered
by descending C<created_at> and ascending C<id>. Call the returned code
reference with no arguments in scalar context for each event. Exhaustion
returns C<undef> on every subsequent call. Errors throw. Drop the
reference to stop early.

The memory store walks its ordered index without copying a result set.
A selective filter can still examine every retained event. A successful
insertion, deletion or C<clear> invalidates an active scan even if rolled
back. The next read croaks to avoid skipping or repeating events. Finish
reading before modifying the store. Rolling back C<clear> also invalidates
a cursor opened after the clear and before the rollback.

Subclasses must implement C<history_cursor> themselves or explicitly opt
into the memory index by overriding C<_check_history_read>. This hook
receives only the store and must throw if reading is unsafe, for example
after a failed write to persistent storage. It runs at open and before
each read until exhaustion. Its return value is ignored. Without either
override, calling the inherited method croaks.

=head2 all_events

    my $events = $store->all_events;

Returns a snapshot (array copy) of all stored events, sorted by
C<created_at> DESC then C<id> ASC. Mutating the returned arrayref does
not affect the store. Unlike L</query>, this includes expired events.

=head2 event_count

    my $n = $store->event_count;

Returns the number of events currently stored.

=head2 max_events

    my $max = $store->max_events;  # positive integer or undef

Returns the configured maximum event capacity, or C<undef> if unlimited.

=head2 clear

    $store->clear;

Removes all events and resets all indexes.

=head1 PLUGGABLE BACKENDS

For persistent storage install L<Net::Nostr::RelayStore::SQLite> or
L<Net::Nostr::RelayStore::Postgres> separately. Call its C<deploy_schema>
method and pass the store to L<Net::Nostr::Relay>. The default memory
store requires no database driver.

Third-party storage backends should implement the same public method interface:
C<store>, C<get_by_id>, C<find_replaceable>, C<find_addressable>,
C<delete_by_id>, C<delete_matching>, C<query>, C<count>, C<all_events>,
C<event_count>, and C<clear>. No base class or role is required -- the
interface is duck-typed.

L</history_cursor> is optional. Implementations must provide a consistent
scan or throw on invalidation, and release resources on early close.
C<query_cursor> serves unexpired matches for the relay and has a separate
contract documented in L<Net::Nostr::Relay>. The relay never substitutes a
history scan for a public query.

L<Net::Nostr::RelayStore::Test> provides reusable tests for these methods.

C<with_transaction> is optional. The relay uses it on this class, on
subclasses with an override, and on independent backends that implement
it. Otherwise the relay calls the individual methods directly and a failed
publication can leave partial changes.

A backend implementing L</with_transaction> must use the same transaction
for all reads and writes on the store during the callback. Serialize
conflicting operations or abort one of them. This includes decisions based
on absent rows, such as two writers competing to create the first event
for a replaceable key or address. Protect duplicate checks, replacements,
deletion targets and group authorization and state updates together.
The backend chooses the locking or isolation mechanism.

Return the callback result only after a successful commit. Throw on storage
errors, including begin and commit failures. On callback failure, roll back
and rethrow the original exception, preserving exception objects. Never
replay the callback. A disconnect during commit may leave the outcome
unknown even though the backend must report an error.

=head1 SEE ALSO

L<Net::Nostr::Relay>, L<Net::Nostr::Filter>, L<Net::Nostr::Event>,
L<NIP-01|https://github.com/nostr-protocol/nips/blob/master/01.md>,
L<NIP-09|https://github.com/nostr-protocol/nips/blob/master/09.md>,
L<NIP-40|https://github.com/nostr-protocol/nips/blob/master/40.md>

=cut
