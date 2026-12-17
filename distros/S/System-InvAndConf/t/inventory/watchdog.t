#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp               qw(tempdir);
use File::Path               qw(make_path);
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Host::Inventory::Watchdog;

my $W = 'System::InvAndConf::Host::Inventory::Watchdog';

my %commands;
my %sysctls;
no warnings 'redefine';
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );
local *System::InvAndConf::Sysctl::sysctl           = sub { return $sysctls{ $_[0] } };
use warnings 'redefine';

my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;
my $put = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

my $systemctl = 'systemctl show --property=RuntimeWatchdogUSec --value';
$commands{$systemctl} = "0\n";
is_deeply(
	$W->collect( os => 'linux' ),
	{ map { $_ => undef } qw(device driver timeout active nowayout fed_by) },
	'Linux without one, nothing feeding it'
);

$put->( '/sys/class/watchdog/watchdog0/identity', "iTCO_wdt\n" );
$put->( '/sys/class/watchdog/watchdog0/timeout',  "30\n" );
$put->( '/sys/class/watchdog/watchdog0/state',    "inactive\n" );
$put->( '/sys/class/watchdog/watchdog0/nowayout', "0\n" );
is_deeply(
	$W->collect( os => 'linux' ),
	{ device => 'watchdog0', driver => 'iTCO_wdt', timeout => 30, active => 0, nowayout => 0, fed_by => undef },
	'Linux, there but not started'
);

$put->( '/sys/class/watchdog/watchdog0/state', "active\n" );
$commands{$systemctl} = "1min\n";
$put->( '/run/watchdog.pid', $PID . "\n" );
is_deeply(
	[ @{ $W->collect( os => 'linux' ) }{qw(active fed_by)} ],
	[ 1, 'systemd,watchdog' ],
	'Linux, started, fed by systemd and the watchdog daemon'
);

$put->( '/var/run/watchdogd.pid', $PID . "\n" );
is_deeply(
	$W->collect( os => 'freebsd' ),
	{
		device   => undef,
		driver   => undef,
		timeout  => undef,
		active   => undef,
		nowayout => undef,
		fed_by   => 'watchdogd'
	},
	'FreeBSD, no device, watchdogd running'
);
$put->( '/dev/fido', '' );
$sysctls{'dev.ipmi.0.%desc'}  = 'IPMI System Interface';
$sysctls{'dev.ichwd.0.%desc'} = 'Intel Lewisburg watchdog timer';
is_deeply(
	[ @{ $W->collect( os => 'freebsd' ) }{qw(device driver)} ],
	[ 'fido', 'ichwd' ],
	'FreeBSD, fido, a real watchdog driver before ipmi'
);

ok( !eval { $W->collect( os => 'MSWin32' ); 1 }, 'other OSes die' );

done_testing;
