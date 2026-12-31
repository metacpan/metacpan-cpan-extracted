#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use App::FargateStack::Builder::TaskDefinition;
use English qw(-no_match_vars);
use Test::More;

my $define = \&App::FargateStack::Builder::TaskDefinition::define_task_size;

########################################################################
sub sizes {
########################################################################
  my ( $task, $type ) = @_;

  return [ ( $define->( $task, $type // 'task' ) )[ 0, 1 ] ];
}

subtest 'defaults' => sub {
  my @cases = (
    [ {}, 'task', 'tiny', [ 256, 512 ] ],
    [ { schedule => 'rate(1 day)' }, 'task', 'medium', [ 1024, 2048 ] ],
    [ {}, 'daemon', 'medium', [ 1024, 2048 ] ],
    [ {}, 'https',  'medium', [ 1024, 2048 ] ],
  );

  foreach my $case (@cases) {
    my ( $task, $type, $size, $expected ) = @{$case};
    is_deeply sizes( $task, $type ), $expected, "$type default";
    is $task->{size}, $size, 'profile recorded';
    ok !exists $task->{cpu} && !exists $task->{memory}, 'profile values not saved';
  }
};

subtest 'changing size' => sub {
  my $task = {};
  sizes($task);
  $task->{size} = 'large';
  is_deeply sizes($task), [ 2048, 4096 ], 'new size used';

  # Configuration written by an earlier version.
  $task = { size => 'tiny', cpu => 256, memory => 512 };
  is_deeply sizes($task), [ 256, 512 ], 'size unchanged on upgrade';
  is_deeply $task, { size => 'tiny' }, 'redundant values removed';
};

subtest 'explicit values' => sub {
  my $task = { cpu => 512, memory => 3072 };
  is_deeply sizes($task), [ 512, 3072 ], 'cpu and memory';
  is_deeply $task, { cpu => 512, memory => 3072 }, 'configuration unchanged';

  $task = { size => 'small', memory => 2048 };
  is_deeply sizes($task), [ 512, 2048 ], 'one override of a profile';
  is_deeply $task, { size => 'small', memory => 2048 }, 'override retained';

  $task = { size => 'large', cpu => 256, memory => 512 };
  ok !eval { sizes($task); 1; }, 'conflicting settings rejected';
  like $EVAL_ERROR, qr/size\s\[large\].*cpu:\s256.*Remove\ssize/xsm, 'diagnostic';

  ok !eval { sizes( { size => 'huge' } ); 1; }, 'unknown profile rejected';
  like $EVAL_ERROR, qr/unknown\sprofile/xsm, 'diagnostic';
};

subtest 'resource count' => sub {
  my $count = \&App::FargateStack::Builder::count_resources;

  is $count->(undef), 0, 'none';
  is $count->( { cluster => 'a', role => [ 'b', 'c' ], task => [ sub { return 'd'; } ], group => sub { return 'e'; } } ), 5,
    'counts every resource, not resource types';
};

done_testing;

1;
