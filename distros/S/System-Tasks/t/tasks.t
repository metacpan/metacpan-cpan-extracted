#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use MIME::Base64 qw(encode_base64);
use Time::HiRes  qw(time);
use System::Tasks;

my $dir   = tempdir( CLEANUP => 1 );
my $tasks = System::Tasks->new(
	tmp_dir    => "$dir/tmp",
	kill_grace => 2,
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

my $result = run_task( { job_type => 'shell', job_details => { run => 'echo out; echo err >&2; exit 0' } } );
is( $result->{state},  'ok',    'shell ok' );
is( $result->{exit},   0,       'exit 0' );
is( $result->{stdout}, "out\n", 'stdout' );
is( $result->{stderr}, "err\n", 'stderr' );
like( $result->{combined}, qr/\Aout\nerr\n\z|\Aerr\nout\n\z/, 'combined has both' );
ok( $result->{end_time} >= $result->{start_time}, 'times' );

$result = run_task( { job_type => 'shell', job_details => { run => 'exit 3' } } );
is( $result->{state}, 'failed', 'non-zero is failed' );
is( $result->{exit},  3,        'exit 3' );

$result = run_task( { job_type => 'shell', job_details => { run => 'kill -9 $$' } } );
is( $result->{exit}, 137, 'signal exit is 128 + signal' );

$result = run_task(
	{
		job_type    => 'shell',
		job_details => { run => 'echo "$FOO $TASK_ID"', env => { FOO => 'bar', TASK_ID => 'job' } },
		id          => 77
	},
	env => { TASK_ID => 77 }
);
is( $result->{stdout}, "bar 77\n", 'job env, then the env given to run' );

$result = run_task( { job_type => 'shell', job_details => { run => 'pwd; cat - ; echo done' } } );
like( $result->{stdout}, qr/task-\d+-\w+\ndone\n\z/, 'runs in temp dir with closed stdin' );
my @left = glob("$dir/tmp/*");
is( scalar(@left), 0, 'temp dir removed' );

my $start = time;
$result = run_task( { job_type => 'shell', job_details => { run => 'sleep 30 & echo started' } } );
is( $result->{state}, 'ok', 'background child does not block' );
ok( time - $start < 10, 'did not wait on background child' );

$start = time;
$result
	= run_task( { job_type => 'shell', job_details => { run => 'sh -c "sleep 60" ; echo never' }, run_timeout => 2 } );
is( $result->{state}, 'run_timed_out', 'run timeout' );
ok( time - $start < 10, 'killed promptly' );
unlike( $result->{stdout}, qr/never/, 'process group killed' );

$start  = time;
$result = run_task( { job_type => 'shell', job_details => { run => 'trap "" TERM; sleep 60' }, run_timeout => 1 } );
is( $result->{state}, 'run_timed_out', 'TERM ignored, KILL used' );
ok( time - $start < 10, 'KILL after grace' );

my $checks = 0;
$result = run_task(
	{ job_type => 'shell', job_details => { run => 'sleep 60' } },
	check          => sub { return ++$checks >= 2 },
	check_interval => 1,
);
is( $result->{state}, 'canceled', 'canceled via check' );

my $stop = 0;
my $started;
$result = run_task(
	{ job_type => 'shell', job_details => { run => 'sleep 60' } },
	on_start => sub { $started = shift; $stop = 1 },
	stop     => \$stop,
);
is( $result->{state}, 'errored', 'stop flag gives errored' );
ok( defined($started), 'on_start called' );

$result = run_task(
	{
		job_type    => 'script',
		job_details =>
			{ script => "#!/bin/sh\ncat data.txt\n", files => { 'data.txt' => encode_base64("from file\n") } }
	}
);
is( $result->{state},  'ok',          'script' );
is( $result->{stdout}, "from file\n", 'script reads extra file' );

$result = run_task( { job_type => 'script', job_details => { script => "#!/nonexistent/interp\n" } } );
is( $result->{state}, 'errored', 'exec failure is errored' );
like( $result->{stderr}, qr/exec of .* failed/, 'exec failure message' );

$result = run_task( { job_type => 'script', job_details => { script => "x", files => { '../evil' => 'eA==' } } } );
is( $result->{state}, 'errored', 'unsafe file name is errored' );

{
	local $ENV{PATH} = '/nonexistent';
	$result = run_task( { job_type => 'ansible', job_details => { yaml => '- hosts: all' } } );
	is( $result->{state}, 'errored', 'missing ansible-playbook is errored' );
}

$result = run_task( { job_type => 'nope' } );
is( $result->{state}, 'errored', 'unknown job type is errored' );
like( $result->{stderr}, qr/unknown job type "nope"/, 'saying so' );

$result = run_task( { job_type => '../Tasks' } );
is( $result->{state}, 'errored', 'job type not a name is errored' );

# a task dying after changing something says so, with when it started
{

	package System::Tasks::Type::change_then_die;
	use Time::HiRes qw(sleep);

	sub run {
		my ( $class, $tasks ) = @_;
		$tasks->note_change;
		sleep(0.2);
		die("boom\n");
	}

	package main;
}
$INC{'System/Tasks/Type/change_then_die.pm'} = __FILE__;
my $died = run_task( { job_type => 'change_then_die', job_details => {} } );
is( $died->{state},   'errored', 'a type dying is errored' );
is( $died->{changed}, 1,         'with what it changed first' );
ok( $died->{end_time} - $died->{start_time} >= 0.15, 'and when it started, not when it died' );

# spawn leaves a task without job_details as it is
{
	my $no_details = { id => 98, run_timeout => 10 };
	open( my $null, '>', '/dev/null' ) or die $OS_ERROR;
	my $spawned
		= $tasks->spawn( $no_details, $dir, ['true'], { stdout => $null, stderr => $null, combined => $null }, {} );
	close($null);
	is( $spawned->{state}, 'ok', 'spawn without job_details' );
	ok( !exists( $no_details->{job_details} ), 'does not add them' );
}

# spawn's run_as, the user running the tests, its group checked too, and
# its stdin
{
	my $user_name  = getpwuid($EUID);
	my ($group_id) = split( ' ', $EGID );
	my $spawn_dir  = tempdir( CLEANUP => 1 );
	open( my $spawn_out, '>', "$spawn_dir/stdout" ) or die $OS_ERROR;
	open( my $null,      '>', '/dev/null' )         or die $OS_ERROR;
	my $spawned = $tasks->spawn(
		{ id => 97, run_timeout => 10, job_details => { run_as => $user_name, stdin => "fed\n" } },
		$spawn_dir,
		[ '/bin/sh', '-c', 'id -u; id -g; cat' ],
		{ stdout => $spawn_out, stderr => $null, combined => $null }, {}
	);
	close($spawn_out);
	close($null);
	open( my $spawn_in, '<', "$spawn_dir/stdout" ) or die $OS_ERROR;
	my $spawn_stdout = do { local $INPUT_RECORD_SEPARATOR; <$spawn_in> };
	close($spawn_in);
	is( $spawned->{state}, 'ok',                      'run_as works' );
	is( $spawn_stdout,     "$EUID\n$group_id\nfed\n", 'as that user and its group, with its stdin' );
}

# a shell task's stdin and run_as are not used, only spawn's callers set them
{
	my $ignored = run_task(
		{
			job_type    => 'shell',
			job_details => { run => 'id -u; cat; echo done', stdin => "fed\n", run_as => 'no_such_user_here' }
		}
	);
	is( $ignored->{state},  'ok',            'a shell task with stdin and run_as runs' );
	is( $ignored->{stdout}, "$EUID\ndone\n", 'as the runner, with /dev/null as stdin' );
}

# a Mojo::IOLoop singleton already using EV is refused, rather than losing exits
SKIP: {
	skip( 'EV not installed', 2 ) if !eval { require Mojo::Reactor::EV; 1 };
	my $ev_dir = tempdir( CLEANUP => 1 );
	my $script = <<'EOS';
BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::EV' }
use Mojo::IOLoop;
Mojo::IOLoop->singleton;
require System::Tasks;
my $tasks  = System::Tasks->new( tmp_dir => "$ARGV[0]/tmp" );
my $result = $tasks->run( task => { id => 1, job_type => 'shell', job_details => { run => 'true' } }, output_dir => "$ARGV[0]/out" );
print $result->{state}, "\n";
EOS
	my @include = map { '-I' . $_ } grep { !ref($_) } @INC;
	open( my $child, '-|', $EXECUTABLE_NAME, @include, '-e', $script, $ev_dir ) or die $OS_ERROR;
	my $ev_state = do { local $INPUT_RECORD_SEPARATOR; <$child> };
	close($child);
	is( $ev_state, "errored\n", 'a EV singleton made first errors the task' );
	open( my $stderr_fh, '<', "$ev_dir/out/stderr" ) or die $OS_ERROR;
	like( do { local $INPUT_RECORD_SEPARATOR; <$stderr_fh> }, qr/Mojo::IOLoop uses EV/, 'saying why' );
	close($stderr_fh);
} ## end SKIP:

# shell needs a run
foreach my $bad_run ( undef, '', [] ) {
	my $no_run = run_task( { job_type => 'shell', job_details => { run => $bad_run } } );
	is( $no_run->{state}, 'errored',
		'shell with run ' . ( ref($bad_run) || ( defined($bad_run) ? "'$bad_run'" : 'undef' ) ) . ' errors' );
	ok( !$no_run->{changed}, 'and changes nothing' );
	like( $no_run->{stderr}, qr/no "run" given/, 'saying why' );
}

# a command reaped by something else, here $SIG{CHLD} set to IGNORE, ends
# rather than hanging, as its exit is lost
{
	local $SIG{CHLD} = 'IGNORE';
	local $SIG{ALRM} = sub { BAIL_OUT('spawn hung with $SIG{CHLD} set to IGNORE') };
	alarm(30);
	my $reaped = run_task( { job_type => 'shell', job_details => { run => 'echo hi' }, run_timeout => 20 } );
	alarm(0);
	is( $reaped->{state},  'errored', 'reaped elsewhere is errored' );
	is( $reaped->{exit},   undef,     'with no exit' );
	is( $reaped->{stdout}, "hi\n",    'its output still read' );
	like( $reaped->{stderr}, qr/its exit could not be read, something else reaped it/, 'saying why' );
	ok( $reaped->{end_time} - $reaped->{start_time} < 10, 'and does not wait out the run timeout' );
}

# reboot tasks run shutdown, a fake one here so nothing reboots
{
	my $fake_bin = "$dir/fakebin";
	mkdir($fake_bin)                               or die $OS_ERROR;
	open( my $fake_fh, '>', "$fake_bin/shutdown" ) or die $OS_ERROR;
	print $fake_fh "#!/bin/sh\necho \"\$@\"\n";
	close($fake_fh);
	chmod( oct('0755'), "$fake_bin/shutdown" );
	BAIL_OUT('fake shutdown not made, refusing to risk the real one') if !-x "$fake_bin/shutdown";
	local $ENV{PATH} = $fake_bin;

	my $rebooted = run_task( { id => 70, job_type => 'reboot', job_details => { delay => 5 } } );
	is( $rebooted->{state},  'ok',              'reboot ok' );
	is( $rebooted->{stdout}, "-r +5 Task 70\n", 'reboot runs shutdown -r +DELAY' );
	is(
		run_task( { id => 71, job_type => 'reboot', job_details => {} } )->{stdout},
		"-r +1 Task 71\n",
		'reboot delay defaults to 1'
	);

	my $dry_reboot = run_task( { id => 72, job_type => 'reboot', job_details => { delay => 5, dry_run => 1 } } );
	is( $dry_reboot->{state},   'ok', 'reboot dry run ok' );
	is( $dry_reboot->{changed}, 0,    'and changes nothing' );
	is(
		$dry_reboot->{stdout},
		"dry run, would run $fake_bin/shutdown -r +5 Task 72\n",
		'and only says what it would run'
	);
	is( run_task( { job_type => 'reboot', job_details => { delay => 0, dry_run => 1 } } )->{state},
		'errored', 'reboot dry run still checks the delay' );

	my $multi_dry = run_task(
		{
			id          => 73,
			job_type    => 'multi',
			job_details => { dry_run => 1, steps => [ { name => 'rb', job_type => 'reboot', details => {} } ] }
		}
	);
	is( $multi_dry->{changed}, 0, 'multi dry run with a reboot step changes nothing' );
	unlike( $multi_dry->{stdout}, qr/^-r \+1 Task 73$/m, 'and does not run shutdown' );
	like( $multi_dry->{stdout}, qr/^dry run, would run \S+shutdown -r \+1 Task 73$/m, 'only says it would' );

	foreach my $bad_delay ( 0, 1441, 'soon' ) {
		my $bad = run_task( { job_type => 'reboot', job_details => { delay => $bad_delay } } );
		is( $bad->{state},  'errored', 'reboot refuses delay ' . $bad_delay );
		is( $bad->{stdout}, '',        'and runs nothing' );
	}
}

# the env given to run reaches every command, multi steps too, and only of that run
{
	my $ran = run_task(
		{
			job_type    => 'multi',
			job_details => {
				steps => [ { name => 'a', job_type => 'shell', details => { run => 'echo "for $FOR_HOST"' } } ]
			},
		},
		env => { FOR_HOST => 'web-01' }
	);
	like( $ran->{stdout}, qr/^for web-01$/m, 'a multi task\'s steps get it' );
	$ran = run_task( { job_type => 'shell', job_details => { run => 'echo "[${FOR_HOST:-none}]"' } } );
	is( $ran->{stdout}, "[none]\n", 'not left over for the next task' );
}

done_testing;
