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

require( $Bin . '/lib_fixtures.pl' );

no warnings 'redefine';

my $S = 'System::InvAndConf::Time::Inventory::Sync';

is_deeply(
	$S->can('parse_servers')->(
		"pool 2.debian.pool.ntp.org iburst\n  server 192.0.2.1 # x\n#server 192.0.2.9\npeer 192.0.2.50\nservers pool.ntp.org\nrestrict default\n"
	),
	[
		{ name => '2.debian.pool.ntp.org', kind => 'pool' },
		{ name => '192.0.2.1',             kind => 'server' },
		{ name => '192.0.2.50',            kind => 'peer' },
		{ name => 'pool.ntp.org',          kind => 'pool' },
	],
	'parse servers'
);

# merging
my $configured = [ { name => 'pool.example.com', kind => 'pool' }, { name => '192.0.2.10', kind => 'server' } ];
is_deeply(
	$S->can('merge_servers')->( $configured, undef ),
	{
		servers => [
			{
				name       => '192.0.2.10',
				kind       => 'server',
				configured => 1,
				in_use     => undef,
				selected   => 0,
				raw        => { addresses => [] }
			},
			{
				name       => 'pool.example.com',
				kind       => 'pool',
				configured => 1,
				in_use     => undef,
				selected   => 0,
				raw        => { addresses => [] }
			},
		],
		sources => [],
	},
	'merge, not running, nothing known of use'
);
my $merged = $S->can('merge_servers')->(
	$configured,
	{
		named   => 1,
		sources => [
			{ name => 'pool.example.com',     address => '192.0.2.2', selected => 0 },
			{ name => 'pool.example.com',     address => '192.0.2.1', selected => 1 },
			{ name => 'PHC0',                 kind    => 'refclock',  selected => 0 },
			{ name => 'fallback.example.com', kind    => 'fallback',  in_use   => 0 },
		],
	}
);
is_deeply(
	{
		map { $_->{name} => [ @{$_}{qw(kind configured in_use selected)}, $_->{raw}{addresses} ] }
			@{ $merged->{servers} }
	},
	{
		'192.0.2.10'           => [ 'server',   1, 0, 0, [] ],
		'pool.example.com'     => [ 'pool',     1, 1, 1, [ '192.0.2.1', '192.0.2.2' ] ],
		'PHC0'                 => [ 'refclock', 0, 1, 0, [] ],
		'fallback.example.com' => [ 'fallback', 0, 0, 0, [] ],
	},
	'merge, named'
);
$merged = $S->can('merge_servers')->(
	$configured,
	{
		named   => 0,
		sources => [
			{ name => '192.0.2.10',   address => '192.0.2.10',   selected => 1 },
			{ name => '198.51.100.7', address => '198.51.100.7', selected => 0 },
		],
	}
);
is_deeply(
	{ map { $_->{name} => [ @{$_}{qw(in_use selected)} ] } @{ $merged->{servers} } },
	{ '192.0.2.10' => [ 1, 1 ], 'pool.example.com' => [ undef, 0 ] },
	'merge, addresses only, names can not be told'
);
is_deeply( $merged->{sources}, ['198.51.100.7'], 'merge, unmatched addresses' );

# services, as names to their status
my %services;
my @asked;
local *System::InvAndConf::Services::status = sub {
	my ( $class, %opts ) = @_;
	@asked = @{ $opts{services} };
	my %status;
	foreach my $name (@asked) {
		$status{$name} = $services{$name} // { exists => 0, enabled => undef, running => 0 };
	}
	return \%status;
};
my %commands;
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );

is_deeply( $S->can('daemon_states')->( os => 'freebsd' ), {},                          'no daemons' );
is_deeply( \@asked,                                       [qw(chronyd ntpd openntpd)], 'FreeBSD service names' );
%services = (
	'chrony.service'  => { exists => 1, enabled => 1, running => 1 },
	'chronyd.service' => { exists => 1, enabled => 1, running => 1 },
	'ntpsec.service'  => { exists => 1, enabled => 0, running => 0 },
);
is_deeply(
	$S->can('daemon_states')->( os => 'linux' ),
	{
		chrony => { name => 'chrony', service => 'chrony.service', running => 1, enabled => 1 },
		ntpd   => { name => 'ntpsec', service => 'ntpsec.service', running => 0, enabled => 0 }
	},
	'daemon states, alias folded, ntpsec named'
);

my $none = $S->collect( os => 'freebsd' );
is( $none->{daemon},  undef, 'no daemon' );
is( $none->{running}, undef, 'no daemon, running undef' );
is_deeply( $none->{servers}, [], 'no daemon, no servers' );

# chrony running, timesyncd running too
local $System::InvAndConf::Util::ROOT
	= fake_root( { '/etc/chrony/chrony.conf' => "pool 2.debian.pool.ntp.org iburst\n" } );
$services{'systemd-timesyncd.service'} = { exists => 1, enabled => 1, running => 1 };
%commands = (
	'chronyc -c -n tracking' => [ fixture('chronyc-tracking-n.txt'),  0 ],
	'chronyc -c -N tracking' => [ fixture('chronyc-tracking-N.txt'),  0 ],
	'chronyc -c -n sources'  => [ fixture('chronyc-sources-n.txt'),   0 ],
	'chronyc -c -N sources'  => [ fixture('chronyc-sources-N.txt'),   0 ],
	'chronyc -v'             => [ "chronyc (chrony) version 4.6.1\n", 0 ],
);
my $chrony = $S->collect( os => 'linux' );
is_deeply( [ @{$chrony}{qw(daemon running enabled synced stratum reference)} ],
	[ 'chrony', 1, 1, 1, 2, '2.debian.pool.ntp.org' ], 'chrony' );
is_deeply( $chrony->{others}, ['timesyncd'], 'chrony, timesyncd running too' );
is_deeply(
	$chrony->{servers},
	[
		{
			name       => '2.debian.pool.ntp.org',
			kind       => 'pool',
			configured => 1,
			in_use     => 1,
			selected   => 1,
			raw        => { addresses => [ map { '192.0.2.' . $_ } 1 .. 4 ] },
		}
	],
	'chrony servers'
);
is_deeply( $chrony->{raw}, { reference_address => '192.0.2.1', version => '4.6.1', sources => [], error => undef },
	'chrony raw' );

# chrony stopped but enabled
$services{'chrony.service'}            = { exists => 1, enabled => 1, running => 0 };
$services{'chronyd.service'}           = { exists => 1, enabled => 1, running => 0 };
$services{'systemd-timesyncd.service'} = { exists => 1, enabled => 0, running => 0 };
my $stopped = $S->collect( os => 'linux' );
is_deeply( [ @{$stopped}{qw(daemon running enabled synced)} ], [ 'chrony', 0, 1, undef ], 'chrony stopped' );
is_deeply( $stopped->{others},                                 [],                        'chrony stopped, no others' );
is( $stopped->{servers}[0]{in_use}, undef, 'chrony stopped, use unknown' );

# running, but chronyc fails
$services{'chrony.service'}         = { exists => 1, enabled => 1, running => 1 };
$commands{'chronyc -c -n tracking'} = [ "506 Cannot talk to daemon\n", 1 ];
my $failing = $S->collect( os => 'linux' );
is( $failing->{synced},           undef,                     'chronyc failing, synced unknown' );
is( $failing->{raw}{error},       'chronyc tracking failed', 'chronyc failing, error' );
is( $failing->{servers}[0]{name}, '2.debian.pool.ntp.org',   'chronyc failing, servers from config' );

# ntpsec
%services = ( 'ntpsec.service' => { exists => 1, enabled => 1, running => 1 } );
local $System::InvAndConf::Util::ROOT
	= fake_root( { '/etc/ntpsec/ntp.conf' => "pool 0.debian.pool.ntp.org iburst\n" } );
%commands = ( 'ntpq -c rv' => [ fixture('ntpq-rv-ntpsec.txt'), 0 ], 'ntpq -pn' => [ fixture('ntpq-pn.txt'), 0 ] );
my $ntpsec = $S->collect( os => 'linux' );
is_deeply( [ @{$ntpsec}{qw(daemon synced stratum reference)} ], [ 'ntpsec', 1, 2, '198.51.100.5' ], 'ntpsec' );
is_deeply(
	$ntpsec->{raw}{sources},
	[ '127.127.1.0', '192.0.2.10', '198.51.100.7', '2001:db8::123' ],
	'ntpsec, addresses not matched to the pool'
);
is( $ntpsec->{servers}[0]{in_use}, undef, 'ntpsec, pool use unknown' );

# ntpd from ntp.org, on FreeBSD
%services = ( ntpd => { exists => 1, enabled => 1, running => 1 } );
$commands{'ntpq -c rv'} = [ fixture('ntpq-rv.txt'), 0 ];
is( $S->collect( os => 'freebsd' )->{daemon}, 'ntpd', 'ntpd' );

done_testing;
