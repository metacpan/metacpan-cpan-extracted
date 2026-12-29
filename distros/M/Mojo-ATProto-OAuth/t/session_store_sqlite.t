use Test2::V0;
use feature 'signatures';
no warnings 'experimental::signatures';

use lib 't/lib';
use Mojo::ATProto::OAuth::SessionStore::SQLite qw//;
use File::Temp  qw//;
use Time::HiRes qw/time/;
use SessionStoreContract qw/store_contract_subtests connection_failure_subtests invalid_scopes_subtests session_fixture auth_request_fixture/;

subtest 'two stores are independent databases' => sub {
    my $store_a = Mojo::ATProto::OAuth::SessionStore::SQLite->new;
    my $store_b = Mojo::ATProto::OAuth::SessionStore::SQLite->new;

    $store_a->save_auth_request(auth_request_fixture());
    like(dies { $store_b->get_auth_request('state-1') }, qr/no auth request found/, 'a fresh instance does not see another instance\'s data');
};

store_contract_subtests(sub { Mojo::ATProto::OAuth::SessionStore::SQLite->new });
invalid_scopes_subtests(sub { Mojo::ATProto::OAuth::SessionStore::SQLite->new });

my $tempdir = File::Temp->newdir;
connection_failure_subtests(sub { Mojo::ATProto::OAuth::SessionStore::SQLite->new('file:' . $tempdir . '/missing/oauth.db') }, qr/unable to open database file/);

subtest 'lock_session_p rejects when the first attempt to take the lease fails' => sub {
    my $store   = Mojo::ATProto::OAuth::SessionStore::SQLite->new;
    my $session = session_fixture();
    $store->save_session($session);
    my @key = ($session->{account_did}, $session->{session_id});
    my $ran = 0;
    my $attempt = sub {
        my ($promise, $err);
        my $thrown = dies { $promise = $store->lock_session_p(@key, sub ($current) { $ran++ }) };
        is($thrown, undef, 'nothing was thrown');
        $promise->catch(sub ($e) { $err = $e })->wait if $promise;
        return $err;
    };

    my $try_lock = $store->can('_try_lock');
    {
        no warnings 'redefine';
        local *Mojo::ATProto::OAuth::SessionStore::SQLite::_try_lock = sub { $try_lock->(@_); die "read-back failed\n" };
        is($attempt->(), "read-back failed\n", 'an error after the lease was written comes through unchanged');
    }
    is($store->sqlite->db->select('session_locks')->hashes->size, 0, 'and the lease was released');

    $store->sqlite->db->query('DROP TABLE session_locks');
    $store->sqlite->db->query('CREATE TABLE session_locks (account_did TEXT, session_id TEXT, PRIMARY KEY (account_did, session_id))');
    is(warnings { like($attempt->(), qr/no column named owner/, 'when releasing fails as well, the first error is reported') }, [], 'without a warning');
    is($ran, 0, 'the code never ran');
};

subtest 'an expired lease left by a crashed holder is taken over' => sub {
    my $store   = Mojo::ATProto::OAuth::SessionStore::SQLite->new;
    my $session = session_fixture();
    $store->save_session($session);
    my @key = ($session->{account_did}, $session->{session_id});

    $store->sqlite->db->insert('session_locks', {account_did => $key[0], session_id => $key[1], owner => 'crashed', expires_at => time - 1});
    is($store->lock_session(@key, sub ($current) { return 'ran' }), 'ran', 'the stale lease did not block');
    is($store->sqlite->db->select('session_locks')->hashes->size, 0, 'and no lease is left behind afterwards');
};

subtest 'a live lease held elsewhere times out rather than waiting forever' => sub {
    my $store   = Mojo::ATProto::OAuth::SessionStore::SQLite->new;
    my $session = session_fixture();
    $store->save_session($session);
    my @key = ($session->{account_did}, $session->{session_id});
    $store->lock_timeout(0.3);

    $store->sqlite->db->insert('session_locks', {account_did => $key[0], session_id => $key[1], owner => 'someone-else', expires_at => time + 60});
    my $ran = 0;
    like(dies { $store->lock_session(@key, sub ($current) { $ran++ }) }, qr/timed out waiting for session lock/, 'sync lock_session times out');

    my $err;
    $store->lock_session_p(@key, sub ($current) { $ran++ })->catch(sub ($e) { $err = $e })->wait;
    like($err, qr/timed out waiting for session lock/, 'lock_session_p rejects the same way');
    is($ran, 0, 'the code never ran');
    is($store->sqlite->db->select('session_locks', ['owner'])->hash->{owner}, 'someone-else', 'the other holder\'s lease was not released by the timed-out callers');
};

subtest 'lock_sessions(0) opts out of locking' => sub {
    my $store   = Mojo::ATProto::OAuth::SessionStore::SQLite->new;
    my $session = session_fixture();
    $store->save_session($session);
    my @key = ($session->{account_did}, $session->{session_id});
    $store->lock_sessions(0);

    $store->sqlite->db->insert('session_locks', {account_did => $key[0], session_id => $key[1], owner => 'someone-else', expires_at => time + 60});
    is($store->lock_session(@key, sub ($current) { return $current->{refresh_token} }), 'ref-1', 'sync code ran with a fresh read, ignoring the lease');

    my $result;
    $store->lock_session_p(@key, sub ($current) { return 'async ran' })->then(sub ($r) { $result = $r })->wait;
    is($result, 'async ran', 'async code ran too');
};

done_testing;
