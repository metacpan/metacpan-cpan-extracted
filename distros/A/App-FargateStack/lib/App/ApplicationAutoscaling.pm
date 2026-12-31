#!/usr/bin/env perl
package App::ApplicationAutoscaling;

use strict;
use warnings;

use Amazon::API::ApplicationAutoScaling;
use JSON;

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

use parent qw(App::Command);

# This command defines the "what" and "how" of scaling.
# It tells Auto Scaling to keep the requests per task at 500.

# This command registers your service with Application Auto Scaling.
# Replace the placeholders with your actual values.

=pod

 aws application-autoscaling register-scalable-target \
   --service-namespace ecs \
   --scalable-dimension ecs:service:DesiredCount \
   --resource-id service/YOUR_CLUSTER_NAME/YOUR_SERVICE_NAME \
   --min-capacity 1 \
   --max-capacity 10
 
 
 aws application-autoscaling put-scaling-policy \
   --policy-name "alb-requests-per-minute-policy" \
   --service-namespace ecs \
   --scalable-dimension ecs:service:DesiredCount \
   --resource-id service/YOUR_CLUSTER_NAME/YOUR_SERVICE_NAME \
   --policy-type TargetTrackingScaling \
   --target-tracking-scaling-policy-configuration '{
       "TargetValue": 500.0,
       "PredefinedMetricSpecification": {
         "PredefinedMetricType": "ALBRequestCountPerTarget",
         "ResourceLabel": "YOUR_ALB_AND_TARGET_GROUP_LABEL"
       },
       "ScaleOutCooldown": 60,
       "ScaleInCooldown": 300
     }'
 
=cut

########################################################################
sub _api_class { return 'Amazon::API::ApplicationAutoScaling'; }
########################################################################

########################################################################
sub register_scalable_target {
########################################################################
  my ( $self, %args ) = @_;

  my ( $query, $service_namespace, $resource_id, $min_capacity, $max_capacity, $scalable_dimension )
    = @args{qw(query service_namespace resource_id min_capacity max_capacity scalable_dimension)};

  return $self->_request(
    'RegisterScalableTarget',
    { ServiceNamespace  => $service_namespace,
      ScalableDimension => $scalable_dimension,
      ResourceId        => $resource_id,
      defined $min_capacity ? ( MinCapacity => 0 + $min_capacity ) : (),
      defined $max_capacity ? ( MaxCapacity => 0 + $max_capacity ) : (),
    },
    $query,
  );
}

########################################################################
sub put_scaling_policy {
########################################################################
  my ( $self, %args ) = @_;

  my ( $query, $policy_name, $service_namespace, $scalable_dimension, $resource_id, $policy_type, $policy_configuration )
    = @args{qw(query policy_name service_namespace scalable_dimension resource_id policy_type policy_configuration)};

  $policy_configuration = decode_json($policy_configuration)
    if defined $policy_configuration && !ref $policy_configuration;

  return $self->_request(
    'PutScalingPolicy',
    { PolicyName                               => $policy_name,
      ServiceNamespace                         => $service_namespace,
      ScalableDimension                        => $scalable_dimension,
      ResourceId                               => $resource_id,
      PolicyType                               => $policy_type,
      TargetTrackingScalingPolicyConfiguration => $policy_configuration,
    },
    $query,
  );
}

########################################################################
sub delete_scaling_policy {
########################################################################
  my ( $self, %args ) = @_;

  my ( $query, $service_namespace, $policy_name, $scalable_dimension, $resource_id )
    = @args{qw(query service_namespace policy_name scalable_dimension resource_id)};

  return $self->_request(
    'DeleteScalingPolicy',
    { PolicyName        => $policy_name,
      ServiceNamespace  => $service_namespace,
      ScalableDimension => $scalable_dimension,
      ResourceId        => $resource_id,
    },
    $query,
  );
}

########################################################################
sub put_scheduled_action {
########################################################################
  my ( $self, %args ) = @_;

  my ( $query, $service_namespace, $scalable_dimension, $resource_id, $scheduled_action_name, $schedule,
    $scalable_target_action )
    = @args{qw(query service_namespace scalable_dimension resource_id name schedule scalable_target_action)};

  $scalable_target_action = decode_json($scalable_target_action)
    if defined $scalable_target_action && !ref $scalable_target_action;

  return $self->_request(
    'PutScheduledAction',
    { ServiceNamespace     => $service_namespace // 'ecs',
      ResourceId           => $resource_id,
      ScalableDimension    => $scalable_dimension // 'ecs:service:DesiredCount',
      Schedule             => $schedule,
      ScheduledActionName  => $scheduled_action_name,
      ScalableTargetAction => $scalable_target_action,
    },
    $query,
  );
}

########################################################################
sub describe_scaling_policies {
########################################################################
  my ( $self, %args ) = @_;

  my ( $service_namespace, $policy_names, $resource_id, $scalable_dimension, $query )
    = @args{qw(service_namespace policy_names resource_id scalable_dimension query)};

  $policy_names = [$policy_names]
    if defined $policy_names && !ref $policy_names;

  return $self->_request(
    'DescribeScalingPolicies',
    { ServiceNamespace => $service_namespace,
      $policy_names       ? ( PolicyNames       => $policy_names )       : (),
      $resource_id        ? ( ResourceId        => $resource_id )        : (),
      $scalable_dimension ? ( ScalableDimension => $scalable_dimension ) : (),
    },
    $query,
  );
}

########################################################################
sub describe_scalable_targets {
########################################################################
  my ( $self, %args ) = @_;

  my ( $service_namespace, $resource_id, $scalable_dimension, $query )
    = @args{qw(service_namespace resource_id scalable_dimension query)};

  return $self->_request(
    'DescribeScalableTargets',
    { ServiceNamespace => $service_namespace,
      $resource_id        ? ( ResourceIds       => [$resource_id] )      : (),
      $scalable_dimension ? ( ScalableDimension => $scalable_dimension ) : (),
    },
    $query,
  );
}

########################################################################
sub describe_scheduled_actions {
########################################################################
  my ( $self, %args ) = @_;

  my ( $service_namespace, $scheduled_action_name, $resource_id, $scalable_dimension, $query )
    = @args{qw(service_namespace scheduled_action_name resource_id scalable_dimension query)};

  $service_namespace //= 'ecs';

  return $self->_request(
    'DescribeScheduledActions',
    { ServiceNamespace => $service_namespace,
      $scheduled_action_name ? ( ScheduledActionNames => [$scheduled_action_name] ) : (),
      $resource_id           ? ( ResourceId           => $resource_id )             : (),
      $scalable_dimension    ? ( ScalableDimension    => $scalable_dimension )      : (),
    },
    $query,
  );
}

########################################################################
sub delete_scheduled_action {
########################################################################
  my ( $self, %args ) = @_;

  my ( $service_namespace, $scheduled_action_name, $resource_id, $scalable_dimension, $query )
    = @args{qw(service_namespace scheduled_action_name resource_id scalable_dimension query)};

  $service_namespace //= 'ecs';

  return $self->_request(
    'DeleteScheduledAction',
    { ServiceNamespace    => $service_namespace,
      ScheduledActionName => $scheduled_action_name,
      ResourceId          => $resource_id,
      ScalableDimension   => $scalable_dimension,
    },
    $query,
  );
}

1;
