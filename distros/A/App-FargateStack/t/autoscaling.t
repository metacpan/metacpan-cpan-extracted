#!/usr/bin/env perl

use strict;
use warnings;

use App::ApplicationAutoscaling;
use App::FargateStack::Builder;
use App::FargateStack::Builder::Autoscaling;
use App::FargateStack::Builder::Service;
use App::FargateStack::Autoscaling;
use English qw(-no_match_vars);
use JSON;
use Test::More;

my $resource_id = 'service/example-cluster/web';
my $dimension = 'ecs:service:DesiredCount';
my $policy_name = 'example-policy';
my $policy_arn = 'arn:aws:autoscaling:us-east-1:123456789012:scalingPolicy:example';
my $target = { ResourceId => $resource_id, ScalableDimension => $dimension, MinCapacity => 1, MaxCapacity => 3 };
my $policy = {
  TargetValue => 60,
  PredefinedMetricSpecification => { PredefinedMetricType => 'ECSServiceAverageCPUUtilization' },
  ScaleOutCooldown => 60,
  ScaleInCooldown  => 300,
};
my $action = { MinCapacity => 0, MaxCapacity => 2 };
my $schedule = 'cron(0 18 ? * MON-FRI *)';
my $scheduled = { ScheduledActionName => 'office-hours-in', ResourceId => $resource_id, ScalableTargetAction => $action, Schedule => $schedule };

my ( @calls, @clients, @credentials );
my %response = (
  RegisterScalableTarget  => { ScalableTargetARN => 'arn:target' },
  DescribeScalableTargets => { ScalableTargets => [$target] },
  PutScalingPolicy        => { PolicyARN => $policy_arn },
  DescribeScalingPolicies => { ScalingPolicies => [{ PolicyARN => $policy_arn, PolicyName => $policy_name }] },
  DeleteScalingPolicy      => {},
  PutScheduledAction       => {},
  DescribeScheduledActions => { ScheduledActions => [$scheduled] },
  DeleteScheduledAction    => {},
);

########################################################################
sub respond {
########################################################################
  my ( $operation, $params ) = @_;

  push @calls, [ $operation, $params ];

  my $result = $response{$operation};

  die $result
    if !ref $result;

  return $result;
}

{
  package Local::Builder;

  use Role::Tiny::With;
  with 'App::FargateStack::Builder::Autoscaling';
  with 'App::FargateStack::Builder::Service';
  with 'App::FargateStack::Autoscaling';

  sub check_name_conflicts { return 1; }
  sub new {
    my ( $class, $autoscaling ) = @_;

    return bless {
      autoscaling => $autoscaling,
      config      => { cluster => { name => 'example-cluster' }, tasks => {} },
      args        => [],
      desired_count => 2,
      deployed => {},
    }, $class;
  }

  sub fetch_application_autoscaling { return shift->{autoscaling}; }
  sub fetch_ecs { return shift; }
  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun} // 0; }
  sub get_force { return shift->{force} // 0; }
  sub get_args { return @{ shift->{args} }; }
  sub get_logger { return shift; }
  sub error { return; }
  sub warn { return; }
  sub info { return; }
  sub log_warn { return; }
  sub log_info { return; }
  sub log_debug { return; }
  sub log_error { return; }
  sub check_result {
    my ($self) = @_;

    die $self->{ecs_error}
      if $self->{ecs_error};

    return;
  }
  sub inc_required_resources { return; }
  sub inc_existing_resources { return; }
  sub display_diffs { return; }
  sub update_config { return ++shift->{updated}; }

  sub common_args {
    my ( $self, @names ) = @_;

    return map { $_ eq 'dryrun' ? $self->get_dryrun : $_ eq 'config' ? $self->get_config : $self->{config}->{$_} } @names;
  }

  sub cluster_exists { return shift->{cluster_exists} // 1; }

  sub list_services {
    my ($self) = @_;

    ++$self->{service_discoveries};

    return [ map { "arn:aws:ecs:us-east-1:123456789012:service/example-cluster/$_" } keys %{ $self->{deployed} } ];
  }

  sub get_service_subnets { return qw(subnet-one subnet-two); }

  sub create_service {
    my ( $self, %args ) = @_;

    push @calls, [ CreateService => \%args ];
    if ($self->{create_error}) {
      $self->{ecs_error} = $self->{create_error};
      return;
    }

    $self->{deployed}->{ $args{service_name} } = 1;

    return { service => { serviceName => $args{service_name}, desiredCount => $args{desired_count} } };
  }

  sub get_subnets { return {}; }
  sub benchmark { return 0; }
  sub section_break { return; }
  sub dump_benchmarks { return ( elapsed_time => 0 ); }
  sub get_required_resources { return {}; }
  sub get_existing_resources { return {}; }
  sub get_http { return shift->{http}; }
  sub has_events { return 0; }
  sub has_https_service { return 0; }
  sub build_log_group { return; }
  sub create_taskdef_files { return; }
  sub build_iam_role { return; }
  sub build_fargate_cluster { return; }
  sub build_security_group { return; }
  sub register_task_definition { return; }
  sub build_http_service { return; }
  sub create_alias { return; }
  sub build_waf { return; }

  sub describe_services {
    my ($self) = @_;

    return [{ desiredCount => $self->{desired_count} }];
  }

  sub get_scheduled_action_names {
    my ($self) = @_;

    return sort map { keys %{ $_->{autoscaling}->{scheduled} // {} } } values %{ $self->get_config->{tasks} };
  }

  sub create_default {
    my ( $self, $type, $name ) = @_;

    return "example-$name-schedule";
  }
}

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %params ) = @_;

    push @credentials, \%params;

    return bless {}, $class;
  };

  local *Amazon::API::ApplicationAutoScaling::new = sub {
    my ( $class, %params ) = @_;

    push @clients, \%params;

    return bless {}, $class;
  };

  local *Amazon::API::ApplicationAutoScaling::RegisterScalableTarget = sub { return respond( 'RegisterScalableTarget', $_[1] ); };
  local *Amazon::API::ApplicationAutoScaling::DescribeScalableTargets = sub { return respond( 'DescribeScalableTargets', $_[1] ); };
  local *Amazon::API::ApplicationAutoScaling::PutScalingPolicy = sub { return respond( 'PutScalingPolicy', $_[1] ); };
  local *Amazon::API::ApplicationAutoScaling::DescribeScalingPolicies = sub { return respond( 'DescribeScalingPolicies', $_[1] ); };
  local *Amazon::API::ApplicationAutoScaling::DeleteScalingPolicy = sub { return respond( 'DeleteScalingPolicy', $_[1] ); };
  local *Amazon::API::ApplicationAutoScaling::PutScheduledAction = sub { return respond( 'PutScheduledAction', $_[1] ); };
  local *Amazon::API::ApplicationAutoScaling::DescribeScheduledActions = sub { return respond( 'DescribeScheduledActions', $_[1] ); };
  local *Amazon::API::ApplicationAutoScaling::DeleteScheduledAction = sub { return respond( 'DeleteScheduledAction', $_[1] ); };
  local *App::ApplicationAutoscaling::execute = sub { die 'unexpected AWS CLI invocation'; };

  my $autoscaling = App::ApplicationAutoscaling->new( profile => 'sandbox', region => 'us-east-1' );

  subtest 'native scalable target requests' => sub {
    is_deeply $autoscaling->describe_scalable_targets( service_namespace => 'ecs', query => 'ScalableTargets' ),
      [$target], 'target projection';
    is_deeply $calls[-1], [ DescribeScalableTargets => { ServiceNamespace => 'ecs' } ], 'describe request';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'credential context';
    is $clients[-1]->{use_paginator}, 1, 'automatic pagination enabled';

    ok $autoscaling->register_scalable_target(
      service_namespace => 'ecs', resource_id => $resource_id, scalable_dimension => $dimension,
      min_capacity => 0, max_capacity => 3,
    ), 'register target';
    is_deeply $calls[-1], [ RegisterScalableTarget => {
      ServiceNamespace => 'ecs', ResourceId => $resource_id, ScalableDimension => $dimension, MinCapacity => 0, MaxCapacity => 3,
    } ], 'native registration including zero capacity';
    like encode_json( $calls[-1]->[1] ), qr/"MinCapacity":0/sm, 'capacity is numeric';
  };

  subtest 'native scaling policy requests' => sub {
    is_deeply $autoscaling->describe_scaling_policies( service_namespace => 'ecs', policy_names => $policy_name, query => 'ScalingPolicies' ),
      $response{DescribeScalingPolicies}->{ScalingPolicies}, 'describe policies';
    is_deeply $calls[-1], [ DescribeScalingPolicies => { ServiceNamespace => 'ecs', PolicyNames => [$policy_name] } ], 'policy name array';

    my %args = (
      policy_name => $policy_name, resource_id => $resource_id, service_namespace => 'ecs',
      scalable_dimension => $dimension, policy_type => 'TargetTrackingScaling',
      policy_configuration => $policy,
    );

    is $autoscaling->put_scaling_policy( %args, query => 'PolicyARN' ), $policy_arn, 'create policy ARN';
    is_deeply $calls[-1], [ PutScalingPolicy => {
      PolicyName => $policy_name, ResourceId => $resource_id, ServiceNamespace => 'ecs',
      ScalableDimension => $dimension, PolicyType => 'TargetTrackingScaling',
      TargetTrackingScalingPolicyConfiguration => $policy,
    } ], 'native target tracking configuration';

    ok $autoscaling->put_scaling_policy( %args, policy_configuration => encode_json($policy) ), 'legacy JSON configuration accepted';
    is_deeply $calls[-1]->[1]->{TargetTrackingScalingPolicyConfiguration}, $policy, 'legacy configuration decoded';

    ok $autoscaling->delete_scaling_policy( policy_name => $policy_name, resource_id => $resource_id,
      service_namespace => 'ecs', scalable_dimension => $dimension ), 'delete policy';
    is_deeply $calls[-1], [ DeleteScalingPolicy => {
      PolicyName => $policy_name, ResourceId => $resource_id, ServiceNamespace => 'ecs', ScalableDimension => $dimension,
    } ], 'native deletion';
  };

  subtest 'native scheduled action requests' => sub {
    is_deeply $autoscaling->describe_scheduled_actions(
      scheduled_action_name => 'office-hours-in', resource_id => $resource_id, scalable_dimension => $dimension,
      query => 'ScheduledActions',
    ), [$scheduled], 'scheduled action projection';
    is_deeply $calls[-1], [ DescribeScheduledActions => {
      ServiceNamespace => 'ecs', ScheduledActionNames => ['office-hours-in'], ResourceId => $resource_id, ScalableDimension => $dimension,
    } ], 'native scheduled action filters';

    ok $autoscaling->put_scheduled_action( name => 'office-hours-in', resource_id => $resource_id,
      schedule => $schedule, scalable_target_action => $action ), 'put action';
    is_deeply $calls[-1], [ PutScheduledAction => {
      ServiceNamespace => 'ecs', ResourceId => $resource_id, ScalableDimension => $dimension,
      ScheduledActionName => 'office-hours-in', Schedule => $schedule, ScalableTargetAction => $action,
    } ], 'native action with defaults';

    ok $autoscaling->delete_scheduled_action( scheduled_action_name => 'office-hours-in', resource_id => $resource_id,
      scalable_dimension => $dimension ), 'delete action';
    is_deeply $calls[-1], [ DeleteScheduledAction => {
      ServiceNamespace => 'ecs', ScheduledActionName => 'office-hours-in', ResourceId => $resource_id, ScalableDimension => $dimension,
    } ], 'native action deletion';

    is scalar @clients, 1, 'native client reused';
  };

  subtest 'builder native structures' => sub {
    my $builder = Local::Builder->new($autoscaling);

    @calls = ();

    is $builder->create_autoscaling_policy(
      app_autoscaling => $autoscaling, resource_id => $resource_id,
      policy_name => $policy_name, policy_configuration => $policy,
    ), $policy_arn, 'policy request';

    is_deeply [map { $_->[0] } @calls], ['PutScalingPolicy'], 'policy creation does not register target';
    is_deeply $calls[-1]->[1]->{TargetTrackingScalingPolicyConfiguration}, $policy, 'builder passes policy structure';

    ok $builder->put_scheduled_action(
      name => 'office-hours-in', resource_id => $resource_id, schedule => $schedule, action => $action,
    ), 'builder scheduled action request';
    is_deeply $calls[-1]->[1]->{ScalableTargetAction}, $action, 'builder passes action structure';
    is $calls[-1]->[1]->{ScheduledActionName}, 'example-office-hours-in-schedule', 'configured action name';
  };

  subtest 'target registration and metric capacity reconciliation' => sub {
    my $builder = Local::Builder->new($autoscaling);
    $builder->{config}->{tasks}->{web} = { type => 'https', autoscaling => { cpu => 60, min_capacity => 0, max_capacity => 3 } };

    $response{DescribeScalableTargets} = { ScalableTargets => [] };
    $response{DescribeScalingPolicies} = { ScalingPolicies => [] };
    @calls = ();

    ok $builder->_build_autoscaling('web'), 'build metric-based scaling';
    is_deeply [map { $_->[0] } @calls],
      [qw(DescribeScalableTargets RegisterScalableTarget DescribeScalingPolicies PutScalingPolicy)], 'register before policy';
    is_deeply $calls[0]->[1], {
      ServiceNamespace => 'ecs', ResourceIds => [$resource_id], ScalableDimension => $dimension,
    }, 'scoped target discovery';
    is $calls[1]->[1]->{MinCapacity}, 0, 'explicit zero minimum retained';

    $response{DescribeScalableTargets} = { ScalableTargets => [{ %{$target}, MinCapacity => 0 }] };
    $response{DescribeScalingPolicies} = { ScalingPolicies => [{ PolicyARN => $policy_arn, TargetTrackingScalingPolicyConfiguration => $policy }] };
    @calls = ();
    ok $builder->_build_autoscaling('web'), 'existing target';
    is_deeply [map { $_->[0] } @calls], [qw(DescribeScalableTargets DescribeScalingPolicies)], 'unchanged target not registered';

    $builder->{config}->{tasks}->{web}->{autoscaling}->{max_capacity} = 8;
    @calls = ();
    my $ok = eval { $builder->_build_autoscaling('web'); 1 };
    ok !$ok, 'capacity update requires force';
    is_deeply [map { $_->[0] } @calls], ['DescribeScalableTargets'], 'no mutation without force';

    $builder->{dryrun} = 1;
    @calls = ();
    ok $builder->_build_autoscaling('web'), 'dryrun reports capacity change';
    is_deeply [map { $_->[0] } @calls], [qw(DescribeScalableTargets DescribeScalingPolicies)], 'dryrun does not write';

    $builder->{dryrun} = 0;
    $builder->{force} = 1;
    @calls = ();
    ok $builder->_build_autoscaling('web'), 'forced capacity update';
    is $calls[1]->[0], 'RegisterScalableTarget', 'existing target registered again';
    is $calls[1]->[1]->{MaxCapacity}, 8, 'updated maximum';

    $response{DescribeScalableTargets} = "AccessDeniedException\n";
    @calls = ();
    eval { $builder->_build_autoscaling('web'); };
    like $EVAL_ERROR, qr/AccessDeniedException/sm, 'discovery error propagated';
    is_deeply [map { $_->[0] } @calls], ['DescribeScalableTargets'], 'no write after discovery failure';
  };

  subtest 'scheduled actions' => sub {
    my $builder = Local::Builder->new($autoscaling);
    my $config = {
      scheduled => {
        weekend => { start_time => '30:08', end_time => '45:17', days => 'SAT', min_capacity => '4/1', max_capacity => '4/1' },
      },
    };
    $builder->{config}->{tasks}->{web} = { type => 'https', autoscaling => $config };
    $response{DescribeScalableTargets} = { ScalableTargets => [] };
    $response{DescribeScheduledActions} = { ScheduledActions => [] };
    @calls = ();

    ok $builder->_build_autoscaling('web'), 'schedule-only scaling';
    is_deeply [map { $_->[0] } @calls],
      [qw(DescribeScheduledActions DescribeScalableTargets RegisterScalableTarget PutScheduledAction PutScheduledAction)],
      'register before writing both schedules and no metric policy';
    is_deeply $calls[0]->[1], {
      ServiceNamespace => 'ecs', ResourceId => $resource_id, ScalableDimension => $dimension,
    }, 'schedule discovery scoped to service';
    is $calls[2]->[1]->{MinCapacity}, 2, 'initial minimum from live desired count';
    is $calls[2]->[1]->{MaxCapacity}, 2, 'initial maximum from live desired count';
    my $in = { %{ $calls[3]->[1] } };
    my $out = { %{ $calls[4]->[1] } };
    is $in->{Schedule}, 'cron(45 17 ? * 7 *)', 'scale-in schedule uses MM:HH';
    is $out->{Schedule}, 'cron(30 08 ? * 7 *)', 'scale-out schedule uses MM:HH';

    $response{DescribeScalableTargets} = { ScalableTargets => [$target] };
    $response{DescribeScheduledActions} = {
      ScheduledActions => [ $in, { %{$out}, ScheduledActionName => 'example-long-weekend-out-schedule' } ],
    };
    @calls = ();
    ok $builder->_build_autoscaling('web'), 'repair missing member of schedule pair';
    is_deeply [map { $_->[0] } @calls], [qw(DescribeScheduledActions DescribeScalableTargets PutScheduledAction)],
      'only missing exact schedule written';
    is $calls[-1]->[1]->{ScheduledActionName}, $out->{ScheduledActionName}, 'similar name not treated as match';

    $response{DescribeScheduledActions} = { ScheduledActions => [$in, $out] };
    @calls = ();
    ok $builder->_build_autoscaling('web'), 'existing target and both schedules';
    is_deeply [map { $_->[0] } @calls], [qw(DescribeScheduledActions DescribeScalableTargets)], 'unchanged schedule not written';

    $config->{cpu} = 60;
    $config->{min_capacity} = 1;
    $config->{max_capacity} = 6;
    $response{DescribeScalingPolicies} = { ScalingPolicies => [{ PolicyARN => $policy_arn, TargetTrackingScalingPolicyConfiguration => $policy }] };
    @calls = ();
    ok $builder->_build_autoscaling('web'), 'combined scaling';
    is_deeply [map { $_->[0] } @calls], [qw(DescribeScheduledActions DescribeScalableTargets DescribeScalingPolicies)],
      'active scheduled capacity not reset';

    $config->{scheduled}->{weekend}->{max_capacity} = '7/2';
    @calls = ();
    my $ok = eval { $builder->_build_autoscaling('web'); 1 };
    ok !$ok, 'ceiling validation catches proposed capacity';
    like $EVAL_ERROR, qr/exceeds top-level max_capacity/sm, 'capacity validation diagnostic';
    is_deeply [map { $_->[0] } @calls], ['DescribeScheduledActions'], 'validation before registration or any write';

    $config->{scheduled}->{weekend}->{max_capacity} = '4/1';
    $response{DescribeScheduledActions} = { ScheduledActions => [
      $in, $out, { %{$out}, ScheduledActionName => 'another-schedule', ScalableTargetAction => { MinCapacity => 1, MaxCapacity => 7 } },
    ] };
    @calls = ();
    $ok = eval { $builder->_build_autoscaling('web'); 1 };
    ok !$ok, 'ceiling validation includes other existing actions';

    delete $config->{cpu};
    delete $config->{min_capacity};
    delete $config->{max_capacity};
    $response{DescribeScheduledActions} = { ScheduledActions => [] };
    $response{DescribeScalableTargets} = { ScalableTargets => [] };
    $builder->{dryrun} = 1;
    @calls = ();
    ok $builder->_build_autoscaling('web'), 'schedule-only dryrun before service exists';
    is_deeply [map { $_->[0] } @calls], [qw(DescribeScheduledActions DescribeScalableTargets)], 'no writes in dryrun';

    $builder->{dryrun} = 0;
    $builder->{desired_count} = 0;
    @calls = ();
    ok $builder->_build_autoscaling('web'), 'schedule-only service with zero desired count';
    is $calls[2]->[1]->{MinCapacity}, 0, 'zero desired count retained as minimum';
    is $calls[2]->[1]->{MaxCapacity}, 0, 'zero desired count retained as maximum';

    $config->{scheduled}->{weekend}->{max_capacity} = '5/1';
    @calls = ();
    $ok = eval { $builder->_build_autoscaling('web'); 1 };
    ok !$ok, 'schedule-only min/max mismatch rejected';
    is_deeply [map { $_->[0] } @calls], ['DescribeScheduledActions'], 'invalid schedule cannot register target';
  };

  subtest 'administrative schedule commands' => sub {
    my $builder = Local::Builder->new($autoscaling);
    $builder->{force} = 1;
    $builder->{config}->{tasks}->{web} = { type => 'https' };
    $builder->{args} = [qw(web weekend 30:08 45:17 SAT 2/1 2/1)];
    my $result;
    {
      my $output = q{};
      local *STDOUT;
      open STDOUT, '>', \$output or die "could not capture stdout: $OS_ERROR";
      $result = $builder->cmd_add_scheduled_action;
      close STDOUT;
    }
    is $result, 0, 'add first schedule';
    my $scheduled = $builder->get_config->{tasks}->{web}->{autoscaling}->{scheduled};
    ok exists $scheduled->{weekend}, 'first schedule persisted';
    $scheduled->{'business-hours'} = { %{ $scheduled->{weekend} } };

    $builder->{args} = [];
    @calls = ();
    my $ambiguous = eval { $builder->cmd_delete_scheduled_action; 1 };
    ok !$ambiguous, 'action name required when multiple schedules exist';
    is scalar @calls, 0, 'no deletion on ambiguous selection';

    $builder->{args} = ['weekend'];
    @calls = ();
    is $builder->cmd_delete_scheduled_action, 0, 'delete explicitly selected action';
    is_deeply [map { $_->[1]->{ScheduledActionName} } @calls],
      [qw(example-weekend-in-schedule example-weekend-out-schedule)], 'correct names deleted';
    ok exists $scheduled->{'business-hours'}, 'unselected schedule retained';

    $builder->{args} = ['missing'];
    @calls = ();
    my $ok = eval { $builder->cmd_delete_scheduled_action; 1 };
    ok !$ok, 'invalid explicit action rejected';
    is scalar @calls, 0, 'no deletion on invalid name';

    $builder->{args} = [];
    is $builder->cmd_delete_scheduled_action, 0, 'implicit selection of remaining action';
    is_deeply [map { $_->[1]->{ScheduledActionName} } @calls],
      [qw(example-business-hours-in-schedule example-business-hours-out-schedule)], 'remaining action deleted';
  };

  subtest 'time validation' => sub {
    my %schedule = ( start_time => '30:08', end_time => '45:17', days => 'MON-FRI', min_capacity => '2/1', max_capacity => '2/1' );
    foreach my $time (qw(60:18 00:24 12: 12 12:13:14 xx:12)) {
      my $ok = eval {
        App::FargateStack::AutoscalingConfig->new(
          config => { scheduled => { weekend => { %schedule, end_time => $time } } },
        );
        1;
      };
      ok !$ok, "invalid end time $time";
    }
  };

  subtest 'eligible task types' => sub {
    my $builder = Local::Builder->new($autoscaling);
    $builder->{config}->{tasks} = { map { $_ => { type => $_, autoscaling => { cpu => 60 } } } qw(task scheduled daemon http https) };
    $builder->{deployed} = { map { $_ => 1 } qw(task scheduled daemon http https) };
    my @tasks;
    no warnings 'redefine';
    local *Local::Builder::_build_autoscaling = sub { push @tasks, $_[1]; };
    is $builder->build_autoscaling, 0, 'build autoscaling';
    is_deeply [sort @tasks], [qw(daemon http https)], 'only service task types';
  };

  subtest 'daemon provisioning and deployment lifecycle' => sub {
    my $builder = Local::Builder->new($autoscaling);
    $builder->{config}->{tasks}->{worker} = {
      type => 'daemon', autoscaling => { cpu => 60, min_capacity => 1, max_capacity => 3 },
    };
    $builder->{config}->{security_groups}->{fargate}->{group_id} = 'sg-123';
    $builder->{force} = 1;
    $builder->{dryrun} = 1;
    $builder->{cluster_exists} = 0;
    $response{DescribeScalableTargets} = { ScalableTargets => [] };
    $response{DescribeScalingPolicies} = { ScalingPolicies => [] };
    @calls = ();

    App::FargateStack::Builder::build($builder);
    is scalar @calls, 0, 'plan does not register an undeployed service';
    ok !$builder->{service_discoveries}, 'fresh plan does not list services in nonexistent cluster';

    $builder->{cluster_exists} = 1;
    $builder->{dryrun} = 0;
    App::FargateStack::Builder::build($builder);
    is scalar @calls, 0, 'apply does not register an undeployed service';
    is $builder->{service_discoveries}, 1, 'daemon-only apply looks for deployed services';

    $builder->{create_error} = 'CreateService failed';
    my $deployed = eval { $builder->build_service('worker', 2); 1 };
    ok !$deployed, 'failed ECS service deployment aborts';
    is_deeply [ map { $_->[0] } @calls ], ['CreateService'], 'no scaling request after failed deployment';
    delete $builder->{create_error};
    delete $builder->{ecs_error};
    @calls = ();

    $builder->build_service('worker', 2);
    is_deeply [map { $_->[0] } @calls],
      [qw(CreateService DescribeScalableTargets RegisterScalableTarget DescribeScalingPolicies PutScalingPolicy)],
      'deploy daemon before configuring autoscaling';
    ok !exists $calls[0]->[1]->{target_group_arn}, 'daemon does not have a target group';
    is $calls[-1]->[1]->{ResourceId}, 'service/example-cluster/worker', 'daemon policy targets worker';
    is $builder->get_config->{tasks}->{worker}->{autoscaling}->{policy_arn}, $policy_arn, 'policy ARN persisted in config';

    $response{DescribeScalableTargets} = { ScalableTargets => [
      { %{$target}, ResourceId => 'service/example-cluster/worker' },
    ] };
    $response{DescribeScalingPolicies} = { ScalingPolicies => [{ PolicyARN => $policy_arn, TargetTrackingScalingPolicyConfiguration => $policy }] };
    @calls = ();
    App::FargateStack::Builder::build($builder);
    is_deeply [ map { $_->[0] } @calls ], [qw(DescribeScalableTargets DescribeScalingPolicies)],
      'daemon-only reapply reconciles existing policy';
    @calls = ();
    $builder->build_service('worker', 2);
    is_deeply [ map { $_->[0] } @calls ], [qw(DescribeScalableTargets DescribeScalingPolicies)],
      'repeated deploy reconciles policy without recreating service';

    $builder->{ecs_error} = 'AccessDeniedException';
    @calls = ();
    my $ok = eval { $builder->build_autoscaling; 1 };
    ok !$ok, 'service discovery error not treated as missing service';
    is scalar @calls, 0, 'no scaling writes after failed discovery';
  };

  subtest 'mixed HTTP and daemon deployments' => sub {
    my $builder = Local::Builder->new($autoscaling);
    $builder->{http} = 'web';
    $builder->{config}->{security_groups}->{fargate}->{group_id} = 'sg-123';
    $builder->{config}->{alb}->{arn} = 'arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/example/123';
    $builder->{config}->{tasks} = {
      web => {
        type => 'https', target_group_arn => 'arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/web/456',
        autoscaling => { requests => 1000, min_capacity => 1, max_capacity => 3 },
      },
      worker => { type => 'daemon', autoscaling => { cpu => 60, min_capacity => 1, max_capacity => 3 } },
    };
    $response{DescribeScalableTargets} = { ScalableTargets => [] };
    $response{DescribeScalingPolicies} = { ScalingPolicies => [] };
    @calls = ();
    $builder->build_service('web', 1);
    is $calls[0]->[1]->{target_group_arn}, $builder->get_config->{tasks}->{web}->{target_group_arn}, 'website receives its target group';
    is $calls[-1]->[1]->{ResourceId}, 'service/example-cluster/web', 'website scaling only';
    is $calls[-1]->[1]->{TargetTrackingScalingPolicyConfiguration}->{PredefinedMetricSpecification}->{PredefinedMetricType},
      'ALBRequestCountPerTarget', 'website uses ALB metric';

    $response{DescribeScalableTargets} = { ScalableTargets => [$target] };
    $response{DescribeScalingPolicies} = { ScalingPolicies => [{ PolicyARN => $policy_arn, TargetTrackingScalingPolicyConfiguration => $policy }] };
    @calls = ();
    $builder->build_autoscaling;
    is_deeply [map { $_->[1]->{ResourceId} } grep { $_->[0] eq 'DescribeScalingPolicies' } @calls],
      ['service/example-cluster/web'], 'apply only reconciles deployed website';

    $response{DescribeScalableTargets} = { ScalableTargets => [] };
    $response{DescribeScalingPolicies} = { ScalingPolicies => [] };
    @calls = ();
    $builder->build_service('worker', 2);
    ok !exists $calls[0]->[1]->{target_group_arn}, 'daemon not attached to ALB even in mixed stack';
    is $calls[-1]->[1]->{ResourceId}, 'service/example-cluster/worker', 'worker scaling only';
    is $calls[-1]->[1]->{TargetTrackingScalingPolicyConfiguration}->{PredefinedMetricSpecification}->{PredefinedMetricType},
      'ECSServiceAverageCPUUtilization', 'worker uses CPU metric';

    $response{DescribeScalableTargets} = { ScalableTargets => [
      $target, { %{$target}, ResourceId => 'service/example-cluster/worker' },
    ] };
    $response{DescribeScalingPolicies} = { ScalingPolicies => [{ PolicyARN => $policy_arn, TargetTrackingScalingPolicyConfiguration => $policy }] };
    @calls = ();
    $builder->build_autoscaling;
    is_deeply [ map { $_->[1]->{ResourceId} } grep { $_->[0] eq 'DescribeScalingPolicies' } @calls ],
      ['service/example-cluster/web', 'service/example-cluster/worker'], 'mixed apply reconciles both services';

    $builder->{config}->{tasks}->{worker}->{autoscaling} = { requests => 1000 };
    @calls = ();
    my $ok = eval { $builder->build_service('worker', 1); 1 };
    ok !$ok, 'daemon cannot use ALB request-based scaling';
    like $EVAL_ERROR, qr/does not support ALB request-based scaling/sm, 'clear metric diagnostic';
    is scalar @calls, 0, 'invalid daemon metric cannot modify scaling';

    $builder->{deployed} = { 'long-worker' => 1 };
    $builder->{config}->{tasks}->{worker}->{autoscaling} = { cpu => 60 };
    $builder->{dryrun} = 1;
    @calls = ();
    $builder->build_service('worker', 1);
    is scalar @calls, 0, 'dryrun does not create or scale a similarly named undeployed service';
  };

}

done_testing;

1;
