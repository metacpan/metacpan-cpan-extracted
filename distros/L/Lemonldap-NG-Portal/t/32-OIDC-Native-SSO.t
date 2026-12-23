use warnings;
use Test::More;
use strict;
use IO::String;
use Lemonldap::NG::Common::FormEncode;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use JSON;
use Crypt::JWT;
use Crypt::PK::RSA;

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

# Initialization
my $op = LLNG::Manager::Test->new( {
        ini => {
            domain                          => 'idp.com',
            portal                          => 'http://auth.op.com',
            authentication                  => 'Demo',
            userDB                          => 'Same',
            issuerDBOpenIDConnectActivation => 1,
            issuerDBOpenIDConnectRule       => '$uid eq "french"',
            oidcRPMetaDataExportedVars      => {
                rp1 => {
                    email       => "mail",
                    family_name => "cn",
                    name        => "cn"
                },
                rp2 => {
                    email       => "mail",
                    family_name => "cn",
                    name        => "cn"
                },
                rp4 => {
                    email       => "mail",
                    family_name => "cn",
                    name        => "cn"
                },
            },
            oidcRPMetaDataScopeRules => {

                # The scope rules of the requesting RP apply
                rp4 => { email => '$uid ne "french"' },
            },
            oidcRPMetaDataOptions => {
                rp1 => {
                    oidcRPMetaDataOptionsDisplayName           => "RP1",
                    oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                    oidcRPMetaDataOptionsClientID              => "rpid1",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "RS256",
                    oidcRPMetaDataOptionsAccessTokenJWT        => 1,
                    oidcRPMetaDataOptionsClientSecret          => "rpid1",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRefreshToken          => 1,
                    oidcRPMetaDataOptionsAllowOffline          => 1,
                    oidcRPMetaDataOptionsAllowNativeSso        => 1,
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp1.com/',
                },
                rp2 => {
                    oidcRPMetaDataOptionsDisplayName           => "RP2",
                    oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                    oidcRPMetaDataOptionsClientID              => "rpid2",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "RS256",
                    oidcRPMetaDataOptionsAccessTokenJWT        => 1,
                    oidcRPMetaDataOptionsClientSecret          => "rpid2",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRefreshToken          => 1,
                    oidcRPMetaDataOptionsAllowOffline          => 1,
                    oidcRPMetaDataOptionsAllowNativeSso        => 1,
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp2.com/',
                },

                # The access rule of the requesting RP refuses the user
                rp3 => {
                    oidcRPMetaDataOptionsDisplayName           => "RP3",
                    oidcRPMetaDataOptionsClientID              => "rpid3",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "RS256",
                    oidcRPMetaDataOptionsAccessTokenJWT        => 1,
                    oidcRPMetaDataOptionsClientSecret          => "rpid3",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRefreshToken          => 1,
                    oidcRPMetaDataOptionsAllowOffline          => 1,
                    oidcRPMetaDataOptionsAllowNativeSso        => 1,
                    oidcRPMetaDataOptionsRule         => '$uid ne "french"',
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp3.com/',
                },
                rp4 => {
                    oidcRPMetaDataOptionsDisplayName           => "RP4",
                    oidcRPMetaDataOptionsClientID              => "rpid4",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "RS256",
                    oidcRPMetaDataOptionsAccessTokenJWT        => 1,
                    oidcRPMetaDataOptionsClientSecret          => "rpid4",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRefreshToken          => 1,
                    oidcRPMetaDataOptionsAllowOffline          => 1,
                    oidcRPMetaDataOptionsAllowNativeSso        => 1,
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp4.com/',
                },

                # Native SSO with an encrypted ID token (#3862)
                rp5 => {
                    oidcRPMetaDataOptionsDisplayName           => "RP5",
                    oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                    oidcRPMetaDataOptionsClientID              => "rpid5",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "RS256",
                    oidcRPMetaDataOptionsIdTokenEncKeyMgtAlg   => 'RSA-OAEP',
                    oidcRPMetaDataOptionsAccessTokenJWT        => 1,
                    oidcRPMetaDataOptionsClientSecret          => "rpid5",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRefreshToken          => 1,
                    oidcRPMetaDataOptionsAllowOffline          => 1,
                    oidcRPMetaDataOptionsAllowNativeSso        => 1,
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp5.com/',
                    oidcRPMetaDataOptionsJwks         => to_json( {
                            keys => [ {
                                    %{ Crypt::PK::RSA->new(
                                            \( oidc_key_op_public_sig() )
                                        )->export_key_jwk( 'public', 1 )
                                    },
                                    use => 'enc',
                                    alg => 'RSA-OAEP',
                                }
                            ]
                        }
                    ),
                },
                oauth => {
                    oidcRPMetaDataOptionsDisplayName  => "oauth",
                    oidcRPMetaDataOptionsClientID     => "oauth",
                    oidcRPMetaDataOptionsClientSecret => "service",
                    oidcRPMetaDataOptionsUserIDAttr   => "",
                }
            },
            oidcServicePrivateKeySig => oidc_key_op_private_sig,
            oidcServicePublicKeySig  => oidc_cert_op_public_sig,
        }
    }
);
my $res;

# Authenticate to LLNG
my $url   = "/";
my $query = "user=french&password=french";
ok(
    $res = $op->_post(
        "/",
        IO::String->new($query),
        accept => 'text/html',
        length => length($query),
    ),
    "Post authentication"
);
my $idpId = expectCookie($res);

# Get code for RP1
$query =
"response_type=code&scope=openid%20profile%20email%20device_sso&client_id=rpid1&state=af0ifjsldkj&redirect_uri=http%3A%2F%2Frp1.com%2F";
ok(
    $res = $op->_get(
        "/oauth2/authorize",
        query  => "$query",
        accept => 'text/html',
        cookie => "lemonldap=$idpId",
    ),
    "Get authorization code"
);

my ($code) = expectRedirection( $res, qr#http://rp1\.com/\?.*code=([^\&]*)# );

# Exchange code for AT
$query =
"grant_type=authorization_code&code=$code&redirect_uri=http%3A%2F%2Frp1.com%2F";

ok(
    $res = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'text/html',
        length => length($query),
        custom => {
            HTTP_AUTHORIZATION => "Basic " . encode_base64("rpid1:rpid1"),
        },
    ),
    "Post token"
);
my $json  = from_json( $res->[2]->[0] );
my $token = $json->{access_token};
ok( $token, 'Access token present' );
my $id_token = $json->{id_token};
ok( $id_token, 'ID token present' );
my $refresh_token = $json->{refresh_token};
ok( $refresh_token, 'Refresh token present' );
my $device_secret = $json->{device_secret};
ok( $device_secret, 'Device secret present' );
my $id_token_payload = id_token_payload($id_token);
ok( $id_token_payload->{ds_hash}, 'Found ds_hash in ID token' );

# Reset conf to make sure to make sure lazy loading works
$op->p->HANDLER->checkConf(1);

# Get userinfo
$res = $op->_post(
    "/oauth2/userinfo",
    IO::String->new(''),
    accept => 'application/json',
    length => 0,
    custom => {
        HTTP_AUTHORIZATION => "Bearer " . $token,
    },
);

$json = expectJSON($res);

# Try to get access_token from rp2 using device_secret

$query = build_urlencoded(
    grant_type => 'urn:ietf:params:oauth:grant-type:token-exchange',

    #redirect_uri => 'http://rp1.com/',
    audience           => $id_token_payload->{iss},
    subject_token      => $id_token,
    subject_token_type => 'urn:ietf:params:oauth:token-type:id_token',
    actor_token        => $device_secret,
    actor_token_type   => 'urn:x-oath:params:oauth:token-type:device-secret',
);
ok(
    $res = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'text/html',
        length => length($query),
        custom => {
            HTTP_AUTHORIZATION => "Basic " . encode_base64("rpid2:rpid2"),
        },
    ),
    "Post token"
);

$json = expectJSON($res);
ok( $json->{refresh_token}, 'Get refresh_token' );
ok( $json->{access_token},  'Get access_token' );
is(
    $json->{scope},
    'openid profile email device_sso',
    'Scope of the device_secret is kept'
);
expectOK($res);
my $rp2_refresh_token = $json->{refresh_token};

# Try this access_token
$res = $op->_post(
    "/oauth2/userinfo",
    IO::String->new(''),
    accept => 'application/json',
    length => 0,
    custom => {
        HTTP_AUTHORIZATION => "Bearer " . $json->{access_token},
    },
);

$json = expectJSON($res);
ok( (
              $json->{name} eq 'Frédéric Accents'
          and $json->{email} eq 'fa@badwolf.org'
    ),
    'Found attributes'
);

# RFC 8693 section 2.2.2: the grant type is supported, so a rejected request
# must not be answered with "unsupported_grant_type"
subtest "Token exchange error responses" => sub {
    my $auth = "Basic " . encode_base64("rpid2:rpid2");
    my %common = (
        grant_type         => 'urn:ietf:params:oauth:grant-type:token-exchange',
        audience           => $id_token_payload->{iss},
        subject_token      => $id_token,
        subject_token_type => 'urn:ietf:params:oauth:token-type:id_token',
        actor_token        => $device_secret,
        actor_token_type   => 'urn:x-oath:params:oauth:token-type:device-secret',
    );

    my @tests = (
        {
            name  => "Missing subject_token",
            error => "invalid_request",
            args  => { %common, subject_token => undef },
        },
        {
            name  => "Bad audience",
            error => "invalid_target",
            args  => { %common, audience => 'https://unknown.example.com/' },
        },

        # RFC 8693 section 2.1: "audience" may be repeated, every value must
        # be the issuer whatever its position
        {
            name  => "Repeated audience, issuer last",
            error => "invalid_target",
            args  => {
                %common,
                audience =>
                  [ 'https://unknown.example.com/', $id_token_payload->{iss} ]
            },
        },
        {
            name  => "Repeated audience, issuer first",
            error => "invalid_target",
            args  => {
                %common,
                audience =>
                  [ $id_token_payload->{iss}, 'https://unknown.example.com/' ]
            },
        },
        {
            name  => "Unknown actor_token",
            error => "invalid_grant",
            args  => { %common, actor_token => 'unknown_device_secret' },
        },
        {
            name  => "Unknown subject_token",
            error => "invalid_grant",
            args  => { %common, subject_token => 'unknown_id_token' },
        },
    );

    foreach my $test (@tests) {
        my $query = build_urlencoded(
            map { ( $_ => $test->{args}->{$_} ) }
              grep { defined $test->{args}->{$_} } keys %{ $test->{args} }
        );
        ok(
            $res = $op->_post(
                "/oauth2/token",
                IO::String->new($query),
                accept => 'application/json',
                length => length($query),
                custom => { HTTP_AUTHORIZATION => $auth },
            ),
            $test->{name}
        );
        expectReject( $res, 400, $test->{error} );
    }

    count(6);
};

# The OP can't decrypt an encrypted ID token given back as subject_token:
# ds_hash is replicated in the JWE header (#3862)
subtest "Native SSO with an encrypted ID token" => sub {
    my $code = codeAuthorize(
        $op, $idpId,
        {
            response_type => 'code',
            scope         => 'openid profile email device_sso',
            client_id     => 'rpid5',
            state         => 'af0ifjsldkj',
            redirect_uri  => 'http://rp5.com/',
        }
    );
    my $json =
      expectJSON( codeGrant( $op, 'rpid5', $code, 'http://rp5.com/' ) );
    my $id_token = $json->{id_token};
    my @parts    = split /\./, $id_token, -1;
    is( scalar(@parts), 5, 'ID token is encrypted' );
    my $header = id_token_header($id_token);
    ok( $header->{ds_hash}, 'ds_hash is replicated in the JWE header' );
    my $jws = Crypt::JWT::decode_jwt(
        token => $id_token,
        key   => \( oidc_key_op_private_sig() )
    );
    is( id_token_payload($jws)->{ds_hash},
        $header->{ds_hash}, 'JWE header ds_hash is the ID token one' );
    ok( $json->{device_secret}, 'Device secret present' );

    my $res = tokenExchange(
        $op, 'rpid2',
        audience           => $id_token_payload->{iss},
        subject_token      => $id_token,
        subject_token_type => 'urn:ietf:params:oauth:token-type:id_token',
        actor_token        => $json->{device_secret},
        actor_token_type => 'urn:x-oath:params:oauth:token-type:device-secret',
    );
    $json = expectJSON($res);
    ok( $json->{access_token}, 'Get access_token with an encrypted ID token' );
    is(
        expectJSON( getUserinfo( $op, $json->{access_token} ) )->{name},
        'Frédéric Accents',
        'Found attributes'
    );
};

# The access rule and the scope rules of the requesting RP apply
subtest "Requesting RP rules" => sub {
    my %common = (
        audience           => $id_token_payload->{iss},
        subject_token      => $id_token,
        subject_token_type => 'urn:ietf:params:oauth:token-type:id_token',
        actor_token        => $device_secret,
        actor_token_type => 'urn:x-oath:params:oauth:token-type:device-secret',
    );

    # Access rule of rp3 refuses the user
    my $res = tokenExchange( $op, 'rpid3', %common );
    expectReject( $res, 400, 'invalid_grant' );

    # Scope rule of rp4 removes "email"
    $res = tokenExchange( $op, 'rpid4', %common );
    my $json = expectJSON($res);
    ok( $json->{access_token}, 'Get access_token' );
    is(
        $json->{scope},
        'openid profile device_sso',
        'Scope rules of the requesting RP apply'
    );
    $json = expectJSON( getUserinfo( $op, $json->{access_token} ) );
    is( $json->{name}, 'Frédéric Accents', 'Found name' );
    ok( !$json->{email}, 'Email is not released' );

    # A requested scope is never extended beyond the device_secret one
    $res = tokenExchange( $op, 'rpid2', %common,
        scope => 'openid email offline_access admin' );
    $json = expectJSON($res);
    is( $json->{scope}, 'openid email', 'Requested scope is restricted' );
    my $payload = id_token_payload( $json->{access_token} );
    is( $payload->{scope}, 'openid email', 'Access token scope' );

    # No requested scope can be granted
    $res =
      tokenExchange( $op, 'rpid2', %common, scope => 'offline_access admin' );
    expectReject( $res, 400, 'invalid_scope' );
};

# Native SSO 1.0 section 4.3: the SSO session must still be valid, unless the
# device_secret was issued with offline access
subtest "SSO session" => sub {

    # Get a device_secret with offline access in another SSO session
    my $id2  = login( $op, 'french' );
    my $code = codeAuthorize(
        $op, $id2,
        {
            response_type => 'code',
            scope         => 'openid profile device_sso offline_access',
            client_id     => 'rpid1',
            state         => 'af0ifjsldkj',
            redirect_uri  => 'http://rp1.com/',
        }
    );
    my $json =
      expectJSON( codeGrant( $op, 'rpid1', $code, 'http://rp1.com/' ) );
    my $offline_id_token      = $json->{id_token};
    my $offline_device_secret = $json->{device_secret};
    ok( $offline_device_secret, 'Device secret present' );

    my %common = (
        audience           => $id_token_payload->{iss},
        subject_token_type => 'urn:ietf:params:oauth:token-type:id_token',
        actor_token_type => 'urn:x-oath:params:oauth:token-type:device-secret',
    );

    $op->logout($idpId);
    $op->logout($id2);

    my $res = tokenExchange(
        $op, 'rpid2', %common,
        subject_token => $id_token,
        actor_token   => $device_secret,
    );
    expectReject( $res, 400, 'invalid_grant' );

    # The refresh token got with this device_secret is tied to the SSO session
    $res = refreshGrant( $op, 'rpid2', $rp2_refresh_token );
    expectReject( $res, 400, 'invalid_grant' );

    $res = tokenExchange(
        $op, 'rpid2', %common,
        subject_token => $offline_id_token,
        actor_token   => $offline_device_secret,
    );
    $json = expectJSON($res);
    ok( $json->{access_token}, 'Offline device_secret is still valid' );
    is( $json->{scope}, 'openid profile device_sso', 'Scope' );
};

clean_sessions();
done_testing();
