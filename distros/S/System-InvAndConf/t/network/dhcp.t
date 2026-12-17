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
use System::InvAndConf::Network::DHCP;
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Ifconfig;
use System::InvAndConf::Network::Inventory::Links::backends::Linux;
use System::InvAndConf::Network::Inventory::Links::backends::FreeBSD;

my $D = 'System::InvAndConf::Network::DHCP';

my $dhclient = <<'EOF_LEASES';
lease {
  interface "eth0";
  fixed-address 192.0.2.20;
  option subnet-mask 255.255.255.0;
  option dhcp-server-identifier 192.0.2.1;
  renew 2 2026/11/03 10:00:00;
}
lease {
  interface "eth0";
  fixed-address 192.0.2.21;
  option dhcp-server-identifier 192.0.2.2;
}
lease {
  interface "eth0";
  option dhcp-server-identifier 192.0.2.3;
}
EOF_LEASES
is_deeply(
	$D->can('parse_dhclient_leases')->($dhclient),
	[
		{ interface => 'eth0', address => '192.0.2.20', server => '192.0.2.1' },
		{ interface => 'eth0', address => '192.0.2.21', server => '192.0.2.2' },
	],
	'dhclient leases, in order, one without an address left out'
);
is_deeply( $D->can('parse_dhclient_leases')->(undef), [], 'no file, no leases' );
is_deeply(
	$D->can('parse_networkd_lease')
		->("# comment\nADDRESS=192.0.2.30\nNETMASK=255.255.255.0\nSERVER_ADDRESS=192.0.2.1\n"),
	{ address => '192.0.2.30', server => '192.0.2.1' },
	'networkd lease'
);
is( $D->can('parse_networkd_lease')->("SERVER_ADDRESS=192.0.2.1\n"), undef, 'networkd lease without an address' );

# what is mocked, ip and ifconfig
my %commands;
no warnings 'redefine';
local *System::InvAndConf::Util::run_command = sub { return $commands{ $_[0] } };
use warnings 'redefine';

my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;
my $put = sub {
	my ( $path, $content, $mtime ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
	utime( $mtime, $mtime, $root . $path ) if defined($mtime);
};

# the newest file wins
$put->( '/var/lib/dhcp/dhclient.eth0.leases', $dhclient,                                        1000 );
$put->( '/run/systemd/netif/leases/2',        "ADDRESS=192.0.2.20\nSERVER_ADDRESS=192.0.2.9\n", 2000 );
is_deeply(
	$D->can('servers')
		->( map { $root . $_ } '/run/systemd/netif/leases/2', '/var/lib/dhcp/dhclient.eth0.leases', '/nope' ),
	{ '192.0.2.20' => '192.0.2.9', '192.0.2.21' => '192.0.2.2' },
	'servers, the newer file winning, a missing one skipped'
);

# Linux, origin from the flags
my $ip_json = JSON->new->encode(
	[
		{
			ifname    => 'eth0',
			addr_info => [
				{
					family    => 'inet',
					local     => '192.0.2.20',
					prefixlen => 24,
					scope     => 'global',
					dynamic   => JSON::true
				},
				{ family => 'inet', local => '192.0.2.99', prefixlen => 24, scope => 'global' },
				{
					family    => 'inet6',
					local     => '2001:db8::20',
					prefixlen => 64,
					scope     => 'global',
					protocol  => 'kernel_ra'
				},
				{
					family     => 'inet6',
					local      => '2001:db8::21',
					prefixlen  => 64,
					scope      => 'global',
					mngtmpaddr => JSON::true
				},
				{
					family    => 'inet6',
					local     => '2001:db8::22',
					prefixlen => 128,
					scope     => 'global',
					dynamic   => JSON::true
				},
				{
					family    => 'inet6',
					local     => '2001:db8::23',
					prefixlen => 64,
					scope     => 'global',
					dynamic   => JSON::true
				},
				{ family => 'inet6', local => '2001:db8::24', prefixlen => 64, scope => 'global' },
			],
		},
	]
);
my $origin_of = sub {
	return [ map { $_->{address} . ' ' . $_->{origin} . ' ' . ( $_->{dhcp_server} // '-' ) } @{ $_[0] } ];
};
is_deeply(
	$origin_of->( System::InvAndConf::Network::Inventory::Links::backends::Linux::parse_ip_json($ip_json) ),
	[
		'192.0.2.20 dhcp -',
		'192.0.2.99 static -',
		'2001:db8::20 slaac -',
		'2001:db8::21 slaac -',
		'2001:db8::22 dhcpv6 -',
		'2001:db8::23 slaac -',
		'2001:db8::24 static -',
	],
	'Linux origins'
);
{
	no warnings 'redefine';
	local *System::InvAndConf::Network::Inventory::Links::backends::Linux::interfaces    = sub { return [] };
	local *System::InvAndConf::Network::Inventory::Links::backends::Linux::routes        = sub { return [] };
	local *System::InvAndConf::Network::Inventory::Links::backends::Linux::link_settings = sub { return [] };
	local *System::InvAndConf::Network::Inventory::Links::backends::Linux::optics        = sub { return [] };
	local $commands{ip}                                                                  = $ip_json;
	is_deeply(
		[
			@{
				$origin_of->(
					System::InvAndConf::Network::Inventory::Links::backends::Linux->collect->{addresses}
				)
			}[ 0, 1 ]
		],
		[ '192.0.2.20 dhcp 192.0.2.9', '192.0.2.99 static -' ],
		'Linux collect, the server only for a DHCP address'
	);
}

# FreeBSD, IPv6 from the flags, IPv4 from the lease of a running dhclient
my $ifconfig = <<'EOF_IF';
em0: flags=1008843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	inet 192.0.2.40 netmask 0xffffff00 broadcast 192.0.2.255
	inet6 2001:db8::40 prefixlen 64 autoconf pltime 604800 vltime 2592000
	inet6 2001:db8::41 prefixlen 128 pltime 3600 vltime 7200
	inet6 2001:db8::42 prefixlen 64
em1: flags=1008843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST,LOWER_UP> metric 0 mtu 1500
	inet 198.51.100.5 netmask 0xffffff00 broadcast 198.51.100.255
EOF_IF
my $addresses = System::InvAndConf::Network::Ifconfig::parse_addresses($ifconfig);
is_deeply(
	$origin_of->($addresses),
	[
		'192.0.2.40 static -',
		'2001:db8::40 slaac -',
		'2001:db8::41 dhcpv6 -',
		'2001:db8::42 static -',
		'198.51.100.5 static -'
	],
	'ifconfig origins'
);
$put->(
	'/var/db/dhclient.leases.em0',
	"lease {\n  fixed-address 192.0.2.39;\n}\nlease {\n  fixed-address 192.0.2.40;\n"
		. "  option dhcp-server-identifier 192.0.2.1;\n}\n"
);
$put->( '/var/db/dhclient.leases.em1', "lease {\n  fixed-address 198.51.100.5;\n}\n" );
is_deeply(
	$origin_of->( System::InvAndConf::Network::Inventory::Links::backends::FreeBSD::add_dhcp($addresses) ),
	[
		'192.0.2.40 static -',
		'2001:db8::40 slaac -',
		'2001:db8::41 dhcpv6 -',
		'2001:db8::42 static -',
		'198.51.100.5 static -'
	],
	'FreeBSD, no dhclient running, a stale lease is not trusted'
);
$put->( '/var/run/dhclient/dhclient.em0.pid', $PID . "\n" );
$put->( '/var/run/dhclient.em1.pid',          $PID . "\n" );
is_deeply(
	[
		@{ $origin_of->( System::InvAndConf::Network::Inventory::Links::backends::FreeBSD::add_dhcp($addresses) ) }
			[ 0, 4 ]
	],
	[ '192.0.2.40 dhcp 192.0.2.1', '198.51.100.5 dhcp -' ],
	'FreeBSD, running dhclients, the last lease, the old pid file place too'
);

done_testing;
