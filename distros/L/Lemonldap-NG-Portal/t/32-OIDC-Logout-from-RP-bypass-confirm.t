use warnings;
use Test::More;
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

my $debug = 'error';
my ( $op, $rp, $res );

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

&Lemonldap::NG::Handler::Main::cfgNum( 0, 0 );
ok( $rp = register( 'rp', sub { rp( $jwks, $metadata ) } ), 'RP portal' );
count(1);

# Query RP for auth
ok( $res = $rp->_get( '/', accept => 'text/html' ), 'Unauth SP request' );
my $rpPdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
count(1);
my ( $url, $query ) =
  expectRedirection( $res, qr#http://auth.op.com(/oauth2/authorize)\?(.*)$# );

# Push request to OP
ok( $res = $op->_get( $url, query => $query, accept => 'text/html' ),
    "Push request to OP,         endpoint $url" );
count(1);
expectOK($res);

# Try to authenticate to IdP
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

ok(
    $res = $op->_get( '/oauth2/checksession.html', accept => 'text.html' ),
    'Check session,      endpoint /oauth2/checksession.html'
);
count(1);
expectOK($res);
ok( getHeader( $res, 'Content-Security-Policy' ) !~ /frame-ancestors/,
    ' Frame can be embedded' )
  or explain( $res->[1],
    'Content-Security-Policy does not contain a frame-ancestors' );
count(1);

# Verify UTF-8
ok( getSession($spId)->data->{cn} eq 'Frédéric Accents', 'UTF-8 values' )
  or explain( $res, 'cn => Frédéric Accents' );
count(1);

# Connect two more RPs whose front-channel logout host contains a CSP
# delimiter (#3861)
foreach my $client (qw(rp2 rp3)) {
    my $code = codeAuthorize(
        $op, $idpId,
        {
            response_type => 'code',
            scope         => 'openid',
            client_id     => $client,
            state         => 'af0ifjsldkj',
            redirect_uri  => "http://auth.$client.com/cb",
        }
    );
    ok( $code, "Got code for $client" );
    count(1);
    expectOK( codeGrant( $op, $client, $code, "http://auth.$client.com/cb" ) );
}

# Logout initiated by RP
$url   = '/';
$query = 'logout=1';
ok(
    $res = $rp->_get(
        $url,
        query  => $query,
        accept => 'text/html',
        cookie => "lemonldap=$spId",
    ),
    'Call logout from RP'
);
count(1);

# lemonldap cookie set to "0"
$spId = expectCookie( $res, 'lemonldap' );
ok( $spId eq "0", 'Test empty cookie on RP' );
count(1);

# forward logout to OP
( $url, $query ) =
  expectRedirection( $res, qr#^http://auth.op.com(/.*)\?(.*)$# );

like( $query, qr/id_token_hint=/, "Found ID Token hint" );
count(1);

ok(
    $res = $op->_get(
        $url,
        query  => $query,
        accept => 'text/html',
        cookie => "lemonldap=$idpId",
    ),
    'Forward logout to OP'
);
count(1);

# confirmation form is bypassed

expectOK($res);

# The RP logout URL contains HTML special characters: they must be escaped
ok(
    $res->[2]->[0] =~
m#<iframe.*?src="http://auth.rp.com/oidc/logout\?a=1&amp;b=&quot;&gt;&lt;span id=&quot;injected&quot;&gt;"#,
    'Found RP logout iframe, with an HTML-escaped URL'
) or explain( $res->[2]->[0], 'Escaped logout URL' );
ok(
    $res->[2]->[0] !~ m#<span id="injected">#,
    'RP logout URL is not interpreted as HTML'
);
count(2);

# Only valid iframe hosts go into the CSP child-src (#3861)
my @iframes = ( $res->[2]->[0] =~ /<iframe/g );
is( scalar @iframes, 3, 'Found 3 RP logout iframes' );
my $csp = getHeader( $res, 'Content-Security-Policy' );
my ($childSrc) = ( $csp =~ /child-src ([^;]*);/ );
like(
    $childSrc,
    qr#(?:^| )http://auth\.rp\.com(?: |$)#,
    'Valid RP logout host in CSP child-src'
);
like( $childSrc, qr/'self'/, "CSP child-src contains 'self'" );
unlike( $csp, qr/rp[23]|report-uri/, 'Bad RP logout hosts not in CSP' )
  or explain( $csp, 'No rp2 nor rp3' );
count(4);

# Test if logout is done
ok(
    $res = $op->_get(
        '/', cookie => "lemonldap=$idpId",
    ),
    'Test if user is reject on IdP'
);
count(1);
expectReject($res);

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
                        oidcRPMetaDataOptionsIDTokenExpiration => 3600,
                        oidcRPMetaDataOptionsClientID          => "rpid",
                        oidcRPMetaDataOptionsIDTokenSignAlg    => "HS512",
                        oidcRPMetaDataOptionsBypassConsent     => 0,
                        oidcRPMetaDataOptionsClientSecret      => "rpsecret",
                        oidcRPMetaDataOptionsUserIDAttr        => "",
                        oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                        oidcRPMetaDataOptionsLogoutUrl             =>
'http://auth.rp.com/oidc/logout?a=1&b="><span id="injected">',
                        oidcRPMetaDataOptionsLogoutType             => 'front',
                        oidcRPMetaDataOptionsLogoutSessionRequired  => 0,
                        oidcRPMetaDataOptionsLogoutBypassConfirm    => 1,
                        oidcRPMetaDataOptionsPostLogoutRedirectUris =>
                          "http://auth.rp.com/oauth2/rlogoutreturn",
                        oidcRPMetaDataOptionsRedirectUris =>
                          'http://auth.rp.com/?openidconnectcallback=1',
                    },

                    # Logout hosts which would end the CSP directive or policy
                    map {
                        my ( $client, $sep ) = @$_;
                        (
                            $client => {
                                oidcRPMetaDataOptionsDisplayName    => $client,
                                oidcRPMetaDataOptionsClientID       => $client,
                                oidcRPMetaDataOptionsClientSecret   => $client,
                                oidcRPMetaDataOptionsIDTokenSignAlg => 'RS256',
                                oidcRPMetaDataOptionsBypassConsent  => 1,
                                oidcRPMetaDataOptionsUserIDAttr     => '',
                                oidcRPMetaDataOptionsLogoutUrl      =>
                                  "http://auth.$client.com${sep}report-uri/l",
                                oidcRPMetaDataOptionsLogoutType => 'front',
                                oidcRPMetaDataOptionsLogoutSessionRequired => 0,
                                oidcRPMetaDataOptionsRedirectUris          =>
                                  "http://auth.$client.com/cb",
                            }
                        )
                    } ( [ rp2 => ';' ], [ rp3 => ',' ] )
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
                        oidcOPMetaDataOptionsClientSecret      => "rpsecret",
                        oidcOPMetaDataOptionsScope        => "openid profile",
                        oidcOPMetaDataOptionsStoreIDToken => 1,
                        oidcOPMetaDataOptionsDisplay      => "",
                        oidcOPMetaDataOptionsClientID     => "rpid",
                        oidcOPMetaDataOptionsConfigurationURI =>
                          "https://auth.op.com/.well-known/openid-configuration"
                    }
                },
                oidcOPMetaDataJWKS => {
                    op => $jwks,
                },
                oidcOPMetaDataJSON => {
                    op => $metadata,
                }
            }
        }
    );
}
