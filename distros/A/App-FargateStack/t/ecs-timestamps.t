#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder::Utils qw(elapsed_time format_ecs_timestamp);
use Test::More;

subtest 'ECS timestamps' => sub {
  is format_ecs_timestamp(1700000000.125), '2023-11-14T22:13:20.125+00:00', 'epoch timestamp';
  is format_ecs_timestamp(1700000000.9999), '2023-11-14T22:13:21.000+00:00', 'millisecond rollover';
  is format_ecs_timestamp('2023-11-14T17:13:20.125-05:00'), '2023-11-14T17:13:20.125-05:00', 'legacy timestamp';
  is format_ecs_timestamp(undef), q{}, 'missing timestamp';

  no warnings qw(redefine once);

  local *App::FargateStack::Builder::Utils::time = sub { return 1700000125; };

  is elapsed_time(1700000000), '2:05', 'epoch elapsed time';
  is elapsed_time('2023-11-14T17:13:20.000-05:00'), '2:05', 'legacy elapsed time with time zone';
  is elapsed_time(undef), q{-}, 'missing start time';
  is elapsed_time('not-a-date'), q{-}, 'invalid start time';
};

done_testing;

1;
