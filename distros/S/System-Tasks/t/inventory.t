#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use JSON;
use System::Tasks;
use System::Tasks::Type::inventory;

my $dir   = tempdir( CLEANUP => 1 );
my $tasks = System::Tasks->new( tmp_dir => "$dir/tmp" );

my $count = 0;

sub run_task {
	my ($task) = @_;
	$count++;
	$task->{id} //= $count;
	my $out    = "$dir/out$count";
	my $result = $tasks->run( task => $task, output_dir => $out );
	foreach my $stream (qw(stdout stderr)) {
		open( my $fh, '<', "$out/$stream" ) or die $OS_ERROR;
		$result->{$stream} = do { local $INPUT_RECORD_SEPARATOR; <$fh> };
		close($fh);
	}
	return $result;
} ## end sub run_task

my $result = run_task( { job_type => 'inventory', job_details => { skip => 'network.arp' } } );
is( $result->{state}, 'errored', 'skip not a array' );
like( $result->{stderr}, qr/inventory skip is not a array/, 'saying so' );

$result = run_task( { job_type => 'inventory', job_details => { options => [] } } );
is( $result->{state}, 'errored', 'options not a hash' );
like( $result->{stderr}, qr/inventory options is not a hash/, 'saying so' );

$result = run_task( { job_type => 'inventory', job_details => { confirm => 5 } } );
is( $result->{state}, 'errored', 'confirm refused' );

{
	my $given;
	local $System::Tasks::Type::inventory::REPORT = sub {
		($given) = @_;
		return { hostname => 'web-01' };
	};
	$result = run_task( { job_type => 'inventory', id => 42 } );
	is( $result->{state},  'ok',                    'REPORT' );
	is( $result->{stdout}, '{"hostname":"web-01"}', 'its report is the output' );
	is( $given->{id},      42,                      'given the task' );

	local $System::Tasks::Type::inventory::REPORT = sub { die("no inventory\n") };
	$result = run_task( { job_type => 'inventory' } );
	is( $result->{state}, 'failed', 'REPORT dying fails' );
	is( $result->{exit},  1,        'exit 1' );
	like( $result->{stderr}, qr/no inventory/, 'with why' );
}

SKIP: {
	skip( 'inventory only supported on Linux and FreeBSD', 3 ) if $OSNAME ne 'linux' && $OSNAME ne 'freebsd';
	$result = run_task( { job_type => 'inventory', job_details => { skip => ['network'] } } );
	is( $result->{state}, 'ok', 'collected' );
	my $report = decode_json( $result->{stdout} );
	ok( ref( $report->{host} ) eq 'HASH', 'host is in it' );
	ok( !exists( $report->{network} ),    'network skipped' );
}

done_testing();
