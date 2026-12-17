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
use System::InvAndConf::Network::Config::priv_flags;

my $C = 'System::InvAndConf::Network::Config';
my $P = 'System::InvAndConf::Network::Config::priv_flags';

# checking
is_deeply(
	[
		$C->check_config(
			{
				interfaces =>
					{ eth0 => { link => { priv_flags => { 'disable-fw-lldp' => 1, LinkPolling => 'off' } } } },
				lldp => { firmware_agent => 0 }
			}
		)
	],
	[],
	'fine private flags and firmware_agent'
);
is_deeply(
	[
		$C->check_config(
			{
				interfaces => { eth0 => { link => { priv_flags => { 'bad flag' => 'on', MFP => 'maybe' } } } },
				lldp       => { firmware_agent => 'maybe' }
			}
		)
	],
	[
		'firmware_agent of lldp is not true or false',
		'link private flag MFP must be on or off of eth0',
		'link private flag "bad flag" is not a flag name of eth0',
	],
	'bad private flags and firmware_agent'
);
is_deeply(
	[ $C->check_config( { interfaces => { eth0 => { link => { priv_flags => ['MFP'] } } } } ) ],
	['link priv_flags must be a hash of private flag names to on or off of eth0'],
	'private flags not a hash'
);
is_deeply(
	$C->can('normalize_link')->( { priv_flags => { LinkPolling => 'yes', 'disable-fw-lldp' => 0 } } ),
	{ priv_flags => { LinkPolling => 'on', 'disable-fw-lldp' => 'off' } },
	'private flag names keep their case'
);
is( $C->can('normalize_config')->( { lldp => { firmware_agent => 'no' } } )->{lldp}{firmware_agent},
	0, 'firmware_agent normalized' );

# helpers
is( $P->can('firmware_value')->( 'disable-fw-lldp', 0 ), 'on',  'i40e agent off is the disable flag on' );
is( $P->can('firmware_value')->( 'fw-lldp-agent',   0 ), 'off', 'ice agent off' );
is( $P->can('firmware_value')->( 'fw_lldp',         1 ), 'on',  'ixl agent on' );
is(
	$P->can('rules_file')->( 'eth0', { 'disable-fw-lldp' => 'on', MFP => 'off' }, '/usr/sbin/ethtool' ),
	"# Managed by DangerNoodle, changes here are overwritten.\n"
		. 'ACTION=="add", SUBSYSTEM=="net", NAME=="eth0", RUN+="/usr/sbin/ethtool --set-priv-flags eth0 MFP off disable-fw-lldp on"'
		. "\n"
		. 'ACTION=="add", SUBSYSTEM=="net", NAME=="", KERNEL=="eth0", RUN+="/usr/sbin/ethtool --set-priv-flags eth0 MFP off disable-fw-lldp on"'
		. "\n",
	'udev rule, by the name given or the kernel one'
);

my $root = tempdir( CLEANUP => 1 );
make_path( $root . '/etc' );
local $System::InvAndConf::Util::ROOT = $root;

my $network = sub {
	my (%flags) = @_;
	return {
		interfaces => [
			{ name => 'eth0',  kind => 'physical', driver => 'i40e' },
			{ name => 'eth1',  kind => 'physical', driver => 'ice' },
			{ name => 'eth2',  kind => 'physical', driver => 'igb' },
			{ name => 'bond0', kind => 'bond',     driver => undef },
		],
		link_settings => [
			{
				interface => 'eth0',
				group     => 'priv_flag',
				name      => 'disable-fw-lldp',
				value     => $flags{eth0} // 'off'
			},
			{ interface => 'eth0', group => 'priv_flag', name => 'MFP',             value => 'off' },
			{ interface => 'eth1', group => 'priv_flag', name => 'fw-lldp-agent',   value => $flags{eth1} // 'on' },
			{ interface => 'eth2', group => 'feature',   name => 'rx-checksumming', value => 'on' },
		],
	};
}; ## end $network = sub
my $facts = sub {
	my (%over) = @_;
	return {
		os                   => 'linux',
		root                 => 1,
		backend              => undef,
		backend_why          => 'none of netplan, NetworkManager, and ifupdown is there to drive',
		network              => $network->(),
		management_interface => undef,
		lldp                 => { installed => 1, enabled => 1, running => 1, conf => undef, flags => '' },
		%over,
	};
}; ## end $facts = sub
my $mine = sub {
	my ($plan) = @_;
	return [ grep { $_->{kind} eq 'priv_flag' } @{ $plan->{steps} } ];
};
my $skipped = sub {
	my ($plan) = @_;
	return [
		map  { $_->{name} . ': ' . $_->{why} . ( $_->{fail} ? ' (fail)' : '' ) }
		grep { $_->{kind} eq 'priv_flag' } @{ $plan->{skipped} }
	];
};

# firmware_agent through the lldp key on Linux
my $plan = $C->plan( config => { lldp => { firmware_agent => 0 } }, facts => $facts->() );
is_deeply(
	[ map { $_->{summary} } @{ $mine->($plan) } ],
	[
		'set the private flags of eth0, disable-fw-lldp on',
		'keep the private flags of eth0 in /etc/udev/rules.d/90-dangernoodle-lldp-eth0.rules',
		'set the private flags of eth1, fw-lldp-agent off',
		'keep the private flags of eth1 in /etc/udev/rules.d/90-dangernoodle-lldp-eth1.rules',
	],
	'each Intel agent turned off by its own flag, others left alone'
);
is( $plan->{steps}[0]{kind}, 'priv_flag', 'before lldpd is started' );
is_deeply(
	$mine->($plan)->[0]{command},
	[ 'ethtool', '--set-priv-flags', 'eth0', 'disable-fw-lldp', 'on' ],
	'the ethtool command'
);
is_deeply( $plan->{touches}, [ 'eth0', 'eth1' ], 'those interfaces are touched' );
ok( grep( { join( ' ', @{$_} ) eq 'ethtool --set-priv-flags eth0 disable-fw-lldp off' } @{ $plan->{reapply} } ),
	'a rollback turns the agent back on' );
is_deeply( $skipped->($plan), [], 'nothing noted' );

# already so, with the rule in place
make_path( $root . '/etc/udev/rules.d' );
foreach my $pair ( [ eth0 => { 'disable-fw-lldp' => 'on' } ], [ eth1 => { 'fw-lldp-agent' => 'off' } ] ) {
	open( my $fh, '>', $root . '/etc/udev/rules.d/90-dangernoodle-lldp-' . $pair->[0] . '.rules' ) or die($OS_ERROR);
	print $fh $P->can('rules_file')->( $pair->[0], $pair->[1], '/usr/sbin/ethtool' );
	close($fh);
}
$plan = $C->plan(
	config => { lldp => { firmware_agent => 0 } },
	facts  => $facts->( network => $network->( eth0 => 'on', eth1 => 'off' ) )
);
is_deeply( $mine->($plan),   [], 'already so, nothing to do' );
is_deeply( $plan->{touches}, [], 'nothing touched' );

# only the interfaces lldp matches, and a named one without an agent noted
$plan = $C->plan(
	config => { lldp => { firmware_agent => 1, interfaces => [ 'eth1', 'eth2', 'eth9' ] } },
	facts  => $facts->()
);
is_deeply(
	[ map { $_->{summary} } @{ $mine->($plan) } ],
	['keep the private flags of eth1 in /etc/udev/rules.d/90-dangernoodle-lldp-eth1.rules'],
	'eth1 already has it on, so only its rule changes, eth0 not matched'
);
is_deeply(
	$skipped->($plan),
	[
		'eth9: is not there, so its firmware LLDP agent is left alone',
		'eth2: has no firmware LLDP agent, so firmware_agent of lldp is left alone',
	],
	'named ones without an agent noted, not failed'
);

# link priv_flags, through the planning state, as a backend is needed
my $state = sub {
	my ( $config, %over ) = @_;
	my $normal = $C->can('normalize_config')->($config);
	return {
		plan   => { skipped => [], touches => [], reapply => [], rollback_paths => [] },
		facts  => $facts->(%over),
		config => $normal,
		steps  => []
	};
}; ## end $state = sub
my $link_state = $state->(
	{
		interfaces => {
			eth0  => { link => { priv_flags => { 'disable-fw-lldp' => 'off', MFP => 'on', 'no-such' => 'on' } } },
			bond0 => { kind => 'bond', members => ['eth2'], link => { priv_flags => { MFP => 'on' } } },
		},
		lldp => { firmware_agent => 0 },
	}
);
$P->plan( $link_state, networking => 1 );
is_deeply(
	[ map { $_->{summary} } @{ $mine->( { steps => $link_state->{steps} } ) } ],
	[
		'set the private flags of eth0, MFP on',
		'keep the private flags of eth0 in /etc/udev/rules.d/90-dangernoodle-link-eth0.rules',
		'set the private flags of eth1, fw-lldp-agent off',
	],
	'link flags set, the flag it does not have left out, eth1 kept by its rule already'
);
is_deeply(
	$skipped->( $link_state->{plan} ),
	[
		'bond0: private flags are only for physical interfaces',
		'eth0: its link sets disable-fw-lldp, so firmware_agent of lldp is left alone',
		'eth0: has no private flag no-such (fail)',
	],
	'non-physical noted, the link wins over firmware_agent, a missing flag fails'
);
like(
	$link_state->{steps}[1]{content},
	qr/--set-priv-flags eth0 MFP on disable-fw-lldp off"/,
	'the rule keeps every wanted flag, not only the changed'
);
my $lldp_only = $state->( { interfaces => { eth0 => { link => { priv_flags => { MFP => 'on' } } } } } );
$P->plan( $lldp_only, networking => 0 );
is_deeply( $lldp_only->{steps}, [], 'link flags left alone when not networking' );

# FreeBSD
my $freebsd_network = {
	interfaces => [
		{ name => 'ice0', kind => 'physical', driver => 'ice' },
		{ name => 'ixl0', kind => 'physical', driver => 'ixl' },
		{ name => 'igb0', kind => 'physical', driver => 'igb' },
	],
	link_settings => [
		{ interface => 'ice0', group => 'priv_flag', name => 'fw_lldp_agent', value => 'on' },
		{ interface => 'ixl0', group => 'priv_flag', name => 'fw_lldp',       value => 'off' },
	],
};
open( my $conf_fh, '>', $root . '/etc/sysctl.conf' ) or die($OS_ERROR);
print $conf_fh "kern.ipc.somaxconn=4096\n";
close($conf_fh);
$plan = $C->plan(
	config => { lldp => { firmware_agent => 0 } },
	facts  => $facts->( os => 'freebsd', backend => 'rcconf', network => $freebsd_network )
);
is_deeply(
	[ map { $_->{summary} } @{ $mine->($plan) } ],
	[ 'set dev.ice.0.fw_lldp_agent to 0', 'keep the private flags in /etc/sysctl.conf' ],
	'FreeBSD, through sysctl, ixl0 already off'
);
is(
	$mine->($plan)->[1]{content},
	"kern.ipc.somaxconn=4096\ndev.ice.0.fw_lldp_agent=0\ndev.ixl.0.fw_lldp=0\n",
	'sysctl.conf keeps both, the rest left alone'
);
ok( grep( { join( ' ', @{$_} ) eq 'sysctl dev.ice.0.fw_lldp_agent=1' } @{ $plan->{reapply} } ),
	'a rollback turns it back on' );

my $freebsd_state = $state->(
	{ interfaces => { ice0 => { link => { priv_flags => { MFP => 'on' } } } } },
	os      => 'freebsd',
	backend => 'rcconf',
	network => $freebsd_network
);
$P->plan( $freebsd_state, networking => 1 );
is_deeply(
	$skipped->( $freebsd_state->{plan} ),
	['ice0: has no private flag MFP with a known sysctl (fail)'],
	'FreeBSD refuses a flag it has no sysctl for'
);

done_testing();
