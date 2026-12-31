package App::S3Api;

use strict;
use warnings;

use Amazon::Credentials;
use Amazon::S3::Lite 1.3.4;

use Role::Tiny::With;
with 'App::AWS';

use parent qw(App::Command);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(region profile name s3 s3_context));

########################################################################
sub _s3_client {
########################################################################
  my ($self) = @_;

  my $region    = $self->region;
  my $profile   = $self->get_no_profile ? undef : $self->profile;
  my $log_level = $self->get_log_level // 'info';
  my $context   = join qq{\0}, $region, $profile // q{}, $ENV{AWS_PROFILE} // q{}, $log_level;

  my $s3 = $self->get_s3;

  return $s3
    if $s3 && $context eq ( $self->get_s3_context // q{} );

  my %options = ( region => $region );
  $options{profile} = $profile
    if defined $profile;

  my $credentials = Amazon::Credentials->new(%options);

  $s3 = Amazon::S3::Lite->new(
    region      => $region,
    credentials => $credentials,
    log_level   => $log_level,
  );

  $self->set_s3($s3);
  $self->set_s3_context($context);

  return $s3;
}

########################################################################
sub bucket_exists {
########################################################################
  my ($self) = @_;

  # S3::Lite returns undef for a missing bucket and throws on other errors.
  # A bounded listing avoids requiring ListAllMyBuckets.
  my $result = $self->_s3_client->list_objects_v2( $self->get_name, max_keys => 1 );

  return defined $result ? 1 : 0;
}

########################################################################
sub create_bucket {
########################################################################
  my ( $self, $bucket_name, %options ) = @_;

  $bucket_name //= $self->get_name;

  return $self->_s3_client->create_bucket( $bucket_name, region => $self->region, %options );
}

########################################################################
sub get_bucket_tagging {
########################################################################
  my ( $self, %options ) = @_;

  return $self->_s3_client->get_bucket_tagging( $self->get_name, %options );
}

########################################################################
sub list_object_versions {
########################################################################
  my ( $self, %options ) = @_;

  return $self->_s3_client->list_object_versions( $self->get_name, %options );
}

########################################################################
sub delete_bucket {
########################################################################
  my ( $self, %options ) = @_;

  return $self->_s3_client->delete_bucket( $self->get_name, %options );
}

1;
