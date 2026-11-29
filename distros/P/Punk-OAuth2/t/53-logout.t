#!perl
use 5.010;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Test::More;
use POTest;
use MemStore;
use Crypt::JWS qw(b64url random_bytes sha256 hmac_sha256 sign);
use Crypt::JWS::Key ();
use File::Raw::JSON ();
use Punk::OAuth2::Server;

# OpenID Connect RP-Initiated Logout 1.0: the end_session endpoint, the
# logout hook, and post_logout_redirect_uris.

my $ISS  = 'http://127.0.0.1';
my $SALT = 'logout-test-salt-0123456789abcdef';
my $KEY  = Crypt::JWS::Key->generate('ES256');

sub jdec { File::Raw::JSON::file_json_decode($_[0]) }
sub jenc { File::Raw::JSON::file_json_encode($_[0]) }
sub enc {
    my %f = @_;
    return join '&', map {
        (my $v = $f{$_} // '') =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
        "$_=$v"
    } sort keys %f;
}

my $store = MemStore->new;
$store->client_put({ client_id => 'rp', secret => 'sec', scopes => 'openid',
    redirect_uris => ['https://rp.test/cb'],
    post_logout_redirect_uris => ['https://rp.test/bye',
                                  'https://rp.test/bye?from=idp'] });
$store->client_put({ client_id => 'other', secret => 'sec', scopes => 'openid',
    redirect_uris => ['https://other.test/cb'],
    post_logout_redirect_uris => ['https://other.test/bye'] });
$store->client_put({ client_id => 'pw', secret => 'sec', scopes => 'openid',
    redirect_uris => ['https://pw.test/cb'], subject_type => 'pairwise',
    post_logout_redirect_uris => ['https://pw.test/bye'] });

# The logout hook: by default the pattern the POD recommends - log out at
# once when the hint names the logged-in user, otherwise ask, and act on the
# confirmation posted back. $mode overrides it per test.
our ($mode, @calls);
{
    package LogoutApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    session secret => 'logout-test-session';
    plugin 'OAuth2';
    oauth2_server '/oauth' => {
        issuer        => $ISS,
        store         => $store,
        key           => $KEY,
        pairwise_salt => $SALT,
        authenticate  => sub { $_[0]->session->{user} // 'alice' },
        logout        => sub {
            my ($c, $req) = @_;
            push @calls, $req;
            return $mode->($c, $req) if $mode;
            my $user = $c->session->{user};
            my $confirmed = $c->req->method eq 'POST'
                         && ($c->req->form->{confirm} // '') eq 'yes';
            return $c->html('<form method=post>log out of the IdP too?</form>')
                if $user && !$req->hint_matches($user) && !$confirmed;
            delete $c->session->{user};
            return 1;
        },
    };
    get '/login-as/:u' => sub {
        $_[0]->session->{user} = $_[0]->param('u');
        $_[0]->text('ok');
    };
    get '/whoami' => sub { $_[0]->text($_[0]->session->{user} // 'nobody') };
}
my $app = LogoutApp->to_app;

# an id_token from the real flow
sub id_token_for {
    my ($cid, $ru) = @_;
    my $v = b64url(random_bytes(32));
    my (undef, $h) = POTest::hit($app, GET => '/oauth/authorize?' . enc(
        response_type => 'code', client_id => $cid, redirect_uri => $ru,
        scope => 'openid', state => 's', code_challenge => b64url(sha256($v)),
        code_challenge_method => 'S256'));
    my ($code) = $h->{location} =~ /[?&]code=([^&]+)/;
    my (undef, undef, $b) = POTest::hit($app, POST => '/oauth/token',
        body => enc(grant_type => 'authorization_code', code => $code,
                    redirect_uri => $ru, code_verifier => $v,
                    client_id => $cid, client_secret => 'sec'),
        type => 'application/x-www-form-urlencoded');
    return jdec($b)->{id_token};
}
my $IDT    = id_token_for('rp', 'https://rp.test/cb');
my $PW_IDT = id_token_for('pw', 'https://pw.test/cb');

# a token signed with the server's key (or another), to shape edge cases
sub forge {
    my (%o) = @_;
    my $key = delete $o{key} // $KEY;
    my $typ = delete $o{typ} // 'JWT';
    my %claims = (iss => $ISS, sub => 'alice', aud => 'rp',
                  iat => time, exp => time + 600, %o);
    delete $claims{$_} for grep { !defined $claims{$_} } keys %claims;
    return sign($key, jenc(\%claims), alg => 'ES256', typ => $typ,
                kid => $KEY->thumbprint);
}

sub logout {
    my ($method, %p) = @_;
    my $jar = delete $p{cookies};
    return POTest::hit($app, GET => '/oauth/logout?' . enc(%p),
                       ($jar ? (cookies => $jar) : ()))
        if $method eq 'GET';
    return POTest::hit($app, POST => '/oauth/logout', body => enc(%p),
        type => 'application/x-www-form-urlencoded',
        ($jar ? (cookies => $jar) : ()));
}
sub always_yes { $mode = sub { 1 } }

# ---- redirection -------------------------------------------------------------

{
    always_yes(); @calls = ();
    my ($s, $h) = logout(GET => id_token_hint => $IDT,
        post_logout_redirect_uri => 'https://rp.test/bye', state => 'st 1');
    is $s, 302, 'a valid hint and a registered URI redirect';
    is $h->{location}, 'https://rp.test/bye?state=st%201',
        '... to exactly that URI, with the state';
    is scalar @calls, 1, 'the hook ran once';
    my $r = $calls[0];
    isa_ok $r, 'Punk::OAuth2::Server::LogoutRequest';
    is $r->{client_id}, 'rp', 'client_id from the hint';
    is $r->{client}{client_id}, 'rp', 'the client row';
    is $r->{subject}, 'alice', 'subject from the hint';
    is $r->{state}, 'st 1', 'state';
    is $r->{redirect}, 'https://rp.test/bye?state=st%201',
        'the hook is told where the user will go';

    ($s, $h) = logout(GET => id_token_hint => $IDT,
        post_logout_redirect_uri => 'https://rp.test/bye?from=idp',
        state => 'x');
    is $h->{location}, 'https://rp.test/bye?from=idp&state=x',
        'a registered URI with a query gets &state';

    ($s, $h) = logout(GET => id_token_hint => $IDT,
        post_logout_redirect_uri => 'https://rp.test/bye');
    is $h->{location}, 'https://rp.test/bye', 'no state, none added';

    ($s, $h) = logout(POST => id_token_hint => $IDT, client_id => 'rp',
        post_logout_redirect_uri => 'https://rp.test/bye', state => 'p');
    is $s, 302, 'a form POST works the same';
    is $h->{location}, 'https://rp.test/bye?state=p', '... with its state';
}

# ---- where it must NOT redirect (section 3) -------------------------------------

{
    always_yes();
    my @cases = (
        [ 'an unregistered URI',
          id_token_hint => $IDT,
          post_logout_redirect_uri => 'https://evil.test/bye' ],
        [ 'a registered URI with something appended',
          id_token_hint => $IDT,
          post_logout_redirect_uri => 'https://rp.test/bye/../../evil' ],
        [ 'another client\'s registered URI',
          id_token_hint => $IDT,
          post_logout_redirect_uri => 'https://other.test/bye' ],
        [ 'client_id with no hint',
          client_id => 'rp',
          post_logout_redirect_uri => 'https://rp.test/bye' ],
        [ 'no hint at all',
          post_logout_redirect_uri => 'https://rp.test/bye' ],
        [ 'a hint signed by another key',
          id_token_hint => forge(key => Crypt::JWS::Key->generate('ES256')),
          post_logout_redirect_uri => 'https://rp.test/bye' ],
        [ 'an access token as the hint',
          id_token_hint => forge(typ => 'at+jwt'),
          post_logout_redirect_uri => 'https://rp.test/bye' ],
        [ 'a hint from another issuer',
          id_token_hint => forge(iss => 'https://evil.test'),
          post_logout_redirect_uri => 'https://rp.test/bye' ],
        [ 'garbage as the hint',
          id_token_hint => 'not.a.jwt',
          post_logout_redirect_uri => 'https://rp.test/bye' ],
    );
    for my $case (@cases) {
        my ($name, %p) = @$case;
        @calls = ();
        my ($s, $h, $b) = logout(GET => %p);
        is $s, 200, "no redirect: $name";
        ok !$h->{location}, '... no Location';
        like $b, qr/You have been logged out/, '... but the user is logged out';
        ok !exists $calls[0]{redirect}, '... and the hook was told so';
    }

    @calls = ();
    logout(GET => id_token_hint => forge(key => Crypt::JWS::Key->generate('ES256')));
    ok !exists $calls[0]{subject}, 'a hint that does not verify names nobody';
}

# an expired hint is still a hint (section 2 asks the OP to accept one)
{
    always_yes();
    my ($s, $h) = logout(GET =>
        id_token_hint => forge(iat => time - 7200, exp => time - 3600),
        post_logout_redirect_uri => 'https://rp.test/bye');
    is $s, 302, 'an expired id_token_hint is accepted';
}

# ---- client_id ----------------------------------------------------------------

{
    always_yes(); @calls = ();
    my ($s, $h, $b) = logout(GET => id_token_hint => $IDT, client_id => 'other',
        post_logout_redirect_uri => 'https://other.test/bye');
    is $s, 400, 'a client_id the hint was not issued to is refused';
    like $b, qr/does not match/, '... saying why';
    is scalar @calls, 0, '... before the hook';

    ($s, undef, $b) = logout(GET => client_id => 'nobody');
    is $s, 400, 'an unknown client_id is refused';

    @calls = ();
    ($s) = logout(GET => client_id => 'rp');
    is $s, 200, 'a client_id alone is fine';
    is $calls[0]{client_id}, 'rp', '... and reaches the hook';
    ok !exists $calls[0]{subject}, '... naming no user';

    ($s, undef, $b) = POTest::hit($app, GET => '/oauth/logout?'
        . enc(id_token_hint => $IDT) . '&state=a&state=b');
    is $s, 400, 'a repeated parameter is refused';
}

# ---- hint_matches ---------------------------------------------------------------

{
    always_yes(); @calls = ();
    logout(GET => id_token_hint => $IDT);
    ok $calls[0]->hint_matches('alice'), 'hint_matches the hinted user';
    ok !$calls[0]->hint_matches('bob'), '... and not another';
    ok !$calls[0]->hint_matches(undef), '... nor nobody';

    @calls = ();
    logout(GET => id_token_hint => $PW_IDT);
    my $r = $calls[0];
    is $r->{subject}, b64url(hmac_sha256($SALT, "pw.test\0alice")),
        'a pairwise client\'s hint carries the pairwise subject';
    ok $r->hint_matches('alice'), 'hint_matches computes it for the user';
    ok !$r->hint_matches('bob'), '... and not for another';

    @calls = ();
    logout(GET => client_id => 'rp');
    ok !$calls[0]->hint_matches('alice'), 'no hint matches nobody';
}

# ---- what the hook returns -----------------------------------------------------

{
    local $mode = sub { $_[0]->html('<p>sure?</p>') };
    my ($s, $h, $b) = logout(GET => id_token_hint => $IDT,
        post_logout_redirect_uri => 'https://rp.test/bye');
    is $s, 200, 'a response from the hook is sent as it is';
    like $b, qr/sure\?/, '... the hook\'s page';
    ok !$h->{location}, '... and no redirect yet';

    local $mode = sub { 0 };
    ($s, $h, $b) = logout(GET => id_token_hint => $IDT,
        post_logout_redirect_uri => 'https://rp.test/bye');
    is $s, 200, 'false: not logged out';
    like $b, qr/have not been logged out/, '... says so';
    ok !$h->{location}, '... and does not redirect to the RP';

    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    local $mode = sub { die "session store down\n" };
    ($s) = logout(GET => id_token_hint => $IDT);
    is $s, 500, 'a dying hook is a 500';
    like "@w", qr/logout hook died: session store down/, '... and is warned';
}

# ---- the recommended hook, with a real session --------------------------------

{
    local $mode;
    my %jar;
    POTest::hit($app, GET => '/login-as/alice', cookies => \%jar);
    my ($s, $h) = logout(GET => id_token_hint => $IDT, cookies => \%jar,
        post_logout_redirect_uri => 'https://rp.test/bye', state => 'z');
    is $s, 302, 'the hint names the logged-in user: out at once';
    is $h->{location}, 'https://rp.test/bye?state=z', '... and back to the RP';
    my (undef, undef, $who) = POTest::hit($app, GET => '/whoami',
                                          cookies => \%jar);
    is $who, 'nobody', '... really logged out';

    POTest::hit($app, GET => '/login-as/bob', cookies => \%jar);
    ($s, $h, my $b) = logout(GET => id_token_hint => $IDT, cookies => \%jar,
        post_logout_redirect_uri => 'https://rp.test/bye');
    is $s, 200, 'a hint for someone else: the user is asked';
    like $b, qr/log out of the IdP too/, '... the confirmation page';
    (undef, undef, $who) = POTest::hit($app, GET => '/whoami',
                                       cookies => \%jar);
    is $who, 'bob', '... and nobody is logged out yet';

    ($s, $h) = POTest::hit($app, POST => '/oauth/logout?' . enc(
            id_token_hint => $IDT,
            post_logout_redirect_uri => 'https://rp.test/bye'),
        body => 'confirm=yes', cookies => \%jar,
        type => 'application/x-www-form-urlencoded');
    is $s, 302, 'the confirmation posts back and logs out';
    is $h->{location}, 'https://rp.test/bye', '... then redirects';
    (undef, undef, $who) = POTest::hit($app, GET => '/whoami',
                                       cookies => \%jar);
    is $who, 'nobody', '... really logged out';
}

# ---- discovery and mounting -----------------------------------------------------

{
    my (undef, undef, $b) =
        POTest::hit($app, GET => '/.well-known/openid-configuration');
    is jdec($b)->{end_session_endpoint}, "$ISS/oauth/logout",
        'end_session_endpoint is advertised';
}
{
    package NoLogoutApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    plugin 'OAuth2';
    oauth2_server '/oauth' => { issuer => $ISS, store => $store,
                                authenticate => sub { 'alice' } };
}
{
    my $plain = NoLogoutApp->to_app;
    my (undef, undef, $b) =
        POTest::hit($plain, GET => '/.well-known/openid-configuration');
    ok !exists jdec($b)->{end_session_endpoint},
        'without a logout hook no end_session_endpoint';
    my ($s) = POTest::hit($plain, GET => '/oauth/logout');
    is $s, 404, '... and no /logout';
}

# ---- csrf: the endpoint stays under it --------------------------------------------

{
    package CSRFLogoutApp;
    use Punk;
    use Punk::Plugin::OAuth2;
    session secret => 'k';
    csrf;
    plugin 'OAuth2';
    oauth2_server '/oauth' => { issuer => $ISS, store => $store, key => $KEY,
                                authenticate => sub { 'alice' },
                                logout => sub { 1 } };
}
{
    my $capp = CSRFLogoutApp->to_app;
    my ($s) = POTest::hit($capp, POST => '/oauth/logout',
        body => enc(id_token_hint => $IDT),
        type => 'application/x-www-form-urlencoded');
    is $s, 403, 'with csrf on, a POST to /logout needs the token';
    ($s) = POTest::hit($capp, GET => '/oauth/logout?' . enc(id_token_hint => $IDT));
    is $s, 200, '... a GET does not';
}

# ---- registration ------------------------------------------------------------------

{
    my $reg = sub {
        my ($s, undef, $b) = POTest::hit($app, POST => '/oauth/register',
            body => jenc($_[0]), type => 'application/json');
        return ($s, jdec($b));
    };
    my ($s, $r) = $reg->({ redirect_uris => ['https://dyn.test/cb'],
        post_logout_redirect_uris => ['https://dyn.test/bye'],
        scope => 'openid' });
    is $s, 201, 'registering post_logout_redirect_uris';
    is_deeply $r->{post_logout_redirect_uris}, ['https://dyn.test/bye'],
        '... answered back';
    is_deeply $store->client_get($r->{client_id})->{post_logout_redirect_uris},
        ['https://dyn.test/bye'], '... and stored';

    ($s, $r) = $reg->({ redirect_uris => ['https://dyn.test/cb'],
        post_logout_redirect_uris => ['http://dyn.test/bye'] });
    is $s, 400, 'plain http off loopback is refused';
    is $r->{error}, 'invalid_client_metadata', 'invalid_client_metadata';
    ($s) = $reg->({ redirect_uris => ['https://dyn.test/cb'],
        post_logout_redirect_uris => 'https://dyn.test/bye' });
    is $s, 400, 'a string instead of an array is refused';
    ($s) = $reg->({ redirect_uris => ['https://dyn.test/cb'],
        post_logout_redirect_uris => ['http://localhost:8080/bye'] });
    is $s, 201, 'http on loopback is fine';
}

# ---- the DBI store ----------------------------------------------------------------------

SKIP: {
    skip 'DBI and DBD::SQLite required', 3
        unless eval { require DBI; require DBD::SQLite; 1 };
    require Punk::OAuth2::Server::Store;
    my $dbfile = "/tmp/pox-logout-$$.db";
    unlink $dbfile;
    {   # a database from before the column
        my $dbh = DBI->connect("dbi:SQLite:dbname=$dbfile", '', '',
                               { RaiseError => 1 });
        $dbh->do('CREATE TABLE oauth2_clients (client_id TEXT PRIMARY KEY, '
               . 'secret_digest TEXT, name TEXT, redirect_uris TEXT, '
               . 'grant_types TEXT, scopes TEXT, auth_method TEXT, '
               . 'is_public INTEGER DEFAULT 0, created INTEGER, '
               . 'resources TEXT, subject_type TEXT, sector_identifier TEXT)');
        $dbh->disconnect;
    }
    my $dbs = Punk::OAuth2::Server::Store->new(dsn => "dbi:SQLite:dbname=$dbfile");
    $dbs->client_put({ client_id => 'rp', secret => 'sec', scopes => 'openid',
        redirect_uris => ['https://rp.test/cb'],
        post_logout_redirect_uris => ['https://rp.test/bye'] });
    is $dbs->client_get('rp')->{post_logout_redirect_uris},
        '["https://rp.test/bye"]', 'DBI store: migrated, stored as JSON';

    my $srv = Punk::OAuth2::Server->new(issuer => $ISS, store => $dbs,
        key => $KEY, authenticate => sub { 'alice' }, logout => sub { 1 });
    {
        package DBLogoutApp;
        use Punk;
        get '/oauth/logout' => sub { $srv->logout($_[0]) };
    }
    my $dapp = DBLogoutApp->to_app;
    my ($s, $h) = POTest::hit($dapp, GET => '/oauth/logout?' . enc(
        id_token_hint => $IDT, post_logout_redirect_uri => 'https://rp.test/bye'));
    is $s, 302, 'DBI store: the JSON column is matched';
    is $h->{location}, 'https://rp.test/bye', '... exactly';
    undef $dbs;
    unlink $dbfile;
}

done_testing();
