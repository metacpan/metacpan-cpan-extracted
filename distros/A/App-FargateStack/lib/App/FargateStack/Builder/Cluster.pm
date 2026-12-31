package App::FargateStack::Builder::Cluster;

use strict;
use warnings;

use Carp;
use Data::Dumper;
use English qw(-no_match_vars);
use List::Util qw(any);

use App::FargateStack::Constants;
use App::FargateStack::Ownership qw(owner_tag);

use Role::Tiny;

########################################################################
sub build_fargate_cluster {
########################################################################
  my ($self) = @_;

  my ( $config, $cluster, $dryrun ) = $self->common_args(qw(config cluster dryrun));

  $cluster //= {};

  my $ecs = $self->fetch_ecs;

  my ( $cluster_name, $cluster_arn ) = @{$cluster}{qw(name arn)};

  if ( !$cluster_name || !$cluster_arn ) {
    $config->{cluster} //= $cluster;
    $cluster_name = $self->create_default('cluster-name');
    $cluster->{name} = $cluster_name;
  }

  ## - cluster exists? -
  if ( !$cluster_arn || !$self->get_cache ) {
    # - validate cluster arn
    $cluster_arn = $ecs->cluster_exists($cluster_name);
  }

  if ($cluster_arn) {
    $self->log_info( sprintf 'cluster: [%s] exists...%s', $cluster_name, $self->get_cache || 'skipping' );

    $self->inc_existing_resources( cluster => [$cluster_arn] );
    $cluster->{arn} = $cluster_arn;

    # A cluster with another name may not have been created by this stack.
    $self->tag_cluster($cluster_arn)
      if !$dryrun && $cluster_name eq $self->create_default('cluster-name');

    return;
  }

  ## - create cluster -
  $self->log_warn( sprintf 'cluster: [%s] will be created...%s', $cluster_name, $dryrun );

  $self->inc_required_resources(
    cluster => sub {
      my ($dryrun) = @_;
      return $dryrun ? "arn:???/$cluster_name" : $config->{cluster}->{arn};
    }
  );

  return
    if $dryrun;

  my $result = $ecs->create_cluster($cluster_name);
  $ecs->check_result( 'ERROR: could not create cluster [%s]', $cluster_name );

  $self->log_warn( sprintf 'cluster: [%s] created...', $cluster_name );

  $cluster->{arn} = $result->{cluster}->{clusterArn};

  $self->tag_cluster( $cluster->{arn} );

  return $TRUE;
}

########################################################################
# Identify the stack that owns the cluster. The stack works without the
# tag, so not being allowed to add it is only a warning.
########################################################################
sub tag_cluster {
########################################################################
  my ( $self, $cluster_arn ) = @_;

  my $ecs = $self->fetch_ecs;

  my $tags = $ecs->list_tags($cluster_arn);

  if ( !$ecs->get_error ) {
    return
      if any { ( $_->{key} // q{} ) eq 'CreatedBy' } @{ $tags // [] };

    my $owner = owner_tag( $self->get_config );

    $ecs->tag_resource( $cluster_arn, CreatedBy => $owner );

    if ( !$ecs->get_error ) {
      $self->log_info( 'cluster: tagged with CreatedBy=%s', $owner );
      return $TRUE;
    }
  }

  $self->log_warn( "cluster: could not tag cluster, continuing without the tag\n%s", $ecs->get_error );

  return;
}

########################################################################
sub add_ecr_policy {
########################################################################
  my ($self) = @_;

  my $tasks = $self->get_config->{tasks};

  my @repos;

  foreach my $task_name ( keys %{$tasks} ) {
    my $image = $self->resolve_image_name( $tasks->{$task_name}->{image} );
    if ( $image =~ m{/}xsm ) {
      ($image) = ( split m{/}xsm, $image )[-1];
    }

    my ( $name, $tag ) = split /:/xsm, $image;
    push @repos, sprintf $ECR_ARN_TEMPLATE, $self->get_region, $self->get_account, $name;
  }

  return (
    { Effect   => 'Allow',
      Action   => ['ecr:GetAuthorizationToken'],
      Resource => q{*}
    },
    { Effect   => 'Allow',
      Action   => [qw(ecr:BatchGetImage ecr:GetDownloadUrlForLayer ecr:BatchCheckLayerAvailability)],
      Resource => \@repos,
    }
  );
}

1;
