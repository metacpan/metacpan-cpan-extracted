package Lemonldap::NG::Portal::Lib::OIDCTokenExchange;

use strict;
use Lemonldap::NG::Portal::Main::Constants qw(
  PE_SENDRESPONSE
  PE_OK
);
use Mouse;
use Plack::Util;

extends 'Lemonldap::NG::Portal::Lib::OIDCPlugin';

our $VERSION = '2.24.0';

# Maximum depth of the RFC 8693 delegation chain
use constant MAX_ACT_CHAIN_DEPTH => 10;

# INTERFACE
use constant hook => { oidcGotTokenExchange => 'tokenExchange' };

# MAIN METHOD
#
# Important note: only PE_OK and PE_RESPONSE are used here because:
#  - oidcGotTokenExchange only accept PE_SENDRESPONSE has positive response
#  - PE_OK permits to continue to check other plugins
sub tokenExchange {
    my ( $self, $req, $rp ) = @_;

    unless ( $self->oidc ) {
        $self->logger->error('Authentication is not OIDC, aborting');
        return PE_OK;
    }

    $self->logger->debug("Matrix Refresh Token exchange for $rp");

    # 1. Validate request
    #
    # Note that client_id and grant_type value are verified by
    # ::/lib::OpenIDConnect

    # The Client-ID of the authenticated RP: a "client_id" parameter is not
    # checked against the Authorization header (client_secret_basic)
    my $clientId =
      $self->oidc->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};
    my $subjectToken = $req->param('subject_token');
    unless ($subjectToken) {
        $self->userLogger->error('Token exchange called without subject_token');
        return PE_OK;
    }

    # Even if these fields are required in Oauth2, it seems that it is not
    # required by Keycloak..

    my @types;
    foreach my $name (qw(subject_token_type requested_token_type)) {
        my $val = $req->param($name);
        if ($val) {
            unless ($val =~ s/^urn:ietf:params:oauth:token-type://
                and $val =~ /^(?:(?:refresh|access|id)_token|saml[12])$/ )
            {
                $self->logger->info( "Malformed $name: " . $req->param($name) );
                return PE_OK;
            }
        }
        push @types, $val;
    }

    # The issued token is always an access token: leave another requested
    # token type to the other plugins
    if ( $types[1] and $types[1] ne 'access_token' ) {
        $self->logger->debug("Requested token type $types[1] not supported");
        return PE_OK;
    }

    # 2. Check for audience and authorization
    #
    # RFC 8693 section 2.1 allows several "audience" parameters and RFC 8707
    # section 2 allows several "resource" parameters. Plack keeps only the last
    # value when a parameter is repeated, so they are read as lists
    my @audiences = $self->_parameterValues( $req, 'audience' );
    my @resources = $self->_parameterValues( $req, 'resource' );

    # Each requested audience is submitted to validateAudience(): this plugin
    # handles the request if it accepts at least one of them, else the next
    # plugin must be tried
    my @targets =
      map { $self->_target( $rp, $clientId, $_ ) }
      ( @audiences ? @audiences : (undef) );
    my @accepted =
      grep { $self->validateAudience( $req, $rp, $_, $types[1] ) } @targets;
    unless (@accepted) {
        $self->logger->debug( ref($self) . " refused to validate audience" );
        return PE_OK;
    }

    # 3. Use subclass getUid() to get user ID
    #
    # getUid() may describe the subject token in
    # $req->data->{oidcTokenExchangeSubject}: a value left by another plugin
    # must not be used
    delete $req->data->{oidcTokenExchangeSubject};
    my $uid = $self->getUid( $req, $rp, $subjectToken, $types[0] );
    return PE_OK unless $uid;
    my $subject = delete( $req->data->{oidcTokenExchangeSubject} ) || {};

    # The target errors (RFC 8693 section 2.2.2) are only sent once this plugin
    # has accepted the request (validateAudience() and getUid()): else the
    # next plugin must be tried.
    #
    # An exchanged token is issued for a single target: when several distinct
    # audiences are requested, they cannot all be served
    if ( @audiences > 1 ) {
        return $self->_invalidTarget(
            $req,
            'several audiences requested',
            join( ', ', @audiences )
        );
    }
    my $target = $accepted[0];

    # RFC 8707 section 2: a requested resource must be an audience of the
    # target, otherwise it cannot be served
    if (@resources) {
        my %allowed = map { $_ => 1 } $self->_targetAudiences( $rp, $target );
        foreach my $resource (@resources) {
            unless ( $allowed{$resource} ) {
                return $self->_invalidTarget( $req,
                    'requested resource is not an audience of the target',
                    $resource );
            }
        }
    }

    # 4. Build the "act" claim (RFC 8693 section 4.1). The actor is the client
    # that requested the exchange. It is only added when the token is
    # requested for another client: a token obtained for oneself is not a new
    # delegation, but an existing delegation chain is kept. The target is
    # another client if validateAudience() set another RP or, without RP, if
    # the audience is not the Client-ID of the requester. If the subject token
    # already carries an "act" claim, it is nested to keep the delegation
    # chain
    my $previousAct = $self->getAct( $req, $rp, $subjectToken, $types[0] );
    my $delegation =
        $target->{rp}
      ? $target->{rp} ne $rp
      : ( $target->{audience} and $target->{audience} ne $clientId );
    my $act =
      $delegation
      ? { sub => $clientId, ( $previousAct ? ( act => $previousAct ) : () ) }
      : $previousAct;

    # Fail closed: dropping a malformed chain would hide a delegation
    if ($act) {
        my $depth = $self->_actDepth($act);
        unless ( $depth and $depth <= MAX_ACT_CHAIN_DEPTH ) {
            $self->userLogger->error(
                $depth
                ? 'Token exchange delegation chain is too deep (max '
                  . MAX_ACT_CHAIN_DEPTH . ')'
                : 'Token exchange with a malformed delegation chain'
            );
            $req->response(
                $self->oidc->sendOIDCError(
                    $req, 'invalid_request',
                    400,  'invalid delegation chain'
                )
            );
            return PE_SENDRESPONSE;
        }
    }

    # 5. Create refresh_token

    my $opts = { $self->oidc->_storeOpts() };

    # 5.1. Load user data
    $req->user($uid);
    $req->steps( [
            'getUser',        'setAuthSessionInfo',
            'setSessionInfo', $self->p->groupsAndMacros,
            'setLocalGroups'
        ]
    );
    if ( my $error = $self->p->process($req) ) {
        if ( $error == PE_OK ) {
            $self->userLogger->warn(
                    'Token exchange requested for an invalid user ('
                  . $req->{user}
                  . ")" );
        }
        $self->logger->error("Unable to find user $uid");
        return PE_OK;
    }

    # 5.2. User data used by the access rule and the scope rules of the
    # target: the SSO session of the subject token when it is tied to one,
    # else the user data computed above. The refresh token is always built
    # from the user data computed above ($req->sessionInfo); when it is tied
    # to the SSO session (user_session_id), _handleRefreshTokenGrant() reads
    # this session again to build the access and ID tokens
    my $targetRp  = $target->{rp} || $rp;
    my $sessionId = $subject->{user_session_id};
    my $userData  = $req->sessionInfo;
    if ($sessionId) {
        my $sessionData =
          $self->p->HANDLER->retrieveSession( $req, $sessionId );
        unless ($sessionData) {
            return $self->_tokenExchangeError( $req, 'invalid_request',
                "SSO session of the subject_token of $uid not found" );
        }
        $userData = {%$sessionData};
    }

    # 5.3. Check that the user is allowed to access the target. RFC 8693
    # section 2.2.2: invalid_target when the target was explicitly requested,
    # else invalid_request (subject_token unacceptable based on policy)
    if ( my $rule = $self->oidc->rpRules->{$targetRp} ) {
        unless (
            $rule->(
                $req, { %$userData, _oidc_grant_type => 'tokenexchange' }
            )
          )
        {
            return $self->_tokenExchangeError(
                $req,
                (
                    ( @audiences or @resources )
                    ? 'invalid_target'
                    : 'invalid_request'
                ),
                "User $uid is not authorized to access $targetRp"
            );
        }
    }

    # 5.4. Compute the granted scope
    my $scope = $self->_grantedScope( $req, $targetRp, $subject, $userData );
    unless ($scope) {
        return $self->_tokenExchangeError( $req, 'invalid_scope',
            "No requested scope can be granted to $uid for $targetRp" );
    }

    # 5.5. Create the refresh_token, tied to the SSO session of the subject
    # token if any, so that it does not outlive it. The grant type is the
    # value given to $_oidc_grant_type in the access rules (portal and
    # handler). _generateRefreshToken() runs the oidcGenerateRefreshToken hook
    # and writes the audit log
    my $refreshToken = $self->oidc->_generateRefreshToken(
        $req, $rp,
        {
            %{ $req->sessionInfo },
            scope     => $scope,
            client_id => $target->{audience} || $clientId,
            _session_uid => $uid,
            grant_type   => 'tokenexchange',
            ( $sessionId ? ( user_session_id => $sessionId ) : () ),

            # The delegation chain is internal data: a user attribute must
            # not set it
            _oidc_act => $act,
        },
    );
    unless ($refreshToken) {
        return $self->_tokenExchangeError( $req, 'server_error',
            "Unable to create the refresh token of $uid for $targetRp", 500 );
    }

    # 6. Use normal method to create new access_token from refresh_token
    #
    # TODO: remote may want a refresh_token

    my $res = $self->oidc->_handleRefreshTokenGrant( $req, $targetRp,
        $refreshToken->id, $audiences[0] );

    # Failure: the refresh token created above must not stay usable
    unless ( $res->[0] == 200 ) {
        eval { $refreshToken->remove };
        $req->response($res);
        return PE_SENDRESPONSE;
    }

    # Insert issued_token_type and refresh_token in response, and the scope
    # when it differs from the requested one (RFC 8693 section 2.2.1). When
    # the target rotates its refresh tokens, _handleRefreshTokenGrant() has
    # already replaced the token created above (now removed) by a new one,
    # and the oidcGenerateTokenResponse hook may have changed the response:
    # it is kept as is
    my $tmp = JSON::from_json( $res->[2]->[0] );
    $tmp->{issued_token_type} = 'urn:ietf:params:oauth:token-type:access_token';
    $tmp->{refresh_token} //= $refreshToken->id
      unless $self->oidc->rpOptions->{$targetRp}
      ->{oidcRPMetaDataOptionsRefreshTokenRotation};
    $tmp->{scope} = $scope
      unless $scope eq ( scalar $req->param('scope') // '' );
    my $body = JSON::to_json($tmp);

    # The body is longer now: Content-Length must follow, else the web server
    # truncates the response (#4034). Same computation as sendJSONresponse()
    utf8::downgrade( $body, 1 );
    $res->[2] = [$body];
    Plack::Util::header_set( $res->[1], 'Content-Length', length($body) );

    $req->response($res);

    return PE_SENDRESPONSE;
}

# Compute the scope of the exchanged token. RFC 8693 leaves the scope policy
# to the authorization server: the exchanged token gets no more than the
# subject token (least privilege). The requested scope (default: the one of
# the subject token) is reduced to the scope of the subject token, then
# submitted to the scope rules of the target like in the authorization code
# flow. Scopes added by these rules are kept only if the subject token had
# them.
#
# When getUid() does not give the scope of the subject token, only the scope
# rules apply, and the default scope is "openid".
# @param targetRp the Relying Party the token is issued for
# @param subject hashref given by getUid() (see POD)
# @param userData user data used by the scope rules
# @return granted scope, or an empty string
sub _grantedScope {
    my ( $self, $req, $targetRp, $subject, $userData ) = @_;

    my $bounded = defined $subject->{scope};
    my %allowed = map { $_ => 1 } split /\s+/, ( $subject->{scope} // '' );

    my $requested = scalar $req->param('scope');
    $requested = ( $bounded ? $subject->{scope} : 'openid' )
      unless defined $requested and $requested =~ /\S/;

    my %seen;
    my @scopes =
      grep { length and ( !$bounded or $allowed{$_} ) and !$seen{$_}++ }
      split /\s+/, $requested;
    return '' unless @scopes;

    # getScope() reads the user data used by the scope rules in userData
    $req->userData($userData);
    my $scope = $self->oidc->getScope( $req, $targetRp, join( ' ', @scopes ) );
    return join ' ', grep { length and ( !$bounded or $allowed{$_} ) }
      split /\s+/, ( $scope // '' );
}

# Read all the values of a parameter. In scalar context, $req->param() returns
# only the last one, but "audience" (RFC 8693 section 2.1) and "resource"
# (RFC 8707 section 2) may be repeated. Repetitions and empty values are
# removed.
# @return list of distinct values
sub _parameterValues {
    my ( $self, $req, $name ) = @_;

    # In list context, Plack::Request::param() returns all the values
    my %seen;
    return grep { defined and length and !$seen{$_}++ } $req->param($name);
}

# Build the target of a token exchange request
# @param rp the requesting Relying Party
# @param clientId its Client-ID
# @param audience the requested audience (optional)
# @return target hashref: {audience, rp}
sub _target {
    my ( $self, $rp, $clientId, $audience ) = @_;
    my $target = { audience => $audience };
    if ( !$audience or $audience eq $clientId ) {
        $target->{rp} = $rp;
    }
    else {
        my ($res) = grep {
            $self->oidc->rpOptions->{$_}->{oidcRPMetaDataOptionsClientID} eq
              $audience
        } keys %{ $self->oidc->rpOptions };
        $target->{rp} = $res;
    }
    return $target;
}

# Audiences of a target: the ones of its RP, or the requested audience only
# when it is not a known RP (validateAudience() may accept such audience)
# @return list of audiences
sub _targetAudiences {
    my ( $self, $rp, $target ) = @_;
    return @{ $self->oidc->getAudiences( $target->{rp} ) } if $target->{rp};
    return ( $target->{audience} ) if $target->{audience};
    return @{ $self->oidc->getAudiences($rp) };
}

# Answer invalid_target: the requested targets cannot be served (RFC 8693
# section 2.2.2). The requested values are only logged: they must not be
# copied into error_description (RFC 6749 section 5.2 restricts its charset)
sub _invalidTarget {
    my ( $self, $req, $description, $detail ) = @_;
    $self->userLogger->error("Token exchange: $description ($detail)");
    $req->response(
        $self->oidc->sendOIDCError( $req, 'invalid_target', 400, $description )
    );
    return PE_SENDRESPONSE;
}

# Refuse a request accepted by this plugin (RFC 6749 section 5.2, RFC 8693
# section 2.2.2). The reason is only logged
# @param error OAuth2 error code
# @param message logged reason
# @param code HTTP status (default: 400)
sub _tokenExchangeError {
    my ( $self, $req, $error, $message, $code ) = @_;
    $code ||= 400;
    if ( $code >= 500 ) {
        $self->logger->error("Token exchange failed ($error): $message");
    }
    else {
        $self->userLogger->warn("Token exchange refused ($error): $message");
    }
    $req->response( $self->oidc->sendOIDCError( $req, $error, $code ) );
    return PE_SENDRESPONSE;
}

# OPTIONAL METHOD
#
# Return the "act" claim carried by the subject token, if any, so that the
# delegation chain can be kept in the new token (RFC 8693 section 4.1).
sub getAct {
    return undef;
}

# Check a delegation chain (RFC 8693 section 4.1): every level is a hash with
# a non-empty "sub" string, and may contain a nested "act"
# @param act delegation chain
# @return its depth, 0 if it is malformed. Levels beyond
# MAX_ACT_CHAIN_DEPTH + 1 are not checked
sub _actDepth {
    my ( $self, $act ) = @_;
    my $depth = 0;
    while ( defined $act ) {
        return 0
          unless ref($act) eq 'HASH'
          and defined $act->{sub}
          and !ref( $act->{sub} )
          and length $act->{sub};
        return $depth if ++$depth > MAX_ACT_CHAIN_DEPTH;
        $act = $act->{act};
    }
    return $depth;
}

1;
__END__

=pod

=encoding utf8

=head1 NAME

Lemonldap::NG::Portal::Lib::OIDCTokenExchange - Base class for building OpenID
Connect token exchange systems.

=head1 SYNOPSIS

  use Mouse
  extends 'Lemonldap::NG::Portal::Lib::OIDCTokenExchange';
  
  sub validateAudience {
    my ( $self, $req, $rp, $target, $requestedTokenType ) = @_;
    #
    # verify and update if needed:
    # * $target->{audience}
    # * $target->{rp}
    #
    return 1;
  }
  
  sub getUid {
    my ( $self, $req, $rp, $subjectToken, $subjectTokenType ) = @_;
    #
    # verify subjectToken
    #
    return 1;
  }

=head1 DESCRIPTION

When L<Lemonldap::NG|https://lemonldap-ng.org> detects a
L<Oauth2 token exchange|https://datatracker.ietf.org/doc/html/rfc8693> request,
it searches for a plugin able to respond. If no one returns a valid response,
it rejects the requests.

B<Lemonldap::NG::Portal::Lib::OIDCTokenExchange> permits one to build such
plugin by just writing two methods. Of course you need then to load the module
for example using L<Enabling custom plugin|https://lemonldap-ng.org/documentation/latest/plugincustom.html#enabling-your-plugin>.

=head2 Methods to write

=head3 validateAudience

The goal of C<validateAudience()> is to validate the requested B<audience>.

If a non-null value is returned, then the request is accepted and Lemonldap::NG
will build new C<access_token>, C<id_token> and C<refresh_token> using the
values included into C<$target> hash.

If a null value is returned, Lemonldap::NG will try the next plugin.

Parameters:

=over

=item * B<$req>, the L<Lemonldap::NG::Portal::Main::Request> object

=item * B<$rp>, the internal LLNG name of the Relying Party which pushed the request

=item * B<$target>, a hash value with 2 keys:

=over

=item * B<audience>, the requested audience

=item * B<rp>: if B<Lemonldap::NG> found a known Relying Party which Client-ID
matches with requested audience, its name is put here, else this value is
undefined.

=back

This value can be modified inside C<validateAudience> and will be used to generate
the new C<access_token>.

=item * B<$requestedTokenType>, the type of the requested token. Since this
class always issues an access token, this value is always B<access_token> or
I<undef>: requests for another token type are left to the other plugins.

=back

When several different B<audience> parameters are given,
C<validateAudience()> is called once per audience, each time with its own
C<$target>: the plugin handles the request if at least one of them is
accepted. Then, if C<getUid()> accepts the subject token, the request is
rejected with C<invalid_target>, since an exchanged token is issued for a
single target. Otherwise, the next plugin is tried.

The B<resource> parameters are checked against the audiences of the target
only after C<validateAudience()> and C<getUid()> accepted the request. See the
"OpenID Connect Token Exchange" page of the administrator documentation.

=head3 getUid

C<getUid()> is a boolean method to validate the token given in the request.

If a non-null value is returned, then the request is accepted. Else Lemonldap::NG
will try the next plugin.

Parameters:

=over

=item * B<$req>, the L<Lemonldap::NG::Portal::Main::Request> object

=item * B<$rp>, the internal LLNG name of the Relying Party which pushed the request

=item * B<$subjectToken>, the token given in the request

=item * B<$subjectTokenType>, the type of the given token. This value is always
one of:

=over

=item * B<access_token>

=item * B<refresh_token>

=item * B<id_token>

=item * B<saml1>

=item * B<saml2>

=item * I<undef>

=back

=back

C<getUid()> may also describe the subject token by setting
C<< $req->data->{oidcTokenExchangeSubject} >> to a hash with these
optional keys:

=over

=item * B<scope>: the scope granted to the subject token. The scope of the
exchanged token is then limited to it, and defaults to it when the request has
no C<scope> parameter. An empty string grants nothing.

=item * B<user_session_id>: the SSO session the subject token is tied to. The
exchanged tokens are then tied to this session (and built from its data)
instead of being offline tokens.

=back

=head2 Optional method to write

=head3 getAct

C<getAct()> returns the C<act> claim carried by the subject token, if any. It
is used to build the C<act> claim of the new token and to keep the delegation
chain described in RFC 8693 section 4.1.

A new actor (the requesting client) is only added when the token is requested
for another client: C<$target-E<gt>{rp}> set by C<validateAudience()> is not
the requesting RP or, if C<validateAudience()> leaves it undefined, the
audience is not the Client-ID of the requesting RP. A token obtained for the
same client is not a new delegation.

If a hash is returned, it is nested inside the new C<act> claim, or kept as is
when there is no new actor. If nothing is returned (default behavior), the new
C<act> claim only contains the requesting client, and there is no C<act>
claim when there is no new actor.

The returned chain must be a hash with a C<sub> string at every level, and its
depth (including the new actor) is limited to 10: otherwise the request is
rejected with C<invalid_request>.

Parameters are the same as for C<getUid()>.

=head1 AUTHORS

=over

=item * LemonLDAP::NG team L<http://lemonldap-ng.org/team>

=back

=head1 BUG REPORT

Use OW2 system to report bug or ask for features:
L<https://gitlab.ow2.org/lemonldap-ng/lemonldap-ng/issues>

=head1 DOWNLOAD

Lemonldap::NG is available at
L<https://lemonldap-ng.org/download>

=head1 COPYRIGHT AND LICENSE

See COPYING file for details.

This library is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2, or (at your option)
any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see L<http://www.gnu.org/licenses/>.

=cut
