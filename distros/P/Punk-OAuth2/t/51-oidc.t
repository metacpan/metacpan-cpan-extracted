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
use Crypt::JWS qw(b64url b64url_decode random_bytes sha256 verify peek);
use Crypt::JWS::Key ();
use File::Raw::JSON ();

# The OpenID Connect side of the authorization server: POST /authorize,
# id_tokens from /token, and /userinfo - and the token confusion that issuing
# a second kind of JWT from the same key would otherwise open up.

my $ISS = 'http://127.0.0.1';
my $store = MemStore->new;
$store->client_put({
    client_id     => 'rp',
    secret        => 'rp-secret',
    redirect_uris => ['https://rp.test/cb'],
    grant_types   => 'authorization_code refresh_token client_credentials',
    scopes        => 'openid profile email phone read',
});
$store->client_put({
    client_id     => 'aud-rp',
    secret        => 'aud-secret',
    redirect_uris => ['https://aud.test/cb'],
    scopes        => 'openid',
    resources     => 'https://api.test',
});

our $user = 'user-7';
our $hook_dies; my @hook_calls;
my %profile = (
    'user-7' => {
        name           => 'Alice Example',
        email          => 'alice@example.com',
        email_verified => 1,
        phone_number   => '+1 555 0100',
        acme_tier      => 'gold',
        # the hook may not restate protocol claims
        sub => 'someone-else', iss => 'https://evil.test', aud => 'evil',
        nonce => 'forged',
    },
    42 => { name => 'Numeric User' },
);
{
    package OIDCApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    plugin 'OAuth2';
    oauth2_server '/oauth' => {
        issuer       => $ISS,
        store        => $store,
        authenticate => sub { $user },
        userinfo     => sub {
            my ($c, $client, $uid, $scopes) = @_;
            push @hook_calls, [ $client->{client_id}, "$uid", [@$scopes] ];
            die "profile service down\n" if $hook_dies;
            return $profile{$uid};
        },
    };
}
my $app = OIDCApp->to_app;

sub jdec { File::Raw::JSON::file_json_decode($_[0]) }
sub enc {
    my %f = @_;
    return join '&', map {
        my $v = $f{$_} // '';
        $v =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
        "$_=$v"
    } sort keys %f;
}
sub form_post {
    my ($path, %f) = @_;
    return POTest::hit($app, POST => $path, body => enc(%f),
        type => 'application/x-www-form-urlencoded');
}
sub server_key {
    my (undef, undef, $body) = POTest::hit($app, GET => '/oauth/jwks.json');
    return Crypt::JWS::Key->from_jwk(jdec($body)->{keys}[0]);
}
sub pkce { my $v = b64url(random_bytes(32)); ($v, b64url(sha256($v))) }

# authorize (GET) and redeem, returning the decoded token response
sub login {
    my (%o) = @_;
    my ($v, $ch) = pkce();
    my %q = (response_type => 'code', client_id => $o{client} // 'rp',
             redirect_uri => $o{redirect} // 'https://rp.test/cb',
             scope => $o{scope}, state => 's1', code_challenge => $ch,
             code_challenge_method => 'S256',
             (defined $o{nonce} ? (nonce => $o{nonce}) : ()),
             (defined $o{resource} ? (resource => $o{resource}) : ()));
    my (undef, $h) = POTest::hit($app, GET => '/oauth/authorize?' . enc(%q));
    my ($code) = ($h->{location} // '') =~ /[?&]code=([^&]+)/
        or return (undef, $h->{location});
    my ($s, undef, $b) = form_post('/oauth/token',
        grant_type => 'authorization_code', code => $code,
        redirect_uri => $q{redirect_uri}, code_verifier => $v,
        client_id => $q{client_id},
        client_secret => $o{secret} // 'rp-secret',
        (defined $o{resource} ? (resource => $o{resource}) : ()));
    return ($s, jdec($b));
}

# ---- POST /authorize --------------------------------------------------------

{
    my ($v, $ch) = pkce();
    my %q = (response_type => 'code', client_id => 'rp',
             redirect_uri => 'https://rp.test/cb', scope => 'openid',
             state => 'post-state', nonce => 'n-post',
             code_challenge => $ch, code_challenge_method => 'S256');

    # the reported bug: a form-encoded POST was 400 "missing client_id"
    my ($s, $h) = POTest::hit($app, POST => '/oauth/authorize',
        body => enc(%q), type => 'application/x-www-form-urlencoded');
    is $s, 302, 'a form-encoded POST to /authorize is authorized';
    like $h->{location}, qr{^https://rp\.test/cb\?code=}, 'with a code';
    like $h->{location}, qr/[?&]state=post-state/, 'state from the body';
    my ($code) = $h->{location} =~ /[?&]code=([^&]+)/;
    my ($ts, undef, $tb) = form_post('/oauth/token',
        grant_type => 'authorization_code', code => $code,
        redirect_uri => 'https://rp.test/cb', code_verifier => $v,
        client_id => 'rp', client_secret => 'rp-secret');
    is $ts, 200, 'the POSTed code redeems';
    my $idc = jdec(verify(jdec($tb)->{id_token}, server_key(),
                          algs => ['ES256']));
    is $idc->{nonce}, 'n-post', 'and the nonce from the body is bound';

    # a charset parameter on the content type is still a form
    my ($s2) = POTest::hit($app, POST => '/oauth/authorize', body => enc(%q),
        type => 'application/x-www-form-urlencoded; charset=UTF-8');
    is $s2, 302, 'form content type with a charset parameter';

    # the consent-page pattern: the query carries the request, the body only
    # the page's own fields. This worked before and must keep working.
    my ($s3, $h3) = POTest::hit($app, POST => '/oauth/authorize?' . enc(%q),
        body => 'approve=1&_csrf=x', type => 'application/x-www-form-urlencoded');
    is $s3, 302, 'POST with the request in the query string';
    like $h3->{location}, qr/[?&]code=/, 'still mints a code';

    # the same value in both places is one parameter, not two
    my ($s4) = POTest::hit($app, POST => '/oauth/authorize?client_id=rp',
        body => enc(%q), type => 'application/x-www-form-urlencoded');
    is $s4, 302, 'an identical copy in query and body is accepted';

    # two different values: nothing picks one, the request is refused
    for my $k (qw(client_id redirect_uri code_challenge state)) {
        my ($sx, $hx, $bx) = POTest::hit($app,
            POST => "/oauth/authorize?$k=other",
            body => enc(%q), type => 'application/x-www-form-urlencoded');
        is $sx, 400, "conflicting $k in query and body is 400";
        ok !$hx->{location}, '... and does not redirect';
        like $bx, qr/more than once/, '... saying why';
    }

    # repeated within one source, on GET too (this used to reach the store as
    # "ARRAY(0x...)")
    my ($s5, $h5) = POTest::hit($app, GET => '/oauth/authorize?' . enc(%q)
        . '&redirect_uri=https%3A%2F%2Fevil.test%2Fcb');
    is $s5, 400, 'a repeated redirect_uri is 400';
    ok !$h5->{location}, '... with no redirect';
    my ($s6) = POTest::hit($app, POST => '/oauth/authorize',
        body => enc(%q) . '&nonce=again',
        type => 'application/x-www-form-urlencoded');
    is $s6, 400, 'a repeated nonce in the body is 400';

    # a body that is not a form is not read as one
    my ($s7, undef, $b7) = POTest::hit($app, POST => '/oauth/authorize',
        body => enc(%q), type => 'text/plain');
    is $s7, 400, 'a non-form body is not parsed';
    like $b7, qr/missing client_id/, '... so the request has no client';
}

# resource is repeatable, so query and body values are collected, not refused
{
    my ($v, $ch) = pkce();
    my %q = (response_type => 'code', client_id => 'aud-rp',
             redirect_uri => 'https://aud.test/cb', scope => 'openid',
             state => 'r', code_challenge => $ch,
             code_challenge_method => 'S256', resource => 'https://api.test');
    my ($s, $h) = POTest::hit($app,
        POST => '/oauth/authorize?resource=https%3A%2F%2Fnot-registered.test',
        body => enc(%q), type => 'application/x-www-form-urlencoded');
    is $s, 302, 'resource in query and body';
    like $h->{location}, qr/error=invalid_target/,
        '... both are checked against the registration';
}

# ---- id_token ---------------------------------------------------------------

my ($tok, $idt, $idc);
{
    @hook_calls = ();
    my $s;
    ($s, $tok) = login(scope => 'openid email', nonce => 'n-123');
    is $s, 200, 'openid code exchange succeeds';
    $idt = $tok->{id_token};
    ok $idt, 'an id_token is issued for scope openid';
    my $hdr = peek($idt);
    is $hdr->{alg}, 'ES256', 'signed with the server alg';
    is $hdr->{typ}, 'JWT', 'typ JWT, not at+jwt';
    ok $hdr->{kid}, 'carries the kid of the published key';
    my $payload = verify($idt, server_key(), algs => ['ES256']);
    ok $payload, 'verifies against /jwks.json';
    $idc = jdec($payload);
    is $idc->{iss}, $ISS, 'iss';
    is $idc->{sub}, 'user-7', 'sub is the authenticated user';
    is $idc->{aud}, 'rp', 'aud is the client, and only the client';
    is $idc->{nonce}, 'n-123', 'nonce bound from /authorize';
    ok $idc->{exp} > time && $idc->{iat} <= time, 'exp / iat';
    my $half = substr(sha256($tok->{access_token}), 0, 16);
    is $idc->{at_hash}, b64url($half), 'at_hash binds the access token';

    is $idc->{email}, 'alice@example.com', 'email released for scope email';
    is ref $idc->{email_verified}, 'File::Raw::JSON::Boolean',
        'email_verified is a JSON boolean';
    ok $idc->{email_verified}, '... and true';
    ok !exists $idc->{name}, 'name withheld: profile was not granted';
    ok !exists $idc->{phone_number}, 'phone withheld: phone was not granted';
    is $idc->{acme_tier}, 'gold', 'an application claim passes through';

    is scalar @hook_calls, 1, 'the userinfo hook ran once at /token';
    is_deeply $hook_calls[0], ['rp', 'user-7', ['openid', 'email']],
        '... with the client, the user and the scopes';
}

# no openid, no id_token, no hook
{
    @hook_calls = ();
    my ($s, $t) = login(scope => 'read');
    is $s, 200, 'a plain OAuth code exchange';
    ok !exists $t->{id_token}, 'issues no id_token';
    is scalar @hook_calls, 0, 'and does not call the userinfo hook';
}

# no nonce sent, none in the token
{
    my ($s, $t) = login(scope => 'openid');
    my $c = jdec(verify($t->{id_token}, server_key(), algs => ['ES256']));
    ok !exists $c->{nonce}, 'no nonce claim when none was sent';
    ok !exists $c->{email}, 'no email without the email scope';
}

# sub is a string even when the application's user id is a number
{
    local $user = 42;
    my ($s, $t) = login(scope => 'openid profile');
    my $c = jdec(verify($t->{id_token}, server_key(), algs => ['ES256']));
    my $raw = b64url_decode((split /\./, $t->{id_token})[1]);
    like $raw, qr/"sub":"42"/, 'a numeric user id is a string sub';
    is $c->{name}, 'Numeric User', 'profile claims for that user';
}

# a hook that dies fails the exchange instead of issuing a thinner identity
{
    local $hook_dies = 1;
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    my ($s, $t) = login(scope => 'openid email');
    is $s, 500, 'a dying userinfo hook is a 500';
    is $t->{error}, 'server_error', '... server_error';
    like "@w", qr/userinfo hook died: profile service down/,
        '... and the reason is logged, not swallowed';
}

# client_credentials has no end-user to identify
{
    my ($s, undef, $b) = form_post('/oauth/token',
        grant_type => 'client_credentials', scope => 'openid read',
        client_id => 'rp', client_secret => 'rp-secret');
    is $s, 400, 'client_credentials cannot ask for openid';
    is jdec($b)->{error}, 'invalid_scope', 'invalid_scope';
    my ($s2, undef, $b2) = form_post('/oauth/token',
        grant_type => 'client_credentials', scope => 'read',
        client_id => 'rp', client_secret => 'rp-secret');
    is $s2, 200, 'without it the grant is unchanged';
    ok !exists jdec($b2)->{id_token}, 'and issues no id_token';
}

# a refresh carries openid forward for /userinfo, but issues no new id_token
my $refreshed_at;
{
    my ($s, undef, $b) = form_post('/oauth/token',
        grant_type => 'refresh_token', refresh_token => $tok->{refresh_token},
        client_id => 'rp', client_secret => 'rp-secret');
    is $s, 200, 'refresh of an openid grant';
    my $t = jdec($b);
    ok !exists $t->{id_token}, 'no id_token on refresh';
    like $t->{scope}, qr/\bopenid\b/, 'openid carried forward';
    $refreshed_at = $t->{access_token};
}

# ---- /userinfo ----------------------------------------------------------------

sub userinfo {
    my ($method, $bearer) = @_;
    return POTest::hit($app, $method => '/oauth/userinfo',
        (defined $bearer
            ? (headers => { Authorization => "Bearer $bearer" }) : ()));
}

{
    @hook_calls = ();
    my ($s, $h, $b) = userinfo(GET => $tok->{access_token});
    is $s, 200, 'GET /userinfo with an openid access token';
    like $h->{'content-type'}, qr{^application/json}, 'JSON';
    is $h->{'cache-control'}, 'no-store', 'no-store';
    my $u = jdec($b);
    is $u->{sub}, $idc->{sub}, 'sub matches the id_token sub';
    is $u->{email}, 'alice@example.com', 'email for scope email';
    ok !exists $u->{name}, 'no profile claims without profile';
    ok !exists $u->{iss} && !exists $u->{aud} && !exists $u->{nonce},
        'no protocol claims from the hook';
    is_deeply $hook_calls[0], ['rp', 'user-7', ['openid', 'email']],
        'hook called with the token\'s client, user and scopes';

    my ($s2, undef, $b2) = userinfo(POST => $tok->{access_token});
    is $s2, 200, 'POST /userinfo works too';
    is jdec($b2)->{sub}, 'user-7', '... with the same answer';

    my ($s3, undef, $b3) = userinfo(GET => $refreshed_at);
    is $s3, 200, 'a refreshed access token reaches /userinfo';
    is jdec($b3)->{email}, 'alice@example.com', '... with the same scopes';
}

{
    my ($s, $h) = userinfo(GET => undef);
    is $s, 401, 'no token is 401';
    is $h->{'www-authenticate'}, 'Bearer realm="userinfo"',
        '... with a bare challenge (RFC 6750 3.1)';
}

# an id_token is not an access token
{
    my ($s, $h) = userinfo(GET => $idt);
    is $s, 401, 'an id_token presented as a bearer token is refused';
    like $h->{'www-authenticate'}, qr/error="invalid_token"/, 'invalid_token';
}

{
    my (undef, $t) = login(scope => 'read');
    my ($s, $h) = userinfo(GET => $t->{access_token});
    is $s, 403, 'an access token without openid is 403';
    like $h->{'www-authenticate'}, qr/error="insufficient_scope"/,
        'insufficient_scope';
    like $h->{'www-authenticate'}, qr/scope="openid"/, 'naming openid';
}

# an access token audienced for another resource server is that server's
{
    my ($s, $t) = login(client => 'aud-rp', redirect => 'https://aud.test/cb',
        secret => 'aud-secret', scope => 'openid',
        resource => 'https://api.test');
    is $s, 200, 'resource-bound openid grant';
    my ($us) = userinfo(GET => $t->{access_token});
    is $us, 401, 'its access token is refused at /userinfo';
}

# forged and foreign tokens
{
    my ($s) = userinfo(GET => 'not.a.token');
    is $s, 401, 'garbage is 401';
    my $other = Crypt::JWS::Key->generate('ES256');
    my $forged = Crypt::JWS::sign($other, File::Raw::JSON::file_json_encode({
        iss => $ISS, sub => 'user-7', aud => $ISS, client_id => 'rp',
        scope => 'openid email', exp => time + 60, iat => time }),
        alg => 'ES256', typ => 'at+jwt', kid => peek($idt)->{kid});
    my ($s2) = userinfo(GET => $forged);
    is $s2, 401, 'a token signed by another key is 401';
}

# a client that has been deregistered cannot read profiles with old tokens
{
    $store->client_put({ client_id => 'gone', secret => 'g',
        redirect_uris => ['https://gone.test/cb'], scopes => 'openid' });
    my (undef, $t) = login(client => 'gone', redirect => 'https://gone.test/cb',
        secret => 'g', scope => 'openid');
    delete $store->{clients}{gone};
    my ($s) = userinfo(GET => $t->{access_token});
    is $s, 401, 'a token for a deleted client is refused';
}

{
    local $hook_dies = 1;
    local $SIG{__WARN__} = sub {};
    my ($s, undef, $b) = userinfo(GET => $tok->{access_token});
    is $s, 500, 'a dying hook at /userinfo is a 500';
}

# ---- introspection no longer mistakes an id_token for an access token ---------

{
    my (undef, undef, $b) = form_post('/oauth/introspect', token => $idt,
        client_id => 'rp', client_secret => 'rp-secret');
    is_deeply jdec($b), { active => jdec('false') },
        'an id_token introspects as inactive';
    my (undef, undef, $b2) = form_post('/oauth/introspect',
        token => $tok->{access_token},
        client_id => 'rp', client_secret => 'rp-secret');
    ok jdec($b2)->{active}, 'an access token is still active';
}

# ---- discovery ------------------------------------------------------------------

{
    my (undef, undef, $b) =
        POTest::hit($app, GET => '/.well-known/openid-configuration');
    my $m = jdec($b);
    is $m->{userinfo_endpoint}, "$ISS/oauth/userinfo", 'userinfo_endpoint';
    is_deeply $m->{subject_types_supported}, ['public'],
        'subject_types_supported';
    ok grep({ $_ eq 'openid' } @{ $m->{scopes_supported} }),
        'scopes_supported names openid';
}

# ---- oidc => 0 switches all of it off --------------------------------------------

{
    package PlainApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    plugin 'OAuth2';
    oauth2_server '/oauth' => {
        issuer => $ISS, store => $store, oidc => 0,
        authenticate => sub { 'user-7' },
        userinfo => sub { die "must not be called\n" },
    };
}
{
    my $plain = PlainApp->to_app;
    my ($v, $ch) = pkce();
    my (undef, $h) = POTest::hit($plain, GET => '/oauth/authorize?' . enc(
        response_type => 'code', client_id => 'rp',
        redirect_uri => 'https://rp.test/cb', scope => 'openid', state => 'p',
        code_challenge => $ch, code_challenge_method => 'S256'));
    my ($code) = $h->{location} =~ /[?&]code=([^&]+)/;
    my ($s, undef, $b) = POTest::hit($plain, POST => '/oauth/token',
        body => enc(grant_type => 'authorization_code', code => $code,
            redirect_uri => 'https://rp.test/cb', code_verifier => $v,
            client_id => 'rp', client_secret => 'rp-secret'),
        type => 'application/x-www-form-urlencoded');
    is $s, 200, 'oidc => 0: the code still redeems';
    ok !exists jdec($b)->{id_token}, 'oidc => 0: no id_token';
    my ($us) = POTest::hit($plain, GET => '/oauth/userinfo',
        headers => { Authorization => 'Bearer ' . jdec($b)->{access_token} });
    is $us, 404, 'oidc => 0: /userinfo is not mounted';
    my (undef, undef, $mb) =
        POTest::hit($plain, GET => '/.well-known/openid-configuration');
    ok !exists jdec($mb)->{userinfo_endpoint},
        'oidc => 0: no userinfo_endpoint advertised';
}

# ---- end to end: this distribution's own OIDC client against this server ---------

{
    my $ua = POUA->new(map => { $ISS => $app });
    my @identities;
    {
        package RPApp;
        use Punk;
        use Punk::Plugin::OAuth2;
        session secret => 'rp-session-secret', expires => '1h';
        plugin 'OAuth2';
        oauth2 ours => {
            preset        => 'oidc',
            issuer        => $ISS,
            discovery     => 1,
            client_id     => 'e2e',
            client_secret => 'e2e-secret',
            scope         => 'openid email profile',
            allow_local   => 1,
            ua            => $ua,
            algs          => ['ES256'],
        };
        oauth2_login '/auth' => {
            on_login => sub { push @identities, $_[1]; return },
            base_url => 'http://app.local',
        };
    }
    $store->client_put({
        client_id => 'e2e', secret => 'e2e-secret',
        redirect_uris => ['http://app.local/auth/ours/callback'],
        scopes => 'openid email profile',
    });
    my $rp = RPApp->to_app;
    my %jar;
    my ($s, $h) = POTest::hit($rp, GET => '/auth/ours', cookies => \%jar);
    is $s, 302, 'e2e: the RP starts a login';
    (my $authz = $h->{location}) =~ s/\A\Q$ISS\E//;
    my ($s2, $h2) = POTest::hit($app, GET => $authz);
    is $s2, 302, 'e2e: this server authorizes it';
    (my $cb = $h2->{location}) =~ s{\Ahttp://app\.local}{};
    my ($s3) = POTest::hit($rp, GET => $cb, cookies => \%jar);
    is $s3, 302, 'e2e: the RP verifies our id_token and completes the login';
    is scalar @identities, 1, 'e2e: on_login ran';
    is $identities[0]{sub}, 'user-7', 'e2e: identity sub';
    is $identities[0]{email}, 'alice@example.com', 'e2e: identity email';
    ok $identities[0]{email_verified}, 'e2e: email_verified';
    is $identities[0]{name}, 'Alice Example', 'e2e: identity name';
}

# ---- the shipped DBI store carries the nonce through ------------------------------

SKIP: {
    skip 'DBI and DBD::SQLite required', 2
        unless eval { require DBI; require DBD::SQLite; 1 };
    require Punk::OAuth2::Server::Store;
    my $dbfile = "/tmp/pox-oidc-$$.db";
    unlink $dbfile;
    my $dbs = Punk::OAuth2::Server::Store->new(dsn => "dbi:SQLite:dbname=$dbfile");
    $dbs->client_put({ client_id => 'rp', secret => 'rp-secret',
        redirect_uris => ['https://rp.test/cb'], scopes => 'openid' });
    my $srv = Punk::OAuth2::Server->new(issuer => $ISS, store => $dbs,
        authenticate => sub { 'db-user' });
    {
        package DBApp;
        use Punk;
        get  '/oauth/authorize' => sub { $srv->authorize($_[0]) };
        post '/oauth/token'     => sub { $srv->token($_[0]) };
    }
    my $dapp = DBApp->to_app;
    my ($v, $ch) = pkce();
    my (undef, $h) = POTest::hit($dapp, GET => '/oauth/authorize?' . enc(
        response_type => 'code', client_id => 'rp',
        redirect_uri => 'https://rp.test/cb', scope => 'openid', state => 'd',
        nonce => 'db-nonce', code_challenge => $ch,
        code_challenge_method => 'S256'));
    my ($code) = $h->{location} =~ /[?&]code=([^&]+)/;
    my (undef, undef, $b) = POTest::hit($dapp, POST => '/oauth/token',
        body => enc(grant_type => 'authorization_code', code => $code,
            redirect_uri => 'https://rp.test/cb', code_verifier => $v,
            client_id => 'rp', client_secret => 'rp-secret'),
        type => 'application/x-www-form-urlencoded');
    my $t = jdec($b);
    ok $t->{id_token}, 'DBI store: id_token issued';
    my $c = jdec(b64url_decode((split /\./, $t->{id_token} // '')[1] // ''));
    is $c->{nonce}, 'db-nonce', 'DBI store: nonce round-trips the code row';
    undef $dbs;
    unlink $dbfile;
}

done_testing();
