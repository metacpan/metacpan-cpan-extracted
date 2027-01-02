package Net::Nostr::RelayStore::Test;

use strictures 2;
use Carp qw(croak);
use Exporter qw(import);
use Scalar::Util qw(blessed);
use Test::More import => [qw(subtest is is_deeply ok)];
use Net::Nostr::_ConstructorArgs ();
use Net::Nostr::Event;
use Net::Nostr::Filter;
use Net::Nostr::Key;
use Net::Nostr::RelayStore;

our @EXPORT_OK = qw(run_storage_contract_tests);

sub _signed {
    my ($key, $kind, $time, $content, @tags) = @_;
    my $event = Net::Nostr::Event->new(
        pubkey => $key->pubkey_hex, kind => $kind, created_at => $time,
        content => $content, tags => \@tags,
    );
    $key->sign_event($event);
    return $event;
}

sub _ids { return [map { $_->id } @_] }

sub _check_cursor {
    my ($next, $expected, $name) = @_;
    for my $event (@$expected) {
        my $got = $next->();
        is_deeply($got && $got->to_hash, $event->to_hash, "$name returns signed event");
    }
    is(scalar $next->(), undef, "$name exhausted");
    is(scalar $next->(), undef, "$name remains exhausted");
}

sub _supports_history {
    my ($store) = @_;
    my $cursor = $store->can('history_cursor') or return 0;
    return 1 if ref($store) eq 'Net::Nostr::RelayStore'
        || $cursor != \&Net::Nostr::RelayStore::history_cursor;
    return $store->can('_check_history_read') != \&Net::Nostr::RelayStore::_check_history_read;
}

sub run_storage_contract_tests {
    my %args = Net::Nostr::_ConstructorArgs::normalize(@_);
    my $name = delete $args{name};
    my $factory = delete $args{factory};
    croak 'unknown argument(s): ' . join(', ', sort keys %args) if keys %args;
    croak 'name is required' unless defined $name && !ref($name) && length $name;
    croak 'factory must be a code reference' unless ref($factory) eq 'CODE';
    my $store = $factory->();
    croak 'factory must return a relay store' unless blessed($store);
    for my $method (qw(store get_by_id delete_by_id delete_matching find_replaceable
                       find_addressable query count event_count all_events clear)) {
        croak "store is missing $method" unless $store->can($method);
    }
    my $count = $store->event_count;
    croak 'factory must return an empty store'
        unless defined($count) && !ref($count) && $count eq '0';

    subtest $name => sub {
        my $key = Net::Nostr::Key->new;
        my $other = Net::Nostr::Key->new;
        _queries($store, $key, $other);
        $store->clear;
        is($store->event_count, 0, 'clear removes all events');
        _decimal_kinds($store, $key);
        $store->clear;
        _versions($store, $key, $other);
        if (_supports_history($store)) {
            my @past = map { _signed($key, 14142, $_, 'retained', ['expiration','99']) } (15, 10);
            $store->store($_) for @past;
            my $filter = Net::Nostr::Filter->new(authors => [$key->pubkey_hex], kinds => [14142]);
            is_deeply($store->query([$filter]), [], 'expired versions omitted from ordinary query');
            _check_cursor($store->history_cursor($filter), \@past, 'older versions at one coordinate');
        }
        if (Net::Nostr::RelayStore::_transaction_method($store)) {
            $store->clear;
            _transactions($store, $key);
        }
    };
    return;
}

sub _queries {
    my ($store, $key, $other) = @_;
    my $value = "A:\x{2603}";
    my $first = _signed($key, 1, 30, "Mixed CASE \x{1f600}",
        ['topic_id'], ['topic_id',$value,'extra'], ['topic_id',$value], ['t','one'], ['t','two']);
    my $second = _signed($key, 1, 20, 'second', ['topic_id',lc $value], ['t','one']);
    my $third = _signed($other, 2, 20, 'third', ['topic_id',$value], ['t','three']);
    my $expired = _signed($key, 1, 40, 'expired', ['expiration','41'], ['topic_id',$value]);
    my @visible = ($first, sort { $a->id cmp $b->id } ($second, $third));
    for my $event ($second, $expired, $third, $first) {
        is($store->store($event), 1, 'insert by ID');
    }
    is($store->store($first), 0, 'duplicate');
    is($store->event_count, 4, 'retained count includes expiry');
    is_deeply($store->get_by_id($first->id)->to_hash, $first->to_hash, 'signed body and ordered tags');
    is_deeply(_ids(@{$store->all_events}), _ids($expired, @visible), 'all retained, in order');

    my $all = Net::Nostr::Filter->new;
    my $top = Net::Nostr::Filter->new(kinds => [1], limit => 1);
    my $exact = Net::Nostr::Filter->new(ids => [$first->id]);
    my $zero = Net::Nostr::Filter->new(limit => 0);
    my $tag = Net::Nostr::Filter->new('#topic_id' => [$value]);

    # Each predicate must exclude a row on its own. A compound filter
    # alone can hide a missing WHERE clause behind a different predicate.
    for my $case (
        ['ids', {ids => [$second->id]}, [$second]],
        ['authors', {authors => [$other->pubkey_hex]}, [$third]],
        ['kinds', {kinds => [2]}, [$third]],
        ['since', {since => 30}, [$first], [$expired, $first]],
        ['until', {until => 20}, [@visible[1,2]]],
        ['search', {search => 'case MIXED'}, [$first]],
        ['#t', {'#t' => ['absent', 'two']}, [$first]],
        ['both tags', {'#topic_id' => [$value], '#t' => ['one']}, [$first]],
    ) {
        my ($name, $args, $expected, $history) = @$case;
        my $filter = Net::Nostr::Filter->new($args);
        is_deeply(_ids(@{$store->query([$filter])}), _ids(@$expected), "query by $name");
        is($store->count([$filter]), scalar @$expected, "count by $name");
        _check_cursor($store->query_cursor($filter), $expected, "query cursor by $name")
            if $store->can('query_cursor');
        _check_cursor($store->history_cursor($filter), $history // $expected, "history by $name")
            if _supports_history($store);
    }

    my $compound = Net::Nostr::Filter->new(authors => [$key->pubkey_hex], kinds => [1],
        '#topic_id' => [$value], '#t' => ['absent','two'], since => 30, until => 30, search => 'case MIXED');
    for my $case (
        [[$all], \@visible, 'ordered visible events'],
        [[$compound], [$first], 'tag conjunction, author, kind, search and inclusive bounds'],
        [[$tag], [$first,$third], 'exact multi-character tag and case'],
        [[$exact,$top], [$first], 'overlap consumes the second filter limit'],
        [[$top,$exact], [$first], 'filter order does not affect union'],
        [[Net::Nostr::Filter->new(kinds => [1,1], limit => 2)], [$first,$second],
            'repeated list values do not spend a filter limit twice'],
        [[$top,$tag], [$first,$third], 'deduplicated union'],
        [[$zero], [], 'zero limit'],
    ) {
        my ($filters, $expected, $description) = @$case;
        is_deeply(_ids(@{$store->query($filters)}), _ids(@$expected), $description);
    }
    is($store->count([$top, $tag]), 3, 'count ignores limits, duplicates and expired events');
    if (_supports_history($store)) {
        my $one = $store->history_cursor($tag);
        my $two = $store->history_cursor($top);
        is($one->()->id, $expired->id, 'local history includes expiry');
        _check_cursor($two, [$expired], 'limited interleaved history');
        _check_cursor($one, [$first,$third], 'filtered history');
        _check_cursor($store->history_cursor($zero), [], 'zero history limit');
    }
    if ($store->can('query_cursor')) {
        my $one = $store->query_cursor($all);
        my $two = $store->query_cursor($tag);
        is($one->()->id, $first->id, 'cursor skips expired event');
        is($store->get_by_id($second->id)->id, $second->id, 'point lookup with cursors open');
        _check_cursor($two, [$first,$third], 'filtered query cursor');
        _check_cursor($one, [@visible[1,2]], 'interleaved query cursor');
        my $early = $store->query_cursor($all);
        my $row = $early->();
        is($row->id, $first->id, 'first row before early close');
        undef $early;
        _check_cursor($store->query_cursor($exact), [$first], 'query after early close');
    }
}

sub _decimal_kinds {
    my ($store, $key) = @_;
    my $pk = $key->pubkey_hex;
    my $note = _signed($key, '0001', 10, 'note');
    my $meta = _signed($key, '000', 20, '{}');
    my $post = _signed($key, '030023', 30, 'post', ['d', '001']);
    $store->store($_) for $note, $meta, $post;

    my $filter = Net::Nostr::Filter->new(kinds => [1, 30023]);
    is_deeply(_ids(@{$store->query([$filter])}), _ids($post, $note), 'query padded event kinds');
    is($store->count([$filter]), 2, 'count padded event kinds');
    _check_cursor($store->history_cursor($filter), [$post, $note], 'decimal kind history')
        if _supports_history($store);
    _check_cursor($store->query_cursor($filter), [$post, $note], 'decimal kind query')
        if $store->can('query_cursor');

    for my $kind (0, '00') {
        my $found = $store->find_replaceable($pk, $kind);
        is($found && $found->id, $meta->id, "lookup replaceable kind $kind");
    }
    for my $kind (30023, '0030023') {
        my $found = $store->find_addressable($pk, $kind, '001');
        is($found && $found->id, $post->id, "lookup addressable kind $kind");
    }
    is($store->find_addressable($pk, 30023, '1'), undef, 'identifier remains literal');
    is($store->delete_matching($pk, [], ["0:$pk:", "30023:$pk:001"], 30), 2,
        'canonical coordinates remove both padded kinds');
    is_deeply(_ids(@{$store->all_events}), _ids($note), 'unrelated note retained');
}

sub _versions {
    my ($store, $key, $other) = @_;
    my $pk = $key->pubkey_hex;
    my $slug = "a:b:\x{2603}";
    my ($low, $high) = sort { $a->id cmp $b->id }
        map { _signed($key, 0, 20, $_) } qw(one two);
    my ($old, $cutoff, $new) = map {
        _signed($key, 30023, $_, 'post', ['d',$slug], ['d','ignored'])
    } 10, 20, 30;
    my $foreign = _signed($other, 1, 10, 'other');
    my $request = _signed($key, 5, 20, 'delete', ['e',$old->id]);
    $store->store($_) for $low, $high, $new, $old, $cutoff, $foreign, $request;
    is($store->event_count, 7, 'different IDs at the same coordinate coexist');
    is($store->find_replaceable($pk, 0)->id, $low->id, 'lowest ID wins tie');
    is($store->delete_by_id($low->id)->id, $low->id, 'removed event returned');
    is($store->delete_by_id($low->id), undef, 'missing ID');
    is($store->find_replaceable($pk, 0)->id, $high->id, 'promotes retained version');
    is($store->find_addressable($pk, 30023, $slug)->id, $new->id, 'newest by first d tag');
    is($store->find_addressable($pk, 30023, 'ignored'), undef, 'later d tag ignored');
    is($store->delete_matching($pk, [$old->id, $foreign->id, $request->id],
        ["30023:$pk:$slug"], 20), 2, 'delete all owned versions through cutoff once');
    is_deeply(_ids(@{$store->all_events}),
        _ids($new, (sort { $a->id cmp $b->id } ($high, $request)), $foreign),
        'preserve later version, other author and deletion request');
}

sub _transactions {
    my ($store, $key) = @_;
    my $event = _signed($key, 0, 10, 'original');
    my $other = _signed($key, 0, 20, 'replacement');
    my ($scalar_calls, $scalar) = (0, 0);
    my $zero = $store->with_transaction(sub {
        $scalar_calls++;
        $scalar = defined(wantarray) && !wantarray;
        $store->store($event);
        return 0;
    });
    is($scalar_calls, 1, 'scalar callback runs once');
    ok($scalar, 'scalar context');
    is($zero, 0, 'false is a normal return');
    is($store->event_count, 1, 'false commits');
    my $error = bless {}, 'Net::Nostr::RelayStore::Test::Failure';
    my $calls = 0;
    eval {
        $store->with_transaction(sub {
            $calls++;
            $store->delete_by_id($event->id);
            $store->store($other);
            is($store->find_replaceable($key->pubkey_hex, 0)->id, $other->id, 'reads own changes');
            die $error;
        });
    };
    is($@, $error, 'exception identity preserved');
    is($calls, 1, 'no callback replay');
    is_deeply(_ids(@{$store->all_events}), _ids($event), 'rollback restores original');
    my $list_calls = 0;
    my @result = $store->with_transaction(sub {
        $list_calls++;
        return wantarray ? (1, 2) : 2;
    });
    is($list_calls, 1, 'list callback runs once');
    is_deeply(\@result, [1,2], 'list context');
    my $void_calls = 0;
    my $void;
    $store->with_transaction(sub { $void_calls++; $void = !defined wantarray });
    is($void_calls, 1, 'void callback runs once');
    ok($void, 'void context');

    my $nested = 0;
    my $ok = eval {
        $store->with_transaction(sub {
            $store->store($other);
            $store->with_transaction(sub { $nested++ });
        });
        1;
    };
    ok(!$ok, 'nested transaction throws');
    is($nested, 0, 'nested callback never runs');
    is_deeply(_ids(@{$store->all_events}), _ids($event), 'outer transaction rolled back');
}

1;

__END__

=head1 NAME

Net::Nostr::RelayStore::Test - Shared conformance tests for relay stores

=head1 SYNOPSIS

    use Test::More;
    use Net::Nostr::RelayStore;
    use Net::Nostr::RelayStore::Test qw(run_storage_contract_tests);

    run_storage_contract_tests(
        name => 'in-memory relay store',
        factory => sub { Net::Nostr::RelayStore->new },
    );
    done_testing;

=head1 FUNCTIONS

=head2 run_storage_contract_tests

Runs a L<Test::More> subtest against a disposable store. Import this
function explicitly. Pass named arguments as a list or hash reference.
C<name> must be a nonempty string. C<factory> must be a code reference
taking no arguments and returning a fresh, initialized, empty store with
no eviction enabled. Keep any required resources alive throughout the test.

B<Use only isolated test storage.> The suite inserts and deletes signed
events and calls C<clear>. It checks the option names and types, the
required store methods and the initial event count before writing. Invalid
configuration croaks. The caller is responsible for isolation, cleanup and
disabling eviction.

Checks signed event round trips, individual filter predicates, tag
conjunctions, independent limits, ordering, counts, expiration, retained
versions and deletion. Checks that decimal kinds with leading zeros
work in queries, counts, coordinate lookups and deletions. Supported
cursors are checked in scalar context.
For L<Net::Nostr::RelayStore> subclasses, inherited history scans are
tested only when the subclass opts in. Transaction tests check callback
context, single execution, rejection of nesting and rollback.
Backend tests must separately verify persistence, resource consumption,
concurrent writers and driver failures. Results are reported through
L<Test::More>. Call C<done_testing> in the surrounding test file.

=head1 SEE ALSO

L<Net::Nostr::RelayStore>, L<Net::Nostr::Relay>,
L<NIP-01|https://github.com/nostr-protocol/nips/blob/master/01.md>,
L<NIP-09|https://github.com/nostr-protocol/nips/blob/master/09.md>,
L<NIP-40|https://github.com/nostr-protocol/nips/blob/master/40.md>

=cut
