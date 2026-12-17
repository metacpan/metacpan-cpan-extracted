#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Time::Inventory::Sync;
use System::InvAndConf::Time::Inventory::Sync::Chrony;
use System::InvAndConf::Time::Inventory::Sync::NTPd;
use System::InvAndConf::Time::Inventory::Sync::OpenNTPD;
use System::InvAndConf::Time::Inventory::Sync::Timesyncd;

require( $Bin . '/lib_fixtures.pl' );

no warnings 'redefine';

my $C = 'System::InvAndConf::Time::Inventory::Sync::Chrony';
my $N = 'System::InvAndConf::Time::Inventory::Sync::NTPd';
my $O = 'System::InvAndConf::Time::Inventory::Sync::OpenNTPD';
my $T = 'System::InvAndConf::Time::Inventory::Sync::Timesyncd';

# commands, as 'name args', to their output and exit code
my %commands;
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );

# chrony
is_deeply(
	$C->can('parse_tracking')->( fixture('chronyc-tracking-n.txt') ),
	{ reference_id => 'C0000201', reference => '192.0.2.1', stratum => 2, leap => 'Normal', synced => 1 },
	'chrony tracking'
);
is_deeply(
	$C->can('parse_tracking')->( fixture('chronyc-tracking-unsynced.txt') ),
	{ reference_id => '00000000', reference => undef, stratum => 0, leap => 'Not synchronised', synced => 0 },
	'chrony tracking, not synced'
);
is_deeply( $C->can('parse_tracking')->(''), {}, 'chrony tracking, empty' );
my $chrony_sources = $C->can('parse_sources')
	->( fixture('chronyc-sources-n.txt') . "#,*,PHC0,0,3,377,5,0.0,0.0,0.0\n=,?,192.0.2.50,3,6,0,-,0,0,0\n" );
is( scalar( @{$chrony_sources} ), 6, 'chrony sources' );
is_deeply(
	[ map { $_->{name} } grep { $_->{selected} } @{$chrony_sources} ],
	[ '192.0.2.1', 'PHC0' ],
	'chrony selected'
);
is_deeply( [ map { $_->{kind} // 'server' } @{$chrony_sources}[ 4, 5 ] ], [ 'refclock', 'peer' ], 'chrony kinds' );
is( $C->can('parse_version')->("chronyc (chrony) version 4.6.1 (+READLINE)\n"), '4.6.1', 'chrony version' );

{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/chrony/chrony.conf'            => fixture('chrony/chrony.conf'),
			'/etc/chrony/conf.d/peers.conf'      => fixture('chrony/conf.d/peers.conf'),
			'/etc/chrony/sources.d/site.sources' => fixture('chrony/sources.d/site.sources'),
			'/etc/chrony/sources.d/README'       => fixture('chrony/sources.d/README'),
			'/etc/chrony/extra-time.conf'        => fixture('chrony/extra-time.conf'),
			'/etc/chrony/extra-refclock.conf'    => fixture('chrony/extra-refclock.conf'),
			'/run/chrony-dhcp/eth0.sources'      => fixture('chrony/dhcp/eth0.sources'),
		}
	);
	is_deeply(
		$C->configured( os => 'linux' ),
		[
			{ name => '2.debian.pool.ntp.org', kind => 'pool' },
			{ name => '192.0.2.53',            kind => 'server' },
			{ name => 'ntp.example.com',       kind => 'server' },
			{ name => '192.0.2.50',            kind => 'peer' },
			{ name => 'time.example.com',      kind => 'server' },
		],
		'chrony config, with includes, confdir, and sourcedirs'
	);
	is_deeply( $C->configured( os => 'freebsd' ), [], 'chrony config, none on FreeBSD' );
}

%commands = (
	'chronyc -c -n tracking' => [ fixture('chronyc-tracking-n.txt'),  0 ],
	'chronyc -c -N tracking' => [ fixture('chronyc-tracking-N.txt'),  0 ],
	'chronyc -c -n sources'  => [ fixture('chronyc-sources-n.txt'),   0 ],
	'chronyc -c -N sources'  => [ fixture('chronyc-sources-N.txt'),   0 ],
	'chronyc -v'             => [ "chronyc (chrony) version 4.6.1\n", 0 ],
);
my $chrony = $C->live;
is( $chrony->{reference},         '2.debian.pool.ntp.org', 'chrony live reference, by name' );
is( $chrony->{reference_address}, '192.0.2.1',             'chrony live reference address' );
is( $chrony->{named},             1,                       'chrony live named' );
is_deeply(
	[ map { $_->{name} . '=' . $_->{address} } @{ $chrony->{sources} } ],
	[ map { '2.debian.pool.ntp.org=192.0.2.' . $_ } 2, 3, 1, 4 ],
	'chrony live sources, names and addresses'
);
delete( $commands{'chronyc -c -N sources'} );
delete( $commands{'chronyc -c -N tracking'} );
$chrony = $C->live;
is( $chrony->{named},            0,           'chrony before 4.0, not named' );
is( $chrony->{reference},        '192.0.2.1', 'chrony before 4.0, reference by address' );
is( $chrony->{sources}[0]{name}, '192.0.2.2', 'chrony before 4.0, sources by address' );
$commands{'chronyc -c -n tracking'} = [ "506 Cannot talk to daemon\n", 1 ];
ok( !eval { $C->live; 1 }, 'chrony live dies without chronyd' );

# ntpd
my $variables = $N->can('parse_variables')->( fixture('ntpq-rv.txt') );
is_deeply( [ @{$variables}{qw(leap stratum refid status)} ], [ '00', '3', '192.0.2.10', '0615' ], 'ntpq variables' );
like( $variables->{version}, qr/\Antpd 4\.2\.8p15/, 'ntpq version, quotes removed' );
is_deeply(
	$N->can('parse_peers')->( fixture('ntpq-pn.txt') ),
	[
		{ name => '192.0.2.10',    address => '192.0.2.10',    kind => undef,      tally => '*', selected => 1 },
		{ name => '198.51.100.7',  address => '198.51.100.7',  kind => undef,      tally => '+', selected => 0 },
		{ name => '2001:db8::123', address => '2001:db8::123', kind => undef,      tally => '-', selected => 0 },
		{ name => '127.127.1.0',   address => '127.127.1.0',   kind => 'refclock', tally => ' ', selected => 0 },
	],
	'ntpq peers, pool row left out, long address joined'
);
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/ntp.conf'         => fixture('ntp.conf'),
			'/etc/ntp.d/local.conf' => fixture('ntp.d/local.conf'),
		}
	);
	is_deeply(
		$N->configured( os => 'freebsd' ),
		[
			{ name => '0.freebsd.pool.ntp.org', kind => 'pool' },
			{ name => '192.0.2.10',             kind => 'server' },
			{ name => '198.51.100.7',           kind => 'server' },
		],
		'ntp.conf, with includefile'
	);
}
%commands = ( 'ntpq -c rv' => [ fixture('ntpq-rv.txt'), 0 ], 'ntpq -pn' => [ fixture('ntpq-pn.txt'), 0 ] );
my $ntpd = $N->live;
is_deeply( [ @{$ntpd}{qw(synced stratum reference named)} ], [ 1, 3, '192.0.2.10', 0 ], 'ntpd live' );
is( $ntpd->{version}, '4.2.8p15@1.3728-o', 'ntpd version' );
$commands{'ntpq -c rv'} = [ fixture('ntpq-rv-ntpsec.txt'), 0 ];
is( $N->live->{version}, 'ntpsec-1.2.3', 'ntpsec version' );
$commands{'ntpq -c rv'} = [ fixture('ntpq-rv-unsynced.txt'), 0 ];
is_deeply( [ @{ $N->live }{qw(synced stratum reference)} ], [ 0, 16, undef ], 'ntpd not synced' );
$commands{'ntpq -c rv'} = [ "ntpq: read: Connection refused\n", 0 ];
ok( !eval { $N->live; 1 }, 'ntpd live dies when ntpq can not reach it, exiting 0' );

# OpenNTPD
is_deeply( $O->can('parse_status')->( fixture('ntpctl-status.txt') ), { synced => 1, stratum => 3 }, 'ntpctl status' );
is_deeply(
	$O->can('parse_status')->("0/1 peers valid, clock unsynced\n"),
	{ synced => 0, stratum => undef },
	'ntpctl status, not synced'
);
is_deeply(
	$O->can('parse_peers')->( fixture('ntpctl-peers.txt') ),
	[
		{ name => 'pool.ntp.org',    address => '192.0.2.21',    kind => 'pool', selected => 0 },
		{ name => 'pool.ntp.org',    address => '192.0.2.22',    kind => 'pool', selected => 1 },
		{ name => 'ntp.example.com', address => '198.51.100.30', kind => undef,  selected => 0 },
	],
	'ntpctl peers'
);
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/usr/local/etc/ntpd.conf' => fixture('openntpd.conf') } );
	is_deeply(
		$O->configured( os => 'freebsd' ),
		[ { name => 'pool.ntp.org', kind => 'pool' }, { name => 'ntp.example.com', kind => 'server' } ],
		'OpenNTPD config, servers as a pool, constraints left out'
	);
}
%commands = (
	'ntpctl -s status' => [ fixture('ntpctl-status.txt'), 0 ],
	'ntpctl -s peers'  => [ fixture('ntpctl-peers.txt'),  0 ],
);
is_deeply(
	[ @{ $O->live }{qw(synced stratum reference reference_address named)} ],
	[ 1, 3, 'pool.ntp.org', '192.0.2.22', 1 ],
	'OpenNTPD live'
);

# timesyncd
is_deeply(
	$T->can('parse_config')->("[Time]\nNTP=ntp1.example.com  ntp2.example.com\n#FallbackNTP=x\n[Other]\nNTP=no\n"),
	{ NTP => [ 'ntp1.example.com', 'ntp2.example.com' ] },
	'timesyncd config'
);
is_deeply( $T->can('parse_config')->("[Time]\nNTP=\n"), { NTP => [] }, 'timesyncd config, reset' );
is_deeply(
	$T->can('parse_config')
		->( "[Time]\nNTP=ntp2.example.com\nNTP=ntp3.example.com\n", { NTP => ['ntp1.example.com'] } ),
	{ NTP => [ 'ntp1.example.com', 'ntp2.example.com', 'ntp3.example.com' ] },
	'timesyncd config, each line adding to those before'
);
is_deeply(
	$T->can('parse_config')->( "[Time]\nNTP=\nNTP=ntp3.example.com\n", { NTP => ['ntp1.example.com'] } ),
	{ NTP => ['ntp3.example.com'] },
	'timesyncd config, reset then added to'
);
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/systemd/timesyncd.conf'                      => "[Time]\nNTP=ntp0.example.com\n",
			'/usr/lib/systemd/timesyncd.conf.d/10-vendor.conf' => "[Time]\nFallbackNTP=vendor.example.com\n",
			'/etc/systemd/timesyncd.conf.d/10-vendor.conf'     => "[Time]\nFallbackNTP=fallback.example.com\n",
			'/etc/systemd/timesyncd.conf.d/20-site.conf'       => "[Time]\nNTP=ntp1.example.com\n",
		}
	);
	is_deeply(
		$T->configured,
		[
			{ name => 'ntp0.example.com',     kind => 'server' },
			{ name => 'ntp1.example.com',     kind => 'server' },
			{ name => 'fallback.example.com', kind => 'fallback' }
		],
		'timesyncd config, drop-ins in order adding to the main file, /etc replacing /usr/lib'
	);
}
%commands = (
	'timedatectl show-timesync --all' => [ fixture('timedatectl-show-timesync.txt'), 0 ],
	'timedatectl show'                => [ fixture('timedatectl-show.txt'),          0 ],
);
my $timesyncd = $T->live;
is_deeply(
	[ @{$timesyncd}{qw(synced stratum reference reference_address)} ],
	[ 1, 2, 'ntp1.example.com', '198.51.100.40' ],
	'timesyncd live'
);
is_deeply(
	[ map { join( '/', $_->{name}, $_->{kind} // 'server', $_->{in_use} // 1 ) } @{ $timesyncd->{sources} } ],
	[
		'ntp1.example.com/server/1',        '192.0.2.53/dhcp/0',
		'0.debian.pool.ntp.org/fallback/0', '1.debian.pool.ntp.org/fallback/0'
	],
	'timesyncd live sources, DHCP and fallback not in use'
);
$commands{'timedatectl show-timesync --all'} = [ '', 1 ];
ok( !eval { $T->live; 1 }, 'timesyncd live dies when not running' );

done_testing;
