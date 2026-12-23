use warnings;
use Test::More;
use strict;
use LWP::Protocol::PSGI;
use Plack::Request;

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

# The portal requests request_uri, the RP JWKS and the back-channel logout
# URL itself. For a dynamically registered RP (key "register-..."), whose
# URLs were chosen by an anonymous client, it must not follow a redirection,
# which could lead to an internal host (#3838). For an RP configured by an
# administrator, redirections are still followed

my %hits;
LWP::Protocol::PSGI->register(
    sub {
        my $req = Plack::Request->new(@_);
        my ( $host, $path ) = ( $req->uri->host, $req->uri->path );
        $hits{"$host$path"}++;
        if ( $host eq 'public.example.com' ) {
            return [
                $req->method eq 'POST' ? 307 : 302,
                [ Location => "http://internal.example.com$path" ], []
            ];
        }
        return [ 200, [ 'Content-Type' => 'text/plain' ], ['internal'] ];
    }
);

sub rp {
    my ( $id, %opts ) = @_;
    return {
        oidcRPMetaDataOptionsDisplayName           => $id,
        oidcRPMetaDataOptionsClientID              => $id,
        oidcRPMetaDataOptionsClientSecret          => $id,
        oidcRPMetaDataOptionsIDTokenSignAlg        => "RS256",
        oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
        oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
        oidcRPMetaDataOptionsBypassConsent         => 1,
        oidcRPMetaDataOptionsRedirectUris          => 'http://rp.example.com/',
        %opts,
    };
}

# Each RP exists twice: configured by an administrator, and dynamically
# registered (its key starts with "register-")
my %rps = map {
    my $p = $_;
    (
        "${p}rpreq" => rp(
            "${p}rpreq",
            oidcRPMetaDataOptionsRequestUris =>
              "http://public.example.com/${p}rpreq/request.jwt",
        ),
        "${p}rpjwks" => rp(
            "${p}rpjwks",
            oidcRPMetaDataOptionsJwksUri =>
              "http://public.example.com/${p}rpjwks/jwks",
        ),
        "${p}rpbc" => rp(
            "${p}rpbc",
            oidcRPMetaDataOptionsLogoutType => 'back',
            oidcRPMetaDataOptionsLogoutUrl  =>
              "http://public.example.com/${p}rpbc/logout",
        ),
    )
} ( '', 'register-1-' );

my $op = LLNG::Manager::Test->new( {
        ini => {
            domain                                => 'op.com',
            portal                                => 'http://auth.op.com/',
            authentication                        => 'Demo',
            userDB                                => 'Same',
            issuerDBOpenIDConnectActivation       => 1,
            oidcServiceMetaDataIssuer             => 'http://auth.op.com',
            oidcServiceAllowAuthorizationCodeFlow => 1,
            oidcServicePrivateKeySig              => oidc_key_op_private_sig(),
            oidcServicePublicKeySig               => oidc_cert_op_public_sig(),
            oidcRPMetaDataExportedVars            =>
              { map { ( $_ => { email => "mail" } ) } keys %rps },
            oidcRPMetaDataOptions => \%rps,
        }
    }
);

my $id = login( $op, 'french' );

my %authorize = (
    response_type => 'code',
    scope         => 'openid',
    state         => 'xyz',
    redirect_uri  => 'http://rp.example.com/',
);

foreach my $suffix ( '', 'register-1-' ) {
    my $dyn  = $suffix ? 1               : 0;
    my $kind = $dyn    ? 'registered RP' : 'configured RP';

    # Redirection followed or not
    my $redirected = sub {
        my ( $path, $msg ) = @_;
        if ($dyn) {
            ok( !$hits{"internal.example.com$path"},
                "$kind: $msg not followed" );
        }
        else {
            ok( $hits{"internal.example.com$path"}, "$kind: $msg followed" );
        }
    };

    subtest "request_uri, $kind" => sub {
        my $rp = "${suffix}rpreq";
        authorize(
            $op, $id,
            {
                %authorize,
                client_id   => $rp,
                request_uri => "http://public.example.com/$rp/request.jwt",
            }
        );
        ok( $hits{"public.example.com/$rp/request.jwt"},
            'request_uri requested' );
        $redirected->( "/$rp/request.jwt", 'redirection' );
    };

    subtest "RP JWKS, $kind" => sub {
        my $rp = "${suffix}rpjwks";
        authorize( $op, $id, { %authorize, client_id => $rp } );
        ok( $hits{"public.example.com/$rp/jwks"}, 'jwks_uri requested' );
        $redirected->( "/$rp/jwks", 'redirection' );
    };
}

subtest 'back-channel logout' => sub {
    foreach my $rp (qw(rpbc register-1-rpbc)) {
        my $code = codeAuthorize( $op, $id, { %authorize, client_id => $rp } );
        ok( $code, "$rp: code issued" );
        expectJSON( codeGrant( $op, $rp, $code, 'http://rp.example.com/' ) );
    }
    $op->_get( '/', query => 'logout=1', cookie => "lemonldap=$id" );
    ok(
        $hits{'public.example.com/rpbc/logout'},
        'configured RP: logout URL requested'
    );
    ok(
        $hits{'internal.example.com/rpbc/logout'},
        'configured RP: POST redirection followed'
    );
    ok( $hits{'public.example.com/register-1-rpbc/logout'},
        'registered RP: logout URL requested' );
    ok(
        !$hits{'internal.example.com/register-1-rpbc/logout'},
        'registered RP: POST redirection not followed'
    );
};

clean_sessions();
done_testing();
