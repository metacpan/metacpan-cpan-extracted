package App::FargateStack::Builder::Autoscaling;

use strict;
use warnings;

use Carp;
use CLI::Simple::Constants qw(:booleans);
use Data::Dumper;
use English qw(-no_match_vars);
use List::Util qw(pairs max);

use App::FargateStack::AutoscalingConfig;
use App::FargateStack::Constants;
use App::FargateStack::Builder::Utils qw(log_die);

use Role::Tiny;

########################################################################
sub build_autoscaling {
########################################################################
  my ($self) = @_;

  my ($tasks) = $self->common_args(qw(tasks));

  my @task_names = grep { $self->has_task_autoscaling($_) } sort keys %{$tasks};

  return $SUCCESS
    if !@task_names;

  my $services = $self->get_deployed_service_names;

  foreach my $task_name (@task_names) {
    my $autoscaling_config = $self->_autoscaling_config($task_name);

    if ( !exists $services->{$task_name} ) {
      $self->log_info( 'autoscaling: [%s] not deployed...will be configured by deploy-service', $task_name );
      next;
    }

    $self->_build_autoscaling( $task_name, $autoscaling_config );
  }

  return $SUCCESS;
}

########################################################################
sub has_task_autoscaling {
########################################################################
  my ( $self, $task_name ) = @_;

  my $task = $self->get_config->{tasks}->{$task_name};

  return $task && ( $task->{type} // q{} ) =~ /^(?:https?|daemon)$/xsm && exists $task->{autoscaling};
}

########################################################################
sub _autoscaling_config {
########################################################################
  my ( $self, $task_name ) = @_;

  my $task        = $self->get_config->{tasks}->{$task_name};
  my $policy_name = $self->create_default( 'autoscaling-policy-name', $task_name );

  my $autoscaling_config
    = eval { return App::FargateStack::AutoscalingConfig->new( config => $task->{autoscaling}, policy_name => $policy_name ); };

  log_die( $self, $EVAL_ERROR )
    if !$autoscaling_config || $EVAL_ERROR;

  croak sprintf 'ERROR: daemon [%s] does not support ALB request-based scaling', $task_name
    if $task->{type} eq 'daemon' && $autoscaling_config->get_requests;

  return $autoscaling_config;
}

########################################################################
sub _build_autoscaling {
########################################################################
  my ( $self, $task_name, $autoscaling_config ) = @_;

  $autoscaling_config //= $self->_autoscaling_config($task_name);

  my $dryrun = $self->get_dryrun;

  my $app_autoscaling = $self->fetch_application_autoscaling;
  my $policy_name     = $autoscaling_config->get_policy_name;

  my $resource_id = $self->_resource_id($task_name);

  my $has_metric = $autoscaling_config->get_cpu || $autoscaling_config->get_requests;

  my $changes
    = $autoscaling_config->has_scheduled_action
    ? $self->plan_scheduled_actions(
    resource_id        => $resource_id,
    app_autoscaling    => $app_autoscaling,
    autoscaling_config => $autoscaling_config,
    )
    : {};

  $self->register_scalable_target(
    task_name          => $task_name,
    resource_id        => $resource_id,
    app_autoscaling    => $app_autoscaling,
    autoscaling_config => $autoscaling_config,
  );

  $self->build_scheduled_actions( resource_id => $resource_id, changes => $changes );

  return $TRUE
    if !$has_metric;

  my $scaling_policy = $app_autoscaling->describe_scaling_policies(
    service_namespace  => 'ecs',
    resource_id        => $resource_id,
    scalable_dimension => 'ecs:service:DesiredCount',
    policy_names       => $policy_name,
    query              => 'ScalingPolicies',
  );

  $app_autoscaling->check_result( message => 'ERROR: could not describe scaling policies for: [%s]', $resource_id );
  $scaling_policy = $scaling_policy->[0];

  my $policy_configuration = $self->create_policy_configuration( $task_name, $autoscaling_config );

  if ( !$scaling_policy ) {
    $self->log_warn( 'autoscaling: policy: [%s] does not exist...will be created...%s', $policy_name, $dryrun );

    $self->inc_required_resources(
      'autoscaling:scaling-policy' => sub {
        my ($dryrun) = @_;

        return $dryrun ? 'arn:???' : $autoscaling_config->get_policy_arn;
      }
    );

    if ( !$dryrun ) {
      my $arn = $self->create_autoscaling_policy(
        app_autoscaling      => $app_autoscaling,
        resource_id          => $resource_id,
        policy_name          => $policy_name,
        policy_configuration => $policy_configuration,
      );

      $autoscaling_config->update( policy_arn => $arn );
    }

    return $TRUE;
  }

  my $current_policy = $scaling_policy->{TargetTrackingScalingPolicyConfiguration};

  my $diffs = $self->display_diffs( $current_policy, $policy_configuration );

  if ($diffs) {
    $self->log_error( "autoscaling: scaling policy: [%s] has changed:\n%s\n", $policy_name, $diffs );

    log_die( $self, 'autoscaling: aborting update...use --force to force update' )
      if !$self->get_force;

    $self->log_warn( 'autoscaling: scaling policy: [%s] will be updated...%s', $policy_name, $dryrun );

    if ( !$dryrun ) {
      my $arn = $self->create_autoscaling_policy(
        app_autoscaling      => $app_autoscaling,
        resource_id          => $resource_id,
        policy_name          => $policy_name,
        policy_configuration => $policy_configuration,
      );

      $autoscaling_config->update( policy_arn => $arn );  # the arn should not change, but why not?
    }
  }
  else {
    $self->log_info( 'autoscaling: scaling policy: [%s] has not changed...skipping', $policy_name );
    $self->inc_existing_resources( autoscaling => $autoscaling_config->get_policy_arn );
  }

  return $TRUE;
}

########################################################################
sub _resource_id {
########################################################################
  my ( $self, $task_name ) = @_;

  return sprintf 'service/%s/%s', $self->get_config->{cluster}->{name}, $task_name;
}

########################################################################
sub create_policy_configuration {
########################################################################
  my ( $self, $task_name, $autoscaling_config ) = @_;

  my $scale_in_cooldown  = $autoscaling_config->get_scale_in_cooldown;
  my $scale_out_cooldown = $autoscaling_config->get_scale_out_cooldown;

  my $metric       = $autoscaling_config->get_metric;
  my $metric_value = $autoscaling_config->get_metric_value;

  my $predefined_metric_type = {
    cpu      => 'ECSServiceAverageCPUUtilization',
    requests => 'ALBRequestCountPerTarget',
  }->{$metric};

  my $resource_label = $metric eq 'requests' ? $self->create_resource_label($task_name) : q{};

  my $predefined_metric_specficiation = {
    PredefinedMetricType => $predefined_metric_type,
    $resource_label ? ( ResourceLabel => $resource_label ) : ()
  };

  my $policy_configuration = {
    TargetValue                   => $metric_value,
    PredefinedMetricSpecification => $predefined_metric_specficiation,
    ScaleOutCooldown              => $scale_out_cooldown,
    ScaleInCooldown               => $scale_in_cooldown,
  };

  $self->log_debug(
    sub {
      return Dumper(
        [ policy_configuration => $policy_configuration,
          metric               => $metric,
        ]
      );
    }
  );

  return $policy_configuration;
}

########################################################################
sub create_resource_label {
########################################################################
  my ( $self, $task_name ) = @_;

  my $config = $self->get_config;

  my $task = $config->{tasks}->{$task_name};

  my $target_arn = $task->{target_group_arn};

  my ($tg_part) = $target_arn =~ /(targetgroup\/.*)$/xsm;

  my $alb_arn = $config->{alb}->{arn};
  my ($alb_part) = $alb_arn =~ /loadbalancer\/(.*)$/xsm;

  return sprintf '%s/%s', $alb_part, $tg_part;
}

########################################################################
sub register_scalable_target {
########################################################################
  my ( $self, %args ) = @_;

  my ( $task_name, $resource_id, $app_autoscaling, $autoscaling_config )
    = @args{qw(task_name resource_id app_autoscaling autoscaling_config)};

  my $dryrun       = $self->get_dryrun;
  my $has_metric   = $autoscaling_config->get_cpu || $autoscaling_config->get_requests;
  my $has_schedule = $autoscaling_config->has_scheduled_action;

  my $targets = $app_autoscaling->describe_scalable_targets(
    service_namespace  => 'ecs',
    resource_id        => $resource_id,
    scalable_dimension => 'ecs:service:DesiredCount',
    query              => 'ScalableTargets',
  );
  $app_autoscaling->check_result( message => 'ERROR: could not describe scalable targets for: [%s]', $resource_id );

  my ($target)
    = grep { $_->{ResourceId} eq $resource_id && $_->{ScalableDimension} eq 'ecs:service:DesiredCount' } @{ $targets // [] };

  my ( $min_capacity, $max_capacity ) = ( $autoscaling_config->get_min_capacity, $autoscaling_config->get_max_capacity );

  if ($target) {
    return $TRUE
      if !$has_metric;

    return $TRUE
      if $target->{MinCapacity} == $min_capacity && $target->{MaxCapacity} == $max_capacity;

    if ($has_schedule) {
      $self->log_warn( 'autoscaling: [%s] live capacity differs from metric configuration; preserving scheduled capacity',
        $resource_id );
      return $TRUE;
    }

    $self->log_warn(
      'autoscaling: [%s] capacity will change from %d/%d to %d/%d...%s',
      $resource_id,
      $target->{MinCapacity},
      $target->{MaxCapacity},
      $min_capacity, $max_capacity, $dryrun
    );

    log_die( $self, 'autoscaling: aborting capacity update...use --force to force update' )
      if !$self->get_force && !$dryrun;
  }
  else {
    $self->log_warn( 'autoscaling: scalable target: [%s] does not exist...will be registered...%s', $resource_id, $dryrun );
    $self->inc_required_resources( 'autoscaling:scalable-target' => [$resource_id] );

    if ( !$has_metric && !$dryrun ) {
      my $ecs      = $self->fetch_ecs;
      my $services = $ecs->describe_services(
        cluster_name => $self->get_config->{cluster}->{name},
        service_name => $task_name,
        query        => 'services',
      );
      $ecs->check_result( message => 'ERROR: could not describe service: [%s]', $resource_id );

      my ($service) = @{ $services // [] };
      croak sprintf 'ERROR: could not determine desired count for: [%s]', $resource_id
        if !$service || !defined $service->{desiredCount};

      $min_capacity = $max_capacity = $service->{desiredCount};
    }
  }

  return $TRUE
    if $dryrun;

  $app_autoscaling->register_scalable_target(
    service_namespace  => 'ecs',
    scalable_dimension => 'ecs:service:DesiredCount',
    resource_id        => $resource_id,
    min_capacity       => $min_capacity,
    max_capacity       => $max_capacity,
  );
  $app_autoscaling->check_result( message => 'ERROR: could not register scalable target for: [%s]', $resource_id );

  return $TRUE;
}

########################################################################
sub create_autoscaling_policy {
########################################################################
  my ( $self, %args ) = @_;

  my ( $resource_id, $policy_name, $policy_configuration, $app_autoscaling )
    = @args{qw(resource_id policy_name policy_configuration app_autoscaling)};

  my $scaling_policy = $app_autoscaling->put_scaling_policy(
    policy_name          => $policy_name,
    service_namespace    => 'ecs',
    scalable_dimension   => 'ecs:service:DesiredCount',
    resource_id          => $resource_id,
    policy_type          => 'TargetTrackingScaling',
    policy_configuration => $policy_configuration,
  );

  $app_autoscaling->check_result( message => 'ERROR: could not create scaling policy target for: [%s]', $resource_id );

  return $scaling_policy->{PolicyARN};
}

########################################################################
sub plan_scheduled_actions {
########################################################################
  my ( $self, %args ) = @_;

  my ( $resource_id, $app_autoscaling, $autoscaling_config ) = @args{qw(resource_id app_autoscaling autoscaling_config)};

  my $dryrun         = $self->get_dryrun;
  my $parsed_actions = $autoscaling_config->get_scheduled_actions;

  my $schedules = $app_autoscaling->describe_scheduled_actions(
    service_namespace  => 'ecs',
    resource_id        => $resource_id,
    scalable_dimension => 'ecs:service:DesiredCount',
  );
  $app_autoscaling->check_result( message => 'ERROR: could not describe scheduled actions' );

  my %actions = map { ( $_->{ScheduledActionName} => $_ ) } @{ $schedules->{ScheduledActions} // [] };
  my %changes;

  foreach my $action_name ( sort keys %{$parsed_actions} ) {
    my $action = $parsed_actions->{$action_name};

    foreach my $p ( [ out => 'ScaleOut' ], [ in => 'ScaleIn' ] ) {
      my ( $suffix, $scale_type ) = @{$p};

      my $name     = sprintf '%s-%s', $action_name, $suffix;
      my $aws_name = $self->create_default( 'scheduled-action-name', $name );
      my $existing = $actions{$aws_name};
      my $desired  = $action->{$scale_type};

      if ( $existing
        && $existing->{Schedule} eq $desired->{Schedule}
        && $existing->{ScalableTargetAction}->{MinCapacity} == $desired->{Action}->{MinCapacity}
        && $existing->{ScalableTargetAction}->{MaxCapacity} == $desired->{Action}->{MaxCapacity} ) {
        $self->log_info( 'autoscaling: scheduled action: [%s] has not changed...skipping', $name );
        $self->inc_existing_resources(
          'autoscaling:scheduled' => [
            sprintf '%s %s min_capacity:%d max_capacity:%d', $aws_name,
            $existing->{Schedule},                           $existing->{ScalableTargetAction}->{MinCapacity},
            $existing->{ScalableTargetAction}->{MaxCapacity}
          ]
        );
        next;
      }

      $self->log_warn( 'autoscaling: scheduled action: [%s] will be %s...%s',
        $name, $existing ? 'updated' : 'created', $dryrun );
      $self->inc_required_resources( 'autoscaling:scheduled-action' => [$name] );

      $changes{$name}     = $desired;
      $actions{$aws_name} = {
        ScheduledActionName  => $aws_name,
        Schedule             => $desired->{Schedule},
        ScalableTargetAction => $desired->{Action},
      };
    }
  }

  my $has_metric = $autoscaling_config->get_cpu || $autoscaling_config->get_requests;

  if ( !$has_metric ) {
    foreach my $p ( pairs %actions ) {
      my ( $name, $action ) = @{$p};
      my ( $min,  $max )    = @{ $action->{ScalableTargetAction} }{qw(MinCapacity MaxCapacity)};

      croak sprintf 'ERROR: schedule [%s] requires equal minimum (%d) and maximum (%d) capacities without metric scaling',
        $name, $min, $max
        if $min != $max;
    }
  }
  elsif (%actions) {
    my $max_scheduled_capacity = max map { $_->{ScalableTargetAction}->{MaxCapacity} } values %actions;
    my $max_capacity           = $autoscaling_config->get_max_capacity;

    croak sprintf 'ERROR: scheduled maximum capacity (%d) exceeds top-level max_capacity (%d)',
      $max_scheduled_capacity, $max_capacity
      if $max_scheduled_capacity > $max_capacity;
  }

  return \%changes;
}

########################################################################
sub build_scheduled_actions {
########################################################################
  my ( $self, %args ) = @_;

  my ( $resource_id, $changes ) = @args{qw(resource_id changes)};

  return
    if $self->get_dryrun;

  foreach my $name ( sort keys %{$changes} ) {
    my $action = $changes->{$name};

    $self->put_scheduled_action(
      name        => $name,
      resource_id => $resource_id,
      action      => $action->{Action},
      schedule    => $action->{Schedule},
    );
  }

  return;
}

# aws application-autoscaling put-scheduled-action \
#    --service-namespace ecs \
#    --resource-id service/app-fargatestack-website-cluster/apache \
#    --scalable-dimension ecs:service:DesiredCount \
#    --schedule 'cron(0 18 ? *  MON-FRI *)' \
#    --scheduled-action-name foo \
#    --scalable-target-action '{"MinCapacity":1, "MaxCapacity":2}'

########################################################################
sub put_scheduled_action {
########################################################################
  my ( $self, %args ) = @_;

  my ( $action_name, $resource_id, $schedule, $action ) = @args{qw(name resource_id schedule action)};

  my $app_autoscaling = $self->fetch_application_autoscaling;

  my $result = $app_autoscaling->put_scheduled_action(
    resource_id            => $resource_id,
    schedule               => $schedule,
    scalable_target_action => $action,
    name                   => $self->create_default( 'scheduled-action-name', $action_name ),
  );

  $app_autoscaling->check_result( message => 'ERROR: could not put scheduled event: [%s]', $action_name );

  return $result;
}

1;
