package System::Tasks;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

# libev, used by Mojo if EV is installed, reaps every child process
# itself, which would leave waitpid here with nothing to find. It is set
# whatever it was, see DESCRIPTION.
BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }
use Errno       qw(EINTR EAGAIN ECHILD);
use Exporter    qw(import);
use Fcntl       qw(F_GETFD F_SETFD FD_CLOEXEC);
use File::Path  qw(make_path remove_tree);
use File::Slurp qw(read_file write_file);
use File::Spec;
use File::Temp qw(tempdir);
use Mojo::IOLoop;
use MIME::Base64              qw(decode_base64);
use POSIX                     qw(WNOHANG setsid _exit);
use Time::HiRes               qw(time sleep);
use System::InvAndConf::Steps qw();

our @EXPORT_OK = qw(write_output find_in_path utf8_bytes job_config plan_failed type_module type_flag);

=head1 NAME

System::Tasks - runs tasks described by a hash

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Seconds each rollback step, and each restart, reload, or reapply command
# after a rollback, may take, unless a step gives its own timeout.
our $ROLLBACK_STEP_TIMEOUT = 300;

=head1 SYNOPSIS

    use System::Tasks;

    my $tasks = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );

    my $result = $tasks->run(
        task       => { id => 4, job_type => 'shell', job_details => { run => 'uptime' }, run_timeout => 60 },
        output_dir => '/var/db/tasks/out/4',
    );
    # { state => 'ok', exit => 0, changed => 1, start_time => ..., end_time => ... }

=head1 DESCRIPTION

A task is a hash ref of...

- id :: Its ID, used in the names of its temp dirs and rollback record.

- job_type :: What kind of task it is, such as C<shell> or C<package>.

- job_details :: Hash ref of what the type takes, see each type's docs.

- run_timeout :: Seconds it may run. Default :: 3600

Each job type is a module, C<System::Tasks::Type::JOB_TYPE>, such as
L<System::Tasks::Type::shell>. Others may be added by installing a module
of that name, see L</TASK TYPES>. A job type with no module that is a
config unit's, see L<System::Tasks::UnitConfig>, is run by that.

Each task gets its own temp dir under C<tmp_dir>, which is the working
dir for it and is removed afterwards. Commands get /dev/null as stdin,
but for steps of a System::InvAndConf plan that give their own stdin or
user to run as, see L</spawn>. Commands run
in their own session, so on timeout or cancel the whole process group is
sent TERM, then KILL C<kill_grace> seconds later.

Once a command exits, its output pipes are no longer waited on, so
something it left running in the background can not hold up the task.

While a command runs, the L<Mojo::IOLoop> singleton is running, so other
things on it, such as streaming output, keep working. The output files
are flushed as they are written, so they may be read while the task
runs.

Loading it sets C<MOJO_REACTOR> to L<Mojo::Reactor::Poll>, whatever it
was, as the EV reactor's libev reaps every child itself, leaving the
exit of a command lost. So it must be loaded before the L<Mojo::IOLoop>
singleton is made. If that already uses EV, commands die saying so.

=head1 TASK TYPES

A task's C<job_type> is the name of its type's module,
C<System::Tasks::Type::JOB_TYPE>, so another can be added by installing
one. These come with it...

- shell :: Runs a command via C</bin/sh>, see L<System::Tasks::Type::shell>.

- script :: Writes a script and runs it, see L<System::Tasks::Type::script>.

- ansible :: Runs a playbook against the local host, see
L<System::Tasks::Type::ansible>.

- reboot :: Schedules a reboot, see L<System::Tasks::Type::reboot>.

- inventory :: Writes out the host's inventory, see
L<System::Tasks::Type::inventory>.

- multi :: Runs several tasks as the steps of one, see
L<System::Tasks::Type::multi>.

- ensure :: Sets a host up from all of its configs in one task, see
L<System::Tasks::Type::ensure>.

- gen_config :: Sets several L<System::InvAndConf> config units up in
one task, as the library plans them, see
L<System::Tasks::Type::gen_config>.

- package, package_upgrade :: Installs, removes, upgrades, or holds
packages, see L<System::Tasks::Type::package>.

- service :: Starts, stops, enables, or sets the vars of services, see
L<System::Tasks::Type::service>.

- repo :: Adds, removes, enables, or disables a package repo, see
L<System::Tasks::Type::repo>.

- files_deploy :: Writes and deletes files, then restarts what they
notify, see L<System::Tasks::Type::files_deploy>.

- package_config, repo_config, service_config, user_config,
network_config, locale_config, boot_config, bmc_config :: Set packages,
repos, services, users, the network, the locale, the boot loader, or
the BMC up from a config, see L<System::Tasks::Type::package_config> and
the like.

- any other config unit's, such as kernel_config :: Sets that
L<System::InvAndConf> config unit up from a config, see
L<System::Tasks::UnitConfig>.

The types set up from a config, the C<*_config> types and files_deploy,
take it as the C<config> of the job details, a hash as their
L<System::InvAndConf> planner takes it, flags such as C<force> and
C<allow_remove> included. The other job details are C<dry_run>, and
C<confirm>, C<confirm_paths>, and C<confirm_notify>, see L</CONFIRM>,
which network_config needs, see L<System::Tasks::Type::network_config>...

    { config => { state => { nginx => 'enabled_started' }, on_change => 'reload' }, dry_run => 1 }

A type's module has a C<run> class method, called as...

    my $result = System::Tasks::Type::shell->run( $tasks, $task, $out, $opts );

- tasks :: The System::Tasks object.

- task :: The task hash ref.

- out :: Hash ref of stream names, C<stdout>, C<stderr>, and C<combined>,
to open file handles, for L</write_output>.

- opts :: The opts hash ref given to L</run>, for L</spawn> and
L</apply_steps>.

It returns a hash ref of C<state>, C<exit>, C<start_time>, and
C<end_time>, as L</run> does, plus any keys of its own, such as
C<step_results>, and notes what it changed via L</note_change>. It may
die, which makes the task errored, its message going to stderr.

Along with the methods below, a type may use these keys of the object...

- confirm :: The task's L<System::Tasks::Confirm>, if it has a confirm
window, else undef. See L</CONFIRM>.

- rollback_steps :: Array ref of hash refs of C<step>, a multi step, and
C<result>, its result hash ref, run on a rollback.

- Any opt given to L</new>, such as C<tmp_dir> or C<file_paths>.

A type's package may also set...

- $NO_CONFIRM :: True if it can not have a confirm window, such as one
that changes nothing on the host.

- $COMMAND :: True if it runs a command given in the job, such as
shell. A multi task skips these in a dry run, and lets their steps have
C<changed_exit>.

=head1 CONFIRM

A task whose details have C<confirm>, seconds from 1 to 3600, must be
confirmed within that long of finishing, or what it changed is put back.
It guards against a bad firewall, sshd, or network change cutting the
host off.

- confirm_paths :: Paths or globs copied before the task starts, and put
back on a rollback. A glob covers the plain files matching it then, and
a path without one is deleted on a rollback if it was not there, its
dir having to be. Each must be within C<file_paths>, and not a dir, a
symlink, or under one, otherwise the task is refused before anything is
done. So is one whose C<confirm> is not less than its run timeout.

- confirm_notify :: Services to C<restart> or C<reload> after a rollback.

Every file a files_deploy task or step writes, deletes, or sets the mode
of is copied first anyway, as is the mode and owner of a dir it sets
them of, and a file or dir with its own C<confirm> gives the task a
window even without the job's. The window is then the longest of them.

Once the task is done, the C<confirm> code ref given to L</run> is called
every C<confirm_interval> seconds until it returns true or the window
ends. Without one, the task is always rolled back. If it never returns
true, everything copied is put back, newest first, files that were not
there are deleted, dirs files_deploy made are removed if empty, and
dirs it set the mode and owner of get theirs back. Then the multi steps
with C<when> C<rollback> are run, in order, then the services notified
by the files put back and those in C<confirm_notify> are restarted or
reloaded, then the C<reapply> commands of a network_config task, such as
C<netplan apply>, are run. A rollback step's own confirm window, such as
from a files_deploy file with C<confirm>, is not waited on, and what it
changed is kept. Doing so for ssh or sshd does not need
C<force> here. The task fails, unless it already had.

A task that succeeded without changing anything has nothing to confirm.
A dry run only says it would confirm, so needs no C<rollback_dir>, and
its C<confirm_paths> are not checked.

The copies and a record of them are kept under C<rollback_dir>, see
L<System::Tasks::Confirm>, so if the program running the task dies or is
stopped, it can roll back when it starts again, see L</rollback>.

=head1 METHODS

=head2 new

- tmp_dir :: Required. Where task temp dirs are made.

- ansible_playbook :: The ansible-playbook command. Default ::
ansible-playbook

- kill_grace :: Seconds between TERM and KILL. Default :: 10

- file_paths :: Array ref of the globs files_deploy tasks may write
under. Default :: none

- file_checks :: If true, files_deploy tasks may run the C<check>
commands of files. Default :: 0

- rollback_dir :: Where the copies of tasks with C<confirm> are kept. Tasks
with C<confirm>, but for dry runs, are refused without it. Default :: none

- confirm_interval :: Seconds between calls to the C<confirm> code ref
while confirming. Default :: 5

Any other opt is kept as given, for task types added by others.

    my $tasks = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp', file_paths => ['/etc/motd'] );

=cut

sub new {
	my ( $class, %opts ) = @_;

	if ( !defined( $opts{tmp_dir} ) ) {
		die('"tmp_dir" not specified');
	}

	my $self = {
		%opts,
		ansible_playbook => $opts{ansible_playbook} // 'ansible-playbook',
		file_paths       => $opts{file_paths}       // [],
		file_checks      => $opts{file_checks}      // 0,
		kill_grace       => $opts{kill_grace}       // 10,
		confirm_interval => $opts{confirm_interval} // 5,
		confirm          => undef,
		rollback_steps   => [],
		changed          => 0,
		run_env          => {},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 run

Runs a task and writes C<stdout>, C<stderr>, and C<combined> to the
output dir.

- task :: The task hash ref, see L</DESCRIPTION>.

- output_dir :: Dir to write the output to. Created if needed.

- env :: Optional hash ref of env vars every command of the task gets,
after those of the job, such as the task's ID.

- on_start :: Optional code ref called with the start time once the
command is running.

- check :: Optional code ref called about every C<check_interval>
seconds while running. If it returns true, the task is killed and
reported as C<canceled>.

- check_interval :: Seconds between calls to C<check>. Default :: 60

- stop :: Optional scalar ref. If it becomes true while running, the
task is killed and reported as C<errored>, for shutting down.

- confirm :: Optional code ref, returning true once the task is
confirmed, for tasks with C<confirm>. See L</CONFIRM>. Without it, such a
task is always rolled back.

Returns a hash ref with the keys below, plus any the type adds.

- state :: ok, failed, errored, run_timed_out, or canceled.

- exit :: The exit code, 128 plus the signal for signal deaths, or undef
if it never ran, its exit could not be read, or the type died.

- start_time :: Seconds since the epoch.

- end_time :: Seconds since the epoch.

- changed :: 1 if it changed something, such as installing a package or
writing a file, else 0. Refreshing a package database alone is not a
change, nor is a dry run. A shell, script, or ansible task that
succeeded counts as a change.

- rolled_back :: Only for tasks with a confirm window, 1 if they were
rolled back, else 0. Missing if it stopped while confirming.

- rollback_detail :: Only for tasks with a confirm window, how it went,
such as C<confirmed after 3s>.

    my $result = $tasks->run(
        task       => { id => 4, job_type => 'shell', job_details => { run => 'uptime' } },
        output_dir => '/var/db/tasks/out/4',
        env        => { TASK_ID => 4 },
        check      => sub { return 0 },
    );

=cut

sub run {
	my ( $self, %opts ) = @_;

	my $task       = $opts{task};
	my $output_dir = $opts{output_dir};

	make_path( $output_dir, { mode => oct('0700') } );
	my %out;
	foreach my $stream (qw(stdout stderr combined)) {
		open( $out{$stream}, '>:raw', File::Spec->catfile( $output_dir, $stream ) )
			or die( 'failed to open ' . $output_dir . '/' . $stream . ': ' . $OS_ERROR );
		$out{$stream}->autoflush(1);
	}

	# changed is per run, so save the outer value, start this run at 0,
	# and put the outer value back afterwards, even if the run died.
	my $outer_changed = $self->{changed};
	$self->{changed} = 0;
	$self->{run_env} = $opts{env} // {};
	# Confirming is per task, so nothing carries over from a earlier one.
	$self->{confirm}        = undef;
	$self->{rollback_steps} = [];
	my $result;
	my $start_time = time;
	eval {
		my $module = type_module( $task->{job_type} );
		$self->_start_confirm( $task, $module );
		$result = $module->run( $self, $task, \%out, \%opts );
		$result->{changed} = $self->{changed};
	};
	my $error       = $EVAL_ERROR;
	my $run_changed = $self->{changed};
	$self->{changed} = $outer_changed;
	if ($error) {
		write_output( \%out, 'stderr', 'task error: ' . $error );
		# What it changed before dying is still said, as for any result.
		$result = {
			state      => 'errored',
			exit       => undef,
			changed    => $run_changed,
			start_time => $start_time,
			end_time   => time,
		};
	} ## end if ($error)

	if ( defined( $self->{confirm} ) ) {
		$result = $self->_finish_confirm( $task, $result, \%out, \%opts );
		$result->{end_time} = time;
	} elsif ( _dry_run_confirm($task) ) {
		write_output( \%out, 'stdout', "\ndry run, would confirm within " . $task->{job_details}{confirm} . "s\n" );
	}
	$self->{run_env} = {};

	foreach my $stream ( keys(%out) ) {
		close( $out{$stream} );
	}

	return $result;
} ## end sub run

=head2 rollback

Rolls back what a task with C<confirm> left behind but did not see
through, such as when the program running it died or was stopped while it ran or
confirmed. Its multi steps with C<when> C<rollback> are not run, as the
task is gone. Writes C<stdout>, C<stderr>, and C<combined> to the output
dir as L</run> does, then removes the record.

- store :: The L<System::Tasks::Confirm> loaded
from the record.

- output_dir :: Dir to write the output to. Created if needed.

- env :: Optional hash ref of env vars the commands get, as for L</run>.

Returns a hash ref of counts...

- restored :: Files put back or deleted, and dirs given back their mode
and owner.

- failed :: Those that could not be.

- steps_failed :: Rollback steps that failed, always 0 here.

- notify_failed :: Restarts, reloads, and C<reapply> commands that
failed.

    my $rolled = $tasks->rollback( store => $store, output_dir => '/var/db/tasks/tmp/rollback-4' );

=cut

sub rollback {
	my ( $self, %opts ) = @_;

	my $output_dir = $opts{output_dir};
	make_path( $output_dir, { mode => oct('0700') } );
	my %out;
	foreach my $stream (qw(stdout stderr combined)) {
		open( $out{$stream}, '>:raw', File::Spec->catfile( $output_dir, $stream ) )
			or die( 'failed to open ' . $output_dir . '/' . $stream . ': ' . $OS_ERROR );
		$out{$stream}->autoflush(1);
	}

	$self->{rollback_steps} = [];
	my $store = $opts{store};
	my $task  = { id => $store->task_id, job_type => 'rollback', job_details => {} };
	$self->{run_env} = $opts{env} // {};
	my $rolled = $self->_rollback( $store, $task, \%out, {} );
	$self->{run_env} = {};

	foreach my $stream ( keys(%out) ) {
		close( $out{$stream} );
	}

	return $rolled;
} ## end sub rollback

=head2 confirm_store

Gives the task's rollback record, a L<System::Tasks::Confirm>, starting
it if there is none yet, as for a files_deploy file with its own
confirm. It is also kept as C<< $tasks->{confirm} >>. Dies if there is no
C<rollback_dir> or the record can not be saved.

- task :: The task hash ref, for its id.

- window :: Seconds the task has to be confirmed in, made the record's
window if longer.

- notify :: Optional hash ref of services to restart or reload after a
rollback, only used when starting it.

    my $store = $tasks->confirm_store( $task, 60, { pf => 'reload' } );

=cut

sub confirm_store {
	my ( $self, $task, $window, $notify ) = @_;

	if ( !defined( $self->{confirm} ) ) {
		if ( !defined( $self->{rollback_dir} ) ) {
			die("no rollback_dir, so confirm can not be used\n");
		}
		require System::Tasks::Confirm;
		$self->{confirm} = System::Tasks::Confirm->new(
			dir     => $self->{rollback_dir},
			task_id => $task->{id},
			notify  => $notify,
		);
	} ## end if ( !defined( $self->{confirm} ) )
	$self->{confirm}->extend($window);

	return $self->{confirm};
} ## end sub confirm_store

=head2 dispatch

Runs a task by its job type, as a step of another, such as of a multi
task, without starting or finishing a confirm window, which the task
running it has. Takes the same args as a type's C<run>, less C<tasks>,
and returns what it returns, without C<changed>, which is noted in the
object, see L</note_change>. Dies if the job type is not known, or as the
type does.

    my $result = $tasks->dispatch( { %{$task}, job_type => 'shell', job_details => { run => 'true' } }, $out, $opts );

=cut

sub dispatch {
	my ( $self, $task, $out, $opts ) = @_;

	my $module = type_module( $task->{job_type} );

	return $module->run( $self, $task, $out, $opts );
}

=head2 note_change

Notes that a task changed something, for the C<changed> of L</run>'s
result, which multi steps' C<when> go by. Refreshing a package database
is not a change.

- step :: Optional step hash ref, whose C<name>, if C<refresh>, is not one.

    $tasks->note_change;
    $tasks->note_change($step);

=cut

sub note_change {
	my ( $self, $step ) = @_;

	if ( ref($step) eq 'HASH' && defined( $step->{name} ) && $step->{name} eq 'refresh' ) {
		return;
	}
	$self->{changed} = 1;

	return;
} ## end sub note_change

=head2 task_dir

Makes a temp dir for a task under C<tmp_dir>, mode 0700, named
C<PREFIX-ID-XXXXXX>. Removing it is up to the caller. Dies if it can not
be made.

- task :: The task hash ref, for its id.

- prefix :: Optional name prefix. Default :: task

Returns its path.

    my $dir = $tasks->task_dir($task);    # '/var/db/tasks/tmp/task-4-Ab3xYz'

=cut

sub task_dir {
	my ( $self, $task, $prefix ) = @_;

	make_path( $self->{tmp_dir}, { mode => oct('0700') } );
	my $dir = tempdir( ( $prefix // 'task' ) . '-' . $task->{id} . '-XXXXXX', DIR => $self->{tmp_dir} );
	chmod( oct('0700'), $dir );

	return $dir;
}

=head2 run_command

Runs a command given by the job, as shell, script, and ansible tasks do,
in a temp dir from L</task_dir>, via L</spawn>. The job's C<files>, names
to base64 contents, are written there first, mode 0600, each name being
only letters, digits, C<_>, C<->, and C<.>, not starting with C<.>, and
not C<script> or C<ansible.yaml>, which are reserved. Only the job's
C<env> is given to L</spawn>, so the command gets /dev/null as stdin and
runs as the runner's user. A success is noted as a change. The dir is
removed afterwards.

- task :: The task hash ref.

- out :: Hash ref of stream names to open file handles.

- opts :: The opts hash ref given to L</run>.

- build :: Code ref called with the dir and a writer, a code ref taking a
file name, its bytes, and its mode, returning a array ref of the command.
It may die, such as for a command not found.

Returns what L</spawn> does. Dies if a file can not be written or its
name is unsafe, or as build does, which L</run> turns into errored.

    my $result = $tasks->run_command( $task, $out, $opts, sub {
        my ( $dir, $write ) = @_;
        $write->( 'script', "#!/bin/sh\nuptime\n", oct('0700') );
        return [ $dir . '/script' ];
    } );

=cut

sub run_command {
	my ( $self, $task, $out, $opts, $build ) = @_;

	my $details = $task->{job_details} // {};
	my $dir     = $self->task_dir($task);

	my $write = sub {
		my ( $name, $data, $mode ) = @_;
		if ( $name !~ /\A[A-Za-z0-9_\-][A-Za-z0-9_.\-]*\z/ ) {
			die( 'unsafe file name "' . $name . '"' . "\n" );
		}
		my $path = File::Spec->catfile( $dir, $name );
		if ( !write_file( $path, { binmode => ':raw', perms => $mode, err_mode => 'quiet' }, $data ) ) {
			die( 'failed to write ' . $path . ': ' . $OS_ERROR . "\n" );
		}
		chmod( $mode, $path );
	}; ## end $write = sub

	my $result = eval {
		if ( ref( $details->{files} ) eq 'HASH' ) {
			foreach my $name ( sort( keys( %{ $details->{files} } ) ) ) {
				if ( $name eq 'ansible.yaml' || $name eq 'script' ) {
					die( 'file name "' . $name . '" is reserved' . "\n" );
				}
				$write->( $name, decode_base64( $details->{files}{$name} ), oct('0600') );
			}
		}
		my $command = $build->( $dir, $write );
		# only env, as stdin and run_as are for planned steps, see apply_steps
		my %command_task = ( %{$task}, job_details => { env => $details->{env} } );
		$self->spawn( \%command_task, $dir, $command, $out, $opts );
	};
	my $error = $EVAL_ERROR;
	remove_tree($dir);
	die($error)        if $error;
	$self->note_change if $result->{state} eq 'ok';

	return $result;
} ## end sub run_command

=head2 apply_steps

Does the steps of a System::InvAndConf plan via
L<System::InvAndConf::Steps/apply>, so they are done, and fail, as the
library says, by their group, needs, ok_exits, and checks. Only the
commands are run here, via L</spawn>, so their output streams to the
task's output, a cancel or the run timeout stops the rest, and only the
first is the start of the task. A command is shown as C<+ command>, or
by its summary if it has a C<arg_file>, which is written to a mode 0600
file in the task's dir and its path added as the last arg. A step's C<env>,
C<stdin>, and C<run_as> are given to L</spawn>. A file step
is shown by its summary. A step done is noted as a change, and one not
done says why on stderr.

- task :: The task hash ref.

- dir :: The task's dir, from L</task_dir>.

- out :: Hash ref of stream names to open file handles.

- step_opts :: Hash ref of the opts given to L</run>, the same one for
all of a task's calls, as C<on_start> is deleted once a command runs.

- deadline :: Epoch seconds the task's run timeout ends at.

- steps :: Array ref of the steps.

Returns a hash ref of...

- ok :: 1 if every step was done, else 0.

- stopped :: The L</spawn> result of a command that timed out, was
cancelled, or was killed by C<stop>, after which the rest were not done,
or, if the run timeout ran out between commands with no step failed
yet, C<state> C<run_timed_out> and C<exit> undef, else undef.

- failed :: A hash ref of C<state> and C<exit> of the first step not done
ok, C<run_timed_out> and undef for one not done as it was out of time,
else undef.

- results :: Array ref of hash refs of C<summary> and C<state>, C<ok>,
C<failed>, C<not_run>, C<run_timed_out>, C<canceled>, or C<errored>,
one per step.

Dies if a command could not be run at all, removing the task's dir,
which L</run> turns into errored.

    my $applied = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, $plan->{plan}{steps} );
    # { ok => 0, stopped => undef, failed => { state => 'failed', exit => 3 },
    #   results => [ { summary => 'set vm.swappiness', state => 'failed' } ] }

=cut

sub apply_steps {
	my ( $self, $task, $dir, $out, $step_opts, $deadline, $steps ) = @_;

	my ( @results, $failed, $stopped );
	# the spawn result of each step's own command, by the step's address
	my %spawned;
	my $run = sub {
		my ( $step, $left ) = @_;
		my @command = @{ $step->{command} };
		my $arg_path;
		if ( defined( $step->{arg_file} ) ) {
			$arg_path = $dir . '/arg-file';
			my $written = eval {
				write_file( $arg_path, { perms => oct('0600'), err_mode => 'croak' }, $step->{arg_file} );
				1;
			};
			return ( -1, "could not write the arg file\n" ) if !$written;
			push( @command, $arg_path );
		}
		write_output( $out, 'stdout',
			'+ ' . ( defined($arg_path) ? $step->{summary} : join( ' ', @command ) ) . "\n" );
		my %step_task = (
			%{$task},
			job_details => { env => $step->{env}, stdin => $step->{stdin}, run_as => $step->{run_as} },
			run_timeout => $left,
		);
		# streamed as it comes, and kept for the library to look at
		my $output   = '';
		my %step_out = ( %{$out}, capture => \$output );
		my $result   = eval { $self->spawn( \%step_task, $dir, \@command, \%step_out, $step_opts ) };
		my $error    = $EVAL_ERROR;
		unlink($arg_path) if defined($arg_path);
		# Only the first command is the start of the task.
		delete( $step_opts->{on_start} );
		die($error) if $error;
		$spawned{ 0 + $step } = $result;
		my $stop = $result->{state} ne 'ok' && $result->{state} ne 'failed';
		$stopped = $result if $stop;

		return ( $result->{exit} // -1, $output, $stop );
	}; ## end $run = sub
	my $before = sub {
		my ($step) = @_;
		return if defined( $step->{command} );
		write_output( $out, 'stdout', '+ ' . ( $step->{summary} // $step->{name} . ' ' . $step->{path} ) . "\n" );
	};
	my $after = sub {
		my ( $step, $step_result ) = @_;
		my $spawn = delete( $spawned{ 0 + $step } );
		my $state = 'ok';
		if ( $step_result->{state} eq 'done' ) {
			$self->note_change($step);
		} elsif ( $step_result->{state} eq 'not_done' ) {
			$state = 'not_run';
			( my $why = $step_result->{output} ) =~ s/\n\z//;
			write_output( $out, 'stderr',
				$why . ': ' . ( $step->{summary} // join( ' ', @{ $step->{command} // [] } ) ) . "\n" );
			# A step is not done because the rest were stopped, a earlier
			# step of its group failed, one it needs failed, or it was out of
			# time. A failure is noted already for the middle two, and for a
			# stop unless the stopped command exited ok anyway, so this takes
			# the stop's state, or else is out of time, which stops the rest.
			if ( !defined($failed) ) {
				$stopped //= { state => 'run_timed_out', exit => undef };
				$failed = { state => $stopped->{state}, exit => $stopped->{exit} };
			}
		} else {
			$state = 'failed';
			my $exit = $step_result->{exit};
			# a timeout or cancel keeps its own state and exit
			if ( defined($spawn) && $spawn->{state} ne 'ok' && $spawn->{state} ne 'failed' ) {
				( $state, $exit ) = ( $spawn->{state}, $spawn->{exit} );
			}
			$failed //= { state => $state, exit => $exit };
		}
		push( @results, { summary => $step->{summary}, state => $state } );
	}; ## end $after = sub

	my $applied = eval {
		System::InvAndConf::Steps::apply(
			{ steps => $steps },
			timeout   => $deadline - time,
			run       => $run,
			before    => $before,
			after     => $after,
			on_output => sub { write_output( $out, $_[1] ? 'stderr' : 'stdout', $_[0] ) },
		);
	};
	if ( !defined($applied) ) {
		my $error = $EVAL_ERROR;
		remove_tree($dir);
		die($error);
	}

	return { ok => $applied->{ok}, stopped => $stopped, failed => $failed, results => \@results };
} ## end sub apply_steps

=head2 spawn

Forks and execs a command, then reads its output until it exits or is
killed. It gets the job's C<env>, then the C<env> given to L</run>.

- task :: The task hash ref, for C<run_timeout>, and these of
C<job_details>... C<env>, a hash ref of env vars, C<stdin>, what to give
the command on stdin rather than /dev/null, and C<run_as>, a user to
run it as.

- dir :: The working dir.

- command :: Array ref of the command and its args.

- out :: Hash ref of stream names to open file handles.

- opts :: The opts hash ref given to L</run>.

Returns a hash ref of C<state>, C<exit>, C<start_time>, and C<end_time>,
as L</run> does. If something else reaped the command, such as with
C<$SIG{CHLD}> set to C<IGNORE>, its exit is lost, so it is errored with
C<exit> undef, unless it had timed out or was canceled or stopped. Dies
if the command could not be executed, or the L<Mojo::IOLoop> singleton
uses EV, see L</DESCRIPTION>, which L</run> turns into errored.

    my $result = $tasks->spawn( $task, $dir, [ '/bin/sh', '-c', 'uptime' ], $out, $opts );

=cut

sub spawn {
	my ( $self, $task, $dir, $command, $out, $opts ) = @_;

	# The singleton made before this was loaded may use EV anyway.
	if ( Mojo::IOLoop->singleton->reactor->isa('Mojo::Reactor::EV') ) {
		die("Mojo::IOLoop uses EV, which loses the exit of commands, so load System::Tasks before it\n");
	}

	# Looked at without adding job_details to a task that has none.
	my $details = ref( $task->{job_details} ) eq 'HASH' ? $task->{job_details} : {};
	my $env     = {};
	if ( ref( $details->{env} ) eq 'HASH' ) {
		$env = $details->{env};
	}

	pipe( my $stdout_read, my $stdout_write ) or die( 'pipe failed: ' . $OS_ERROR );
	pipe( my $stderr_read, my $stderr_write ) or die( 'pipe failed: ' . $OS_ERROR );
	pipe( my $exec_read,   my $exec_write )   or die( 'pipe failed: ' . $OS_ERROR );

	my $start_time = time;
	my $pid        = fork;
	if ( !defined($pid) ) {
		die( 'fork failed: ' . $OS_ERROR );
	}

	if ( $pid == 0 ) {
		# Child. Anything written to $exec_write means exec failed, as it
		# is closed on a successful exec.
		eval {
			close($stdout_read);
			close($stderr_read);
			close($exec_read);
			my $flags = fcntl( $exec_write, F_GETFD, 0 );
			fcntl( $exec_write, F_SETFD, $flags | FD_CLOEXEC );
			setsid();
			chdir($dir) or die( 'chdir to ' . $dir . ' failed: ' . $OS_ERROR );
			open( STDOUT, '>&', $stdout_write ) or die( 'failed to reopen STDOUT: ' . $OS_ERROR );
			open( STDERR, '>&', $stderr_write ) or die( 'failed to reopen STDERR: ' . $OS_ERROR );
			_child_stdin( $details->{stdin}, $stdout_write, $stderr_write, $exec_write );
			_child_user( $details->{run_as} );

			foreach my $name ( keys( %{$env} ) ) {
				$ENV{$name} = $env->{$name};
			}
			foreach my $name ( keys( %{ $self->{run_env} } ) ) {
				$ENV{$name} = $self->{run_env}{$name};
			}
			exec { $command->[0] } @{$command} or die( 'exec of ' . $command->[0] . ' failed: ' . $OS_ERROR );
		};
		syswrite( $exec_write, $EVAL_ERROR || 'unknown error' );
		_exit(127);
	} ## end if ( $pid == 0 )

	close($stdout_write);
	close($stderr_write);
	close($exec_write);

	my $exec_error = '';
	while ( sysread( $exec_read, my $buffer, 4096 ) ) {
		$exec_error .= $buffer;
	}
	close($exec_read);
	if ( $exec_error ne '' ) {
		waitpid( $pid, 0 );
		close($stdout_read);
		close($stderr_read);
		die( $exec_error . "\n" );
	}

	$opts->{on_start}->($start_time) if defined( $opts->{on_start} );

	my $loop    = Mojo::IOLoop->singleton;
	my $reactor = $loop->reactor;

	my $run_timeout    = $task->{run_timeout} // 3600;
	my $deadline       = $start_time + $run_timeout;
	my $check_interval = $opts->{check_interval} // 60;
	my $next_check     = time + $check_interval;
	my ( $state, $status, $kill_time, $killed_kill, $loop_error );

	my %handles = ( stdout => $stdout_read, stderr => $stderr_read );
	my $close   = sub {
		my ($stream) = @_;
		return if !exists( $handles{$stream} );
		my $handle = $handles{$stream};
		delete( $handles{$stream} );
		$reactor->remove($handle);
		close($handle);
	};
	foreach my $stream ( keys(%handles) ) {
		my $handle = $handles{$stream};
		$reactor->io(
			$handle => sub {
				my $read = sysread( $handle, my $buffer, 65536 );
				if ( !defined($read) ) {
					return if $OS_ERROR == EINTR || $OS_ERROR == EAGAIN;
					$read = 0;
				}
				if ( $read == 0 ) {
					$close->($stream);
					return;
				}
				write_output( $out, $stream, $buffer );
			}
		);
		$reactor->watch( $handle, 1, 0 );
	} ## end foreach my $stream ( keys(%handles) )

	my $timer;
	$timer = $loop->recurring(
		0.2 => sub {
			my $done = eval {
				if ( !defined($status) ) {
					my $waited = waitpid( $pid, WNOHANG );
					if ( $waited == $pid ) {
						$status = $CHILD_ERROR;
					} elsif ( $waited == -1 && $OS_ERROR == ECHILD ) {
						# Reaped by something else, such as with
						# $SIG{CHLD} = 'IGNORE', so it is gone and its exit
						# is lost.
						$status = -1;
					}
				} ## end if ( !defined($status) )

				if ( defined($status) ) {
					# Drain what is already buffered, then stop. Background
					# processes holding the pipes open are not waited on.
					foreach my $stream ( keys(%handles) ) {
						my $handle = $handles{$stream};
						my $flags  = fcntl( $handle, Fcntl::F_GETFL(), 0 );
						fcntl( $handle, Fcntl::F_SETFL(), $flags | Fcntl::O_NONBLOCK() );
						while ( my $read = sysread( $handle, my $buffer, 65536 ) ) {
							write_output( $out, $stream, $buffer );
						}
						$close->($stream);
					}
					return 1;
				} ## end if ( defined($status) )

				if ( !defined($state) ) {
					if ( time >= $deadline ) {
						$state = 'run_timed_out';
					} elsif ( defined( $opts->{stop} ) && ${ $opts->{stop} } ) {
						$state = 'errored';
						write_output( $out, 'stderr', "\nshutting down, task killed\n" );
					} elsif ( defined( $opts->{check} ) && time >= $next_check ) {
						$next_check = time + $check_interval;
						if ( $opts->{check}->() ) {
							$state = 'canceled';
						}
					}
					if ( defined($state) ) {
						kill( 'TERM', -$pid );
						$kill_time = time + $self->{kill_grace};
					}
				} elsif ( !$killed_kill && time >= $kill_time ) {
					kill( 'KILL', -$pid );
					$killed_kill = 1;
				}

				return 0;
			};
			if ($EVAL_ERROR) {
				# Kill it and stop rather than leave it running unwatched.
				$loop_error = $EVAL_ERROR;
				kill( 'KILL', -$pid );
				waitpid( $pid, 0 ) if !defined($status);
				$status //= $CHILD_ERROR;
				$done = 1;
			}
			if ($done) {
				$loop->remove($timer);
				$loop->stop;
			}
		}
	);

	$loop->start;

	foreach my $stream ( keys(%handles) ) {
		$close->($stream);
	}
	die($loop_error) if defined($loop_error);

	if ( $status == -1 ) {
		write_output( $out, 'stderr', "\nits exit could not be read, something else reaped it\n" );
		return {
			state      => $state // 'errored',
			exit       => undef,
			start_time => $start_time,
			end_time   => time,
		};
	}

	# The low 7 bits of a wait status are the signal that killed it, if
	# any, and the high byte is the exit code. A signal death is reported
	# as 128 plus the signal, as shells do.
	my $death_signal = $status & 127;
	my $exit;
	if ( $death_signal != 0 ) {
		$exit = 128 + $death_signal;
	} else {
		$exit = $status >> 8;
	}

	if ( !defined($state) ) {
		if ( $exit == 0 ) {
			$state = 'ok';
		} else {
			$state = 'failed';
		}
	}

	return {
		state      => $state,
		exit       => $exit,
		start_time => $start_time,
		end_time   => time,
	};
} ## end sub spawn

# _child_stdin
#
# Sets up stdin in a forked child about to exec: /dev/null, or what to
# give the command, fed by a forked writer so a large one can not block.
# Dies if it can not be set up, which spawn reports as a exec failure.
#
# Args...
#   - stdin :: What to give the command, or undef for /dev/null.
#   - handles :: The other pipe ends the writer closes, so the parent
#     sees them closed once the command is done with them.
#
# Returns nothing.
#
# Example...
#   _child_stdin( "jdoe:\$6\$...\n", $stdout_write, $stderr_write, $exec_write );
sub _child_stdin {
	my ( $stdin, @handles ) = @_;

	if ( !defined($stdin) ) {
		open( STDIN, '<', '/dev/null' ) or die( 'failed to reopen STDIN: ' . $OS_ERROR );
		return;
	}
	pipe( my $reader, my $writer ) or die( 'pipe failed: ' . $OS_ERROR );
	my $writer_pid = fork;
	die( 'fork failed: ' . $OS_ERROR ) if !defined($writer_pid);
	if ( $writer_pid == 0 ) {
		close($reader);
		foreach my $handle_to_close ( \*STDOUT, \*STDERR, @handles ) {
			close($handle_to_close);
		}
		print {$writer} $stdin;
		close($writer);
		_exit(0);
	}
	close($writer);
	open( STDIN, '<&', $reader ) or die( 'failed to reopen STDIN: ' . $OS_ERROR );
	close($reader);

	return;
} ## end sub _child_stdin

# _child_user
#
# Drops to a user in a forked child about to exec, setting HOME, USER,
# and LOGNAME. Supplementary groups are dropped, leaving the primary.
# Dies if the user does not exist or could not be become.
#
# Args...
#   - user :: The user name, or undef to stay as is.
#
# Returns nothing.
#
# Example...
#   _child_user('jdoe');
sub _child_user {
	my ($user) = @_;

	return if !defined($user);
	my @entry = getpwnam($user);
	die( 'no user ' . $user ) if !defined( $entry[0] );
	my $user_name = $entry[0];
	my $user_uid  = $entry[2];
	my $user_gid  = $entry[3];
	my $user_home = $entry[7];
	$ENV{HOME}    = $user_home;
	$ENV{USER}    = $user_name;
	$ENV{LOGNAME} = $user_name;
	POSIX::setgid($user_gid);
	# Setting $EGID to "gid gid" sets the effective gid and replaces the
	# supplementary group list with just that gid.
	$EGID = $user_gid . ' ' . $user_gid;
	POSIX::setuid($user_uid);
	if ( $UID != $user_uid || $EUID != $user_uid ) {
		die( 'could not become ' . $user );
	}
	# $GID and $EGID are the gid, then the supplementary groups.
	my ($real_gid)      = split( ' ', $GID );
	my ($effective_gid) = split( ' ', $EGID );
	if ( $real_gid != $user_gid || $effective_gid != $user_gid ) {
		die( 'could not become ' . $user . ', its group not set' );
	}

	return;
} ## end sub _child_user

# _dry_run_confirm
#
# Checks if a task is a dry run with confirm, so it only says it would
# confirm.
#
# Args...
#   - task :: The task hash ref.
#
# Returns 1 if so, else 0.
#
# Example...
#   _dry_run_confirm( { job_details => { confirm => 60, dry_run => 1 } } );    # 1
sub _dry_run_confirm {
	my ($task) = @_;

	my $details = $task->{job_details};
	return 0 if ref($details) ne 'HASH';
	return 0 if !defined( $details->{confirm} );
	return 0 if !$details->{dry_run};

	return 1;
} ## end sub _dry_run_confirm

# _start_confirm
#
# For a task whose details have confirm, checks the confirm keys, starts
# its rollback record with the window and confirm_notify, and copies its
# confirm_paths, before anything is changed. See CONFIRM.
#
# Args...
#   - task :: The task hash ref.
#   - module :: Its type's module, from type_module, refused if it sets
#     $NO_CONFIRM.
#
# Returns nothing, setting $self->{confirm} to the
# System::Tasks::Confirm if one was started, which a dry run never does.
# Dies if the keys are not valid, confirm is not less than the run
# timeout, or the type can not have one, and, but for a dry run, if a
# confirm path is not allowed, there is no rollback_dir, or a copy can
# not be made, nothing having been
# changed, which run turns into errored.
#
# Example...
#   $self->_start_confirm( { id => 4, job_type => 'shell', job_details => { run => 'pfctl -f /etc/pf.conf', confirm => 60 } },
#       'System::Tasks::Type::shell' );
sub _start_confirm {
	my ( $self, $task, $module ) = @_;

	my $details = $task->{job_details};
	return if ref($details) ne 'HASH';
	my $has_keys = 0;
	foreach my $key (qw(confirm confirm_paths confirm_notify)) {
		if ( defined( $details->{$key} ) ) {
			$has_keys = 1;
		}
	}
	return if !$has_keys;

	require System::Tasks::Confirm;
	System::Tasks::Confirm::check_details($details);
	if ( type_flag( $module, 'NO_CONFIRM' ) ) {
		die( '"confirm" is not for ' . $task->{job_type} . " tasks\n" );
	}
	# The wait counts against the run timeout.
	my $run_timeout = $task->{run_timeout} // 3600;
	if ( defined( $details->{confirm} ) && $details->{confirm} >= $run_timeout ) {
		die( '"confirm" must be less than the run timeout, ' . $run_timeout . "\n" );
	}
	return if $details->{dry_run};

	my @paths;
	if ( defined( $details->{confirm_paths} ) ) {
		@paths = System::Tasks::Confirm::expand_paths( $details->{confirm_paths}, $self->{file_paths} );
	}
	my $store  = $self->confirm_store( $task, $details->{confirm}, $details->{confirm_notify} );
	my $copied = eval {
		foreach my $path (@paths) {
			$store->backup($path);
		}
		1;
	};
	if ( !$copied ) {
		my $error = $EVAL_ERROR;
		$store->discard;
		$self->{confirm} = undef;
		die($error);
	}

	return;
} ## end sub _start_confirm

# _finish_confirm
#
# After a task with a confirm window is done, calls the confirm code ref
# every confirm_interval seconds until it returns true or the window ends,
# rolling back if it never did. See CONFIRM.
#
# Args...
#   - task :: The task hash ref.
#   - result :: The task's result hash ref, as run returns.
#   - out :: Hash ref of stream names to open file handles.
#   - opts :: The opts hash ref passed to run.
#
# Returns a copy of the result with rolled_back and rollback_detail, failed
# with exit 1 if it was rolled back and had been ok. If it is
# stopping, rolled_back is left out and the record kept, for a later
# rollback, see rollback.
#
# Example...
#   $result = $self->_finish_confirm( $task, $result, $out, $opts );
#   # { state => 'ok', exit => 0, rolled_back => 0, rollback_detail => 'confirmed after 1s', ... }
sub _finish_confirm {
	my ( $self, $task, $result, $out, $opts ) = @_;

	my $store = $self->{confirm};
	$self->{confirm} = undef;
	my $succeeded = 0;
	if ( $result->{state} eq 'ok' ) {
		$succeeded = 1;
	}
	if ( $succeeded && !$result->{changed} ) {
		$store->discard;
		my $detail = 'nothing changed, so nothing to confirm';
		write_output( $out, 'stdout', "\n" . $detail . "\n" );
		return { %{$result}, rolled_back => 0, rollback_detail => $detail };
	}

	my $window   = $store->window;
	my $deadline = $store->start_window;
	my $started  = time;
	write_output( $out, 'stdout', "\nconfirming, must be confirmed within " . $window . "s\n" );
	my $confirmed = 0;
	while (1) {
		if ( defined( $opts->{stop} ) && ${ $opts->{stop} } ) {
			my $detail = 'stopped while confirming, so the record is kept for a later rollback';
			write_output( $out, 'stderr', $detail . "\n" );
			return { %{$result}, rollback_detail => $detail };
		}
		if ( defined( $opts->{confirm} ) ) {
			my $reached = eval { $opts->{confirm}->() };
			if ($reached) {
				$confirmed = 1;
				last;
			}
		}
		last if time >= $deadline;
		my $next_try = time + $self->{confirm_interval};
		while ( time < $next_try && time < $deadline ) {
			last if defined( $opts->{stop} ) && ${ $opts->{stop} };
			sleep(0.25);
		}
	} ## end while (1)

	if ($confirmed) {
		$store->discard;
		my $took   = int( time - $started + 0.5 );
		my $detail = 'confirmed after ' . $took . 's';
		write_output( $out, 'stdout', $detail . "\n" );
		return { %{$result}, rolled_back => 0, rollback_detail => $detail };
	}

	write_output( $out, 'stderr', 'not confirmed within ' . $window . "s, rolling back\n" );
	my $rolled        = $self->_rollback( $store, $task, $out, $opts );
	my %rolled_result = ( %{$result}, rolled_back => 1 );
	if ($succeeded) {
		$rolled_result{state} = 'failed';
		$rolled_result{exit}  = 1;
	}
	my $detail = 'not confirmed within ' . $window . 's, rolled back ' . $rolled->{restored} . ' files';
	if ( $rolled->{failed} ) {
		$detail .= ', ' . $rolled->{failed} . ' could not be put back';
	}
	if ( $rolled->{steps_failed} ) {
		$detail .= ', ' . $rolled->{steps_failed} . ' rollback steps failed';
	}
	if ( $rolled->{notify_failed} ) {
		$detail .= ', ' . $rolled->{notify_failed} . ' restarts, reloads, or reapply commands failed';
	}
	$rolled_result{rollback_detail} = $detail;

	return \%rolled_result;
} ## end sub _finish_confirm

# _rollback
#
# Rolls a task back: puts back what its record copied, runs its multi
# steps with when rollback, restarts or reloads the services notified,
# runs its reapply commands, and removes the record. See CONFIRM.
#
# Args...
#   - store :: The task's System::Tasks::Confirm.
#   - task :: The task hash ref.
#   - out :: Hash ref of stream names to open file handles.
#   - opts :: The opts hash ref passed to run. Only stop is used, so a
#     rollback is never canceled.
#
# Returns a hash ref of counts, restored, failed, files not put back,
# steps_failed, and notify_failed, restarts, reloads, and reapply
# commands that failed.
#
# Example...
#   my $rolled = $self->_rollback( $store, $task, $out, $opts );
#   # { restored => 2, failed => 0, steps_failed => 0, notify_failed => 0 }
sub _rollback {
	my ( $self, $store, $task, $out, $opts ) = @_;

	write_output( $out, 'stdout', "=== rollback ===\n" );
	my $restored = $store->rollback;
	foreach my $line ( @{ $restored->{lines} } ) {
		write_output( $out, 'stdout', $line . "\n" );
	}
	foreach my $line ( @{ $restored->{errors} } ) {
		write_output( $out, 'stderr', $line . "\n" );
	}

	my %step_opts    = ( stop => $opts->{stop} );
	my $steps_failed = 0;
	foreach my $rollback_step ( @{ $self->{rollback_steps} } ) {
		my $step    = $rollback_step->{step};
		my $results = $rollback_step->{result};
		my $type    = $step->{job_type};
		write_output( $out, 'stdout', '=== rollback step ' . $step->{name} . ', ' . $type . " ===\n" );
		my $timeout = $ROLLBACK_STEP_TIMEOUT;
		if ( defined( $step->{timeout} ) ) {
			$timeout = $step->{timeout};
		}
		my %step_task = (
			%{$task},
			job_type    => $type,
			job_details => { %{ $step->{details} // {} } },
			run_timeout => $timeout,
		);
		$results->{start_time} = time;
		my $task_changed = $self->{changed};
		$self->{changed} = 0;
		my $ran = eval { $self->dispatch( \%step_task, $out, \%step_opts ) };
		if ( !defined($ran) ) {
			write_output( $out, 'stderr', 'task error in rollback step ' . $step->{name} . ': ' . $EVAL_ERROR );
			$ran = { state => 'errored', exit => undef };
		}
		$results->{changed} = $self->{changed};
		$self->{changed}    = $task_changed;
		# A step that started its own confirm window, such as a files_deploy
		# file with confirm, is not waited on, as this is the rollback. Its
		# record has the task's id, so it replaced the task's own. It is
		# dropped now, else dying during the rest of the rollback would have
		# the next start roll the step back.
		if ( defined( $self->{confirm} ) ) {
			$self->{confirm}->discard;
			$self->{confirm} = undef;
			write_output( $out, 'stdout', "its own confirm window is not waited on in a rollback\n" );
		}
		$results->{end_time} = time;
		$results->{state}    = $ran->{state};
		$results->{exit}     = $ran->{exit};
		$results->{why}      = 'run on a rollback';
		if ( $ran->{state} ne 'ok' ) {
			$steps_failed++;
		}
		write_output( $out, 'stdout', "\n" );
	} ## end foreach my $rollback_step ( @{ $self->{rollback_steps...}})
	$self->{rollback_steps} = [];

	my $notify_failed = $self->_rollback_notify( $restored->{notify}, $task, $out, \%step_opts );
	require System::InvAndConf::Network::Config;
	$notify_failed += $self->_rollback_reapply( $store->reapply, $task, $out, \%step_opts );
	$store->discard;

	return {
		restored      => $restored->{restored},
		failed        => $restored->{failed},
		steps_failed  => $steps_failed,
		notify_failed => $notify_failed,
	};
} ## end sub _rollback

# _rollback_reapply
#
# Runs the commands a rollback record says put its restored files back
# into effect, as a network_config task's plan gives them, each with
# the rollback step timeout. One failing does not stop the rest.
#
# Args...
#   - commands :: Array ref of commands, each a array ref.
#   - task :: The task hash ref.
#   - out :: Hash ref of stream names to open file handles.
#   - opts :: The opts hash ref for the commands.
#
# Returns the number of commands that failed.
#
# Example...
#   my $failed = $self->_rollback_reapply( [ [ 'netplan', 'apply' ] ], $task, $out, {} );    # 0
sub _rollback_reapply {
	my ( $self, $commands, $task, $out, $opts ) = @_;

	return 0 if !defined( $commands->[0] );
	my $dir    = $self->task_dir( $task, 'reapply' );
	my $failed = 0;
	write_output( $out, 'stdout', "=== reapply ===\n" );
	foreach my $command ( @{$commands} ) {
		write_output( $out, 'stdout', '+ ' . join( ' ', @{$command} ) . "\n" );
		my %step_task = (
			%{$task},
			job_details => { env => System::InvAndConf::Steps::command_env() },
			run_timeout => $ROLLBACK_STEP_TIMEOUT,
		);
		my $result = eval { $self->spawn( \%step_task, $dir, $command, $out, $opts ) };
		if ( !defined($result) ) {
			write_output( $out, 'stderr', join( ' ', @{$command} ) . ': ' . $EVAL_ERROR );
			$failed++;
			next;
		}
		$failed++ if $result->{state} ne 'ok';
	} ## end foreach my $command ( @{$commands} )
	remove_tree($dir);

	return $failed;
} ## end sub _rollback_reapply

# _rollback_notify
#
# Restarts or reloads the services a rollback notifies, as files_deploy
# does, but with force, as the job already asked for them. Services in
# System::Tasks::Type::files_deploy's @REFUSE are never touched.
#
# Args...
#   - notify :: Hash ref of service names to restart or reload.
#   - task :: The task hash ref.
#   - out :: Hash ref of stream names to open file handles.
#   - opts :: The opts hash ref for the commands.
#
# Returns the number of services that could not be restarted or reloaded.
#
# Example...
#   my $failed = $self->_rollback_notify( { pf => 'reload' }, $task, $out, {} );    # 0
sub _rollback_notify {
	my ( $self, $notify, $task, $out, $opts ) = @_;

	return 0 if !%{$notify};
	require System::Tasks::Type::files_deploy;
	my $plan = {
		dry_run => 0,
		force   => 1,
		files   => [ { path => 'rollback', notify => $notify } ],
	};
	my $items = System::Tasks::Type::files_deploy::notify_plans( $plan, { rollback => 1 } );

	my $dir    = $self->task_dir( $task, 'rollback' );
	my $failed = 0;
	foreach my $item ( @{$items} ) {
		if ( defined( $item->{error} ) ) {
			write_output( $out, 'stderr', $item->{service} . ': ' . $item->{error} . "\n" );
			$failed++;
			next;
		}
		foreach my $step ( @{ $item->{plan}{steps} } ) {
			write_output( $out, 'stdout', '+ ' . join( ' ', @{ $step->{command} } ) . "\n" );
			my %step_task = (
				%{$task},
				job_details => { env => $step->{env} // {} },
				run_timeout => $ROLLBACK_STEP_TIMEOUT,
			);
			my $result = eval { $self->spawn( \%step_task, $dir, $step->{command}, $out, $opts ) };
			if ( !defined($result) ) {
				write_output( $out, 'stderr', $item->{service} . ': ' . $EVAL_ERROR );
				$failed++;
				last;
			}
			if ( $result->{state} ne 'ok' ) {
				$failed++;
				last;
			}
		} ## end foreach my $step ( @{ $item->{plan}{steps} } )
	} ## end foreach my $item ( @{$items} )
	remove_tree($dir);

	return $failed;
} ## end sub _rollback_notify

=head1 FUNCTIONS

=head2 type_module

Returns the module running a job type, loading it:
C<System::Tasks::Type::JOB_TYPE>, or for a config unit's job type with no
module of its own, L<System::Tasks::UnitConfig>. Dies if the job type is
not made of lowercase letters, digits, and C<_>, starting with a letter,
if it is not known, or if its module fails to load.

    type_module('shell');            # 'System::Tasks::Type::shell'
    type_module('kernel_config');    # 'System::Tasks::UnitConfig'

=cut

sub type_module {
	my ($job_type) = @_;

	if ( !defined($job_type) || ref($job_type) || $job_type !~ /\A[a-z][a-z0-9_]*\z/ ) {
		die( 'unknown job type "' . ( $job_type // '' ) . '"' . "\n" );
	}
	my $module = 'System::Tasks::Type::' . $job_type;
	( my $module_file = $module . '.pm' ) =~ s{::}{/}g;
	return $module if eval { require $module_file; 1 };
	# Any error but its not being there, such as a syntax error, is passed on.
	my $error = $EVAL_ERROR;
	die($error) if $error !~ /\ACan't locate \Q$module_file\E in \@INC/;

	require System::Tasks::UnitConfig;
	return 'System::Tasks::UnitConfig' if defined( System::Tasks::UnitConfig::unit_of($job_type) );
	die( 'unknown job type "' . $job_type . '"' . "\n" );
} ## end sub type_module

=head2 type_flag

Returns the value of a flag a type's package sets, such as
C<$NO_CONFIRM>, see L</TASK TYPES>, or undef if it sets none.

- module :: The type's module, as from L</type_module>.

- name :: The flag's name, without the C<$>.

    type_flag( 'System::Tasks::Type::shell', 'COMMAND' );    # 1

=cut

sub type_flag {
	my ( $module, $name ) = @_;

	no strict 'refs';    ## no critic (ProhibitNoStrict)
	return ${ $module . '::' . $name };
}

=head2 write_output

Writes a chunk to one output stream and to C<combined>, and appends it to
C<capture>, if the out hash has it.

- out :: Hash ref of stream names to open file handles, and maybe
C<capture>, a scalar ref the chunks are appended to as well.

- stream :: C<stdout> or C<stderr>.

- data :: The bytes to write.

    write_output( $out, 'stderr', "missing file\n" );

=cut

sub write_output {
	my ( $out, $stream, $data ) = @_;

	print { $out->{$stream} } $data;
	print { $out->{combined} } $data;
	${ $out->{capture} } .= $data if defined( $out->{capture} );

	return;
}

=head2 find_in_path

Finds a executable in C<PATH>, or checks a path containing a C</>.
Returns its full path, or undef if it is not found or not executable.

    find_in_path('ansible-playbook');    # '/usr/bin/ansible-playbook'

=cut

sub find_in_path {
	my ($command) = @_;

	if ( $command =~ /\// ) {
		return $command if -x $command;
		return undef;
	}
	foreach my $dir ( split( /:/, $ENV{PATH} // '' ) ) {
		next if $dir eq '';
		my $path = File::Spec->catfile( $dir, $command );
		if ( -f $path && -x $path ) {
			return $path;
		}
	}

	return undef;
} ## end sub find_in_path

=head2 utf8_bytes

Encodes a string from the job details, which may be undef, to UTF-8
bytes for writing. Undef gives a empty string.

    utf8_bytes("echo \x{263a}\n");

=cut

sub utf8_bytes {
	my ($string) = @_;

	return '' if !defined($string);
	require Encode;

	return Encode::encode( 'UTF-8', $string );
}

=head2 job_config

Returns the config of a task set up from one, such as service_config,
the C<config> of its job details, checked. It is the hash the type
hands to its L<System::InvAndConf> planner, such as
L<System::InvAndConf::Services::Config/Config>.

- details :: The job details hash ref, or undef.

- check :: Optional. A module name, whose C<check_config> is called as a
class method with the config, such as
L<System::InvAndConf::Boot::Config/check_config>, or a code ref called
with the config. Either returns a list of what is not valid, empty if it is.

Returns the config hash ref, or undef if the job details have none. Dies
if it is not a hash ref, or listing what C<check> says is not valid.

    my $config = job_config( { config => { loader => { ... } } }, 'System::InvAndConf::Boot::Config' );
    # { loader => { ... } }

=cut

sub job_config {
	my ( $details, $check ) = @_;

	return undef if ref($details) ne 'HASH' || !defined( $details->{config} );
	my $config = $details->{config};
	die("config is not a hash\n") if ref($config) ne 'HASH';
	if ( defined($check) ) {
		# a code ref is called with the config, a module name as its class method
		my @errors = ref($check) eq 'CODE' ? $check->($config) : $check->check_config($config);
		die( 'config is not valid, ' . join( ', ', @errors ) . "\n" ) if defined( $errors[0] );
	}

	return $config;
} ## end sub job_config

=head2 plan_failed

Returns 1 if the plan of a config task fails it before anything is run,
else 0, for those whose plan, such as from
L<System::Tasks::UnitConfig/plan>, is a hash ref of C<error>, why it
could not be planned, if so, and C<plan>, the library's plan, failed if
something skipped fails it, as from L<System::InvAndConf::Steps/plan_failed>,
such as a refused change.

    plan_failed( { error => undef, plan => $kernel_plan } );    # 1 if a change was refused

=cut

sub plan_failed {
	my ($plan) = @_;

	return 1 if defined( $plan->{error} );
	return 0 if !defined( $plan->{plan} );

	return System::InvAndConf::Steps::plan_failed( $plan->{plan} );
}

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests to
L<https://github.com/VVelox/System-Tasks/issues>.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU Lesser General Public License, Version 2.1, February 1999

=cut

1;
