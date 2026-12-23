package Lemonldap::NG::Portal::Issuer::OpenIDConnect;

use strict;
use HTML::Entities             qw(encode_entities);
use JSON                       qw(from_json to_json);
use Lemonldap::NG::Common::JWT qw(getJWTPayload);
use Mouse;
use URI;
use Lemonldap::NG::Common::FormEncode;
use Lemonldap::NG::Portal::Main::Constants qw(
  portalConsts
  PE_OK
  PE_DONE
  PE_ERROR
  PE_CONFIRM
  PE_LOGOUT_OK
  PE_PASSWORD_OK
  PE_BADCREDENTIALS
  PE_UNAUTHORIZEDURL
  PE_UNAUTHORIZEDPARTNER
  PE_UNKNOWNPARTNER
  PE_OIDC_SERVICE_NOT_ALLOWED
  PE_FIRSTACCESS
  PE_SENDRESPONSE
  PE_SLO_ERROR
);

our $VERSION = '2.24.0';

extends qw(
  Lemonldap::NG::Portal::Main::Issuer
  Lemonldap::NG::Portal::Lib::OpenIDConnect
);

with 'Lemonldap::NG::Portal::Lib::LazyLoadedConfiguration',
  'Lemonldap::NG::Common::OpenIDConnect::Metadata',
  'Lemonldap::NG::Portal::Lib::Key';

# INTERFACE

sub beforeAuth { 'exportRequestParameters' }
use constant hook => { updateSessionId => 'updateOidcSecondarySessions' };

# INITIALIZATION

use constant sessionKind => 'OIDCI';

has rule        => ( is => 'rw' );
has ssoMatchUrl => ( is => 'rw' );

has iss => (
    is      => 'ro',
    lazy    => 1,
    default => sub {
        $_[0]->conf->{oidcServiceMetaDataIssuer}
          || $_[0]->p->HANDLER->tsv->{portal}->();
    }
);

has amrRules => ( is => 'rw', default => sub { {} } );

sub get_issuer {
    my ( $self, $req ) = @_;
    if ( $self->iss ) {
        return $self->iss;
    }
    else {
        return $req->portal;
    }
}

# OIDC has 6 endpoints managed here as PSGI endpoints or in run() [Main/Issuer.pm
# manage transparent authentication for run()]:
#  - authorize   : in run()
#  - logout      : in run()
#                  => endSessionDone() for unauth users
#  - checksession: => checkSession()   for all
#  - token       : => token()          for unauth users (RP)
#  - userinfo    : => userInfo()       for unauth users (RP)
#  - jwks        : => jwks()           for unauth users (RP)
#  - introspect  : => introspection()  for unauth users (RP)
#
# The dynamic registration endpoint is handled by the
# Plugins::OIDC::DynamicRegistration plugin.
#
# Other paths will be handle by run() and return PE_ERROR
#
# .well-known/openid-configuration is handled by metadata()

sub init {
    my ($self) = @_;

    # Parse activation rule
    my $hd = $self->p->HANDLER;
    $self->logger->debug(
        "OIDC rule -> " . $self->conf->{issuerDBOpenIDConnectRule} );
    my $rule =
      $hd->buildSub(
        $hd->substitute( $self->conf->{issuerDBOpenIDConnectRule} ) );
    unless ($rule) {
        my $error = $hd->tsv->{jail}->error || '???';
        $self->error("Bad OIDC activation rule -> $error");
        return 0;
    }
    $self->{rule} = $rule;

    return 0
      unless $self->Lemonldap::NG::Portal::Main::Issuer::init();

    # Preloading RPs should not be needed thanks to lazy loading, but is
    # required to make sp:confKey display rules work (#3058)
    $self->loadRPs;

    # Manage RP requests
    $self->addRouteFromConf(
        'Unauth',
        oidcServiceMetaDataEndSessionURI    => 'endSessionDone',
        oidcServiceMetaDataCheckSessionURI  => 'checkSession',
        oidcServiceMetaDataTokenURI         => 'token',
        oidcServiceMetaDataUserInfoURI      => 'unauthUserInfo',
        oidcServiceMetaDataJWKSURI          => 'jwks',
        oidcServiceMetaDataIntrospectionURI => 'introspection',
        oidcServiceMetaDataRevokeURI        => 'unauthRevokeToken',
    );

    # Manage user requests
    $self->addRouteFromConf(
        'Auth',
        oidcServiceMetaDataCheckSessionURI  => 'checkSession',
        oidcServiceMetaDataTokenURI         => 'token',
        oidcServiceMetaDataUserInfoURI      => 'userInfo',
        oidcServiceMetaDataJWKSURI          => 'jwks',
        oidcServiceMetaDataIntrospectionURI => 'introspection',
        oidcServiceMetaDataRevokeURI        => 'authRevokeToken',
    );

    # Dynamic registration: the OIDC::DynamicRegistration plugin is loaded only
    # when the feature is allowed (see Main::Plugins). Register the URI here
    # when it is disabled, so that clients get an explicit 403 instead of
    # falling back to the portal login page
    unless ( $self->conf->{oidcServiceAllowDynamicRegistration} ) {
        my $uri =
          $self->conf->{oidcServiceMetaDataRegistrationURI} || 'register';
        foreach my $type (qw(Unauth Auth)) {
            my $adder = "add${type}Route";
            $self->$adder(
                $self->path => { $uri => 'registrationDisabled' },
                [ 'GET', 'POST' ]
            );
        }
    }

    # Metadata (.well-known/openid-configuration)
    $self->addUnauthRoute(
        '.well-known' => { 'openid-configuration' => 'metadata' },
        ['GET']
    ) unless $self->conf->{oidcServiceHideMetadata};
    $self->addAuthRoute(
        '.well-known' => { 'openid-configuration' => 'metadata' },
        ['GET']
    );
    my $m =
        '^/'
      . $self->path . '/+(?:'
      . join( '|',
        $self->conf->{oidcServiceMetaDataAuthorizeURI},
        $self->conf->{oidcServiceMetaDataEndSessionURI},
      ) . ')';
    $self->ssoMatchUrl(qr/$m/);

    while ( my ( $amr_value, $rule ) =
        each %{ $self->conf->{oidcServiceMetaDataAmrRules} || {} } )
    {
        $self->logger->debug("Compiling AMR rule for $amr_value");
        my $compiled_rule =
          $self->p->buildRule( $rule, "amr rule for $amr_value" );
        $self->amrRules->{$amr_value} = $compiled_rule if $compiled_rule;
    }

    return 1;
}

# CONFIGURATION LOADING

# Get Relying Party corresponding to a Client ID
# This will lazy-load the corresponding config from either LLNG configuration
# or from a plugin.
# @param client_id Client ID
# @return String result
sub getRP {
    my ( $self, $client_id ) = @_;
    my $rp;
    my $result = $self->lazy_load_config($client_id);
    return $result->{confKey};
}

# Handles configuration loading of RPs
# this method is called by the LazyLoadedConfiguration role
sub load_config {
    my ( $self, $client_id ) = @_;

    my @confKeys = grep {
        $self->conf->{oidcRPMetaDataOptions}->{$_}
          ->{oidcRPMetaDataOptionsClientID} eq $client_id
    } keys %{ $self->conf->{oidcRPMetaDataOptions} || {} };

    # Found this client_id in configuration,
    # load it permanently (until next conf reload)
    if (@confKeys) {
        my $confKey = $confKeys[0];
        $self->logger->debug("Loading $client_id from LLNG config $confKey");
        if ( $self->load_rp_from_llng_conf($confKey) ) {
            return { info => { confKey => $confKey } };
        }
        else {
            # This marks the RP as permanently not loaded
            # (until next config reload)
            return {};
        }
    }

    # Not found in config, try to load from hook
    my $config = {};
    my $res =
      $self->p->processHook( {}, 'getOidcRpConfig', $client_id, $config );
    if ( $res and $res != PE_OK ) {
        return;
    }

    my $info;
    if ( $config->{confKey} ) {

        $self->logger->debug(
            "Loading $config->{confKey} from getOidcRpConfig hook");

        # Make sure Client ID is correctly set in options
        $config->{options}->{oidcRPMetaDataOptionsClientID} = $client_id;

        # Make sure load_rp succeeds before remembering the confKey
        if ( $self->load_rp(%$config) ) {
            $info = { confKey => $config->{confKey} };
        }

    }

    # You can set a negative TTL in getOidcRpConfig hook even if you don't find
    # anything to avoid doing too many lookups
    my $ttl = $config->{ttl};
    return { ( $ttl ? ( ttl => $ttl ) : () ),
        ( $info ? ( info => $info ) : () ) };
}

# Load all OpenID Connect Relying Parties from configuration
sub loadRPs {
    my ($self) = @_;

    # Check presence of at least one relying party in configuration
    unless ( $self->conf->{oidcRPMetaDataOptions}
        and keys %{ $self->conf->{oidcRPMetaDataOptions} } )
    {
        $self->logger->warn(
            "No OpenID Connect Relying Party found in configuration");
        return 1;
    }

    foreach my $rp ( keys %{ $self->conf->{oidcRPMetaDataOptions} || {} } ) {
        my $client_id = $self->conf->{oidcRPMetaDataOptions}->{$rp}
          ->{oidcRPMetaDataOptionsClientID};
        if ($client_id) {
            $self->lazy_load_config($client_id);
        }
        else {
            $self->logger->warn("RP $rp has no Client ID");
        }
    }
    return 1;
}

# RUNNING METHODS

sub ssoMatch {
    my ( $self, $req ) = @_;
    my $lh = $req->param('login_hint');
    $req->data->{suggestedLogin} ||= $lh if $lh;
    return ( $req->uri =~ $self->ssoMatchUrl ? 1 : 0 );
}

# Main method (launched only for authenticated users, see Main/Issuer.pm)
# run() manages only "authorize" and "logout" endpoints.
sub run {
    my ( $self, $req, $path ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};

    # Check activation rule
    unless ( $self->rule->( $req, $req->sessionInfo ) ) {
        $self->userLogger->error('OIDC service not authorized');
        return PE_OIDC_SERVICE_NOT_ALLOWED;
    }

    if ($path) {

        # Convert old format OIDC Consents
        my $ConvertedConsents = $self->_convertOldFormatConsents($req);
        $self->logger->debug("$ConvertedConsents consent(s) converted");

        # AUTHORIZE
        if ( $path eq $self->conf->{oidcServiceMetaDataAuthorizeURI} ) {
            $self->logger->debug(
                "URL detected as an OpenID Connect AUTHORIZE URL");
            return $self->_authorizeEndpoint($req);

        }
        elsif ( $path eq $self->conf->{oidcServiceMetaDataEndSessionURI} ) {
            $self->logger->debug(
                "URL detected as an OpenID Connect END SESSION URL");
            return $self->_rpInitiatedLogout($req);
        }
    }

    unless ($path) {
        $self->logger->warn( "Direct access to /oauth2"
              . ( $req->env->{REFERER} ? " ($req->{env}->{REFERER})" : '' ) );
        return PE_OK;
    }

    $self->logger->error(
        $path
        ? "Unknown OIDC endpoint: $path, skipping"
        : 'No OIDC endpoint found, aborting'
    );
    return PE_ERROR;
}

# Dynamic registration endpoint while oidcServiceAllowDynamicRegistration is
# not enabled: the plugin is not loaded, so this method is registered instead
sub registrationDisabled {
    my ( $self, $req ) = @_;

    # RFC 7591 section 3.2.2 defines no error code for a disabled endpoint,
    # and a disabled endpoint is not a server failure
    $self->logger->error("Dynamic registration is not allowed");
    return $self->sendError( $req, 'Dynamic registration is not allowed', 403 );
}

# Return the redirection URI of the request when errors can be sent back to
# the client: RFC 6749 section 4.1.2.1 requires it when the client and its
# redirection URI are valid, and section 3.1.2.4 forbids redirecting to an URI
# that is not registered. This method never fails: an invalid URI is reported
# later by _checkErrorsInAuthorizeEndpoint()
# @param already redirection URI already validated (the request object may not
# have changed it)
# @return the validated redirection URI, undef otherwise
sub _checkAuthorizeRedirectUri {
    my ( $self, $req, $rp, $oidc_request, $already ) = @_;

    my $redirect_uri = $oidc_request->{'redirect_uri'};

    # Not provided (yet): the request object may contain it
    return unless $redirect_uri;

    # Already validated and unchanged
    return $already if ( $already and $already eq $redirect_uri );

    return
      unless $self->_validateRedirectUri( $req, $rp, $redirect_uri,
        "authorization" );

    return $redirect_uri;
}

# Send an authorization error back to the client when its client_id and its
# redirection URI are known to be valid, and display a portal error page
# otherwise: RFC 6749 section 3.1.2.4 forbids redirecting to an URI that is
# not registered
sub _sendAuthorizeError {
    my ( $self, $req, $oidc_request, $redirect_uri, $error, $description ) = @_;

    if ($redirect_uri) {
        my $flow = $self->getFlowType( $oidc_request->{'response_type'} )
          || 'authorizationcode';
        my $response_mode = $oidc_request->{'response_mode'};

        # The requested mode is not allowed for this flow (it is the reason of
        # the error): use the default mode of the flow instead
        $response_mode = undef
          unless $self->isResponseModeAllowed( $flow, $response_mode );

        return $self->returnRedirectError( $req, $redirect_uri,
            $error, $description, undef, $oidc_request->{'state'},
            $flow,  $response_mode );
    }

    return $self->_failAuthorize( $req, msg => $description );
}

sub _checkErrorsInAuthorizeEndpoint {
    my ( $self, $req ) = @_;

    # RFC 6749 section 3.1: request parameters MUST NOT be included more than
    # once. "resource" may be repeated (RFC 8707 section 2). As the client and
    # its redirection URI are not validated yet, the user is informed with a
    # portal error page
    if ( $self->hasDuplicatedParameters( $req, 'resource' ) ) {
        return $self->_failAuthorize( $req,
            msg => "Duplicated parameters in authorization request" );
    }

    # Get and save parameters
    my $oidc_request = {};
    foreach my $param (
        qw/response_type scope client_id state redirect_uri nonce
        response_mode display prompt max_age ui_locales id_token_hint
        login_hint acr_values claims request request_uri code_challenge
        code_challenge_method/
      )
    {
        # Keep "0" values (max_age=0 for example)
        my $value = $req->param($param);
        if ( defined $value and length $value ) {
            $oidc_request->{$param} = $value;
            $self->logger->debug(
                "OIDC request parameter $param: " . $oidc_request->{$param} );
            $self->p->setHiddenFormValue( $req, $param, $oidc_request->{$param},
                '', 0 );
        }
    }

    my $h = $self->p->processHook( $req, 'oidcGotRequest', $oidc_request );
    return $self->_failAuthorize(
        $req,
        message => "oidcGotRequest hook failed",
        res     => $h
    ) if ( $h != PE_OK );

    # Client ID must be provided and cannot come from
    # request or request_uri
    unless ( $oidc_request->{'client_id'} ) {
        return $self->_failAuthorize( $req, msg => "Client ID is required" );
    }

    # Check client_id
    my $client_id = $oidc_request->{'client_id'};
    $self->logger->debug("Request from client id $client_id");

    # Verify that client_id is registered in configuration
    my $rp = $self->getRP($client_id);

    unless ($rp) {
        return $self->_failAuthorize(
            $req,
            msg => (
                    "No registered Relying Party found with"
                  . " client_id $client_id"
            ),
            res => PE_UNKNOWNPARTNER
        );
    }
    else {
        $self->logger->debug("Client id $client_id matches RP $rp");
    }

    # RFC 6749 section 4.1.2.1: when the client and its redirection URI are
    # valid, errors must be sent back to the client; section 3.1.2.4 forbids
    # redirecting to an URI that is not registered. Validate the redirection
    # URI as soon as possible, so that the checks below can answer with a
    # redirection. The request object may change it, so it is checked again
    # after its content has been applied
    my $checked_redirect_uri =
      $self->_checkAuthorizeRedirectUri( $req, $rp, $oidc_request );

    # Detect requested flow
    my $response_type = $oidc_request->{'response_type'};

    unless ($response_type) {
        return $self->_sendAuthorizeError( $req, $oidc_request,
            $checked_redirect_uri,
            'invalid_request', "No response type provided" );
    }

    my $flow = $self->getFlowType($response_type);

    unless ($flow) {
        return $self->_sendAuthorizeError( $req, $oidc_request,
            $checked_redirect_uri, 'unsupported_response_type',
            "Unknown response type: $response_type" );
    }
    $self->logger->debug(
        "OIDC $flow flow requested (response type: $response_type)");

    # Check if response mode is allowed for flow
    my $response_mode = $oidc_request->{'response_mode'};
    if ( !$self->isResponseModeAllowed( $flow, $response_mode ) ) {
        return $self->_sendAuthorizeError( $req, $oidc_request,
            $checked_redirect_uri, 'invalid_request',
            "Response mode $response_mode is not allowed in $flow flow" );
    }

    # Scope must be provided and cannot come from request or request_uri:
    # OpenID Connect Core section 6.1 requires it in the OAuth 2.0 request
    # syntax even when the request object contains it, so it is checked before
    # the request object is applied
    unless ( $oidc_request->{'scope'} ) {
        return $self->_sendAuthorizeError( $req, $oidc_request,
            $checked_redirect_uri, 'invalid_request', "Scope is required" );
    }

    # Extract request_uri/request parameter
    if ( my $request_uri = $oidc_request->{'request_uri'} ) {
        unless (
            $self->isUriAllowedForRP(
                $request_uri, $rp, "oidcRPMetaDataOptionsRequestUris", 1
            )
          )
        {
            return $self->_sendAuthorizeError( $req, $oidc_request,
                $checked_redirect_uri, 'invalid_request_uri',
                "Request URI $request_uri is not allowed for $rp" );
        }

        my $request = $self->getRequestJWT( $request_uri, $rp );

        unless ($request) {
            return $self->_sendAuthorizeError( $req, $oidc_request,
                $checked_redirect_uri,
                'invalid_request_uri', "Error with Request URI resolution" );
        }
        $oidc_request->{'request'} = $request;
    }

    my $authMethod;
    if ( $oidc_request->{'request'} ) {
        if ( my ( $request, $alg ) =
            $self->decodeJWT( $oidc_request->{'request'}, undef, $rp ) )
        {
            $self->logger->debug("JWT signature request verified");

            $authMethod =
              $alg =~ /^HS/i
              ? 'client_secret_jwt'
              : 'private_key_jwt';

            # client_id and response_type must match the request: check both
            # before applying anything, so that the error is not sent with a
            # partially overridden request (state, response_mode, ...)
            foreach my $param (qw(client_id response_type)) {
                next unless exists $request->{$param};
                next
                  if (
                    ( $oidc_request->{$param} // '' ) eq $request->{$param} );
                return $self->_sendAuthorizeError(
                    $req,
                    $oidc_request,
                    $checked_redirect_uri,
                    'invalid_request_object',
                    "$param from request JWT ("
                      . ( $oidc_request->{$param} // '' )
                      . ") does not match $param from request URI ("
                      . $request->{$param} . ")"
                );
            }

            # Override OIDC parameters by request content
            foreach ( keys %$request ) {
                $self->logger->debug( "Override $_ OIDC param"
                      . " by value present in request parameter" );
                $oidc_request->{$_} = $request->{$_};
                $self->p->setHiddenFormValue( $req, $_, $request->{$_}, '', 0 );
            }
        }
        else {
            return $self->_sendAuthorizeError( $req, $oidc_request,
                $checked_redirect_uri, 'invalid_request_object',
                "JWT signature request can not be verified" );
        }
    }

    # The request object may have changed the redirection URI and the response
    # mode
    $checked_redirect_uri =
      $self->_checkAuthorizeRedirectUri( $req, $rp, $oidc_request,
        $checked_redirect_uri );

    $response_mode = $oidc_request->{'response_mode'};
    if ( !$self->isResponseModeAllowed( $flow, $response_mode ) ) {
        return $self->_sendAuthorizeError( $req, $oidc_request,
            $checked_redirect_uri, 'invalid_request',
            "Response mode $response_mode is not allowed in $flow flow" );
    }

    # Check all required parameters
    unless ( $oidc_request->{'redirect_uri'} ) {
        return $self->_failAuthorize( $req, msg => "Redirect URI is required" );
    }
    if ( $flow eq "implicit" and not defined $oidc_request->{'nonce'} ) {
        return $self->_failAuthorize( $req,
            msg => "Nonce is required for implicit flow" );
    }

    # Check redirect_uri: _checkAuthorizeRedirectUri() only recorded whether
    # errors could be redirected
    unless ($checked_redirect_uri) {
        my $redirect_uri = $oidc_request->{'redirect_uri'};
        return $self->_failAuthorize(
            $req,
            msg        => "Redirect URI $redirect_uri not allowed",
            res        => PE_UNAUTHORIZEDURL,
            userLogger => 1,
        );
    }

    # Check if flow is allowed
    if ( $flow eq "authorizationcode"
        and not $self->conf->{oidcServiceAllowAuthorizationCodeFlow} )
    {
        return $self->returnRedirectError(
            $req,
            $oidc_request->{'redirect_uri'},
            "unsupported_response_type",
            "Authorization code flow not allowed",
            undef,
            $oidc_request->{'state'},
            $flow,
            $oidc_request->{'response_mode'}
        );
    }
    if ( $flow eq "implicit"
        and not $self->conf->{oidcServiceAllowImplicitFlow} )
    {
        return $self->returnRedirectError(
            $req,                        $oidc_request->{'redirect_uri'},
            "unsupported_response_type", "Implicit flow not allowed",
            undef,                       $oidc_request->{'state'},
            $flow,                       $oidc_request->{'response_mode'}
        );
    }
    if ( $flow eq "hybrid"
        and not $self->conf->{oidcServiceAllowHybridFlow} )
    {
        return $self->returnRedirectError(
            $req,                        $oidc_request->{'redirect_uri'},
            "unsupported_response_type", "Hybrid flow not allowed",
            undef,                       $oidc_request->{'state'},
            $flow,                       $oidc_request->{'response_mode'}
        );
    }

    # Check if authentication was required
    if (
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAuthRequiredForAuthorize}
      )
    {
        $self->logger->debug('JWS authentication is required');
        unless ($authMethod) {
            return $self->returnRedirectError(
                $req,              $oidc_request->{'redirect_uri'},
                'invalid_request', 'JWS authentication required',
                undef,             $oidc_request->{'state'},
                $flow,             $oidc_request->{'response_mode'}
            );
        }
        my $methodAllowed =
          $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAuthMethod};
        if ( $methodAllowed and $authMethod ne $methodAllowed ) {
            return $self->returnRedirectError(
                $req,
                $oidc_request->{'redirect_uri'},
                'invalid_request_object',
                "Authentication must use $methodAllowed",
                undef,
                $oidc_request->{'state'},
                $flow,
                $oidc_request->{'response_mode'}
            );
        }
    }

    # Check if state is required
    if ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAuthnRequireState}
        and not( $oidc_request->{'state'} ) )
    {
        return $self->returnRedirectError(
            $req,              $oidc_request->{'redirect_uri'},
            "invalid_request", "State required",
            undef,             undef, $flow, $oidc_request->{'response_mode'}
        );
    }

    # Check if nonce is required
    if ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAuthnRequireNonce}
        and not( $oidc_request->{'nonce'} ) )
    {
        return $self->returnRedirectError(
            $req,              $oidc_request->{'redirect_uri'},
            "invalid_request", "Nonce required",
            undef,             undef, $flow, $oidc_request->{'response_mode'}
        );
    }

    # Check scope validity
    # We use a slightly more relaxed version of
    # https://tools.ietf.org/html/rfc6749#appendix-A.4
    # To be tolerant of user error (trailing spaces, etc.)
    # Scope names are restricted to printable ASCII characters,
    # excluding double quote and backslash
    unless ( $oidc_request->{'scope'} =~ /^[\x20\x21\x23-\x5B\x5D-\x7E]*$/ ) {
        return $self->returnRedirectError(
            $req,            $oidc_request->{'redirect_uri'},
            'invalid_scope', 'Submitted scope is not valid',
            undef,           $oidc_request->{'state'},
            $flow,           $oidc_request->{'response_mode'}
        );
    }

    # Check openid scope
    unless ( $self->_hasScope( 'openid', $oidc_request->{'scope'} ) ) {
        return $self->returnRedirectError(
            $req,            $oidc_request->{'redirect_uri'},
            'invalid_scope', 'No openid scope found',
            undef,           $oidc_request->{'state'},
            $flow,           $oidc_request->{'response_mode'}
        );
    }
    $req->data->{_oidc_request} = $oidc_request;
    $req->data->{_oidc_rp}      = $rp;
    $req->data->{_oidc_flow}    = $flow;
    return ();
}

sub _authorizeEndpoint {
    my ( $self, $req ) = @_;

    my $res = $self->_checkErrorsInAuthorizeEndpoint($req);

    # An error answered with the "form_post" response mode returns PE_OK, so
    # the check must be done on definedness, not on truthiness
    return $res if defined $res;
    my $oidc_request  = $req->data->{_oidc_request};
    my $rp            = $req->data->{_oidc_rp};
    my $flow          = $req->data->{_oidc_flow};
    my $client_id     = $oidc_request->{client_id};
    my $response_type = $oidc_request->{'response_type'};
    my $prompt        = $oidc_request->{'prompt'};

    # Check if this RP is authorized
    if ( my $rule = $self->rpRules->{$rp} ) {
        my $ruleVariables =
          { %{ $req->sessionInfo || {} }, _oidc_grant_type => $flow };
        unless ( $rule->( $req, $ruleVariables ) ) {
            if ( $prompt and $prompt =~ /\bnone\b/ ) {
                return $self->returnRedirectError(
                    $req,
                    $oidc_request->{'redirect_uri'},
                    'access_denied',
                    "User is not authorized to access $rp",
                    undef,
                    $oidc_request->{'state'},
                    $flow,
                    $oidc_request->{'response_mode'},
                    PE_UNAUTHORIZEDPARTNER
                );
            }
            else {
                return $self->_failAuthorize(
                    $req,
                    msg => (
                            'User '
                          . $req->sessionInfo->{ $self->conf->{whatToTrace} }
                          . " is not authorized to access $rp"
                    ),
                    res        => PE_UNAUTHORIZEDPARTNER,
                    userLogger => 1,
                );
            }
        }
    }

    my $spAuthnLevel = $self->rpLevelRules->{$rp}->( $req, $req->sessionInfo );
    $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAuthnLevel}
      || $self->conf->{defaultAuthnLevel}
      || 0;

    # RP may increase, but not lower, the requirement set in LLNG conf
    if (
        my $requested_authn_level = $self->_get_requested_authn_level(
            $oidc_request->{'acr_values'},
            $oidc_request->{'claims'}
        )
      )
    {
        if ( $requested_authn_level > $spAuthnLevel ) {
            $spAuthnLevel = $requested_authn_level;
        }
        else {
            $self->logger->info( "Ignoring requested authentication level "
                  . $requested_authn_level
                  . " because it is lower than minimum for this RP: $spAuthnLevel"
            );
        }
    }

    # Check if user needs to be reauthenticated. OIDC Core 3.1.2.1:
    # max_age=0 is equivalent to prompt=login
    my $max_age = $oidc_request->{'max_age'};
    if ( (
               ( $prompt and $prompt =~ /\blogin\b/ )
            or ( defined $max_age and $max_age eq '0' )
        )
        and (
            time - $req->sessionInfo->{_lastAuthnUTime} >
            $self->conf->{portalForceAuthnInterval} )
      )
    {
        $self->logger->debug( "Reauthentication required by Relying Party"
              . " in prompt or max_age parameter" );
        $req->pdata->{targetAuthnLevel} = $spAuthnLevel;
        return $self->reAuth($req);
    }

    # Check id_token_hint
    my $id_token_hint = $oidc_request->{'id_token_hint'};
    if ($id_token_hint) {

        $self->logger->debug("Check sub of ID Token $id_token_hint");

        # Check that id_token_hint sub match current user
        my $sub     = $self->getIDTokenSub($id_token_hint);
        my $user_id = $self->getUserIDForRP( $req, $rp, $req->{sessionInfo} );
        unless ( $sub eq $user_id ) {
            $self->logger->error(
                "ID Token hint sub $sub does not match user $user_id");
            return $self->returnRedirectError(
                $req,
                $oidc_request->{'redirect_uri'},
                'invalid_request',
                "Current user does not match id_token_hint sub",
                undef,
                $oidc_request->{'state'},
                $flow,
                $oidc_request->{'response_mode'}
            );
        }
        else {
            $self->logger->debug("ID Token hint sub $sub matches current user");
        }
    }

    my $_lastAuthnUTime = $req->{sessionInfo}->{_lastAuthnUTime};
    if ( $max_age && time > $_lastAuthnUTime + $max_age ) {
        $self->logger->debug(
                "Reauthentication forced because authentication time"
              . " ($_lastAuthnUTime) is too old (>$max_age s)" );
        $req->pdata->{targetAuthnLevel} = $spAuthnLevel;
        return $self->reAuth($req);
    }

    # Check if we have sufficient auth level
    my $authenticationLevel = $req->{sessionInfo}->{authenticationLevel} || 0;
    if ( $authenticationLevel < $spAuthnLevel ) {
        $self->logger->debug(
                "Insufficient authentication level for service $rp"
              . " (has: $authenticationLevel, want: $spAuthnLevel)" );

        # Reauth with sp auth level as target
        $req->pdata->{targetAuthnLevel} = $spAuthnLevel;
        return $self->upgradeAuth($req);
    }

    # OIDC Core 5.5.1.1: an essential "acr" claim that cannot be met is a
    # failed authentication attempt. Known values have already raised the
    # required level above, so only unknown values remain
    if ( $self->_isEssentialAcrUnmet( $oidc_request->{'claims'} ) ) {
        return $self->returnRedirectError(
            $req,
            $oidc_request->{'redirect_uri'},
            'unmet_authentication_requirements',
            'None of the requested acr values is supported',
            undef,
            $oidc_request->{'state'},
            $flow,
            $oidc_request->{'response_mode'}
        );
    }

    # Compute scopes
    my $req_scope = $oidc_request->{'scope'};
    my $scope     = $self->getScope( $req, $rp, $req_scope );

    # Obtain consent
    my $bypassConsent =
      $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsBypassConsent};
    if ($bypassConsent) {
        $self->logger->debug( "Consent is disabled for Relying Party $rp,"
              . " user will not be prompted" );
    }
    else {
        my $ask_for_consent = 1;
        my $_oidcConsents;
        my @RPoidcConsent = ();

        # Loading existing oidcConsents
        $self->logger->debug("Looking for OIDC Consents ...");

        if ( $req->{sessionInfo}->{_oidcConsents} ) {
            $_oidcConsents = eval {
                from_json( $req->{sessionInfo}->{_oidcConsents},
                    { allow_nonref => 1 } );
            };
            if ($@) {
                return $self->_failAuthorize( $req,
                    msg => "Corrupted session (_oidcConsents): $@" );
            }
        }
        else {
            $self->logger->debug("No OIDC Consent found");
            $_oidcConsents = [];
        }

        # Read existing RP
        @RPoidcConsent = grep { $_->{rp} eq $rp } @$_oidcConsents;
        unless (@RPoidcConsent) {
            $self->logger->debug("No Relying Party $rp Consent found");

            # Set default value
            push @RPoidcConsent, { rp => $rp, epoch => '', scope => '' };
        }

        if (   $RPoidcConsent[0]{rp} eq $rp
            && $RPoidcConsent[0]{epoch}
            && $RPoidcConsent[0]{scope} )
        {
            $ask_for_consent = 0;
            my $consent_time  = $RPoidcConsent[0]{epoch};
            my $consent_scope = $RPoidcConsent[0]{scope};
            $self->logger->debug(
                    "Consent already given for Relying Party $rp"
                  . " (time: $consent_time, scope: $consent_scope)" );

            # Check accepted scope
            my %accepted = map { $_ => 1 } split( /\s+/, $consent_scope );
            foreach my $requested_scope ( split( /\s+/, $scope ) ) {
                if ( $accepted{$requested_scope} ) {
                    $self->logger->debug(
                        "Scope $requested_scope already accepted");
                }
                else {
                    $self->logger->debug(
                        "Scope $requested_scope was not previously accepted");
                    $ask_for_consent = 1;
                    last;
                }
            }

            # Check prompt parameter
            $ask_for_consent = 1
              if ( $prompt and $prompt =~ /\bconsent\b/ );
        }
        if ($ask_for_consent) {
            my $confirmed = $self->p->userConfirmed($req);
            if ( $confirmed == 1 ) {
                $RPoidcConsent[0]{epoch} = time;
                $RPoidcConsent[0]{scope} = $scope;

                # Build new consent list by removing all references
                # to the current RP from the old list and appending the
                # new consent
                my @newoidcConsents =
                  grep { $_->{rp} ne $rp } @$_oidcConsents;
                push @newoidcConsents, $RPoidcConsent[0];
                $self->logger->debug("Append Relying Party $rp Consent");
                $self->p->updatePersistentSession( $req,
                    { _oidcConsents => to_json( \@newoidcConsents ) } );

                $self->logger->debug("Consent given for Relying Party $rp");
            }
            elsif ( $confirmed == -1 ) {
                $self->logger->debug(
                    "User refused consent for Relying party $rp");
                return $self->returnRedirectError(
                    $req,               $oidc_request->{'redirect_uri'},
                    "consent_required", "consent not given",
                    undef,              $oidc_request->{'state'},
                    $flow,              $oidc_request->{'response_mode'}
                );
            }
            else {
                $self->logger->debug(
                    "Request user consent for Relying Party $rp");

                # Return error if prompt is none
                if ( $prompt and $prompt =~ /\bnone\b/ ) {
                    $self->logger->debug(
                        "Consent is requiered but prompt is set to none");
                    return $self->returnRedirectError(
                        $req,               $oidc_request->{'redirect_uri'},
                        "consent_required", "consent required",
                        undef,              $oidc_request->{'state'},
                        $flow,              $oidc_request->{'response_mode'}
                    );
                }

                my $display_name =
                  $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsDisplayName};
                my $icon = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIcon};
                my $imgSrc;

                if ($icon) {
                    $imgSrc =
                      ( $icon =~ m#^https?://# )
                      ? $icon
                      : $self->p->staticPrefix . "/common/" . $icon;
                }

                my $scope_messages = {
                    openid         => 'yourIdentity',
                    profile        => 'yourProfile',
                    email          => 'yourEmail',
                    address        => 'yourAddress',
                    phone          => 'yourPhone',
                    offline_access => 'yourOffline',
                };
                my @list;
                foreach my $requested_scope ( split( /\s+/, $scope ) ) {
                    if ( my $message = $scope_messages->{$requested_scope} ) {
                        push @list, { m => $message };
                    }
                    else {
                        push @list,
                          {
                            m => 'anotherInformation',
                            n => $requested_scope
                          };
                    }
                }
                $req->info(
                    $self->loadTemplate(
                        $req,
                        'oidcGiveConsent',
                        params => {
                            displayName => $display_name,
                            imgUrl      => $imgSrc,
                            list        => \@list,
                        }
                    )
                );
                $req->data->{activeTimer} = 0;
                return PE_CONFIRM;
            }
        }
    }

    # Create session_state
    my $session_state = $self->createSessionState( $req->id, $client_id );

   # Check if PKCE is required
   # RequirePKCE=1 (or any truthy value except 2): PKCE is mandatory
   # RequirePKCE=2: PKCE or client_secret (checked at token endpoint)
   # Backward compatibility: JSON::true or any truthy value != 2 is treated as 1
    my $require_pkce =
      $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsRequirePKCE};
    if ( $require_pkce && $require_pkce != 2
        and !$oidc_request->{'code_challenge'} )
    {
        return $self->returnRedirectError(
            $req,              $oidc_request->{'redirect_uri'},
            'invalid_request', "Code challenge is required",
            undef,             $oidc_request->{'state'},
            $flow,             $oidc_request->{'response_mode'}
        );
    }

    # Accept only S256 as PKCE method (plain or missing method refused)
    if (
            $oidc_request->{'code_challenge'}
        and ( $oidc_request->{'code_challenge_method'} // '' ) ne 'S256'
        and (  $self->conf->{oidcServicePKCES256Only}
            or $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsPKCES256Only} )
      )
    {
        $self->userLogger->error(
            "Relying Party $rp: only S256 is accepted as PKCE method");
        return $self->returnRedirectError(
            $req,              $oidc_request->{'redirect_uri'},
            'invalid_request', "Code challenge method must be S256",
            undef,             $oidc_request->{'state'},
            $flow,             $oidc_request->{'response_mode'}
        );
    }

    my $offline = 0;
    if ( $self->_hasScope( 'offline_access', $scope ) ) {
        $offline = 1;

        # MUST ensure that the prompt parameter contains consent unless
        # other conditions for processing the request permitting offline
        # access the requested resources are in place; unless one or
        # both of these conditions are fulfilled, then it MUST ignore
        # the offline_access request,
        unless ( $bypassConsent
            or ( $prompt and $prompt =~ /\bconsent\b/ ) )
        {
            $self->logger->warn( "Offline access ignored, "
                  . "prompt parameter must contain \"consent\"" );
            $offline = 0;
        }

        # MUST ignore the offline_access request unless the Client is
        # using a response_type value that would result in an
        # Authorization Code being returned,
        if ( $response_type !~ /\bcode\b/ ) {
            $self->logger->warn( "Offline access incompatible "
                  . "with response type $response_type" );
            $offline = 0;
        }

        # Ignore offline_access request if not authorized by the RP
        unless ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAllowOffline} )
        {
            $self->logger->warn("Offline access not authorized for RP $rp");
            $offline = 0;
        }

        # Strip offline_access from scopes from now on
        $scope = join " ", grep !/^offline_access$/, split /\s+/, $scope;
    }

    # Authorization Code Flow
    if ( $flow eq "authorizationcode" ) {

        # Store data in session
        my $code_payload = {
            code_challenge        => $oidc_request->{'code_challenge'},
            code_challenge_method => $oidc_request->{'code_challenge_method'},
            nonce                 => $oidc_request->{'nonce'},
            offline               => $offline,
            redirect_uri          => $oidc_request->{'redirect_uri'},
            scope                 => $scope,
            req_scope             => $req_scope,
            client_id             => $client_id,
            user_session_id       => $req->id,
        };

        my $h = $self->p->processHook( $req, 'oidcGenerateCode',
            $oidc_request, $rp, $code_payload );
        return $self->_failAuthorize(
            $req,
            msg => "oidcGenerateCode hook failed",
            res => $h
        ) if ( $h != PE_OK );

        my $codeSession = $self->newAuthorizationCode( $rp, $code_payload );

        # Generate code
        my $code = $codeSession->id();

        $self->logger->debug("Generated code: $code");

        my $state = $oidc_request->{'state'};

        $self->p->registerProtectedAppAccess( $req,
            $req->sessionInfo->{ $self->conf->{whatToTrace} }, "oidc:$rp" );

        $self->auditLog(
            $req,
            code    => "ISSUER_OIDC_LOGIN_SUCCESS",
            rp      => $rp,
            message => (
                    'User '
                  . $req->sessionInfo->{ $self->conf->{whatToTrace} }
                  . " is authorized to access $rp"
            ),
            user => $req->sessionInfo->{ $self->conf->{whatToTrace} },
        );

        my $response_params = {
            ( $code  ? ( code  => $code )  : () ),
            ( $state ? ( state => $state ) : () ),
            (
                $session_state
                ? ( session_state => $session_state )
                : ()
            ),
        };

        $h = $self->p->processHook( $req, 'oidcGenerateAuthorizationResponse',
            $oidc_request, $rp, $response_params );
        return $h if ( $h != PE_OK );

        return $self->sendOidcResponse(
            $req, $flow,
            $oidc_request->{'response_mode'},
            $oidc_request->{'redirect_uri'},
            $response_params
        );
    }

    # Implicit Flow
    if ( $flow eq "implicit" ) {

        my $access_token;
        my $at_hash;

        my $release_claims_in_id_token = 1;
        if ( $response_type =~ /\btoken\b/ ) {

            $release_claims_in_id_token = 0;

            # Store data in access token
            # Generate access_token
            $access_token = $self->newAccessToken(
                $req, $rp, $scope,
                $req->sessionInfo,
                {
                    scope           => $scope,
                    rp              => $rp,
                    user_session_id => $req->id,
                    grant_type      => $flow,
                }
            );

            # Do not continue without an access token: the error redirect
            # would be overwritten by the response sent below
            unless ($access_token) {
                return $self->returnRedirectError(
                    $req,           $oidc_request->{'redirect_uri'},
                    "server_error", "Unable to create Access Token",
                    undef,          $oidc_request->{'state'},
                    $flow,          $oidc_request->{'response_mode'}
                );
            }

            $self->logger->debug("Generated access token: $access_token");

            # Compute hash to store in at_hash
            my $alg =
              $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIDTokenSignAlg};
            my ($hash_level) = ( $alg =~ /(?:\w{2})(\d{3})/ );
            $at_hash = $self->createHash( $access_token, $hash_level )
              if $hash_level;
        }

        my $id_token =
          $self->_generateIDToken( $req, $rp, $scope, $req->sessionInfo,
            $release_claims_in_id_token,
            { at_hash => $at_hash, nonce => $oidc_request->{nonce} } );

        unless ($id_token) {
            return $self->_failAuthorize( $req,
                msg => "Could not generate ID token" );
        }

        $self->logger->debug("Generated id token: $id_token");

        # Send token response
        my $expires_in =
          $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAccessTokenExpiration}
          || $self->conf->{oidcServiceAccessTokenExpiration};

        my $state = $oidc_request->{'state'};

        $self->auditLog(
            $req,
            code    => "ISSUER_OIDC_LOGIN_SUCCESS",
            rp      => $rp,
            message => (
                    'User '
                  . $req->sessionInfo->{ $self->conf->{whatToTrace} }
                  . " is authorized to access $rp"
            ),
            user => $req->sessionInfo->{ $self->conf->{whatToTrace} },
        );

        my $response_params = {
            id_token => $id_token,
            (
                $access_token
                ? (
                    token_type   => 'bearer',
                    access_token => $access_token
                  )
                : ()
            ),
            ( $expires_in              ? ( expires_in => $expires_in ) : () ),
            ( $state                   ? ( state      => $state )      : () ),
            ( ( $req_scope ne $scope ) ? ( scope      => $scope )      : () ),
            (
                $session_state ? ( session_state => $session_state )
                : ()
            )
        };

        my $h =
          $self->p->processHook( $req, 'oidcGenerateAuthorizationResponse',
            $oidc_request, $rp, $response_params );
        return $h if ( $h != PE_OK );

        return $self->sendOidcResponse(
            $req, $flow,
            $oidc_request->{'response_mode'},
            $oidc_request->{'redirect_uri'},
            $response_params
        );
    }

    # Hybrid Flow
    if ( $flow eq "hybrid" ) {

        my $access_token;
        my $id_token;
        my $at_hash;
        my $c_hash;

        # Hash level
        my $alg =
          $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIDTokenSignAlg};
        my ($hash_level) = ( $alg =~ /(?:\w{2})(\d{3})/ );

        # Store data in session
        my $codeSession = $self->newAuthorizationCode(
            $rp,
            {
                nonce           => $oidc_request->{'nonce'},
                offline         => $offline,
                redirect_uri    => $oidc_request->{'redirect_uri'},
                client_id       => $client_id,
                scope           => $scope,
                user_session_id => $req->id,
            }
        );

        # Generate code
        my $code = $codeSession->id();

        $self->logger->debug("Generated code: $code");

        # Compute hash to store in c_hash
        $c_hash = $self->createHash( $code, $hash_level )
          if $hash_level;

        my $release_claims_in_id_token = 1;
        if ( $response_type =~ /\btoken\b/ ) {

            $release_claims_in_id_token = 0;

            # Generate access_token
            $access_token = $self->newAccessToken(
                $req, $rp, $scope,
                $req->sessionInfo,
                {
                    scope           => $scope,
                    rp              => $rp,
                    user_session_id => $req->id,
                    grant_type      => $flow,
                }
            );

            unless ($access_token) {
                return $self->returnRedirectError(
                    $req,           $oidc_request->{'redirect_uri'},
                    "server_error", "Unable to create Access Token",
                    undef,          $oidc_request->{'state'},
                    $flow,          $oidc_request->{'response_mode'}
                );
            }

            $self->logger->debug("Generated access token: $access_token");

            # Compute hash to store in at_hash
            $at_hash = $self->createHash( $access_token, $hash_level )
              if $hash_level;
        }

        if ( $response_type =~ /\bid_token\b/ ) {

            $id_token = $self->_generateIDToken(
                $req, $rp, $scope,
                $req->sessionInfo,
                $release_claims_in_id_token,
                {
                    at_hash => $at_hash,
                    c_hash  => $c_hash,
                    nonce   => $oidc_request->{nonce},
                }
            );

            unless ($id_token) {
                return $self->_failAuthorize( $req,
                    msg => "Could not generate ID token" );
            }

            $self->logger->debug("Generated id token: $id_token");
        }

        my $expires_in =
          $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAccessTokenExpiration}
          || $self->conf->{oidcServiceAccessTokenExpiration};

        my $state = $oidc_request->{state};

        $self->auditLog(
            $req,
            code    => "ISSUER_OIDC_LOGIN_SUCCESS",
            rp      => $rp,
            message => (
                    'User '
                  . $req->sessionInfo->{ $self->conf->{whatToTrace} }
                  . " is authorized to access $rp"
            ),
            user => $req->sessionInfo->{ $self->conf->{whatToTrace} },
        );

        my $response_params = {
            code => $code,
            (
                $access_token
                ? (
                    token_type   => 'bearer',
                    access_token => $access_token
                  )
                : ()
            ),
            (
                $id_token ? ( id_token => $id_token )
                : ()
            ),
            ( $expires_in              ? ( expires_in => $expires_in ) : () ),
            ( $state                   ? ( state      => $state )      : () ),
            ( ( $req_scope ne $scope ) ? ( scope      => $scope )      : () ),
            (
                $session_state ? ( session_state => $session_state )
                : ()
            )
        };

        my $h =
          $self->p->processHook( $req, 'oidcGenerateAuthorizationResponse',
            $oidc_request, $rp, $response_params );
        return $h if ( $h != PE_OK );

        return $self->sendOidcResponse(
            $req, $flow,
            $oidc_request->{'response_mode'},
            $oidc_request->{'redirect_uri'},
            $response_params
        );
    }

    $self->logger->debug("None flow has been selected");
    return PE_OK;
}

sub _failAuthorize {
    my ( $self, $req, %params ) = @_;

    my $reason = $params{'msg'} ? ": $params{'msg'}" : "";
    my $res    = $params{res} || PE_ERROR;

    $self->auditLog(
        $req,
        code    => "ISSUER_OIDC_LOGIN_FAILED",
        message => ( "OIDC login failed" . $reason ),
        ( $params{'msg'} ? ( reason => $params{'msg'} ) : () ),
        portal_error => portalConsts->{$res},
        user         => $req->sessionInfo->{ $self->conf->{whatToTrace} },
    );

    return $res;
}

sub _rpInitiatedLogout {
    my ( $self, $req ) = @_;

    # Set hidden fields
    my $oidc_request = {};
    foreach
      my $param (qw/id_token_hint post_logout_redirect_uri state client_id/)
    {
        if ( $oidc_request->{$param} = $req->param($param) ) {
            $self->logger->debug(
                "OIDC request parameter $param: " . $oidc_request->{$param} );
        }
    }

    my $post_logout_redirect_uri = $oidc_request->{'post_logout_redirect_uri'};
    my $id_token_hint            = $oidc_request->{'id_token_hint'};
    my $client_id                = $oidc_request->{'client_id'};
    my $state                    = $oidc_request->{'state'};
    my $bypassConfirm            = 0;

    my $post_logout_redirect_uri_with_state;
    my $rp;

    # Check if we can bypass confirm using token_hint
    if ($id_token_hint) {

        # TODO: we should check JWT signature here to avoid DoS by
        # logging the user out, however, as long as there is no logout
        # confirmation when accessing ?logout=1, such a protection is
        # trivial to bypass
        my $payload = getJWTPayload($id_token_hint);

        if ( my $azp = $payload->{azp} ) {
            if ( !$client_id or $client_id eq $azp ) {
                $rp = $self->getRP( $payload->{azp} );
            }
            else {
                $self->logger->error(
                        "Provided client ID $client_id does not match"
                      . " id_token_hint azp $azp" );
                return PE_ERROR;
            }
        }

        $bypassConfirm = $self->_check_bypass_confirm( $req, $rp, $payload );

    }

    if ( not $rp and $client_id ) {
        $rp = $self->getRP($client_id);
    }

    # Validate post_logout_redirect_uri
    if ($post_logout_redirect_uri) {

        unless (
            $self->_validatePostLogoutRedirectUri(
                $req, $rp, $post_logout_redirect_uri, "end_session"
            )
          )
        {
            $self->logger->error("$post_logout_redirect_uri is not allowed");
            return PE_UNAUTHORIZEDURL;
        }

        # Build Response
        $post_logout_redirect_uri_with_state =
          $self->buildLogoutResponse( $post_logout_redirect_uri, $state );
    }

    # Ask consent for logout
    if ( $req->param('confirm') or $bypassConfirm ) {
        my $err;
        if ( (
                defined( $req->param('confirm') )
                and $req->param('confirm') eq '1'
            )
            or $bypassConfirm
          )
        {

            # Save the target URL in case authLogout has external steps
            $req->{issuerNextUrl} = $post_logout_redirect_uri_with_state
              if $post_logout_redirect_uri_with_state;

            $req->steps(
                [ @{ $self->p->beforeLogout }, 'authLogout', 'deleteSession' ]
            );
            $req->data->{nofail} = 1;
            $err = $req->error( $self->p->process($req) );
            if ( $err and $err != PE_LOGOUT_OK ) {
                if ( $err > 0 ) {
                    $self->logger->error(
                        "Logout process returns error code $err");
                }
                return $err;
            }
        }

        if ($post_logout_redirect_uri_with_state) {
            return $self->_redirectToUrl( $req,
                $post_logout_redirect_uri_with_state );
        }

        return $req->param('confirm') == 1
          ? ( $err ? $err : PE_LOGOUT_OK )
          : PE_OK;
    }

    $req->info( $self->loadTemplate( $req, 'oidcLogout' ) );
    $req->data->{activeTimer} = 0;

    while ( my ( $k, $v ) = each %$oidc_request ) {
        $self->p->setHiddenFormValue( $req, $k, $v, '', 0 );
    }

    return PE_CONFIRM;
}

sub _check_bypass_confirm {
    my ( $self, $req, $rp, $payload ) = @_;

    unless ($rp) {
        $self->userLogger->info(
                "ID Token hint azp doesn't match any known RP,"
              . " forcing confirmation" );
        return 0;
    }

    if ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsLogoutBypassConfirm} ) {

        my $sub     = $payload->{sub};
        my $user_id = $self->getUserIDForRP( $req, $rp, $req->{sessionInfo} );
        if ( $sub ne $user_id ) {
            $self->userLogger->info(
                    "ID Token hint sub $sub does not match user $user_id,"
                  . " forcing confirmation" );
            return 0;
        }

        my $sid = $payload->{sid};
        if ( $self->getSidFromSession( $rp, $req->{sessionInfo} ) ne $sid ) {
            $self->userLogger->info(
                    "ID Token hint `sid` does not match user session,"
                  . " forcing confirmation" );
            return 0;
        }
        $self->logger->debug("Bypass logout confirm for RP $rp");
        return 1;

    }
    return 0;

}

sub _validateRedirectUri {
    my ( $self, $req, $rp, $uri, $current_endpoint ) = @_;

    return unless $rp;

    my $state = {};
    my $h     = $self->p->processHook( $req, 'oidcValidateRedirectUri',
        $rp, $uri, $current_endpoint, $state );
    return $state->{result} if ( $h == PE_DONE );

    return 1
      if $self->isUriAllowedForRP( $uri, $rp,
        'oidcRPMetaDataOptionsRedirectUris' );

    # RFC 8252 section 7.3: a native app listens on a port chosen by the
    # system at each request
    return $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsLoopbackAnyPort}
      ? $self->isLoopbackUriAllowedForRP( $uri, $rp )
      : 0;
}

# Loopback IP redirect URI (RFC 8252 section 7.3): returns host and
# path + query, or an empty list. Only the literal 127.0.0.1 and [::1] hosts
# are accepted: localhost is not covered (RFC 8252 section 8.3), and a fragment
# is refused (RFC 6749 section 3.1.2)
sub _splitLoopbackUri {
    my ($uri) = @_;
    return () unless defined $uri;
    my $u = URI->new($uri);

    # Refuse anything URI had to rewrite (whitespace, unsafe characters)
    return () unless $u->as_string eq $uri and ( $u->scheme // '' ) eq 'http';
    return () if defined $u->fragment;

    my $host = $u->host;
    return () unless $host eq '127.0.0.1' or $host eq '::1';

    my $port = $u->_port;
    return ()
      if defined $port
      and ( $port !~ /^\d{1,5}$/ or $port < 1 or $port > 65535 );

    # Authority must be the literal host and the optional port: no user info,
    # no percent-encoded host
    my $authority =
      ( $host eq '::1' ? '[::1]' : $host ) . ( defined $port ? ":$port" : '' );
    return () unless $u->authority eq $authority;

    return ( $host, $u->path_query );
}

## @method boolean isLoopbackUriAllowedForRP($uri, $rp)
# Check a loopback redirect URI against the RP redirect URIs, ignoring the
# port: scheme, host, path and query must be identical
# @param $uri requested redirect URI
# @param $rp RP configuration key
# @return 1 if allowed, 0 otherwise
sub isLoopbackUriAllowedForRP {
    my ( $self, $uri, $rp ) = @_;
    my ( $host, $rest ) = _splitLoopbackUri($uri) or return 0;
    my $allowed_uris =
      $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsRedirectUris} // '';

    foreach my $allowed ( split /\s+/, $allowed_uris ) {
        my ( $a_host, $a_rest ) = _splitLoopbackUri($allowed) or next;
        if ( $a_host eq $host and $a_rest eq $rest ) {
            $self->logger->debug(
                "Loopback redirect URI $uri allowed for $rp (any port)");
            return 1;
        }
    }
    return 0;
}

sub _validatePostLogoutRedirectUri {
    my ( $self, $req, $rp, $uri, $current_endpoint ) = @_;

    if ($rp) {

        my $state = {};
        my $h     = $self->p->processHook( $req, 'oidcValidateRedirectUri',
            $rp, $uri, $current_endpoint, $state );
        return $state->{result} if ( $h == PE_DONE );

        return $self->isUriAllowedForRP( $uri, $rp,
            'oidcRPMetaDataOptionsPostLogoutRedirectUris' );
    }
    else {
        return (
            $self->findRPFromUri( $uri,
                'oidcRPMetaDataOptionsPostLogoutRedirectUris' ) ? 1 : 0
        );
    }
}

sub findRPFromUri {
    my ( $self, $uri, $option ) = @_;

    my $found_rp;
    foreach my $rp ( keys %{ $self->rpOptions } ) {
        $found_rp = $rp if $self->isUriAllowedForRP( $uri, $rp, $option );
    }
    return $found_rp;
}

sub isUriAllowedForRP {
    my ( $self, $uri, $rp, $option, $wildcard_allowed ) = @_;
    my $allowed_uris = $self->rpOptions->{$rp}->{$option} // "";
    $self->logger->debug("Allowed URIs for $rp: $allowed_uris");

    my $is_uri_allowed;
    if ($wildcard_allowed) {
        $is_uri_allowed =
          grep { _wildcard_match( $_, $uri ) } split( /\s+/, $allowed_uris );
    }
    else {
        $is_uri_allowed = grep { $_ eq $uri } split( /\s+/, $allowed_uris );
    }
    return $is_uri_allowed;
}

# Returns the authentication level requested with the "acr_values" parameter
# or with the "acr" claim of the "claims" parameter (OIDC Core 5.5.1.1)
sub _get_requested_authn_level {
    my ( $self, $acr_values, $claims ) = @_;
    my $level =
        $acr_values
      ? $self->_get_authn_level_from_acr_values( split /\s+/, $acr_values )
      : 0;
    if ( my @acr = $self->_get_acr_values_from_claims($claims) ) {
        my $claims_level = $self->_get_authn_level_from_acr_values(@acr);
        $level = $claims_level if $claims_level > $level;
    }
    return $level;
}

# Returns the "acr" claim request of the "claims" parameter, which is
# either a JSON string (query) or a hash (request object):
#   {"id_token":{"acr":{"essential":true,"values":["acr1","acr2"]}}}
sub _get_acr_claim {
    my ( $self, $claims ) = @_;
    return unless $claims;
    unless ( ref $claims ) {
        $claims = eval { from_json($claims) };
        if ($@) {
            $self->logger->warn("Unable to decode claims parameter: $@");
            return;
        }
    }
    return
      unless ref $claims eq 'HASH' and ref $claims->{id_token} eq 'HASH';
    my $acr = $claims->{id_token}->{acr};
    return ref $acr eq 'HASH' ? $acr : undef;
}

# Returns the ACR values requested in the "claims" parameter
sub _get_acr_values_from_claims {
    my ( $self, $claims ) = @_;
    my $acr = $self->_get_acr_claim($claims) or return ();
    return _acr_claim_values($acr);
}

sub _acr_claim_values {
    my ($acr) = @_;
    return grep { defined $_ and !ref $_ } (
        ( ref $acr->{values} eq 'ARRAY' ? @{ $acr->{values} } : () ),
        $acr->{value}
    );
}

# True when the "acr" claim is essential and none of the requested values is
# a known Authn Context
sub _isEssentialAcrUnmet {
    my ( $self, $claims ) = @_;
    my $acr = $self->_get_acr_claim($claims) or return 0;
    return 0 unless $acr->{essential};
    my @values = _acr_claim_values($acr);

    # Without values, any acr satisfies the request
    return 0 unless @values;
    return !$self->_get_authn_level_from_acr_values(@values);
}

# Picks the first ACR value from the list that matches a known Authn Context
sub _get_authn_level_from_acr_values {
    my ( $self, @acr_values ) = @_;
    for my $acr_value (@acr_values) {
        if ( my $level =
            $self->conf->{oidcServiceMetaDataAuthnContext}->{$acr_value} )
        {
            $self->logger->debug(
                "Authentication level $level selected from ACR value $acr_value"
            );

            return $level;
        }
    }
    return 0;
}

sub _wildcard_match {
    my ( $config_url, $candidate ) = @_;

    # Quote everything
    my $config_re = $config_url =~ s/(.)/\Q$1/gr;

    # Replace \* by .*
    $config_re =~ s/\\\*/.*/g;

    return ( $candidate =~ qr/^$config_re$/ ? 1 : 0 );
}

# Handle token endpoint
sub token {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    $self->logger->debug("URL detected as an OpenID Connect TOKEN URL");

    # RFC 6749 section 3.2: the token endpoint must be called with POST
    unless ( $req->method =~ /^POST$/i ) {
        $self->userLogger->error(
            "Token endpoint called with " . $req->method . " method" );
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    # RFC 6749 section 5.2: a repeated parameter makes the request malformed.
    # "resource" and "audience" may be repeated (RFC 8707, RFC 8693)
    if ( $self->hasDuplicatedParameters( $req, 'resource', 'audience' ) ) {
        $self->userLogger->error(
            "Token endpoint called with duplicated parameters");
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    my ( $rp, $method, $auth_error ) =
      $self->checkEndPointAuthenticationCredentials($req);
    return $self->invalidClientResponse( $req, $auth_error ) unless ($rp);

    my $grant_type = $req->param('grant_type') || '';

    # RFC 6749 section 5.2: "invalid_request" is returned when a required
    # parameter is missing
    unless ($grant_type) {
        $self->userLogger->error("Missing grant_type parameter");
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    # Hook to allow plugins to handle custom grant_types or modify parameters
    # (e.g., CIBA, Device Authorization RFC 8628)
    # PE_OK => continue processing
    # PE_SENDRESPONSE => return custom response (for custom grant types)
    my $h =
      $self->p->processHook( $req, 'oidcGotTokenRequest', $rp, $grant_type );
    if ( $h == PE_SENDRESPONSE ) {
        return $req->response;
    }

    # A plugin may refuse this request
    elsif ($h) {
        if ( $h > 0 ) {
            $self->auditLog(
                $req,
                code    => 'ISSUER_OIDC_BAD_REQUEST',
                rp      => $rp,
                message =>
"An oidcGotTokenRequest plugin rejected this request with code $h",
            );
            return $self->sendOIDCError( $req, 'invalid_request', 400 );
        }
        else {
            $self->logger->error(
                "An oidcGotTokenRequest plugin returned an unusable code: $h");
            return $self->sendOIDCError( $req, 'server_error', 500 );
        }
    }

    # Autorization Code grant
    if ( $grant_type eq 'authorization_code' ) {
        return $self->_handleAuthorizationCodeGrant( $req, $rp, $method );
    }

    # Refresh token
    elsif ( $grant_type eq 'refresh_token' ) {
        return $self->_handleRefreshTokenGrant( $req, $rp );
    }

    # OAuth2.0 Token Exchange
    elsif ( $grant_type eq 'urn:ietf:params:oauth:grant-type:token-exchange' ) {
        return $self->_handleTokenExchange( $req, $rp );
    }

    # Unknown grant type
    else {
        $self->userLogger->error("Unknown grant type: $grant_type");
        return $self->sendOIDCError( $req, 'unsupported_grant_type', 400 );
    }

}

# OAuth 2.0 Token Exchange - RFC8693
sub _handleTokenExchange {
    my ( $self, $req, $rp ) = @_;

    my $h = $self->p->processHook( $req, 'oidcGotTokenExchange', $rp );
    if ( $h == PE_SENDRESPONSE ) {
        return $req->response;
    }

    # A plugin recognized this grant type but refused the request: the grant
    # type is supported, so "unsupported_grant_type" must not be returned
    # (RFC 8693 section 2.2.2)
    if ( $h > 0 ) {
        $self->auditLog(
            $req,
            code    => 'ISSUER_OIDC_BAD_REQUEST',
            rp      => $rp,
            message =>
"An oidcGotTokenExchange plugin rejected this request with code $h",
        );
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }
    elsif ( $h < 0 ) {
        $self->logger->error(
            "An oidcGotTokenExchange plugin returned an unusable code: $h");
        return $self->sendOIDCError( $req, 'server_error', 500 );
    }

    # No plugin accepted this request. If a plugin handles token exchange,
    # the grant type is supported and the request (subject_token,
    # requested_token_type, audience...) is not acceptable: RFC 8693
    # section 2.2.2 requires "invalid_request"
    if ( @{ $self->p->hook->{oidcGotTokenExchange} || [] } ) {
        $self->userLogger->warn(
            "Token exchange request of $rp not accepted by any plugin");
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    # No plugin is able to handle this grant type
    $self->logger->error("Unsupported OAuth 2.0 Token Exchange request");
    return $self->sendOIDCError( $req, 'unsupported_grant_type', 400 );
}

sub _handleAuthorizationCodeGrant {
    my ( $self, $req, $rp, $method ) = @_;
    my $client_id = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};
    my $code      = $req->param('code');

    unless ($code) {
        $self->logger->error("No code found on token endpoint");
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    my $codeSession = $self->getAuthorizationCode($code);
    unless ($codeSession) {
        $self->logger->warn("Unable to find OIDC session $code");
        return $self->sendOIDCError( $req, 'invalid_grant', 400 );
    }

    $codeSession->remove();

    # Check PKCE requirement based on RP configuration
    my $has_pkce   = $codeSession->data->{code_challenge} ? 1 : 0;
    my $has_secret = ( $method && $method ne 'none' )     ? 1 : 0;
    my $is_public  = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsPublic};
    my $require_pkce =
      $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsRequirePKCE} || 0;

    # Check "PKCE or secret" mode (mode 2)
    if ( $is_public and $require_pkce == 2 ) {
        unless ( $has_pkce || $has_secret ) {
            $self->userLogger->error(
                "Relying Party $rp requires PKCE or valid secret");
            return $self->invalidClientResponse($req);
        }
    }

    # Check PKCE requirement (mode 1: always required). The code was issued to
    # a known client, so this is a grant problem, not an authentication one
    if ( $require_pkce and $require_pkce != 2 and !$has_pkce ) {
        $self->userLogger->error("Relying Party $rp requires PKCE");
        return $self->sendOIDCError( $req, 'invalid_grant', 400 );
    }

    # Validate PKCE challenge. The verifier is read in scalar context: in list
    # context, a missing (or repeated) parameter would shift the arguments
    my $code_verifier = $req->param('code_verifier');
    unless (
        $self->validatePKCEChallenge(
            $code_verifier,
            $codeSession->data->{'code_challenge'},
            $codeSession->data->{'code_challenge_method'}
        )
      )
    {
        return $self->sendOIDCError( $req, 'invalid_grant', 400 );
    }

    # Check we have the same client_id value
    unless ( $client_id eq $codeSession->data->{client_id} ) {
        $self->userLogger->error( "Provided client_id does not match "
              . $codeSession->data->{client_id} );
        return $self->sendOIDCError( $req, 'invalid_grant', 400 );
    }

    # Check we have the same redirect_uri value
    unless ( $req->param("redirect_uri") eq $codeSession->data->{redirect_uri} )
    {
        $self->userLogger->error( "Provided redirect_uri does not match: "
              . $codeSession->data->{redirect_uri} . ' != '
              . $req->param("redirect_uri") );
        return $self->sendOIDCError( $req, 'invalid_grant', 400 );
    }

    # Get user identifier
    my $apacheSession =
      $self->p->getApacheSession( $codeSession->data->{user_session_id} );

    unless ($apacheSession) {
        $self->userLogger->warn("Unable to find user session");
        return $self->sendOIDCError( $req, 'invalid_grant', 400 );
    }

    my $user_id = $self->getUserIDForRP( $req, $rp, $apacheSession->data );

    $self->logger->debug("Found corresponding user: $user_id");

    my $req_scope = $codeSession->{data}->{req_scope};
    my $scope     = $codeSession->{data}->{scope};

    # Generate access_token
    my $access_token = $self->newAccessToken(
        $req, $rp, $scope,
        $apacheSession->data,
        {
            grant_type      => "authorizationcode",
            user_session_id => $apacheSession->id,
        }
    );

    unless ($access_token) {
        $self->userLogger->error("Unable to create Access Token");
        return $self->sendOIDCError( $req, 'server_error', 500 );
    }

    $self->logger->debug("Generated access token: $access_token");

    # Generate refresh_token
    my $refresh_token = undef;

    my $sid  = $self->getSidFromSession( $rp, $apacheSession->data );
    my $user = $apacheSession->data->{ $self->conf->{whatToTrace} };

    # For offline access, the refresh token isn't tied to the session ID
    if ( $codeSession->{data}->{offline} ) {

        # We need to remove _sessionType, _sessionid , _utime and _lastSeen
        # from the session data before storing session data in the refresh
        # token
        my %userInfo;
        for my $userKey (
            grep !/^(_session|_utime$|_lastSeen$)/,
            keys %{ $apacheSession->data }
          )
        {
            $userInfo{$userKey} = $apacheSession->data->{$userKey};
        }
        my $refreshTokenSession = $self->_generateRefreshToken(
            $req, $rp,
            {
                %userInfo,
                redirect_uri => $codeSession->data->{redirect_uri},
                scope        => $scope,
                client_id    => $client_id,
                _session_uid => $user,
                auth_time    => $apacheSession->data->{_lastAuthnUTime},
                grant_type   => "authorizationcode",
                _oidc_sid    => $sid,
            },
            1,
        );

        unless ($refreshTokenSession) {
            $self->userLogger->error(
                "Unable to create OIDC session for refresh_token");
            return $self->sendOIDCError( $req, 'server_error', 500 );
        }

        $refresh_token = $refreshTokenSession->id;

        $self->logger->debug("Generated offline refresh token: $refresh_token");
    }

    # For online access, if configured
    elsif ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsRefreshToken} ) {
        my $refreshTokenSession = $self->_generateRefreshToken(
            $req, $rp,
            {
                redirect_uri => $codeSession->data->{redirect_uri},
                scope        => $scope,
                client_id    => $client_id,
                _session_uid =>
                  $apacheSession->data->{ $self->conf->{whatToTrace} },
                user_session_id => $codeSession->data->{user_session_id},
                grant_type      => "authorizationcode",
                _oidc_sid       => $sid,
                $self->conf->{whatToTrace} => $user,
                _oidc_logout_sub           =>
                  $self->getUserIDForRP( $req, $rp, $apacheSession->data ),
            },
            0,
        );

        unless ($refreshTokenSession) {
            $self->userLogger->error(
                "Unable to create OIDC session for refresh_token");
            return $self->sendOIDCError( $req, 'server_error', 500 );
        }

        $refresh_token = $refreshTokenSession->id;

        $self->logger->debug("Generated online refresh token: $refresh_token");
    }

    # Compute hash to store in at_hash
    my $alg = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIDTokenSignAlg};
    my ($hash_level) = ( $alg =~ /(?:\w{2})(\d{3})/ );
    my $at_hash      = $self->createHash( $access_token, $hash_level )
      if $hash_level;

    # Create ID Token
    my $nonce    = $codeSession->data->{nonce};
    my $id_token = $self->_generateIDToken(
        $req, $rp, $scope,
        $apacheSession->data,
        0,
        {
            ( $nonce   ? ( nonce   => $nonce )   : () ),
            ( $at_hash ? ( at_hash => $at_hash ) : () ),
        },
    );

    unless ($id_token) {
        $self->logger->error(
            "Failed to generate ID Token for service: $client_id");
        return $self->sendOIDCError( $req, 'server_error', 500 );
    }

    $self->logger->debug("Generated id token: $id_token");

    # Send token response
    my $expires_in =
         $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAccessTokenExpiration}
      || $self->conf->{oidcServiceAccessTokenExpiration};

    my $token_response = {
        access_token => "$access_token",
        token_type   => 'Bearer',
        expires_in   => $expires_in + 0,
        id_token     => "$id_token",
        ( $refresh_token ? ( refresh_token => "$refresh_token" ) : () ),
        ( ( $req_scope ne $scope ) ? ( scope => "$scope" )       : () ),
    };

    $self->p->processHook( $req, 'oidcGenerateTokenResponse', $rp,
        $token_response, $codeSession->data, $apacheSession->data,
        'authorization_code' );

    my %update;

    # This is kept for compatibility in case some plugins use it
    my $cRP = $apacheSession->data->{_oidcConnectedRP} || '';
    unless ( grep { $_ eq $rp } split( ",", $cRP ) ) {
        %update = ( %update, _oidcConnectedRP => "$rp,$cRP" );
    }

    my $cRPID = $apacheSession->data->{_oidcConnectedRPIDs} || '';
    unless ( grep { $_ eq $client_id } split( ",", $cRPID ) ) {
        %update = ( %update, _oidcConnectedRPIDs => "$client_id,$cRPID" );
    }

    if (%update) {
        $self->p->updateSession( $req, \%update, $apacheSession->id );
    }

    $self->logger->debug("Send token response");

    return $self->p->sendJSONresponse( $req, $token_response );
}

sub _handleRefreshTokenGrant {
    my ( $self, $req, $rp, $refresh_token, $client_id ) = @_;
    $client_id     ||= $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};
    $refresh_token ||= $req->param('refresh_token');

    unless ($refresh_token) {
        $self->logger->error("Missing refresh_token parameter");
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    $self->logger->debug("OpenID Refresh Token: $refresh_token");

    my $refreshSession = $self->getRefreshToken($refresh_token);

    unless ($refreshSession) {
        $self->logger->warn("Unable to find OIDC session $refresh_token");

        # RFC 6749 section 5.2: an expired, revoked or unknown refresh token
        # must be answered with "invalid_grant"
        return $self->sendOIDCError( $req, 'invalid_grant', 400 );
    }

    # Check we have the same client_id value
    unless ( $client_id eq $refreshSession->data->{client_id} ) {
        $self->userLogger->error( "Provided client_id does not match "
              . $refreshSession->data->{client_id} );
        return $self->sendOIDCError( $req, 'invalid_grant', 400 );
    }

    # Check refresh token activity. This must be done on the presented token:
    # a rotated token gets a fresh "_oidcRtUpdate" value
    if ( my $delay =
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsRtActivity} )
    {
        my $user = $refreshSession->data->{_whatToTrace};
        if ( defined $refreshSession->data->{_oidcRtUpdate} ) {
            if ( ( $refreshSession->data->{_oidcRtUpdate} + $delay ) < time ) {
                $self->auditLog(
                    $req,
                    code    => 'ISSUER_OIDC_INACTIVE_REFRESH_TOKEN',
                    rp      => $rp,
                    message =>
                      "User $user tried to use an inactive refresh_token",
                    user => $user,
                );
                $refreshSession->remove;
                return $self->sendOIDCError( $req, 'invalid_grant', 400 );
            }
        }
        else {
            $self->logger->info(
"$user use a refresh_token without previous _oidcRtUpdate ($refresh_token), considered as active"
            );
        }
    }

    # Rotation removes the presented refresh token: it is done below, only
    # once every check that can refuse the refresh has passed, so that a wrong
    # client_id, an inactive token, a vanished SSO session or an unresolvable
    # user can not destroy a valid token (#3781, #4005)

    my $access_token;
    my $userData;

    # If this refresh token is tied to a SSO session
    if ( $refreshSession->data->{user_session_id} ) {
        my $user_session_id = $refreshSession->data->{user_session_id};
        $userData =
          $self->p->HANDLER->retrieveSession( $req, $user_session_id );

        unless ($userData) {
            $self->logger->error(
                "Unable to find user session tied to Refresh Token");
            return $self->sendOIDCError( $req, 'invalid_grant', 400 );
        }

        $refreshSession =
          $self->_rotateRefreshSession( $req, $rp, $refreshSession );

        my $h = $self->p->processHook( $req, 'oidcGotOnlineRefresh', $rp,
            $refreshSession->data, $userData );
        if ( $h != PE_OK ) {
            return $req->response if $h == PE_SENDRESPONSE;
            return $self->sendOIDCError( $req, 'server_error', 500 );
        }

        # Generate access_token
        $access_token = $self->newAccessToken(
            $req, $rp,
            $refreshSession->data->{scope},
            $userData,
            {
                user_session_id => $user_session_id,
                grant_type      => $refreshSession->data->{grant_type},
                _oidc_act       => $self->_oidcAct( $refreshSession->data ),
            }
        );

        unless ($access_token) {
            $self->userLogger->error("Unable to create Access Token");
            return $self->sendOIDCError( $req, 'server_error', 500 );
        }

        $self->logger->debug("Generated access token: $access_token");
    }

    # Else, we are in an offline session
    else {

        unless ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAllowOffline} )
        {
            $self->logger->error(
                'Got a offline refresh_token for an application no more allowed'
            );
            return $self->sendOIDCError( $req, 'invalid_grant', 400 );
        }

        # Lookup attributes and macros for user
        $self->getAttributesForUser( $req, $refreshSession )
          or return $self->sendOIDCError( $req, 'invalid_grant', 400 );

        # Cleanup sessionInfo
        delete $req->sessionInfo->{_utime};
        delete $req->sessionInfo->{_startTime};
        delete $req->sessionInfo->{_lastSeen};

        # The delegation chain is internal data: a user attribute must not
        # overwrite it
        delete $req->sessionInfo->{_oidc_act};

        # Update refresh session
        $self->updateRefreshToken( $refreshSession->id, $req->sessionInfo );
        for ( keys %{ $req->sessionInfo } ) {
            $refreshSession->data->{$_} = $req->sessionInfo->{$_};
        }

        # The rotated token is created from the updated data
        $refreshSession =
          $self->_rotateRefreshSession( $req, $rp, $refreshSession );
        $userData = $refreshSession->data;

        my $h = $self->p->processHook( $req, 'oidcGotOfflineRefresh', $rp,
            $refreshSession->data );
        if ( $h != PE_OK ) {
            return $req->response if $h == PE_SENDRESPONSE;
            return $self->sendOIDCError( $req, 'server_error', 500 );
        }

        # Generate access_token
        $access_token = $self->newAccessToken(
            $req, $rp,
            $refreshSession->data->{scope},
            $refreshSession->data,
            {
                offline_session_id => $refreshSession->id,
                grant_type         => $refreshSession->data->{grant_type},
                _oidc_act          => $self->_oidcAct( $refreshSession->data ),
            }
        );

        unless ($access_token) {
            $self->userLogger->error("Unable to create Access Token");
            return $self->sendOIDCError( $req, 'server_error', 500 );
        }

        $self->logger->debug("Generated access token: $access_token");
    }

    # Compute hash to store in at_hash
    my $alg = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIDTokenSignAlg};
    my ($hash_level) = ( $alg =~ /(?:\w{2})(\d{3})/ );
    my $at_hash      = $self->createHash( $access_token, $hash_level )
      if $hash_level;

    # Create ID Token
    my $id_token = undef;
    if ( $self->_hasScope( 'openid', $refreshSession->data->{scope} ) ) {
        my $nonce = $refreshSession->data->{nonce};
        $id_token = $self->_generateIDToken(
            $req, $rp,
            $refreshSession->data->{scope},
            $userData,
            0,
            {
                ( $nonce   ? ( nonce   => $nonce )   : () ),
                ( $at_hash ? ( at_hash => $at_hash ) : () ),
            }
        );

        unless ($id_token) {
            $self->logger->error(
                "Failed to generate ID Token for service: $rp");
            return $self->sendOIDCError( $req, 'server_error', 500 );
        }

        $self->logger->debug("Generated id token: $id_token");
    }

    # Send token response
    my $expires_in =
         $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAccessTokenExpiration}
      || $self->conf->{oidcServiceAccessTokenExpiration};

    my $need_to_update_refresh_token =
      ( $refresh_token ne $refreshSession->id );

    my $token_response = {
        access_token => "$access_token",
        token_type   => 'Bearer',
        expires_in   => $expires_in + 0,
        (
            $need_to_update_refresh_token
            ? ( refresh_token => $refreshSession->id )
            : ()
        ),
        ( $id_token ? ( id_token => "$id_token" ) : () ),
    };

    # Allow plugins to modify token response (e.g., DPoP changing token_type)
    my $h = $self->p->processHook( $req, 'oidcGenerateTokenResponse', $rp,
        $token_response, $refreshSession->data, $userData, 'refresh_token' );
    return $req->response if $h == PE_SENDRESPONSE;

    $self->logger->debug("Send token response");

    return $self->p->sendJSONresponse( $req, $token_response );
}

sub _rotateRefreshSession {
    my ( $self, $req, $rp, $refreshSession ) = @_;

    if ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsRefreshTokenRotation} )
    {
        $self->logger->debug("Creating new refresh token for $rp");

        my $newRefreshSession =
          $self->_generateRefreshToken( $req, $rp, $refreshSession->data );

        if ($newRefreshSession) {
            $self->logger->debug(
                "Generated new refresh token: " . $newRefreshSession->id );

            my $old_refresh_token = $refreshSession->id;
            if ( $refreshSession->remove ) {
                $self->logger->debug(
                    "Removed old refresh token: $old_refresh_token");
            }
            else {
                $self->logger->error(
                    "Failed to remove old refresh token $old_refresh_token: "
                      . $refreshSession->error );
            }

            return $newRefreshSession;

        }
        else {
            $self->logger->error(
                "Unable to create OIDC session for refresh_token");
            return $refreshSession;
        }
    }
    return $refreshSession;
}

sub unauthUserInfo {
    my ( $self, $req ) = @_;
    return $self->userInfo( $req, 1 );
}

# Handle userinfo endpoint
sub userInfo {
    my ( $self, $req, $setUser ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    $self->logger->debug("URL detected as an OpenID Connect USERINFO URL");

    # RFC 6750 section 3.1: a repeated parameter makes the request malformed
    if ( $self->hasDuplicatedParameters($req) ) {
        $self->userLogger->error(
            "UserInfo endpoint called with duplicated parameters");
        return $self->returnBearerError( $req, 'invalid_request',
            'Duplicated parameter in request', 400 );
    }

    my ( $access_token, $authMethod, $access_error ) =
      $self->getEndPointAccessToken($req);

    # RFC 6750 section 2: the access token must not be sent with more than one
    # method; section 3.1: this makes the request malformed
    if ( $access_error and $access_error->{error} ) {
        $self->auditLog(
            $req,
            code    => 'ISSUER_OIDC_USERINFO_FAILED',
            message => $access_error->{description},
        );
        return $self->returnBearerError(
            $req,
            $access_error->{error},
            $access_error->{description}, 400
        );
    }

    unless ($access_token) {
        $self->auditLog(
            $req,
            code    => 'ISSUER_OIDC_USERINFO_FAILED',
            message => 'Missing access_token',
        );

        # RFC 6750 section 3.1: no authentication information, so no error
        # code is sent in the challenge
        return $self->returnBearerError($req);
    }

    $self->logger->debug("Received Access Token $access_token");

    my $accessTokenSession = $self->getAccessToken($access_token);

    unless ($accessTokenSession) {
        $self->auditLog(
            $req,
            code    => 'ISSUER_OIDC_USERINFO_FAILED',
            message => 'Invalid or expired access_token',
        );
        return $self->returnBearerError( $req, 'invalid_token',
            'Invalid or expired access token' );
    }

    # Get access token session data
    my $scope           = $accessTokenSession->data->{scope};
    my $rp              = $accessTokenSession->data->{rp};
    my $user_session_id = $accessTokenSession->data->{user_session_id};

    $self->p->HANDLER->set_user( $req,
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID} )
      if $setUser;

    if ( $self->rpOptions->{$rp}
        ->{oidcRPMetaDataOptionsUserinfoRequireHeaderToken}
        and $authMethod ne 'header' )
    {
        $self->auditLog(
            $req,
            code    => 'ISSUER_OIDC_USERINFO_FAILED',
            message => 'Missing required authentication header',
        );
        return $self->returnBearerError( $req, 'invalid_request',
            'Access token must be sent in the Authorization header', 400 );
    }

    # Make sure $rp has been lazy loaded
    if ( $accessTokenSession->data->{client_id} ) {
        $self->getRP( $accessTokenSession->data->{client_id} );
    }

    my $session =
      $self->_getSessionFromAccessTokenData( $accessTokenSession->data );
    unless ($session) {
        $self->auditLog(
            $req,
            code    => 'ISSUER_OIDC_USERINFO_FAILED',
            message => 'Unable to get session corresponding to access-token',
        );
        return $self->returnBearerError( $req, 'invalid_token',
            'Invalid or expired access token' );
    }

    my $userinfo_response =
      $self->buildUserInfoResponse( $req, $scope, $rp, $session );

    # RFC 6750 section 3 defines a closed list of challenge error codes
    # (invalid_request, invalid_token, insufficient_scope): an internal failure
    # is reported with HTTP 500 only, without an "error" attribute
    unless ($userinfo_response) {
        $self->userLogger->error("Unable to build UserInfo response");
        return $self->returnBearerError( $req, undef, undef, 500 );
    }

    my $attr_str = join( ',', sort( keys(%$userinfo_response) ) );
    my $sub      = $userinfo_response->{sub};
    my $user     = $session->data->{ $self->conf->{whatToTrace} };
    $self->auditLog(
        $req,
        code    => "ISSUER_OIDC_USERINFO",
        rp      => $rp,
        message => (
"User information for $user transmitted to $rp as $sub with attributes $attr_str"
        ),
        user       => $user,
        oidc_sub   => $sub,
        attributes => $userinfo_response,
    );

    my $userinfo_sign_alg =
      $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsUserInfoSignAlg};

    unless ($userinfo_sign_alg) {

        # Encoded for the debug line only when it is written: above logLevel
        # debug, the logger drops it once the response has been encoded
        if ( ( $self->conf->{logLevel} // '' ) eq 'debug' ) {
            my $debug_response = to_json($userinfo_response);
            utf8::downgrade($debug_response);
            $self->logger->debug(
                "Return UserInfo as JSON: " . $debug_response );
        }
        return $self->p->sendJSONresponse( $req, $userinfo_response );

    }
    else {

        # Signed UserInfo must contain iss and aud (OIDC Core 5.3.2)
        $userinfo_response->{iss} //= $self->get_issuer($req);
        $userinfo_response->{aud} //=
          $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};

        my $userinfo_jwt = $self->encryptToken(
            $rp,
            $self->createJWT( $userinfo_response, $userinfo_sign_alg, $rp ),
            $self->rpOptions->{$rp}
              ->{oidcRPMetaDataOptionsUserInfoEncKeyMgtAlg},
            $self->rpOptions->{$rp}
              ->{oidcRPMetaDataOptionsUserInfoEncContentEncAlg},
        );
        unless ($userinfo_jwt) {
            $self->logger->error("Unable to build UserInfo JWT for $rp");
            return $self->returnBearerError( $req, undef, undef, 500 );
        }
        $self->logger->debug("Return UserInfo as JWT: $userinfo_jwt");
        return $self->p->sendBinaryResponse( $req, $userinfo_jwt,
            type => 'application/jwt' );
    }
}

sub _getSessionFromAccessTokenData {
    my ( $self, $tokenData ) = @_;
    my $session;

    # If using a refreshed access token
    if ( $tokenData->{user_session_id} ) {

        # Get user identifier
        $session = $self->p->getApacheSession( $tokenData->{user_session_id} );
        $self->logger->warn("Unable to find user session") unless ($session);
    }
    else {
        my $offline_session_id = $tokenData->{offline_session_id};
        if ($offline_session_id) {
            $session = $self->getRefreshToken($offline_session_id);
            $self->logger->warn("Unable to find refresh session")
              unless ($session);
        }
    }
    return $session;
}

sub introspection {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    $self->logger->debug("URL detected as an Oauth2 INTROSPECTION URL");

    # RFC 7662 section 2.1: the introspection endpoint must be called with POST
    unless ( $req->method =~ /^POST$/i ) {
        $self->userLogger->error(
            "Introspection endpoint called with " . $req->method . " method" );
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    # RFC 6749 section 5.2: a repeated parameter makes the request malformed
    if ( $self->hasDuplicatedParameters($req) ) {
        $self->userLogger->error(
            "Introspection endpoint called with duplicated parameters");
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    my ( $rp, $authMethod, $auth_error ) =
      $self->checkEndPointAuthenticationCredentials($req);
    return $self->invalidClientResponse( $req, $auth_error ) unless ($rp);

    if ( !$authMethod or $authMethod eq 'none' ) {
        $self->logger->error(
"Unauthenticated clients are not allowed to access the introspection endpoint"
        );

        # RFC 7662 section 2.3 refers to RFC 6749 section 5.2: a missing or
        # invalid client authentication is "invalid_client"
        return $self->invalidClientResponse($req);
    }

    my $token = $req->param('token');
    return $self->sendOIDCError( $req, 'invalid_request', 400 ) unless ($token);

    my $response    = { active => JSON::false };
    my $oidcSession = $self->getAccessToken($token);
    if ($oidcSession) {
        my $apacheSession =
          $self->_getSessionFromAccessTokenData( $oidcSession->{data} );
        if ($apacheSession) {
            $response = {
                active    => JSON::true,
                aud       => $self->getAudiences( $oidcSession->data->{rp} ),
                client_id => $oidcSession->{data}->{client_id},
                exp       =>
                  int( $oidcSession->data->{_utime} + $self->conf->{timeout} ),
                iat        => int( $oidcSession->data->{iat} ),
                iss        => $self->get_issuer($req),
                nbf        => int( $oidcSession->data->{nbf} ),
                scope      => $oidcSession->{data}->{scope},
                token_type => 'bearer',
                (
                    $self->_oidcAct( $oidcSession->data )
                    ? ( act => $self->_oidcAct( $oidcSession->data ) )
                    : ()
                ),

                # The ID attribute we choose is the one of the calling
                # webservice, which might be different from the OIDC client the
                # token was issued to.
                sub => $self->getUserIDForRP( $req, $rp, $apacheSession->data ),
            };
            foreach ( keys %$response ) {
                delete $response->{$_}
                  unless defined $response->{$_}
                  and $response->{$_} || length( $response->{$_} ) > 0;
            }

            # Hook for plugins to modify introspection response
            $self->p->processHook( $req, 'oidcGenerateIntrospectionResponse',
                $response, $rp, $oidcSession->data );
        }
        else {
            $self->logger->warn("Count not find session tied to Access Token");
        }
    }

    # RFC 9701: JWT Response for OAuth 2.0 Token Introspection
    my $introspection_sign_alg =
      $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIntrospectionSignAlg};

    unless ($introspection_sign_alg) {

        # Default behavior: return JSON response (RFC 7662)
        return $self->p->sendJSONresponse( $req, $response );
    }

    # RFC 9701: wrap response in token_introspection claim
    my $jwt_payload = {
        iss => $self->get_issuer($req),
        aud => $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID},
        iat => time(),
        token_introspection => $response,
    };

    my $introspection_jwt =
      $self->createJWT( $jwt_payload, $introspection_sign_alg, $rp,
        { typ => 'token-introspection+jwt' } );

    # Apply encryption if configured
    my $enc_alg =
      $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIntrospectionEncKeyMgtAlg};
    if ($enc_alg) {
        my $enc_enc =
          $self->rpOptions->{$rp}
          ->{oidcRPMetaDataOptionsIntrospectionEncContentEncAlg}
          || 'A256GCM';
        $introspection_jwt =
          $self->encryptToken( $rp, $introspection_jwt, $enc_alg, $enc_enc );
    }
    unless ($introspection_jwt) {
        $self->logger->error("Unable to build introspection JWT for $rp");
        return $self->sendOIDCError( $req, 'server_error', 500 );
    }

    return $self->p->sendBinaryResponse( $req, $introspection_jwt,
        type => 'application/token-introspection+jwt' );
}

sub unauthRevokeToken {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    $self->logger->debug("URL detected as an Oauth2 TOKEN REVOCATION URL");

    my ( $rp, $authMethod, $auth_error ) =
      $self->checkEndPointAuthenticationCredentials($req);
    return $self->invalidClientResponse( $req, $auth_error ) unless ($rp);

    return $self->_revokeToken(
        $req,
        sub {
            my ($session) = @_;
            my $_rp = $self->getRP( $session->data->{client_id} );
            my $rpClientId =
              $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};
            unless ( $session->data->{client_id} eq $rpClientId ) {
                my @aud = $self->getAudiences($_rp);
                unless ( grep { $_ eq $rpClientId } $self->getAudiences($_rp) )
                {
                    $self->auditLog(
                        $req,
                        code    => 'ISSUER_OIDC_UNAUTHORIZED_REVOKE_REQUEST',
                        rp      => $rp,
                        message =>
                          "RP $rp tried to remove a token issued from $_rp",
                    );
                    return ();
                }
            }
            my $_uid = $session->data->{ $self->conf->{whatToTrace} };
            return ( $_rp, $_uid );
        },
        $rp
    );
}

sub authRevokeToken {
    my ( $self, $req ) = @_;
    my $uid = $req->sessionInfo->{ $self->conf->{whatToTrace} };
    return $self->_revokeToken(
        $req,
        sub {
            my ( $session, $rp ) = @_;
            my $_uid = $session->data->{ $self->conf->{whatToTrace} };
            unless ( $uid eq $_uid ) {
                $self->auditLog(
                    $req,
                    code    => 'ISSUER_OIDC_UNAUTHORIZED_REVOKE_REQUEST',
                    user    => $uid,
                    message =>
                      "User $uid tried to remove a token issued for $_uid",
                );
                return ();
            }
            return ( $rp, $uid );
        }
    );
}

sub _revokeToken {
    my ( $self, $req, $checkRight, $rp, $raw ) = @_;
    my $userReq =
      $rp ? undef : $req->sessionInfo->{ $self->conf->{whatToTrace} };

    return $self->sendOIDCError( $req, 'invalid_request', 400 )
      unless ( $req->method =~ /^POST$/i );

    # RFC 6749 section 5.2: a repeated parameter makes the request malformed
    if ( $self->hasDuplicatedParameters($req) ) {
        $self->userLogger->error(
            "Revoke endpoint called with duplicated parameters");
        return $self->sendOIDCError( $req, 'invalid_request', 400 );
    }

    my $token = $req->param('token');
    return $self->sendOIDCError( $req, 'invalid_request', 400 ) unless ($token);

    my $tokenHint = $req->param('token_hint');
    my $oidcSession;
    if ( !$tokenHint or $tokenHint eq 'access_token' ) {
        $self->logger->debug('Try to find an access_token to revoke');
        $oidcSession = $self->getAccessToken($token);
        $tokenHint   = 'access_token' if $oidcSession;
    }
    if ( !$oidcSession and ( !$tokenHint or $tokenHint eq 'refresh_token' ) ) {
        $self->logger->debug('Try to find a refresh_token to revoke');
        $oidcSession = $self->getRefreshToken( $token, $raw );
        $tokenHint   = 'refresh_token';
    }
    if ($oidcSession) {
        $self->logger->debug("token found");
        if ( my ( $_rp, $_uid ) = $checkRight->( $oidcSession, $rp ) ) {
            my $bck =
              $self->rpOptions->{$_rp}->{oidcRPMetaDataOptionsLogoutType};
            if ( $bck and $bck eq 'back' ) {
                $self->_backChannelLogout( $req, $_rp, $oidcSession->data );
            }
            $self->auditLog(
                $req,
                code    => 'ISSUER_OIDC_' . uc($tokenHint) . '_REVOKE',
                rp      => $_rp,
                message => ( $userReq ? "User $userReq" : "OIDC RP $rp" )
                  . " dropped a $tokenHint owned by $_uid",
                user       => ( $userReq || $rp ),
                $tokenHint => $token
            );
            $self->logger->debug(
                "$tokenHint dropped was " . $oidcSession->id );
            $oidcSession->remove;
        }
        return $self->p->sendBinaryResponse( $req, '' );
    }
    else {
        $self->auditLog(
            $req,
            code    => 'ISSUER_OIDC_' . uc($tokenHint) . '_REVOKE_NOT_FOUND',
            rp      => $rp,
            message => ( $userReq ? "User $userReq" : "OIDC RP $rp" )
              . " tried to drop an unexistent $tokenHint",
            user       => ( $userReq || $rp ),
            $tokenHint => $token
        );
    }
    return $self->p->sendBinaryResponse( $req, '' );
}

# Endpoint JWKS is implemented in Lib/OpenIDConnect

# Handle logout endpoint for unauthenticated users
sub endSessionDone {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    $self->logger->debug("URL  detected as an OpenID Connect END SESSION URL");
    $self->logger->debug("User is already logged out");

    my $post_logout_redirect_uri = $req->param('post_logout_redirect_uri');
    my $state                    = $req->param('state');
    my $client_id                = $req->param('client_id');
    my $id_token_hint            = $req->param('id_token_hint');
    my $rp;

    if ($id_token_hint) {
        my $payload = getJWTPayload($id_token_hint);

        if ( my $azp = $payload->{azp} ) {
            if ( !$client_id or $client_id eq $azp ) {
                $rp = $self->getRP( $payload->{azp} );
            }
            else {
                $self->logger->error(
                        "Provided client ID $client_id does not match"
                      . " id_token_hint azp $azp" );
                return $self->p->login($req);
            }
        }
    }

    if ( not $rp and $client_id ) {
        $rp = $self->getRP($client_id);
    }

    if ($post_logout_redirect_uri) {

        unless (
            $self->_validatePostLogoutRedirectUri(
                $req, $rp, $post_logout_redirect_uri, "end_session"
            )
          )
        {
            $self->logger->error("$post_logout_redirect_uri is not allowed");
            return $self->p->login($req);
        }

        # Build Response
        my $response_url =
          $self->buildLogoutResponse( $post_logout_redirect_uri, $state );

        $self->logger->debug("Redirect user to $response_url");
        return $self->p->sendRedirection( $req, $response_url, code => 302 );
    }

    # Else, normal login process
    return $self->p->login($req);
}

# Handle checksession endpoint
sub checkSession {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    $self->logger->debug("URL detected as an OpenID Connect CHECK SESSION URL");

    # TODO: access_control_allow_origin => '*'
    $req->frame(1);
    return $self->p->sendHtml(
        $req,
        '../common/oidc_checksession',
        params => {
            COOKIENAME => $self->conf->{cookieName},
        }
    );
}

sub logout {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    my $code = PE_OK;
    if ( my $s = $req->userData->{_oidcConnectedRPIDs} ) {
        my @rps = grep /\w/, split( ',', $s );
        foreach my $client_id (@rps) {
            my $rp = $self->getRP($client_id);
            if ( !$rp ) {
                $self->logger->warn(
                    "Cannot find RP configuration for $client_id");
                $code = PE_SLO_ERROR;
                next;
            }
            my $rpConf = $self->rpOptions->{$rp};
            if ( !$rpConf ) {
                $self->logger->warn("Cannot find RP options for $client_id");
                $code = PE_SLO_ERROR;
                next;
            }
            if ( my $url = $rpConf->{oidcRPMetaDataOptionsLogoutUrl} ) {

                # FRONT CHANNEL
                if ( $rpConf->{oidcRPMetaDataOptionsLogoutType} eq 'front' ) {
                    if ( $rpConf->{oidcRPMetaDataOptionsLogoutSessionRequired} )
                    {
                        $url .= ( $url =~ /\?/ ? '&' : '?' )
                          . build_urlencoded(
                            iss => $self->get_issuer($req),
                            sid => $self->getSidFromSession(
                                $rp, $req->{sessionInfo}
                            )
                          );
                    }

                    # The URL may come from dynamic registration
                    $url = encode_entities( $url, q{<>&"'} );
                    $req->info( qq'<iframe src="$url" class="noborder">'
                          . '</iframe>' );
                }

                # BACK CHANNEL
                elsif ( $rpConf->{oidcRPMetaDataOptionsLogoutType} eq 'back' ) {
                    my $c =
                      $self->_backChannelLogout( $req, $rp, $req->userData );
                    $code = $c if $c;
                }
            }
        }
    }
    return $code;
}

# Internal methods
sub _backChannelLogout {
    my ( $self, $req, $rp, $sessionInfo ) = @_;

    # Logout token must contain:
    #  - iss: issuer identifier
    #  - sub: subject id (user id)
    #  OR/AND
    #  - sid: OP session id given to the RP
    #  - aud: audience
    #  - iat: issue at time
    #  - jti: JWT token id
    #  - exp: token expiration time
    #  - events: should be :
    #   { 'http://schemas.openid.net/event/backchannel-logout"
    #     => {} } # or a JSON object
    #
    # Logout token should be send using a POST request:
    #
    #   POST /backChannelUri HTTP/1.1
    #   Host: rp
    #   Content-Type: application/x-www-form-urlencoded
    #
    #   logout_token=<JWT value>
    #
    # RP response should be 200 (204 accepted) or 400 for errors
    my $alg         = $self->getSignAlg($rp);
    my $userId      = $self->getUserIDForRP( $req, $rp, $sessionInfo );
    my $logoutToken = {
        iss => $self->get_issuer($req),
        sub => $userId,
        aud => $self->getAudiences($rp),
        iat => time,
        exp => time + $self->conf->{shortTokenTTL},

        # Random string: no response expected from RP
        jti =>
          join( "", map { [ "0" .. "9", 'A' .. 'Z' ]->[ rand 36 ] } 1 .. 8 ),
        events => { $self->BACKCHANNEL_EVENTSKEY => {} },
    };
    if ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsLogoutSessionRequired} )
    {
        $logoutToken->{sid} = $self->getSidFromSession( $rp, $sessionInfo );
    }
    $self->logger->debug(
        "Logout token content: " . JSON::to_json($logoutToken) );
    my $jwt = $self->encryptToken(
        $rp,
        $self->createJWT( $logoutToken, $alg, $rp ),
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsLogoutEncKeyMgtAlg},
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsLogoutEncContentEncAlg},
    );
    unless ($jwt) {
        $self->logger->error( "OIDC back channel: unable to build logout"
              . " token for $rp, $userId not unlogged" );
        return PE_SLO_ERROR;
    }
    my $resp = $self->uaForRp($rp)->post(
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsLogoutUrl},
        { logout_token => $jwt },
        'Content-Type' => 'application/x-www-form-urlencoded',
    );

    # A redirection not followed fails
    unless ( $resp->is_success ) {
        $self->logger->warn( "OIDC back channel: unable to unlog"
              . " $userId from $rp: "
              . $resp->message );
        $self->logger->debug("Logout token: $jwt");
        $self->logger->debug( 'Upstream status: ' . $resp->status_line );
        $self->logger->debug(
            'Upstream response: ' . ( $resp->content // '' ) );
        return PE_SLO_ERROR;
    }
    else {
        $self->logger->info(
            "OIDC back channel: user $userId unlogged from $rp");
    }
    return PE_OK;
}

sub metadata {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    my %args;
    $args{ttl} = $self->conf->{oidcServiceMetadataTtl}
      if $self->conf->{oidcServiceMetadataTtl};
    my $metadata = $self->metadataDoc( $self->get_issuer($req) );

    # Hook for plugins to add metadata fields (e.g., JARM, CIBA, PAR, DPoP)
    $self->p->processHook( $req, 'oidcGenerateMetadata', $metadata );

    return $self->p->sendJSONresponse( $req, $metadata, %args );
}

# Store request parameters in %ENV
sub exportRequestParameters {
    my ( $self, $req ) = @_;

    unless ( $self->ssoMatch($req) ) {
        return PE_OK;
    }

    if ( my $p = $req->param('prompt') ) {
        if ( $p eq 'none' ) {
            return $self->_unauthPromptNone($req);
        }
    }

    foreach my $param (
        qw/response_type scope client_id state redirect_uri nonce
        response_mode display prompt max_age ui_locales id_token_hint
        login_hint acr_values claims request request_uri/
      )
    {
        if ( $req->param($param) ) {
            $req->env->{ "llng_oidc_" . $param } = $req->param($param);
        }
    }

    my $rp;
    if ( $req->param('client_id') ) {
        $rp = $self->getRP( $req->param('client_id') );
        if ($rp) {
            $req->env->{"llng_oidc_rp"} = $rp;
        }
    }

    # Extract request_uri/request parameter
    my $request = $req->param('request');
    if ( my $request_uri = $req->param('request_uri') ) {
        if (
            $rp
            and $self->isUriAllowedForRP(
                $request_uri, $rp, 'oidcRPMetaDataOptionsRequestUris', 1
            )
          )
        {
            $request = $self->getRequestJWT( $request_uri, $rp );
        }
    }

    if ($request) {
        my $request_data = getJWTPayload($request);
        foreach ( keys %$request_data ) {
            $req->env->{ "llng_oidc_" . $_ } = $request_data->{$_};
        }
    }

    # Store target authentication level in pdata
    if ($rp) {
        my $targetAuthnLevel = $self->rpLevelRules->{$rp}->( $req, {} );

        if (
            my $requested_authn_level = $self->_get_requested_authn_level(
                $req->env->{'llng_oidc_acr_values'},
                $req->env->{'llng_oidc_claims'}
            )
          )
        {
            $targetAuthnLevel = $requested_authn_level;
        }

        $req->pdata->{targetAuthnLevel} = $targetAuthnLevel
          if $targetAuthnLevel;
    }

    return PE_OK;
}

sub _unauthPromptNone {
    my ( $self, $req ) = @_;
    my $res = $self->_checkErrorsInAuthorizeEndpoint($req);
    return $res if defined $res;

    my $oidc_request = $req->data->{_oidc_request};

    # RFC 6749 section 4.1.2.1: the error is sent like any other
    # authorization error, with the response mode of the request and the
    # RFC 9207 issuer identifier
    return $self->_sendAuthorizeError( $req, $oidc_request,
        $oidc_request->{redirect_uri},
        'login_required', undef );
}

sub _hasScope {
    my ( $self, $scope, $scopelist ) = @_;
    return scalar grep { $_ eq $scope } ( split /\s+/, $scopelist );
}

sub _convertOldFormatConsents {
    my ( $self, $req ) = @_;
    my @oidcConsents = ();
    my @rps          = ();
    my $scope        = '';
    my $epoch        = '';
    my $rp           = '';
    unless ( $req->{sessionInfo} ) {
        $self->logger->error("Corrupted session");
        return PE_ERROR;
    }

    # Search Relying Parties
    $self->logger->debug(
        "Searching for previously registered Relying Parties...");
    foreach ( keys %{ $req->{sessionInfo} } ) {
        if ( $_ =~ /^_oidc_consent_scope_([\w-]+)$/ ) {
            push @rps, $1;
            $self->logger->debug("Found RP $1");
        }
    }

    # Convert OIDC Consents format
    $self->logger->debug("Convert Relying Party Consent(s)...");
    my $count = 0;
    foreach (@rps) {
        $scope = $req->{sessionInfo}->{ "_oidc_consent_scope_" . $_ };
        $epoch = $req->{sessionInfo}->{ "_oidc_consent_time_" . $_ };
        $rp    = $_;

        if ( $scope and $epoch and $rp ) {
            $self->logger->debug("Append RP $rp Consent");
            push @oidcConsents, { rp => $rp, scope => $scope, epoch => $epoch };
            $count++;
            $self->logger->debug("Delete Key -> _oidc_consent_scope_$_");
            $self->p->updatePersistentSession( $req,
                { "_oidc_consent_scope_" . $_ => undef } );
            $self->logger->debug("Delete Key -> _oidc_consent_time_$_");
            $self->p->updatePersistentSession( $req,
                { "_oidc_consent_time_" . $_ => undef } );
        }
        else {
            $self->logger->debug( "Corrupted Consent / Session -> "
                  . "RP=$rp, Scope=$scope, Epoch=$epoch" );
            return PE_ERROR;
        }
    }

    # Update persistent session
    $self->p->updatePersistentSession( $req,
        { _oidcConsents => to_json( \@oidcConsents ) } )
      if $count;
    return $count;
}

sub _generateRefreshToken {
    my ( $self, $req, $rp, $info, $offline ) = @_;

    # Allow plugins to add data to refresh token
    my $h = $self->p->processHook( $req, 'oidcGenerateRefreshToken', $info, $rp,
        $offline );
    return if $h;

    my $user  = $info->{_session_uid};
    my $token = $self->newRefreshToken( $rp, $info, $offline );
    if ($token) {
        my $offline_str = ( $offline ? 'Offline ' : '' );
        $self->auditLog(
            $req,
            code    => "ISSUER_OIDC_REFRESH_TOKEN",
            rp      => $rp,
            message =>
              ( "${offline_str}Refresh Token for $user generated for $rp", ),
            user    => $user,
            offline => ( $offline ? 1 : 0 ),
        );
    }
    return $token;
}

sub _generateIDToken {
    my ( $self, $req, $rp, $scope, $sessionInfo, $release_user_claims,
        $extra_claims, $sid )
      = @_;

    $sid ||= $self->getSidFromSession( $rp, $sessionInfo );
    my $client_id = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};

    my $id_token_exp =
         $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIDTokenExpiration}
      || $self->conf->{oidcServiceIDTokenExpiration};
    $id_token_exp += time;

    my $authenticationLevel = $sessionInfo->{authenticationLevel} || 0;

    my $id_token_acr = "loa-$authenticationLevel";
    foreach ( keys %{ $self->conf->{oidcServiceMetaDataAuthnContext} } ) {
        if ( $self->conf->{oidcServiceMetaDataAuthnContext}->{$_} eq
            $authenticationLevel )
        {
            $id_token_acr = $_;
            last;
        }
    }

    my $sub = $self->getUserIDForRP( $req, $rp, $sessionInfo );

    my $amr = $self->getAmr( $req, $rp, $sessionInfo );

    my $id_token_payload_hash = {
        iss       => $self->get_issuer($req),            # Issuer Identifier
        sub       => $sub,                               # Subject Identifier
        aud       => $self->getAudiences($rp),           # Audience
        exp       => $id_token_exp,                      # expiration
        iat       => time,                               # Issued time
        auth_time => $sessionInfo->{_lastAuthnUTime},    # Authentication time
        acr       => $id_token_acr,  # Authentication Context Class Reference
        azp       => $client_id,     # Authorized party, this is used for logout
        ( @$amr ? ( amr => $amr ) : () ),
        sid => $sid,
    };

    for ( keys %{$extra_claims} ) {
        $id_token_payload_hash->{$_} = $extra_claims->{$_}
          if $extra_claims->{$_} and not $id_token_payload_hash->{$_};
    }

    # Decided by response_type or forced in RP config
    my $attribute_claims = {};
    if ( $release_user_claims || $self->force_id_claims($rp) ) {

        $attribute_claims =
          $self->buildUserInfoResponseFromData( $req, $scope, $rp,
            $sessionInfo );

        foreach ( keys %$attribute_claims ) {
            $id_token_payload_hash->{$_} = $attribute_claims->{$_}
              unless ( $_ eq "sub" or $_ eq "sid" );
        }
    }

    my $attr_str = (
        keys %$attribute_claims
        ? ( " with attributes "
              . join( ',', sort( keys(%$attribute_claims) ) ) )
        : ''
    );
    my $user = $sessionInfo->{ $self->conf->{whatToTrace} };
    $self->auditLog(
        $req,
        code       => "ISSUER_OIDC_ID_TOKEN",
        rp         => $rp,
        message    => ("ID Token for $user generated for $rp as $sub$attr_str"),
        user       => $user,
        oidc_sub   => $sub,
        attributes => $attribute_claims,
    );

    # Create ID Token
    return $self->createIDToken( $req, $id_token_payload_hash, $rp,
        $sessionInfo );
}

sub getAmr {
    my ( $self, $req, $rp, $sessionInfo ) = @_;
    my $result = [];

    my $client_id = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};

    for my $amr_value ( sort keys %{ $self->amrRules } ) {
        my $richSessionInfo = {
            %{ $sessionInfo || {} },
            _clientId      => $client_id,
            _clientConfKey => $rp,
        };

        if (    $self->amrRules->{$amr_value}
            and $self->amrRules->{$amr_value}->( $req, $richSessionInfo ) )
        {
            push @$result, $amr_value;
        }
    }

    return $result;
}

# Encrypt a signed JWT for a RP, resulting in a nested JWT
# @param rp configuration key of the RP
# @param token signed JWT
# @param alg key management algorithm
# @param enc content encryption algorithm
# @param extra_headers optional hashref of JWE protected header parameters
# @return the JWE on success; the token unchanged when no algorithm is
#   configured, or when no key is available for this RP and algorithm (an
#   error is logged); undef if encryption fails
sub encryptToken {
    my ( $self, $rp, $token, $alg, $enc, $extra_headers ) = @_;
    return $token unless $alg;
    my $keys = $self->rpEncKey->{$rp} && $self->rpEncKey->{$rp}->{keys};
    unless ($keys) {
        $self->logger->error(
            "No key defined for $rp, unable to encrypt tokens");
        return $token;
    }
    my $key = $keys->{$alg};
    unless ($key) {
        $self->logger->error(
            "No compatible key found for $rp with algorithm $alg");
        return $token;
    }
    $self->logger->debug('Encrypt JWT token');
    my $tmp = eval {
        Crypt::JWT::encode_jwt(
            payload => $token,
            alg     => $alg,
            key     => $key,
            enc     => $enc || 'A128CBC-HS256',

            # Nested JWT: "cty" must be "JWT" (RFC 7519 section 5.2)
            extra_headers => {
                cty => 'JWT',
                ( $key->{kid} ? ( kid => $key->{kid} ) : () ),
                %{ $extra_headers || {} }
            },
        );
    };
    if ($@) {
        $self->logger->error("Unable to encrypt token: $@");
        return undef;
    }
    return $tmp;
}

# Used to build refresh_token
sub getAttributesForUser {
    my ( $self, $req, $session ) = @_;
    $req->userData( $session->data );
    $req->{error} = $self->p->processRefreshSession($req);

    return 1 unless $req->error > 0;

    # PE_BADCREDENTIAL is returned by UserDB modules when the user was
    # explicitly not found. And not in case of temporary failures
    if ( $req->error == PE_BADCREDENTIALS ) {
        $self->logger->error( "User: "
              . $req->user
              . " no longer exists, removing offline session" );
        $session->remove;
    }
    else {
        $self->logger->error( "Could not resolve user: " . $req->user );
    }
    return 0;
}

# Change the ID of secondary sessions (during upgrade)
sub updateOidcSecondarySessions {
    my ( $self, $req, $old_session_id, $new_session_id ) = @_;

    my $module = "Lemonldap::NG::Common::Apache::Session";

    my %opts    = $self->_storeOpts;
    my $options = $opts{storageModuleOptions};
    $options->{backend} = $opts{storageModule};

    my $oidc_sessions =
      $module->searchOn( $options, "user_session_id", $old_session_id );

    if (
        my @oidc_sessions_keys =
        grep { $oidc_sessions->{$_}->{_session_kind} eq $self->sessionKind }
        keys %$oidc_sessions
      )
    {

        foreach my $oidc_session (@oidc_sessions_keys) {

            # Get session
            $self->logger->debug("Retrieve OIDC session $oidc_session");

            my $oidcSession = $self->getOpenIDConnectSession( $oidc_session, '',
                hashStore => 0 );

            if ($oidcSession) {

                # Delete session
                $oidcSession->update( { user_session_id => $new_session_id } );
            }
        }
    }

    return;
}

1;
