package Lemonldap::NG::Portal::Plugins::OIDC::NativeSso;

use strict;
use Digest::SHA qw(sha256_hex);
use Mouse;
use Lemonldap::NG::Common::JWT             qw(getJWTHeader getJWTPayload);
use Lemonldap::NG::Portal::Main::Constants qw(
  PE_BADCREDENTIALS
  PE_OK
  PE_SENDRESPONSE
);
use String::Random qw/random_string/;

our $VERSION = '2.24.0';

extends 'Lemonldap::NG::Portal::Lib::OIDCPlugin';

use constant hook => {

# Step 1 verify that device_sso scope is authorized during authorization request
    oidcResolveScope => 'resolveScope',

    # Step 2: generate device_secret
    oidcGenerateAccessToken   => 'accessTokenHook',
    oidcGenerateIDToken       => 'addDsHash',
    oidcGenerateTokenResponse => 'tokenResponse',

    # Step 3: give new access_token when device_secret is valid
    oidcGotTokenExchange => 'tokenExchangeHook',
};

use constant sessionKind => 'OIDCI';

# STEP 1: verify that device_sso scope is authorized during authorization request

sub resolveScope {
    my ( $self, $req, $scopeList, $rp ) = @_;
    unless (
        $self->oidc->rpOptions->{$rp}->{oidcRPMetaDataOptionsAllowNativeSso} )
    {
        my @scopes;

        # To keep $scopeList reference, empty related array then populate it
        while (@$scopeList) {
            my $tmp = shift(@$scopeList);
            if ( $tmp eq 'device_sso' ) {
                $self->userLogger->error(
                    "Request scope device_sso for an unauthorized RP: $rp");
            }
            else {
                push @scopes, $tmp unless $tmp eq 'device_sso';
            }
        }
        push @$scopeList, @scopes;
    }
    return PE_OK;
}

# STEP 2: generate device_secret
sub accessTokenHook {
    my ( $self, $req, $payload, $rp ) = @_;
    if ( $payload->{scope} =~ /\bdevice_sso\b/ ) {
        $req->data->{oidcNativeSso} = {
            scope   => $payload->{scope},
            ds_hash => random_string( 's' x 32 ),
        };
    }
    return PE_OK;
}

sub addDsHash {
    my ( $self, $req, $payload, $rp ) = @_;
    if ( $req->data->{oidcNativeSso} ) {
        $payload->{ds_hash} = $req->data->{oidcNativeSso}->{ds_hash};
    }
    return PE_OK;
}

sub tokenResponse {
    my ( $self, $req, $rp, $tokenResponse, $oidcSession, $sessionInfo ) = @_;
    if ( $req->data->{oidcNativeSso} ) {
        my %userInfo = ( ds_hash => $req->data->{oidcNativeSso}->{ds_hash} );
        for my $userKey ( grep !/^(_session|_utime$|_lastSeen$)/,
            keys %$sessionInfo )
        {
            $userInfo{$userKey} = $sessionInfo->{$userKey};
        }

        # Native SSO 1.0 section 4.3: the SSO session must still be valid when
        # the device_secret is redeemed. Like an offline refresh token, a
        # device_secret issued with offline access is not tied to it
        my $userSessionId =
          $oidcSession->{offline} ? undef : $oidcSession->{user_session_id};
        my $deviceSecret = $self->oidc->getOpenIDConnectSession(
            undef,
            'device_secret',

            # Fix device_secret timeout to the same value than offline token
            $self->oidc->rpOptions->{$rp}->{oidcRPMetaDataOptionsAllowOffline}
            ? ( $self->oidc->rpOptions->{$rp}
                  ->{oidcRPMetaDataOptionsOfflineSessionExpiration}
                  || $self->conf->{oidcServiceOfflineSessionExpiration} )
            : $self->conf->{timeout},
            {
                %userInfo,
                redirect_uri => $oidcSession->{redirect_uri},
                scope        => $req->data->{oidcNativeSso}->{scope},
                client_id    => $self->conf->{oidcRPMetaDataOptions}->{$rp}
                  ->{oidcRPMetaDataOptionsClientID},
                _session_uid => $sessionInfo->{_user},
                auth_time    => $sessionInfo->{_lastAuthnUTime},
                grant_type   => "authorizationcode",
                id_token_h   => sha256_hex( $tokenResponse->{id_token} ),
                ( $userSessionId ? ( user_session_id => $userSessionId ) : () ),
            },
        );
        $tokenResponse->{device_secret} = $deviceSecret->id;
    }
    return PE_OK;
}

use constant T_LOG_PREFIX => 'Native SSO token exchange: ';

# RFC 8693 section 2.2.2: this plugin supports the token exchange grant type,
# so a rejected request must be answered with the matching error code instead
# of letting the token endpoint reply "unsupported_grant_type"
sub _rejectTokenExchange {
    my ( $self, $req, $error, $description, $code ) = @_;
    $req->response(
        $self->oidc->sendOIDCError( $req, $error, $code || 400,
            $description ) );
    return PE_SENDRESPONSE;
}

# STEP 3: give new access_token when device_secret is valid
sub tokenExchangeHook {
    my ( $self, $req, $rp ) = @_;

    # Ignore request if token exchange isn't for this plugin
    return PE_OK
      unless $req->param('actor_token_type') eq
      'urn:x-oath:params:oauth:token-type:device-secret';

    if ( $self->conf->{oidcRPMetaDataOptions}->{$rp}
        ->{oidcRPMetaDataOptionsAllowNativeSso} )
    {
        # STEP 3.1: Check parameters

        # Required parameter list
        foreach (
            qw(audience subject_token subject_token_type actor_token actor_token_type)
          )
        {
            unless ( $req->param($_) ) {
                $self->userLogger->error( T_LOG_PREFIX . "missing $_" );
                return $self->_rejectTokenExchange( $req, 'invalid_request',
                    "missing $_" );
            }
        }

        # Check for static parameters
        unless ( $req->param('subject_token_type') eq
            'urn:ietf:params:oauth:token-type:id_token' )
        {
            $self->userLogger->error(
                T_LOG_PREFIX . 'Bad subject_token_type or actor_token_type' );
            return $self->_rejectTokenExchange(
                $req, 'invalid_request',
                'unsupported subject_token_type'
            );
        }

        # Check for audience that should be the issuer
        # (given by "iss" field of id_token). "audience" may be repeated
        # (RFC 8693 section 2.1) and Plack keeps only the last value in scalar
        # context: every value must be the issuer
        my @audiences = $req->param('audience');
        if ( grep { $_ ne $self->oidc->iss } @audiences ) {
            $self->userLogger->error( T_LOG_PREFIX
                  . 'missing or bad audience '
                  . join( ', ', @audiences ) );
            return $self->_rejectTokenExchange( $req, 'invalid_target',
                'audience must be the issuer' );
        }

        # Check for device_secret
        my $deviceSecret = $req->param('actor_token');
        my $session =
          $self->oidc->getOpenIDConnectSession( $deviceSecret,
            "device_secret" );
        unless ($session) {
            $self->userLogger->error(
                T_LOG_PREFIX . "bad device_secret $deviceSecret" );
            return $self->_rejectTokenExchange( $req, 'invalid_grant',
                'unknown actor_token' );
        }

        # Check for id_token
        my $idTokenHint = $req->param('subject_token');
        unless ( sha256_hex($idTokenHint) eq $session->data->{id_token_h} ) {
            $self->userLogger->error(
                T_LOG_PREFIX . 'subject_token does not match actor_token' );
            return $self->_rejectTokenExchange( $req, 'invalid_grant',
                'subject_token does not match actor_token' );
        }

        # Check also for ds_hash. The OP can't decrypt an encrypted ID token:
        # ds_hash is then replicated in the JWE header
        my $idTokenData =
          ( ( $idTokenHint =~ tr/.// ) == 4 )
          ? getJWTHeader($idTokenHint)
          : getJWTPayload($idTokenHint);
        my $dsHash = $idTokenData ? $idTokenData->{ds_hash} : undef;
        unless ( defined $dsHash and $dsHash eq $session->data->{ds_hash} ) {
            $self->userLogger->error( T_LOG_PREFIX . 'ds_hash mismatch' );
            return $self->_rejectTokenExchange( $req, 'invalid_grant',
                'ds_hash of the subject_token does not match actor_token' );
        }

        # Native SSO 1.0 section 4.3: the SSO session (sid of the
        # subject_token) must still be valid. Only a device_secret issued
        # without offline access is tied to it
        my $userSessionId = $session->data->{user_session_id};
        if ($userSessionId) {
            unless (
                $self->p->HANDLER->retrieveSession( $req, $userSessionId ) )
            {
                $self->userLogger->error(
                    T_LOG_PREFIX
                      . 'SSO session tied to the device_secret (actor_token) expired'
                    );
                return $self->_rejectTokenExchange( $req, 'invalid_grant',
                    'the SSO session is no longer valid' );
            }
        }

        $self->oidc->getAttributesForUser( $req, $session )
          or return $self->_rejectTokenExchange( $req, 'server_error',
            'unable to get user attributes', 500 );
        my $userData = $req->sessionInfo;
        my $user     = $userData->{ $self->conf->{whatToTrace} };

        # STEP 3.2: the user must be allowed to use the requesting RP
        # Rules and loggers may rely on $req->user
        $req->user($user);
        if ( my $rule = $self->oidc->rpRules->{$rp} ) {
            unless (
                $rule->(
                    $req, { %$userData, _oidc_grant_type => 'nativesso' }
                )
              )
            {
                $self->userLogger->warn( T_LOG_PREFIX
                      . "user $user is not authorized to access $rp" );
                return $self->_rejectTokenExchange( $req, 'invalid_grant',
                    'user is not authorized to access this client' );
            }
        }

        # STEP 3.3: compute the scope for the requesting RP. It starts from the
        # requested scope (or the one of the device_secret) and never exceeds
        # what was granted with the device_secret
        my %granted = map { $_ => 1 } split /\s+/,
          ( $session->data->{scope} // '' );
        my $reqScope = $req->param('scope');
        my @scope    = grep { $granted{$_} } split /\s+/,
          ( length($reqScope) ? $reqScope : $session->data->{scope} // '' );

        # Apply the scope rules of the requesting RP
        $req->userData($userData);
        my $scope = join ' ', grep { $granted{$_} } split /\s+/,
          $self->oidc->getScope( $req, $rp, join( ' ', @scope ) );
        unless ($scope) {
            $self->userLogger->warn( T_LOG_PREFIX
                  . "user $user was not granted any requested scope for $rp" );
            return $self->_rejectTokenExchange( $req, 'invalid_scope',
                'no requested scope can be granted' );
        }

        # STEP 3.4: generate new refresh_token and access_token
        my ( $access_token, $refresh_token );

        if (
            $self->oidc->rpOptions->{$rp}->{oidcRPMetaDataOptionsAllowOffline} )
        {
            my %refreshInfo = (
                map {
/^(?:_session_.*|_utime$|ds_hash|id_token_h|client_id|redirect_uri|_type)$/
                      ? ()
                      : ( $_ => $session->data->{$_} )
                } keys %{ $session->data }
            );
            my $refreshTokenSession = $self->oidc->newRefreshToken(
                $rp,
                {
                    %refreshInfo,

                    # A device_secret tied to the SSO session gives a refresh
                    # token tied to it ("user_session_id" is kept)
                    scope     => $scope,
                    client_id => $self->oidc->rpOptions->{$rp}
                      ->{oidcRPMetaDataOptionsClientID},
                    _session_uid => $session->data->{_session_uid},
                    auth_time    => $session->data->{_lastAuthnUTime},
                }
            );
            $refresh_token = $refreshTokenSession->id;
        }

        $access_token = $self->oidc->newAccessToken(
            $req, $rp, $scope,
            $session->data,
            {
                # TODO: offline_session_id must point to refresh_token
                offline_session_id => $refresh_token,
                ( $userSessionId ? ( user_session_id => $userSessionId ) : () ),
                grant_type => $session->data->{grant_type},
            }
        );

        unless ($access_token) {
            $self->userLogger->error("Unable to create Access Token");
            return $self->_rejectTokenExchange( $req, 'server_error',
                'unable to create access token', 500 );
        }

        # Send response

        my $response = {
            issued_token_type =>
              'urn:ietf:params:oauth:token-type:access_token',
            token_type   => 'Bearer',
            access_token => $access_token,
            expires_in   => 'TODO',
            # RFC 8693 section 2.2.1: scope may always be returned (deliberate)
            scope        => $scope,
            ( $refresh_token ? ( refresh_token => $refresh_token ) : () ),
        };

        $req->response( $self->p->sendJSONresponse( $req, $response ) );
        return PE_SENDRESPONSE;
    }
    else {
        $self->userLogger->error(
            "$rp isn't allowed to request for a device_secret");
        return $self->_rejectTokenExchange( $req, 'unauthorized_client',
            'this client is not allowed to use the native SSO token exchange' );
    }

    # Else ignore this request
    return PE_OK;
}

package Lemonldap::NG::Portal::Plugins::OIDCNativeSso;

our @ISA = ('Lemonldap::NG::Portal::Plugins::OIDC::NativeSso');

1;
