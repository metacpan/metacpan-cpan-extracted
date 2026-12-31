package App::FargateStack::Image;

use strict;
use warnings;

use CLI::Simple::Constants qw(:booleans);
use Carp;
use English qw(-no_match_vars);
use IPC::Open3 qw(open3);
use MIME::Base64 qw(decode_base64);
use Scalar::Util qw(reftype);

use Role::Tiny;

########################################################################
sub cmd_deploy_image {
########################################################################
  my ($self) = @_;

  my @args = $self->get_args;

  croak 'usage: deploy-image repository[:tag]'
    if @args != 1;

  my ( $repository, $tag ) = split /:/xsm, $args[0], 2;
  $tag //= 'latest';

  # Accept local image names and ECR namespaces, not registry URLs or digests.
  croak 'ERROR: expected a local image name (repository[:tag])'
    if !defined $repository
    || $repository !~ /\A[a-z0-9]+(?:[._-]+[a-z0-9]+)*(?:\/[a-z0-9]+(?:[._-]+[a-z0-9]+)*)*\z/xsm
    || $repository =~ /\A(?:[^\/]*[.][^\/]*|localhost)\//xsm
    || length($repository) < 2
    || length($repository) > 256
    || $tag !~ /\A[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}\z/xsm;

  croak 'ERROR: deploy-image requires Docker access; set AFS_DOCKER=1 for this invocation'
    if ( $ENV{AFS_CONTAINER} // q{} ) eq '1' && ( $ENV{AFS_DOCKER} // q{} ) ne '1' && !$self->get_dryrun;

  my $image = sprintf '%s:%s', $repository, $tag;

  my $sts     = $self->fetch_sts;
  my $account = $sts->get_caller_identity('Account');
  $sts->check_result( message => 'ERROR: could not determine AWS account' );

  croak 'ERROR: invalid AWS account ID'
    if !defined $account || $account !~ /\A[0-9]{12}\z/xsm;

  my $region = $self->get_region;
  $self->log_info( 'image: [%s] account [%s], region [%s]', $image, $account, $region );

  if ( $self->get_dryrun ) {
    $self->log_info('image: dry run; no repository or Docker changes');
    return $SUCCESS;
  }

  # Check the local image before creating any AWS resources.
  $self->_docker( undef, 'image', 'inspect', '--format', '{{.Id}}', $image );

  my $ecr  = $self->fetch_ecr;
  my $repo = $self->_image_repository( $ecr, $repository );

  my $uri = $repo->{repositoryUri} // q{};
  my ( $registry, $name ) = split m{/}xsm, $uri, 2;

  croak 'ERROR: invalid ECR repository URI or registry account'
    if !defined $name
    || $name ne $repository
    || ( $repo->{registryId} // q{} ) ne $account
    || $registry !~ /\A\Q$account\E[.]dkr[.]ecr[.]\Q$region\E[.]amazonaws[.]com(?:[.]cn)?\z/xsm;

  my $remote   = sprintf '%s:%s', $uri, $tag;
  my $password = $self->_image_password( $ecr, $registry );

  $self->_docker( "$password\n", 'login', '--username', 'AWS', '--password-stdin', $registry );
  $self->_docker( undef, 'tag', $image, $remote );
  $self->log_info( 'image: pushing [%s]', $remote );
  $self->_docker( undef, 'push', $remote );

  my $images = $ecr->describe_tagged_image( $repository, $tag );
  $ecr->check_result( message => 'ERROR: could not retrieve digest for [%s]', params => [$remote] );

  croak 'ERROR: expected exactly one published image'
    if !ref $images || reftype($images) ne 'ARRAY' || @{$images} != 1;

  my ($published) = @{$images};
  croak 'ERROR: invalid published image response'
    if !ref $published || reftype($published) ne 'HASH';

  my $digest = $published->{imageDigest} // q{};

  croak 'ERROR: invalid published image digest'
    if $digest !~ /\Asha256:[0-9a-f]{64}\z/xsm;

  print {*STDOUT} "$digest\n";

  return $SUCCESS;
}

########################################################################
sub _image_repository {
########################################################################
  my ( $self, $ecr, $name ) = @_;

  my $repositories = $ecr->describe_repository($name);
  my $exists       = $ecr->check_result(
    message => 'ERROR: could not describe repository [%s]',
    params  => [$name],
    regexp  => qr/RepositoryNotFoundException/xsm,
  );

  if ( !$exists ) {
    $self->log_info( 'image: creating repository [%s]', $name );

    my $repo = $ecr->create_repository($name);
    $ecr->check_result( message => 'ERROR: could not create repository [%s]', params => [$name] );

    croak 'ERROR: invalid create repository response'
      if !ref $repo || reftype($repo) ne 'HASH';

    return $repo;
  }

  croak 'ERROR: expected exactly one repository'
    if !ref $repositories || reftype($repositories) ne 'ARRAY' || @{$repositories} != 1;

  croak 'ERROR: invalid repository response'
    if !ref $repositories->[0] || reftype( $repositories->[0] ) ne 'HASH';

  return $repositories->[0];
}

########################################################################
sub _image_password {
########################################################################
  my ( $self, $ecr, $registry ) = @_;

  my $data = $ecr->get_authorization_data;
  $ecr->check_result( message => 'ERROR: could not retrieve ECR authorization data' );

  croak 'ERROR: invalid ECR authorization data'
    if !ref $data || reftype($data) ne 'ARRAY';

  my ($auth) = grep { ref $_ && reftype($_) eq 'HASH' && ( $_->{proxyEndpoint} // q{} ) eq "https://$registry" } @{$data};

  croak 'ERROR: no authorization data for target registry'
    if !$auth || !$auth->{authorizationToken} || ref $auth->{authorizationToken};

  my ( $user, $password ) = split /:/xsm, decode_base64( $auth->{authorizationToken} ), 2;

  croak 'ERROR: invalid ECR authorization token'
    if !defined $user || $user ne 'AWS' || !defined $password || !length $password || $password =~ /[\r\n]/xsm;

  return $password;
}

########################################################################
sub _docker {
########################################################################
  my ( $self, $input, @args ) = @_;

  # Execute Docker directly, not through a shell. Keep stdout reserved
  # for the digest; credentials are passed only through the child's stdin.
  local $SIG{PIPE} = 'IGNORE';

  my $pid     = open3( my $stdin, '>&STDERR', '>&STDERR', 'docker', @args );
  my $written = !defined $input || print {$stdin} $input;
  my $closed  = close $stdin;

  my $waited = waitpid $pid, 0;
  my $status = $CHILD_ERROR;

  croak sprintf 'ERROR: docker %s failed (status %d)', $args[0], $status
    if !$written || !$closed || $waited != $pid || $status;

  return;
}

1;
