use v5.36;
use utf8;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::More;
use TestMockUA qw(ok_res no_content_res json_res err_res);
use P2P::qBittorrent::Client;

subtest 'lazy login, session reuse, Referer, URL & form encoding' => sub {
    my $login_calls = 0;

    my $ua = TestMockUA->new(handler => sub ($req) {
        my $path = $req->uri->path;
        if ($path eq '/api/v2/auth/login') {
            $login_calls++;
            return ok_res('Ok.');
        }
        if ($path eq '/api/v2/torrents/info') {
            return json_res([{ name => 'Café.東京' }]);
        }
        if ($path eq '/api/v2/torrents/add') {
            return ok_res('Ok.');
        }
        return err_res(404, 'Not Found');
    });

    my $client = P2P::qBittorrent::Client->new(
        username => 'user&name',
        password => 'p@ss=word+1',
        host     => 'qbt.local',
        port     => 9090,
        scheme   => 'https',
        ua       => $ua,
    );

    is($client->origin,   'https://qbt.local:9090',        'origin URL');
    is($client->base_url, 'https://qbt.local:9090/api/v2', 'base_url');
    ok(!$client->authenticated, 'not authenticated before first request');

    my $data = $client->get('torrents/info', { filter => 'downloading', tag => 'a b' });
    is($login_calls, 1, 'authenticated lazily on first request');
    ok($client->authenticated, 'marked authenticated after login');
    is($data->[0]{name}, 'Café.東京', 'UTF-8 JSON decoded cleanly');

    is($client->post('torrents/add', { urls => 'magnet:?xt=urn:btih:123&dn=A+B' }), 1, 'POST returns 1 on Ok.');
    is($login_calls, 1, 'reused session on second request');

    my $reqs = $ua->requests;
    is($reqs->[0]->uri->as_string, 'https://qbt.local:9090/api/v2/auth/login', 'login endpoint');
    is($reqs->[0]->header('Referer'), 'https://qbt.local:9090', 'Referer header on login');
    like($reqs->[0]->content, qr/username=user%26name/,     'username form-encoded');
    like($reqs->[0]->content, qr/password=p%40ss%3Dword%2B1/, 'password form-encoded');

    is($reqs->[1]->header('Referer'), 'https://qbt.local:9090', 'Referer header on GET');
    like($reqs->[1]->uri->query, qr/filter=downloading/, 'GET query param included');
    like($reqs->[1]->uri->query, qr/tag=a\+b/,           'GET query param URL-encoded');

    is($reqs->[2]->header('Referer'), 'https://qbt.local:9090', 'Referer header on POST');
    like($reqs->[2]->content, qr/urls=magnet%3A%3Fxt%3Durn%3Abtih%3A123%26dn%3DA%2BB/, 'POST body form-encoded');
};

subtest 'response parsing: Ok., Fails., empty body, raw string POST' => sub {
    my $ua = TestMockUA->new(handler => sub ($req) {
        my $path = $req->uri->path;
        return ok_res('Ok.')    if $path eq '/api/v2/auth/login' || $path eq '/api/v2/ok';
        return ok_res('Fails.') if $path eq '/api/v2/fails';
        return ok_res('')       if $path eq '/api/v2/empty';
        return err_res(404, 'Not Found');
    });

    my $client = P2P::qBittorrent::Client->new(
        username => 'admin',
        password => 'secret',
        ua       => $ua,
    );

    is($client->get('ok'),    1,     'Ok. returns 1');
    is($client->get('fails'), undef, 'Fails. returns undef on GET');
    is($client->post('fails', { a => 1 }), undef, 'Fails. returns undef on POST');
    is($client->get('empty'), undef, 'empty body returns undef');

    is($client->post('ok', 'raw=payload'), 1, 'raw string POST payload accepted');
    is($ua->requests->[-1]->content, 'raw=payload', 'raw string payload sent verbatim');
};

subtest 'authentication failure handling' => sub {
    my $ua = TestMockUA->new(handler => sub ($req) {
        return ok_res('Fails.') if $req->uri->path eq '/api/v2/auth/login';
        return err_res(404, 'Not Found');
    });

    my $client = P2P::qBittorrent::Client->new(
        username => 'admin',
        password => 'wrong',
        ua       => $ua,
    );

    is($client->authenticate, 0, 'authenticate returns 0 on Fails.');
    ok(!$client->authenticated, 'authenticated remains false');

    eval { $client->get('torrents/info') };
    like($@, qr/authentication rejected/i, 'get croaks when auth is rejected');
};

subtest '403 re-authentication retry and non-infinite failure' => sub {
    my $login_calls = 0;
    my $info_calls  = 0;

    my $ua = TestMockUA->new(handler => sub ($req) {
        my $path = $req->uri->path;
        if ($path eq '/api/v2/auth/login') {
            $login_calls++;
            return ok_res('Ok.');
        }
        if ($path eq '/api/v2/torrents/info') {
            $info_calls++;
            return err_res(403, 'Forbidden') if $info_calls == 1;
            return json_res([]);
        }
        if ($path eq '/api/v2/always403') {
            return err_res(403, 'Forbidden');
        }
        return err_res(500, 'Internal Server Error');
    });

    my $client = P2P::qBittorrent::Client->new(
        username      => 'admin',
        password      => 'secret',
        authenticated => 1,
        ua            => $ua,
    );

    is_deeply($client->get('torrents/info'), [], 'succeeds after 403 re-auth');
    is($login_calls, 1, 're-authenticated once');

    eval { $client->get('always403') };
    like($@, qr/403 Forbidden/, 'croaks if retry after 403 still returns 403');
    is($login_calls, 2, 'only retried login once (no infinite loop)');

    eval { $client->get('boom') };
    like($@, qr/500 Internal Server Error/, 'croaks on HTTP 500');
};

subtest 'auth bypass mode (no username)' => sub {
    my $login_calls = 0;

    my $ua = TestMockUA->new(handler => sub ($req) {
        my $path = $req->uri->path;
        if ($path eq '/api/v2/auth/login') {
            $login_calls++;
            return ok_res('Ok.');
        }
        return json_res([]) if $path eq '/api/v2/torrents/info';
        return err_res(403, 'Forbidden');
    });

    my $client = P2P::qBittorrent::Client->new(ua => $ua);

    ok(!$client->has_credentials, 'has_credentials is false without username');
    is_deeply($client->get('torrents/info'), [], 'GET succeeds without auth');
    is($login_calls, 0, 'auth/login never called');

    eval { $client->get('forbidden') };
    like($@, qr/403 Forbidden/, '403 without credentials croaks immediately');
    is($login_calls, 0, 'does not attempt login on 403 without credentials');

    eval { $client->authenticate };
    like($@, qr/without username/i, 'explicit authenticate croaks without username');
};

subtest 'qBittorrent 5.2+ 204 No Content and 401 Unauthorized' => sub {
    my $ua_ok = TestMockUA->new(handler => sub ($req) {
        my $path = $req->uri->path;
        return no_content_res() if $path eq '/api/v2/auth/login';
        return no_content_res() if $path eq '/api/v2/torrents/delete';
        return json_res({ dl_info_speed => 42 }) if $path eq '/api/v2/transfer/info';
        return err_res(404, 'Not Found');
    });

    my $client = P2P::qBittorrent::Client->new(
        username => 'admin',
        password => 'secret',
        ua       => $ua_ok,
    );

    is($client->authenticate, 1, '204 No Content accepted as successful login');
    ok($client->authenticated, 'marked authenticated after 204 login');
    is($client->post('torrents/delete', { hashes => 'abc', deleteFiles => 'false' }), 1, '204 No Content POST returns 1');
    is($client->get('transfer/info')->{dl_info_speed}, 42, 'subsequent GET works after 204 login');

    my $ua_401 = TestMockUA->new(handler => sub ($req) {
        return err_res(401, 'Unauthorized') if $req->uri->path eq '/api/v2/auth/login';
        return err_res(404, 'Not Found');
    });

    my $bad = P2P::qBittorrent::Client->new(
        username => 'admin',
        password => 'wrong',
        ua       => $ua_401,
    );

    is($bad->authenticate, 0, '401 Unauthorized returns 0 from authenticate');
    ok(!$bad->authenticated, 'authenticated remains false on 401');
    eval { $bad->get('transfer/info') };
    like($@, qr/authentication rejected/i, 'get croaks with authentication rejected on 401');
};

done_testing;
