package App::Logs;

# ECS logging utilities for CloudWatch

use strict;
use warnings;

use Amazon::API::CloudWatchLogs;
use App::FargateStack::Constants;
use Carp;
use JSON;
use List::Util qw(any);

use parent qw(App::Command);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(log_group_name log_stream_name));

########################################################################
sub _api_class { return 'Amazon::API::CloudWatchLogs'; }
########################################################################

########################################################################
sub describe_log_groups {
########################################################################
  my ( $self, $log_group_name, $query ) = @_;

  $log_group_name //= $self->get_log_group_name;

  return $self->_request( 'DescribeLogGroups', { $log_group_name ? ( logGroupNamePrefix => $log_group_name ) : () }, $query );
}

########################################################################
sub delete_log_group {
########################################################################
  my ( $self, $log_group_name, $query ) = @_;

  $log_group_name //= $self->get_log_group_name;

  return $self->_request( 'DeleteLogGroup', { logGroupName => $log_group_name }, $query );
}

########################################################################
sub log_group_exists {
########################################################################
  my ( $self, $log_group_name ) = @_;

  $log_group_name //= $self->get_log_group_name;

  my $groups = $self->describe_log_groups( $log_group_name, 'logGroups' );

  return
    if !defined $groups;

  my @matches = grep { $_->{logGroupName} eq $log_group_name } @{$groups};

  $self->set_last_result( JSON->new->utf8->encode( \@matches ) );

  return $matches[0];
}

########################################################################
sub create_log_group {
########################################################################
  my ( $self, $log_group_name ) = @_;

  $log_group_name //= $self->get_log_group_name;

  my $log_group = $self->log_group_exists($log_group_name);

  return $log_group
    if $log_group;

  $self->check_result( message => 'could not inspect log group %s', $log_group_name );

  $self->_request( 'CreateLogGroup', { logGroupName => $log_group_name } );

  $self->check_result( message => 'could not create log group %s', $log_group_name );

  $log_group = $self->log_group_exists($log_group_name);

  $self->check_result( message => 'could not inspect log group %s', $log_group_name );

  croak sprintf 'log group %s not found after creation', $log_group_name
    if !$log_group;

  return $log_group;
}

########################################################################
sub get_log_events {
########################################################################
  my ( $self, $log_group, $log_stream, $query ) = @_;

  $log_stream //= $self->get_log_stream_name;
  $log_group  //= $self->get_log_group_name;

  return $self->_request( 'GetLogEvents',
    { logGroupName => $log_group, logStreamName => $log_stream, startFromHead => JSON::true },
    $query, 0 );
}

########################################################################
sub get_next_log_events {
########################################################################
  my ( $self, $token ) = @_;

  my $log_stream = $self->get_log_stream_name;
  my $log_group  = $self->get_log_group_name;

  croak "set log_stream_name and log_group_name first\n"
    if !$log_stream || !$log_group;

  croak "usage: get_next_log_events(token)\n"
    if !$token;

  return $self->_request( 'GetLogEvents',
    { logGroupName => $log_group, logStreamName => $log_stream, startFromHead => JSON::true, nextToken => $token },
    undef, 0 );
}

########################################################################
sub filter_log_events {
########################################################################
  my ( $self, $parameters ) = @_;

  return $self->_request( 'FilterLogEvents', $parameters );
}

########################################################################
sub put_retention_policy {
########################################################################
  my ( $self, $log_group, $retention_days ) = @_;

  croak sprintf 'ERROR: %s is not a valid retention period', $retention_days
    if !any { $retention_days == $_ } @{$CLOUDWATCH_LOGS_RETENTION_DAYS};

  return $self->_request( 'PutRetentionPolicy', { logGroupName => $log_group, retentionInDays => $retention_days } );
}

########################################################################
sub delete_retention_policy {
########################################################################
  my ( $self, $log_group ) = @_;

  return $self->_request( 'DeleteRetentionPolicy', { logGroupName => $log_group } );
}

1;
