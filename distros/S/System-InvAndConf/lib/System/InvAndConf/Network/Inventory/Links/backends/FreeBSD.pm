package System::InvAndConf::Network::Inventory::Links::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                               qw(-no_match_vars);
use System::InvAndConf::Network::Ifconfig qw();
use System::InvAndConf::Network::DHCP     qw();
use System::InvAndConf::Sysctl            qw();
use System::InvAndConf::Util              qw();

=head1 NAME

System::InvAndConf::Network::Inventory::Links::backends::FreeBSD - FreeBSD network interfaces and IP addresses

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The private flags known by driver, each the last part of a
# dev.DRIVER.UNIT.FLAG sysctl of 1 or 0, as FreeBSD has nothing like
# ethtool's for listing them.
our %PRIV_FLAGS = ( ixl => ['fw_lldp'], ice => ['fw_lldp_agent'] );

=head1 DESCRIPTION

C<ifconfig>, see L<System::InvAndConf::Network::Ifconfig/parse_interfaces> for how
each interface's kind is told. An interface whose groups do not say is
C<physical> if it has a C<dev.> sysctl tree, else C<other>. A wlan's
parent is from C<net.wlan.N.%parent>. The optics are from
C<ifconfig -v> for each physical interface, see
L<System::InvAndConf::Network::Ifconfig/parse_optics>. The private
flags are the sysctls in C<%PRIV_FLAGS>, see L</priv_flags>.

An IPv4 address is C<dhcp> when a dhclient for its interface is running,
from C</var/run/dhclient/dhclient.IF.pid> or C</var/run/dhclient.IF.pid>,
and the last lease in C</var/db/dhclient.leases.IF> is for it, which
also gives C<dhcp_server>, see L</add_dhcp>.

=head1 METHODS

=head2 collect

Returns a hash ref with C<interfaces>, C<addresses>, C<routes>,
C<link_settings>, and C<optics>, the routes undef if netstat fails, or
undef if ifconfig fails.

=cut

sub collect {
	# -m adds the capabilities and supported media, for the link settings,
	# and -L the IPv6 address lifetimes, for telling DHCPv6 ones.
	my $ifconfig = System::InvAndConf::Util::run_command( 'ifconfig', '-m', '-L' );
	return undef if !defined($ifconfig);

	my $interfaces = System::InvAndConf::Network::Ifconfig::parse_interfaces( $ifconfig, \&interface_device );
	foreach my $interface ( @{$interfaces} ) {
		next if $interface->{kind} ne 'wlan';
		$interface->{parent} = wlan_parent( $interface->{name} );
	}

	my @physical = map { $_->{name} } grep { $_->{kind} eq 'physical' } @{$interfaces};

	return {
		interfaces    => $interfaces,
		addresses     => add_dhcp( System::InvAndConf::Network::Ifconfig::parse_addresses($ifconfig) ),
		routes        => routes(),
		link_settings => [
			@{ System::InvAndConf::Network::Ifconfig::parse_link_settings( $ifconfig, \@physical ) },
			@{ priv_flags($interfaces) },
		],
		optics => optics( \@physical ),
	};
} ## end sub collect

=head2 add_dhcp

Takes the address items of
L<System::InvAndConf::Network::Ifconfig/parse_addresses>, sets
C<origin> to C<dhcp> and C<dhcp_server> on each IPv4 one dhclient
leased, as above, and returns them.

    my $addresses = add_dhcp( System::InvAndConf::Network::Ifconfig::parse_addresses($ifconfig) );

=cut

sub add_dhcp {
	my ($addresses) = @_;

	# the last lease of each interface with a dhclient running, by interface
	my %lease_of;
	foreach my $interface ( map { $_->{interface} } grep { $_->{family} eq 'inet' } @{$addresses} ) {
		next if exists( $lease_of{$interface} );
		$lease_of{$interface} = undef;
		my ($pid) = grep { defined($_) && /\A[0-9]+\z/ }
			map { System::InvAndConf::Util::read_root($_) }
			( '/var/run/dhclient/dhclient.' . $interface . '.pid', '/var/run/dhclient.' . $interface . '.pid' );
		# EPERM is a running process this user may not signal.
		next if !defined($pid) || !( kill( 0, $pid ) || $OS_ERROR{EPERM} );
		my $leases = System::InvAndConf::Network::DHCP::parse_dhclient_leases(
			System::InvAndConf::Util::read_root( '/var/db/dhclient.leases.' . $interface ) );
		$lease_of{$interface} = $leases->[-1];
	} ## end foreach my $interface ( map { $_->{interface} }...)

	foreach my $address ( @{$addresses} ) {
		my $lease = $lease_of{ $address->{interface} // '' };
		next if !defined($lease) || $lease->{address} ne $address->{address};
		$address->{origin}      = 'dhcp';
		$address->{dhcp_server} = $lease->{server};
	}

	return $addresses;
} ## end sub add_dhcp

=head2 priv_flags

Returns an array ref of C<priv_flag> link setting items, C<on> or
C<off>, for the physical interfaces given whose driver has flags in
C<%PRIV_FLAGS>, such as C<fw_lldp_agent> for ice. One its sysctl does
not give is left out, as on a release without it.

- interfaces :: Array ref of interface items, with C<name>, C<kind>,
and C<driver>.

    my $flags = priv_flags( [ { name => 'ice0', kind => 'physical', driver => 'ice' } ] );
    # [ { interface => 'ice0', group => 'priv_flag', name => 'fw_lldp_agent', value => 'on', fixed => 0 } ]

=cut

sub priv_flags {
	my ($interfaces) = @_;

	my @items;
	foreach my $interface ( @{ $interfaces // [] } ) {
		next if $interface->{kind} ne 'physical' || !defined( $interface->{driver} );
		next if $interface->{name} !~ /([0-9]+)\z/;
		my $unit = $1;
		foreach my $flag ( @{ $PRIV_FLAGS{ $interface->{driver} } // [] } ) {
			my $value = System::InvAndConf::Sysctl::sysctl( 'dev.' . $interface->{driver} . '.' . $unit . '.' . $flag );
			next if !defined($value) || $value !~ /\A[0-9]+\z/;
			push(
				@items,
				{
					interface => $interface->{name},
					group     => 'priv_flag',
					name      => $flag,
					value     => $value ? 'on' : 'off',
					fixed     => 0
				}
			);
		} ## end foreach my $flag ( @{ $PRIV_FLAGS{ $interface->...}})
	} ## end foreach my $interface ( @{ $interfaces // [] } )

	return \@items;
} ## end sub priv_flags

=head2 optics

Returns an array ref of optic items, see L<System::InvAndConf::Network::Inventory::Links/optics>, for
the physical interfaces given, from C<ifconfig -v NAME>, run one at a
time so the verbose output of the rest does not have to be read. An
interface with no module, or whose driver can not read it, is left out.

    my $optics = optics( [ 'ix0', 'ix1' ] );

=cut

sub optics {
	my ($names) = @_;

	my @optics;
	foreach my $name ( @{ $names // [] } ) {
		my $output = System::InvAndConf::Util::run_command( 'ifconfig', '-v', $name );
		next if !defined($output);
		push( @optics, @{ System::InvAndConf::Network::Ifconfig::parse_optics($output) } );
	}

	return \@optics;
} ## end sub optics

=head2 routes

Returns an array ref of route items from C<netstat --libxo json -rn>,
sorted as L<System::InvAndConf::Network::IP/sort_routes> does, or undef if it can
not be run or gives bad JSON.

=cut

sub routes {
	my $data = System::InvAndConf::Util::libxo_json( 'netstat', '-rn' );
	return undef if !defined($data);
	my $routes = eval { parse_netstat($data) };
	return undef if !defined($routes);

	return System::InvAndConf::Network::IP::sort_routes($routes);
}

=head2 parse_netstat

Parses the decoded C<netstat --libxo json -rn> output into route items, see
L<System::InvAndConf::Network::IP/route_item>. The kind is C<default> for a
C<default> destination, C<connected> for one whose gateway is a link or MAC, C<static> for one
with C<S> in its flags, and C<dynamic> for the rest. The
flags are the source. A gateway of C<link#N> or a MAC is a connected
route, so is left undef. Dies if it is not netstat's route table.

    my $routes = parse_netstat($data);
    # [ { destination => 'default', gateway => '192.0.2.1', interface => 'igb0', family => 'inet', metric => undef,
    #     kind => 'default', source => 'UGS' } ]

=cut

sub parse_netstat {
	my ($data) = @_;

	my $families;
	if ( ref($data) eq 'HASH' ) {
		$families = $data->{statistics}{'route-information'}{'route-table'}{'rt-family'};
	}
	die( 'netstat -rn did not return a route table' . "\n" ) if ref($families) ne 'ARRAY';

	my %family_of = ( Internet => 'inet', Internet6 => 'inet6' );
	my @routes;
	foreach my $family_entry ( @{$families} ) {
		next if ref($family_entry) ne 'HASH';
		my $family = $family_of{ $family_entry->{'address-family'} // '' };
		next if !defined($family);
		foreach my $entry ( @{ $family_entry->{'rt-entry'} // [] } ) {
			next if ref($entry) ne 'HASH';
			my $destination = $entry->{destination};
			next if !defined($destination);
			my $flags   = $entry->{flags} // '';
			my $gateway = $entry->{gateway};
			if ( defined($gateway) && $gateway =~ /\A(?:link#|[0-9a-f]{2}(?::[0-9a-f]{2}){5}\z)/i ) {
				$gateway = undef;
			}
			my $kind = 'dynamic';
			if ( $destination eq 'default' ) {
				$kind = 'default';
			} elsif ( !defined($gateway) ) {
				$kind = 'connected';
			} elsif ( $flags =~ /S/ ) {
				$kind = 'static';
			}
			my $item = System::InvAndConf::Network::IP::route_item(
				destination => $destination,
				gateway     => $gateway,
				interface   => $entry->{'interface-name'},
				family      => $family,
				metric      => undef,
				kind        => $kind,
				source      => $flags,
			);
			push( @routes, $item ) if defined($item);
		} ## end foreach my $entry ( @{ $family_entry->{'rt-entry'...}})
	} ## end foreach my $family_entry ( @{$families} )

	return \@routes;
} ## end sub parse_netstat

=head2 wlan_parent

Returns the device a wlan interface sits on, from C<net.wlan.N.%parent>,
such as C<iwm0>, or undef if it is not a C<wlanN> or the sysctl is not
there.

    wlan_parent('wlan0');    # 'iwm0'

=cut

sub wlan_parent {
	my ($name) = @_;

	return undef if $name !~ /\Awlan([0-9]+)\z/;

	return System::InvAndConf::Sysctl::sysctl( 'net.wlan.' . $1 . '.%parent' );
}

=head2 interface_device

Looks up the device behind an interface via its C<dev.> sysctl tree.
Returns undef for virtual interfaces, which have none, else a hash ref
with C<driver> and C<pci_address>, the latter undef if it is not on
PCI.

    interface_device('em0');    # { driver => 'em', pci_address => '0000:00:19.0' }
    interface_device('lo0');    # undef

=cut

sub interface_device {
	my ($name) = @_;

	# Such as em0, being driver em and unit 0.
	return undef if $name !~ /\A(.*?)([0-9]+)\z/;
	my $driver = $1;
	my $unit   = $2;
	my $prefix = 'dev.' . $driver . '.' . $unit . '.';
	return undef if !defined( System::InvAndConf::Sysctl::sysctl( $prefix . '%desc' ) );

	return {
		driver      => $driver,
		pci_address => System::InvAndConf::Sysctl::location_pci_address(
			System::InvAndConf::Sysctl::sysctl( $prefix . '%location' )
		),
	};
} ## end sub interface_device

1;
