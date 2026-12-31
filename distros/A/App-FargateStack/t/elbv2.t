#!/usr/bin/env perl

use strict;
use warnings;

use App::ElbV2;
use App::FargateStack::Builder::HTTPService;
use English qw(-no_match_vars);
use JSON;
use Test::More;

my $alb = {
  LoadBalancerArn  => 'arn:alb',
  LoadBalancerName => 'example',
  Scheme           => 'internet-facing',
  Type             => 'application',
  VpcId            => 'vpc-test',
  SecurityGroups   => ['sg-alb'],
  AvailabilityZones => [ { SubnetId => 'subnet-a', ZoneName => 'us-east-1a' } ],
};
my $tg = { TargetGroupArn => 'arn:target', TargetGroupName => 'example' };
my $listener = { ListenerArn => 'arn:listener', Port => 443, DefaultActions => [{ Type => 'forward', TargetGroupArn => 'arn:target' }] };
my $rule = { RuleArn => 'arn:rule', Conditions => [ { Field => 'host-header', HostHeaderConfig => { Values => ['example.com'] } } ] };
my @calls;

my %response = (
  DescribeLoadBalancers        => { LoadBalancers => [$alb] },
  DescribeListeners            => { Listeners => [$listener] },
  DescribeRules                => { Rules => [$rule] },
  DescribeTargetGroups         => { TargetGroups => [$tg] },
  DescribeListenerCertificates => { Certificates => [{ CertificateArn => 'arn:cert' }] },
  DescribeTags                 => { TagDescriptions => [{ Tags => [{ Key => 'CreatedBy', Value => 'FargateStack' }] }] },
  CreateLoadBalancer           => { LoadBalancers => [$alb] },
  CreateTargetGroup            => { TargetGroups => [$tg] },
  CreateListener               => { Listeners => [$listener] },
  CreateRule                   => { Rules => [$rule] },
  ModifyListener               => { Listeners => [$listener] },
  SetSecurityGroups            => { SecurityGroupIds => ['sg-alb', 'sg-task'] },
  AddListenerCertificates      => {},
  RemoveListenerCertificates   => undef,
  DeleteLoadBalancer           => undef,
  DeleteTargetGroup            => undef,
  DeleteRule                   => undef,
);

########################################################################
sub respond {
########################################################################
  my ( $operation, $params ) = @_;

  push @calls, [ $operation, $params ];

  my $result = $response{$operation};

  die $result
    if defined $result && !ref $result;

  if ( $operation eq 'CreateListener' ) {
    return { Listeners => [{ ListenerArn => 'arn:listener-' . $params->{Port}, Port => $params->{Port} }] };
  }

  return $result;
}

{
  package Local::Builder;

  sub new {
    my ( $class, $elb ) = @_;

    return bless {
      elb => $elb,
      config => {
        domain => 'example.com',
        certificate_arn => 'arn:cert',
        alb => { arn => 'arn:alb', port => 443 },
        tasks => { web => { type => 'https', target_group_arn => 'arn:target' } },
      },
    }, $class;
  }

  sub common_args {
    my ( $self, @keys ) = @_;

    return map { $self->{$_} } @keys;
  }

  sub get_elbv2 { return shift->{elb}; }
  sub fetch_elbv2 { return shift->{elb}; }
  sub get_http { return 'web'; }
  sub is_https { return 1; }
  sub has_https_service { return 1; }
  sub fetch_listeners_by_port { return App::FargateStack::Builder::HTTPService::fetch_listeners_by_port(@_); }
  sub log_warn { return; }
  sub log_info { return; }
  sub log_debug { return; }
  sub log_trace { return; }
  sub inc_required_resources { return; }
  sub inc_existing_resources { return; }
}

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub { return bless {}, shift; };
  local *Amazon::API::ELBv2::new = sub { return bless {}, shift; };
  local *App::ElbV2::execute = sub { die 'unexpected AWS CLI invocation'; };

  local *Amazon::API::ELBv2::DescribeLoadBalancers = sub { return respond( 'DescribeLoadBalancers', $_[1] ); };
  local *Amazon::API::ELBv2::DescribeListeners = sub { return respond( 'DescribeListeners', $_[1] ); };
  local *Amazon::API::ELBv2::DescribeRules = sub { return respond( 'DescribeRules', $_[1] ); };
  local *Amazon::API::ELBv2::DescribeTargetGroups = sub { return respond( 'DescribeTargetGroups', $_[1] ); };
  local *Amazon::API::ELBv2::DescribeListenerCertificates = sub { return respond( 'DescribeListenerCertificates', $_[1] ); };
  local *Amazon::API::ELBv2::DescribeTags = sub { return respond( 'DescribeTags', $_[1] ); };
  local *Amazon::API::ELBv2::CreateLoadBalancer = sub { return respond( 'CreateLoadBalancer', $_[1] ); };
  local *Amazon::API::ELBv2::CreateTargetGroup = sub { return respond( 'CreateTargetGroup', $_[1] ); };
  local *Amazon::API::ELBv2::CreateListener = sub { return respond( 'CreateListener', $_[1] ); };
  local *Amazon::API::ELBv2::CreateRule = sub { return respond( 'CreateRule', $_[1] ); };
  local *Amazon::API::ELBv2::ModifyListener = sub { return respond( 'ModifyListener', $_[1] ); };
  local *Amazon::API::ELBv2::SetSecurityGroups = sub { return respond( 'SetSecurityGroups', $_[1] ); };
  local *Amazon::API::ELBv2::AddListenerCertificates = sub { return respond( 'AddListenerCertificates', $_[1] ); };
  local *Amazon::API::ELBv2::RemoveListenerCertificates = sub { return respond( 'RemoveListenerCertificates', $_[1] ); };
  local *Amazon::API::ELBv2::get_botocore_operations = sub {
    return; # legacy client has no Botocore metadata
  };
  local *Amazon::API::ELBv2::DeleteLoadBalancer = sub { return respond( 'DeleteLoadBalancer', $_[1] ); };
  local *Amazon::API::ELBv2::DeleteTargetGroup = sub { return respond( 'DeleteTargetGroup', $_[1] ); };
  local *Amazon::API::ELBv2::DeleteRule = sub { return respond( 'DeleteRule', $_[1] ); };

  my $elb = App::ElbV2->new( region => 'us-east-1', profile => 'sandbox', vpc_id => 'vpc-test' );

  subtest 'load balancer discovery' => sub {
    is_deeply $elb->describe_load_balancer('arn:alb'), $alb, 'single ALB';
    is_deeply $calls[-1], [ DescribeLoadBalancers => { LoadBalancerArns => ['arn:alb'] } ], 'native ARN list';

    $response{DescribeLoadBalancers} = { LoadBalancers => [
      { %{$alb}, Type => 'network', LoadBalancerArn => 'arn:nlb' },
      { %{$alb}, VpcId => 'vpc-other' },
      $alb,
    ] };

    is_deeply [ $elb->find_public_alb ], ['arn:alb', 'sg-alb'], 'only matching application load balancer in VPC';
    $response{DescribeLoadBalancers} = { LoadBalancers => [ { %{$alb}, Type => 'network' } ] };
    ok !defined $elb->validate_alb( arn => 'arn:alb', scheme => 'internet-facing' ), 'wrong type rejected';

    $response{DescribeLoadBalancers} = { LoadBalancers => [$alb] };
    is_deeply $elb->validate_alb( arn => 'arn:alb', scheme => 'internet-facing' ), $alb, 'valid ALB';
    is_deeply $elb->find_alb_subnets('arn:alb'), ['subnet-a'], 'subnets';

    $response{DescribeLoadBalancers} = "AccessDeniedException\n";
    ok !defined $elb->describe_load_balancer('arn:alb'), 'no stale result on error';
    eval { $elb->find_public_alb; };
    like $EVAL_ERROR, qr/AccessDeniedException/sm, 'authorization failure is not absence';

    $response{DescribeLoadBalancers} = { LoadBalancers => [] };
    eval { $elb->find_public_alb; };
    like $EVAL_ERROR, qr/No ALBs/sm, 'missing ALB';
    $response{DescribeLoadBalancers} = { LoadBalancers => [$alb] };

    ok $elb->create_load_balancer( name => 'example', subnets => ['subnet-a'], security_groups => ['sg-alb'], tags => { CreatedBy => 'FargateStack' } ), 'create ALB';
    is_deeply $calls[-1], [ CreateLoadBalancer => {
      Name => 'example', Type => 'application', Scheme => 'internet-facing', Subnets => ['subnet-a'],
      SecurityGroups => ['sg-alb'], Tags => [{ Key => 'CreatedBy', Value => 'FargateStack' }],
    } ], 'native ALB request';

    ok $elb->set_security_groups( 'arn:alb', 'sg-alb', 'sg-task' ), 'update groups';
    is_deeply $calls[-1]->[1]->{SecurityGroups}, ['sg-alb', 'sg-task'], 'group array';
  };

  subtest 'retained ALB requests' => sub {
    is_deeply $elb->describe_target_groups( 'arn:alb', 'TargetGroups' ), [$tg], 'list ALB target groups';
    is_deeply $calls[-1], [ DescribeTargetGroups => { LoadBalancerArn => 'arn:alb' } ], 'native ALB target groups request';

    my $actions = [{ Type => 'fixed-response', FixedResponseConfig => { StatusCode => '404' } }];
    ok $elb->modify_listener_actions( 'arn:listener', $actions ), 'reset default action';
    is_deeply $calls[-1], [ ModifyListener => { ListenerArn => 'arn:listener', DefaultActions => $actions } ], 'native listener request';
  };

  subtest 'target groups' => sub {
    is_deeply $elb->target_group_exists('example'), $tg, 'existing group';
    is_deeply $calls[-1], [ DescribeTargetGroups => { Names => ['example'] } ], 'native names';
    $response{DescribeTargetGroups} = "TargetGroupNotFound\n";
    ok !defined $elb->target_group_exists('example'), 'missing group';
    $response{DescribeTargetGroups} = "AccessDenied\n";
    eval { $elb->target_group_exists('example'); };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'lookup error not missing group';

    is $elb->create_target_group(
      name => 'example',
      health_check => { enabled => 1, port => 8080, path => '/health', matcher => '200-299', interval_seconds => 30 },
    ), 'arn:target', 'created target group ARN';
    is_deeply $calls[-1], [ CreateTargetGroup => {
      Name => 'example', Protocol => 'HTTP', Port => 80, VpcId => 'vpc-test', TargetType => 'ip',
      HealthCheckEnabled => JSON::true, HealthCheckPort => '8080', HealthCheckPath => '/health',
      Matcher => { HttpCode => '200-299' }, HealthCheckIntervalSeconds => 30,
    } ], 'native health check configuration';
  };

  subtest 'listeners and rules' => sub {
    is_deeply [ $elb->get_listener_by_port( 'arn:alb', 443 ) ], [$listener], 'listener by port';
    is_deeply $elb->list_certificates('arn:listener'), ['arn:cert'], 'certificate ARNs';
    ok $elb->modify_listener_certificate( 'arn:listener', 'arn:new' ), 'modify certificate';
    is_deeply $calls[-1], [ ModifyListener => {
      ListenerArn => 'arn:listener', Certificates => [{ CertificateArn => 'arn:new' }], DefaultActions => $listener->{DefaultActions},
    } ], 'preserve listener actions';

    ok $elb->add_listener_certificate( 'arn:listener', 'arn:cert' ), 'add certificate';
    is_deeply $calls[-1]->[1]->{Certificates}, [{ CertificateArn => 'arn:cert' }], 'certificate array';

    is_deeply $elb->fetch_rules_by_domain( 'example.com', 'arn:listener' ), [$rule], 'host header config';
    is_deeply $elb->fetch_rules_by_domain( 'other.com', 'arn:listener' ), [], 'unmatched host';
    ok $elb->delete_rule('arn:rule'), 'delete rule';
    ok $elb->delete_target_group('arn:target'), 'delete target';
    ok $elb->delete_load_balancer('arn:alb'), 'delete ALB';
    is_deeply $calls[-1], [ DeleteLoadBalancer => { LoadBalancerArn => 'arn:alb' } ], 'delete by native ARN';
  };

  subtest 'HTTP builder creates HTTPS and redirect listeners' => sub {
    $response{DescribeListeners} = { Listeners => [] };
    $response{DescribeRules} = { Rules => [] };

    my $builder = Local::Builder->new($elb);
    $builder->{config}->{tasks}->{web}->{certificate_arn} = 'arn:cert';
    $builder->{config}->{certificate_arn} = 'arn:old';

    @calls = ();
    $builder->{dryrun} = 1;
    App::FargateStack::Builder::HTTPService::create_listeners($builder);
    ok !grep( { $_->[0] =~ /^Create/xsm } @calls ), 'plan makes no write requests';

    @calls = ();
    $builder->{dryrun} = 0;
    App::FargateStack::Builder::HTTPService::create_listeners($builder);

    my %listeners = map { $_->[1]->{Port} => $_->[1] } grep { $_->[0] eq 'CreateListener' } @calls;
    is_deeply $listeners{443}, {
      LoadBalancerArn => 'arn:alb', Port => 443, Protocol => 'HTTPS',
      DefaultActions => [{ Type => 'forward', TargetGroupArn => 'arn:target' }],
      Certificates => [{ CertificateArn => 'arn:cert' }],
    }, 'HTTPS listener uses task certificate ARN';
    is_deeply $listeners{80}, {
      LoadBalancerArn => 'arn:alb', Port => 80, Protocol => 'HTTP',
      DefaultActions => [{ Type => 'redirect', RedirectConfig => { Protocol => 'HTTPS', Port => '443', StatusCode => 'HTTP_301' } }],
    }, 'HTTP redirect without certificate';

    my @rules = grep { $_->[0] eq 'CreateRule' } @calls;
    is scalar @rules, 2, 'rules for both ports';
    is_deeply $rules[0]->[1]->{Conditions}, [{ Field => 'host-header', Values => ['example.com'] }], 'native rule conditions';

    $builder->{alb} = $builder->{config}->{alb};
    $response{DescribeListeners} = { Listeners => [$listener] };
    $response{DescribeRules} = { Rules => [$rule] };
    @calls = ();
    App::FargateStack::Builder::HTTPService::attach_certificate($builder);
    ok !scalar(grep { $_->[0] eq 'AddListenerCertificates' } @calls), 'attached certificate not added again';

    $response{DescribeListenerCertificates} = { Certificates => [{ CertificateArn => 'arn:other' }] };
    @calls = ();
    App::FargateStack::Builder::HTTPService::attach_certificate($builder);
    is_deeply $calls[-1]->[1]->{Certificates}, [{ CertificateArn => 'arn:cert' }], 'attach uses task certificate ARN';
  };
}

done_testing;

1;
