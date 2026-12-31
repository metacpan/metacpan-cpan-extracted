package App::FargateStack::Builder::SQSQueue;

use strict;
use warnings;

use App::SQS;
use App::FargateStack::Constants;
use App::FargateStack::Builder::Utils;
use App::FargateStack::Ownership qw(owner_tag retain_resource);

use Carp;
use Data::Dumper;
use English qw(-no_match_vars);
use JSON;
use Scalar::Util qw(reftype);

use Role::Tiny;

########################################################################
# Creates an SQS queue and possibly a dead letter queue
########################################################################
# YAML configuration syntax:
########################################################################
# queue:
#   name: queue-name # required if queue: defined
#   max_receive_count:  # if exists, we will create a DLQ
# optional queue attributes (use Amazon's defaults)
#   visibility_timeout:
#   maximum_message_size:
#   delay_seconds:
#   receive_message_wait_time_seconds:
#   message_retention_period:
# dlq:
#   name: optional, default queue-name-dlq
# optional queue attributes
#
########################################################################
sub build_queue {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun ) = $self->common_args(qw(config dryrun));

  my ( $queue, $dlq ) = @{$config}{qw(queue dlq)};

  return
    if !$queue || !$queue->{name};

  retain_resource( $queue, $TRUE );

  croak 'ERROR: use queue.retain for both queues; dlq.retain is not supported'
    if $dlq && exists $dlq->{retain};

  my $sqs      = $self->fetch_sqs;
  my $want_dlq = exists $queue->{max_receive_count};

  my ( $dlq_current, $dlq_changes );

  if ($want_dlq) {
    $dlq //= {};
    $config->{dlq} = $dlq;
    $dlq->{name} //= sprintf '%s-dlq', $queue->{name};

    croak 'ERROR: main queue and DLQ must have different names'
      if $dlq->{name} eq $queue->{name};
  }

  # Always inspect the live queue, even when configuration is cached.
  my $queue_current = $self->inspect_queue( $sqs, $queue, 'queue' );

  $self->log_info( 'queue: [%s] existing redrive policy retained; no max_receive_count configured', $queue->{name} )
    if !$want_dlq && $queue_current && $queue_current->{RedrivePolicy};

  if ($want_dlq) {
    $dlq_current = $self->inspect_queue( $sqs, $dlq, 'queue:dlq' );
    my $dlq_attributes = $sqs->queue_attributes( { %{$dlq}, dlq => undef } );
    $dlq_changes = $self->queue_attribute_changes( $dlq, $dlq_current, $dlq_attributes, 'queue:dlq' );
  }

  # A missing DLQ has a predictable ARN for plan and drift detection.
  # Do not create it before requiring force for a changed existing queue.
  my $target     = $want_dlq ? { arn => $dlq->{arn} // planned_queue_arn( $config, $dlq ) } : undef;
  my $attributes = $sqs->queue_attributes( { %{$queue}, dlq => $target } );
  my $changes    = $self->queue_attribute_changes( $queue, $queue_current, $attributes, 'queue' );

  if ( !$dryrun && !$self->get_force && ( keys %{$changes} || ( $dlq_changes && keys %{$dlq_changes} ) ) ) {
    croak 'ERROR: existing SQS queue attributes differ; run plan and use --force to reconcile';
  }

  return
    if $dryrun;

  if ($want_dlq) {
    if ( !$dlq_current ) {
      $self->create_stack_queue( $sqs, $dlq, undef );
    }
    else {
      $self->update_queue_attributes( $sqs, $dlq, $dlq_changes );
    }
  }

  if ( !$queue_current ) {
    $self->create_stack_queue( $sqs, $queue, $want_dlq ? $dlq : undef );
  }
  else {
    # Use the ARN returned by SQS after provisioning the DLQ.
    if ( $want_dlq && exists $changes->{RedrivePolicy} ) {
      $changes->{RedrivePolicy} = $sqs->queue_attributes( { %{$queue}, dlq => $dlq } )->{RedrivePolicy};
    }

    $self->update_queue_attributes( $sqs, $queue, $changes );
  }

  return;
}

########################################################################
sub planned_queue_arn {
########################################################################
  my ( $config, $queue ) = @_;

  croak 'ERROR: account and region are required to plan a queue ARN'
    if !$config->{account} || !$config->{region};

  return sprintf $QUEUE_ARN_TEMPLATE, $config->{region}, $config->{account}, $queue->{name};
}

########################################################################
sub inspect_queue {
########################################################################
  my ( $self, $sqs, $queue, $resource ) = @_;

  my ( $config, $dryrun ) = $self->common_args(qw(config dryrun));

  my $url = $self->queue_exists( sqs => $sqs, %{$queue} );

  if ( !$url ) {
    delete @{$queue}{qw(url arn)};

    $self->log_warn( 'queue: [%s] will be created...%s', $queue->{name}, $dryrun );
    $self->inc_required_resources( $resource => $queue->{name} );

    $queue->{arn} = planned_queue_arn( $config, $queue )
      if $dryrun;

    return;
  }

  my $attributes = $sqs->get_queue_attributes( queue_url => $url, query => 'Attributes' );
  $sqs->check_result( message => 'ERROR: could not get attributes for queue [%s]', params => [ $queue->{name} ] );

  croak sprintf 'ERROR: missing attributes or ARN for queue [%s]', $queue->{name}
    if !ref $attributes || reftype($attributes) ne 'HASH' || !$attributes->{QueueArn};

  @{$queue}{qw(url arn)} = ( $url, $attributes->{QueueArn} );
  $self->inc_existing_resources( $resource => $url );

  return $attributes;
}

########################################################################
sub queue_attribute_changes {
########################################################################
  my ( $self, $queue, $current, $desired, $resource ) = @_;

  my %changes;

  return \%changes
    if !$current;

  foreach my $attribute ( sort keys %{$desired} ) {
    my $before = $current->{$attribute};
    my $after  = $desired->{$attribute};

    next if defined $before && $before eq $after;

    if ( $attribute eq 'RedrivePolicy' && defined $before && length $before ) {
      my $existing = eval { decode_json($before); };
      my $proposed = decode_json($after);

      croak sprintf 'ERROR: invalid live RedrivePolicy for [%s]', $queue->{name}
        if !ref $existing
        || reftype($existing) ne 'HASH'
        || !$existing->{deadLetterTargetArn}
        || !defined $existing->{maxReceiveCount}
        || $existing->{maxReceiveCount} !~ /\A[0-9]+\z/xsm;

      next
        if $existing->{deadLetterTargetArn} eq $proposed->{deadLetterTargetArn}
        && $existing->{maxReceiveCount} == $proposed->{maxReceiveCount};
    }

    $changes{$attribute} = $after;

    $self->log_warn( 'queue: [%s] %s: [%s] -> [%s] (requires --force to apply)',
      $queue->{name}, $attribute, $before // 'not configured', $after );
  }

  $self->inc_required_resources( "$resource:attributes" => $queue->{name} )
    if keys %changes;

  return \%changes;
}

########################################################################
sub update_queue_attributes {
########################################################################
  my ( $self, $sqs, $queue, $changes ) = @_;

  return
    if !keys %{$changes};

  $sqs->set_attributes( $queue->{url}, $changes );
  $sqs->check_result( message => 'ERROR: could not update queue [%s]', params => [ $queue->{name} ] );

  $self->log_info( 'queue: [%s] attributes updated', $queue->{name} );

  return;
}

########################################################################
sub create_stack_queue {
########################################################################
  my ( $self, $sqs, $queue, $dlq ) = @_;

  my $tags   = { CreatedBy => owner_tag( $self->get_config ) };
  my $result = $sqs->create_queue( { %{$queue}, dlq => $dlq }, $tags );

  $sqs->check_result( message => 'ERROR: could not create queue [%s]', params => [ $queue->{name} ] );

  croak sprintf 'ERROR: no URL returned for created queue [%s]', $queue->{name}
    if !$result || !$result->{QueueUrl};

  $queue->{url} = $result->{QueueUrl};
  $queue->{arn} = $sqs->get_queue_arn( $queue->{url} );

  $self->log_warn( 'queue: successfully created queue [%s]', $queue->{name} );

  return;
}

########################################################################
sub queue_exists {
########################################################################
  my ( $self, %args ) = @_;

  my ( $sqs, $queue_name ) = @args{qw(sqs name)};

  my $queue_url = $sqs->queue_exists($queue_name);

  return
    if !$queue_url;

  $self->log_info( 'queue: [%s] exists', $queue_name );

  return $queue_url;
}

use Readonly;

Readonly our %SQS_IAM_PROFILES => (

  consumer => [
    qw(
      sqs:ReceiveMessage
      sqs:DeleteMessage
      sqs:ChangeMessageVisibility
    )
  ],
  producer => [
    qw(
      sqs:SendMessage
      sqs:GetQueueAttributes
    )
  ],
  admin => ['sqs:*'],
  none  => [],
);

########################################################################
sub add_queue_policy {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  my @policy;

  foreach my $queue_type (qw(queue dlq)) {
    my $queue_config = $config->{$queue_type};
    next if !$queue_config;
    next if $queue_type eq 'dlq' && !exists $config->{queue}->{max_receive_count};

    # Ensure the essential 'arn' key exists before proceeding.
    # This prevents generating a malformed policy.
    if ( !defined $queue_config->{arn} ) {
      croak("Configuration for '$queue_type' is missing the required 'arn' key.");
    }

    # e.g., "SQSAllowQueuePolicy" instead of "SQSAllowqueuePolicy"
    my $sid = sprintf 'SQSAllow%sPolicy', ucfirst $queue_type;

    # Check the return value before pushing to be fully robust.
    if ( my $statement = create_iam_permissions( $sid, $queue_config ) ) {
      push @policy, $statement;
    }
  }

  return @policy;
}

########################################################################
sub create_iam_permissions {
########################################################################
  my ( $sid, $queue ) = @_;

  my $permissions = $queue->{permissions} // {};

  my $profile = $permissions->{profile} // 'consumer';

  croak sprintf "ERROR: profile must be one of %s\n", join q{ | }, keys %SQS_IAM_PROFILES
    if !exists $SQS_IAM_PROFILES{$profile};

  my %iam_permissions = map { $_ => 1 } @{ $SQS_IAM_PROFILES{$profile} };
  @iam_permissions{ @{ $permissions->{include} // [] } } = 1;

  delete @iam_permissions{ @{ $permissions->{exclude} // [] } };

  carp sprintf "WARNING: no permissions are being applied to %s\n", $queue->{arn}
    if !keys %iam_permissions;

  return {
    Sid      => $sid,
    Effect   => 'Allow',
    Action   => [ keys %iam_permissions ],
    Resource => [ $queue->{arn} ],
  };
}

1;
