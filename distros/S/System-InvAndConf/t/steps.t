#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use File::Temp  qw(tempdir);
use System::InvAndConf::Steps;

my $run_step = \&System::InvAndConf::Steps::run_step;

my ( $exit, $output ) = $run_step->( { command => [ 'sh', '-c', 'echo out; echo err >&2; exit 3' ], env => {} }, 10 );
is( $exit,   3,            'exit code' );
is( $output, "out\nerr\n", 'stderr merged into stdout' );

( $exit, $output )
	= $run_step->( { command => [ 'sh', '-c', 'echo "$STEPS_TEST"' ], env => { STEPS_TEST => 'set' } }, 10 );
is( $output, "set\n", 'env set' );
ok( !exists( $ENV{STEPS_TEST} ), 'only for the command' );

( $exit, $output ) = $run_step->( { command => ['cat'] }, 10 );
is_deeply( [ $exit, $output ], [ 0, '' ], 'stdin on /dev/null, env optional' );

my $big = ( 'x' x 1023 . "\n" ) x 256;
( $exit, $output ) = $run_step->( { command => ['cat'], env => {}, stdin => $big }, 10 );
is( $exit, 0, 'stdin given' );
ok( $output eq $big, 'all of a stdin larger than a pipe buffer fed' );

# Test::More turns on autoflush for STDOUT, which the child inherits and
# which would hide a lost error. Its own output goes to its own handles.
{
	my $previous = select(STDOUT);
	$| = 0;
	select($previous);
}
( $exit, $output ) = $run_step->( { command => ['/nonexistent/steps-test'], env => {} }, 10 );
is( $exit, 127, 'a command not there' );
like( $output, qr{could not run /nonexistent/steps-test}, 'saying so' );

# a lookup of a user not there can take seconds with winbind or sssd
( $exit, $output ) = $run_step->( { command => ['true'], env => {}, run_as => 'no-such-user-steps-test' }, 120 );
is( $exit,   126,                                 'a run_as user not there' );
is( $output, "no user no-such-user-steps-test\n", 'saying so' );

my @chunks;
( $exit, $output )
	= $run_step->( { command => [ 'sh', '-c', 'echo started; sleep 30' ], env => {} }, 1, sub { push( @chunks, @_ ) } );
is( $exit, -1, 'timed out' );
like( $output, qr/\Astarted\n.*timed out\n\z/s, 'with the output so far' );
is_deeply( \@chunks, ["started\n"], 'on_output given each chunk' );

my $closed_started = time();
( $exit, $output )
	= $run_step->( { command => [ 'sh', '-c', 'exec >/dev/null 2>&1; sleep 30' ], env => {} }, 1 );
is( $exit,   -1,            'timed out after closing its output' );
is( $output, "timed out\n", 'saying so' );
ok( time() - $closed_started < 10, 'and killed, not waited for' );

( $exit, $output ) = $run_step->( { command => [ 'echo', 'hi' ], env => {} }, 1, sub { die("handler\n") } );
is( $exit,   -1,                              'on_output dying' );
is( $output, "hi\non_output died: handler\n", 'saying so, not timed out' );
# the alarm left set would kill this process by now
sleep(2);
pass('the alarm turned off');

# file steps, under a fake root so paths go through root_path
my $root       = tempdir( CLEANUP => 1 );
my $apply_file = \&System::InvAndConf::Steps::apply_file_step;
my $restore    = \&System::InvAndConf::Steps::restore_file_step;
my $mode_of    = sub { return ( stat( $root . $_[0] ) )[2] & oct('07777') };
{
	local $System::InvAndConf::Util::ROOT = $root;

	is_deeply(
		[
			$apply_file->(
				{ name => 'write', path => '/etc/a/new.conf', content => "a=1\n", mode => oct('0600') }
			)
		],
		[ 0, "wrote /etc/a/new.conf\n" ],
		'write, naming the path as given'
	);
	is( read_file("$root/etc/a/new.conf"), "a=1\n",     'under the root, its dir made' );
	is( $mode_of->('/etc/a/new.conf'),     oct('0600'), 'with its mode' );
	$apply_file->( { name => 'write', path => '/etc/a/plain.conf', content => "x\n" } );
	is( $mode_of->('/etc/a/plain.conf'), oct('0644'), '0644 by default' );

	my $edit = { name => 'edit', path => '/etc/a/new.conf', original => "a=1\n", content => "a=2\n" };
	is_deeply( [ $apply_file->($edit) ], [ 0, "edited /etc/a/new.conf\n" ], 'edit' );
	is( $mode_of->('/etc/a/new.conf'), oct('0600'), 'its mode kept' );
	is_deeply(
		[ $apply_file->($edit) ],
		[ 1, "/etc/a/new.conf changed since the plan was made\n" ],
		'an edit of a changed file refused'
	);

	chmod( oct('0600'), "$root/etc/a/plain.conf" );
	$apply_file->(
		{ name => 'write', path => '/etc/a/plain.conf', content => "y\n", mode => oct('0640'), no_perms => 1 } );
	is( read_file("$root/etc/a/plain.conf"), "y\n", 'no_perms still written' );
	isnt( $mode_of->('/etc/a/plain.conf'), oct('0640'), 'without its mode set' );

	write_file( "$root/etc/a/target", "target\n" );
	symlink( "$root/etc/a/target", "$root/etc/a/linked" ) or die($!);
	$apply_file->( { name => 'write', path => '/etc/a/linked', content => "over\n" } );
	ok( !-l "$root/etc/a/linked", 'a symlink written over is replaced' );
	is( read_file("$root/etc/a/target"), "target\n", 'not written through' );

	is_deeply( [ $apply_file->( { name => 'symlink', path => '/etc/a/linked', target => '/usr/share/zoneinfo/UTC' } ) ],
		[ 0, "linked /etc/a/linked to /usr/share/zoneinfo/UTC\n" ], 'symlink' );
	is( readlink("$root/etc/a/linked"), '/usr/share/zoneinfo/UTC', 'replacing the file' );

	symlink( "$root/nowhere", "$root/etc/a/dangling" ) or die($!);
	is_deeply(
		[ $apply_file->( { name => 'delete', path => '/etc/a/dangling' } ) ],
		[ 0, "deleted /etc/a/dangling\n" ],
		'a dangling symlink deleted'
	);
	ok( !-l "$root/etc/a/dangling", 'gone' );
	is( ( $apply_file->( { name => 'delete', path => '/etc/a/dangling' } ) )[0], 0, 'a delete of what is gone done' );

	is_deeply( [ $apply_file->( { name => 'mkdir', path => '/srv/x/y' } ) ], [ 0, "made /srv/x/y\n" ], 'mkdir' );
	ok( -d "$root/srv/x/y", 'with its parents' );
	is( ( $apply_file->( { name => 'nope', path => '/x' } ) )[0], 1, 'an unknown step fails' );

	# a jail's file, refused if a part of its path is a symlink inside it
	make_path("$root/jails/www/etc");
	my %jail_step = (
		name     => 'write',
		path     => '/jails/www/etc/login.conf',
		root     => '/jails/www',
		relative => '/etc/login.conf',
		content  => "j\n"
	);
	is( ( $apply_file->( \%jail_step ) )[0],         0,     'a jail file' );
	is( read_file("$root/jails/www/etc/login.conf"), "j\n", 'under its root' );
	rename( "$root/jails/www/etc", "$root/jails/www/etc.real" ) or die($!);
	symlink( '/etc', "$root/jails/www/etc" )                    or die($!);
	is_deeply(
		[ $apply_file->( \%jail_step ) ],
		[ 1, "/jails/www/etc/login.conf is reached through a symlink inside the jail\n" ],
		'refused through a symlink inside the jail'
	);

	# putting files back after a check fails
	$apply_file->( { name => 'write', path => '/etc/r/new', content => "n\n" } );
	is( $restore->( { name => 'write', path => '/etc/r/new' } ), "removed /etc/r/new\n", 'a write undone' );
	ok( !-e "$root/etc/r/new", 'removed' );
	write_file( "$root/etc/r/edited", "changed\n" );
	is(
		$restore->( { name => 'edit', path => '/etc/r/edited', original => "before\n" } ),
		"put /etc/r/edited back\n",
		'an edit undone'
	);
	is( read_file("$root/etc/r/edited"), "before\n", 'to its original' );
	chmod( oct('0640'), "$root/etc/r/edited" );
	$restore->( { name => 'edit', path => '/etc/r/edited', original => "again\n" } );
	is( $mode_of->('/etc/r/edited'), oct('0640'), 'its mode kept' );
	is(
		$restore->( { name => 'delete', path => '/etc/r/edited' } ),
		"could not put /etc/r/edited back, the delete step is not undone\n",
		'a delete not undone'
	);
	is( read_file("$root/etc/r/edited"), "again\n", 'nothing written for it' );

	# the mode is set before the file is there, so never looser
	my @temps = glob("$root/etc/a/.dangernoodle-*");
	is( scalar(@temps), 0, 'no temp files left' );
}

# a command killed by a signal is never a success
( $exit, $output ) = $run_step->( { command => [ 'sh', '-c', 'kill -SEGV $$' ], env => {} }, 10 );
is( $exit, 139, 'killed by SIGSEGV, 128 plus 11' );
like( $output, qr/killed by signal 11\n\z/, 'saying so' );
my $signal_result
	= System::InvAndConf::Steps::apply( { steps => [ { name => 'x', command => [ 'sh', '-c', 'kill -KILL $$' ] } ] } );
is( $signal_result->{ok},              0,        'an apply with one fails' );
is( $signal_result->{steps}[0]{state}, 'failed', 'its step failed' );

# a run hook giving no exit code
{
	my @warnings;
	local $SIG{__WARN__} = sub { push( @warnings, @_ ) };
	my $hook_result = System::InvAndConf::Steps::apply( { steps => [ { name => 'x', command => ['true'] } ] },
		run => sub { return ( undef, '' ) } );
	is( $hook_result->{steps}[0]{exit}, -1, 'an undef exit is -1' );
	is_deeply( \@warnings, [], 'without warnings' );
}

# working out a file step
my $file_step = \&System::InvAndConf::Steps::file_step;
is_deeply(
	[ $file_step->( path => '/etc/f', current => undef, content => "a\n" ) ],
	[ { kind => 'file', path => '/etc/f', name => 'write', content => "a\n", summary => 'write /etc/f' } ],
	'a write, no item key without one'
);
is_deeply(
	[ $file_step->( path => '/etc/f', current => "a\n", content => "b\n", item => 'f' ) ],
	[
		{
			kind     => 'file',
			path     => '/etc/f',
			item     => 'f',
			name     => 'edit',
			content  => "b\n",
			original => "a\n",
			summary  => 'edit /etc/f'
		}
	],
	'an edit, with its item'
);
is_deeply( [ $file_step->( path => '/etc/f', current => "a\n", content => "a\n" ) ], [], 'nothing when so' );
is_deeply(
	[ $file_step->( path => '/etc/f', current => "a\n", content => '', delete_empty => 1 ) ],
	[ { kind => 'file', path => '/etc/f', name => 'delete', summary => 'delete /etc/f' } ],
	'delete_empty, a delete'
);
is_deeply( [ $file_step->( path => '/etc/f', current => undef, content => '', delete_empty => 1 ) ],
	[], 'or nothing if not there' );

# an arg file, its path the last arg, gone after
( $exit, $output ) = $run_step->( { command => [ 'sh', '-c', 'cat "$0"; echo "$0"' ], arg_file => "secret\n" }, 10 );
my ( $arg_text, $arg_path ) = split( /\n/, $output );
is( $arg_text, 'secret', 'arg_file contents passed as a file' );
ok( !-e $arg_path, 'and removed after' );

# applying a plan, by group
my $apply = \&System::InvAndConf::Steps::apply;
{
	local $System::InvAndConf::Util::ROOT = $root;
	write_file( "$root/etc/checked.conf", "old\n" );
	my $result = $apply->(
		{
			steps => [
				{ name => 'one',   group   => 'a',                        command      => [ 'sh', '-c', 'exit 2' ] },
				{ name => 'two',   group   => 'a',                        command      => ['true'] },
				{ name => 'three', group   => 'b',                        command      => ['true'] },
				{ name => 'four',  needs   => [ 'b', 'a' ],               command      => ['true'] },
				{ name => 'five',  needs   => 'b',                        command      => ['true'] },
				{ name => 'six',   command => [ 'sh', '-c', 'exit 100' ], ok_exits     => [ 0, 100 ] },
				{ name => 'seven', command => [ 'echo', 'ERROR: bad' ],   fail_pattern => qr/^ERROR/m },
				{ name => 'eight', command => [ 'echo', '/usr  h' ],      expect       => [ '/usr', '/srv' ] },
				{
					name     => 'edit',
					summary  => 'nine',
					group    => 'c',
					path     => '/etc/checked.conf',
					original => "old\n",
					content  => "new\n"
				},
				{
					name    => 'ten',
					group   => 'c',
					check   => 1,
					rerun   => [ 'echo', 'reran' ],
					command => [ 'sh',   '-c', 'exit 1' ]
				},
				{ name => 'eleven', group => 'c', command => ['true'] },
			]
		}
	);
	my %by_name = map { ( $_->{summary} // $_->{name} ) => $_ } @{ $result->{steps} };
	is( $result->{ok},           0,                                          'apply, not ok' );
	is( $by_name{two}{exit},    -1,                                          'the rest of a failed group not done' );
	is( $by_name{two}{output},  "not done, as an earlier step of a failed\n", 'saying why' );
	is( $by_name{three}{exit},  0,                                           'another group still done' );
	is( $by_name{four}{output}, "not done, as a, which it needs, failed\n",  'one needing a failed group not done' );
	is( $by_name{five}{exit},   0,                                           'one needing a group that was fine done' );
	is( $by_name{six}{exit},    100,                                         'an exit in ok_exits kept' );
	is( $by_name{seven}{exit},  1, 'fail_pattern fails a command that exited fine' );
	like( $by_name{seven}{output}, qr/the output says it failed\n\z/, 'saying so' );
	like( $by_name{eight}{output}, qr/not in the output: \/srv\n\z/,  'expect' );
	is( $by_name{nine}{path}, '/etc/checked.conf', 'a file step result has its path' );
	is_deeply( $by_name{ten}{command}, [ 'sh', '-c', 'exit 1' ], 'a command result its command' );
	like(
		$by_name{ten}{output},
		qr{put /etc/checked.conf back\nreran\n\z},
		'a failed check puts its group back, then reruns'
	);
	is( read_file("$root/etc/checked.conf"), "old\n", 'put back' );
	is( $by_name{eleven}{exit},              -1,      'and the rest of its group not done' );
	is( $by_name{one}{group},                'a',     'results have the group' );

	my $ok_result
		= $apply->( { steps => [ { name => 'fine', command => [ 'sh', '-c', 'exit 100' ], ok_exits => [100] } ] } );
	is( $ok_result->{ok}, 1, 'ok with an exit in ok_exits' );

	my $late = $apply->(
		{ steps => [ { name => 'slow', command => [ 'sleep', '5' ] }, { name => 'after', command => ['true'] } ] },
		timeout => 1
	);
	is_deeply( [ map { $_->{exit} } @{ $late->{steps} } ], [ -1, -1 ], 'timed out' );
	is( $late->{steps}[1]{output}, "not done, out of time\n", 'and the rest not done once out of time' );
}

# hooks, for a caller running commands its own way
{
	local $System::InvAndConf::Util::ROOT = $root;
	my ( @ran, @before, @after, @said );
	my $hooked = $apply->(
		{
			steps => [
				{ name => 'write',  path    => '/etc/hooked.conf', content => "h\n", summary => 'write it' },
				{ name => 'first',  command => ['one'] },
				{ name => 'cancel', command => ['two'] },
				{ name => 'never',  command => ['three'] },
			]
		},
		run => sub {
			my ( $step, $left ) = @_;
			push( @ran, [ $step->{command}[0], $left > 0 ? 1 : 0 ] );
			return ( 0, "ran one\n" ) if $step->{name} eq 'first';
			return ( -1, "cancelled\n", 1 );
		},
		before    => sub { push( @before, $_[0]{name} ) },
		after     => sub { push( @after,  [ $_[0]{name}, $_[1]{state} ] ) },
		on_output => sub { push( @said,   [@_] ) },
	);
	is_deeply( \@ran,    [ [ 'one', 1 ], [ 'two', 1 ] ], 'run in place of run_step, given the time left' );
	is_deeply( \@before, [qw(write first cancel)],       'before each step done' );
	is_deeply(
		\@after,
		[ [ 'write', 'done' ], [ 'first', 'done' ], [ 'cancel', 'failed' ], [ 'never', 'not_done' ] ],
		'after each, with its state'
	);
	is( $hooked->{steps}[3]{output}, "not done, as the steps left were stopped\n", 'the rest not done once stopped' );
	is_deeply( \@said, [ [ "wrote /etc/hooked.conf\n", '' ] ], 'on_output given a file step, not a failure' );

	@said = ();
	$apply->(
		{ steps => [ { name => 'echo', command => [ 'echo', 'ERROR: x' ], fail_pattern => qr/ERROR/ } ] },
		on_output => sub { push( @said, [@_] ) }
	);
	is_deeply( $said[-1], [ "the output says it failed\n", 1 ], 'why a command failed, as a failure' );
}

is( System::InvAndConf::Steps::check_output( { expect => ['/srv'] }, "/srv  *\n" ), undef, 'check_output, fine' );
is( System::InvAndConf::Steps::check_output( {},                     undef ),       undef, 'nothing to check' );

# starting a plan and putting steps in it
{

	package Fake::Steps::Config;
	our $facts_calls = 0;
	sub check_config { my ( $class, $config ) = @_; return $config->{bad} ? ('bad is set') : () }
	sub facts        { $facts_calls++;              return { root => 0 } }

	package main;
}
my $start_plan = \&System::InvAndConf::Steps::start_plan;
ok( !eval { $start_plan->( 'Fake::Steps::Config', 'fake', config => { bad => 1 }, dry_run => 1 ); 1 },
	'a config not valid dies' );
is( $@, "the config is not valid, bad is set\n", 'with its errors' );
ok( !eval { $start_plan->( 'Fake::Steps::Config', 'fake', config => {} ); 1 }, 'not root dies' );
is( $@, "fake changes need to run as root\n", 'saying what' );
my ( $started, $facts ) = $start_plan->( 'Fake::Steps::Config', 'fake', config => {}, dry_run => 1 );
is_deeply( $started, { dry_run => 1, steps => [], not_run => [], skipped => [] }, 'a dry run plan' );
is_deeply( $facts,   { root    => 0 },                                            'with the facts' );
$Fake::Steps::Config::facts_calls = 0;
( $started, $facts ) = $start_plan->( 'Fake::Steps::Config', 'fake', config => {}, facts => { root => 1 } );
is_deeply(
	[ $started->{dry_run}, $facts,        $Fake::Steps::Config::facts_calls ],
	[ 0,                   { root => 1 }, 0 ],
	'facts given are used'
);

my $add_steps = \&System::InvAndConf::Steps::add_steps;
my $command   = { name => 'restart', summary => 'restart x', command => [ 'service', 'x', 'restart' ] };
my $own_env   = { name => 'env',     summary => 'env',       command => ['env'], env => { A => 1 } };
my $file      = { name => 'write',   summary => 'write /x',  path    => '/x', content => '' };
$add_steps->( $started, $command, $own_env, $file );
is_deeply( $started->{steps}, [ $command, $own_env, $file ], 'steps put in, in order' );
is( $command->{env}{LC_ALL}, 'C', 'a command given the env' );
is_deeply( $own_env->{env}, { A => 1 }, 'its own env kept' );
ok( !exists( $file->{env} ), 'a file step given none' );
my $dry = { dry_run => 1, steps => [], not_run => [] };
$add_steps->( $dry, { name => 'restart', summary => 'restart x', command => ['service'] } );
is_deeply( [ scalar( @{ $dry->{steps} } ), scalar( @{ $dry->{not_run} } ) ], [ 0, 1 ], 'a dry run, in not_run' );
ok( !eval { $add_steps->( $dry, { name => 'restart', command => ['service'] } ); 1 }, 'a step not well formed dies' );
is( $@, "step ? is not well formed, no summary\n", 'saying why' );

is_deeply( [ System::InvAndConf::Steps::step_errors($command) ], [], 'a command step is well formed' );
is_deeply(
	[ System::InvAndConf::Steps::step_errors( { summary => 'x', needs => {} } ) ],
	[ 'no name', 'neither a command nor a path', 'a needs that is neither a group nor an array ref' ],
	'what is wrong'
);

System::InvAndConf::Steps::skip( $started, 'module', 'if_wg', 'not there', 1 );
is_deeply( $started->{skipped}, [ { kind => 'module', name => 'if_wg', why => 'not there', fail => 1 } ], 'skip' );

is( $apply->( { steps => [], skipped => [ { kind => 'x', name => 'y', why => 'z', fail => 0 } ] } )->{ok},
	1, 'a skip that does not fail' );
is( $apply->( { steps => [], skipped => [ { kind => 'x', name => 'y', why => 'z', fail => 1 } ] } )->{ok},
	0, 'a skip that fails the plan fails it' );
is( System::InvAndConf::Steps::plan_failed( { skipped => [ { fail => 0 }, { fail => 1 } ] } ), 1, 'plan_failed' );
is( System::InvAndConf::Steps::plan_failed( {} ),                                              0, 'not without skips' );

my $describe = \&System::InvAndConf::Steps::describe_step;
is(
	$describe->( { name => 'restart', command => [ 'service', 'x', 'restart' ] } ),
	"service x restart\n",
	'a command described'
);
is( $describe->( { name => 'write', path => '/x', content => "a\nb\n" } ), "write /x\n  a\n  b\n", 'a write' );
is(
	$describe->( { name => 'edit', path => '/x', original => "a\nb\n", content => "a\nc\n" } ),
	"edit /x\n-b\n+c\n",
	'an edit'
);
is( $describe->( { name => 'delete', path => '/x' } ), "delete /x\n", 'a delete' );

# a secret put back into the arg file only when run
{
	my $placeholder = System::InvAndConf::Steps::secret('hunter2');
	unlike( $placeholder, qr/hunter2/, 'the placeholder is not the secret' );
	my ( $exit, $output )
		= System::InvAndConf::Steps::run_step(
			{ command => ['cat'], arg_file => 'pw ' . $placeholder . "\n", env => {} }, 10 );
	is( $output, "pw hunter2\n", 'and the file has the secret' );
	( $exit, $output )
		= System::InvAndConf::Steps::run_step( { command => ['cat'], arg_file => "pw {secret:deadbeef}\n", env => {} },
			10 );
	is( $exit, -1, 'a secret not known here fails the step' );
}

done_testing;
