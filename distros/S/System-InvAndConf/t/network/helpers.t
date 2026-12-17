#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use System::InvAndConf::Network::IP;
use System::InvAndConf::Network::Ifconfig;
use System::InvAndConf::Sysctl qw();
use System::InvAndConf::Util   qw();

# IP addresses
is_deeply(
	System::InvAndConf::Network::IP::address_item( 'em0', '2001:DB8::10%em0', 64 ),
	{
		interface     => 'em0',
		address       => '2001:db8::10',
		prefix_length => 64,
		family        => 'inet6'
	},
	'ip item lowered without zone'
);
is( System::InvAndConf::Network::IP::address_item( 'lo0', '127.0.0.1',   8 ),  undef, 'loopback left out' );
is( System::InvAndConf::Network::IP::address_item( 'em0', 'fe80::1',     64 ), undef, 'link local left out' );
is( System::InvAndConf::Network::IP::address_item( 'em0', '169.254.1.1', 16 ), undef, 'IPv4 link local left out' );

# ifconfig
my $ifconfig_device = sub {
	my ($name) = @_;
	return undef if $name !~ /\A(?:em|igb)/;
	return {
		driver      => ( $name =~ /\A(\D+)/ )[0],
		pci_address => '0000:00:1f.6'
	};
};
my $ifconfig = System::InvAndConf::Network::Ifconfig::parse_interfaces( <<'EOF_IF', $ifconfig_device );
em0: flags=1008843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	options=4e524bb<RXCSUM,TXCSUM,VLAN_MTU>
	ether 8c:16:45:aa:bb:cc
	inet 192.168.1.10 netmask 0xffffff00 broadcast 192.168.1.255
	media: Ethernet autoselect (1000baseT <full-duplex>)
	status: active
igb0: flags=8822<BROADCAST,SIMPLEX,MULTICAST> metric 0 mtu 9000
	ether 00:1b:21:aa:bb:cd
	media: Ethernet autoselect
	status: no carrier
lo0: flags=1008049<UP,LOOPBACK,RUNNING,MULTICAST,LOWER_UP> metric 0 mtu 16384
	inet 127.0.0.1 netmask 0xff000000
bridge0: flags=1008843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	ether 58:9c:fc:00:11:22
	groups: bridge
EOF_IF
is( scalar( @{$ifconfig} ), 3, 'ifconfig interfaces, loopback left out' );
is_deeply(
	[ @{ $ifconfig->[0] }{qw(name mac driver pci_address speed mtu kind)} ],
	[ 'em0', '8c:16:45:aa:bb:cc', 'em', '0000:00:1f.6', 1000, 1500, 'physical' ],
	'ifconfig em0'
);
is_deeply(
	[ @{ $ifconfig->[2] }{qw(name kind driver members)} ],
	[ 'bridge0', 'bridge', undef, undef ],
	'ifconfig bridge without members'
);
is( $ifconfig->[0]{raw}{status}, 'active', 'ifconfig status' );
is( $ifconfig->[1]{speed},       undef,    'no speed without link' );
is( $ifconfig->[1]{mtu},         9000,     'mtu' );
is( System::InvAndConf::Network::Ifconfig::media_speed('Ethernet autoselect (10Gbase-T <full-duplex>)'), 10000, '10G' );
is( System::InvAndConf::Network::Ifconfig::media_speed('Ethernet autoselect (2500Base-T <full-duplex>)'), 2500,
	'2.5G' );

my $addresses = System::InvAndConf::Network::Ifconfig::parse_addresses(<<'EOF_ADDR');
em0: flags=1008843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	ether 8c:16:45:aa:bb:cc
	inet 192.0.2.10 netmask 0xffffff00 broadcast 192.0.2.255
	inet 192.0.2.11/32 broadcast 192.0.2.11
	inet6 fe80::8e16:45ff:feaa:bbcc%em0 prefixlen 64 scopeid 0x1
	inet6 2001:db8::10 prefixlen 64 autoconf
	inet6 2001:db8::1234:5678 prefixlen 64 autoconf temporary
lo0: flags=1008049<UP,LOOPBACK,RUNNING,MULTICAST,LOWER_UP> metric 0 mtu 16384
	inet 127.0.0.1 netmask 0xff000000
	inet6 ::1 prefixlen 128
bridge0: flags=1008843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	inet 198.51.100.1 netmask 0xffffff00 broadcast 198.51.100.255
EOF_ADDR
is_deeply(
	[ map { join( ' ', @{$_}{qw(interface address prefix_length family)} ) } @{$addresses} ],
	[
		'bridge0 198.51.100.1 24 inet',
		'em0 192.0.2.10 24 inet',
		'em0 192.0.2.11 32 inet',
		'em0 2001:db8::10 64 inet6'
	],
	'ifconfig addresses'
);

# sysctl helpers
is( System::InvAndConf::Sysctl::location_pci_address('slot=0 function=0 dbsf=pci0:1:0:0 handle=\_SB_.PCI0.BR1A'),
	'0000:01:00.0', 'pci address from a %location' );
is( System::InvAndConf::Sysctl::location_pci_address('slot=0 function=0'), undef, 'no dbsf, no address' );
is( System::InvAndConf::Sysctl::location_pci_address(undef),               undef, 'no location' );
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub { return $_[2] eq 'hw.ncpu' ? "8\n" : undef };
	is( System::InvAndConf::Sysctl::sysctl('hw.ncpu'), 8,     'sysctl value' );
	is( System::InvAndConf::Sysctl::sysctl('nope'),    undef, 'missing sysctl' );
}

# route items
{
	my $route = \&System::InvAndConf::Network::IP::route_item;
	is_deeply(
		$route->(
			destination => '192.0.2.0/24',
			gateway     => '192.0.2.1',
			interface   => 'em0',
			kind        => 'static',
			source      => 'UGS'
		),
		{
			destination => '192.0.2.0/24',
			gateway     => '192.0.2.1',
			interface   => 'em0',
			family      => 'inet',
			metric      => undef,
			kind        => 'static',
			source      => 'UGS'
		},
		'route item'
	);
	is( $route->( destination => '192.0.2.10', kind => 'static' )->{destination},
		'192.0.2.10/32', 'host route gets a prefix' );
	is( $route->( destination => '2001:DB8::/64', kind => 'connected' )->{family},
		'inet6', 'family from the destination' );
	is( $route->( destination => 'default', gateway => 'fe80::1%em0' )->{gateway}, 'fe80::1', 'zone dropped' );
	is( $route->( destination => 'default', gateway => 'fe80::1' )->{family},
		'inet6', 'default family from the gateway' );
	is( $route->( destination => '192.0.2.10',  kind   => 'connected' ), undef, 'connected host route left out' );
	is( $route->( destination => '127.0.0.0/8', kind   => 'connected' ), undef, 'loopback left out' );
	is( $route->( destination => 'ff02::/16',   kind   => 'static' ),    undef, 'multicast left out' );
	is( $route->( destination => '::ffff:0.0.0.0/96', kind => 'connected' ), undef, 'IPv4-mapped left out' );
	is( $route->( destination => 'nope',        kind   => 'static' ),    undef, 'not an address' );
	is( $route->( destination => '10.0.0.0/8',  metric => 'x', kind => 'static' )->{metric},
		undef, 'bad metric dropped' );
}

done_testing;
