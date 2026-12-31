package App::EC2::VPC;

use strict;
use warnings;

use App::FargateStack::Constants;
use Carp;
use English qw(-no_match_vars);
use List::Util qw(any none uniq);

use Readonly;
Readonly::Array our @WORKLOADS => qw(one-shot scheduled daemon http https);
Readonly::Array our @ENDPOINTS => qw(ecr.api ecr.dkr logs s3);

use Role::Tiny;

########################################################################
# Every VPC in the region and what its subnets can reach. This follows
# routes: a gateway or an endpoint that no subnet is routed to is no use.
#
#  nat      - subnets with a default route through a NAT gateway
#  public   - subnets with a default route through an internet gateway
#  private  - other subnets that can reach all of the endpoints we need
#  isolated - subnets that can't reach anything
########################################################################
sub inventory_vpcs {
########################################################################
  my ($self) = @_;

  my $vpcs = $self->_request( 'DescribeVpcs', {}, 'Vpcs' );
  $self->check_result( message => 'ERROR: could not describe VPCs' );

  my $subnets = $self->_request( 'DescribeSubnets', {}, 'Subnets' );
  $self->check_result( message => 'ERROR: could not describe subnets' );

  my $tables = $self->_request( 'DescribeRouteTables', {}, 'RouteTables' );
  $self->check_result( message => 'ERROR: could not describe route tables' );

  # Endpoints are optional, so it's enough to know that we don't know
  my $endpoints = eval { return $self->_request( 'DescribeVpcEndpoints', {}, 'VpcEndpoints' ); };

  my @inventory;

  foreach my $vpc ( @{ $vpcs // [] } ) {
    my $id = $vpc->{VpcId};

    my ($name) = map { $_->{Value} } grep { ( $_->{Key} // q{} ) eq 'Name' } @{ $vpc->{Tags} // [] };

    my %entry = (
      vpc_id   => $id,
      name     => length( $name // q{} ) ? $name : $vpc->{IsDefault} ? '(AWS default)' : q{},
      nat      => [],
      public   => [],
      private  => [],
      isolated => [],
      zones    => {},
    );

    my @found = _endpoints( $id, $endpoints );
    my %ready = map { $_->{service} => 1 } grep { !$_->{dns_off} } @found;

    $entry{endpoints}         = $endpoints ? [ sort { $a cmp $b } uniq map { $_->{service} } @found ] : undef;
    $entry{missing_endpoints} = $endpoints ? [ grep { !$ready{$_} } @ENDPOINTS ]                      : undef;

    my $has_endpoints = $endpoints && !@{ $entry{missing_endpoints} };

    my $routes = subnet_routes( [ grep { ( $_->{VpcId} // q{} ) eq $id } @{ $tables // [] } ] );

    # A gateway endpoint works only for the route tables that it's added to
    my @s3          = grep { $_->{service} eq 's3' && !$_->{dns_off} } @found;
    my $s3_anywhere = any { $_->{is_interface} } @s3;
    my %s3_tables   = map { $_ => 1 } map { @{ $_->{route_tables} } } @s3;

    foreach my $subnet ( grep { ( $_->{VpcId} // q{} ) eq $id } @{ $subnets // [] } ) {
      my $subnet_id = $subnet->{SubnetId};
      my $route     = $routes->{$subnet_id} // $routes->{main};

      next
        if !$route;

      $entry{zones}->{$subnet_id} = $subnet->{AvailabilityZone};

      if ( $route->{type} eq 'public' ) {
        push @{ $entry{public} }, $subnet_id;
      }
      elsif ( $route->{type} eq 'private' ) {
        push @{ $entry{nat} }, $subnet_id;
      }
      elsif ( $has_endpoints && ( $s3_anywhere || $s3_tables{ $route->{id} } ) ) {
        push @{ $entry{private} }, $subnet_id;
      }
      else {
        push @{ $entry{isolated} }, $subnet_id;
      }
    }

    push @inventory, \%entry;
  }

  return sort { $a->{vpc_id} cmp $b->{vpc_id} } @inventory;
}

########################################################################
# The kind of default route for each subnet, and for the subnets that use the
# main route table
########################################################################
sub subnet_routes {
########################################################################
  my ($tables) = @_;

  my %routes;

  foreach my $table ( @{ $tables // [] } ) {
    my @default = grep { ( $_->{State} // 'active' ) eq 'active' && ( $_->{DestinationCidrBlock} // q{} ) eq '0.0.0.0/0' }
      @{ $table->{Routes} // [] };

    my $has_igw = any { ( $_->{GatewayId} // q{} ) =~ /\Aigw-/xsm } @default;
    my $has_nat = any { $_->{NatGatewayId} } @default;

    my $route = { id => $table->{RouteTableId} // q{}, type => $has_igw ? 'public' : $has_nat ? 'private' : 'isolated' };

    foreach my $association ( @{ $table->{Associations} // [] } ) {
      if ( $association->{Main} ) {
        $routes{main} = $route;
      }

      if ( $association->{SubnetId} ) {
        $routes{ $association->{SubnetId} } = $route;
      }
    }
  }

  return \%routes;
}

########################################################################
# com.amazonaws.us-east-1.ecr.api => ecr.api
########################################################################
sub _endpoints {
########################################################################
  my ( $vpc_id, $endpoints ) = @_;

  my @found;

  foreach my $endpoint ( grep { ( $_->{VpcId} // q{} ) eq $vpc_id && $_->{ServiceName} } @{ $endpoints // [] } ) {
    next
      if lc( $endpoint->{State} // q{} ) ne 'available';

    my $is_interface = ( $endpoint->{VpcEndpointType} // q{} ) eq 'Interface';

    push @found, {
      service      => $endpoint->{ServiceName} =~ s/\A.*?[.][[:lower:]]+-[[:lower:]-]+-\d+[.]//xsmr,
      is_interface => $is_interface,
      route_tables => $endpoint->{RouteTableIds} // [],
      # without private DNS, a task still looks for the public address
      dns_off => $is_interface && ( $endpoint->{PrivateDnsEnabled} // 1 ) =~ /\A(?:0|false|)\z/xsmi ? 1 : 0,
    };
  }

  return @found;
}

########################################################################
# What a VPC can run. Endpoints reach only ECR, so with ecr_only => 0 they
# don't count.
########################################################################
sub vpc_workloads {
########################################################################
  my ( $self, $vpc, %options ) = @_;

  my @private = private_subnets( $vpc, %options );
  my @public  = @{ $vpc->{public} };

  my $zones = sub {
    return scalar uniq map { $vpc->{zones}->{$_} } @_;
  };

  my %private_zones = map { $vpc->{zones}->{$_} => 1 } @private;

  # These are the rules that select_alb_subnets enforces for a new ALB
  my %can_run = (
    'one-shot'  => @private + @public > 0,
    'scheduled' => @private > 0,
    'daemon'    => @private > 0,
    'http'      => $zones->(@private) > 1,
    'https'     => $zones->(@public) > 1 && ( any { $private_zones{ $vpc->{zones}->{$_} } } @public ),
  );

  return grep { $can_run{$_} } @WORKLOADS;
}

########################################################################
# The next thing that would let a VPC run more, or nothing if it can run
# everything
########################################################################
sub vpc_next_step {
########################################################################
  my ( $self, $vpc ) = @_;

  my @private = private_subnets($vpc);
  my @public  = @{ $vpc->{public} };

  return _private_next_step($vpc)
    if !@private;

  my %can_run = map { $_ => 1 } $self->vpc_workloads($vpc);

  return
    if $can_run{http} && $can_run{https};

  my %private_zones = map { $vpc->{zones}->{$_} => 1 } @private;
  my %public_zones  = map { $vpc->{zones}->{$_} => 1 } @public;

  return 'public subnets in two zones'
    if !%public_zones && $can_run{http};

  return 'public subnet in a second zone'
    if $can_run{http} && keys %public_zones < 2;

  return q{private subnets in the public subnets' zones}
    if $can_run{http};

  return keys %public_zones == 1 ? 'subnets in a second zone' : 'private subnet in a second zone';
}

########################################################################
sub _private_next_step {
########################################################################
  my ($vpc) = @_;

  return 'private subnets, with a NAT gateway or endpoints'
    if !@{ $vpc->{isolated} };

  my $missing = $vpc->{missing_endpoints};

  return 'NAT gateway or endpoints (endpoints not checked)'
    if !$missing;

  return 's3 endpoint for the route table of the private subnets'
    if !@{$missing};

  my %exists = map { $_ => 1 } @{ $vpc->{endpoints} };

  # The s3 endpoint is free, so having one doesn't say much about the others
  return 'NAT gateway or endpoints'
    if none { $exists{$_} } grep { $_ ne 's3' } @ENDPOINTS;

  my @dns_off = grep { $exists{$_} } @{$missing};
  my @absent  = grep { !$exists{$_} } @{$missing};

  return join '; ',
    @absent ? sprintf( 'endpoint%s: %s', @absent > 1 ? 's' : q{}, join q{, }, @absent ) : (),
    @dns_off ? 'private DNS for endpoint' . ( @dns_off > 1 ? 's' : q{} ) . ': ' . join( q{, }, @dns_off ) : ();
}

########################################################################
sub private_subnets {
########################################################################
  my ( $vpc, %options ) = @_;

  return @{ $vpc->{nat} }
    if @{ $vpc->{nat} };

  return ( $options{ecr_only} // $TRUE ) ? @{ $vpc->{private} } : ();
}

########################################################################
# The VPC for a stack that doesn't have one yet. If there is more than one
# that would work, it's not our decision.
########################################################################
sub select_vpc {
########################################################################
  my ( $self, %options ) = @_;

  my @needs = @{ $options{workloads} // ['one-shot'] };
  my %ecr   = ( ecr_only => $options{ecr_only} );

  my @usable;

  foreach my $vpc ( $self->inventory_vpcs ) {
    my %can_run = map { $_ => 1 } $self->vpc_workloads( $vpc, %ecr );

    if ( none { !$can_run{$_} } @needs ) {
      push @usable, $vpc;
    }
  }

  # A public subnet is enough for a one-shot task, but private is better
  if ( my @private = grep { private_subnets( $_, %ecr ) } @usable ) {
    @usable = @private;
  }

  return $usable[0]
    if @usable == 1;

  my $needs   = join q{, }, @needs;
  my $command = $self->_check_vpcs_command;

  die sprintf <<'END_OF_MESSAGE', $self->get_region, $needs, $command
ERROR: no VPC in %s can run this stack (%s).

To see what each VPC is missing, run:

  %s

If you know that one will work, set vpc_id and subnets in the configuration
file.
END_OF_MESSAGE
    if !@usable;

  my $list = join "\n", map { '  ' . vpc_label($_) } @usable;

  die sprintf <<'END_OF_MESSAGE', scalar @usable, $self->get_region, $needs, $list, $command, $usable[0]->{vpc_id};
ERROR: %d VPCs in %s can run this stack (%s):

%s

To compare them, run:

  %s

Then set the one to use in the configuration file. For example:

  vpc_id: %s
END_OF_MESSAGE
}

########################################################################
sub vpc_label {
########################################################################
  my ($vpc) = @_;

  my $name = $vpc->{name} =~ s/\A[(]|[)]\z//xsmgr;

  return sprintf '[%s]%s', $vpc->{vpc_id}, length $name ? " ($name)" : q{};
}

########################################################################
# The configuration file is not read by check-vpcs
########################################################################
sub _check_vpcs_command {
########################################################################
  my ($self) = @_;

  return join q{ }, 'app-fargatestack',
    $self->get_no_profile ? '--no-profile' : $self->get_profile ? ( '--profile', $self->get_profile ) : (),
    $self->get_region ? ( '--region', $self->get_region ) : (),
    'check-vpcs';
}

1;
