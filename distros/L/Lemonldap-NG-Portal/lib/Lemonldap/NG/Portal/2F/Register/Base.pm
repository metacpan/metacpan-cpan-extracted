# Base package for 2F Register modules
package Lemonldap::NG::Portal::2F::Register::Base;

use strict;
use Lemonldap::NG::Portal::Main::Constants ':all';
use Scalar::Util 'looks_like_number';
use Mouse;

our $VERSION = '2.24.0';

extends 'Lemonldap::NG::Portal::Main::Plugin';

has logo          => ( is => 'rw', default => '2f.png' );
has label         => ( is => 'rw' );
has authnLevel    => ( is => 'rw' );
has userCanRemove => ( is => 'rw' );

# 'type' field of stored _2fDevices
# Defaults to the last component of the package name
# But can be overriden by sfExtra
has type => (
    is      => 'rw',
    default => sub {
        ( split( '::', ref( $_[0] ) ) )[-1];
    }
);

has rule => (
    is      => 'rw',
    lazy    => 1,
    default => sub {
        return $_[0]->conf->{ $_[0]->prefix . '2fSelfRegistration' };
    }
);

has ott => (
    is      => 'rw',
    lazy    => 1,
    default => sub {
        my $ott =
          $_[0]->{p}->loadModule('Lemonldap::NG::Portal::Lib::OneTimeToken');
        $ott->timeout( $_[0]->{conf}->{sfLoginTimeout}
              || $_[0]->{conf}->{formTimeout} );
        return $ott;
    }
);

sub init {
    my ($self) = @_;

    # Set logo if overridden
    $self->logo( $self->conf->{ $self->prefix . "2fLogo" } )
      if $self->conf->{ $self->prefix . "2fLogo" };

    # Set label if provided, translation files will be used otherwise
    $self->label( $self->conf->{ $self->prefix . "2fLabel" } )
      if $self->conf->{ $self->prefix . "2fLabel" };

    $self->authnLevel( $self->conf->{ $self->prefix . "2fAuthnLevel" } )
      if $self->conf->{ $self->prefix . "2fAuthnLevel" };

    # Set whether the user can remove this registration
    $self->userCanRemove(
        $self->conf->{ $self->prefix . '2fUserCanRemoveKey' } )
      if $self->conf->{ $self->prefix . '2fUserCanRemoveKey' };

    return 1;
}

# Legacy
sub canUpdateSfa {
    my ( $self, $req ) = @_;
    $self->logger->warn(
            ref($self)
          . "::canUpdateSfa is deprecated,"
          . " this check is now performed by the 2F Engine,"
          . " you can remove it from your custom module" );

    return;
}

# Check characters and truncate SFA name if too long
# $name must be UTF-8 bytes, as returned by $req->param(), not a decoded
# character string. The returned name is UTF-8 bytes too.
sub checkNameSfa {
    my ( $self, $req, $type, $name ) = @_;

    $name ||= "My$type";

    # Request parameters are UTF-8 bytes: check and truncate characters, not
    # bytes, so that non-ASCII letters are accepted and the name is never cut
    # in the middle of a character (#3836)
    unless ( utf8::decode($name) and $name =~ /^[\w\s-]+$/ ) {
        $self->userLogger->error("$type name with bad character(s)");
        return;
    }
    $name = substr( $name, 0, $self->conf->{max2FDevicesNameLength} );

    # Back to UTF-8 bytes, like the other data stored in sessions
    utf8::encode($name);
    $self->logger->debug("Return $type name: $name");

    return $name;
}

# Update request with newly registered device
sub markRegistered {
    my ( $self, $req, $authnLevel ) = @_;
    $req->data->{_2fRegistered}                     = 1;
    $req->userData->{_2f}                           = $self->prefix;
    $req->userData->{registeredAuthenticationLevel} = $authnLevel
      // $self->authnLevel;
}

# Default run method, for modules that don't want to implement it themselves
sub run {
    my ( $self, $req, $action ) = @_;
    my $user = $req->userData->{ $self->conf->{whatToTrace} };
    return $self->errorResponse( $req, pe_status => PE_TOKENEXPIRED )
      unless $user;

    if ( $self->can('supportedActions')
        and my $actions = $self->supportedActions($req) )
    {
        if ( my $sub = $actions->{$action} ) {
            return $self->$sub($req);
        }
    }
    $self->logger->error( $self->prefix . "2f: unknown action ($action)" );
    return $self->errorResponse( $req, label => 'unknownAction' );
}

sub delete {
    my ( $self, $req ) = @_;
    my $user = $req->userData->{ $self->conf->{whatToTrace} };

    # Check if unregistration is allowed
    return $self->errorResponse( $req, label => 'notAuthorized' )
      unless $self->userCanRemove;

    $self->checkCsrf($req)
      or return $self->errorResponse( $req, label => 'csrfError' );

    my $epoch = $req->param('epoch');
    if ( !$epoch ) {
        $self->logger->error(
            $self->prefix . '2f: "epoch" parameter is missing' );
        return $self->errorResponse($req);
    }

    my $registration_state = { module => $self };

    my $h = $self->p->processHook( $req, 'sfDeleteDevice', $req->userData,
        $self->type, $epoch, $registration_state );

    if ( $h != PE_OK ) {

        # Return custom error label if defined by sfDeleteDevice hook
        my $errorLabel = $registration_state->{errorLabel}
          // 'sfDeleteDeviceHookError';
        $self->logger->error( $self->prefix
              . "2f: error in sfDeleteDevice hook: "
              . $errorLabel );
        return $self->errorResponse( $req, label => $errorLabel );
    }

    if ( $self->del2fDevice( $req, $req->userData, $self->type, $epoch ) ) {
        return $self->p->sendJSONresponse( $req, { result => 1 } );
    }
    else {
        $self->logger->error(
            $self->prefix . "2f: unable to delete device: 2FDeviceNotFound" );
        return $self->errorResponse( $req, label => '2FDeviceNotFound' );
    }
}

sub modify {
    my ( $self, $req ) = @_;
    my $user = $req->userData->{ $self->conf->{whatToTrace} };

    $self->checkCsrf($req)
      or return $self->errorResponse( $req, label => 'csrfError' );

    my $epoch = $req->param('epoch');
    if ( !$epoch ) {
        $self->logger->error(
            $self->prefix . '2f: "epoch" parameter is missing' );
        return $self->errorResponse($req);
    }
    my $label = $req->param('label');
    if ( !$label ) {
        $self->logger->error(
            $self->prefix . '2f: "label" parameter is missing', 400 );
        return $self->errorResponse($req);
    }

    # Same checks as for a new device: allowed characters and maximum length
    $label = $self->checkNameSfa( $req, $self->type, $label )
      or return $self->errorResponse( $req, label => 'badName', code => 200 );
    $self->logger->debug( "Modifying 2FA device with the label " . $label );
    if (
        $self->update2fDevice(
            $req,   $req->userData, $self->type, "epoch",
            $epoch, "name",         $label
        )
      )
    {
        return $self->p->sendJSONresponse( $req, { result => 1 } );
    }
    $self->logger->error( $self->prefix . "2f: device not found" );
    return $self->errorResponse( $req, label => '2FDeviceNotFound' );
}

sub failHtmlResponse {
    my ( $self, $req, $error ) = @_;
    my $uid = $req->userData->{ $self->conf->{whatToTrace} };

    my $pe;
    my $loglabel = $error;
    my $label    = $error;
    if ( looks_like_number($error) ) {
        $pe       = portalConsts->{$error};
        $loglabel = $pe;
        $label    = "PE" . $error;
    }

    $self->auditLog(
        $req,
        message => (
            $self->type . " 2F device registration failed for $uid : $loglabel"
        ),
        code => "2FA_DEVICE_REGISTRATION_FAILED",
        type => $self->prefix,
        ( $pe ? ( portal_error => $pe ) : ( error => $error ) ),
        user => $uid,
    );

    return $self->p->sendHtml(
        $req, 'error',
        params => {
            RAW_ERROR       => $label,
            AUTH_ERROR_TYPE => 'error',
        }
    );
}

sub failResponse {
    my ( $self, $req, $error, $code ) = @_;
    my $uid = $req->userData->{ $self->conf->{whatToTrace} };

    my $pe;
    my $loglabel = $error;
    my $label    = $error;
    if ( looks_like_number($error) ) {
        $pe       = portalConsts->{$error};
        $loglabel = $pe;
        $label    = "PE" . $error;
    }

    $self->auditLog(
        $req,
        message => (
            $self->type . " 2F device registration failed for $uid : $loglabel"
        ),
        code => "2FA_DEVICE_REGISTRATION_FAILED",
        type => $self->prefix,
        ( $pe ? ( portal_error => $pe ) : ( error => $error ) ),
        user => $uid,
    );

    $code ||= 500;
    return $self->sendJSONresponse( $req, { error => $label }, code => $code );
}

sub successResponse {
    my ( $self, $req, $info ) = @_;
    return $self->p->sendJSONresponse( $req, $info );
}

sub errorResponse {
    my ( $self, $req, %args ) = @_;

    my $code   = $args{code} || 400;
    my $status = $args{pe_status} // PE_ERROR;
    my $err    = "PE" . $status;
    if ( $args{label} ) {
        $err = $args{label};
    }
    return $self->sendJSONresponse( $req, { error => $err }, code => $code );
}

sub registerDevice {
    my ( $self, $req, $info, $device ) = @_;

    my $registration_state = {
        authenticationLevel => $self->authnLevel,
        module              => $self
    };

    my $h = $self->p->processHook( $req, 'sfRegisterDevice', $info, $device,
        $registration_state );
    return $h if ( $h != PE_OK );

    if ( $self->add2fDevice( $req, $info, $device ) ) {
        $self->markRegistered( $req,
            $registration_state->{authenticationLevel} );
        return PE_OK;
    }
    else {
        return PE_ERROR;
    }
}

sub checkCsrf {
    my ( $self, $req ) = @_;
    return $req->headers->header('X-CSRF-Check');
}

1;
