package App::SQS;

# A simple SQS utility class that can check for the existence of a queue and create one if needed

use strict;
use warnings;

use Amazon::API::SQS;
use App::FargateStack::Constants;
use Carp;
use English qw(-no_match_vars);
use JSON;

use Role::Tiny::With;

with 'App::AWS';
with 'App::AWS::Native';

use parent qw(App::Command);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(
  qw(
    name
    visibility_timeout
    message_retention_period
    receive_message_wait_time_seconds
    max_receive_count
    delay_seconds
    maximum_message_size
    arn
    url
  )
);

########################################################################
sub _api_class { return 'Amazon::API::SQS'; }
########################################################################

########################################################################
sub set_attributes {
########################################################################
  my ( $self, $queue_url, $attributes ) = @_;

  $attributes = decode_json($attributes)
    if !ref $attributes;

  my %queue_attributes
    = map { $_ => ref $attributes->{$_} ? encode_json( $attributes->{$_} ) : sprintf '%s', $attributes->{$_} }
    keys %{$attributes};

  return $self->_request( 'SetQueueAttributes', { QueueUrl => $queue_url, Attributes => \%queue_attributes } );
}

########################################################################
sub get_queue_arn {
########################################################################
  my ( $self, $queue_url ) = @_;

  my $attributes = $self->get_queue_attributes(
    queue_url       => $queue_url,
    attribute_names => ['QueueArn'],
    query           => 'Attributes',
  );

  $self->check_result( message => 'ERROR: could not get attributes for queue [%s]', $queue_url );

  my $arn = $attributes->{QueueArn};

  croak sprintf 'ERROR: missing ARN for queue [%s]', $queue_url
    if !$arn;

  return $arn;
}

########################################################################
sub get_queue_attributes {
########################################################################
  my ( $self, %args ) = @_;

  my ( $queue_url, $attribute_names, $query ) = @args{qw(queue_url attribute_names query)};

  $queue_url //= $self->get_queue_url;

  return
    if !$queue_url;

  $attribute_names //= ['All'];

  return $self->_request( 'GetQueueAttributes', { QueueUrl => $queue_url, AttributeNames => $attribute_names }, $query, );
}

########################################################################
sub queue_exists {
########################################################################
  my ( $self, $queue_name ) = @_;

  my $url = $self->get_queue_url($queue_name);

  my $found = $self->check_result(
    message => 'ERROR: could not get queue [%s]',
    params  => [ $queue_name // $self->get_name ],
    regexp  => qr/\b(?:AWS\.SimpleQueueService\.NonExistentQueue|QueueDoesNotExist|NonExistentQueue)\b/xsm,
  );

  croak 'ERROR: missing queue URL in successful response'
    if $found && !$url;

  return $url;
}

########################################################################
sub get_queue_url {
########################################################################
  my ( $self, $queue_name ) = @_;

  $queue_name //= $self->get_name;

  croak 'ERROR: queue name is required'
    if !$queue_name;

  return $self->_request( 'GetQueueUrl', { QueueName => $queue_name }, 'QueueUrl' );
}

########################################################################
sub create_queue {
########################################################################
  my ( $self, $attributes, $tags ) = @_;

  $attributes //= {};

  my $queue_name = $attributes->{name} // $self->get_name;

  my $url = $self->queue_exists($queue_name);

  return { QueueUrl => $url }
    if $url;

  return $self->_request(
    'CreateQueue',
    { QueueName  => $queue_name,
      Attributes => $self->queue_attributes( $attributes, $TRUE ),
      $tags ? ( tags => $tags ) : (),
    }
  );
}

########################################################################
sub list_queue_tags {
########################################################################
  my ( $self, $url ) = @_;

  return $self->_request( 'ListQueueTags', { QueueUrl => $url }, 'Tags' );
}

########################################################################
sub list_dead_letter_source_queues {
########################################################################
  my ( $self, $url ) = @_;

  # Explicitly request a paginated response. Any additional page makes
  # the result unsuitable for the conservative teardown check.
  return $self->_request( 'ListDeadLetterSourceQueues', { QueueUrl => $url, MaxResults => 1000 }, undef, 0 );
}

########################################################################
sub delete_queue {
########################################################################
  my ( $self, $url ) = @_;

  return $self->_request( 'DeleteQueue', { QueueUrl => $url } );
}

########################################################################
sub queue_attributes {
########################################################################
  my ( $self, $attributes, $with_defaults ) = @_;

  my %defaults = (
    visibility_timeout                => $DEFAULT_SQS_VISIBILITY_TIMEOUT,
    message_retention_period          => $DEFAULT_SQS_MESSAGE_RETENTION_PERIOD,
    receive_message_wait_time_seconds => $DEFAULT_SQS_RECEIVE_MESSAGE_WAIT_TIME_SECONDS,
    delay_seconds                     => $DEFAULT_SQS_DELAY_SECONDS,
    maximum_message_size              => $DEFAULT_SQS_MAXIMUM_MESSAGE_SIZE,
  );

  my %queue_attributes;

  foreach my $attr ( keys %defaults ) {
    my $value = $attributes->{$attr};

    $value //= $self->get($attr) // $defaults{$attr}
      if $with_defaults;

    next if !defined $value;

    croak sprintf 'ERROR: queue attribute [%s] must be a nonnegative integer', $attr
      if ref $value || $value !~ /\A[0-9]+\z/xsm;

    my $param = join q{}, map {ucfirst} split /_/xsm, $attr;

    $queue_attributes{$param} = sprintf '%d', $value;
  }

  if ( my $dlq = $attributes->{dlq} ) {
    croak 'ERROR: you must provide a target ARN when configuring a dead letter queue'
      if !$dlq->{arn};

    croak 'ERROR: if you want a DLQ you have to set the max_receive_count'
      if !exists $attributes->{max_receive_count};

    my $count = $attributes->{max_receive_count} || $DEFAULT_SQS_MAX_RECEIVE_COUNT;

    croak 'ERROR: max_receive_count must be a positive integer'
      if ref $count || $count !~ /\A[0-9]+\z/xsm || $count < 1;

    $queue_attributes{RedrivePolicy} = encode_json(
      { deadLetterTargetArn => $dlq->{arn},
        maxReceiveCount     => sprintf( '%d', $count ),
      }
    );
  }

  return \%queue_attributes;
}

1;
