#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack;
use Test::More;

{
  package Local::Stack;

  use parent qw(App::FargateStack);

  sub new {
    my ( $class, %options ) = @_;

    return bless \%options, $class;
  }

  sub get_account     { return '123456789012'; }
  sub get_region      { return 'us-east-1'; }
  sub get_config      { return shift->{config}; }
  sub set_config      { $_[0]->{config} = $_[1]; return; }
  sub set_config_name { $_[0]->{config_name} = $_[1]; return; }
  sub get_args        { return qw(cloudtrail-events example 15m); }
  sub get_version     { return 0; }
  sub get_history     { return 0; }
  sub get_cache       { return 0; }
  sub get_dryrun      { return 0; }
  sub set_dryrun      { return; }
  sub _init_account   { return; }
  sub set__var_pool   { return; }
  sub commands        { return shift->{commands}; }
  sub command         { return 'show'; }
  sub _init_defaults  { return; }
  sub section_break   { die 'unexpected infrastructure discovery'; }

  sub _init_config {
    my ($self) = @_;

    ++$self->{config_loads};

    return $self->{saved_config};
  }

  sub run {
    my ($self) = @_;

    $self->init;

    return $self->commands->{show}->[0]->($self);
  }
}

my $config = {
  tasks => { example => { type => 'task', schedule => 'cron(* * * * ? *)' } },
  cluster => { name => 'example-cluster' },
  role => { arn => 'arn:aws:iam::123456789012:role/example-execution' },
  task_role => { arn => 'arn:aws:iam::123456789012:role/example-task' },
  events_role => { name => 'example-events' },
};

subtest 'scheduled task role policy' => sub {
  my $stack = Local::Stack->new( config => $config );
  my @statements = $stack->add_events_policy;

  my ($pass_role) = grep { $_->{Action} eq 'iam:PassRole' } @statements;

  is_deeply $pass_role,
    { Effect => 'Allow',
      Action => 'iam:PassRole',
      Resource => [ $config->{role}->{arn}, $config->{task_role}->{arn} ],
    }, 'both task roles authorized without a wildcard';

  my ($run_task) = grep { $_->{Action} eq 'ecs:RunTask' } @statements;

  is_deeply $run_task->{Resource}, ['arn:aws:ecs:us-east-1:123456789012:task-definition/example:*'],
    'execution scoped to task definition';

  is_deeply $run_task->{Condition}, { ArnLike => { 'ecs:cluster' => 'arn:aws:ecs:us-east-1:123456789012:cluster/example-cluster' } },
    'execution scoped to cluster';
};

subtest 'show loads stack configuration' => sub {
  no warnings qw(redefine once);

  my $stack;

  local *App::FargateStack::new = sub {
    my ( $class, %options ) = @_;

    $stack = Local::Stack->new( %options, config => 'example.yml', saved_config => $config );

    return $stack;
  };

  local *App::FargateStack::cmd_cloudtrail_events = sub {
    my ($self) = @_;

    is_deeply $self->get_config, $config, 'CloudTrail command receives the stack configuration';
    ok $self->has_events, 'scheduled task found in configuration';

    return 0;
  };

  is( App::FargateStack->main, 0, 'show dispatch succeeds' );
  is $stack->{config_loads}, 1, 'configuration loaded once';
  is $stack->{config_name}, 'example.yml', 'requested configuration retained';
};

done_testing;

1;
