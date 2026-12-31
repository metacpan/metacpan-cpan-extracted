#!/usr/bin/env perl

use strict;
use warnings;

use App::Logs;
use English qw(-no_match_vars);
use JSON;
use Test::More;

my $group  = '/ecs/app-fargatestack/test';
my $stream = 'test/test/task';
my $existing = { logGroupName => $group, arn => 'arn:aws:logs:us-east-1:123456789012:log-group:test:*' };
my $similar = { logGroupName => "$group-other" };
my $page = { events => [ { timestamp => 100, message => 'hello' } ], nextForwardToken => 'forward-token' };

my ( @clients, @calls );
my $groups = [$similar, $existing];
my $error;
my $filter_response;

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ($class) = @_;

    return bless {}, $class;
  };

  local *Amazon::API::CloudWatchLogs::new = sub {
    my ( $class, %options ) = @_;

    push @clients, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::CloudWatchLogs::DescribeLogGroups = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ DescribeLogGroups => $parameters ];

    die $error
      if $error;

    return { logGroups => $groups };
  };

  local *Amazon::API::CloudWatchLogs::CreateLogGroup = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ CreateLogGroup => $parameters ];

    push @{$groups}, $existing;

    return {};
  };

  local *Amazon::API::CloudWatchLogs::GetLogEvents = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ GetLogEvents => $parameters ];

    return $page;
  };

  local *Amazon::API::CloudWatchLogs::FilterLogEvents = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ FilterLogEvents => { %{$parameters} } ];

    die $error
      if $error;

    return $filter_response;
  };

  local *Amazon::API::CloudWatchLogs::PutRetentionPolicy = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ PutRetentionPolicy => $parameters ];

    return {};
  };

  local *Amazon::API::CloudWatchLogs::DeleteRetentionPolicy = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ DeleteRetentionPolicy => $parameters ];

    return {};
  };

  local *Amazon::API::CloudWatchLogs::DeleteLogGroup = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ DeleteLogGroup => $parameters ];

    return {};
  };

  local *App::Logs::execute = sub { die 'unexpected AWS CLI invocation'; };

  my $logs = App::Logs->new(
    profile         => 'sandbox',
    region          => 'us-east-1',
    log_group_name  => $group,
    log_stream_name => $stream,
  );

  subtest 'log group discovery and creation' => sub {
    is_deeply $logs->describe_log_groups, { logGroups => $groups }, 'describe response';
    is_deeply $calls[-1], [ DescribeLogGroups => { logGroupNamePrefix => $group } ], 'prefix request';
    is $clients[-1]->{use_paginator}, 1, 'automatic discovery pagination';
    is_deeply $logs->log_group_exists, $existing, 'exact name rather than prefix';
    is_deeply decode_json( $logs->get_last_result ), [$existing], 'exact selection recorded';

    my $before = scalar @calls;
    is_deeply $logs->create_log_group, $existing, 'existing group';
    is scalar @calls, $before + 1, 'existing group is not created again';

    $groups = [$similar];
    ok !defined $logs->log_group_exists, 'prefix alone does not match';
    ok $logs->check_result, 'missing group is not an API error';
    is_deeply $logs->create_log_group, $existing, 'create and rediscover';
    is_deeply $calls[-2], [ CreateLogGroup => { logGroupName => $group } ], 'create request';

    $error = "simulated discovery failure\n";
    $before = scalar @calls;
    eval { $logs->create_log_group; };
    like $EVAL_ERROR, qr/simulated discovery failure/sm, 'discovery failure propagated';
    is scalar @calls, $before + 1, 'failed discovery does not attempt creation';
    $error = undef;
  };

  subtest 'event pagination' => sub {
    is_deeply $logs->get_log_events, $page, 'initial page and token';
    my $parameters = { logGroupName => $group, logStreamName => $stream, startFromHead => JSON::true };
    is_deeply $calls[-1], [ GetLogEvents => $parameters ], 'initial event request';
    is $clients[-1]->{use_paginator}, 0, 'explicit event pagination';
    my $before = scalar @clients;

    is_deeply $logs->get_next_log_events('forward-token'), $page, 'continuation response';
    is_deeply $calls[-1], [ GetLogEvents => { %{$parameters}, nextToken => 'forward-token' } ], 'forward token request';
    is scalar @clients, $before, 'page client reused';
  };

  subtest 'filter event pagination' => sub {
    my $filter = { logGroupName => $group, logStreamNamePrefix => 'test/test', startTime => 100, endTime => 200 };
    my $event = { timestamp => 200, message => 'world' };
    my $searched = { logStreamName => $stream, searchedCompletely => JSON::true };
    my $expected = { events => [ @{ $page->{events} }, $event ], searchedLogStreams => [$searched] };

    $filter_response = $expected;
    my $before = scalar @calls;
    my $client_count = scalar @clients;

    is_deeply $logs->filter_log_events($filter), $expected, 'native aggregate response';
    is_deeply $calls[-1], [ FilterLogEvents => $filter ], 'filter parameters';
    is scalar @calls, $before + 1, 'pagination delegated to Amazon::API';
    ok !exists $filter->{nextToken}, 'caller parameters unchanged';
    is $clients[-1]->{use_paginator}, 1, 'automatic pagination enabled';
    is scalar @clients, $client_count + 1, 'pagination mode changes client';
    is_deeply decode_json( $logs->get_last_result ), $expected, 'aggregate JSON result';
    ok $logs->check_result, 'filter success';

    $error = "simulated filter failure\n";
    ok !defined $logs->filter_log_events($filter), 'filter failure';
    like $logs->get_error, qr/simulated filter failure/sm, 'underlying failure retained';
    is $logs->get_last_result, q{}, 'stale result discarded';
    is $logs->get_error_code, 1, 'failure recorded';

    $error = undef;
    $filter_response = { events => [] };
    is_deeply $logs->filter_log_events($filter), $filter_response, 'empty results';
    ok $logs->check_result, 'subsequent success clears failure';
    is scalar @clients, $client_count + 1, 'automatic pagination client reused';

    $logs->describe_log_groups;
    is $clients[-1]->{use_paginator}, 1, 'automatic pagination retained for discovery';
  };

  subtest 'retention and deletion' => sub {
    is_deeply $logs->put_retention_policy( $group, 14 ), {}, 'successful empty response';
    is_deeply $calls[-1], [ PutRetentionPolicy => { logGroupName => $group, retentionInDays => 14 } ], 'retention request';
    ok $logs->check_result, 'successful mutation';

    my $before = scalar @calls;
    eval { $logs->put_retention_policy( $group, 2 ); };
    like $EVAL_ERROR, qr/2 is not a valid retention period/sm, 'invalid retention rejected';
    is scalar @calls, $before, 'invalid retention does not reach AWS';

    is_deeply $logs->delete_retention_policy($group), {}, 'remove retention policy';
    is_deeply $calls[-1], [ DeleteRetentionPolicy => { logGroupName => $group } ], 'remove retention request';
    is_deeply $logs->delete_log_group, {}, 'delete log group';
    is_deeply $calls[-1], [ DeleteLogGroup => { logGroupName => $group } ], 'delete request';
  };
}

done_testing;

1;
