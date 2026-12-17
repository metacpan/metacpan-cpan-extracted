#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use System::Tasks;
use Monitoring::Sneck::DangerNoodle::Agent;

my $dir   = tempdir( CLEANUP => 1 );
my $tasks = System::Tasks->new(
	tmp_dir      => "$dir/tmp",
	sneck_cache  => "$dir/sneck.cache",
	rollback_dir => "$dir/rollback",
);

my $count = 0;

sub run_task {
	my ( $task, %opts ) = @_;
	$count++;
	$task->{id} //= $count;
	my $out    = "$dir/out$count";
	my $result = $tasks->run( task => $task, output_dir => $out, %opts );
	foreach my $stream (qw(stdout stderr combined)) {
		open( my $fh, '<', "$out/$stream" ) or die $OS_ERROR;
		$result->{$stream} = do { local $INPUT_RECORD_SEPARATOR; <$fh> };
		close($fh);
	}
	return $result;
} ## end sub run_task

my $result = run_task( { job_type => 'sneck_fetch' } );
is( $result->{state}, 'failed', 'missing sneck cache fails' );
like( $result->{stderr}, qr/sneck cache/, 'missing sneck cache message' );

open( my $fh, '>', "$dir/sneck.cache" ) or die $OS_ERROR;
print $fh '{"data":{}}';
close($fh);
$result = run_task( { job_type => 'sneck_fetch' } );
is( $result->{state},  'ok',          'sneck_fetch' );
is( $result->{stdout}, '{"data":{}}', 'sneck_fetch output' );

$result = run_task( { job_type => 'sneck_fetch', job_details => { confirm => 5 } } );
is( $result->{state}, 'errored', 'confirm refused' );
like( $result->{stderr}, qr/"confirm" is not for sneck_fetch tasks/, 'saying so' );

$result = run_task( { job_type => 'api_key_update' } );
is( $result->{state}, 'ok', 'api_key_update' );
like( $result->{new_api_key},                              qr/\A[0-9a-f]{64}\z/, 'new key' );
like( System::Tasks::Type::api_key_update::generate_key(), qr/\A[0-9a-f]{64}\z/, 'generate_key' );

$result = run_task( { job_type => 'cmdb_push', job_details => {} } );
is( $result->{state}, 'failed', 'cmdb_push without a cmdb_dir fails' );
like( $result->{stderr}, qr/cmdb_dir is not set/, 'saying so' );

# what every command of a task gets, delegated chain links saying which instance they run for
{
	my %for = (
		full_name => 'www:web:web-01',
		slug      => 'www',
		group     => 'web',
		instance  => 'web-01',
		hostname  => 'web-01.example.org',
	);
	is_deeply(
		Monitoring::Sneck::DangerNoodle::Agent::task_env( { id => 4, job_id => 2, for => \%for } ),
		{
			DANGERNOODLE_TASK_ID       => 4,
			DANGERNOODLE_JOB_ID        => 2,
			DANGERNOODLE_FOR_FULL_NAME => 'www:web:web-01',
			DANGERNOODLE_FOR_SLUG      => 'www',
			DANGERNOODLE_FOR_GROUP     => 'web',
			DANGERNOODLE_FOR_INSTANCE  => 'web-01',
			DANGERNOODLE_FOR_HOSTNAME  => 'web-01.example.org',
		},
		'task_env'
	);
	is(
		Monitoring::Sneck::DangerNoodle::Agent::task_env( { id => 4, for => { %for, hostname => 'x; reboot' } } )
			->{DANGERNOODLE_FOR_HOSTNAME},
		undef,
		'a hostname that is not one left out'
	);
	is_deeply(
		Monitoring::Sneck::DangerNoodle::Agent::task_env( { id => 4 } ),
		{ DANGERNOODLE_TASK_ID => 4, DANGERNOODLE_JOB_ID => '' },
		'only the IDs without for'
	);
	is_deeply(
		Monitoring::Sneck::DangerNoodle::Agent::task_env(
			{ id => 4, job_id => 2, for => { %for, hostname => '--all', instance => '-rf' } }
		),
		{
			DANGERNOODLE_TASK_ID       => 4,
			DANGERNOODLE_JOB_ID        => 2,
			DANGERNOODLE_FOR_FULL_NAME => 'www:web:web-01',
			DANGERNOODLE_FOR_SLUG      => 'www',
			DANGERNOODLE_FOR_GROUP     => 'web',
		},
		'values that could be taken as options left out'
	);

	my $task = {
		id          => 77,
		job_type    => 'shell',
		job_details => { run => 'echo "$DANGERNOODLE_TASK_ID $DANGERNOODLE_FOR_FULL_NAME"' },
		for         => \%for,
	};
	my $ran = run_task( $task, env => Monitoring::Sneck::DangerNoodle::Agent::task_env($task) );
	is( $ran->{stdout}, "77 www:web:web-01\n", 'set in the task\'s environment' );
}

done_testing;
