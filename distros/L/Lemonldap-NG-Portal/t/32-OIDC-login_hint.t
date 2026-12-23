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

my $op;
ok( $op = op(), 'OP portal' );

my $res = authorize(
    $op, '',
    {
        response_type => "code",
        scope         => "openid profile email address extrascope",
        client_id     => "rpid",
        state         => "af0ifjsldkj",
        redirect_uri  => "http://rp.com/",
        login_hint    => 'rtyler',
    }
);

ok( $res->[2]->[0] =~ /value="rtyler"/, 'Form is filled' );

# login_hint must be escaped on the IdP choice page (#3878)
ok( $res = $op->_get('/oauth2/jwks'), 'Get JWKS' );
my $jwks = $res->[2]->[0];
ok( $res = $op->_get('/.well-known/openid-configuration'), 'Get metadata' );
my $metadata = $res->[2]->[0];

&Lemonldap::NG::Handler::Main::cfgNum( 0, 0 );
my $proxy;
ok( $proxy = proxy( $jwks, $metadata ), 'Proxy portal (OP + RP)' );

$res = authorize(
    $proxy, '',
    {
        response_type => "code",
        scope         => "openid profile email",
        client_id     => "rpid",
        state         => "af0ifjsldkj",
        redirect_uri  => "http://rp.com/",
        login_hint    => '"><b>injected</b>',
    }
);
ok( $res->[2]->[0] =~ /idploop/, 'IdP choice page is displayed' )
  or explain( $res->[2]->[0], 'idpchoice' );
ok(
    $res->[2]->[0] =~
      m#name="login_hint" value="&quot;&gt;&lt;b&gt;injected&lt;/b&gt;"#,
    'login_hint is escaped'
) or explain( $res->[2]->[0], 'escaped login_hint' );
ok( $res->[2]->[0] !~ m#<b>injected</b>#, 'No HTML injection' );

$res = authorize(
    $proxy, '',
    {
        response_type => "code",
        scope         => "openid profile email",
        client_id     => "rpid",
        state         => "af0ifjsldkj",
        redirect_uri  => "http://rp.com/",
        login_hint    => 'rtyler',
    }
);
ok( $res->[2]->[0] =~ m#name="login_hint" value="rtyler"#,
    'Plain login_hint is kept' );

clean_sessions();
done_testing();

sub op {
    return LLNG::Manager::Test->new( {
            ini => {
                domain                          => 'op.com',
                portal                          => 'http://auth.op.com/',
                authentication                  => 'Demo',
                userDB                          => 'Same',
                issuerDBOpenIDConnectActivation => 1,
                oidcRPMetaDataExportedVars      => {
                    rp => {
                        email       => "mail",
                        family_name => "extract_sn",
                        name        => "cn",
                    }
                },
                oidcServiceAllowAuthorizationCodeFlow => 1,
                oidcRPMetaDataOptions                 => {
                    rp => {
                        oidcRPMetaDataOptionsDisplayName       => "RP",
                        oidcRPMetaDataOptionsIDTokenExpiration => 3600,
                        oidcRPMetaDataOptionsClientID          => "rpid",
                        oidcRPMetaDataOptionsIDTokenSignAlg    => "RS256",
                        oidcRPMetaDataOptionsBypassConsent     => 1,
                        oidcRPMetaDataOptionsClientSecret      => "rpid",
                        oidcRPMetaDataOptionsUserIDAttr        => "custom_sub",
                        oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
                        oidcRPMetaDataOptionsRedirectUris => 'http://rp.com/',
                    }
                },
                oidcServicePrivateKeySig => oidc_key_op_private_sig,
                oidcServicePublicKeySig  => oidc_cert_op_public_sig,
            }
        }
    );
}

sub proxy {
    my ( $jwks, $metadata ) = @_;
    my %opOptions = (
        oidcOPMetaDataOptionsCheckJWTSignature => 1,
        oidcOPMetaDataOptionsJWKSTimeout       => 0,
        oidcOPMetaDataOptionsClientSecret      => "proxysecret",
        oidcOPMetaDataOptionsScope             => "openid profile",
        oidcOPMetaDataOptionsClientID          => "proxyid",
    );
    return LLNG::Manager::Test->new( {
            ini => {
                domain                          => 'proxy.com',
                portal                          => 'http://auth.proxy.com/',
                authentication                  => 'OpenIDConnect',
                userDB                          => 'Same',
                issuerDBOpenIDConnectActivation => 1,
                oidcServiceAllowAuthorizationCodeFlow => 1,
                oidcRPMetaDataOptions                 => {
                    rp => {
                        oidcRPMetaDataOptionsDisplayName  => "RP",
                        oidcRPMetaDataOptionsClientID     => "rpid",
                        oidcRPMetaDataOptionsClientSecret => "rpid",
                        oidcRPMetaDataOptionsRedirectUris => 'http://rp.com/',
                    }
                },
                oidcOPMetaDataOptions => {
                    op  => {%opOptions},
                    op2 => {%opOptions},
                },
                oidcOPMetaDataJWKS => {
                    op  => $jwks,
                    op2 => $jwks,
                },
                oidcOPMetaDataJSON => {
                    op  => $metadata,
                    op2 => $metadata,
                },
                oidcServicePrivateKeySig => oidc_key_op_private_sig,
                oidcServicePublicKeySig  => oidc_cert_op_public_sig,
            }
        }
    );
}
