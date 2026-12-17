package System::InvAndConf::Network::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                       qw(-no_match_vars);
use System::InvAndConf::Steps                     qw();
use System::InvAndConf::Network::IP               qw();
use JSON                                          qw();
use System::InvAndConf::Network::Inventory::Links qw();
use System::InvAndConf::Util                      qw();

=head1 NAME

System::InvAndConf::Network::Config - setting a host's interfaces, addresses, and routes up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The interface kinds a config may set up.
our %KINDS = ( physical => 1, bond => 1, vlan => 1, bridge => 1 );

# Bond modes, as Linux names them, to what FreeBSD's lagg calls them, undef
# for those lagg has no equal of.
our %LAGG_PROTOS = (
	'802.3ad'       => 'lacp',
	'active-backup' => 'failover',
	'balance-rr'    => 'roundrobin',
	'balance-xor'   => 'loadbalance',
	'broadcast'     => 'broadcast',
	'balance-tlb'   => undef,
	'balance-alb'   => undef,
);

# lagg protocols to bond modes, so a config may use either.
our %BOND_MODES = map { $LAGG_PROTOS{$_} => $_ } grep { defined( $LAGG_PROTOS{$_} ) } keys(%LAGG_PROTOS);

# The link settings a config may set, by group, to a check of each value,
# see link under Config.
our %LINK_SETTINGS = (
	rings    => { map { $_ => 'count' } qw(rx tx rx_mini rx_jumbo) },
	channels => { map { $_ => 'count' } qw(rx tx other combined) },
	pause    => { map { $_ => 'switch' } qw(rx tx autoneg) },
	coalesce => {
		( map { $_ => 'switch' } qw(adaptive-rx adaptive-tx) ),
		(
			map { $_ => 'count' }
				qw(rx-usecs rx-frames rx-usecs-irq rx-frames-irq tx-usecs tx-frames tx-usecs-irq tx-frames-irq
				stats-block-usecs sample-interval pkt-rate-low pkt-rate-high rx-usecs-low rx-frames-low tx-usecs-low
				tx-frames-low rx-usecs-high rx-frames-high tx-usecs-high tx-frames-high)
		),
	},
);

# The backends, by what they drive, to their modules.
our %BACKENDS = (
	rcconf         => 'System::InvAndConf::Network::Config::rcconf',
	netplan        => 'System::InvAndConf::Network::Config::netplan',
	NetworkManager => 'System::InvAndConf::Network::Config::NetworkManager',
	ifupdown       => 'System::InvAndConf::Network::Config::ifupdown',
);

=head1 SYNOPSIS

    use System::InvAndConf::Network::Config;

    my @errors = System::InvAndConf::Network::Config->check_config($config);
    my $plan   = System::InvAndConf::Network::Config->plan(
        config => {
            interfaces => {
                bond0 => {
                    kind      => 'bond',
                    members   => [ 'eth0', 'eth1' ],
                    mode      => '802.3ad',
                    mtu       => 9000,
                    addresses => [ '192.0.2.10/24', '2001:db8::10/64' ],
                    gateway   => '192.0.2.1',
                    gateway6  => '2001:db8::1',
                },
                'bond0.100' => { kind => 'vlan', parent => 'bond0', vlan_id => 100, addresses => ['198.51.100.10/24'] },
                eth2        => { dhcp => 1 },
                old0        => { state => 'absent' },
            },
            routes => [ { destination => '203.0.113.0/24', gateway => '192.0.2.254' } ],
        },
    );
    my $result = System::InvAndConf::Network::Config->apply($plan);

=head1 DESCRIPTION

Sets a host's network up as a config says, in two steps, so what will
be done can be looked at or logged first. L</plan> works out the steps
from what is there now and changes nothing, and L</apply> does them.
Only the host is set up, not its jails or containers.

- rc.conf :: On FreeBSD. The C<ifconfig_>, C<cloned_interfaces>,
C<vlans_>, C<defaultrouter>, and C<static_routes> vars of
C</etc/rc.conf> for the interfaces and routes named, other lines left
alone, then C<service netif> for the interfaces that changed and
C<route> commands for the routes that changed.
See L<System::InvAndConf::Network::Config::rcconf>.

- netplan :: On Linux with netplan. One file the tool owns,
C</etc/netplan/60-TOOL.yaml>, TOOL being
L<System::InvAndConf::Util/tool_name>, with the interfaces named, then
C<netplan generate> to check it and C<netplan apply>. Other netplan
files are left alone, so an interface meant to be only here must not be
in them too. See L<System::InvAndConf::Network::Config::netplan>.

- NetworkManager :: On Linux without netplan where NetworkManager runs.
A connection named C<TOOL-NAME> per interface, TOOL being
L<System::InvAndConf::Util/tool_name>, added or changed through
C<nmcli> and brought up. See L<System::InvAndConf::Network::Config::NetworkManager>.

- ifupdown :: On Linux with neither, Debian's default. One file
the tool owns, C</etc/network/interfaces.d/TOOL>, sourced
from C</etc/network/interfaces>, with an interface the installer set up
in the main file taken over from it, then C<ifdown> and C<ifup> for what
changed. See L<System::InvAndConf::Network::Config::ifupdown>.

The first of netplan, NetworkManager, and ifupdown found is used, so a
host with netplan rendering to NetworkManager goes through netplan.

On Linux, whichever of those is used, an interface's description, ARP,
and link settings go through L<System::InvAndConf::Network::Config::link>, a
systemd link file per interface where systemd runs and ethtool
otherwise.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Files are written via
L<System::InvAndConf::Steps/apply_file_step>, to a temp file renamed
into place, an edit checked to still be what the plan was made from.
Anything but a dry-run plan needs root. Paths go through
L<System::InvAndConf::Util/root_path>, for tests.

A change to the interface the host is reached over can cut it off. So a
plan says which interfaces it touches and whether the one carrying the
default route is among them. It also lists the files it edits and the
commands that put a restored file back into effect, for a caller that
rolls back when it loses the host.

=head2 Config

A hash ref of...

- interfaces :: A hash of interface names to hashes of...

=over 4

- kind :: C<physical>, the default, C<bond>, C<vlan>, or C<bridge>.
On FreeBSD a bond is a lagg, and must be named C<laggN>, a vlan
C<PARENT.ID>, and a bridge C<bridgeN>.

- state :: C<present>, the default, or C<absent>, which removes a
bond, vlan, or bridge, and clears the config of a physical interface.

- addresses :: Array of addresses with prefix lengths, such as
C<192.0.2.10/24> or C<2001:db8::10/64>. Both families may be mixed.

- dhcp :: True to get an IPv4 address by DHCP. May go with IPv6
addresses, not IPv4 ones.

- gateway, gateway6 :: The default router for each family, reached
over this interface.

- mtu :: 68 to 65535.

- members :: For a bond or bridge, the array of interfaces in it. A
physical member needs no entry of its own, except under NetworkManager,
see below.

- mode :: For a bond, C<802.3ad>, C<active-backup>, C<balance-rr>,
C<balance-xor>, C<broadcast>, C<balance-tlb>, or C<balance-alb>, or
the lagg names C<lacp>, C<failover>, C<roundrobin>, C<loadbalance>,
and C<broadcast>, which mean the same. Default :: C<802.3ad>

- parent, vlan_id :: For a vlan, the interface it sits on and its ID,
1 to 4094.

- stp :: For a bridge, true to run spanning tree. Default :: false

- description :: What it is for, up to 64 characters, the interface
description on FreeBSD and the alias on Linux. Only letters, digits,
spaces, and C<_.,:/+@->, as it lands in files a shell reads.

- arp :: False to turn ARP off on it, C<-arp> on FreeBSD and C<NOARP>
on Linux. True turns it back on. Left out, it is left alone.

- link :: What ethtool sets, a hash of C<speed> in Mbps, C<duplex>,
C<half> or C<full>, C<autoneg>, C<wol>, the wake-on letters such as
C<g>, or C<d> for off, C<offloads>, a hash of feature names as
C<ethtool -k> has them, or FreeBSD's such as C<tso4>, in any case, to on
or off,
C<rings>, a hash of C<rx>, C<tx>, C<rx_mini>, and C<rx_jumbo>,
C<channels>, of C<rx>, C<tx>, C<other>, and C<combined>, C<coalesce>,
of the C<ethtool -c> names such as C<rx-usecs>, plus C<adaptive-rx>
and C<adaptive-tx>, and C<pause>, of C<rx>, C<tx>, and C<autoneg>,
and C<priv_flags>, a hash of the driver's private flags to on or off,
named as C<ethtool --show-priv-flags> has them, case and all, or on
FreeBSD C<fw_lldp> for ixl and C<fw_lldp_agent> for ice.
Only what is named is set. On FreeBSD the speed, duplex, autoneg,
offloads, and wake-on are set, as C<media> and the flags, wake-on as
C<wol_magic>, on if it has C<g>, the private flags through sysctl, and
the rest noted as not settable there. See
L<System::InvAndConf::Network::Config::link> for Linux, and
L<System::InvAndConf::Network::Config::priv_flags> for the private
flags.

=back

  C<dhcp>, C<stp>, and C<arp> each take true or false, 1 or 0, on or
  off, or yes or no, in any case, as a JSON boolean or string.

- routes :: An array of hashes of C<destination>, as CIDR, C<gateway>,
and optionally C<interface> and C<metric>. On Linux a route goes out
the interface it names, else the one whose address covers its gateway.
On FreeBSD C<interface> and C<metric> are ignored and the kernel picks
the interface.

- lldp :: A hash of...

=over 4

- enabled :: False to stop and disable LLDP. Default :: true

- interfaces :: Array of interface names or globs to run on, as
lldpd takes them, a leading C<!> leaving one out, such as
C<[ 'eth*', '!docker*' ]>, the last that matches winning. Default ::
every interface

- system_name :: The name sent, lldpd only. Default :: the hostname

- cdp :: True to also speak CDP, false to stop, lldpd only. Left out,
it is left alone.

- vlans :: Array of VLAN interface names or globs to advertise, lldpd
only, as for C<interfaces>, C<[ '!*' ]> for none. Default :: all

- firmware_agent :: False to turn the LLDP agent in the firmware of
Intel i40e and ice NICs off on the interfaces matched, as it takes the
LLDP frames before the host sees them, true to turn it back on. That
agent also does DCBX, so turning it off breaks DCB, as RoCE, FCoE, or
iSCSI over DCB may need. Left out, it is left alone. See
L<System::InvAndConf::Network::Config::priv_flags>.

=back

  See L<System::InvAndConf::Network::Config::lldp> for how it is set
  up, through lldpd if installed, else systemd-networkd or
  NetworkManager.

Interfaces not named are left alone. A physical interface that is only a
member needs no entry, but may have one for its MTU. Under
NetworkManager every member needs one, as each is its own connection. A
config of only C<lldp> needs no backend, and leaves the backend's files
alone.

=head2 Refused

These are skipped and fail the plan...

- A Linux host with none of netplan, NetworkManager, and ifupdown.

- An interface that ifupdown already sets up from another file.

- A bond mode lagg has no equal of, on FreeBSD, and the FreeBSD names
above not being followed.

- On Linux, a route whose interface, the one it names or else the one
whose address covers its gateway, is not a present interface in the
config.

- C<lldp> on a host without lldpd, systemd-networkd, or
NetworkManager, and C<system_name>, C<cdp>, or C<vlans> without lldpd.

- A private flag the interface does not have, or on FreeBSD one with
no known sysctl.

=head2 Order

Members first, then bonds, then vlans and bridges on them, so each is
there before what sits on it, and the reverse for what is removed. The
files, then the commands that put them into effect, routing last. Under
ifupdown an absent interface is taken down, by C<ifdown --force> and
C<ip link delete>, before the files are written.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Network::Config->check_config( { interfaces => { bond0 => { kind => 'bond', mode => 'fast' } } } );
    # ( 'bond0 needs members, an array of interfaces', 'mode "fast" of bond0 is not 802.3ad, active-backup, ...' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';
	my @errors;
	push( @errors, System::InvAndConf::Util::unknown_keys( $config, undef, qw(interfaces routes lldp) ) );
	push( @errors, lldp_errors( $config->{lldp} ) ) if exists( $config->{lldp} );
	my $interfaces = $config->{interfaces} // {};
	if ( ref($interfaces) ne 'HASH' ) {
		push( @errors, 'interfaces is not a hash of interface names to hashes' );
		$interfaces = {};
	}
	# Both names of each mode, once each, as broadcast is named the same by both.
	my %mode_names = ( %LAGG_PROTOS, %BOND_MODES );
	my @modes      = sort( keys(%mode_names) );
	foreach my $name ( sort( keys( %{$interfaces} ) ) ) {
		if ( !valid_interface_name($name) ) {
			push( @errors, 'interface name "' . $name . '" is not valid' );
			next;
		}
		my $entry = $interfaces->{$name};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $name . ' is not a hash' );
			next;
		}
		my $kind = $entry->{kind} // 'physical';
		if ( ref($kind) || !$KINDS{$kind} ) {
			push( @errors, 'kind of ' . $name . ' is not ' . join( ', ', sort( keys(%KINDS) ) ) );
			next;
		}
		push(
			@errors,
			System::InvAndConf::Util::unknown_keys(
				$entry,
				$name,
				qw(kind state addresses dhcp gateway gateway6 mtu members mode parent vlan_id stp description arp link)
			)
		);
		my $state = $entry->{state} // 'present';
		if ( ref($state) || $state !~ /\A(?:present|absent)\z/ ) {
			push( @errors, 'state of ' . $name . ' is not present or absent' );
		}
		foreach my $switch_key (qw(dhcp stp arp)) {
			next if !defined( $entry->{$switch_key} );
			push( @errors, $switch_key . ' of ' . $name . ' is not true or false' )
				if !defined( _switch( $entry->{$switch_key} ) );
		}
		if ( defined( $entry->{addresses} ) ) {
			if ( ref( $entry->{addresses} ) ne 'ARRAY' ) {
				push( @errors, 'addresses of ' . $name . ' is not an array' );
			} else {
				foreach my $address ( @{ $entry->{addresses} } ) {
					if ( !defined( System::InvAndConf::Network::IP::cidr_family($address) ) ) {
						push( @errors,
								  'address "'
								. ( $address // '' ) . '" of '
								. $name
								. ' is not an address with a prefix length' );
					} elsif ( _switch_to_bit( $entry->{dhcp} )
						&& System::InvAndConf::Network::IP::cidr_family($address) eq 'inet' )
					{
						push( @errors, $name . ' has dhcp and an IPv4 address' );
					}
				} ## end foreach my $address ( @{ $entry->{addresses} } )
			} ## end else [ if ( ref( $entry->{addresses} ) ne 'ARRAY')]
		} ## end if ( defined( $entry->{addresses} ) )
		foreach my $pair ( [ gateway => 'inet' ], [ gateway6 => 'inet6' ] ) {
			my ( $key, $family ) = @{$pair};
			next if !defined( $entry->{$key} );
			if ( ( System::InvAndConf::Network::IP::address_family( $entry->{$key} ) // '' ) ne $family ) {
				push( @errors,
						  $key . ' "'
						. $entry->{$key} . '" of '
						. $name
						. ' is not an '
						. ( $family eq 'inet' ? 'IPv4' : 'IPv6' )
						. ' address' );
			}
		} ## end foreach my $pair ( [ gateway => 'inet' ], [ gateway6...])
		if (
			defined( $entry->{mtu} )
			&& (   ref( $entry->{mtu} )
				|| $entry->{mtu} !~ /\A[0-9]+\z/
				|| $entry->{mtu} < 68
				|| $entry->{mtu} > 65535 )
			)
		{
			push( @errors, 'mtu of ' . $name . ' is not 68 to 65535' );
		} ## end if ( defined( $entry->{mtu} ) && ( ref( $entry...)))
		if ( $kind eq 'bond' || $kind eq 'bridge' ) {
			# not an array is refused even when absent, as normalize_config reads it
			if ( defined( $entry->{members} ) && ref( $entry->{members} ) ne 'ARRAY' ) {
				push( @errors, 'members of ' . $name . ' is not an array of interfaces' );
			} elsif ( $state eq 'present' && !@{ $entry->{members} // [] } ) {
				push( @errors, $name . ' needs members, an array of interfaces' );
			} else {
				foreach my $member ( @{ $entry->{members} // [] } ) {
					if ( !defined($member) || ref($member) || !valid_interface_name($member) ) {
						push( @errors, 'member "' . ( $member // '' ) . '" of ' . $name . ' is not an interface name' );
					} elsif ( $member eq $name ) {
						push( @errors, $name . ' can not be its own member' );
					}
				}
			}
		} elsif ( defined( $entry->{members} ) ) {
			push( @errors, 'members of ' . $name . ' is only for a bond or bridge' );
		}
		if ( defined( $entry->{mode} ) ) {
			if ( $kind ne 'bond' ) {
				push( @errors, 'mode of ' . $name . ' is only for a bond' );
			} elsif ( ref( $entry->{mode} ) || !bond_mode( $entry->{mode} ) ) {
				push( @errors, 'mode "' . $entry->{mode} . '" of ' . $name . ' is not ' . join( ', ', @modes ) );
			}
		}
		if ( $kind eq 'vlan' ) {
			if ( $state eq 'present' && ( !defined( $entry->{parent} ) || !valid_interface_name( $entry->{parent} ) ) )
			{
				push( @errors, $name . ' needs a parent interface' );
			}
			if (
				$state eq 'present'
				&& (  !defined( $entry->{vlan_id} )
					|| ref( $entry->{vlan_id} )
					|| $entry->{vlan_id} !~ /\A[0-9]+\z/
					|| $entry->{vlan_id} < 1
					|| $entry->{vlan_id} > 4094 )
				)
			{
				push( @errors, $name . ' needs a vlan_id of 1 to 4094' );
			} ## end if ( $state eq 'present' && ( !defined( $entry...)))
		} else {
			push( @errors, 'parent of ' . $name . ' is only for a vlan' )  if defined( $entry->{parent} );
			push( @errors, 'vlan_id of ' . $name . ' is only for a vlan' ) if defined( $entry->{vlan_id} );
		}
		if ( defined( $entry->{stp} ) && $kind ne 'bridge' ) {
			push( @errors, 'stp of ' . $name . ' is only for a bridge' );
		}
		if (
			defined( $entry->{description} )
			&& (   ref( $entry->{description} )
				|| length( $entry->{description} ) > 64
				|| $entry->{description} !~ /\A[A-Za-z0-9 _.,:\/+@-]*\z/ )
			)
		{
			push( @errors,
					  'description of '
					. $name
					. ' must be up to 64 characters of letters, digits, spaces, and _.,:/+@-' );
		} ## end if ( defined( $entry->{description} ) && (...))
		if ( defined( $entry->{link} ) ) {
			push( @errors, map { $_ . ' of ' . $name } link_errors( $entry->{link} ) );
		}
	} ## end foreach my $name ( sort( keys( %{$interfaces} )...))

	my $routes = $config->{routes} // [];
	if ( ref($routes) ne 'ARRAY' ) {
		push( @errors, 'routes is not an array' );
		$routes = [];
	}
	my $number = 0;
	foreach my $route ( @{$routes} ) {
		$number++;
		if ( ref($route) ne 'HASH' ) {
			push( @errors, 'route ' . $number . ' is not a hash' );
			next;
		}
		push(
			@errors,
			System::InvAndConf::Util::unknown_keys(
				$route,
				'route ' . $number,
				qw(destination gateway interface metric)
			)
		);
		my $family = System::InvAndConf::Network::IP::cidr_family( $route->{destination} );
		if ( !defined($family) ) {
			push( @errors, 'route ' . $number . ' needs a destination as CIDR' );
		} elsif ( ( System::InvAndConf::Network::IP::address_family( $route->{gateway} ) // '' ) ne $family ) {
			push( @errors, 'route ' . $number . ' needs a gateway of the same family as its destination' );
		}
		if ( defined( $route->{interface} ) && !valid_interface_name( $route->{interface} ) ) {
			push( @errors, 'interface of route ' . $number . ' is not an interface name' );
		}
		if ( defined( $route->{metric} ) && ( ref( $route->{metric} ) || $route->{metric} !~ /\A[0-9]+\z/ ) ) {
			push( @errors, 'metric of route ' . $number . ' is not a number' );
		}
	} ## end foreach my $route ( @{$routes} )

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of C<os>, C<root>, true if
running as root, C<backend>, C<rcconf>, C<netplan>, C<NetworkManager>, or
C<ifupdown>, or undef with C<backend_why> saying why none, C<network>, as from
L<System::InvAndConf::Network::Inventory::Links/collect>, and C<management_interface>, the interface
the IPv4 default route goes out, or the IPv6 one failing that, or
undef.

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $facts = System::InvAndConf::Network::Config->facts;

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os      = $opts{os}                                                                    // $OSNAME;
	my $network = eval { System::InvAndConf::Network::Inventory::Links->collect( os => $os ) } // {};
	my $backend;
	my $backend_why;
	if ( $os eq 'freebsd' ) {
		$backend = 'rcconf';
	} elsif ( $os eq 'linux' ) {
		if ( -d System::InvAndConf::Util::root_path('/etc/netplan')
			&& defined( System::InvAndConf::Util::find_in_path('netplan') ) )
		{
			$backend = 'netplan';
		} elsif ( -d System::InvAndConf::Util::root_path('/run/NetworkManager')
			&& defined( System::InvAndConf::Util::find_in_path('nmcli') ) )
		{
			$backend = 'NetworkManager';
		} elsif ( -e System::InvAndConf::Util::root_path('/etc/network/interfaces')
			&& defined( System::InvAndConf::Util::find_in_path('ifup') ) )
		{
			$backend = 'ifupdown';
		} else {
			$backend_why = 'none of netplan, NetworkManager, and ifupdown is there to drive';
		}
	} else {
		$backend_why = 'not supported on ' . $os;
	}

	# the interface of the default route used, the one of the lowest metric,
	# IPv4 first
	my $management;
	foreach my $family (qw(inet inet6)) {
		next if defined($management);
		my @defaults = sort { ( $a->{metric} // 0 ) <=> ( $b->{metric} // 0 ) }
			grep { $_->{kind} eq 'default' && $_->{family} eq $family } @{ $network->{routes} // [] };
		$management = $defaults[0]{interface} if defined( $defaults[0] );
	}

	return {
		os                   => $os,
		root                 => ( $EUID == 0 ? 1 : 0 ),
		backend              => $backend,
		backend_why          => $backend_why,
		network              => $network,
		management_interface => $management,
	};
} ## end sub facts

=head2 plan

Works out how to set the host up as a config says. Nothing is changed.
Dies saying why if it can not be done at all, such as a config that is
not valid, or without root unless C<dry_run>.

- config :: See L</Config>. Required.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given. May have
C<lldp>, as from L<System::InvAndConf::Network::Config::lldp/facts>,
found if not given and needed.

Returns a hash ref of...

- dry_run, backend :: As used.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is the part it is for, such as C<network>,
C<link>, or C<priv_flag>. Files are C<write>, C<edit>, or C<delete>
steps, and may have C<mode>, the mode to write with. Default :: 0644

- not_run :: For a dry run, the steps.

- touches :: Array ref of the interfaces the steps change or restart.

- touches_management :: 1 if the management interface is among them,
else 0. That is the interface the lowest metric IPv4 default route goes
out, or the IPv6 one if there is no IPv4 default, or any interface tied
to it through the parents and members of the config and of what is
live, however many steps away, such as a member of the bond a
management vlan is on.

- rollback_paths :: Array ref of the files the steps edit, to copy
before and put back on a rollback.

- reapply :: Array ref of the commands that put the files back into
effect, for after a rollback, each an array ref.

    my $plan = System::InvAndConf::Network::Config->plan( config => { interfaces => { eth2 => { dhcp => 1 } } } );

Each backend, and C<link>, C<priv_flags>, and C<lldp>, has a C<plan>
taking the planning state, a hash ref of...

- plan :: The plan being built, as above. Backends add to its
C<skipped>, C<touches>, C<rollback_paths>, and C<reapply>.

- facts :: As from L</facts>.

- config :: As from L</normalize_config>.

- steps :: Array ref the steps are pushed onto, in the order to do
them. They go in the plan's C<steps>, or C<not_run> for a dry run, with
C<env> added to commands.

- lldp_facts :: Only with C<lldp> in the config, as from
L<System::InvAndConf::Network::Config::lldp/facts>.

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'network', %opts );
	my $config = normalize_config( $opts{config} );
	%{$plan} = (
		%{$plan},
		backend            => $facts->{backend},
		touches            => [],
		touches_management => 0,
		rollback_paths     => [],
		reapply            => [],
	);
	# A config of only lldp leaves the backend's files alone, as writing
	# them with no interfaces would undo those set up before.
	my $networking
		= exists( $opts{config}{interfaces} ) || exists( $opts{config}{routes} ) || !defined( $config->{lldp} );
	if ( !defined( $facts->{backend} ) && $networking ) {
		System::InvAndConf::Steps::skip( $plan, 'backend', $facts->{os}, $facts->{backend_why}, 1 );
		return $plan;
	}

	my %state = ( plan => $plan, facts => $facts, config => $config, steps => [] );
	if ( defined( $config->{lldp} ) ) {
		require System::InvAndConf::Network::Config::lldp;
		$state{lldp_facts} = $facts->{lldp} // System::InvAndConf::Network::Config::lldp->facts( os => $facts->{os} );
		$config->{lldp}{via} = System::InvAndConf::Network::Config::lldp->via( $state{lldp_facts}, $facts->{backend} );
	}
	if ( defined( $facts->{backend} ) && $networking ) {
		my $module = $BACKENDS{ $facts->{backend} };
		( my $file = $module . '.pm' ) =~ s{::}{/}g;
		require $file;
		$module->plan( \%state );
		if ( $facts->{os} eq 'linux' ) {
			require System::InvAndConf::Network::Config::link;
			System::InvAndConf::Network::Config::link->plan( \%state );
		}
	} ## end if ( defined( $facts->{backend} ) && $networking)
	# before lldp, so lldpd starts with the frames reaching it
	require System::InvAndConf::Network::Config::priv_flags;
	System::InvAndConf::Network::Config::priv_flags->plan( \%state, networking => $networking );
	if ( defined( $config->{lldp} ) ) {
		System::InvAndConf::Network::Config::lldp->plan( \%state );
	}

	# a failure stops the rest, as a file not written must not be put into effect
	$_->{group} = 'network' foreach @{ $state{steps} };
	System::InvAndConf::Steps::add_steps( $plan, @{ $state{steps} } );
	my %touched = map { $_ => 1 } @{ $plan->{touches} };
	$plan->{touches}            = [ sort( keys(%touched) ) ];
	$plan->{touches_management}
		= _touches_management( $config, \%touched, $facts->{management_interface}, $facts->{network}{interfaces} );

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. The steps are all in the
C<network> group, so a failure stops the rest, as a file not written
must not be put into effect, and a check failing must not be applied.

    my $result = System::InvAndConf::Network::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 lldp_errors

Checks the C<lldp> key of a config, see L</Config>. Returns a list of
what is wrong, empty if it is fine.

    lldp_errors( { interfaces => 'eth0' } );    # ( 'interfaces of lldp is not an array of interface names or globs' )

=cut

sub lldp_errors {
	my ($lldp) = @_;

	return ('lldp is not a hash') if ref($lldp) ne 'HASH';
	my @errors;
	push(
		@errors,
		System::InvAndConf::Util::unknown_keys(
			$lldp, 'lldp', qw(enabled interfaces system_name cdp vlans firmware_agent)
		)
	);
	foreach my $key (qw(enabled cdp firmware_agent)) {
		next                                                    if !defined( $lldp->{$key} );
		push( @errors, $key . ' of lldp is not true or false' ) if !defined( _switch( $lldp->{$key} ) );
	}
	foreach my $key (qw(interfaces vlans)) {
		next if !defined( $lldp->{$key} );
		if ( ref( $lldp->{$key} ) ne 'ARRAY'
			|| grep { ref($_) || !defined($_) || $_ !~ /\A!?[A-Za-z0-9_.:*?\-]{1,32}\z/ } @{ $lldp->{$key} } )
		{
			push( @errors, $key . ' of lldp is not an array of interface names or globs' );
		}
	}
	if ( defined( $lldp->{system_name} )
		&& ( ref( $lldp->{system_name} ) || $lldp->{system_name} !~ /\A[A-Za-z0-9][A-Za-z0-9.\-]{0,252}\z/ ) )
	{
		push( @errors, 'system_name of lldp is not a host name' );
	}

	return @errors;
} ## end sub lldp_errors

=head2 normalize_config

Fills a checked config's defaults in and tidies it, so backends and
drift checks see one form. Returns a new hash ref of...

- interfaces :: Names to hashes with every key of L</Config>, C<kind>
and C<state> filled in, C<addresses> and C<members> as sorted array
refs, C<mode> as Linux names it, C<dhcp> and C<stp> as 1 or 0, C<arp> as
1, 0, or undef for left alone, and C<link> as L</normalize_link> gives
it, empty if not given.

- routes :: Hash refs of C<destination>, C<gateway>, C<interface>, and
C<metric>, sorted by destination.

- lldp :: Undef if not given, else a hash ref of...

=over 4

- enabled :: 1 unless turned off.

- interfaces :: Array ref, empty for every interface.

- system_name :: As given.

- vlans, cdp, firmware_agent :: 1, 0, or undef for left alone.

=back

L</plan> adds C<via> to C<lldp>, see
L<System::InvAndConf::Network::Config::lldp/via>.

    my $config = normalize_config( { interfaces => { lagg0 => { kind => 'bond', mode => 'lacp', members => ['igb1', 'igb0'] } } } );
    # { interfaces => { lagg0 => { kind => 'bond', state => 'present', mode => '802.3ad', members => [ 'igb0', 'igb1' ], ... } }, routes => [], lldp => undef }

=cut

sub normalize_config {
	my ($config) = @_;

	my %interfaces;
	foreach my $name ( keys( %{ $config->{interfaces} // {} } ) ) {
		my $entry = $config->{interfaces}{$name};
		my $kind  = $entry->{kind} // 'physical';
		my %tidy  = (
			kind        => $kind,
			state       => $entry->{state} // 'present',
			addresses   => [ sort( map { lc($_) } @{ $entry->{addresses} // [] } ) ],
			dhcp        => _switch_to_bit( $entry->{dhcp} ) // 0,
			gateway     => defined( $entry->{gateway} )  ? lc( $entry->{gateway} )  : undef,
			gateway6    => defined( $entry->{gateway6} ) ? lc( $entry->{gateway6} ) : undef,
			mtu         => defined( $entry->{mtu} )      ? $entry->{mtu} + 0        : undef,
			members     => [ sort( @{ $entry->{members} // [] } ) ],
			mode        => undef,
			parent      => $entry->{parent},
			vlan_id     => defined( $entry->{vlan_id} ) ? $entry->{vlan_id} + 0 : undef,
			stp         => _switch_to_bit( $entry->{stp} ) // 0,
			description => $entry->{description},
			arp         => _switch_to_bit( $entry->{arp} ),
			link        => ref( $entry->{link} ) eq 'HASH' ? normalize_link( $entry->{link} ) : {},
		);
		if ( $kind eq 'bond' ) {
			$tidy{mode} = bond_mode( $entry->{mode} // '802.3ad' );
		}
		$interfaces{$name} = \%tidy;
	} ## end foreach my $name ( keys( %{ $config->{interfaces...}}))

	my @routes;
	foreach my $route ( @{ $config->{routes} // [] } ) {
		push(
			@routes,
			{
				destination => lc( $route->{destination} ),
				gateway     => lc( $route->{gateway} ),
				interface   => $route->{interface},
				metric      => defined( $route->{metric} ) ? $route->{metric} + 0 : undef,
			}
		);
	} ## end foreach my $route ( @{ $config->{routes} // [] ...})
	@routes = sort { $a->{destination} cmp $b->{destination} || $a->{gateway} cmp $b->{gateway} } @routes;

	my $lldp;
	if ( ref( $config->{lldp} ) eq 'HASH' ) {
		$lldp = {
			enabled        => _switch_to_bit( $config->{lldp}{enabled} ) // 1,
			interfaces     => [ @{ $config->{lldp}{interfaces} // [] } ],
			system_name    => $config->{lldp}{system_name},
			vlans          => ref( $config->{lldp}{vlans} ) eq 'ARRAY' ? [ @{ $config->{lldp}{vlans} } ] : undef,
			cdp            => _switch_to_bit( $config->{lldp}{cdp} ),
			firmware_agent => _switch_to_bit( $config->{lldp}{firmware_agent} ),
		};
	} ## end if ( ref( $config->{lldp} ) eq 'HASH' )

	return { interfaces => \%interfaces, routes => \@routes, lldp => $lldp };
} ## end sub normalize_config

=head2 ordered_interfaces

Returns the names of a normalized config's interfaces in the order to
set them up, members before what they are in and parents before vlans,
physical ones before bonds, vlans, and bridges at the same depth, with
those absent last and in the reverse order, so a vlan goes before the
bond it sat on.

    my @names = ordered_interfaces($config);

=cut

sub ordered_interfaces {
	my ($config) = @_;

	my $interfaces = $config->{interfaces};
	my %depth;
	my $depth_of;
	$depth_of = sub {
		my ( $name, $seen ) = @_;
		return $depth{$name} if defined( $depth{$name} );
		return 0             if $seen->{$name}++;
		my $entry = $interfaces->{$name};
		my @below;
		if ( defined($entry) ) {
			push( @below, @{ $entry->{members} } );
			push( @below, $entry->{parent} ) if defined( $entry->{parent} );
		}
		my $depth = 0;
		foreach my $other ( grep { defined( $interfaces->{$_} ) } @below ) {
			my $other_depth = $depth_of->( $other, $seen ) + 1;
			$depth = $other_depth if $other_depth > $depth;
		}
		$depth{$name} = $depth;
		return $depth;
	}; ## end $depth_of = sub
	foreach my $name ( keys( %{$interfaces} ) ) {
		$depth_of->( $name, {} );
	}
	my %rank    = ( physical => 0, bond => 1, vlan => 2, bridge => 3 );
	my $rank_of = sub { return $rank{ $interfaces->{ $_[0] }{kind} } // 4 };
	my @present = sort { $depth{$a} <=> $depth{$b} || $rank_of->($a) <=> $rank_of->($b) || $a cmp $b }
		grep { $interfaces->{$_}{state} eq 'present' } keys( %{$interfaces} );
	my @absent = sort { $depth{$b} <=> $depth{$a} || $rank_of->($b) <=> $rank_of->($a) || $a cmp $b }
		grep { $interfaces->{$_}{state} eq 'absent' } keys( %{$interfaces} );

	return ( @present, @absent );
} ## end sub ordered_interfaces

=head2 route_interface

Returns the interface a route goes out, the one it names, or the one in
a normalized config whose address covers its gateway, or undef.

    my $interface = route_interface( $config, { destination => '203.0.113.0/24', gateway => '192.0.2.254' } );    # 'bond0'

=cut

sub route_interface {
	my ( $config, $route ) = @_;

	return $route->{interface} if defined( $route->{interface} );
	foreach my $name ( sort( keys( %{ $config->{interfaces} } ) ) ) {
		my $entry = $config->{interfaces}{$name};
		next if $entry->{state} ne 'present';
		foreach my $address ( @{ $entry->{addresses} } ) {
			return $name if System::InvAndConf::Network::IP::in_subnet( $route->{gateway}, $address );
		}
	}

	return undef;
} ## end sub route_interface

=head2 link_errors

Checks the C<link> of an interface, see L</Config>. Returns a list of
what is wrong, empty if it is fine.

    my @errors = link_errors( { speed => 1000, duplex => 'full', offloads => { 'generic-receive-offload' => 'off' } } );

=cut

sub link_errors {
	my ($link) = @_;

	return ('link is not a hash') if ref($link) ne 'HASH';
	my @errors;
	foreach my $key ( sort( keys( %{$link} ) ) ) {
		push( @errors, 'unknown link key "' . $key . '"' )
			if $key !~ /\A(?:speed|duplex|autoneg|wol|offloads|rings|channels|coalesce|pause|priv_flags)\z/;
	}
	if ( defined( $link->{speed} ) && ( ref( $link->{speed} ) || $link->{speed} !~ /\A[1-9][0-9]*\z/ ) ) {
		push( @errors, 'link speed must be a number of Mbps' );
	}
	if ( defined( $link->{duplex} ) && ( ref( $link->{duplex} ) || $link->{duplex} !~ /\A(?:half|full)\z/ ) ) {
		push( @errors, 'link duplex must be half or full' );
	}
	if ( defined( $link->{autoneg} ) && !defined( _switch( $link->{autoneg} ) ) ) {
		push( @errors, 'link autoneg must be on or off' );
	}
	if ( defined( $link->{wol} ) && ( ref( $link->{wol} ) || $link->{wol} !~ /\A[pumbagsfd]+\z/ ) ) {
		push( @errors, 'link wol must be wake-on letters, such as g, or d for off' );
	}
	if ( defined( $link->{offloads} ) ) {
		if ( ref( $link->{offloads} ) ne 'HASH' ) {
			push( @errors, 'link offloads must be a hash of feature names to on or off' );
		} else {
			foreach my $feature ( sort( keys( %{ $link->{offloads} } ) ) ) {
				push( @errors, 'link offload "' . $feature . '" is not a feature name' )
					if $feature !~ /\A[a-z0-9][a-z0-9_\-]*\z/i;
				push( @errors, 'link offload ' . $feature . ' must be on or off' )
					if !defined( _switch( $link->{offloads}{$feature} ) );
			}
		}
	} ## end if ( defined( $link->{offloads} ) )
	if ( defined( $link->{priv_flags} ) ) {
		if ( ref( $link->{priv_flags} ) ne 'HASH' ) {
			push( @errors, 'link priv_flags must be a hash of private flag names to on or off' );
		} else {
			foreach my $flag ( sort( keys( %{ $link->{priv_flags} } ) ) ) {
				push( @errors, 'link private flag "' . $flag . '" is not a flag name' )
					if $flag !~ /\A[A-Za-z0-9][A-Za-z0-9_.\-]{0,63}\z/;
				push( @errors, 'link private flag ' . $flag . ' must be on or off' )
					if !defined( _switch( $link->{priv_flags}{$flag} ) );
			}
		}
	} ## end if ( defined( $link->{priv_flags} ) )
	foreach my $group ( sort( keys(%LINK_SETTINGS) ) ) {
		next if !defined( $link->{$group} );
		if ( ref( $link->{$group} ) ne 'HASH' ) {
			push( @errors, 'link ' . $group . ' must be a hash' );
			next;
		}
		foreach my $setting ( sort( keys( %{ $link->{$group} } ) ) ) {
			my $check = $LINK_SETTINGS{$group}{$setting};
			if ( !defined($check) ) {
				push( @errors, 'unknown link ' . $group . ' setting "' . $setting . '"' );
			} elsif ( $check eq 'count'
				&& ( ref( $link->{$group}{$setting} ) || $link->{$group}{$setting} !~ /\A[0-9]+\z/ ) )
			{
				push( @errors, 'link ' . $group . ' ' . $setting . ' must be a number' );
			} elsif ( $check eq 'switch' && !defined( _switch( $link->{$group}{$setting} ) ) ) {
				push( @errors, 'link ' . $group . ' ' . $setting . ' must be on or off' );
			}
		} ## end foreach my $setting ( sort( keys( %{ $link->{$group...}})))
	} ## end foreach my $group ( sort( keys(%LINK_SETTINGS) ...))

	return @errors;
} ## end sub link_errors

=head2 normalize_link

Returns a checked C<link> tidied, see L</Config>: C<autoneg> and every
switch as C<on> or C<off>, numbers as numbers, offload names lower
cased, private flag names as given, as drivers mind their case, and
only the groups given there.

    my $link = normalize_link( { speed => '1000', autoneg => 1, offloads => { 'TSO4' => 1 } } );
    # { speed => 1000, autoneg => 'on', offloads => { tso4 => 'on' } }

=cut

sub normalize_link {
	my ($link) = @_;

	my %tidy;
	$tidy{speed}   = $link->{speed} + 0          if defined( $link->{speed} );
	$tidy{duplex}  = lc( $link->{duplex} )       if defined( $link->{duplex} );
	$tidy{autoneg} = _switch( $link->{autoneg} ) if defined( $link->{autoneg} );
	$tidy{wol}     = $link->{wol}                if defined( $link->{wol} );
	if ( ref( $link->{offloads} ) eq 'HASH' ) {
		$tidy{offloads} = { map { lc($_) => _switch( $link->{offloads}{$_} ) } keys( %{ $link->{offloads} } ) };
	}
	if ( ref( $link->{priv_flags} ) eq 'HASH' ) {
		$tidy{priv_flags} = { map { $_ => _switch( $link->{priv_flags}{$_} ) } keys( %{ $link->{priv_flags} } ) };
	}
	foreach my $group ( keys(%LINK_SETTINGS) ) {
		next if ref( $link->{$group} ) ne 'HASH';
		foreach my $setting ( keys( %{ $link->{$group} } ) ) {
			my $value = $link->{$group}{$setting};
			$tidy{$group}{$setting} = $LINK_SETTINGS{$group}{$setting} eq 'count' ? $value + 0 : _switch($value);
		}
	}

	return \%tidy;
} ## end sub normalize_link

# _switch
#
# Reads an on or off value, true, false, 1, 0, on, off, yes, or no.
#
# Args...
#   - value :: The value.
#
# Returns 'on', 'off', or undef if it is neither.
#
# Example...
#   _switch('yes');    # 'on'
sub _switch {
	my ($value) = @_;

	return undef                 if !defined($value) || ref($value) && !JSON::is_bool($value);
	return $value ? 'on' : 'off' if ref($value);
	return 'on'                  if $value =~ /\A(?:1|on|yes|true)\z/i;
	return 'off'                 if $value =~ /\A(?:0|off|no|false)\z/i;
	return undef;
}

# _switch_to_bit
#
# Reads an on or off value, as _switch does, as a number, for normalized
# configs.
#
# Args...
#   - value :: The value, or undef when not given.
#
# Returns 1 for on, 0 for off, or undef if it is not given or neither.
#
# Example...
#   _switch_to_bit('no');    # 0
sub _switch_to_bit {
	my ($value) = @_;

	my $switch = _switch($value);
	return undef if !defined($switch);

	return $switch eq 'on' ? 1 : 0;
}

=head2 bond_mode

Returns a bond mode as Linux names it, from either naming, or undef if
it is neither.

    bond_mode('lacp');       # '802.3ad'
    bond_mode('802.3ad');    # '802.3ad'

=cut

sub bond_mode {
	my ($mode) = @_;

	return undef if !defined($mode);
	return $mode if exists( $LAGG_PROTOS{$mode} );
	return $BOND_MODES{$mode};
}

=head2 valid_interface_name

Returns 1 if an interface name is one, letters, digits, and C<.>, C<_>,
C<->, and C<:>, up to 15 characters, else 0.

    valid_interface_name('lagg0');                # 1
    valid_interface_name('an-interface-name');    # 0, being 17 characters

=cut

sub valid_interface_name {
	my ($name) = @_;

	return 0 if !defined($name) || ref($name);
	return $name =~ /\A[A-Za-z0-9][A-Za-z0-9._:\-]{0,14}\z/ ? 1 : 0;
}

# _touches_management
#
# Says whether the interface the host is reached over is among those a
# plan touches, or tied to one that is through parents and members, of
# the config or of what is live, however many steps away. Everything
# tied together that way goes down with any part of it, such as a bond
# whose member is touched taking the vlan on it down too.
#
# Args...
#   - config :: The normalized config.
#   - touched :: Hash ref of the interface names touched.
#   - management :: The management interface, or undef.
#   - live :: Array ref of the live interfaces, as facts gives them,
#     each with name, parent, and members, a comma separated string, or
#     undef.
#
# Returns 1 or 0.
#
# Example...
#   _touches_management( $config, { bond0 => 1 }, 'bond0.100', [] );    # 1
#   _touches_management( {}, { eth1 => 1 }, 'bond0.100',
#       [ { name => 'bond0.100', parent => 'bond0' }, { name => 'bond0', members => 'eth0,eth1' } ] );    # 1
sub _touches_management {
	my ( $config, $touched, $management, $live ) = @_;

	return 0 if !defined($management);

	# each interface to those it is tied to, both ways
	my %tied;
	my $tie = sub {
		my ( $name, $other ) = @_;
		return if !defined($other) || $other eq '';
		$tied{$name}{$other} = 1;
		$tied{$other}{$name} = 1;
	};
	foreach my $name ( keys( %{ $config->{interfaces} } ) ) {
		my $entry = $config->{interfaces}{$name};
		$tie->( $name, $entry->{parent} );
		$tie->( $name, $_ ) foreach @{ $entry->{members} // [] };
	}
	foreach my $interface ( @{ $live // [] } ) {
		$tie->( $interface->{name}, $interface->{parent} );
		$tie->( $interface->{name}, $_ ) foreach split( /,/, $interface->{members} // '' );
	}

	my %seen = ( $management => 1 );
	my @left = ($management);
	while ( defined( my $name = shift(@left) ) ) {
		return 1 if $touched->{$name};
		foreach my $other ( keys( %{ $tied{$name} // {} } ) ) {
			next if $seen{$other};
			$seen{$other} = 1;
			push( @left, $other );
		}
	}

	return 0;
} ## end sub _touches_management

1;
