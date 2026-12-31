#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use App::FargateStack::Builder::Events;
use App::FargateStack::Builder::TaskDefinition;
use English qw(-no_match_vars);
use Storable qw(dclone);
use Test::More;

{
  package Local::Teardown;

  use parent -norequire, 'App::FargateStack::Builder';

  sub new {
    my ($class) = @_;

    return bless {
      config => {
        cluster => { name => 'example' },
        tasks => {
          job => { type => 'task', arn => 'arn:job' },
          cron => { type => 'task', schedule => 'rate(1 minute)', arn => 'arn:cron' },
          daemon => { type => 'daemon', arn => 'arn:daemon' },
        },
        log_group => { name => 'logs' },
        security_groups => { fargate => { group_id => 'sg-1' } },
      },
      calls => [],
      cluster => { clusterName => 'example', status => 'ACTIVE', runningTasksCount => 0, pendingTasksCount => 0 },
      rule => { State => 'DISABLED' },
      service => { desiredCount => 0, runningCount => 0, pendingCount => 0 },
      services => ['arn:service/example/daemon'],
      force => 1,
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_force { return shift->{force}; }
  sub get_confirm_all { return shift->{confirm_all}; }
  sub get_dryrun { return shift->{dryrun} // q{}; }
  sub get_purge_config { return shift->{purge}; }
  sub log_warn { return; }
  sub log_info { return; }
  sub common_args {
    my ( $self, @keys ) = @_;

    my %args = ( %{ $self->{config} }, config => $self->{config}, dryrun => $self->get_dryrun );

    return @args{@keys};
  }

  sub create_default { return 'example'; }
  sub fetch_ecs { return shift; }
  sub fetch_events { return shift; }
  sub fetch_elbv2 { return shift; }
  sub set_event_bus_name { return; }
  sub check_result { return 1; }
  sub describe_clusters { return { clusters => [shift->{cluster}] }; }
  sub list_services { return shift->{services}; }
  sub describe_services { return [shift->{service}]; }
  sub describe_rule { return shift->{rule}; }
  sub target_exists { return shift->{target}; }
  sub describe_task_definition {
    my ( $self, $arn ) = @_;

    return { executionRoleArn => sprintf 'arn:aws:iam::123456789012:role/%s', $self->{roles}->{$arn} // 'example' };
  }
  sub owns_task_definition { return App::FargateStack::Builder::TaskDefinition::owns_task_definition(@_); }
  sub rule_cluster_conflict { return App::FargateStack::Builder::Events::rule_cluster_conflict(@_); }
  sub list_tasks { return shift->{arns} // []; }
  sub describe_tasks { return shift->{details} // []; }

  sub list_task_definitions {
    my ( $self, $family, $query, $status ) = @_;

    return $self->{definitions}->{$status} // [];
  }
  sub delete_task_definitions {
    my ( $self, $definitions, $inactive ) = @_;

    return $self->_record( join q{:}, $inactive ? 'inactive' : 'active', @{$definitions} );
  }
  sub delete_service {
    my ( $self, $cluster, $name, $force ) = @_;

    return $self->_record( join q{:}, 'delete-service', $cluster, $name, $force );
  }

  sub _record {
    my ( $self, $message ) = @_;

    push @{ $self->{calls} }, $message;

    die "simulated failure\n"
      if ( $self->{fail} // q{} ) eq $message;

    return;
  }

  sub _delete_scheduled_task { return $_[0]->_record('schedule'); }
  sub _delete_service { return $_[0]->_record('service'); }
  sub _delete_target_group { return; }
  sub _delete_task_definitions {
    my ( $self, $confirm, $name ) = @_;

    $self->_record("task:$name");

    delete $self->{config}->{tasks}->{$name}->{arn}
      if !$self->get_dryrun;

    return;
  }
  sub _delete_log_group { return $_[0]->_record('logs'); }
  sub _delete_roles { return $_[0]->_record('roles'); }
  sub _delete_security_group { return $_[0]->_record('security-group'); }
  sub _delete_cluster { return $_[0]->_record('cluster'); }
  sub update_config { return $_[0]->_record('save'); }
  sub build_iam_role { die 'unexpected IAM rebuild'; }
}

subtest 'preflight protects the entire stack' => sub {
  my $builder = Local::Teardown->new;
  $builder->{service}->{pendingCount} = 1;
  eval { $builder->destroy_stack; };
  like $EVAL_ERROR, qr/still running/sm, 'pending service rejected';
  is_deeply $builder->{calls}, [], 'no deletion or save';

  $builder->{service}->{pendingCount} = 0;
  $builder->{rule}->{State} = 'ENABLED';
  eval { $builder->destroy_stack; };
  like $EVAL_ERROR, qr/disable scheduled task/sm, 'enabled rule rejected';
  is_deeply $builder->{calls}, [], 'no deletion or save';

  $builder->{rule}->{State} = 'DISABLED';
  $builder->{arns} = ['arn:task'];
  eval { $builder->destroy_stack; };
  like $EVAL_ERROR, qr/running or pending tasks/sm, 'outstanding task rejected';
  is_deeply $builder->{calls}, [], 'no deletion or save';
};

subtest 'partial deletion never destroys shared infrastructure' => sub {
  my $builder = Local::Teardown->new;

  $builder->{config}->{tasks} = { job => $builder->{config}->{tasks}->{job} };
  $builder->{purge} = 1;
  $builder->delete_task_resources('job');

  is_deeply $builder->{calls}, [qw(task:job save)], 'last workload removed without shared deletion';
  is_deeply $builder->{config}->{tasks}, {}, 'purged workload entry';

  $builder->{services} = [];
  $builder->{calls} = [];
  $builder->destroy_stack;
  is_deeply $builder->{calls}, [qw(logs roles security-group cluster save)], 'destroy works after last workload purged';
};

subtest 'shared bucket deleted only on full teardown' => sub {
  my $builder = Local::Teardown->new;

  $builder->{config}->{tasks} = { job => $builder->{config}->{tasks}->{job} };
  $builder->{config}->{bucket} = { name => 'example-bucket', retain => 'invalid' };
  eval { $builder->destroy_stack; };
  like $EVAL_ERROR, qr/retain must be true or false/sm, 'invalid retention rejected before teardown';
  is_deeply $builder->{calls}, [], 'no deletion on invalid retention';
  $builder->{config}->{bucket}->{retain} = 0;
  $builder->{services} = [];

  no warnings qw(redefine once);
  local *Local::Teardown::_delete_bucket = sub { return $_[0]->_record('bucket'); };

  $builder->delete_task_resources('job');
  is_deeply $builder->{calls}, [qw(task:job save)], 'partial teardown skips bucket';

  $builder->{calls} = [];
  $builder->destroy_stack;
  is_deeply $builder->{calls}, [qw(task:job save logs roles security-group cluster bucket save)],
    'full teardown considers bucket after workloads and cluster';
};

subtest 'full teardown order and failure' => sub {
  my $builder = Local::Teardown->new;
  $builder->{purge} = 1;
  $builder->{fail} = 'task:daemon';

  eval { $builder->destroy_stack; };
  like $EVAL_ERROR, qr/simulated failure/sm, 'failure propagates';
  is_deeply $builder->{calls}, [qw(schedule task:cron save service task:daemon save)], 'shared teardown not started';
  ok exists $builder->{config}->{tasks}->{cron}, 'full destroy defers purge';
  ok exists $builder->{config}->{tasks}->{daemon}->{arn}, 'failed workload retains ARN';

  $builder->{calls} = [];
  delete $builder->{fail};
  $builder->destroy_stack;

  is_deeply $builder->{calls},
    [qw(schedule task:cron save service task:daemon save task:job save logs roles security-group cluster save)],
    'workloads first and shared resources once';
  is_deeply $builder->{config}->{tasks}, {}, 'purged after all deletions succeed';
};

subtest 'dry run leaves configuration unchanged' => sub {
  my $builder = Local::Teardown->new;
  $builder->{dryrun} = '(dryrun)';
  $builder->{purge} = 1;
  my $before = dclone $builder->{config};

  $builder->destroy_stack;
  is_deeply $builder->{config}, $before, 'configuration unchanged';
  ok !grep( { $_ eq 'save' } @{ $builder->{calls} } ), 'no config save';
};

subtest 'active tasks are checked by family for partial deletion' => sub {
  my $builder = Local::Teardown->new;
  $builder->{arns} = ['arn:task'];
  $builder->{details} = [{ taskDefinitionArn => 'arn:aws:ecs:region:account:task-definition/job:2', lastStatus => 'PENDING' }];

  eval { $builder->delete_task_resources('job'); };
  like $EVAL_ERROR, qr/still running or pending/sm, 'selected task blocked';

  $builder->{details}->[0]->{taskDefinitionArn} = 'arn:aws:ecs:region:account:task-definition/other:2';
  $builder->delete_task_resources('job');
  is_deeply $builder->{calls}, [qw(task:job save)], 'other workload does not block deletion';
};

subtest 'retry task revisions and select exact service' => sub {
  my $builder = Local::Teardown->new;

  $builder->{definitions} = {
    ACTIVE => ['arn:task-definition/job:2', 'arn:task-definition/job-other:1'],
    INACTIVE => ['arn:task-definition/job:1'],
  };

  App::FargateStack::Builder::_delete_task_definitions( $builder, 0, 'job' );
  is_deeply $builder->{calls}, [
    'inactive:arn:task-definition/job:1',
    'active:arn:task-definition/job:2',
  ], 'retry inactive revisions; exact family only';
  ok !exists $builder->{config}->{tasks}->{job}->{arn}, 'successful deletion clears ARN';

  $builder->{calls} = [];
  App::FargateStack::Builder::_delete_service( $builder, 0, 'other', 'daemon' );
  is_deeply $builder->{calls}, [], 'other service not deleted';
  App::FargateStack::Builder::_delete_service( $builder, 0, 'daemon', 'daemon' );
  is_deeply $builder->{calls}, ['delete-service:example:daemon:0'], 'selected service deleted without force';
};

subtest 'purge preserves shared EFS metadata' => sub {
  my $builder = Local::Teardown->new;
  my $config = $builder->{config};
  $builder->{purge} = 1;

  $config->{tasks}->{job}->{efs} = { id => 'fs-1', authorize_ingress => 1 };
  $builder->delete_task_resources('job');

  is_deeply $config->{security_groups}->{fargate}->{efs_ingress}->{'fs-1'},
    { id => 'fs-1', authorize_ingress => 1 }, 'EFS ingress remains available for later destroy';
};

subtest 'declined deletion aborts' => sub {
  my $builder = Local::Teardown->new;
  $builder->{force} = 0;

  no warnings 'redefine';
  local *App::FargateStack::Builder::confirm = sub { return 0; };
  eval { $builder->delete_task_resources('job'); };
  like $EVAL_ERROR, qr/Teardown aborted/sm, 'declined prompt aborts';
  is_deeply $builder->{calls}, [], 'no deletion or save';
};

{
  package Local::Reporting;

  use parent -norequire, 'Local::Teardown';

  sub _show_teardown_report {
    my ($self) = @_;

    $self->{report} = Storable::dclone($App::FargateStack::Builder::TEARDOWN_REPORT);

    return $self->SUPER::_show_teardown_report;
  }

  sub _delete_task_definitions {
    return App::FargateStack::Builder::_delete_task_definitions(@_);
  }
}

subtest 'teardown outcomes for individual deletion' => sub {
  my $builder = Local::Reporting->new;
  $builder->{config}->{bucket} = { name => 'example-bucket', retain => 0 };
  $builder->{config}->{dlq} = { name => 'example-dlq' };
  $builder->{definitions}->{ACTIVE} = ['arn:task-definition/job:2'];
  $builder->{purge} = 1;

  my @tables;
  {
    no warnings 'redefine';
    local *App::FargateStack::Builder::easy_table = sub {
      my %args = @_;

      push @tables, $args{table_options}->{headingText};

      return 'table';
    };

    $builder->delete_task_resources('job');
  }

  my $report = $builder->{report};
  is $report->{'Task definition family'}->{job}->{Status}, 'Removed', 'accepted deletion recorded after purge';
  is $report->{'Task definition family'}->{cron}->{Status}, 'Retained', 'other task retained';
  is $report->{'ECS service'}->{daemon}->{Status}, 'Retained', 'other service retained';
  is $report->{'ECS cluster'}->{example}->{Status}, 'Retained', 'shared cluster retained';
  is $report->{'S3 bucket'}->{'example-bucket'}->{Status}, 'Retained', 'bucket retained even with retain false';
  like $report->{'S3 bucket'}->{'example-bucket'}->{Reason}, qr/Shared stack resource/sm, 'shared bucket retained during individual teardown';
  is $report->{'SQS dead-letter queue'}->{'example-dlq'}->{Status}, 'Retained', 'DLQ retained';

  is_deeply \@tables, [ 'Removed or Already Absent Resources', 'Retained Resources' ], 'outcome tables';
  ok !defined $App::FargateStack::Builder::TEARDOWN_REPORT, 'report does not persist between commands';
};

subtest 'report distinguishes dry run and absence' => sub {
  my $builder = Local::Reporting->new;
  $builder->{dryrun} = '(dryrun)';
  $builder->{purge} = 1;
  $builder->{definitions}->{ACTIVE} = ['arn:task-definition/job:2'];
  my $before = dclone $builder->{config};

  $builder->delete_task_resources('job');

  is $builder->{report}->{'Task definition family'}->{job}->{Status}, 'Proposed', 'not reported as removed';
  is_deeply $builder->{config}, $before, 'report does not alter dry run configuration';

  delete $builder->{definitions};
  $builder->delete_task_resources('job');

  is $builder->{report}->{'Task definition family'}->{job}->{Status}, 'Absent', 'missing revisions distinguished from proposed deletion';
};

subtest 'report preserves original failure and unconfirmed resources' => sub {
  my $builder = Local::Reporting->new;
  $builder->{definitions}->{ACTIVE} = ['arn:task-definition/job:2'];

  # Failure after the cron task's family has been checked, before job cleanup.
  $builder->{fail} = 'service';
  eval { $builder->destroy_stack; };

  like $EVAL_ERROR, qr/simulated failure/sm, 'original exception propagates';
  my $report = $builder->{report};
  is $report->{'Task definition family'}->{cron}->{Status}, 'Absent', 'completed family check reported';
  is $report->{'Task definition family'}->{job}->{Status}, 'Remaining', 'unvisited task reported';
  is $report->{'ECS cluster'}->{example}->{Status}, 'Remaining', 'shared deletion not attempted';

  $builder = Local::Reporting->new;
  $builder->{service}->{runningCount} = 1;
  eval { $builder->destroy_stack; };

  like $EVAL_ERROR, qr/still running/sm, 'preflight exception propagates';
  is $builder->{report}->{'ECS cluster'}->{example}->{Status}, 'Remaining', 'preflight failure retains unconfirmed inventory';
  is_deeply $builder->{calls}, [], 'report does not perform deletion or save';
};

subtest 'resources of another stack with the same task names' => sub {
  my $builder = Local::Teardown->new;

  $builder->{definitions} = {
    ACTIVE   => [ 'arn:task-definition/job:3', 'arn:task-definition/job:4' ],
    INACTIVE => [ 'arn:task-definition/job:1', 'arn:task-definition/job:2' ],
  };
  $builder->{roles} = { 'arn:task-definition/job:1' => 'other', 'arn:task-definition/job:3' => 'other' };

  my $report = {};
  {
    local $App::FargateStack::Builder::TEARDOWN_REPORT = $report;
    App::FargateStack::Builder::_delete_task_definitions( $builder, 0, 'job' );
  }

  is_deeply $builder->{calls}, [ 'inactive:arn:task-definition/job:2', 'active:arn:task-definition/job:4' ],
    'only definitions of this stack deleted';
  is $report->{'Task definition family'}->{job}->{Status}, 'Removed', 'own definitions reported';
  is $report->{'Task definitions'}->{'job (2)'}->{Status}, 'Retained', 'other definitions reported as retained';

  $builder = Local::Teardown->new;
  $builder->{target} = { Arn => 'arn:aws:ecs:us-east-1:123456789012:cluster/other' };
  $builder->{rule}->{State} = 'ENABLED';

  ok !defined $builder->_teardown_rule('cron'), 'enabled rule of another stack does not block teardown';

  $report = {};
  {
    no warnings qw(redefine once);
    local *Local::Teardown::remove_targets = sub { die 'unexpected target removal'; };
    local *Local::Teardown::delete_rule    = sub { die 'unexpected rule deletion'; };
    local $App::FargateStack::Builder::TEARDOWN_REPORT = $report;
    ok eval { App::FargateStack::Builder::_delete_scheduled_task( $builder, 0, 'cron' ); 1; }, 'rule not deleted'
      or diag $EVAL_ERROR;
  }
  my ($rule) = values %{ $report->{'EventBridge rule'} };
  is $rule->{Status}, 'Retained', 'rule reported as retained';

  $builder->{target}->{Arn} = 'arn:aws:ecs:us-east-1:123456789012:cluster/example';
  ok !eval { $builder->_teardown_rule('cron'); 1; }, 'own rule must still be disabled first';
};

done_testing;

1;
