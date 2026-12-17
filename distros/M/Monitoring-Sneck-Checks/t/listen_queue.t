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
use Monitoring::Sneck::Checks::listen_queue;

my $dir = TestTmp::dir();
local $Monitoring::Sneck::Checks::base::STATE_DIR = $dir . '/state';
local $Monitoring::Sneck::Checks::base::PROC      = $dir . '/proc';
make_path( $dir . '/proc/net' );

# stand ins printing what is in a file named for their args, or exiting 1 if it is not there
foreach my $command ( 'netstat', 'ss' ) {
	write_file( $dir . '/' . $command, '#!' . $^X . "\n" . <<"END" );
open( my \$fh, '<', '$dir/$command' . join( '', \@ARGV ) ) or exit 1;
print <\$fh>;
END
	chmod( 0755, $dir . '/' . $command );
}
local $Monitoring::Sneck::Checks::listen_queue::NETSTAT = $dir . '/netstat';
local $Monitoring::Sneck::Checks::listen_queue::SS      = $dir . '/ss';

my $run = sub {
	my (@args) = @_;
	return Monitoring::Sneck::Checks->run( check => 'listen_queue', args => \@args, timeout => 5 );
};

# FreeBSD
{
	local $Monitoring::Sneck::Checks::base::OS = 'freebsd';
	my $listen = sub {
		my ( $web_queued, $fpm_queued ) = @_;
		write_file( $dir . '/netstat-Lan', <<"END" );
Current listen queue sizes (qlen/incqlen/maxqlen)
Proto Listen                           Local Address
tcp4  $web_queued/0/128                          *.80
tcp4  0/0/128                          127.0.0.1.8080
tcp6  0/0/128                          ::1.6980
tcp46 0/0/0                            *.25
unix  $fpm_queued/0/512                          /var/run/php fpm.sock
END
	}; ## end $listen = sub
	my $overflows = sub {
		write_file( $dir . '/netstat-sptcp--libxojson',
			'{"statistics": {"tcp": {"listen-queue-overflows": ' . $_[0] . ', "connection-drops": 3}}}' );
	};

	$listen->( 0, 0 );
	$overflows->(10);
	is(
		$run->()->{stdout},
		"LISTEN_QUEUE OK - 5 sockets, fullest tcp4 *:80 0 of 128 (0.0%) | fullest=0.0%;80;90;0;100\n",
		'first run, no overflows to compare to'
	);

	$listen->( 64, 3 );
	is(
		$run->()->{stdout},
		"LISTEN_QUEUE OK - 5 sockets, fullest tcp4 *:80 64 of 128 (50.0%), 0 overflows since the last check"
			. " | fullest=50.0%;80;90;0;100 overflows=0;0;;0\n"
			. "tcp4 *:80 64 of 128, 50.0%\n"
			. "unix /var/run/php fpm.sock 3 of 512, 0.6%\n",
		'queued, a backlog of 0 is 0%'
	);

	$listen->( 120, 0 );
	$overflows->(15);
	is(
		$run->()->{stdout},
		"LISTEN_QUEUE CRITICAL - 5 sockets, fullest tcp4 *:80 120 of 128 (93.8%), over the limit tcp4 *:80 120 of 128,"
			. " 5 overflows since the last check | fullest=93.8%;80;90;0;100 overflows=5;0;;0\n"
			. "tcp4 *:80 120 of 128, 93.8%\n",
		'over --critical, overflows'
	);
	$overflows->(20);
	is( $run->( '-x', '^tcp4 \*:80\z', '-W', '10' )->{code}, 0, '--exclude and --overflow-warning' );
	$overflows->(30);
	is( $run->( '-x', '^tcp4 \*:80\z', '-C', '5' )->{code}, 2, '--overflow-critical' );
	$overflows->(1);
	is( $run->( '-x', '^tcp4 \*:80\z' )->{code}, 0, 'fewer overflows, as after a reboot, are only remembered' );

	like(
		$run->( '-s', '^tcp6 ', '-s', '127\.0\.0\.1:8080' )->{stdout},
		qr/\ALISTEN_QUEUE OK - 2 sockets, fullest tcp4 127\.0\.0\.1:8080 0 of 128 \(0\.0%\), /,
		'--socket, addresses rejoined with a colon'
	);
	like( $run->( '-s', '^tcp6 \[::1\]:6980\z' )->{stdout}, qr/ - 1 socket, /, 'IPv6 in brackets' );
	is( $run->( '-s', 'nothing' )->{stdout}, "LISTEN_QUEUE UNKNOWN - no listening sockets found\n", 'none' );
	is( $run->( '-s', '(' )->{code},         3,                                                     'bad --socket' );

	unlink( $dir . '/netstat-sptcp--libxojson' );
	is( $run->()->{stderr}, 'LISTEN_QUEUE UNKNOWN - ' . $dir . "/netstat -sp tcp exited 1\n", 'netstat failing' );
}

# Linux
{
	local $Monitoring::Sneck::Checks::base::OS        = 'linux';
	local $Monitoring::Sneck::Checks::base::STATE_DIR = $dir . '/linux_state';
	write_file( $dir . '/ss-Hlntx', <<'END' );
tcp   LISTEN 0      4096         0.0.0.0:22        0.0.0.0:*
tcp   LISTEN 3900   4096            [::]:443          [::]:*
u_str LISTEN 0      511     /run/php/php-fpm.sock 12345            * 0
END
	my $overflows = sub {
		write_file(
			$dir . '/proc/net/netstat',
			"TcpExt: SyncookiesSent ListenOverflows ListenDrops\n"
				. "TcpExt: 0 $_[0] 9\n"
				. "IpExt: InNoRoutes\n"
				. "IpExt: 0\n"
		);
	};
	$overflows->(4);
	is(
		$run->()->{stdout},
		"LISTEN_QUEUE CRITICAL - 3 sockets, fullest tcp [::]:443 3900 of 4096 (95.2%),"
			. " over the limit tcp [::]:443 3900 of 4096 | fullest=95.2%;80;90;0;100\n"
			. "tcp [::]:443 3900 of 4096, 95.2%\n",
		'Linux, through ss'
	);
	$overflows->(6);
	like(
		$run->( '-s', 'unix' )->{stdout},
		qr/\ALISTEN_QUEUE WARNING - 1 socket, .*, 2 overflows since the last check \|/,
		'Linux overflows from /proc/net/netstat'
	);
}

{
	local $Monitoring::Sneck::Checks::base::OS = 'solaris';
	is( $run->()->{code}, 3, 'other OSes are UNKNOWN' );
}

done_testing();
