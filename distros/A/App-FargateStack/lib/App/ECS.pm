package App::ECS;

use strict;
use warnings;

use App::FargateStack::Constants;
use CLI::Simple::Utils qw(choose);

use Amazon::API::ECS;
use Carp;
use English qw(-no_match_vars);
use JSON;
use Scalar::Util qw(reftype);
use List::Util qw(all pairs);

use parent qw(App::Command);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(
  qw(
    cluster_name
    ec2
    listener_arn
    log_group
    security_group
    service_name
    subnet_ids
  )
);

########################################################################
sub _api_class { return 'Amazon::API::ECS'; }
########################################################################

########################################################################
sub cluster_exists {
########################################################################
  my ( $self, $cluster_name ) = @_;

  $cluster_name //= $self->get_cluster_name;

  my $clusters = $self->describe_clusters( $cluster_name, 'clusters' );
  $self->check_result( message => 'ERROR: could not describe cluster: [%s]', $cluster_name );

  my ($cluster) = grep { $_->{status} eq 'ACTIVE' } @{ $clusters // [] };

  return $cluster ? $cluster->{clusterArn} : undef;
}

########################################################################
sub create_cluster {
########################################################################
  my ( $self, $name ) = @_;

  $name //= $self->get_cluster_name;

  return $self->_request( 'CreateCluster', { clusterName => $name } );
}

########################################################################
sub delete_service {
########################################################################
  my ( $self, $cluster_name, $service_name, $force ) = @_;

  $cluster_name //= $self->get_cluster_name;
  $force        //= 1;

  croak 'usage: delete_service(cluster-name, service-name)'
    if !$cluster_name || !$service_name;

  return $self->_request( 'DeleteService',
    { cluster => $cluster_name, service => $service_name, force => $force ? JSON::true : JSON::false } );
}

########################################################################
sub describe_services {
########################################################################
  my ( $self, %args ) = @_;

  my ( $cluster_name, $service_name, $query ) = @args{qw(cluster_name service_name query)};

  croak 'usage: describe_services(cluster-name, service-name, [query])'
    if !$cluster_name || !$service_name;

  return $self->_request( 'DescribeServices', { cluster => $cluster_name, services => [$service_name] }, $query );
}

########################################################################
sub list_tasks {
########################################################################
  my ( $self, @args ) = @_;

  my ( $cluster_name, $query, $desired_status ) = choose {
    return @args
      if !ref $args[0];

    return @{ $args[0] }{qw(cluster_name query desired_status)};
  };

  croak 'usage: list_tasks(cluster-name)'
    if !$cluster_name;

  return $self->_request(
    'ListTasks',
    { cluster => $cluster_name,
      $desired_status ? ( desiredStatus => $desired_status ) : (),
    },
    $query
  );
}

########################################################################
sub stop_task {
########################################################################
  my ( $self, $cluster_name, $task_arn, $query ) = @_;

  croak 'usage: stop_task(cluster-name, task-arn)'
    if !$cluster_name || !$task_arn;

  return $self->_request( 'StopTask', { cluster => $cluster_name, task => $task_arn }, $query );
}

########################################################################
sub describe_tasks {
########################################################################
  my ( $self, $cluster_name, $task_arn, $query ) = @_;

  croak 'usage: describe_tasks(cluster-name, task-arn, [query])'
    if !$cluster_name || !$task_arn;

  my $tasks = ref $task_arn ? $task_arn : [$task_arn];

  return $self->_request( 'DescribeTasks', { cluster => $cluster_name, tasks => $tasks }, $query );
}

########################################################################
sub describe_task_definition {
########################################################################
  my ( $self, $task, $query ) = @_;

  croak 'usage: describe_task_definition(task, [query])'
    if !$task;

  return $self->_request( 'DescribeTaskDefinition', { taskDefinition => $task }, $query );
}

########################################################################
sub describe_clusters {
########################################################################
  my ( $self, $cluster_name, $query ) = @_;

  $cluster_name //= $self->get_cluster_name;

  return $self->_request( 'DescribeClusters', { clusters => [$cluster_name] }, $query );
}

########################################################################
sub register_task_definition {
########################################################################
  my ( $self, $task_definition ) = @_;

  croak 'usage: register_task_definition(task-definition-file)'
    if !$task_definition || !-s $task_definition;

  open my $fh, '<:raw', $task_definition
    or croak sprintf 'could not read task definition [%s]: %s', $task_definition, $OS_ERROR;

  local $INPUT_RECORD_SEPARATOR;
  my $parameters = decode_json(<$fh>);

  close $fh;

  croak 'task definition must be a JSON object'
    if !ref $parameters || reftype($parameters) ne 'HASH';

  return $self->_request( 'RegisterTaskDefinition', $parameters );
}

########################################################################
sub run_task {
########################################################################
  my ( $self, %args ) = @_;

  my $network = $args{network_configuration};
  $network = decode_json($network)
    if defined $network && !ref $network;

  return $self->_request_with_role_retry(
    'RunTask',
    { cluster              => $args{cluster},
      taskDefinition       => $args{task_definition},
      networkConfiguration => $network,
      launchType           => 'FARGATE',
    }
  );
}

########################################################################
sub _request_with_role_retry {
########################################################################
  my ( $self, $operation, $parameters ) = @_;

  my $result = $self->_request( $operation, $parameters );

  foreach my $delay ( 5, 10, 20, 40 ) {
    return $result
      if defined $result;

    my $error = $self->get_error // q{};

    # Retry only an explicit ECS rejection, never an ambiguous launch failure.
    return $result
      if $error !~ /API[ ]ERROR\(400\)/xsm
      || $error !~ /"__type"\s*:\s*"ClientException"/xsm
      || $error !~ /ECS[ ]was[ ]unable[ ]to[ ]assume[ ]the[ ]role/xsm;

    $self->get_logger->warn( sprintf 'ecs: %s could not assume role; possible IAM propagation delay, retrying in %d seconds',
      $operation, $delay );

    $self->_role_retry_wait($delay);
    $result = $self->_request( $operation, $parameters );
  }

  return $result;
}

########################################################################
sub _role_retry_wait {
########################################################################
  my ( $self, $delay ) = @_;

  sleep $delay;

  return;
}

########################################################################
sub wait_tasks_stopped {
########################################################################
  my ( $self, $cluster_name, $task_arn ) = @_;

  my $tasks = ref $task_arn ? $task_arn : [$task_arn];

  croak 'usage: wait_tasks_stopped(cluster-name, task-arn)'
    if !$cluster_name || !$task_arn || !@{$tasks};

  for ( 1 .. 100 ) {
    my $result = $self->describe_tasks( $cluster_name, $tasks );
    $self->check_result( message => 'ERROR: could not describe tasks while waiting' );

    my @described = @{ $result->{tasks} // [] };

    return $TRUE
      if @described == @{$tasks} && all { $_->{lastStatus} eq 'STOPPED' } @described;

    sleep 6;
  }

  $self->set_last_result(q{});
  $self->set_error('Timed out waiting for ECS tasks to stop');
  $self->set_error_code(1);

  return;
}

########################################################################
sub list_clusters {
########################################################################
  my ( $self, $query ) = @_;

  return $self->_request( 'ListClusters', {}, $query );
}

########################################################################
sub list_services {
########################################################################
  my ( $self, $cluster_name, $query ) = @_;

  $cluster_name //= $self->get_cluster_name;

  return $self->_request( 'ListServices', { cluster => $cluster_name }, $query );
}

########################################################################
sub delete_cluster {
########################################################################
  my ( $self, $cluster_name ) = @_;

  return $self->_request( 'DeleteCluster', { cluster => $cluster_name } );
}

########################################################################
sub list_task_definitions {
########################################################################
  my ( $self, $family_prefix, $query, $status ) = @_;

  return $self->_request( 'ListTaskDefinitions',
    { $family_prefix ? ( familyPrefix => $family_prefix ) : (), $status ? ( status => $status ) : () }, $query );
}

########################################################################
sub deregister_task_definition {
########################################################################
  my ( $self, $task_definition, $query ) = @_;

  croak 'usage: deregister_task_definition(task-definition, [query])'
    if !$task_definition;

  return $self->_request( 'DeregisterTaskDefinition', { taskDefinition => $task_definition }, $query );
}

########################################################################
sub delete_task_definitions {
########################################################################
  my ( $self, $task_definitions, $skip_deregister ) = @_;

  croak "usage: delete_task_definitions(task-definitions, [options])\n"
    if !$task_definitions;

  if ( !ref $task_definitions ) {
    $task_definitions = [$task_definitions];
  }

  my @task_definition_list = @{$task_definitions};

  # ECS requires deregistration before deletion
  foreach my $def ( $skip_deregister ? () : @task_definition_list ) {
    my $result = $self->deregister_task_definition($def);

    croak sprintf "ERROR: could not deregister: [%s]\n%s", $def, $self->get_error
      if !$result;
  }

  while ( my @batch = splice @task_definition_list, 0, 10 ) {
    my $list = join q{,}, @batch;

    my $result = $self->_request( 'DeleteTaskDefinitions', { taskDefinitions => \@batch } );

    croak sprintf "ERROR: could not delete task definitions: [%s]\n%s", $list, $self->get_error
      if !$result;

    croak sprintf 'ERROR: ECS could not delete task definitions: %s', encode_json( $result->{failures} )
      if @{ $result->{failures} // [] };
  }

  return;
}

########################################################################
sub create_service {
########################################################################
  my ( $self, %args ) = @_;

  my ( $service_name, $cluster_name, $task_definition, $desired_count, $public_ip )
    = @args{qw(service_name cluster_name task_definition desired_count public_ip)};

  $cluster_name  //= $self->get_cluster_name;
  $desired_count //= 1;

  my ( $subnets, $security_groups ) = @args{qw(subnets security_groups)};

  croak "subnets is required and must be an array\n"
    if !$subnets || reftype($subnets) ne 'ARRAY';

  croak "security_groups is required and must be an array\n"
    if !$security_groups || reftype($security_groups) ne 'ARRAY';

  croak "no security groups defined\n"
    if !@{$security_groups};

  croak "service-name is required\n"
    if !$service_name;

  my $network_configuration = {
    awsvpcConfiguration => {
      subnets        => $subnets,
      securityGroups => $security_groups,
      assignPublicIp => $public_ip ? 'ENABLED' : 'DISABLED',
    }
  };

  my ( $target_group_arn, $container_name, $container_port ) = @args{qw(target_group_arn container_name container_port)};

  $container_port //= $DEFAULT_PORT;

  my $load_balancers;

  if ($target_group_arn) {
    $load_balancers = [
      { targetGroupArn => $target_group_arn,
        containerName  => $container_name,
        containerPort  => $container_port,
      }
    ];
  }

  return $self->_request_with_role_retry(
    'CreateService',
    { cluster              => $cluster_name,
      serviceName          => $service_name,
      taskDefinition       => $task_definition,
      desiredCount         => $desired_count,
      launchType           => 'FARGATE',
      networkConfiguration => $network_configuration,
      $load_balancers ? ( loadBalancers => $load_balancers ) : (),
    }
  );
}

########################################################################
sub update_service {
########################################################################
  my ( $self, %args ) = @_;

  my ( $cluster_name, $service_name, $task_definition, $force, $desired_count, $query )
    = @args{qw(cluster_name service_name task_definition force desired_count query)};

  $cluster_name //= $self->get_cluster_name;
  $service_name //= $self->get_service_name;

  return $self->_request(
    'UpdateService',
    { cluster => $cluster_name,
      service => $service_name,
      defined $desired_count ? ( desiredCount       => $desired_count )   : (),
      $task_definition       ? ( taskDefinition     => $task_definition ) : (),
      $force                 ? ( forceNewDeployment => JSON::true )       : (),
    },
    $query
  );
}

########################################################################
sub list_tags {
########################################################################
  my ( $self, $arn ) = @_;

  return $self->_request( 'ListTagsForResource', { resourceArn => $arn }, 'tags' );
}

########################################################################
sub tag_resource {
########################################################################
  my ( $self, $arn, @tags ) = @_;

  croak 'tags must be supplied as key/value pairs'
    if @tags % 2;

  my $tags = [ map { { key => $_->[0], value => $_->[1] } } pairs @tags ];

  return $self->_request( 'TagResource', { resourceArn => $arn, tags => $tags } );
}

1;
