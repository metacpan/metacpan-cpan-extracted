use strictures 2;
use Test::More;
use JSON ();
use lib 't/lib';
use TestFixtures qw(store_for event test_schema);
use Net::Nostr::Relay;

{
    package Local::Peer;
    sub send { push @{$_[0]}, JSON::decode_json($_[1]) }

    package Local::Relay;
    use parent 'Net::Nostr::Relay';
    sub broadcast {
        my ($self, $event) = @_;
        die 'not committed' unless $self->store->dbh->pg_ping == 1;
        push @{$self->{sent}}, $event->id;
    }
}

test_schema();
my ($a, $b) = map { store_for() } 1..2;
for my $kind (0, 30023) {
    for my $present (0, 1) {
        subtest "kind $kind competing writers, incumbent = $present" => sub {
            $a->clear;
            my ($old, $first, $other) = map {
                event($_, kind => $kind, tags => [['d', 'same']])
            } (10, 30, 20);
            $a->store($old) if $present;
            my ($left, $right) = map { Local::Relay->new(store => $_) } ($a, $b);
            my ($one, $two) = map { bless [], 'Local::Peer' } 1..2;
            $left->_connections({ c => $one });
            $right->_connections({ c => $two });
            my (@warnings, $calls);
            {
                # Pause A after its coordinate lookup. B publishes and
                # commits on an independent connection before A resumes.
                my $method = $kind ? 'find_addressable' : 'find_replaceable';
                my $original = $a->can($method);
                no strict 'refs';
                no warnings 'redefine';
                local *{"Net::Nostr::RelayStore::Postgres::$method"} = sub {
                    my $found = $original->(@_);
                    if ($_[0] == $a && !($calls++)) {
                        $right->_handle_event('c', $other);
                    }
                    return $found;
                };
                local $SIG{__WARN__} = sub { push @warnings, @_ };
                $left->_handle_event('c', $first);
            }
            is($calls, 1, 'no callback replay');
            is_deeply($right->{sent}, [$other->id], 'winner broadcast after commit');
            is_deeply($one->[-1], ['OK', $first->id, JSON::false, 'error: event storage failed'],
                'conflicting publisher receives generic error');
            like(join('', @warnings), qr/serializ/i, 'serialization conflict logged');
            ok(!$left->{sent}, 'aborted write never broadcast');
            is($a->event_count, 1, 'only winner stored');
            ok($a->get_by_id($other->id), 'winner visible to loser');
            $left->_handle_event('c', $first);
            is_deeply($left->{sent}, [$first->id], 'fresh submission succeeds');
            is($b->event_count, 1, 'one event after resubmission');
            ok($b->get_by_id($first->id), 'newest replaces winner');
        };
    }
}

my ($old, $new) = map { event($_, kind => 0) } (10, 20);
for my $operation (qw(query count each_visible REQ COUNT)) {
    for my $reverse (0, 1) {
        subtest "$operation during replacement, new ID first = $reverse" => sub {
            $b->clear;
            $b->store($old);
            my @filters = map { Net::Nostr::Filter->new(ids => [$_->id]) }
                ($reverse ? ($new, $old) : ($old, $new));
            my $relay = Net::Nostr::Relay->new(store => $a);
            $relay->_stop_cleanup;
            my $peer = bless [], 'Local::Peer';
            $relay->_connections({ c => $peer });

            # Commit on another connection just after the first DECLARE,
            # including when that cursor will yield no rows.
            my $open = $a->can('_open_cursor');
            my $opened = 0;
            no warnings 'redefine';
            local *Net::Nostr::RelayStore::Postgres::_open_cursor = sub {
                my $cursor = $open->(@_);
                if ($_[0] == $a && !$opened++) {
                    $b->with_transaction(sub {
                        $b->delete_by_id($old->id);
                        $b->store($new);
                    });
                }
                return $cursor;
            };

            if ($operation eq 'query') {
                is_deeply([map { $_->id } @{$a->query(\@filters)}], [$old->id], 'one snapshot');
            } elsif ($operation eq 'count') {
                is($a->count(\@filters), 1, 'exact count');
            } elsif ($operation eq 'each_visible') {
                my @seen;
                is($relay->each_visible(filters => \@filters, emit => sub { push @seen, $_[0]->id }),
                    1, 'exact visible count');
                is_deeply(\@seen, [$old->id], 'one visible version');
            } elsif ($operation eq 'REQ') {
                $relay->_handle_req('c', 'sub', @filters);
                is_deeply([map { $_->[2]{id} } grep { $_->[0] eq 'EVENT' } @$peer],
                    [$old->id], 'one version sent');
                is($peer->[-1][0], 'EOSE', 'request completed');
            } else {
                $relay->_handle_count('c', 'sub', @filters);
                is_deeply($peer, [['COUNT', 'sub', { count => 1 }]], 'exact wire count');
            }
            is($a->dbh->pg_ping, 1, 'read transaction released');
            is($a->find_replaceable($new->pubkey, 0)->id, $new->id, 'next read sees replacement');
        };
    }
}

subtest 'overlapping limits and EOSE hints share a snapshot' => sub {
    $b->clear;
    my @notes = map { event($_, tags => [['t', 'x']], content => "note $_") } (40, 30, 20);
    $b->store($_) for @notes;
    my $relay = Net::Nostr::Relay->new(store => $a, eose_hints => 1);
    $relay->_stop_cleanup;
    my $peer = bless [], 'Local::Peer';
    $relay->_connections({ c => $peer });
    my $open = $a->can('_open_cursor');
    my $opened = 0;
    no warnings 'redefine';
    local *Net::Nostr::RelayStore::Postgres::_open_cursor = sub {
        my $cursor = $open->(@_);
        $b->clear if $_[0] == $a && !$opened++;
        return $cursor;
    };
    $relay->_handle_req('c', 'sub',
        Net::Nostr::Filter->new('#t' => ['x'], limit => 1),
        Net::Nostr::Filter->new(search => 'note', limit => 2));
    is_deeply([map { $_->[2]{id} } grep { $_->[0] eq 'EVENT' } @$peer],
        [map { $_->id } @notes[0,1]], 'each filter spends its own limit before deduplication');
    is_deeply($peer->[-1], ['EOSE', 'sub', ['auth', 'more']], 'third match omitted in original snapshot');
    is($a->event_count, 0, 'next statement sees committed clear');
};

done_testing;
