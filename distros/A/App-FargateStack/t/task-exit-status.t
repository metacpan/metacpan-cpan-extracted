#!/usr/bin/env perl

use strict;
use warnings;

BEGIN {
  # Simulate polling without sleeping between mocked ECS responses.
  *CORE::GLOBAL::sleep = sub { return 0; };
}

use App::FargateStack;
use App::Logs;
use English qw(-no_match_vars);
use Test::More;

{
  package Local::TaskRunner;

  use parent qw(App::FargateStack);

  sub new {
    my ( $class, %options ) = @_;

    return bless { wait => 1, timeout => 5, %options }, $class;
  }

  sub common_args {
    my ( $self, @keys ) = @_;

    my %values = (
      config => { app => { name => 'smoke' }, log_group => { name => '/ecs/smoke' } },
      tasks => { smoke => { type => 'task' } },
      cluster => { name => 'smoke-cluster' },
      security_groups => { fargate => { group_id => 'sg-test' } },
      dryrun => $self->{dryrun},
    );

    return @values{@keys};
  }

  sub get_default_task_name { return 'smoke'; }
  sub get_subnet_id         { return shift->{subnet_id}; }
  sub get_subnets           { return shift->{subnets} // { private => ['subnet-test'] }; }
  sub check_latest_image    { return; }
  sub check_name_conflicts  { return 1; }
  sub get_wait              { return shift->{wait}; }
  sub get_task_timeout      { return shift->{timeout}; }
  sub get_global_options    { return {}; }
  sub fetch_ecs             { return shift; }
  sub get_ecs               { return shift; }
  sub get_error             { return 'simulated error'; }
  sub get_logger            { return shift; }
  sub log_trace             { return; }
  sub log_warn              { return; }
  sub log_error             { return; }
  sub error                 { return; }
  sub check_result          { return; }

  sub run_task {
    my ( $self, %args ) = @_;

    $self->{network} = $args{network_configuration};

    return $self->{launch}
      if exists $self->{launch};

    return { tasks => [ { taskArn => 'arn:task/smoke' } ], failures => [] };
  }

  sub describe_tasks {
    my ($self) = @_;

    ++$self->{polls};

    return [ {
      lastStatus    => $self->{status} // 'STOPPED',
      stoppedReason => 'test reason',
      containers    => [ { exitCode => $self->{exit_code} } ],
    } ];
  }
}

subtest 'waiting task exit status' => sub {
  no warnings qw(redefine once);

  my $log_calls = 0;

  local *App::Logs::new = sub { return bless {}, 'App::Logs'; };
  local *App::Logs::get_log_events = sub { ++$log_calls; return { events => [] }; };

  foreach my $code ( 0, 7, 137 ) {
    my $runner = Local::TaskRunner->new( exit_code => $code );

    is $runner->cmd_run_task, $code, "container exit code $code propagated";
  }

  is $log_calls, 3, 'logs retrieved for successful and failed containers';

  my $runner = Local::TaskRunner->new();

  is $runner->cmd_run_task, 1, 'stopped without an exit code fails';

  $runner = Local::TaskRunner->new( status => 'RUNNING' );

  is $runner->cmd_run_task, 1, 'wait timeout fails';
  is $runner->{polls}, 1, 'poll limit respected';
  is $log_calls, 3, 'no log retrieval for task that never completed or started';
};

subtest 'log retrieval failure' => sub {
  no warnings qw(redefine once);

  local *App::Logs::new = sub { return bless {}, 'App::Logs'; };
  local *App::Logs::get_error = sub { return 'simulated log error'; };
  local *App::Logs::get_log_events = sub { return; };

  is( Local::TaskRunner->new( exit_code => 0 )->cmd_run_task, 1, 'log failure returns nonzero' );
  is( Local::TaskRunner->new( exit_code => 7 )->cmd_run_task, 7, 'log failure preserves container exit code' );

  local *App::Logs::get_log_events = sub { return { events => [], nextForwardToken => 'next' }; };
  local *App::Logs::get_next_log_events = sub { return; };

  is( Local::TaskRunner->new( exit_code => 0 )->cmd_run_task, 1, 'subsequent page failure returns nonzero' );
  is( Local::TaskRunner->new( exit_code => 7 )->cmd_run_task, 7, 'subsequent page failure preserves exit code' );
};

subtest 'launch without waiting' => sub {
  no warnings qw(redefine once);

  local *App::Logs::new = sub { die 'unexpected log retrieval'; };

  my $runner = Local::TaskRunner->new( wait => 0, timeout => undef );

  is $runner->cmd_run_task, 0, 'successful launch returns zero';
  ok !exists $runner->{polls}, 'no status polling';

  $runner = Local::TaskRunner->new( wait => 0, dryrun => 1, launch => undef );

  is $runner->cmd_run_task, 0, 'dry-run returns zero';

  foreach my $response ( undef, { failures => [ { reason => 'test failure' } ] }, { tasks => [] } ) {
    $runner = Local::TaskRunner->new( wait => 0, launch => $response );

    my $ok = eval { $runner->cmd_run_task; 1; };

    ok !$ok, 'unsuccessful launch throws an exception';
  }
};

subtest 'public subnet requires explicit selection' => sub {
  my $subnets = { public => ['subnet-public'], private => [] };
  my $runner = Local::TaskRunner->new( wait => 0, subnets => $subnets );

  eval { $runner->cmd_run_task; };

  like $EVAL_ERROR, qr/no\sprivate\ssubnet/xsm, 'no automatic public fallback';
  ok !exists $runner->{network}, 'task not launched';

  $runner = Local::TaskRunner->new( wait => 0, subnets => $subnets, subnet_id => 'subnet-public' );

  is $runner->cmd_run_task, 0, 'explicit public launch supported';
  is $runner->{network}->{awsvpcConfiguration}->{assignPublicIp}, 'ENABLED', 'public IP explicitly enabled';

  $runner = Local::TaskRunner->new( wait => 0 );

  is $runner->cmd_run_task, 0, 'one private subnet sufficient';
  is $runner->{network}->{awsvpcConfiguration}->{assignPublicIp}, 'DISABLED', 'private IP placement';
};

subtest 'main return status' => sub {
  no warnings qw(redefine once);

  local *App::FargateStack::new = sub { return bless {}, 'App::FargateStack'; };
  local *App::FargateStack::run = sub { return 7; };

  is( App::FargateStack->main, 7, 'main propagates dispatcher result' );
};

done_testing;

1;
