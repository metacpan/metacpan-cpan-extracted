#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack;
use English qw(-no_match_vars);
use Test::More;

{
  package Local::ECS;

  sub new             { my ( $class, %args ) = @_; return bless {%args}, $class; }
  sub check_result    { return 1; }
  sub get_error       { return 'simulated error'; }
  sub describe_task_definition { return; }
  sub cluster_exists  { return 1; }
  sub list_services   { return $_[0]->{services} // []; }
  sub list_tasks      { return ['arn:task/1']; }
  sub describe_tasks  { return [ { taskArn => 'arn:task/1', group => 'family:custom' } ]; }
  sub stop_task       { return $_[0]->{stopped} = $_[2]; }
  sub run_task        { my ( $self, %args ) = @_; $self->{run} = \%args; return { tasks => [ { taskArn => 'arn:task/1' } ] }; }
  sub create_service  { my ( $self, %args ) = @_; $self->{service} = \%args; return {}; }
}

{
  package Local::IAM;

  sub new          { return bless {}, shift; }
  sub role_exists  { return; }
  sub create_role  { return; }
  sub check_result { return 1; }
  sub get_error    { return 'AccessDenied'; }
}

{
  package Local::Logger;

  our $AUTOLOAD;

  sub new      { return bless { messages => [] }, shift; }
  sub AUTOLOAD { my ( $self, @args ) = @_; push @{ $self->{messages} }, grep { defined && !ref } @args; return; }
  sub DESTROY  { return; }
}

{
  package Local::Stack;

  use parent -norequire, qw(App::FargateStack);

  sub new {
    my ( $class, $family, %options ) = @_;

    return bless {
      logger => Local::Logger->new,
      ecs    => Local::ECS->new,
      config => {
        app             => { name => 'demo' },
        cluster         => { name => 'demo-cluster' },
        role            => { arn => 'arn:role' },
        task_role       => { arn => 'arn:task-role' },
        security_groups => { fargate => { group_id => 'sg-test' } },
        tasks           => {
          job => { type => 'task', schedule => 'rate(1 day)', $family ? ( family => $family ) : () },
          web => { type => 'daemon', $family ? ( family => $family ) : () },
        },
      },
      %options,
    }, $class;
  }

  sub get_config         { return $_[0]->{config}; }
  sub get_cache          { return q{}; }
  sub get_dryrun         { return q{}; }
  sub get_account        { return '123456789012'; }
  sub get_region         { return 'us-east-1'; }
  sub get_wait           { return 0; }
  sub get_subnet_id      { return; }
  sub get_subnets        { return { private => ['subnet-test'] }; }
  sub get_args           { return @{ $_[0]->{args} // [] }; }
  sub get_logger         { return $_[0]->{logger}; }
  sub fetch_ecs          { return $_[0]->{ecs}; }
  sub get_ecs            { return $_[0]->{ecs}; }
  sub fetch_iam          { return Local::IAM->new; }
  sub has_events         { return 'job'; }
  sub check_latest_image { return 1; }
  sub rule_cluster_conflict { return; }
  sub has_task_autoscaling { return 0; }
}

foreach my $case ( [ 'custom', 'custom', 'job' ], [ undef, 'job', 'job' ] ) {
  my ( $family, $expected ) = @{$case};
  my $name = $family ? 'custom family' : 'default family';

  subtest $name => sub {
    my $stack = Local::Stack->new( $family, args => ['job'] );

    is $stack->cmd_run_task, 0, 'run-task';
    is $stack->{ecs}->{run}->{task_definition}, $expected, 'task definition family launched';

    $stack->build_service( 'web', 1 );
    is $stack->{ecs}->{service}->{service_name}, 'web', 'service keeps the task name';
    is $stack->{ecs}->{service}->{task_definition}, $family // 'web', 'service task definition family';

    my ($statement) = grep { $_->{Action} eq 'ecs:RunTask' } $stack->add_events_policy;
    like $statement->{Resource}->[0], qr{task-definition/\Q$expected\E:}xsm, 'EventBridge may run the family';
  };
}

subtest 'stop-task' => sub {
  my $prefix  = 'arn:aws:ecs:us-east-1:123456789012:task/demo-cluster';
  my @running = (
    { taskArn => "$prefix/aaa", group => 'family:custom' },
    { taskArn => "$prefix/bbb", group => 'family:custom' },
    { taskArn => "$prefix/ccc", group => 'service:web' },
  );

  no warnings qw(redefine once);
  local *Local::ECS::list_tasks     = sub { return [ map { $_->{taskArn} } @running ]; };
  local *Local::ECS::describe_tasks = sub { return [@running]; };

  my $stop = sub {
    my @args  = @_;
    my $stack = Local::Stack->new( 'custom', args => \@args );
    my $status = eval { $stack->cmd_stop_task; };

    return ( $status, $stack->{ecs}->{stopped}, $EVAL_ERROR );
  };

  foreach my $target ( 'bbb', "$prefix/bbb", 'ccc' ) {
    my ( $status, $stopped ) = $stop->($target);
    is $status, 0, "[$target] accepted";
    is $stopped, $target =~ /ccc/xsm ? "$prefix/ccc" : "$prefix/bbb", 'requested task stopped';
  }

  foreach my $target ( 'job', undef ) {
    my ( $status, $stopped, $error ) = $stop->( $target // () );
    is $stopped, undef, sprintf '[%s] is ambiguous; nothing stopped', $target // 'no argument';
    like $error, qr/2\srunning\stasks.*aaa.*bbb/xsm, 'running tasks listed';
  }

  foreach my $target ( 'zzz', 'bb', 'web', 'arn:aws:ecs:us-east-1:123456789012:task/other/bbb' ) {
    my ( $status, $stopped, $error ) = $stop->($target);
    is $stopped, undef, "[$target] stops nothing";
    like $error, qr/not\sa\sconfigured\stask/xsm, 'diagnostic';
  }

  shift @running;
  foreach my $target ( 'job', undef ) {
    my ( $status, $stopped ) = $stop->( $target // () );
    is $stopped, "$prefix/bbb", 'single running task stopped by name or default';
  }

  @running = ();
  my ( $status, $stopped, $error ) = $stop->('bbb');
  like $error, qr/no\srunning\stasks/xsm, 'empty cluster';
};

subtest 'verify_service' => sub {
  my $stack = Local::Stack->new;
  $stack->{ecs}->{services} = ['arn:aws:ecs:us-east-1:123456789012:service/demo-cluster/web-admin'];

  ok !eval { $stack->verify_service('web'); 1; }, 'partial name rejected';
  like $EVAL_ERROR, qr/\[web\]\sis\snot\srunning/xsm, 'diagnostic';
  ok eval { $stack->verify_service('web-admin'); 1; }, 'exact name accepted';
};

subtest 'remove-service usage' => sub {
  my $stack = Local::Stack->new;
  $stack->{config}->{tasks} = {};
  local $ENV{SCRIPT_NAME} = 'app-fargatestack';

  ok !eval { $stack->cmd_remove_service; 1; }, 'service name required';
  is $EVAL_ERROR, "usage: app-fargatestack remove-service task-name\n", 'usage message';
};

subtest 'IAM role failure' => sub {
  my $stack = Local::Stack->new;
  delete $stack->{config}->{role};

  ok !eval { $stack->create_role('ecs'); 1; }, 'role failure is fatal';
  unlike $EVAL_ERROR, qr/Undefined\ssubroutine/xsm, 'error handler available';
  like join( "\n", @{ $stack->{logger}->{messages} } ), qr/could\snot\screate\srole.*AccessDenied/xsm, 'AWS error logged';
};

done_testing;

1;
