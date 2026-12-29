use Test2::V0;
use feature 'signatures';
no warnings 'experimental::signatures';

use lib 't/lib';
use Mojo::ATProto::OAuth::SessionStore::Memory qw//;
use SessionStoreContract qw/store_contract_subtests/;

subtest 'get_auth_request returns a shallow copy, not the stored ref itself' => sub {
    my $store = Mojo::ATProto::OAuth::SessionStore::Memory->new;
    $store->save_auth_request({state => 'state-1', scopes => ['atproto']});

    $store->get_auth_request('state-1')->{scopes} = ['tampered'];
    is($store->get_auth_request('state-1')->{scopes}, ['atproto'], 'changing a fetched copy leaves the stored one alone');
};

subtest 'last_state_for_issuer recovers the most recently saved state for a given issuer' => sub {
    my $store = Mojo::ATProto::OAuth::SessionStore::Memory->new;
    is($store->last_state_for_issuer('https://auth.example.com'), undef, 'undef when nothing has been saved yet');

    $store->save_auth_request({state => 'state-1', auth_server_url => 'https://auth.example.com'});
    $store->save_auth_request({state => 'state-2', auth_server_url => 'https://someone-else.example.com'});
    $store->save_auth_request({state => 'state-3', auth_server_url => 'https://auth.example.com'});

    is($store->last_state_for_issuer('https://auth.example.com'), 'state-3', 'most recent matching state wins, unrelated issuers ignored');

    $store->delete_auth_request('state-3');
    is($store->last_state_for_issuer('https://auth.example.com'), 'state-1', 'falls back to the next-most-recent once the latest is deleted');
};

store_contract_subtests(sub { Mojo::ATProto::OAuth::SessionStore::Memory->new });

subtest 'lock_session dies rather than bypassing a pending lock_session_p' => sub {
    my $store = Mojo::ATProto::OAuth::SessionStore::Memory->new;
    $store->save_session({account_did => 'did:plc:aaa', session_id => 'sess-1', refresh_token => 'ref-1'});

    my $sync_err;
    $store->lock_session_p('did:plc:aaa', 'sess-1', sub ($current) {
        $sync_err = dies { $store->lock_session('did:plc:aaa', 'sess-1', sub ($c) { return 1 }) };
        return 1;
    })->wait;
    like($sync_err, qr/locked by a pending asynchronous operation/, 'sync lock refused while the async one is held');
    is($store->session_locks, {}, 'the queue entry is cleaned up once the async lock is released');
    is($store->lock_session('did:plc:aaa', 'sess-1', sub ($c) { return 'ok' }), 'ok', 'and the sync lock works again afterwards');
};

done_testing;
