#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use JSON;
use System::InvAndConf::Network::IP;
use System::InvAndConf::Network::Inventory::DHCPServer;
use System::InvAndConf::Network::Inventory::DHCPServer::ISC;
use System::InvAndConf::Network::Inventory::DHCPServer::Kea;
use System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq;

my $IP  = 'System::InvAndConf::Network::IP';
my $ISC = 'System::InvAndConf::Network::Inventory::DHCPServer::ISC';
my $KEA = 'System::InvAndConf::Network::Inventory::DHCPServer::Kea';
my $DNS = 'System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq';

# 2026-11-03 00:00:00 UTC
my $now = 1793750400;

my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;
my $put = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

# subnet math
is( $IP->can('in_subnet')->( '192.0.2.50', '192.0.2.0/24' ),   1,               'in an IPv4 subnet' );
is( $IP->can('in_subnet')->( '192.0.3.50', '192.0.2.0/24' ),   0,               'not in it' );
is( $IP->can('in_subnet')->( '2001:db8::5', '2001:db8::/64' ), 1,               'in an IPv6 subnet' );
is( $IP->can('in_subnet')->( '2001:db8::5', '192.0.2.0/24' ),  0,               'other family' );
is( $IP->can('in_subnet')->( '192.0.2.5', undef ),             0,               'no subnet' );
is( $IP->can('network_of')->( '192.0.2.50', '255.255.255.0' ), '192.0.2.0/24',  'netmask' );
is( $IP->can('network_of')->( '2001:db8::5', 64 ),             '2001:db8::/64', 'prefix length' );
is( $IP->can('network_of')->( '192.0.2.50', '255.0.255.0' ),   undef,           'not a netmask' );

# ISC dhcpd config, inheritance, shared networks, groups, pools, failover,
# hosts in and out of a subnet, includes, and key blocks skipped
$put->( '/etc/dhcp/hosts.conf', qq{host laptop { hardware ethernet 52:54:00:AA:BB:01; fixed-address 192.0.2.6; }\n} );
my $isc_conf = <<'EOF_CONF';
# global
option domain-name "example.com";
option domain-name-servers 192.0.2.53, 192.0.2.54;
default-lease-time 600;
max-lease-time 7200;
key ddns-key { algorithm hmac-sha256; secret "c2VjcmV0"; }
failover peer "dhcp-failover" {
	primary;
	address 192.0.2.10;
	peer address 192.0.2.11;
}
include "/etc/dhcp/hosts.conf";
shared-network office {
	option routers 192.0.2.1;
	subnet 192.0.2.0 netmask 255.255.255.0 {
		default-lease-time 3600;
		pool {
			failover peer "dhcp-failover";
			range 192.0.2.100 192.0.2.200;
		}
		host printer { hardware ethernet 52:54:00:aa:bb:02; fixed-address 192.0.2.5; }
	}
}
group {
	option routers 198.51.100.1;
	subnet 198.51.100.0 netmask 255.255.255.0 {
		range dynamic-bootp 198.51.100.10 198.51.100.20;
		range 198.51.100.30;
	}
}
EOF_CONF
my $isc = $ISC->can('parse_conf')->( $isc_conf, '/etc/dhcp/dhcpd.conf' );
is_deeply(
	$isc->{scopes}[0],
	{
		daemon         => 'isc-dhcpd',
		family         => 'inet',
		subnet         => '192.0.2.0/24',
		interface      => undef,
		ranges         => '192.0.2.100-192.0.2.200',
		routers        => '192.0.2.1',
		dns_servers    => '192.0.2.53,192.0.2.54',
		domain         => 'example.com',
		lease_time     => 3600,
		max_lease_time => 7200,
		failover       => '192.0.2.11',
		name           => 'office',
		source         => '/etc/dhcp/dhcpd.conf',
		managed_by     => undef,
	},
	'ISC scope, inherited through a shared network, a pool range, the failover peer address'
);
is_deeply(
	[ @{ $isc->{scopes}[1] }{qw(subnet ranges routers lease_time name failover)} ],
	[ '198.51.100.0/24', '198.51.100.10-198.51.100.20,198.51.100.30', '198.51.100.1', 600, undef, undef ],
	'ISC scope in a group, dynamic-bootp and single address ranges'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(name mac ip scope)} )
		} @{ $isc->{reservations} }
	],
	[ 'laptop 52:54:00:aa:bb:01 192.0.2.6 -', 'printer 52:54:00:aa:bb:02 192.0.2.5 192.0.2.0/24' ],
	'ISC hosts, from an include and inside a subnet, MACs lower cased'
);
unlike( JSON->new->canonical->encode($isc), qr/c2VjcmV0|hmac/, 'no key secret anywhere' );

my $isc6 = $ISC->can('parse_conf')->( <<'EOF_CONF6', '/etc/dhcp/dhcpd6.conf' );
option dhcp6.name-servers 2001:db8::53;
subnet6 2001:db8::/64 {
	range6 2001:db8::100 2001:db8::200;
	host server6 { host-identifier option dhcp6.client-id 00:01:00:01:AA:BB; fixed-address6 2001:db8::5; }
}
EOF_CONF6
is_deeply(
	[ @{ $isc6->{scopes}[0] }{qw(family subnet ranges dns_servers)} ],
	[ 'inet6', '2001:db8::/64', '2001:db8::100-2001:db8::200', '2001:db8::53' ],
	'ISC IPv6 scope'
);
is_deeply(
	[ @{ $isc6->{reservations}[0] }{qw(family client_id ip scope)} ],
	[ 'inet6', '00:01:00:01:aa:bb', '2001:db8::5', '2001:db8::/64' ],
	'ISC IPv6 host'
);

# ISC leases, the last entry of an address wins, expired and free ones left out
my $isc_leases = <<'EOF_LEASES';
lease 192.0.2.100 {
  starts 1 2026/11/02 10:00:00;
  ends 5 2030/01/04 10:00:00;
  binding state active;
  hardware ethernet 52:54:00:aa:bb:10;
  uid "\001RT\000\252\273\020";
  client-hostname "desk1";
}
lease 192.0.2.101 {
  ends 1 2020/01/06 10:00:00;
  binding state active;
  hardware ethernet 52:54:00:aa:bb:11;
}
lease 192.0.2.102 {
  ends never;
  binding state active;
  hardware ethernet 52:54:00:aa:bb:12;
}
lease 192.0.2.103 {
  ends epoch 1893456000; # 2030
  binding state active;
  hardware ethernet 52:54:00:aa:bb:13;
}
lease 192.0.2.102 {
  ends 5 2030/01/04 10:00:00;
  binding state free;
}
ia-na "\001\000\000\000\000\001" {
  cltt 1 2026/11/02 10:00:00;
  iaaddr 2001:db8::150 {
    binding state active;
    ends 5 2030/01/04 10:00:00;
  }
}
EOF_LEASES
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(family ip mac hostname)} )
		} @{ $ISC->can('parse_leases')->( $isc_leases, $now ) }
	],
	[
		'inet 192.0.2.100 52:54:00:aa:bb:10 desk1',
		'inet 192.0.2.103 52:54:00:aa:bb:13 -',
		'inet6 2001:db8::150 - -',
	],
	'ISC leases, active only, the later free entry ending one, epoch times, IPv6'
);

# Kea config, comments, includes, shared networks, HA, global reservations
$put->(
	'/etc/kea/reservations.json',
	qq{[ { "hw-address": "52:54:00:AA:BB:20", "ip-address": "192.0.2.20", "hostname": "nas" } ]}
);
my $kea_text = <<'EOF_KEA';
{
  // the IPv4 server
  "Dhcp4": {
    "interfaces-config": { "interfaces": [ "eth1", "eth2" ] },
    "valid-lifetime": 4000,
    "max-valid-lifetime": 8000,
    # global options
    "option-data": [ { "name": "domain-name-servers", "data": "192.0.2.53, 192.0.2.54" } ],
    "lease-database": { "type": "memfile", "name": "/var/lib/kea/kea-leases4.csv", "password": "hunter2" },
    "hooks-libraries": [ {
      "library": "/usr/lib/kea/hooks/libdhcp_ha.so",
      "parameters": { "high-availability": [ {
        "this-server-name": "dhcp1",
        "peers": [ { "name": "dhcp1", "url": "http://192.0.2.10:8000/" }, { "name": "dhcp2", "url": "http://192.0.2.11:8000/" } ]
      } ] }
    } ],
    /* a subnet at the top */
    "subnet4": [ {
      "id": 1,
      "subnet": "192.0.2.0/24",
      "pools": [ { "pool": "192.0.2.100 - 192.0.2.200" } ],
      "option-data": [ { "name": "routers", "data": "192.0.2.1" } ],
      "reservations": <?include "/etc/kea/reservations.json"?>
    } ],
    "shared-networks": [ {
      "name": "lab",
      "interface": "eth3",
      "valid-lifetime": 600,
      "subnet4": [ { "id": 2, "subnet": "198.51.100.0/24", "pools": [ { "pool": "198.51.100.10-198.51.100.20" } ] } ]
    } ],
    "reservations": [ { "client-id": "01:AA:BB", "ip-address": "198.51.100.5" } ]
  }
}
EOF_KEA
my $kea_config = $KEA->can('decode_conf')->( $kea_text, 0 );
my $kea        = $KEA->can('parse_config')->( 'inet', $kea_config->{Dhcp4}, '/etc/kea/kea-dhcp4.conf' );
is_deeply(
	$kea->{scopes}[0],
	{
		daemon         => 'kea',
		family         => 'inet',
		subnet         => '192.0.2.0/24',
		interface      => 'eth1,eth2',
		ranges         => '192.0.2.100-192.0.2.200',
		routers        => '192.0.2.1',
		dns_servers    => '192.0.2.53,192.0.2.54',
		domain         => undef,
		lease_time     => 4000,
		max_lease_time => 8000,
		failover       => 'http://192.0.2.11:8000/',
		name           => undef,
		source         => '/etc/kea/kea-dhcp4.conf',
		managed_by     => undef,
	},
	'Kea scope, comments removed, global options inherited, the HA peer'
);
is_deeply(
	[ @{ $kea->{scopes}[1] }{qw(subnet interface ranges lease_time name dns_servers)} ],
	[ '198.51.100.0/24', 'eth3', '198.51.100.10-198.51.100.20', 600, 'lab', '192.0.2.53,192.0.2.54' ],
	'Kea shared network subnet'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(name mac client_id ip scope)} )
		} @{ $kea->{reservations} }
	],
	[ 'nas 52:54:00:aa:bb:20 - 192.0.2.20 192.0.2.0/24', '- - 01:aa:bb 198.51.100.5 -' ],
	'Kea reservations, from an include, and global by client ID'
);
unlike( JSON->new->canonical->encode($kea), qr/hunter2/, 'no database password anywhere' );

my $kea_csv
	= "address,hwaddr,client_id,valid_lifetime,expire,subnet_id,fqdn_fwd,fqdn_rev,hostname,state,user_context\n"
	. "192.0.2.100,52:54:00:aa:bb:30,01:52:54:00:aa:bb:30,4000,1893456000,1,0,0,desk&#x2c2,0,\n"
	. "192.0.2.101,52:54:00:aa:bb:31,,4000,1700000000,1,0,0,,0,\n"
	. "192.0.2.102,52:54:00:aa:bb:32,,4000,1893456000,1,0,0,,1,\n"
	. "192.0.2.103,52:54:00:aa:bb:33,,4000,1893456000,1,0,0,,0,\n"
	. "address,hwaddr,client_id,valid_lifetime,expire,subnet_id,fqdn_fwd,fqdn_rev,hostname,state,user_context\n"
	. "192.0.2.103,52:54:00:aa:bb:33,,0,0,1,0,0,,0,\n";
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(ip mac client_id hostname)} )
		} @{ $KEA->can('parse_leases')->( 'inet', $kea_csv, $now ) }
	],
	['192.0.2.100 52:54:00:aa:bb:30 01:52:54:00:aa:bb:30 desk,2'],
	'Kea leases, expired, declined, and a later removal left out, escaped comma'
);
my $kea_csv6
	= "address,duid,valid_lifetime,expire,subnet_id,pref_lifetime,lease_type,iaid,prefix_len,fqdn_fwd,fqdn_rev,hostname,hwaddr,state,user_context\n"
	. "2001:db8::150,00:01:00:01:aa:bb,4000,1893456000,1,3000,0,1,128,0,0,host6,52:54:00:aa:bb:40,0,\n"
	. "2001:db8:1::,00:01:00:01:aa:bb,4000,1893456000,1,3000,2,1,56,0,0,,,0,\n";
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(family ip mac client_id hostname)} )
		} @{ $KEA->can('parse_leases')->( 'inet6', $kea_csv6, $now ) }
	],
	['inet6 2001:db8::150 52:54:00:aa:bb:40 00:01:00:01:aa:bb host6'],
	'Kea IPv6 leases, a delegated prefix left out'
);

# dnsmasq
is_deeply(
	$DNS->can('parse_range')->('set:lan,192.0.2.100,192.0.2.200,255.255.255.0,12h'),
	{
		family     => 'inet',
		range      => '192.0.2.100-192.0.2.200',
		subnet     => '192.0.2.0/24',
		interface  => undef,
		tag        => 'lan',
		lease_time => 43200
	},
	'range with a tag, netmask, and lease time'
);
is_deeply(
	[
		map { $_->{routers} } @{
			$DNS->can('parse_settings')->(
				{
					'dhcp-range'  => [ 'set:lan,192.0.2.100,192.0.2.200', '198.51.100.10,198.51.100.20' ],
					'dhcp-option' => [
						'option:router,203.0.113.1',             'tag:lan,option:router,192.0.2.1',
						'tag:lan,tag:x,option:router,192.0.2.9', 'tag:!lan,option:router,192.0.2.8'
					]
				},
				'/etc/dnsmasq.conf'
			)->{scopes}
		}
	],
	[ '192.0.2.1', '203.0.113.1' ],
	'an option tagged with the tag a range sets applies to it, others with tags do not'
);
is_deeply(
	[ @{ $DNS->can('parse_range')->('192.0.2.50,static,255.255.255.0') }{qw(range subnet lease_time)} ],
	[ '192.0.2.50', '192.0.2.0/24', undef ],
	'static range'
);
is_deeply(
	[ @{ $DNS->can('parse_range')->('192.0.2.100,192.0.2.200,infinite') }{qw(range subnet lease_time)} ],
	[ '192.0.2.100-192.0.2.200', undef, undef ],
	'no netmask, no subnet, infinite lease'
);
is_deeply(
	[ @{ $DNS->can('parse_range')->('2001:db8::100,2001:db8::1ff,64,1h') }{qw(family range subnet lease_time)} ],
	[ 'inet6', '2001:db8::100-2001:db8::1ff', '2001:db8::/64', 3600 ],
	'IPv6 range with a prefix length'
);
is_deeply(
	[ @{ $DNS->can('parse_range')->('::100,::1ff,constructor:eth0,ra-names') }{qw(range subnet interface)} ],
	[ '::100-::1ff', undef, 'eth0' ],
	'constructor range'
);
is( $DNS->can('parse_range')->('tag:x,ra-only'), undef, 'no address, no scope' );
is_deeply(
	$DNS->can('parse_host')->('52:54:00:AA:BB:50,set:fixed,printer,192.0.2.5,infinite'),
	{ family => 'inet', name => 'printer', mac => '52:54:00:aa:bb:50', client_id => undef, ip => '192.0.2.5' },
	'dhcp-host with a MAC'
);
is_deeply(
	$DNS->can('parse_host')->('id:00:01:00:01:AA:BB,[2001:db8::5],server6'),
	{ family => 'inet6', name => 'server6', mac => undef, client_id => '00:01:00:01:aa:bb', ip => '2001:db8::5' },
	'dhcp-host by client ID, IPv6'
);
is( $DNS->can('parse_host')->('somehost,ignore'), undef, 'dhcp-host with nothing to reserve' );

$put->( '/etc/dnsmasq.conf', <<'EOF_DNSMASQ' );
# DNS too
interface=eth1
domain=lan.example.com
dhcp-option=option:router,192.0.2.1
dhcp-option=tag:voip,option:router,192.0.2.254
dhcp-option=6,192.0.2.53
conf-dir=/etc/dnsmasq.d,*.conf
dhcp-hostsfile=/etc/dnsmasq.hosts
dhcp-leasefile=/var/lib/misc/dnsmasq.leases
EOF_DNSMASQ
$put->( '/etc/dnsmasq.d/lan.conf',     "dhcp-range=192.0.2.100,192.0.2.200,255.255.255.0,12h\n" );
$put->( '/etc/dnsmasq.d/old.conf.bak', "dhcp-range=10.0.0.1,10.0.0.9\n" );
$put->( '/etc/dnsmasq.hosts',          "# hosts\n52:54:00:aa:bb:50,printer,192.0.2.5\n" );
$put->(
	'/var/lib/misc/dnsmasq.leases',
	"1893456000 52:54:00:aa:bb:60 192.0.2.150 desk3 01:52:54:00:aa:bb:60\n"
		. "1700000000 52:54:00:aa:bb:61 192.0.2.151 old *\n"
		. "0 52:54:00:aa:bb:62 192.0.2.152 * *\n"
		. "duid 00:01:00:01:11:22\n"
		. "1893456000 12345 2001:db8::160 host6 00:01:00:01:aa:bb\n"
);
my $settings = $DNS->can('conf_settings')->( '/etc/dnsmasq.conf', 0 );
is_deeply( $settings->{'dhcp-range'}, ['192.0.2.100,192.0.2.200,255.255.255.0,12h'], 'conf-dir, only *.conf' );
is_deeply( $settings->{'dhcp-host'},  ['52:54:00:aa:bb:50,printer,192.0.2.5'],       'hosts file lines as dhcp-host' );

# libvirt
$put->(
	'/var/lib/libvirt/dnsmasq/default.conf',
	"strict-order\ninterface=virbr0\ndhcp-range=192.168.122.2,192.168.122.254,255.255.255.0\n"
		. "dhcp-hostsfile=/var/lib/libvirt/dnsmasq/default.hostsfile\n"
);
$put->( '/var/lib/libvirt/dnsmasq/default.hostsfile', "52:54:00:aa:bb:70,192.168.122.10,vm1\n" );
$put->(
	'/var/lib/libvirt/dnsmasq/virbr0.status',
	JSON->new->encode(
		[
			{
				'ip-address'  => '192.168.122.50',
				'mac-address' => '52:54:00:AA:BB:71',
				hostname      => 'vm2',
				'expiry-time' => 1893456000
			},
			{ 'ip-address' => '192.168.122.51', 'mac-address' => '52:54:00:aa:bb:72', 'expiry-time' => 1700000000 },
		]
	)
);

my $dnsmasq = $DNS->collect( now => $now );
is_deeply(
	[
		map {
			join( ' ',
				map { $_ // '-' }
					@{$_}{qw(subnet interface ranges routers dns_servers domain lease_time name managed_by)} )
		} @{ $dnsmasq->{scopes} }
	],
	[
		'192.0.2.0/24 eth1 192.0.2.100-192.0.2.200 192.0.2.1 192.0.2.53 lan.example.com 43200 - -',
		'192.168.122.0/24 virbr0 192.168.122.2-192.168.122.254 - - - - default libvirt',
	],
	'dnsmasq scopes, the tagged router left out, and a libvirt network'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(name mac ip source)} )
		} @{ $dnsmasq->{reservations} }
	],
	[
		'printer 52:54:00:aa:bb:50 192.0.2.5 /etc/dnsmasq.conf',
		'vm1 52:54:00:aa:bb:70 192.168.122.10 /var/lib/libvirt/dnsmasq/default.conf',
	],
	'dnsmasq reservations'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(family ip mac client_id hostname)} )
		} @{ $dnsmasq->{leases} }
	],
	[
		'inet 192.0.2.150 52:54:00:aa:bb:60 01:52:54:00:aa:bb:60 desk3',
		'inet 192.0.2.152 52:54:00:aa:bb:62 - -',
		'inet6 2001:db8::160 - 00:01:00:01:aa:bb host6',
		'inet 192.168.122.50 52:54:00:aa:bb:71 - vm2',
	],
	'dnsmasq leases, infinite kept, expired left out, IPv6 after the duid line, libvirt status'
);

# all together, with ISC and Kea under the root too
$put->( '/etc/dhcp/dhcpd.conf',         $isc_conf );
$put->( '/var/lib/dhcp/dhcpd.leases',   $isc_leases );
$put->( '/etc/kea/kea-dhcp4.conf',      $kea_text );
$put->( '/var/lib/kea/kea-leases4.csv', $kea_csv );
my $all = System::InvAndConf::Network::Inventory::DHCPServer->collect( now => $now );
is_deeply(
	[ map { $_->{daemon} . ' ' . ( $_->{subnet} // '-' ) } @{ $all->{scopes} } ],
	[
		'dnsmasq 192.0.2.0/24',
		'dnsmasq 192.168.122.0/24',
		'isc-dhcpd 192.0.2.0/24',
		'isc-dhcpd 198.51.100.0/24',
		'kea 192.0.2.0/24',
		'kea 198.51.100.0/24',
	],
	'scopes of all three, sorted'
);
my %scope_of = map { $_->{daemon} . ' ' . $_->{ip} => $_->{scope} } @{ $all->{leases} }, @{ $all->{reservations} };
is_deeply(
	[ @scope_of{ 'isc-dhcpd 192.0.2.100', 'isc-dhcpd 192.0.2.6', 'kea 198.51.100.5', 'dnsmasq 192.168.122.50' } ],
	[ '192.0.2.0/24', '192.0.2.0/24', '198.51.100.0/24', '192.168.122.0/24' ],
	'scope of leases and reservations worked out from their own daemon\'s subnets'
);
is( $scope_of{'dnsmasq 2001:db8::160'}, undef, 'no scope for an address in none' );

done_testing;
