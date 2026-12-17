#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path  qw(make_path remove_tree);
use JSON        ();
use File::Slurp qw(read_file write_file);
use File::Temp  qw(tempdir);
use System::InvAndConf::Network::Config;
use System::InvAndConf::Test qw(plan_ok);
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Config::rcconf;
use System::InvAndConf::Network::Config::netplan;

my $M     = 'System::InvAndConf::Network::Config';
my $check = sub { return $M->check_config(@_) };

# the config
is_deeply( [ $check->( { interfaces => { eth2 => { dhcp => 1, mtu => 9000 } } } ) ], [], 'a plain config' );
is_deeply( [ $check->( [] ) ], ['it is not a hash'],                                     'not a hash' );
my %bad = (
	'unknown key "nope"'                  => { nope       => 1 },
	'kind of x is not bond, bridge'       => { interfaces => { x     => { kind => 'tunnel' } } },
	'interface name "a b" is not valid'   => { interfaces => { 'a b' => {} } },
	'state of x is not present or absent' => { interfaces => { x     => { state     => 'gone' } } },
	'address "nope" of x'                 => { interfaces => { x     => { addresses => ['nope'] } } },
	'address "192.0.2.1" of x'            => { interfaces => { x     => { addresses => ['192.0.2.1'] } } },
	'x has dhcp and an IPv4 address'      => { interfaces => { x => { dhcp => 1, addresses => ['192.0.2.1/24'] } } },
	'gateway "2001:db8::1" of x is not an IPv4' => { interfaces => { x     => { gateway => '2001:db8::1' } } },
	'mtu of x is not 68 to 65535'              => { interfaces => { x     => { mtu     => 10 } } },
	'bond0 needs members'                      => { interfaces => { bond0 => { kind    => 'bond' } } },
	'bond0 can not be its own member' => { interfaces => { bond0 => { kind => 'bond', members => ['bond0'] } } },
	'members of x is only for a bond or bridge' => { interfaces => { x => { members => ['eth0'] } } },
	'mode "fast" of bond0 is not'               =>
		{ interfaces => { bond0 => { kind => 'bond', members => ['eth0'], mode => 'fast' } } },
	'mode of x is only for a bond'   => { interfaces => { x => { mode => 'lacp' } } },
	'v needs a parent interface'     => { interfaces => { v => { kind => 'vlan', vlan_id => 5 } } },
	'v needs a vlan_id of 1 to 4094' =>
		{ interfaces => { v => { kind => 'vlan', parent => 'eth0', vlan_id => 5000 } } },
	'vlan_id of x is only for a vlan'               => { interfaces => { x => { vlan_id => 5 } } },
	'stp of x is only for a bridge'                 => { interfaces => { x => { stp     => 1 } } },
	'members of bond0 is not an array of interfaces' =>
		{ interfaces => { bond0 => { kind => 'bond', state => 'absent', members => 'eth0' } } },
	'dhcp of x is not true or false'  => { interfaces => { x => { dhcp => 'sometimes' } } },
	'stp of br0 is not true or false' =>
		{ interfaces => { br0 => { kind => 'bridge', members => ['eth0'], stp => 'maybe' } } },
	'arp of x is not true or false'       => { interfaces => { x => { arp => 'maybe' } } },
	'routes is not an array'               => { routes     => {} },
	'route 1 needs a destination as CIDR' => { routes     => [ { destination => 'default', gateway => '192.0.2.1' } ] },
	'route 1 needs a gateway of the same family' =>
		{ routes => [ { destination => '10.0.0.0/8', gateway => '2001:db8::1' } ] },
	'metric of route 1 is not a number' =>
		{ routes => [ { destination => '10.0.0.0/8', gateway => '10.0.0.1', metric => 'low' } ] },
);
foreach my $why ( sort( keys(%bad) ) ) {
	like( join( "\n", $check->( $bad{$why} ) ), qr/\Q$why\E/, $why );
}
is_deeply( [ $check->( { interfaces => { bond0 => { kind => 'bond', state => 'absent' } } } ) ],
	[], 'an absent bond without members' );
is_deeply( [ $check->( { interfaces => { x => { dhcp => 'no', addresses => ['192.0.2.1/24'] } } } ) ],
	[], 'dhcp no with an IPv4 address' );
{
	my $switches = System::InvAndConf::Network::Config::normalize_config(
		{
			interfaces =>
				{ x => { dhcp => 'false' }, br0 => { kind => 'bridge', members => ['eth0'], stp => 'no' } }
		}
	);
	is_deeply(
		[ $switches->{interfaces}{x}{dhcp}, $switches->{interfaces}{br0}{stp} ],
		[ 0,                                0 ],
		'dhcp and stp false as strings are off'
	);
}

my $normalized = System::InvAndConf::Network::Config::normalize_config(
	{
		interfaces => {
			lagg0 => {
				kind      => 'bond',
				mode      => 'lacp',
				members   => [ 'igb1',            'igb0' ],
				addresses => [ '2001:DB8::10/64', '192.0.2.10/24' ]
			},
			eth2 => { dhcp => 1 },
		},
		routes => [ { destination => '203.0.113.0/24', gateway => '192.0.2.254' } ],
	}
);
is_deeply(
	$normalized->{interfaces}{lagg0},
	{
		kind        => 'bond',
		state       => 'present',
		addresses   => [ '192.0.2.10/24', '2001:db8::10/64' ],
		dhcp        => 0,
		gateway     => undef,
		gateway6    => undef,
		mtu         => undef,
		members     => [ 'igb0', 'igb1' ],
		mode        => '802.3ad',
		parent      => undef,
		vlan_id     => undef,
		stp         => 0,
		description => undef,
		arp         => undef,
		link        => {},
	},
	'normalized, lagg naming turned to the bond mode, sorted'
);
is( $normalized->{interfaces}{eth2}{kind}, 'physical', 'physical by default' );
is( System::InvAndConf::Network::Config::route_interface( $normalized, $normalized->{routes}[0] ),
	'lagg0', 'route interface by its gateway' );
is( System::InvAndConf::Network::Config::bond_mode('failover'),     'active-backup', 'lagg name to bond mode' );
is( System::InvAndConf::Network::IP::cidr_family('2001:db8::/129'), undef,           'prefix too long' );
is( System::InvAndConf::Network::IP::in_subnet( '192.0.2.254', '192.0.2.10/24' ), 1, 'in network' );
is( System::InvAndConf::Network::IP::in_subnet( '192.0.3.1', '192.0.2.10/24' ),   0, 'not in network' );

my $ordered = System::InvAndConf::Network::Config::normalize_config(
	{
		interfaces => {
			'bond0.100' => { kind => 'vlan',   parent  => 'bond0', vlan_id => 100 },
			bond0       => { kind => 'bond',   members => [ 'eth0', 'eth1' ] },
			br0         => { kind => 'bridge', members => ['bond0.100'] },
			eth1        => { mtu  => 9000 },
			'bond1.5'   => { kind => 'vlan', parent => 'bond1',  vlan_id => 5, state => 'absent' },
			bond1       => { kind => 'bond', state  => 'absent', members => [] },
		}
	}
);
is_deeply(
	[ System::InvAndConf::Network::Config::ordered_interfaces($ordered) ],
	[ 'eth1', 'bond0', 'bond0.100', 'br0', 'bond1.5', 'bond1' ],
	'members first, then what sits on them, absent ones last and reversed'
);

# a vlans_ list with a name in it, as rc.conf allows, sorted without
# warning, the IDs in order, then the names
{
	my $vlan_root = tempdir( CLEANUP => 1 );
	make_path("$vlan_root/etc");
	write_file( "$vlan_root/etc/rc.conf",
		qq{vlans_igb0="vlan0 200"\ncreate_args_vlan0="vlan 102"\nifconfig_igb0_200="inet 10.1.1.1/24"\n} );
	local $System::InvAndConf::Util::ROOT = $vlan_root;
	my @warnings;
	local $SIG{__WARN__} = sub { push( @warnings, @_ ) };
	my $plan = $M->plan(
		config => { interfaces => { 'igb0.100' => { kind => 'vlan', parent => 'igb0', vlan_id => 100 } } },
		facts  => {
			os      => 'freebsd',
			root    => 1,
			backend => 'rcconf',
			network => { interfaces => [ { name => 'igb0' } ], addresses => [], routes => [] },
		}
	);
	my ($edit) = grep { $_->{name} eq 'edit' } @{ $plan->{steps} };
	is(
		System::InvAndConf::Network::Config::rcconf::parse_rc_conf( $edit->{content} )->{vlans_igb0},
		'100 200 vlan0',
		'vlans_ IDs in order, then names'
	);
	is_deeply( \@warnings, [], 'without warnings' );
}

# a FreeBSD host through rc.conf
my $root = tempdir( CLEANUP => 1 );
make_path("$root/etc");
my $rc_conf
	= qq{hostname="nas"\nifconfig_igb3="inet 10.0.0.5/24"\nvlans_lagg0="200"\nifconfig_lagg0_200="inet 10.1.1.1/24"\nstatic_routes="corp"\nroute_corp="-net 10.0.0.0/8 10.0.0.1"\n};
write_file( "$root/etc/rc.conf", $rc_conf );
my $freebsd_facts = {
	os      => 'freebsd',
	root    => 1,
	backend => 'rcconf',
	network =>
		{ interfaces => [ map { { name => $_ } } qw(igb0 igb1 igb2 igb3 lagg0.200) ], addresses => [], routes => [] },
	management_interface => 'igb3',
};
my $freebsd_config = {
	interfaces => {
		lagg0 => {
			kind      => 'bond',
			mode      => 'lacp',
			members   => [ 'igb0', 'igb1' ],
			addresses => [ '192.0.2.10/24', '2001:db8::10/64', '192.0.2.11/24' ],
			gateway   => '192.0.2.1',
			mtu       => 9000
		},
		'lagg0.100' => { kind => 'vlan',   parent  => 'lagg0',  vlan_id => 100, addresses => ['198.51.100.10/24'] },
		'lagg0.200' => { kind => 'vlan',   parent  => 'lagg0',  vlan_id => 200, state     => 'absent' },
		bridge0     => { kind => 'bridge', members => ['igb2'], stp     => 1 },
		igb3        => { dhcp => 1 },
	},
	routes => [ { destination => '203.0.113.0/24', gateway => '192.0.2.254' } ],
};
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $plan = $M->plan( config => $freebsd_config, facts => $freebsd_facts );
	plan_ok( $plan, 'the plan is well formed' );
	is_deeply( $plan->{skipped}, [], 'nothing skipped' );
	my ($edit) = grep { $_->{name} eq 'edit' } @{ $plan->{steps} };
	is( $edit->{path},     '/etc/rc.conf', 'rc.conf edited' );
	is( $edit->{original}, $rc_conf,       'from what it was' );
	my $vars = System::InvAndConf::Network::Config::rcconf::parse_rc_conf( $edit->{content} );
	is_deeply(
		$vars,
		{
			hostname              => 'nas',
			cloned_interfaces     => 'bridge0 lagg0',
			ifconfig_igb0         => 'up',
			ifconfig_igb1         => 'up',
			ifconfig_igb2         => 'up',
			ifconfig_igb3         => 'DHCP',
			ifconfig_lagg0        => 'laggproto lacp laggport igb0 laggport igb1 inet 192.0.2.10/24 mtu 9000',
			ifconfig_lagg0_alias0 => 'inet 192.0.2.11/24',
			ifconfig_lagg0_ipv6   => 'inet6 2001:db8::10/64',
			vlans_lagg0           => '100',
			ifconfig_lagg0_100    => 'inet 198.51.100.10/24',
			ifconfig_bridge0      => 'addm igb2 stp igb2 up',
			defaultrouter         => '192.0.2.1',
			static_routes         => 'corp dn_0',
			route_corp            => '-net 10.0.0.0/8 10.0.0.1',
			route_dn_0            => '-net 203.0.113.0/24 192.0.2.254',
		},
		'rc.conf vars, the old vlan gone, the other route kept'
	);
	like( $edit->{content}, qr/\Ahostname="nas"\n/, 'other lines kept in place' );
	is_deeply(
		[ map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} } ],
		[
			'ifconfig lagg0.200 destroy',
			'service netif cloneup',
			'service netif restart igb0',
			'service netif restart igb1',
			'service netif restart igb2',
			'service netif restart igb3',
			'service netif restart lagg0',
			'service netif restart bridge0',
			'service netif restart lagg0.100',
			'route add -net 203.0.113.0/24 192.0.2.254',
			'route add default 192.0.2.1',
		],
		'the old vlan destroyed, clones made, members then what is on them restarted, then the new route and gateway'
	);
	is( $plan->{steps}[0]{name}, 'edit', 'the file first' );
	is_deeply( $plan->{touches}, [qw(bridge0 igb0 igb1 igb2 igb3 lagg0 lagg0.100 lagg0.200)], 'touches' );
	is( $plan->{touches_management}, 1, 'the management interface is among them' );
	is_deeply( $plan->{rollback_paths}, ['/etc/rc.conf'], 'rollback path' );
	is( scalar( @{ $plan->{reapply} } ), 10, 'reapply commands' );
	is_deeply(
		$plan->{reapply}[-1],
		[ 'route', 'delete', '-net', '203.0.113.0/24', '192.0.2.254' ],
		'a rollback takes the new route out again'
	);
	my $with_default = $M->plan(
		config => $freebsd_config,
		facts  => {
			%{$freebsd_facts},
			network => {
				%{ $freebsd_facts->{network} },
				routes => [ { kind => 'default', family => 'inet', interface => 'igb3' } ]
			}
		}
	);
	is_deeply(
		$with_default->{steps}[-1]{command},
		[ 'route', 'change', 'default', '192.0.2.1' ],
		'a default route there is changed, never flushed'
	);
	is( $plan->{steps}[1]{env}{LC_ALL}, 'C', 'env on commands' );

	# with that written, nothing more to do
	write_file( "$root/etc/rc.conf", $edit->{content} );
	my $again = $M->plan(
		config => $freebsd_config,
		facts  => {
			%{$freebsd_facts},
			network => { interfaces => [ map { { name => $_ } } qw(igb0 igb1 igb2 igb3 lagg0 lagg0.100 bridge0) ] }
		}
	);
	is_deeply( $again->{steps}, [], 'already so, no steps' );
	is( $again->{skipped}[0]{why},    'already so', 'said so' );
	is( $again->{touches_management}, 0,            'nothing touched' );

	# a dry run, and what is refused on FreeBSD
	my $dry = $M->plan(
		config =>
			{ interfaces => { igb3 => { addresses => ['10.0.0.6/24'] } }, routes => $freebsd_config->{routes} },
		facts   => { %{$freebsd_facts}, root => 0 },
		dry_run => 1
	);
	is( scalar( @{ $dry->{steps} } ),   0, 'dry run runs nothing' );
	is( scalar( @{ $dry->{not_run} } ), 2, 'but lists the file and the restart' );
	like(
		System::InvAndConf::Steps::describe_step( $dry->{not_run}[0] ),
		qr/^-ifconfig_igb3="DHCP"\n\+ifconfig_igb3="inet 10.0.0.6\/24"/m,
		'describe an edit'
	);
	ok(
		!eval {
			$M->plan(
				config => { interfaces              => { igb3 => { dhcp => 1 } } },
				facts  => { %{$freebsd_facts}, root => 0 }
			);
			1;
		},
		'not a dry run needs root'
	);
	my $refused = $M->plan(
		config => {
			interfaces => {
				bond0     => { kind => 'bond',   members => ['igb0'], mode    => 'balance-tlb' },
				lagg1     => { kind => 'bond',   members => ['igb1'], mode    => 'balance-alb' },
				'vlan100' => { kind => 'vlan',   parent  => 'igb2',   vlan_id => 100 },
				br0       => { kind => 'bridge', members => ['igb3'] },
			}
		},
		facts => $freebsd_facts
	);
	is_deeply(
		[ map { $_->{name} . ': ' . $_->{why} } sort { $a->{name} cmp $b->{name} } @{ $refused->{skipped} } ],
		[
			'bond0: a bond must be named laggN on FreeBSD',
			'br0: a bridge must be named bridgeN on FreeBSD',
			'lagg1: lagg has no equal of the balance-alb mode',
			'vlan100: a vlan must be named PARENT.ID on FreeBSD, igb2.100',
		],
		'FreeBSD naming and modes refused'
	);
	ok( ( grep { $_->{fail} } @{ $refused->{skipped} } ), 'and they fail the plan' );
}
# rc.conf words, hand written forms left alone and the rest carried through
{
	my $parse = \&System::InvAndConf::Network::Config::rcconf::parse_ifconfig_words;
	is_deeply(
		$parse->(
			'inet 192.168.15.2 netmask 255.255.252.0 mtu 9000 -tso description "uplink to core" media 1000baseT mediaopt full-duplex -arp foo bar'
		),
		{
			dhcp        => 0,
			addresses   => ['192.168.15.2/22'],
			mtu         => 9000,
			description => 'uplink to core',
			arp         => 0,
			media       => '1000baseT',
			mediaopt    => 'full-duplex',
			flags       => { tso => 'off' },
			managed     => [],
			extras      => [ 'foo', 'bar' ],
		},
		'a hand written var parsed'
	);
	is_deeply( $parse->('inet 192.168.15.4 netmask 0xffffffff')->{addresses}, ['192.168.15.4/32'], 'hex netmask' );
	is_deeply( $parse->('inet6 2001:db8::10 prefixlen 64')->{addresses},      ['2001:db8::10/64'], 'prefixlen' );
	is_deeply(
		$parse->('laggproto lacp laggport igb0 laggport igb1 inet 192.0.2.10/24')->{managed},
		[qw(laggproto lacp laggport igb0 laggport igb1)],
		'lagg words managed'
	);
	is( $parse->('DHCP')->{dhcp},                                                     1,  'dhcp' );
	is( System::InvAndConf::Network::Config::rcconf::netmask_prefix('255.255.255.0'), 24, 'dotted netmask' );
	is(
		System::InvAndConf::Network::Config::rcconf::same_words(
			'inet 192.168.15.2 netmask 255.255.252.0',
			'inet 192.168.15.2/22'
		),
		1,
		'the same in another form'
	);
	is(
		System::InvAndConf::Network::Config::rcconf::same_words(
			'inet 192.168.15.2/22 -tso',
			'inet 192.168.15.2/22'
		),
		0,
		'a flag counts'
	);
	is(
		System::InvAndConf::Network::Config::rcconf::render_ifconfig_words(
			$parse->('mtu 9000 -tso description "x" inet 10.0.0.1 netmask 255.0.0.0 foo')
		),
		"foo inet 10.0.0.1/8 mtu 9000 description 'x' -tso",
		'rendered in order'
	);

	# a plan against a hand written rc.conf, equivalent vars left alone, extras kept
	local $System::InvAndConf::Util::ROOT = $root;
	write_file( "$root/etc/rc.conf",
		qq{defaultrouter="192.168.14.2"\nifconfig_igb0="inet 192.168.15.2 netmask 255.255.252.0 media 1000baseT mediaopt full-duplex"\nifconfig_igb0_alias0="inet 192.168.15.4 netmask 0xffffffff"\n}
	);
	my $facts = {
		%{$freebsd_facts},
		network              => { interfaces => [ { name => 'igb0', kind => 'physical', arp => 1 } ] },
		management_interface => 'igb0'
	};
	my $same = $M->plan(
		config => {
			interfaces =>
				{ igb0 => { addresses => [ '192.168.15.2/22', '192.168.15.4/32' ], gateway => '192.168.14.2' } }
		},
		facts => $facts
	);
	is_deeply( $same->{steps}, [], 'the same addresses in netmask form are left alone' );
	my $changed = $M->plan(
		config => {
			interfaces => {
				igb0 => {
					addresses   => ['192.168.15.2/22'],
					gateway     => '192.168.14.2',
					mtu         => 9000,
					description => 'uplink',
					arp         => 0
				}
			}
		},
		facts => $facts
	);
	my ($edit) = grep { $_->{name} eq 'edit' } @{ $changed->{steps} };
	my $vars = System::InvAndConf::Network::Config::rcconf::parse_rc_conf( $edit->{content} );
	is(
		$vars->{ifconfig_igb0},
		"inet 192.168.15.2/22 mtu 9000 description 'uplink' -arp media 1000baseT mediaopt full-duplex",
		'media kept, the mtu, description, and -arp added'
	);
	ok( !defined( $vars->{ifconfig_igb0_alias0} ), 'the alias the config no longer has is removed' );

	# link settings as media and flags, the rest noted
	my $linked = $M->plan(
		config => {
			interfaces => {
				igb0 => {
					addresses => ['192.168.15.2/22'],
					link      => {
						speed    => 10000,
						duplex   => 'full',
						offloads => { tso => 'off', 'generic-receive-offload' => 'off' },
						rings    => { rx  => 4096 }
					}
				}
			}
		},
		facts => $facts
	);
	($edit) = grep { $_->{name} eq 'edit' } @{ $linked->{steps} };
	$vars = System::InvAndConf::Network::Config::rcconf::parse_rc_conf( $edit->{content} );
	is(
		$vars->{ifconfig_igb0},
		'inet 192.168.15.2/22 media 10Gbase-T mediaopt full-duplex -tso',
		'speed and duplex as media, a FreeBSD flag off'
	);
	like(
		$linked->{skipped}[0]{why},
		qr/rings, offloads generic-receive-offload can not be set through rc\.conf/,
		'what rc.conf can not do noted'
	);
	is( $linked->{skipped}[0]{fail}, 0, 'without failing the plan' );
	my $auto = $M->plan(
		config => { interfaces => { igb0 => { addresses => ['192.168.15.2/22'], link => { autoneg => 1 } } } },
		facts  => $facts
	);
	($edit) = grep { $_->{name} eq 'edit' } @{ $auto->{steps} };
	like(
		System::InvAndConf::Network::Config::rcconf::parse_rc_conf( $edit->{content} )->{ifconfig_igb0},
		qr/ media autoselect\z/,
		'autoneg is autoselect'
	);
	write_file( "$root/etc/rc.conf", qq{hostname="nas"\n} );
}

is(
	System::InvAndConf::Network::Config::rcconf::set_rc_conf( qq{a="1"\nb="2"\nb="3"\n}, { b => '4' }, { a => 1 } ),
	qq{b="4"\n},
	'set_rc_conf drops the earlier setting and the removed var'
);
is_deeply(
	System::InvAndConf::Network::Config::rcconf::parse_rc_conf(
		qq{ifconfig_em0="DHCP" # uplink
hostname=nas
x='a b' #c
}
	),
	{ ifconfig_em0 => 'DHCP', hostname => 'nas', x => 'a b' },
	'parse_rc_conf leaves comments after a value out'
);
is(
	System::InvAndConf::Network::Config::rcconf::set_rc_conf(
		qq{ifconfig_em0="DHCP" # uplink
}, { ifconfig_em0 => 'DHCP mtu 9000' }, {}
	),
	qq{ifconfig_em0="DHCP mtu 9000" # uplink
},
	'set_rc_conf keeps the comment'
);

# a Linux host through netplan
my $linux_facts = {
	os      => 'linux',
	root    => 1,
	backend => 'netplan',
	network => { interfaces => [ map { { name => $_ } } qw(eth0 eth1 eth2 bond1) ], addresses => [], routes => [] },
	management_interface => 'eth2',
};
my $linux_config = {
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
		'bond0.100' => { kind => 'vlan',   parent  => 'bond0', vlan_id => 100, addresses => ['198.51.100.10/24'] },
		br0         => { kind => 'bridge', members => ['bond0.100'], stp => 1 },
		eth2        => { dhcp => 1 },
		bond1       => { kind => 'bond', state => 'absent', members => [] },
	},
	routes => [ { destination => '203.0.113.0/24', gateway => '192.0.2.254', metric => 50 } ],
};
my $expected_yaml = <<'YAML';
# Managed by DangerNoodle, changes here are overwritten.
network:
  version: 2
  ethernets:
    eth0: {}
    eth1: {}
    eth2:
      dhcp4: true
  bonds:
    bond0:
      interfaces: [eth0, eth1]
      parameters:
        mode: 802.3ad
      mtu: 9000
      addresses: [192.0.2.10/24, "2001:db8::10/64"]
      routes:
        - to: default
          via: 192.0.2.1
        - to: default
          via: "2001:db8::1"
        - to: 203.0.113.0/24
          via: 192.0.2.254
          metric: 50
  vlans:
    bond0.100:
      id: 100
      link: bond0
      addresses: [198.51.100.10/24]
  bridges:
    br0:
      interfaces: [bond0.100]
      parameters:
        stp: true
YAML
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $plan = $M->plan( config => $linux_config, facts => $linux_facts );
	is_deeply( $plan->{skipped}, [], 'nothing skipped' );
	is( $plan->{steps}[0]{name},    'write',                             'the file written, as it was not there' );
	is( $plan->{steps}[0]{content}, $expected_yaml,                      'netplan yaml' );
	is( $plan->{steps}[0]{mode},    oct('0600'),                         'mode 0600' );
	is( $plan->{steps}[0]{path},    '/etc/netplan/60-dangernoodle.yaml', 'the owned file' );
	is_deeply(
		[ map { $_->{group} } @{ $plan->{steps} } ],
		[ ('network') x @{ $plan->{steps} } ],
		'all in the network group'
	);
	is_deeply(
		[ map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} } ],
		[ 'netplan generate', 'ip link delete bond1', 'netplan apply' ],
		'checked, the absent bond deleted, then applied'
	);
	is( $plan->{touches_management}, 1, 'eth2 touched' );
	is_deeply( $plan->{reapply}, [ [ 'netplan', 'generate' ], [ 'netplan', 'apply' ] ], 'reapply' );

	make_path("$root/etc/netplan");
	write_file( "$root/etc/netplan/60-dangernoodle.yaml", $expected_yaml );
	my $again = $M->plan(
		config => $linux_config,
		facts  => { %{$linux_facts}, network => { interfaces => [ map { { name => $_ } } qw(eth0 eth1 eth2) ] } }
	);
	is_deeply( $again->{steps}, [], 'already so' );
	my $route_only = $M->plan(
		config => {
			interfaces => { eth2 => { dhcp => 1 } },
			routes     => [ { destination => '10.0.0.0/8', gateway => '10.0.0.1' } ]
		},
		facts => $linux_facts
	);
	is( $route_only->{skipped}[0]{why}, 'no interface in the config covers its gateway', 'a route with nowhere to go' );
	is( $route_only->{skipped}[0]{fail}, 1,                                              'fails the plan' );

	my ($generate) = grep { join( ' ', @{ $_->{command} // [] } ) eq 'netplan generate' } @{ $plan->{steps} };
	is( $generate->{check}, 1, 'a failed generate puts the file back' );

	# a vlan whose parent is set up elsewhere, and an interface another file sets up
	write_file( "$root/etc/netplan/50-cloud-init.yaml",
		"network:\n  version: 2\n  ethernets:\n    eth2:\n      dhcp4: true\n" );
	my $elsewhere = $M->plan(
		config => {
			interfaces => {
				eth2      => { addresses => ['192.0.2.9/24'] },
				'eth0.10' => { kind      => 'vlan', parent => 'eth0', vlan_id => 10 }
			}
		},
		facts => $linux_facts
	);
	is_deeply(
		[ map { [ $_->{name}, $_->{why}, $_->{fail} ] } @{ $elsewhere->{skipped} } ],
		[ [ 'eth2', 'also set up in /etc/netplan/50-cloud-init.yaml', 1 ] ],
		'an interface another netplan file sets up is refused'
	);
	my ($yaml) = grep { ( $_->{path} // '' ) eq '/etc/netplan/60-dangernoodle.yaml' } @{ $elsewhere->{steps} };
	unlike( $yaml->{content}, qr/eth2/, 'and left out' );
	like( $yaml->{content}, qr/\n  ethernets:\n    eth0: \{\}\n/, 'a vlan parent with no entry defined empty' );
	unlink("$root/etc/netplan/50-cloud-init.yaml");
}
my $no_backend = $M->plan(
	config => { interfaces => {} },
	facts  => {
		os          => 'linux',
		root        => 1,
		backend     => undef,
		backend_why => 'only netplan is driven on Linux, and it is not installed',
		network     => {}
	}
);
is( $no_backend->{skipped}[0]{kind}, 'backend', 'no backend, skipped' );
is( $no_backend->{skipped}[0]{fail}, 1,         'and failed' );

# a Debian host through ifupdown
my $ifupdown_facts = {
	os      => 'linux',
	root    => 1,
	backend => 'ifupdown',
	network => { interfaces => [ map { { name => $_ } } qw(eth0 eth1 eth2 bond1) ], addresses => [], routes => [] },
	management_interface => 'eth2',
};
my $expected_interfaces = <<'TEXT';
# Managed by DangerNoodle, changes here are overwritten.

auto eth0
iface eth0 inet manual
    bond-master bond0

auto eth1
iface eth1 inet manual
    bond-master bond0

auto eth2
iface eth2 inet dhcp

auto bond0
iface bond0 inet static
    address 192.0.2.10/24
    gateway 192.0.2.1
    mtu 9000
    bond-slaves eth0 eth1
    bond-mode 802.3ad
    bond-miimon 100
    up ip route add 203.0.113.0/24 via 192.0.2.254 dev bond0 metric 50
    down ip route del 203.0.113.0/24 via 192.0.2.254 dev bond0 metric 50
iface bond0 inet6 static
    address 2001:db8::10/64
    gateway 2001:db8::1

auto bond0.100
iface bond0.100 inet static
    address 198.51.100.10/24
    vlan-raw-device bond0

auto br0
iface br0 inet manual
    bridge_ports bond0.100
    bridge_stp on
TEXT
{
	local $System::InvAndConf::Util::ROOT = $root;
	make_path("$root/etc/network/interfaces.d");
	write_file( "$root/etc/network/interfaces", "auto lo\niface lo inet loopback\n" );
	my $with_members = { %{$linux_config}, interfaces => { %{ $linux_config->{interfaces} }, eth0 => {}, eth1 => {} } };
	my $plan         = $M->plan( config => $with_members, facts => $ifupdown_facts );
	is_deeply( $plan->{skipped}, [], 'nothing skipped' );
	my @file_steps = grep { !defined( $_->{command} ) } @{ $plan->{steps} };
	is_deeply(
		[ map { defined( $_->{command} ) ? $_->{command}[0] : $_->{name} } @{ $plan->{steps} }[ 0 .. 3 ] ],
		[ 'ifdown', 'ip', 'edit', 'write' ],
		'the absent bond down and deleted while its stanza is there, then the files'
	);
	is( $file_steps[0]{path}, '/etc/network/interfaces', 'the main file sourced first' );
	like(
		$file_steps[0]{content},
		qr/\nsource \/etc\/network\/interfaces\.d\/dangernoodle\n\z/,
		'with a source line on the end'
	);
	is( $file_steps[1]{name},    'write',              'the owned file written' );
	is( $file_steps[1]{content}, $expected_interfaces, 'interfaces stanzas, members first' );
	is_deeply(
		[ map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} } ],
		[
			'ifdown --force bond1',
			'ip link delete bond1',
			'ifup --no-act --all',
			'ifdown --force eth2',
			'ifdown --force eth1',
			'ifdown --force eth0',
			'ifup eth0',
			'ifup eth1',
			'ifup eth2',
			'ifup bond0',
			'ifup bond0.100',
			'ifup br0',
		],
		'the absent bond deleted, the files checked, what is up taken down in reverse, then all brought up in order'
	);
	is_deeply(
		$plan->{rollback_paths},
		[ '/etc/network/interfaces', '/etc/network/interfaces.d/dangernoodle' ],
		'both files for a rollback'
	);
	is( $plan->{touches_management}, 1, 'eth2 touched' );

	write_file( "$root/etc/network/interfaces",
		"auto lo\niface lo inet loopback\nsource /etc/network/interfaces.d/*\n" );
	write_file( "$root/etc/network/interfaces.d/dangernoodle", $expected_interfaces );
	my $again = $M->plan(
		config => $with_members,
		facts  => {
			%{$ifupdown_facts},
			network => { interfaces => [ map { { name => $_ } } qw(eth0 eth1 eth2 bond0 bond0.100 br0) ] }
		}
	);
	is_deeply( $again->{steps}, [], 'already so' );

	# only the vlan's stanza changes, so only it goes down and up
	my $changed = {
		%{$with_members},
		interfaces => {
			%{ $with_members->{interfaces} },
			'bond0.100' => { kind => 'vlan', parent => 'bond0', vlan_id => 100, addresses => ['198.51.100.11/24'] }
		}
	};
	my $one = $M->plan(
		config => $changed,
		facts  => {
			%{$ifupdown_facts},
			network => { interfaces => [ map { { name => $_ } } qw(eth0 eth1 eth2 bond0 bond0.100 br0) ] }
		}
	);
	is_deeply(
		[ map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $one->{steps} } ],
		[ 'ifup --no-act --all', 'ifdown --force bond0.100', 'ifup bond0.100' ],
		'only the changed interface restarted'
	);
	is( $one->{touches_management}, 0, 'eth2 left alone' );

	# an interface set up elsewhere is refused
	write_file( "$root/etc/network/interfaces.d/site", "auto eth2\niface eth2 inet static\n    address 10.0.0.1/24\n" );
	my $twice = $M->plan( config => $with_members, facts => $ifupdown_facts );
	is( $twice->{skipped}[0]{name}, 'eth2', 'eth2 refused' );
	like( $twice->{skipped}[0]{why}, qr/also set up in \/etc\/network\/interfaces\.d\/site/, 'saying where' );
	unlink("$root/etc/network/interfaces.d/site");
}
is(
	System::InvAndConf::Network::Config::ifupdown::sources_file(
		"source /etc/network/interfaces.d/*\n",
		'/etc/network/interfaces.d/dangernoodle'
	),
	1,
	'sourced by glob'
);
is(
	System::InvAndConf::Network::Config::ifupdown::sources_file(
		"source-directory interfaces.d\n",
		'/etc/network/interfaces.d/dangernoodle'
	),
	1,
	'sourced by directory'
);
is(
	System::InvAndConf::Network::Config::ifupdown::sources_file(
		"source /etc/network/interfaces.d/other\n",
		'/etc/network/interfaces.d/dangernoodle'
	),
	0,
	'not sourced'
);
is_deeply(
	System::InvAndConf::Network::Config::ifupdown::parse_stanzas(
		"# x\nauto lo\niface lo inet loopback\n\nsource /etc/x\nauto eth0\niface eth0 inet dhcp\n    mtu 9000\nmapping eth1\n    script x\n"
	),
	{ lo => "auto lo\niface lo inet loopback\n", eth0 => "auto eth0\niface eth0 inet dhcp\n    mtu 9000\n" },
	'stanzas by interface'
);

# the primary interface the installer put in the main file is taken over
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $installed
		= "# This file describes the network interfaces\nsource /etc/network/interfaces.d/*\n\nauto lo\niface lo inet loopback\n\n# The primary network interface\nallow-hotplug ens3\niface ens3 inet dhcp\n    mtu 1500\n";
	write_file( "$root/etc/network/interfaces", $installed );
	unlink("$root/etc/network/interfaces.d/dangernoodle");
	my $facts
		= { %{$ifupdown_facts}, network => { interfaces => [ { name => 'ens3' } ] }, management_interface => 'ens3' };
	my $plan = $M->plan(
		config => { interfaces => { ens3 => { addresses => ['192.0.2.20/24'], gateway => '192.0.2.1' } } },
		facts  => $facts
	);
	is_deeply( $plan->{skipped}, [], 'not refused' );
	is( $plan->{steps}[0]{path},    '/etc/network/interfaces',                     'the main file edited' );
	is( $plan->{steps}[0]{summary}, 'take ens3 over from /etc/network/interfaces', 'to take the interface over' );
	is(
		$plan->{steps}[0]{content},
		"# This file describes the network interfaces\nsource /etc/network/interfaces.d/*\n\nauto lo\niface lo inet loopback\n\n# The primary network interface\n",
		'its stanzas gone, everything else as it was'
	);
	like(
		$plan->{steps}[1]{content},
		qr/\nauto ens3\niface ens3 inet static\n    address 192\.0\.2\.20\/24\n    gateway 192\.0\.2\.1\n/,
		'and set up in the owned file'
	);
	is_deeply(
		[ map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} } ],
		[ 'ifup --no-act --all', 'ifdown --force ens3', 'ifup ens3' ],
		'restarted on the first run'
	);
	is_deeply(
		$plan->{rollback_paths},
		[ '/etc/network/interfaces', '/etc/network/interfaces.d/dangernoodle' ],
		'both files for a rollback'
	);
	is( $plan->{touches_management}, 1, 'which is the management interface' );
	write_file( "$root/etc/network/interfaces",                $plan->{steps}[0]{content} );
	write_file( "$root/etc/network/interfaces.d/dangernoodle", $plan->{steps}[1]{content} );
	my $again = $M->plan(
		config => { interfaces => { ens3 => { addresses => ['192.0.2.20/24'], gateway => '192.0.2.1' } } },
		facts  => $facts
	);
	is_deeply( $again->{steps}, [], 'already so after' );
	write_file( "$root/etc/network/interfaces",
		"auto lo\niface lo inet loopback\nsource /etc/network/interfaces.d/*\n" );

	# a gateway with dhcp kept, and the files checked before any restart
	my $dhcp
		= $M->plan( config => { interfaces => { ens3 => { dhcp => 1, gateway => '192.0.2.1' } } }, facts => $facts );
	my ($written) = grep { ( $_->{path} // '' ) eq '/etc/network/interfaces.d/dangernoodle' } @{ $dhcp->{steps} };
	like(
		$written->{content},
		qr/\niface ens3 inet dhcp\n    up ip route replace default via 192\.0\.2\.1 dev ens3\n/,
		'a gateway with dhcp is a route after'
	);
	my ($check) = grep { ( $_->{summary} // '' ) eq 'check the interfaces files' } @{ $dhcp->{steps} };
	is( $check->{check}, 1, 'the check puts the files back if it fails' );
}
is_deeply(
	System::InvAndConf::Network::Config::ifupdown::parse_stanzas(
		"auto lo eth0\niface lo inet loopback\nallow-hotplug ens3\niface ens3 inet dhcp\n"),
	{
		lo   => "auto lo eth0\niface lo inet loopback\n",
		eth0 => "auto lo eth0\n",
		ens3 => "allow-hotplug ens3\niface ens3 inet dhcp\n"
	},
	'auto lines naming several count for each, allow-hotplug a stanza'
);
is(
	System::InvAndConf::Network::Config::ifupdown::remove_stanzas(
		"auto lo eth0\niface lo inet loopback\niface eth0 inet dhcp\n    mtu 9000\n\nsource /etc/x\n", ['eth0']
	),
	"auto lo\niface lo inet loopback\n\nsource /etc/x\n",
	'remove_stanzas keeps the other names and the rest'
);
is(
	System::InvAndConf::Network::Config::ifupdown::remove_stanzas(
		"auto lo\niface lo inet loopback\n\nauto eth0\niface eth0 inet static\n    address 192.0.2.5/24\n\n"
			. "    gateway 192.0.2.1\n    dns-nameservers 192.0.2.53\n\nsource /etc/x\n",
		['eth0']
	),
	"auto lo\niface lo inet loopback\n\n\nsource /etc/x\n",
	'remove_stanzas drops lines of a stanza past a blank line in it'
);
is( System::InvAndConf::Network::Config::ifupdown::remove_stanzas( "auto eth0\n", [] ),
	"auto eth0\n", 'nothing to remove' );

# a host through NetworkManager, nmcli a stand in
{
	my $nm_facts = {
		os      => 'linux',
		root    => 1,
		backend => 'NetworkManager',
		network =>
			{ interfaces => [ map { { name => $_ } } qw(eth0 eth1 eth2 bond1) ], addresses => [], routes => [] },
		management_interface => 'eth2',
	};
	no warnings 'redefine';
	my %shown = (
		'dangernoodle-eth2'            => "eth2\nauto\nauto\n\n\n\nauto\n\n\n\n",
		'dangernoodle-eth0'            => "eth0\n9000\nbond0\nbond\n",
		'Wired connection 1' => "eth1\nyes\n",
	);
	my @ran;
	local *System::InvAndConf::Util::run_command = sub {
		my ( $command, @args ) = @_;
		push( @ran, [ $command, @args ] );
		return undef if $command ne 'nmcli';
		if ( $args[0] eq '-t' ) {
			return
				  "dangernoodle-eth2:aaaa:802-3-ethernet:eth2:/etc/NetworkManager/system-connections/dangernoodle-eth2.nmconnection\n"
				. "dangernoodle-eth0:bbbb:802-3-ethernet:eth0:/etc/NetworkManager/system-connections/dangernoodle-eth0.nmconnection\n"
				. "dangernoodle-bond1:cccc:bond:bond1:/etc/NetworkManager/system-connections/dangernoodle-bond1.nmconnection\n"
				. "Wired connection 1:dddd:802-3-ethernet::/run/NetworkManager/system-connections/Wired connection 1.nmconnection\n";
		}
		if ( $args[0] eq '-g' ) {
			my $name   = $args[-1];
			my @values = split( /,/, $args[1] );
			return $shown{$name} // join( '', map { "\n" } @values );
		}
		return '';
	}; ## end *System::InvAndConf::Util::run_command = sub
	my $with_members = { %{$linux_config}, interfaces => { %{ $linux_config->{interfaces} }, eth0 => {}, eth1 => {} } };
	my $plan         = $M->plan( config => $with_members, facts => $nm_facts );
	is_deeply( $plan->{skipped}, [], 'nothing skipped' );
	my @commands = map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} };
	is(
		$commands[0],
		'nmcli connection modify dangernoodle-eth0 802-3-ethernet.mtu auto',
		'eth0 exists and only its mtu differs'
	);
	like(
		$commands[1],
		qr/\Anmcli connection add type ethernet con-name dangernoodle-eth1 ifname eth1 802-3-ethernet.mtu auto connection.master bond0 connection.slave-type bond\z/,
		'eth1 added as a bond port'
	);
	is( scalar( grep { /\Anmcli connection (?:add|modify) dangernoodle-eth2|con-name dangernoodle-eth2/ } @commands ),
		0, 'eth2 already so, left alone' );
	like(
		join( "\n", @commands ),
		qr/^nmcli connection add type bond con-name dangernoodle-bond0 ifname bond0 802-3-ethernet\.mtu 9000 bond\.options mode=802\.3ad,miimon=100 ipv4\.method manual ipv4\.addresses 192\.0\.2\.10\/24 ipv4\.gateway 192\.0\.2\.1 ipv4\.routes 203\.0\.113\.0\/24 192\.0\.2\.254 50 ipv6\.method manual ipv6\.addresses 2001:db8::10\/64 ipv6\.gateway 2001:db8::1 ipv6\.routes $/m,
		'the bond added with its addresses, gateways, and route'
	);
	like(
		join( "\n", @commands ),
		qr/^nmcli connection add type vlan con-name dangernoodle-bond0\.100 ifname bond0\.100 802-3-ethernet\.mtu auto vlan\.parent bond0 vlan\.id 100 connection\.master br0 connection\.slave-type bridge$/m,
		'the vlan added as a bridge port'
	);
	like(
		join( "\n", @commands ),
		qr/^nmcli connection add type bridge con-name dangernoodle-br0 ifname br0 802-3-ethernet\.mtu auto bridge\.stp yes ipv4\.method disabled/m,
		'the bridge with stp and no addresses'
	);
	is_deeply(
		[ grep { /delete/ } @commands ],
		[ 'nmcli connection delete dangernoodle-bond1', 'nmcli device delete bond1' ],
		'the absent bond and its device deleted'
	);
	is_deeply(
		[ grep { / up / } @commands ],
		[ map { 'nmcli connection up dangernoodle-' . $_ } qw(eth0 eth1 bond0 bond0.100 br0) ],
		'brought up in order'
	);
	is_deeply(
		$plan->{rollback_paths},
		[
			(
				map { '/etc/NetworkManager/system-connections/dangernoodle-' . $_ . '.nmconnection' }
					qw(eth0 eth1 bond0 bond0.100 br0 bond1)
			),
			'/run/NetworkManager/system-connections/Wired connection 1.nmconnection',
		],
		'the keyfiles of what is changed, added, or deleted, and of the other profile'
	);
	is_deeply(
		$plan->{reapply},
		[
			[ 'nmcli', 'connection', 'reload' ],
			[ 'nmcli', 'connection', 'up', 'dangernoodle-eth0' ],
			[ 'nmcli', 'connection', 'up', 'dangernoodle-bond1' ]
		],
		'reload then bring the restored ones up'
	);
	is_deeply(
		[ grep { /autoconnect/ } @commands ],
		['nmcli connection modify dddd connection.autoconnect no'],
		'another profile on eth1 kept from coming up'
	);
	is( $plan->{touches_management}, 0, 'eth2 not touched' );

	# once a bond member, now with addresses of its own, its master cleared
	local $shown{'dangernoodle-eth0'} = "eth0\nauto\nmanual\n10.0.0.5/24\n\n\nauto\n\n\n\nbond0\nbond\n";
	my $unbonded
		= $M->plan( config => { interfaces => { eth0 => { addresses => ['10.0.0.5/24'] } } }, facts => $nm_facts );
	is_deeply(
		[ map { $_->{command} } grep { defined( $_->{command} ) } @{ $unbonded->{steps} } ],
		[
			[ 'nmcli', 'connection', 'modify', 'dangernoodle-eth0', 'connection.master', '', 'connection.slave-type', '' ],
			[ 'nmcli', 'connection', 'up',     'dangernoodle-eth0' ]
		],
		'a master no longer in the config cleared'
	);
	local $shown{'dangernoodle-eth0'} = "eth0\nauto\nmanual\n10.0.0.5/24\n\n\nauto\n\n\n\n\n\n";
	my $never_bonded
		= $M->plan( config => { interfaces => { eth0 => { addresses => ['10.0.0.5/24'] } } }, facts => $nm_facts );
	ok( !( grep { join( ' ', @{ $_->{command} // [] } ) =~ /modify dangernoodle-eth0/ } @{ $never_bonded->{steps} } ),
		'nothing changed for one never a member' );

	local *System::InvAndConf::Util::run_command = sub { return undef };
	my $failed = $M->plan( config => $with_members, facts => $nm_facts );
	is( $failed->{skipped}[0]{why}, 'nmcli connection show failed', 'nmcli failing fails the plan' );
}
is_deeply(
	System::InvAndConf::Network::Config::NetworkManager::parse_connections(
		"a\\:b:1111:bond:bond0:/etc/x/a\\:b.nmconnection\n"),
	{ 'a:b' => { uuid => '1111', type => 'bond', device => 'bond0', file => '/etc/x/a:b.nmconnection' } },
	'escaped colons in nmcli output'
);

# description, ARP, and link settings on Linux, a link file with systemd
{
	local $System::InvAndConf::Util::ROOT = $root;
	make_path("$root/run/systemd/system");
	make_path("$root/etc/netplan");
	write_file( "$root/etc/netplan/60-dangernoodle.yaml", $expected_yaml );
	my $link_config = {
		%{$linux_config},
		interfaces => {
			%{ $linux_config->{interfaces} },
			eth0 => {
				description => 'uplink to core',
				arp         => 0,
				link        => {
					speed    => 1000,
					duplex   => 'full',
					autoneg  => 'off',
					wol      => 'g',
					offloads => {
						'generic-receive-offload'  => 'off',
						'rx-gro-list'              => 'off',
						'tcp-segmentation-offload' => 'on'
					},
					rings    => { rx         => 4096, tx => 4096 },
					channels => { combined   => 8 },
					coalesce => { 'rx-usecs' => 50,   'adaptive-rx' => 'off' },
					pause    => { rx         => 'on', tx => 'off', autoneg => 'off' },
				},
			},
			eth1 => {},
		},
	};
	my $facts = {
		%{$linux_facts},
		network => {
			interfaces => [
				{ name => 'eth0', kind => 'physical', arp => 1, pci_address => '0000:03:00.0' },
				map { { name => $_, kind => 'physical', arp => 1 } } qw(eth1 eth2)
			],
			link_settings => [ { interface => 'eth0', group => 'feature', name => 'rx-gro-list', value => 'off' } ],
		},
	};
	my $plan = $M->plan( config => $link_config, facts => $facts );
	my ($link_file) = grep { ( $_->{kind} // '' ) eq 'link' && !defined( $_->{command} ) } @{ $plan->{steps} };
	is( $link_file->{path}, '/etc/systemd/network/50-dangernoodle-eth0.link', 'a link file for eth0' );
	is(
		$link_file->{content},
		"# Managed by DangerNoodle, changes here are overwritten.\n[Match]\nPath=pci-0000:03:00.0\n\n[Link]\nName=eth0\nAlias=uplink to core\nWakeOnLan=magic\nSpeed=1000M\nDuplex=full\nAutoNegotiation=no\nGenericReceiveOffload=no\nTCPSegmentationOffload=yes\nRxBufferSize=4096\nTxBufferSize=4096\nCombinedChannels=8\nAutoNegotiationFlowControl=no\nRxFlowControl=yes\nTxFlowControl=no\nUseAdaptiveRxCoalesce=no\nRxCoalesceSec=50us\n",
		'the link file'
	);
	my @commands = map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} };
	ok( ( grep { $_ eq 'ip link set dev eth0 arp off' } @commands ), 'ARP turned off now' );
	ok( ( grep { $_ eq 'udevadm trigger --action=add /sys/class/net/eth0' } @commands ),
		'the link file applied with udevadm' );
	ok( !( grep { /ethtool -K eth0/ } @commands ), 'an offload without a link file key already so is not set' );
	my ($leftover) = grep { $_->{kind} eq 'link' && $_->{why} =~ /no link file key/ } @{ $plan->{skipped} };
	like( $leftover->{why}, qr/no link file key for rx-gro-list, set with ethtool now only/, 'noted all the same' );
	is( $leftover->{fail}, 0, 'without failing' );
	my ($dropin) = grep { ( $_->{path} // '' ) =~ /network\.d/ } @{ $plan->{steps} };
	is(
		$dropin->{path},
		'/etc/systemd/network/10-netplan-eth0.network.d/dangernoodle.conf',
		'ARP kept with a networkd drop-in under netplan'
	);
	is(
		$dropin->{content},
		"# Managed by DangerNoodle, changes here are overwritten.\n[Link]\nARP=no\n",
		'saying no'
	);
	ok( ( grep { $_ eq '/etc/systemd/network/50-dangernoodle-eth0.link' } @{ $plan->{rollback_paths} } ),
		'the link file is a rollback path' );
	is_deeply(
		[ grep { $_->[0] eq 'ip' || $_->[0] eq 'udevadm' } @{ $plan->{reapply} } ],
		[
			[ 'ip', 'link', 'set', 'dev', 'eth0', 'arp', 'on' ],
			[ 'udevadm', 'trigger', '--action=add', '/sys/class/net/eth0' ]
		],
		'a rollback puts ARP back as it was and reapplies the file'
	);
	make_path("$root/etc/systemd/network");
	write_file( "$root/etc/systemd/network/50-dangernoodle-eth0.link", $link_file->{content} );
	make_path("$root/etc/systemd/network/10-netplan-eth0.network.d");
	write_file( "$root/etc/systemd/network/10-netplan-eth0.network.d/dangernoodle.conf", $dropin->{content} );
	$facts->{network}{interfaces}[0]{arp} = 0;
	my $again = $M->plan( config => $link_config, facts => $facts );
	is_deeply( [ map { $_->{summary} } @{ $again->{steps} } ], [], 'already so, nothing more' );

	# link settings on a bond are refused, without failing
	my $bonded = $M->plan(
		config => {
			interfaces =>
				{ bond0 => { kind => 'bond', members => ['eth0'], link => { speed => 1000 } }, eth0 => {} }
		},
		facts => $facts
	);
	like(
		join( "\n", map { $_->{why} } @{ $bonded->{skipped} } ),
		qr/link settings are only for physical interfaces/,
		'link settings refused on a bond'
	);
	ok( !( grep { $_->{fail} } @{ $bonded->{skipped} } ), 'without failing' );

	# a bond has the MAC of a member, so a link file would rename that member
	my $described = $M->plan(
		config => {
			interfaces => {
				bond0 =>
					{ kind => 'bond', members => ['eth0'], description => 'uplink', link => { speed => 1000 } },
				eth0 => {}
			}
		},
		facts => {
			%{$facts},
			network => {
				%{ $facts->{network} },
				interfaces => [
					@{ $facts->{network}{interfaces} },
					{ name => 'bond0', kind => 'bond', arp => 1, mac => '00:00:5e:00:53:01' }
				],
			},
		},
	);
	ok( !( grep { ( $_->{path} // '' ) =~ /\.link\z/ } @{ $described->{steps} } ), 'no link file for a bond' );
	ok(
		(
			grep { join( ' ', @{ $_->{command} // [] } ) eq 'ip link set dev bond0 alias uplink' }
				@{ $described->{steps} }
		),
		'its description set now'
	);
	my ($now_only) = grep { $_->{why} =~ /description set now only/ } @{ $described->{skipped} };
	is( $now_only->{fail}, 0, 'noted, without failing' );

	# under NetworkManager, ARP is kept with a dispatcher script
	my $nm = $M->plan(
		config => { interfaces         => { eth1 => { arp => 0, dhcp => 1 } } },
		facts  => { %{$facts}, backend => 'NetworkManager' }
	);
	my ($script) = grep { ( $_->{path} // '' ) =~ /dispatcher/ } @{ $nm->{steps} };
	is( $script->{path}, '/etc/NetworkManager/dispatcher.d/50-dangernoodle', 'dispatcher script' );
	is( $script->{mode}, oct('0755'),                                        'runnable' );
	like( $script->{content}, qr/^\teth1\) ip link set dev eth1 arp off ;;$/m, 'turning ARP off when eth1 comes up' );

	# without systemd, ethtool now only
	remove_tree("$root/run/systemd");
	my $plain = $M->plan(
		config => {
			interfaces => {
				eth0 => {
					description => 'uplink',
					link        => {
						speed    => 1000,
						duplex   => 'full',
						offloads => { tso => 'off' },
						rings    => { rx  => 512, rx_mini => 256 }
					}
				}
			}
		},
		facts => { %{$facts}, backend => 'ifupdown' }
	);
	is_deeply(
		[
			map  { join( ' ', @{ $_->{command} } ) }
			grep { defined( $_->{command} ) && $_->{kind} eq 'link' } @{ $plain->{steps} }
		],
		[
			'ip link set dev eth0 alias uplink',
			'ethtool -s eth0 speed 1000 duplex full',
			'ethtool -K eth0 tso off',
			'ethtool -G eth0 rx 512 rx-mini 256'
		],
		'ethtool and the alias set now'
	);
	like(
		$plain->{skipped}[0]{why},
		qr/set with ethtool now only, as without systemd there is no link file/,
		'and noted as not kept'
	);
	make_path("$root/run/systemd/system");
	unlink("$root/etc/netplan/60-dangernoodle.yaml");
}
# a link file matched by MAC without a PCI address, and not at all without either
like(
	( System::InvAndConf::Network::Config::link::link_file( 'usb0', {}, { mac => '00:00:5E:00:53:01' } ) )[0],
	qr/\[Match\]\nMACAddress=00:00:5e:00:53:01\n\n\[Link\]\nName=usb0\n\z/,
	'a link file matched by MAC'
);
is_deeply( [ System::InvAndConf::Network::Config::link::link_file( 'gone0', {}, undef ) ], [], 'nothing to match by' );

is_deeply(
	System::InvAndConf::Network::Config::link::dispatcher_script( { eth1 => 0, eth2 => 1 } ),
	"#!/bin/sh\n# Managed by DangerNoodle, changes here are overwritten.\n[ \"\$2\" = up ] || exit 0\ncase \"\$1\" in\n\teth1) ip link set dev eth1 arp off ;;\n\teth2) ip link set dev eth2 arp on ;;\nesac\nexit 0\n",
	'the dispatcher script'
);

# the config checks for the new keys
{
	my %bad = (
		'description of x must be up to 64 characters' => { interfaces => { x => { description => 'y' x 65 } } },
		'unknown link key "rate" of x'                 => { interfaces => { x => { link => { rate    => 1 } } } },
		'link speed must be a number of Mbps of x'     => { interfaces => { x => { link => { speed   => 'fast' } } } },
		'link duplex must be half or full of x'        => { interfaces => { x => { link => { duplex  => 'both' } } } },
		'link wol must be wake-on letters'             => { interfaces => { x => { link => { wol     => 'x' } } } },
		'link autoneg must be on or off of x'          => { interfaces => { x => { link => { autoneg => 'fast' } } } },
		'link offload tso must be on or off of x'      =>
			{ interfaces => { x => { link => { offloads => { tso => 'maybe' } } } } },
		'unknown link rings setting "size" of x' =>
			{ interfaces => { x => { link => { rings => { size => 1 } } } } },
		'link coalesce rx-usecs must be a number of x' =>
			{ interfaces => { x => { link => { coalesce => { 'rx-usecs' => 'few' } } } } },
	);
	foreach my $why ( sort( keys(%bad) ) ) {
		like( join( "\n", $check->( $bad{$why} ) ), qr/\Q$why\E/, $why );
	}
	foreach my $description ( 'x; reboot', '$(reboot)', '`reboot`', "it's", 'a "b"', "a\\b" ) {
		like(
			join( "\n", $check->( { interfaces => { x => { description => $description } } } ) ),
			qr/description of x must be/,
			'description refused: ' . $description
		);
	}
	is_deeply(
		[
			$check->(
				{
					interfaces => {
						x => {
							arp         => JSON::false(),
							description => 'ok',
							link        => { autoneg => 1, offloads => { TSO4 => 'on' }, pause => { rx => 'yes' } }
						}
					}
				}
			)
		],
		[],
		'valid new keys'
	);
	my $tidy = System::InvAndConf::Network::Config::normalize_config(
		{
			interfaces => {
				x => {
					arp  => 'no',
					link => {
						autoneg  => 1,
						offloads => { TSO4 => 'on' },
						pause    => { rx   => 'yes' },
						rings    => { rx   => '512' }
					}
				}
			}
		}
	);
	is( $tidy->{interfaces}{x}{arp}, 0, 'arp no is 0' );
	is_deeply(
		$tidy->{interfaces}{x}{link},
		{ autoneg => 'on', offloads => { tso4 => 'on' }, pause => { rx => 'on' }, rings => { rx => 512 } },
		'link normalized'
	);
}

# applying, a file then commands, stopping at a failure
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $result = $M->apply(
		{
			steps => [
				{
					group   => 'network',
					name    => 'write',
					path    => '/etc/applied.conf',
					content => "x=1\n",
					summary => 'write it'
				},
				{
					group   => 'network',
					name    => 'sh',
					command => [ 'sh', '-c', 'echo done; exit 0' ],
					summary => 'say so',
					env     => {}
				},
				{
					group   => 'network',
					name    => 'sh',
					command => [ 'sh', '-c', 'echo bad >&2; exit 3' ],
					summary => 'fail',
					env     => {}
				},
				{
					group   => 'network',
					name    => 'sh',
					command => [ 'sh', '-c', 'echo never' ],
					summary => 'after',
					env     => {}
				},
			]
		}
	);
	is( $result->{ok},                       0,       'a step failed' );
	is( read_file("$root/etc/applied.conf"), "x=1\n", 'file written' );
	is_deeply( [ map { $_->{exit} } @{ $result->{steps} } ], [ 0, 0, 3, -1 ], 'exits, the rest not run' );
	is( $result->{steps}[1]{output}, "done\n", 'output kept' );
	is( $result->{steps}[2]{output}, "bad\n",  'stderr merged' );
	my $edit = $M->apply(
		{
			steps => [
				{
					name     => 'edit',
					path     => '/etc/applied.conf',
					original => "y=2\n",
					content  => "x=2\n",
					summary  => 'edit'
				}
			]
		}
	);
	like( $edit->{steps}[0]{output}, qr/changed since the plan was made/, 'an edit of a changed file refused' );
}

# the management interface, by the lowest metric, and what is tied to it
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Network::Inventory::Links::collect = sub {
		return {
			interfaces => [],
			routes     => [
				{ kind => 'default', family => 'inet', interface => 'eth1', metric => 600 },
				{ kind => 'default', family => 'inet', interface => 'eth0', metric => 100 },
			]
		};
	};
	is( $M->facts( os => 'linux' )->{management_interface}, 'eth0', 'the default route of the lowest metric' );
}
my $touches = System::InvAndConf::Network::Config->can('_touches_management');
my $live
	= [ { name => 'bond0.10', parent => 'bond0' }, { name => 'bond0', members => 'eth0,eth1' }, { name => 'eth2' }, ];
is( $touches->( { interfaces => {} }, { eth1 => 1 }, 'bond0.10', $live ), 1, 'a live member of the bond under it' );
is( $touches->( { interfaces => {} }, { eth2 => 1 }, 'bond0.10', $live ), 0, 'not one tied to nothing of it' );

done_testing;
