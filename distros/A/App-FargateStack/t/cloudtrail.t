#!/usr/bin/env perl

use strict;
use warnings;

use App::CloudTrail;
use App::FargateStack::CloudTrail;
use English qw(-no_match_vars);
use JSON;
use Test::More;

{
  package Local::Command;

  use Role::Tiny::With;
  with 'App::FargateStack::CloudTrail';

  sub new {
    my ( $class, $ct, @bounds ) = @_;

    return bless { ct => $ct, args => [ 'cloudtrail-events', 'example', @bounds ] }, $class;
  }

  sub common_args {
    return ( { events_role => { name => 'example-events' } }, { name => 'example-cluster' } );
  }

  sub get_args { return @{ shift->{args} }; }
  sub has_events { return 1; }
  sub fetch_cloudtrail { return shift->{ct}; }
}

my ( @calls, @clients, @credentials );

my $event = { eventID => 'event-1', eventName => 'RunTask', description => qq{example \x{2603}} };

my $result = {
  Events => [
    { EventId => 'event-1', EventTime => 1700000000, CloudTrailEvent => JSON->new->encode($event) },
    { EventId => 'event-2', EventTime => 1700000001, CloudTrailEvent => encode_json( { eventID => 'event-2' } ) },
  ],
};

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %args ) = @_;

    push @credentials, \%args;

    return bless {}, $class;
  };

  local *Amazon::API::CloudTrail::new = sub {
    my ( $class, %args ) = @_;

    push @clients, \%args;

    return bless {}, $class;
  };

  local *Amazon::API::CloudTrail::LookupEvents = sub {
    my ( $self, $parameters ) = @_;

    push @calls, $parameters;

    die $result
      if !ref $result;

    return $result;
  };

  local *App::CloudTrail::execute = sub { die 'unexpected AWS CLI invocation'; };

  my $ct = App::CloudTrail->new( profile => 'sandbox', region => 'us-east-1' );

  subtest 'native event lookup' => sub {
    my $events = $ct->lookup_events(
      attributes => { EventName => 'RunTask' },
      start_time => 1700000000,
      end_time   => 1700003600,
    );

    is_deeply $calls[-1],
      {
        LookupAttributes => [{ AttributeKey => 'EventName', AttributeValue => 'RunTask' }],
        StartTime        => 1700000000,
        EndTime          => 1700003600,
      },
      'native lookup parameters';

    is scalar @{$events}, 2, 'all returned events retained';
    is_deeply $events->[0]->{CloudTrailEvent}, $event, 'event payload decoded';
    is $events->[0]->{EventTime}, 1700000000, 'event timestamp retained';
    is $events->[1]->{CloudTrailEvent}->{eventID}, 'event-2', 'second event decoded';
    is_deeply( JSON->new->decode( $result->{Events}->[0]->{CloudTrailEvent} ), $event, 'raw response unchanged' );
    is $credentials[-1]->{profile}, 'sandbox', 'configured profile';
    is $clients[-1]->{region}, 'us-east-1', 'configured region';
    is $clients[-1]->{use_paginator}, 1, 'native pagination enabled';
    ok $ct->check_result, 'successful request recorded';
  };

  subtest 'optional parameters and empty result' => sub {
    $result = { Events => [] };

    is_deeply $ct->lookup_events( attributes => { Username => 'example' } ), [], 'no events';
    is_deeply $calls[-1], { LookupAttributes => [{ AttributeKey => 'Username', AttributeValue => 'example' }] },
      'omit unused time bounds';

    is_deeply $ct->lookup_events( start_time => 0 ), [], 'unfiltered lookup';
    is_deeply $calls[-1], { StartTime => 0 }, 'defined epoch retained';

    $result = {};
    is_deeply $ct->lookup_events, [], 'missing event list treated as empty';
    is_deeply $calls[-1], {}, 'no optional parameters';

    my $count = scalar @calls;
    my $ok = eval { $ct->lookup_events( attributes => { Username => 'example', EventName => 'RunTask' } ); 1 };
    ok !$ok, 'multiple lookup attributes rejected';
    like $EVAL_ERROR, qr/at most one lookup attribute/sm, 'actionable diagnostic';
    is scalar @calls, $count, 'invalid request not sent';
  };

  subtest 'command time range' => sub {
    local *App::FargateStack::Builder::Utils::time = sub { return 1700000000; };

    $result = { Events => [] };

    my $command = Local::Command->new( $ct, '2h', '1h' );
    my $ok = eval { $command->cmd_cloudtrail_events; 1 };

    ok !$ok, 'empty results stop before ECS lookup';
    like $EVAL_ERROR, qr/no events for/sm, 'expected no-event diagnostic';
    is_deeply $calls[-1],
      {
        LookupAttributes => [{ AttributeKey => 'EventName', AttributeValue => 'RunTask' }],
        StartTime        => 1699992800,
        EndTime          => 1699996400,
      },
      'both command bounds converted to epoch seconds';

    $command = Local::Command->new( $ct, '2h' );
    $ok = eval { $command->cmd_cloudtrail_events; 1 };

    ok !$ok, 'empty results stop unbounded lookup';
    like $EVAL_ERROR, qr/no events for/sm, 'expected no-event diagnostic';
    is_deeply $calls[-1],
      {
        LookupAttributes => [{ AttributeKey => 'EventName', AttributeValue => 'RunTask' }],
        StartTime        => 1699992800,
      },
      'omitted end time not sent to AWS';

    my $count = scalar @calls;

    $command = Local::Command->new( $ct, '1h', '2h' );
    $ok = eval { $command->cmd_cloudtrail_events; 1 };

    ok !$ok, 'reversed bounds rejected';
    like $EVAL_ERROR, qr/start > end/sm, 'invalid range diagnostic';
    is scalar @calls, $count, 'invalid range never reaches AWS';
  };

  subtest 'API errors' => sub {
    $result = "AccessDeniedException\n";

    my $ok = eval { $ct->lookup_events; 1 };
    ok !$ok, 'lookup failure propagates';
    like $EVAL_ERROR, qr/AccessDeniedException/sm, 'AWS error retained';
    is $ct->get_error_code, 1, 'failed request recorded';

    $result = { Events => [] };
    is_deeply $ct->lookup_events, [], 'next request succeeds';
    is $ct->get_error_code, 0, 'error cleared';
  };
}

done_testing;

1;
