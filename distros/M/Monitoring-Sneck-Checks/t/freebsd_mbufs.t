#!perl
use 5.014;
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin . '/lib';
use Test::More;
use File::Slurp qw(write_file);
use JSON;
use TestTmp;
use Monitoring::Sneck::Checks;
use Monitoring::Sneck::Checks::base;
use Monitoring::Sneck::Checks::freebsd_mbufs;

my $dir = TestTmp::dir();
local $Monitoring::Sneck::Checks::base::OS        = 'freebsd';
local $Monitoring::Sneck::Checks::base::STATE_DIR = $dir . '/state';

# a stand in netstat, printing netstat.json, or exiting with netstat.exit if it is there
my $netstat = $dir . '/netstat';
write_file( $netstat, '#!' . $^X . "\n" . <<"END" );
if ( -e '$dir/netstat.exit' ) { exit 1 }
open( my \$fh, '<', '$dir/netstat.json' ) or exit 2;
print <\$fh>;
END
chmod( 0755, $netstat );
local $Monitoring::Sneck::Checks::freebsd_mbufs::NETSTAT = $netstat;

{
	no warnings 'once';
	$INC{'BSD/Sysctl.pm'} = __FILE__;
	*BSD::Sysctl::sysctl = sub { return { 'kern.ipc.nmbufs' => 100000 }->{ $_[0] } };
}

# as netstat -m --libxo json gives on FreeBSD 15, the sendfile counters left out
my %stats = (
	'mbuf-current'        => 9000,
	'mbuf-total'          => 20000,
	'mbuf-failures'       => 0,
	'mbuf-sleeps'         => 0,
	'cluster-current'     => 4000,
	'cluster-total'       => 10000,
	'cluster-max'         => 200000,
	'cluster-failures'    => 0,
	'cluster-sleeps'      => 0,
	'packet-count'        => 40,
	'packet-failures'     => 0,
	'packet-sleeps'       => 0,
	'jumbo-count'         => 0,
	'jumbo-total'         => 1000,
	'jumbo-max'           => 100000,
	'jumbop-failures'     => 0,
	'jumbop-sleeps'       => 0,
	'jumbo9-count'        => 0,
	'jumbo9-total'        => 0,
	'jumbo9-max'          => 30000,
	'jumbo9-failures'     => 0,
	'jumbo9-sleeps'       => 0,
	'jumbo16-count'       => 0,
	'jumbo16-total'       => 0,
	'jumbo16-limit'       => 17000,
	'jumbo16-failures'    => 0,
	'jumbo16-sleeps'      => 0,
	'sfbufs-alloc-failed' => 0,
	'sfbufs-alloc-wait'   => 0,
);
my $run = sub {
	my (@args) = @_;
	write_file( $dir . '/netstat.json', encode_json( { 'mbuf-statistics' => \%stats } ) );
	return Monitoring::Sneck::Checks->run( check => 'freebsd_mbufs', args => \@args, timeout => 5 );
};

my $perfdata = ' | mbufs=20.0%;80;90;0;100 clusters=5.0%;80;90;0;100 jumbo_4k=1.0%;80;90;0;100'
	. " jumbo_9k=0.0%;80;90;0;100 jumbo_16k=0.0%;80;90;0;100\n";
is(
	$run->()->{stdout},
	'FREEBSD_MBUFS OK - mbufs 20.0%, clusters 5.0%, 4k jumbo clusters 1.0%, 9k jumbo clusters 0.0%,'
		. ' 16k jumbo clusters 0.0%'
		. $perfdata
		. "mbufs, 9000 in use, 20000 allocated, 100000 max, 0 denied, 0 delayed\n"
		. "clusters, 4000 in use, 10000 allocated, 200000 max, 0 denied, 0 delayed\n"
		. "mbuf+cluster packets, 40 in use, 0 denied, 0 delayed\n"
		. "4k jumbo clusters, 0 in use, 1000 allocated, 100000 max, 0 denied, 0 delayed\n"
		. "9k jumbo clusters, 0 in use, 0 allocated, 30000 max, 0 denied, 0 delayed\n"
		. "16k jumbo clusters, 0 in use, 0 allocated, 17000 max, 0 denied, 0 delayed\n"
		. "sfbufs, 0 denied, 0 delayed\n",
	'first run, the mbuf limit from kern.ipc.nmbufs'
);

$stats{'cluster-failures'} = 3;
$stats{'packet-failures'}  = 1;
like(
	$run->()->{stdout},
	qr/\AFREEBSD_MBUFS CRITICAL - .*, since the last check clusters 3 denied, mbuf\+cluster packets 1 denied \|/,
	'denied since the last run is CRITICAL'
);
is( $run->()->{code}, 0, 'and OK once they stop' );

$stats{'mbuf-sleeps'} = 5;
like(
	$run->()->{stdout},
	qr/\AFREEBSD_MBUFS WARNING - .*, since the last check mbufs 5 delayed \|/,
	'delayed since the last run is WARNING'
);

$stats{'cluster-failures'} = 0;
$stats{'mbuf-sleeps'}      = 0;
is( $run->()->{code}, 0, 'counters going down, as after a reboot, are only remembered' );

$stats{'cluster-total'} = 170000;
like( $run->()->{stdout}, qr/\AFREEBSD_MBUFS WARNING - mbufs 20.0%, clusters 85.0%, /, 'over --warning' );
$stats{'cluster-total'} = 190000;
is( $run->()->{code},                         2, 'over --critical' );
is( $run->( '-w', '96', '-c', '98' )->{code}, 0, '--warning and --critical' );

write_file( $dir . '/netstat.exit', '' );
is( $run->()->{stdout}, 'FREEBSD_MBUFS UNKNOWN - ' . $netstat . " -m exited 1\n", 'netstat failing' );
unlink( $dir . '/netstat.exit' );
write_file( $dir . '/netstat.json', '{}' );
is(
	Monitoring::Sneck::Checks->run( check => 'freebsd_mbufs', args => [] )->{stdout},
	'FREEBSD_MBUFS UNKNOWN - ' . $netstat . " -m gave no mbuf-statistics\n",
	'no mbuf-statistics'
);

{
	local $Monitoring::Sneck::Checks::base::OS = 'linux';
	is( $run->()->{code}, 3, 'not FreeBSD is UNKNOWN' );
}

done_testing();
