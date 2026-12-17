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
use Monitoring::Sneck::Checks::freebsd_uma_failures;

my $dir = TestTmp::dir();
local $Monitoring::Sneck::Checks::base::OS        = 'freebsd';
local $Monitoring::Sneck::Checks::base::STATE_DIR = $dir . '/state';

# a stand in vmstat, printing vmstat.json, or exiting 1 if vmstat.exit is there
my $vmstat = $dir . '/vmstat';
write_file( $vmstat, '#!' . $^X . "\n" . <<"END" );
if ( -e '$dir/vmstat.exit' ) { exit 1 }
open( my \$fh, '<', '$dir/vmstat.json' ) or exit 2;
print <\$fh>;
END
chmod( 0755, $vmstat );
local $Monitoring::Sneck::Checks::freebsd_uma_failures::VMSTAT = $vmstat;

# by name, { fail, limit, used }, set as the tests go
my %zones = (
	'pf states'    => { fail => 0,   limit => 100000, used => 500 },
	'socket'       => { fail => 0,   limit => 500000, used => 300 },
	'mbuf_cluster' => { fail => 0,   limit => 200000, used => 4000 },
	'64 Bucket'    => { fail => 100, limit => 0,      used => 800 },
	'vm pgcache'   => { fail => 0,   limit => 0,      used => 90000 },
);

# vm pgcache again, as for a second NUMA domain
my $pgcache_second_domain = { fail => 0, limit => 0, used => 10000 };

my $run = sub {
	my (@args) = @_;
	my @json_zones;
	foreach my $zone (
		( map { { name => $_, %{ $zones{$_} } } } sort( keys(%zones) ) ),
		{ name => 'vm pgcache', %{$pgcache_second_domain} }
		)
	{
		push( @json_zones, { %{$zone}, size => 256, free => 10, requests => 1000, sleep => 0, xdomain => 0 } );
	}
	write_file( $dir . '/vmstat.json',
		encode_json( { '__version' => '2', vmstat => { 'memory-zone-statistics' => { zone => \@json_zones } } } ) );
	return Monitoring::Sneck::Checks->run( check => 'freebsd_uma_failures', args => \@args, timeout => 5 );
}; ## end $run = sub

is( $run->()->{stdout}, "FREEBSD_UMA_FAILURES OK - first check, 3 zones\n",
	'first check, Bucket and pgcache left out' );
is(
	$run->()->{stdout},
	"FREEBSD_UMA_FAILURES OK - 0 failures since the last check in 3 zones | failures=0;0;;0\n",
	'no failures'
);

$zones{'pf states'}{fail} = 25;
$zones{'socket'}{fail}    = 2;
$zones{'64 Bucket'}{fail} = 5000;
is(
	$run->()->{stdout},
	"FREEBSD_UMA_FAILURES WARNING - 27 failures since the last check in 3 zones, pf states 25, socket 2"
		. " | failures=27;0;;0\n"
		. "pf states, 25 failed, 500 used, limit 100000\n"
		. "socket, 2 failed, 300 used, limit 500000\n",
	'failures, Bucket ones left out'
);
is( $run->()->{code}, 0, 'OK again once they stop' );

$zones{'pf states'}{fail} = 30;
is( $run->( '-c', '0' )->{code}, 2, 'over --critical' );
$zones{'pf states'}{fail} = 31;
is( $run->( '-w', '5' )->{code}, 0, 'under --warning' );
$zones{'pf states'}{fail} = 40;
is( $run->( '-x', '^pf ' )->{code}, 0, '--exclude' );
$zones{'socket'}{fail} = 3;
like( $run->( '-z', '^pf ', '-z', '^mbuf' )->{stdout},
	qr/\AFREEBSD_UMA_FAILURES OK - 0 failures since the last check in 2 zones /, '--zone' );

$zones{'64 Bucket'}{fail} = 5100;
$pgcache_second_domain->{fail} = 7;
like(
	$run->('-a')->{stdout},
	qr/\AFREEBSD_UMA_FAILURES WARNING - 107 failures since the last check in 5 zones, 64 Bucket 100, vm pgcache 7 \|/,
	'--all, zones sharing a name added up'
);

$zones{'pf states'}{fail} = 0;
is( $run->()->{code}, 0, 'fewer failures, as after a reboot, are only remembered' );

is( $run->( '-z', '(' )->{code}, 3, 'bad --zone' );

write_file( $dir . '/vmstat.exit', '' );
is( $run->()->{stdout}, 'FREEBSD_UMA_FAILURES UNKNOWN - ' . $vmstat . " -z exited 1\n", 'vmstat failing' );
unlink( $dir . '/vmstat.exit' );
write_file( $dir . '/vmstat.json', '{}' );
is(
	Monitoring::Sneck::Checks->run( check => 'freebsd_uma_failures', args => [] )->{stdout},
	'FREEBSD_UMA_FAILURES UNKNOWN - ' . $vmstat . " -z gave no zones\n",
	'no zones'
);

{
	local $Monitoring::Sneck::Checks::base::OS = 'linux';
	is( $run->()->{code}, 3, 'not FreeBSD is UNKNOWN' );
}

done_testing();
