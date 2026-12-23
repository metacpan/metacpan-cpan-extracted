use lib 'inc';
use Test::More;
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use URI;
use URI::QueryParam;
use Crypt::JWT qw(encode_jwt);
use JSON       qw(from_json);

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

my $debug = 'error';
my ( $op, $rp, $res, $rpAssertion );

LWP::Protocol::PSGI->register(
    sub {
        my $req = Plack::Request->new(@_);
        ok( $req->uri =~ m#http://auth.((?:o|r)p).com(.*)#, ' REST request' );
        my $host = $1;
        my $url  = $2;
        my ( $res, $client );
        count(1);

        # Keep the client assertion sent by the RP to the token endpoint
        $rpAssertion = $req->parameters->{client_assertion}
          if $url =~ m#^/oauth2/token#;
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
        count(1);
        if ( $req->method =~ /^post$/i ) {
            my $s = $req->content;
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
                    (
                        $req->header('Authorization')
                        ? (
                            custom => {
                                HTTP_AUTHORIZATION =>
                                  $req->header('Authorization'),
                            }
                          )
                        : ()
                    ),
                ),
                '  Execute request'
            );
        }
        ok( $res->[0] == 200, '  Response is 200' );
        count(2);
        if ( $url !~ /blogout/ ) {
            ok(
                getHeader( $res, 'Content-Type' ) =~
                  m#^application/(?:json|jwt)#,
                '  Content is JSON'
            ) or explain( $res->[1], 'Content-Type => application/json' );
            count(1);
        }
        return $res;
    }
);

# Initialization
$op = register( 'op', \&op );

ok( $res = $op->_get('/oauth2/jwks'), 'Get JWKS,     endpoint /oauth2/jwks' );
expectOK($res);
my $jwks = $res->[2]->[0];

ok(
    $res = $op->_get('/.well-known/openid-configuration'),
    'Get metadata, endpoint /.well-known/openid-configuration'
);
expectOK($res);
my $metadata = $res->[2]->[0];
count(2);

$rp = register( 'rp', sub { rp( $jwks, $metadata ) } );

# Query RP for auth
ok( $res = $rp->_get( '/', accept => 'text/html' ), 'Unauth RP request' );
my $rpPdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
count(1);
my ( $url, $query ) =
  expectRedirection( $res, qr#http://auth.op.com(/oauth2/authorize)\?(.*)$# );

my $u = URI->new;
$u->query($query);
ok(
    my $request = $u->query_param("request"),
    "Authorization request is encoded as JWT"
);
is( getJWTHeader($request)->{alg}, "HS256", "Alg can be changed in config" );
count(2);

my $payload = getJWTPayload($request);
is_deeply(
    $payload->{claims},
    {
        "id_token" => { "amr" => { "essential" => JSON::true } }
    },
    "Correct custom json extra parameter"
);
is_deeply( $payload->{myparam}, "42", "Correct string extra parameter" );
count(2);

# Push request to OP
ok( $res = $op->_get( $url, query => $query, accept => 'text/html' ),
    "Push request to OP,         endpoint $url" );
count(1);
expectOK($res);

# Try to authenticate to OP
$query = "user=french&password=french&$query";
ok(
    $res = $op->_post(
        $url,
        IO::String->new($query),
        accept => 'text/html',
        length => length($query),
    ),
    "Post authentication,        endpoint $url"
);
count(1);
my $idpId = expectCookie($res);
my ( $host, $tmp );
( $host, $tmp, $query ) = expectForm( $res, '#', undef, 'confirm' );

ok(
    $res = $op->_post(
        $url,
        IO::String->new($query),
        accept => 'text/html',
        cookie => "lemonldap=$idpId",
        length => length($query),
    ),
    "Post confirmation,          endpoint $url"
);
count(1);

($query) = expectRedirection( $res, qr#^http://auth.rp.com/?\?(.*)$# );

# Push OP response to RP

ok(
    $res = $rp->_get(
        '/',
        query  => $query,
        accept => 'text/html',
        cookie => $rpPdata
    ),
    'Call openidconnectcallback on RP'
);
count(1);
my $spId = expectCookie($res);

# Client assertion checks (#3860), on the introspection endpoint: an
# authenticated client gets a response, else invalid_client
sub introspectWithAssertion {
    my ($jwt) = @_;
    return $op->_post(
        '/oauth2/introspect',
        {
            token                 => 'unknown',
            client_id             => 'rpid',
            client_assertion_type =>
              'urn:ietf:params:oauth:client-assertion-type:jwt-bearer',
            client_assertion => $jwt,
        },
        accept => 'application/json',
    );
}

sub assertion {
    my (%claims) = @_;
    return encode_jwt(
        payload => {
            iss => 'rpid',
            sub => 'rpid',
            exp => time + 60,
            %claims,
        },
        alg => 'HS256',
        key => 'rpsecret',
    );
}

sub expectAccepted {
    my ( $res, $msg ) = @_;
    is( $res->[0], 200, "$msg: accepted" );
    like( $res->[2]->[0], qr/"active":false/, "$msg: response" );
    count(2);
}

sub expectInvalidClient {
    my ( $res, $msg ) = @_;
    is( $res->[0], 400, "$msg: refused" );
    is( eval { from_json( $res->[2]->[0] )->{error} },
        'invalid_client', "$msg: invalid_client" );
    count(2);
}

ok( $rpAssertion, 'RP sent a client assertion to the token endpoint' );
ok( getJWTPayload($rpAssertion)->{jti}, 'RP client assertion has a jti' );
count(2);
expectInvalidClient( introspectWithAssertion($rpAssertion),
    'Replayed RP client assertion' );

my $jti = 0;
foreach my $aud (
    'http://auth.op.com/',
    'http://auth.op.com',
    'http://auth.op.com/oauth2/token',
    'http://auth.op.com/oauth2/introspect',
    [ 'https://other-as.example.com/token', 'http://auth.op.com/' ],
  )
{
    my $name = ref $aud ? '[' . join( ', ', @$aud ) . ']' : $aud;
    expectAccepted(
        introspectWithAssertion( assertion( aud => $aud, jti => ++$jti ) ),
        "aud $name" );
}
foreach my $aud (
    'https://other-as.example.com/token',
    'http://auth.op.com.example.com/oauth2/token',
    'http://auth.op.com/oauth2/authorize',
    [ 'https://other-as.example.com/token', 'rpid' ],
    [],
  )
{
    my $name = ref $aud ? '[' . join( ', ', @$aud ) . ']' : $aud;
    expectInvalidClient(
        introspectWithAssertion( assertion( aud => $aud, jti => ++$jti ) ),
        "aud $name" );
}

# Wrong aud on the token endpoint
$res = $op->_post(
    '/oauth2/token',
    {
        grant_type            => 'authorization_code',
        code                  => 'unknown',
        redirect_uri          => 'http://auth.rp.com/?openidconnectcallback=1',
        client_id             => 'rpid',
        client_assertion_type =>
          'urn:ietf:params:oauth:client-assertion-type:jwt-bearer',
        client_assertion => assertion(
            aud => 'https://other-as.example.com/token',
            jti => ++$jti
        ),
    },
    accept => 'application/json',
);
expectInvalidClient( $res, 'Token endpoint, wrong aud' );

# jti: an assertion may be used only once
my $jwt = assertion( aud => 'http://auth.op.com/oauth2/token', jti => 'once' );
expectAccepted( introspectWithAssertion($jwt), 'jti, first use' );
expectInvalidClient( introspectWithAssertion($jwt), 'jti, replay' );
expectInvalidClient(
    introspectWithAssertion(
        assertion( aud => 'http://auth.op.com/', jti => 'once' )
    ),
    'jti, reuse in another assertion'
);

# jti is not required
$jwt = assertion( aud => 'http://auth.op.com/oauth2/token' );
expectAccepted( introspectWithAssertion($jwt), 'No jti' );

# nbf
expectInvalidClient(
    introspectWithAssertion(
        assertion(
            aud => 'http://auth.op.com/oauth2/token',
            jti => ++$jti,
            nbf => time + 600,
            exp => time + 900,
        )
    ),
    'nbf in the future'
);
expectAccepted(
    introspectWithAssertion(
        assertion(
            aud => 'http://auth.op.com/oauth2/token',
            jti => ++$jti,
            nbf => time - 10,
        )
    ),
    'nbf in the past'
);

# Expired assertion
expectInvalidClient(
    introspectWithAssertion(
        assertion(
            aud => 'http://auth.op.com/oauth2/token',
            jti => ++$jti,
            exp => time - 10,
        )
    ),
    'Expired assertion'
);

# Maximum lifetime of the assertion
expectInvalidClient(
    introspectWithAssertion(
        assertion(
            aud => 'http://auth.op.com/oauth2/token',
            jti => ++$jti,
            exp => time + 7200,
        )
    ),
    'exp too far in the future'
);
expectInvalidClient(
    introspectWithAssertion(
        assertion(
            aud => 'http://auth.op.com/oauth2/token',
            exp => time + 7200,
        )
    ),
    'exp too far in the future, no jti'
);
expectAccepted(
    introspectWithAssertion(
        assertion(
            aud => 'http://auth.op.com/oauth2/token',
            jti => ++$jti,
            exp => time + 600,
        )
    ),
    'exp within the maximum lifetime'
);

# Logout initiated by OP

# Reset conf to make sure lazy loading works during logout (#3014)
withHandler( 'op', sub { $op->p->HANDLER->checkConf(1) } );

ok(
    $res = $op->_get(
        '/',
        query  => 'logout',
        cookie => "lemonldap=$idpId",
        accept => 'text/html'
    ),
    'Query OP for logout'
);

count(1);
expectOK($res);

# Test if logout is done
ok(
    $res = $op->_get(
        '/', cookie => "lemonldap=$idpId",
    ),
    'Test if user is reject on OP'
);
count(1);
expectReject($res);

ok(
    $res = $rp->_get(
        '/',
        cookie => "lemonldap=$spId",
        accept => 'text/html'
    ),
    'Test if user is reject on RP'
);
count(1);
expectRedirection( $res, qr#http://auth.op.com(/oauth2/authorize)\?(.*)$# );

clean_sessions();
done_testing( count() );

sub op {
    return LLNG::Manager::Test->new( {
            ini => {
                logLevel                        => $debug,
                domain                          => 'idp.com',
                portal                          => 'http://auth.op.com/',
                authentication                  => 'Demo',
                userDB                          => 'Same',
                issuerDBOpenIDConnectActivation => "1",
                oidcRPMetaDataExportedVars      => {
                    rp => {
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
                        oidcRPMetaDataOptionsDisplayName       => "RP",
                        oidcRPMetaDataOptionsClientID          => "rpid",
                        oidcRPMetaDataOptionsClientSecret      => "rpsecret",
                        oidcRPMetaDataOptionsIDTokenExpiration => 3600,
                        oidcRPMetaDataOptionsIDTokenSignAlg    => "RS256",
                        oidcRPMetaDataOptionsBypassConsent     => 0,
                        oidcRPMetaDataOptionsUserIDAttr        => "",
                        oidcRPMetaDataOptionsUserInfoSignAlg   => 'RS256',
                        oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                        oidcRPMetaDataOptionsLogoutUrl             =>
                          'http://auth.rp.com/oauth2/blogout',
                        oidcRPMetaDataOptionsLogoutType            => 'back',
                        oidcRPMetaDataOptionsLogoutSessionRequired => 1,
                        oidcRPMetaDataOptionsRedirectUris          =>
                          'http://auth.rp.com/?openidconnectcallback=1',
                    }
                },
                oidcOPMetaDataOptions           => {},
                oidcOPMetaDataJSON              => {},
                oidcOPMetaDataJWKS              => {},
                oidcServiceMetaDataAuthnContext => {
                    'loa-4' => 4,
                    'loa-1' => 1,
                    'loa-5' => 5,
                    'loa-2' => 2,
                    'loa-3' => 3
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
                oidcOPMetaDataExportedVars => {
                    myop => {
                        cn   => "name",
                        uid  => "sub",
                        sn   => "family_name",
                        mail => "email"
                    }
                },
                oidcServiceMetaDataBackChannelURI => 'blogout',
                oidcOPMetaDataOptions             => {
                    myop => {
                        oidcOPMetaDataOptionsCheckJWTSignature => 1,
                        oidcOPMetaDataOptionsJWKSTimeout       => 0,
                        oidcOPMetaDataOptionsClientSecret      => "rpsecret",
                        oidcOPMetaDataOptionsScope        => "openid profile",
                        oidcOPMetaDataOptionsStoreIDToken => 0,
                        oidcOPMetaDataOptionsDisplay      => "",
                        oidcOPMetaDataOptionsClientID     => "rpid",
                        oidcOPMetaDataOptionsConfigurationURI =>
"https://auth.op.com/.well-known/openid-configuration",
                        oidcOPMetaDataOptionsAuthnEndpointAuthMethod => 'jws',
                        oidcOPMetaDataOptionsAuthnEndpointAuthSigAlg => 'HS256',
                        oidcOPMetaDataOptionsTokenEndpointAuthMethod =>
                          'client_secret_jwt',
                        oidcOPMetaDataOptionsAuthEndpointExtraParams => {
                            myparam => '42',
                            claims  =>
'{ "id_token": { "amr": { "essential": true } } }',
                        },
                    }
                },
                oidcServiceKeyIdSig => 'aabbcc',
                oidcOPMetaDataJWKS  => {
                    myop => $jwks,
                },
                oidcOPMetaDataJSON => {
                    myop => $metadata,
                }
            }
        }
    );
}
