#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use File::Temp  qw(tempdir);
use Test::More;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Time::Inventory::Zone;

my $Z = 'System::InvAndConf::Time::Inventory::Zone';

is_deeply(
	$Z->can('parse_properties')->(qq{Timezone=America/Chicago\nLocalRTC=no\nZONE="Europe/Berlin"\n# x\n}),
	{ Timezone => 'America/Chicago', LocalRTC => 'no', ZONE => 'Europe/Berlin' },
	'properties, quotes removed'
);
is( $Z->can('parse_adjtime')->("0.0 0 0.0\n0\nLOCAL\n"), 1,     'adjtime local' );
is( $Z->can('parse_adjtime')->("0.0 0 0.0\n0\nUTC\n"),   0,     'adjtime UTC' );
is( $Z->can('parse_adjtime')->("0.0 0 0.0\n"),           undef, 'adjtime without a mode' );
is( $Z->can('parse_adjtime')->(undef),                   undef, 'no adjtime' );

my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;
make_path( $root . '/etc', $root . '/var/db' );

is_deeply( $Z->collect( os => 'linux' ), { timezone => 'UTC', rtc_local => undef }, 'Linux, no localtime' );

symlink( '/usr/share/zoneinfo/America/Chicago', $root . '/etc/localtime' ) or die($OS_ERROR);
write_file( $root . '/etc/adjtime', "0.0 0 0.0\n0\nLOCAL\n" );
is_deeply(
	$Z->collect( os => 'linux' ),
	{ timezone => 'America/Chicago', rtc_local => 1 },
	'Linux, localtime link and adjtime'
);

unlink( $root . '/etc/localtime' );
symlink( '../usr/share/zoneinfo/posix/Europe/Berlin', $root . '/etc/localtime' ) or die($OS_ERROR);
is( $Z->can('localtime_zone')->(), 'Europe/Berlin', 'relative posix link' );

unlink( $root . '/etc/localtime' );
write_file( $root . '/etc/localtime', 'TZif copy' );
write_file( $root . '/etc/timezone',  "Asia/Tokyo\n" );
is( $Z->can('localtime_zone')->(),                     undef,        'copied localtime' );
is( $Z->collect( os => 'linux' )->{timezone}, 'Asia/Tokyo', 'Linux, /etc/timezone' );

unlink( $root . '/etc/timezone' );
make_path( $root . '/etc/sysconfig' );
write_file( $root . '/etc/sysconfig/clock', qq{ZONE="America/Denver"\nUTC=true\n} );
is( $Z->collect( os => 'linux' )->{timezone}, 'America/Denver', 'Linux, sysconfig clock' );

is_deeply(
	$Z->collect( os => 'freebsd' ),
	{ timezone => undef, rtc_local => 0 },
	'FreeBSD, copied localtime, UTC clock'
);
write_file( $root . '/var/db/zoneinfo',     "America/New_York\n" );
write_file( $root . '/etc/wall_cmos_clock', '' );
is_deeply(
	$Z->collect( os => 'freebsd' ),
	{ timezone => 'America/New_York', rtc_local => 1 },
	'FreeBSD, tzsetup and wall_cmos_clock'
);

# timedatectl is only asked without a fake root.
{
	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT = '';
	local *System::InvAndConf::Util::run_command_status
		= fake_commands( { 'timedatectl show' => "Timezone=Pacific/Auckland\nLocalRTC=yes\n" } );

	is_deeply(
		$Z->collect( os => 'linux' ),
		{ timezone => 'Pacific/Auckland', rtc_local => 1 },
		'Linux, timedatectl'
	);
}

done_testing;
