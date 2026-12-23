package Lemonldap::NG::Portal::Plugins::OIDC::DynamicRegistration;

use strict;
use Mouse;
use Net::CIDR;
use Socket qw(
  getaddrinfo getnameinfo inet_aton inet_ntoa inet_pton inet_ntop
  AF_INET6 NI_NUMERICHOST NI_NUMERICSERV SOCK_STREAM
);
use String::Random qw/random_string/;
use URI;
use Lemonldap::NG::Common::IP              qw(isPublicIP);
use Lemonldap::NG::Portal::Main::Constants qw(
  PE_OK
  PE_SENDRESPONSE
);
use URI;

our $VERSION = '2.24.0';

extends qw(
  Lemonldap::NG::Portal::Lib::OIDCPlugin
  Lemonldap::NG::Common::Conf::AccessLib
);

# random_string mask for auto-registration client-id/secret
use constant RS_MSK => 's' x 30;

# Maximum number of request_uris: each one may need a DNS resolution
use constant MAX_REQUEST_URIS => 20;

# Networks that the URIs requested by the portal may target
# (oidcServiceDynamicRegistrationAllowedNetworks), by family. The "public"
# keyword stands for every address outside the special-purpose ranges (see
# Lemonldap::NG::Common::IP)
has allowedNetworks => (
    is      => 'ro',
    lazy    => 1,
    default => sub {
        my ($self) = @_;
        my $nets   = { 4 => [], 6 => [], public => 0 };
        my $conf = $self->conf->{oidcServiceDynamicRegistrationAllowedNetworks}
          // 'public';
        foreach ( split /\s+/, $conf ) {
            next unless length;
            if ( lc($_) eq 'public' ) {
                $nets->{public} = 1;
                next;
            }

            # Normalize: a single address becomes a /32 or /128
            my $net = Net::CIDR::cidrvalidate($_);
            unless ($net) {
                $self->logger->error( 'Ignoring malformed network in '
                      . "oidcServiceDynamicRegistrationAllowedNetworks: $_" );
                next;
            }
            push @{ $nets->{ $net =~ /:/ ? 6 : 4 } }, $net;
        }
        return $nets;
    }
);

has configStorage => (
    is      => 'ro',
    lazy    => 1,
    default => sub {
        $_[0]->{p}->HANDLER->localConfig->{configStorage};
    }
);

sub init {
    my ($self) = @_;
    return 0 unless $self->SUPER::init;
    my $uri = $self->conf->{oidcServiceMetaDataRegistrationURI} || 'register';

    # Avoid warning if loading modules twice
    return 1 if $self->p->unAuthRoutes->{GET}->{ $self->path }->{$uri};

    $self->addUnauthRoute(
        $self->path => { $uri => 'registration' },
        [ 'GET', 'POST' ]
    );
    $self->addAuthRoute(
        $self->path => { $uri => 'registration' },
        [ 'GET', 'POST' ]
    );
    return 1;
}

# Handle register endpoint
sub registration {
    my ( $self, $req ) = @_;
    $req->data->{dropCsp} = 1 if $self->conf->{oidcDropCspHeaders};
    $self->logger->debug("URL detected as an OpenID Connect REGISTRATION URL");

    # TODO: check Initial Access Token

    # Specific message to allow DOS detection
    my $source_ip = $req->address;
    $self->logger->notice(
        "OpenID Connect Registration request from $source_ip");

    # Get client metadata first (needed for hook)
    my $client_metadata_json = $req->content;
    return $self->p->sendError( $req, 'Missing POST data', 400 )
      unless ($client_metadata_json);

    $self->logger->debug("Client metadata received: $client_metadata_json");

    my $client_metadata = $self->oidc->decodeJSON($client_metadata_json)
      or return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
    my $registration_response = {};

    # Check dynamic registration is allowed
    unless ( $self->conf->{oidcServiceAllowDynamicRegistration} ) {
        $self->logger->error("Dynamic registration is not allowed");

        # RFC 7591 section 3.2.2 defines no error code for a disabled
        # registration endpoint, and a disabled endpoint is not a server
        # failure: answer with a plain 403
        return $self->p->sendError( $req,
            'Dynamic registration is not allowed', 403 );
    }

    # Let hooks filter registration requests
    # PE_SENDRESPONSE means the hook took over the response
    my $h = $self->p->processHook( $req, 'oidcGotRegistrationRequest',
        $client_metadata );
    return $req->response if $h == PE_SENDRESPONSE;
    if ( $h != PE_OK ) {
        $self->logger->error("oidcGotRegistrationRequest hook failed");
        return $self->p->sendError( $req, 'invalid_request', 400 );
    }

    # Client metadata are stored in the configuration: refuse configuration
    # placeholders (%SERVERENV:...%), they would be expanded when the
    # configuration is loaded (#3892)
    if ( my $bad = $self->confAcc->hasPlaceholders($client_metadata) ) {
        $self->userLogger->error(
            "Registration tried with a configuration placeholder: $bad");
        return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
    }

    # Check redirect_uris
    my $redirect_uris = $client_metadata->{redirect_uris};
    unless ( $redirect_uris and ref($redirect_uris) eq 'ARRAY' ) {
        $self->logger->error("Field redirect_uris (array) is mandatory");
        return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
    }
    else {
        foreach (@$redirect_uris) {

            # RFC 7591 section 2: redirect_uris is an array of strings
            unless ( defined($_) and !ref($_) and /\S/ ) {
                $self->logger->error(
                    "Field redirect_uris must contain non-empty strings");
                return $self->p->sendError( $req, 'invalid_client_metadata',
                    400 );
            }
            if (   $self->p->isScriptUrl($_)
                or $self->p->checkXSSAttack( 'redirect_uri', $_ ) )
            {
                $self->userLogger->error(
                    "Registration tried with a forbidden redirect_uri: $_");
                return $self->p->sendError( $req, 'invalid_client_metadata',
                    400 );
            }
        }
    }

    # Check request_uris: RFC 7591 section 2 defines it as an array of strings
    my $request_uris = $client_metadata->{request_uris};
    if (
        defined $request_uris
        and ( ref($request_uris) ne 'ARRAY'
            or grep { !defined($_) or ref($_) or $_ eq '' } @$request_uris )
      )
    {
        $self->logger->error("Field request_uris must be an array of strings");
        return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
    }

    # Check the other URIs: they are stored in the RP configuration and used
    # by the portal (logout, keys, logo), so only plain http(s) URLs. The
    # front-channel logout host goes into the CSP: it must be a plain host
    # name (#3861)
    foreach my $field (
        qw(frontchannel_logout_uri backchannel_logout_uri logo_uri jwks_uri))
    {
        my $uri = $client_metadata->{$field};
        next unless defined $uri;
        unless ( !ref($uri)
            and $uri =~ m#^https?://\S+$#i
            and $self->p->isValidHost( URI->new($uri)->host )
            and !$self->p->checkXSSAttack( $field, $uri ) )
        {
            $self->userLogger->error(
                "Registration tried with a forbidden $field: "
                  . ( ref($uri) ? ref($uri) . ' reference' : $uri ) );
            return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
        }
    }

    # client_name is displayed by the portal (consent page, "Consents" tab)
    # and stored in cfgAuthor: only a string without control characters
    my $name = $client_metadata->{client_name};
    if ( defined $name and ( ref($name) or $name =~ /[\x00-\x1f\x7f]/ ) ) {
        $self->userLogger->error(
            "Registration tried with a forbidden client_name");
        return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
    }

    # The portal itself requests request_uris, jwks_uri and
    # backchannel_logout_uri (#3838). Each host is checked once
    my %checkedHosts;
    foreach my $field (qw(request_uris jwks_uri backchannel_logout_uri)) {
        my $value = $client_metadata->{$field};
        my @uris =
            ref($value) eq 'ARRAY' ? @$value
          : defined($value)        ? ($value)
          :                          ();
        if ( @uris > MAX_REQUEST_URIS ) {
            $self->userLogger->error( "Registration tried with "
                  . scalar(@uris)
                  . " $field, maximum is "
                  . MAX_REQUEST_URIS );
            return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
        }
        foreach my $uri (@uris) {
            my $error = $self->_checkFetchedUri( $field, $uri, \%checkedHosts )
              or next;
            $self->userLogger->error(
                "Registration tried with $error in $field: $uri");
            return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
        }
    }

    # RP identifier
    my $registration_time = time;
    my $rp                = "register-$registration_time";

    # Handle token_endpoint_auth_method
    my $token_endpoint_auth_method =
      $client_metadata->{token_endpoint_auth_method} || 'client_secret_basic';
    my $is_public = ( $token_endpoint_auth_method eq 'none' );
    my $needs_secret =
      $token_endpoint_auth_method =~ /^client_secret_(?:basic|post|jwt)$/;

    # Validate token_endpoint_auth_method value
    unless ( $is_public
        or $needs_secret
        or $token_endpoint_auth_method eq 'private_key_jwt' )
    {
        $self->logger->error(
"Unsupported token_endpoint_auth_method: $token_endpoint_auth_method"
        );
        return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
    }

    # Reject public clients when only confidential clients are allowed
    if (   !$needs_secret
        and $self->conf->{oidcServiceAllowDynamicRegistration} < 2 )
    {
        $self->logger->error( "Public client registration is not allowed "
              . "(token_endpoint_auth_method=$token_endpoint_auth_method)" );
        return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
    }

    # private_key_jwt requires jwks_uri
    if ( $token_endpoint_auth_method eq 'private_key_jwt'
        and not $client_metadata->{jwks_uri} )
    {
        $self->logger->error(
            "private_key_jwt requires jwks_uri in registration request");
        return $self->p->sendError( $req, 'invalid_client_metadata', 400 );
    }

    # Generate Client ID and secret
    my $client_id     = random_string(RS_MSK);
    my $client_secret = $needs_secret ? random_string(RS_MSK) : undef;

    my $default_signing_key_type = $self->oidc->_getKeyType(
        $self->oidc->get_public_key("default-oidc-sig") );

    # Register known parameters
    my $client_name =
      $client_metadata->{client_name} || "Self registered client";
    my $logo_uri = $client_metadata->{logo_uri};
    my $id_token_signed_response_alg =
      $client_metadata->{id_token_signed_response_alg}
      || ( $default_signing_key_type eq 'EC' ? 'ES256' : 'RS256' );
    my $userinfo_signed_response_alg =
      $client_metadata->{userinfo_signed_response_alg};
    my $backchannel_logout_uri = $client_metadata->{backchannel_logout_uri};
    my $backchannel_logout_session_required =
      $client_metadata->{backchannel_logout_session_required};
    my $frontchannel_logout_uri = $client_metadata->{frontchannel_logout_uri};
    my $frontchannel_logout_session_required =
      $client_metadata->{frontchannel_logout_session_required};
    my $jwksUri = $client_metadata->{jwks_uri};
    my $encryptedResponseAlg =
      $client_metadata->{id_token_encrypted_response_alg};
    my $encryptedResponseEnc =
      $client_metadata->{id_token_encrypted_response_enc};
    my $userInfoEncAlg = $client_metadata->{userinfo_encrypted_response_alg};
    my $userInfoEncEnc = $client_metadata->{userinfo_encrypted_response_enc};
    my $introspectionSignAlg =
      $client_metadata->{introspection_signed_response_alg};
    my $introspectionEncAlg =
      $client_metadata->{introspection_encrypted_response_alg};
    my $introspectionEncEnc =
      $client_metadata->{introspection_encrypted_response_enc};

    # Register RP in global configuration
    my $conf = $self->confAcc->getConf( { raw => 1, noCache => 1 } );

    $conf->{cfgAuthor}   = "OpenID Connect Registration ($client_name)";
    $conf->{cfgAuthorIP} = $source_ip;
    $conf->{cfgVersion}  = $VERSION;

    # Build RP options from client metadata
    my $rp_options = {
        oidcRPMetaDataOptionsClientID       => $client_id,
        oidcRPMetaDataOptionsDisplayName    => $client_name,
        oidcRPMetaDataOptionsIcon           => $logo_uri,
        oidcRPMetaDataOptionsIDTokenSignAlg => $id_token_signed_response_alg,
        oidcRPMetaDataOptionsRedirectUris   => join( ' ', @$redirect_uris ),
    };
    $rp_options->{oidcRPMetaDataOptionsClientSecret} = $client_secret
      if defined $client_secret;
    $rp_options->{oidcRPMetaDataOptionsPublic}      = 1 if $is_public;
    $rp_options->{oidcRPMetaDataOptionsRequirePKCE} = 2;
    $rp_options->{oidcRPMetaDataOptionsRequestUris} =
      join( ' ', @$request_uris )
      if $request_uris and @$request_uris;
    $rp_options->{oidcRPMetaDataOptionsUserInfoSignAlg} =
      $userinfo_signed_response_alg
      if defined $userinfo_signed_response_alg;

    if ($backchannel_logout_uri) {
        $rp_options->{oidcRPMetaDataOptionsLogoutType} = 'back';
        $rp_options->{oidcRPMetaDataOptionsLogoutUrl} = $backchannel_logout_uri;
        $rp_options->{oidcRPMetaDataOptionsLogoutSessionRequired} =
          $backchannel_logout_session_required;
    }
    elsif ($frontchannel_logout_uri) {
        $rp_options->{oidcRPMetaDataOptionsLogoutType} = 'front';
        $rp_options->{oidcRPMetaDataOptionsLogoutUrl} =
          $frontchannel_logout_uri;
        $rp_options->{oidcRPMetaDataOptionsLogoutSessionRequired} =
          $frontchannel_logout_session_required;
    }
    $rp_options->{oidcRPMetaDataOptionsJwksUri} = $jwksUri
      if $jwksUri;
    $rp_options->{oidcRPMetaDataOptionsIdTokenEncKeyMgtAlg} =
      $encryptedResponseAlg
      if $encryptedResponseAlg;
    $rp_options->{oidcRPMetaDataOptionsIdTokenEncContentEncAlg} =
      $encryptedResponseEnc
      if $encryptedResponseEnc;
    $rp_options->{oidcRPMetaDataOptionsUserInfoEncKeyMgtAlg} = $userInfoEncAlg
      if $userInfoEncAlg;
    $rp_options->{oidcRPMetaDataOptionsUserInfoEncContentEncAlg} =
      $userInfoEncEnc
      if $userInfoEncEnc;
    $rp_options->{oidcRPMetaDataOptionsIntrospectionSignAlg} =
      $introspectionSignAlg
      if $introspectionSignAlg;
    $rp_options->{oidcRPMetaDataOptionsIntrospectionEncKeyMgtAlg} =
      $introspectionEncAlg
      if $introspectionEncAlg;
    $rp_options->{oidcRPMetaDataOptionsIntrospectionEncContentEncAlg} =
      $introspectionEncEnc
      if $introspectionEncEnc;

    # TODO "jwks" support (when jwks_uri isn't available

    # Exported Vars
    my $exported_vars = {};
    if (
        ref( $self->conf->{oidcServiceDynamicRegistrationExportedVars} ) eq
        'HASH' )
    {
        $exported_vars =
          $self->conf->{oidcServiceDynamicRegistrationExportedVars};
    }

    # Extra claims
    my $extra_claims = {};
    if (
        ref( $self->conf->{oidcServiceDynamicRegistrationExtraClaims} ) eq
        'HASH' )
    {
        $extra_claims =
          $self->conf->{oidcServiceDynamicRegistrationExtraClaims};
    }

    # Build newRp structure (same shape as getOidcRpConfig)
    # Hooks can modify this to adjust the RP config before save
    my $newRp = {
        confKey     => $rp,
        options     => $rp_options,
        attributes  => $exported_vars,
        macros      => {},
        scopeRules  => {},
        extraClaims => $extra_claims,
    };

    # Allow hooks to modify the new RP config before saving
    # $client_metadata is passed for read-only context
    $h = $self->p->processHook( $req, 'oidcRegisterClient',
        $newRp, $client_metadata );
    if ( $h != PE_OK ) {
        $self->logger->error("oidcRegisterClient hook failed");
        return $self->p->sendError( $req, 'server_error', 500 );
    }

    # Apply newRp to configuration
    $rp            = $newRp->{confKey};
    $client_id     = $newRp->{options}->{oidcRPMetaDataOptionsClientID};
    $client_secret = $newRp->{options}->{oidcRPMetaDataOptionsClientSecret};

    $conf->{oidcRPMetaDataOptions}->{$rp}      = $newRp->{options};
    $conf->{oidcRPMetaDataExportedVars}->{$rp} = $newRp->{attributes};
    $conf->{oidcRPMetaDataMacros}->{$rp}       = $newRp->{macros}
      if %{ $newRp->{macros} };
    $conf->{oidcRPMetaDataScopeRules}->{$rp} = $newRp->{scopeRules}
      if %{ $newRp->{scopeRules} };
    $conf->{oidcRPMetaDataOptionsExtraClaims}->{$rp} = $newRp->{extraClaims}
      if %{ $newRp->{extraClaims} };

    if ( $self->confAcc->saveConf($conf) > 0 ) {

        # Send registration response
        $registration_response->{'client_id'}     = $client_id;
        $registration_response->{'client_secret'} = $client_secret
          if defined $client_secret;
        $registration_response->{'token_endpoint_auth_method'} =
          $token_endpoint_auth_method;
        $registration_response->{'client_id_issued_at'}  = $registration_time;
        $registration_response->{'client_id_expires_at'} = 0;
        $registration_response->{'client_name'}          = $client_name;
        $registration_response->{'logo_uri'}             = $logo_uri;
        $registration_response->{'id_token_signed_response_alg'} =
          $id_token_signed_response_alg;
        $registration_response->{'redirect_uris'} = $redirect_uris;
        $registration_response->{'request_uris'}  = $request_uris
          if $request_uris and @$request_uris;
        $registration_response->{'userinfo_signed_response_alg'} =
          $userinfo_signed_response_alg
          if defined $userinfo_signed_response_alg;
        $registration_response->{'introspection_signed_response_alg'} =
          $introspectionSignAlg
          if defined $introspectionSignAlg;
        $registration_response->{'introspection_encrypted_response_alg'} =
          $introspectionEncAlg
          if defined $introspectionEncAlg;
        $registration_response->{'introspection_encrypted_response_enc'} =
          $introspectionEncEnc
          if defined $introspectionEncEnc;
    }
    else {
        $self->logger->error(
            "Configuration not saved: $Lemonldap::NG::Common::Conf::msg");
        return $self->p->sendError( $req, 'server_error', 500 );
    }

    $self->logger->debug("Registration response sent");
    return $self->p->sendJSONresponse( $req, $registration_response,
        code => 201 );
}

## @method string _checkFetchedUri($field, $uri, $checkedHosts)
# Check a URI that the portal will request itself: an http(s) URL, without
# wildcard (a request_uris wildcard would let the client choose any
# request_uri), whose host is in oidcServiceDynamicRegistrationAllowedNetworks.
# The host is resolved now: a later DNS change is not detected, and the
# portal does not follow redirections on these URIs
# @param $field client metadata field
# @param $uri URI
# @param $checkedHosts optional hashref caching the result of each host
# @return undef if acceptable, a description of the problem otherwise
sub _checkFetchedUri {
    my ( $self, $field, $uri, $checkedHosts ) = @_;
    return 'a malformed URL'
      unless defined($uri)
      and !ref($uri)
      and $self->_isSafeUrl($uri);
    return 'a wildcard' if $field eq 'request_uris' and $uri =~ /\*/;
    return 'a host outside the allowed networks'
      unless $self->_isAllowedUri( $uri, $checkedHosts );
    return;
}

## @method boolean _isSafeUrl($uri)
# Tell if $uri is an http(s) URL made of URI characters (RFC 3986 section 2)
# only, without quote nor encoded NUL, "<", '"' or "'" (also double-encoded).
# These URIs are stored in the configuration and displayed by the Manager:
# this does not depend on the checkXSS option
# @param $uri URI
# @return boolean
sub _isSafeUrl {
    my ( $self, $uri ) = @_;
    return 0
      unless $uri =~ m{^https?://[A-Za-z0-9\-._~:/?#\[\]\@!\$&()*+,;=%]+\z}i;
    ( my $decoded = $uri ) =~ s/%25/%/gi;
    return $decoded =~ /%(?:00|22|27|3C)/i ? 0 : 1;
}

## @method boolean _isAllowedUri($uri, $checkedHosts)
# Tell if every address of the host of $uri is in
# oidcServiceDynamicRegistrationAllowedNetworks
# @param $uri http(s) URI
# @param $checkedHosts optional hashref caching the result of each host
# @return 1 if allowed, 0 otherwise
sub _isAllowedUri {
    my ( $self, $uri, $checkedHosts ) = @_;
    my $host = eval { URI->new($uri)->host };
    return 0 unless defined $host and length $host;
    $host = lc $host;
    $host =~ s/\.$//;
    return $checkedHosts->{$host} //= $self->_isAllowedHost($host)
      if $checkedHosts;
    return $self->_isAllowedHost($host);
}

## @method boolean _isAllowedHost($host)
# Tell if every address of $host is in
# oidcServiceDynamicRegistrationAllowedNetworks. The host is an IP address,
# in any form accepted by inet_aton (decimal, octal, hexadecimal, short) or
# IPv6, or a name that is resolved
# @param $host host, lower case, without trailing dot
# @return 1 if allowed, 0 otherwise
sub _isAllowedHost {
    my ( $self, $host ) = @_;

    my @ips;
    if ( $host =~ /:/ ) {
        @ips = ($host);
    }
    elsif ( $host =~ /^(?:0x[0-9a-f]*|\d+)(?:\.(?:0x[0-9a-f]*|\d+)){0,3}$/ ) {
        my $packed = inet_aton($host) or return 0;
        @ips = ( inet_ntoa($packed) );
    }
    else {
        @ips = _resolveHost($host);
        unless (@ips) {
            $self->logger->error("Unable to resolve $host");
            return 0;
        }
        $self->logger->debug( "$host resolves to " . join( ' ', @ips ) );
    }
    foreach (@ips) {
        return 0 unless $self->_isAllowedAddress($_);
    }
    return 1;
}

## @method boolean _isAllowedAddress($ip)
# @param $ip IPv4 or IPv6 address
# @return 1 if $ip is in oidcServiceDynamicRegistrationAllowedNetworks
sub _isAllowedAddress {
    my ( $self, $ip ) = @_;
    $ip =~ s/%.*$//;    # IPv6 zone index
    my $family = 4;
    if ( $ip =~ /:/ ) {
        my $packed = inet_pton( AF_INET6, $ip ) or return 0;
        ( $ip, $family ) = ( inet_ntop( AF_INET6, $packed ), 6 );
    }
    my $nets = $self->allowedNetworks;
    return 1
      if @{ $nets->{$family} }
      and eval { Net::CIDR::cidrlookup( $ip, @{ $nets->{$family} } ) };
    return 0 unless $nets->{public};

    # Fail closed if the address cannot be checked
    return isPublicIP($ip);
}

## @function list _resolveHost($host)
# @param $host host name
# @return the IPv4 and IPv6 addresses of $host, empty if it cannot be resolved
sub _resolveHost {
    my ($host) = @_;
    my ( $err, @res ) = getaddrinfo( $host, '', { socktype => SOCK_STREAM } );
    return () if $err;
    my %ips;
    foreach (@res) {
        my ( $e, $ip ) =
          getnameinfo( $_->{addr}, NI_NUMERICHOST | NI_NUMERICSERV );
        $ips{$ip} = 1 unless $e;
    }
    return sort keys %ips;
}

1;
