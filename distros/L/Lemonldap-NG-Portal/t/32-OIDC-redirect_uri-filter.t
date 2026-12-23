use warnings;
use Test::More;
use strict;
use IO::String;
use Lemonldap::NG::Common::FormEncode;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use URI::QueryParam;

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

my @badUrls = ( 'http://attacker_url.com/requesturi.jwt', );

# Redirect URIs declared by an administrator or a plugin
my $scriptUris = 'javascript:alert(1) JavaScript:alert(1) VBScript:msgbox(1) '
  . 'DATA:text/html;base64,PHNjcmlwdD5hbGVydCgxKTwvc2NyaXB0Pg==';

my $debug = 'error';
my ( $op, $rp, $res );

my $access_token;

LWP::Protocol::PSGI->register(
    sub {
        my $req = Plack::Request->new(@_);
        ok( $req->uri =~ m#http://auth.((?:o|r)p).com(.*)#, ' REST request' );
        my $host = $1;
        my $url  = $2;
        my ( $res, $client );
        count(1);
        if ( $host eq 'op' ) {
            pass("  Request from RP to OP,     endpoint $url");
            $client = $op;
        }
        elsif ( $host eq 'rp' ) {
            pass('  Request from OP to RP');
            $client = $rp;
        }
        else {
            fail('  Aborting REST request (external)');
            return [ 500, [], [] ];
        }
        if ( $req->method =~ /^post$/i ) {
            my $s = $req->content;
            if ( $req->uri eq '/token/oauth2' ) {
                is( $req->param("my_param"),
                    "my value", "oidcGenerateTokenRequest called" );
                count(1);
            }
            ok(
                $res = $client->_post(
                    $url, IO::String->new($s),
                    length => length($s),
                    type   => $req->header('Content-Type'),
                ),
                '  Execute request'
            );
        }
        else {
            ok(
                $res = $client->_get(
                    $url,
                    custom => {
                        HTTP_AUTHORIZATION => $req->header('Authorization'),
                    }
                ),
                '  Execute request'
            );
        }
        ok( $res->[0] == 200, '  Response is 200' );
        ok( getHeader( $res, 'Content-Type' ) =~ m#^application/json#,
            '  Content is JSON' )
          or explain( $res->[1], 'Content-Type => application/json' );
        count(4);
        if ( $res->[2]->[0] =~ /"access_token":"(.*?)"/ ) {
            $access_token = $1;
            pass "Found access_token $access_token";
            count(1);
        }
        return $res;
    }
);

# Initialization
ok( $op = op(), 'OP portal' );

ok( $res = $op->_get('/oauth2/jwks'), 'Get JWKS,     endpoint /oauth2/jwks' );
expectOK($res);
my $jwks = $res->[2]->[0];

ok(
    $res = $op->_get('/.well-known/openid-configuration'),
    'Get metadata, endpoint /.well-known/openid-configuration'
);
expectOK($res);
my $metadata = $res->[2]->[0];
count(3);

&Lemonldap::NG::Handler::Main::cfgNum( 0, 0 );
ok( $rp = rp( $jwks, $metadata ), 'RP portal' );
count(1);

# Authentication
my $query = "user=french&password=french";
ok(
    $res = $op->_post(
        '/',
        IO::String->new($query),
        accept => 'text/html',
        length => length($query),
    ),
    "Post authentication"
);
count(1);
my $idpId = expectCookie($res);

# Query RP for auth
ok( $res = $rp->_get( '/', accept => 'text/html' ), 'Unauth SP request' );
count(1);
my $url;
( $url, $query ) =
  expectRedirection( $res, qr#http://auth.op.com(/oauth2/authorize)\?(.*)$# );

# MAIN PART OF TEST
foreach my $badUrl (@badUrls) {
    my $badArg = build_urlencoded( redirect_uri => $badUrl );
    my $forged = $query;
    $forged =~ s#redirect_uri=(?:[^&]*)#$badArg#;

    ok(
        $res = $op->_get(
            $url,
            query  => $forged,
            accept => 'text/html',
            cookie => "lemonldap=$idpId",
        ),
        "Push bad request to OP"
    );
    expectOK($res);
    ok( $res->[2][0] =~ /trmsg="108"/, 'Get unauthorized redirect_uri' );
    count(2);
}

# RFC 8252 section 7.3: with oidcRPMetaDataOptionsLoopbackAnyPort, a declared
# loopback IP redirect URI accepts any port

# Example from RFC 7636 appendix B
my $code_verifier  = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
my $code_challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";

sub authorize_code {
    my ( $client_id, $redirect_uri, %extra ) = @_;
    return authorize(
        $op, $idpId,
        {
            response_type         => 'code',
            scope                 => 'openid',
            state                 => 'xyz',
            client_id             => $client_id,
            redirect_uri          => $redirect_uri,
            code_challenge        => $code_challenge,
            code_challenge_method => 'S256',
            %extra,
        }
    );
}

# Returns the code when the OP redirected to $redirect_uri, undef otherwise
sub code_for {
    my ( $client_id, $redirect_uri ) = @_;
    my $res      = authorize_code( $client_id, $redirect_uri );
    my $location = getHeader( $res, 'Location' ) // '';
    return undef unless $res->[0] == 302;
    return undef unless index( $location, $redirect_uri ) == 0;
    my ($code) = $location =~ /[?&]code=([^&]+)/;
    return $code;
}

# True when the OP issued no code at all, whatever the redirection
sub refused {
    my ( $client_id, $redirect_uri ) = @_;
    my $res      = authorize_code( $client_id, $redirect_uri );
    my $location = getHeader( $res, 'Location' ) // '';
    return !( $res->[0] == 302 and $location =~ /[?&]code=/ );
}

subtest 'Loopback: any port is accepted on a declared loopback IP URI' => sub {
    for my $uri (
        'http://127.0.0.1:56170/',  'http://127.0.0.1:1/',
        'http://127.0.0.1:65535/',  'http://127.0.0.1/',
        'http://[::1]:4000/cb?x=1', 'http://[::1]:4000/v6',
        'http://127.0.0.1:4000/a%20b',
      )
    {
        ok( code_for( native => $uri ), "accepted: $uri" );
    }
};

subtest 'Loopback: only the port may differ' => sub {
    for my $uri (
        'http://127.0.0.1:56170/other',            # path
        'http://127.0.0.1:56170/?x=1',             # query
        'http://127.0.0.1:56170',                  # empty path
        'http://[::1]:56170/',                     # host switch
        'http://localhost:56170/',                 # host switch
        'http://[::1]:4000/cb',                    # query dropped
        'https://127.0.0.1:56170/',                # scheme
        'http://127.0.0.1:0/',                     # invalid port
        'http://127.0.0.1:70000/',                 # invalid port
        'http://127.0.0.1:/',                      # empty port
        'http://127.0.0.1:56170@evil.com/',        # userinfo trick
        'http://127.0.0.1.evil.com:56170/',        # not a loopback host
        'http://127.0.0.1:56170/#frag',            # fragment
        'http://[::2]:56170/cb?x=1',               # not loopback
        'http://[::ffff:127.0.0.1]:56170/',        # IPv4-mapped
        'http://[0:0:0:0:0:0:0:1]:4000/cb?x=1',    # not the literal [::1]
        'http://127.0.0.%31:56170/',               # percent-encoded host
        'http://user@127.0.0.1:56170/',            # userinfo
        'http://127.0.0.1:56170/a b',              # rewritten by URI
      )
    {
        ok( refused( native => $uri ), "refused: $uri" );
    }
};

subtest 'Loopback: option disabled or not applicable' => sub {
    ok( code_for( exact => 'http://127.0.0.1/' ), 'exact match still works' );
    ok(
        refused( exact => 'http://127.0.0.1:56170/' ),
        'other port refused when the option is off'
    );
    ok( code_for( localrp => 'http://localhost/' ), 'localhost exact match' );
    ok( refused( localrp => 'http://localhost:56170/' ),
        'localhost is not covered' );
    ok( code_for( webapp => 'http://rp.com/' ), 'non-loopback exact match' );
    ok(
        refused( webapp => 'http://rp.com:8080/' ),
        'non-loopback port is not covered'
    );
    ok( refused( webapp => 'http://127.0.0.1:8080/' ),
        'undeclared loopback URI refused' );
};

# The portal never redirects nor posts to a script URL, whatever the case of
# its scheme (#4004)
subtest 'Script redirect URIs are blocked' => sub {
    for my $uri ( split /\s+/, $scriptUris ) {

        # URI cannot add a query string to a "data:" URI
        ok( refused( scripts => $uri ), "no redirection to $uri" )
          unless $uri =~ /^data:/i;
        my $res =
          authorize_code( scripts => $uri, response_mode => 'form_post' );
        ok( $res->[2]->[0] !~ /name="code"/, "no form posted to $uri" );
    }

    # Whitespace cannot be declared in the redirect URI list, but browsers
    # remove tab and newline and skip leading control characters
    my @cases = (
        [ "java\tscript:alert(1)"    => 1, 'tab in scheme' ],
        [ "java\r\nscript:alert(1)"  => 1, 'newline in scheme' ],
        [ "\x01 javascript:alert(1)" => 1, 'leading control character' ],
        [ "da\nta:text/html,x"       => 1, 'newline in data scheme' ],
        [ 'http://rp.com/javascript:alert(1)' => 0, 'http URL' ],
        [ 'javascripts:alert(1)'              => 0, 'other scheme' ],
        [ 'my.app://data:x'                   => 0, 'custom scheme' ],
    );
    foreach (@cases) {
        my ( $uri, $isScript, $name ) = @$_;
        is( $op->p->isScriptUrl($uri), $isScript, "isScriptUrl: $name" );
    }
};

subtest 'Loopback: token exchange with a random port' => sub {
    my $uri  = 'http://127.0.0.1:56170/';
    my $code = code_for( native => $uri );
    ok( $code, 'got a code' );
    my $json = expectJSON(
        codeGrantNoSecret(
            $op, 'native', $code, $uri, code_verifier => $code_verifier
        )
    );
    ok( $json->{access_token}, 'access token issued' );

    # The token endpoint keeps comparing with the authorization request
    $code = code_for( native => $uri );
    expectReject(
        codeGrantNoSecret(
            $op, 'native', $code, 'http://127.0.0.1:56171/',
            code_verifier => $code_verifier
        ),
        400,
        'invalid_grant'
    );
};

clean_sessions();
done_testing();

sub loopbackRp {
    my ( $id, $uris, $anyPort ) = @_;
    return {
        oidcRPMetaDataOptionsDisplayName           => $id,
        oidcRPMetaDataOptionsClientID              => $id,
        oidcRPMetaDataOptionsIDTokenSignAlg        => "RS256",
        oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
        oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
        oidcRPMetaDataOptionsBypassConsent         => 1,
        oidcRPMetaDataOptionsPublic                => 1,
        oidcRPMetaDataOptionsRequirePKCE           => 1,
        oidcRPMetaDataOptionsRedirectUris          => $uris,
        oidcRPMetaDataOptionsLoopbackAnyPort       => $anyPort,
    };
}

sub op {
    return LLNG::Manager::Test->new( {
            ini => {
                logLevel                        => $debug,
                domain                          => 'idp.com',
                portal                          => 'http://auth.op.com/',
                authentication                  => 'Demo',
                userDB                          => 'Same',
                issuerDBOpenIDConnectActivation => "1",
                restSessionServer               => 1,
                restExportSecretKeys            => 1,
                oidcRPMetaDataExportedVars      => {
                    rp => {
                        email       => "mail",
                        family_name => "cn",
                        name        => "cn"
                    },
                    native  => { email => "mail" },
                    exact   => { email => "mail" },
                    localrp => { email => "mail" },
                    webapp  => { email => "mail" },
                    scripts => { email => "mail" },
                },
                oidcServiceAllowHybridFlow            => 1,
                oidcServiceAllowImplicitFlow          => 1,
                oidcServiceAllowAuthorizationCodeFlow => 1,
                oidcRPMetaDataOptions                 => {
                    rp => {
                        oidcRPMetaDataOptionsDisplayName       => "RP",
                        oidcRPMetaDataOptionsIDTokenExpiration => 3600,
                        oidcRPMetaDataOptionsClientID          => "rpid",
                        oidcRPMetaDataOptionsIDTokenSignAlg    => "HS512",
                        oidcRPMetaDataOptionsBypassConsent     => 0,
                        oidcRPMetaDataOptionsClientSecret      => "rpsecret",
                        oidcRPMetaDataOptionsRefreshToken      => 1,
                        oidcRPMetaDataOptionsUserIDAttr        => "",
                        oidcRPMetaDataOptionsAccessTokenExpiration  => 3600,
                        oidcRPMetaDataOptionsPostLogoutRedirectUris =>
                          "http://auth.rp.com/oauth2/rlogoutreturn",
                        oidcRPMetaDataOptionsRule => '$uid eq "french"',
                    },
                    native => loopbackRp(
                        native => 'http://127.0.0.1/ http://[::1]/cb?x=1 '
                          . 'http://[::1]/v6 http://127.0.0.1/a%20b',
                        1
                    ),
                    exact   => loopbackRp( exact   => 'http://127.0.0.1/', 0 ),
                    localrp => loopbackRp( localrp => 'http://localhost/', 1 ),
                    webapp  => loopbackRp( webapp  => 'http://rp.com/',    1 ),
                    scripts => loopbackRp( scripts => $scriptUris,         0 ),
                },
                oidcOPMetaDataOptions           => {},
                oidcOPMetaDataJSON              => {},
                oidcOPMetaDataJWKS              => {},
                oidcServiceMetaDataAuthnContext => {
                    'loa-4'       => 4,
                    'customacr-1' => 1,
                    'loa-5'       => 5,
                    'loa-2'       => 2,
                    'loa-3'       => 3
                },
                oidcServicePrivateKeySig => oidc_key_op_private_sig,
                oidcServicePublicKeySig  => oidc_cert_op_public_sig,
            }
        }
    );
}

sub rp {
    my ( $jwks, $metadata ) = @_;
    return LLNG::Manager::Test->new( {
            ini => {
                logLevel                   => $debug,
                domain                     => 'rp.com',
                portal                     => 'http://auth.rp.com/',
                authentication             => 'OpenIDConnect',
                userDB                     => 'Same',
                restSessionServer          => 1,
                restExportSecretKeys       => 1,
                oidcOPMetaDataExportedVars => {
                    op => {
                        cn   => "name",
                        uid  => "sub",
                        sn   => "family_name",
                        mail => "email"
                    }
                },
                oidcOPMetaDataOptions => {
                    op => {
                        oidcOPMetaDataOptionsCheckJWTSignature => 1,
                        oidcOPMetaDataOptionsJWKSTimeout       => 0,
                        oidcOPMetaDataOptionsAcrValues => "loa-32 customacr-1",
                        oidcOPMetaDataOptionsClientSecret => "rpsecret",
                        oidcOPMetaDataOptionsScope => "openid profile email",
                        oidcOPMetaDataOptionsStoreIDToken     => 0,
                        oidcOPMetaDataOptionsMaxAge           => 30,
                        oidcOPMetaDataOptionsDisplay          => "",
                        oidcOPMetaDataOptionsClientID         => "rpid",
                        oidcOPMetaDataOptionsStoreIDToken     => 1,
                        oidcOPMetaDataOptionsUseNonce         => 1,
                        oidcOPMetaDataOptionsConfigurationURI =>
                          "https://auth.op.com/.well-known/openid-configuration"
                    }
                },
                oidcOPMetaDataJWKS => {
                    op => $jwks,
                },
                oidcOPMetaDataJSON => {
                    op => $metadata,
                },
            }
        }
    );
}
