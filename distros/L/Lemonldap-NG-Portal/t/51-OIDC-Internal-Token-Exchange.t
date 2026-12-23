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

sub checkJWT {
    my ($access_token) = @_;
    my $payload = expectJWT(
        $access_token,
        iss       => "http://auth.op.com/",
        name      => "Frédéric Accents",
        sub       => "french",
        scope     => "openid profile email",
        client_id => "rpid",
    );
    ok( grep { $_ eq "rpid" } @{ $payload->{aud} }, "rpid is in audience" );
    ok( grep { $_ eq "urn:extra2" } @{ $payload->{aud} },
        "additional audience found" );
    ok( grep { $_ eq "http://my.extra.audience/test" } @{ $payload->{aud} },
        "additional audience found" );
    cmp_ok( $payload->{exp}, ">", time + 1800, "Expiration date sanity check" );
    cmp_ok( $payload->{exp}, "<", time + 7200, "Expiration date sanity check" );
}

# Return the JWT payload for JWT access tokens, the introspection response
# for opaque access tokens
sub tokenPayload {
    my ( $op, $token, $client_id ) = @_;
    return getJWTPayload($token)
      || expectJSON( introspect( $op, $client_id, $token ) );
}

# Full test case
sub runTest {
    my ( $op, $jwt ) = @_;

    Time::Fake->reset;
    my ( $res, $query );
    my $idpId = login( $op, "french" );

    my $code = codeAuthorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid profile email",
            client_id     => "rpid",
            state         => "af0ifjsldkj",
            redirect_uri  => "http://test/"
        }
    );

    my $json = expectJSON( codeGrant( $op, "rpid", $code, "http://test/" ) );
    my $access_token = $json->{access_token};
    checkJWT($access_token) if ($jwt);
    my $refresh_token = $json->{refresh_token};
    my $id_token      = $json->{id_token};
    ok( $access_token,  "Got access token" );
    ok( $refresh_token, "Got refresh token" );
    ok( $id_token,      "Got ID token" );

    # Get a new access token from the refresh token
    $json = expectJSON( refreshGrant( $op, "rpid", $refresh_token ) );
    $access_token  = $json->{access_token};
    $refresh_token = $json->{refresh_token} || $refresh_token;
    ok( $access_token, "Got access token from refresh token" );
    checkJWT($access_token) if ($jwt);

    # A token obtained normally must not contain an act claim
    my $plain_payload = tokenPayload( $op, $access_token, 'rpid' );
    ok( !$plain_payload->{act}, 'normal access token has no act claim' );

    # A token exchanged for oneself is not a delegation
    my $self_res = tokenExchange(
        $op, 'rpid',
        subject_token        => $access_token,
        audience             => 'rpid',
        scope                => 'openid profile email',
        subject_token_type   =>
          'urn:ietf:params:oauth:token-type:access_token',
        requested_token_type =>
          'urn:ietf:params:oauth:token-type:access_token',
    );
    is( $self_res->[0], 200, 'Self token exchange accepted' );
    my $self_json = expectJSON($self_res);
    my $self_payload =
      tokenPayload( $op, $self_json->{access_token}, 'rpid' );
    ok( !$self_payload->{act}, 'self token exchange has no act claim' );

    # Use access_token to get an access token for rp2
    $query = buildForm( {
            grant_type    => 'urn:ietf:params:oauth:grant-type:token-exchange',
            client_id     => 'rpid',
            subject_token => $access_token,
            audience      => 'rpid2',
            scope         => 'openid profile email',
            subject_token_type =>
              'urn:ietf:params:oauth:token-type:access_token',
            requested_token_type =>
              'urn:ietf:params:oauth:token-type:access_token',
        }
    );

    ok(
        $res = $op->_post(
            '/oauth2/token', IO::String->new($query),
            accept => 'application/json',
            length => length($query),
            custom =>
              { HTTP_AUTHORIZATION => "Basic " . encode_base64("rpid:rpid"), }
        ),
        'Call /token with Matrix token'
    );

    # Refresh access token
    $json = expectJSON($res);
    is(
        getHeader( $res, 'Content-Length' ),
        length( $res->[2]->[0] ),
        'Content-Length matches the body'
    );
    $access_token  = $json->{access_token};
    $id_token      = $json->{id_token};
    $refresh_token = $json->{refresh_token};
    ok( $access_token,  "Got refreshed Access token" );
    ok( $id_token,      "Got refreshed ID token" );
    ok( $refresh_token, "Got new refresh_token" );

    # RFC 8693 section 4.1: the exchanging client is the actor
    my $exchanged_payload = tokenPayload( $op, $access_token, 'rpid2' );
    is( $exchanged_payload->{act}->{sub}, 'rpid',
        'act claim identifies the exchanging client' );

    # A self-exchange must keep the existing delegation chain
    my $self_deleg_res = tokenExchange(
        $op, 'rpid2',
        subject_token        => $access_token,
        audience             => 'rpid2',
        scope                => 'openid profile email',
        subject_token_type   =>
          'urn:ietf:params:oauth:token-type:access_token',
        requested_token_type =>
          'urn:ietf:params:oauth:token-type:access_token',
    );
    is( $self_deleg_res->[0], 200,
        'Self exchange of a delegated token accepted' );
    my $self_deleg_json = expectJSON($self_deleg_res);
    my $self_deleg_payload =
      tokenPayload( $op, $self_deleg_json->{access_token}, 'rpid2' );
    is_deeply(
        $self_deleg_payload->{act},
        { sub => 'rpid' },
        'self exchange keeps the existing act claim'
    );

    my $id_token_payload = id_token_payload($id_token);
    is( $id_token_payload->{sub}, 'french', 'Found sub in ID token' );
    is(
        $id_token_payload->{name},
        'Frédéric Accents',
        'Found claim in ID token'
    );
    ok( ( grep { $_ eq "rpid2" } @{ $id_token_payload->{aud} } ),
        "rpid2 is in audience" );

    $json = expectJSON( getUserinfo( $op, $access_token ) );

    ok( $json->{'sub'} eq "french",            'Got User Info' );
    ok( $json->{'name'} eq "Frédéric Accents", 'Got User Info' );

    # Exchange the exchanged token again to check the delegation chain
    my $chain_res = tokenExchange(
        $op, 'rpid2',
        subject_token        => $access_token,
        audience             => 'rpid3',
        scope                => 'openid profile email',
        subject_token_type   =>
          'urn:ietf:params:oauth:token-type:access_token',
        requested_token_type =>
          'urn:ietf:params:oauth:token-type:access_token',
    );
    is( $chain_res->[0], 200, 'Token exchange with delegation chain accepted' );
    my $chain_json = expectJSON($chain_res);
    my $chain_payload =
      tokenPayload( $op, $chain_json->{access_token}, 'rpid3' );
    is_deeply(
        $chain_payload->{act},
        { sub => 'rpid2', act => { sub => 'rpid' } },
        'act claim contains the delegation chain'
    );

    # Skip ahead in time again
    Time::Fake->offset("+4h");

    # Verify access token is rejected
    $res = getUserinfo( $op, $access_token );
    is( $res->[0], 401, "Access token rejected" );
}

# Token exchange with an access token obtained from an offline refresh token
sub runOfflineTest {
    my ( $op, $jwt ) = @_;

    Time::Fake->reset;
    my $idpId = login( $op, "french" );

    my $code = codeAuthorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid profile email offline_access",
            client_id     => "rpid",
            state         => "af0ifjsldkj",
            redirect_uri  => "http://test/"
        }
    );

    my $json = expectJSON( codeGrant( $op, "rpid", $code, "http://test/" ) );
    my $refresh_token = $json->{refresh_token};
    ok( $refresh_token, "Got offline refresh token" );

    # Get a new access token from the offline refresh token
    $json = expectJSON( refreshGrant( $op, "rpid", $refresh_token ) );
    my $access_token = $json->{access_token};
    ok( $access_token, "Got access token from offline refresh token" );
    checkJWT($access_token) if ($jwt);

    # Use this access token as subject_token
    my $res = tokenExchange(
        $op, "rpid",
        subject_token        => $access_token,
        audience             => 'rpid2',
        scope                => 'openid profile email',
        subject_token_type   =>
          'urn:ietf:params:oauth:token-type:access_token',
        requested_token_type =>
          'urn:ietf:params:oauth:token-type:access_token',
    );
    is( $res->[0], 200, "Token exchange accepted offline access token" );
    $json = expectJSON($res);
    ok( $json->{access_token}, "Got exchanged access token" );
    ok( $json->{id_token},     "Got exchanged ID token" );
    ok( $json->{refresh_token}, "Got exchanged refresh token" );
    my $exchangedRefreshToken = $json->{refresh_token};

    my $exchanged_payload =
      tokenPayload( $op, $json->{access_token}, 'rpid2' );
    is( $exchanged_payload->{act}->{sub}, 'rpid',
        'act claim identifies the exchanging client (offline)' );

    # The act claim must survive a refresh of the exchanged token
    my $exchanged_refresh_token = $json->{refresh_token};
    my $refresh_res =
      refreshGrant( $op, 'rpid2', $exchanged_refresh_token );
    my $refresh_json = expectJSON($refresh_res);
    my $refresh_payload =
      tokenPayload( $op, $refresh_json->{access_token}, 'rpid2' );
    is( $refresh_payload->{act}->{sub}, 'rpid',
        'act claim survives refresh of exchanged token' );

    $json = expectJSON( getUserinfo( $op, $json->{access_token} ) );
    is( $json->{sub}, 'french', 'Got User Info with exchanged token' );

    # The subject token is not tied to a SSO session: the exchanged refresh
    # token is handled as an offline one by the target
    $json = expectJSON( refreshGrant( $op, "rpid2", $exchangedRefreshToken ) );
    ok( $json->{access_token},
        "Exchanged offline refresh token usable by the target" );
    $json = expectJSON( getUserinfo( $op, $json->{access_token} ) );
    is( $json->{sub}, 'french', 'Got User Info with refreshed token' );
}

my $baseConfig = {
    ini => {
        domain                          => 'op.com',
        portal                          => 'http://auth.op.com/',
        authentication                  => 'Demo',
        userDB                          => 'Same',
        issuerDBOpenIDConnectActivation => 1,
        oidcRPMetaDataExportedVars      => {
            rp => {
                email       => "mail",
                family_name => "cn",
                name        => "cn",
            },
            rp1 => {
                email       => "mail",
                family_name => "cn",
                name        => "cn",
            },
            rp2 => {
                email       => "mail",
                family_name => "cn",
                name        => "cn",
            },
        },
        oidcRPMetaDataOptions => {
            rp => {
                oidcRPMetaDataOptionsDisplayName         => "RP",
                oidcRPMetaDataOptionsClientID            => "rpid",
                oidcRPMetaDataOptionsAllowOffline        => 1,
                oidcRPMetaDataOptionsIDTokenSignAlg      => "HS512",
                oidcRPMetaDataOptionsAccessTokenSignAlg  => "RS512",
                oidcRPMetaDataOptionsAccessTokenClaims   => 1,
                oidcRPMetaDataOptionsClientSecret        => "rpid",
                oidcRPMetaDataOptionsUserIDAttr          => "",
                oidcRPMetaDataOptionsBypassConsent       => 1,
                oidcRPMetaDataOptionsRefreshToken        => 1,
                oidcRPMetaDataOptionsIDTokenForceClaims  => 1,
                oidcRPMetaDataOptionsAdditionalAudiences =>
                  "http://my.extra.audience/test urn:extra2",
                oidcRPMetaDataOptionsRedirectUris => 'http://test/',
            },
            rp2 => {
                oidcRPMetaDataOptionsDisplayName         => "RP",
                oidcRPMetaDataOptionsClientID            => "rpid2",
                oidcRPMetaDataOptionsAllowOffline        => 1,
                oidcRPMetaDataOptionsIDTokenSignAlg      => "HS512",
                oidcRPMetaDataOptionsAccessTokenSignAlg  => "RS512",
                oidcRPMetaDataOptionsAccessTokenClaims   => 1,
                oidcRPMetaDataOptionsClientSecret        => "rpid2",
                oidcRPMetaDataOptionsUserIDAttr          => "",
                oidcRPMetaDataOptionsBypassConsent       => 1,
                oidcRPMetaDataOptionsRefreshToken        => 1,
                oidcRPMetaDataOptionsIDTokenForceClaims  => 1,
                oidcRPMetaDataOptionsAdditionalAudiences =>
                  "http://my.extra.audience/test urn:extra2",
                oidcRPMetaDataOptionsRedirectUris       => 'http://test/',
                oidcRPMetaDataOptionsTokenXAuthorizedRP => 'rp',
            },
            rp3 => {
                oidcRPMetaDataOptionsDisplayName        => "RP",
                oidcRPMetaDataOptionsClientID           => "rpid3",
                oidcRPMetaDataOptionsAllowOffline       => 1,
                oidcRPMetaDataOptionsIDTokenSignAlg     => "HS512",
                oidcRPMetaDataOptionsAccessTokenSignAlg => "RS512",
                oidcRPMetaDataOptionsAccessTokenClaims  => 1,
                oidcRPMetaDataOptionsClientSecret       => "rpid3",
                oidcRPMetaDataOptionsUserIDAttr         => "",
                oidcRPMetaDataOptionsBypassConsent      => 1,
                oidcRPMetaDataOptionsRefreshToken       => 1,
                oidcRPMetaDataOptionsIDTokenForceClaims => 1,
                oidcRPMetaDataOptionsRedirectUris       => 'http://test/',
                oidcRPMetaDataOptionsTokenXAuthorizedRP => 'rp2',
            }
        },
        oidcServicePrivateKeySig => oidc_key_op_private_sig,
        oidcServicePublicKeySig  => oidc_cert_op_public_sig,
    }
};

my $op = LLNG::Manager::Test->new($baseConfig);
runTest($op);
runOfflineTest($op);

# RFC 8693 section 2.1 and RFC 8707 section 2 allow several audience and
# resource parameters
subtest "Several targets in a token exchange request" => sub {
    Time::Fake->reset;
    my $idpId = login( $op, "french" );
    my $code  = codeAuthorize(
        $op, $idpId,
        {
            response_type => "code",
            scope         => "openid profile email",
            client_id     => "rpid",
            state         => "af0ifjsldkj",
            redirect_uri  => "http://test/"
        }
    );
    my $json = expectJSON( codeGrant( $op, "rpid", $code, "http://test/" ) );
    my $access_token = $json->{access_token};
    ok( $access_token, "Got access token" );

    my $query = buildForm( {
            grant_type    => 'urn:ietf:params:oauth:grant-type:token-exchange',
            subject_token => $access_token,
            subject_token_type =>
              'urn:ietf:params:oauth:token-type:access_token',
            scope => 'openid',
        }
    );

    my $exchange = sub {
        my ($targets) = @_;
        my $q = "$query&$targets";
        return $op->_post(
            '/oauth2/token', IO::String->new($q),
            accept => 'application/json',
            length => length($q),
            custom =>
              { HTTP_AUTHORIZATION => "Basic " . encode_base64("rpid:rpid"), }
        );
    };

    # Audience of the ID token issued by an accepted exchange
    my $audienceOf = sub {
        my ($res) = @_;
        my $json = expectJSON($res);
        return id_token_payload( $json->{id_token} )->{aud};
    };
    my $has = sub {
        my ( $aud, $value ) = @_;
        return scalar grep { $_ eq $value } @$aud;
    };
    my $aud;

    # RFC 8693 section 2.2.2: two different audiences cannot be served. The
    # requested values are not copied into error_description
    my $res = $exchange->("audience=rpid2&audience=rpid3");
    expectReject( $res, 400, "invalid_target" );
    is(
        JSON::from_json( $res->[2]->[0] )->{error_description},
        'several audiences requested',
        'Requested values not copied into error_description'
    );

    # The same audience twice is one target, empty values are ignored
    $aud = $audienceOf->( $exchange->("audience=rpid2&audience=rpid2") );
    ok( $has->( $aud, 'rpid2' ), "Repeated identical audience accepted" );
    $aud = $audienceOf->( $exchange->("audience=&audience=rpid2") );
    ok( $has->( $aud, 'rpid2' ), "Empty audience ignored" );

    # client_secret_basic: a client_id parameter must not choose the target
    $aud = $audienceOf->( $exchange->("client_id=rpid2&audience=rpid2") );
    ok( $has->( $aud, 'rpid2' ),
        'Target is the audience parameter, not the client_id parameter' );
    ok( !$has->( $aud, 'rpid' ), 'Requesting RP is not the target' );

    # RFC 8707: resources that are audiences of the target are accepted
    $aud = $audienceOf->(
        $exchange->("audience=rpid2&resource=urn:extra2&resource=rpid2") );
    ok( $has->( $aud, 'rpid2' ), "Allowed resources accepted" );

    # An unknown resource cannot be served, even with allowed ones
    expectReject(
        $exchange->(
                "audience=rpid2&resource=urn:extra2"
              . "&resource=https%3A%2F%2Funknown.example.com%2F"
        ),
        400,
        "invalid_target"
    );

    # Without audience, the target is the requesting RP
    $aud = $audienceOf->( $exchange->("resource=urn:extra2") );
    ok( $has->( $aud, 'rpid' ) && !$has->( $aud, 'rpid2' ),
        "Resource of the requesting RP accepted, target is the requesting RP" );
    expectReject( $exchange->("resource=https%3A%2F%2Funknown.example.com%2F"),
        400, "invalid_target" );
};

# The target errors must not prevent another token exchange plugin from
# handling its own requests
subtest "Target errors and other token exchange plugins" => sub {
    my $op = LLNG::Manager::Test->new( {
            %$baseConfig,
            ini => {
                %{ $baseConfig->{ini} },
                customPlugins => 't::TokenExchangeHookPlugin',
            }
        }
    );

    my $query = buildForm( {
            grant_type    => 'urn:ietf:params:oauth:grant-type:token-exchange',
            subject_token => 'custom-subject-token',
            scope         => 'openid',
        }
    );

    my $exchange = sub {
        my ($targets) = @_;
        my $q = "$query&$targets";
        return $op->_post(
            '/oauth2/token', IO::String->new($q),
            accept => 'application/json',
            length => length($q),
            custom =>
              { HTTP_AUTHORIZATION => "Basic " . encode_base64("rpid:rpid"), }
        );
    };

    is(
        expectJSON(
            $exchange->("resource=https%3A%2F%2Funknown.example.com%2F")
        )->{handled_by},
        'TokenExchangeHookPlugin',
        "Request handled by the other plugin"
    );

    # Several audiences: rejected only by the plugin that accepts the
    # subject_token
    is(
        expectJSON( $exchange->("audience=rpid2&audience=rpid3") )
          ->{handled_by},
        'TokenExchangeHookPlugin',
        "Several audiences handled by the other plugin"
    );
};

# The exchanged token gets no more than the subject token, and the access rule
# and the scope rules of the target apply
subtest "Scope and access rule of the exchanged token" => sub {
    Time::Fake->reset;
    my $ini = $baseConfig->{ini};
    my $op  = LLNG::Manager::Test->new( {
            ini => {
                %$ini,
                oidcRPMetaDataExportedVars => {
                    %{ $ini->{oidcRPMetaDataExportedVars} },
                    rp4 => { email => "mail", name => "cn" },
                },
                oidcRPMetaDataScopeRules => {
                    rp  => { admin => '$requested and $uid eq "french"' },
                    rp2 => { admin => '$uid eq "dwho"', bonus => '1' },
                },
                oidcRPMetaDataOptions => {
                    %{ $ini->{oidcRPMetaDataOptions} },
                    rp => {
                        %{ $ini->{oidcRPMetaDataOptions}->{rp} },
                        oidcRPMetaDataOptionsRule =>
'$_oidc_grant_type ne "tokenexchange" or $uid ne "rtyler"',
                    },
                    rp4 => {
                        %{ $ini->{oidcRPMetaDataOptions}->{rp2} },
                        oidcRPMetaDataOptionsClientID     => "rpid4",
                        oidcRPMetaDataOptionsClientSecret => "rpid4",
                        oidcRPMetaDataOptionsRule         => '$uid eq "dwho"',
                    },
                },
            }
        }
    );

    # Access token of rpid for $user
    my $subjectToken = sub {
        my ( $user, $scope ) = @_;
        my $id   = login( $op, $user );
        my $code = codeAuthorize(
            $op, $id,
            {
                response_type => "code",
                scope         => $scope,
                client_id     => "rpid",
                state         => "af0ifjsldkj",
                redirect_uri  => "http://test/"
            }
        );
        my $json =
          expectJSON( codeGrant( $op, "rpid", $code, "http://test/" ) );
        ok( $json->{access_token}, "Got access token for $user" );
        return ( $id, $json->{access_token} );
    };
    my $exchange = sub {
        my ( $token, %params ) = @_;
        return tokenExchange(
            $op, "rpid",
            subject_token      => $token,
            subject_token_type =>
              'urn:ietf:params:oauth:token-type:access_token',
            %params
        );
    };
    my $scopeOf = sub {
        my ( $clientId, $json ) = @_;
        return expectJSON( introspect( $op, $clientId, $json->{access_token} ) )
          ->{scope};
    };

    my ( $id, $token ) = $subjectToken->( "french", "openid profile admin" );
    is(
        expectJSON( introspect( $op, "rpid", $token ) )->{scope},
        "openid profile admin",
        "Subject token scope"
    );

    # A wider requested scope is reduced to the scope of the subject token
    my $json =
      expectJSON( $exchange->( $token, scope => "openid profile email" ) );
    is(
        $scopeOf->( "rpid", $json ),
        "openid profile",
        "Scope not granted to the subject token removed"
    );
    is( $json->{scope}, "openid profile", "Granted scope returned" );
    is(
        $json->{issued_token_type},
        'urn:ietf:params:oauth:token-type:access_token',
        "issued_token_type returned (RFC 8693 section 2.2.1)"
    );

    # RFC 8693 section 2.2.2: an unacceptable request (unknown subject_token,
    # unsupported requested_token_type) gets invalid_request
    expectReject( $exchange->("unknown"), 400, "invalid_request" );
    expectReject(
        $exchange->(
            $token,
            requested_token_type =>
              'urn:ietf:params:oauth:token-type:refresh_token'
        ),
        400,
        "invalid_request"
    );

    # Default scope: the scope of the subject token
    $json = expectJSON( $exchange->($token) );
    is(
        $scopeOf->( "rpid", $json ),
        "openid profile admin",
        "Default scope is the subject token scope"
    );
    is( $json->{scope}, "openid profile admin", "Granted scope returned" );

    # Same scope: not returned (RFC 8693 section 2.2.1)
    $json = expectJSON( $exchange->( $token, scope => "openid admin" ) );
    is( $scopeOf->( "rpid", $json ), "openid admin", "Requested scope kept" );
    ok( !exists $json->{scope}, "Unchanged scope not returned" );

    # Nothing left
    expectReject( $exchange->( $token, scope => "email" ),
        400, "invalid_scope" );

    # Scope rules of the target: "admin" is denied to french for rp2, and
    # "bonus", granted by a rule, was not granted to the subject token
    $json = expectJSON(
        $exchange->(
            $token,
            audience => "rpid2",
            scope    => "openid profile admin bonus"
        )
    );
    is(
        $scopeOf->( "rpid2", $json ),
        "openid profile",
        "Scope rules of the target applied"
    );

    # Access rule of the target
    expectReject( $exchange->( $token, audience => "rpid4", scope => "openid" ),
        400, "invalid_target" );
    my ( undef, $dwhoToken ) = $subjectToken->( "dwho", "openid profile" );
    $json = expectJSON(
        $exchange->( $dwhoToken, audience => "rpid4", scope => "openid" ) );
    is( $scopeOf->( "rpid4", $json ),
        "openid", "Exchange accepted by the access rule of the target" );

    # Access rule of the requesting RP when it is the target
    my ( undef, $rtylerToken ) = $subjectToken->( "rtyler", "openid" );
    expectReject( $exchange->($rtylerToken), 400, "invalid_request" );
    expectReject( $exchange->( $rtylerToken, audience => "rpid" ),
        400, "invalid_target" );

    # The exchanged refresh token is tied to the SSO session of the subject
    # token
    $json = expectJSON( $exchange->($token) );
    my $refreshToken = $json->{refresh_token};
    ok( $refreshToken, "Got exchanged refresh token" );
    expectJSON( refreshGrant( $op, "rpid", $refreshToken ) );
    $op->logout($id);
    expectReject( refreshGrant( $op, "rpid", $refreshToken ),
        400, "invalid_grant" );

    # The subject token is no longer usable after logout
    expectReject( $exchange->($token), 400, "invalid_request" );
};

# When the target rotates its refresh tokens, the refresh token created by
# the exchange is replaced: the returned one must be the rotated one
subtest "Token exchange with refresh token rotation on the target" => sub {
    Time::Fake->reset;
    my $ini = $baseConfig->{ini};
    my $op  = LLNG::Manager::Test->new( {
            ini => {
                %$ini,
                oidcRPMetaDataOptions => {
                    %{ $ini->{oidcRPMetaDataOptions} },
                    rp2 => {
                        %{ $ini->{oidcRPMetaDataOptions}->{rp2} },
                        oidcRPMetaDataOptionsRefreshTokenRotation => 1,
                    },
                },
            }
        }
    );

    foreach my $offline ( 0, 1 ) {
        my $mode  = $offline ? "offline" : "online";
        my $idpId = login( $op, "french" );
        my $code  = codeAuthorize(
            $op, $idpId,
            {
                response_type => "code",
                scope         => "openid profile email"
                  . ( $offline ? " offline_access" : "" ),
                client_id    => "rpid",
                state        => "af0ifjsldkj",
                redirect_uri => "http://test/"
            }
        );
        my $json =
          expectJSON( codeGrant( $op, "rpid", $code, "http://test/" ) );
        my $access_token = $json->{access_token};
        if ($offline) {
            $json =
              expectJSON( refreshGrant( $op, "rpid", $json->{refresh_token} ) );
            $access_token = $json->{access_token};
        }
        ok( $access_token, "Got $mode subject token" );

        $json = expectJSON(
            tokenExchange(
                $op, "rpid",
                subject_token      => $access_token,
                audience           => 'rpid2',
                subject_token_type =>
                  'urn:ietf:params:oauth:token-type:access_token',
            )
        );
        my $refresh_token = $json->{refresh_token};
        ok( $refresh_token, "Got exchanged refresh token ($mode)" );

        # The returned refresh token is the rotated one, still valid
        $json = expectJSON( refreshGrant( $op, "rpid2", $refresh_token ) );
        ok( $json->{access_token},
            "Exchanged refresh token usable by the target ($mode)" );
        my $rotated = $json->{refresh_token};
        ok(
            $rotated && $rotated ne $refresh_token,
            "Refresh token rotated ($mode)"
        );
        expectReject( refreshGrant( $op, "rpid2", $refresh_token ),
            400, "invalid_grant" );
        expectJSON( refreshGrant( $op, "rpid2", $rotated ) );
        $op->logout($idpId);
    }
};

# The exchanged refresh token is generated like the other ones (hook, audit
# log), carries the "tokenexchange" grant type, and is removed when the
# exchange fails
subtest "Exchanged refresh token generation" => sub {
    Time::Fake->reset;
    my $ini = $baseConfig->{ini};
    my $op  = LLNG::Manager::Test->new( {
            ini => {
                %$ini,
                customPlugins         => 't::OidcHookPlugin',
                oidcRPMetaDataOptions => {
                    %{ $ini->{oidcRPMetaDataOptions} },

                    # Target that does not allow offline access
                    rp5 => {
                        %{ $ini->{oidcRPMetaDataOptions}->{rp2} },
                        oidcRPMetaDataOptionsClientID     => "rpid5",
                        oidcRPMetaDataOptionsClientSecret => "rpid5",
                        oidcRPMetaDataOptionsAllowOffline => 0,
                    },
                },
            }
        }
    );
    my $oidc =
      $op->p->loadedModules->{'Lemonldap::NG::Portal::Issuer::OpenIDConnect'};
    my $subjectToken = sub {
        my ($scope) = @_;
        my $id   = login( $op, "french" );
        my $code = codeAuthorize(
            $op, $id,
            {
                response_type => "code",
                scope         => $scope,
                client_id     => "rpid",
                state         => "af0ifjsldkj",
                redirect_uri  => "http://test/"
            }
        );
        return expectJSON( codeGrant( $op, "rpid", $code, "http://test/" ) );
    };
    my $exchange = sub {
        my ( $token, $audience ) = @_;
        return tokenExchange(
            $op, "rpid",
            subject_token      => $token,
            subject_token_type =>
              'urn:ietf:params:oauth:token-type:access_token',
            audience => $audience,
        );
    };

    # Online subject token
    my $online = $subjectToken->("openid profile")->{access_token};
    $t::OidcHookPlugin::generateRefreshTokenCalled = '';
    my $json = expectJSON( $exchange->( $online, "rpid2" ) );
    ok(
        $t::OidcHookPlugin::generateRefreshTokenCalled,
        "oidcGenerateRefreshToken hook called"
    );
    is(
        $oidc->getRefreshToken( $json->{refresh_token} )->data->{refresh_hook},
        "hooked_rp",
        "Data added by the hook stored in the refresh token"
    );
    is( $oidc->getAccessToken( $json->{access_token} )->data->{grant_type},
        "tokenexchange", "Grant type of the exchanged access token" );

    # Offline subject token, target without offline access: the exchange
    # fails and leaves no refresh token behind
    my $offline = $subjectToken->("openid profile offline_access");
    my $access =
      expectJSON( refreshGrant( $op, "rpid", $offline->{refresh_token} ) )
      ->{access_token};
    my $oidcSessions = sub { count_sessions( 'OIDCI', "$main::tmpDir/saml" ) };
    my $before       = $oidcSessions->();
    ok( $before, "OIDC sessions counted" );
    expectReject( $exchange->( $access, "rpid5" ), 400, "invalid_grant" );
    is( $oidcSessions->(), $before, "No refresh token left" );
};

# Re-run tests with JWT access tokens
$baseConfig->{ini}->{oidcRPMetaDataOptions}->{rp}
  ->{oidcRPMetaDataOptionsAccessTokenJWT} = 1;
$baseConfig->{ini}->{oidcRPMetaDataOptions}->{rp2}
  ->{oidcRPMetaDataOptionsAccessTokenJWT} = 1;
$baseConfig->{ini}->{oidcRPMetaDataOptions}->{rp3}
  ->{oidcRPMetaDataOptionsAccessTokenJWT} = 1;
$op = LLNG::Manager::Test->new($baseConfig);
runTest( $op, 1 );
runOfflineTest( $op, 1 );

# RFC 8693 delegation chain: online refresh, introspection of a JWT, depth
# limit, malformed chain, and no "act" claim from a user attribute
subtest "Delegation chain checks" => sub {
    Time::Fake->reset;
    my $op = LLNG::Manager::Test->new( {
            %$baseConfig,
            ini => {
                %{ $baseConfig->{ini} },

                # Keep the "_whatToTrace" macro of the test configuration
                macros => {
                    _whatToTrace => '$_user',
                    _oidc_act    => '"evil"',
                },
            }
        }
    );
    my $issuer =
      $op->p->loadedModules->{'Lemonldap::NG::Portal::Issuer::OpenIDConnect'};

    # Access token of rpid
    my $getToken = sub {
        my $id   = login( $op, "french" );
        my $code = codeAuthorize(
            $op, $id,
            {
                response_type => "code",
                scope         => "openid profile email",
                client_id     => "rpid",
                state         => "af0ifjsldkj",
                redirect_uri  => "http://test/"
            }
        );
        return expectJSON( codeGrant( $op, "rpid", $code, "http://test/" ) )
          ->{access_token};
    };
    my $exchange = sub {
        my ( $client, $token, $audience ) = @_;
        return tokenExchange(
            $op, $client,
            subject_token      => $token,
            audience           => $audience,
            scope              => 'openid profile email',
            subject_token_type =>
              'urn:ietf:params:oauth:token-type:access_token',
        );
    };
    my $access_token = $getToken->();

    # A user attribute named like the internal data is ignored
    my $json = expectJSON( $exchange->( 'rpid', $access_token, 'rpid' ) );
    ok(
        !getJWTPayload( $json->{access_token} )->{act},
        'Self exchange: no act claim from a user attribute'
    );
    $json = expectJSON( $exchange->( 'rpid', $access_token, 'rpid2' ) );
    is_deeply(
        getJWTPayload( $json->{access_token} )->{act},
        { sub => 'rpid' },
        'Exchange: act claim not taken from a user attribute'
    );

    # Introspection of a JWT access token
    is_deeply(
        expectJSON( introspect( $op, 'rpid2', $json->{access_token} ) )->{act},
        { sub => 'rpid' },
        'act claim in the introspection of a JWT access token'
    );

    # Online refresh of the exchanged token
    my $refreshed =
      expectJSON( refreshGrant( $op, 'rpid2', $json->{refresh_token} ) );
    is_deeply(
        getJWTPayload( $refreshed->{access_token} )->{act},
        { sub => 'rpid' },
        'act claim survives an online refresh'
    );

    # Set the delegation chain of the subject token
    my $setAct = sub {
        my ($act) = @_;
        my $session = $issuer->getAccessToken($access_token);
        ok( $session, 'Got subject token session' );
        $session->update( { _oidc_act => $act } );
    };
    my $chain = sub {
        my ($depth) = @_;
        my $act;
        $act = { sub => "actor$_", ( $act ? ( act => $act ) : () ) }
          foreach ( 1 .. $depth );
        return $act;
    };

    # 9 previous actors + the new one: accepted
    $setAct->( $chain->(9) );
    $json = expectJSON( $exchange->( 'rpid', $access_token, 'rpid2' ) );
    my $depth = 0;
    for (
        my $a = getJWTPayload( $json->{access_token} )->{act} ;
        $a ;
        $a = $a->{act}
      )
    {
        $depth++;
    }
    is( $depth, 10, 'Delegation chain of 10 actors accepted' );

    # 10 previous actors + the new one: rejected
    $setAct->( $chain->(10) );
    expectReject( $exchange->( 'rpid', $access_token, 'rpid2' ),
        400, 'invalid_request' );

    # Malformed chains are rejected, even for a self-exchange
    foreach my $act (
        'actor',
        { name => 'actor' },
        { sub  => 'actor', act => 'previous' },
        { sub  => { id => 'actor' } },
      )
    {
        $setAct->($act);
        expectReject( $exchange->( 'rpid', $access_token, 'rpid2' ),
            400, 'invalid_request' );
        expectReject( $exchange->( 'rpid', $access_token, 'rpid' ),
            400, 'invalid_request' );
    }
};

# Re-run tests with activity timeout.
# Make sure Refresh tokens extend session activity
$baseConfig->{ini}->{timeoutActivity} = 7500;
$op = LLNG::Manager::Test->new($baseConfig);
runTest( $op, 1 );

clean_sessions();
done_testing();
