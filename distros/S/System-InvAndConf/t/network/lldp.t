#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::Network::Config;
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Config::lldp;
use System::InvAndConf::Network::Config::NetworkManager;

my $C = 'System::InvAndConf::Network::Config';
my $L = 'System::InvAndConf::Network::Config::lldp';

# checking
is_deeply(
	[ $C->check_config( { lldp => { cdp => 1, interfaces => [ 'eth*', '!docker*' ], system_name => 'web-01' } } ) ],
	[],
	'a fine lldp key'
);
is_deeply(
	[
		$C->check_config(
			{ lldp => { cdp => 'maybe', interfaces => 'eth0', system_name => 'bad name', nope => 1 } }
		)
	],
	[
		'lldp has an unknown key "nope", only enabled, interfaces, system_name, cdp, vlans, and firmware_agent',
		'cdp of lldp is not true or false',
		'interfaces of lldp is not an array of interface names or globs',
		'system_name of lldp is not a host name',
	],
	'a bad lldp key'
);
is_deeply( [ $C->check_config( { lldp => [] } ) ], ['lldp is not a hash'], 'lldp not a hash' );
is_deeply(
	$C->can('normalize_config')->( { lldp => { cdp => 'yes' } } )->{lldp},
	{ enabled => 1, interfaces => [], system_name => undef, cdp => 1, vlans => undef, firmware_agent => undef },
	'normalized, enabled by default'
);
is( $C->can('normalize_config')->( {} )->{lldp}, undef, 'no lldp key' );

# helpers
is( $L->can('matches')->( 'eth0',    [] ), 1, 'no patterns match all' );
is( $L->can('matches')->( 'docker0', [ '*',    '!docker*' ] ), 0, 'left out by a later pattern' );
is( $L->can('matches')->( 'eth1',    [ 'eth?', '!eth0' ] ),    1, 'a ? glob' );
my @patterns = ( 'eth*', '!eth1' );
$L->can('matches')->( 'eth1', \@patterns );
is( $L->can('matches')->( 'eth1', \@patterns ), 0, 'still left out when asked again' );
is_deeply( \@patterns, [ 'eth*', '!eth1' ], 'the patterns are left as they were' );
is( $L->can('set_flag')->( '-x -c', '-c', 0 ), '-x',    'flag taken out' );
is( $L->can('set_flag')->( '-x',    '-c', 1 ), '-x -c', 'flag added' );
is(
	$L->can('conf_content')->( { system_name => 'web-01', interfaces => [ 'eth*', '!docker*' ] } ),
	"# Managed by DangerNoodle, changes here are overwritten.\nconfigure system hostname web-01\nconfigure system interface pattern eth*,!docker*\n",
	'conf content'
);
is(
	$L->can('conf_content')->( { interfaces => [], vlans => [ '*.100', '!*.999' ] } ),
	"# Managed by DangerNoodle, changes here are overwritten.\nconfigure lldp vlan-advertisements pattern *.100,!*.999\n",
	'the VLANs advertised'
);
is_deeply(
	[ $C->check_config( { lldp => { vlans => 'eth0.100' } } ) ],
	['vlans of lldp is not an array of interface names or globs'],
	'vlans must be an array of patterns'
);

# planning, through lldpd
my $root = tempdir( CLEANUP => 1 );
make_path( $root . '/etc/default' );
open( my $fh, '>', $root . '/etc/default/lldpd' ) or die($OS_ERROR);
print $fh "# lldpd options\nDAEMON_ARGS=\"-x\"\n";
close($fh);
local $System::InvAndConf::Util::ROOT = $root;
my $lldpd = {
	installed  => 1,
	enabled    => 0,
	running    => 0,
	flags      => '-x',
	flags_file => '/etc/default/lldpd',
	flags_var  => 'DAEMON_ARGS',
	conf       => undef
};
my $facts = sub {
	my (%over) = @_;
	return {
		os                   => 'linux',
		root                 => 1,
		backend              => undef,
		backend_why          => 'none of netplan, NetworkManager, and ifupdown is there to drive',
		network              => {},
		management_interface => undef,
		lldp                 => { %{$lldpd}, %{ $over{lldp} // {} } },
		%over{ grep { $_ ne 'lldp' } keys(%over) },
	};
}; ## end $facts = sub
my $summaries = sub {
	my ($plan) = @_;
	return [ map { $_->{summary} } @{ $plan->{steps} } ];
};

my $plan = $C->plan( config => { lldp => { cdp => 1, system_name => 'web-01' } }, facts => $facts->() );
is_deeply(
	$summaries->($plan),
	[
		'write the LLDP settings to /etc/lldpd.d/dangernoodle.conf',
		'set DAEMON_ARGS to "-x -c" in /etc/default/lldpd',
		'enable lldpd at boot',
		'start lldpd'
	],
	'lldpd set up, CDP on, enabled, and started, with no backend needed'
);
is( $plan->{steps}[1]{content}, "# lldpd options\nDAEMON_ARGS=\"-x -c\"\n", 'the flags file edited a line at a time' );
is_deeply( $plan->{rollback_paths}, ['/etc/default/lldpd'], 'the edited flags file kept for rollback' );
is_deeply( $plan->{touches},        [],                     'no interface touched' );

$plan = $C->plan(
	config => { lldp => { system_name => 'web-01' } },
	facts  => $facts->(
		lldp => {
			enabled => 1,
			running => 1,
			conf    =>
				"# Managed by DangerNoodle, changes here are overwritten.\nconfigure system hostname web-01\n"
		}
	)
);
is_deeply( $summaries->($plan), [], 'already so, nothing done' );
$plan = $C->plan(
	config => { lldp => { system_name => 'web-02' } },
	facts  => $facts->( lldp => { enabled => 1, running => 1, conf => "old\n" } )
);
is_deeply(
	$summaries->($plan),
	[ 'write the LLDP settings to /etc/lldpd.d/dangernoodle.conf', 'restart lldpd' ],
	'changed while running, restarted'
);
is( $plan->{steps}[0]{name}, 'edit', 'an edit of the existing conf' );
$plan = $C->plan(
	config => { lldp => { enabled => 0 } },
	facts  => $facts->( lldp => { enabled => 1, running => 1, conf => "old\n" } )
);
is_deeply(
	$summaries->($plan),
	[ 'remove /etc/lldpd.d/dangernoodle.conf', 'stop and disable lldpd' ],
	'turned off, stopped, disabled, and its conf removed'
);
$plan = $C->plan(
	config => { lldp => { cdp => 1 } },
	facts  => $facts->( os => 'freebsd', backend => 'rcconf', lldp => { flags => '', flags_file => undef } )
);
is_deeply(
	[ map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} } ],
	[ 'sysrc lldpd_flags=-c', 'sysrc lldpd_enable=YES', 'service lldpd start' ],
	'FreeBSD, through sysrc, so the rc.conf backend can edit rc.conf too'
);

# refused
$plan = $C->plan( config => { lldp => {} }, facts => $facts->( backend => 'ifupdown', lldp => { installed => 0 } ) );
is_deeply(
	[ map { $_->{why} . ' ' . $_->{fail} } @{ $plan->{skipped} } ],
	['needs lldpd, which is not installed 1'],
	'no lldpd and no NetworkManager'
);
$plan = $C->plan(
	config => { lldp => { enabled => 0 } },
	facts  => $facts->( backend => 'ifupdown', lldp => { installed => 0 } )
);
is_deeply( $plan->{skipped}, [], 'off without lldpd is nothing to do' );
$plan = $C->plan(
	config => { interfaces => { eth0 => { dhcp => 1 } }, lldp => {} },
	facts  => $facts->()
);
is( $plan->{skipped}[0]{kind}, 'backend', 'interfaces still need a backend' );

# through NetworkManager
$plan = $C->plan(
	config => { lldp => { cdp => 1 } },
	facts  => $facts->( backend => "NetworkManager", lldp => { installed => 0 } )
);
is_deeply(
	[ map { $_->{why} } grep { $_->{kind} eq "lldp" } @{ $plan->{skipped} } ],
	[
		"cdp needs lldpd, as NetworkManager only listens",
		"NetworkManager only has LLDP set on the connections of the interfaces the config names, and it names none"
	],
	"NetworkManager, cdp refused"
);
my $nm_config = $C->can('normalize_config')
	->( { interfaces => { eth0 => { dhcp => 1 }, eth1 => { dhcp => 1 } }, lldp => { interfaces => ['eth0'] } } );
$nm_config->{lldp}{via} = 'NetworkManager';
my %pairs = map { $_->[0] => $_->[1] }
	@{ System::InvAndConf::Network::Config::NetworkManager::settings( $nm_config, 'eth0', [] ) };
is( $pairs{'connection.lldp'}, 'enable', 'NetworkManager, LLDP on a matching connection' );
%pairs = map { $_->[0] => $_->[1] }
	@{ System::InvAndConf::Network::Config::NetworkManager::settings( $nm_config, 'eth1', [] ) };
ok( !exists( $pairs{'connection.lldp'} ), 'not on one the patterns leave out' );
$nm_config->{lldp}{via} = 'lldpd';
%pairs = map { $_->[0] => $_->[1] }
	@{ System::InvAndConf::Network::Config::NetworkManager::settings( $nm_config, 'eth0', [] ) };
ok( !exists( $pairs{'connection.lldp'} ), 'left to lldpd where it is installed' );

# through systemd-networkd
is_deeply(
	$L->can('parse_networkctl_list')->(
		"  1 lo      loopback carrier  unmanaged\n  2 eth0    ether    routable configured\n  3 docker0 bridge   routable unmanaged\n  4 eth1    ether    routable configuring\n"
	),
	{ eth0 => 'configured', eth1 => 'configuring' },
	'networkctl list, the managed links'
);
is(
	$L->can('parse_networkctl_status')
		->("● 2: eth0\n    Network File: /run/systemd/network/10-netplan-eth0.network\n      State: routable\n"),
	'/run/systemd/network/10-netplan-eth0.network', 'networkctl status, its network file'
);
is( $L->can('parse_networkctl_status')->("● 3: docker0\n      State: routable (unmanaged)\n"),
	undef, 'no network file' );
my $networkd = {
	version => 252,
	links   => {
		eth0  => '/run/systemd/network/10-netplan-eth0.network',
		eth1  => '/etc/systemd/network/20-wired.network',
		bond0 => '/run/systemd/network/10-netplan-bond0.network'
	}
};
my $nd_facts
	= sub { return $facts->( backend => 'netplan', lldp => { installed => 0, networkd => $_[0] // $networkd } ) };
$plan = $C->plan( config => { lldp => { interfaces => [ 'eth*', 'eth3' ] } }, facts => $nd_facts->() );
is_deeply(
	$summaries->($plan),
	[
		'turn LLDP on for eth0 in /etc/systemd/network/10-netplan-eth0.network.d/dangernoodle-lldp.conf',
		'turn LLDP on for eth1 in /etc/systemd/network/20-wired.network.d/dangernoodle-lldp.conf',
		'reload systemd-networkd',
		'reconfigure eth0',
		'reconfigure eth1',
	],
	'networkd, a drop-in beside netplan\'s and a hand written .network file, then reconfigured'
);
is(
	$plan->{steps}[0]{content},
	"# Managed by DangerNoodle, changes here are overwritten.\n[Network]\nLLDP=yes\nEmitLLDP=yes\n",
	'listening for all neighbors and sending'
);
is_deeply( $plan->{touches}, [ 'eth0', 'eth1' ], 'reconfigured links touched' );
ok( !grep( { ( $_->{path} // '' ) =~ m{netplan/60-dangernoodle} } @{ $plan->{steps} } ),
	'a lldp only config leaves the netplan file alone' );
is_deeply(
	[ map { $_->{why} } grep { $_->{kind} eq 'lldp' } @{ $plan->{skipped} } ],
	['eth3 is not managed by systemd-networkd, so is left alone'],
	'an unmanaged interface named outright noted'
);
ok( !grep( { $_->{fail} } @{ $plan->{skipped} } ), 'without failing' );
$plan = $C->plan(
	config => { lldp => { interfaces => ['eth0'] } },
	facts  => $nd_facts->( { %{$networkd}, version => 239 } )
);
is_deeply(
	$summaries->($plan),
	[
		'turn LLDP on for eth0 in /etc/systemd/network/10-netplan-eth0.network.d/dangernoodle-lldp.conf',
		'reload systemd-networkd'
	],
	'systemd 239, no reconfigure'
);
like(
	( grep { $_->{kind} eq 'lldp' } @{ $plan->{skipped} } )[0]{why},
	qr/\Asystemd 239 has no networkctl reconfigure/,
	'and so noted'
);
make_path( $root . '/etc/systemd/network/10-netplan-eth0.network.d' );
open( $fh, '>', $root . '/etc/systemd/network/10-netplan-eth0.network.d/dangernoodle-lldp.conf' ) or die($OS_ERROR);
print $fh $L->can('networkd_dropin')->(1);
close($fh);
$plan = $C->plan( config => { lldp => { interfaces => ['eth0'] } }, facts => $nd_facts->() );
is_deeply( $summaries->($plan), [], 'already so, nothing done' );
$plan = $C->plan( config => { lldp => { interfaces => ['eth0'], enabled => 0 } }, facts => $nd_facts->() );
is( $plan->{steps}[0]{content}, $L->can('networkd_dropin')->(0), 'turned off, both no' );
is( $plan->{steps}[0]{name},    'edit',                          'an edit of the drop-in there' );
$plan = $C->plan( config => { lldp => { system_name => 'web-01' } }, facts => $nd_facts->() );
is_deeply(
	[ map { $_->{why} . ' ' . $_->{fail} } grep { $_->{kind} eq 'lldp' } @{ $plan->{skipped} } ],
	['system_name needs lldpd, as systemd-networkd sends the hostname, no VLANs, and has no CDP 1'],
	'networkd, system_name refused'
);
$plan = $C->plan( config => { lldp => { vlans => ['*.100'] } }, facts => $nd_facts->() );
is_deeply(
	[ map { $_->{why} . ' ' . $_->{fail} } grep { $_->{kind} eq 'lldp' } @{ $plan->{skipped} } ],
	['vlans needs lldpd, as systemd-networkd sends the hostname, no VLANs, and has no CDP 1'],
	'networkd, vlans refused'
);
# a .network file shared by links, its drop-in planned once for them all,
# and refused if a link sharing it is not selected
{
	make_path( $root . '/etc/systemd/network/80-dhcp.network.d' );
	open( my $shared_fh, '>', $root . '/etc/systemd/network/80-dhcp.network.d/dangernoodle-lldp.conf' )
		or die($OS_ERROR);
	print $shared_fh $L->can('networkd_dropin')->(0);
	close($shared_fh);
	my $shared = {
		version => 252,
		links   => { map { $_ => '/etc/systemd/network/80-dhcp.network' } qw(eth0 eth1) }
	};
	my $both = $C->plan( config => { lldp => { interfaces => ['eth*'] } }, facts => $nd_facts->($shared) );
	is_deeply(
		$summaries->($both),
		[
			'turn LLDP on for eth0, eth1 in /etc/systemd/network/80-dhcp.network.d/dangernoodle-lldp.conf',
			'reload systemd-networkd',
			'reconfigure eth0',
			'reconfigure eth1',
		],
		'a shared .network file, one edit for both'
	);
	my $one = $C->plan( config => { lldp => { interfaces => ['eth0'] } }, facts => $nd_facts->($shared) );
	is_deeply( $summaries->($one), [], 'only one of them selected, nothing done' );
	is_deeply(
		[
			map  { $_->{name} . ': ' . $_->{why} . ' ' . $_->{fail} }
			grep { $_->{kind} eq 'lldp' } @{ $one->{skipped} }
		],
		[
			'eth0: shares a .network file with eth1, which interfaces does not select, so /etc/systemd/network/80-dhcp.network.d/dangernoodle-lldp.conf would change them too 1'
		],
		'refused, failing'
	);
}
is( $L->via( { installed => 0, networkd => $networkd }, 'NetworkManager' ),
	'NetworkManager', 'NetworkManager before networkd as the backend' );

done_testing;
