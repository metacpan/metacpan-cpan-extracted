package System::InvAndConf::Network::Inventory::Links;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Network::Inventory::Links - network interfaces, IP addresses, routes, link settings, and optics

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::Links;

    my $links = System::InvAndConf::Network::Inventory::Links->collect;
    foreach my $interface ( @{ $links->{interfaces} } ) {
        print $interface->{name}, ' ', $interface->{mac}, "\n";
    }

=head1 DESCRIPTION

How a host is linked, collected together, as the C<interfaces>,
C<addresses>, C<routes>, C<link_settings>, and C<optics> of
L<System::InvAndConf::Network>.

L</collect> returns a hash ref with those five array refs. A part whose source
failed is undef, so a caller can tell none from not knowing. On Linux
that is the addresses and routes, if C<ip> can not be run or gives bad
JSON. On FreeBSD it is the routes if netstat fails, and the whole hash
ref if ifconfig does.

=head2 interfaces

The network interfaces, physical and virtual, as hash refs. Loopback is
left out, as are the veth and epair ends that belong to containers and
jails.

- name :: Such as C<em0>, C<enp3s0>, or C<bond0>.

- mac :: The MAC address, or undef for a kind without one, such as
WireGuard.

- driver :: Such as C<em> or C<igb>, or undef for a virtual interface.

- pci_address :: The PCI device it is on, as C<DDDD:BB:SS.F>, or undef.

- speed :: The link speed in Mbps, or undef without link or for a kind
without one.

- mtu :: The MTU.

- kind :: One of C<physical>, C<wlan>, C<bond>, C<bridge>, C<vlan>,
C<lagg>, C<wireguard>, C<tun>, C<tap>, C<vxlan>, C<macvlan>, C<ipvlan>,
C<gif>, C<gre>, or C<other>. C<physical> is an interface with a device
behind it, a C<device> link on Linux or a C<dev.> sysctl tree on
FreeBSD, a wifi NIC included. C<wlan> is a FreeBSD C<wlanN> on such a
NIC. C<bond> is a Linux bonding master and C<lagg> a FreeBSD lagg. Team
devices and anything else not listed are C<other>.

- parent :: The device a C<vlan>, C<macvlan>, C<ipvlan>, C<vxlan>, or
C<wlan> sits on. Undef for other kinds.

- members :: The ports of a C<bond>, C<bridge>, or C<lagg>, sorted and
comma separated. Undef for other kinds and for one with no ports.

- members_down :: Those of the ports whose link is down, sorted and
comma separated, from each port's C<operstate> on Linux and a lagg
port's flags on FreeBSD. Undef when none are, or for a FreeBSD bridge,
whose member lines do not say.

- mode :: A bond's mode, such as C<802.3ad> or C<active-backup>, or a
lagg's protocol, such as C<lacp> or C<failover>. Undef for other kinds.

- stp :: 1 if a bridge runs spanning tree, else 0. Undef for other
kinds.

- vlan_id :: The VLAN ID of a C<vlan>. Undef for other kinds.

- description :: What it is for, the C<description> on FreeBSD and the
alias on Linux, or undef.

- arp :: 1 if it does ARP, 0 if that is turned off.

- raw :: Hash ref of extras, C<operstate> and C<duplex> on Linux, and
C<media> and C<status> on FreeBSD.

=head2 addresses

The IP addresses on every interface, virtual ones included, minus
loopback, link local, unspecified, and temporary IPv6 privacy ones,
sorted by interface and address, as hash refs.

- interface :: The interface it is on.

- address :: The address, lower cased.

- prefix_length :: Such as 24 or 64.

- family :: C<inet> or C<inet6>.

- origin :: How it was set, C<static>, C<dhcp>, C<slaac>, or C<dhcpv6>.
On Linux an IPv4 address with a lifetime is C<dhcp>. An IPv6 one is
C<slaac> if from a router advertisement or the base of privacy
addresses, else one with a lifetime is C<dhcpv6> if a /128 and C<slaac>
if not. On FreeBSD an IPv4 address is C<dhcp> when its interface's
running dhclient leased it, an IPv6 C<autoconf> one C<slaac>, and one
with a lifetime C<dhcpv6>.

- dhcp_server :: For a C<dhcp> address, the server that leased it, from
the lease files, else undef, as is it when the client's leases are not
readable, such as dhcpcd's.

- vhid, carp_state :: For a CARP address on FreeBSD, its vhid and
C<MASTER>, C<BACKUP>, or C<INIT>. Not there otherwise.

=head2 routes

The routing table, minus routes to loopback, link local, and multicast,
and the connected host routes to the host's own addresses, as hash refs
sorted with the default routes first, then by family, destination, and
gateway. Undef if it could not be read.

- destination :: The network as CIDR, such as C<192.0.2.0/24>, or
C<default>.

- gateway :: The next hop, or undef for a connected route.

- interface :: The interface it goes out.

- family :: C<inet> or C<inet6>.

- metric :: The metric on Linux, undef on FreeBSD.

- kind :: C<default>, C<static>, C<connected>, C<dhcp>, or C<dynamic>,
the last for routes from routing daemons, router advertisements, and
redirects.

- source :: What set it, the protocol C<ip> reports on Linux, such as
C<kernel>, C<static>, C<dhcp>, or C<bird>, and the flags on FreeBSD,
such as C<UGS>.

=head2 link_settings

What ethtool, or ifconfig on FreeBSD, says of each physical interface,
as hash refs of C<interface>, C<group>, C<name>, C<value>, and
C<fixed>, 1 where the driver does not let it change. Empty without
ethtool. The groups are...

- link :: C<speed> in Mbps, C<duplex>, C<half> or C<full>, C<autoneg>,
C<on> or C<off>, and on Linux C<wol>, the wake-on letters.

- feature :: Offloads and the like, C<on> or C<off>, named as
C<ethtool -k> has them, such as C<generic-receive-offload>, or as
FreeBSD's capabilities lower cased, such as C<tso4>.

- ring, ring_max :: The receive and transmit ring sizes and their
maximums, C<rx>, C<tx>, C<rx_mini>, and C<rx_jumbo>. Linux only.

- channel, channel_max :: The queue counts, C<rx>, C<tx>, C<other>, and
C<combined>. Linux only.

- coalesce :: Interrupt coalescing, C<rx-usecs>, C<tx-frames>, and the
rest as C<ethtool -c> names them, plus C<adaptive-rx> and
C<adaptive-tx>. Linux only.

- pause :: Flow control, C<autoneg>, C<rx>, and C<tx>. Linux only.

- priv_flag :: The driver's private flags, C<on> or C<off>, from
C<ethtool --show-priv-flags>, such as C<disable-fw-lldp>. On FreeBSD
only those it has known sysctls for, C<fw_lldp> for ixl and
C<fw_lldp_agent> for ice, from C<dev.DRIVER.UNIT.FLAG>.

=head2 optics

The pluggable modules, SFPs, QSFPs, and the like, in each physical
interface, as hash refs, from C<ethtool -m> on Linux and C<ifconfig -v>
on FreeBSD. An interface with no module, or a driver that can not read
it, has none. Empty without ethtool. Readings that change by the
second, such as temperature and light levels, are left out.

- interface :: The interface it is in.

- form_factor :: Such as C<SFP>, C<QSFP28>, or on FreeBSD
C<SFP/SFP+/SFP28>.

- connector :: Such as C<LC> or C<MPO 1x12 Parallel Optic>.

- type :: What it is, such as C<10G Base-SR>, several comma separated
if it says so.

- vendor, part, revision, serial :: As the module gives them. FreeBSD
does not show the revision.

- wavelength :: In nm, undef for copper, or on FreeBSD, which does not
show it.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Network::Inventory::Links::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Network::Inventory::Links::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>. Takes C<os> to pick another
backend, for tests, which is passed on with any other options.

    my $links = System::InvAndConf::Network::Inventory::Links->collect;
    # { interfaces => [ ... ], addresses => [ ... ], routes => [ ... ], link_settings => [ ... ], optics => [ ... ] }

=cut

1;
