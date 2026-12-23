# Self Yubikey registration
package Lemonldap::NG::Portal::2F::Register::Yubikey;

use strict;
use Mouse;
use JSON                                   qw(from_json to_json);
use Lemonldap::NG::Portal::Main::Constants qw(
  PE_BADOTP
  PE_FORMEMPTY
  PE_ERROR
  PE_OK
);

our $VERSION = '2.24.0';

extends 'Lemonldap::NG::Portal::2F::Register::Base';
with 'Lemonldap::NG::Portal::Lib::2fDevices';

# INITIALIZATION

has type     => ( is => 'rw', default => 'UBK' );
has prefix   => ( is => 'rw', default => 'yubikey' );
has logo     => ( is => 'rw', default => 'yubikey.png' );
has template => ( is => 'ro', default => 'yubikey2fregister' );
has welcome  => ( is => 'ro', default => 'clickOnYubikey' );

# RUNNING METHODS

# Main method

use constant supportedActions => {
    register => "register",
    modify   => "modify",
    delete   => "delete",
};

sub register {

    my ( $self, $req ) = @_;
    my $user = $req->userData->{ $self->conf->{whatToTrace} };

    # Like the other registration modules, require the header that only the
    # portal's JavaScript sends: a cross-site form cannot set it (#3884)
    return $self->failResponse( $req, 'csrfError', 400 )
      unless $self->checkCsrf($req);

    my $otp = $req->param('otp');
    my $UBKName =
      $self->checkNameSfa( $req, $self->type, $req->param('UBKName') );
    return $self->failResponse( $req, 'badName', 200 ) unless $UBKName;

    unless ( $otp
        and length($otp) > $self->conf->{yubikey2fPublicIDSize} )
    {
        return $self->failResponse( $req, PE_FORMEMPTY, 200 );
    }

    my $key = substr( $otp, 0, $self->conf->{yubikey2fPublicIDSize} );

    # Read existing 2F device(s)
    my @alldevices = $self->find2fDevicesByType( $req, $req->userData );

    # Search if the Yubikey is already registered
    if ( grep { $_->{_yubikey} eq $key } @alldevices ) {
        return $self->failResponse( $req, 'yourKeyIsAlreadyRegistered', 200 );
    }

    # The OTP must be valid, so that only the owner of the key can register
    # it (#3884)
    my $yubi = $self->_yubi;
    unless ($yubi) {
        $self->logger->error( $self->prefix
              . "2f: Yubikey 2F module is not loaded, unable to verify OTP" );
        return $self->failResponse( $req, PE_ERROR );
    }
    if ( $yubi->otp($otp) ne 'OK' ) {
        $self->userLogger->warn(
            $self->prefix . "2f: OTP verification failed for $user" );
        return $self->failResponse( $req, PE_BADOTP, 200 );
    }

    my $res = $self->registerDevice(
        $req,
        $req->userData,
        {
            _yubikey => $key,
            type     => $self->type,
            name     => $UBKName,
            epoch    => time()
        }
    );
    if ( $res == PE_OK ) {
        return $self->successResponse( $req, { result => 1 } );
    }
    else {
        $self->logger->debug( $self->prefix . "2f: unable to add device" );
        return $self->failResponse( $req, $res );
    }
}

# Yubico validation client of the Yubikey 2F module
sub _yubi {
    my ($self) = @_;
    my $m = $self->p->loadedModules->{'Lemonldap::NG::Portal::2F::Yubikey'};
    return $m ? $m->yubi : undef;
}

1;
