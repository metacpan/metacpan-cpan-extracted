package Lemonldap::NG::Portal::Main::Process;

our $VERSION = '2.24.0';

package Lemonldap::NG::Portal::Main;

use strict;
use HTML::Entities ();
use MIME::Base64;
use POSIX                                  qw(strftime);
use Lemonldap::NG::Common::Util            qw(isHiddenAttr);
use Lemonldap::NG::Portal::Main::Constants qw(portalConsts);
use URI;

# Main method
# -----------
# Launch all methods declared in request "steps" array. Methods can be
# declared by their name (in Lemonldap::NG::Portal::Main namespace) or point
# to a subroutine (see Lemonldap::NG::Portal::Main::Run.pm)

sub process {
    my ( $self, $req, %args ) = @_;

    # Store ipAddr in env
    $req->env->{ipAddr} = $req->address;
    my $err    = PE_OK;
    my $nofail = delete $args{nofail};
    if ( grep { ref $_ eq "CODE" } @{ $req->steps } ) {
        $self->logger->debug(
            "Warning: process pipeline contains non-serializable step");
    }
    while ( my $sub = shift @{ $req->steps } ) {
        $nofail = 1 if $req->data->{nofail};
        my @args_array;

        # This lets you transmit arguments by storing
        # [ "method_name", @args_array ] in steps
        if ( ref($sub) eq "ARRAY" ) {
            my $sub_name = shift @$sub;
            @args_array = @$sub;
            $sub        = $sub_name;
        }
        if ( ref $sub eq "CODE" ) {
            $self->logger->debug("Processing code ref");
            my $tmp = $sub->( $req, %args );
            if ($tmp) {
                $err = $tmp unless $err > 0;
                last        unless $nofail and $err != PE_SENDRESPONSE;
            }
        }
        elsif ( my ( $plugin, $callback ) = $sub =~ /(.*)::(.*)/ ) {
            $self->logger->debug("Processing ${plugin}::${callback}");
            my $plugin = $self->loadedModules->{$plugin};
            if ( ref($plugin) ) {
                my $tmp = $plugin->$callback( $req, @args_array, %args );
                if ($tmp) {
                    $err = $tmp unless $err > 0;
                    last        unless $nofail and $err != PE_SENDRESPONSE;
                }
            }
            else {
                $self->logger->error("Plugin $plugin is not loaded");
            }
        }
        else {
            $self->logger->debug("Processing $sub");
            if ( my $as = $self->aroundSub->{$sub} ) {
                my $tmp = $as->( $req, @args_array, %args );
                if ($tmp) {
                    $err = $tmp unless $err > 0;
                    last        unless $nofail and $err != PE_SENDRESPONSE;
                }
            }
            else {
                my $tmp = $self->$sub( $req, @args_array, %args );
                if ($tmp) {
                    $err = $tmp unless $err > 0;
                    last        unless $nofail and $err != PE_SENDRESPONSE;
                }
            }
            if ( $self->afterSub->{$sub} ) {
                unshift @{ $req->steps }, @{ $self->afterSub->{$sub} };
            }
        }
    }
    $self->logger->debug( "Returned " . $self->_formatProcessResult($err) )
      if $err;
    return $err;
}

sub processHook {
    my ( $self, $req, $hookName, @args ) = @_;

    $self->logger->debug("Calling hook $hookName");
    my $err = PE_OK;
    for my $sub ( @{ $self->hook->{$hookName} } ) {
        if ( ref $sub eq 'CODE' ) {

            # If return code is not PE_OK (0), stop processing
            last if ( $err = $sub->( $req, @args ) );
        }
        else {
            $self->logger->debug("Not a code ref: $sub");
        }
    }
    if ( $err != PE_OK ) {
        my $msg = "Hook $hookName returned $err (" . portalConsts->{$err} . ")";
        if ( $err > 0 ) {
            $self->logger->warn($msg);
        }
        else {
            # <0 error codes are normal in some use cases
            $self->logger->debug($msg);
        }
    }
    return $err;
}

sub _formatProcessResult {
    my ( $self, $err ) = @_;
    return ( ( $err > 0 ? "error" : "status" )
        . ": $err ("
          . portalConsts->{$err}
          . ")" );
}

# First process block: check args
# -------------------------------

# For post requests, parse data
sub restoreArgs {
    my ( $self, $req ) = @_;
    $req->mustRedirect(1);
    return PE_OK;
}

sub importHandlerData {
    my ( $self, $req ) = @_;
    $req->{sessionInfo} = $req->userData;
    $req->id( $req->sessionInfo->{_session_id} );
    $req->user( $req->sessionInfo->{ $self->conf->{whatToTrace} } );
    return PE_OK;
}

# Replace a "confirm" stamp built by stamp() (optionally prefixed by "-")
# by 1 or -1, or by 0 if it is invalid, too old (10 minutes) or issued for
# another session. Literal 1 and -1 are kept: they are a documented way to
# bypass confirmation pages, but they are not a user consent, see
# userConfirmed() (#3822).
# The check is done once per PSGI env: issuers replace the env when they
# restore a stored request, so restored parameters are checked again.
sub checkConfirm {
    my ( $self, $req ) = @_;
    return if $req->env->{llng_confirm_checked};
    $req->env->{llng_confirm_checked} = 1;
    my $c = $req->param('confirm');
    return if !$c or $c eq '1' or $c eq '-1';
    my ( $res, $consent ) = ( 0, 0 );
    if ( my ( $sign, $value ) = $c =~ /^(-?)(.+)$/s ) {
        my $stamp =
          $self->conf->{cipher} ? $self->conf->{cipher}->decrypt($value) : '';
        my ( $time, $sid ) = ( $stamp // '' ) =~ /^(\d+):([0-9a-f]*)$/;
        if ( !defined $time ) {
            $self->logger->info('Bad confirmation stamp, refused');
        }
        elsif ( time() - $time >= 600 ) {
            $self->logger->notice('Confirmation too old, refused');
        }
        elsif ( $sid ne $self->_confirmSid($req) ) {
            $self->logger->notice(
                'Confirmation issued for another session, refused');
        }
        else {
            $res = "${sign}1";
            $self->logger->debug("Confirm parameter accepted $res");

            # A stamp issued without session (confirmation page displayed
            # before authentication) is not a user consent
            $consent = $res if length $sid;
        }
    }
    $req->env->{llng_confirm_stamp} = $consent;
    $req->set_param( 'confirm', $res );
    return;
}

# Return 1 or -1 only if the user really clicked on a confirmation page
# displayed by this portal for the current authenticated session, 0
# otherwise
sub userConfirmed {
    my ( $self, $req ) = @_;
    $self->checkConfirm($req);
    return $req->env->{llng_confirm_stamp} || 0;
}

# Verify url and confirm parameter
sub controlUrl {
    my ( $self, $req ) = @_;
    $self->checkConfirm($req);
    $req->{data}->{_url} ||= '';
    my $url = $req->param('url') || $req->pdata->{_url};
    if ($url) {

        # REJECT NON BASE64 URL
        if ( $req->urlNotBase64 ) {
            $req->{urldc} = $url;
        }
        else {
            if ( $url =~ m#[^A-Za-z0-9\+/=]# ) {
                unless ( $req->maybeNotBase64 ) {
                    $self->logger->error(
"Value must be BASE64 encoded (param: url | value: $url)"
                    );
                    return PE_BADURL;
                }
                $req->{urldc} = $url;
            }
            else {
                $req->{urldc} = decode_base64($url);
                $req->{urldc} =~ s/[\r\n]//sg;
            }
        }
        $req->{urldc} = URI->new( $req->{urldc} )->as_string;

        my $tmp = $req->urldc;

        # XSS attack
        if ( $self->checkXSSAttack( 'urldc', $req->{urldc} ) ) {
            delete $req->{urldc};
            return PE_BADURL;
        }

        # Unprotected hosts
        if ( $tmp and ( $tmp !~ URIRE ) ) {
            $self->auditLog(
                $req,
                message => "Bad URL $tmp",
                code    => "UNAUTHORIZED_REDIRECT",
                url     => $tmp,
                user    => $self->auditUser($req),
            );
            delete $req->{urldc};
            return PE_BADURL;
        }
        my ( $proto, $vhost, $appuri );
        if ($tmp) {
            my $u = URI->new($tmp);
            if ( $u->scheme =~ /^https?$/ ) {
                $proto  = $u->scheme;
                $vhost  = $u->host if $u->can("host");
                $appuri = $self->HANDLER->canonicalUri( $u->path_query );

                # URI->host is percent-decoded: refuse anything that is not
                # a plain host name (#3861)
                unless ( $self->isValidHost($vhost) ) {
                    $self->auditLog(
                        $req,
                        message => "Bad host in URL $tmp",
                        code    => "UNAUTHORIZED_REDIRECT",
                        url     => $tmp,
                    );
                    delete $req->{urldc};
                    return PE_BADURL;
                }
            }
        }

        # Try to resolve alias
        my $originalVhost = $self->HANDLER->resolveAlias($vhost);
        $vhost = "$proto://$originalVhost";
        $self->logger->debug( 'Required URL (param: urldc'
              . ( $tmp ? " | value: $tmp | alias: $vhost)" : ')' ) );

        # If the target URL has an authLevel set in config, remember it.
        my $level = $self->HANDLER->getLevel( $req, $appuri, $originalVhost );

        if ($level) {
            $self->logger->debug( "VirtualHost $originalVhost requires"
                  . " authentication level $level" );
            $req->pdata->{targetAuthnLevel} = $level;
        }

        if (    $tmp
            and !$self->isTrustedUrl($tmp)
            and !$self->isTrustedUrl($vhost) )
        {
            $self->auditLog(
                $req,
                message => (
                        "URL contains an unprotected host (param: urldc"
                      . " | value: $tmp | alias: $vhost)"
                ),
                code => "UNAUTHORIZED_REDIRECT",
                url  => $tmp,
                user => $self->auditUser($req),
            );
            delete $req->{urldc};
            return PE_UNPROTECTEDURL;
        }

        $req->env->{urldc} = $req->{urldc};
        $req->env->{_url}  = $req->{_url};
        $req->data->{_url} = $req->pdata->{_url} =
          encode_base64( $req->{urldc}, '' );    # Avoid \n or \r
    }
    return PE_OK;
}

sub cleanPdata {
    my ( $self, $req ) = @_;
    my $tmp = $req->pdata->{keepPdata} //= [];
    foreach my $k ( keys %{ $req->pdata } ) {
        unless ( grep { $_ eq $k } @$tmp ) {
            $self->logger->debug("Removing $k from pdata");
            delete $req->pdata->{$k};
        }
    }
    my $user_log    = $req->{sessionInfo}->{ $self->conf->{whatToTrace} };
    my $auth_module = $req->{sessionInfo}->{_auth};
    my $ipAddr      = $req->{sessionInfo}->{ipAddr};

    if ($user_log) {
        $self->auditLog(
            $req,
            message => (
                "User " . $user_log . " connected from $auth_module ($ipAddr)"
            ),
            code => "LOGIN",
            user => $user_log,
        );
    }
    if (@$tmp) {
        $self->logger->debug( 'Add ' . join( ',', @$tmp ) . ' in keepPdata' );
        $req->pdata->{keepPdata} = $tmp;
    }
    return PE_OK;
}

sub checkLogout {
    my ( $self, $req ) = @_;
    if ( defined $req->param('logout') ) {
        $req->data->{nofail} = 1;
        $req->steps(
            [ @{ $self->beforeLogout }, 'authLogout', 'deleteSession' ] );
    }
    return PE_OK;
}

sub checkUnauthLogout {
    my ( $self, $req ) = @_;
    if ( defined $req->param('logout') ) {
        $self->_unauthLogout($req);
        $req->steps( [ 'controlUrl', [ returnPE => PE_LOGOUT_OK ] ] );
    }
    return PE_OK;
}

sub returnPE {
    my ( $self, $req, $code ) = @_;

    return $code;
}

sub eventLogout {
    my ( $self, $req, $msg ) = @_;
    bless $req, 'Lemonldap::NG::Portal::Main::Request';
    $self->logger->debug("Receive a logout event");
    $self->processHook( $req, 'eventLogout', $msg );
    if ( $msg->{id} ) {
        $self->logger->debug(" -> logout asked for $msg->{id}");
        if ( my $session = HANDLER->retrieveSession( $req, $msg->{id} ) ) {
            $req->sessionInfo( $req->userData($session) );
            $req->id( $session->{_session_id} );
            $req->pdata( {} );
            $self->do( $req,
                [ @{ $self->beforeLogout }, 'authLogout', 'deleteSession' ],
                1 );
        }
        else {
            $self->logger->debug('Session not found');
            $self->_unauthLogout($req);
        }
    }
    else {
        $self->logger->debug('Logout event without id');
        $self->_unauthLogout($req);
    }
}

sub checkCancel {
    my ( $self, $req ) = @_;
    if ( $req->param('cancel') ) {
        $self->logger->debug('Cancel called, run authCancel calls');
        $req->mustRedirect(1);
        $req->steps( [ @{ $self->authCancel }, [ returnPE => PE_OK ] ] );
        return PE_OK;
    }
    return PE_OK;
}

sub authLogout {
    my ( $self, $req ) = @_;
    my $res = $self->_authentication->authLogout($req);
    $self->logger->debug('Cleaning pdata');
    my $tmp = $req->pdata->{keepPdata} //= [];
    foreach my $k ( keys %{ $req->pdata } ) {
        delete $req->pdata->{$k} unless ( grep { $_ eq $k } @$tmp );
    }
    $req->pdata->{keepPdata} = $tmp if @$tmp;
    return $res;
}

# Delete the current SSO session
#
# Callers holding a storage identifier instead of a session one may ask for it
# using [ 'deleteSession', rawSessionId => 1 ] as step
sub deleteSession {
    my ( $self, $req, %args ) = @_;
    if ( my $id = $req->id || $req->userData->{_session_id} ) {
        my $apacheSession = $self->getApacheSession( $id,
            ( $args{rawSessionId} ? ( hashStore => 0 ) : () ) );
        unless ($apacheSession) {
            $self->logger->debug("Session $id already deleted");
            return PE_OK;
        }
        unless ( $self->_deleteSession( $req, $apacheSession ) ) {
            $self->logger->error("Unable to delete session $id");
            $self->logger->error( $apacheSession->error );
            return PE_ERROR;
        }
        else {
            $self->logger->debug("Session $id deleted from global storage");
        }
    }

    # Merge logoutServices from user context (for example CAS logoutServices
    # url) and from global configuration
    if ( $self->conf->{logoutServices}
        and %{ $self->conf->{logoutServices} } )
    {

        # Initialize logoutServices (if not already done)
        $req->data->{logoutServices} ||= {};
        $req->data->{logoutServices} = {
            %{ $req->data->{logoutServices} },
            %{ $self->conf->{logoutServices} }
        };
    }

    # Collect logout services and build hidden iFrames
    if ( $req->data->{logoutServices}
        and %{ $req->data->{logoutServices} } )
    {

        $self->logger->debug("Create iFrames to forward logout to services");

        $req->info(
            $self->loadTemplate(
                $req, 'simpleInfo',
                params => { trspan => 'logoutFromOtherApp' }
            )
        );

        foreach ( keys %{ $req->data->{logoutServices} } ) {
            my $logoutServiceUrl = $req->data->{logoutServices}->{$_};

            $self->logger->debug("Find logout service $_ ($logoutServiceUrl)");

            my $src =
              HTML::Entities::encode_entities( $logoutServiceUrl, q{<>&"'} );
            my $alt = HTML::Entities::encode_entities( $_, q{<>&"'} );
            my $iframe =
                qq'<iframe src="$src" alt="$alt"'
              . ' marginwidth="0" marginheight="0" scrolling="no"'
              . ' class="hiddenFrame" width="0" height="0"'
              . ' frameborder="0"></iframe>';

            $req->info($iframe);
        }

        # Redirect on logout page if no other target defined
        if ( !$req->urldc and !$req->postUrl ) {
            $self->logger->debug('No other target defined, redirect on logout');
            $req->urldc( $self->buildUrl( $req->portal, { logout => 1 } ) );
        }
    }
    $req->userData( {} );

    # Redirect or Post if asked by authLogout
    if ( $req->postUrl ) {
        $req->steps( ['autoPost'] );
        return PE_OK;
    }

    if ( $req->urldc and $req->urldc ne $req->portal ) {
        $req->steps( [] );
        return PE_REDIRECT;
    }

    # If logout redirects to another URL, just remove next steps for the
    # request so autoRedirect will be called
    if ( $req->{urldc} and $req->{urldc} ne $req->portal ) {
        $req->steps( [] );
        return PE_OK;
    }

    # You can use the _continueLogout variable to continue the current flow
    # after deleteSession
    return PE_OK if $req->data->{_continueLogout};

    # Else display "error"
    return PE_LOGOUT_OK;
}

# Check value to detect XSS attack
# @param name Parameter name
# @param value Parameter value
# @return 1 if attack detected, 0 else
sub checkXSSAttack {
    my ( $self, $name, $value ) = @_;

    # Empty values are not bad
    return 0 unless $value;

    # Test value
    $value =~ s/\%25/\%/g;
    if ( $value =~ m/(?:\0|<|'|"|`|\%(?:00|3C|22|27))/ ) {
        $self->logger->error(
            "XSS attack detected (param: $name | value: $value)");
        return $self->conf->{checkXSS};
    }
    return 0;
}

# Relaxed version that doesn't look at URL escaped character
# This is meant to be used for checking urldc until we find a better solution
sub checkXSSAttackUrldc {
    my ( $self, $name, $value ) = @_;

    # Empty values are not bad
    return 0 unless $value;

    # Test value
    if ( $value =~ m/(?:\0|<|'|"|`)/ ) {
        $self->userLogger->error(
            "XSS attack detected (param: $name | value: $value)");
        return $self->conf->{checkXSS};
    }
    return 0;
}

# Second block: auth process (call auth or userDB object)
# -------------------------------------------------------

sub extractFormInfo {
    my ( $self, $req ) = @_;
    return PE_ERROR unless ( $self->_authentication );
    my $ret = $self->_authentication->extractFormInfo($req);
    if ( $ret == PE_OK and not( $req->user or $req->continue ) ) {
        $self->logger->error(
            'Authentication module succeed but has not set $req->user');
        return PE_ERROR;
    }
    elsif ( $ret == PE_FIRSTACCESS
        and $req->cookies->{ $self->conf->{cookieName} } )
    {
        $req->addCookie(
            $self->genDomainCookie(
                $req,
                name    => $self->conf->{cookieName},
                value   => 0,
                secure  => $self->conf->{securedCookie},
                expires => 'Wed, 21 Oct 2015 00:00:00 GMT'
            )
        );
        if ( $self->conf->{portalErrorOnExpiredSession} ) {
            $ret = PE_SESSIONEXPIRED;
        }
    }
    return $ret;
}

sub getUser {
    my ( $self, $req, %args ) = @_;
    return PE_ERROR unless ( $self->_userDB );
    return $self->_userDB->getUser( $req, %args );
}

sub findUser {
    my ( $self, $req, %args ) = @_;
    return PE_ERROR unless ( $self->_userDB );
    return $self->_userDB->findUser( $req, %args );
}

sub authenticate {
    my ( $self, $req ) = @_;
    my $ret = $req->authResult( $self->_authentication->authenticate($req) );
    $self->logger->debug( " -> authResult = " . $req->authResult );
    return $ret if $ret == PE_OK;

    # Store failed login into history
    $req->steps( [
            'setSessionInfo',           'setMacros',
            'setPersistentSessionInfo', 'storeHistory',
            @{ $self->afterData },      [ returnPE => PE_BADCREDENTIALS ],
        ]
    );

    # Ignore result, process will end at least with PE_BADCREDENTIALS
    my $tmp = $self->process($req);
    $ret = $tmp if ( $tmp == PE_WAIT );
    return $ret;
}

# Third block: Session data providing
# -----------------------------------

sub setAuthSessionInfo {
    my ( $self, $req ) = @_;
    $req->{sessionInfo}->{_lastAuthnUTime} = time();
    my $ret = $self->_authentication->setAuthSessionInfo($req);
    if ( $ret == PE_OK
        and not( defined $req->sessionInfo->{authenticationLevel} ) )
    {
        $self->logger->error('Authentication level is not set by auth module');
    }
    return $ret;
}

sub setSessionInfo {
    my ( $self, $req ) = @_;

    # Set _user
    $req->{sessionInfo}->{_user} //= $req->user;

    # Get the current user module
    $req->{sessionInfo}->{_auth}   = $self->getModule( $req, "auth" );
    $req->{sessionInfo}->{_userDB} = $self->getModule( $req, "user" );

    # Store IP address from remote address or X-FORWARDED-FOR header
    $req->{sessionInfo}->{ipAddr} = $req->address;

    # Date and time
    if ( $self->conf->{updateSession} ) {
        $req->{sessionInfo}->{_updateTime} =
          strftime( "%Y%m%d%H%M%S", localtime() );
    }
    else {
        $req->{sessionInfo}->{_utime} ||= time();
        $req->{sessionInfo}->{_startTime} =
          strftime( "%Y%m%d%H%M%S", localtime() );
        $req->{sessionInfo}->{_lastSeen} = time()
          if $self->conf->{timeoutActivity};
    }

    # Currently selected language
    $req->{sessionInfo}->{_language} = $self->getLanguage($req);

    # Store URL origin in session
    $req->{sessionInfo}->{_url} = $req->{urldc};

    # Share sessionInfo with underlying handler (needed for safe jail)
    $req->userData( $req->sessionInfo );

    # Call UserDB setSessionInfo
    return $self->_userDB->setSessionInfo($req);
}

sub setMacros {
    my ( $self, $req ) = @_;
    foreach ( sort keys %{ $self->_macros } ) {
        $req->{sessionInfo}->{$_} =
          $self->_macros->{$_}->( $req, $req->sessionInfo );
    }
    return PE_OK;
}

sub setGroups {
    my ( $self, $req ) = @_;
    return $self->_userDB->setGroups($req);
}

sub setPersistentSessionInfo {
    my ( $self, $req ) = @_;

    my $key = $req->{sessionInfo}->{ $self->conf->{whatToTrace} };

    return PE_OK unless ( $key and length($key) );

    my $persistentSession = $self->getPersistentSession($key);
    if ($persistentSession) {
        $self->logger->debug("Persistent session found for $key");
        foreach my $k ( keys %{ $persistentSession->data } ) {

            # Do not restore some parameters
            next if $k =~ /^_(?:utime|session_(?:u?id|kind))$/;
            $self->logger->debug("Restore persistent parameter $k");
            $req->{sessionInfo}->{$k} = $persistentSession->data->{$k};
        }
    }
    return PE_OK;
}

sub setLocalGroups {
    my ( $self, $req ) = @_;
    $req->{sessionInfo}->{groups}  //= '';
    $req->{sessionInfo}->{hGroups} //= {};
    foreach ( sort keys %{ $self->_groups } ) {
        if ( $self->_groups->{$_}->( $req, $req->sessionInfo ) ) {
            $req->{sessionInfo}->{groups} .=
              $self->conf->{multiValuesSeparator} . $_;
            $req->{sessionInfo}->{hGroups}->{$_}->{name} = $_;
        }
    }

    # Clear values separator at the beginning
    if ( $req->{sessionInfo}->{groups} ) {
        $req->{sessionInfo}->{groups} =~
          s/^$self->{conf}->{multiValuesSeparator}//o;
    }
    return PE_OK;
}

sub store {
    my ( $self, $req ) = @_;

    # Now, user is authenticated => inform handler
    $req->userData( $req->sessionInfo );

    # Create second session for unsecure cookie
    if ( $self->conf->{securedCookie} == 2 and !$req->refresh ) {
        my %infos = %{ $req->{sessionInfo} };
        $infos{_updateTime} = strftime( "%Y%m%d%H%M%S", localtime() );
        $self->logger->debug("Set _updateTime with $infos{_updateTime}");
        $infos{_httpSessionType} = 1;

        my $session2 = $self->getApacheSession( undef, info => \%infos );
        $self->logger->debug("Create second session for unsecured cookie");
        $req->{sessionInfo}->{_httpSession} = $session2->id;
        $self->logger->debug( " -> Cookie value: " . $session2->id );
    }

    # Fill session
    my $infos = {};
    foreach my $k ( sort keys %{ $req->{sessionInfo} } ) {
        next unless defined $req->{sessionInfo}->{$k};
        my $displayValue = $req->{sessionInfo}->{$k};
        $displayValue = '****' if isHiddenAttr( $self->conf, $k );
        $self->logger->debug("Store $displayValue in session key $k");
        $self->_dump($displayValue) if ref($displayValue);
        $infos->{$k} = $req->{sessionInfo}->{$k};
    }

    # Main session
    my $session = $self->getApacheSession(
        $req->id,
        hashStore => $req->data->{hashStore},
        force     => $req->{force},
        info      => $infos
    );
    return PE_APACHESESSIONERROR unless $session;

    # A session created by this request: no other node can hold it in its
    # cache yet, its cookie is not even sent (see updateSession)
    $req->data->{_createdSessionId} = $session->id unless $req->id;

    # Update current request
    $req->id( $session->id );
    unless ( $self->_sfEngine->searchForAuthorized2Fmodules($req) ) {
        $self->logger->debug(
            "No 2F module authorized -> Update current request");
        $req->{sessionInfo}->{_session_id}   = $session->{id};
        $req->{sessionInfo}->{_session_kind} = $session->{kind};
    }

    # Compute unsecured cookie value if needed
    if ( $self->conf->{securedCookie} == 3 and !$req->refresh ) {
        $req->{sessionInfo}->{_httpSession} =
          $self->conf->{cipher}->encryptHex( $req->id, "http" );
        $self->logger->debug( " -> Compute unsecured cookie value : "
              . $req->{sessionInfo}->{_httpSession} );
    }
    $req->refresh(0);
    return PE_OK;
}

sub buildCookie {
    my ( $self, $req ) = @_;
    if ( $req->id ) {
        $req->addCookie(
            $self->genDomainCookie(
                $req,
                name   => $self->conf->{cookieName},
                value  => $req->id,
                secure => $self->conf->{securedCookie},
                $self->conf->{cookieExpiration}
                ? ( max_age => $self->conf->{cookieExpiration} )
                : (),
            )
        );
        if ( $self->conf->{securedCookie} >= 2 ) {
            $req->addCookie(
                $self->genDomainCookie(
                    $req,
                    name   => $self->conf->{cookieName} . "http",
                    value  => $req->{sessionInfo}->{_httpSession},
                    secure => 0,
                    $self->conf->{cookieExpiration}
                    ? ( max_age => $self->conf->{cookieExpiration} )
                    : (),
                )
            );
        }
    }
    my $ref = (
        %{ $req->{sessionInfo} }
        ? $req->{sessionInfo}
        : $req->userData
    );
    $req->data->{newAuth} = 1;

    my $whatToTrace = $ref->{ $self->conf->{whatToTrace} };
    if ( !$whatToTrace ) {
        $self->logger->error( "Could not obtain main identifier ("
              . $self->conf->{whatToTrace}
              . ") of user. Aborting authentication" );
        return PE_ERROR;

    }

    $self->auditLog(
        $req,
        message => (
                "User $whatToTrace "
              . " successfully authenticated at level $ref->{authenticationLevel}"
        ),
        code  => "AUTHENTICATED",
        user  => $whatToTrace,
        level => $ref->{authenticationLevel},
    );
    return PE_OK;
}

sub secondFactor {
    my ( $self, $req ) = @_;
    return $self->_sfEngine->run($req);
}

sub storeHistory {
    my ( $self, $req ) = @_;
    if ( $self->conf->{loginHistoryEnabled} ) {
        $self->registerLogin($req);
    }
    return PE_OK;
}

# This method returns the domain for a new cookie
# In modern browsers:
# - an empty value means the cookie is only valid on the portal itself
# - in other situations, the cookie is sent to all subdomains
#   and a leading dot is added for compatibility
sub getCookieDomain {
    my ( $self, $req ) = @_;

    if ( my $domain = $self->conf->{domain} ) {
        if ( $domain eq '#PORTALDOMAIN#' ) {
            my $host = URI->new( $req->portal )->host;
            return $host =~ s/^([^\.]*)//r;
        }
        elsif ( $domain eq '#PORTAL#' ) {
            my $host = URI->new( $req->portal )->host;
            return ".$host";
        }
        else {
            return $domain =~ s/^(?!\.)/./r;
        }
    }
    return;
}

1;
