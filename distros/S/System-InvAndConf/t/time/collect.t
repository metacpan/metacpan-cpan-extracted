#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English    qw(-no_match_vars);
use File::Temp qw(tempdir);
use Test::More;
use System::InvAndConf::Time;
use System::InvAndConf::Time::Inventory::Zone;
use System::InvAndConf::Time::Inventory::Sync;

no warnings 'redefine';

local $System::InvAndConf::Util::ROOT       = tempdir( CLEANUP => 1 );
local *System::InvAndConf::Services::status = sub { die("systemctl not found\n") };

my %report = ( skipped => [], errors => {} );
my $time   = System::InvAndConf::Time->collect( os => 'linux', collected => \%report );
is( $time->{zone}{timezone}, 'UTC', 'timezone still read' );
ok( !exists( $time->{sync} ), 'sync left out' );
is_deeply( $report{skipped}, ['time.sync'], 'and skipped' );
is_deeply(
	[ @{ $time->{summary} }{qw(timezone daemon)}, $time->{summary}{raw}{error} ],
	[ 'UTC', undef, 'systemctl not found' ],
	'the summary still there, with the timezone and why there is no daemon'
);
is_deeply( $report{errors}, { 'time.sync' => 'systemctl not found' }, 'why' );

local *System::InvAndConf::Services::status = sub { return {} };
$time = System::InvAndConf::Time->collect( os => 'freebsd' );
is_deeply(
	delete( $time->{summary} ),
	{
		timezone  => 'UTC',
		rtc_local => 0,
		daemon    => undef,
		running   => undef,
		enabled   => undef,
		synced    => undef,
		stratum   => undef,
		reference => undef,
		others    => [],
		raw       => { reference_address => undef, version => undef, sources => [], error => undef },
	},
	'the summary, the zone and sync as one row, without the servers'
);
is( System::InvAndConf::Time->summary( collected => { errors => {} } ), undef, 'no summary without the zone' );
is_deeply(
	$time,
	{
		zone => { timezone => 'UTC', rtc_local => 0 },
		sync => {
			daemon    => undef,
			running   => undef,
			enabled   => undef,
			synced    => undef,
			stratum   => undef,
			reference => undef,
			others    => [],
			servers   => [],
			raw       => { reference_address => undef, version => undef, sources => [], error => undef },
		},
	},
	'no daemon'
);

done_testing;
