#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use JSON;
use System::InvAndConf::Network;
use System::InvAndConf::Network::Inventory::Links;
use System::InvAndConf::Sysctl qw();
use System::InvAndConf::Util   qw();
use System::InvAndConf::Network::IP;
use System::InvAndConf::Network::Inventory::Links::backends::Linux;
use System::InvAndConf::Network::Inventory::Links::backends::FreeBSD;
use System::InvAndConf::Network::Ifconfig;

# The interfaces of both OSes, physical and virtual, from fixtures, and
# the Linux addresses. The ifconfig addresses are covered in t/helpers.t.

my $slurp = sub {
	my ($path) = @_;
	open( my $fh, '<', $path ) or die($OS_ERROR);
	local $INPUT_RECORD_SEPARATOR;
	my $text = <$fh>;
	close($fh);
	return $text;
};
my $put_in = sub {
	my ( $root, $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
my $by_name = sub {
	my ($interfaces) = @_;
	my %by_name;
	foreach my $interface ( @{$interfaces} ) {
		$by_name{ $interface->{name} } = $interface;
	}
	return \%by_name;
};

# Linux parsers
my $L = 'System::InvAndConf::Network::Inventory::Links::backends::Linux';
is_deeply( $L->can('parse_uevent')->("DEVTYPE=wireguard\nINTERFACE=wg0\nIFINDEX=5\n"),
	{ DEVTYPE => 'wireguard', INTERFACE => 'wg0', IFINDEX => 5 }, 'uevent' );
is_deeply( $L->can('parse_uevent')->(undef), {}, 'uevent of nothing' );
is_deeply(
	$L->can('parse_vlan_config')->(
		"VLAN Dev name\t | VLAN ID\nName-Type: VLAN_NAME_TYPE_RAW_PLUS_VID_NO_PAD\neth0.100       | 100  | eth0\nbond0.7 | 7 | bond0\n"
	),
	{ 'eth0.100' => { vlan_id => 100, parent => 'eth0' }, 'bond0.7' => { vlan_id => 7, parent => 'bond0' } },
	'vlan config'
);
my $ip_link = $L->can('parse_ip_link_json')->( $slurp->('t/data/network-ip-link.json') );
is_deeply(
	$ip_link,
	{
		macvlan0   => { kind => 'macvlan', parent => 'eth0', vlan_id => undef },
		ipvlan0    => { kind => 'ipvlan',  parent => 'eth0', vlan_id => undef },
		'eth0.100' => { kind => 'vlan',    parent => 'eth0', vlan_id => 100 },
		veth1a2b3c => { kind => 'veth',    parent => undef,  vlan_id => undef },
		tap0       => { kind => 'tap',     parent => undef,  vlan_id => undef },
		vxlan42    => { kind => 'vxlan',   parent => 'eth0', vlan_id => undef },
		team0      => { kind => 'other',   parent => undef,  vlan_id => undef },
	},
	'ip -d link kinds, physical and loopback left out'
);
ok( !eval { $L->can('parse_ip_link_json')->('not json'); 1 }, 'bad ip -d link dies' );

# a Linux sysfs tree with a bit of everything
{
	my $root = tempdir( CLEANUP => 1 );
	my $put  = sub { $put_in->( $root, @_ ) };
	my %index;
	my $interface = sub {
		my ( $name, %files ) = @_;
		$index{$name} = scalar( keys(%index) ) + 1;
		my $dir = '/sys/class/net/' . $name;
		$put->( $dir . '/ifindex', $index{$name} . "\n" );
		$put->( $dir . '/iflink',  ( $files{iflink} // $index{$name} ) . "\n" );
		$put->( $dir . '/mtu',     ( $files{mtu}    // 1500 ) . "\n" );
		$put->(
			$dir . '/address',
			( $files{address} // '52:54:00:aa:bb:' . sprintf( '%02x', $index{$name} ) ) . "\n"
		);
		$put->( $dir . '/operstate', "up\n" );
		$put->( $dir . '/flags',     ( $files{flags} // '0x1003' ) . "\n" );
		$put->( $dir . '/type',      ( $files{type}  // '1' ) . "\n" );
		$put->(
			$dir . '/uevent',
			'INTERFACE=' . $name . "\nIFINDEX=" . $index{$name} . "\n" . ( $files{uevent} // '' )
		);
		$put->( $dir . '/speed', $files{speed} . "\n" ) if defined( $files{speed} );

		if ( defined( $files{pci} ) ) {
			my $device_dir = '/sys/devices/pci0000:00/' . $files{pci};
			make_path( $root . $device_dir );
			# Real sysfs has the interface dir under the device, with the
			# class entry a link to it, so the device link here is one level
			# deeper than the real ../../../ADDRESS.
			symlink( '../../../bus/pci/drivers/' . $files{driver}, $root . $device_dir . '/driver' )
				or die($OS_ERROR);
			symlink( '../../../devices/pci0000:00/' . $files{pci}, $root . $dir . '/device' ) or die($OS_ERROR);
		} ## end if ( defined( $files{pci} ) )
	}; ## end $interface = sub
	$interface->( 'lo',    flags  => '0x9',            type   => '772', address => '00:00:00:00:00:00', mtu => 65536 );
	$interface->( 'eth0',  pci    => '0000:03:00.0',   driver => 'igb',     speed  => 1000 );
	$interface->( 'eth1',  pci    => '0000:04:00.0',   driver => 'igb',     speed  => 1000 );
	$interface->( 'wlan0', pci    => '0000:05:00.0',   driver => 'iwlwifi', uevent => "DEVTYPE=wlan\n" );
	$interface->( 'bond0', uevent => "DEVTYPE=bond\n", speed  => 2000 );
	$put->( '/sys/class/net/bond0/bonding/slaves', "eth1 eth0\n" );
	$interface->( 'bond1', uevent => "DEVTYPE=bond\n", speed => -1 );
	$put->( '/sys/class/net/bond1/bonding/slaves', "\n" );
	$interface->('br0');
	make_path( $root . '/sys/class/net/br0/bridge' );
	$put->( '/sys/class/net/br0/brif/veth1a2b3c', '' );
	$put->( '/sys/class/net/br0/brif/eth0',       '' );
	$interface->( 'bond0.100', uevent => "DEVTYPE=vlan\n", iflink => $index{bond0} );
	$interface->( 'eth1.200',  uevent => "DEVTYPE=vlan\n", iflink => $index{eth1} );
	$put->(
		'/proc/net/vlan/config',
		"VLAN Dev name\t | VLAN ID\nName-Type: VLAN_NAME_TYPE_RAW_PLUS_VID_NO_PAD\nbond0.100      | 100  | bond0\n"
	);
	$put->( '/proc/net/vlan/eth1.200', "eth1.200  VID: 200\t REORDER_HDR: 1  dev->priv_flags: 1021\n" );
	$interface->( 'wg0',  uevent => "DEVTYPE=wireguard\n", address => '', mtu => 1420 );
	$interface->( 'tun0', uevent => "DEVTYPE=tun\n", address => '' );
	$interface->( 'gre1', uevent => "DEVTYPE=gretap\n" );
	$interface->('veth1a2b3c');
	$interface->( 'macvlan0', iflink => $index{eth0} );
	$interface->('dummy0');

	local $System::InvAndConf::Util::ROOT = $root;
	my $interfaces = $L->interfaces;
	is_deeply(
		[ map { $_->{name} . ' ' . $_->{kind} } @{$interfaces} ],
		[
			'bond0 bond',
			'bond0.100 vlan',
			'bond1 bond',
			'br0 bridge',
			'dummy0 other',
			'eth0 physical',
			'eth1 physical',
			'eth1.200 vlan',
			'gre1 gre',
			'macvlan0 other',
			'tun0 tun',
			'wg0 wireguard',
			'wlan0 physical',
		],
		'kinds, loopback and veth left out, macvlan other without ip'
	);
	my $found = $by_name->($interfaces);
	is_deeply( [ @{ $found->{eth0} }{qw(mac driver pci_address speed mtu parent members vlan_id)} ],
		[ '52:54:00:aa:bb:02', 'igb', '0000:03:00.0', 1000, 1500, undef, undef, undef ], 'physical' );
	is( $found->{wlan0}{driver}, 'iwlwifi', 'wifi NIC with a device is physical' );
	is_deeply(
		[ @{ $found->{bond0} }{qw(members speed driver)} ],
		[ 'eth0,eth1', 2000, undef ],
		'bond with two slaves, sorted'
	);
	is( $found->{bond1}{members}, undef,             'empty bond' );
	is( $found->{bond1}{speed},   undef,             'speed of -1 is none' );
	is( $found->{br0}{members},   'eth0,veth1a2b3c', 'bridge members' );
	is_deeply( [ @{ $found->{'bond0.100'} }{qw(parent vlan_id)} ], [ 'bond0', 100 ],
		'vlan from /proc/net/vlan/config' );
	is_deeply(
		[ @{ $found->{'eth1.200'} }{qw(parent vlan_id)} ],
		[ 'eth1', 200 ],
		'vlan parent by iflink, id from its proc file'
	);
	is_deeply( [ @{ $found->{wg0} }{qw(mac mtu members)} ], [ undef, 1420, undef ], 'wireguard without a MAC' );
	is( $found->{macvlan0}{parent}, undef, 'other has no parent' );
	is( $found->{dummy0}{members},  undef, 'other has no members' );
	is_deeply( $L->can('ip_link_info')->(), {}, 'ip not asked with a fake root' );

	# with ip -d link saying what sysfs does not
	no warnings 'redefine';
	local *System::InvAndConf::Network::Inventory::Links::backends::Linux::ip_link_info = sub { return $ip_link };
	$found = $by_name->( $L->interfaces );
	is_deeply( [ @{ $found->{macvlan0} }{qw(kind parent)} ], [ 'macvlan', 'eth0' ],
		'macvlan via ip, parent by iflink' );
	is( $found->{dummy0}{kind}, 'other', 'still other when ip has nothing' );
}

# FreeBSD
my $ifconfig_text = $slurp->('t/data/network-ifconfig-virtual.txt');
my %devices       = (
	igb0 => { driver => 'igb', pci_address => '0000:03:00.0' },
	igb1 => { driver => 'igb', pci_address => '0000:03:00.1' },
	iwm0 => { driver => 'iwm', pci_address => '0000:05:00.0' },
);
my @asked;
my $interfaces = System::InvAndConf::Network::Ifconfig::parse_interfaces(
	$ifconfig_text,
	sub {
		push( @asked, $_[0] );
		return $devices{ $_[0] };
	}
);
is_deeply(
	[ map { $_->{name} . ' ' . $_->{kind} } @{$interfaces} ],
	[
		'igb0 physical',
		'igb1 physical',
		'iwm0 physical',
		'lagg0 lagg',
		'lagg0.100 vlan',
		'bridge0 bridge',
		'wg0 wireguard',
		'wlan0 wlan',
		'tun0 tun',
		'gif0 gif',
		'pflog0 other',
	],
	'ifconfig kinds, loopback and epair left out'
);
is_deeply( [ sort(@asked) ], [qw(igb0 igb1 iwm0 pflog0)], 'devices only asked for interfaces without a group' );
my $found = $by_name->($interfaces);
is_deeply(
	[ @{ $found->{lagg0} }{qw(members mac driver pci_address)} ],
	[ 'igb0,igb1', '00:1b:21:aa:bb:01', undef, undef ],
	'lagg ports sorted'
);
is_deeply( [ @{ $found->{'lagg0.100'} }{qw(parent vlan_id members)} ], [ 'lagg0', 100, undef ], 'vlan parent and id' );
is( $found->{bridge0}{members}, 'epair0a,igb1', 'bridge members' );
is_deeply( [ @{ $found->{wg0} }{qw(mac speed mtu)} ], [ undef, undef, 1420 ], 'wireguard without a MAC' );
is_deeply(
	[ @{ $found->{wlan0} }{qw(mac parent speed)} ],
	[ '34:e1:2d:aa:bb:cc', undef, undef ],
	'wlan from the parser alone'
);
is( $found->{igb0}{speed}, 1000,  'physical speed' );
is( $found->{pflog0}{mac}, undef, 'other without a MAC' );
is( $found->{pflog0}{mtu}, 33152, 'other mtu' );

# the backend adds the wlan parent and the devices from sysctl
{
	no warnings qw(redefine once);
	my %sysctls = (
		'dev.igb.0.%desc'     => 'Intel(R) I350',
		'dev.igb.0.%location' => 'slot=0 function=0 dbsf=pci0:3:0:0',
		'dev.igb.1.%desc'     => 'Intel(R) I350',
		'dev.igb.1.%location' => 'slot=0 function=1 dbsf=pci0:3:0:1',
		'dev.iwm.0.%desc'     => 'Intel(R) Dual Band Wireless AC 8265',
		'dev.iwm.0.%location' => 'slot=0 function=0 dbsf=pci0:5:0:0',
		'net.wlan.0.%parent'  => 'iwm0',
	);
	local *System::InvAndConf::Sysctl::sysctl    = sub { return $sysctls{ $_[0] } };
	local *System::InvAndConf::Util::run_command = sub { return $_[0] eq 'ifconfig' ? $ifconfig_text : undef };
	my $network = System::InvAndConf::Network::Inventory::Links::backends::FreeBSD->collect;
	my $found   = $by_name->( $network->{interfaces} );
	is_deeply( [ @{ $found->{wlan0} }{qw(kind parent)} ],       [ 'wlan',     'iwm0' ],         'wlan parent' );
	is_deeply( [ @{ $found->{igb0} }{qw(driver pci_address)} ], [ 'igb',      '0000:03:00.0' ], 'physical device' );
	is_deeply( [ @{ $found->{iwm0} }{qw(kind driver)} ],        [ 'physical', 'iwm' ], 'wifi NIC is physical' );
	is( System::InvAndConf::Network::Inventory::Links::backends::FreeBSD::wlan_parent('igb0'),
		undef, 'no wlan parent for a NIC' );
	is_deeply( [ grep { $_->{group} eq 'priv_flag' } @{ $network->{link_settings} } ],
		[], 'no private flags for drivers without known sysctls' );

	%sysctls = (
		'dev.ice.0.fw_lldp_agent' => '1',
		'dev.ice.1.fw_lldp_agent' => '0',
		'dev.ixl.0.fw_lldp'       => '0',
	);
	is_deeply(
		System::InvAndConf::Network::Inventory::Links::backends::FreeBSD::priv_flags(
			[
				{ name => 'ice0',  kind => 'physical', driver => 'ice' },
				{ name => 'ice1',  kind => 'physical', driver => 'ice' },
				{ name => 'ixl0',  kind => 'physical', driver => 'ixl' },
				{ name => 'ixl1',  kind => 'physical', driver => 'ixl' },
				{ name => 'igb0',  kind => 'physical', driver => 'igb' },
				{ name => 'lagg0', kind => 'bond',     driver => undef },
			]
		),
		[
			{ interface => 'ice0', group => 'priv_flag', name => 'fw_lldp_agent', value => 'on',  fixed => 0 },
			{ interface => 'ice1', group => 'priv_flag', name => 'fw_lldp_agent', value => 'off', fixed => 0 },
			{ interface => 'ixl0', group => 'priv_flag', name => 'fw_lldp',       value => 'off', fixed => 0 },
		],
		'FreeBSD private flags from the known sysctls, one the release lacks left out'
	);
}

# Linux addresses from ip -j
my $ip_json = JSON->new->encode(
	[
		{
			ifname    => q{eth0},
			addr_info => [
				{ family => q{inet}, local => q{192.0.2.20}, prefixlen => 24, scope => q{global} },
				{
					family    => q{inet6},
					local     => q{2001:db8::20},
					prefixlen => 64,
					scope     => q{global},
					temporary => JSON::true()
				},
				{ family => q{inet6}, local => q{2001:db8::21}, prefixlen => 64, scope => q{global} },
				{ family => q{inet6}, local => q{fe80::1},      prefixlen => 64, scope => q{link} },
			],
		},
		{
			ifname    => q{lo},
			addr_info => [ { family => q{inet}, local => q{127.0.0.1}, prefixlen => 8, scope => q{host} } ]
		},
	]
);
is_deeply(
	[
		map { $_->{address} }
			@{ System::InvAndConf::Network::Inventory::Links::backends::Linux::parse_ip_json($ip_json) }
	],
	[ q{192.0.2.20}, q{2001:db8::21} ],
	q{ip -j addresses}
);

# bond mode, bridge STP, and ports with their link down, from sysfs
{
	my $root = tempdir( CLEANUP => 1 );
	my $put  = sub { $put_in->( $root, @_ ) };
	foreach my $pair ( [ eth0 => 'up' ], [ eth1 => 'down' ], [ veth9 => 'up' ] ) {
		my ( $name, $operstate ) = @{$pair};
		$put->( "/sys/class/net/$name/ifindex",   "1\n" );
		$put->( "/sys/class/net/$name/mtu",       "1500\n" );
		$put->( "/sys/class/net/$name/flags",     "0x1003\n" );
		$put->( "/sys/class/net/$name/type",      "1\n" );
		$put->( "/sys/class/net/$name/operstate", $operstate . "\n" );
		$put->( "/sys/class/net/$name/uevent",    "INTERFACE=$name\n" );
	}
	$put->( '/sys/class/net/bond0/ifindex',        "4\n" );
	$put->( '/sys/class/net/bond0/mtu',            "1500\n" );
	$put->( '/sys/class/net/bond0/flags',          "0x1003\n" );
	$put->( '/sys/class/net/bond0/type',           "1\n" );
	$put->( '/sys/class/net/bond0/operstate',      "up\n" );
	$put->( '/sys/class/net/bond0/uevent',         "INTERFACE=bond0\nDEVTYPE=bond\n" );
	$put->( '/sys/class/net/bond0/bonding/slaves', "eth0 eth1\n" );
	$put->( '/sys/class/net/bond0/bonding/mode',   "802.3ad 4\n" );
	$put->( '/sys/class/net/br0/ifindex',          "5\n" );
	$put->( '/sys/class/net/br0/mtu',              "1500\n" );
	$put->( '/sys/class/net/br0/flags',            "0x1003\n" );
	$put->( '/sys/class/net/br0/type',             "1\n" );
	$put->( '/sys/class/net/br0/operstate',        "up\n" );
	$put->( '/sys/class/net/br0/uevent',           "INTERFACE=br0\nDEVTYPE=bridge\n" );
	$put->( '/sys/class/net/br0/bridge/stp_state', "1\n" );
	$put->( '/sys/class/net/br0/brif/veth9',       '' );
	local $System::InvAndConf::Util::ROOT = $root;
	my $found = $by_name->( $L->interfaces );
	is_deeply(
		[ @{ $found->{bond0} }{qw(mode members members_down stp)} ],
		[ '802.3ad', 'eth0,eth1', 'eth1', undef ],
		'bond mode and the port that is down'
	);
	is_deeply( [ @{ $found->{br0} }{qw(stp members members_down)} ], [ 1, 'veth9', undef ], 'bridge with STP' );
	is_deeply( [ @{ $found->{eth0} }{qw(mode stp members_down)} ], [ undef, undef, undef ],
		'nothing of that on a NIC' );
}

# lagg protocol, a lagg port down, bridge STP, and CARP, from ifconfig
{
	my $text = <<'EOF_IF';
lagg1: flags=1008843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	ether 00:1b:21:aa:bb:03
	inet 192.0.2.20 netmask 0xffffff00 broadcast 192.0.2.255
	inet 192.0.2.21 netmask 0xffffff00 broadcast 192.0.2.255 vhid 5
	inet6 2001:db8::20 prefixlen 64 vhid 5
	laggproto failover lagghash l2,l3,l4
	laggport: igb2 flags=5<MASTER,ACTIVE>
	laggport: igb3 flags=0<>
	groups: lagg
	carp: MASTER vhid 5 advbase 1 advskew 0
	media: Ethernet autoselect
	status: active
bridge1: flags=1008843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	ether 58:9c:fc:10:ff:bb
	member: igb3 flags=1c3<LEARNING,DISCOVER,STP,AUTOEDGE,PTP,AUTOPTP>
	        ifmaxaddr 0 port 4 priority 128 path cost 20000
	groups: bridge
EOF_IF
	my $found = $by_name->( System::InvAndConf::Network::Ifconfig::parse_interfaces($text) );
	is_deeply(
		[ @{ $found->{lagg1} }{qw(mode members members_down stp)} ],
		[ 'failover', 'igb2,igb3', 'igb3', undef ],
		'lagg protocol and the port without ACTIVE'
	);
	is_deeply( [ @{ $found->{bridge1} }{qw(stp members members_down)} ], [ 1, 'igb3', undef ], 'bridge with STP' );
	is( $by_name->( System::InvAndConf::Network::Ifconfig::parse_interfaces($ifconfig_text) )->{bridge0}{stp},
		0, 'bridge without STP' );
	my $addresses = System::InvAndConf::Network::Ifconfig::parse_addresses($text);
	is_deeply(
		[ map { [ $_->{address}, $_->{vhid}, $_->{carp_state} ] } @{$addresses} ],
		[ [ '192.0.2.20', undef, undef ], [ '192.0.2.21', 5, 'MASTER' ], [ '2001:db8::20', 5, 'MASTER' ] ],
		'CARP addresses with their vhid and state'
	);
	ok( !exists( $addresses->[0]{vhid} ), 'no vhid key on a plain address' );
}

# routes
{
	my $routes = $L->can('parse_ip_route_json')->( $slurp->('t/data/network-ip-route.json'), 'inet' );
	push( @{$routes}, @{ $L->can('parse_ip_route_json')->( $slurp->('t/data/network-ip-route6.json'), 'inet6' ) } );
	$routes = System::InvAndConf::Network::IP::sort_routes($routes);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(destination gateway interface family metric kind source)} )
			} @{$routes}
		],
		[
			'default 192.0.2.1 eth0 inet 100 default static',
			'default fe80::1 eth0 inet6 1024 default ra',
			'10.8.0.0/24 - wg0 inet - static static',
			'192.0.2.0/24 - eth0 inet 100 connected kernel',
			'198.51.100.0/24 192.0.2.254 eth0 inet 100 dhcp dhcp',
			'203.0.113.0/24 192.0.2.2 eth0 inet 32 dynamic bird',
			'2001:db8::/64 - eth0 inet6 256 connected kernel',
		],
		'ip route kinds, link local and blackhole left out, defaults first'
	);
	ok( !eval { $L->can('parse_ip_route_json')->( 'nope', 'inet' ); 1 }, 'bad ip route json dies' );

	my $F = 'System::InvAndConf::Network::Inventory::Links::backends::FreeBSD';
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(destination gateway interface family kind source)} )
			} @{
				System::InvAndConf::Network::IP::sort_routes(
					$F->can('parse_netstat')->( JSON->new->decode( $slurp->('t/data/network-netstat-rn.json') ) )
				)
			}
		],
		[
			'default 192.0.2.1 lagg0 inet default UGS',
			'default fe80::1 lagg0 inet6 default UG',
			'192.0.2.0/24 - lagg0 inet connected U',
			'198.51.100.0/24 192.0.2.254 lagg0 inet static UGS',
			'203.0.113.0/24 192.0.2.2 lagg0 inet dynamic UG',
			'2001:db8::/64 - lagg0 inet6 connected U',
		],
		'netstat route kinds, loopback, own address, link local, and multicast left out'
	);
	ok( !eval { $F->can('parse_netstat')->( { statistics => {} } ); 1 }, 'netstat without a route table dies' );

	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		my ( $command, @args ) = @_;
		return $slurp->('t/data/network-netstat-rn.json') if $command eq 'netstat';
		return $slurp->(
			grep( { $_ eq '-6' } @args ) ? 't/data/network-ip-route6.json' : 't/data/network-ip-route.json' )
			if $command eq 'ip' && grep { $_ eq 'route' } @args;
		return undef;
	};
	is( scalar( @{ $L->routes } ), 7, 'Linux routes from both families' );
	is( scalar( @{ $F->routes } ), 6, 'FreeBSD routes' );
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is( $L->routes, undef, 'no ip, no routes' );
	is( $F->routes, undef, 'no netstat, no routes' );
}

# link settings, from ethtool on Linux
{
	my $L   = 'System::InvAndConf::Network::Inventory::Links::backends::Linux';
	my $all = [];
	push( @{$all}, @{ $L->can('parse_ethtool')->( $slurp->('t/data/network-ethtool-eth0.txt'), 'eth0' ) } );
	is_deeply(
		[ map { $_->{name} . '=' . $_->{value} } @{$all} ],
		[ 'speed=1000', 'duplex=full', 'autoneg=on', 'wol=g' ],
		'ethtool link settings'
	);
	my $features = $L->can('parse_ethtool_features')->( $slurp->('t/data/network-ethtool-k-eth0.txt'), 'eth0' );
	is_deeply(
		[ map { $_->{name} . '=' . $_->{value} . ( $_->{fixed} ? ' fixed' : '' ) } @{$features} ],
		[
			'rx-checksumming=on',              'tx-checksumming=on',
			'tx-checksum-ipv4=off fixed',      'tx-checksum-ip-generic=on',
			'scatter-gather=on',               'tx-scatter-gather=on',
			'tcp-segmentation-offload=on',     'tx-tcp-segmentation=on',
			'generic-segmentation-offload=on', 'generic-receive-offload=on',
			'large-receive-offload=off fixed', 'rx-vlan-offload=on',
			'tx-vlan-offload=on',              'rx-gro-list=off',
		],
		'ethtool features, the indented parts of one too, as ethtool -K sets them, fixed ones marked'
	);
	my $rings = $L->can('parse_ethtool_table')->( $slurp->('t/data/network-ethtool-g-eth0.txt'), 'eth0' );
	is_deeply(
		[ map { $_->{group} . ' ' . $_->{name} . '=' . $_->{value} } @{$rings} ],
		[ 'ring_max rx=4096', 'ring_max tx=4096', 'ring rx=256', 'ring tx=256' ],
		'rings, maximums and current, n/a left out'
	);
	is_deeply(
		[
			map { $_->{group} . ' ' . $_->{name} . '=' . $_->{value} } @{
				$L->can('parse_ethtool_table')->(
					"Ring parameters for eth0:\nCurrent hardware settings:\nRX Mini:\t200\nRX Jumbo:\t0\n", 'eth0'
				)
			}
		],
		[ 'ring rx_mini=200', 'ring rx_jumbo=0' ],
		'a name of more than one word, its value kept'
	);
	my $channels = $L->can('parse_ethtool_table')->( $slurp->('t/data/network-ethtool-l-eth0.txt'), 'eth0' );
	is_deeply( [ map { $_->{group} . ' ' . $_->{name} . '=' . $_->{value} } @{$channels} ],
		[ 'channel_max other=1', 'channel_max combined=8', 'channel other=1', 'channel combined=4' ], 'channels' );
	my $coalesce = $L->can('parse_ethtool_coalesce')->( $slurp->('t/data/network-ethtool-c-eth0.txt'), 'eth0' );
	is_deeply(
		[ map { $_->{name} . '=' . $_->{value} } @{$coalesce} ],
		[ 'adaptive-rx=off', 'adaptive-tx=off', 'rx-usecs=3', 'rx-frames=0', 'tx-usecs=0', 'tx-frames=0' ],
		'coalescing, n/a left out'
	);
	my $pause = $L->can('parse_ethtool_pause')->( $slurp->('t/data/network-ethtool-a-eth0.txt'), 'eth0' );
	is_deeply( [ map { $_->{name} . '=' . $_->{value} } @{$pause} ], [ 'autoneg=on', 'rx=on', 'tx=off' ], 'pause' );
	my $priv_flags
		= $L->can('parse_ethtool_priv_flags')->( $slurp->('t/data/network-ethtool-show-priv-flags-eth0.txt'), 'eth0' );
	is( scalar( @{$priv_flags} ), 13, 'every private flag, the header left out' );
	my %flag_of = map { $_->{name} => $_ } @{$priv_flags};
	is_deeply(
		[ @{ $flag_of{'disable-fw-lldp'} }{qw(group value)}, $flag_of{LinkPolling}{value} ],
		[ 'priv_flag', 'off', 'off' ],
		'private flags, names as the driver has them'
	);
	is( $flag_of{'disable-source-pruning'}{value}, 'off', 'a name too long for the padding still parses' );

	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return $_[0] eq 'ethtool' ? '/sbin/ethtool' : undef };
	local *System::InvAndConf::Util::run_command  = sub {
		my ( $command, @args ) = @_;
		return undef if $command ne 'ethtool';
		my $option = @args == 2 ? $args[0] : '';
		$option =~ s/\A-+//;
		return undef if $args[-1] ne 'eth0';
		return $slurp->( 't/data/network-ethtool-' . ( $option ne '' ? $option . '-' : '' ) . 'eth0.txt' );
	};
	my $settings = $L->can('link_settings')->( [ 'eth0', 'eth9' ] );
	is( scalar( @{$settings} ), 48, 'every group collected for the interface ethtool can read, the other left out' );
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is_deeply( $L->can('link_settings')->( ['eth0'] ), [], 'no ethtool, no settings' );
}

# optics, from ethtool -m on Linux and ifconfig -v on FreeBSD
{
	my $L = 'System::InvAndConf::Network::Inventory::Links::backends::Linux';
	is_deeply(
		$L->can('parse_ethtool_module')->( $slurp->('t/data/network-ethtool-m-eth0.txt'), 'eth0' ),
		{
			interface   => 'eth0',
			form_factor => 'SFP',
			connector   => 'LC',
			type        => '10G Base-SR, 1000BASE-SX',
			vendor      => 'FINISAR CORP.',
			part        => 'FTLX8571D3BCL',
			revision    => 'A',
			serial      => 'AQA0X1Y',
			wavelength  => 850,
		},
		'ethtool -m SFP+'
	);
	is_deeply(
		$L->can('parse_ethtool_module')->( $slurp->('t/data/network-ethtool-m-eth1.txt'), 'eth1' ),
		{
			interface   => 'eth1',
			form_factor => 'QSFP28',
			connector   => 'No separable connector',
			type        => '100G Base-CR4 or 25G Base-CR CA-L',
			vendor      => 'Mellanox',
			part        => 'MCP1600-C001',
			revision    => 'A2',
			serial      => 'MT1234VS01234',
			wavelength  => undef,
		},
		'ethtool -m QSFP28 DAC, no wavelength'
	);
	is( $L->can('parse_ethtool_module')->( "Offset\t\tValues\n0x0000:\t\t03 04 07\n", 'eth2' ), undef,
		'hex dump only' );

	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return $_[0] eq 'ethtool' ? '/sbin/ethtool' : undef };
	local *System::InvAndConf::Util::run_command  = sub {
		my ( $command, $option, $name ) = @_;
		return undef if $command ne 'ethtool' || $option ne '-m' || $name !~ /\Aeth[01]\z/;
		return $slurp->( 't/data/network-ethtool-m-' . $name . '.txt' );
	};
	is_deeply(
		[ map { $_->{interface} } @{ $L->can('optics')->( [ 'eth0', 'eth1', 'eno1' ] ) } ],
		[ 'eth0', 'eth1' ],
		'optics for the interfaces with a module'
	);
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is_deeply( $L->can('optics')->( ['eth0'] ), [], 'no ethtool, no optics' );

	is_deeply(
		System::InvAndConf::Network::Ifconfig::parse_optics( $slurp->('t/data/network-ifconfig-v-ix0.txt') ),
		[
			{
				interface   => 'ix0',
				form_factor => 'SFP/SFP+/SFP28',
				connector   => 'LC',
				type        => '10G Base-SR',
				vendor      => 'FINISAR CORP.',
				part        => 'FTLX8571D3BCL',
				revision    => undef,
				serial      => 'AQA0X1Y',
				wavelength  => undef,
			}
		],
		'ifconfig -v SFP+'
	);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(interface form_factor type connector vendor)} )
			} @{ System::InvAndConf::Network::Ifconfig::parse_optics(<<'EOF_IF') }
mce0: flags=8863<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST> metric 0 mtu 1500
	ether 00:1b:21:aa:bb:20
	plugged: QSFP28 100GBASE-SR4 (MPO 1x12 Parallel Optic)
	vendor: FS PN: QSFP28-SR4-100G SN: F1234567890 DATE: 2021-06-01
	compliance level: Unspecified
	lane 1: RX power: 0.71 mW (-1.48 dBm) TX bias: 6.75 mA
em0: flags=8863<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST> metric 0 mtu 1500
	ether 00:1b:21:aa:bb:21
	media: Ethernet autoselect (1000baseT <full-duplex>)
EOF_IF
		],
		['mce0 QSFP28 100GBASE-SR4 MPO 1x12 Parallel Optic FS'],
		'ifconfig -v QSFP28, copper port without a module left out'
	);
}

# link settings, description, and arp from ifconfig on FreeBSD
{
	my $text = <<'EOF_IF';
igb0: flags=1008943<UP,BROADCAST,RUNNING,PROMISC,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	description: uplink to core
	options=4e527bb<RXCSUM,TXCSUM,VLAN_MTU,VLAN_HWTAGGING,JUMBO_MTU,VLAN_HWCSUM,TSO4,TSO6,LRO,VLAN_HWTSO,RXCSUM_IPV6,TXCSUM_IPV6,HWSTATS,MEXTPG>
	capabilities=4f53fbb<RXCSUM,TXCSUM,VLAN_MTU,VLAN_HWTAGGING,JUMBO_MTU,VLAN_HWCSUM,TSO4,TSO6,LRO,WOL_MAGIC,VLAN_HWFILTER,VLAN_HWTSO,NETMAP,RXCSUM_IPV6,TXCSUM_IPV6,HWSTATS,MEXTPG>
	ether 00:1b:21:aa:bb:01
	media: Ethernet autoselect (1000baseT <full-duplex>)
	status: active
igb1: flags=1008a43<UP,BROADCAST,RUNNING,NOARP,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	options=0
	capabilities=4f53fbb<RXCSUM,TXCSUM>
	ether 00:1b:21:aa:bb:02
	media: Ethernet 100baseTX <half-duplex>
	status: active
EOF_IF
	my $found = $by_name->( System::InvAndConf::Network::Ifconfig::parse_interfaces($text) );
	is( $found->{igb0}{description}, 'uplink to core', 'description' );
	is( $found->{igb1}{description}, undef,            'no description' );
	is( $found->{igb0}{arp},         1,                'arp on' );
	is( $found->{igb1}{arp},         0,                'arp off from NOARP' );
	my $settings   = System::InvAndConf::Network::Ifconfig::parse_link_settings( $text, ['igb0'] );
	my %by_setting = map { $_->{group} . ' ' . $_->{name} => $_->{value} } @{$settings};
	is( $by_setting{'feature rxcsum'},        'on',   'capability on' );
	is( $by_setting{'feature wol_magic'},     'off',  'capability off' );
	is( $by_setting{'feature vlan_hwfilter'}, 'off',  'another off' );
	is( $by_setting{'link speed'},            1000,   'speed from media' );
	is( $by_setting{'link duplex'},           'full', 'duplex from media' );
	is( $by_setting{'link autoneg'},          'on',   'autoselect is autoneg' );
	ok( !grep( { $_->{interface} eq 'igb1' } @{$settings} ), 'only the interfaces asked for' );
	my $fixed = System::InvAndConf::Network::Ifconfig::parse_link_settings($text);
	my ($half) = grep { $_->{interface} eq 'igb1' && $_->{name} eq 'duplex' } @{$fixed};
	is( $half->{value}, 'half', 'half duplex without autoselect' );
	my ($fixed_autoneg) = grep { $_->{interface} eq 'igb1' && $_->{name} eq 'autoneg' } @{$fixed};
	is( $fixed_autoneg->{value}, 'off', 'fixed media is autoneg off' );
}

# collect picks the backend by OS
is(
	System::InvAndConf::Network::Inventory::Links->backend( os => q{freebsd} ),
	q{System::InvAndConf::Network::Inventory::Links::backends::FreeBSD},
	q{FreeBSD backend}
);
is(
	System::InvAndConf::Network::Inventory::Links->backend( os => q{linux} ),
	q{System::InvAndConf::Network::Inventory::Links::backends::Linux},
	q{Linux backend}
);
ok( !eval { System::InvAndConf::Network::Inventory::Links->backend( os => q{plan9} ); 1 },
	q{no backend for other OSes} );

done_testing;
