package Lemonldap::NG::Portal::Plugins::OIDC::InternalTokenExchange;

use strict;
use Mouse;

extends 'Lemonldap::NG::Portal::Lib::OIDCTokenExchange';

our $VERSION = '2.24.0';

sub validateAudience {
    my ( $self, $req, $rp, $target, $requestedTokenType ) = @_;

    if ( $requestedTokenType and $requestedTokenType ne 'access_token' ) {
        $self->logger->debug("Requested token isn't declared as access_token");
        return 0;
    }

    unless ( $target->{audience} ) {
        $target->{rp} = $rp;
        return 1;
    }

    unless ( $target->{rp} ) {
        $self->logger->debug(
            "Token exchange request for an unexistent RP $target->{audience}");
        return 0;
    }

    return 1 if $target->{rp} eq $rp;

    my $list = $self->oidc->rpOptions->{ $target->{rp} }
      ->{oidcRPMetaDataOptionsTokenXAuthorizedRP};
    unless ( $list and grep { $_ eq $rp } split /[,;\s]+/, $list ) {
        $self->logger->debug(
            "Token exchange for an unauthorized RP ($rp => $target->{rp})");
        return 0;
    }
    return 1;
}

sub getUid {
    my ( $self, $req, $rp, $subjectToken, $subjectTokenType ) = @_;

    if ( $subjectTokenType and $subjectTokenType ne 'access_token' ) {
        $self->logger->error("Given token isn't declared as access_token");
        return 0;
    }

    my $accessTokenSession = $self->oidc->getAccessToken($subjectToken);
    unless ($accessTokenSession) {
        $self->logger->debug("Unable to validate subject_token $subjectToken");
        return 0;
    }

    unless ( $rp eq $accessTokenSession->data->{rp} ) {
        $self->logger->debug( "subject_token rp isn't $rp ("
              . $accessTokenSession->data->{rp}
              . ')s' );
        return 0;
    }

    # Access tokens generated from a refresh token can be tied either to the
    # SSO session (online) or to the refresh token itself (offline)
    my $session = $self->oidc->_getSessionFromAccessTokenData(
        $accessTokenSession->data );
    unless ($session) {
        $self->logger->debug("Unable to find session for subject_token");
        return 0;
    }

    # The exchanged token must not get more than the subject token: give its
    # scope and its SSO session (if any) to the base class
    my $data = $accessTokenSession->data;
    $req->data->{oidcTokenExchangeSubject} = {
        scope => $data->{scope} // '',
        (
            $data->{user_session_id}
            ? ( user_session_id => $data->{user_session_id} )
            : ()
        ),
    };

    # Keep the access token session for getAct() so that we don't fetch it
    # twice during the same exchange
    $req->data->{_tokenExchangeAccessTokenSession} = $accessTokenSession;

    return $session->data->{ $self->conf->{whatToTrace} };
}

sub getAct {
    my ( $self, $req, $rp, $subjectToken, $subjectTokenType ) = @_;

    return undef
      if $subjectTokenType and $subjectTokenType ne 'access_token';

    # getUid() validated the subject token and cached its session
    my $accessTokenSession = $req->data->{_tokenExchangeAccessTokenSession};
    return undef unless $accessTokenSession;

    return $accessTokenSession->data->{_oidc_act};
}

package Lemonldap::NG::Portal::Plugins::OIDCInternalTokenExchange;

our @ISA = ('Lemonldap::NG::Portal::Plugins::OIDC::InternalTokenExchange');

1;
