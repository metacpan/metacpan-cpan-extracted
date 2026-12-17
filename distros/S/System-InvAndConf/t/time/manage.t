#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use File::Slurp qw(read_file);
use JSON        ();
use System::InvAndConf::Time::Config;
use System::InvAndConf::Test qw(plan_ok);

require( $Bin . '/lib_fixtures.pl' );

no warnings qw(redefine once);

my $M = 'System::InvAndConf::Time::Config';

# config checks
is_deeply( [ $M->check_config( {} ) ], [], 'empty config' );
is_deeply(
	[
		$M->check_config(
			{
				timezone            => '../etc/passwd',
				rtc_local           => [],
				daemon              => 'ntpdate',
				servers             => [ 'bad host!', 'ntp1.example.com' ],
				pools               => 'pool.ntp.org',
				other               => 1,
				allow_daemon_change => 'yes',
			}
		)
	],
	[
		'unknown key "other", only timezone, rtc_local, daemon, servers, pools, and allow_daemon_change',
		'allow_daemon_change is not true or false',
		'rtc_local is not true or false',
		'timezone "../etc/passwd" is not a zone name, such as America/Chicago',
		'daemon "ntpdate" is not chrony, ntpd, ntpsec, openntpd, or timesyncd',
		'server "bad host!" is not a host name or address',
		'pools is not an array of names',
	],
	'config errors'
);
is_deeply(
	[ $M->check_config( { servers => [], pools => [] } ) ],
	['servers and pools are empty, leaving nothing to sync from'],
	'nothing to sync from'
);
# a string such as no would be true, putting the clock on local time
foreach my $string (qw(no false)) {
	is_deeply(
		[ $M->check_config( { rtc_local => $string } ) ],
		['rtc_local is not true or false'],
		'rtc_local of ' . $string
	);
}
foreach my $flag ( 0, 1, JSON::true() ) {
	is_deeply( [ $M->check_config( { rtc_local => $flag } ) ], [], 'rtc_local of ' . $flag );
}
is( $M->can('valid_zone')->('America/Argentina/Buenos_Aires'), 1, 'zone' );
is( $M->can('valid_server')->('2001:db8::123'),                1, 'IPv6 server' );

# sources
my $block = $M->can('sources_block')->( 'chrony', ['ntp1.example.com'], ['pool.ntp.org'] );
is(
	$block,
	"# BEGIN DangerNoodle time servers, changes here are overwritten\nserver ntp1.example.com iburst\npool pool.ntp.org iburst\n# END DangerNoodle time servers\n",
	'chrony block'
);
like(
	$M->can('sources_block')->( 'openntpd', ['ntp1.example.com'], ['pool.ntp.org'] ),
	qr/^servers pool.ntp.org$/m,
	'OpenNTPD pools'
);
my $chrony_conf
	= "pool 2.debian.pool.ntp.org iburst\nsourcedir /run/chrony-dhcp\n# server 192.0.2.9\nserver 192.0.2.1\ndriftfile /var/lib/chrony/chrony.drift\n";
my $replaced = $M->can('replace_sources')->( $chrony_conf, $block );
is(
	$replaced,
	$block . "sourcedir /run/chrony-dhcp\n# server 192.0.2.9\ndriftfile /var/lib/chrony/chrony.drift\n",
	'sources replaced where the first was, comments left'
);
is( $M->can('replace_sources')->( $replaced, $block ), $replaced, 'the block found again' );
is( $M->can('replace_sources')->( "driftfile /x\n", $block ), "driftfile /x\n" . $block, 'block added at the end' );

# planning, facts as found on a Debian host with chrony
my $root
	= fake_root( { '/usr/share/zoneinfo/America/Chicago' => 'TZif chicago', '/usr/share/zoneinfo/UTC' => 'TZif utc' } );
local $System::InvAndConf::Util::ROOT = $root;
my $facts_for = sub {
	my (%extra) = @_;
	return {
		os      => 'linux',
		root    => 1,
		systemd => 1,
		zone    => { timezone => 'UTC', rtc_local => 0 },
		daemon  => 'chrony',
		states  => {
			chrony    => { name => 'chrony', service => 'chrony.service', running => 1, enabled => 1 },
			timesyncd =>
				{ name => 'timesyncd', service => 'systemd-timesyncd.service', running => 0, enabled => 0 },
		},
		configs => {
			chrony    => { path => '/etc/chrony/chrony.conf',                         text => $chrony_conf },
			timesyncd => { path => '/etc/systemd/timesyncd.conf.d/dangernoodle.conf', text => undef },
		},
		%extra,
	};
}; ## end $facts_for = sub
# allow_daemon_change goes in the config, the rest to plan
my $plan_of = sub {
	my ( $config, %opts ) = @_;
	$config = { %{$config} };
	$config->{allow_daemon_change} = delete( $opts{allow_daemon_change} ) if exists( $opts{allow_daemon_change} );
	my $made = $M->plan( config => $config, facts => delete( $opts{facts} ) // $facts_for->(), %opts );
	plan_ok( $made, 'the plan is well formed' );
	return $made;
};
my $summaries = sub {
	return [ map { $_->{summary} } @{ $_[0]{steps} } ];
};

my $plan = $plan_of->( { timezone => 'America/Chicago', rtc_local => 1, servers => ['ntp1.example.com'] } );
is_deeply( $plan->{skipped}, [], 'nothing refused' );
is_deeply(
	$summaries->($plan),
	[
		'set the timezone to America/Chicago',
		'keep the hardware clock in local time',
		'set the servers in /etc/chrony/chrony.conf',
		'restart chrony.service',
	],
	'timezone, clock, servers, restart'
);
is_deeply( $plan->{steps}[0]{command}, [ 'timedatectl', 'set-timezone',  'America/Chicago' ], 'timedatectl' );
is_deeply( $plan->{steps}[1]{command}, [ 'timedatectl', 'set-local-rtc', 1 ],                 'set-local-rtc' );
like( $plan->{steps}[2]{content}, qr/^server ntp1.example.com iburst$/m, 'servers written' );
unlike( $plan->{steps}[2]{content}, qr/debian.pool/, 'the old pool gone' );
is( $plan->{steps}[3]{needs}, 'servers', 'the restart waits on the config' );
is( $plan->{steps}[2]{group}, 'servers', 'which is the servers group' );

$plan = $plan_of->( { timezone => 'UTC', rtc_local => 0, daemon => 'chrony' } );
is_deeply( [ $summaries->($plan), $plan->{skipped} ], [ [], [] ], 'already so, nothing to do' );

$plan = $plan_of->( { timezone => 'Mars/Olympus' } );
is_deeply( $plan->{skipped},
	[ { kind => 'timezone', name => 'Mars/Olympus', why => 'not in /usr/share/zoneinfo', fail => 1 } ],
	'unknown zone' );

# switching daemons
$plan = $plan_of->( { daemon => 'timesyncd', servers => ['ntp1.example.com'] } );
is_deeply(
	$plan->{skipped},
	[
		{
			kind => 'daemon',
			name => 'timesyncd',
			why  => 'would start systemd-timesyncd.service and stop chrony.service, which needs allow_daemon_change',
			fail => 1
		}
	],
	'switching needs allow_daemon_change'
);
is_deeply(
	$summaries->($plan),
	['set the servers in /etc/systemd/timesyncd.conf.d/dangernoodle.conf'],
	'the config still written'
);
$plan = $plan_of->(
	{ daemon => 'timesyncd', servers => ['ntp1.example.com'], pools => ['pool.ntp.org'] },
	allow_daemon_change => 1
);
is_deeply(
	$summaries->($plan),
	[
		'set the servers in /etc/systemd/timesyncd.conf.d/dangernoodle.conf',
		'enable and start systemd-timesyncd.service',
		'stop and disable chrony.service',
	],
	'switched, config then start then stop'
);
is(
	$plan->{steps}[0]{content},
	"# Managed by DangerNoodle, changes here are overwritten.\n[Time]\nNTP=\nNTP=ntp1.example.com pool.ntp.org\n",
	'timesyncd drop-in'
);
is_deeply( $plan->{steps}[1]{command}, [ 'systemctl', 'enable',  '--now', 'systemd-timesyncd.service' ], 'started' );
is_deeply( $plan->{steps}[2]{command}, [ 'systemctl', 'disable', '--now', 'chrony.service' ],            'stopped' );

# two running, the one wanted kept
$plan = $plan_of->(
	{ daemon => 'chrony' },
	allow_daemon_change => 1,
	facts               => $facts_for->(
		states => {
			%{ $facts_for->()->{states} },
			timesyncd => { name => 'timesyncd', service => 'systemd-timesyncd.service', running => 1, enabled => 1 }
		}
	)
);
is_deeply( $summaries->($plan), ['stop and disable systemd-timesyncd.service'], 'the other one stopped' );

# not installed
$plan = $plan_of->( { daemon => 'openntpd' }, allow_daemon_change => 1 );
is( $plan->{skipped}[0]{why}, 'not installed, install it via System::InvAndConf::Packages::Config', 'not installed' );
$plan = $plan_of->( { servers => ['ntp1.example.com'] }, facts => $facts_for->( daemon => undef, states => {} ) );
is( $plan->{skipped}[0]{why}, 'no time daemon to give them to, set daemon', 'no daemon for the servers' );
$plan = $plan_of->( { daemon => 'chrony' }, facts => $facts_for->( systemd => 0 ) );
is( $plan->{skipped}[0]{why}, 'only systemd and FreeBSD services are set up', 'not systemd' );

# Linux without systemd, files
$plan = $plan_of->( { timezone => 'America/Chicago', rtc_local => 1 }, facts => $facts_for->( systemd => 0 ) );
is_deeply(
	[ map { [ $_->{name}, $_->{path}, $_->{target} // $_->{content} ] } @{ $plan->{steps} } ],
	[
		[ 'symlink', '/etc/localtime', '/usr/share/zoneinfo/America/Chicago' ],
		[ 'write',   '/etc/adjtime',   "0.0 0 0.0\n0\nLOCAL\n" ],
	],
	'without systemd, a link and adjtime'
);
{
	make_path( $root . '/etc' );
	write_file( $root . '/etc/adjtime', "0.012 1700000000 0.0\n" );
	$plan = $plan_of->( { rtc_local => 1 }, facts => $facts_for->( systemd => 0 ) );
	is( $plan->{steps}[0]{content}, "0.012 1700000000 0.0\n0\nLOCAL\n", 'a one line adjtime gets 0 as its second' );
	unlink( $root . '/etc/adjtime' );
}

# FreeBSD
my $freebsd = sub {
	return $facts_for->(
		os      => 'freebsd',
		systemd => 0,
		daemon  => 'ntpd',
		states  => {
			ntpd   => { name => 'ntpd',   service => 'ntpd',    running => 1, enabled => 1 },
			chrony => { name => 'chrony', service => 'chronyd', running => 0, enabled => 0 }
		},
		configs => {
			ntpd => {
				path => '/etc/ntp.conf',
				text =>
					"pool 0.freebsd.pool.ntp.org iburst\nrestrict default limited kod nomodify notrap noquery nopeer\n"
			},
			chrony => { path => '/usr/local/etc/chrony.conf', text => undef }
		},
		@_
	);
}; ## end $freebsd = sub
$plan = $plan_of->(
	{ timezone => 'America/Chicago', rtc_local => 1, pools => ['pool.example.com'] },
	facts => $freebsd->()
);
is_deeply(
	[ map { [ $_->{name}, $_->{path} // join( ' ', @{ $_->{command} } ) ] } @{ $plan->{steps} } ],
	[
		[ 'write',   '/etc/localtime' ],
		[ 'write',   '/var/db/zoneinfo' ],
		[ 'write',   '/etc/wall_cmos_clock' ],
		[ 'edit',    '/etc/ntp.conf' ],
		[ 'restart', 'service ntpd restart' ],
	],
	'FreeBSD, zone copied, wall_cmos_clock, ntp.conf'
);
is( $plan->{steps}[0]{content}, 'TZif chicago', 'the zone file copied' );
like(
	$plan->{steps}[3]{content},
	qr/\A# BEGIN DangerNoodle time servers, changes here are overwritten\npool pool.example.com iburst\n/,
	'ntp.conf pool'
);
$plan = $plan_of->( { daemon => 'chrony' }, allow_daemon_change => 1, facts => $freebsd->() );
is_deeply(
	[ map { join( ' ', @{ $_->{command} } ) } @{ $plan->{steps} } ],
	[ 'sysrc chronyd_enable=YES', 'service chronyd start', 'service ntpd onestop', 'sysrc ntpd_enable=NO' ],
	'FreeBSD switching via sysrc and service'
);
is_deeply(
	[ map { $_->{group} // $_->{needs} } @{ $plan->{steps} } ],
	[ 'daemon', 'daemon', 'daemon', 'daemon' ],
	'the new one its own group, the old stopped only if it came up'
);
$plan = $plan_of->(
	{ daemon => 'chrony', pools => ['pool.example.com'] },
	allow_daemon_change => 1,
	facts               => $freebsd->(
		states => {
			ntpd   => { name => 'ntpd',   service => 'ntpd',    running => 0, enabled => 0 },
			chrony => { name => 'chrony', service => 'chronyd', running => 1, enabled => 0 }
		}
	)
);
is_deeply(
	[ map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} } ],
	[ 'sysrc chronyd_enable=YES', 'service chronyd restart' ],
	'running but not enabled, enabled and restarted for the new servers'
);
$plan = $plan_of->( { rtc_local => 0 }, facts => $freebsd->( zone => { timezone => 'UTC', rtc_local => 1 } ) );
is_deeply(
	[ map { [ $_->{name}, $_->{path} ] } @{ $plan->{steps} } ],
	[ [ 'delete', '/etc/wall_cmos_clock' ] ],
	'FreeBSD back to UTC'
);

# ntpsec and ntpd told apart
my $ntpsec = $facts_for->(
	daemon => 'ntpd',
	states => { ntpd => { name => 'ntpsec', service => 'ntpsec.service', running => 1, enabled => 1 } }
);
is(
	$plan_of->( { daemon => 'ntpd' }, facts => $ntpsec )->{skipped}[0]{why},
	'not installed, ntpsec is, set daemon to ntpsec or install it via System::InvAndConf::Packages::Config',
	'ntpd asked, ntpsec there'
);
is_deeply( $plan_of->( { daemon => 'ntpsec' }, facts => $ntpsec )->{skipped}, [], 'ntpsec asked, ntpsec there' );

# dry run and root
$plan = $plan_of->( { timezone => 'America/Chicago' }, dry_run => 1, facts => $facts_for->( root => 0 ) );
is_deeply( [ scalar( @{ $plan->{steps} } ), scalar( @{ $plan->{not_run} } ) ], [ 0, 1 ], 'dry run' );
ok( !eval { $plan_of->( {}, facts => $facts_for->( root => 0 ) ); 1 }, 'not root' );

# applying, files for real and commands mocked
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/usr/share/zoneinfo/America/Chicago' => 'TZif chicago',
			'/etc/chrony/chrony.conf'             => $chrony_conf,
			'/etc/localtime'                      => 'TZif old',
		}
	);
	my @ran;
	local *System::InvAndConf::Steps::run_step
		= sub { push( @ran, join( ' ', @{ $_[0]{command} } ) ); return ( 0, '' ) };
	$plan = $plan_of->( { timezone => 'America/Chicago' }, facts => $facts_for->( systemd => 0 ) );
	my $applied = $M->apply($plan);
	is( $applied->{ok}, 1, 'applied' );
	$applied = $M->apply( $plan_of->( { servers => ['ntp1.example.com'] } ) );
	is( $applied->{ok}, 1, 'servers applied' );
	is_deeply( \@ran, ['systemctl restart chrony.service'], 'restarted' );
	is(
		readlink( $System::InvAndConf::Util::ROOT . '/etc/localtime' ),
		'/usr/share/zoneinfo/America/Chicago',
		'localtime linked'
	);
	like(
		scalar( read_file( $System::InvAndConf::Util::ROOT . '/etc/chrony/chrony.conf' ) ),
		qr/^server ntp1.example.com iburst$/m,
		'chrony.conf written'
	);

	# the config changed since the plan, so the restart is not run
	@ran     = ();
	$plan    = $plan_of->( { servers => ['ntp2.example.com'] } );
	$applied = $M->apply($plan);
	is( $applied->{ok}, 0, 'config changed since the plan' );
	like( $applied->{steps}[1]{output}, qr/not done, as servers, which it needs, failed/, 'restart not run' );
	is_deeply( \@ran, [], 'nothing run' );
}

# facts
{
	local $System::InvAndConf::Util::ROOT
		= fake_root( { '/etc/chrony/chrony.conf' => $chrony_conf, '/run/systemd/system/x' => '' } );
	local *System::InvAndConf::Time::Inventory::Sync::daemon_states
		= sub { return { chrony => { name => 'chrony', service => 'chrony.service', running => 1, enabled => 1 } } };
	local *System::InvAndConf::Util::run_command_status = sub { return ( undef, -1 ) };
	my $facts = $M->facts( os => 'linux' );
	is( $facts->{daemon},                   'chrony',                  'facts, daemon' );
	is( $facts->{systemd},                  1,                         'facts, systemd' );
	is( $facts->{configs}{chrony}{path},    '/etc/chrony/chrony.conf', 'facts, chrony config' );
	is( $facts->{configs}{chrony}{text},    $chrony_conf,              'facts, its text' );
	is( $facts->{configs}{timesyncd}{text}, undef,                     'facts, no timesyncd drop-in' );
	is_deeply( [ keys( %{ $facts->{states} } ) ], ['chrony'], 'facts, only the daemons installed' );

	# from the real facts, a daemon not installed is refused, not started
	my $plan = $M->plan(
		os     => 'linux',
		config => { daemon => 'ntpd', allow_daemon_change => 1 },
		facts  => { %{$facts}, root => 1 }
	);
	is_deeply( [ map { $_->{summary} } @{ $plan->{steps} } ], [], 'nothing done for a daemon not installed' );
	is_deeply(
		[ map { [ $_->{why}, $_->{fail} ] } @{ $plan->{skipped} } ],
		[ [ 'not installed, install it via System::InvAndConf::Packages::Config', 1 ] ],
		'refused as not installed'
	);
}

done_testing;
