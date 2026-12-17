#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use File::Temp  qw(tempdir);
use FindBin     qw($Bin);
use Test::More;
use System::InvAndConf::BMC::Detect;
use System::InvAndConf::DMIDecode;

no warnings 'redefine';

my $D         = 'System::InvAndConf::BMC::Detect';
my $type_38   = System::InvAndConf::DMIDecode::parse( scalar( read_file( $Bin . '/../data/dmidecode-38.txt' ) ) );
my $no_38     = [];
my $structure = $type_38;
my $jailed    = 0;
local *System::InvAndConf::DMIDecode::run = sub { return $structure };
local *System::InvAndConf::Sysctl::jailed = sub { return $jailed };

is( $D->can('interface_name')->('KCS (Keyboard Control Style)'),  'KCS',  'interface name' );
is( $D->can('interface_name')->('SSIF (SMBus System Interface)'), 'SSIF', 'interface name, SSIF' );
is( $D->can('interface_name')->(undef),                           undef,  'interface name, undef' );

my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;

is( $D->can('device')->(), undef, 'no device' );
is_deeply(
	$D->can('detect')->( os => 'linux' ),
	{
		present   => 1,
		device    => undef,
		interface => 'KCS',
		reason    => 'no IPMI device, are ipmi_si and ipmi_devintf loaded'
	},
	'there, no device, Linux'
);
is( $D->can('detect')->( os => 'freebsd' )->{reason}, 'no IPMI device, is ipmi(4) loaded',
	'there, no device, FreeBSD' );

$jailed = 1;
is( $D->can('detect')->( os => 'freebsd' ), undef, 'jailed, no device' );
$jailed = 0;

$structure = $no_38;
is_deeply(
	$D->can('detect')->( os => 'freebsd' ),
	{ present => 0, device => undef, interface => undef, reason => undef },
	'no BMC'
);

$structure = undef;
is( $D->can('detect')->( os => 'freebsd' ), undef, 'no dmidecode, FreeBSD' );
is( $D->can('detect')->( os => 'linux' ),   undef, 'no dmidecode or sysfs, Linux' );
make_path( $root . '/sys/firmware/dmi/entries/0-0' );
is( $D->can('detect')->( os => 'linux' )->{present}, 0, 'no dmidecode, sysfs without type 38' );
make_path( $root . '/sys/firmware/dmi/entries/38-0' );
is_deeply(
	$D->can('smbios')->( os => 'linux' ),
	{ present => 1, interface => undef },
	'no dmidecode, sysfs with type 38'
);

make_path( $root . '/dev/ipmi' );
write_file( $root . '/dev/ipmi/0', '' );
is( $D->can('device')->(), '/dev/ipmi/0', 'device, devfs style' );
write_file( $root . '/dev/ipmi0', '' );
is( $D->can('device')->(), '/dev/ipmi0', 'device, first wins' );

$jailed    = 1;
$structure = $type_38;
is_deeply(
	$D->can('detect')->( os => 'freebsd' ),
	{ present => 1, device => '/dev/ipmi0', interface => 'KCS', reason => undef },
	'device, forwarded to a jail'
);
$structure = undef;
is_deeply(
	$D->can('detect')->( os => 'freebsd' ),
	{ present => 1, device => '/dev/ipmi0', interface => undef, reason => undef },
	'device, no dmidecode'
);

done_testing;
