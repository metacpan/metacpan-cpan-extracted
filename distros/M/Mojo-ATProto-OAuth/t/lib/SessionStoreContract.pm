package SessionStoreContract;
use Mojo::Base -strict, -signatures;

use Test2::V0;
use Mojo::Promise qw//;
use Exporter      qw/import/;

our @EXPORT_OK = qw/store_contract_subtests connection_failure_subtests invalid_scopes_subtests auth_request_fixture session_fixture/;

# Full, realistic hashrefs (as Mojo::ATProto::OAuth itself builds them),
# since the SQL stores enforce NOT NULL on the documented always-present
# fields. session_fixture leaves out client_state/extra: the shipped
# stores differ on whether a session keeps them, so that isn't part of
# this contract.
sub auth_request_fixture(%overrides) {
    return {
        state                            => 'state-1',
        account_did                      => 'did:plc:aaaaaaaaaaaaaaaaaaaaaaaa',
        handle                           => 'alice.example',
        host_url                         => 'https://pds.example.com',
        auth_server_url                  => 'https://auth.example.com',
        auth_server_token_endpoint       => 'https://auth.example.com/token',
        auth_server_revocation_endpoint  => 'https://auth.example.com/revoke',
        scopes                           => ['atproto', 'transition:generic'],
        request_uri                      => 'urn:ietf:params:oauth:request_uri:abc',
        pkce_verifier                    => 'verifier-abc',
        dpop_authserver_nonce            => 'nonce-1',
        dpop_private_key_pem             => 'PEM-DATA-1',
        upgrade_session_id               => 'sess-to-upgrade',
        client_state                     => {csrf => 'xyz', nested => {list => [1, 'two']}},
        extra                            => {plan => 'basic'},
        %overrides,
    };
}

sub session_fixture(%overrides) {
    return {
        account_did                      => 'did:plc:aaaaaaaaaaaaaaaaaaaaaaaa',
        session_id                       => 'state-1',
        handle                           => 'alice.example',
        host_url                         => 'https://pds.example.com',
        auth_server_url                  => 'https://auth.example.com',
        auth_server_token_endpoint       => 'https://auth.example.com/token',
        auth_server_revocation_endpoint  => 'https://auth.example.com/revoke',
        scopes                           => ['atproto', 'transition:generic'],
        access_token                     => 'tok-1',
        refresh_token                    => 'ref-1',
        dpop_authserver_nonce            => 'nonce-2',
        dpop_host_nonce                  => 'nonce-3',
        dpop_private_key_pem             => 'PEM-DATA-1',
        %overrides,
    };
}

# Runs every check a session store must pass. $make_store returns a
# fresh, empty store.
sub store_contract_subtests($make_store) {
    for my $form (qw/sync _p/) {
        auth_request_subtests($make_store, $form);
        session_subtests($make_store, $form);
        bad_input_subtests($make_store, $form);
    }
    mixed_form_subtests($make_store);
    update_and_lock_subtests($make_store, \&session_fixture);
}

# Calls $method in the given form ('sync' or '_p') and returns its result,
# dying with the promise's rejection reason so both forms can share one
# set of checks. A _p method that throws instead of rejecting fails the
# test outright: a caller's ->catch would never see that error.
sub _call($store, $form, $method, @args) {
    return $store->$method(@args) if $form eq 'sync';

    my $method_p = $method . '_p';
    my $promise;
    if (defined(my $thrown = dies { $promise = $store->$method_p(@args) })) {
        fail($method_p . ' returns a promise rather than throwing');
        die $thrown;
    }

    my ($result, $rejected, $reason);
    $promise->then(sub ($value = undef, @) { $result = $value }, sub ($e) { $rejected = 1; $reason = $e })->wait;
    die $reason if $rejected;
    return $result;
}

# Runs the get/save/delete_auth_request checks in one form. Saving the
# same state twice is left out: a state is never reused, and the shipped
# stores differ on it.
sub auth_request_subtests($make_store, $form) {
    subtest 'auth request round-trip (' . $form . ')' => sub {
        my $store = $make_store->();
        my $full  = auth_request_fixture();
        my $bare  = auth_request_fixture(
            state => 'state-2',
            map { $_ => undef } qw/account_did handle host_url auth_server_revocation_endpoint upgrade_session_id client_state extra/,
        );

        _call($store, $form, 'save_auth_request', $_) for ($full, $bare);
        is(_call($store, $form, 'get_auth_request', 'state-1'), auth_request_fixture(), 'every field round-trips unchanged');
        is(_call($store, $form, 'get_auth_request', 'state-2'), $bare,                  'optional fields round-trip as undef');
    };

    subtest 'delete_auth_request removes only the given state (' . $form . ')' => sub {
        my $store = $make_store->();
        my $other = auth_request_fixture(state => 'state-2', pkce_verifier => 'verifier-other');
        _call($store, $form, 'save_auth_request', $_) for (auth_request_fixture(), $other);

        _call($store, $form, 'delete_auth_request', 'state-1');
        like(dies { _call($store, $form, 'get_auth_request', 'state-1') }, qr/no auth request found/, 'the deleted auth request is gone');
        is(_call($store, $form, 'get_auth_request', 'state-2'), $other, 'the other one is untouched');
    };

    subtest 'auth request misses (' . $form . ')' => sub {
        my $store = $make_store->();
        like(dies { _call($store, $form, 'get_auth_request', 'nonexistent') }, qr/no auth request found/, 'getting a nonexistent state fails with the documented message');
        ok(lives { _call($store, $form, 'delete_auth_request', 'nonexistent') }, 'deleting a nonexistent state is a silent no-op') or diag($@);
    };
}

# Runs the get/save/delete_session checks in one form.
sub session_subtests($make_store, $form) {
    subtest 'session round-trip (' . $form . ')' => sub {
        my $store = $make_store->();
        my $bare  = session_fixture(session_id => 'state-2', handle => undef, auth_server_revocation_endpoint => undef);

        _call($store, $form, 'save_session', $_) for (session_fixture(), $bare);
        is(_call($store, $form, 'get_session', $bare->{account_did}, 'state-1'), session_fixture(), 'every field round-trips unchanged');
        is(_call($store, $form, 'get_session', $bare->{account_did}, 'state-2'), $bare,             'optional fields round-trip as undef');
    };

    subtest 'save_session overwrites an existing session in place (' . $form . ')' => sub {
        my $store   = $make_store->();
        my $session = session_fixture();
        my @key     = ($session->{account_did}, $session->{session_id});
        my $changed = session_fixture(
            (map { $_ => 'changed-' . $_ } grep { !/^(?:account_did|session_id|scopes)$/ } keys %$session),
            scopes => ['atproto', 'transition:generic', 'transition:chat.bsky'],
        );

        _call($store, $form, 'save_session', $_) for ($session, $changed);
        is(_call($store, $form, 'get_session', @key), $changed, 'every field took its value from the second save');

        my $cleared = {%$changed, handle => undef, auth_server_revocation_endpoint => undef};
        _call($store, $form, 'save_session', $cleared);
        is(_call($store, $form, 'get_session', @key), $cleared, 'saving undef clears an optional field');

        _call($store, $form, 'delete_session', @key);
        like(dies { _call($store, $form, 'get_session', @key) }, qr/no session found/, 'one delete removes it');
    };

    subtest 'sessions are separated by account_did and session_id (' . $form . ')' => sub {
        my $store     = $make_store->();
        my ($did_a, $did_b) = ('did:plc:aaaaaaaaaaaaaaaaaaaaaaaa', 'did:plc:bbbbbbbbbbbbbbbbbbbbbbbb');
        my $target    = session_fixture(account_did => $did_a, session_id => 'sess-1', access_token => 'tok-a1');
        my $same_did  = session_fixture(account_did => $did_a, session_id => 'sess-2', access_token => 'tok-a2');
        my $same_sess = session_fixture(account_did => $did_b, session_id => 'sess-1', access_token => 'tok-b1');
        my $others_ok = sub ($when) {
            is(_call($store, $form, 'get_session', $did_a, 'sess-2'), $same_did,  'same account_did, other session_id: intact ' . $when);
            is(_call($store, $form, 'get_session', $did_b, 'sess-1'), $same_sess, 'same session_id, other account_did: intact ' . $when);
        };

        _call($store, $form, 'save_session', $_) for ($target, $same_did, $same_sess);
        is(_call($store, $form, 'get_session', $did_a, 'sess-1'), $target, 'the first session is intact after saving the others');
        $others_ok->('after saving all three');
        like(dies { _call($store, $form, 'get_session', $did_b, 'sess-2') }, qr/no session found/, 'a pair that was never saved misses, though each half exists');

        _call($store, $form, 'save_session', {%$target, access_token => 'tok-a1-new'});
        $others_ok->('after overwriting the first');

        _call($store, $form, 'delete_session', $did_b, 'sess-2');
        $others_ok->('after deleting a pair that was never saved');

        _call($store, $form, 'delete_session', $did_a, 'sess-1');
        like(dies { _call($store, $form, 'get_session', $did_a, 'sess-1') }, qr/no session found/, 'the deleted session is gone');
        $others_ok->('after deleting the first');
    };

    subtest 'session misses (' . $form . ')' => sub {
        my $store = $make_store->();
        my @key   = ('did:plc:aaaaaaaaaaaaaaaaaaaaaaaa', 'nonexistent');
        like(dies { _call($store, $form, 'get_session', @key) }, qr/no session found/, 'getting a nonexistent session fails with the documented message');
        ok(lives { _call($store, $form, 'delete_session', @key) }, 'deleting a nonexistent session is a silent no-op') or diag($@);
    };
}

# Runs the save methods with input that is invalid for every store. How
# the error is worded is up to the store.
sub bad_input_subtests($make_store, $form) {
    subtest 'save methods refuse anything but a hashref (' . $form . ')' => sub {
        my $store   = $make_store->();
        my $session = session_fixture();
        _call($store, $form, 'save_auth_request', auth_request_fixture());
        _call($store, $form, 'save_session', $session);

        for my $method (qw/save_auth_request save_session/) {
            for my $case (['undef', undef], ['a string', 'not-a-hashref'], ['an arrayref', []]) {
                my ($name, $input) = @$case;
                ok(dies { _call($store, $form, $method, $input) }, $method . ' fails on ' . $name);
            }
        }

        is(_call($store, $form, 'get_auth_request', 'state-1'), auth_request_fixture(), 'the stored auth request is untouched');
        is(_call($store, $form, 'get_session', $session->{account_did}, $session->{session_id}), $session, 'the stored session is untouched');
    };
}

# Not part of the contract: for the stores that serialize scopes, so that
# a value that isn't an arrayref is an error.
sub invalid_scopes_subtests($make_store) {
    subtest 'save methods refuse scopes that are not an arrayref' => sub {
        my $store = $make_store->();
        for my $form (qw/sync _p/) {
            like(dies { _call($store, $form, 'save_auth_request', auth_request_fixture(scopes => 'atproto')) }, qr/as an ARRAY ref/, 'save_auth_request (' . $form . ')');
            like(dies { _call($store, $form, 'save_session', session_fixture(scopes => 'atproto')) },           qr/as an ARRAY ref/, 'save_session (' . $form . ')');
        }
    };
}

# Not part of the contract: for a store whose database can't be reached.
# Checks that every _p method rejects with an error matching $expected.
sub connection_failure_subtests($make_store, $expected) {
    subtest 'every _p method rejects when the database is unreachable' => sub {
        my $session = session_fixture();
        my @key     = ($session->{account_did}, $session->{session_id});
        my $ran     = 0;
        my %args    = (
            get_auth_request    => ['state-1'],
            save_auth_request   => [auth_request_fixture()],
            delete_auth_request => ['state-1'],
            get_session         => [@key],
            save_session        => [$session],
            delete_session      => [@key],
            update_session      => [@key, {access_token => 'tok-new'}],
            lock_session        => [@key, sub ($current) { $ran++ }],
        );
        is([sort map { $_ . '_p' } keys %args], [sort grep { /_p$/ } keys %Mojo::ATProto::OAuth::SessionStore::], 'every _p method of the interface is covered');

        for my $method (sort keys %args) {
            my $err;
            my $warnings = warnings { $err = dies { _call($make_store->(), '_p', $method, @{$args{$method}}) } };
            like($err, $expected, $method . '_p rejects with the connection error');
            is($warnings, [], 'and warns about nothing');
        }
        is($ran, 0, 'lock_session_p did not run the code');
    };
}

# Checks that both forms work on the same data, since one application may
# start a flow in one form and finish it in the other.
sub mixed_form_subtests($make_store) {
    for my $forms (['sync', '_p'], ['_p', 'sync']) {
        my ($first, $second) = @$forms;
        subtest 'data saved in one form is visible to the other (' . $first . ' then ' . $second . ')' => sub {
            my $store   = $make_store->();
            my $session = session_fixture();
            my @key     = ($session->{account_did}, $session->{session_id});

            _call($store, $first, 'save_auth_request', auth_request_fixture());
            is(_call($store, $second, 'get_auth_request', 'state-1'), auth_request_fixture(), 'auth request read back');
            _call($store, $second, 'delete_auth_request', 'state-1');
            like(dies { _call($store, $first, 'get_auth_request', 'state-1') }, qr/no auth request found/, 'auth request deleted');

            _call($store, $first, 'save_session', $session);
            is(_call($store, $second, 'get_session', @key), $session, 'session read back');
            _call($store, $second, 'delete_session', @key);
            like(dies { _call($store, $first, 'get_session', @key) }, qr/no session found/, 'session deleted');
        };
    }
}

# Runs the update_session(_p) / lock_session(_p) checks. $make_session
# returns a full session hashref that can be varied with %overrides.
sub update_and_lock_subtests($make_store, $make_session) {
    subtest 'update_session writes only the given fields' => sub {
        my $store   = $make_store->();
        my $session = $make_session->();
        $store->save_session($session);

        $store->update_session($session->{account_did}, $session->{session_id}, {dpop_host_nonce => 'nonce-new'});
        is($store->get_session($session->{account_did}, $session->{session_id}), {%$session, dpop_host_nonce => 'nonce-new'}, 'only dpop_host_nonce changed');

        $store->update_session_p($session->{account_did}, $session->{session_id}, {access_token => 'tok-new', refresh_token => 'ref-new'})->wait;
        my $fetched = $store->get_session($session->{account_did}, $session->{session_id});
        is([@{$fetched}{qw/access_token refresh_token dpop_host_nonce/}], ['tok-new', 'ref-new', 'nonce-new'], 'update_session_p changed the tokens and kept the earlier nonce');
    };

    subtest 'update_session rejects bad input and misses' => sub {
        my $store   = $make_store->();
        my $session = $make_session->();
        $store->save_session($session);
        my @key = ($session->{account_did}, $session->{session_id});

        like(dies { $store->update_session(@key, {scopes => ['atproto']}) }, qr/field 'scopes' cannot be updated/, 'a field outside the allowed set dies');
        like(dies { $store->update_session(@key, {}) },                      qr/non-empty hashref/,                  'an empty update dies');
        like(dies { $store->update_session(@key, undef) },                   qr/non-empty hashref/,                  'a non-hashref dies');
        like(dies { $store->update_session($key[0], 'nonexistent', {access_token => 'x'}) }, qr/no session found/, 'a miss dies with the usual message');
        like(dies { _call($store, '_p', 'update_session', @key, {scopes => ['atproto']}) }, qr/field 'scopes' cannot be updated/, 'update_session_p rejects a field outside the allowed set');
        like(dies { _call($store, '_p', 'update_session', @key, {}) },                      qr/non-empty hashref/,                  'update_session_p rejects an empty update');
        like(dies { _call($store, '_p', 'update_session', @key, undef) },                   qr/non-empty hashref/,                  'update_session_p rejects a non-hashref');
        is($store->get_session(@key), $session, 'nothing was written by the rejected calls');

        my $err;
        $store->update_session_p($key[0], 'nonexistent', {access_token => 'x'})->catch(sub ($e) { $err = $e })->wait;
        like($err, qr/no session found/, 'update_session_p rejects on a miss');
    };

    subtest 'lock_session runs the code with a fresh read and returns its result' => sub {
        my $store   = $make_store->();
        my $session = $make_session->();
        $store->save_session($session);

        my $result = $store->lock_session($session->{account_did}, $session->{session_id}, sub ($current) {
            return 'saw ' . $current->{refresh_token};
        });
        is($result, 'saw ' . $session->{refresh_token}, 'result passed through');

        like(dies { $store->lock_session($session->{account_did}, $session->{session_id}, sub ($current) { die "inner failure\n" }) }, qr/^inner failure$/, 'an exception from the code propagates');
        is($store->lock_session($session->{account_did}, $session->{session_id}, sub ($current) { return 'again' }), 'again', 'and the lock was released afterwards');
        like(dies { $store->lock_session($session->{account_did}, 'nonexistent', sub ($current) { return 1 }) }, qr/no session found/, 'a miss dies with the usual message');

        my ($err, $ran);
        $store->lock_session_p($session->{account_did}, 'nonexistent', sub ($current) { $ran = 1 })->catch(sub ($e) { $err = $e })->wait;
        like($err, qr/no session found/, 'lock_session_p rejects on a miss');
        ok(!$ran, 'without running the code');
    };

    subtest 'lock_session_p serializes callers on the same session' => sub {
        my $store   = $make_store->();
        my $session = $make_session->();
        $store->save_session($session);
        my @key = ($session->{account_did}, $session->{session_id});

        my @events;
        my $worker = sub ($name) {
            return sub ($current) {
                push @events, "enter $name saw $current->{refresh_token}";
                return $store->update_session_p(@key, {refresh_token => "ref-$name"})
                    ->then(sub { return Mojo::Promise->timer(0.05) })
                    ->then(sub { push @events, "exit $name"; return $name });
            };
        };

        my @results;
        Mojo::Promise->all(
            $store->lock_session_p(@key, $worker->('a')),
            $store->lock_session_p(@key, $worker->('b')),
        )->then(sub (@all) { @results = map { $_->[0] } @all })->wait;

        is(\@events, ['enter a saw ' . $session->{refresh_token}, 'exit a', 'enter b saw ref-a', 'exit b'], 'the second caller waited for the first, then saw what it wrote');
        is(\@results, ['a', 'b'], 'each caller got its own code\'s result');
    };

    subtest 'lock_session_p releases the lock when the code fails' => sub {
        my $store   = $make_store->();
        my $session = $make_session->();
        $store->save_session($session);
        my @key = ($session->{account_did}, $session->{session_id});

        my ($err, $second);
        Mojo::Promise->all_settled(
            $store->lock_session_p(@key, sub ($current) { die "inner failure\n" })->catch(sub ($e) { $err = $e }),
            $store->lock_session_p(@key, sub ($current) { return 'ran' })->then(sub ($r) { $second = $r }),
        )->wait;

        is($err,    "inner failure\n", 'the failing caller rejected with its own error');
        is($second, 'ran',             'the next caller still got the lock');
    };

    subtest 'lock_session_p does not serialize different sessions' => sub {
        my $store = $make_store->();
        my $one   = $make_session->();
        my $two   = $make_session->(session_id => 'other-session');
        $store->save_session($_) for ($one, $two);

        my @events;
        my $worker = sub ($name) {
            return sub ($current) {
                push @events, "enter $name";
                return Mojo::Promise->timer(0.05)->then(sub { push @events, "exit $name" });
            };
        };
        Mojo::Promise->all(
            $store->lock_session_p($one->{account_did}, $one->{session_id}, $worker->('one')),
            $store->lock_session_p($two->{account_did}, $two->{session_id}, $worker->('two')),
        )->wait;

        is([@events[0, 1]], ['enter one', 'enter two'], 'both entered before either finished');
    };
}

1;
