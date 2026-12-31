package App::ECR;

use strict;
use warnings;

use Amazon::API::ECR;

use parent qw(App::Command);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

########################################################################
sub _api_class { return 'Amazon::API::ECR'; }
########################################################################

########################################################################
sub describe_images {
########################################################################
  my ( $self, $repository_name, $query ) = @_;

  return $self->_request( 'DescribeImages', { repositoryName => $repository_name }, $query );
}

########################################################################
sub describe_repositories {
########################################################################
  my ( $self, $query ) = @_;

  return $self->_request( 'DescribeRepositories', {}, $query );
}

########################################################################
sub describe_repository {
########################################################################
  my ( $self, $repository_name ) = @_;

  return $self->_request( 'DescribeRepositories', { repositoryNames => [$repository_name] }, 'repositories', 0 );
}

########################################################################
sub create_repository {
########################################################################
  my ( $self, $repository_name ) = @_;

  return $self->_request( 'CreateRepository', { repositoryName => $repository_name }, 'repository' );
}

########################################################################
sub get_authorization_data {
########################################################################
  my ($self) = @_;

  # The native API can log response bodies at trace level. Never trace
  # an authorization token or retain it in the adapter's last result.
  my $level = $self->get_log_level;
  $self->set_log_level('error');

  my $data = $self->_request( 'GetAuthorizationToken', undef, 'authorizationData', 0 );

  $self->set_log_level($level);
  $self->set_last_result(q{});

  return $data;
}

########################################################################
sub describe_tagged_image {
########################################################################
  my ( $self, $repository_name, $tag ) = @_;

  return $self->_request( 'DescribeImages', { repositoryName => $repository_name, imageIds => [ { imageTag => $tag } ] },
    'imageDetails', 0 );
}

########################################################################
sub get_latest_image {
########################################################################
  my ( $self, $image ) = @_;

  # Strip the private ECR registry host, not the repository namespace.
  $image =~ s{\A\d{12}\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com(?:\.cn)?/}{}xsm;

  my ( $repository_name, $digest ) = split /@/xsm, $image, 2;

  if ( defined $digest ) {
    ($repository_name) = split /:/xsm, $repository_name, 2;

    my $images
      = $self->_request( 'DescribeImages', { repositoryName => $repository_name, imageIds => [ { imageDigest => $digest } ] },
      'imageDetails', 0 );

    return @{ $images // [] };
  }

  my ( $repository, $tag ) = split /:/xsm, $image, 2;

  my $images = $self->describe_tagged_image( $repository, $tag // 'latest' );

  return @{ $images // [] };
}

########################################################################
sub validate_images {
########################################################################
  my ( $self, @images ) = @_;

  foreach my $image (@images) {
    next if $self->get_latest_image($image);

    my $error = $self->get_error;

    if ($error) {
      warn sprintf "WARN: could not inspect ECR image [%s]: %s\n", $image, $error;
      next;
    }

    warn sprintf "WARN: image not found in ECR: [%s]\n", $image;
  }

  return;
}

1;
