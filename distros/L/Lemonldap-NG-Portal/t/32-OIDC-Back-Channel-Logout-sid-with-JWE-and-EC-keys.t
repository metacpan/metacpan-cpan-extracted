use lib 'inc';
use Test::More;
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use URI::Escape;
use Crypt::PK::ECC;

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

my $debug = 'error';
my ( $op, $rp, $res );

# Tokens sent by the OP to the RP
my %sent;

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
        count(1);
        if ( $req->method =~ /^post$/i ) {
            my $s = $req->content;
            if ( $url =~ /blogout/ and $s =~ /(?:^|&)logout_token=([^&]+)/ ) {
                $sent{logout} = uri_unescape($1);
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
        if ( $url =~ m#^/oauth2/token# ) {
            $sent{id_token} = from_json( $res->[2]->[0] )->{id_token};
        }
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
ok( $op = register( 'op', sub { op() } ), 'OP portal' );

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

# EC keys published by a RP without "alg"
{
    my $issuer =
      $op->p->loadedModules->{'Lemonldap::NG::Portal::Issuer::OpenIDConnect'};
    my $ecJwk = Crypt::PK::ECC->new( \( oidc_key_op_public_ec_sig() ) )
      ->export_key_jwk( 'public', 1 );
    ok(
        $issuer->load_rp(
            confKey => 'ecnoalg',
            options => {
                oidcRPMetaDataOptionsClientID => 'ecnoalg',
                oidcRPMetaDataOptionsJwks     => {
                    keys =>
                      [ { %$ecJwk, use => 'sig' }, { %$ecJwk, use => 'enc' }, ]
                },
            },
        ),
        'Load a RP publishing EC keys without "alg"'
    );
    is_deeply( [ keys %{ $issuer->rpEncKey->{ecnoalg}->{keys} || {} } ],
        ['ECDH-ES'], 'EC encryption key without "alg" is used with ECDH-ES' );
    is( $issuer->rpSigKey->{ecnoalg}->{keys}->[0]->{alg},
        'ES256', 'EC signature key without "alg" is used with ES256' );
    count(3);
}

&Lemonldap::NG::Handler::Main::cfgNum( 0, 0 );
ok( $rp = register( 'rp', sub { rp( $jwks, $metadata ) } ), 'RP portal' );
count(1);

# The RP publishes its EC encryption key with an algorithm usable with it,
# although oidcServiceEncAlgorithmAlg is left to its default (RSA-OAEP)
ok( $res = $rp->_get('/oauth2/jwks'), 'Get RP JWKS' );
my ($rpEncKey) = grep { $_->{use} eq 'enc' } @{ expectJSON($res)->{keys} };
is( $rpEncKey->{alg}, 'ECDH-ES',
    'RP EC encryption key is published for ECDH-ES' );
count(2);
{
    my $rpOidc = $rp->p->_authentication;
    my @logs;
    {

        package t::CaptureLogger;
        sub new { bless {}, shift }
        foreach my $level (qw(error warn notice info debug)) {
            no strict 'refs';
            *$level = sub { push @logs, [ $level, $_[1] ] };
        }
    }
    my $origLogger = $rpOidc->logger;
    $rpOidc->logger( t::CaptureLogger->new );
    local $rpOidc->conf->{oidcServiceEncAlgorithmAlg} = 'ECDH-ES+A128KW';
    is( $rpOidc->_encKeyAlg('EC'),
        'ECDH-ES+A128KW', 'ECDH-ES+A128KW is kept for an EC key' );
    is( $rpOidc->_encKeyAlg('RSA'),
        'RSA-OAEP', 'ECDH-ES+A128KW is replaced by RSA-OAEP for a RSA key' );
    ok( (
            grep {
                      $_->[0] eq 'warn'
                  and $_->[1] =~ /ECDH-ES\+A128KW can't be used with the RSA/
            } @logs
        ),
        '  a warning is logged'
    ) or explain( \@logs );
    $rpOidc->conf->{oidcServiceEncAlgorithmAlg} = 'RSA-OAEP-256';
    is( $rpOidc->_encKeyAlg('RSA'),
        'RSA-OAEP-256', 'RSA-OAEP-256 is kept for a RSA key' );
    is( $rpOidc->_encKeyAlg('EC'),
        'ECDH-ES', 'RSA-OAEP-256 is replaced by ECDH-ES for an EC key' );
    $rpOidc->logger($origLogger);
    count(5);
}

# Reload OP so it can fetch RP's JWKS
withHandler( 'op', sub { $op->p->HANDLER->checkConf(1) } );

# Query RP for auth
ok( $res = $rp->_get( '/', accept => 'text/html' ), 'Unauth RP request' );
my $rpPdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
count(1);
my ( $url, $query ) =
  expectRedirection( $res, qr#http://auth.op.com(/oauth2/authorize)\?(.*)$# );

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
checkJwe( $sent{id_token}, 'ID token' );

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
checkJwe( $sent{logout}, 'Logout token' );

clean_sessions();
done_testing( count() );

sub checkJwe {
    my ( $token, $name ) = @_;
    my @parts = split /\./, ( $token // '' ), -1;
    is( scalar(@parts), 5, "$name is encrypted" );
    is(
        ( Lemonldap::NG::Common::JWT::getJWTHeader( $token // '' ) || {} )
          ->{alg},
        'ECDH-ES',
        "$name is encrypted with ECDH-ES"
    );
    count(2);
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
                        oidcRPMetaDataOptionsDisplayName  => "RP",
                        oidcRPMetaDataOptionsClientID     => "rpid",
                        oidcRPMetaDataOptionsClientSecret => "rpsecret",
                        oidcRPMetaDataOptionsAccessTokenEncKeyMgtAlg =>
                          'ECDH-ES',
                        oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                        oidcRPMetaDataOptionsIDTokenSignAlg        => "ES256",
                        oidcRPMetaDataOptionsIdTokenEncKeyMgtAlg   => 'ECDH-ES',
                        oidcRPMetaDataOptionsBypassConsent         => 0,
                        oidcRPMetaDataOptionsUserIDAttr            => "",
                        oidcRPMetaDataOptionsUserInfoSignAlg       => 'ES256',
                        oidcRPMetaDataOptionsUserInfoEncKeyMgtAlg  => 'ECDH-ES',
                        oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                        oidcRPMetaDataOptionsLogoutUrl             =>
                          'http://auth.rp.com/oauth2/blogout',
                        oidcRPMetaDataOptionsLogoutType            => 'back',
                        oidcRPMetaDataOptionsLogoutSessionRequired => 1,
                        oidcRPMetaDataOptionsLogoutEncKeyMgtAlg    => 'ECDH-ES',
                        oidcRPMetaDataOptionsRedirectUris          =>
                          'http://auth.rp.com/?openidconnectcallback=1',
                        oidcRPMetaDataOptionsJwksUri =>
                          'http://auth.rp.com/oauth2/jwks',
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
                oidcServicePrivateKeySig => &oidc_key_op_private_ec_sig,
                oidcServicePublicKeySig  => &oidc_key_op_public_ec_sig,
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
                    op => {
                        cn   => "name",
                        uid  => "sub",
                        sn   => "family_name",
                        mail => "email"
                    }
                },
                oidcServiceMetaDataBackChannelURI => 'blogout',
                oidcOPMetaDataOptions             => {
                    op => {
                        oidcOPMetaDataOptionsCheckJWTSignature => 1,
                        oidcOPMetaDataOptionsJWKSTimeout       => 0,
                        oidcOPMetaDataOptionsClientSecret      => "rpsecret",
                        oidcOPMetaDataOptionsScope        => "openid profile",
                        oidcOPMetaDataOptionsStoreIDToken => 0,
                        oidcOPMetaDataOptionsDisplay      => "",
                        oidcOPMetaDataOptionsClientID     => "rpid",
                        oidcOPMetaDataOptionsConfigurationURI =>
                          "https://auth.op.com/.well-known/openid-configuration"
                    }
                },
                oidcServicePrivateKeyEnc => &oidc_key_op_private_ec_sig,
                oidcServicePublicKeyEnc  => &oidc_key_op_public_ec_sig,
                oidcServiceKeyIdEnc      => 'aabbcc',
                oidcOPMetaDataJWKS       => {
                    op => $jwks,
                },
                oidcOPMetaDataJSON => {
                    op => $metadata,
                },
            }
        }
    );
}
