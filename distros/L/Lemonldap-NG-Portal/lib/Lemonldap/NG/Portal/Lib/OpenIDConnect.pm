## @file
# Common OpenID Connect functions

## @class
# Common OpenID Connect functions
package Lemonldap::NG::Portal::Lib::OpenIDConnect;

use Mouse;
use strict;
use Crypt::URandom;
use Crypt::OpenSSL::RSA;
use Crypt::OpenSSL::X509;
use Crypt::JWT  qw(encode_jwt decode_jwt);
use Digest::SHA qw/sha1 hmac_sha256_base64 sha256 sha256_base64/;
use JSON;
use Lemonldap::NG::Common::FormEncode;
use Lemonldap::NG::Common::OpenIDConnect::Constants;
use Lemonldap::NG::Common::Session 'id2storage';
use Lemonldap::NG::Common::UserAgent;
use Lemonldap::NG::Common::JWT
  qw(getAccessTokenSessionId getJWTPayload getJWTHeader getJWTSignature getJWTSignedData);
use MIME::Base64
  qw/encode_base64 decode_base64 encode_base64url decode_base64url/;
use Scalar::Util qw/looks_like_number blessed/;
use URI;
use URI::Escape qw(uri_unescape);
use URI::QueryParam;

use Lemonldap::NG::Portal::Main::Constants
  qw(PE_OK PE_REDIRECT PE_ERROR portalConsts);

our $VERSION = '2.24.0';

use constant oidcErrorLevel => {
    server_error     => 'error',
    invalid_request  => 'warn',
    consent_required => 'notice',
};

# Clock skew allowed on the "nbf" claim of client assertions, in seconds
use constant CLIENT_ASSERTION_NBF_LEEWAY => 30;

# Maximum lifetime of client assertions, in seconds: their "exp" claim can't
# be further in the future. A long-lived assertion is a replayable credential,
# and this bounds the retention of the recorded jti values
use constant CLIENT_ASSERTION_MAX_LIFETIME => 3600;

# PROPERTIES

has opAttributes => ( is => 'rw', default => sub { {} } );
has opMetadata   => ( is => 'rw', default => sub { {} }, );
has opOptions    => ( is => 'rw', default => sub { {} }, );
has opRules      => ( is => 'rw', default => sub { {} } );
has rpAttributes => ( is => 'rw', default => sub { {} }, );
has rpMacros     => ( is => 'rw', default => sub { {} } );
has rpOptions    => ( is => 'rw', default => sub { {} }, );
has rpRules      => ( is => 'rw', default => sub { {} } );
has rpLevelRules => ( is => 'rw', default => sub { {} } );
has rpScopes     => ( is => 'rw', default => sub { {} } );
has rpScopeRules => ( is => 'rw', default => sub { {} } );
has rpEncKey     => ( is => 'rw', default => sub { {} } );
has rpSigKey     => ( is => 'rw', default => sub { {} } );

# Warnings already logged about the published encryption key algorithm
has _encAlgWarned => ( is => 'rw', default => sub { {} } );

# Deprecated names, remove in 3.0
*oidcOPList   = \&opMetadata;
*oidcRPList   = \&rpOptions;
*spMacros     = \&rpMacros;
*spRules      = \&rpRules;
*spScopeRules = \&rpScopeRules;

# return LWP::UserAgent object
has ua => (
    is      => 'rw',
    lazy    => 1,
    builder => sub {
        my $ua = Lemonldap::NG::Common::UserAgent->new( $_[0]->{conf} );
        $ua->env_proxy();
        return $ua;
    }
);

# User agent that does not follow redirections, see uaForRp()
has uaNoRedirect => (
    is      => 'rw',
    lazy    => 1,
    builder => sub {
        my $ua = Lemonldap::NG::Common::UserAgent->new( $_[0]->{conf} );
        $ua->env_proxy();
        $ua->max_redirect(0);
        return $ua;
    }
);

# User agent for the URLs given by a relying party (request_uri, JWKS,
# back-channel logout). The URLs of a dynamically registered relying party
# (key "register-...") were chosen by an anonymous client: a redirection is
# not followed, since it could lead to an internal host (#3838)
# @param rp configuration key of the relying party
# @return LWP::UserAgent
sub uaForRp {
    my ( $self, $rp ) = @_;
    return ( defined $rp and $rp =~ /^register-/ )
      ? $self->uaNoRedirect
      : $self->ua;
}

has state_ott => (
    is      => 'rw',
    lazy    => 1,
    default => sub {
        my $ott = $_[0]->{p}->loadModule('::Lib::OneTimeToken');
        $ott->timeout( $_[0]->conf->{oidcRPStateTimeout}
              || $_[0]->conf->{timeout} );
        return $ott;
    }
);

# Calculate conditional plugins to be loaded if required by a dynamic RP
has _rpConditionalPlugins => (
    is      => 'ro',
    lazy    => 1,
    default => sub {
        my %map;
        for ( my $i = 0 ; $i < @Lemonldap::NG::Portal::Main::pList ; $i += 2 ) {
            if ( $Lemonldap::NG::Portal::Main::pList[$i] =~
                m{^or::oidcRPMetaDataOptions/\*/(.+)$} )
            {
                $map{$1} = $Lemonldap::NG::Portal::Main::pList[ $i + 1 ];
            }
        }
        return \%map;
    }
);

# METHODS

# Load OpenID Connect Providers and JWKS data
# @param no_cache Disable cache use
# @return boolean result
sub loadOPs {
    my ($self) = @_;

    # Check cache
    # Check presence of at least one identity provider in configuration
    unless ( $self->conf->{oidcOPMetaDataJSON}
        and keys %{ $self->conf->{oidcOPMetaDataJSON} } )
    {
        $self->logger->warn(
            "No OpenID Connect Provider found in configuration");
        return 1;
    }

    # Extract JSON data
    foreach ( keys %{ $self->conf->{oidcOPMetaDataJSON} } ) {
        my $op_conf =
          $self->decodeJSON( $self->conf->{oidcOPMetaDataJSON}->{$_} );
        if ($op_conf) {
            $self->opMetadata->{$_}->{conf} = $op_conf;
            $self->opMetadata->{$_}->{jwks} =
              $self->decodeJSON( $self->conf->{oidcOPMetaDataJWKS}->{$_} );
        }
        else {
            $self->logger->warn("Could not parse OIDC metadata for $_");
        }
    }

    # Set rule
    foreach ( keys %{ $self->conf->{oidcOPMetaDataOptions} } ) {
        $self->opAttributes->{$_} =
          $self->conf->{oidcOPMetaDataExportedVars}->{$_};
        $self->opOptions->{$_} = $self->conf->{oidcOPMetaDataOptions}->{$_};
        my $cond =
          $self->opOptions->{$_}->{oidcOPMetaDataOptionsResolutionRule};
        if ( length $cond ) {
            my $rule_sub =
              $self->p->buildRule( $cond, "OIDC provider resolution" );
            if ($rule_sub) {
                $self->opRules->{$_} = $rule_sub;
            }
        }
    }

    return 1;
}

# Load a single RP from LLNG configuration
sub load_rp_from_llng_conf {
    my ( $self, $rp ) = @_;

    return $self->load_rp(
        confKey     => $rp,
        extraClaims => $self->conf->{oidcRPMetaDataOptionsExtraClaims}->{$rp},
        options     => $self->conf->{oidcRPMetaDataOptions}->{$rp},
        macros      => $self->conf->{oidcRPMetaDataMacros}->{$rp},
        scopeRules  => $self->conf->{oidcRPMetaDataScopeRules}->{$rp},
        attributes  => $self->conf->{oidcRPMetaDataExportedVars}->{$rp},
    );
}

sub load_rp {
    my ( $self, %config ) = @_;
    my $rp = $config{confKey};

    # Check if RP is activated
    unless ( $config{options}->{oidcRPMetaDataOptionsActivation} // 1 ) {
        $self->logger->debug("Processing $rp: RP Deactivated");
        return 0;
    }

    my $valid = 1;

    # Handle scopes
    # this HAS to be a deep copy of the DEFAULT_SCOPES hashref!
    my $scope_values = { %{ DEFAULT_SCOPES() } };

    # Additional claims
    my $extraClaims = $config{extraClaims};
    if ($extraClaims) {
        $self->logger->debug("Processing extra claims for RP $rp...");
        foreach my $scope ( keys %$extraClaims ) {
            $self->logger->debug("Processing scope value $scope for RP $rp...");
            my @extraAttributes = split( /\s/, $extraClaims->{$scope} );
            $scope_values->{$scope} = \@extraAttributes;
        }
    }

    # Access rule
    my $rule = $config{options}->{oidcRPMetaDataOptionsRule};
    if ( length $rule ) {
        $self->logger->debug("Processing access rule for RP $rp...");
        $rule = $self->p->buildRule( $rule, "access rule for RP $rp" );
        unless ($rule) {
            $valid = 0;
        }
    }

    # Required authentication level rule
    my $levelrule =
         $config{options}->{oidcRPMetaDataOptionsAuthnLevel}
      || $self->conf->{defaultAuthnLevel}
      || 0;
    $levelrule = $self->p->buildRule( $levelrule,
        "Required authentication level rule for RP $rp" );
    unless ($levelrule) {
        $valid = 0;
    }

    # Load per-RP macros
    my $macros         = $config{macros};
    my $compiledMacros = {};
    for my $macroAttr ( keys %{$macros} ) {
        my $macroRule = $macros->{$macroAttr};
        if ( length $macroRule ) {
            $self->logger->debug("Processing macros for RP $rp...");
            $macroRule = $self->p->HANDLER->substitute($macroRule);
            if ( $macroRule = $self->p->HANDLER->buildSub($macroRule) ) {
                $compiledMacros->{$macroAttr} = $macroRule;
            }
            else {
                $self->logger->error(
                    "Unable to build macro $macroAttr for RP $rp:"
                      . $self->p->HANDLER->tsv->{jail}->error );
                $valid = 0;
            }
        }
    }

    # Load per-RP dynamic scopes
    my $scope_rules          = $config{scopeRules};
    my $compiled_scope_rules = {};
    for my $scopeName ( keys %{$scope_rules} ) {
        my $scopeRule = $scope_rules->{$scopeName};
        if ( length $scopeRule ) {
            $self->logger->debug("Processing dynamic scopes for RP $rp...");
            $scopeRule = $self->p->HANDLER->substitute($scopeRule);
            if ( $scopeRule = $self->p->HANDLER->buildSub($scopeRule) ) {
                $compiled_scope_rules->{$scopeName} = $scopeRule;
            }
            else {
                $self->logger->error(
                    "Unable to build scope $scopeName for RP $rp:"
                      . $self->p->HANDLER->tsv->{jail}->error );
                $valid = 0;
            }
        }
    }
    if (
        $valid
        and (  $config{options}->{oidcRPMetaDataOptionsJwksUri}
            or $config{options}->{oidcRPMetaDataOptionsJwks} )
      )
    {
        $self->logger->debug("Processing JWKS options for RP $rp");
        my $jwks = $config{options}->{oidcRPMetaDataOptionsJwks};
        $jwks = $self->decodeJSON($jwks) if $jwks and not ref $jwks;

        if ( !$jwks
            and my $url = $config{options}->{oidcRPMetaDataOptionsJwksUri} )
        {
            $self->logger->debug("Fetching JWKS URL: $url for RP $rp");
            my $resp = $self->uaForRp($rp)->get($url);
            if ( $resp->is_success ) {
                my $content = $self->decodeJSON( $resp->decoded_content );
                if ( $content and ref($content) eq 'HASH' and $content->{keys} )
                {
                    $jwks = $content;
                }
                else {
                    $self->logger->error("Invalid response from $url");
                    $valid = 0;
                }
            }
            else {
                $self->logger->error( "Unable to fetch RP keys from $url: "
                      . $resp->status_line );
                $valid = 0;
            }
        }
        if ( $jwks and ref($jwks) eq 'HASH' and $jwks->{keys} ) {
            $self->logger->debug("Processing JWKS document for RP $rp");
            my %keys;
            my %validKeys;
            foreach my $key ( sort @{ $jwks->{keys} } ) {
                my $type = lc( $key->{use} );
                next unless $type =~ /^(?:enc|sig)$/;
                $key->{alg} = 'RSA-OAEP'
                  if !$key->{alg} and $key->{kty} eq 'RSA';

                # An EC encryption key without "alg" is usable with ECDH-ES
                $key->{alg} = ( $type eq 'enc' ? 'ECDH-ES' : 'ES256' )
                  if !$key->{alg} and $key->{kty} eq 'EC';
                if ( $type eq 'sig' ) {
                    push @{ $validKeys{sig} }, $key;
                }

                # Only encryption keys are looked up by algorithm: a signature
                # key must not hide an encryption key with the same "alg"
                elsif ( $key->{alg} ) {
                    $keys{ $key->{alg} } ||= $key;
                }
                else {
                    $self->logger->warn('Unable to find "alg" field in RP key');
                }
            }
            foreach my $alg ( @{&ENC_ALG_SUPPORTED} ) {
                if ( $keys{$alg} and $keys{$alg}->{use} eq 'enc' ) {
                    $self->logger->debug(
                        "Found encryption key with algorith $alg");
                    $validKeys{enc}{$alg} = $keys{$alg};
                }
            }
            unless (%validKeys) {
                $self->logger->error(
                    "Unable to find a supported key for RP $rp");
                $valid = 0;
            }
            else {
                $self->rpEncKey->{$rp} = { keys => $validKeys{enc} }
                  if $validKeys{enc};
                $self->rpSigKey->{$rp} = { keys => $validKeys{sig} }
                  if $validKeys{sig};
            }
        }
        else {
            $self->logger->error('Malformed JWKS document');
            $valid = 0;
        }
    }
    if ($valid) {
        $self->logger->debug(" -> RP $rp is valid");

        # Register RP
        $self->rpOptions->{$rp}    = $config{options};
        $self->rpAttributes->{$rp} = $config{attributes};
        $self->rpScopes->{$rp}     = $scope_values;
        $self->rpMacros->{$rp}     = $compiledMacros;
        $self->rpScopeRules->{$rp} = $compiled_scope_rules;
        $self->rpRules->{$rp}      = $rule;
        $self->rpLevelRules->{$rp} = $levelrule;

        # Ensure plugins required by this RP's options are loaded (#3587)
        $self->_loadConditionalPlugins( $config{options} );

        return 1;
    }
    else {
        $self->logger->debug(" -> RP $rp is NOT valid");
        $self->logger->error(
            "Relying Party $rp has errors and will be ignored");
    }
    return 0;
}

# Plugins that must be loaded when specific RP options are enabled (#3587)
# Built from @Lemonldap::NG::Portal::Main::pList entries matching
# or::oidcRPMetaDataOptions/*/...
sub _loadConditionalPlugins {
    my ( $self, $options ) = @_;

    while ( my ( $opt, $plugin ) = each %{ $self->_rpConditionalPlugins } ) {
        next unless $options->{$opt};
        my $full =
          ( $plugin =~ /^::/ ) ? "Lemonldap::NG::Portal$plugin" : $plugin;
        next if $self->p->loadedModules->{$full};
        $self->logger->info(
            "Dynamically loading plugin $plugin for RP option $opt");
        $self->p->loadPlugin($plugin);
    }
}

# Refresh JWKS data if needed
# @param no_cache Disable cache update
# @return boolean result
sub refreshJWKSdata {
    my ($self) = @_;

    unless ( $self->conf->{oidcOPMetaDataJSON}
        and keys %{ $self->conf->{oidcOPMetaDataJSON} } )
    {
        $self->logger->debug(
            "No OpenID Provider configured, JWKS data will not be refreshed");
        return 1;
    }

    foreach ( keys %{ $self->conf->{oidcOPMetaDataJSON} } ) {
        $self->refreshJWKSdataForOp($_);
    }
    return 1;
}

sub refreshJWKSdataForOp {
    my ( $self, $op, $force ) = @_;

    $self->logger->debug("Attempting to refresh JWKS data for $op");

    # Refresh JWKS data if
    # 1/ oidcOPMetaDataOptionsJWKSTimeout > 0
    # 2/ jwks_uri defined in metadata

    my $jwksTimeout =
      $self->opOptions->{$op}->{oidcOPMetaDataOptionsJWKSTimeout};
    my $jwksUri = $self->opMetadata->{$op}->{conf}->{jwks_uri};

    unless ($jwksUri) {
        $self->logger->debug("No JWKS URI defined for $op, skipping...");
        return;
    }

    if ( !$force ) {
        unless ($jwksTimeout) {
            $self->logger->debug(
                "No JWKS refresh timeout defined for $op, skipping...");
            return;
        }

        if (
            $self->opMetadata->{$op}->{jwks}->{time}
            && (
                $self->opMetadata->{$op}->{jwks}->{time} + $jwksTimeout > time )
          )
        {
            $self->logger->debug("JWKS data still valid for $op, skipping...");
            return;
        }
    }

    $self->logger->debug("Refresh JWKS data for $op from $jwksUri");

    my $response = $self->ua->get($jwksUri);

    if ( $response->is_error ) {
        $self->logger->warn(
            "Unable to get JWKS data for $op from $jwksUri: "
              . $response->message );
        $self->logger->debug(
            "JWKS response received: " . $response->as_string );
        return;
    }

    my $content = $self->decodeJSON( $response->decoded_content );

    $self->opMetadata->{$op}->{jwks} = $content;
    $self->opMetadata->{$op}->{jwks}->{time} = time;

    return 1;
}

# Compute callback URI
# @return String Callback URI
sub getCallbackUri {
    my ( $self, $req ) = @_;

    my $callback_get_param = $self->conf->{oidcRPCallbackGetParam};
    my $callback_uri =
      $self->p->buildUrl( $req->portal, { $callback_get_param => 1 } );

    $self->logger->debug("OpenIDConnect Callback URI: $callback_uri");
    return $callback_uri;
}

# Build Authentication Request URI for Authorization Code Flow
# @param op OpenIP Provider configuration key
# @param state State
# return String Authentication Request URI
sub buildAuthorizationCodeAuthnRequest {
    my ( $self, $req, $op, $state, $nonce ) = @_;
    my $authMode =
      $self->opOptions->{$op}->{oidcOPMetaDataOptionsAuthnEndpointAuthMethod};

    my $authorize_uri =
      $self->opMetadata->{$op}->{conf}->{authorization_endpoint};

    unless ($authorize_uri) {
        $self->logger->error(
            "Could not build Authorize request: no
            'authorization_endpoint'" . " in JSON metadata for OP $op"
        );
        return undef;
    }
    my $client_id = $self->opOptions->{$op}->{oidcOPMetaDataOptionsClientID};
    my $scope     = $self->opOptions->{$op}->{oidcOPMetaDataOptionsScope};
    my $response_type = "code";
    my $redirect_uri  = $self->getCallbackUri($req);
    my $display       = $self->opOptions->{$op}->{oidcOPMetaDataOptionsDisplay};
    my $prompt        = $self->opOptions->{$op}->{oidcOPMetaDataOptionsPrompt};
    my $max_age       = $self->opOptions->{$op}->{oidcOPMetaDataOptionsMaxAge};
    my $ui_locales = $self->opOptions->{$op}->{oidcOPMetaDataOptionsUiLocales};
    my $acr_values = $self->opOptions->{$op}->{oidcOPMetaDataOptionsAcrValues};
    my $login_hint = $req->data->{suggestedLogin};

    my $authorize_request_oauth2_params = {
        response_type => $response_type,
        client_id     => $client_id,
        scope         => $scope,
        redirect_uri  => $redirect_uri,
        ( defined $state      ? ( state      => $state )      : () ),
        ( defined $nonce      ? ( nonce      => $nonce )      : () ),
        ( defined $login_hint ? ( login_hint => $login_hint ) : () ),
    };

    my %custom_request_params;
    while (
        my ( $key, $value ) = each %{
            $self->opOptions->{$op}
              ->{oidcOPMetaDataOptionsAuthEndpointExtraParams} || {}
        }
      )
    {

        # If the value looks like JSON, decode it
        if ( $value =~ /^[\[\{]/ ) {
            my $try_json = eval { from_json($value) };
            if ( defined($try_json) ) {
                $value = $try_json;
            }
            else {
                $self->logger->debug(
                        "Unable to decode value for request parameter $key"
                      . " as JSON: $@" );
            }
        }
        $custom_request_params{$key} = $value;
    }

    my $authorize_request_params = {
        %$authorize_request_oauth2_params,
        ( $display ? ( display => $display ) : () ),
        ( $prompt  ? ( prompt  => $prompt )  : () ),

        # MaxAge is defined as an int type in LLNG config,
        # so 0 means undefined
        ( $max_age ? ( max_age => $max_age ) : () ),
        (
            defined($ui_locales)
              && length($ui_locales) ? ( ui_locales => $ui_locales ) : ()
        ),
        (
            defined($acr_values)
              && length($acr_values) ? ( acr_values => $acr_values ) : ()
        ),
        %custom_request_params,
    };

    # Call oidcGenerateAuthenticationRequest
    my $h = $self->p->processHook(
        $req, 'oidcGenerateAuthenticationRequest',
        $op,  $authorize_request_params,
    );
    return if ( $h != PE_OK );

    if ( $authMode and $authMode =~ /^jw(?:s|e)$/ ) {

        # Save hook changes if any
        $authorize_request_oauth2_params->{$_} = $authorize_request_params->{$_}
          foreach ( keys %$authorize_request_oauth2_params );
        my $aud = $authorize_uri;
        $aud =~ s#^(https://[^/]*).*?$#$1#;
        my $jwt = $self->createJWTForOP( {
                iss => $client_id,
                aud => $aud,
                jti => $self->generateNonce,
                exp => time + $self->conf->{shortTokenTTL},
                iat => time,
                %$authorize_request_params,
            },
            $self->opOptions->{$op}
              ->{oidcOPMetaDataOptionsAuthnEndpointAuthSigAlg} || 'RS256',
            $op
        );
        if ($jwt) {
            $authorize_request_params =
              { %$authorize_request_oauth2_params, request => $jwt };
            if ( $authMode eq 'jwe' ) {
                $self->logger->error('jwe mode not yet implemented');
            }
        }
        else {
            $self->logger->error(
                'Unable to generate JWT, continue with unauthenticated query');
        }
    }

    # Make sure request params all contain string data, since hooks or extra
    # claims may have inserted a complex object

    my %flat_authorize_request_params;
    while ( my ( $key, $value ) = each %$authorize_request_params ) {
        if ( ref($value) ) {
            my $try_value  = eval { to_json($value) };
            my $eval_error = $@;
            if ( defined($try_value) ) {
                $value = $try_value;
            }
            else {
                $value = undef;
                $self->logger->warn(
                    "Could not add $key to Authorization request: $eval_error");
            }
        }

        $flat_authorize_request_params{$key} = $value if defined($value);
    }

    my $authn_uri =
        $authorize_uri
      . ( $authorize_uri =~ /\?/ ? '&' : '?' )
      . build_urlencoded(%flat_authorize_request_params);

    $self->logger->debug(
        "OpenIDConnect Authorization Code Flow Authn Request: $authn_uri");

    return $authn_uri;
}

sub isResponseModeAllowed {
    my ( $self, $flow, $response_mode ) = @_;

    # No mode given: the default mode of the flow is used
    return 1 unless defined $response_mode;

    # Only the modes defined by OAuth 2.0 Multiple Response Type Encoding
    # Practices (query, fragment) and OAuth 2.0 Form Post Response Mode
    # (form_post) are supported: an unknown mode would make sendOidcResponse()
    # fail and the error could not be sent to the client
    return 0 unless $response_mode =~ /^(?:query|fragment|form_post)$/;

    # Query encoding can only be used for authorization code flow
    # cf oauth-v2-multiple-response-types-1_0.html
    if ( $response_mode eq "query" ) {
        return ( $flow eq "authorizationcode" );
    }

    # Fragment or Form Post are OK for all types
    # cf oauth-v2-form-post-response-mode-1_0.html
    return 1;
}

# Build OpenID Connect response
# This method does not check if the response mode is allowed for the current
# grant type. Use isResponseModeAllowed for that
sub sendOidcResponse {
    my ( $self, $req, $flow, $response_mode, $redirect_uri, $response_params )
      = @_;

    # RFC 9207: Add iss parameter to prevent mix-up attacks
    $response_params->{iss} = $self->get_issuer($req);

    $response_mode //= $self->getDefaultResponseModeForFlow($flow);

    if ( $response_mode eq "query" ) {
        return $self->sendQueryResponse( $req, $redirect_uri,
            $response_params );
    }
    elsif ( $response_mode eq "fragment" ) {
        return $self->sendFragmentResponse( $req, $redirect_uri,
            $response_params );
    }
    elsif ( $response_mode eq "form_post" ) {
        return $self->sendFormPostResponse( $req, $redirect_uri,
            $response_params );
    }
    else {
        $self->logger->error("Unknown response_mode $response_mode");
        return PE_ERROR;
    }
}

sub getDefaultResponseModeForFlow {
    my ( $self, $flow ) = @_;
    my %def_flows = (
        authorizationcode => "query",
        implicit          => "fragment",
        hybrid            => "fragment",
    );
    return $def_flows{$flow};
}

sub sendQueryResponse {
    my ( $self, $req, $redirect_uri, $response_params ) = @_;
    my $response_uri =
      $self->getQueryResponse( $redirect_uri, $response_params );
    return $self->_redirectToUrl( $req, $response_uri );
}

sub sendFragmentResponse {
    my ( $self, $req, $redirect_uri, $response_params ) = @_;
    my $response_uri =
      $self->getFragmentResponse( $redirect_uri, $response_params );
    return $self->_redirectToUrl( $req, $response_uri );
}

# Add parameters to the query string of an URI object
#
# URI::QueryParam::query_param() silently drops the existing query string
# when it does not contain any "=" (URI treats it as an "isindex" query).
# Keep such parameters, they are part of the registered redirect URI (#3707)
# @param uri URI object, modified in place
# @param response_params Hashref of parameters to add
sub _addQueryParams {
    my ( $self, $uri, $response_params ) = @_;

    my $query = $uri->query;
    if ( defined $query and length $query and $query !~ /=/ ) {
        $uri->query( $query . '&' . build_urlencoded(%$response_params) );
    }
    else {
        $uri->query_param( $_, $response_params->{$_} )
          for ( keys %$response_params );
    }

    return $uri;
}

sub getQueryResponse {
    my ( $self, $redirect_uri, $response_params ) = @_;
    my $uri = URI->new($redirect_uri);
    $self->_addQueryParams( $uri, $response_params );
    return $uri;
}

sub getFragmentResponse {
    my ( $self, $redirect_uri, $response_params ) = @_;
    my $uri = URI->new($redirect_uri);

   # Use a temporary URL so we can use QueryParam features to build the fragment
    my $tmp = URI->new;
    $tmp->query( $uri->fragment );
    $self->_addQueryParams( $tmp, $response_params );

    $uri->fragment( $tmp->query );

    return $uri;
}

sub sendFormPostResponse {
    my ( $self, $req, $redirect_uri, $response_params ) = @_;

    $self->p->clearHiddenFormValue($req);
    $req->postUrl($redirect_uri);
    $req->postFields($response_params);
    $req->steps( ['autoPost'] );
    return PE_OK;
}

sub _redirectToUrl {
    my ( $self, $req, $response_url ) = @_;

    # We must clear hidden form fields saved from the request (#2085)
    $self->p->clearHiddenFormValue($req);
    $self->logger->debug("Redirect user to $response_url");
    $req->urldc($response_url);

    return PE_REDIRECT;
}

# Build Authentication Response URI for Authorization Code Flow
# DEPRECATED, remove in 3.0, use sendOidcResponse instead
# @param redirect_uri Redirect URI
# @param code Code
# @param state State
# @param session_state Session state
# return String Authentication Response URI
sub buildAuthorizationCodeAuthnResponse {
    my ( $self, $redirect_uri, $code, $state, $session_state ) = @_;

    return $self->getQueryResponse(
        $redirect_uri,
        {
            code => $code,
            ( $state         ? ( state         => $state )         : () ),
            ( $session_state ? ( session_state => $session_state ) : () )
        }
    );
}

# Build Authentication Response URI for Implicit Flow
# DEPRECATED, remove in 3.0, use sendOidcResponse instead
# @param redirect_uri Redirect URI
# @param access_token Access token
# @param id_token ID token
# @param expires_in Expiration of access token
# @param state State
# @param session_state Session state
# return String Authentication Response URI
sub buildImplicitAuthnResponse {
    my ( $self, $redirect_uri, $access_token, $id_token, $expires_in,
        $state, $session_state, $scope )
      = @_;

    return $self->getFragmentResponse(
        $redirect_uri,
        {
            id_token => $id_token,
            (
                $access_token
                ? ( token_type => 'bearer', access_token => $access_token )
                : ()
            ),
            ( $expires_in    ? ( expires_in    => $expires_in )    : () ),
            ( $state         ? ( state         => $state )         : () ),
            ( $scope         ? ( scope         => $scope )         : () ),
            ( $session_state ? ( session_state => $session_state ) : () )
        }
    );
}

# Build Authentication Response URI for Hybrid Flow
# DEPRECATED, remove in 3.0, use sendOidcResponse instead
# @param redirect_uri Redirect URI
# @param code Code
# @param access_token Access token
# @param id_token ID token
# @param expires_in Expiration of access token
# @param state State
# @param session_state Session state
# return String Authentication Response URI
sub buildHybridAuthnResponse {
    my (
        $self,       $redirect_uri, $code,          $access_token, $id_token,
        $expires_in, $state,        $session_state, $scope
    ) = @_;

    return $self->getFragmentResponse(
        $redirect_uri,
        {
            code => $code,
            (
                $access_token
                ? ( token_type => 'bearer', access_token => $access_token )
                : ()
            ),
            (
                $id_token ? ( id_token => $id_token )
                : ()
            ),
            ( $expires_in    ? ( expires_in    => $expires_in )    : () ),
            ( $state         ? ( state         => $state )         : () ),
            ( $scope         ? ( scope         => $scope )         : () ),
            ( $session_state ? ( session_state => $session_state ) : () )
        }
    );
}

sub getAccessTokenFromTokenEndpoint {
    my ( $self, $req, $op, $grant_type, $grant_options ) = @_;

    $grant_options ||= {};

    my $client_id = $self->opOptions->{$op}->{oidcOPMetaDataOptionsClientID};
    my $client_secret =
      $self->opOptions->{$op}->{oidcOPMetaDataOptionsClientSecret};
    my $access_token_uri =
      $self->opMetadata->{$op}->{conf}->{token_endpoint};

    unless ($access_token_uri) {
        $self->logger->error(
            "Could not build Token request: no
            'token_endpoint'" . " in JSON metadata for OP $op"
        );
        return 0;
    }

    my $auth_method =
      $self->opOptions->{$op}->{oidcOPMetaDataOptionsTokenEndpointAuthMethod}
      || 'client_secret_post';

    unless ( $auth_method =~
        /^(?:client_secret_(?:(?:pos|jw)t|basic)|private_key_jwt)$/ )
    {
        $self->logger->error(
            "Bad authentication method on token endpoint for OP $op");
        return 0;
    }

    $self->logger->debug(
        "Using auth method $auth_method to token endpoint $access_token_uri");

    my $response;
    my $token_request_params = {
        grant_type => $grant_type,
        %{$grant_options}
    };

    # Call oidcGenerateTokenRequest
    my $h = $self->p->processHook( $req, 'oidcGenerateTokenRequest',
        $op, $token_request_params );
    return 0 if ( $h != PE_OK );

    if ( $auth_method eq "client_secret_basic" ) {
        $response = $self->ua->post(
            $access_token_uri, $token_request_params,
            "Authorization" => "Basic "
              . encode_base64( "$client_id:$client_secret", '' ),
            "Content-Type" => 'application/x-www-form-urlencoded',
        );
    }
    else {
        if ( $auth_method eq "client_secret_post" ) {
            $token_request_params->{client_id}     = $client_id;
            $token_request_params->{client_secret} = $client_secret;
        }
        elsif ( $auth_method =~ /^(?:client_secret|private_key)_jwt$/ ) {

            my $alg = $self->opOptions->{$op}
              ->{oidcOPMetaDataOptionsTokenEndpointAuthSigAlg};
            if ( !$alg ) {
                my $default_signing_key_type =
                  $self->_getKeyType(
                    $self->get_public_key("default-oidc-sig") );

                $alg =
                    $auth_method eq 'client_secret_jwt' ? 'HS256'
                  : $default_signing_key_type eq 'EC'   ? 'ES256'
                  :                                       'RS256';
            }
            my $time = time;
            my $jws  = $self->createJWTForOP( {
                    iss => $client_id,
                    sub => $client_id,
                    aud => $access_token_uri,
                    jti => $self->generateNonce,
                    exp => $time + $self->conf->{shortTokenTTL},
                    iat => $time,
                },
                $alg, $op
            );
            $token_request_params->{client_id} = $client_id;
            $token_request_params->{client_assertion_type} =
              'urn:ietf:params:oauth:client-assertion-type:jwt-bearer';
            $token_request_params->{client_assertion} = $jws;
        }
        else {
            $self->logger->error("Unknown auth method $auth_method");
        }
        $response = $self->ua->post( $access_token_uri, $token_request_params,
            "Content-Type" => 'application/x-www-form-urlencoded' );
    }

    $self->logger->debug(
        "Token request sent: " . $response->request()->as_string );

    if ( $response->is_error ) {
        $self->logger->error(
            "Bad token response from $op, grant_type: $grant_type, error: "
              . $response->message );
        $self->logger->debug(
            "Token response received: " . $response->as_string );
        return 0;
    }
    return $response->decoded_content;
}

# Get Token response with authorization code
# @param op OpenIP Provider configuration key
# @param code Code
# @param auth_method Authentication Method (optional)
# return String Token response decoded content
sub getAuthorizationCodeAccessToken {
    my ( $self, $req, $op, $code ) = @_;

    my $redirect_uri = $self->getCallbackUri($req);

    return $self->getAccessTokenFromTokenEndpoint( $req, $op,
        "authorization_code",
        { code => $code, redirect_uri => $redirect_uri } );
}

# Check validity of Token Response
# return boolean 1 if the response is valid, 0 else
sub checkTokenResponseValidity {
    my ( $self, $json ) = @_;

    # token_type MUST be Bearer
    unless ( $json->{token_type} =~ /^Bearer$/i ) {
        $self->logger->error(
            "Token type is " . $json->{token_type} . " but must be Bearer" );
        return 0;
    }

    # id_token MUST be present
    unless ( $json->{id_token} ) {
        $self->logger->error("No id_token");
        return 0;
    }

    return 1;
}

# Check validity of ID Token
# return boolean 1 if the token is valid, 0 else
sub checkIDTokenValidity {
    my ( $self, $op, $id_token, $state_nonce ) = @_;

    my $client_id  = $self->opOptions->{$op}->{oidcOPMetaDataOptionsClientID};
    my $acr_values = $self->opOptions->{$op}->{oidcOPMetaDataOptionsAcrValues};
    my $max_age    = $self->opOptions->{$op}->{oidcOPMetaDataOptionsMaxAge};
    my $id_token_max_age =
      $self->opOptions->{$op}->{oidcOPMetaDataOptionsIDTokenMaxAge};
    my $use_nonce = $self->opOptions->{$op}->{oidcOPMetaDataOptionsUseNonce};

    # Check issuer
    unless ( $id_token->{iss} eq $self->opMetadata->{$op}->{conf}->{issuer} ) {
        $self->logger->error("Issuer mismatch");
        return 0;
    }

    # Check audience
    if ( ref $id_token->{aud} ) {
        my @audience = @{ $id_token->{aud} };
        unless ( grep { $_ eq $client_id } @audience ) {
            $self->logger->error("Client ID not found in audience array");
            return 0;
        }

        if ( @audience > 1 and !defined $id_token->{azp} ) {
            $self->logger->error("More than one audience, and no azp");
            return 0;
        }
    }
    else {
        unless ( $id_token->{aud} eq $client_id ) {
            $self->logger->error("Audience mismatch");
            return 0;
        }
    }

    # Check authorized party
    if ( defined $id_token->{azp} and $id_token->{azp} ne $client_id ) {
        $self->logger->error("azp not equal to client ID");
        return 0;
    }

    # Check time
    unless ( time < $id_token->{exp} ) {
        $self->logger->error("ID token expired");
        return 0;
    }

    # Check iat
    my $iat = $id_token->{iat};
    unless ( defined $iat ) {
        $self->logger->error("ID token has no iat");
        return 0;
    }
    if ($id_token_max_age) {
        unless ( $iat + $id_token_max_age > time ) {
            $self->logger->error(
                "ID token too old (Max age: $id_token_max_age)");
            return 0;
        }
    }

    # Check nonce
    if ($use_nonce) {
        my $id_token_nonce = $id_token->{nonce};
        unless ($id_token_nonce) {
            $self->logger->error("Nonce was not returned by OP $op");
            return 0;
        }
        else {
            # Get nonce session
            unless ( $id_token_nonce eq $state_nonce ) {
                $self->logger->error(
"Nonce $id_token_nonce verification failed, expected $state_nonce"
                );
                return 0;
            }
        }
    }

    # Check acr
    my $acr = $id_token->{acr};
    if ($acr_values) {
        unless ($acr) {
            $self->logger->error("ACR was not returned by OP $op");
            return 0;
        }
        unless ( grep { $_ eq $acr } split( /[\s,]+/, $acr_values ) ) {
            $self->logger->error(
                "ACR $acr not listed in request ACR values ($acr_values)");
            return 0;
        }
    }

    # Check auth_time
    my $auth_time = $id_token->{auth_time};
    if ($max_age) {
        unless ($auth_time) {
            $self->logger->error("Auth time was not returned by OP $op");
            return 0;
        }
        if ( time > $auth_time + $max_age ) {
            $self->userLogger->error(
"Authentication time ($auth_time) is too old (Max age: $max_age)"
            );
            return 0;
        }
    }

    return 1;
}

# Returns the current OP and a valid Access token
sub getUserInfoParams {
    my ( $self, $req ) = @_;

    my $op = $req->data->{_oidcOPCurrent};

    if ($op) {

        # We are in the middle of an auth process,
        # access token has just been fetched already
        my $access_token = $req->data->{access_token};
        return ( $op, $access_token );
    }
    else {
        # Get OP and access token from existing session (refresh)
        return $self->getUserInfoParamsFromSession($req);
    }
}

sub getUserInfoParamsFromSession {
    my ( $self, $req ) = @_;
    my $op = $req->userData->{_oidc_OP};

    # Save current OP, we will need it for setSessionInfo & friends
    $req->data->{_oidcOPCurrent} = $op;

    if ($op) {
        my $access_token     = $req->userData->{_oidc_access_token};
        my $access_token_eol = $req->userData->{_oidc_access_token_eol};
        if ($access_token_eol) {
            return $self->refreshAccessTokenIfExpired( $req, $op );
        }
        else {
            # We don't know the TTL for this access token,
            # so we can only hope that it works
            return ( $op, $access_token );
        }
    }
    else {
        $self->logger->warn("No OP found in session");
        return ( $op, undef );
    }
}

sub refreshAccessTokenIfExpired {
    my ( $self, $req, $op, $session ) = @_;

    # Handle unauthenticated OIDC calls
    my $data = $session ? $session->data : $req->userData;

    my $access_token     = $data->{_oidc_access_token};
    my $access_token_eol = $data->{_oidc_access_token_eol};
    if ( time < $access_token_eol ) {

        # Access Token is still valid, return it
        return ( $op, $access_token );
    }
    else {
        # Refresh Access Token
        return ( $op, $self->refreshAccessToken( $req, $op, $session ) );
    }
}

sub refreshAccessToken {
    my ( $self, $req, $op, $session ) = @_;

    # Handle unauthenticated OIDC calls
    my $data          = $session ? $session->data : $req->userData;
    my $session_id    = $session ? $session->id   : $req->id;
    my $refresh_token = $data->{_oidc_refresh_token};

    if ($refresh_token) {

        my $content =
          $self->getAccessTokenFromTokenEndpoint( $req, $op, 'refresh_token',
            { refresh_token => $refresh_token } );

        if ($content) {
            my $token_response = $self->decodeTokenResponse($content);
            if ($token_response) {

                my $access_token  = $token_response->{access_token};
                my $expires_in    = $token_response->{expires_in};
                my $refresh_token = $token_response->{refresh_token};

                undef $expires_in unless looks_like_number($expires_in);

                $self->logger->debug("Access token: $access_token");
                $self->logger->debug( "Access token expires in: "
                      . ( $expires_in || "<unknown>" ) );
                $self->logger->debug(
                    "Refresh token: " . ( $refresh_token || "<none>" ) );

                my $updateSession;

                # Remember tokens
                $updateSession->{_oidc_access_token}  = $access_token;
                $updateSession->{_oidc_refresh_token} = $refresh_token
                  if $refresh_token;

                # If access token TTL is given save expiration date
                # (with security margin)
                if ($expires_in) {
                    $updateSession->{_oidc_access_token_eol} =
                      time + ( $expires_in * 0.9 );
                }

                $self->p->updateSession( $req, $updateSession, $session_id );

                return ($access_token);
            }
            else {
                $self->logger->warn("Could not decode Token Response for $op");
                return undef;
            }
        }
        else {
            $self->logger->warn("Could not fetch new Access Token for $op");
            return undef;
        }
    }
    else {
        $self->logger->warn("No Refresh Token was found for $op");
        return undef;
    }
}

# Get UserInfo response
# return String UserInfo response decoded content
sub getUserInfo {
    my ( $self, $op, $access_token ) = @_;

    my $userinfo_uri =
      $self->opMetadata->{$op}->{conf}->{userinfo_endpoint};

    unless ($userinfo_uri) {
        $self->logger->error("UserInfo URI not found in $op configuration");
        return 0;
    }

    $self->logger->debug(
        "Request UserInfo on $userinfo_uri with access token $access_token");

    my $response = $self->ua->get( $userinfo_uri,
        "Authorization" => "Bearer $access_token" );

    if ( $response->is_error ) {
        $self->logger->error( "Bad UserInfo response: " . $response->message );
        $self->logger->debug(
            "UserInfo response received: " . $response->as_string );
        return 0;
    }

    my $userinfo_content = $response->decoded_content;

    $self->logger->debug("UserInfo received: $userinfo_content");

    my $content_type = $response->header('Content-Type');
    if ( $content_type =~ /json/ ) {
        return $self->decodeUserInfo($userinfo_content);
    }
    elsif ( $content_type =~ /jwt/ ) {
        my $jwt = $self->decryptJwt($userinfo_content);
        return $self->decodeJWT( $jwt, $op );
    }
    else {
        $self->logger->error('Bad UserInfo Content-Type');
        $self->logger->debug( "UserInfo response received with"
              . " invalid Content-Type ($content_type)" );
        return 0;
    }
}

# Convert JSON to HashRef
# @return HashRef JSON decoded content
sub decodeJSON {
    my ( $self, $json ) = @_;
    my $json_hash;

    eval { $json_hash = from_json( $json, { allow_nonref => 1 } ); };
    return undef if ($@);

    # Every caller dereferences the result as a hash: refuse JSON arrays too
    unless ( ref($json_hash) eq 'HASH' ) {
        $self->logger->error( "Wanted a JSON object, got: "
              . ( ref($json_hash) ? 'an array' : $json_hash ) );
        return undef;
    }

    return $json_hash;
}

sub decodeTokenResponse {
    return decodeJSON(@_);
}

sub decodeUserInfo {
    return decodeJSON(@_);
}

# Create a new Authorization Code
# Authorization codes are not kept in the local cache: a code exchanged on
# another node would still be found in the cache of the node that issued it
# @param info hashref of session info
# @return new Lemonldap::NG::Common::Session object

sub newAuthorizationCode {
    my ( $self, $rp, $info ) = @_;

    return $self->getOpenIDConnectSession(
        undef,
        "authorization_code",
        ttl => $self->rpOptions->{$rp}
          ->{oidcRPMetaDataOptionsAuthorizationCodeExpiration}
          || $self->conf->{oidcServiceAuthorizationCodeExpiration},
        info    => $info,
        noCache => 1,
    );
}

# Get existing Authorization Code
# @param id
# @return new Lemonldap::NG::Common::Session object

sub getAuthorizationCode {
    my ( $self, $id ) = @_;

    return $self->getOpenIDConnectSession( $id, "authorization_code",
        noCache => 1 );
}

# Create a new Access Token
# @param req current request
# @param scope access token scope
# @param rp configuration key of the RP this token is being made for
# @param sessionInfo. Hashref of session info OR session ID for lazy fetching
# @param info hashref of access token session info (offline vs online)
# @return new Lemonldap::NG::Common::Session object

sub newAccessToken {
    my ( $self, $req, $rp, $scope, $sessionInfo, $info ) = @_;
    my $client_id = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};
    my $at_info   = {
        scope     => $scope,
        rp        => $rp,
        client_id => $client_id,
        iat       => time,
        nbf       => time,
        aud       => $self->getAudiences($rp),
        %{$info},
    };

    # Hook for plugins to add data to access token session
    $self->p->processHook( $req, 'oidcGenerateAccessTokenSession', $at_info, $rp );

    my $ttl =
         $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAccessTokenExpiration}
      || $self->conf->{oidcServiceAccessTokenExpiration};
    my $session = $self->getOpenIDConnectSession(
        undef, "access_token",
        ttl  => $ttl,
        info => $at_info,
    );

    if ($session) {
        if ( $self->_wantJWT($rp) ) {
            my $at_jwt =
              $self->makeJWT( $req, $session->id, $sessionInfo, $at_info,
                $ttl );
            $at_jwt &&= $self->encryptToken(
                $rp,
                $at_jwt,
                $self->rpOptions->{$rp}
                  ->{oidcRPMetaDataOptionsAccessTokenEncKeyMgtAlg},
                $self->rpOptions->{$rp}
                  ->{oidcRPMetaDataOptionsAccessTokenEncContentEncAlg},

                # Replicate jti in the JWE header (RFC 7519 section 5.3) so
                # that this access token can still be resolved by LLNG
                { jti => $session->id },
            );
            unless ($at_jwt) {

                # Don't keep an access token that was never issued
                $session->remove;
                return undef;
            }
            $at_info->{sha256_hash} = $self->createHash( $at_jwt, 256 );
            $self->updateToken( $session->id, $at_info );
            return $at_jwt;
        }
        else {
            my $user  = $sessionInfo->{ $self->conf->{whatToTrace} };
            my $act   = $self->_oidcAct($at_info);
            my $actor = $act ? $act->{sub} : undef;
            $self->auditLog(
                $req,
                code    => "ISSUER_OIDC_ACCESS_TOKEN",
                rp      => $rp,
                message => (
                        "Access Token for $user generated for $rp"
                      . ( $actor ? " on behalf of $actor" : '' )
                      . " with TTL $ttl"
                ),
                user => $user,
                ttl  => $ttl,
                ( $actor ? ( actor => $actor ) : () ),
            );
            return $session->id;
        }
    }
    else {
        return undef;
    }
}

sub _wantJWT {
    my ( $self, $rp ) = @_;
    return $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAccessTokenJWT};
}

sub makeJWT {
    my ( $self, $req, $id, $sessionInfo, $at_info, $ttl ) = @_;

    my $rp        = $at_info->{rp};
    my $exp       = $ttl + time;
    my $client_id = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};

    my $access_token_payload = {
        iss => $self->get_issuer($req),     # Issuer Identifier
        exp => $exp,                        # Expiration
        aud => $self->getAudiences($rp),    # Audience
        jti => $id,                         # Access Token session ID
        sid => $self->getSidFromSession( $rp, $sessionInfo ),    # Session id
    };
    $access_token_payload->{$_} = $at_info->{$_}
      foreach (qw(scope client_id iat));
    my $act = $self->_oidcAct($at_info);
    $access_token_payload->{act} = $act if $act;

    my $claims =
      $self->buildUserInfoResponseFromData( $req, $at_info->{scope}, $rp,
        $sessionInfo );

    my $sub = $access_token_payload->{sub} = delete $claims->{sub};
    my %extra_attr;

    # Release claims, or only sub
    if ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAccessTokenClaims} ) {
        foreach ( keys %$claims ) {

            # "act" is reserved by RFC 8693: in an access token, it must never
            # come from a user attribute
            next if $_ eq 'act';
            unless ( $access_token_payload->{$_} ) {
                $extra_attr{$_} = $access_token_payload->{$_} = $claims->{$_};
            }
        }
    }

    my $extra_headers = { typ => "at+JWT" };

    # Call hook to let the user modify payload
    my $h = $self->p->processHook( $req, 'oidcGenerateAccessToken',
        $access_token_payload, $rp, $extra_headers );
    return undef if ( $h != PE_OK );

    # Get signature algorithm
    my $alg = $self->getSignAlg($rp);

    my $jwt =
      $self->createJWT( $access_token_payload, $alg, $rp, $extra_headers );
    return undef unless $jwt;

    my $attr_str = (
        %extra_attr
        ? ( " with attributes " . join( ',', sort( keys %extra_attr ) ) )
        : ''
    );

    my $user  = $sessionInfo->{ $self->conf->{whatToTrace} };
    my $actor = $act ? $act->{sub} : undef;
    $self->auditLog(
        $req,
        code    => "ISSUER_OIDC_ACCESS_TOKEN",
        rp      => $rp,
        message => (
                "Access Token for $user generated for $rp as $sub"
              . ( $actor ? " on behalf of $actor" : '' )
              . " with TTL $ttl$attr_str"
        ),
        user       => $user,
        ttl        => $ttl,
        oidc_sub   => $sub,
        attributes => \%extra_attr,
        ( $actor ? ( actor => $actor ) : () ),
    );
    return $jwt;
}

# Get an session from the supplied Access Token
# @param id
# @return new Lemonldap::NG::Common::Session object
sub getAccessToken {
    my ( $self, $access_token ) = @_;

    my $id = getAccessTokenSessionId($access_token);
    return unless $id;

    my $session = $self->getOpenIDConnectSession( $id, "access_token" );
    return undef unless $session;

    my $stored_hash = $session->{data}->{sha256_hash};
    if ($stored_hash) {
        my $incoming_hash = $self->createHash( $access_token, 256 );
        if ( $stored_hash eq $incoming_hash ) {
            return $session;
        }
        else {
            $self->logger->error(
                    "Incoming Access token hash $incoming_hash "
                  . "does not match stored hash $stored_hash. "
                  . "The access token might have been tampered with." );
            return undef;
        }
    }
    else {
        return $session;
    }
}

# Create a new Refresh Token
# @param info hashref of session info
# @return new Lemonldap::NG::Common::Session object

sub newRefreshToken {
    my ( $self, $rp, $info, $offline ) = @_;
    my $ttl =
      $offline
      ? (
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsOfflineSessionExpiration}
          || $self->conf->{oidcServiceOfflineSessionExpiration} )
      : $self->conf->{timeout};
    $info->{_oidcRtUpdate} = time;

    return $self->getOpenIDConnectSession(
        undef, "refresh_token",
        ttl  => $ttl,
        info => $info
    );
}

# Get existing Refresh Token
# @param id
# @return new Lemonldap::NG::Common::Session object

sub getRefreshToken {
    my ( $self, $id, $raw ) = @_;

    return $self->getOpenIDConnectSession(
        $id, "refresh_token",
        noCache => 1,
        ( $raw ? ( hashStore => 0 ) : () )
    );
}

sub updateRefreshToken {
    my ( $self, $id, $infos ) = @_;
    $infos->{_oidcRtUpdate} = time;
    return $self->updateToken( $id, $infos );
}

sub updateToken {
    my ( $self, $id, $infos ) = @_;

    my $oidcSession = Lemonldap::NG::Common::Session->new( {
            $self->_storeOpts(),
            cacheModule        => $self->conf->{localSessionStorage},
            cacheModuleOptions => $self->conf->{localSessionStorageOptions},
            hashStore          => $self->conf->{hashedSessionStore},
            id                 => $id,
            info               => $infos,
        }
    );

    if ( $oidcSession->error ) {
        $self->userLogger->warn("OpenIDConnect session $id not found");
        return undef;
    }

    return $oidcSession;
}

# Try to recover the OpenID Connect session corresponding to id and return session
# If id is set to undef, return a new session
# @return Lemonldap::NG::Common::Session object
sub getOpenIDConnectSession {
    my $self = shift;
    my $id   = shift;
    my $type = shift;

    my $type_log = $type || "session";

    # Check old method signature ($id, $type, $ttl, $info)
    my %opts =
        ( ( $_[0] and $_[0] =~ /^\d+$/ ) or ( $_[1] and ref $_[1] ) )
      ? ( ttl => $_[0], info => $_[1] )
      : (@_);

    $opts{ttl} ||= $self->conf->{timeout};

    my $oidcSession = Lemonldap::NG::Common::Session->new( {
            $self->_storeOpts(),
            (
                $opts{noCache} ? ()
                : (
                    cacheModule        => $self->conf->{localSessionStorage},
                    cacheModuleOptions =>
                      $self->conf->{localSessionStorageOptions}
                )
            ),
            hashStore => $opts{hashStore} // $self->conf->{hashedSessionStore},
            id        => $id,
            kind      => $self->sessionKind,
            (
                $opts{info}
                ? (
                    info => {
                        _type  => $type,
                        _utime => time + $opts{ttl} - $self->conf->{timeout},
                        %{ $opts{info} }
                    }
                  )
                : ()
            ),
        }
    );

    if ( $oidcSession->error ) {
        if ($id) {
            $self->userLogger->warn("OpenIDConnect $type_log $id not found");
        }
        else {
            $self->logger->error(
                "Unable to create new OpenIDConnect $type_log");
            $self->logger->error( $oidcSession->error );
        }
        return undef;
    }

    if ( $id and $type ) {
        my $storedType = $oidcSession->{data}->{_type};

        # Only check if a type is set in DB, for backward compatibility
        if ( $storedType and $type ne $storedType ) {
            $self->logger->error( "Wrong OpenID session type: "
                  . $oidcSession->{data}->{_type}
                  . ". Expected: "
                  . $type );
            return undef;
        }

        # Make sure the token is still valid, we already compensated for
        # different TTLs when storing _utime
        if (
            time > ( $oidcSession->{data}->{_utime} + $self->conf->{timeout} ) )
        {
            $self->logger->notice("OpenIDConnect $type_log $id has expired");
            return undef;
        }
    }

    # Make sure the token is still valid, we already compensated for
    # different TTLs when storing _utime
    if ( time > ( $oidcSession->{data}->{_utime} + $self->conf->{timeout} ) ) {
        $self->logger->notice("OpenIDConnect $type_log $id has expired");
        return undef;
    }

    return $oidcSession;
}

sub getSignAlg {
    my ( $self, $rp ) = @_;
    my $alg =
      $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAccessTokenSignAlg};
    if ( !$alg ) {
        my $default_signing_key_type =
          $self->_getKeyType( $self->get_public_key("default-oidc-sig") );
        $alg = ( $default_signing_key_type eq 'EC' ? 'ES256' : 'RS256' );
    }
    $self->logger->debug("Access Token signature algorithm: $alg");
    return $alg;
}

# Store information in state database and return
# corresponding session_id
# @return State Session ID
sub storeState {
    my ( $self, $req, @data ) = @_;

    # check if there are data to store
    my $infos;
    foreach (@data) {
        $infos->{state}->{$_}        = $req->{$_}       if $req->{$_};
        $infos->{state}->{"data_$_"} = $req->data->{$_} if $req->data->{$_};
    }
    return unless ($infos);

    # Session type
    $infos->{_type} = "state";

    # Bind the state to the browser that started the login (login CSRF,
    # #3877): a random value is kept in the pdata cookie and its hash is
    # stored with the state
    $req->pdata->{_oidcStateBind} ||= $self->generateNonce;
    $infos->{_bind} = sha256_base64( $req->pdata->{_oidcStateBind} );

    # Create state session and store infos
    return $self->state_ott->createToken($infos);
}

# Extract state information into $req
sub extractState {
    my ( $self, $req, $state ) = @_;

    return 0 unless $state;

    # Open state session
    my $stateSession = $self->state_ott->getToken($state);

    return 0 unless $stateSession;
    return 0 unless $stateSession->{_type} eq "state";
    return 0 unless $stateSession->{state};

    # Check that the state was created for this browser (#3877)
    my $bind = $req->pdata->{_oidcStateBind};
    unless ($bind
        and $stateSession->{_bind}
        and $stateSession->{_bind} eq sha256_base64($bind) )
    {
        $self->userLogger->error(
            "OIDC state $state was not issued to this browser");
        return 0;
    }

    # Push values in $self
    foreach ( keys %{ $stateSession->{state} } ) {
        my $tmp = $stateSession->{state}->{$_};
        if (s/^data_//) {
            $req->data->{$_} = $tmp;
        }
        elsif ( $req->can($_) ) {
            $req->$_($tmp);
        }
        else {
            $self->logger->warn("Unknown request property $_, skipping");
        }
    }

    return 1;
}

# Check signature of a JWT
# @return boolean 1 if signature is verified, 0 else
sub decodeJWT {
    my ( $self, $jwt, $op, $rp ) = @_;

    $self->logger->debug("Verification of JWT signature: $jwt");

    # Extract JWT parts
    my $jwt_header  = getJWTHeader($jwt);
    my $signed_data = getJWTSignedData($jwt);
    my $signature   = getJWTSignature($jwt);

    # A JWT header must be a JSON object
    return unless ref($jwt_header) eq 'HASH';

    # Get signature algorithm
    my $alg = $jwt_header->{alg};

    $self->logger->debug("JWT signature algorithm: $alg");

    if ( $alg eq "none" ) {

        # If none alg, signature should be empty
        if ($signature) {
            $self->logger->debug( "Signature "
                  . $signature
                  . " is present but algorithm is 'none'" );
            return;
        }
        $self->logger->debug(
            "JWT algorithm is 'none', signature cannot be verified");
        return;
    }

    my $jwks;
    if ($op) {

        # Always refresh JWKS if timeout has elapsed
        $self->refreshJWKSdataForOp($op);

        my $kid = $jwt_header->{kid};

        # If the JWT is signed by an unknown kid, force a refresh
        if (
            $kid
            and !$self->_kid_found_in_jwks(
                $kid, $self->opMetadata->{$op}->{jwks}
            )
          )
        {
            $self->logger->debug(
                "Key ID $kid not found in current JWKS, forcing JWKS refresh");
            $self->refreshJWKSdataForOp( $op, 1 );
        }

        $jwks = $self->opMetadata->{$op}->{jwks};
    }
    else {
        $jwks = $self->rpSigKey->{$rp};
    }

    unless ( $alg =~ /^HS/ ) {
        unless ($jwks) {
            $self->logger->error(
                "Cannot verify $alg signature: no JWKS data found");
            return;
        }
        unless ( $jwks->{keys}
            and ref( $jwks->{keys} ) eq 'ARRAY'
            and @{ $jwks->{keys} } )
        {
            $self->logger->error('Malformed JWKS, I need {"keys":[..keys..]}');
            return;
        }
    }

    # Choosing keys
    #  - if algorithm is HS{digits}, the key is the ClientSecret
    #  - if JWS has a "kid" field in its header, use it (then replace the
    #    "key" arg of Crypt::JWT by "kid_keys" and give the whole JWKS)
    #  - else we try the first available key of jwks document
    my @keyArgs;
    if ( $alg =~ /^HS/ ) {
        $self->logger->debug("Alg is $alg, using secret as key");
        @keyArgs = ( [
                key => $op
                ? $self->opOptions->{$op}->{oidcOPMetaDataOptionsClientSecret}
                : $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientSecret}
            ]
        );
    }
    elsif ( $jwt_header->{kid} ) {
        $self->logger->debug(
            "'kid' found in JWT header, using the whole JWKS doc as 'kid_keys'"
        );
        @keyArgs = ( [ kid_keys => $jwks ] );
    }
    else {
        $self->logger->debug(
"No 'kid' found in JWT header, will try all keys found in JWKS doc ("
              . @{ $jwks->{keys} }
              . ' key(s))' );
        @keyArgs = map { [ key => $_ ] } @{ $jwks->{keys} };
    }

    my $error = [];
    my $content;
    foreach my $keyArg (@keyArgs) {

        # JSON decoding is done here because #2748
        $content = eval {
            JSON::from_json(
                decode_jwt( token => $jwt, @$keyArg, decode_payload => 0 ) );
        };
        if ($@) {
            $error = [ "Unable to verify JWT: $@", "Jwt was: $jwt" ];
        }
        else {
            $error = [];
            last;
        }
    }
    if (@$error) {
        $self->logger->error($_) foreach @$error;
        return;
    }

    # The payload must be a JSON object: callers dereference it as a hash
    return unless ref($content) eq 'HASH';

    return wantarray ? ( $content, $alg ) : $content;
}

sub _kid_found_in_jwks {
    my ( $self, $kid, $jwks ) = @_;

    return 0 if !$kid;

    my @keys = $jwks ? @{ $jwks->{keys} // [] } : ();

    my @found = grep { $_->{kid} and $_->{kid} eq $kid } @keys;

    return @found > 0;
}

### HERE

# Check value hash
# @param value Value
# @param hash Hash
# @param id_token ID Token
# @return boolean 1 if hash is verified, 0 else
sub verifyHash {
    my ( $self, $value, $hash, $id_token ) = @_;

    $self->logger->debug("Verification of value $value with hash $hash");

    my $jwt_header = getJWTHeader($id_token);

    # A JWT header must be a JSON object
    return 0 unless ref($jwt_header) eq 'HASH';

    # Get signature algorithm
    my $alg = $jwt_header->{alg};

    $self->logger->debug("ID Token signature algorithm: $alg");

    if ( $alg eq "none" ) {

        # Not supported
        $self->logger->debug("Cannot check hash without signature algorithm");
        return 0;
    }

    if ( $alg =~ /(?:\w{2})(\d{3})/ ) {

        # Hash Level
        my $hash_level = $1;

        $self->logger->debug("Use SHA $hash_level to check hash");

        my $cHash = $self->createHash( $value, $hash_level );

        # Compare values
        unless ( $cHash eq $hash ) {
            $self->logger->debug("Hash $hash not equal to hash $cHash");
            return 0;
        }
        return 1;
    }

    # Other algorithms not managed
    $self->logger->debug("Algorithm $alg not known");

    return 0;
}

# Create Hash
# @param value Value to hash
# @param hash_level SHA Hash level
# @return String hash
sub createHash {
    my ( $self, $value, $hash_level ) = @_;

    $self->logger->debug("Use SHA $hash_level to hash $value");

    return Lemonldap::NG::Common::JWT::hashToken( $value, $hash_level );
}

# Send an authorization error to the RP
# RFC 6749 section 4.1.2.1: the error is returned to the client's redirection
# endpoint, using the same response mode as a successful response
# @param redirect_url redirection endpoint
# @param error OAuth error code
# @param error_description optional description
# @param error_uri optional URI
# @param state optional state
# @param flow authorization code, implicit or hybrid flow (used to compute the
# default response mode when response_mode is not given)
# @param response_mode query, fragment or form_post (optional)
sub returnRedirectError {
    my (
        $self,              $req,       $redirect_url, $error,
        $error_description, $error_uri, $state,        $flow,
        $response_mode,     $portal_error
    ) = @_;

    my $user = $req->sessionInfo->{ $self->conf->{whatToTrace} };

    my $reason = $error_description ? ": $error_description" : "";
    $self->auditLog(
        $req,
        code    => "ISSUER_OIDC_LOGIN_FAILED",
        message =>
          ( "OIDC login failed" . ( $user ? " for $user" : '' ) . $reason ),
        ( $error_description ? ( reason => $error_description ) : () ),
        oauth_error  => $error,
        portal_error =>
          portalConsts->{ defined $portal_error ? $portal_error : PE_REDIRECT },
        (
            $user
            ? ( user => $user )
            : ()
        ),
    );

    # Use the same rendering as a successful response: sendOidcResponse()
    # honours response_mode, falls back to the default mode of the flow, and
    # adds the RFC 9207 "iss" parameter. An unknown response_type is answered
    # as an authorization code request, so that the error is sent in the query
    # string
    return $self->sendOidcResponse(
        $req,
        $flow || 'authorizationcode',
        $response_mode,
        $redirect_url,
        {
            error => $error,
            (
                defined $error_description
                ? ( error_description => $error_description )
                : ()
            ),
            ( defined $error_uri ? ( error_uri => $error_uri ) : () ),
            ( defined $state     ? ( state     => $state )     : () )
        }
    );
}

#sub returnJSONStatus {
#my ( $self, $req, $content, $status_code ) = @_;
# replace this call by $self->p->sendJSONresponse($req,$content,code=>$status_code)

#sub returnJSONError {
#my ( $self, $error ) = @_;
#replace this by $self->p->sendError($req, $error,400);
sub sendOIDCError {
    my ( $self, $req, $err, $code, $description ) = @_;
    $code ||= 500;

    return $self->sendJSONresponse(
        $req,
        {
            error => $err,
            ( $description ? ( error_description => $description ) : () ),
        },

        code => $code
    );
}

# RFC 6749 section 3.1: request parameters MUST NOT be included more than
# once. Plack merges duplicated parameters (the last value wins), so the
# underlying Hash::MultiValue has to be checked.
# Some parameters may be repeated: "resource" (RFC 8707 section 2) and
# "audience" (RFC 8693 section 2.1).
# @param allowed names of parameters that may be repeated
# @return true if a parameter is given more than once
sub hasDuplicatedParameters {
    my ( $self, $req, @allowed ) = @_;
    my %allowed = map { $_ => 1 } @allowed;

    # Query string and body are checked separately: the portal posts OIDC
    # parameters as hidden fields on the same URL, so the same parameter is
    # legitimately present in both
    foreach my $params ( $req->query_parameters, $req->body_parameters ) {
        next unless ( blessed($params) and $params->can('get_all') );

        # keys() returns a repeated parameter as many times as it is present.
        # Don't call get_all() here: it reads all the parameters each time
        my %seen;
        foreach my $name ( $params->keys ) {
            next if $allowed{$name};
            return 1 if $seen{$name}++;
        }
    }
    return 0;
}

#sub returnJSON {
#my ( $self, $content ) = @_;
#replace this call by $self->p->sendJSONresponse($req,$content)

# Return Bearer error (RFC 6750 section 3)
# @param error_code Error code (optional: without it, a bare challenge is sent)
# @param error_message Error message
# @param status HTTP status code (default: 401)
# @return GI response
sub returnBearerError {
    my ( $self, $req, $error_code, $error_message, $status ) = @_;

    # RFC 6750 section 3: the challenge must use the Bearer scheme and
    # error/error_description must be quoted-strings (RFC 7235)
    my $challenge = 'Bearer';
    if ($error_code) {
        $error_code =~ s/[^\w.\-]/_/g;
        $challenge .= qq{ error="$error_code"};
        if ( defined $error_message and length $error_message ) {
            $error_message =~ s/["\\\x00-\x1f\x7f]/ /g;
            $challenge .= qq{, error_description="$error_message"};
        }
    }

    my $res = $self->p->sendBinaryResponse(
        $req, '',
        code    => $status || 401,
        headers => [ 'WWW-Authenticate' => $challenge ]
    );

    $self->p->setCorsHeaderFromConfig($res);

    return $res;
}

# Send the response of a failed client authentication
# @param error optional hashref { error => ..., description => ... } when the
# request is malformed rather than a client authentication failure
# (RFC 6749 section 5.2)
sub invalidClientResponse {
    my ( $self, $req, $error ) = @_;

    if ( $error and $error->{error} ) {
        return $self->sendOIDCError( $req, $error->{error}, 400,
            $error->{description} );
    }

    # RFC 6749 section 5.2: 401 with a WWW-Authenticate challenge matching the
    # authentication scheme is only required when the client tried to
    # authenticate with the "Authorization" header field
    my $authorization = $req->authorization || '';
    if ( my ($method) = $authorization =~ /^(\w+)/ ) {

        # RFC 7617 section 2: "realm" is mandatory in a Basic challenge
        my $challenge =
          $method =~ /^Basic$/i ? 'Basic realm="LemonLDAP::NG"' : $method;
        $req->respHeaders( [ 'WWW-Authenticate' => $challenge ] );
        return $self->sendOIDCError( $req, 'invalid_client', 401 );
    }

    # No Authorization header, or an unusable one
    return $self->sendOIDCError( $req, 'invalid_client', 400 );
}

# Authenticate the client on an OAuth2 endpoint
# @return array (rp, method, error): rp is undef when the client could not be
# authenticated, error being set when the request is malformed. In scalar
# context, rp only
sub checkEndPointAuthenticationCredentials {
    my ( $self, $req ) = @_;

    # Check authentication
    my ( $client_id, $client_secret, $method, $error ) =
      $self->getEndPointAuthenticationCredentials($req);

    $self->logger->debug(
        'Authentication method: ' . ( $method || 'undefined' ) );

    unless ($client_id) {

        # A malformed request is already logged by
        # getEndPointAuthenticationCredentials
        $self->logger->error(
"No authentication provided to get token, or authentication type not supported"
        ) unless $error;

        # In scalar context, only rp is returned: the error hashref must not be
        # mistaken for an authenticated client
        return wantarray ? ( undef, undef, $error ) : undef;
    }

    # Verify that client_id is registered in configuration
    my $rp = $self->getRP($client_id);

    unless ($rp) {
        $self->userLogger->error(
            "No registered Relying Party found with client_id $client_id");
        return undef;
    }
    else {
        $self->logger->debug("Client id $client_id match Relying Party $rp");
    }

    # Check client_secret
    if ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsPublic} ) {

        # A public client is only authenticated by the client secret
        # registered for it: else endpoints must not consider it as such. A
        # wrong secret is rejected, but a secret given to a public client
        # without registered secret is ignored, as before. JWS methods
        # (client_secret_jwt, private_key_jwt) are kept: their signature was
        # already verified by getEndPointAuthenticationCredentials
        if ( $method =~ /^client_secret_(?:basic|post)$/ ) {
            my $secret =
              $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientSecret}
              // '';
            if ( !length $secret ) {
                $self->logger->debug( "Relying Party $rp is public without"
                      . " client secret, given secret is ignored" )
                  if length( $client_secret // '' );
                $method = 'none';
            }
            elsif ( !length( $client_secret // '' ) ) {
                $self->logger->debug(
                    "Relying Party $rp is public, no client secret given");
                $method = 'none';
            }
            elsif ( $client_secret ne $secret ) {
                $self->logger->error( "Wrong credentials for $rp"
                      . ( $rp ne $client_id ? " ($client_id)" : '' ) );
                return undef;
            }
        }
    }
    else {
        if ( $method eq "none" ) {
            $self->logger->error(
                "Relying Party $rp is confidential but no known method was used"
                  . " to authenticate on token endpoint" );
            return undef;
        }
        if ( $method =~ /^client_secret_(?:basic|post)$/ ) {
            unless ($client_secret) {
                $self->logger->error(
"Relying Party $rp is confidential but no client secret was provided to authenticate on token endpoint"
                );
                return undef;
            }
            unless ( $client_secret eq
                $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientSecret} )
            {
                $self->logger->error( "Wrong credentials for $rp"
                      . ( $rp ne $client_id ? " ($client_id)" : '' ) );
                return undef;
            }
        }

        if ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAuthMethod} ) {
            unless ( $method eq
                $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAuthMethod} )
            {
                $self->logger->error("Wrong authentication method for $rp");
                return undef;
            }
        }
    }
    $self->p->HANDLER->set_user( $req,
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID} );
    return wantarray ? ( $rp, $method ) : $rp;
}

# Get Client ID and Client Secret
# @return array (client_id, client_secret, method, error), error being set
# when the request is malformed (several authentication methods used)
sub getEndPointAuthenticationCredentials {
    my ( $self, $req ) = @_;
    my ( $client_id, $client_secret, $scheme, $error );

    my $authorization = $req->authorization;
    if ( $authorization and $authorization =~ m#^Basic ([[:alnum:]+/=]+)#i ) {
        $scheme = 'client_secret_basic';
        $self->logger->debug("Method client_secret_basic used");
        eval {
            ( $client_id, $client_secret ) =
              split( ':', decode_base64($1), 2 );
        };
        $self->logger->error("Bad authentication header: $@") if ($@);

        # Unescape clientId and clientSecret to be compliant with RFC 6749
        # https://datatracker.ietf.org/doc/html/rfc6749
        $client_id     = uri_unescape($client_id);
        $client_secret = uri_unescape($client_secret);

        # Using multiple methods is an error
        if (
            ( $req->param('client_id') and $req->param('client_secret') )
            or (    $req->param('client_assertion')
                and $req->param('client_assertion_type') )
          )
        {
            $self->logger->error("Multiple client authentication methods used");

            # RFC 6749 section 5.2: this is a malformed request, not a client
            # authentication failure: the error is returned to the caller
            $error = {
                error       => 'invalid_request',
                description => 'Multiple client authentication methods used',
            };
            ( $client_id, $client_secret ) = ( undef, undef );
        }
    }

    # JWS authentication
    elsif ( my $atype = $req->param('client_assertion_type')
        and my $jws = $req->param('client_assertion')
        and my $_clientId = $req->param('client_id') )
    {
        # Type must be 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer'
        if (
            $atype eq 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer' )
        {
            # JWS token must contain iss, sub and iss must be equal to usb
            my $payload = getJWTPayload($jws);
            if (    $payload
                and ( ref($payload) eq 'HASH' )
                and $payload->{iss}
                and $payload->{sub}
                and $payload->{iss} eq $payload->{sub}
                and $payload->{iss} eq $_clientId )
            {
                # client_id must match to a known relying party
                my $rp = $self->getRP($_clientId);
                if ($rp) {

                    # RP must have a signature key registered
                    # (key may be the secret for HS* alg)
                    if (   $self->rpSigKey->{$rp}
                        or $self->rpOptions->{$rp}
                        ->{oidcRPMetaDataOptionsClientSecret} )
                    {

                        # Signature must be valid
                        my ( $jwt, $alg ) =
                          $self->decodeJWT( $jws, undef, $rp );
                        if ($jwt) {

                            $scheme =
                              $alg =~ /^HS/i
                              ? 'client_secret_jwt'
                              : 'private_key_jwt';

                            # Claims must be valid: audience, time, replay
                            if (
                                $self->_checkClientAssertionClaims(
                                    $req, $rp, $_clientId, $jwt
                                )
                              )
                            {
                                $self->logger->debug("JWS is valid");

                                # Then export the client_id !
                                $client_id = $_clientId;
                            }
                        }
                        else {
                            $self->logger->error('Bad JWS signature');
                        }
                    }
                    else {
                        $self->logger->error("No signature key found for $rp");
                    }
                }
                else {
                    $self->logger->error(
                        "Unable to find any RP with client_id=$_clientId");
                }
            }
            else {
                # Do not log the assertion: it is a client credential
                $self->logger->error( "Bad JWS payload for client_id"
                      . " $_clientId: unreadable, or iss/sub not client_id" );
            }
        }
        else {
            $self->logger->error("Unsuported client_assertion_type $atype");
        }
    }
    elsif ( $req->param('client_id')
        and $req->body_parameters->{client_secret} )
    {
        $scheme = 'client_secret_post';
        $self->logger->debug("Method client_secret_post used");
        $client_id     = $req->param('client_id');
        $client_secret = $req->param('client_secret');
    }
    elsif ( $req->param('client_id') ) {
        $scheme = 'none';
        $self->logger->debug("Method none used");
        $client_id = $req->param('client_id');
    }

    return ( $client_id, $client_secret, $scheme, $error );
}

# RFC 8693 delegation chain ("act" claim) stored in the session data of a
# token issued by a token exchange
# @param data session data
# @return hashref, undef if missing or malformed
sub _oidcAct {
    my ( $self, $data ) = @_;
    my $act = $data->{_oidc_act};
    return ref($act) eq 'HASH' ? $act : undef;
}

# Check the claims of a client assertion (client_secret_jwt, private_key_jwt)
# whose signature was already verified (RFC 7523 section 3, OIDC Core
# section 9)
# @param req current request
# @param rp configuration key of the RP
# @param client_id client_id of the RP
# @param jwt decoded assertion payload
# @return boolean
sub _checkClientAssertionClaims {
    my ( $self, $req, $rp, $client_id, $jwt ) = @_;
    my $now = time;

    # The audience must identify this server
    my @aud =
      grep { defined $_ and !ref $_ and length $_ }
      ( ref $jwt->{aud} eq 'ARRAY' ? @{ $jwt->{aud} } : $jwt->{aud} );
    unless (@aud) {
        $self->logger->error("Client assertion of $client_id: missing aud");
        return 0;
    }
    my $accepted = $self->_clientAssertionAudiences($req);
    unless ( grep { ( my $u = $_ ) =~ s#/+$##; $accepted->{$u} } @aud ) {

        # aud values come from the client: sanitize them before logging
        my @logAud = map {
            my $u = s/[^\x20-\x7e]/?/gr;
            length($u) > 256 ? substr( $u, 0, 256 ) . '...' : $u
        } @aud;
        $self->logger->error( "Client assertion of $client_id: aud ("
              . join( ', ', @logAud )
              . ") does not identify this server" );
        return 0;
    }

    # The assertion must be time-valid
    unless ( looks_like_number( $jwt->{exp} ) ) {
        $self->logger->error("Client assertion of $client_id: missing exp");
        return 0;
    }
    unless ( $now < $jwt->{exp} ) {
        $self->logger->error("Client assertion of $client_id: JWS expired");
        return 0;
    }
    if ( $jwt->{exp} > $now + CLIENT_ASSERTION_MAX_LIFETIME ) {
        $self->logger->error( "Client assertion of $client_id: exp too far"
              . " in the future (more than "
              . CLIENT_ASSERTION_MAX_LIFETIME
              . " seconds)" );
        return 0;
    }
    if ( defined $jwt->{nbf} ) {
        unless ( looks_like_number( $jwt->{nbf} )
            and $jwt->{nbf} <= $now + CLIENT_ASSERTION_NBF_LEEWAY )
        {
            $self->logger->error(
                "Client assertion of $client_id: not yet valid (nbf)");
            return 0;
        }
    }

    # The assertion must not be replayed. jti is required by OIDC Core but
    # not by RFC 7523: keep accepting assertions without it
    if ( defined $jwt->{jti} and length $jwt->{jti} ) {
        if ( ref $jwt->{jti} ) {
            $self->logger->error("Client assertion of $client_id: bad jti");
            return 0;
        }
        return $self->_registerClientAssertionJti( $rp, $client_id,
            $jwt->{jti}, $jwt->{exp} );
    }
    $self->logger->warn( "Client assertion of $client_id has no jti,"
          . " its replay cannot be detected" );
    return 1;
}

# Audiences accepted in client assertions: the issuer identifier of this OP
# and the URLs of the endpoints that authenticate clients (token,
# introspection, revocation), built as in the discovery metadata (see
# Lemonldap::NG::Common::OpenIDConnect::Metadata::metadataDoc). The same URLs
# built from the portal URL are accepted too, for RPs configured without the
# discovery metadata. The request host is never used. Trailing slashes are
# removed
# @param req current request
# @return hashref of accepted audiences
sub _clientAssertionAudiences {
    my ( $self, $req ) = @_;
    my $issuer =
        $self->can('get_issuer')
      ? $self->get_issuer($req)
      : ( $self->conf->{oidcServiceMetaDataIssuer} || $req->portal );
    my $path = ( $self->can('path') and $self->path ) ? $self->path : 'oauth2';
    my %aud;
    foreach my $base ( grep { defined $_ and length $_ } $issuer, $req->portal )
    {
        $aud{$base} = 1;
        my $baseUrl = $base . ( $base =~ m#/$# ? '' : '/' ) . "$path/";
        foreach (
            qw(oidcServiceMetaDataTokenURI oidcServiceMetaDataIntrospectionURI
            oidcServiceMetaDataRevokeURI)
          )
        {
            $aud{ $baseUrl . $self->conf->{$_} } = 1 if $self->conf->{$_};
        }
    }
    return { map { ( my $u = $_ ) =~ s#/+$##; ( $u => 1 ) } keys %aud };
}

# Record the jti of a client assertion until its expiration, and refuse it if
# it was already recorded. Assertions are stored in the OIDC session storage,
# with authorization codes and tokens, which must already be shared between
# all the portal nodes. The record is kept until exp, which is at most
# CLIENT_ASSERTION_MAX_LIFETIME seconds ahead (see _checkClientAssertionClaims)
# @param rp configuration key of the RP
# @param client_id client_id of the RP
# @param jti jti claim of the assertion
# @param exp exp claim of the assertion
# @return boolean, false if the jti was already used or can't be recorded
sub _registerClientAssertionJti {
    my ( $self, $rp, $client_id, $jti, $exp ) = @_;
    my $type = 'client_assertion_jti';

    # Session backends require hexadecimal IDs
    my $id   = Digest::SHA::sha256_hex( join( "\0", $type, $client_id, $jti ) );
    my %opts = (
        $self->_storeOpts(),
        hashStore => $self->conf->{hashedSessionStore},
        kind      => $self->sessionKind,
    );

    # Known limitation: two concurrent requests with the same jti can both
    # pass this check before one of them records it. Apache::Session backends
    # don't all provide an atomic check-and-set; this small window is
    # accepted
    my $previous = Lemonldap::NG::Common::Session->new( { %opts, id => $id } );
    if (    !$previous->error
        and ( $previous->data->{_type} // '' ) eq $type
        and $previous->data->{_utime} + $self->conf->{timeout} >= time )
    {
        $self->logger->error(
            "Client assertion of $client_id: jti already used (replay)");
        return 0;
    }

    my $session = Lemonldap::NG::Common::Session->new( {
            %opts,
            id    => $id,
            force => 1,
            info  => {
                _type     => $type,
                _utime    => $exp - $self->conf->{timeout},
                rp        => $rp,
                client_id => $client_id,
            },
        }
    );

    # Fail closed: if the jti can't be recorded, its replay couldn't be
    # detected, so the client authentication is deliberately refused
    if ( $session->error ) {
        $self->logger->error(
            "Unable to record the jti of the client assertion of $client_id: "
              . $session->error );
        return 0;
    }
    return 1;
}

# Get Access Token
# @return ( access_token, method, error ) in list context, access_token in
# scalar context. When the request is malformed (RFC 6750 section 2: the token
# must not be transmitted with more than one method), no access token is
# returned and "error" contains a hashref { error => ..., description => ... }
# to answer with
sub getEndPointAccessToken {
    my ( $self, $req ) = @_;
    my ( $access_token, $method );

    my $authorization = $req->authorization;
    if ( $authorization and $authorization =~ /^Bearer ([\w\-\.]+)/i ) {
        $self->logger->debug("Bearer access token");
        $access_token = $1;
        $method       = 'header';
    }

    if ( my $param_token = $req->param('access_token') ) {

        # RFC 6750 section 2: the client MUST NOT use more than one method to
        # transmit the access token in each request; section 3.1 answers this
        # case with "invalid_request"
        if ($method) {
            $self->userLogger->error(
                    "Access token sent both in the Authorization header "
                  . "and in a request parameter" );

            # The error is returned to the caller so that it can answer the
            # request, whatever the endpoint (see returnBearerError)
            my $error = {
                error       => 'invalid_request',
                description => 'Access token sent with more than one method',
            };

            # In scalar context, only the access token is returned
            return wantarray ? ( undef, undef, $error ) : undef;
        }
        $self->logger->debug("GET/POST access token");
        $access_token = $param_token;
        $method       = 'param';
    }

    return wantarray ? ( $access_token, $method, undef ) : $access_token;
}

# DEPRECATED, remove in 3.0, use getAttributeListFromScopeValue instead
sub getAttributesListFromClaim {
    my ( $self, $rp, $scope_value ) = @_;
    return $self->getAttributesListFromScopeValue( $rp, $scope_value );
}

# Return list of attributes authorized for a claim
# @param rp RP name
# @param claim Claim
# @return arrayref attributes list
sub getAttributesListFromScopeValue {
    my ( $self, $rp, $scope_value ) = @_;
    return $self->rpScopes->{$rp}->{$scope_value};
}

# Return granted scopes for this request
# @param req current request
# @param req selected RP
# @param scope requested scope
sub getScope {
    my ( $self, $req, $rp, $scope ) = @_;

    my @scope_values = split( /\s+/, $scope );

    # Clean up unknown scopes
    if ( $self->conf->{oidcServiceAllowOnlyDeclaredScopes} ) {
        my @known_scopes = (
            keys( %{ $self->rpScopeRules->{$rp} || {} } ),
            keys( %{ $self->rpScopes->{$rp}     || {} } ),
            'openid', 'offline_access',
        );
        my @scope_values_tmp;
        for my $scope_value (@scope_values) {
            if ( grep { $_ eq $scope_value } @known_scopes ) {
                push @scope_values_tmp, $scope_value;
            }
            else {
                $self->logger->warn(
                    "Unknown scope $scope_value requested for service $rp");
            }
        }
        @scope_values = @scope_values_tmp;
    }

    # If this RP has dynamic scopes
    if ( $self->rpScopeRules->{$rp} ) {

        # Add dynamic scopes
        for my $dynamicScope ( keys %{ $self->rpScopeRules->{$rp} } ) {

            # Set a magic "$requested" variable that contains true if the
            # scope was requested by the application
            my $requested  = grep { $_ eq $dynamicScope } @scope_values;
            my $attributes = { %{ $req->userData }, requested => $requested };

            # If scope is granted by the rule
            if ( $self->rpScopeRules->{$rp}->{$dynamicScope}
                ->( $req, $attributes ) )
            {
                # Add to list
                unless ( grep { $_ eq $dynamicScope } @scope_values ) {
                    push @scope_values, $dynamicScope;
                }

            }

            # Else make sure it is not granted
            else {
                @scope_values = grep { $_ ne $dynamicScope } @scope_values;
            }
        }
    }

    $self->p->processHook( $req, 'oidcResolveScope', \@scope_values, $rp );

    my $scope_str = join( ' ', @scope_values );
    $self->logger->debug("Resolved scopes: $scope_str");
    return $scope_str;
}

# Return Hash of UserInfo data
# @param scope OIDC scope
# @param rp Internal Relying Party identifier
# @param user_session_id User session identifier
# @return hashref UserInfo data
sub buildUserInfoResponseFromId {
    my ( $self, $req, $scope, $rp, $user_session_id ) = @_;
    my $session = $self->p->getApacheSession($user_session_id);

    return undef unless ($session);
    return buildUserInfoResponse( $self, $req, $scope, $rp, $session );
}

# Return Hash of UserInfo data
# @param scope OIDC scope
# @param rp Internal Relying Party identifier
# @param session SSO or offline session
# @return hashref UserInfo data
sub buildUserInfoResponse {
    my ( $self, $req, $scope, $rp, $session ) = @_;
    return $self->buildUserInfoResponseFromData( $req, $scope, $rp,
        $session->data );
}

sub _addAttributeToResponse {
    my ( $self, $req, $data, $userinfo_response, $rp, $attribute ) = @_;
    my @attrConf = split /;/,
      ( $self->rpAttributes->{$rp}->{$attribute} || "" );
    my $session_key = $attrConf[0];
    if ($session_key) {
        my $type  = $attrConf[1] || 'string';
        my $array = $attrConf[2] || 'auto';

        my $session_value;

        # Lookup attribute in macros first
        if ( $self->rpMacros->{$rp}->{$session_key} ) {
            $session_value =
              $self->rpMacros->{$rp}->{$session_key}->( $req, $data );

            # If not found, search in session
        }
        else {
            $session_value = $data->{$session_key};
        }

        # Handle empty values, arrays, type, etc.
        $session_value =
          $self->_formatValue( $session_value, $type, $array,
            $attribute, $req->user );

        # From this point on, do NOT touch $session_value
        # or you will break the variable's type.

        # Only release claim if it has a value
        if ( defined $session_value ) {

            # If this attribute is a standardized subkey (address)
            if ( COMPLEX_CLAIM->{$attribute} ) {
                my $superkey = COMPLEX_CLAIM->{$attribute};
                $userinfo_response->{$superkey}->{$attribute} = $session_value;
            }
            else {
                $userinfo_response->{$attribute} = $session_value;
            }
        }
    }
}

# Return Hash of UserInfo data
# @param scope OIDC scope
# @param rp Internal Relying Party identifier
# @param sessionInfo hash of session data
# @return hashref UserInfo data
sub buildUserInfoResponseFromData {
    my ( $self, $req, $scope, $rp, $session_data ) = @_;
    my $userinfo_response = {};

    my $data = {
        %{$session_data},
        _clientId => $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID},
        _clientConfKey => $rp,
        _scope         => $scope,
    };
    my $user_id = $self->getUserIDForRP( $req, $rp, $data );

    $self->logger->debug("Found corresponding user: $user_id");

    $userinfo_response->{sub} = $user_id;
    $userinfo_response->{sid} = $self->getSidFromSession( $rp, $session_data );

    # By default, release all exported attributes
    if ( $self->conf->{oidcServiceIgnoreScopeForClaims} ) {
        for my $attribute ( keys %{ $self->rpAttributes->{$rp} || {} } ) {
            $self->_addAttributeToResponse( $req, $data, $userinfo_response,
                $rp, $attribute );
        }

        # Else, iterate through scopes to find allowed attributes
    }
    else {
        foreach my $scope_value ( split( /\s/, $scope ) ) {
            next if ( $scope_value eq "openid" );
            $self->logger->debug(
                "Get attributes linked to scope value $scope_value");
            my $list =
              $self->getAttributesListFromScopeValue( $rp, $scope_value );
            $self->logger->debug(
                "-> found attributes: " . join( " ", @{ $list || [] } ) );
            next unless $list;
            foreach my $attribute (@$list) {
                $self->_addAttributeToResponse( $req, $data,
                    $userinfo_response, $rp, $attribute );
            }
        }
    }

    my $h = $self->p->processHook( $req, 'oidcGenerateUserInfoResponse',
        $userinfo_response, $rp, $data );
    return {} if ( $h != PE_OK );

    return $userinfo_response;
}

sub _formatValue {
    my ( $self, $session_value, $type, $array, $attribute, $user ) = @_;

    # If $session_value is not a scalar, return it as is
    unless ( ref($session_value) ) {
        if ( defined $session_value ) {

            # Empty strings or lists are invalid values
            if ( length($session_value) > 0 ) {

                # Format value for JSON output: multi valuation, JSON type...
                my $separator = $self->conf->{multiValuesSeparator};
                return $self->_applyType( $session_value, $separator, $type,
                    $array, $attribute, $user );
            }
            else {
                return undef;
            }
        }
    }
    return $session_value;
}

sub _applyType {
    my ( $self, $session_value, $separator, $type, $array, $attribute, $user )
      = @_;

    # Array style handling
    # In auto array mode, split as array only if there are multiple values
    if ( $array eq "auto" ) {
        if ( $session_value and $session_value =~ /$separator/ ) {
            $session_value = [
                map { $self->_forceType( $_, $type ) }
                  split( $separator, $session_value )
            ];
        }
        else {
            $session_value = $self->_forceType( $session_value, $type );
        }

        # In always array mode, always split (even on empty values)
    }
    elsif ( $array eq "always" ) {
        $session_value = [
            map { $self->_forceType( $_, $type ) }
              split( $separator, $session_value )
        ];
    }

    # In never array mode, return the string as-is
    else {
        # No type coaxing is possible on a flattened string
        if ( $session_value =~ /$separator/ and $type ne "string" ) {
            $self->logger->warn( "Cannot force type of value $session_value"
                  . " for attribute $attribute of user "
                  . $user
                  . " because it is multi-valued. "
                  . "Use auto or always as array type for this attribute" );
        }
        else {
            $session_value = $self->_forceType( $session_value, $type );
        }
    }

    return $session_value;
}

sub _forceType {
    my ( $self, $val, $type ) = @_;

    # Boolean
    return ( $val ? JSON::true : JSON::false ) if ( $type eq "bool" );

    # Coax into int
    return ( $val + 0 ) if ( $type eq "int" );

    # Coax into string
    return ( $val . "" );
}

# Return JWT
# @param payload JWT content
# @param alg Signature algorithm
# @param rp Internal Relying Party identifier
# @return String jwt JWT

sub createJWT {
    my ( $self, $payload, $alg, $rp, $extra_headers_or_type ) = @_;

    my $extra_headers = $extra_headers_or_type;

    # Compatibility with old signature
    if ( !ref($extra_headers_or_type) and $extra_headers_or_type ) {
        $extra_headers = { typ => $extra_headers_or_type };
    }

    return $self->_createJWT( $payload, $alg, $rp, $extra_headers );
}

sub createJWTForOP {
    my ( $self, $payload, $alg, $op, $extra_headers_or_type ) = @_;

    my $extra_headers = $extra_headers_or_type;

    # Compatibility with old signature
    if ( !ref($extra_headers_or_type) and $extra_headers_or_type ) {
        $extra_headers = { typ => $extra_headers_or_type };
    }

    return $self->_createJWT( $payload, $alg, $op, $extra_headers, 1 );
}

sub _createJWT {
    my ( $self, $payload, $alg, $partner, $extra_headers, $isRp ) = @_;

    my @keyArg;
    $extra_headers //= {};

    # Set Cript::JWT arguments depending on "alg"
    #  a) "none"
    if ( $alg eq 'none' ) {
        @keyArg = ( allow_none => 1 );
    }

    #  b) HMAC algorithms, key is the client secret
    elsif ( $alg =~ /^HS/ ) {

        # Sign with client secret
        my $client_secret =
            $isRp
          ? $self->opOptions->{$partner}->{oidcOPMetaDataOptionsClientSecret}
          : $self->rpOptions->{$partner}->{oidcRPMetaDataOptionsClientSecret};
        unless ($client_secret) {
            $self->logger->error(
                "Algorithm $alg needs a Client Secret to sign JWT");
            return;
        }
        @keyArg = ( key => $client_secret );
    }

    #  c) asymetric algorithms
    else {
        my $key_list =
            $isRp
          ? $self->opOptions->{$partner}->{oidcOPMetaDataOptionsSigningKey}
          : $self->rpOptions->{$partner}->{oidcRPMetaDataOptionsSigningKey};
        $key_list ||= $self->conf->{oidcServiceSignatureKey};
        my $key_id   = ( split( /\s*,\s*/, $key_list ) )[0];
        my $priv_key = $self->get_private_key($key_id);

        unless ($priv_key) {
            $self->logger->error(
                "Algorithm $alg needs a Private Key to sign JWT");
            return;
        }

        my $key_type          = $self->_getKeyType($priv_key);
        my $required_key_type = $self->_getRequiredKeyTypeForAlg($alg);
        if ( $required_key_type and $key_type ne $required_key_type ) {
            $self->logger->error(
                    "Algorithm $alg needs a $required_key_type key to sign JWT,"
                  . " but key $key_id is $key_type" );
            return;
        }

        @keyArg = ( key => \$priv_key->{private}, );

        if ( $priv_key->{external_id} ) {
            $extra_headers->{kid} = $priv_key->{external_id};
        }
        my $key_info = $self->getCertInfo( $priv_key->{public} );
        if ( $key_info->{x5t} ) {
            $extra_headers->{x5t} = $key_info->{x5t};
        }
    }

    my $noTyp =
        $isRp
      ? $self->opOptions->{$partner}->{oidcOPMetaDataOptionsNoJwtHeader}
      : $self->rpOptions->{$partner}->{oidcRPMetaDataOptionsNoJwtHeader};
    if ($noTyp) {
        delete $extra_headers->{typ};
    }
    else {
        $extra_headers->{typ} ||= 'JWT';
    }

    # Encode payload here due to #2748
    my $jwt = eval {
        encode_jwt(
            payload       => to_json($payload),
            alg           => $alg,
            extra_headers => $extra_headers,
            @keyArg,
        );
    };
    if ($@) {
        $self->logger->error("Unable to build JWT: $@");
        return;
    }
    return $jwt;
}

# Return ID Token
# @param payload ID Token content
# @param rp Internal Relying Party identifier
# @return String id_token ID Token as JWT
sub createIDToken {
    my ( $self, $req, $payload, $rp, $sessionData ) = @_;

    # Get signature algorithm
    my $alg = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIDTokenSignAlg};
    $self->logger->debug("ID Token signature algorithm: $alg");

    my $extra_headers = { typ => "JWT" };
    my $h = $self->p->processHook( $req, 'oidcGenerateIDToken', $payload, $rp,
        $sessionData, $extra_headers );
    return undef if ( $h != PE_OK );

    my $id_token = $self->createJWT( $payload, $alg, $rp, $extra_headers );
    return undef unless $id_token;

    return $self->encryptToken(
        $rp,
        $id_token,
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIdTokenEncKeyMgtAlg},
        $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIdTokenEncContentEncAlg},

        # Native SSO: the OP must read ds_hash in the ID token given back as
        # subject_token, but can't decrypt it: replicate it in the JWE header
        (
            $payload->{ds_hash}
            ? { ds_hash => $payload->{ds_hash} }
            : ()
        ),
    );
}

# Return flow type
# @param response_type Response type
# @return String flow
sub getFlowType {
    my ( $self, $response_type ) = @_;

    # A missing response_type is not an error here: the caller decides what to
    # answer
    return unless defined $response_type;

    return {
        "code"                => "authorizationcode",
        "id_token"            => "implicit",
        "id_token token"      => "implicit",
        "code id_token"       => "hybrid",
        "code token"          => "hybrid",
        "code id_token token" => "hybrid",
    }->{$response_type};
}

# Return sub field of an ID Token
# @param id_token ID Token
# @return String sub
sub getIDTokenSub {
    my ( $self, $id_token ) = @_;
    my $payload = getJWTPayload($id_token);
    return unless ref($payload) eq 'HASH';
    return $payload->{sub};
}

# Return JWKS representation of a key
# @param key Raw key
# @return HashRef JWKS key
sub key2jwks {
    my ( $self, $key, $type ) = @_;

    if ( $type and $type eq 'EC' ) {
        require Crypt::PK::ECC;
        my $eck = Crypt::PK::ECC->new();
        $eck->import_key( \$key );
        return $eck->export_key_jwk( 'public', 1 );
    }
    else {
        require Crypt::PK::RSA;
        my $pk = Crypt::PK::RSA->new();
        $pk->import_key( \$key );
        return $pk->export_key_jwk( 'public', 1 );
    }
}

# Return X.509 data if public key is a certificate
# @param key public key or certificate
# @return HashRef of JWK attributes
sub getCertInfo {
    my ( $self, $key ) = @_;

    if ( $key =~ /CERTIFICATE/ ) {
        my $x509 = Crypt::OpenSSL::X509->new_from_string( $key,
            Crypt::OpenSSL::X509::FORMAT_PEM );
        my $der  = $x509->as_string(Crypt::OpenSSL::X509::FORMAT_ASN1);
        my $hash = sha1($der);
        return {
            # Caution, x5c is B64, x5t is B64URL, this is not a mistake
            x5c => [ encode_base64( $der, '' ) ],
            x5t => encode_base64url($hash),
        };

    }
    else {
        return {};
    }
}

### JWKS ENDPOINT

# Keys to display in jwks endpoint:
#  Signature:
#   - current, new and old key to permit to clients to verify all JWT emitted
#     during 3 weeks
#  Encryption:
#   - only the current key. Old encryption key is kept to permit to
#     Auth::OPenIDCOnnect to decrypt all JWE emitted by Issuer but no
#     need to display any other key
sub _buildJwk {
    my ( $self, $type, $key ) = @_;
    return unless $key;

    my $publicKeyOrCert = $key->{public};
    my $keyId           = $key->{external_id};
    my $keytype         = $self->_getKeyType($key);
    my $alg =
      ( $publicKeyOrCert and $type eq 'Enc' )
      ? $self->_encKeyAlg($keytype)
      : undef;
    return $publicKeyOrCert
      ? {
        kty => $keytype,
        use => lc($type),
        ( $alg   ? ( alg => $alg )   : () ),
        ( $keyId ? ( kid => $keyId ) : () ),
        %{ $self->key2jwks( $publicKeyOrCert, $keytype ) },
        %{ $self->getCertInfo($publicKeyOrCert) },
      }
      : ();
}

# Key management algorithm to publish with the encryption key: the configured
# one if it fits the key type, else a default one for this key type
sub _encKeyAlg {
    my ( $self, $keytype ) = @_;
    my $alg  = $self->conf->{oidcServiceEncAlgorithmAlg};
    my $ecdh = ( $alg and $alg =~ /^ECDH-ES/ );
    my $fixed =
        ( $keytype eq 'EC'  and !$ecdh ) ? 'ECDH-ES'
      : ( $keytype eq 'RSA' and $ecdh )  ? 'RSA-OAEP'
      :                                    undef;
    return $alg unless $fixed;
    $self->logger->warn( "Encryption algorithm $alg can't be used with the"
          . " $keytype encryption key, publishing it with $fixed" )
      if $alg and !$self->_encAlgWarned->{"$keytype:$alg"}++;
    return $fixed;
}

# Handle jwks endpoint
sub jwks {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    $self->logger->debug("URL detected as an OpenID Connect JWKS URL");

    my $jwks      = { keys => [] };
    my $client_id = $req->param('client_id');

    my $list_sig_keys;
    if ($client_id) {
        my $rp = $self->getRP($client_id);
        if ($rp) {
            $list_sig_keys =
              $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsSigningKey};
        }
    }
    $list_sig_keys ||= $self->conf->{oidcServiceSignatureKey} || "";

    for my $sig_key ( split( /\s*,\s*/, $list_sig_keys ) ) {
        push @{ $jwks->{keys} },
          $self->_buildJwk( "Sig", $self->get_public_key($sig_key) );
    }

    for my $enc_key (
        split( /\s*,\s*/, ( $self->conf->{oidcServiceEncryptionKey} || "" ) ) )
    {
        push @{ $jwks->{keys} },
          $self->_buildJwk( "Enc", $self->get_public_key($enc_key) );
    }

    $self->logger->debug("Send JWKS response sent");
    return $self->p->sendJSONresponse( $req, $jwks );
}

# Build Logout Request URI
# @param redirect_uri Redirect URI
# @param id_token_hint ID Token
# @param post_logout_redirect_uri Callback URI
# @param state State
# return String Logout URI
sub buildLogoutRequest {
    my ( $self, $redirect_uri, @args ) = @_;

    my @tab = (qw(id_token_hint post_logout_redirect_uri state client_id));
    my @prms;
    for ( my $i = 0 ; $i < @tab ; $i++ ) {
        push @prms, $tab[$i], $args[$i]
          if defined( $args[$i] );
    }
    my $response_url = $redirect_uri;
    $response_url .=
      ( $response_url =~ /\?/ ? '&' : '?' ) . build_urlencoded(@prms)
      if (@prms);
    return $response_url;
}

# Build Logout Response URI
# @param redirect_uri Redirect URI
# @param state State
# return String Logout URI
sub buildLogoutResponse {
    my ( $self, $redirect_uri, $state ) = @_;

    my $response_url = $redirect_uri;

    if ($state) {
        $response_url .= ( $redirect_uri =~ /\?/ ? '&' : '?' );
        $response_url .= build_urlencoded( state => $state );
    }

    return URI->new($response_url)->as_string;
}

# Create session_state parameter
# @param session_id Session ID
# @param client_id Client ID
# return String Session state
sub createSessionState {
    my ( $self, $session_id, $client_id ) = @_;

    my $salt =
      encode_base64url( $self->conf->{cipher}->encrypt($client_id) );
    my $data = $client_id . " " . $session_id . " " . $salt;

    my $hash = sha256_base64($data);
    while ( length($hash) % 4 ) {
        $hash .= '=';
    }

    my $session_state = $hash . "." . $salt;

    return $session_state;
}

# Get request JWT from request uri
# @param request_uri request uri
# @param rp configuration key of the relying party
# return String request JWT
sub getRequestJWT {
    my ( $self, $request_uri, $rp ) = @_;

    my $response = $self->uaForRp($rp)->get($request_uri);

    # A redirection not followed fails
    unless ( $response->is_success ) {
        $self->logger->error( "Unable to get request JWT on $request_uri: "
              . $response->message );
        $self->logger->debug(
            "Request JWT response received: " . $response->as_string );
        return;
    }

    return $response->decoded_content;
}

sub addRouteFromConf {
    my ( $self, $type, %subs ) = @_;

    # avoid a warning in logs when route is already defined
    my $getter = { "Auth" => "authRoutes", "Unauth" => "unAuthRoutes" }->{$type}
      || "${type}Routes";

    my $adder = "add${type}Route";
    foreach ( keys %subs ) {
        my $sub  = $subs{$_};
        my $path = $self->conf->{$_};
        unless ($path) {
            $self->logger->error("$_ parameter not defined");
            next;
        }

        # Avoid warning if loading modules twice
        next if $self->p->$getter->{GET}->{ $self->path }->{$path};

        $self->$adder(
            $self->path => { $path => $sub },
            [ 'GET', 'POST' ]
        );
    }
}

# Validate PKCE code challenge with given code challenge method
# @param code_verifier
# @param code_challenge
# @param code_challenge_method
# @return boolean 1 if challenge succeed, 0 else
sub validatePKCEChallenge {
    my ( $self, $code_verifier, $code_challenge, $code_challenge_method ) = @_;

    unless ($code_challenge) {

       # RFC 9700 section 2.1.1: Mitigate PKCE downgrade attacks
       # Reject code_verifier if no code_challenge was sent during authorization
        if ($code_verifier) {
            $self->userLogger->error(
                    "PKCE downgrade attack: code_verifier provided "
                  . "but no code_challenge was sent during authorization" );
            return 0;
        }
        $self->logger->debug("PKCE was not requested by the RP");
        return 1;
    }

    unless ($code_verifier) {
        $self->logger->error("PKCE required but no code verifier provided");
        return 0;
    }

    $self->logger->debug("PKCE code verifier received: $code_verifier");

    if ( !$code_challenge_method or $code_challenge_method eq "plain" ) {
        if ( $code_verifier eq $code_challenge ) {
            $self->logger->debug("PKCE challenge validated (plain method)");
            return 1;
        }
        else {
            $self->logger->error("PKCE challenge failed (plain method)");
            return 0;
        }
    }

    elsif ( $code_challenge_method eq "S256" ) {
        my $code_verifier_hashed = encode_base64url( sha256($code_verifier) );
        if ( $code_verifier_hashed eq $code_challenge ) {
            $self->logger->debug("PKCE challenge validated (S256 method)");
            return 1;
        }
        else {
            $self->logger->error("PKCE challenge failed (S256 method)");
            return 0;
        }
    }

    else {
        $self->logger->error("PKCE challenge method not valid");
        return 0;
    }

    return 0;
}

sub force_id_claims {
    my ( $self, $rp ) = @_;
    return $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsIDTokenForceClaims};
}

# https://openid.net/specs/openid-connect-core-1_0.html#IDToken
# Audience(s) that this ID Token is intended for. It MUST contain the OAuth 2.0
# client_id of the Relying Party as an audience value. It MAY also contain
# identifiers for other audiences. In the general case, the aud value is an
# array of case sensitive strings. In the common special case when there is one
# audience, the aud value MAY be a single case sensitive string.
sub getAudiences {
    my ( $self, $rp ) = @_;

    my $client_id    = $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsClientID};
    my @addAudiences = split /\s+/,
      ( $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsAdditionalAudiences}
          || '' );

    my $result = [$client_id];
    push @{$result}, @addAudiences;

    return $result;
}

# Returns the main attribute (sub) to use for this RP
# It can be a session attribute, or per-RP macro
sub getUserIDForRP {
    my ( $self, $req, $rp, $data ) = @_;

    # Use pre-computed sub if available (stored in online refresh tokens for
    # back-channel logout). This must use a dedicated key (_oidc_logout_sub)
    # and not _oidc_sub, because _oidc_sub may be set by the Auth/OpenIDConnect
    # module with the sub returned by an upstream OP when LL::NG acts as a
    # gateway (see #3627).
    return $data->{_oidc_logout_sub} if $data->{_oidc_logout_sub};

    my $user_id_attribute =
         $self->rpOptions->{$rp}->{oidcRPMetaDataOptionsUserIDAttr}
      || $self->conf->{whatToTrace};

    # If the main attribute is a SP macro, resolve it
    # else, get it directly from session data
    return $self->rpMacros->{$rp}->{$user_id_attribute}
      ? $self->rpMacros->{$rp}->{$user_id_attribute}->( $req, $data )
      : $data->{$user_id_attribute};
}

# Return storage options
sub _storeOpts {
    my ($self) = @_;
    my $storage =
      $self->conf->{oidcStorage}
      ? {
        storageModule        => $self->conf->{oidcStorage},
        storageModuleOptions => $self->conf->{oidcStorageOptions},
      }
      : {
        storageModule        => $self->conf->{globalStorage},
        storageModuleOptions => $self->conf->{globalStorageOptions},
      };
    return %$storage;
}

sub generateNonce {
    my ($self) = @_;
    return encode_base64url( Crypt::URandom::urandom(16) );
}

sub getSidFromSession {
    my ( $self, $rp, $sessionInfo ) = @_;
    return $sessionInfo->{_oidc_sid} if $sessionInfo->{_oidc_sid};

    # sid is computed from the storage ID: it is the only one available when
    # the session is read by its storage ID (GlobalLogout, SingleSession)
    my $storageId = $sessionInfo->{_session_storage_id};
    unless ( defined $storageId ) {
        $storageId = $sessionInfo->{_session_id};
        $storageId = id2storage($storageId)
          if $self->conf->{hashedSessionStore};
    }
    return Digest::SHA::hmac_sha256_base64( $storageId . ':' . $rp );
}

sub decryptJwt {
    my ( $self, $jwt ) = @_;
    my @count = split /\./, $jwt;
    if ( $#count == 4 ) {
        my $key = $self->conf->{oidcServicePrivateKeyEnc};

        # Never log the token itself: it may be a bearer token
        my $header = getJWTHeader($jwt) || {};
        $self->logger->debug(
            'Receive an encrypted JWT ('
              . join( ', ',
                map { "$_: " . ( $header->{$_} // '' ) } qw(alg enc kid) )
              . ')'
        );
        unless ($key) {
            $self->logger->error('Receive an encrypted JWT but no key defined');
            return $jwt;
        }

        my $tmp;
        eval { $tmp = decode_jwt( token => $jwt, key => \$key, ); };
        if ($@) {
            if ( $key = $self->conf->{oidcServiceOldPrivateKeyEnc} ) {
                eval { $tmp = decode_jwt( token => $jwt, key => \$key, ); };
            }
            if ($@) {
                $self->logger->error( 'Unable to decrypt JWE: ' . $@ );
                return undef;
            }
        }
        $jwt = $tmp;
        $self->logger->debug('JWT decrypted');
    }
    return $jwt;
}

sub _getKeyType {
    my ( $self, $key ) = @_;

    require Crypt::PK::RSA;

    my $rsa_pub = eval { Crypt::PK::RSA->new( \( $key->{public} ) ) };
    if ($rsa_pub) {
        return "RSA";
    }

    require Crypt::PK::ECC;

    my $ecc_pub = eval { Crypt::PK::ECC->new( \( $key->{public} ) ) };
    if ($ecc_pub) {
        return "EC";
    }

    return;
}

sub _getRequiredKeyTypeForAlg {
    my ( $self, $alg ) = @_;
    if ( $alg =~ m/^(?:R|P)S/ ) {
        return "RSA";
    }
    elsif ( $alg =~ /^ES/ ) {
        return "EC";
    }
    return;
}

1;

__END__

=head1 NAME

=encoding utf8

Lemonldap::NG::Portal::Lib::OpenIDConnect - Common OpenIDConnect functions

=head1 SYNOPSIS

use Lemonldap::NG::Portal::Lib::OpenIDConnect;

=head1 DESCRIPTION

This module contains common methods for OpenIDConnect authentication
and user information loading

=head1 METHODS

=head2 loadOPs

Load OpenID Connect Providers and JWKS data

=head2 loadRPs

Load OpenID Connect Relying Parties

=head2 refreshJWKSdata

Refresh JWKS data if needed

=head2 getRP

Get Relying Party corresponding to a Client ID

=head2 getCallbackUri

Compute callback URI

=head2 buildAuthorizationCodeAuthnRequest

Build Authentication Request URI for Authorization Code Flow

=head2 buildAuthorizationCodeAuthnResponse

Build Authentication Response URI for Authorization Code Flow

=head2 buildImplicitAuthnResponse

Build Authentication Response URI for Implicit Flow

=head2 buildHybridAuthnResponse

Build Authentication Response URI for Hybrid Flow

=head2 getAuthorizationCodeAccessToken

Get Token response with authorization code

=head2 checkTokenResponseValidity

Check validity of Token Response

=head2 getUserInfo

Get UserInfo response

=head2 decodeJSON

Convert JSON to HashRef

=head2 newAuthorizationCode

Generate new Authorization Code session

=head2 newAccessToken

Generate new Access Token session

=head2 newRefreshToken

Generate new Refresh Token session

=head2 getAuthorizationCode

Get existing Authorization Code session

=head2 getAccessToken

Get existing Access Token session

=head2 getRefreshToken

Get existing Refresh Token session

=head2 getOpenIDConnectSession

Try to recover the OpenID Connect session corresponding to id and return session

=head2 storeState

Store information in state database and return

=head2 extractState

Extract state information into $self

=head2 verifyJWTSignature

Check signature of a JWT

=head2 verifyHash

Check value hash

=head2 createHash

Create Hash

=head2 returnBearerError

Return a Bearer error response (RFC 6750): send a C<WWW-Authenticate: Bearer>
challenge, with C<error> and C<error_description> parameters when an error code
is given. The HTTP status code defaults to 401 and can be overridden.

=head2 getEndPointAuthenticationCredentials

Get Client ID and Client Secret. Returns C<( client_id, client_secret, method,
error )>: C<error> is set to C<{ error =E<gt> ..., description =E<gt> ... }>
when the request is malformed (several client authentication methods used),
C<client_id> being then undefined.

=head2 checkEndPointAuthenticationCredentials

Authenticate the client on an OAuth2 endpoint. Returns C<( rp, method, error )>:
C<rp> is undefined when the client could not be authenticated, C<error> being
set when the request is malformed (see L</getEndPointAuthenticationCredentials>).
In scalar context, returns C<rp> only.

=head2 invalidClientResponse

Send the response of a failed client authentication: C<invalid_client> (401
with a C<WWW-Authenticate> challenge when the client used the C<Authorization>
header, 400 otherwise), or the error given as second argument (400).

=head2 getEndPointAccessToken

Get Access Token, its transmission method and, when the request is malformed
(several methods used to transmit the access token), the error to answer with,
as C<{ error =E<gt> ..., description =E<gt> ... }>. In scalar context, returns
the access token only.

=head2 getAttributesListFromClaim

Return list of attributes authorized for a claim

=head2 buildUserInfoResponseFromId

Return Hash of UserInfo data from session ID

=head2 buildUserInfoResponse

Return Hash of UserInfo data from session object

=head2 createJWT

Return JWT

=head2 createIDToken

Return ID Token

=head2 getFlowType

Return flow type

=head2 getIDTokenSub

Return sub field of an ID Token

=head2 getJWTJSONData

Return payload of a JWT as Hash ref

=head2 key2jwks

Return JWKS representation of a key

=head2 buildLogoutRequest

Build Logout Request URI

=head2 buildLogoutResponse

Build Logout Response URI

=head2 addRouteFromConf

Build a Lemonldap::NG::Common::PSGI::Router route from OIDC configuration
attribute

=head2 validatePKCEChallenge

Validate PKCE code challenge with given code challenge method

=head1 SEE ALSO

L<Lemonldap::NG::Portal::AuthOpenIDConnect>, L<Lemonldap::NG::Portal::UserDBOpenIDConnect>

=head1 AUTHORS

=over

=item LemonLDAP::NG team L<http://lemonldap-ng.org/team>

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
