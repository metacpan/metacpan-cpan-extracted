#!perl
use 5.014;
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin . '/lib';
use Test::More;
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use TestTmp;
use Monitoring::Sneck::Checks;
use Monitoring::Sneck::Checks::base;
use Monitoring::Sneck::Checks::mprutil;

my $dir = TestTmp::dir();
local $Monitoring::Sneck::Checks::base::OS     = 'freebsd';
local $Monitoring::Sneck::Checks::mprutil::DEV = $dir . '/dev';
make_path( $dir . '/dev', $dir . '/out' );

# stand ins for mpsutil and mprutil, run as mpsutil -u 0 show adapter, printing out/mps0-adapter, or
# the complaint in out/mps0-adapter.fail to stderr and exiting 1
foreach my $driver ( 'mps', 'mpr' ) {
	write_file( $dir . '/' . $driver . 'util', '#!' . $^X . "\n" . <<"END" );
my ( undef, \$unit, undef, \$what ) = \@ARGV;
my \$file = '$dir/out/$driver' . \$unit . '-' . \$what;
if ( open( my \$fail, '<', \$file . '.fail' ) ) { print STDERR <\$fail>; exit 1; }
open( my \$fh, '<', \$file ) or exit 2;
print <\$fh>;
END
	chmod( 0755, $dir . '/' . $driver . 'util' );
} ## end foreach my $driver ( 'mps', 'mpr' )
local %Monitoring::Sneck::Checks::mprutil::UTILS = ( mps => $dir . '/mpsutil', mpr => $dir . '/mprutil' );

my $run = sub {
	my (@args) = @_;
	return Monitoring::Sneck::Checks->run( check => 'mprutil', args => \@args, timeout => 5 );
};

is( $run->()->{stdout},     "MPRUTIL OK - no mpr or mps controllers\n",      'no controllers' );
is( $run->('-r')->{stdout}, "MPRUTIL WARNING - no mpr or mps controllers\n", 'no controllers, --required' );

# a SAS9211-4i with its four PHYs going to a expander with 11 SATA drives and a SES processor behind it
my $adapter = read_file( $FindBin::Bin . '/data/mprutil/adapter' );
my $devices = read_file( $FindBin::Bin . '/data/mprutil/devices' );
write_file( $dir . '/dev/mps0',         '' );
write_file( $dir . '/out/mps0-adapter', $adapter );
write_file( $dir . '/out/mps0-devices', $devices );
my $healthy_line = "mps0 SAS9211-4i, firmware 17.00.01.00, PCIe x4 (5.0 GB/sec), IOC speed Full,"
	. " temperature Unknown/Unsupported, 4 PHYs linked, 11 drives\n";
is( $run->()->{stdout}, "MPRUTIL OK - 1 controller, 4 PHYs linked, 11 drives\n" . $healthy_line, 'healthy' );
is( $run->( '-l', '4', '-d', '11', '-s' )->{code}, 0, 'as many as --links and --drives, all at full speed' );
is(
	$run->( '-l', '5', '-d', '12' )->{stdout},
	"MPRUTIL WARNING - 1 controller, 4 PHYs linked, 11 drives, 4 PHYs linked, wanted 5, 11 drives, wanted 12\n"
		. $healthy_line,
	'fewer than --links and --drives'
);

# a lane of the wide port gone, and another linked slower
my $degraded = $adapter;
$degraded =~ s/^2       0001        0009       N         6\.0 /2                              N               /m;
$degraded =~ s/^3       0001        0009       N         6\.0 /3       0001        0009       N         3.0 /m;
write_file( $dir . '/out/mps0-adapter', $degraded );
like(
	$run->( '-l', '4' )->{stdout},
	qr/\AMPRUTIL WARNING - 1 controller, 3 PHYs linked, 11 drives, 3 PHYs linked, wanted 4\n/,
	'a enabled PHY with no link is not linked'
);
like(
	$run->('-s')->{stdout},
	qr/\AMPRUTIL WARNING - 1 controller, 3 PHYs linked, 11 drives, mps0 PHY 3 at 3\.0 of 6\.0\n/,
	'--full-speed'
);
is( $run->()->{code}, 0, 'slower links are fine without --full-speed' );

# throttled and hot
my $hot = $adapter =~ s/IOC Speed: Full/IOC Speed: Half/r =~ s{Temperature: Unknown/Unsupported}{Temperature: 88 C}r;
write_file( $dir . '/out/mps0-adapter', $hot );
is(
	$run->( '-w', '80', '-c', '90' )->{stdout},
	"MPRUTIL WARNING - 1 controller, 4 PHYs linked, 11 drives, mps0 IOC speed Half, mps0 temperature 88 C"
		. " | mps0=88;80;90\n"
		. "mps0 SAS9211-4i, firmware 17.00.01.00, PCIe x4 (5.0 GB/sec), IOC speed Half,"
		. " temperature 88 C, 4 PHYs linked, 11 drives\n",
	'IOC throttled, over --warning'
);
write_file( $dir . '/out/mps0-adapter', $adapter =~ s{Temperature: Unknown/Unsupported}{Temperature: 203 F}r );
is( $run->( '-c', '90' )->{code}, 2, 'Fahrenheit, over --critical' );

# a mpr controller too, used through mprutil
write_file( $dir . '/out/mps0-adapter', $adapter );
write_file( $dir . '/dev/mpr1',         '' );
write_file( $dir . '/out/mpr1-adapter', $adapter =~ s/^mps0 Adapter:/mpr1 Adapter:/r );
write_file( $dir . '/out/mpr1-devices', $devices );
like(
	$run->()->{stdout},
	qr/\AMPRUTIL OK - 2 controllers, 8 PHYs linked, 22 drives\nmpr1 SAS9211-4i, .*\nmps0 /,
	'mpr and mps'
);

write_file( $dir . '/out/mpr1-devices.fail', "mprutil: mps_open: Permission denied\n" );
is( $run->()->{stderr}, "MPRUTIL UNKNOWN - mpr1 show devices, mps_open: Permission denied\n", 'not root' );

is( $run->( '-l', 'four' )->{code}, 3, 'bad --links' );

{
	local $Monitoring::Sneck::Checks::base::OS = 'linux';
	is( $run->()->{code}, 3, 'not FreeBSD is UNKNOWN' );
}

done_testing();
