#!/usr/bin/env perl

use strict;
use warnings;

use App::ECS;
use English qw(-no_match_vars);
use File::Temp qw(tempfile);
use JSON;
use Test::More;

my ( @credentials, @clients, @calls );
my %responses;
my $error;

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %options ) = @_;

    push @credentials, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::ECS::new = sub {
    my ( $class, %options ) = @_;

    push @clients, \%options;

    return bless {}, $class;
  };

  foreach my $operation (
    qw(CreateCluster DescribeClusters ListClusters DeleteCluster ListTasks DescribeTasks RunTask StopTask
      DescribeTaskDefinition RegisterTaskDefinition ListTaskDefinitions DeregisterTaskDefinition DeleteTaskDefinitions
      ListServices DescribeServices CreateService UpdateService DeleteService TagResource)
    ) {
    no strict 'refs'; ## no critic
    *{"Amazon::API::ECS::$operation"} = sub {
      my ( $self, $parameters ) = @_;

      push @calls, [ $operation, $parameters ];

      die $error
        if $error;

      return $responses{$operation} // {};
    };
  }

  local *App::ECS::execute = sub { die 'unexpected AWS CLI invocation'; };
  local $ENV{AWS_PROFILE} = 'environment-profile';

  my $ecs = App::ECS->new( profile => 'sandbox', region => 'us-east-1', cluster_name => 'test-cluster' );

  subtest 'client and cluster requests' => sub {
    $responses{CreateCluster} = { cluster => { clusterArn => 'cluster-arn' } };
    is_deeply $ecs->create_cluster, $responses{CreateCluster}, 'create cluster response';
    is_deeply $calls[-1], [ CreateCluster => { clusterName => 'test-cluster' } ], 'create cluster request';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'credential selection';
    is $clients[-1]->{use_paginator}, 1, 'native pagination enabled';
    is $clients[-1]->{raise_error}, 1, 'API errors raised';
    is $clients[-1]->{print_error}, 0, 'API errors not printed twice';

    $responses{DescribeClusters} = { clusters => [ { clusterArn => 'cluster-arn', status => 'ACTIVE' } ] };
    is $ecs->cluster_exists, 'cluster-arn', 'active cluster';
    is_deeply $calls[-1], [ DescribeClusters => { clusters => ['test-cluster'] } ], 'describe cluster request';
    $responses{DescribeClusters} = { clusters => [], failures => [ { reason => 'MISSING' } ] };
    ok !defined $ecs->cluster_exists, 'missing cluster';
    ok $ecs->check_result, 'missing cluster is a successful API response';

    $responses{ListClusters} = { clusterArns => [qw(cluster-1 cluster-2)] };
    is_deeply $ecs->list_clusters('clusterArns'), $responses{ListClusters}->{clusterArns}, 'select aggregate result';
    is_deeply $calls[-1], [ ListClusters => {} ], 'list clusters request';
    is scalar @clients, 1, 'client reused';
    is_deeply decode_json( $ecs->get_last_result ), $responses{ListClusters}->{clusterArns}, 'JSON result retained';

    $ecs->set_profile('other-profile');
    $ecs->list_clusters;
    is $credentials[-1]->{profile}, 'other-profile', 'profile change';
    is scalar @clients, 2, 'client recreated';

    my $ambient = App::ECS->new( profile => 'ignored', no_profile => 1, region => 'us-west-2' );
    $ambient->list_clusters;
    is_deeply $credentials[-1], { region => 'us-west-2' }, 'ambient credentials';

    $ecs->delete_cluster('test-cluster');
    is_deeply $calls[-1], [ DeleteCluster => { cluster => 'test-cluster' } ], 'delete cluster request';
  };

  subtest 'task requests' => sub {
    $responses{ListTasks} = { taskArns => [qw(task-1 task-2)] };

    is_deeply $ecs->list_tasks( 'test-cluster', 'taskArns' ), $responses{ListTasks}->{taskArns}, 'list task ARNs';
    is_deeply $calls[-1], [ ListTasks => { cluster => 'test-cluster' } ], 'list task request';
    $ecs->list_tasks( { cluster_name => 'test-cluster', query => 'taskArns', desired_status => 'STOPPED' } );
    is_deeply $calls[-1], [ ListTasks => { cluster => 'test-cluster', desiredStatus => 'STOPPED' } ], 'status filter';

    my $task = { taskArn => 'task-1', lastStatus => 'STOPPED', startedAt => 1700000000.125 };
    $responses{DescribeTasks} = { tasks => [$task] };
    is_deeply $ecs->describe_tasks( 'test-cluster', 'task-1', 'tasks' ), [$task], 'native task response';
    is_deeply $calls[-1], [ DescribeTasks => { cluster => 'test-cluster', tasks => ['task-1'] } ], 'scalar task';
    $ecs->describe_tasks( 'test-cluster', [qw(task-1 task-2)] );
    is_deeply $calls[-1], [ DescribeTasks => { cluster => 'test-cluster', tasks => [qw(task-1 task-2)] } ], 'task array';
    ok $ecs->wait_tasks_stopped( 'test-cluster', 'task-1' ), 'wait succeeds for stopped task';

    my $network = { awsvpcConfiguration => { subnets => ['subnet-1'], securityGroups => ['sg-1'], assignPublicIp => 'DISABLED' } };
    $ecs->run_task( cluster => 'test-cluster', task_definition => 'family:1', network_configuration => encode_json($network) );
    is_deeply $calls[-1], [
      RunTask => { cluster => 'test-cluster', taskDefinition => 'family:1', networkConfiguration => $network, launchType => 'FARGATE' }
    ], 'run task nested network request';

    $ecs->stop_task( 'test-cluster', 'task-1' );
    is_deeply $calls[-1], [ StopTask => { cluster => 'test-cluster', task => 'task-1' } ], 'stop task request';
  };

  subtest 'task definitions' => sub {
    my $definition = { family => 'family', containerDefinitions => [ { name => 'web', image => 'repo:latest', essential => JSON::true } ] };
    my ( $fh, $file ) = tempfile( UNLINK => 1 );
    print {$fh} encode_json($definition);
    close $fh;

    $ecs->register_task_definition($file);
    is_deeply $calls[-1], [ RegisterTaskDefinition => $definition ], 'native JSON document';
    $ecs->describe_task_definition( 'family:1', 'taskDefinition' );
    is_deeply $calls[-1], [ DescribeTaskDefinition => { taskDefinition => 'family:1' } ], 'describe definition';
    $ecs->list_task_definitions( 'family', 'taskDefinitionArns' );
    is_deeply $calls[-1], [ ListTaskDefinitions => { familyPrefix => 'family' } ], 'family prefix';

    $ecs->list_task_definitions( 'family', 'taskDefinitionArns', 'INACTIVE' );
    is_deeply $calls[-1], [ ListTaskDefinitions => { familyPrefix => 'family', status => 'INACTIVE' } ], 'inactive revisions';

    my @definitions = map { "family:$_" } 1 .. 11;
    my $before = scalar @calls;
    $ecs->delete_task_definitions(\@definitions);
    is_deeply [ @calls[$before .. $before + 10] ],
      [ map { [ DeregisterTaskDefinition => { taskDefinition => $_ } ] } @definitions ], 'deregister before deletion';
    is_deeply $calls[-2], [ DeleteTaskDefinitions => { taskDefinitions => [ @definitions[0 .. 9] ] } ], 'first batch';
    is_deeply $calls[-1], [ DeleteTaskDefinitions => { taskDefinitions => ['family:11'] } ], 'remaining batch';

    $before = scalar @calls;
    $ecs->delete_task_definitions( ['family:12'], 1 );
    is_deeply [ @calls[$before .. $#calls] ],
      [ [ DeleteTaskDefinitions => { taskDefinitions => ['family:12'] } ] ], 'retry inactive revision without deregistering';

    $responses{DeleteTaskDefinitions} = { failures => [ { arn => 'family:1', reason => 'test' } ] };
    eval { $ecs->delete_task_definitions('family:1'); };
    like $EVAL_ERROR, qr/ECS could not delete task definitions/sm, 'partial failure reported';
  };

  subtest 'services and tags' => sub {
    $ecs->list_services( 'test-cluster', 'serviceArns' );
    is_deeply $calls[-1], [ ListServices => { cluster => 'test-cluster' } ], 'list services';
    $ecs->describe_services( cluster_name => 'test-cluster', service_name => 'web', query => 'services' );
    is_deeply $calls[-1], [ DescribeServices => { cluster => 'test-cluster', services => ['web'] } ], 'describe services';

    $ecs->create_service(
      service_name => 'web', task_definition => 'family:1', desired_count => 0, public_ip => 1,
      subnets => ['subnet-1'], security_groups => ['sg-1'], target_group_arn => 'target-arn',
      container_name => 'web', container_port => 8080,
    );
    is_deeply $calls[-1], [
      CreateService => {
        cluster => 'test-cluster', serviceName => 'web', taskDefinition => 'family:1', desiredCount => 0,
        launchType => 'FARGATE',
        networkConfiguration => { awsvpcConfiguration => {
          subnets => ['subnet-1'], securityGroups => ['sg-1'], assignPublicIp => 'ENABLED'
        } },
        loadBalancers => [ { targetGroupArn => 'target-arn', containerName => 'web', containerPort => 8080 } ],
      }
    ], 'create service request';

    $ecs->update_service( service_name => 'web', desired_count => 0, force => 1, query => 'service' );
    is_deeply $calls[-1], [ UpdateService => {
      cluster => 'test-cluster', service => 'web', desiredCount => 0, forceNewDeployment => JSON::true
    } ], 'update service preserves zero and boolean';

    $ecs->delete_service( 'test-cluster', 'web', 0 );
    is_deeply $calls[-1], [ DeleteService => { cluster => 'test-cluster', service => 'web', force => JSON::false } ], 'non-forced service deletion';
    $ecs->delete_service( 'test-cluster', 'web' );
    is_deeply $calls[-1], [ DeleteService => { cluster => 'test-cluster', service => 'web', force => JSON::true } ], 'delete service';

    $ecs->tag_resource( 'arn', Name => 'web', Owner => 'test' );
    is_deeply $calls[-1], [ TagResource => { resourceArn => 'arn', tags => [
      { key => 'Name', value => 'web' }, { key => 'Owner', value => 'test' }
    ] } ], 'tag resource';
  };

  subtest 'IAM propagation retry' => sub {
    my ( @delays, @attempts, @errors );

    local *App::ECS::_role_retry_wait = sub {
      my ( $self, $delay ) = @_;

      push @delays, $delay;

      return;
    };

    foreach my $operation (qw(RunTask CreateService)) {
      no strict 'refs'; ## no critic
      local *{"Amazon::API::ECS::$operation"} = sub {
        my ( $self, $parameters ) = @_;

        push @attempts, $parameters;

        my $failure = shift @errors;
        die $failure
          if defined $failure;

        return { launched => 1 };
      };

      my $role_error = sprintf qq{API ERROR(400): Amazon::API::ECS->%s\n}, $operation;
      $role_error .= <<'ERROR';
{
  "__type":"ClientException",
  "message":"ECS was unable to assume the role 'arn:aws:iam::123456789012:role/TaskRole' that was provided for this task."
}
ERROR

      my $launch = sub {
        return $ecs->run_task(
          cluster => 'test-cluster', task_definition => 'family:1',
          network_configuration => { awsvpcConfiguration => {} },
        ) if $operation eq 'RunTask';

        return $ecs->create_service(
          service_name => 'web', task_definition => 'family:1',
          subnets => ['subnet-1'], security_groups => ['sg-1'],
        );
      };

      @errors = ( $role_error, $role_error );
      @delays = @attempts = ();

      is_deeply $launch->(), { launched => 1 }, "$operation succeeds after propagation";
      is_deeply \@delays, [ 5, 10 ], 'backoff stops on success';
      is scalar @attempts, 3, 'three requests';
      is_deeply $attempts[1], $attempts[0], 'same request on retry';
      is_deeply $attempts[2], $attempts[0], 'same request on final attempt';
      is $ecs->get_error, q{}, 'stale error cleared on success';

      @errors = ($role_error) x 5;
      @delays = @attempts = ();

      ok !defined $launch->(), "$operation fails after bounded retries";
      is_deeply \@delays, [ 5, 10, 20, 40 ], 'all four delays';
      is scalar @attempts, 5, 'no further attempts';
      is $ecs->get_error, $role_error, 'AWS error preserved';
      is $ecs->get_error_code, 1, 'failure status preserved';

      my $denied = qq{API ERROR(403): Amazon::API::ECS->$operation\n{"__type":"AccessDeniedException","message":"iam:PassRole denied"}\n};
      @errors = ($denied);
      @delays = @attempts = ();

      ok !defined $launch->(), "$operation does not retry access denial";
      is_deeply \@delays, [], 'no delay';
      is scalar @attempts, 1, 'only one request';
      is $ecs->get_error, $denied, 'access denial preserved';

      @errors = ("API ERROR(400): Amazon::API::ECS->$operation\n" .
        qq{{"__type":"ClientException","message":"Invalid task definition"}\n});
      @delays = @attempts = ();

      ok !defined $launch->(), "$operation does not retry unrelated ClientException";
      is scalar @attempts, 1, 'only one request';
      is_deeply \@delays, [], 'no delay';

      @errors = ("connection timed out\n");
      @delays = @attempts = ();

      ok !defined $launch->(), "$operation does not retry ambiguous result";
      is scalar @attempts, 1, 'no repeat launch after timeout';
      is_deeply \@delays, [], 'no delay';
    }
  };

  subtest 'error handling' => sub {
    $error = "simulated ECS failure\n";

    ok !defined $ecs->list_clusters, 'API failure';
    is $ecs->get_last_result, q{}, 'stale result cleared';
    is $ecs->get_error_code, 1, 'error code';
    like $ecs->get_error, qr/simulated ECS failure/sm, 'underlying error retained';
    eval { $ecs->check_result( message => 'Could not list clusters' ); };
    like $EVAL_ERROR, qr/Could not list clusters.*simulated ECS failure/sm, 'check_result contract';

    $error = undef;
    ok $ecs->list_clusters, 'subsequent success';
    is $ecs->get_error, q{}, 'error cleared';
    is $ecs->get_error_code, 0, 'error code cleared';

    my $before = scalar @calls;
    ok !defined $ecs->list_clusters('clusterArns[0]'), 'unsupported query';
    is scalar @calls, $before, 'invalid query did not call AWS';
    like $ecs->get_error, qr/Unsupported ECS query/sm, 'query diagnostic';
  };
}

done_testing;

1;
