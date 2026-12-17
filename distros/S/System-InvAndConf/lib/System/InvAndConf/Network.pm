package System::InvAndConf::Network;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent  qw(System::InvAndConf::Area);

# The parts of the area, in the order they are collected. The first's keys
# are put in the tree as they are.
our @PARTS = (
	{
		keys   => [qw(interfaces addresses routes link_settings optics)],
		module => 'System::InvAndConf::Network::Inventory::Links'
	},
	{ key => 'listening',   module => 'System::InvAndConf::Network::Inventory::Listening' },
	{ key => 'arp',         module => 'System::InvAndConf::Network::Inventory::ARP' },
	{ key => 'bridge_fdb',  module => 'System::InvAndConf::Network::Inventory::BridgeFDB' },
	{ key => 'neighbors',   module => 'System::InvAndConf::Network::Inventory::Neighbors' },
	{ key => 'resolver',    module => 'System::InvAndConf::Network::Inventory::Resolver' },
	{ key => 'vpn',         module => 'System::InvAndConf::Network::Inventory::VPN' },
	{ key => 'dhcp_server', module => 'System::InvAndConf::Network::Inventory::DHCPServer' },
	{ key => 'wireless',    module => 'System::InvAndConf::Network::Inventory::Wireless' },
);

=head1 NAME

System::InvAndConf::Network - network interfaces, IP addresses, and routes, and setting them up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending. The network goes
# after the kernel unit, so the modules and sysctls it sets, such as
# bonding and forwarding, are in place first.
our %AREA = (
	configs => [
		{ key => 'network',     module => 'System::InvAndConf::Network::Config',             after => ['kernel'] },
		{ key => 'dhcp_server', module => 'System::InvAndConf::Network::Config::DHCPServer', needs => ['network'] },
	],
);

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	network_interfaces => {
		path   => 'network.interfaces',
		find   => ['mac'],
		fields => {
			name         => 'str',
			mac          => 'macaddr',
			driver       => 'str',
			pci_address  => 'str',
			speed        => 'bigint',
			mtu          => 'bigint',
			kind         => 'text',
			parent       => 'str',
			members      => 'text',
			members_down => 'text',
			mode         => 'text',
			stp          => 'boolean',
			vlan_id      => 'bigint',
			description  => 'text',
			arp          => 'boolean',
		},
		key => [ [qw(name mac)] ],
	},
	# Names below are text, as an interface, tunnel, or host named default is
	# real.
	ip_addresses => {
		path   => 'network.addresses',
		find   => [qw(address dhcp_server)],
		fields => {
			interface     => 'text',
			address       => 'inet',
			prefix_length => 'bigint',
			family        => 'text',
			vhid          => 'bigint',
			carp_state    => 'text',
			origin        => 'text',
			dhcp_server   => 'inet',
		},
		key => ['address'],
	},
	vpn_tunnels => {
		path   => 'network.vpn',
		find   => [qw(endpoint peer)],
		fields => {
			kind           => 'text',
			name           => 'text',
			role           => 'text',
			peer           => 'text',
			endpoint       => 'text',
			listen         => 'bigint',
			networks       => 'list',
			local_networks => 'list',
			source         => 'text',
		},
		key => [qw(kind name peer)],
	},
	dhcp_scopes => {
		path   => 'network.dhcp_server.scopes',
		find   => ['subnet'],
		fields => {
			daemon         => 'text',
			family         => 'text',
			subnet         => 'cidr',
			interface      => 'text',
			ranges         => 'text',
			routers        => 'text',
			dns_servers    => 'text',
			domain         => 'text',
			lease_time     => 'bigint',
			max_lease_time => 'bigint',
			failover       => 'text',
			name           => 'text',
			source         => 'text',
			managed_by     => 'text',
		},
		key    => [qw(daemon subnet ranges)],
		key_lc => 1,
		max    => 5000,
	},
	dhcp_reservations => {
		path   => 'network.dhcp_server.reservations',
		find   => [qw(mac ip client_id)],
		fields => {
			daemon    => 'text',
			family    => 'text',
			name      => 'text',
			mac       => 'macaddr',
			client_id => 'text',
			ip        => 'inet',
			scope     => 'text',
			source    => 'text',
		},
		key    => [ 'daemon', [qw(mac client_id name)], 'ip' ],
		key_lc => 1,
		max    => 50000,
	},
	dhcp_leases => {
		path    => 'network.dhcp_server.leases',
		find    => [qw(mac ip hostname)],
		history => { keep_days => 30 },
		fields  => {
			daemon    => 'text',
			family    => 'text',
			ip        => 'inet',
			mac       => 'macaddr',
			client_id => 'text',
			hostname  => 'text',
			scope     => 'text',
		},
		key    => [qw(daemon ip)],
		key_lc => 1,
		max    => 100000,
	},
	arp => {
		transient  => 1,
		unreported => ['state'],
		path       => 'network.arp',
		find       => [qw(mac address)],
		history    => { keep_days => 30 },
		fields     => {
			interface => 'text',
			family    => 'text',
			address   => 'inet',
			mac       => 'macaddr',
			permanent => 'boolean',
			router    => 'boolean',
		},
		key    => [qw(interface family address)],
		key_lc => 1,
		max    => 50000,
	},
	bridge_fdb => {
		transient => 1,
		path      => 'network.bridge_fdb',
		find      => ['mac'],
		history   => { keep_days => 30 },
		fields    => {
			bridge    => 'text',
			port      => 'text',
			mac       => 'macaddr',
			vlan_id   => 'bigint',
			permanent => 'boolean',
		},
		key    => [qw(bridge vlan_id mac)],
		key_lc => 1,
		max    => 50000,
	},
	wireless_radios => {
		path   => 'network.wireless.radios',
		find   => ['mac'],
		fields => {
			name        => 'text',
			config_name => 'text',
			driver      => 'text',
			device      => 'text',
			mac         => 'macaddr',
			bands       => 'list',
			standards   => 'list',
			modes       => 'list',
			country     => 'text',
			disabled    => 'boolean',
		},
		key => ['name'],
		max => 256,
	},
	# SSIDs are text, as one named default is real, and keep their case.
	wireless_interfaces => {
		path     => 'network.wireless.interfaces',
		find     => [qw(mac bssid ssid)],
		volatile => [qw(signal tx_bitrate)],
		fields   => {
			name        => 'text',
			radio       => 'text',
			mode        => 'text',
			mac         => 'macaddr',
			ssid        => 'text',
			bssid       => 'macaddr',
			frequency   => 'bigint',
			channel     => 'bigint',
			band        => 'text',
			width       => 'text',
			txpower     => 'double precision',
			auth        => 'list',
			wpa         => 'list',
			ciphers     => 'list',
			hidden      => 'boolean',
			bridge      => 'text',
			connected   => 'boolean',
			signal      => 'double precision',
			tx_bitrate  => 'double precision',
			config_name => 'text',
			network     => 'list',
		},
		key => ['name'],
		max => 1024,
	},
	wireless_stations => {
		transient => 1,
		path      => 'network.wireless.stations',
		find      => ['mac'],
		volatile  => [qw(signal tx_bitrate rx_bitrate connected_time inactive_ms)],
		fields    => {
			interface      => 'text',
			mac            => 'macaddr',
			signal         => 'double precision',
			tx_bitrate     => 'double precision',
			rx_bitrate     => 'double precision',
			connected_time => 'bigint',
			inactive_ms    => 'bigint',
			authorized     => 'boolean',
		},
		key    => [qw(interface mac)],
		key_lc => 1,
		max    => 10000,
	},
	wireless_seen => {
		transient => 1,
		path      => 'network.wireless.seen',
		find      => [qw(bssid ssid)],
		volatile  => [qw(signal interface associated)],
		fields    => {
			bssid      => 'macaddr',
			ssid       => 'text',
			hidden     => 'boolean',
			frequency  => 'bigint',
			channel    => 'bigint',
			band       => 'text',
			signal     => 'double precision',
			auth       => 'list',
			wpa        => 'list',
			ciphers    => 'list',
			interface  => 'text',
			associated => 'boolean',
			own        => 'boolean',
		},
		key    => ['bssid'],
		key_lc => 1,
		max    => 10000,
	},
	routes => {
		path   => 'network.routes',
		fields => {
			destination => 'text',
			gateway     => 'inet',
			interface   => 'text',
			family      => 'text',
			metric      => 'bigint',
			kind        => 'text',
			source      => 'text',
		},
		key => [qw(family destination gateway interface)],
	},
	link_settings => {
		path   => 'network.link_settings',
		fields => {
			interface => 'text',
			group     => 'text',
			name      => 'text',
			value     => 'text',
			fixed     => 'boolean',
		},
		key => [qw(interface group name)],
	},
	optics => {
		path   => 'network.optics',
		find   => ['serial'],
		fields => {
			interface   => 'text',
			form_factor => 'text',
			connector   => 'text',
			type        => 'text',
			vendor      => 'str',
			part        => 'str',
			revision    => 'str',
			serial      => 'str',
			wavelength  => 'bigint',
		},
		key => ['interface'],
	},
	listening => {
		unreported => ['pids'],
		index      => ['port'],
		path       => 'network.listening',
		find       => ['packages'],
		oslvm      => { skipped_list => 'skipped_oslvm_listening', max => 50000 },
		fields     => {
			protocol => 'text',
			address  => 'text',
			port     => 'bigint',
			commands => 'text',
			users    => 'text',
			packages => 'list',
		},
		key => [qw(protocol address port)],
	},
	network_neighbors => {
		transient => 1,
		path      => 'network.neighbors',
		find      => [qw(chassis_id system_name management_addresses)],
		history   => { keep_days => 30 },
		fields    => {
			interface            => 'text',
			protocol             => 'text',
			source               => 'text',
			chassis_id           => 'text',
			chassis_id_type      => 'text',
			system_name          => 'str',
			system_description   => 'str',
			port_id              => 'text',
			port_id_type         => 'text',
			port_description     => 'str',
			vlan_id              => 'bigint',
			management_addresses => 'list',
			capabilities         => 'list',
		},
		key => [qw(interface chassis_id port_id)],
	},
	resolver => {
		path => 'network.resolver',
		# search and options are in the order the resolver uses them, so are
		# text, as lists are sorted.
		fields => {
			manager        => 'text',
			stub           => 'boolean',
			search         => 'text',
			options        => 'text',
			nsswitch_hosts => 'text',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
	dns_servers => {
		path   => 'network.resolver.nameservers',
		find   => ['address'],
		fields => {
			address  => 'text',
			link     => 'text',
			position => 'bigint',
		},
		key => ['address'],
		max => 64,
	},
	hosts_entries => {
		path   => 'network.resolver.hosts',
		find   => [qw(address names)],
		fields => {
			address => 'text',
			names   => 'list',
		},
		key => ['address'],
		max => 4096,
	},
);

=head1 SYNOPSIS

    use System::InvAndConf::Network;

    # the area, as in the report
    my $network = System::InvAndConf::Network->collect;
    # { interfaces => [ ... ], addresses => [ ... ], routes => [ ... ], link_settings => [ ... ],
    #   optics => [ ... ], listening => [ ... ], arp => [ ... ], bridge_fdb => [ ... ], neighbors => [ ... ], resolver => { ... }, vpn => [ ... ],
    #   dhcp_server => { scopes => [ ... ], reservations => [ ... ], leases => [ ... ] },
    #   wireless => { radios => [ ... ], interfaces => [ ... ], stations => [ ... ], seen => [ ... ] } }

=head1 DESCRIPTION

Reads how a host is networked, for Linux and FreeBSD, and, via
L<System::InvAndConf::Network::Config>, sets it up. It is the entry
point of the network area, C<network> in the report of
L<System::InvAndConf/collect>.

The area's parts are...

- interfaces, addresses, routes, link_settings, optics :: From
L<System::InvAndConf::Network::Inventory::Links>, how it is linked.
Collected together, so skipped together.

- listening :: L<System::InvAndConf::Network::Inventory::Listening>,
listening TCP, UDP, and SCTP sockets.

- arp :: L<System::InvAndConf::Network::Inventory::ARP>, the ARP and NDP
tables, IPv4 and IPv6 neighbors and their MAC addresses.

- bridge_fdb :: L<System::InvAndConf::Network::Inventory::BridgeFDB>,
the forwarding tables of bridges, which member port each MAC is behind.

- neighbors :: L<System::InvAndConf::Network::Inventory::Neighbors>,
what is on the other end of each interface, from LLDP and CDP.

- resolver :: L<System::InvAndConf::Network::Inventory::Resolver>, how
names are resolved, from resolv.conf, nsswitch.conf, and the hosts
file.

- vpn :: L<System::InvAndConf::Network::Inventory::VPN>, the WireGuard,
IPsec, and OpenVPN tunnels set up.

- dhcp_server :: L<System::InvAndConf::Network::Inventory::DHCPServer>,
the scopes, reservations, and active leases of ISC dhcpd, Kea, and
dnsmasq, libvirt's networks included.

- wireless :: L<System::InvAndConf::Network::Inventory::Wireless>, Wi-Fi
radios, their interfaces, the clients of its access points, and, if
asked, the networks it can see.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>.
Collects the area's parts and returns its tree, a hash ref with a key
for each part collected. Takes the options of
L<System::InvAndConf::Area/collect_parts>, such as C<want>, C<os>, and
C<family>, and options for a part under its key...

- listening :: C<jail>, a FreeBSD jail's name or ID, or C<pid>, on Linux
a process whose network namespace to look in, such as a container's,
to list what listens there instead of on the host. See
L<System::InvAndConf::Network::Inventory::Listening/Options>.

- bridge_fdb :: C<skip>, an array ref of globs of bridges to leave out,
such as C<docker*>. See L<System::InvAndConf::Network::Inventory::BridgeFDB>.

- neighbors :: C<sources>, an array ref of which of C<lldpd>,
C<networkd>, and C<NetworkManager> to ask, for tests. See L<System::InvAndConf::Network::Inventory::Neighbors>.

- resolver :: C<hostname>, the host's name, whose own entries are left
out of the hosts file entries. Default :: from C<uname -n>. See
L<System::InvAndConf::Network::Inventory::Resolver>.

- wireless :: C<seen>, if true the networks around are scanned for. See
L<System::InvAndConf::Network::Inventory::Wireless>.

These go under the part, as given flat they reach every part, so a
C<jail> would give a jail's sockets beside the host's interfaces. A part
that could not be collected is left out and its path put in C<skipped>
of C<collected>, if given.

    my $network = System::InvAndConf::Network->collect( want => ['network.listening'] );
    # { listening => [ ... ] }

=cut

1;
