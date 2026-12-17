#!perl
use 5.014;
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin . '/lib';
use Test::More;
use TestTmp;
use Monitoring::Sneck::Checks;
use Monitoring::Sneck::Checks::base;
use Monitoring::Sneck::Checks::linux_nic_drops;

# t/data/linux_nic_drops/$set/net stands in for /sys/class/net, eth0 and eth1 backed by a device, lo not, and the
# fake ethtool prints $set/ethtool/$interface, which only eth0, mlx5 like, has
my $data = $FindBin::Bin . '/data/linux_nic_drops';
local $Monitoring::Sneck::Checks::base::OS               = 'linux';
local $Monitoring::Sneck::Checks::base::STATE_DIR        = TestTmp::dir() . '/state';
local $Monitoring::Sneck::Checks::linux_nic_drops::ETHTOOL = $data . '/ethtool';
my $run = sub {
	my ( $set, @args ) = @_;
	local $Monitoring::Sneck::Checks::linux_nic_drops::NET = $data . '/' . $set . '/net';
	local $ENV{LINUX_NIC_DROPS_TEST_SET} = $set;
	return Monitoring::Sneck::Checks->run( check => 'linux_nic_drops', args => \@args );
};

is(
	$run->( 'before', '-a', '-w', '0' )->{stdout},
	"LINUX_NIC_DROPS OK - eth0 first check; eth1 first check\n",
	'first check, --all leaving out lo'
);
is(
	$run->( 'after', '-a', '-w', '0' )->{stdout},
	"LINUX_NIC_DROPS WARNING - eth0 99880 packets in, 120 rx_out_of_buffer (0.1200%);"
		. " eth1 1000 packets in, 4 rx_dropped (0.3984%)"
		. " | 'eth0 rx_discards_phy'=0;0;;0 'eth0 rx_discards_phy percent'=0.0000%;;;0;100"
		. " 'eth0 rx_dropped'=0;0;;0 'eth0 rx_dropped percent'=0.0000%;;;0;100"
		. " 'eth0 rx_out_of_buffer'=120;0;;0 'eth0 rx_out_of_buffer percent'=0.1200%;;;0;100"
		. " 'eth1 rx_dropped'=4;0;;0 'eth1 rx_dropped percent'=0.3984%;;;0;100\n",
	'over --warning, ethtool and sysfs counters, eth1 lacking the mlx5 ones'
);
is(
	$run->( 'after', '-a', '-x', 'eth0', '-w', '0' )->{stdout},
	"LINUX_NIC_DROPS OK - eth1 0 packets in, no drops | 'eth1 rx_dropped'=0;0;;0 'eth1 rx_dropped percent'=0.0000%;;;0;100\n",
	'nothing new, --ignore'
);

$run->( 'before', '-a', '-w', '0' );
is( $run->( 'after', '-a', '-w', '200' )->{code}, 0, 'under --warning' );
$run->( 'before', '-a', '-w', '0' );
is( $run->( 'after', '-a', '-w', '200', '-c', '100' )->{code}, 2, 'over --critical' );
$run->( 'before', '-a', '-w', '0' );
is( $run->( 'after', '-a', '-W', '0.5' )->{code}, 0, 'under --percent-warning' );
$run->( 'before', '-a', '-w', '0' );
is( $run->( 'after', '-i', 'eth0', '-W', '0.1' )->{code}, 1, 'over --percent-warning' );
$run->( 'before', '-a', '-w', '0' );
is( $run->( 'after', '-a', '-W', '0.2', '-C', '0.3' )->{code}, 2, 'over --percent-critical' );
$run->( 'before', '-a', '-w', '0' );
is( $run->( 'after', '-a', '-w', '200', '-W', '0.1' )->{code}, 1, 'percent worse than count' );

is(
	$run->( 'reset', '-a', '-w', '0' )->{stdout},
	"LINUX_NIC_DROPS OK - eth0 first check; eth1 first check\n",
	'counters went down'
);
is(
	$run->( 'after', '-i', 'eth9', '-i', 'lo', '-w', '0' )->{stdout},
	"LINUX_NIC_DROPS CRITICAL - eth9 is not there; lo first check\n",
	'not there, and --interface taking one without a device'
);
is(
	$run->( 'after', '-i', 'eth1', '-n', 'rx_out_of_buffer', '-w', '0' )->{stdout},
	"LINUX_NIC_DROPS UNKNOWN - eth1 has none of rx_out_of_buffer\n",
	'none of --counter'
);
like( $run->( 'after', '-i', 'eth0' )->{combined},                  qr/no range given/,       'no range' );
like( $run->( 'after', '-w', '0' )->{combined},                     qr/nothing to check/,     'no interface' );
like( $run->( 'after', '-i', 'a/b', '-w', '0' )->{combined},        qr/not a interface name/, 'bad --interface' );
like( $run->( 'after', '-a', '-n', '../x', '-w', '0' )->{combined}, qr/not a counter name/,   'bad --counter' );
{
	local $Monitoring::Sneck::Checks::base::OS = 'freebsd';
	like( $run->( 'after', '-a', '-w', '0' )->{combined}, qr/not supported on freebsd/, 'not Linux' );
}

done_testing();
