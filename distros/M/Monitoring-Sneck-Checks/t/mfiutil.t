#!perl
use 5.014;
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin . '/lib';
use Test::More;
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use TestTmp;
use Monitoring::Sneck::Checks;
use Monitoring::Sneck::Checks::base;
use Monitoring::Sneck::Checks::mfiutil;

my $dir = TestTmp::dir();
local $Monitoring::Sneck::Checks::base::OS     = 'freebsd';
local $Monitoring::Sneck::Checks::mfiutil::DEV = $dir . '/dev';
make_path( $dir . '/dev', $dir . '/out' );

# a stand in mfiutil, run as mfiutil -D /dev/mfi0 show volumes, printing out/mfi0-volumes, or the
# complaint in out/mfi0-volumes.fail to stderr and exiting 1
my $mfiutil = $dir . '/mfiutil';
write_file( $mfiutil, '#!' . $^X . "\n" . <<"END" );
my ( undef, \$device, undef, \$what ) = \@ARGV;
my \$file = '$dir/out/' . ( \$device =~ s{.*/}{}r ) . '-' . \$what;
if ( open( my \$fail, '<', \$file . '.fail' ) ) { print STDERR <\$fail>; exit 1; }
open( my \$fh, '<', \$file ) or exit 2;
print <\$fh>;
END
chmod( 0755, $mfiutil );
local $Monitoring::Sneck::Checks::mfiutil::MFIUTIL = $mfiutil;

my $run = sub {
	my (@args) = @_;
	return Monitoring::Sneck::Checks->run( check => 'mfiutil', args => \@args, timeout => 5 );
};

is( $run->()->{stdout},     "MFIUTIL OK - no MegaRAID controllers\n",      'no controllers' );
is( $run->('-r')->{stdout}, "MFIUTIL WARNING - no MegaRAID controllers\n", 'no controllers, --required' );

# a mfi controller and its disks, which are not controllers
write_file( $dir . '/dev/' . $_, '' ) foreach ( 'mfi0', 'mfid0', 'mfid1', 'mfisyspd0' );

# as mfi_show.c prints them
my $volumes = sub {
	my ($second_state) = @_;
	return
		  "/dev/mfi0 Volumes:\n"
		. "  Id     Size    Level   Stripe  State   Cache   Name\n"
		. " mfid0 (  931G) RAID-1      64K OPTIMAL Enabled  <system>\n"
		. ' mfid1 (  5458G) RAID-6     256K '
		. $second_state
		. " Writes   <data>\n";
}; ## end $volumes = sub
my $drives = sub {
	my ($fourth_state) = @_;
	return
		  "/dev/mfi0 Physical Drives:\n"
		. " 4 (  932G) ONLINE <WDC WD1003FBYZ-0 1V01 serial=WD-AAAA> SATA E1:S0\n"
		. " 5 (  932G) ONLINE <WDC WD1003FBYZ-0 1V01 serial=WD-BBBB> SATA E1:S1\n"
		. " 6 ( 1819G) HOT SPARE <SEAGATE ST2000NM0023 0004 serial=Z1X0> SAS E1:S2\n"
		. ' 7 ( 1819G) '
		. $fourth_state
		. " <SEAGATE ST2000NM0023 0004 serial=Z1X1> SAS E1:S3\n";
}; ## end $drives = sub
my $battery = sub {
	my ( $status, $health ) = @_;
	return
		  "/dev/mfi0: Battery State:\n"
		. "     Manufacture Date: 3/14/2019\n"
		. "        Serial Number: 1234\n"
		. "      Design Capacity: 1215 mAh\n"
		. "               Status: $status\n"
		. "      State of Health: $health\n";
}; ## end $battery = sub
write_file( $dir . '/out/mfi0-volumes', $volumes->('OPTIMAL') );
write_file( $dir . '/out/mfi0-drives',  $drives->('ONLINE') );
write_file( $dir . '/out/mfi0-battery', $battery->( 'normal', 'good' ) );

is( $run->()->{stdout},
	"MFIUTIL OK - 1 controller\n" . "mfi0, 2 volumes 2 OPTIMAL, 4 drives 1 HOT SPARE, 3 ONLINE, battery normal\n",
	'healthy' );

write_file( $dir . '/out/mfi0-volumes', $volumes->('PARTIALLY DEGRADED') );
write_file( $dir . '/out/mfi0-drives',  $drives->('FAILED') );
is(
	$run->()->{stdout},
	"MFIUTIL CRITICAL - 1 controller, mfi0 mfid1 PARTIALLY DEGRADED, mfi0 E1:S3 FAILED\n"
		. "mfi0, 2 volumes 1 OPTIMAL, 1 PARTIALLY DEGRADED, 4 drives 1 FAILED, 1 HOT SPARE, 2 ONLINE, battery normal\n",
	'degraded volume, failed drive'
);
like( $run->( '-x', 'mfid1', '-x', 'E1:S3' )->{stdout}, qr/\AMFIUTIL OK - 1 controller\n/, '--exclude' );

write_file( $dir . '/out/mfi0-volumes', $volumes->('OPTIMAL') );
write_file( $dir . '/out/mfi0-drives',  $drives->('REBUILD') );
like( $run->()->{stdout}, qr/\AMFIUTIL WARNING - 1 controller, mfi0 E1:S3 REBUILD\n/, 'rebuilding' );
write_file( $dir . '/out/mfi0-drives', $drives->('UNCONFIGURED GOOD (FOREIGN)') );
like( $run->()->{stdout}, qr/\AMFIUTIL WARNING - 1 controller, mfi0 E1:S3 UNCONFIGURED GOOD \(FOREIGN\)\n/, 'foreign' );
write_file( $dir . '/out/mfi0-drives', $drives->('PSTATE 0x0030') );
like( $run->()->{stdout}, qr/\AMFIUTIL WARNING - 1 controller, mfi0 E1:S3 PSTATE 0x0030\n/, 'unnamed state' );

write_file( $dir . '/out/mfi0-drives',  $drives->('ONLINE') );
write_file( $dir . '/out/mfi0-battery', $battery->( 'CHARGING, LEARN_CYCLE_ACTIVE', 'good' ) );
is( $run->()->{code}, 0, 'charging and learning are fine' );
write_file( $dir . '/out/mfi0-battery', $battery->( 'VOLTAGE_LOW, LEARN_CYCLE_FAIL', 'bad' ) );
like(
	$run->()->{stdout},
	qr/\AMFIUTIL WARNING - 1 controller, mfi0 battery VOLTAGE_LOW, LEARN_CYCLE_FAIL, state of health bad\n/,
	'battery trouble'
);
is(
	$run->('-B')->{stdout},
	"MFIUTIL OK - 1 controller\nmfi0, 2 volumes 2 OPTIMAL, 4 drives 1 HOT SPARE, 3 ONLINE, battery not checked\n",
	'--ignore-battery'
);

# a mrsas controller with no battery and no volumes, as when used for JBOD
write_file( $dir . '/dev/mrsas1',       '' );
write_file( $dir . '/out/mfi0-battery', $battery->( 'normal', 'good' ) );
write_file( $dir . '/out/mrsas1-volumes',
	"/dev/mrsas1 Volumes:\n  Id     Size    Level   Stripe  State   Cache   Name\n" );
write_file( $dir . '/out/mrsas1-drives',
	"/dev/mrsas1 Physical Drives:\n 8 ( 3726G) JBOD <ST4000NM0035-1V4 TN03 serial=ZC1> SATA E2:S0\n" );
write_file( $dir . '/out/mrsas1-battery', "/dev/mrsas1: No battery present\n" );
is(
	$run->()->{stdout},
	"MFIUTIL OK - 2 controllers\n"
		. "mfi0, 2 volumes 2 OPTIMAL, 4 drives 1 HOT SPARE, 3 ONLINE, battery normal\n"
		. "mrsas1, 0 volumes, 1 drives 1 JBOD, no battery\n",
	'mrsas, JBOD, no battery'
);

write_file( $dir . '/out/mfi0-volumes.fail', "mfiutil: mfi_open: Permission denied\n" );
is( $run->()->{stderr}, "MFIUTIL UNKNOWN - mfi0 show volumes, mfi_open: Permission denied\n", 'not root' );

{
	local $Monitoring::Sneck::Checks::base::OS = 'linux';
	is( $run->()->{code}, 3, 'not FreeBSD is UNKNOWN' );
}

done_testing();
