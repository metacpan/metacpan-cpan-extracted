#!perl
use 5.010;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Test::More;
use POTest;
use POUA;
use MemStore;
use Crypt::JWS qw(b64url b64url_decode random_bytes sha256 hmac_sha256
                  verify peek);
use Crypt::JWS::Key ();
use File::Raw::JSON ();
use Punk::OAuth2::Server;
use Punk::OAuth2::Checker;

# OpenID Connect authentication requests: consent by scope, prompt, max_age,
# auth_time, acr and pairwise subject identifiers - plus the csrf wiring of
# the endpoints and the checker's required audience.

my $ISS  = 'http://127.0.0.1';
my $SALT = 'pairwise-salt-0123456789abcdef';

sub jdec { File::Raw::JSON::file_json_decode($_[0]) }
sub enc {
    my %f = @_;
    return join '&', map {
        my $k = $_;
        map {
            (my $v = $_ // '') =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
            "$k=$v"
        } ref $f{$k} eq 'ARRAY' ? @{ $f{$k} } : $f{$k}
    } sort keys %f;
}
sub pkce { my $v = b64url(random_bytes(32)); ($v, b64url(sha256($v))) }
sub payload { jdec(b64url_decode((split /\./, $_[0])[1])) }

# What the hooks see and do, per test.
our ($auth, $consent_answer, @auth_calls, @consent_calls);
sub reset_hooks {
    $auth = sub { 'alice' };
    $consent_answer = 1;
    @auth_calls = @consent_calls = ();
}
reset_hooks();

my $store = MemStore->new;
sub client {
    my (%c) = @_;
    $store->client_put({ secret => 'sec', scopes => 'openid email profile',
                         %c });
}
client(client_id => 'rp',  redirect_uris => ['https://rp.test/cb']);
client(client_id => 'pw1', redirect_uris => ['https://one.test/cb'],
       subject_type => 'pairwise');
client(client_id => 'pw1b', redirect_uris => ['https://one.test:8443/other'],
       subject_type => 'pairwise');
client(client_id => 'pw2', redirect_uris => ['https://two.test/cb'],
       subject_type => 'pairwise');
client(client_id => 'pwmulti',
       redirect_uris => ['https://a.test/cb', 'https://b.test/cb'],
       subject_type => 'pairwise');
client(client_id => 'pwsector',
       redirect_uris => ['https://a.test/cb', 'https://b.test/cb'],
       subject_type => 'pairwise',
       sector_identifier => 'https://one.test/sector.json');
client(client_id => 'typo', redirect_uris => ['https://typo.test/cb'],
       subject_type => 'pairwize');

my @userinfo_ids;
{
    package AuthApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    plugin 'OAuth2';
    oauth2_server '/oauth' => {
        issuer        => $ISS,
        store         => $store,
        pairwise_salt => $SALT,
        acr_values_supported => 'urn:acr:pwd urn:acr:mfa',
        authenticate  => sub { push @auth_calls, [@_[1 .. $#_]]; $auth->(@_) },
        consent       => sub {
            my ($c, $client, $scopes, $granted) = @_;
            push @consent_calls, [ $client->{client_id}, [@$scopes],
                                   [@$granted] ];
            return ref $consent_answer eq 'CODE'
                ? $consent_answer->(@_) : $consent_answer;
        },
        userinfo => sub {
            my ($c, $client, $uid) = @_;
            push @userinfo_ids, "$uid";
            return { email => "$uid\@example.com", email_verified => 1 };
        },
    };
}
my $app = AuthApp->to_app;

sub key_of {
    my ($a) = @_;
    my (undef, undef, $b) = POTest::hit($a, GET => '/oauth/jwks.json');
    return Crypt::JWS::Key->from_jwk(jdec($b)->{keys}[0]);
}
my $KEY = key_of($app);

# authorize; returns (status, location, code, verifier, redirect_uri)
sub authorize {
    my (%o) = @_;
    my $a = delete $o{app} // $app;
    my ($v, $ch) = pkce();
    my $cid = delete $o{client} // 'rp';
    my $ru = delete $o{redirect}
        // ($store->client_get($cid) // {})->{redirect_uris}[0];
    my %q = (response_type => 'code', client_id => $cid, redirect_uri => $ru,
             scope => 'openid', state => 'st', code_challenge => $ch,
             code_challenge_method => 'S256', %o);
    delete $q{$_} for grep { !defined $q{$_} } keys %q;
    my ($s, $h, $b) = POTest::hit($a, GET => '/oauth/authorize?' . enc(%q));
    my ($code) = ($h->{location} // '') =~ /[?&]code=([^&]+)/;
    return ($s, $h->{location} // $b, $code, $v, $ru);
}
sub redeem {
    my ($code, $v, $ru, $cid, $a) = @_;
    my ($s, undef, $b) = POTest::hit($a // $app, POST => '/oauth/token',
        body => enc(grant_type => 'authorization_code', code => $code,
                    redirect_uri => $ru, code_verifier => $v,
                    client_id => $cid // 'rp', client_secret => 'sec'),
        type => 'application/x-www-form-urlencoded');
    return ($s, jdec($b));
}
sub login {
    my (%o) = @_;
    my $cid = $o{client} // 'rp';
    my ($s, $loc, $code, $v, $ru) = authorize(%o);
    return (undef, $loc) unless $code;
    my ($ts, $t) = redeem($code, $v, $ru, $cid);
    return ($t, $loc);
}
sub error_of { my ($loc) = @_; ($loc // '') =~ /[?&]error=([^&]+)/ ? $1 : undef }

# ==== D1: consent is by scope ===============================================

{
    reset_hooks();
    my ($s, $loc) = authorize(scope => 'openid');
    like $loc, qr/[?&]code=/, 'first authorization is approved';
    is scalar @consent_calls, 1, 'consent asked the first time';
    is_deeply $consent_calls[0], ['rp', ['openid'], []],
        '... with the requested scopes and nothing granted yet';

    @consent_calls = ();
    authorize(scope => 'openid');
    is scalar @consent_calls, 0, 'the same scope again is not asked';

    @consent_calls = ();
    ($s, $loc) = authorize(scope => 'openid email');
    is scalar @consent_calls, 1, 'a wider scope is asked again';
    is_deeply $consent_calls[0], ['rp', ['openid', 'email'], ['openid']],
        '... told what was granted before';
    is $store->consent_get('alice', 'rp')->{scopes}, 'openid email',
        'the approval adds to the recorded consent';

    @consent_calls = ();
    authorize(scope => 'email');
    is scalar @consent_calls, 0, 'a scope inside the consent is not asked';

    @consent_calls = ();
    authorize(scope => 'openid', prompt => 'consent');
    is scalar @consent_calls, 1, 'prompt=consent asks even when covered';

    # a refusal records nothing
    local $consent_answer = 0;
    @consent_calls = ();
    ($s, $loc) = authorize(scope => 'openid profile');
    is error_of($loc), 'access_denied', 'a refused wider scope is denied';
    is $store->consent_get('alice', 'rp')->{scopes}, 'openid email',
        '... and the recorded consent is unchanged';

    # approving something new keeps what was approved before
    local $consent_answer = 1;
    authorize(scope => 'profile');
    is $store->consent_get('alice', 'rp')->{scopes}, 'openid email profile',
        'an approval of only new scopes keeps the earlier ones';
    @consent_calls = ();
    authorize(scope => 'openid email');
    is scalar @consent_calls, 0, '... so they are not asked again';
}

# a consent page returned as a response still works, and consent is per user
{
    reset_hooks();
    local $auth = sub { 'bob' };
    local $consent_answer = sub { $_[0]->html('<form>approve?</form>') };
    my ($s, $loc) = authorize(scope => 'openid');
    is $s, 200, 'a consent page is rendered for a user with no consent';
    like $loc, qr/approve\?/, '... the hook\'s page';
}

# ==== D5: prompt=none =========================================================

{
    reset_hooks();
    local $auth = sub { $_[0]->redirect('/login') };
    my ($s, $loc) = authorize(prompt => 'none');
    is $s, 302, 'prompt=none with no session still redirects';
    like $loc, qr{^https://rp\.test/cb\?}, '... to the RP, not to the login page';
    is error_of($loc), 'login_required', '... with login_required';
    like $loc, qr/[?&]state=st/, '... and the state';

    ($s, $loc) = authorize();
    like $loc, qr{^/login}, 'without prompt=none the login page is sent';
}
{
    reset_hooks();
    my ($s, $loc) = authorize(prompt => 'none', scope => 'openid');
    like $loc, qr/[?&]code=/, 'prompt=none for a logged-in, consented user';

    # dave has consented to nothing
    local $auth = sub { 'dave' };
    local $consent_answer = sub { $_[0]->html('<form>consent</form>') };
    ($s, $loc) = authorize(prompt => 'none', scope => 'openid');
    is error_of($loc), 'consent_required',
        'prompt=none where consent needs a page is consent_required';

    local $consent_answer = 1;
    ($s, $loc) = authorize(prompt => 'none', scope => 'openid');
    like $loc, qr/[?&]code=/, 'prompt=none with a consent hook that approves';
    local $auth = sub { 'alice' };

    ($s, $loc) = authorize(prompt => 'none login');
    is error_of($loc), 'invalid_request', 'prompt=none with another value';
    ($s, $loc) = authorize(prompt => 'select_account future_value');
    like $loc, qr/[?&]code=/, 'unknown prompt values are ignored';
}

# ==== D5: what the authenticate hook is told ===================================

{
    reset_hooks();
    local $auth = sub { Punk::OAuth2::Server->authenticated('alice',
                            auth_time => time) };
    authorize(scope => 'openid email', prompt => 'login select_account',
              max_age => 300, acr_values => 'urn:acr:mfa urn:acr:pwd',
              login_hint => 'alice@example.com');
    my $r = $auth_calls[0][0];
    is ref $r, 'HASH', 'the hook gets a request hash';
    is $r->{client_id}, 'rp', 'client_id';
    is_deeply $r->{scopes}, ['openid', 'email'], 'scopes';
    is_deeply $r->{prompt}, ['login', 'select_account'], 'prompt values';
    is $r->{max_age}, 300, 'max_age';
    ok abs($r->{auth_after} - (time - 60)) <= 2,
        'prompt=login: auth_after is now, less the leeway';
    is_deeply $r->{acr_values}, ['urn:acr:mfa', 'urn:acr:pwd'], 'acr_values';
    is $r->{login_hint}, 'alice@example.com', 'login_hint';

    @auth_calls = ();
    authorize();
    ok !exists $auth_calls[0][0]{auth_after},
        'no auth_after when freshness was not asked for';
    is_deeply $auth_calls[0][0]{prompt}, [], 'an empty prompt list';
}

# ==== D5: max_age and auth_time ================================================

{
    reset_hooks();
    my $t = time - 120;
    local $auth = sub { Punk::OAuth2::Server->authenticated('alice',
                            auth_time => $t) };
    my ($tok) = login(max_age => 300);
    ok $tok->{id_token}, 'a fresh enough authentication is accepted';
    my $c = jdec(verify($tok->{id_token}, $KEY, algs => ['ES256']));
    is $c->{auth_time}, $t, 'auth_time is in the id_token';

    is $auth_calls[0][0]{auth_after}, time - 300 - 60,
        'max_age: auth_after is now - max_age - leeway';

    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    my (undef, $loc) = login(max_age => 30);
    is error_of($loc), 'login_required',
        'an authentication older than max_age is login_required';
    like "@w", qr/older auth_time/, '... and the hook is warned about';

    @w = ();
    local $auth = sub { 'alice' };
    (undef, $loc) = login(max_age => 30);
    is error_of($loc), 'login_required',
        'max_age with no auth_time reported is login_required';
    like "@w", qr/no auth_time/, '... with a warning';

    @w = ();
    local $auth = sub { Punk::OAuth2::Server->authenticated('alice',
                            auth_time => time - 3600) };
    (undef, $loc) = login(max_age => 30, prompt => 'none');
    is error_of($loc), 'login_required', 'prompt=none and too old';
    is "@w", '', '... is not the hook\'s fault, so no warning';

    (undef, $loc) = login(prompt => 'login');
    is error_of($loc), 'login_required',
        'prompt=login with an hour-old authentication';

    local $auth = sub { Punk::OAuth2::Server->authenticated('alice',
                            auth_time => time - 5) };
    ($tok) = login(prompt => 'login');
    ok $tok->{id_token}, 'prompt=login after a login seconds ago';
    ok payload($tok->{id_token})->{auth_time}, '... with auth_time';

    for my $bad ('abc', '-1', '1.5', '') {
        (undef, $loc) = login(max_age => $bad);
        is error_of($loc), 'invalid_request', "max_age '$bad' is invalid";
    }
}

{
    reset_hooks();
    my ($tok) = login();
    ok !exists payload($tok->{id_token})->{auth_time},
        'no auth_time when the hook did not report one';
    ok !exists payload($tok->{id_token})->{acr}, 'no acr either';
}

# ==== D5: acr ==================================================================

{
    reset_hooks();
    local $auth = sub { Punk::OAuth2::Server->authenticated('alice',
                            auth_time => time, acr => 'urn:acr:mfa') };
    my ($tok) = login(acr_values => 'urn:acr:mfa');
    is payload($tok->{id_token})->{acr}, 'urn:acr:mfa',
        'the acr the hook reports is in the id_token';
    ok verify($tok->{id_token}, $KEY, algs => ['ES256']), '... signed';
}

# ==== D5: authenticated() ======================================================

{
    my $ok = Punk::OAuth2::Server->authenticated('u', auth_time => 1, acr => 'x');
    isa_ok $ok, 'Punk::OAuth2::Server::Authenticated';
    for my $bad ([undef], [''], [['ref']], ['u', authtime => 1],
                 ['u', auth_time => 'yesterday'], ['u', acr => '']) {
        ok !eval { Punk::OAuth2::Server->authenticated(@$bad); 1 },
            'authenticated refuses ' . File::Raw::JSON::file_json_encode($bad);
    }
    reset_hooks();
    local $auth = sub { bless { user_id => undef },
                              'Punk::OAuth2::Server::Authenticated' };
    my (undef, $loc) = authorize();
    is error_of($loc), 'access_denied', 'a result without a user is denied';
}

# ==== D5: pairwise subject identifiers ==========================================

sub expected_pairwise {
    my ($sector, $uid) = @_;
    return b64url(hmac_sha256($SALT, "$sector\0$uid"));
}
{
    reset_hooks();
    @userinfo_ids = ();
    my ($t1) = login(client => 'pw1');
    my $sub1 = payload($t1->{id_token})->{sub};
    isnt $sub1, 'alice', 'a pairwise client is not told the user id';
    is $sub1, expected_pairwise('one.test', 'alice'),
        'sub = HMAC-SHA256(salt, sector \\0 user id), base64url';
    my ($t1again) = login(client => 'pw1');
    is payload($t1again->{id_token})->{sub}, $sub1,
        'stable across logins';

    my ($t1b) = login(client => 'pw1b');
    is payload($t1b->{id_token})->{sub}, $sub1,
        'the same host on another port and path is the same sector';

    my ($t2) = login(client => 'pw2');
    isnt payload($t2->{id_token})->{sub}, $sub1,
        'another sector sees another subject';

    my ($tp) = login(client => 'rp');
    is payload($tp->{id_token})->{sub}, 'alice', 'a public client is unchanged';

    my ($ts) = login(client => 'pwsector', redirect => 'https://b.test/cb');
    is payload($ts->{id_token})->{sub}, $sub1,
        'a sector_identifier URL puts a client in that host\'s sector';

    local $auth = sub { 'carol' };
    my ($tc) = login(client => 'pw1');
    isnt payload($tc->{id_token})->{sub}, $sub1, 'another user, another sub';

    # userinfo agrees with the id_token, and the hook sees the real user
    @userinfo_ids = ();
    my ($s, undef, $b) = POTest::hit($app, GET => '/oauth/userinfo',
        headers => { Authorization => "Bearer $t1->{access_token}" });
    is $s, 200, 'userinfo for a pairwise client';
    is jdec($b)->{sub}, $sub1, '... answers the pairwise sub';
    is_deeply \@userinfo_ids, ['alice'], '... and the hook got the user id';
}

{
    reset_hooks();
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    my (undef, $loc) = authorize(client => 'pwmulti');
    is error_of($loc), 'server_error',
        'pairwise across hosts with no sector_identifier is refused';
    like "@w", qr/span hosts/, '... saying why';
    is scalar @auth_calls, 0, '... before the user is asked anything';

    @w = ();
    (undef, $loc) = authorize(client => 'typo');
    is error_of($loc), 'server_error',
        'an unknown subject_type fails closed, not public';
    like "@w", qr/unknown subject_type/, '... saying why';
}

# no salt: pairwise cannot be computed, and is not advertised
{
    package NoSaltApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    plugin 'OAuth2';
    oauth2_server '/oauth' => { issuer => $ISS, store => $store,
                                authenticate => sub { 'alice' } };
}
{
    my $nosalt = NoSaltApp->to_app;
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    my (undef, $loc) = authorize(app => $nosalt, client => 'pw1');
    is error_of($loc), 'server_error', 'a pairwise client without a salt';
    like "@w", qr/pairwise_salt/, '... names the missing salt';
    my (undef, undef, $b) =
        POTest::hit($nosalt, GET => '/.well-known/openid-configuration');
    is_deeply jdec($b)->{subject_types_supported}, ['public'],
        'without a salt only public is advertised';

    ok !eval { Punk::OAuth2::Server->new(issuer => $ISS, store => $store,
                   pairwise_salt => 'short'); 1 },
        'a short pairwise_salt is refused';
    like $@, qr/at least 16 bytes/, '... saying so';
}

# dynamic registration
{
    my $reg = sub {
        my ($s, undef, $b) = POTest::hit($app, POST => '/oauth/register',
            body => File::Raw::JSON::file_json_encode($_[0]),
            type => 'application/json');
        return ($s, jdec($b));
    };
    my ($s, $r) = $reg->({ redirect_uris => ['https://dyn.test/cb'],
                           subject_type => 'pairwise', scope => 'openid' });
    is $s, 201, 'registering a pairwise client';
    is $r->{subject_type}, 'pairwise', '... answers its subject_type';
    is $store->client_get($r->{client_id})->{subject_type}, 'pairwise',
        '... and stores it';

    ($s, $r) = $reg->({ redirect_uris => ['https://dyn.test/cb'] });
    is $r->{subject_type}, 'public', 'public by default';

    ($s, $r) = $reg->({ redirect_uris => ['https://x.test/cb',
                                          'https://y.test/cb'],
                        subject_type => 'pairwise' });
    is $s, 400, 'pairwise across hosts is refused at registration';
    is $r->{error}, 'invalid_client_metadata', 'invalid_client_metadata';

    ($s, $r) = $reg->({ redirect_uris => ['https://dyn.test/cb'],
                        subject_type => 'pairwise',
                        sector_identifier_uri => 'https://victim.test/s' });
    is $s, 400, 'a sector_identifier_uri is refused';

    ($s, $r) = $reg->({ redirect_uris => ['https://dyn.test/cb'],
                        subject_type => 'secret' });
    is $s, 400, 'an unknown subject_type is refused';
}

# discovery
{
    my (undef, undef, $b) =
        POTest::hit($app, GET => '/.well-known/openid-configuration');
    my $m = jdec($b);
    is_deeply $m->{subject_types_supported}, ['public', 'pairwise'],
        'pairwise is advertised with a salt';
    is_deeply $m->{acr_values_supported}, ['urn:acr:pwd', 'urn:acr:mfa'],
        'acr_values_supported as configured';
    ok grep({ $_ eq 'auth_time' } @{ $m->{claims_supported} }),
        'claims_supported names auth_time';
}

# ==== D2: the JWT checker requires an audience ==================================

{
    ok !eval { Punk::OAuth2::Checker->jwt(issuer => $ISS, key => $KEY,
                                         algs => ['ES256']); 1 },
        'a jwt checker without an audience is refused';
    like $@, qr/an audience is required/, '... saying so';
    ok !eval { Punk::OAuth2::Checker->jwt(issuer => $ISS, key => $KEY,
                                         audience => '', algs => ['ES256']); 1 },
        '... and so is an empty one';

    # what it guards against: an id_token presented as an access token
    reset_hooks();
    my ($tok) = login();
    my $chk = Punk::OAuth2::Checker->jwt(issuer => $ISS, audience => $ISS,
                                         key => $KEY, algs => ['ES256']);
    my $ctx = bless { stash => {} }, 'FakeCtx';
    ok $chk->($tok->{access_token}, $ctx, undef, undef),
        'the checker accepts the access token';
    ok !$chk->($tok->{id_token}, $ctx, undef, undef),
        '... and refuses the id_token';
}

# ==== D3: RS256 ==================================================================

{
    my $rsa = Crypt::JWS::Key->generate('RS256');
    my $ua;
    my @ids;
    {
        package RSIdP;
        use Punk;
        use Punk::Plugin::OAuth2;
        plugin 'OAuth2';
        oauth2_server '/oauth' => {
            issuer => 'http://127.0.0.2', store => $store, key => $rsa,
            alg => 'RS256', authenticate => sub { 'alice' },
            userinfo => sub { { email => 'alice@example.com' } },
        };
    }
    my $idp = RSIdP->to_app;
    $ua = POUA->new(map => { 'http://127.0.0.2' => $idp });
    {
        package RSRP;
        use Punk;
        use Punk::Plugin::OAuth2;
        session secret => 'rs-rp-secret';
        plugin 'OAuth2';
        oauth2 rsidp => {
            preset => 'oidc', issuer => 'http://127.0.0.2', discovery => 1,
            client_id => 'rsrp', client_secret => 'sec',
            scope => 'openid email', allow_local => 1, ua => $ua,
            algs => ['RS256'],
        };
        oauth2_login '/auth' => { on_login => sub { push @ids, $_[1]; return },
                                  base_url => 'http://app.local' };
    }
    client(client_id => 'rsrp',
           redirect_uris => ['http://app.local/auth/rsidp/callback']);
    my (undef, undef, $jb) = POTest::hit($idp, GET => '/oauth/jwks.json');
    my $jwk = jdec($jb)->{keys}[0];
    is $jwk->{kty}, 'RSA', 'RS256: the JWKS publishes the RSA key';
    is $jwk->{alg}, 'RS256', '... as RS256';
    my (undef, undef, $mb) =
        POTest::hit($idp, GET => '/.well-known/openid-configuration');
    is_deeply jdec($mb)->{id_token_signing_alg_values_supported}, ['RS256'],
        '... and advertises RS256';

    my $rp = RSRP->to_app;
    my %jar;
    my (undef, $h) = POTest::hit($rp, GET => '/auth/rsidp', cookies => \%jar);
    (my $az = $h->{location}) =~ s{\Ahttp://127\.0\.0\.2}{};
    my (undef, $h2) = POTest::hit($idp, GET => $az);
    (my $cb = $h2->{location}) =~ s{\Ahttp://app\.local}{};
    my ($s3) = POTest::hit($rp, GET => $cb, cookies => \%jar);
    is $s3, 302, 'RS256: an RS256-only RP logs in against this server';
    is $ids[0]{sub}, 'alice', '... identity sub';
    is $ids[0]{email}, 'alice@example.com', '... identity email';
}

# ==== D4: csrf ===================================================================

{
    my $hooks_hit = 0;
    my %apps;
    for my $order (qw(before after plugin_first)) {
        my $pkg = "CSRF_$order";
        my $code = <<"PERL";
package $pkg;
use Punk;
use Punk::Plugin::OAuth2;
@{[ $order eq 'before' ? "session secret => 'k'; csrf keep => 3, exempt => ['/hooks'];" : '' ]}
plugin 'OAuth2';
oauth2_server '/oauth' => { issuer => '$ISS', store => \$store,
                            authenticate => sub { 'alice' } };
@{[ $order ne 'before' ? "session secret => 'k'; csrf keep => 3, exempt => ['/hooks'];" : '' ]}
get  '/form'       => sub { \$_[0]->text(\$_[0]->csrf_token) };
post '/hooks/ping' => sub { \$hooks_hit++; \$_[0]->text('pong') };
1;
PERL
        eval $code or die $@;
        $apps{$order} = $pkg->to_app;
    }
    $store->client_put({ client_id => 'svc', secret => 'svc',
        grant_types => 'client_credentials', scopes => 'read' });

    for my $order (sort keys %apps) {
        my $a = $apps{$order};
        my ($ts) = POTest::hit($a, POST => '/oauth/token',
            body => 'grant_type=client_credentials&client_id=svc&client_secret=svc',
            type => 'application/x-www-form-urlencoded');
        is $ts, 200, "csrf declared $order: /token is exempt";
        my ($is) = POTest::hit($a, POST => '/oauth/introspect',
            body => 'token=x&client_id=svc&client_secret=svc',
            type => 'application/x-www-form-urlencoded');
        is $is, 200, "csrf declared $order: /introspect is exempt";

        my ($v, $ch) = pkce();
        my %q = (response_type => 'code', client_id => 'rp',
                 redirect_uri => 'https://rp.test/cb', scope => 'openid',
                 state => 's', code_challenge => $ch,
                 code_challenge_method => 'S256');
        my ($as) = POTest::hit($a, POST => '/oauth/authorize',
            body => enc(%q), type => 'application/x-www-form-urlencoded');
        is $as, 403, "csrf declared $order: POST /authorize needs a token";

        my %jar;
        my (undef, undef, $tok) = POTest::hit($a, GET => '/form',
                                              cookies => \%jar);
        my ($as2, $ah2) = POTest::hit($a, POST => '/oauth/authorize',
            body => enc(%q, _csrf => $tok), cookies => \%jar,
            type => 'application/x-www-form-urlencoded');
        is $as2, 302, "csrf declared $order: ... and works with one";
        like $ah2->{location}, qr/[?&]code=/, '... minting a code';

        my ($gs) = POTest::hit($a, GET => '/oauth/authorize?' . enc(%q));
        is $gs, 302, "csrf declared $order: GET /authorize is not checked";

        my ($hs) = POTest::hit($a, POST => '/hooks/ping', body => '',
                               type => 'application/x-www-form-urlencoded');
        is $hs, 200, "csrf declared $order: the app's own exemption survives";
    }
    is $_->punk_app->{csrf}{keep}, 3,
        "csrf settings survive in $_"
        for qw(CSRF_before CSRF_after CSRF_plugin_first);
}

# ==== the DBI store carries the new columns, and migrates an old database ======

SKIP: {
    skip 'DBI and DBD::SQLite required', 6
        unless eval { require DBI; require DBD::SQLite; 1 };
    require Punk::OAuth2::Server::Store;
    my $dbfile = "/tmp/pox-oidcauth-$$.db";
    unlink $dbfile;
    {   # a database created by 0.08, before these columns existed
        my $dbh = DBI->connect("dbi:SQLite:dbname=$dbfile", '', '',
                               { RaiseError => 1 });
        $dbh->do('CREATE TABLE oauth2_clients (client_id TEXT PRIMARY KEY, '
               . 'secret_digest TEXT, name TEXT, redirect_uris TEXT, '
               . 'grant_types TEXT, scopes TEXT, auth_method TEXT, '
               . 'is_public INTEGER DEFAULT 0, created INTEGER, '
               . 'resources TEXT)');
        $dbh->do('CREATE TABLE oauth2_codes (code_digest TEXT PRIMARY KEY, '
               . 'client_id TEXT, user_id TEXT, redirect_uri TEXT, '
               . 'scope TEXT, nonce TEXT, code_challenge TEXT, '
               . 'resource TEXT, claims TEXT, expires INTEGER)');
        $dbh->disconnect;
    }
    my $dbs = Punk::OAuth2::Server::Store->new(dsn => "dbi:SQLite:dbname=$dbfile");
    $dbs->client_put({ client_id => 'dbpw', secret => 'sec',
        redirect_uris => ['https://a.test/cb', 'https://b.test/cb'],
        scopes => 'openid', subject_type => 'pairwise',
        sector_identifier => 'one.test' });
    my $row = $dbs->client_get('dbpw');
    is $row->{subject_type}, 'pairwise', 'DBI store: subject_type migrated in';
    is $row->{sector_identifier}, 'one.test', 'DBI store: sector_identifier';

    my $srv = Punk::OAuth2::Server->new(issuer => $ISS, store => $dbs,
        pairwise_salt => $SALT,
        authenticate => sub { Punk::OAuth2::Server->authenticated('alice',
                                auth_time => 1_700_000_000,
                                acr => 'urn:acr:pwd') });
    # (a fixed, old auth_time: it is only checked when freshness is asked for)
    {
        package DBAuthApp;
        use Punk;
        get  '/oauth/authorize' => sub { $srv->authorize($_[0]) };
        post '/oauth/token'     => sub { $srv->token($_[0]) };
    }
    my $dapp = DBAuthApp->to_app;
    my ($s, $loc, $code, $v, $ru) = authorize(app => $dapp, client => 'dbpw',
        redirect => 'https://b.test/cb');
    ok $code, 'DBI store: authorized';
    my ($ts, $t) = redeem($code, $v, $ru, 'dbpw', $dapp);
    my $c = payload($t->{id_token});
    is $c->{auth_time}, 1_700_000_000, 'DBI store: auth_time round-trips';
    is $c->{acr}, 'urn:acr:pwd', 'DBI store: acr round-trips';
    is $c->{sub}, expected_pairwise('one.test', 'alice'),
        'DBI store: a bare-host sector_identifier';
    undef $dbs;
    unlink $dbfile;
}

done_testing();

package FakeCtx;
sub stash { $_[0]{stash} }
