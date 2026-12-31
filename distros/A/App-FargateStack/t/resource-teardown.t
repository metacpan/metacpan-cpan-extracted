#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use English qw(-no_match_vars);
use Test::More;

{
  package Local::ResourceBuilder;

  sub new {
    my ($class) = @_;

    my $arn = 'arn:aws:acm:us-east-1:123456789012:certificate/example';
    return bless {
      config => {
        app => { name => 'example' },
        account => '123456789012',
        region => 'us-east-1',
        vpc_id => 'vpc-example',
        domain => 'web.example.test',
        certificate => { arn => $arn },
        tasks => { web => { certificate_arn => $arn, target_group_arn => 'arn:target' } },
        alb => { port => 443, redirect_80 => 1 },
        security_groups => { fargate => { group_id => 'sg-task' } },
      },
      tags  => [{ Key => 'CreatedBy', Value => 'App::FargateStack:example' }],
      calls => [],
      groups => [{ TargetGroupArn => 'arn:target' }],
      listeners => [{ ListenerArn => 'arn:listener', Port => 443 }],
      rules => [
        { IsDefault => 1, Actions => [{ Type => 'forward', TargetGroupArn => 'arn:target' }] },
        { RuleArn => 'arn:our-rule', Conditions => [{ Field => 'host-header', Values => ['web.example.test'] }],
          Actions => [{ Type => 'forward', TargetGroupArn => 'arn:target' }] },
      ],
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun}; }
  sub common_args {
    my ( $self, @keys ) = @_;

    my %args = ( %{ $self->{config} }, config => $self->{config}, dryrun => $self->{dryrun} );

    return @args{@keys};
  }
  sub log_warn { return; }
  sub fetch_acm { return shift; }
  sub fetch_elbv2 { return shift; }
  sub fetch_ec2 { return shift; }
  sub check_result {
    my ( $self, @args ) = @_;

    return 1
      if !$self->{error};

    my ($regexp) = grep { ref $_ eq 'Regexp' } @args;

    return 0
      if $regexp && $self->{error} =~ $regexp;

    die $self->{error};
  }
  sub get_error { return shift->{error}; }
  sub describe_certificate {
    my ($self) = @_;

    push @{ $self->{calls} }, 'describe';
    return { DomainName => $self->{config}->{domain}, InUseBy => $self->{in_use} // [] };
  }
  sub list_tags_for_certificate {
    my ($self) = @_;

    push @{ $self->{calls} }, 'tags';
    return $self->{tags};
  }
  sub delete_certificate {
    my ($self) = @_;

    push @{ $self->{calls} }, 'delete';
    $self->{error} = $self->{delete_error};
    return;
  }
  sub describe_load_balancer { return { VpcId => 'vpc-example', SecurityGroups => shift->{security_groups} // [] }; }
  sub describe_tags { return [{ Tags => shift->{tags} }]; }
  sub describe_target_groups { return shift->{groups}; }
  sub describe_listeners { return shift->{listeners}; }
  sub describe_rules { return shift->{rules}; }
  sub modify_listener_actions {
    my ( $self, $arn, $actions ) = @_;

    push @{ $self->{calls} }, [ $arn, $actions ];
    return;
  }
  sub delete_rule {
    my ( $self, $arn ) = @_;

    push @{ $self->{calls} }, $arn;
    return;
  }
}

subtest 'certificate retention and ownership' => sub {
  my $builder = Local::ResourceBuilder->new;
  my $config  = $builder->{config};

  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  is_deeply $builder->{calls}, [], 'default retention does not call ACM';
  ok $config->{certificate}->{arn}, 'reference retained';

  $config->{certificate}->{retain} = 0;
  $builder->{tags} = [];
  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  is_deeply $builder->{calls}, [qw(describe tags)], 'unverified certificate retained';

  $builder = Local::ResourceBuilder->new;
  $builder->{config}->{certificate}->{retain} = 0;
  $builder->{in_use} = ['arn:alb'];
  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  is_deeply $builder->{calls}, [qw(describe tags)], 'certificate still in use retained';

  $builder = Local::ResourceBuilder->new;
  $builder->{config}->{certificate}->{retain} = 0;
  $builder->{dryrun} = 1;
  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  is_deeply $builder->{calls}, [qw(describe tags)], 'dryrun does not delete';
  ok $builder->{config}->{certificate}->{arn}, 'dryrun retains ARN';

  $builder->{dryrun} = 0;
  $builder->{calls} = [];
  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  is_deeply $builder->{calls}, [qw(describe tags delete)], 'owned unused certificate deleted';
  ok !exists $builder->{config}->{certificate}->{arn}, 'deleted ARN removed';

  $builder = Local::ResourceBuilder->new;
  $builder->{config}->{certificate}->{retain} = 0;
  $builder->{delete_error} = 'ResourceInUseException';
  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  ok $builder->{config}->{certificate}->{arn}, 'concurrent use retains certificate';

  $builder = Local::ResourceBuilder->new;
  $builder->{config}->{certificate}->{retain} = 0;
  $builder->{delete_error} = 'AccessDenied';
  eval { App::FargateStack::Builder::_delete_certificate( $builder, 'web' ); };
  like $EVAL_ERROR, qr/AccessDenied/sm, 'unexpected failure propagates';
  ok $builder->{config}->{certificate}->{arn}, 'failure preserves ARN';
};

subtest 'ALB ownership and sharing' => sub {
  my $builder = Local::ResourceBuilder->new;
  my $arn = 'arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/example/123';

  ok App::FargateStack::Builder::is_our_alb( $builder, alb_arn => $arn ), 'current stack owns ALB';
  $builder->{tags}->[0]->{Value} = 'FargateStack';
  ok !App::FargateStack::Builder::is_our_alb( $builder, alb_arn => $arn ), 'legacy tag does not confer ownership';
  $builder->{tags}->[0]->{Value} = 'App::FargateStack:other';
  ok !App::FargateStack::Builder::is_our_alb( $builder, alb_arn => $arn ), 'other stack owns ALB';

  ok !App::FargateStack::Builder::alb_is_shared( $builder, $arn, 'arn:target' ), 'only current workload';
  push @{ $builder->{groups} }, { TargetGroupArn => 'arn:other' };
  ok App::FargateStack::Builder::alb_is_shared( $builder, $arn, 'arn:target' ), 'foreign target protects ALB';
  pop @{ $builder->{groups} };

  push @{ $builder->{rules} }, {
    RuleArn => 'arn:other-rule',
    Conditions => [{ Field => 'host-header', Values => ['other.example.test'] }],
    Actions => [{ Type => 'fixed-response' }],
  };
  ok App::FargateStack::Builder::alb_is_shared( $builder, $arn, 'arn:target' ), 'foreign rule protects ALB';

  $builder->{dryrun} = 1;
  App::FargateStack::Builder::remove_listener_rules( $builder, $arn, 'arn:target' );
  is_deeply $builder->{calls}, [], 'retained ALB dryrun makes no changes';

  $builder->{dryrun} = 0;
  App::FargateStack::Builder::remove_listener_rules( $builder, $arn, 'arn:target' );
  is_deeply $builder->{calls}, [
    [ 'arn:listener', [{ Type => 'fixed-response', FixedResponseConfig => { StatusCode => '404' } }] ],
    'arn:our-rule',
  ], 'remove only references to this workload, leave foreign rule';
};

subtest 'security group still attached to retained ALB' => sub {
  my $builder = Local::ResourceBuilder->new;

  $builder->{config}->{alb}->{arn} = 'arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/example/123';
  $builder->{security_groups} = ['sg-alb', 'sg-task'];

  App::FargateStack::Builder::_delete_security_group( $builder, 0, 'web' );
  is $builder->{config}->{security_groups}->{fargate}->{group_id}, 'sg-task', 'attached security group retained';
};

subtest 'certificate report retention and outcomes' => sub {
  my $builder = Local::ResourceBuilder->new;
  my $arn = $builder->{config}->{certificate}->{arn};

  local $App::FargateStack::Builder::TEARDOWN_REPORT = {};
  my $report = $App::FargateStack::Builder::TEARDOWN_REPORT;

  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  is $report->{'ACM certificate'}->{$arn}->{Status}, 'Retained', 'certificate retained';
  is $report->{'ACM certificate'}->{$arn}->{Reason}, 'Retention enabled', 'reason recorded';

  $builder->{config}->{certificate}->{retain} = 0;
  $builder->{dryrun} = 1;
  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  is $report->{'ACM certificate'}->{$arn}->{Status}, 'Proposed', 'dry run not reported as deletion';

  $builder->{dryrun} = 0;
  App::FargateStack::Builder::_delete_certificate( $builder, 'web' );
  is $report->{'ACM certificate'}->{$arn}->{Status}, 'Removed', 'successful request reported';
};

done_testing;

1;
