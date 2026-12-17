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
use Monitoring::Sneck::Checks::freebsd_netisr_drops;

my $dir = TestTmp::dir();
local $Monitoring::Sneck::Checks::base::OS        = 'freebsd';
local $Monitoring::Sneck::Checks::base::STATE_DIR = $dir . '/state';

# a stand in netstat, printing netstat.json, or exiting 1 if it is not there
my $netstat = $dir . '/netstat';
write_file( $netstat, '#!' . $^X . "\n" . <<"END" );
open( my \$fh, '<', '$dir/netstat.json' ) or exit 1;
print <\$fh>;
END
chmod( 0755, $netstat );
local $Monitoring::Sneck::Checks::freebsd_netisr_drops::NETSTAT = $netstat;

# drops by workstream, then protocol, as netstat -Q --libxo json gives them with two netisr threads
my %drops = (
	0 => { ip => 0, arp => 0, ip6 => 0 },
	1 => { ip => 0, arp => 0, ip6 => 0 },
);
my %watermarks = ( ip => 256, arp => 3, ip6 => 1 );
my $run        = sub {
	my (@args) = @_;
	my @workstreams;
	foreach my $workstream ( sort( keys(%drops) ) ) {
		my @work;
		foreach my $name ( sort( keys( %{ $drops{$workstream} } ) ) ) {
			push(
				@work,
				{
					workstream          => $workstream + 0,
					cpu                 => $workstream + 0,
					name                => $name,
					length              => 0,
					watermark           => $workstream eq '1' ? $watermarks{$name} : 0,
					dispatched          => 1000,
					'hybrid-dispatched' => 0,
					'queue-drops'       => $drops{$workstream}{$name},
					queued              => 10,
					handled             => 1010,
				}
			);
		} ## end foreach my $name ( sort( keys( %{ $drops{$workstream...}})))
		push( @workstreams, { work => \@work } );
	} ## end foreach my $workstream ( sort( keys(%drops) ) )
	my @protocols = map { { name => $_, 'queue-limit' => 256, policy => 'default' } } ( 'ip', 'arp', 'ip6' );
	write_file( $dir . '/netstat.json',
		encode_json( { netisr => { protocol => \@protocols, workstream => \@workstreams } } ) );
	return Monitoring::Sneck::Checks->run( check => 'freebsd_netisr_drops', args => \@args, timeout => 5 );
}; ## end $run = sub

is( $run->()->{stdout}, "FREEBSD_NETISR_DROPS OK - first check, 3 protocols\n", 'first check' );
is(
	$run->()->{stdout},
	"FREEBSD_NETISR_DROPS OK - 0 drops since the last check in 3 protocols | drops=0;0;;0\n",
	'no drops'
);

$drops{0}{ip}  = 30;
$drops{1}{ip}  = 12;
$drops{1}{ip6} = 2;
is(
	$run->()->{stdout},
	"FREEBSD_NETISR_DROPS WARNING - 44 drops since the last check in 3 protocols, ip 42, ip6 2 | drops=44;0;;0\n"
		. "ip, 42 dropped, queue limit 256, high water mark 256\n"
		. "ip6, 2 dropped, queue limit 256, high water mark 1\n",
	'drops added up over workstreams'
);
is( $run->()->{code}, 0, 'OK again once they stop' );

$drops{0}{ip} = 100;
is( $run->( '-c', '50' )->{code}, 2, 'over --critical' );
$drops{0}{ip} = 110;
is( $run->( '-w', '20' )->{code}, 0, 'under --warning' );
$drops{0}{ip} = 200;
is( $run->( '-x', '^ip\z' )->{stdout},
	"FREEBSD_NETISR_DROPS OK - 0 drops since the last check in 2 protocols | drops=0;0;;0\n", '--exclude' );

$drops{0}{ip} = 0;
is( $run->()->{code},            0, 'fewer drops, as after a reboot, are only remembered' );
is( $run->( '-x', '(' )->{code}, 3, 'bad --exclude' );

write_file( $dir . '/netstat.json', '{"netisr": {}}' );
is(
	Monitoring::Sneck::Checks->run( check => 'freebsd_netisr_drops', args => [] )->{stdout},
	'FREEBSD_NETISR_DROPS UNKNOWN - ' . $netstat . " -Q gave no workstreams\n",
	'no workstreams'
);
unlink( $dir . '/netstat.json' );
is(
	Monitoring::Sneck::Checks->run( check => 'freebsd_netisr_drops', args => [] )->{stdout},
	'FREEBSD_NETISR_DROPS UNKNOWN - ' . $netstat . " -Q exited 1\n",
	'netstat failing'
);

{
	local $Monitoring::Sneck::Checks::base::OS = 'linux';
	is( $run->()->{code}, 3, 'not FreeBSD is UNKNOWN' );
}

done_testing();
