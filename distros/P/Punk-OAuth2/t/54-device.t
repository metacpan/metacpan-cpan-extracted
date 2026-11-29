#!perl
use 5.010;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Test::More;
use POTest;
use MemStore;
use Crypt::JWS qw(b64url b64url_decode verify);
use Crypt::JWS::Key ();
use File::Raw::JSON ();
use Punk::OAuth2::Server;
use Punk::OAuth2::Checker;

# OAuth 2.0 Device Authorization Grant (RFC 8628): the device's request, the
# polling and its four answers, the verification page, and the attempt limit
# on user codes. Punk's own limiter needs Hyperman's arena, which an
# in-process test does not have, so most of this runs with a limiter of its
# own through `rate_limit`; t/55-device-wire.t runs Punk's under Hyperman.

my $ISS = 'http://127.0.0.1';
my $KEY = Crypt::JWS::Key->generate('ES256');
my $DEVICE = 'urn:ietf:params:oauth:grant-type:device_code';
my $UC = qr/\A[BCDFGHJKLMNPQRSTVWXZ]{4}-[BCDFGHJKLMNPQRSTVWXZ]{4}\z/;

sub jdec { File::Raw::JSON::file_json_decode($_[0]) }
sub enc {
    my %f = @_;
    return join '&', map {
        (my $v = $f{$_} // '') =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
        "$_=$v"
    } sort keys %f;
}
sub payload { jdec(b64url_decode((split /\./, $_[0])[1])) }

my $store = MemStore->new;
$store->client_put({ client_id => 'tv', scopes => 'openid read',
    grant_types => "$DEVICE refresh_token", public => 1, name => 'Living Room TV' });
$store->client_put({ client_id => 'tv2', scopes => 'openid read',
    grant_types => $DEVICE, public => 1 });
$store->client_put({ client_id => 'confidential', secret => 'sec',
    scopes => 'read', grant_types => $DEVICE });
$store->client_put({ client_id => 'webonly', scopes => 'read',
    redirect_uris => ['https://web.test/cb'], public => 1 });

# a limiter of our own: N per key, counted in memory
our ($user, %hits, $limit_dies) = ('alice');
my @limit_calls;
my $limiter = sub {
    my ($c, $key, $limit, $window) = @_;
    push @limit_calls, [$key, $limit, $window];
    die "redis down\n" if $limit_dies;
    return ++$hits{$key} <= $limit;
};
my @claims_calls;
{
    package DevApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    session secret => 'device-test';
    plugin 'OAuth2';
    oauth2_server '/oauth' => {
        issuer       => $ISS,
        store        => $store,
        key          => $KEY,
        authenticate => sub {
            my ($c, $req) = @_;
            return $c->redirect('/login') unless defined $main::user;
            return Punk::OAuth2::Server->authenticated($main::user,
                auth_time => time - 30);
        },
        claims   => sub { push @claims_calls, [@_[1 .. 3]];
                          return { tenant => 'acme' } },
        userinfo => sub { { email => "$_[2]\@example.com" } },
        device   => { rate_limit => $limiter },
    };
}
my $app = DevApp->to_app;

sub device_auth {
    my (%f) = @_;
    my ($s, undef, $b) = POTest::hit($app, POST => '/oauth/device_authorization',
        body => enc(%f), type => 'application/x-www-form-urlencoded');
    return ($s, jdec($b));
}
sub poll {
    my ($dc, $cid, %extra) = @_;
    my ($s, undef, $b) = POTest::hit($app, POST => '/oauth/token',
        body => enc(grant_type => $DEVICE, device_code => $dc,
                    client_id => $cid // 'tv', %extra),
        type => 'application/x-www-form-urlencoded');
    return ($s, jdec($b));
}
sub rec_of { my ($dc) = @_; $store->device_get($dc) }
sub unthrottle { my ($dc) = @_;
    $store->{devices}{ rec_of($dc)->{device_id} }{last_poll} = time - 3600 }
sub page {
    my ($method, $query, %o) = @_;
    return POTest::hit($app, $method => '/oauth/device'
        . (defined $query ? "?$query" : ''), %o);
}
sub confirm_fields {
    my ($html) = @_;
    my %f = $html =~ /name=(user_code|confirm) value="([^"]*)"/g;
    return %f;
}
# look a code up, then decide
sub approve {
    my ($code, $decision, %o) = @_;
    my ($s, $h, $b) = page(GET => enc(user_code => $code));
    my %f = confirm_fields($b);
    return POTest::hit($app, POST => '/oauth/device',
        body => enc(%f, decision => $decision // 'approve', %o),
        type => 'application/x-www-form-urlencoded');
}

# ==== the device's request (section 3.1-3.2) =====================================

my ($s, $da) = device_auth(client_id => 'tv', scope => 'openid read');
is $s, 200, 'device authorization';
ok length $da->{device_code} >= 40, 'a long random device_code';
like $da->{user_code}, $UC, 'an 8-letter user code, XXXX-XXXX, no vowels';
is $da->{verification_uri}, "$ISS/oauth/device", 'verification_uri';
is $da->{verification_uri_complete},
    "$ISS/oauth/device?user_code=$da->{user_code}", 'verification_uri_complete';
is $da->{expires_in}, 600, 'expires_in';
is $da->{interval}, 5, 'interval';
is rec_of($da->{device_code})->{status}, 'pending', 'stored pending';
ok !grep({ $_ eq $da->{device_code} || $_ eq $da->{user_code} }
         map { values %$_ } values %{ $store->{devices} }),
    'neither code is stored in the clear';

{
    my %codes;
    for (1 .. 200) {
        my (undef, $d) = device_auth(client_id => 'tv');
        $codes{ $d->{user_code} }++;
    }
    is scalar(grep { !/$UC/ } keys %codes), 0, '200 user codes all well-formed';
    is scalar(keys %codes), 200, '... and all different';
    %{ $store->{devices} } = map { $_->{device_id} => $_ }
        grep { $_->{device_id} eq rec_of($da->{device_code})->{device_id} }
        values %{ $store->{devices} };
}

{
    my ($s2, $r) = device_auth(client_id => 'webonly');
    is $s2, 400, 'a client not registered for the device grant';
    is $r->{error}, 'unauthorized_client', 'unauthorized_client';
    ($s2, $r) = device_auth(client_id => 'tv', scope => 'admin');
    is $r->{error}, 'invalid_scope', 'an unregistered scope';
    ($s2, $r) = device_auth(client_id => 'tv', resource => 'https://api.test');
    is $r->{error}, 'invalid_target', 'an unregistered resource';
    ($s2, $r) = device_auth(client_id => 'confidential', client_secret => 'no');
    is $s2, 401, 'a confidential client with the wrong secret';
    ($s2, $r) = device_auth(client_id => 'confidential', client_secret => 'sec');
    is $s2, 200, '... and with the right one';
    ($s2, $r) = device_auth(client_id => 'nobody');
    is $s2, 401, 'an unknown client';
}

# ==== polling (section 3.4-3.5) ====================================================

{
    my $dc = $da->{device_code};
    my ($ps, $p) = poll($dc);
    is $ps, 400, 'polling before the user decides';
    is $p->{error}, 'authorization_pending', 'authorization_pending';
    ($ps, $p) = poll($dc);
    is $p->{error}, 'slow_down', 'polling again at once is slow_down';
    is rec_of($dc)->{poll_interval}, 10, '... and the interval grows by 5s';
    ($ps, $p) = poll($dc);
    is $p->{error}, 'slow_down', '... which holds for the next poll too';
    is rec_of($dc)->{poll_interval}, 15, '... growing again';
    unthrottle($dc);
    ($ps, $p) = poll($dc);
    is $p->{error}, 'authorization_pending',
        'after waiting, pending again - at the new interval';
    is rec_of($dc)->{poll_interval}, 15, '... which stays';

    ($ps, $p) = poll($dc, 'tv2');
    is $p->{error}, 'invalid_grant', 'another client\'s device_code';
    ($ps, $p) = poll('no-such-code');
    is $p->{error}, 'invalid_grant', 'an unknown device_code';
    my ($ms, undef, $mb) = POTest::hit($app, POST => '/oauth/token',
        body => enc(grant_type => $DEVICE, client_id => 'tv'),
        type => 'application/x-www-form-urlencoded');
    is jdec($mb)->{error}, 'invalid_request', 'no device_code';
    my ($us, undef, $ub) = POTest::hit($app, POST => '/oauth/token',
        body => enc(grant_type => $DEVICE, device_code => $dc,
                    client_id => 'webonly'),
        type => 'application/x-www-form-urlencoded');
    is jdec($ub)->{error}, 'unauthorized_client',
        'a client not registered for the grant cannot poll';
}

# ==== the verification page (section 3.3) ===========================================

{
    my ($ps, $h, $b) = page(GET => undef);
    is $ps, 200, 'the code entry page';
    like $b, qr/<input name=user_code/, '... asks for the code';
    is $h->{'x-frame-options'}, 'DENY', '... and cannot be framed';
    like $h->{'content-security-policy'}, qr/frame-ancestors 'none'/, '... at all';
    is $h->{'cache-control'}, 'no-store', '... or cached';

    local $user;
    ($ps, $h) = page(GET => enc(user_code => $da->{user_code}));
    is $ps, 302, 'a user who is not logged in is sent to log in';
    is $h->{location}, '/login', '... by the authenticate hook';
}

{
    %hits = (); @limit_calls = ();
    (my $typed = lc $da->{user_code}) =~ s/-/ /;
    my ($ps, $h, $b) = page(GET => enc(user_code => $typed));
    is $ps, 200, 'a code typed in lower case with a space is found';
    like $b, qr/Living Room TV/, '... the page names the client';
    like $b, qr/\Q$da->{user_code}\E/, '... shows the code to check';
    like $b, qr/<li>openid<\/li><li>read<\/li>/, '... and the scopes';
    like $b, qr/name=decision value=approve/, '... and asks for a decision';
    is rec_of($da->{device_code})->{status}, 'pending', 'looking is not approving';
    is scalar @limit_calls, 2, 'the attempt was counted twice - address and user';
    like $limit_calls[0][0], qr/^pox:device:addr:/, '... by address';
    is $limit_calls[1][0], 'pox:device:user:alice', '... and by user';
    is_deeply [ @{ $limit_calls[0] }[1, 2] ], [5, 600], '5 per 600s by default';

    # a link cannot approve: a decision on a GET is only a lookup
    ($ps, $h, $b) = page(GET => enc(user_code => $da->{user_code},
                                    decision => 'approve'));
    is $ps, 200, 'a GET carrying decision=approve';
    is rec_of($da->{device_code})->{status}, 'pending', '... approves nothing';

    # nor can a POST without this page's confirmation
    ($ps, undef, $b) = page(POST => undef,
        body => enc(user_code => $da->{user_code}, decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    is $ps, 400, 'a POSTed approval without the confirmation';
    like $b, qr/confirmation has expired/, '... is refused';
    is rec_of($da->{device_code})->{status}, 'pending', '... and approves nothing';
}

# the confirmation is for one user and one device authorization
{
    my (undef, undef, $b) = page(GET => enc(user_code => $da->{user_code}));
    my %f = confirm_fields($b);
    {
        local $user = 'mallory';
        my ($ps) = POTest::hit($app, POST => '/oauth/device',
            body => enc(%f, decision => 'approve'),
            type => 'application/x-www-form-urlencoded');
        is $ps, 400, 'another user cannot use alice\'s confirmation';
    }
    my (undef, $other) = device_auth(client_id => 'tv');
    my ($ps) = POTest::hit($app, POST => '/oauth/device',
        body => enc(%f, user_code => $other->{user_code}, decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    is $ps, 400, 'a confirmation cannot approve another device';
    is rec_of($other->{device_code})->{status}, 'pending', '... which stays pending';
    # a different device in the payload, under the original signature (the
    # last character of a signature is no good for this: its low bits are
    # base64 padding, so changing it can leave the bytes the same)
    my ($h64, $p64, $sig) = split /\./, $f{confirm};
    my $claims = payload($f{confirm});
    $claims->{did} = rec_of($other->{device_code})->{device_id};
    my $forged = join '.', $h64,
        b64url(File::Raw::JSON::file_json_encode($claims)), $sig;
    ($ps) = POTest::hit($app, POST => '/oauth/device',
        body => enc(%f, confirm => $forged, decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    is $ps, 400, 'a tampered confirmation is refused';

    # and it is no credential anywhere else
    my ($us) = POTest::hit($app, GET => '/oauth/userinfo',
        headers => { Authorization => "Bearer $f{confirm}" });
    is $us, 401, 'the confirmation is not a bearer token at /userinfo';
    my $chk = Punk::OAuth2::Checker->jwt(issuer => $ISS, audience => $ISS,
                                         key => $KEY, algs => ['ES256']);
    ok !$chk->($f{confirm}, bless({ stash => {} }, 'FakeCtx'), undef, undef),
        '... nor to a resource server';
}

# approve, then redeem once
my $tokens;
{
    %hits = (); @claims_calls = ();
    my (undef, undef, $cb) = page(GET => enc(user_code => $da->{user_code}));
    my %kept = confirm_fields($cb);
    my ($ps, undef, $b) = POTest::hit($app, POST => '/oauth/device',
        body => enc(%kept, decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    is $ps, 200, 'approving';
    like $b, qr/Your device is connected/, '... says so';
    my $r = rec_of($da->{device_code});
    is $r->{status}, 'approved', '... recorded';
    is $r->{user_id}, 'alice', '... for the user';
    is_deeply $claims_calls[0], [ $store->client_get('tv'), 'alice',
                                  ['openid', 'read'] ],
        'the claims hook ran at approval';

    unthrottle($da->{device_code});
    my ($ts, $t) = poll($da->{device_code});
    is $ts, 200, 'the device gets its tokens';
    ok $t->{access_token} && $t->{refresh_token}, 'access and refresh tokens';
    is $t->{scope}, 'openid read', 'scope';
    my $at = payload($t->{access_token});
    is $at->{sub}, 'alice', 'the access token is the user\'s';
    is $at->{client_id}, 'tv', '... issued to the device';
    is $at->{tenant}, 'acme', '... with the claims approved';
    my $idc = jdec(verify($t->{id_token}, $KEY, algs => ['ES256']));
    is $idc->{sub}, 'alice', 'an id_token for openid';
    is $idc->{aud}, 'tv', '... for the device';
    ok $idc->{auth_time}, '... with auth_time';
    ok !exists $idc->{nonce}, '... and no nonce';
    $tokens = $t;

    my ($ts2, $t2) = poll($da->{device_code});
    is $t2->{error}, 'invalid_grant', 'the device_code is single use';

    my ($rs, undef, $rb) = POTest::hit($app, POST => '/oauth/token',
        body => enc(grant_type => 'refresh_token', client_id => 'tv',
                    refresh_token => $t->{refresh_token}),
        type => 'application/x-www-form-urlencoded');
    is $rs, 200, 'the refresh token works';

    ($ps, undef, $b) = POTest::hit($app, POST => '/oauth/device',
        body => enc(%kept, decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    is $ps, 400, 'replaying the approval after redemption is refused';
    ($ps) = page(GET => enc(user_code => $da->{user_code}));
    is $ps, 400, '... and the used code is not found at all';
}

# two approvals of one code: one lands
{
    %hits = ();
    my (undef, $d) = device_auth(client_id => 'tv');
    my (undef, undef, $b) = page(GET => enc(user_code => $d->{user_code}));
    my %fa = confirm_fields($b);
    my ($s1) = POTest::hit($app, POST => '/oauth/device',
        body => enc(%fa, decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    my ($s2) = POTest::hit($app, POST => '/oauth/device',
        body => enc(%fa, decision => 'deny'),
        type => 'application/x-www-form-urlencoded');
    is_deeply [$s1, $s2], [200, 400], 'the second decision on a code is refused';
    is rec_of($d->{device_code})->{status}, 'approved', '... and the first stands';
}

# the races the sequential tests above cannot reach: another request landing
# between this one's read and its write
{
    %hits = ();
    my (undef, $d) = device_auth(client_id => 'tv');
    my (undef, undef, $b) = page(GET => enc(user_code => $d->{user_code}));
    my %f = confirm_fields($b);
    {   # mallory's approval lands after alice's page read it as pending
        no warnings 'redefine';
        my $orig = \&MemStore::device_update;
        local *MemStore::device_update = sub {
            my ($self, $id) = @_;
            @{ $self->{devices}{$id} }{qw(status user_id)} = ('approved', 'mallory');
            return $orig->(@_);
        };
        my ($ps) = POTest::hit($app, POST => '/oauth/device',
            body => enc(%f, decision => 'approve'),
            type => 'application/x-www-form-urlencoded');
        is $ps, 400, 'race: an approval that lost to another is refused';
    }
    is rec_of($d->{device_code})->{user_id}, 'mallory',
        '... and does not overwrite the one that won';

    {   # another poll deletes the approved record first
        no warnings 'redefine';
        local *MemStore::device_delete = sub { 0 };
        unthrottle($d->{device_code});
        my ($ts, $t) = poll($d->{device_code});
        is $t->{error}, 'invalid_grant',
            'race: a poll that loses the delete gets no tokens';
        ok !$t->{access_token}, '... none at all';
    }
}

# deny
{
    %hits = ();
    my (undef, $d) = device_auth(client_id => 'tv');
    my ($ps, undef, $b) = approve($d->{user_code}, 'deny');
    like $b, qr/not connected/, 'denying';
    my ($ts, $t) = poll($d->{device_code});
    is $t->{error}, 'access_denied', 'the device is told access_denied';
    unthrottle($d->{device_code});
    ($ts, $t) = poll($d->{device_code});
    is $t->{error}, 'access_denied', '... every time it asks';
}

# expiry
{
    %hits = ();
    my (undef, $d) = device_auth(client_id => 'tv');
    $store->{devices}{ rec_of($d->{device_code})->{device_id} }{expires} = time - 1;
    my ($ps, undef, $b) = page(GET => enc(user_code => $d->{user_code}));
    is $ps, 400, 'an expired code at the page';
    like $b, qr/expired/, '... says so';
    my ($ts, $t) = poll($d->{device_code});
    is $t->{error}, 'expired_token', 'the device is told expired_token';
}

# the registration narrowed between approval and redemption
{
    %hits = ();
    my (undef, $d) = device_auth(client_id => 'tv2', scope => 'read');
    approve($d->{user_code}, 'approve');
    $store->{clients}{tv2}{scopes} = 'openid';
    unthrottle($d->{device_code});
    my ($ts, $t) = poll($d->{device_code}, 'tv2');
    is $t->{error}, 'invalid_scope', 'scope is re-checked at redemption';
    $store->{clients}{tv2}{scopes} = 'openid read';
}

# codes as typed
{
    %hits = ();
    for my $bad ('AEIO-UAEI', 'BCDF-GHJ', 'BCDF-GHJKL', '', 'BCDF_GHJK') {
        %hits = ();
        my ($ps, undef, $b) = page(GET => enc(user_code => $bad));
        is $ps, ($bad eq '' ? 400 : 400), "'$bad' is not a code";
    }
}

# ==== the attempt limit (section 5.1) ================================================

{
    %hits = ();
    my (undef, $d) = device_auth(client_id => 'tv');
    my @st;
    for (1 .. 5) {
        my ($ps) = page(GET => enc(user_code => 'BCDF-BCDF'));
        push @st, $ps;
    }
    is_deeply \@st, [(400) x 5], 'five wrong codes are five wrong codes';
    my ($ps, undef, $b) = page(GET => enc(user_code => 'BCDF-BCDF'));
    is $ps, 429, 'the sixth is refused';
    like $b, qr/Too many attempts/, '... saying so';
    ($ps) = page(GET => enc(user_code => $d->{user_code}));
    is $ps, 429, 'and so is the RIGHT code: attempts are counted first';

    local $user = 'bob';
    delete $hits{$_} for grep { /user:alice/ } keys %hits;
    ($ps) = page(GET => enc(user_code => $d->{user_code}));
    is $ps, 429, 'another user from the same address is still limited';

    %hits = map { $_ => 0 } grep { /addr/ } keys %hits;
    $hits{'pox:device:user:bob'} = 5;
    ($ps) = page(GET => enc(user_code => $d->{user_code}));
    is $ps, 429, 'a user over their own limit, from a fresh address';

    %hits = ();
    ($ps) = page(GET => enc(user_code => $d->{user_code}));
    is $ps, 200, 'within both limits the code is found';

    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    local $limit_dies = 1;
    ($ps) = page(GET => enc(user_code => $d->{user_code}));
    is $ps, 429, 'a limiter that dies refuses (fails closed)';
    like "@w", qr/rate_limit died: redis down/, '... and is warned about';
}

# ==== Punk's limiter, when it cannot enforce ==========================================

{
    package NoLimitApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    plugin 'OAuth2';
    oauth2_server '/oauth' => { issuer => $ISS, store => $store, key => $KEY,
                                authenticate => sub { 'alice' }, device => 1 };
}
{
    my $nl = NoLimitApp->to_app;
    my ($ds, undef, $db) = POTest::hit($nl, POST => '/oauth/device_authorization',
        body => 'client_id=tv', type => 'application/x-www-form-urlencoded');
    my $d = jdec($db);
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    my ($ps, undef, $b) = POTest::hit($nl, GET => '/oauth/device?'
        . enc(user_code => $d->{user_code}));
    is $ps, 503, 'with no enforcing limiter, no code is looked up';
    like $b, qr/not available/, '... the page says so';
    like "@w", qr/rate limiter is not enforcing/, '... and the reason is warned';
    ($ps) = POTest::hit($nl, GET => '/oauth/device?'
        . enc(user_code => $d->{user_code}));
    is $ps, 503, '... every time';
    is scalar @w, 1, '... warned once a minute, not on every request';
    ($ps) = POTest::hit($nl, GET => '/oauth/device');
    is $ps, 200, 'the entry page itself still shows';
}

# ==== the page hook ====================================================================

{
    my @seen;
    {
        package PageApp;
        use Punk;
        use Punk::Plugin::OAuth2;
        plugin 'OAuth2';
        oauth2_server '/oauth' => {
            issuer => $ISS, store => $store, key => $KEY,
            authenticate => sub { 'alice' },
            device => {
                rate_limit => sub { 1 },
                page => sub {
                    my ($c, $info) = @_;
                    push @seen, { %$info };
                    return $c->json({ stage => $info->{stage},
                                      error => $info->{error} });
                },
                expires_in => 120, interval => 7,
            },
        };
    }
    my $papp = PageApp->to_app;
    my (undef, undef, $db) = POTest::hit($papp, POST => '/oauth/device_authorization',
        body => 'client_id=tv', type => 'application/x-www-form-urlencoded');
    my $d = jdec($db);
    is $d->{expires_in}, 120, 'expires_in is configurable';
    is $d->{interval}, 7, 'so is interval';
    POTest::hit($papp, GET => '/oauth/device');
    is $seen[-1]{stage}, 'enter', 'the page hook renders the entry page';
    is $seen[-1]{action}, '/oauth/device', '... told the form action';
    POTest::hit($papp, GET => '/oauth/device?user_code=BCDF-BCDF');
    is $seen[-1]{error}, 'invalid_code', '... and the errors';
    POTest::hit($papp, GET => '/oauth/device?' . enc(user_code => $d->{user_code}));
    my $i = $seen[-1];
    is $i->{stage}, 'confirm', '... and the confirmation';
    is $i->{client}{client_id}, 'tv', '... with the client';
    is $i->{client_name}, 'Living Room TV', '... its name';
    is $i->{user_code}, $d->{user_code}, '... the code';
    ok $i->{confirm}, '... and the confirmation to post back';
    my (undef, undef, $b) = POTest::hit($papp, POST => '/oauth/device',
        body => enc(user_code => $d->{user_code}, confirm => $i->{confirm},
                    decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    is jdec($b)->{stage}, 'done', '... and the result';
    ok $seen[-1]{approved}, '... approved';
}

# ==== csrf ==============================================================================

{
    package CSRFDevApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    session secret => 'k';
    csrf;
    plugin 'OAuth2';
    oauth2_server '/oauth' => { issuer => $ISS, store => $store, key => $KEY,
        authenticate => sub { 'alice' }, device => { rate_limit => sub { 1 } } };
}
{
    my $capp = CSRFDevApp->to_app;
    my ($ds, undef, $db) = POTest::hit($capp, POST => '/oauth/device_authorization',
        body => 'client_id=tv', type => 'application/x-www-form-urlencoded');
    is $ds, 200, 'csrf on: the device\'s request is exempt';
    my $d = jdec($db);
    my %jar;
    my (undef, undef, $b) = POTest::hit($capp, GET => '/oauth/device?'
        . enc(user_code => $d->{user_code}), cookies => \%jar);
    like $b, qr/name="_csrf"/, 'csrf on: the built-in page carries the token';
    my %f = confirm_fields($b);
    my ($ps) = POTest::hit($capp, POST => '/oauth/device', cookies => \%jar,
        body => enc(%f, decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    is $ps, 403, 'csrf on: an approval without the csrf token is refused';
    my ($tok) = $b =~ /name="_csrf" value="([^"]+)"/;
    ($ps) = POTest::hit($capp, POST => '/oauth/device', cookies => \%jar,
        body => enc(%f, decision => 'approve', _csrf => $tok),
        type => 'application/x-www-form-urlencoded');
    is $ps, 200, '... and accepted with it';
}

# ==== discovery and configuration =======================================================

{
    my (undef, undef, $b) =
        POTest::hit($app, GET => '/.well-known/oauth-authorization-server');
    my $m = jdec($b);
    is $m->{device_authorization_endpoint}, "$ISS/oauth/device_authorization",
        'device_authorization_endpoint advertised';
    ok grep({ $_ eq $DEVICE } @{ $m->{grant_types_supported} }),
        'the grant is advertised';

    my $plain = Punk::OAuth2::Server->new(issuer => $ISS, store => $store,
                                          authenticate => sub { 'a' });
    ok !exists jdec(($plain->metadata(undef))->[2][0])
                   ->{device_authorization_endpoint},
        'not advertised without device';

    ok !eval { Punk::OAuth2::Server->new(issuer => $ISS, store => $store,
                   device => { ratelimit => sub { 1 } }); 1 },
        'a misspelt device option is refused';
    like $@, qr/unknown device option 'ratelimit'/, '... by name';
    ok !eval { Punk::OAuth2::Server->new(issuer => $ISS, store => $store,
                   device => { rate_limit => 'yes' }); 1 },
        'a rate_limit that is not code is refused';
    my $old = bless {}, 'OldStore';
    ok !eval { Punk::OAuth2::Server->new(issuer => $ISS, store => $old,
                   device => 1); 1 },
        'a store without the device methods is refused';
    like $@, qr/device needs a store with device_put/, '... naming what is missing';
}

# ==== the DBI store ======================================================================

SKIP: {
    skip 'DBI and DBD::SQLite required', 8
        unless eval { require DBI; require DBD::SQLite; 1 };
    require Punk::OAuth2::Server::Store;
    my $dbfile = "/tmp/pox-device-$$.db";
    unlink $dbfile;
    my $dbs = Punk::OAuth2::Server::Store->new(dsn => "dbi:SQLite:dbname=$dbfile");
    $dbs->client_put({ client_id => 'tv', scopes => 'read', public => 1,
                       grant_types => $DEVICE });
    my $srv = Punk::OAuth2::Server->new(issuer => $ISS, store => $dbs,
        key => $KEY, authenticate => sub { 'alice' },
        device => { rate_limit => sub { 1 } });
    {
        package DBDevApp;
        use Punk;
        post '/oauth/device_authorization' => sub { $srv->device_authorization($_[0]) };
        get  '/oauth/device' => sub { $srv->device($_[0]) };
        post '/oauth/device' => sub { $srv->device($_[0]) };
        post '/oauth/token'  => sub { $srv->token($_[0]) };
    }
    my $dapp = DBDevApp->to_app;
    my (undef, undef, $db) = POTest::hit($dapp, POST => '/oauth/device_authorization',
        body => 'client_id=tv&scope=read', type => 'application/x-www-form-urlencoded');
    my $d = jdec($db);
    my $tok = sub {
        my (undef, undef, $b) = POTest::hit($dapp, POST => '/oauth/token',
            body => enc(grant_type => $DEVICE, device_code => $d->{device_code},
                        client_id => 'tv'),
            type => 'application/x-www-form-urlencoded');
        return jdec($b);
    };
    is $tok->()->{error}, 'authorization_pending', 'DBI store: pending';
    is $tok->()->{error}, 'slow_down', 'DBI store: slow_down';
    is $dbs->device_get($d->{device_code})->{poll_interval}, 10,
        'DBI store: the interval grew';
    my (undef, undef, $b) = POTest::hit($dapp, GET => '/oauth/device?'
        . enc(user_code => $d->{user_code}));
    my %f = confirm_fields($b);
    my ($ps) = POTest::hit($dapp, POST => '/oauth/device',
        body => enc(%f, decision => 'approve'),
        type => 'application/x-www-form-urlencoded');
    is $ps, 200, 'DBI store: approved';
    $dbs->device_update($dbs->device_get($d->{device_code})->{device_id},
                        { last_poll => time - 3600 });
    my $t = $tok->();
    ok $t->{access_token}, 'DBI store: tokens';
    is $tok->()->{error}, 'invalid_grant', 'DBI store: single use';
    is $dbs->device_update('nope', { status => 'x' }, 'pending'), 0,
        'DBI store: a conditional update that misses changes nothing';
    my (undef, undef, $eb) = POTest::hit($dapp, POST => '/oauth/device_authorization',
        body => 'client_id=tv', type => 'application/x-www-form-urlencoded');
    my $e = jdec($eb);
    $dbs->dbh->do('UPDATE oauth2_devices SET expires = ?', undef, time - 10);
    $dbs->purge_expired;
    ok !$dbs->device_get($e->{device_code}), 'DBI store: purge_expired clears devices';
    undef $dbs;
    unlink $dbfile;
}

done_testing();

package FakeCtx;
sub stash { $_[0]{stash} }
package OldStore;
sub client_get { undef }
