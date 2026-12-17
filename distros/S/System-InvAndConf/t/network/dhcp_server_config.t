#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use English     qw(-no_match_vars);
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use System::InvAndConf::Util;
use System::InvAndConf::Test qw(plan_ok);
use System::InvAndConf::Network::Config::DHCPServer;
use System::InvAndConf::Network::Inventory::DHCPServer::Kea;
use System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq;

my $C     = 'System::InvAndConf::Network::Config::DHCPServer';
my $K     = 'System::InvAndConf::Network::Config::DHCPServer::Kea';
my $D     = 'System::InvAndConf::Network::Config::DHCPServer::Dnsmasq';
my $check = sub { return $C->check_config(@_) };

# checks
my $valid = {
	daemon => 'kea',
	scopes => {
		'192.0.2.0/24' => {
			ranges      => [ '192.0.2.100-192.0.2.200', '192.0.2.10-192.0.2.20' ],
			routers     => ['192.0.2.1'],
			dns_servers => [ '192.0.2.53', '192.0.2.54' ],
			domain      => 'example.com',
			lease_time  => 3600,
		},
		'2001:db8::/64' => { dns_servers => ['2001:db8::53'] },
	},
	reservations => {
		printer => { mac       => '52:54:00:12:34:56',             ip => '192.0.2.5' },
		nas     => { client_id => '00:01:00:01:2a:3b:4c:5d:52:54', ip => '2001:db8::5' },
	},
};
is_deeply( [ $check->($valid) ], [], 'valid' );
my $errors = sub { join( ' | ', $check->( { daemon => 'kea', %{ $_[0] } } ) ) };
like( $errors->( { scopes => { '192.0.2.1/24'  => {} } } ), qr/usual form.*perhaps 192\.0\.2\.0\/24/, 'host bits set' );
like( $errors->( { scopes => { '2001:DB8::/64' => {} } } ), qr/perhaps 2001:db8::\/64/, 'IPv6 not lower cased' );
like( $errors->( { scopes => { '192.0.2.0/31'  => {} } } ), qr/usual form/,             'too small for IPv4' );
like(
	$errors->( { scopes => { '192.0.2.0/24' => {}, '192.0.2.128/25' => {}, '10.0.0.0/8' => {} } } ),
	qr/scopes 192\.0\.2\.0\/24 and 192\.0\.2\.128\/25 overlap/,
	'overlapping scopes'
);
is( $errors->( { scopes => { '54.0.0.0/24' => {}, '2001:db8::/64' => {}, '54.0.1.0/24' => {} } } ),
	'', 'IPv4 and IPv6 sorted apart, so not compared' );
like(
	$errors->( { scopes => { '192.0.2.0/24' => { ranges => ['192.0.2.10-198.51.100.5'] } } } ),
	qr/both in the subnet/,
	'range leaving the subnet'
);
like(
	$errors->( { scopes => { '192.0.2.0/24' => { ranges => ['192.0.2.20-192.0.2.10'] } } } ),
	qr/ends before it starts/,
	'backwards range'
);
like(
	$errors->(
		{ scopes => { '192.0.2.0/24' => { ranges => [ '192.0.2.10-192.0.2.20', '192.0.2.20-192.0.2.30' ] } } }
	),
	qr/ranges 192\.0\.2\.10-192\.0\.2\.20 and 192\.0\.2\.20-192\.0\.2\.30 overlap/,
	'overlapping ranges'
);
like( $errors->( { scopes => { '2001:db8::/64' => { routers => ['2001:db8::1'] } } } ),
	qr/send RAs/, 'no IPv6 routers' );
like(
	$errors->( { scopes => { '192.0.2.0/24' => { dns_servers => ['2001:db8::53'] } } } ),
	qr/not an address of its family/,
	'DNS server of the other family'
);
like( $errors->( { scopes => { '192.0.2.0/24' => { domain => 'bad domain' } } } ), qr/not a domain name/,
	'bad domain' );
like( $errors->( { scopes => { '192.0.2.0/24' => { lease_time => 60 } } } ), qr/seconds from 120/, 'lease too short' );
like(
	$errors->( { scopes => { '192.0.2.0/24' => { lease_time => 7200, max_lease_time => 3600 } } } ),
	qr/max_lease_time is less/,
	'max below the lease time'
);
like(
	$errors->( { scopes => { '192.0.2.0/24' => { interface => 'eth0; rm' } } } ),
	qr/not an interface name/,
	'bad interface'
);
like( $errors->( { scopes => { '192.0.2.0/24' => { nope => 1 } } } ), qr/unknown key "nope"/, 'unknown scope key' );
like(
	$errors->( { reservations => { pc => { mac => '52:54:00:12:34:56', ip => '192.0.2.5' } } } ),
	qr/in none of the scopes/,
	'reservation outside the scopes'
);
like(
	$errors->(
		{
			scopes       => { '192.0.2.0/24' => {} },
			reservations => {
				one => { mac => '52:54:00:12:34:56', ip => '192.0.2.5' },
				two => { mac => '52:54:00:12:34:56', ip => '192.0.2.6' }
			}
		}
	),
	qr/reservations one and two have the same MAC/,
	'a MAC twice'
);
like(
	$errors->(
		{
			scopes       => { '192.0.2.0/24' => {} },
			reservations => { pc => { mac => '52:54:00:12:34:56', client_id => '01:02', ip => '192.0.2.5' } }
		}
	),
	qr/needs one of mac or client_id/,
	'both identifiers'
);
like( $errors->( { reservations => { 'a.b' => {} } } ), qr/single label/, 'name with a dot' );
like(
	join( ' ', $check->( { daemon => 'isc', nope => 1 } ) ),
	qr/unknown key "nope".*daemon is not dnsmasq or kea/,
	'unknown key and daemon'
);

# normalize
is_deeply(
	$C->can('normalize')->(
		{
			daemon => 'kea',
			scopes => {
				'2001:db8::/64' => {
					ranges     => [ '2001:DB8::200-2001:db8::2ff', '2001:db8:0::100-2001:db8::1ff' ],
					lease_time => '600'
				}
			},
			reservations => { pc => { mac => '52:54:00:AB:CD:EF', ip => '2001:db8:0:0::9' } },
		}
	),
	{
		daemon => 'kea',
		scopes => {
			'2001:db8::/64' =>
				{ ranges => [ '2001:db8::100-2001:db8::1ff', '2001:db8::200-2001:db8::2ff' ], lease_time => 600 }
		},
		reservations => { pc => { mac => '52:54:00:ab:cd:ef', ip => '2001:db8::9' } },
	},
	'normalized'
);

# Kea, finding where to put the include
my $ours = '/etc/kea/dangernoodle-subnet4.json';
is(
	$K->can('add_include')->( qq{{ "Dhcp4": { "subnet4": [ ] } }}, 'Dhcp4', 'subnet4', $ours ),
	qq{{ "Dhcp4": { "subnet4": <?include "$ours"?> } }},
	'an empty subnet4 replaced'
);
is(
	$K->can('add_include')->( qq{{\n "Dhcp4": {\n  "valid-lifetime": 600\n }\n}\n}, 'Dhcp4', 'subnet4', $ours ),
	qq{{\n "Dhcp4": {\n    "subnet4": <?include "$ours"?>,\n  "valid-lifetime": 600\n }\n}\n},
	'added at the top of Dhcp4 when missing'
);
my $tricky = <<'END';
{
  // "subnet4": [],
  "Dhcp4": {
    /* "subnet4": [] */
    "shared-networks": [ { "name": "x", "subnet4": [] } ],
    "comment": "\"subnet4\": []",
    "subnet4": [ { "subnet": "192.0.2.0/24" } ]
  }
}
END
my $where = $K->can('locate')->( $tricky, 'Dhcp4', 'subnet4', $ours );
is( $where->{subnets}{items}, 1, 'comments, strings, and shared networks are not the top subnet4' );
is( $K->can('add_include')->( $tricky, 'Dhcp4', 'subnet4', $ours ), undef, 'a subnet4 with subnets is not replaced' );
is( $K->can('add_include')->( qq{{ "Dhcp4": { "subnet4": null } }}, 'Dhcp4', 'subnet4', $ours ),
	undef, 'nor one that is not an array' );
ok(
	$K->can('locate')->( qq{{ "Dhcp4": { "subnet4": <?include "$ours"?> } }}, 'Dhcp4', 'subnet4', $ours )
		->{included},
	'the include found'
);
ok(
	!$K->can('locate')->( qq{{ "Dhcp4": { "subnet4": <?include "/other.json"?> } }}, 'Dhcp4', 'subnet4', $ours )
		->{included},
	'another include is not ours'
);
is( $K->can('subnet_id')->('192.0.2.0/24'), $K->can('subnet_id')->('192.0.2.0/24'), 'ids are stable' );

my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;
no warnings 'redefine';
local *System::InvAndConf::Util::find_in_path = sub { return '/usr/sbin/' . $_[0] };
use warnings 'redefine';
make_path( $root . '/etc/kea', $root . '/etc/dnsmasq.d', $root . '/etc/default', $root . '/run/dnsmasq' );

# Kea, planning
my $kea_main = <<'END';
// the main config
{
  "Dhcp4": {
    "interfaces-config": { "interfaces": [ "eth1", "eth2/198.51.100.1" ] },
    "valid-lifetime": 4000,
    "reservations": [ { "hw-address": "52:54:00:00:00:99", "ip-address": "203.0.113.9" } ],
    "shared-networks": [
      { "name": "office", "subnet4": [ { "id": 5, "subnet": "10.0.0.0/24" } ] }
    ],
    "subnet4": []
  }
}
END
write_file( $root . '/etc/kea/kea-dhcp4.conf', $kea_main );
my $kea_config = {
	daemon => 'kea',
	scopes => {
		'192.0.2.0/24'    => { ranges => ['192.0.2.100-192.0.2.200'], routers => ['192.0.2.1'], interface => 'eth1' },
		'198.51.100.0/24' => { interface => 'eth9' },
		'10.0.0.0/25'     => {},
		'2001:db8::/64'   => {},
	},
	reservations => {
		printer => { mac => '52:54:00:12:34:56', ip => '192.0.2.5' },
		clash   => { mac => '52:54:00:00:00:99', ip => '192.0.2.6' },
		lost    => { mac => '52:54:00:12:34:57', ip => '10.0.0.7' },
	},
};
my $kea_facts = $C->facts( config => $kea_config, os => 'linux', processes => ['kea-dhcp4'] );
$kea_facts->{root} = 1;
my $plan = $C->plan( config => $kea_config, facts => $kea_facts );
plan_ok( $plan, 'the plan is well formed' );
is_deeply(
	[ map { $_->{name} . ' ' . $_->{why} } @{ $plan->{skipped} } ],
	[
		'10.0.0.0/25 overlaps 10.0.0.0/24 of the shared network office in /etc/kea/kea-dhcp4.conf',
		'198.51.100.0/24 is on eth9, which interfaces-config in /etc/kea/kea-dhcp4.conf does not listen on',
		'clash has the same mac as a global reservation in /etc/kea/kea-dhcp4.conf',
		'lost is in the scope 10.0.0.0/25, which was refused',
		'kea-dhcp6.conf is not there in /etc/kea',
	],
	'Kea refusals'
);
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[
		'write /etc/kea/dangernoodle-subnet4.json',
		'edit /etc/kea/kea-dhcp4.conf',
		'check the config via kea-dhcp4 -t',
		'tell kea-dhcp4 to reload its config',
	],
	'Kea steps'
);
is_deeply( $plan->{steps}[2]{command}, [ 'kea-dhcp4', '-t', '/etc/kea/kea-dhcp4.conf' ], 'checked via -t' );
is_deeply( [ map { $_->{group} } @{ $plan->{steps} } ], [qw(kea4 kea4 kea4 kea4)],       'one group' );
write_file( $root . $_->{path}, $_->{content} ) foreach grep { defined( $_->{path} ) } @{ $plan->{steps} };
like(
	read_file( $root . '/etc/kea/kea-dhcp4.conf' ),
	qr{"subnet4": <\?include "/etc/kea/dangernoodle-subnet4\.json"\?>},
	'the include added'
);
my $decoded = System::InvAndConf::Network::Inventory::DHCPServer::Kea::decode_conf(
	System::InvAndConf::Util::read_root('/etc/kea/kea-dhcp4.conf'), 0 );
is_deeply(
	$decoded->{Dhcp4}{subnet4},
	[
		{
			id            => $K->can('subnet_id')->('192.0.2.0/24'),
			subnet        => '192.0.2.0/24',
			interface     => 'eth1',
			pools         => [ { pool => '192.0.2.100 - 192.0.2.200' } ],
			'option-data' => [ { name => 'routers', data => '192.0.2.1' } ],
			reservations  =>
				[ { hostname => 'printer', 'hw-address' => '52:54:00:12:34:56', 'ip-address' => '192.0.2.5' } ],
		}
	],
	'Kea reads the subnets back'
);
my $kea_found = System::InvAndConf::Network::Inventory::DHCPServer::Kea->collect( now => 0 );
is_deeply(
	[ map { $_->{subnet} . ' ' . ( $_->{ranges} // '' ) } @{ $kea_found->{scopes} } ],
	[ '192.0.2.0/24 192.0.2.100-192.0.2.200', '10.0.0.0/24 ' ],
	'and the inventory sees them'
);
$kea_facts         = $C->facts( config => $kea_config, os => 'linux', processes => [] );
$kea_facts->{root} = 1;
$plan              = $C->plan( config => $kea_config, facts => $kea_facts );
is_deeply( $plan->{steps}, [], 'nothing to do once written' );
$plan = $C->plan( config => { daemon => 'kea' }, facts => $kea_facts );
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[ 'edit /etc/kea/dangernoodle-subnet4.json', 'check the config via kea-dhcp4 -t' ],
	'no scopes empties the file, and a Kea not running is not reloaded'
);
is(
	$plan->{steps}[0]{content},
	"// Managed by DangerNoodle, changes here are overwritten.\n[]\n",
	'to an empty array'
);
is_deeply( [ map { $_->{why} } grep { !$_->{fail} } @{ $plan->{skipped} } ],
	['is not running, the config takes effect when it starts'], 'said' );

write_file( $root . '/etc/kea/kea-dhcp4.conf', qq{{ "Dhcp4": { "subnet4": [ { "subnet": "192.0.2.0/24" } ] } }} );
$plan = $C->plan( config => $kea_config, facts => $C->facts( config => $kea_config, processes => [] ), dry_run => 1 );
like( $plan->{skipped}[0]{why}, qr/lists subnets in subnet4/, 'a main config with subnets refused' );
write_file( $root . '/etc/kea/kea-dhcp4.conf', qq{{ "Dhcp4": { "config-control": {}, "subnet4": [] } }} );
$plan = $C->plan( config => $kea_config, facts => $C->facts( config => $kea_config, processes => [] ), dry_run => 1 );
like( $plan->{skipped}[0]{why}, qr/config-control/, 'a config backend refused' );

# dnsmasq, planning
write_file( $root . '/etc/dnsmasq.conf',
	"domain-needed\ndhcp-range=10.1.0.10,10.1.0.50,255.255.255.0\ndhcp-host=52:54:00:00:00:77,10.1.0.7\n" );
write_file( $root . '/etc/default/dnsmasq',             "ENABLED=1\nCONFIG_DIR=/etc/dnsmasq.d,.dpkg-dist,.dpkg-old\n" );
write_file( $root . '/etc/dnsmasq.d/lan.conf',          "dhcp-range=172.16.0.10,172.16.0.50,255.255.255.0,12h\n" );
write_file( $root . '/etc/dnsmasq.d/old.conf.dpkg-old', "dhcp-range=203.0.113.10,203.0.113.50,255.255.255.0\n" );
write_file( $root . '/run/dnsmasq/dnsmasq.pid',         $PROCESS_ID . "\n" );
my $dnsmasq_config = {
	daemon => 'dnsmasq',
	scopes => {
		'192.0.2.0/24' => {
			ranges      => [ '192.0.2.100-192.0.2.200', '192.0.2.10-192.0.2.20' ],
			routers     => ['192.0.2.1'],
			dns_servers => ['192.0.2.53'],
			domain      => 'example.com',
			lease_time  => 3600,
		},
		'2001:db8::/64'   => { dns_servers => ['2001:db8::53'], domain => 'example.com' },
		'172.16.0.0/24'   => {},
		'203.0.113.0/24'  => {},
		'198.51.100.0/24' => { interface      => 'eth1' },
		'10.9.0.0/24'     => { max_lease_time => 7200 },
	},
	reservations => {
		printer => { mac       => '52:54:00:12:34:56',                ip => '192.0.2.5' },
		nas     => { client_id => '00:01:00:01:2A:3B:4C:5D:52:54:00', ip => '2001:db8::5' },
		clash   => { mac       => '52:54:00:00:00:77',                ip => '192.0.2.7' },
	},
};
my $dnsmasq_facts = $C->facts( config => $dnsmasq_config, os => 'linux', processes => [] );
$dnsmasq_facts->{root} = 1;
is( $dnsmasq_facts->{dnsmasq}{pid}, $PROCESS_ID, 'the pid of a running dnsmasq' );
$plan = $C->plan( config => $dnsmasq_config, facts => $dnsmasq_facts );
is_deeply(
	[ map { $_->{name} . ' ' . $_->{why} } @{ $plan->{skipped} } ],
	[
		'10.9.0.0/24 gives a max_lease_time, which dnsmasq does not have',
		'172.16.0.0/24 overlaps the dhcp-range 172.16.0.10-172.16.0.50 elsewhere in dnsmasq\'s config',
		'198.51.100.0/24 gives an interface, but dnsmasq picks a scope by the subnet of the interface a request comes in on',
		'clash has the same mac as a dhcp-host elsewhere in dnsmasq\'s config',
	],
	'dnsmasq refusals, Debian\'s CONFIG_DIR read and its exclusions honoured'
);
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[
		'write /etc/dnsmasq-dangernoodle.conf',
		'write /etc/dnsmasq-dangernoodle.hosts',
		'edit /etc/dnsmasq.conf',
		'check the config via dnsmasq --test',
		'restart dnsmasq',
	],
	'dnsmasq steps'
);
is_deeply( $plan->{steps}[4]{command}, [ 'systemctl', 'restart', 'dnsmasq' ], 'restarted via systemd' );
ok( $plan->{steps}[4]{check} && $plan->{steps}[4]{rerun}, 'a failed restart puts the files back and restarts again' );
my %content = map { $_->{path} => $_->{content} } grep { defined( $_->{path} ) } @{ $plan->{steps} };
is(
	$content{'/etc/dnsmasq-dangernoodle.conf'},
	"# Managed by DangerNoodle, changes here are overwritten.\n"
		. "dhcp-range=set:dn_192_0_2_0_24,192.0.2.10,192.0.2.20,255.255.255.0,3600\n"
		. "dhcp-range=set:dn_192_0_2_0_24,192.0.2.100,192.0.2.200,255.255.255.0,3600\n"
		. "dhcp-option=tag:dn_192_0_2_0_24,option:router,192.0.2.1\n"
		. "dhcp-option=tag:dn_192_0_2_0_24,option:dns-server,192.0.2.53\n"
		. "dhcp-option=tag:dn_192_0_2_0_24,option:domain-name,example.com\n"
		. "dhcp-range=set:dn_2001_db8___64,2001:db8::,static,64\n"
		. "dhcp-option=tag:dn_2001_db8___64,option6:dns-server,[2001:db8::53]\n"
		. "dhcp-option=tag:dn_2001_db8___64,option6:domain-search,example.com\n"
		. "dhcp-range=set:dn_203_0_113_0_24,203.0.113.0,static,255.255.255.0\n"
		. "dhcp-hostsfile=/etc/dnsmasq-dangernoodle.hosts\n",
	'the ranges and options'
);
is(
	$content{'/etc/dnsmasq-dangernoodle.hosts'},
	"# Managed by DangerNoodle, changes here are overwritten.\n"
		. "id:00:01:00:01:2a:3b:4c:5d:52:54:00,[2001:db8::5],nas\n"
		. "52:54:00:12:34:56,192.0.2.5,printer\n",
	'the reservations'
);
like( $content{'/etc/dnsmasq.conf'}, qr/\nconf-file=\/etc\/dnsmasq-dangernoodle\.conf\n\z/, 'the include added' );
write_file( $root . $_, $content{$_} ) foreach keys(%content);

my $dnsmasq_found = System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq->collect( now => 0 );
is_deeply(
	[ sort( map { $_->{ranges} } @{ $dnsmasq_found->{scopes} } ) ],
	[
		'10.1.0.10-10.1.0.50', '172.16.0.10-172.16.0.50', '192.0.2.10-192.0.2.20', '192.0.2.100-192.0.2.200',
		'2001:db8::',          '203.0.113.0'
	],
	'the inventory sees them, and Debian\'s CONFIG_DIR'
);
is_deeply(
	[
		map  { $_->{routers} . ' ' . $_->{domain} }
		grep { ( $_->{subnet} // '' ) eq '192.0.2.0/24' } @{ $dnsmasq_found->{scopes} }
	],
	[ '192.0.2.1 example.com', '192.0.2.1 example.com' ],
	'with the options tagged for its ranges'
);
is_deeply(
	[ sort( map { $_->{name} // $_->{mac} } @{ $dnsmasq_found->{reservations} } ) ],
	[ '52:54:00:00:00:77', 'nas', 'printer' ],
	'and the reservations'
);

$dnsmasq_facts = $C->facts( config => $dnsmasq_config, os => 'linux', processes => [] );
$dnsmasq_facts->{root} = 1;
is_deeply( $C->plan( config => $dnsmasq_config, facts => $dnsmasq_facts )->{steps}, [], 'nothing to do once written' );
is_deeply(
	$dnsmasq_facts->{dnsmasq}{others}{hosts},
	['52:54:00:00:00:77,10.1.0.7'],
	'what is ours is not counted as others'
);
$dnsmasq_config->{reservations}{printer}{ip} = '192.0.2.8';
$plan = $C->plan( config => $dnsmasq_config, facts => $dnsmasq_facts );
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[
		'edit /etc/dnsmasq-dangernoodle.hosts',
		'check the config via dnsmasq --test',
		'tell dnsmasq to read the reservations again'
	],
	'only the reservations changed, so no restart'
);
is_deeply( $plan->{steps}[2]{command}, [ 'kill', '-HUP', $PROCESS_ID ], 'a SIGHUP instead' );
unlink( $root . '/run/dnsmasq/dnsmasq.pid' );
$dnsmasq_facts = $C->facts( config => $dnsmasq_config, os => 'linux', processes => [] );
$plan          = $C->plan( config => $dnsmasq_config, facts => $dnsmasq_facts, dry_run => 1 );
is( $plan->{not_run}[-1]{name}, 'check', 'not running, so neither' );

# applying, the files put back when the check fails
my $failing
	= $C->plan( config => { %{$dnsmasq_config}, reservations => {} }, facts => { %{$dnsmasq_facts}, root => 1 } );
$_->{command} = [ 'sh', '-c', 'exit 1' ] foreach grep { ( $_->{name} // '' ) eq 'check' } @{ $failing->{steps} };
my $before = read_file( $root . '/etc/dnsmasq-dangernoodle.hosts' );
my $result = $C->apply($failing);
is( $result->{ok},                                          0,       'a failed check fails it' );
is( read_file( $root . '/etc/dnsmasq-dangernoodle.hosts' ), $before, 'and puts the reservations back' );

ok( !eval { $C->plan( config => { daemon => 'kea', nope => 1 }, facts => $kea_facts ); 1 }, 'invalid dies' );
ok( !eval { $C->plan( config => { daemon => 'kea' }, facts => { %{$kea_facts}, root => 0 } ); 1 }, 'needs root' );

done_testing();
