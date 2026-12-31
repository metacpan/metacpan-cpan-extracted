package App::EC2;

use strict;
use warnings;

use App::EC2::VPC ();
use App::FargateStack::Constants;
use Amazon::API::EC2;
use Carp;
use Data::Dumper;
use List::Util qw(any none uniq);

use parent qw(App::Command);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';
with 'App::EC2::VPC';

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(
  qw(
    ecr_only
    security_group_name
    subnets
    vpc_id
    workloads
  )
);

########################################################################
sub _api_class { return 'Amazon::API::EC2'; }
########################################################################

########################################################################
sub _validate_response {
########################################################################
  my ( $self, $operation, $response ) = @_;

  croak sprintf 'EC2 %s returned false', $operation
    if exists $response->{Return} && !$response->{Return};

  return;
}

########################################################################
sub new {
########################################################################
  my ( $class, @args ) = @_;

  my $self = $class->SUPER::new(@args);

  # Regional preflight checks do not select a deployment VPC.
  return $self
    if $self->get('skip_discovery');

  # A stack that doesn't have a VPC yet
  if ( !$self->get_vpc_id ) {
    my $vpc = $self->select_vpc( workloads => $self->get_workloads, ecr_only => $self->get_ecr_only );

    $self->set_vpc_id( $vpc->{vpc_id} );
    $self->_log_selection($vpc);

    # These subnets have no route to the internet, but they have endpoints
    if ( !$self->get_subnets && !@{ $vpc->{nat} } && ( $self->get_ecr_only // $TRUE ) && @{ $vpc->{private} } ) {
      $self->set_subnets( { private => $vpc->{private}, @{ $vpc->{public} } ? ( public => $vpc->{public} ) : () } );

      return $self;
    }
  }

  my $subnets = $self->get_subnets;
  my $vpc_id  = $self->get_vpc_id;

  my $discovered = $self->categorize_subnets;

  if ( !$subnets || !any { @{ $_ // [] } } values %{$subnets} ) {
    croak sprintf 'ERROR: there are no subnets in %s', $vpc_id
      if !keys %{$discovered};

    $self->set_subnets($discovered);

    return $self;
  }

  # Explicit selections may include endpoint-only subnets.
  my %nat_subnets = map { $_ => 1 } @{ $discovered->{private} // [] };

  my $warning = <<'END_OF_WARNING';
WARNING: subnet [%s] has no detected IPv4 default route through a NAT gateway.
Tasks may require VPC endpoints or other private connectivity for ECR, S3,
SQS, CloudWatch Logs, Secrets Manager and other application dependencies.
Run check-permissions to assess network readiness.
END_OF_WARNING

  foreach my $id ( @{ $subnets->{private} // [] } ) {
    next if $nat_subnets{$id};

    $self->get_logger->warn( sprintf $warning, $id );
  }

  return $self;
}

########################################################################
sub _log_selection {
########################################################################
  my ( $self, $vpc ) = @_;

  my $label   = App::EC2::VPC::vpc_label($vpc);
  my @private = App::EC2::VPC::private_subnets( $vpc, ecr_only => $self->get_ecr_only );

  if ( !@private ) {
    $self->get_logger->warn( sprintf 'init-ec2: using VPC %s. It has only public subnets, which is enough for one-shot tasks.',
      $label );

    return;
  }

  $self->get_logger->info(
    sprintf 'init-ec2: using VPC %s, private subnets with %s: %d, public subnets: %d',
    $label,
    @{ $vpc->{nat} } ? 'a NAT gateway' : 'VPC endpoints',
    scalar @private,
    scalar @{ $vpc->{public} }
  );

  return;
}

########################################################################
sub describe_internet_gateways {
########################################################################
  my ( $self, $query ) = @_;

  return $self->_request( 'DescribeInternetGateways', {}, $query );
}

########################################################################
sub find_security_group_name {
########################################################################
  my ( $self, $group_id ) = @_;

  croak 'group ID is required'
    if !$group_id;

  my $groups = $self->_request( 'DescribeSecurityGroups', { GroupIds => [$group_id] }, 'SecurityGroups' );
  $self->check_result( message => 'ERROR: could not describe security group: [%s]', $group_id );

  my ($group) = @{ $groups // [] };

  return $group ? $group->{GroupName} : undef;
}

########################################################################
sub is_sg_authorized {
########################################################################
  my ( $self, $group_id, $source_group, $port ) = @_;

  croak "usage: is_sg_authorized(group-id, source-group-id)"
    if !$group_id || !$source_group;

  my $groups = $self->_request( 'DescribeSecurityGroups', { GroupIds => [$group_id] }, 'SecurityGroups' );
  $self->check_result( message => 'ERROR: could not describe security group: [%s]', $group_id );

  my @permissions = map { @{ $_->{IpPermissions} // [] } } @{ $groups // [] };

  if ( defined $port ) {
    @permissions = grep {
           ( $_->{IpProtocol} // q{} ) eq 'tcp'
        && defined $_->{FromPort}
        && defined $_->{ToPort}
        && $_->{FromPort} <= $port
        && $_->{ToPort} >= $port
    } @permissions;
  }

  my @pairs = map { @{ $_->{UserIdGroupPairs} // [] } } @permissions;

  return ( any { ( $_->{GroupId} // q{} ) eq $source_group } @pairs ) ? $TRUE : $FALSE;
}

########################################################################
sub describe_nat_gateways {
########################################################################
  my ( $self, %args ) = @_;

  my ( $vpc_id, $query, $state ) = @args{qw(vpc_id query state)};

  my @filters = (
    $vpc_id ? ( { Name => 'vpc-id', Values => [$vpc_id] } ) : (),
    $state  ? ( { Name => 'state',  Values => [$state] } )  : (),
  );

  my $result = $self->_request( 'DescribeNatGateways', { @filters ? ( Filter => \@filters ) : () }, $query );
  $self->check_result( message => 'ERROR: could not describe NAT gateways' );

  return $result;
}

########################################################################
sub describe_vpc_nat_gateways {
########################################################################
  my ( $self, $vpc_id ) = @_;

  $vpc_id //= $self->get_vpc_id;

  my $gateways = $self->describe_nat_gateways( vpc_id => $vpc_id, query => 'NatGateways' );

  return [ map { { Id => $_->{NatGatewayId}, SubnetId => $_->{SubnetId}, State => $_->{State} } } @{ $gateways // [] } ];
}

########################################################################
sub describe_subnet {
########################################################################
  my ( $self, $subnets, $query ) = @_;

  croak "usage: describe_subnet(subnet-id)"
    if !$subnets;

  my $ids = ref $subnets ? $subnets : [$subnets];

  croak 'subnet IDs are required'
    if !@{$ids};

  return $self->_request( 'DescribeSubnets', { SubnetIds => $ids }, $query );
}

########################################################################
sub describe_security_group_rules {
########################################################################
  my ( $self, %args ) = @_;

  my ( $group_id, $query, $filters ) = @args{qw(group_id query filters)};

  $filters = [ { Name => 'group-id', Values => [$group_id] } ]
    if $group_id;

  return $self->_request( 'DescribeSecurityGroupRules', { $filters ? ( Filters => $filters ) : () }, $query );
}

########################################################################
sub describe_subnets {
########################################################################
  my ( $self, @args ) = @_;

  my $params = ref $args[0] ? $args[0] : { vpc_id => $args[0], query => $args[1] };

  my ( $vpc_id, $subnet_ids, $query ) = @{$params}{qw(vpc_id subnets query)};

  $vpc_id //= $self->get_vpc_id;

  croak 'subnet IDs are required'
    if defined $subnet_ids && !@{$subnet_ids};

  return $self->_request(
    'DescribeSubnets',
    { $vpc_id                       ? ( Filters   => [ { Name => 'vpc-id', Values => [$vpc_id] } ] ) : (),
      $subnet_ids && @{$subnet_ids} ? ( SubnetIds => $subnet_ids )                                   : (),
    },
    $query
  );
}

########################################################################
sub find_public_subnets {
########################################################################
  my ($self) = @_;

  return $self->get_subnets->{public};
}

########################################################################
sub find_private_subnets {
########################################################################
  my ($self) = @_;

  return $self->get_subnets->{private};
}

########################################################################
sub _find_subnets {
########################################################################
  my ( $self, $type ) = @_;

  my $subnets = $self->get_subnets;

  croak "subnets is not set\n"
    if !$subnets;

  return $subnets->{ lc $type };
}

########################################################################
sub describe_route_tables {
########################################################################
  my ( $self, %args ) = @_;

  my ( $query, $route_table_id, $vpc_id ) = @args{qw(query route_table_id vpc_id)};
  $vpc_id //= $self->get_vpc_id;

  croak 'no vpc_id'
    if !$vpc_id;

  my $ids = ref $route_table_id ? $route_table_id : [ split /\s+/xsm, $route_table_id // q{} ];

  my $result = $self->_request(
    'DescribeRouteTables',
    { Filters => [ { Name => 'vpc-id', Values => [$vpc_id] } ],
      @{$ids} ? ( RouteTableIds => $ids ) : (),
    },
    $query
  );
  $self->check_result( message => 'ERROR: could not describe route tables for [%s]', $vpc_id );

  return $result;
}

########################################################################
sub list_route_table_associations {
########################################################################
  my ($self) = @_;

  my $tables = $self->describe_route_tables( query => 'RouteTables' );

  return [
    map {
      { RouteTableId => $_->{RouteTableId},
        Associations => [ map { $_->{SubnetId} } grep { defined $_->{SubnetId} } @{ $_->{Associations} // [] } ]
      }
    } @{ $tables // [] }
  ];
}

########################################################################
sub categorize_subnets {
########################################################################
  my ( $self, $vpc_id ) = @_;

  $vpc_id //= $self->get_vpc_id;

  my $result = $self->describe_route_tables( vpc_id => $vpc_id, query => 'RouteTables' );

  my $inventory = $self->describe_subnets( $vpc_id, 'Subnets' );
  $self->check_result( message => 'ERROR: could not describe subnets in [%s]', $vpc_id );

  my $routes = App::EC2::VPC::subnet_routes($result);

  my %subnets;

  foreach my $id ( sort map { $_->{SubnetId} } @{ $inventory // [] } ) {
    my $route = $routes->{$id} // $routes->{main};

    croak sprintf 'ERROR: no effective route table found for subnet [%s]', $id
      if !$route;

    push @{ $subnets{ $route->{type} } }, $id;
  }

  return \%subnets;
}

########################################################################
sub describe_security_groups {
########################################################################
  my ( $self, $query, @filters ) = @_;

  my $vpc_id = $self->get_vpc_id;

  croak 'no vpc_id'
    if !$vpc_id;

  push @filters, { Name => 'vpc-id', Values => [$vpc_id] };

  return $self->_request( 'DescribeSecurityGroups', { Filters => \@filters }, $query );
}

########################################################################
sub describe_security_group {
########################################################################
  my ( $self, $security_group ) = @_;

  croak 'security group name is required'
    if !$security_group;

  my $groups = $self->describe_security_groups( 'SecurityGroups', { Name => 'group-name', Values => [$security_group] } );

  my ($group) = grep { ( $_->{GroupName} // q{} ) eq $security_group } @{ $groups // [] };

  return $group;
}

########################################################################
sub create_security_group {
########################################################################
  my ( $self, $security_group_name, $description, $tags ) = @_;

  croak "usage: create_security_group(name, description)"
    if !$security_group_name || !$description;

  return $self->_request(
    'CreateSecurityGroup',
    { GroupName   => $security_group_name,
      Description => $description,
      VpcId       => $self->get_vpc_id,
      $tags ? ( TagSpecifications => [ { ResourceType => 'security-group', Tags => $tags } ] ) : (),
    },
    'GroupId'
  );
}

########################################################################
sub revoke_security_group_ingress {
########################################################################
  my ( $self, %args ) = @_;

  return $self->_security_group_ingress( 'RevokeSecurityGroupIngress', %args );
}

########################################################################
sub authorize_security_group_ingress {
########################################################################
  my ( $self, %args ) = @_;

  return $self->_security_group_ingress( 'AuthorizeSecurityGroupIngress', %args );
}

########################################################################
sub _security_group_ingress {
########################################################################
  my ( $self, $operation, %args ) = @_;

  my ( $group_id, $port, $protocol, $source_group, $cidr ) = @args{qw(group_id port protocol source_group cidr)};

  croak 'group_id and a source_group or cidr are required'
    if !$group_id || ( !$source_group && !$cidr );

  $protocol //= 'tcp';
  $port     //= 80;

  my ( $from, $to ) = $port =~ /\A(-?\d+)(?:-(-?\d+))?\z/xsm;

  croak 'invalid port or port range'
    if !defined $from;

  $to //= $from;

  my $permission = {
    IpProtocol => $protocol,
    FromPort   => 0 + $from,
    ToPort     => 0 + $to,
    $source_group ? ( UserIdGroupPairs => [ { GroupId => $source_group } ] ) : (),
    $cidr         ? ( IpRanges         => [ { CidrIp  => $cidr } ] )         : (),
  };

  return $self->_request( $operation, { GroupId => $group_id, IpPermissions => [$permission] } );
}

########################################################################
sub validate_subnets {
########################################################################
  my ( $self, $subnets ) = @_;

  # flatten private, public subnets
  my @all_subnets = map { @{ $subnets->{$_} // [] } } keys %{$subnets};

  my $result = $self->describe_subnets( undef, 'Subnets' );
  $self->check_result( message => 'ERROR: could not describe subnets' );

  my @valid_subnets = map { $_->{SubnetId} } @{ $result // [] };

  foreach my $s (@all_subnets) {
    croak sprintf "ERROR: The subnet [%s] does not exist in vpc: [%s]\nvalid subnets: \n\t%s\n", $s,
      $self->get_vpc_id, join "\n\t", @valid_subnets
      if none { $_ eq $s } @valid_subnets;
  }

  return;
}

########################################################################
sub delete_security_group {
########################################################################
  my ( $self, $security_group_id ) = @_;

  croak 'security group ID is required'
    if !$security_group_id;

  return $self->_request( 'DeleteSecurityGroup', { GroupId => $security_group_id } );
}

########################################################################
sub describe_network_interfaces {
########################################################################
  my ( $self, $eni_list, $query ) = @_;

  my $ids = ref $eni_list ? $eni_list : [$eni_list];

  croak 'network interface IDs are required'
    if !$eni_list || !@{$ids};

  return $self->_request( 'DescribeNetworkInterfaces', { NetworkInterfaceIds => $ids }, $query );
}

########################################################################
sub describe_vpcs {
########################################################################
  my ( $self, $query ) = @_;

  return $self->_request( 'DescribeVpcs', {}, $query );
}

########################################################################
sub describe_vpc_endpoints {
########################################################################
  my ( $self, $query ) = @_;

  return $self->_request( 'DescribeVpcEndpoints', {}, $query );
}

1;
