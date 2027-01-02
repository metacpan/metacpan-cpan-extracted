use strictures 2;
use Test::More;
use JSON ();
use lib 't/lib';
use TestFixtures qw(make_key_from_hex signed_event free_port relay_peer);
use Net::Nostr::Relay;

{
    package Local::Connection;
    sub send {
        my ($self, $wire) = @_;
        my $msg = JSON::decode_json($wire);
        push @{$self->{messages}}, $msg;
        push @{$self->{trace}}, $msg->[0];
    }

    package Local::Relay;
    use parent 'Net::Nostr::Relay';
    sub broadcast {
        my ($self, $event) = @_;
        push @{$self->store->{trace}}, 'broadcast ' . $event->kind;
    }

    package Local::Store;
    use parent 'Net::Nostr::RelayStore';
    sub with_transaction {
        my ($self, $code) = @_;
        push @{$self->{trace}}, 'begin';
        my $result = $self->SUPER::with_transaction(sub {
            my $value = $code->();
            die "private commit detail\n" if $self->{fail_commit};
            return $value;
        });
        push @{$self->{trace}}, 'commit';
        die "private lost acknowledgement\n" if $self->{lost_ack};
        return $result;
    }
    sub delete_by_id {
        my ($self, $id) = @_;
        return undef if $self->{miss_delete} || ($self->{miss_id} // '') eq $id;
        return $self->SUPER::delete_by_id($id);
    }
    sub get_by_id {
        my $self = shift;
        push @{$self->{trace}}, 'lookup';
        die "private lookup detail\n" if $self->{fail_lookup};
        return $self->SUPER::get_by_id(@_);
    }
    sub find_addressable {
        my $self = shift;
        push @{$self->{trace}}, 'address';
        die "invalid: private group detail\n" if $self->{fail_group};
        return $self->SUPER::find_addressable(@_);
    }
    sub store {
        my ($self, $event) = @_;
        push @{$self->{trace}}, 'store ' . $event->kind;
        return 0 if ($self->{conflict} // -1) == $event->kind;
        die "private write detail\n" if ($self->{fail_kind} // -1) == $event->kind;
        return $self->SUPER::store($event);
    }

    package Local::Legacy;
    sub get_by_id { $_[0]{rows}{$_[1]} }
    sub store {
        my ($self, $event) = @_;
        die "private roster failure\n" if $event->kind == 39002;
        $self->{rows}{$event->id} = $event;
        return 1;
    }
    sub find_addressable { return undef }
    sub query { return [] }
    sub find_replaceable { (values %{$_[0]{rows}})[0] }
    sub delete_by_id { delete $_[0]{rows}{$_[1]} }
}

my $author = make_key_from_hex('1' x 64);
my $master = make_key_from_hex('3' x 64);
my $note = signed_event($author, kind => 1, content => 'keep me');

sub setup {
    my ($store, %options) = @_;
    $store ||= Local::Store->new;
    $store->{trace} = [];
    my $relay = Local::Relay->new(store => $store, %options);
    my $conn = bless {trace => $store->{trace}, messages => []}, 'Local::Connection';
    $relay->_connections({c => $conn});
    return ($relay, $store, $conn->{messages});
}

sub check_failure {
    my ($relay, $messages, $event, $detail) = @_;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $ok = eval { $relay->_handle_event('c', $event); 1 };
    ok($ok, 'exception contained by the relay') or diag $@;
    is_deeply($messages, [['OK', $event->id, JSON::false, 'error: event storage failed']],
        'one negative OK without backend details');
    like(join('', @warnings), qr/\Q$detail\E/, 'original diagnostic logged locally');
    ok(!grep(/^broadcast/, @{$relay->store->{trace}}), 'nothing was broadcast');
}

subtest 'only committed events reach the publisher and subscribers' => sub {
    my $policies = 0;
    my ($relay, $store, $messages) = setup(undef, on_event => sub { $policies++; return 1 });
    $relay->_handle_event('c', $note);
    is_deeply($store->{trace}, [qw(begin lookup), 'store 1', qw(commit OK), 'broadcast 1'],
        'duplicate check and write inside transaction, delivery afterwards');
    is_deeply($messages->[0], ['OK', $note->id, JSON::true, ''], 'accepted');
    @{$store->{trace}} = ();
    $relay->_handle_event('c', $note);
    is_deeply($store->{trace}, [qw(begin lookup commit OK)], 'duplicate has no writes or broadcast');
    like($messages->[1][3], qr/^duplicate:/, 'duplicate response');
    is($policies, 2, 'one policy invocation per publication');
};

for my $kind (0, 30023) {
    subtest "kind $kind replacement rolls back on commit failure" => sub {
        my ($relay, $store, $messages) = setup();
        my @events = map { signed_event($author, kind => $kind, content => $_,
            created_at => 100, tags => [['d', 'topic']]) } qw(one two);
        my ($winner, $loser) = sort { $a->id cmp $b->id } @events;
        $store->store($loser);
        $store->{fail_commit} = 1;
        check_failure($relay, $messages, $winner, 'private commit detail');
        is_deeply($store->all_events, [$loser], 'previous version remains');
        delete $store->{fail_commit};
        $relay->_handle_event('c', $winner);
        $relay->_handle_event('c', $loser);
        is_deeply($store->all_events, [$winner], 'lowest ID wins the tie after retry');
        like($messages->[-1][3], qr/^duplicate:/, 'stale version acknowledged as duplicate');
        is(scalar(grep { /^broadcast/ } @{$store->{trace}}), 1, 'only winner broadcast');
    };
}

subtest 'an unexpected insert conflict cannot discard the previous winner' => sub {
    my ($relay, $store, $messages) = setup();
    my ($old, $new) = map { signed_event($author, kind => 0, created_at => $_) } 1, 2;
    $store->store($old);
    $store->{conflict} = 0;
    check_failure($relay, $messages, $new, 'insert');
    is_deeply($store->all_events, [$old], 'conflict rolled back replacement');
    delete $store->{conflict};
    $store->{miss_delete} = 1;
    @$messages = ();
    check_failure($relay, $messages, $new, 'delete');
    is_deeply($store->all_events, [$old], 'lost comparison cannot create two winners');
};

subtest 'deletion targets and request form a single change' => sub {
    my ($relay, $store, $messages) = setup();
    my $article = signed_event($author, kind => 30023, tags => [['d','slug']], created_at => 100);
    $store->store($_) for $note, $article;
    my $request = signed_event($author, kind => 5, created_at => 100,
        tags => [['e', $note->id], ['a', '30023:' . $author->pubkey_hex . ':slug']]);
    $store->{fail_kind} = 5;
    check_failure($relay, $messages, $request, 'private write detail');
    is_deeply($store->all_events, [$note, $article], 'all targets restored');
    delete $store->{fail_kind};
    $relay->_handle_event('c', $request);
    is_deeply($store->all_events, [$request], 'successful delete retains request');
};

subtest 'group plan and all generated events share the commit' => sub {
    my ($relay, $store, $messages) = setup(undef, groups => Net::Nostr::RelayGroups->new(key => $master));
    my $create = signed_event($author, kind => 9007, tags => [['h','test']]);
    $relay->_neg_sessions({c => {session => 1}});
    $store->{fail_kind} = 39002;
    check_failure($relay, $messages, $create, 'private write detail');
    is($store->event_count, 0, 'no partial group, roster, membership or moderation events');
    is_deeply($relay->_neg_sessions, {c => {session => 1}}, 'failed change leaves sessions intact');

    delete $store->{fail_kind};
    @{$store->{trace}} = ();
    $relay->_handle_event('c', $create);
    my $trace = join ' ', @{$store->{trace}};
    like($trace, qr/^begin lookup address .*store 9007 .*store 39002 .*commit broadcast /,
        'the transaction includes policy reads and generated writes');
    unlike($trace, qr/(?:broadcast|OK).*commit/, 'no delivery before commit');
    is(scalar(grep { /^broadcast/ } @{$store->{trace}}), $store->event_count,
        'each committed event broadcast once');
    is_deeply($relay->_neg_sessions, {}, 'committed change invalidates reconciliation state');
    my $blocked = signed_event($author, kind => 9007, tags => [['h','test']], content => 'again');
    $relay->_handle_event('c', $blocked);
    ok(!$messages->[-1][2], 'group rejection not accepted');
    like($messages->[-1][3], qr/^duplicate: group already exists/, 'policy reason preserved');
};

subtest 'lost group commit acknowledgement invalidates prior access snapshots' => sub {
    my ($relay, $store, $messages) = setup(undef, groups => Net::Nostr::RelayGroups->new(key => $master));
    my $create = signed_event($author, kind => 9007, tags => [['h','private']]);
    $relay->_handle_event('c', $create);
    my $edit = signed_event($author, kind => 9002, tags => [['h','private'], ['private']]);
    $relay->_neg_sessions({c => {session => 1}});
    @$messages = ();
    @{$store->{trace}} = ();
    $store->{lost_ack} = 1;
    check_failure($relay, $messages, $edit, 'private lost acknowledgement');
    ok($store->get_by_id($edit->id), 'the access change did commit');
    is_deeply($relay->_neg_sessions, {}, 'stale permissions cannot survive an uncertain commit');
};

subtest 'group access read errors are not policy rejections' => sub {
    my ($relay, $store, $messages) = setup(undef, groups => Net::Nostr::RelayGroups->new(key => $master));
    $store->{fail_group} = 1;
    check_failure($relay, $messages, signed_event($author, kind => 1, tags => [['h','test']]),
        'invalid: private group detail');
};

subtest 'lost commit acknowledgement is never retried automatically' => sub {
    my ($relay, $store, $messages) = setup();
    $store->{lost_ack} = 1;
    check_failure($relay, $messages, $note, 'private lost acknowledgement');
    is_deeply($store->all_events, [$note], 'the write can be durable despite an error');
    is(scalar(grep { $_ eq 'begin' } @{$store->{trace}}), 1, 'one transaction only');
    delete $store->{lost_ack};
    $relay->_handle_event('c', $note);
    like($messages->[-1][3], qr/^duplicate:/, 'publisher retry resolves as duplicate');
};

subtest 'a delivery failure cannot suppress the acknowledgement of a committed group change' => sub {
    my ($relay, $store, $messages) = setup(undef, groups => Net::Nostr::RelayGroups->new(key => $master));
    my $create = signed_event($author, kind => 9007, tags => [['h','delivery']]);
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    no warnings 'redefine';
    local *Local::Relay::broadcast = sub { die "private delivery detail\n" if $_[1]->kind == 39000 };
    my $ok = eval { $relay->_handle_event('c', $create); 1 };
    ok($ok, 'delivery exception stays local');
    is_deeply($messages, [['OK', $create->id, JSON::true, '']], 'one successful OK after commit');
    like(join('', @warnings), qr/private delivery detail/, 'diagnostic logged locally');
};

subtest 'ephemeral publications and policy rejections need no write transaction' => sub {
    my ($relay, $store, $messages) = setup();
    my $event = signed_event($author, kind => 20001);
    $relay->_handle_event('c', $event);
    is_deeply($store->{trace}, ['lookup', 'OK', 'broadcast 20001'], 'ephemeral delivered directly');
    is($store->event_count, 0, 'ephemeral not retained');
    @{$store->{trace}} = ();
    $relay->on_event(sub { return (0, 'blocked: no') });
    $relay->_handle_event('c', $note);
    is_deeply($store->{trace}, ['OK'], 'policy rejection precedes transaction');
};

subtest 'existing duck-typed stores still handle replacements' => sub {
    my ($relay, $store, $messages) = setup(bless {}, 'Local::Legacy');
    my ($older, $newer) = map { signed_event($author, kind => 0, created_at => $_) } 1, 2;
    $relay->_handle_event('c', $_) for $older, $newer, $older;
    is_deeply([values %{$store->{rows}}], [$newer], 'only the newer version remains');
    is_deeply($store->{trace}, ['OK','broadcast 0','OK','broadcast 0','OK'], 'legacy delivery order');
};

subtest 'partial group writes on legacy stores invalidate access snapshots' => sub {
    my ($relay, $store, $messages) = setup(bless({}, 'Local::Legacy'),
        groups => Net::Nostr::RelayGroups->new(key => $master));
    my $create = signed_event($author, kind => 9007, tags => [['h','legacy']]);
    $relay->_neg_sessions({c => {session => 1}});
    check_failure($relay, $messages, $create, 'private roster failure');
    ok($store->get_by_id($create->id), 'legacy store retains partial writes');
    is_deeply($relay->_neg_sessions, {}, 'old access checks cannot be reused');
};

subtest 'local batch replacement rolls back and injection stays raw' => sub {
    my ($relay, $store) = setup();
    is($relay->inject_event($note), 1, 'local insert');
    is($relay->inject_event($note), 0, 'local duplicate');
    $store->{fail_kind} = 5;
    eval { $relay->events([signed_event($author, kind => 2), signed_event($author, kind => 5)]) };
    like($@, qr/private write detail/, 'local API propagates storage errors');
    is_deeply($relay->events, [$note], 'failed reset restores prior data');
    is_deeply([grep { /^broadcast/ } @{$store->{trace}}], [], 'local writes never broadcast');
};

{
    package Local::ExternalStore;
    use parent 'Net::Nostr::RelayStore';
    sub store {
        my ($self, $event) = @_;
        die "write failed\n" if $self->{fail};
        $self->{persisted}{$event->id} = 1;
        return $self->SUPER::store($event);
    }
    sub delete_by_id {
        my ($self, $id) = @_;
        delete $self->{persisted}{$id};
        return $self->SUPER::delete_by_id($id);
    }
}

subtest 'inheriting the memory store does not opt external state into its journal' => sub {
    my ($relay, $store, $messages) = setup(Local::ExternalStore->new);
    my $called = 0;
    eval { $store->with_transaction(sub { $called++ }) };
    like($@, qr/subclass/, 'direct use requires an explicit override');
    is($called, 0, 'unsafe transaction never started');
    my ($old, $new) = map { signed_event($author, kind => 0, created_at => $_) } 1, 2;
    is($relay->inject_event($old), 1, 'local writes still work on subclasses');
    $store->{fail} = 1;
    check_failure($relay, $messages, $new, 'write failed');
    is_deeply([sort map { $_->id } @{$relay->events}], [sort keys %{$store->{persisted}}],
        'legacy partial failure leaves memory consistent with persisted state');
    delete $store->{fail};
    $relay->_handle_event('c', $new);
    ok($messages->[-1][2], 'legacy store remains writable');
};

sub group_with_post {
    my ($store) = @_;
    my ($relay, $db, $messages) = setup($store, groups => Net::Nostr::RelayGroups->new(key => $master));
    my $create = signed_event($author, kind => 9007, tags => [['h','test']]);
    my $post = signed_event($author, kind => 1, tags => [['h','test']], created_at => time - 120);
    $relay->_handle_event('c', $_) for $create, $post;
    ok($messages->[0][2] && $messages->[1][2], 'group and post accepted');
    @$messages = ();
    @{$db->{trace}} = ();
    return ($relay, $db, $messages, $post);
}

for my $kind (9005, 9008) {
    subtest "kind $kind cannot commit while a planned deletion target remains" => sub {
        my ($relay, $store, $messages, $post) = group_with_post();
        my @tags = (['h','test']);
        push @tags, ['e',$post->id] if $kind == 9005;
        my $delete = signed_event($author, kind => $kind, tags => \@tags);
        my $before = $relay->events;
        $store->{miss_id} = $post->id;
        check_failure($relay, $messages, $delete, 'delete');
        is_deeply($relay->events, $before, 'request and any earlier deletions rolled back');
        delete $store->{miss_id};
        $relay->_handle_event('c', $delete);
        ok($messages->[-1][2] && !$store->get_by_id($post->id), 'retry removes target');
    };
}

subtest 'inserting the moderation request can evict the target' => sub {
    my ($relay, $store, $messages, $post) = group_with_post(Local::Store->new(max_events => 8));
    is($store->event_count, 8, 'at capacity');
    my $delete = signed_event($author, kind => 9005, tags => [['h','test'],['e',$post->id]]);
    $relay->_handle_event('c', $delete);
    ok($messages->[0][2] && $store->get_by_id($delete->id), 'already absent target permits commit');
    ok(!$store->get_by_id($post->id), 'oldest event evicted');
};

for my $method (qw(events inject_event)) {
    for my $lost (0, 1) {
        subtest "$method closes old group snapshots, lost acknowledgement = $lost" => sub {
            my ($relay, $store, $messages, $post) = group_with_post();
            my $ne = Net::Nostr::Negentropy->new;
            $ne->seal;
            my $open = Net::Nostr::Message->new(type => 'NEG-OPEN', subscription_id => 's',
                filter => Net::Nostr::Filter->new(ids => [$post->id]), neg_msg => $ne->initiate);
            $relay->_handle_neg_open('c', $open);
            is($messages->[-1][0], 'NEG-MSG', 'opened snapshot while public');
            ok($relay->_neg_sessions->{c}{s}, 'session available for continuation');
            my $private = signed_event($master, kind => 39000, created_at => time + 10,
                tags => [['d','test'],['private']]);
            $store->{lost_ack} = $lost;
            my $value = $method eq 'events' ? [@{$relay->events}, $private] : $private;
            my $ok = eval { $relay->$method($value); 1 };
            if ($lost) { like($@, qr/lost acknowledgement/, 'caller sees uncertain outcome') }
            else { ok($ok, 'local write succeeded') }
            ok(!$relay->_can_read('c', $post), 'post now private');
            $relay->_handle_neg_msg('c', Net::Nostr::Message->new(
                type => 'NEG-MSG', subscription_id => 's', neg_msg => $ne->initiate));
            is($messages->[-1][0], 'NEG-ERR', 'old snapshot cannot disclose IDs');
            like($messages->[-1][2], qr/^closed:/, 'session closed');
        };
    }
}

subtest 'a failed publication leaves the websocket usable' => sub {
    my $port = free_port();
    my $url = "ws://127.0.0.1:$port";
    my $store = Local::Store->new;
    my $relay = Net::Nostr::Relay->new(store => $store, relay_url => $url);
    $relay->start('127.0.0.1', $port);
    my $peer = relay_peer($url);
    $peer->request(['REQ', 'live', {}], 'EOSE', 'live');
    $store->{fail_lookup} = 1;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $publish = sub { $peer->request(['EVENT', $note->to_hash], 'OK', $note->id) };
    is_deeply($publish->(), ['OK', $note->id, JSON::false, 'error: event storage failed'],
        'read failure rejects the publication');
    like(join('', @warnings), qr/private lookup detail/, 'diagnostic logged locally');
    is_deeply($peer->take_events, [], 'no live delivery on failure');
    delete $store->{fail_lookup};
    ok($publish->()->[2], 'the publisher can retry on the same connection');
    is_deeply([map { $_->[2]{id} } @{$peer->take_events}], [$note->id],
        'subscriber received only the committed event');
    $peer->close;
    $relay->stop;
};

done_testing;
