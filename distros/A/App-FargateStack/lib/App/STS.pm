package App::STS;

use strict;
use warnings;

use Amazon::API::STS;
use Carp;

use parent qw(App::Command);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

########################################################################
sub _api_class { return 'Amazon::API::STS'; }
########################################################################

########################################################################
sub _validate_query {
########################################################################
  my ( $self, $query ) = @_;

  croak sprintf 'Unsupported STS identity query: [%s]', $query
    if defined $query && length $query && $query !~ /\A(?:Account|Arn|UserId)\z/xsm;

  return;
}

########################################################################
sub _validate_response {
########################################################################
  my ( $self, $operation, $response ) = @_;

  foreach my $field (qw(Account Arn UserId)) {
    croak sprintf 'STS identity response missing %s', $field
      if !defined $response->{$field} || ref $response->{$field} || !length $response->{$field};
  }

  return;
}

########################################################################
sub get_caller_identity {
########################################################################
  my ( $self, $query ) = @_;

  return $self->_request( 'GetCallerIdentity', undef, $query );
}

1;
