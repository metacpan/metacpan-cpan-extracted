# Punk::OAuth2 example: a working authorization server

`oauth-server.psgi` is a complete, runnable OAuth2 / OIDC authorization
server built on Punk. It mounts:

- the authorization server at `/oauth`
  (`/authorize`, `/token`, `/revoke`, `/introspect`, `/jwks.json`,
  `/userinfo`),
- the RFC 8414 metadata at `/.well-known/oauth-authorization-server`
  and `/.well-known/openid-configuration`,
- a tiny cookie-session login and auto-approving consent,
- a Bearer-protected resource at `/api/me` (scope `read`), guarded by a
  checker that validates the server's own tokens.

A demo client is registered on boot: `demo-client` / `demo-secret`,
redirect `http://localhost:5000/callback`, scopes
`openid profile read write`.

This is a demonstration: the login accepts any username and consent is
auto-approved. Do not deploy it as-is.

## Run it

    plackup -s Hyperman --port 5000 --workers 2 example/oauth-server.psgi

Add `-Iblib/lib -Iblib/arch` after `plackup` to run it against a freshly
built but uninstalled tree. Hyperman matters: it provides the shared arena
Punk's rate limiter uses, which the device grant's code-entry page needs.

Then open <http://localhost:5000/> for the overview page, or drive it
with curl below.

## Client-credentials grant (simplest)

    TOKEN=$(curl -s -u demo-client:demo-secret \
      -d grant_type=client_credentials -d scope=read \
      http://localhost:5000/oauth/token \
      | perl -MFile::Raw::JSON=file_json_decode -0777 \
             -ne 'print file_json_decode($_)->{access_token}')

    curl -s -H "Authorization: Bearer $TOKEN" http://localhost:5000/api/me
    # {"subject":"demo-client","client_id":"demo-client","scope":"read",...}

## Introspection and revocation

    curl -s -u demo-client:demo-secret -d token=$TOKEN \
      http://localhost:5000/oauth/introspect
    # {"active":true,"client_id":"demo-client",...}

    curl -s -u demo-client:demo-secret -d token=$REFRESH \
      http://localhost:5000/oauth/revoke        # always 200

## Authorization-code + PKCE (the browser flow)

1. Build a PKCE verifier and challenge:

        VERIFIER=$(perl -MCrypt::JWS=b64url,random_bytes -e 'print b64url(random_bytes(32))')
        CHALLENGE=$(perl -MCrypt::JWS=b64url,sha256 -e 'print b64url(sha256(shift))' "$VERIFIER")

2. Open the authorize URL in a browser (you will be asked to log in -
   any username works):

        http://localhost:5000/oauth/authorize?response_type=code
          &client_id=demo-client
          &redirect_uri=http://localhost:5000/callback
          &scope=read&state=demo
          &code_challenge=$CHALLENGE&code_challenge_method=S256

   After login you are redirected to
   `http://localhost:5000/callback?code=...&state=demo&iss=...`.
   Copy the `code`.

3. Exchange the code for tokens:

        curl -s -u demo-client:demo-secret \
          -d grant_type=authorization_code -d code=$CODE \
          --data-urlencode redirect_uri=http://localhost:5000/callback \
          -d code_verifier=$VERIFIER \
          http://localhost:5000/oauth/token

   The `access_token` is an ES256 JWT (RFC 9068 `at+jwt`); `/api/me`
   accepts it, and the `subject` is the username you logged in as.

## OpenID Connect

Ask for `scope=openid profile read` in step 2 (and pass a `nonce`), and the
token response in step 3 also carries an `id_token`: an ES256 JWT whose
`aud` is `demo-client`, with your `nonce`, and `name` and
`preferred_username` from the demo's `userinfo` hook. The access token from
that exchange reads the same claims back:

    curl -s -H "Authorization: Bearer $ACCESS_TOKEN" \
      http://localhost:5000/oauth/userinfo
    # {"sub":"alice","name":"alice","preferred_username":"alice"}

The demo's `authenticate` hook reports when you logged in, so `max_age`
and `prompt=login` work (the id_token then carries `auth_time`), and
`prompt=none` without a login answers the client with
`error=login_required` instead of showing the login page.

An RP logs the user out of the IdP too by sending them to the
`end_session_endpoint` with the id_token it was given:

    http://localhost:5000/oauth/logout?id_token_hint=$ID_TOKEN
      &post_logout_redirect_uri=http://localhost:5000/&state=bye

A hint naming the logged-in user logs them out at once and sends them back
to `http://localhost:5000/?state=bye` (the demo client's registered
`post_logout_redirect_uris`); without one, the demo asks first.

The authorization request can also be sent as a form POST, which is what
an RP does when it is too long for a URL:

    curl -s -i -X POST http://localhost:5000/oauth/authorize \
      -d response_type=code -d client_id=demo-client ...

## Device authorization (RFC 8628)

For a device with no browser - a TV, a CLI. A public demo client, `demo-tv`,
is registered for it. The device asks for a code:

    curl -s -d client_id=demo-tv -d scope='openid read' \
      http://localhost:5000/oauth/device_authorization
    # {"device_code":"...","user_code":"BCDF-GHJK",
    #  "verification_uri":"http://localhost:5000/oauth/device", ...}

The user opens `verification_uri` in a browser, logs in, enters the
`user_code`, checks it against the one the device shows, and allows it.
Meanwhile the device polls, no faster than `interval`:

    curl -s -d grant_type=urn:ietf:params:oauth:grant-type:device_code \
      -d client_id=demo-tv -d device_code=$DEVICE_CODE \
      http://localhost:5000/oauth/token
    # {"error":"authorization_pending"}  ... then the tokens

Entering codes is limited to 5 attempts per 10 minutes per address and per
user, counted by Punk's rate limiter - which needs Hyperman's shared arena.
Under any other server (plackup's default, Starman) the page refuses to
look codes up rather than allow unlimited guessing.

## Metadata and keys

    curl -s http://localhost:5000/.well-known/oauth-authorization-server
    curl -s http://localhost:5000/.well-known/openid-configuration
    curl -s http://localhost:5000/oauth/jwks.json

## Registering more clients

The store is a SQLite file (`/tmp/oauth-demo.db` by default, set
`OAUTH_DEMO_DB`). Register a client from Perl:

    use Punk::OAuth2::Server::Store;
    my $store = Punk::OAuth2::Server::Store->new(
        dsn => 'dbi:SQLite:dbname=/tmp/oauth-demo.db');
    $store->client_put({
        client_id     => 'my-app',
        secret        => 'my-secret',        # stored as a SHA-256 digest
        redirect_uris => ['https://my-app/callback'],
        scopes        => 'read write',
    });

## Environment

- `OAUTH_DEMO_ISSUER` - the issuer URL (default `http://localhost:5000`)
- `OAUTH_DEMO_DB` - the SQLite path (default `/tmp/oauth-demo.db`)
- `OAUTH_DEMO_SESSION_KEY` - the session signing key
