#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use English qw(-no_match_vars);
use Test::More;

{
  package Local::Builder;

  sub new {
    my ($class) = @_;

    return bless {
      config => {
        app => { name => 'test' },
        alb => { arn => 'arn:alb', create => 1 },
        tasks => { web => { type => 'http', target_group_arn => 'arn:target' } },
        security_groups => {
          alb => { group_id => 'sg-alb', name => 'test-alb-sg' },
          fargate => { group_id => 'sg-task' },
        },
      },
      dryrun => 0,
      exists => 1,
      owned => 1,
      calls => [],
    }, $class;
  }

  sub common_args {
    my ( $self, @keys ) = @_;

    my %args = ( %{ $self->{config} }, config => $self->{config}, dryrun => $self->{dryrun} );

    return @args{@keys};
  }

  sub alb_exists { return shift->{exists}; }
  sub is_our_alb { return shift->{owned}; }
  sub alb_is_shared { return shift->{shared}; }
  sub create_default { return 'test-alb-sg'; }
  sub fetch_ec2 { return shift; }
  sub fetch_elbv2 { return shift; }
  sub wait_for_alb_delete { return !shift->{exists}; }
  sub log_warn { return; }
  sub check_result { return 1; }
  sub get_error { return q{}; }
  sub _delete_http { return App::FargateStack::Builder::_delete_http(@_); }
  sub _delete_alb_security_group { return App::FargateStack::Builder::_delete_alb_security_group(@_); }

  sub remove_listener_rules {
    my ($self) = @_;
    push @{ $self->{calls} }, 'rules';
    return;
  }

  sub delete_load_balancer {
    my ($self) = @_;

    push @{ $self->{calls} }, 'alb';
    $self->{exists} = 0;
    die 'interrupted after ALB deletion'
      if $self->{fail};

    return;
  }

  sub revoke_security_group_ingress {
    my ( $self, %args ) = @_;

    push @{ $self->{calls} }, [ revoke => $args{group_id}, $args{source_group} ];
    push @{ $self->{revoked_ports} }, $args{port};

    return;
  }

  sub delete_security_group {
    my ( $self, $sg ) = @_;

    push @{ $self->{calls} }, [ delete => $sg ];
    die 'security group deletion failure'
      if $self->{fail_group};

    return;
  }
}

subtest 'complete and interrupted deletion' => sub {
  my $builder = Local::Builder->new;
  my $config = $builder->{config};

  $builder->{fail} = 1;
  eval { $builder->_delete_http(0, 'web'); };
  like $EVAL_ERROR, qr/interrupted/sm, 'initial deletion interrupted';
  ok $config->{alb}->{delete_pending}, 'ownership retained for retry';
  is $config->{alb}->{arn}, 'arn:alb', 'ALB identifier retained';
  ok $config->{security_groups}->{alb}, 'security group retained';

  $builder->{dryrun} = 1;
  $builder->_delete_http(0, 'web');
  is_deeply $builder->{calls}, ['alb'], 'dryrun does not delete remaining resources';
  ok $config->{alb}->{delete_pending}, 'dryrun preserves ownership';

  $builder->{dryrun} = 0;
  $builder->_delete_http(0, 'web');
  is_deeply $builder->{calls}, ['alb', [ revoke => 'sg-task', 'sg-alb' ], [ delete => 'sg-alb' ]], 'retry completes cleanup';
  ok !$config->{alb}->{arn}, 'ALB removed from configuration';
  ok !$config->{alb}->{delete_pending}, 'pending marker cleared';
  ok !$config->{security_groups}->{alb}, 'group removed from configuration';

  $builder->_delete_http(0, 'web');
  is scalar @{ $builder->{calls} }, 3, 'repeat does nothing';

  $builder = Local::Builder->new;
  $builder->_delete_http(0, 'web');
  is_deeply $builder->{calls}, ['alb', [ revoke => 'sg-task', 'sg-alb' ], [ delete => 'sg-alb' ]], 'normal deletion completes';

  $builder = Local::Builder->new;
  $builder->{fail_group} = 1;
  eval { $builder->_delete_http(0, 'web'); };
  like $EVAL_ERROR, qr/security group deletion failure/sm, 'security group failure propagates';
  ok $builder->{config}->{alb}->{delete_pending}, 'pending marker retained after group failure';
  ok $builder->{config}->{security_groups}->{alb}, 'failed group retained';
};

subtest 'legacy and shared resources' => sub {
  my $builder = Local::Builder->new;
  $builder->{exists} = 0;
  $builder->_delete_http(0, 'web');
  is_deeply $builder->{calls}, [], 'legacy creation flag does not establish ownership';

  $builder = Local::Builder->new;
  $builder->{exists} = 0;
  delete $builder->{config}->{alb}->{create};
  $builder->_delete_http(0, 'web');
  is_deeply $builder->{calls}, [], 'unknown ownership does not delete security group';

  $builder = Local::Builder->new;
  $builder->{owned} = 0;
  $builder->_delete_http(0, 'web');
  is_deeply $builder->{calls}, ['rules'], 'external ALB retains its security group';

  $builder = Local::Builder->new;
  $builder->{shared} = 1;
  $builder->_delete_http(0, 'web');
  is_deeply $builder->{calls}, ['rules'], 'owned shared ALB is retained';

  $builder = Local::Builder->new;
  $builder->{config}->{alb}->{retain} = 'true';
  $builder->_delete_http(0, 'web');
  is_deeply $builder->{calls}, ['rules'], 'explicit retention overrides ownership';
  is $builder->{config}->{alb}->{arn}, 'arn:alb', 'retained ALB ARN available for reuse';
};

subtest 'report distinguishes ALB deletion and remaining security group' => sub {
  my $builder = Local::Builder->new;

  local $App::FargateStack::Builder::TEARDOWN_REPORT = {};
  my $report = $App::FargateStack::Builder::TEARDOWN_REPORT;

  $builder->{shared} = 1;
  $builder->_delete_http(0, 'web');
  is $report->{ALB}->{'arn:alb'}->{Status}, 'Retained', 'shared ALB retained';
  is $report->{ALB}->{'arn:alb'}->{Reason}, 'shared by other services', 'reason recorded';

  $builder = Local::Builder->new;
  $builder->{fail_group} = 1;
  my $sg = $builder->{config}->{security_groups}->{alb}->{group_id};

  App::FargateStack::Builder::_teardown_record( 'ALB security group', $sg, 'Remaining', 'Deletion not confirmed' );

  eval { $builder->_delete_http(0, 'web'); };
  like $EVAL_ERROR, qr/security group deletion failure/sm, 'failure propagates';
  is $report->{ALB}->{'arn:alb'}->{Status}, 'Removed', 'ALB deletion was accepted';
  is $report->{'ALB security group'}->{$sg}->{Status}, 'Remaining', 'group not reported as removed';
};

subtest 'nonstandard backend cleanup' => sub {
  my $builder = Local::Builder->new;
  $builder->{config}->{tasks}->{web}->{container_port} = 8080;
  $builder->{config}->{tasks}->{web}->{health_check} = { enabled => 1, port => 8081 };

  $builder->_delete_alb_security_group('web');

  is_deeply $builder->{revoked_ports}, [8080, 8081], 'revoke backend and health check ingress';
};

done_testing;

1;
