package Amazon::S3::Lite::Notification;

use strict;
use warnings;

use Amazon::S3::Lite::Constants qw(:booleans);
use Carp qw(croak);
use Digest::MD5 qw(md5);
use Encode qw(encode);
use MIME::Base64 qw(encode_base64);
use Scalar::Util qw(reftype);
use XML::Twig;

use Readonly;

# type => [ option with the ARN, entry's element, ARN's element ]
Readonly::Hash our %TARGETS => (
  lambda => [qw(lambda_arn CloudFunctionConfiguration CloudFunction)],
  sqs    => [qw(queue_arn QueueConfiguration Queue)],
);

use Role::Tiny;

########################################################################
# put_bucket_notification( $bucket, id => $id, type => $type, ... )
#
# Adds a notification, or replaces the one with the same id, and keeps
# the rest.
########################################################################
sub put_bucket_notification {
########################################################################
  my ( $self, $bucket, %options ) = @_;

  my $notification = $self->_notification_element(%options);

  my $configuration = $self->_get_notifications($bucket);

  foreach my $id ( $options{id}, @{ $options{replaces} // [] } ) {
    $self->_remove_notification( $configuration, $id );
  }

  $notification->paste( last_child => $configuration );

  return $self->_put_notifications( $bucket, $configuration, 'put_bucket_notification' );
}

########################################################################
# delete_bucket_notification( $bucket, $id )
#
# Deletes one notification and keeps the rest. Returns false if it isn't
# there.
########################################################################
sub delete_bucket_notification {
########################################################################
  my ( $self, $bucket, $id ) = @_;

  croak 'id is required'
    if !defined $id || !length $id;

  my $configuration = $self->_get_notifications($bucket);

  return $FALSE
    if !$self->_remove_notification( $configuration, $id );

  # Nothing is added, so AWS doesn't have to check the ones that are left.
  # It would refuse the request if one of their targets no longer exists.
  return $self->_put_notifications( $bucket, $configuration, 'delete_bucket_notification',
    'x-amz-skip-destination-validation' => 'true', );
}

########################################################################
sub _notification_url {
########################################################################
  my ( $self, $bucket ) = @_;

  croak 'bucket is required'
    if !defined $bucket || !length $bucket;

  return $self->_endpoint($bucket) . q{?notification=};
}

########################################################################
# Returns the XML itself, so that everything we don't know about is
# written back as it was.
########################################################################
sub _get_notifications {
########################################################################
  my ( $self, $bucket ) = @_;

  my $response = $self->_request( 'GET', $self->_notification_url($bucket) );

  $self->_croak_on_error( $response, 'get_bucket_notification_configuration' );

  my $configuration = XML::Twig->new( keep_spaces => $TRUE )->parse( $response->{content} )->root;

  croak 'unexpected response: ' . $configuration->tag
    if $configuration->tag ne 'NotificationConfiguration';

  # an element is freed with its document unless it is cut from it
  return $configuration->cut;
}

########################################################################
sub _put_notifications {
########################################################################
  my ( $self, $bucket, $configuration, $context, %headers ) = @_;

  my $xml = encode( 'UTF-8', $configuration->sprint );

  %headers = (
    %headers,
    'Content-Type'   => 'application/xml',
    'Content-Length' => length $xml,
    'Content-MD5'    => encode_base64( md5($xml), q{} ),
  );

  my $response = $self->_request( 'PUT', $self->_notification_url($bucket), \%headers, $xml );

  $self->_croak_on_error( $response, $context );

  return $TRUE;
}

########################################################################
sub _remove_notification {
########################################################################
  my ( $self, $configuration, $id ) = @_;

  my @found = grep { ( $_->first_child_text('Id') // q{} ) eq $id } $configuration->children;

  foreach my $element (@found) {
    $element->delete;
  }

  return scalar @found;
}

########################################################################
sub _notification_element {
########################################################################
  my ( $self, %options ) = @_;

  croak 'id is required'
    if !defined $options{id} || !length $options{id};

  my $target = $TARGETS{ $options{type} // q{} }
    or croak 'type must be lambda or sqs';

  my ( $arn, $element, $arn_element ) = @{$target};

  croak "$arn is required"
    if !$options{$arn};

  my @events = ref $options{events} ? @{ $options{events} } : grep {defined} $options{events};

  croak 'events is required'
    if !@events;

  croak 'replaces must be a list'
    if defined $options{replaces} && ( reftype( $options{replaces} ) // q{} ) ne 'ARRAY';

  my $notification = XML::Twig::Elt->new($element);

  $notification->insert_new_elt( last_child => 'Id',         $options{id} );
  $notification->insert_new_elt( last_child => $arn_element, $options{$arn} );

  foreach my $event (@events) {
    $notification->insert_new_elt( last_child => 'Event', $event );
  }

  my $filters = $options{filters} // {};

  # an empty prefix is the same as none
  my @names = grep { defined $filters->{$_} && length $filters->{$_} } sort keys %{$filters};

  return $notification
    if !@names;

  my $key = $notification->insert_new_elt( last_child => 'Filter' )->insert_new_elt( last_child => 'S3Key' );

  foreach my $name (@names) {
    my $rule = $key->insert_new_elt( last_child => 'FilterRule' );

    $rule->insert_new_elt( last_child => 'Name',  $name );
    $rule->insert_new_elt( last_child => 'Value', $filters->{$name} );
  }

  return $notification;
}

1;
