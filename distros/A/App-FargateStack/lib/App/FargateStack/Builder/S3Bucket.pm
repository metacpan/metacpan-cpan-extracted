package App::FargateStack::Builder::S3Bucket;

use strict;
use warnings;

use Carp;
use Data::Dumper;
use English qw(-no_match_vars);
use Scalar::Util qw(reftype);

use App::S3Api;
use App::FargateStack::Constants;
use App::FargateStack::Ownership qw(owner_tag retain_resource);

use Role::Tiny;

########################################################################
# Create an S3 bucket and provide IAM permissions for the Fargate role.
# YAML configuration syntax:
########################################################################
# bucket:
#   name: bucket-name
########################################################################
sub build_bucket {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;

  my $bucket = $config->{bucket};

  return
    if !$bucket || !$bucket->{name};

  retain_resource( $bucket, $TRUE );

  my $s3 = App::S3Api->new( %{ $self->get_global_options }, name => $bucket->{name} );

  my $dryrun = $self->get_dryrun;

  if ( $s3->bucket_exists ) {
    $self->get_logger->info( sprintf 'bucket: [%s] exists skipping...', $bucket->{name} );

    $self->inc_existing_resources( bucket => $bucket->{name} );
  }
  else {
    $self->inc_required_resources( bucket => $bucket->{name} );

    $self->get_logger->info( sprintf 'bucket: [%s] will be created...%s', $bucket->{name}, $dryrun );

    if ( !$dryrun ) {
      $s3->create_bucket( undef, tags => { CreatedBy => owner_tag($config) } );
    }
  }

  return $TRUE;
}

########################################################################
sub add_bucket_policy {
########################################################################
  my ($self) = @_;

  my $bucket = $self->get_config->{bucket};

  my ( $readonly, $name, $paths ) = @{$bucket}{qw(readonly name paths)};

  $readonly //= $FALSE;
  $paths = ['*']
    if !exists $bucket->{paths};

  croak 'ERROR: bucket.paths must be an array of object patterns'
    if !ref $paths || reftype($paths) ne 'ARRAY';

  foreach my $path ( @{$paths} ) {
    croak 'ERROR: bucket.paths entries must be nonempty object patterns'
      if !defined $path || ref $path || $path eq q{};
  }

  my $bucket_arn = sprintf $S3_BUCKET_ARN_TEMPLATE, $name;
  my $action     = $readonly ? ['s3:GetObject'] : [ 's3:GetObject', 's3:PutObject' ];

  my @resources = map { sprintf '%s/%s', $bucket_arn, $_ } @{$paths};

  # An explicit empty list grants listing only, not object access.
  return [
    @resources
    ? (
      { Effect   => 'Allow',
        Action   => $action,
        Resource => \@resources,
      }
      )
    : (),
    { Effect   => 'Allow',
      Action   => 's3:ListBucket',
      Resource => $bucket_arn,
    }
  ];
}

1;
