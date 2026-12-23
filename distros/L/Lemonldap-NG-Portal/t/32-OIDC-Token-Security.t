use warnings;
use Test::More;
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use JSON;
use Crypt::JWT qw(encode_jwt);

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

use_ok('Lemonldap::NG::Portal::Lib::OpenIDConnect');

my $debug = 'error';

sub Lemonldap::NG::Portal::Auth::Demo::authnLevel {
    return 3;
}

# Initialization
my $op = LLNG::Manager::Test->new( {
        ini => {
            logLevel                        => $debug,
            domain                          => 'idp.com',
            portal                          => 'http://auth.op.com/',
            authentication                  => 'Demo',
            userDB                          => 'Same',
            issuerDBOpenIDConnectActivation => 1,
            defaultAuthnLevel               => 3,
            oidcRPMetaDataExportedVars      => {
                rp => {
                    email       => "mail",
                    family_name => "cn",
                    name        => "cn"
                },
                rp2 => {
                    email       => "mail",
                    family_name => "cn",
                    name        => "cn"
                }
            },
            oidcServiceAllowHybridFlow            => 1,
            oidcServiceAllowImplicitFlow          => 1,
            oidcServiceAllowAuthorizationCodeFlow => 1,
            oidcRPMetaDataOptions                 => {
                rp => {
                    oidcRPMetaDataOptionsDisplayName           => "RP",
                    oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                    oidcRPMetaDataOptionsClientID              => "rpid",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "HS512",
                    oidcRPMetaDataOptionsClientSecret          => "rpsecret",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp.com/',
                    oidcRPMetaDataOptionsAuthnLevel   => 2,
                },
                rp2 => {
                    oidcRPMetaDataOptionsDisplayName           => "RP2",
                    oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                    oidcRPMetaDataOptionsClientID              => "rp2id",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "HS512",
                    oidcRPMetaDataOptionsClientSecret          => "rp2secret",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRule         => '$uid eq "dwho"',
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp2.com/',
                },
                rp3 => {
                    oidcRPMetaDataOptionsDisplayName           => "RP3",
                    oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                    oidcRPMetaDataOptionsClientID              => "rp3id",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "HS512",
                    oidcRPMetaDataOptionsClientSecret          => "rp3secret",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp3.com/',
                    oidcRPMetaDataOptionsAuthnLevel   =>
                      '$uid eq "french" ? 9 : 1',
                },
                rp_denied => {
                    oidcRPMetaDataOptionsDisplayName           => "RP",
                    oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                    oidcRPMetaDataOptionsClientID              => "rpdeniedid",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "HS512",
                    oidcRPMetaDataOptionsClientSecret          => "rpsecret",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRedirectUris => 'http://rpdenied.com/',
                    oidcRPMetaDataOptionsAuthnLevel   => 9,
                },
            },
            oidcOPMetaDataOptions           => {},
            oidcOPMetaDataJSON              => {},
            oidcOPMetaDataJWKS              => {},
            oidcServiceMetaDataAuthnContext => {
                'loa-1' => 1,
                'loa-2' => 2,
                'loa-3' => 3,
                'loa-4' => 4,
                'loa-5' => 5,
            },
            oidcServicePrivateKeySig => oidc_key_op_private_sig,
            oidcServicePublicKeySig  => oidc_cert_op_public_sig,
        }
    }
);
my ( $res, $code, $token );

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
count(1);
my $idpId = expectCookie($res);

subtest "Try to increase the required authn level with acr_values" => sub {
    $res = authorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rpid",
            redirect_uri  => "http://rp.com/",
        }
    );
    ok( expectRedirection( $res, qr#http://.*code=([^\&]*)# ),
        "Access was allowed" );

    $res = authorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rpid",
            acr_values    => "unknown loa-3 loa-4",
            redirect_uri  => "http://rp.com/",
        }
    );
    ok( expectRedirection( $res, qr#http://.*code=([^\&]*)# ),
        "Access was allowed" );

    $res = authorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rpid",
            acr_values    => "unknown loa-4 loa-3",
            redirect_uri  => "http://rp.com/",
        }
    );
    expectForm( $res, undef, '/upgradesession' );
};

subtest "acr_values correctly sets target AuthnLevel" => sub {
    $res = authorize(
        $op, undef,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rpid",
            redirect_uri  => "http://rp.com/",
        }
    );
    is( expectPdata($res)->{targetAuthnLevel},
        2, "No LOA, correct target Authnlevel" );

    $res = authorize(
        $op, undef,
        {
            response_type => "code",
            scope         => "openid",
            acr_values    => "unknown loa-4 loa-3",
            client_id     => "rpid",
            redirect_uri  => "http://rp.com/",
        }
    );
    is( expectPdata($res)->{targetAuthnLevel},
        4, "LOA specified, correct target Authnlevel" );

};

subtest "claims parameter sets the required authn level" => sub {
    my $claims = sub {
        to_json( { id_token => { acr => { essential => JSON::true, @_ } } } );
    };
    my $voluntaryClaims = sub {
        to_json( { id_token => { acr => {@_} } } );
    };
    my $params = sub {
        return {
            response_type => "code",
            scope         => "openid",
            client_id     => "rpid",
            redirect_uri  => "http://rp.com/",
            @_
        };
    };

    $res = authorize( $op, undef,
        $params->( claims => $claims->( values => [ "unknown", "loa-4" ] ) ) );
    is( expectPdata($res)->{targetAuthnLevel},
        4, "acr values: correct target Authnlevel" );

    $res = authorize( $op, undef,
        $params->( claims => $claims->( value => "loa-5" ) ) );
    is( expectPdata($res)->{targetAuthnLevel},
        5, "acr value: correct target Authnlevel" );

    $res = authorize(
        $op, undef,
        $params->(
            acr_values => "loa-3",
            claims     => $claims->( values => ["loa-4"] )
        )
    );
    is( expectPdata($res)->{targetAuthnLevel},
        4, "Highest level of acr_values and claims is used" );

    $res = authorize( $op, undef, $params->( claims => '{"id_token":' ) );
    is( expectPdata($res)->{targetAuthnLevel},
        2, "Malformed claims are ignored" );

    $res = authorize( $op, $idpId,
        $params->( claims => $claims->( values => [ "loa-3", "loa-4" ] ) ) );
    ok( expectRedirection( $res, qr#http://.*code=([^\&]*)# ),
        "Access was allowed" );

    $res = authorize( $op, $idpId,
        $params->( claims => $claims->( values => [ "loa-4", "loa-3" ] ) ) );
    expectForm( $res, undef, '/upgradesession' );

    # OIDC Core 5.5.1.1: an essential acr claim that cannot be met fails
    $res = authorize(
        $op, $idpId,
        $params->(
            state  => "af0ifjsldkj",
            claims => $claims->( values => [ "unknown1", "unknown2" ] )
        )
    );
    my ($query) = expectRedirection( $res, qr#^http://rp\.com/\?(.*)$# );
    my %query = URI->new("?$query")->query_form;
    is(
        $query{error},
        "unmet_authentication_requirements",
        "Unknown essential acr values are rejected"
    );
    is( $query{state}, "af0ifjsldkj", "state is sent back" );
    ok( !$query{code}, "no code issued" );

    $res = authorize( $op, undef,
        $params->( claims => $voluntaryClaims->( values => ["unknown"] ) ) );
    is( expectPdata($res)->{targetAuthnLevel},
        2, "Unknown voluntary acr values are ignored" );

    $res =
      authorize( $op, undef, $params->( claims => $claims->( values => [] ) ) );
    is( expectPdata($res)->{targetAuthnLevel},
        2, "Essential acr claim without values is satisfied by any level" );
};

subtest "Try to lower the required authn level with acr_values" => sub {
    $res = authorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rpdeniedid",
            redirect_uri  => "http://rpdenied.com/",
        }
    );
    expectForm( $res, undef, '/upgradesession' );

    $res = authorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rpdeniedid",
            acr_values    => "loa-1",
            redirect_uri  => "http://rpdenied.com/",
        }
    );
    expectForm( $res, undef, '/upgradesession' );
};

subtest "Try to get code for RP1 with invalide scope name" => sub {
    $query =
"response_type=code&scope=openid%20profile%20email%22&client_id=rpid&state=af0ifjsldkj&redirect_uri=http%3A%2F%2Frp.com%2F";
    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            query  => "$query",
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "Get authorization code for rp1"
    );
    count(1);

    # Client and redirect_uri are valid: the error is sent back to the RP
    my ($error) =
      expectRedirection( $res, qr#http://rp\.com/\?.*error=([^\&]*)# );
    is( $error, "invalid_scope", "Invalid scope error sent to the RP" );
};

subtest "Use code on different RP" => sub {
    #
    # Get code for RP1
    $query =
"response_type=code&scope=openid%20profile%20email&client_id=rpid&state=af0ifjsldkj&redirect_uri=http%3A%2F%2Frp.com%2F";
    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            query  => "$query",
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "Get authorization code for rp1"
    );
    count(1);

    ($code) = expectRedirection( $res, qr#http://rp\.com/.*code=([^\&]*)# );

    # Play code on RP2
    $query = buildForm( {
            grant_type   => 'authorization_code',
            code         => $code,
            redirect_uri => 'http://rp2.com/',
        }
    );

    ok(
        $res = $op->_post(
            "/oauth2/token",
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
            custom => {
                HTTP_AUTHORIZATION => "Basic "
                  . encode_base64("rp2id:rp2secret"),
            },
        ),
        "Post token on wrong RP"
    );
    count(1);

    # Expect an invalid request
    expectReject( $res, 400, "invalid_grant" );

    is( getHeader( $res, "Access-Control-Allow-Origin" ),
        "*", "CORS header present on Token error response" );
    count(1);
};

subtest "Test authentication failures in token grant" => sub {

    # Get new code for RP1
    $query =
"response_type=code&scope=openid%20profile%20email&client_id=rpid&state=af0ifjsldkj&redirect_uri=http%3A%2F%2Frp.com%2F";
    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            query  => "$query",
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "Get authorization code again"
    );
    count(1);

    ($code) = expectRedirection( $res, qr#http://rp\.com/.*code=([^\&]*)# );

    # Play code on RP1
    $query = buildForm( {
            grant_type   => 'authorization_code',
            code         => $code,
            redirect_uri => 'http://rp.com/',
        }
    );

    # Bad auth (header)
    ok(
        $res = $op->_post(
            "/oauth2/token",
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
            custom => {
                HTTP_AUTHORIZATION => "Basic " . encode_base64("rpid:invalid"),
            },
        ),
        "Post auth code on correct RP"
    );
    count(1);
    expectReject( $res, 401, "invalid_client" );
    is( getHeader( $res, "WWW-Authenticate" ), q{Basic realm="LemonLDAP::NG"} );
    count(1);

    # Bad auth (header)
    ok(
        $res = $op->_post(
            "/oauth2/token",
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
            custom => {
                HTTP_AUTHORIZATION => "Basic " . encode_base64("rpid:"),
            },
        ),
        "Post auth code on correct RP"
    );
    count(1);
    expectReject( $res, 401, "invalid_client" );
    is( getHeader( $res, "WWW-Authenticate" ), q{Basic realm="LemonLDAP::NG"} );
    count(1);

    # Bad auth (form) - invalid client secret
    $query = buildForm( {
            grant_type    => 'authorization_code',
            code          => $code,
            redirect_uri  => 'http://rp.com/',
            client_id     => 'rpid',
            client_secret => 'rpsecre',
        }
    );

    ok(
        $res = $op->_post(
            "/oauth2/token",
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
        ),
        "Post auth code on correct RP"
    );
    count(1);
    expectReject( $res, 400, "invalid_client" );
    is( getHeader( $res, "WWW-Authenticate" ), undef );
    count(1);

    subtest "Bad auth (form) - missing client secret" => sub {
        ok(
            $res = $op->_post(
                "/oauth2/token",
                {
                    grant_type   => 'authorization_code',
                    code         => $code,
                    redirect_uri => 'http://rp.com/',
                    client_id    => 'rpid',
                },
                accept => 'text/html',
            ),
            "Post auth code on correct RP"
        );
        count(1);
        expectReject( $res, 400, "invalid_client" );
        is( getHeader( $res, "WWW-Authenticate" ), undef );
        count(1);
    };

    # Correct parameters
    $query = buildForm( {
            grant_type    => 'authorization_code',
            code          => $code,
            redirect_uri  => 'http://rp.com/',
            client_id     => 'rpid',
            client_secret => 'rpsecret',
        }
    );

    # Authenticated client with two methods at once (#2474)
    ok(
        $res = $op->_post(
            "/oauth2/token",
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
            custom => {
                HTTP_AUTHORIZATION => "Basic " . encode_base64("rpid:rpsecret"),
            },
        ),
        "Post auth code on correct RP"
    );
    count(1);

    # RFC 6749 section 5.2: using several client authentication methods is a
    # malformed request, not a client authentication failure
    expectReject( $res, 400, "invalid_request" );
    is( getHeader( $res, "WWW-Authenticate" ), undef );
    count(1);

    # Try to supply client_secret as GET parameter
    ok(
        $res = $op->_get(
            "/oauth2/token",
            query  => $query,
            accept => 'text/html',
        ),
        "Use GET on token endpoint"
    );
    count(1);

    # RFC 6749 section 3.2: the token endpoint must be used with POST
    expectReject( $res, 400, "invalid_request" );

    ok(
        $res = $op->_post(
            "/oauth2/token",
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
        ),
        "Post auth code on correct RP"
    );
    count(1);

    is( getHeader( $res, "Access-Control-Allow-Origin" ),
        "*", "CORS header present on Token response" );
    count(1);

    $res = expectJSON($res);
    ok( $token = $res->{access_token}, 'Access token present' );
    count(1);

    ok(
        $res = $op->_post(
            "/oauth2/userinfo",
            IO::String->new(""),
            accept => 'text/html',
            length => 0,
            custom => {
                HTTP_AUTHORIZATION => "Bearer " . $token,
            },
        ),
        "post to userinfo",
    );
    count(1);
    ok( $res->[0] == 200, "Userinfo successful" );
    count(1);

    is( getHeader( $res, "Access-Control-Allow-Origin" ),
        "*", "CORS header present on userinfo response" );
    count(1);

};

subtest "Use expired access token" => sub {
    Time::Fake->offset("+2h");
    ok(
        $res = $op->_post(
            "/oauth2/userinfo",
            IO::String->new(""),
            accept => 'text/html',
            length => 0,
            custom => {
                HTTP_AUTHORIZATION => "Bearer " . $token,
            },
        ),
        "post to userinfo with expired access token"
    );
    count(1);
    ok( $res->[0] == 401, "Access denied with expired token" );
    count(1);

    is( getHeader( $res, "Access-Control-Allow-Origin" ),
        "*", "CORS header present on userinfo error response" );
    count(1);
};

subtest "Check AuthenticationLevel requirement" => sub {

    # Switch to authnLevel = 1

    local *Lemonldap::NG::Portal::Auth::Demo::authnLevel = sub {
        return 1;
    };
    my $idpId = $op->login("french");

    # static required authnlevel
    $res = authorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rpid",
            redirect_uri  => "http://rp.com/",
        }
    );
    expectForm( $res, undef, '/upgradesession' );
    is( expectPdata($res)->{targetAuthnLevel}, 2, "Expected authnLevel" );

    # As french, required authenlevel is 9
    $res = authorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rp3id",
            redirect_uri  => "http://rp3.com/",
        }
    );
    expectForm( $res, undef, '/upgradesession' );
    is( expectPdata($res)->{targetAuthnLevel}, 9, "Expected authnLevel" );

    # As dwho, access is allowed
    my $idpId2 = $op->login("dwho");
    $res = authorize(
        $op, $idpId2,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rp3id",
            redirect_uri  => "http://rp3.com/",
        }
    );
    ok( expectRedirection( $res, qr#http://.*code=([^\&]*)# ),
        "Access was allowed" );

    # default authnLevel
    $res = authorize(
        $op, $idpId2,
        {
            response_type => "code",
            scope         => "openid",
            client_id     => "rp2id",
            redirect_uri  => "http://rp2.com/",
        }
    );
    expectForm( $res, undef, '/upgradesession' );
    is( expectPdata($res)->{targetAuthnLevel}, 3, "Expected authnLevel" );

};

subtest "RFC 6749 error responses on token endpoint" => sub {
    my $auth = "Basic " . encode_base64("rpid:rpsecret");

    # A required parameter is missing
    $query = 'refresh_token=xxx';
    $res   = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
        custom => { HTTP_AUTHORIZATION => $auth },
    );
    expectReject( $res, 400, "invalid_request" );

    # The grant type is not supported
    $query = 'grant_type=unknown';
    $res   = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
        custom => { HTTP_AUTHORIZATION => $auth },
    );
    expectReject( $res, 400, "unsupported_grant_type" );

    # Token exchange without any plugin to handle it
    $query =
        'grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Atoken-exchange'
      . '&subject_token=xxx';
    $res = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
        custom => { HTTP_AUTHORIZATION => $auth },
    );
    expectReject( $res, 400, "unsupported_grant_type" );

    # The token endpoint must be used with POST
    $res = $op->_get(
        "/oauth2/token",
        query  => 'grant_type=refresh_token&refresh_token=xxx',
        accept => 'application/json',
        custom => { HTTP_AUTHORIZATION => $auth },
    );
    expectReject( $res, 400, "invalid_request" );

    # Using several client authentication methods is a malformed request
    $query = buildForm( {
            grant_type    => 'refresh_token',
            refresh_token => 'xxx',
            client_id     => 'rpid',
            client_secret => 'rpsecret',
        }
    );
    $res = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
        custom => { HTTP_AUTHORIZATION => $auth },
    );
    expectReject( $res, 400, "invalid_request" );
    is( getHeader( $res, "WWW-Authenticate" ), undef );
    count(1);

    # Wrong client secret sent in the request body: HTTP 400 without
    # WWW-Authenticate, as no Authorization header was used
    $query = buildForm( {
            grant_type    => 'refresh_token',
            refresh_token => 'xxx',
            client_id     => 'rpid',
            client_secret => 'bad',
        }
    );
    $res = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
    );
    expectReject( $res, 400, "invalid_client" );
    is( getHeader( $res, "WWW-Authenticate" ), undef );
    count(1);

    # A repeated parameter is a malformed request
    $query = 'grant_type=refresh_token&refresh_token=xxx&refresh_token=yyy';
    $res   = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
        custom => { HTTP_AUTHORIZATION => $auth },
    );
    expectReject( $res, 400, "invalid_request" );

    # "resource" may be repeated (RFC 8707 section 2): the request is not
    # rejected as malformed
    $query = 'grant_type=refresh_token&refresh_token=xxx&resource=a&resource=b';
    $res   = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
        custom => { HTTP_AUTHORIZATION => $auth },
    );
    expectReject( $res, 400, "invalid_grant" );

    # Authorization header without credentials: the client tried to
    # authenticate with a scheme, so a challenge is still sent
    $query = 'grant_type=refresh_token&refresh_token=xxx';
    $res   = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
        custom => { HTTP_AUTHORIZATION => 'Basic' },
    );
    expectReject( $res, 401, "invalid_client" );
    is( getHeader( $res, "WWW-Authenticate" ), q{Basic realm="LemonLDAP::NG"} );
    count(1);

    # Unusable Authorization header (no scheme): an error response is still
    # sent, and no authentication scheme can be advertised
    $query = 'grant_type=refresh_token&refresh_token=xxx';
    $res   = $op->_post(
        "/oauth2/token",
        IO::String->new($query),
        accept => 'application/json',
        length => length($query),
        custom => { HTTP_AUTHORIZATION => '-Basic' },
    );
    expectReject( $res, 400, "invalid_client" );
    is( getHeader( $res, "WWW-Authenticate" ), undef );
    count(1);

    # The introspection endpoint must be used with POST too
    $res = $op->_get(
        "/oauth2/introspect",
        query  => 'token=xxx',
        accept => 'application/json',
        custom => { HTTP_AUTHORIZATION => $auth },
    );
    expectReject( $res, 400, "invalid_request" );
};

subtest "RFC 6749 error responses on authorize endpoint" => sub {
    $query =
"response_type=code&scope=openid&scope=openid&client_id=rpid&state=af0ifjsldkj&redirect_uri=http%3A%2F%2Frp.com%2F";
    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            query  => $query,
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "Duplicated parameter on authorize endpoint"
    );
    count(1);

    # Client and redirection URI are not validated yet: no redirection
    expectPortalError( $res, 24, "Duplicated parameter" );

    # ";" is also a parameter separator for Plack
    $query =
"response_type=code&scope=openid;scope=openid&client_id=rpid&state=af0ifjsldkj&redirect_uri=http%3A%2F%2Frp.com%2F";
    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            query  => $query,
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "Duplicated parameter separated by a semicolon"
    );
    count(1);
    expectPortalError( $res, 24, "Duplicated parameter" );
};

subtest "RFC 6749 error responses on authorize endpoint (RP options)" => sub {
    my $authOp = LLNG::Manager::Test->new( {
            ini => {
                logLevel                              => $debug,
                domain                                => 'op.com',
                portal                                => 'http://auth.op.com/',
                authentication                        => 'Demo',
                userDB                                => 'Same',
                issuerDBOpenIDConnectActivation       => 1,
                oidcServiceAllowAuthorizationCodeFlow => 1,
                oidcServiceAllowImplicitFlow          => 0,
                oidcRPMetaDataOptions                 => {
                    rp => {
                        oidcRPMetaDataOptionsDisplayName    => "RP",
                        oidcRPMetaDataOptionsClientID       => "rpid",
                        oidcRPMetaDataOptionsClientSecret   => "rpsecret",
                        oidcRPMetaDataOptionsIDTokenSignAlg => "HS512",
                        oidcRPMetaDataOptionsBypassConsent  => 0,
                        oidcRPMetaDataOptionsRedirectUris   => 'http://rp.com/',
                        oidcRPMetaDataOptionsAuthnRequireState => 1,
                        oidcRPMetaDataOptionsAuthnRequireNonce => 1,
                    }
                },
                oidcServicePrivateKeySig => oidc_key_op_private_sig,
                oidcServicePublicKeySig  => oidc_key_op_public_sig,
            }
        }
    );
    my $id = login( $authOp, 'french' );

    # Disabled flow
    $res = authorize(
        $authOp, $id,
        {
            response_type => 'id_token token',
            scope         => 'openid',
            client_id     => 'rpid',
            nonce         => 'abcdef',
            state         => 'af0ifjsldkj',
            redirect_uri  => 'http://rp.com/',
        }
    );
    my ($error) =
      expectRedirection( $res, qr#http://rp\.com/\#.*error=([^\&]*)# );
    is( $error, 'unsupported_response_type', "Disabled flow error" );

    # RFC 6749 section 4.1.2.1: the client and its redirection URI are valid,
    # so these errors are sent back to the RP
    $res = authorize(
        $authOp, $id,
        {
            scope        => 'openid',
            client_id    => 'rpid',
            state        => 'af0ifjsldkj',
            redirect_uri => 'http://rp.com/',
        }
    );
    ($error) = expectRedirection( $res, qr#http://rp\.com/\?.*error=([^\&]*)# );
    is( $error, 'invalid_request', "Missing response_type error" );

    $res = authorize(
        $authOp, $id,
        {
            response_type => 'unknown',
            scope         => 'openid',
            client_id     => 'rpid',
            state         => 'af0ifjsldkj',
            redirect_uri  => 'http://rp.com/',
        }
    );
    ($error) = expectRedirection( $res, qr#http://rp\.com/\?.*error=([^\&]*)# );
    is( $error, 'unsupported_response_type', "Unknown response_type error" );

    $res = authorize(
        $authOp, $id,
        {
            response_type => 'code',
            client_id     => 'rpid',
            state         => 'af0ifjsldkj',
            redirect_uri  => 'http://rp.com/',
        }
    );
    ($error) = expectRedirection( $res, qr#http://rp\.com/\?.*error=([^\&]*)# );
    is( $error, 'invalid_request', "Missing scope error" );

    # State is required
    $res = authorize(
        $authOp, $id,
        {
            response_type => 'code',
            scope         => 'openid',
            client_id     => 'rpid',
            redirect_uri  => 'http://rp.com/',
        }
    );
    ($error) = expectRedirection( $res, qr#http://rp\.com/\?.*error=([^\&]*)# );
    is( $error, 'invalid_request', "Missing state error" );

    # Nonce is required
    $res = authorize(
        $authOp, $id,
        {
            response_type => 'code',
            scope         => 'openid',
            client_id     => 'rpid',
            state         => 'af0ifjsldkj',
            redirect_uri  => 'http://rp.com/',
        }
    );
    ($error) = expectRedirection( $res, qr#http://rp\.com/\?.*error=([^\&]*)# );
    is( $error, 'invalid_request', "Missing nonce error" );

    # Regression: a browser posts the consent form to the current URL, so the
    # authorization request is both in the query string and in hidden fields
    my $auth_query =
"response_type=code&scope=openid&client_id=rpid&state=af0ifjsldkj&nonce=abcdef&redirect_uri=http%3A%2F%2Frp.com%2F";
    $res = $authOp->_get(
        "/oauth2/authorize",
        query  => $auth_query,
        accept => 'text/html',
        cookie => "lemonldap=$id",
    );
    my ( $host, $uri, $form ) = expectForm( $res, '#', undef, 'confirm' );
    ok(
        $res = $authOp->_post(
            "/oauth2/authorize",
            IO::String->new($form),
            length => length($form),
            query  => $auth_query,
            cookie => "lemonldap=$id",
            accept => 'text/html',
        ),
        "Post consent form with the authorization query string"
    );
    count(1);
    my ($consent_code) =
      expectRedirection( $res, qr#http://rp\.com/\?.*code=([^\&]*)# );
    ok( $consent_code, "Authorization code issued after consent" );
    count(1);
};

subtest "Forged confirm parameter does not bypass consent (#3822)" => sub {
    my $authOp = LLNG::Manager::Test->new( {
            ini => {
                logLevel                              => $debug,
                domain                                => 'op.com',
                portal                                => 'http://auth.op.com/',
                authentication                        => 'Demo',
                userDB                                => 'Same',
                issuerDBOpenIDConnectActivation       => 1,
                oidcServiceAllowAuthorizationCodeFlow => 1,
                oidcRPMetaDataOptions                 => {
                    rp => {
                        oidcRPMetaDataOptionsDisplayName    => "RP",
                        oidcRPMetaDataOptionsClientID       => "rpid",
                        oidcRPMetaDataOptionsClientSecret   => "rpsecret",
                        oidcRPMetaDataOptionsIDTokenSignAlg => "HS512",
                        oidcRPMetaDataOptionsBypassConsent  => 0,
                        oidcRPMetaDataOptionsRedirectUris   => 'http://rp.com/',
                    }
                },
                oidcServicePrivateKeySig => oidc_key_op_private_sig,
                oidcServicePublicKeySig  => oidc_key_op_public_sig,
            }
        }
    );
    my $auth_query =
"response_type=code&scope=openid%20email&client_id=rpid&state=af0ifjsldkj&redirect_uri=http%3A%2F%2Frp.com%2F";
    my $id = login( $authOp, 'french' );

    # Literal confirm=1 from an authenticated user
    $res = $authOp->_get(
        "/oauth2/authorize",
        query  => "$auth_query&confirm=1",
        accept => 'text/html',
        cookie => "lemonldap=$id",
    );
    expectForm( $res, '#', undef, 'confirm' );

    # Valid stamp issued for another session
    my $id2 = login( $authOp, 'dwho' );
    $res = $authOp->_get(
        "/oauth2/authorize",
        query  => $auth_query,
        accept => 'text/html',
        cookie => "lemonldap=$id2",
    );
    my ( $host, $uri, $form ) = expectForm( $res, '#', undef, 'confirm' );
    my ($stamp) = $form =~ /(?:^|&)confirm=([^&]+)/;
    ok( $stamp, "Got a confirmation stamp for dwho" );
    $res = $authOp->_get(
        "/oauth2/authorize",
        query  => "$auth_query&confirm=$stamp",
        accept => 'text/html',
        cookie => "lemonldap=$id",
    );
    expectForm( $res, '#', undef, 'confirm' );

    # Literal confirm=1 kept in the request restored after authentication
    $res = $authOp->_get(
        "/oauth2/authorize",
        query  => "$auth_query&confirm=1",
        accept => 'text/html',
    );
    my $query = "user=rtyler&password=rtyler&$auth_query&confirm=1";
    $res = $authOp->_post(
        "/oauth2/authorize",
        IO::String->new($query),
        accept => 'text/html',
        length => length($query),
    );
    my $id3 = expectCookie($res);
    ( $host, $uri, $form ) = expectForm( $res, '#', undef, 'confirm' );

    # No consent was stored, and the genuine stamp still works
    $res = $authOp->_post(
        "/oauth2/authorize",
        IO::String->new($form),
        length => length($form),
        cookie => "lemonldap=$id3",
        accept => 'text/html',
    );
    my ($code) =
      expectRedirection( $res, qr#http://rp\.com/\?.*code=([^\&]*)# );
    ok( $code, "Authorization code issued after genuine consent" );
    count(2);

    # Stamps of the restored request are checked against the new session:
    # a stamp issued for another session, or without session, is refused
    my $preStamp = $authOp->p->stamp;
    foreach my $s ( $stamp, $preStamp ) {
        $query = "user=msmith&password=msmith&$auth_query&confirm=$s";
        $res   = $authOp->_post(
            "/oauth2/authorize",
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
        );
        expectForm( $res, '#', undef, 'confirm' );
    }

    # A stamp issued without session is not a consent, even if it is checked
    # before authentication
    my $req = Lemonldap::NG::Portal::Main::Request->new( {
            REQUEST_METHOD => 'GET',
            PATH_INFO      => '/',
            REQUEST_URI    => "/?confirm=$preStamp",
            QUERY_STRING   => "confirm=$preStamp",
            HTTP_HOST      => 'auth.op.com',
        }
    );
    is( $authOp->p->userConfirmed($req),
        0, 'Stamp without session: no consent' );
    is( $req->param('confirm'),
        1, 'Stamp without session: confirmation page accepted' );

    # Stamps issued for the session of french
    my $getStamp = sub {
        $res = $authOp->_get(
            "/oauth2/authorize",
            query  => $auth_query,
            accept => 'text/html',
            cookie => "lemonldap=$id",
        );
        my ( $h, $u, $f ) = expectForm( $res, '#', undef, 'confirm' );
        my ($st) = $f =~ /(?:^|&)confirm=([^&]+)/;
        return $st;
    };
    my $authorize = sub {
        return $authOp->_get(
            "/oauth2/authorize",
            query  => "$auth_query&confirm=$_[0]",
            accept => 'text/html',
            cookie => "lemonldap=$id",
        );
    };

    # Malformed stamp
    expectForm( $authorize->('abcdef'), '#', undef, 'confirm' );

    # Expired stamp (the clock may have been moved by a previous test)
    Time::Fake->reset;
    my $oldStamp = $getStamp->();
    Time::Fake->offset('+11m');
    expectForm( $authorize->($oldStamp), '#', undef, 'confirm' );
    Time::Fake->reset;

    # Genuine refusal
    expectRedirection(
        $authorize->( '-' . $getStamp->() ),
        qr#http://rp\.com/\?.*error=consent_required#
    );
};

subtest "RFC 6750 error responses on userinfo endpoint" => sub {

    # No authentication information: bare Bearer challenge, no error code
    $res = $op->_get( "/oauth2/userinfo", accept => 'application/json' );
    is( $res->[0], 401, "Response status is 401" );
    is( getHeader( $res, "WWW-Authenticate" ),
        "Bearer", "Bare Bearer challenge without error code" );
    count(2);

    # Invalid access token
    $res = getUserinfo( $op, 'invalid_token' );
    is( $res->[0], 401, "Response status is 401" );
    like(
        getHeader( $res, "WWW-Authenticate" ),
        qr/^Bearer error="invalid_token"/,
        "Bearer challenge contains invalid_token error"
    );
    count(2);

    # RFC 6750 section 2: the access token must not be sent with more than one
    # method, this is a malformed request (section 3.1)
    my $body = 'access_token=another_token';
    ok(
        $res = $op->_post(
            "/oauth2/userinfo",
            IO::String->new($body),
            accept => 'application/json',
            length => length($body),
            custom => {
                HTTP_AUTHORIZATION => "Bearer some_token",
            },
        ),
        "Access token sent both in the header and in the body"
    );
    is( $res->[0], 400, "Response status is 400" );
    like(
        getHeader( $res, "WWW-Authenticate" ),
        qr/^Bearer error="invalid_request"/,
        "Bearer challenge contains invalid_request error"
    );
    count(3);

    ok(
        $res = $op->_get(
            "/oauth2/userinfo",
            query  => 'access_token=another_token',
            accept => 'application/json',
            custom => {
                HTTP_AUTHORIZATION => "Bearer some_token",
            },
        ),
        "Access token sent both in the header and in the query string"
    );
    is( $res->[0], 400, "Response status is 400" );
    like(
        getHeader( $res, "WWW-Authenticate" ),
        qr/^Bearer error="invalid_request"/,
        "Bearer challenge contains invalid_request error"
    );
    count(3);
};

# Minimal object: decodeJWT() only needs a logger and the RP secret
package T::Logger;
sub debug  { }
sub warn   { }
sub error  { }
sub notice { }
sub info   { }

package T::OIDC;
our @ISA = ('Lemonldap::NG::Portal::Lib::OpenIDConnect');
sub logger { $_[0]->{logger} }

package main;

subtest "Non-object JWT payloads and headers" => sub {
    my $i = bless {
        logger    => bless( {}, 'T::Logger' ),
        rpSigKey  => {},
        rpOptions => {
            rp => { oidcRPMetaDataOptionsClientSecret => 'secret' },
        },
      },
      'T::OIDC';

    # A correctly signed JWT whose payload is not a JSON object must be refused
    for my $payload ( '"openid"', '["openid"]', '42' ) {
        my $jwt =
          encode_jwt( payload => $payload, alg => 'HS256', key => 'secret' );
        my $res = eval { $i->decodeJWT( $jwt, undef, 'rp' ) };
        is( $@, '', "decodeJWT does not die on payload $payload" ) or diag $@;
        ok( !defined $res, "non-object payload $payload is refused" );
    }

    # A JWT header that is not a JSON object is refused before any key lookup
    my $bad_header =
      join( '.', 'NQ', 'eyJzdWIiOiJkd2hvIn0', 'c2ln' );    # header is JSON 5
    my $res = eval { $i->decodeJWT( $bad_header, undef, 'rp' ) };
    is( $@, '', 'decodeJWT does not die on a non-object header' ) or diag $@;
    ok( !defined $res, 'non-object header is refused' );

    # A valid object payload still works
    my $jwt = encode_jwt(
        payload => '{"sub":"dwho"}',
        alg     => 'HS256',
        key     => 'secret'
    );
    my $decoded = $i->decodeJWT( $jwt, undef, 'rp' );
    is_deeply( $decoded, { sub => 'dwho' },
        'object payload is still accepted' );
};

# Two portal nodes sharing the session backend, each with its own local cache
subtest "Authorization code used on two nodes (#3975)" => sub {
    my %node;
    foreach my $name (qw(A B)) {
        $node{$name} = LLNG::Manager::Test->new( {
                ini => {
                    logLevel                        => $debug,
                    domain                          => 'idp.com',
                    portal                          => 'http://auth.op.com/',
                    authentication                  => 'Demo',
                    userDB                          => 'Same',
                    issuerDBOpenIDConnectActivation => 1,
                    oidcRPMetaDataOptions           => {
                        rp => {
                            oidcRPMetaDataOptionsClientID       => "rpid",
                            oidcRPMetaDataOptionsClientSecret   => "rpid",
                            oidcRPMetaDataOptionsIDTokenSignAlg => "HS512",
                            oidcRPMetaDataOptionsBypassConsent  => 1,
                            oidcRPMetaDataOptionsRedirectUris   =>
                              'http://rp.com/',
                        }
                    },
                    oidcServicePrivateKeySig   => oidc_key_op_private_sig,
                    oidcServicePublicKeySig    => oidc_cert_op_public_sig,
                    localSessionStorageOptions => {
                        namespace            => 'lemonldap-ng-session',
                        cache_root           => "$main::tmpDir/cache$name",
                        cache_depth          => 0,
                        allow_cache_for_root => 1,
                    },
                }
            }
        );
    }

    my $id   = login( $node{B}, 'french' );
    my $code = codeAuthorize(
        $node{B},
        $id,
        {
            response_type => 'code',
            scope         => 'openid',
            client_id     => 'rpid',
            state         => 'af0ifjsldkj',
            redirect_uri  => 'http://rp.com/',
        }
    );

    expectOK( codeGrant( $node{A}, 'rpid', $code, 'http://rp.com/' ) );

    # The node that issued the code must not find it in its local cache
    expectReject( codeGrant( $node{B}, 'rpid', $code, 'http://rp.com/' ),
        400, 'invalid_grant' );
};

clean_sessions();
done_testing();

