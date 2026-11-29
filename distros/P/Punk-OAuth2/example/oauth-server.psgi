#!/usr/bin/env perl
use strict;
use warnings;

# A complete, runnable OAuth2 / OIDC authorization server on Punk.
#
#   plackup -s Hyperman --port 5000 --workers 2 example/oauth-server.psgi
#                                              # http://localhost:5000
#
# It mounts the authorization server at /oauth, a tiny cookie-session
# login + consent flow, and a resource server at /api protected by a
# checker that validates the server's own tokens. A demo client is
# registered on boot. See example/README.md for a curl walkthrough.
#
# This is a demo: the login accepts any username and consent is
# auto-approved. Do not deploy it as-is.

package OAuthDemo;
use Punk;
use Punk::Plugin::OAuth2;
use Punk::OAuth2::Server;
use Punk::OAuth2::Server::Store;
use Punk::OAuth2::Checker;
use Crypt::JWS ();
use Crypt::JWS::Key ();

our $ISSUER = $ENV{OAUTH_DEMO_ISSUER} || 'http://localhost:5000';

# One ES256 signing key, shared by the server (to sign) and the resource
# server's checker (to verify) - so the demo needs no JWKS self-fetch and
# runs with a single worker.
our $KEY = Crypt::JWS::Key->generate('ES256');

# A file-backed store with one demo client registered at boot.
our $STORE = Punk::OAuth2::Server::Store->new(
    dsn => 'dbi:SQLite:dbname=' . ($ENV{OAUTH_DEMO_DB} || '/tmp/oauth-demo.db'),
);
$STORE->client_put({
    client_id     => 'demo-client',
    secret        => 'demo-secret',
    name          => 'Demo Client',
    redirect_uris => [ "$ISSUER/callback",
                       'urn:ietf:wg:oauth:2.0:oob' ],
    # where an RP-initiated logout may send the user afterwards
    post_logout_redirect_uris => [ "$ISSUER/" ],
    scopes        => 'openid profile read write',
});

# A device with no browser of its own - a TV, a CLI - signing in with the
# device authorization grant (RFC 8628). Public: a device cannot keep a
# secret.
$STORE->client_put({
    client_id   => 'demo-tv',
    name        => 'Demo TV',
    public      => 1,
    grant_types => 'urn:ietf:params:oauth:grant-type:device_code refresh_token',
    scopes      => 'openid profile read',
});

session secret => ($ENV{OAUTH_DEMO_SESSION_KEY} || 'demo-session-key'),
        expires => '1d';

plugin 'OAuth2';

# The authorization server.
oauth2_server '/oauth' => {
    issuer       => $ISSUER,
    store        => $STORE,
    key          => $KEY,
    authenticate => 'Auth#require_user',
    consent      => 'Auth#consent',
    userinfo     => 'Auth#userinfo',
    logout       => 'Auth#logout',
    # RFC 8628: /oauth/device_authorization and the /oauth/device page. The
    # user-code attempt limit is Punk's rate limiter, which needs Hyperman's
    # shared arena - so run this under Hyperman (plackup -s Hyperman), as
    # above.
    device       => 1,
};

# A resource server: /api/me returns the caller's identity, validated
# statelessly from the same signing key.
my $checker = Punk::OAuth2::Checker->jwt(
    issuer   => $ISSUER,
    audience => $ISSUER,
    key      => $KEY,
    algs     => ['ES256'],
);
my $api = under '/api' => Punk::OAuth2::Checker->guard($checker,
                                                       scopes => ['read']);
$api->get('/me' => sub {
    my ($c) = @_;
    my $claims = $c->stash->{auth}{oauth};
    return $c->json({
        subject   => $claims->{sub},
        client_id => $claims->{client_id},
        scope     => $claims->{scope},
        expires   => $claims->{exp},
    });
});

# A home page with the demo details.
get '/' => sub {
    my ($c) = @_;
    my $html = <<"HTML";
<!doctype html><meta charset=utf-8>
<title>Punk OAuth2 demo</title>
<style>body{font:15px/1.5 system-ui;margin:3rem auto;max-width:44rem}
code,pre{background:#f4f4f5;padding:.1em .3em;border-radius:4px}
pre{padding:1rem;overflow:auto}</style>
<h1>Punk OAuth2 authorization server</h1>
<p>Issuer: <code>$OAuthDemo::ISSUER</code></p>
<p>Registered client: <code>demo-client</code> /
   <code>demo-secret</code>, redirect
   <code>$OAuthDemo::ISSUER/callback</code>, scopes
   <code>openid profile read write</code>.</p>
<h2>Endpoints</h2>
<ul>
<li><a href="/.well-known/oauth-authorization-server">/.well-known/oauth-authorization-server</a>
    and <a href="/.well-known/openid-configuration">/.well-known/openid-configuration</a></li>
<li><a href="/oauth/jwks.json">/oauth/jwks.json</a></li>
<li><code>/oauth/authorize</code>, <code>/oauth/token</code>,
    <code>/oauth/revoke</code>, <code>/oauth/introspect</code>,
    <code>/oauth/userinfo</code>, <code>/oauth/logout</code>,
    <code>/oauth/device_authorization</code>, <code>/oauth/device</code></li>
<li><code>/api/me</code> (Bearer-protected, scope <code>read</code>)</li>
</ul>
<h2>Quick client-credentials demo</h2>
<pre>curl -s -u demo-client:demo-secret \\
  -d grant_type=client_credentials -d scope=read \\
  $OAuthDemo::ISSUER/oauth/token

curl -s -H "Authorization: Bearer \$TOKEN" $OAuthDemo::ISSUER/api/me</pre>
<p>See <code>example/README.md</code> for the full authorization-code +
PKCE walkthrough (browser login below).</p>
HTML
    return [200, ['Content-Type' => 'text/html; charset=utf-8',
                  'Content-Length' => length $html], [$html]];
};

# A trivial login page + handler for the browser authorization-code flow.
get '/login' => sub {
    my ($c) = @_;
    my $to = $c->req->query->{to} // '/';
    $to =~ s/"/&quot;/g;
    my $html = <<"HTML";
<!doctype html><meta charset=utf-8><title>Log in</title>
<style>body{font:15px/1.5 system-ui;margin:4rem auto;max-width:22rem}
input,button{font:inherit;padding:.4rem;width:100%;margin:.3rem 0}</style>
<h1>Demo login</h1>
<p>Any username works in this demo.</p>
<form method=post action=/login>
  <input name=username placeholder=username autofocus required>
  <input type=hidden name=to value="$to">
  <button>Log in</button>
</form>
HTML
    return [200, ['Content-Type' => 'text/html; charset=utf-8',
                  'Content-Length' => length $html], [$html]];
};

post '/login' => sub {
    my ($c) = @_;
    my $form = $c->req->form;
    my $user = $form->{username};
    return $c->redirect('/login') unless defined $user && length $user;
    $c->session->{user_id} = $user;
    # when this login happened: OpenID Connect's auth_time, which max_age
    # and prompt=login are checked against
    $c->session->{auth_time} = time;
    my $to = $form->{to};
    # only same-origin relative destinations
    $to = '/' unless defined $to && $to =~ m{\A/} && $to !~ m{\A//};
    return $c->redirect($to);
};

get '/logout' => sub {
    my ($c) = @_;
    $c->session_expire;
    return $c->redirect('/');
};

package OAuthDemo::Controller::Auth;

# The authorize hook: return the logged-in user, or bounce to /login
# preserving the original authorize request (a returned reference
# short-circuits the authorization-server flow).
#
# The user is returned with the time they logged in, and a login older than
# the request allows - $request->{auth_after}, set for max_age and for
# prompt=login - sends them to log in again. Under prompt=none the server
# turns that login redirect into a login_required error for the RP.
#
# A client may POST its authorization request, and then the parameters are
# in the body, not the URL. The login redirect can only carry a URL back, so
# the body's fields are folded into the return query - skipping any the
# query already has, since /authorize refuses a parameter sent twice.
sub require_user {
    my ($c, $request) = @_;
    my $session = $c->session;
    my $fresh = !defined $request->{auth_after}
             || ($session->{auth_time} // 0) >= $request->{auth_after};
    return Punk::OAuth2::Server->authenticated($session->{user_id},
                                               auth_time => $session->{auth_time})
        if $session->{user_id} && $fresh;
    my $req = $c->req;
    my $env = $req->env;
    my $qs  = $env->{QUERY_STRING} // '';
    if ($req->method eq 'POST') {
        my ($query, $form) = ($req->query, $req->form);
        my $esc = sub { (my $s = shift) =~
            s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge; $s };
        my @pairs;
        for my $k (sort keys %$form) {
            next if exists $query->{$k};
            my $v = $form->{$k};
            push @pairs, map { $esc->($k) . '=' . $esc->($_) }
                         ref $v eq 'ARRAY' ? @$v : $v;
        }
        $qs = join '&', grep { length } $qs, @pairs;
    }
    my $here = $env->{PATH_INFO} . (length $qs ? "?$qs" : '');
    $here =~ s/([^A-Za-z0-9\-._~\/?&=])/sprintf '%%%02X', ord $1/ge;
    return $c->redirect("/login?to=$here");
}

# Consent: auto-approve for the demo. A real app renders a page and
# returns a reference, or returns 0 to deny. It is asked whenever a client
# requests a scope the user has not approved for it; $granted lists what
# they approved before, so a page can show only what is new.
sub consent {
    my ($c, $client, $scopes, $granted) = @_;
    return 1;
}

# RP-initiated logout (/oauth/logout). Log the user out at once when the
# RP's id_token_hint names them; otherwise ask first, since without that a
# link anywhere could log them out. The question posts back to the same
# endpoint with the request's own parameters, so the redirect back to the RP
# still happens after a "yes".
sub logout {
    my ($c, $request) = @_;
    my $user = $c->session->{user_id};
    my $confirmed = $c->req->method eq 'POST'
                 && ($c->req->form->{confirm} // '') eq 'yes';
    if ($user && !$request->hint_matches($user) && !$confirmed) {
        my $params = $c->req->params;
        my $esc = sub { (my $s = shift // '') =~
            s/([&<>"'])/sprintf '&#%d;', ord $1/ge; $s };
        my $hidden = join '', map {
            sprintf '<input type=hidden name="%s" value="%s">',
                $esc->($_), $esc->($params->{$_})
        } grep { $_ ne 'confirm' && !ref $params->{$_} } sort keys %$params;
        my $name = $esc->($user);
        return $c->html(<<"HTML");
<!doctype html><meta charset=utf-8><title>Log out?</title>
<style>body{font:15px/1.5 system-ui;margin:4rem auto;max-width:22rem}
button{font:inherit;padding:.4rem;width:100%;margin:.3rem 0}</style>
<h1>Log out?</h1>
<p>You are logged in as <b>$name</b>. Log out of the demo IdP too?</p>
<form method=post action=/oauth/logout>$hidden
  <button name=confirm value=yes>Log out</button>
</form>
HTML
    }
    delete @{ $c->session }{qw(user_id auth_time)};
    return 1;
}

# OpenID Connect claims for /userinfo and the id_token. Called with the
# user id - at /token and /userinfo the request is the client's, not the
# user's browser, so there is no session to read. The demo has no user
# database, so the username is all there is to say. The server drops any
# standard claim whose scope was not granted (name needs `profile`).
sub userinfo {
    my ($c, $client, $user_id, $scopes) = @_;
    return { name => $user_id, preferred_username => $user_id };
}

package main;
OAuthDemo->to_app;
