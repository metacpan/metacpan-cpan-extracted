package App::FargateStack::Builder::Service;

use strict;
use warnings;

use Carp;
use Data::Dumper;
use English qw(-no_match_vars);

use App::FargateStack::Constants;

use Role::Tiny;

########################################################################
sub get_deployed_service_names {
########################################################################
  my ($self) = @_;

  my ( $cluster, $dryrun ) = $self->common_args(qw(cluster dryrun));

  my $ecs          = $self->fetch_ecs;
  my $cluster_name = $cluster->{name};

  # A new cluster is not created during plan.
  return {}
    if $dryrun && !$ecs->cluster_exists($cluster_name);

  my $services = $ecs->list_services( $cluster_name, 'serviceArns' );
  $ecs->check_result( message => 'ERROR: could not list services for cluster: [%s]', $cluster_name );

  return { map { ( ( split m{/}xsm, $_ )[-1] => 1 ) } @{ $services // [] } };
}

########################################################################
sub build_service {
########################################################################
  my ( $self, $service_name, $desired_count ) = @_;

  my ( $config, $dryrun, $tasks, $cluster ) = $self->common_args(qw(config dryrun tasks cluster));

  my $ecs = $self->fetch_ecs;

  my $services         = $self->get_deployed_service_names;
  my @desired_services = $service_name ? ($service_name) : keys %{$tasks};

  $self->log_warn( 'service: creating %d service(s) [%s]', scalar(@desired_services), join q{,}, @desired_services );

  my $public_ip = $FALSE;

  foreach my $task_name (@desired_services) {
    my $task               = $tasks->{$task_name};
    my $autoscaling_config = $self->has_task_autoscaling($task_name) ? $self->_autoscaling_config($task_name) : undef;

    if ( exists $services->{$task_name} ) {
      $self->get_logger->info( sprintf 'service: [%s] already exists...skipping creation', $task_name );
    }
    else {
      my @vpc_subnets = $self->get_service_subnets( $task->{type} );

      $self->get_logger->info( sprintf 'service: creating service: [%s] with [%s] task(s) in subnets: [%s]...%s',
        $task_name, $desired_count, ( join q{,}, @vpc_subnets ), $dryrun );

      next
        if $dryrun;

      my $result = $ecs->create_service(
        service_name    => $task_name,
        container_name  => $task_name,
        cluster_name    => $config->{cluster}->{name},
        task_definition => $task->{family} // $task_name,
        desired_count   => $desired_count,
        subnets         => \@vpc_subnets,
        public_ip       => $public_ip,
        security_groups => [ $config->{security_groups}->{fargate}->{group_id} ],
        $task->{type} =~ /^https?$/xsm ? ( target_group_arn => $task->{target_group_arn} )   : (),
        $task->{container_port}        ? ( container_port   => 0 + $task->{container_port} ) : (),
      );

      $self->log_debug( sub { return Dumper( [ result => $result ] ); } );

      $ecs->check_result( { message => 'ERROR: could not create service: [%s], desired count: [%s]' },
        $task_name, $desired_count );
    }

    next
      if !$autoscaling_config;

    $self->_build_autoscaling( $task_name, $autoscaling_config );

    $self->update_config
      if !$dryrun;
  }

  return;
}

########################################################################
# Best Practice: if we have are an HTTP service we should put the task in the same
# AZs as the ALB
########################################################################
sub get_service_subnets {
########################################################################
  my ( $self, $type ) = @_;

  my ( $config, $alb ) = $self->common_args(qw(config alb));

  my $alb_arn = defined $alb && $alb->{arn};

  if ( $alb_arn && $type =~ /^https?/xsm ) {
    $self->get_logger->warn('service: service will be placed in the same AZs as load balancer.');
    return $self->get_task_subnets($alb_arn);
  }

  # this is for tasks and services other than HTTP or HTTPS
  my @subnets = @{ $self->get_subnets->{private} // [] };

  croak 'ERROR: services require at least one private subnet'
    if !@subnets;

  return @subnets[ 0 .. ( $#subnets > 0 ? 1 : 0 ) ];
}

########################################################################
sub get_task_subnets {
########################################################################
  my ( $self, $alb_arn ) = @_;

  # fetch ALB AZs
  my $elb = $self->fetch_elbv2;

  my $alb = $elb->describe_load_balancer($alb_arn);

  $elb->check_result( message => 'ERROR: could not describe load balancer: [%s]', $alb_arn );

  croak sprintf 'ERROR: load balancer [%s] not found', $alb_arn
    if !$alb;

  my $az_names = [ map { $_->{ZoneName} } @{ $alb->{AvailabilityZones} // [] } ];

  # fetch AZs of private subnets
  my $ec2 = $self->fetch_ec2;

  my $private_subnets = $self->get_config->{subnets}->{private} // [];

  croak 'ERROR: HTTP/HTTPS services require private subnets'
    if !@{$private_subnets};

  my $result = $ec2->describe_subnets(
    { subnets => $private_subnets,
      query   => 'Subnets'
    }
  );

  $ec2->check_result( message => 'ERROR: could not describe subnets: [%s]', join q{,}, @{$private_subnets} );

  $self->log_debug( sub { return Dumper( [ subnet => $result ] ) } );

  my %subnets_by_zone = map { $_->{AvailabilityZone} => $_->{SubnetId} } @{$result};

  $self->log_debug( sub { return Dumper( [ subnets_by_zone => \%subnets_by_zone ] ) } );

  # Best practice: pick subnets whose AZs match the ALB's AZs, preserve order
  my @selected = grep {defined} @subnets_by_zone{ @{$az_names} };

  croak 'ERROR: no configured private task subnet matches the ALB Availability Zones'
    if !@selected;

  return @selected;
}

1;
