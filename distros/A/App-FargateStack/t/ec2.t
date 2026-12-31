#!/usr/bin/env perl

use strict;
use warnings;

use App::EC2;
use English qw(-no_match_vars);
use JSON;
use Test::More;

my ( @credentials, @clients, @calls );
my %responses = (
  DescribeInternetGateways => { InternetGateways => [
      { Attachments => [ { VpcId => 'vpc-test' } ] },
      { Attachments => [] },
    ] },
  DescribeNatGateways => { NatGateways => [
      { NatGatewayId => 'nat-1', VpcId => 'vpc-test', SubnetId => 'subnet-public', State => 'available' },
    ] },
  DescribeSubnets => { Subnets => [
      { SubnetId => 'subnet-public', AvailabilityZone => 'us-east-1a' },
      { SubnetId => 'subnet-private', AvailabilityZone => 'us-east-1b' },
      { SubnetId => 'subnet-isolated', AvailabilityZone => 'us-east-1b' },
      { SubnetId => 'subnet-implicit', AvailabilityZone => 'us-east-1c' },
    ] },
  DescribeRouteTables => { RouteTables => [
      { RouteTableId => 'rtb-public',
        Routes => [ { DestinationCidrBlock => '0.0.0.0/0', GatewayId => 'igw-test' } ],
        Associations => [ { SubnetId => 'subnet-public' } ],
      },
      { RouteTableId => 'rtb-private',
        Routes => [ { DestinationCidrBlock => '0.0.0.0/0', NatGatewayId => 'nat-1' } ],
        Associations => [ { SubnetId => 'subnet-private' } ],
      },
      { RouteTableId => 'rtb-isolated', Routes => [],
        Associations => [ { Main => JSON::true }, { SubnetId => 'subnet-isolated' } ],
      },
    ] },
  DescribeSecurityGroups => { SecurityGroups => [
      { GroupName => 'test', GroupId => 'sg-test', VpcId => 'vpc-test',
        IpPermissions => [
          { IpProtocol => 'tcp', FromPort => 80, ToPort => 80, UserIdGroupPairs => [ { GroupId => 'sg-alb' } ] },
          { IpProtocol => 'tcp', FromPort => 443, ToPort => 443, IpRanges => [ { CidrIp => '192.0.2.0/24' } ] },
        ],
      },
    ] },
  DescribeSecurityGroupRules => { SecurityGroupRules => [
      { GroupId => 'sg-test', IpProtocol => 'tcp', IsEgress => JSON::false, FromPort => 80, ToPort => 80 },
    ] },
  DescribeNetworkInterfaces => { NetworkInterfaces => [
      { NetworkInterfaceId => 'eni-1', Groups => [ { GroupId => 'sg-test' } ] },
    ] },
  DescribeVpcs => { Vpcs => [ { VpcId => 'vpc-test' } ] },
  DescribeVpcEndpoints => { VpcEndpoints => [ { ServiceName => 'com.amazonaws.us-east-1.ecr.api' } ] },
  CreateSecurityGroup => { GroupId => 'sg-created' },
  DeleteSecurityGroup => { Return => JSON::true },
  AuthorizeSecurityGroupIngress => { Return => JSON::true },
  RevokeSecurityGroupIngress => { Return => JSON::true },
);

my $error;

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %options ) = @_;

    push @credentials, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::EC2::new = sub {
    my ( $class, %options ) = @_;

    push @clients, \%options;

    return bless {}, $class;
  };

  foreach my $operation (keys %responses) {
    no strict 'refs'; ## no critic
    *{"Amazon::API::EC2::$operation"} = sub {
      my ( $self, $parameters ) = @_;

      push @calls, [ $operation, $parameters ];

      die $error
        if $error;

      return $responses{$operation};
    };
  }

  local *App::EC2::execute = sub { die 'unexpected AWS CLI invocation'; };
  local $ENV{AWS_PROFILE} = 'environment-profile';

  my $ec2 = App::EC2->new( profile => 'sandbox', region => 'us-east-1', vpc_id => 'vpc-test', log_level => 'debug', skip_discovery => 1 );

  subtest 'native discovery' => sub {
    is scalar @calls, 0, 'no discovery for regional checker';
    is_deeply $ec2->describe_vpcs('Vpcs'), $responses{DescribeVpcs}->{Vpcs}, 'VPC response';
    is_deeply $calls[-1], [ DescribeVpcs => {} ], 'regional VPC discovery';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'explicit credentials';
    is $clients[-1]->{use_paginator}, 1, 'native pagination enabled';
    is $clients[-1]->{raise_error}, 1, 'errors raised';
    is $clients[-1]->{print_error}, 0, 'no duplicate errors';

    $ec2->describe_nat_gateways( vpc_id => 'vpc-test', state => 'available', query => 'NatGateways' );
    is_deeply $calls[-1], [ DescribeNatGateways => { Filter => [
      { Name => 'vpc-id', Values => ['vpc-test'] },
      { Name => 'state', Values => ['available'] },
    ] } ], 'NAT gateway filter uses modeled singular Filter';

    is_deeply $ec2->describe_vpc_nat_gateways, [
      { Id => 'nat-1', SubnetId => 'subnet-public', State => 'available' }
    ], 'NAT gateway projection';

    is_deeply $ec2->describe_vpc_endpoints('VpcEndpoints'), $responses{DescribeVpcEndpoints}->{VpcEndpoints}, 'endpoints response';
    is_deeply $calls[-1], [ DescribeVpcEndpoints => {} ], 'regional endpoint discovery';

    is_deeply $ec2->describe_subnets( 'vpc-test', 'Subnets' ), $responses{DescribeSubnets}->{Subnets}, 'subnet response';
    is_deeply $calls[-1], [ DescribeSubnets => { Filters => [
      { Name => 'vpc-id', Values => ['vpc-test'] }
    ] } ], 'VPC filter';
    $ec2->describe_subnets( { subnets => ['subnet-private'], query => 'Subnets' } );
    is_deeply $calls[-1], [ DescribeSubnets => {
      Filters => [ { Name => 'vpc-id', Values => ['vpc-test'] } ], SubnetIds => ['subnet-private']
    } ], 'VPC and subnet filter';

    $ec2->describe_subnet( 'subnet-private', 'Subnets' );
    is_deeply $calls[-1], [ DescribeSubnets => { SubnetIds => ['subnet-private'] } ], 'subnet ID request';
    $ec2->describe_route_tables( route_table_id => 'rtb-public rtb-private', query => 'RouteTables' );
    is_deeply $calls[-1], [ DescribeRouteTables => {
      Filters => [ { Name => 'vpc-id', Values => ['vpc-test'] } ], RouteTableIds => [qw(rtb-public rtb-private)]
    } ], 'route table request';

    is_deeply $ec2->categorize_subnets, {
      public => ['subnet-public'], private => ['subnet-private'], isolated => [qw(subnet-implicit subnet-isolated)]
    }, 'subnet classification preserved';
    is_deeply $ec2->list_route_table_associations, [
      { RouteTableId => 'rtb-public', Associations => ['subnet-public'] },
      { RouteTableId => 'rtb-private', Associations => ['subnet-private'] },
      { RouteTableId => 'rtb-isolated', Associations => ['subnet-isolated'] },
    ], 'route table projection';

    $ec2->validate_subnets( { private => ['subnet-private'] } );
    eval { $ec2->validate_subnets( { private => ['subnet-unknown'] } ); };
    like $EVAL_ERROR, qr/does not exist/sm, 'invalid subnet rejected';

    is scalar @clients, 1, 'client reused';
    $ec2->set_profile('other');
    $ec2->describe_vpcs;
    is $credentials[-1]->{profile}, 'other', 'profile change';
    is scalar @clients, 2, 'client recreated';

    my $ambient = App::EC2->new( profile => 'ignored', no_profile => 1, region => 'us-west-2', skip_discovery => 1 );
    $ambient->describe_subnets( undef, 'Subnets' );
    is_deeply $credentials[-1], { region => 'us-west-2' }, 'ambient credentials';
    is_deeply $calls[-1], [ DescribeSubnets => {} ], 'regional subnet discovery';

    my $deployment = App::EC2->new( profile => 'sandbox', region => 'us-east-1', vpc_id => 'vpc-test' );
    is_deeply $deployment->get_subnets, {
      public => ['subnet-public'], private => ['subnet-private'], isolated => [qw(subnet-implicit subnet-isolated)]
    }, 'normal constructor discovers deployment subnets';
  };

  subtest 'effective main route and endpoint-only selection' => sub {
    my $tables = $responses{DescribeRouteTables}->{RouteTables};

    local $tables->[2]->{Routes} = [ { DestinationCidrBlock => '0.0.0.0/0', GatewayId => 'igw-test', State => 'active' } ];

    is_deeply $ec2->categorize_subnets->{public}, [qw(subnet-implicit subnet-isolated subnet-public)],
      'implicit main association uses its route';

    $tables->[2]->{Routes}->[0]->{State} = 'blackhole';

    is_deeply $ec2->categorize_subnets->{isolated}, [qw(subnet-implicit subnet-isolated)],
      'blackhole route does not imply egress';

    my $selected = { private => ['subnet-isolated'] };
    my $deployment = App::EC2->new( profile => 'sandbox', region => 'us-east-1',
      vpc_id => 'vpc-test', subnets => $selected );

    is_deeply $deployment->get_subnets, $selected, 'explicit endpoint-only subnet retained';
    $deployment->validate_subnets($selected);
    is_deeply $calls[-1], [ DescribeSubnets => { Filters => [ { Name => 'vpc-id', Values => ['vpc-test'] } ] } ],
      'membership check scoped to selected VPC';
  };

  subtest 'security group lookups' => sub {
    is_deeply $ec2->describe_security_group('test'), $responses{DescribeSecurityGroups}->{SecurityGroups}->[0], 'group by name';
    is_deeply $calls[-1], [ DescribeSecurityGroups => { Filters => [
      { Name => 'group-name', Values => ['test'] },
      { Name => 'vpc-id', Values => ['vpc-test'] },
    ] } ], 'exact name and VPC filters';
    ok !defined $ec2->describe_security_group('other'), 'nonmatching group not selected';
    ok $ec2->check_result, 'missing group is not an API error';
    is $ec2->find_security_group_name('sg-test'), 'test', 'name by group ID';
    is_deeply $calls[-1], [ DescribeSecurityGroups => { GroupIds => ['sg-test'] } ], 'group ID lookup';
    ok $ec2->is_sg_authorized('sg-test', 'sg-alb'), 'referenced group allowed';
    ok $ec2->is_sg_authorized('sg-test', 'sg-alb', 80), 'TCP port allowed';
    ok !$ec2->is_sg_authorized('sg-test', 'sg-alb', 443), 'wrong port not authorized';
    ok !$ec2->is_sg_authorized('sg-test', 'sg-other'), 'other group not authorized';

    is_deeply $ec2->describe_security_group_rules( group_id => 'sg-test', query => 'SecurityGroupRules' ),
      $responses{DescribeSecurityGroupRules}->{SecurityGroupRules}, 'native rule response';
    is_deeply $calls[-1], [ DescribeSecurityGroupRules => { Filters => [
      { Name => 'group-id', Values => ['sg-test'] }
    ] } ], 'group rule filter';
    $ec2->describe_security_group_rules( filters => [ { Name => 'group-id', Values => [qw(sg-test sg-efs)] } ] );
    is_deeply $calls[-1], [ DescribeSecurityGroupRules => { Filters => [
      { Name => 'group-id', Values => [qw(sg-test sg-efs)] }
    ] } ], 'multiple group rule filter';

    is_deeply $ec2->describe_network_interfaces( ['eni-1'], 'NetworkInterfaces' ),
      $responses{DescribeNetworkInterfaces}->{NetworkInterfaces}, 'native ENI response';
    is_deeply $calls[-1], [ DescribeNetworkInterfaces => { NetworkInterfaceIds => ['eni-1'] } ], 'ENI IDs';
    my $before = scalar @calls;
    eval { $ec2->describe_network_interfaces([]); };
    like $EVAL_ERROR, qr/network interface IDs are required/sm, 'empty ENI list rejected';
    is scalar @calls, $before, 'no unfiltered ENI request';
  };

  subtest 'security group mutations' => sub {
    is $ec2->create_security_group( 'new', 'test description' ), 'sg-created', 'group ID returned';
    is_deeply $calls[-1], [ CreateSecurityGroup => {
      GroupName => 'new', Description => 'test description', VpcId => 'vpc-test'
    } ], 'create group request';

    my $tags = [ { Key => 'CreatedBy', Value => 'App::FargateStack:example' } ];
    is $ec2->create_security_group( 'new', 'test description', $tags ), 'sg-created', 'tagged group ID';
    is_deeply $calls[-1], [ CreateSecurityGroup => {
      GroupName => 'new', Description => 'test description', VpcId => 'vpc-test',
      TagSpecifications => [ { ResourceType => 'security-group', Tags => $tags } ],
    } ], 'ownership tag applied at creation';

    ok $ec2->authorize_security_group_ingress( group_id => 'sg-test', source_group => 'sg-alb' ), 'default ingress';
    is_deeply $calls[-1], [ AuthorizeSecurityGroupIngress => { GroupId => 'sg-test', IpPermissions => [
      { IpProtocol => 'tcp', FromPort => 80, ToPort => 80, UserIdGroupPairs => [ { GroupId => 'sg-alb' } ] }
    ] } ], 'source group ingress uses nested request';

    $ec2->authorize_security_group_ingress( group_id => 'sg-test', port => '443', cidr => '192.0.2.0/24' );
    is_deeply $calls[-1], [ AuthorizeSecurityGroupIngress => { GroupId => 'sg-test', IpPermissions => [
      { IpProtocol => 'tcp', FromPort => 443, ToPort => 443, IpRanges => [ { CidrIp => '192.0.2.0/24' } ] }
    ] } ], 'CIDR rule preserves exact port and source';

    $ec2->revoke_security_group_ingress( group_id => 'sg-efs', source_group => 'sg-test', port => 2049 );
    is_deeply $calls[-1], [ RevokeSecurityGroupIngress => { GroupId => 'sg-efs', IpPermissions => [
      { IpProtocol => 'tcp', FromPort => 2049, ToPort => 2049, UserIdGroupPairs => [ { GroupId => 'sg-test' } ] }
    ] } ], 'revoke mirrors authorization';
    $ec2->authorize_security_group_ingress( group_id => 'sg-test', port => '8000-8005', cidr => '192.0.2.0/24' );
    is $calls[-1]->[1]->{IpPermissions}->[0]->{ToPort}, 8005, 'port range retained';

    my $before = scalar @calls;
    eval { $ec2->authorize_security_group_ingress( group_id => 'sg-test' ); };
    like $EVAL_ERROR, qr/source_group or cidr are required/sm, 'missing source rejected';
    is scalar @calls, $before, 'invalid rule not submitted';

    ok $ec2->delete_security_group('sg-created'), 'delete group result';
    is_deeply $calls[-1], [ DeleteSecurityGroup => { GroupId => 'sg-created' } ], 'delete request';
    ok $ec2->check_result, 'delete result succeeds';
  };

  subtest 'errors' => sub {
    $error = "DependencyViolation: group in use\n";
    ok !defined $ec2->delete_security_group('sg-test'), 'dependency failure';
    is $ec2->get_last_result, q{}, 'stale result cleared';
    is $ec2->get_error_code, 1, 'failure code';
    like $ec2->get_error, qr/DependencyViolation/sm, 'underlying AWS error retained';
    ok !$ec2->check_result( message => 'delete group', regexp => qr/dependency/smi ), 'existing retry contract';

    $error = "UnauthorizedOperation\n";
    eval { $ec2->validate_subnets( { private => ['subnet-private'] } ); };
    like $EVAL_ERROR, qr/could not describe subnets.*UnauthorizedOperation/sm, 'discovery failure not treated as missing subnet';

    $error = undef;
    $responses{DeleteSecurityGroup} = { Return => JSON::false };
    ok !defined $ec2->delete_security_group('sg-test'), 'false deletion response rejected';
    like $ec2->get_error, qr/returned false/sm, 'false response diagnostic';
    $responses{DeleteSecurityGroup} = { Return => JSON::true };
    ok $ec2->delete_security_group('sg-test'), 'subsequent success';
    is $ec2->get_error, q{}, 'error cleared';
    is $ec2->get_error_code, 0, 'error code reset';

    my $before = scalar @calls;
    ok !defined $ec2->describe_vpcs('Vpcs[].VpcId'), 'unsupported query';
    is scalar @calls, $before, 'query not passed to AWS';
    like $ec2->get_error, qr/Unsupported EC2 query/sm, 'query diagnostic';
  };
}

done_testing;

1;
