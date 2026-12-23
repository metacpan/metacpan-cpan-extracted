use Test::More;
use MIME::Base64               qw(encode_base64url);
use Lemonldap::NG::Common::JWT qw(hashToken);

BEGIN {
    require 't/test-psgi-lib.pm';
}

my $maintests = 73;

init(
    'Lemonldap::NG::Handler::Server',
    {
        oidcRPMetaDataOptions => {
            "rp-example" => {
                oidcRPMetaDataOptionsClientID => "example",
            },
            "rp-example2" => {
                oidcRPMetaDataOptionsClientID => "example2",
            },
        },
        vhostOptions => {
            'test1.example.com' => {
                vhostHttps           => 0,
                vhostPort            => 80,
                vhostMaintenance     => 0,
                vhostServiceTokenTTL => -1,
            },
            'test2.example.com' => {
                vhostHttps           => 0,
                vhostPort            => 80,
                vhostMaintenance     => 0,
                vhostServiceTokenTTL => -1,
            },
        },
        exportedHeaders => {
            'test1.example.com' => {
                'Auth-Token'         => '$_accessToken',
                'Auth-User'          => '$uid',
                'Auth-ClientID'      => '$_clientId',
                'Auth-ClientConfKey' => '$_clientConfKey',
                'Auth-Scope'         => '$_scope',
            },
            'test2.example.com' => {
                'Auth-User'          => '$uid',
                'Auth-ClientID'      => '$_clientId',
                'Auth-ClientConfKey' => '$_clientConfKey',
                'Auth-Scope'         => '$_scope',
            },
        },
        locationRules => {
            'test1.example.com' => {

                # Basic rules
                'default' => 'accept',
                '^/write' => '$_scope =~ /(?<!\S)write(?!\S)/',
                '^/read'  => '$_scope =~ /(?<!\S)read(?!\S)/',
            },
            'test2.example.com' => {

                # Restrict audience
                'default' => 'listMatch($_audiences, "test2.example.com")',
            },
        },
    }
);

# Ids of the OIDC sessions (kind OIDCI) presented as Bearer tokens
use constant {

    # Online access tokens, tied to the SSO session $sessionId
    ACCESS_TOKEN =>
      'f0fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
    ACCESS_TOKEN_NO_AUD =>
      'f1fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
    ACCESS_TOKEN_OTHER_AUD =>
      'f2fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
    ACCESS_TOKEN_TEST2_AUD =>
      'f3fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',

    # Offline access token and the offline refresh token it points to, which
    # holds the user attributes
    OFFLINE_ACCESS_TOKEN  => '999888777',
    OFFLINE_REFRESH_TOKEN => '000999000',

    # Never stored
    UNKNOWN_TOKEN =>
      'd0fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',

    # OIDC sessions that are not access tokens (#3886)
    AUTHORIZATION_CODE =>
      'c0de4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
    ONLINE_REFRESH_TOKEN =>
      'e0fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
    UNTYPED_SESSION =>
      'a1fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',

    # Access tokens whose offline session is an access token, or missing
    ACCESS_TOKEN_OFFLINE_NOT_REFRESH =>
      'a0fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
    ACCESS_TOKEN_OFFLINE_MISSING =>
      'a4fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
    MISSING_OFFLINE_SESSION => '777666555',

    # Sessions of JWT and JWE access tokens, which store their hash
    JWT_ACCESS_TOKEN_ID =>
      'a2fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
    JWE_ACCESS_TOKEN_ID =>
      'a3fd4e85000ce35d062f97f5b466fc00abc2fad0406e03e086605f929ec4a249',
};

# Store an OIDC session: online access token for rp-example2 by default. A
# key set to undef is removed
sub injectOIDCSession {
    my ( $id, $info ) = @_;
    my %data = (
        "user_session_id" => $sessionId,
        "_type"           => "access_token",
        "_utime"          => ( time - 72000 + 300 ),
        "rp"              => "rp-example2",
        "scope"           => "openid email read",
        %$info,
    );
    delete @data{ grep { !defined $data{$_} } keys %data };
    Lemonldap::NG::Common::Session->new( {
            hashStore            => $ENV{LLNG_HASHED_SESSION_STORE},
            storageModule        => 'Apache::Session::File',
            storageModuleOptions => { Directory => 't/sessions' },
            id                   => $id,
            force                => 1,
            kind                 => 'OIDCI',
            info                 => \%data,
        }
    );
}

injectOIDCSession( ACCESS_TOKEN,           {} );
injectOIDCSession( ACCESS_TOKEN_NO_AUD,    {} );
injectOIDCSession( ACCESS_TOKEN_OTHER_AUD, { aud => ["other.example.com"] } );
injectOIDCSession( ACCESS_TOKEN_TEST2_AUD, { aud => ["test2.example.com"] } );

injectOIDCSession(
    OFFLINE_ACCESS_TOKEN,
    {
        user_session_id    => undef,
        offline_session_id => OFFLINE_REFRESH_TOKEN,
        rp                 => "rp-example",
    }
);

injectOIDCSession(
    OFFLINE_REFRESH_TOKEN,
    {
        "user_session_id" => undef,
        "_type"           => "refresh_token",
        "_utime"          => time,
        "scope"           => "openid email",
        'groups'          => 'users; timelords',
        'uid'             => 'dwho',
        'cn'              => 'Doctor Who',
        'hGroups'         => {
            'users'     => {},
            'timelords' => {}
        },
        'ipAddr'              => '127.0.0.1',
        'mail'                => 'dwho@badwolf.org',
        'authenticationLevel' => 1,
    }
);

injectOIDCSession( AUTHORIZATION_CODE,   { _type => 'authorization_code' } );
injectOIDCSession( ONLINE_REFRESH_TOKEN, { _type => 'refresh_token' } );

# The portal always sets _type
injectOIDCSession( UNTYPED_SESSION, { _type => undef } );

injectOIDCSession(
    ACCESS_TOKEN_OFFLINE_NOT_REFRESH,
    {
        user_session_id    => undef,
        offline_session_id => OFFLINE_ACCESS_TOKEN,
    }
);
injectOIDCSession(
    ACCESS_TOKEN_OFFLINE_MISSING,
    {
        user_session_id    => undef,
        offline_session_id => MISSING_OFFLINE_SESSION,
    }
);

# JWT access token: only its hash is checked, not its signature
my $jwtPrefix =
    encode_base64url( '{"alg":"HS256","typ":"at+JWT"}', '' ) . '.'
  . encode_base64url( '{"sub":"dwho","jti":"' . JWT_ACCESS_TOKEN_ID . '"}', '' )
  . '.';
my $jwt    = $jwtPrefix . encode_base64url( 'signature', '' );
my $jwtBad = $jwtPrefix . encode_base64url( 'forged',    '' );
injectOIDCSession( JWT_ACCESS_TOKEN_ID,
    { sha256_hash => hashToken( $jwt, 256 ) } );

# Encrypted JWT access token (JWE, 5 parts): the jti is in its header, the
# hash covers the whole token
my $jwePrefix = encode_base64url(
    '{"alg":"RSA-OAEP","enc":"A256GCM","jti":"' . JWE_ACCESS_TOKEN_ID . '"}',
    '' )
  . '.key.iv.';
my $jwe    = $jwePrefix . 'ciphertext.tag';
my $jweBad = $jwePrefix . 'forged.tag';
injectOIDCSession( JWE_ACCESS_TOKEN_ID,
    { sha256_hash => hashToken( $jwe, 256 ) } );

# Request without Access Token
ok(
    $res = $client->_get(
        '/read', undef, 'test1.example.com', '', VHOSTTYPE => 'OAuth2',
    ),
    'Unauthenticated request to OAuth2 URL'
);

# Check headers
%h = @{ $res->[1] };
is( $res->[0],              401,      "Got correct HTTP code" );
is( $h{'WWW-Authenticate'}, 'Bearer', 'Got WWW-Authenticate: Bearer' );

# Request with invalid Access Token
ok(
    $res = $client->_get(
        '/read',             undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer 123',
    ),
    'Invalid access token'
);

# Check headers
%h = @{ $res->[1] };
like(
    $h{'WWW-Authenticate'},
    qr#Bearer.*error="invalid_token"#,
    'Got invalid token error'
);

# Request with valid Access Token
ok(
    $res = $client->_get(
        '/read',             undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . ACCESS_TOKEN,
    ),
    'Valid access token'
);

# Check headers
%h = @{ $res->[1] };
is( $res->[0],           200,          "Request accepted" );
is( $h{'Auth-User'},     'dwho',       'Header Auth-User is set to "dwho"' );
is( $h{'Auth-Token'},    ACCESS_TOKEN, 'Access Token correctly transmitted' );
is( $h{'Auth-ClientID'}, 'example2',   'Client ID correctly transmitted' );
is( $h{'Auth-ClientConfKey'},
    'rp-example2', 'Client confkey correctly transmitted' );
like( $h{'Auth-Scope'}, qr/\bemail\b/, 'Scope correctly transmitted' );

# Request with valid Access Token on unauthorized resource
ok(
    $res = $client->_get(
        '/write',            undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . ACCESS_TOKEN,
    ),
    'Valid access token'
);
is( $res->[0], 403, "Unauthorized because the write scope is not granted" );

# Request with JWT Access Token whose jti is ACCESS_TOKEN (no hash stored)
ok(
    $res = $client->_get(
        '/test',             undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION =>
'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwianRpIjoiZjBmZDRlODUwMDBjZTM1ZDA2MmY5N2Y1YjQ2NmZjMDBhYmMyZmFkMDQwNmUwM2UwODY2MDVmOTI5ZWM0YTI0OSJ9.h0RDBLo5Vy8lqbltEP2L496KOzJLhLCIRZZmEqcPuN8',
    ),
    'Valid JWT access token'
);

# Check headers
%h = @{ $res->[1] };
is( $res->[0], 200, "Request accepted" );
ok( $h{'Auth-User'} eq 'dwho', 'Header Auth-User is set to "dwho"' )
  or explain( \%h, 'Auth-User => "dwho"' );
is(
    $h{'Auth-Token'},
'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwianRpIjoiZjBmZDRlODUwMDBjZTM1ZDA2MmY5N2Y1YjQ2NmZjMDBhYmMyZmFkMDQwNmUwM2UwODY2MDVmOTI5ZWM0YTI0OSJ9.h0RDBLo5Vy8lqbltEP2L496KOzJLhLCIRZZmEqcPuN8',
    'Access Token correctly transmitted'
);

# Request with Access token from offline session
ok(
    $res = $client->_get(
        '/read',             undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . OFFLINE_ACCESS_TOKEN,
    ),
    'Valid access token'
);

# Check headers
%h = @{ $res->[1] };
is( $res->[0],       200,    "Request accepted" );
is( $h{'Auth-User'}, 'dwho', 'Header Auth-User is set to "dwho"' );
is( $h{'Auth-Token'}, OFFLINE_ACCESS_TOKEN,
    'Access Token correctly transmitted' );
is( $h{'Auth-ClientID'}, 'example', 'Client ID correctly transmitted' );
is( $h{'Auth-ClientConfKey'},
    'rp-example', 'Client confkey correctly transmitted' );
like( $h{'Auth-Scope'}, qr/\bemail\b/, 'Scope correctly transmitted' );

# Audience-protected, token without audience
ok(
    $res = $client->_get(
        '/',                 undef,
        'test2.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . ACCESS_TOKEN_NO_AUD,
    ),
    'Valid access token without audience'
);
%h = @{ $res->[1] };
is( $res->[0], 403, "Unauthorized because audience is missing" );

# Audience-protected, token with wrong audience
ok(
    $res = $client->_get(
        '/',                 undef,
        'test2.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . ACCESS_TOKEN_OTHER_AUD,
    ),
    'Valid access token with wrong audience'
);
%h = @{ $res->[1] };
is( $res->[0], 403, "Unauthorized because audience does not match" );

# Audience-protected, token with correct audience
ok(
    $res = $client->_get(
        '/',                 undef,
        'test2.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . ACCESS_TOKEN_TEST2_AUD,
    ),
    'Valid access token with correct audience'
);
%h = @{ $res->[1] };
is( $res->[0], 200, "Request accepted" );

# An unknown Bearer token is refused, even with a valid SSO cookie (#3954)
ok(
    $res = $client->_get(
        '/',                 undef,
        'test1.example.com', "lemonldap=$sessionId",
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . UNKNOWN_TOKEN,
    ),
    'Unknown access token with a valid SSO cookie'
);
%h = @{ $res->[1] };
is( $res->[0], 401, 'Unknown access token is refused despite the cookie' );
is(
    $h{'WWW-Authenticate'},
    'Bearer error="invalid_token"',
    'Unknown access token: invalid token error'
);

# Without Authorization header, the SSO cookie is still used
ok(
    $res = $client->_get(
        '/',                 undef,
        'test1.example.com', "lemonldap=$sessionId",
        VHOSTTYPE => 'OAuth2',
    ),
    'SSO cookie without access token'
);
%h = @{ $res->[1] };
is( $res->[0],       200,    'SSO cookie without access token is accepted' );
is( $h{'Auth-User'}, 'dwho', 'Header Auth-User is set to "dwho"' );

# Sessions that are not access tokens are refused (#3886)
foreach (
    [ AUTHORIZATION_CODE,   'Authorization code' ],
    [ ONLINE_REFRESH_TOKEN, 'Refresh token' ],
    [
        ACCESS_TOKEN_OFFLINE_NOT_REFRESH,
        'Access token tied to an offline session that is not a refresh token'
    ],
    [ $jwtBad,             'JWT that does not match the stored hash' ],
    [ JWT_ACCESS_TOKEN_ID, 'JTI of a JWT access token' ],
    [ $jweBad,             'JWE that does not match the stored hash' ],
    [
        ACCESS_TOKEN_OFFLINE_MISSING,
        'Access token whose offline session is missing'
    ],
  )
{
    my ( $token, $desc ) = @$_;
    ok(
        $res = $client->_get(
            '/read',             undef,
            'test1.example.com', '',
            VHOSTTYPE          => 'OAuth2',
            HTTP_AUTHORIZATION => "Bearer $token",
        ),
        "$desc used as Bearer"
    );
    %h = @{ $res->[1] };
    is( $res->[0], 401, "$desc is refused" );
    is(
        $h{'WWW-Authenticate'},
        'Bearer error="invalid_token"',
        'Got invalid token error'
    );
}

# Offline refresh token used as cookie is refused (#3886)
ok(
    $res = $client->_get(
        '/read',             undef,
        'test1.example.com', 'lemonldap=O-' . OFFLINE_REFRESH_TOKEN,
        VHOSTTYPE => 'OAuth2',
    ),
    'Offline refresh token used as cookie'
);
%h = @{ $res->[1] };
is( $res->[0], 401, 'Offline refresh token used as cookie is refused' );
is(
    $h{'WWW-Authenticate'},
    'Bearer error="invalid_token"',
    'Offline refresh token used as cookie: invalid token error'
);

# OIDC session without _type is refused
ok(
    $res = $client->_get(
        '/read',             undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . UNTYPED_SESSION,
    ),
    'OIDC session without _type'
);
%h = @{ $res->[1] };
is( $res->[0], 401, 'OIDC session without _type is refused' );
like( $h{'WWW-Authenticate'}, qr/invalid_token/, 'Error is invalid_token' );

# JWT access token matching the stored hash is accepted
ok(
    $res = $client->_get(
        '/read',             undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => "Bearer $jwt",
    ),
    'JWT access token matching the stored hash'
);
%h = @{ $res->[1] };
is( $res->[0],       200,    'JWT access token is accepted' );
is( $h{'Auth-User'}, 'dwho', 'Header Auth-User is set to "dwho"' );

# JWE access token matching the stored hash is accepted
ok(
    $res = $client->_get(
        '/read',             undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => "Bearer $jwe",
    ),
    'JWE access token matching the stored hash'
);
%h = @{ $res->[1] };
is( $res->[0],       200,    'JWE access token is accepted' );
is( $h{'Auth-User'}, 'dwho', 'Header Auth-User is set to "dwho"' );

Time::Fake->offset("+600s");
ok(
    $res = $client->_get(
        '/read',             undef,
        'test1.example.com', '',
        VHOSTTYPE          => 'OAuth2',
        HTTP_AUTHORIZATION => 'Bearer ' . OFFLINE_ACCESS_TOKEN,
    ),
    'Expired access token'
);
%h = @{ $res->[1] };
is( $res->[0], 401, "Access was rejected" );
is(
    $h{'WWW-Authenticate'},
    'Bearer error="invalid_token"',
    'Got correct error code'
);

count($maintests);
done_testing( count() );
clean();
