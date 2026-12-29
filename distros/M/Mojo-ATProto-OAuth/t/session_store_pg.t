use Test2::V0;
use feature 'signatures';
no warnings 'experimental::signatures';

plan skip_all => 'set TEST_ONLINE to a postgresql:// DSN for a scratch database to run this test'
    unless $ENV{TEST_ONLINE};

use lib 't/lib';
use Mojo::ATProto::OAuth::SessionStore::Pg qw//;
use Mojo::IOLoop qw//;
use Mojo::Pg qw//;
use Mojo::Promise;
use Time::HiRes qw/time/;
use SessionStoreContract qw/store_contract_subtests invalid_scopes_subtests session_fixture/;

# Fresh store per subtest, migrated down to empty and back up so each
# subtest starts from a clean pair of tables against the same database.
sub fresh_store {
    my $store = Mojo::ATProto::OAuth::SessionStore::Pg->new($ENV{TEST_ONLINE});
    $store->pg->migrations->migrate(0)->migrate;
    return $store;
}

store_contract_subtests(\&fresh_store);
invalid_scopes_subtests(\&fresh_store);

subtest 'lock_session_p serializes callers on separate store instances (separate connection pools)' => sub {
    my $store_a = fresh_store();
    my $store_b = Mojo::ATProto::OAuth::SessionStore::Pg->new($ENV{TEST_ONLINE});
    my $session = session_fixture();
    $store_a->save_session($session);
    my @key = ($session->{account_did}, $session->{session_id});

    my @events;
    my $worker = sub ($store, $name) {
        return sub ($current) {
            push @events, "enter $name saw $current->{refresh_token}";
            return $store->update_session_p(@key, {refresh_token => "ref-$name"})
                ->then(sub { return Mojo::Promise->timer(0.05) })
                ->then(sub { push @events, "exit $name" });
        };
    };
    Mojo::Promise->all(
        $store_a->lock_session_p(@key, $worker->($store_a, 'a')),
        $store_b->lock_session_p(@key, $worker->($store_b, 'b')),
    )->wait;

    is(\@events, ['enter a saw ref-1', 'exit a', 'enter b saw ref-a', 'exit b'], 'the second pool waited on the advisory lock');
};

# Whether anyone holds the advisory lock on a session, asked through
# $observer, a Mojo::Pg object with connections of its own.
sub lock_state($observer, @key) {
    my $free = $observer->db->query('SELECT pg_try_advisory_xact_lock(hashtext(?), hashtext(?))', @key)->array->[0];
    return $free ? 'free' : 'held';
}

for my $max_connections (1, 5) {
    my $with = ' (max_connections ' . $max_connections . ')';

    subtest 'other locks and writes leave a held lock alone' . $with => sub {
        my $store    = fresh_store();
        my $observer = Mojo::Pg->new($ENV{TEST_ONLINE});
        $store->pg->max_connections($max_connections);
        $store->save_session(session_fixture(session_id => $_)) for qw/one two three/;
        my $did = session_fixture()->{account_did};
        my @key = ($did, 'one');
        my (@errors, @seen, @states);

        # What other parts of the application may do while session one is
        # locked. The short wait lets the lock query's connection object go
        # out of scope, if nothing but the query kept it.
        my $interfere = sub ($other) {
            my $token = 'fake-refresh-' . $other;
            return Mojo::Promise->timer(0.05)->then(sub {
                return $store->update_session_p(@key, {refresh_token => $token});
            })->then(sub {
                my $stored = $observer->db->select('sessions', ['refresh_token'], {account_did => $did, session_id => 'one'})->hash->{refresh_token};
                push(@seen, $stored eq $token ? 'visible' : 'not visible');
                return $store->lock_session_p($did, $other, sub ($current) { return });
            })->catch(sub ($ex) {
                push(@errors, $ex);
                return;
            })->then(sub {
                push(@states, lock_state($observer, @key));
                return;
            });
        };

        my $get_session_p = $store->can('get_session_p');
        no warnings 'redefine';
        local *Mojo::ATProto::OAuth::SessionStore::Pg::get_session_p = sub ($self, @args) {
            return $self->$get_session_p(@args) unless $args[1] eq 'one';
            return $interfere->('two')->then(sub { return $self->$get_session_p(@args) });
        };

        # Not waited for in the same statement: Perl frees the temporary
        # values of a call only at the end of the statement, and those can
        # keep the lock's connection alive.
        my $err;
        my $promise = $store->lock_session_p(@key, sub ($current) { return $interfere->('three') });
        $promise->catch(sub ($ex) { $err = $ex })->wait;
        is($err, undef, 'the first lock succeeded');
        is(\@errors, [], 'so did everything else');
        is(\@seen, ['visible', 'visible'], 'each write was committed at once, not together with the lock');
        is(\@states, ['held', 'held'], 'the lock was held during the session read and until the end of the code');
        is(lock_state($observer, @key), 'free', 'and is released once settled');
    };

    subtest 'the lock is released when its promise chain is dropped' . $with => sub {
        my $store    = fresh_store();
        my $observer = Mojo::Pg->new($ENV{TEST_ONLINE});
        $store->pg->max_connections($max_connections);
        $store->save_session(session_fixture());
        my @key     = @{session_fixture()}{qw/account_did session_id/};
        my $pending = Mojo::Promise->new;
        my $started = Mojo::Promise->new;
        $store->lock_session_p(@key, sub ($current) { $started->resolve; return $pending });
        $started->wait;
        Mojo::Promise->timer(0.05)->wait;
        is(lock_state($observer, @key), 'held', 'held while the code runs');
        undef($pending);
        is(lock_state($observer, @key), 'free', 'released once dropped');
    };
}

subtest 'resetting the event loop cancels a lock query that is still waiting' => sub {
    my $store    = fresh_store();
    my $observer = Mojo::Pg->new($ENV{TEST_ONLINE});
    my @key      = @{session_fixture()}{qw/account_did session_id/};
    $store->save_session(session_fixture());

    # Ends the wait if the query isn't cancelled, so that this can't hang.
    $store->pg->on(connection => sub ($pg, $dbh) { $dbh->do(q|SET lock_timeout = '10s'|) });
    $store->pg->reset;

    my $db = $observer->db;
    my $tx = $db->begin;
    $db->query('SELECT pg_advisory_xact_lock(hashtext(?), hashtext(?))', @key);
    $store->lock_session_p(@key, sub ($current) { return });
    Mojo::Promise->timer(0.05)->wait;

    my $start = time();
    Mojo::IOLoop->reset;
    ok(time() - $start < 5, 'without waiting for the lock');
    $tx->commit;
    is(lock_state($observer, @key), 'free', 'and leaves no lock behind');
    is($store->get_session(@key), session_fixture(), 'the store still works');
    is($store->lock_session(@key, sub ($current) { return 'ran' }), 'ran', 'and can take the lock');
};

done_testing;
