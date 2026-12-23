use warnings;
use Test::More;
use strict;
use IO::String;
use Time::Fake;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use JSON;
use URI;

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

my $op = LLNG::Manager::Test->new( {
        ini => {
            domain                          => 'idp.com',
            portal                          => 'http://auth.op.com/',
            authentication                  => 'Demo',
            userDB                          => 'Same',
            issuerDBOpenIDConnectActivation => 1,
            oidcRPMetaDataExportedVars      => {
                rp => {
                    email       => "mail",
                    family_name => "cn",
                    name        => "cn"
                },
            },
            oidcServiceAllowImplicitFlow => 1,
            oidcRPMetaDataOptions        => {
                rp => {
                    oidcRPMetaDataOptionsDisplayName           => "RP",
                    oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                    oidcRPMetaDataOptionsClientID              => "rpid",
                    oidcRPMetaDataOptionsIDTokenSignAlg        => "HS512",
                    oidcRPMetaDataOptionsAccessTokenJWT        => 1,
                    oidcRPMetaDataOptionsClientSecret          => "rpid",
                    oidcRPMetaDataOptionsUserIDAttr            => "",
                    oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                    oidcRPMetaDataOptionsBypassConsent         => 1,
                    oidcRPMetaDataOptionsRefreshToken          => 1,
                    oidcRPMetaDataOptionsAllowOffline          => 1,
                    oidcRPMetaDataOptionsRedirectUris => 'http://rp.com/',
                    oidcRPMetaDataOptionsRule         => '$uid eq "french"',
                },
            },
            oidcServicePrivateKeySig => oidc_key_op_private_sig,
            oidcServicePublicKeySig  => oidc_cert_op_public_sig,
        }
    }
);
my $res;

ok(
    $res = $op->_get(
        "/oauth2/authorize",
        query => {
            response_type => "code",
            scope         => "openid profile email",
            client_id     => "rpid",
            state         => "af0ifjsldkj",
            redirect_uri  => "http://rp.com/",
            prompt        => "none",
        },
        accept => 'text/html',
    ),
    "Get error=login_required"
);

my ($code) =
  expectRedirection( $res, qr#http://rp\.com/\?.*error=login_required# );

# RFC 9207: the issuer identifier is sent in error responses too
my $params =
  URI->new( ( expectRedirection( $res, qr,(.*), ) )[0] )->query_form_hash;
is( $params->{iss}, 'http://auth.op.com/',
    "Issuer identifier present in login_required error" );

# RFC 6749 section 4.1.2.1: the error uses the response mode of the request
ok(
    $res = $op->_get(
        "/oauth2/authorize",
        query => {
            response_type => "id_token",
            scope         => "openid",
            client_id     => "rpid",
            state         => "af0ifjsldkj",
            nonce         => "abcdef",
            redirect_uri  => "http://rp.com/",
            prompt        => "none",
        },
        accept => 'text/html',
    ),
    "Get error=login_required with an implicit request"
);
my $uri = URI->new( ( expectRedirection( $res, qr,(.*), ) )[0] );
ok( $uri->fragment, "Error sent in the fragment" );
$uri->query( $uri->fragment );
$params = $uri->query_form_hash;
is( $params->{error}, 'login_required', "login_required error" );

ok(
    $res = $op->_get(
        "/oauth2/authorize",
        query => {
            response_type => "code",
            response_mode => "form_post",
            scope         => "openid",
            client_id     => "rpid",
            state         => "af0ifjsldkj",
            redirect_uri  => "http://rp.com/",
            prompt        => "none",
        },
        accept => 'text/html',
    ),
    "Get error=login_required with response_mode=form_post"
);
my ( $host, $url, $form ) = expectForm($res);
my $tmp = URI->new;
$tmp->query($form);
$params = $tmp->query_form_hash;
is( $params->{error}, 'login_required',      "login_required error" );
is( $params->{iss},   'http://auth.op.com/', "Issuer identifier present" );

ok(
    $res = $op->_post(
        "/",
        { user => "dwho", password => "dwho" },
        accept => 'text/html',
    ),
    "Post authentication (unauthorized user)"
);
my $idpId = expectCookie($res);

ok(
    $res = $op->_get(
        "/oauth2/authorize",
        query => {
            response_type => "code",
            scope         => "openid profile email",
            client_id     => "rpid",
            state         => "af0ifjsldkj",
            redirect_uri  => "http://rp.com/",
            prompt        => "none",
        },
        accept => 'text/html',
        cookie => "lemonldap=$idpId",
    ),
    "Get authorization code"
);

$params =
  URI->new( ( expectRedirection( $res, qr,(.*), ) )[0] )->query_form_hash;
is( $params->{error}, 'access_denied', "access_denied error" );
unlike( $params->{error_description}, qr,dwho,, "Login not exposed in URL" );

ok(
    $res = $op->_post(
        "/",
        { user => "french", password => "french" },
        accept => 'text/html',
    ),
    "Post authentication"
);
$idpId = expectCookie($res);

ok(
    $res = $op->_get(
        "/oauth2/authorize",
        query => {
            response_type => "code",
            scope         => "openid profile email",
            client_id     => "rpid",
            state         => "af0ifjsldkj",
            redirect_uri  => "http://rp.com/",
            prompt        => "none",
        },
        accept => 'text/html',
        cookie => "lemonldap=$idpId",
    ),
    "Get authorization code"
);

($code) = expectRedirection( $res, qr#http://rp\.com/\?.*code=([^\&]*)# );

# OIDC Core 3.1.2.1: max_age=0 is equivalent to prompt=login
subtest "max_age=0 forces reauthentication" => sub {

    # buildForm() drops "0" values: append max_age=0 by hand
    my %query = (
        response_type => "code",
        scope         => "openid",
        client_id     => "rpid",
        state         => "af0ifjsldkj",
        redirect_uri  => "http://rp.com/",
    );

    # Fresh authentication (within portalForceAuthnInterval): no loop
    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            query  => buildForm( \%query ) . "&max_age=0",
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "max_age=0 just after authentication"
    );
    expectRedirection( $res, qr#http://rp\.com/\?.*code=# );

    Time::Fake->offset("+60s");

    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            query  => { %query, max_age => 3600 },
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "max_age=3600 one minute after authentication"
    );
    expectRedirection( $res, qr#http://rp\.com/\?.*code=# );

    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            query  => buildForm( \%query ) . "&max_age=0",
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "max_age=0 one minute after authentication"
    );
    my $pdata = "lemonldappdata=" . expectCookie( $res, 'lemonldappdata' );
    my ( $host, $url, $query ) =
      expectForm( $res, undef, '/renewsession', 'confirm' );
    ok( $res->[2]->[0] =~ /trspan="askToRenew"/, 'Propose to renew session' );

    ok(
        $res = $op->_post(
            '/renewsession',
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
            cookie => "lemonldap=$idpId;$pdata",
        ),
        'Ask to renew'
    );
    $pdata = "lemonldappdata=" . expectCookie( $res, 'lemonldappdata' );
    ( $host, $url, $query ) =
      expectForm( $res, '#', undef, 'upgrading', 'url' );
    $query =~ s/password=/password=french/;
    ok(
        $res = $op->_post(
            '/renewsession',
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
            cookie => "lemonldap=$idpId;$pdata",
        ),
        'Reauthenticate'
    );
    $idpId = expectCookie($res);
    $pdata = "lemonldappdata=" . expectCookie( $res, 'lemonldappdata' );
    expectRedirection( $res, qr#http://auth.op.com/oauth2/authorize# );

    ok(
        $res = $op->_get(
            "/oauth2/authorize",
            accept => 'text/html',
            cookie => "lemonldap=$idpId;$pdata",
        ),
        "Replay authorization request"
    );
    expectRedirection( $res, qr#http://rp\.com/\?.*code=# );
    Time::Fake->reset;
};

clean_sessions();
done_testing();
