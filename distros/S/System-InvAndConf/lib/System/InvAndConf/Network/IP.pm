package System::InvAndConf::Network::IP;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Socket  qw(inet_pton inet_ntop AF_INET AF_INET6);

=head1 NAME

System::InvAndConf::Network::IP - IP address items, and subnet math

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Network::IP;

    my $item = System::InvAndConf::Network::IP::address_item( 'em0', '192.0.2.10', 24 );

=head1 DESCRIPTION

Builds the IP address items of L<System::InvAndConf::Network>, and
filters the addresses of OSLVMs the same way. Also works out the family
of an address or subnet, and which subnet an address is in, for the DHCP
scopes of L<System::InvAndConf::Network::Inventory::DHCPServer> and for
checking the configs of L<System::InvAndConf::Network::Config>.

=head1 FUNCTIONS

=head2 address_item

Builds an IP address item, or returns undef for addresses not worth
reporting, loopback, link local, and unspecified ones. The address is
lower cased and any zone, such as C<%em0>, removed.

- interface :: The interface name, such as C<em0>, may be undef.

- address :: The address.

- prefix_length :: The prefix length, such as 24, may be undef.

- extras :: Optional hash ref of more fields to put on the item, such
as C<vhid> and C<carp_state> for a CARP address.

    address_item( 'em0', '192.0.2.10', 24 );
    # { interface => 'em0', address => '192.0.2.10', prefix_length => 24, family => 'inet' }
    address_item( 'em0', 'fe80::1%em0', 64 );    # undef

=cut

sub address_item {
	my ( $interface, $address, $prefix_length, $extras ) = @_;

	return undef if !defined($address);
	$address = lc($address);
	$address =~ s/%.*\z//;

	my $family;
	if ( $address =~ /\A[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\z/ ) {
		return undef if $address =~ /\A(?:127\.|169\.254\.|0\.0\.0\.0\z)/;
		$family = 'inet';
	} elsif ( $address =~ /:/ ) {
		return undef if $address =~ /\A(?:::1?|fe[89ab][0-9a-f]:.*)\z/;
		$family = 'inet6';
	} else {
		return undef;
	}

	return {
		interface     => $interface,
		address       => $address,
		prefix_length => $prefix_length,
		family        => $family,
		%{ $extras // {} },
	};
} ## end sub address_item

=head2 sort_items

Sorts IP address items by interface and address. Returns an array ref.

    my $sorted = sort_items( \@items );

=cut

sub sort_items {
	my ($items) = @_;

	my @sorted_items = sort _by_interface_then_address @{$items};

	return \@sorted_items;
}

=head2 route_item

Builds a route item, or returns undef for routes not worth reporting,
those to loopback, link local, multicast, and IPv4-mapped IPv6, such as
the reject route FreeBSD adds for C<::ffff:0.0.0.0/96>, and connected
host routes to the host's own addresses. The destination and gateway
are lower cased with any zone removed, and a destination without a
prefix length gets one, 32 or 128.

- destination :: The network, such as C<192.0.2.0/24>, or C<default>.

- gateway :: The next hop, or undef for a connected route.

- interface :: The interface it goes out, may be undef.

- family :: C<inet> or C<inet6>, worked out from the destination if
undef.

- metric :: The metric, may be undef.

- kind :: C<default>, C<static>, C<connected>, C<dhcp>, or C<dynamic>.

- source :: What set it, as the OS says, such as C<kernel>, C<static>,
C<dhcp>, or C<bird> on Linux, or the flags on FreeBSD.

    route_item( destination => 'default', gateway => '192.0.2.1', interface => 'eth0', kind => 'default', source => 'static' );
    # { destination => 'default', gateway => '192.0.2.1', interface => 'eth0', family => 'inet', metric => undef,
    #   kind => 'default', source => 'static' }

=cut

sub route_item {
	my (%fields) = @_;

	my $destination = $fields{destination};
	return undef if !defined($destination) || $destination eq '';
	$destination = lc($destination);
	$destination =~ s/%[^\/]*//;
	my $gateway = $fields{gateway};
	if ( defined($gateway) ) {
		$gateway = lc($gateway);
		$gateway =~ s/%.*\z//;
	}

	my $family = $fields{family};
	if ( $destination ne 'default' ) {
		my ( $network, $prefix_length ) = split( /\//, $destination, 2 );
		if ( $network =~ /\A[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\z/ ) {
			$family        //= 'inet';
			$prefix_length //= 32;
			return undef if $network =~ /\A(?:127\.|169\.254\.|2(?:2[4-9]|3[0-9])\.)/;
		} elsif ( $network =~ /:/ ) {
			$family        //= 'inet6';
			$prefix_length //= 128;
			return undef if $network =~ /\A(?:::1?\z|::ffff:|fe[89ab][0-9a-f]:|ff[0-9a-f]{2}:)/;
		} else {
			return undef;
		}
		return undef if $prefix_length !~ /\A[0-9]+\z/;
		$destination = $network . '/' . $prefix_length;
	} elsif ( !defined($family) ) {
		$family = defined($gateway) && $gateway =~ /:/ ? 'inet6' : 'inet';
	}
	# A connected host route is the address itself, which addresses cover.
	if ( ( $fields{kind} // '' ) eq 'connected' && $destination =~ /\/(?:32|128)\z/ ) {
		return undef;
	}
	my $metric = $fields{metric};
	if ( defined($metric) && $metric !~ /\A[0-9]+\z/ ) {
		$metric = undef;
	}

	return {
		destination => $destination,
		gateway     => $gateway,
		interface   => $fields{interface},
		family      => $family,
		metric      => defined($metric) ? $metric + 0 : undef,
		kind        => $fields{kind} // 'dynamic',
		source      => $fields{source},
	};
} ## end sub route_item

=head2 sort_routes

Sorts route items, the default routes first, then by family,
destination, and gateway. Returns an array ref.

    my $sorted = sort_routes( \@routes );

=cut

sub sort_routes {
	my ($routes) = @_;

	my @sorted = sort {
			   ( $a->{destination} eq 'default' ? 0 : 1 ) <=> ( $b->{destination} eq 'default' ? 0 : 1 )
			|| $a->{family} cmp $b->{family}
			|| $a->{destination} cmp $b->{destination}
			|| ( $a->{gateway} // '' ) cmp( $b->{gateway} // '' )
	} @{$routes};

	return \@sorted;
} ## end sub sort_routes

# _by_interface_then_address
#
# Sort comparison for IP address items, by interface, with an undef
# interface sorting as '', then by address.
#
# Args...
#   Uses $a and $b, as sort sets them, each an IP address item hash ref.
#
# Returns -1, 0, or 1, as for cmp.
#
# Example...
#   my @sorted_items = sort _by_interface_then_address @{$items};
sub _by_interface_then_address {
	my $first_interface  = $a->{interface} // '';
	my $second_interface = $b->{interface} // '';
	my $compared         = $first_interface cmp $second_interface;
	return $compared if $compared;

	return $a->{address} cmp $b->{address};
}

=head2 address_family

Returns C<inet> or C<inet6> for an address, or undef if it is neither.

    address_family('2001:db8::1');    # 'inet6'
    address_family('192.0.2.300');    # undef

=cut

sub address_family {
	my ($address) = @_;

	return undef   if !defined($address) || ref($address);
	return 'inet'  if defined( inet_pton( AF_INET,  $address ) );
	return 'inet6' if defined( inet_pton( AF_INET6, $address ) );
	return undef;
}

=head2 cidr_family

Returns C<inet> or C<inet6> for an address with a prefix length, such
as C<192.0.2.0/24>, or undef if it is not one or the length is out of
range.

    cidr_family('192.0.2.0/24');    # 'inet'
    cidr_family('192.0.2.0/33');    # undef

=cut

sub cidr_family {
	my ($cidr) = @_;

	return undef if !defined($cidr) || ref($cidr) || $cidr !~ m{\A([^/]+)/([0-9]+)\z};
	my ( $address, $length ) = ( $1, $2 );
	my $family = address_family($address);
	return undef if !defined($family);
	return undef if $length > ( $family eq 'inet' ? 32 : 128 );
	return $family;
} ## end sub cidr_family

=head2 in_subnet

Returns 1 if an address is in a subnet given as CIDR, IPv4 or IPv6, else
0, as it is when either is undef or not valid.

    in_subnet( '192.0.2.50', '192.0.2.0/24' );    # 1

=cut

sub in_subnet {
	my ( $address, $subnet ) = @_;

	return 0 if !defined($address) || !defined($subnet);
	my ( $network, $prefix_length ) = split( /\//, $subnet, 2 );
	return 0 if !defined($prefix_length) || $prefix_length !~ /\A[0-9]+\z/;
	my $family         = $address =~ /:/ ? AF_INET6 : AF_INET;
	my $address_packed = inet_pton( $family, $address );
	my $network_packed = inet_pton( $family, $network );
	return 0 if !defined($address_packed) || !defined($network_packed);
	return 0 if $prefix_length > length($address_packed) * 8;

	my $mask = _mask( length($address_packed), $prefix_length );
	return ( $address_packed & $mask ) eq ( $network_packed & $mask ) ? 1 : 0;
} ## end sub in_subnet

=head2 network_of

Returns the subnet an address is in as CIDR, given a prefix length or an
IPv4 netmask, or undef if either is not valid.

    network_of( '192.0.2.50', '255.255.255.0' );    # '192.0.2.0/24'
    network_of( '2001:db8::5', 64 );                 # '2001:db8::/64'

=cut

sub network_of {
	my ( $address, $prefix_or_netmask ) = @_;

	return undef if !defined($address) || !defined($prefix_or_netmask);
	my $prefix_length = $prefix_or_netmask;
	if ( $prefix_or_netmask =~ /\./ ) {
		my $netmask_packed = inet_pton( AF_INET, $prefix_or_netmask );
		return undef if !defined($netmask_packed);
		my $bits = unpack( 'B32', $netmask_packed );
		return undef if $bits !~ /\A(1*)0*\z/;
		$prefix_length = length($1);
	}
	return undef if $prefix_length !~ /\A[0-9]+\z/;

	my $family         = $address =~ /:/ ? AF_INET6 : AF_INET;
	my $address_packed = inet_pton( $family, $address );
	return undef if !defined($address_packed) || $prefix_length > length($address_packed) * 8;
	my $network = inet_ntop( $family, $address_packed & _mask( length($address_packed), $prefix_length ) );

	return $network . '/' . $prefix_length;
} ## end sub network_of

=head2 canonical_ip

Returns an IPv4 or IPv6 address in its usual form, IPv6 lower cased and
shortened, or undef if it is not valid.

    canonical_ip('2001:DB8:0::5');    # '2001:db8::5'

=cut

sub canonical_ip {
	my ($address) = @_;

	return undef if !defined($address) || ref($address);
	my $family = $address =~ /:/ ? AF_INET6 : AF_INET;
	my $packed = inet_pton( $family, $address );
	return undef if !defined($packed);

	return inet_ntop( $family, $packed );
} ## end sub canonical_ip

=head2 subnets_overlap

Returns 1 if two subnets as CIDR overlap, one being in the other, else 0,
as it is when either is undef or not valid.

    subnets_overlap( '192.0.2.0/24', '192.0.2.128/25' );    # 1

=cut

sub subnets_overlap {
	my ( $subnet, $other ) = @_;

	my ($network)       = split( m{/}, $subnet // '' );
	my ($other_network) = split( m{/}, $other  // '' );

	return ( in_subnet( $network, $other ) || in_subnet( $other_network, $subnet ) ) ? 1 : 0;
}

# _mask
#
# Builds a packed netmask, for and-ing with a packed address.
#
# Args...
#   - bytes :: The address length, 4 for IPv4, 16 for IPv6.
#   - prefix_length :: How many leading bits are set.
#
# Returns the mask as a packed string of that many bytes.
#
# Example...
#   _mask( 4, 24 );    # the bytes of 255.255.255.0
sub _mask {
	my ( $bytes, $prefix_length ) = @_;

	return pack( 'B*', ( '1' x $prefix_length ) . ( '0' x ( $bytes * 8 - $prefix_length ) ) );
}

1;
