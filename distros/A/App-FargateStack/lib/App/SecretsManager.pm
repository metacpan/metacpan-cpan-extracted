package App::SecretsManager;

use strict;
use warnings;

use Amazon::API::SecretsManager;
use JSON;

use parent qw(App::Command);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

########################################################################
sub _api_class { return 'Amazon::API::SecretsManager'; }
########################################################################

########################################################################
sub find_secret_arn {
########################################################################
  my ( $self, $secret_name ) = @_;

  # Secrets Manager's name filter matches prefixes. Select the exact name.
  my $secrets = $self->_request( 'ListSecrets', { Filters => [ { Key => 'name', Values => [$secret_name] } ] }, 'SecretList' );

  return
    if $self->get_error;

  my ($secret) = grep { $_->{Name} eq $secret_name } @{ $secrets // [] };

  my $arn = $secret ? $secret->{ARN} : undef;

  $self->set_last_result( JSON->new->allow_nonref->utf8->encode($arn) );

  return $arn;
}

1;
