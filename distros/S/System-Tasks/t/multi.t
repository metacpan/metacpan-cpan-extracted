#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use JSON       ();
use System::Tasks;
use System::Tasks::UnitConfig;

my $dir   = tempdir( CLEANUP => 1 );
my $tasks = System::Tasks->new( tmp_dir => "$dir/tmp", kill_grace => 1 );

my $count = 0;

# Runs a multi task of the steps given, returning the result with stdout.
sub run_multi {
	my ( $steps, %details ) = @_;
	$count++;
	my $out    = "$dir/out$count";
	my $result = $tasks->run(
		task => {
			id          => $count,
			job_type    => 'multi',
			job_details => { steps => $steps, %details },
			run_timeout => 60
		},
		output_dir => $out,
	);
	open( my $fh, '<', "$out/stdout" ) or die($OS_ERROR);
	$result->{stdout} = do { local $INPUT_RECORD_SEPARATOR; <$fh> };
	close($fh);
	$result->{by_name} = { map { $_->{name} => $_ } @{ $result->{step_results} // [] } };
	return $result;
} ## end sub run_multi

my $shell = sub {
	my ( $name, $run, %opts ) = @_;
	return { name => $name, job_type => 'shell', details => { run => $run }, %opts };
};

# in turn, with when
my $result = run_multi(
	[
		$shell->( 'first',  'echo one' ),
		$shell->( 'second', 'echo two',   when => 'changed:first' ),
		$shell->( 'third',  'echo three', when => 'unchanged:first' ),
		$shell->( 'fourth', 'echo four',  when => 'failed:first' ),
	]
);
is( $result->{state}, 'ok', 'ok' );
is_deeply(
	[ map { $_->{name} . ':' . $_->{state} } @{ $result->{step_results} } ],
	[ 'first:ok', 'second:ok', 'third:skipped', 'fourth:skipped' ],
	'when conditions'
);
is( $result->{by_name}{first}{changed}, 1, 'a shell step that worked changed something' );
is( $result->{changed},                 1, 'so the task did' );
like( $result->{stdout}, qr/=== step first, shell ===\none\n/, 'output headed by step' );
like(
	$result->{stdout},
	qr/=== summary ===\nfirst: ok, changed\nsecond: ok, changed\nthird: skipped, when unchanged:first was not met\n/,
	'summary'
);
ok( defined( $result->{by_name}{first}{start_time} ) && defined( $result->{by_name}{first}{end_time} ), 'times' );

# changed_exit
$result = run_multi(
	[
		$shell->( 'check',   'exit 2',       changed_exit => 2 ),
		$shell->( 'same',    'exit 0',       changed_exit => 2 ),
		$shell->( 'reload',  'echo reload',  when         => 'changed:check' ),
		$shell->( 'restart', 'echo restart', when         => 'changed:same' ),
	]
);
is( $result->{state}, 'ok', 'changed_exit is ok' );
is_deeply(
	[ map { $_->{name} . ':' . $_->{state} . ':' . $_->{changed} } @{ $result->{step_results} } ],
	[ 'check:ok:1', 'same:ok:0', 'reload:ok:1', 'restart:skipped:0' ],
	'changed_exit says what changed'
);

# on_failure
$result = run_multi( [ $shell->( 'bad', 'exit 3' ), $shell->( 'after', 'echo after' ) ] );
is( $result->{state},                 'failed',          'stop fails the task' );
is( $result->{exit},                  3,                 'with the step\'s exit' );
is( $result->{by_name}{after}{state}, 'not_run',         'the rest not run' );
is( $result->{by_name}{after}{why},   'step bad failed', 'saying why' );

$result = run_multi( [ $shell->( 'bad', 'exit 3', on_failure => 'continue' ), $shell->( 'after', 'echo after' ) ] );
is( $result->{state},                 'failed', 'continue still fails the task' );
is( $result->{by_name}{after}{state}, 'ok',     'but the rest run' );

$result = run_multi( [ $shell->( 'bad', 'exit 3' ), $shell->( 'after', 'echo after' ) ], on_failure => 'ignore' );
is( $result->{state},                 'ok',     'ignore from the task' );
is( $result->{by_name}{bad}{state},   'failed', 'the step still says it failed' );
is( $result->{by_name}{after}{state}, 'ok',     'and the rest run' );

$result = run_multi(
	[
		$shell->( 'bad',     'exit 3',       on_failure => 'continue' ),
		$shell->( 'cleanup', 'echo cleanup', when       => 'failed:bad' )
	]
);
is( $result->{by_name}{cleanup}{state}, 'ok', 'failed: runs after a failure' );

# step timeout
$result = run_multi(
	[ $shell->( 'slow', 'sleep 10', timeout => 1, on_failure => 'continue' ), $shell->( 'after', 'echo after' ) ] );
is( $result->{by_name}{slow}{state},  'run_timed_out', 'step timeout' );
is( $result->{by_name}{after}{state}, 'ok',            'is a failure, not the end' );
is( $result->{state},                 'failed',        'that fails the task' );

# dry run
$result = run_multi( [ $shell->( 'first', 'echo one' ), $shell->( 'second', 'echo two', when => 'changed:first' ) ],
	dry_run => JSON::true() );
is( $result->{state}, 'ok', 'dry run ok' );
is_deeply( [ map { $_->{state} } @{ $result->{step_results} } ], [ 'skipped', 'skipped' ], 'shell steps not run' );
unlike( $result->{stdout}, qr/^one$/m, 'really not run' );
like( $result->{stdout}, qr/dry run, nothing was changed/, 'said' );

# a step dying is errored, as a failure
{
	no warnings qw(redefine once);
	local *System::Tasks::UnitConfig::run = sub { die("no kernel\n") };
	$result = run_multi(
		[ { name => 'kernel', job_type => 'kernel_config', details => {} }, $shell->( 'after', 'true' ) ] );
	is( $result->{by_name}{kernel}{state}, 'errored', 'errored step' );
	is( $result->{by_name}{after}{state},  'not_run', 'stops the rest' );
	is( $result->{state},                  'failed',  'fails the task' );
}

# a when or on_failure not taken is refused before any step runs
foreach my $bad (
	[
		[ $shell->( 'first', 'echo one' ), $shell->( 'second', 'echo two', when => 'change:first' ) ],
		{}, qr/step second when is not changed:/
	],
	[
		[ $shell->( 'first', 'echo one' ), $shell->( 'second', 'echo two', when => 'changed' ) ],
		{}, qr/step second when is not changed:/
	],
	[
		[ $shell->( 'first', 'echo one' ), $shell->( 'second', 'echo two', when => 'changed:frist' ) ],
		{}, qr/step second when names frist, not a earlier step/
	],
	[
		[ $shell->( 'first', 'echo one', when => 'changed:second' ), $shell->( 'second', 'echo two' ) ],
		{}, qr/step first when names second, not a earlier step/
	],
	[
		[ $shell->( 'first', 'echo one', on_failure => 'abort' ) ],
		{},
		qr/step first on_failure is not stop, continue, or ignore/
	],
	[
		[ $shell->( 'first', 'echo one' ) ],
		{ on_failure => 'abort' },
		qr/on_failure "abort" is not stop, continue, or ignore/
	],
	[
		[ $shell->( 'first', 'echo one' ), { name => 'nested', job_type => 'multi', details => { steps => [] } } ],
		{},
		qr/step nested is a multi, which can not be a step/
	],
	[
		[ $shell->( 'first', 'echo one' ), { name => 'setup', job_type => 'ensure', details => {} } ],
		{}, qr/step setup is a ensure, which can not be a step/
	],
	)
{
	my ( $steps, $task_details, $error ) = @{$bad};
	my $refused = run_multi( $steps, %{$task_details} );
	is( $refused->{state}, 'errored', 'refused: ' . $error );
	open( my $stderr_fh, '<', "$dir/out$count/stderr" ) or die($OS_ERROR);
	like( do { local $INPUT_RECORD_SEPARATOR; <$stderr_fh> }, $error, 'saying why' );
	close($stderr_fh);
	unlike( $refused->{stdout}, qr/^one$/m, 'and no step run' );
} ## end foreach my $bad ( [ [ $shell->( 'first', 'echo one'...)]])

done_testing();
