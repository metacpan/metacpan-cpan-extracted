package System::Tasks::Type::multi;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English       qw(-no_match_vars);
use JSON          ();
use Time::HiRes   qw(time);
use System::Tasks qw(write_output type_module type_flag);

=head1 NAME

System::Tasks::Type::multi - multi tasks, running several tasks as steps of one

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Job types that may not be a step, as they run steps of their own, so
# would nest one multi in another.
our @NOT_STEPS = qw(multi ensure);

=head1 SYNOPSIS

    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'multi',
            job_details => {
                steps => [
                    { name => 'conf',   job_type => 'files_deploy', details => { config => { files => [ ... ] } } },
                    { name => 'reload', job_type => 'shell', details => { run => 'nginx -s reload' }, when => 'changed:conf' },
                ],
            },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Runs its C<steps> in turn, each as a task of its C<job_type> and
C<details> would be, with the same run timeout covering them all. Each
step's output is headed by its name, and a summary ends stdout.

Each step is a hash of...

- name :: Its name, for C<when> and the summary.

- job_type :: Its job type. Not multi or ensure, as those run steps of
their own, see C<@NOT_STEPS>.

- details :: Its job details.

- timeout :: Seconds it may run, if less than what is left of the task's.

- on_failure :: What it failing does, C<stop>, the rest are not run,
C<continue>, or C<ignore>, which does not fail the task. Taken from the
step, else the task's, else C<stop>.

- when :: C<changed:NAME>, C<unchanged:NAME>, or C<failed:NAME>, only
running the step if the earlier step NAME changed something, changed
nothing, or failed. A step skipped or not run meets none. NAME must be
a earlier step's. C<rollback>
only runs it on a rollback, see L<System::Tasks/CONFIRM>, so it is
skipped otherwise.

- changed_exit :: For types that set C<$COMMAND>, such as shell, script,
and ansible, a exit that means it changed something and is fine. Exit 0
then means it changed nothing. Otherwise any success counts as changed.

- skip :: If set, it is skipped, this saying why.

The job details are...

- steps :: Array ref of the steps.

- on_failure :: The default for steps. Default :: stop

- dry_run :: Every step is a dry run. Steps of types setting C<$COMMAND>
are not run, and C<when> is not checked, as nothing changes.

Running out of time, being canceled, or being stopped stop the rest
whatever C<on_failure> says.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
Its result also has
C<step_results>, a array ref of hash refs of C<name>, C<job_type>,
C<state>, C<exit>, C<changed>, C<why>, C<start_time>, and C<end_time>,
one per step in order. C<state> may also be C<skipped>, its C<when> was
not met, or C<not_run>, a earlier step stopped the rest. The task fails
with the exit of the first failed step not ignored, or 1 if it had none,
its state always C<failed>, or ends with the state and exit of a step
that ran out of the run timeout, was canceled, or did not end ok while
C<stop> was set.
Dies before any step runs if a step is a multi or ensure, a
C<on_failure> or C<when> is not one of those above, or a C<when> names
a step that is not a earlier one, which
L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $details    = $task->{job_details} // {};
	my $dry_run    = 0;
	if ( $details->{dry_run} ) {
		$dry_run = 1;
	}
	my $default_on_failure = $details->{on_failure} // 'stop';

	# A on_failure or when that is not one of those taken, or names a step
	# that is not a earlier one, is refused before any step runs, rather
	# than a typo quietly running or skipping a step.
	my %on_failure_ok = map { $_ => 1 } qw(stop continue ignore);
	my %not_step      = map { $_ => 1 } @NOT_STEPS;
	my ( @errors, %earlier );
	push( @errors, 'on_failure "' . $default_on_failure . '" is not stop, continue, or ignore' )
		if ref($default_on_failure) || !$on_failure_ok{$default_on_failure};
	foreach my $step ( @{ $details->{steps} // [] } ) {
		my $name      = $step->{name}     // '';
		my $step_type = $step->{job_type} // '';
		if ( !ref($step_type) && $not_step{$step_type} ) {
			push( @errors, 'step ' . $name . ' is a ' . $step_type . ', which can not be a step' );
		}
		if ( defined( $step->{on_failure} )
			&& ( ref( $step->{on_failure} ) || !$on_failure_ok{ $step->{on_failure} } ) )
		{
			push( @errors, 'step ' . $name . ' on_failure is not stop, continue, or ignore' );
		}
		my $when = $step->{when};
		if ( defined($when) && $when ne 'rollback' ) {
			my ( $condition, $other_step ) = ref($when) ? () : $when =~ /\A(changed|unchanged|failed):(.+)\z/;
			if ( !defined($condition) ) {
				push( @errors, 'step ' . $name . ' when is not changed:, unchanged:, or failed: a step, or rollback' );
			} elsif ( !$earlier{$other_step} ) {
				push( @errors, 'step ' . $name . ' when names ' . $other_step . ', not a earlier step' );
			}
		}
		$earlier{$name} = 1;
	} ## end foreach my $step ( @{ $details->{steps} // [] })
	die( join( ', ', @errors ) . "\n" ) if defined( $errors[0] );

	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my ( @results, %by_name, $failed, $stopped, $why_stopped );
	foreach my $step ( @{ $details->{steps} // [] } ) {
		my $name = $step->{name}     // '';
		my $type = $step->{job_type} // '';
		# A type that is not known is left for dispatch to fail the step.
		my $runs_command = 0;
		my $type_module  = eval { type_module($type) };
		if ( defined($type_module) && type_flag( $type_module, 'COMMAND' ) ) {
			$runs_command = 1;
		}
		my %result = (
			name       => $name,
			job_type   => $type,
			state      => 'not_run',
			exit       => undef,
			changed    => 0,
			why        => undef,
			start_time => undef,
			end_time   => undef,
		);
		push( @results, \%result );
		$by_name{$name} = \%result;
		# Kept for if the task is rolled back, even if the rest were stopped.
		if ( defined( $step->{when} ) && $step->{when} eq 'rollback' ) {
			$result{state} = 'skipped';
			$result{why}   = 'only run on a rollback';
			push( @{ $tasks->{rollback_steps} }, { step => $step, result => \%result } );
			write_output( $out, 'stdout',
				'=== step ' . $name . ', ' . $type . " ===\nskipped, only run on a rollback\n\n" );
			next;
		}
		if ( defined($why_stopped) ) {
			$result{why} = $why_stopped;
			next;
		}

		write_output( $out, 'stdout', '=== step ' . $name . ', ' . $type . " ===\n" );
		if ( defined( $step->{skip} ) ) {
			$result{state} = 'skipped';
			$result{why}   = $step->{skip};
			write_output( $out, 'stdout', 'skipped, ' . $step->{skip} . "\n\n" );
			next;
		}
		if ( defined( $step->{when} ) ) {
			my @when_parts = split( /:/, $step->{when}, 2 );
			my $condition  = $when_parts[0];
			my $other_step = $when_parts[1];
			if ($dry_run) {
				$result{why} = 'dry run, would only run when ' . $step->{when};
			} elsif ( !_when_met( $condition, $by_name{$other_step} ) ) {
				$result{state} = 'skipped';
				$result{why}   = 'when ' . $step->{when} . ' was not met';
				write_output( $out, 'stdout', 'skipped, ' . $result{why} . "\n\n" );
				next;
			}
		} ## end if ( defined( $step->{when} ) )
		if ( $dry_run && $runs_command ) {
			$result{state} = 'skipped';
			$result{why}   = 'not run in a dry run';
			write_output( $out, 'stdout', "not run in a dry run\n\n" );
			next;
		}

		my %step_details = %{ $step->{details} // {} };
		if ($dry_run) {
			$step_details{dry_run} = JSON::true();
		}
		my $timeout = $deadline - time;
		$timeout = 1 if $timeout < 1;
		if ( defined( $step->{timeout} ) && $step->{timeout} < $timeout ) {
			$timeout = $step->{timeout};
		}
		my %step_task = ( %{$task}, job_type => $type, job_details => \%step_details, run_timeout => $timeout );

		$result{start_time} = time;
		# changed is per step, so save the task's value, start the step at
		# 0, and put the task's value back afterwards.
		my $task_changed = $tasks->{changed};
		$tasks->{changed} = 0;
		my $ran = eval { $tasks->dispatch( \%step_task, $out, \%step_opts ) };
		if ( !defined($ran) ) {
			write_output( $out, 'stderr', 'task error in step ' . $name . ': ' . $EVAL_ERROR );
			$ran = { state => 'errored', exit => undef };
		}
		$result{changed} = $tasks->{changed};
		$tasks->{changed} = $task_changed;
		# Only the first command is the start of the task.
		delete( $step_opts{on_start} );
		$result{end_time} = time;
		$result{state}    = $ran->{state};
		$result{exit}     = $ran->{exit};
		if ( defined( $step->{changed_exit} ) && $runs_command ) {
			if ( $result{state} eq 'failed' && defined( $result{exit} ) && $result{exit} == $step->{changed_exit} ) {
				$result{state}   = 'ok';
				$result{changed} = 1;
			} elsif ( $result{state} eq 'ok' ) {
				$result{changed} = 0;
			}
		}
		$tasks->{changed} = 1 if $result{changed};
		write_output( $out, 'stdout', "\n" );
		next if $result{state} eq 'ok';

		# Running out of time, being canceled, or the agent stopping stop
		# the rest, whatever on_failure says.
		my $stopping = 0;
		if ( defined( $opts->{stop} ) && ${ $opts->{stop} } ) {
			$stopping = 1;
		}
		my $canceled = 0;
		if ( $result{state} eq 'canceled' ) {
			$canceled = 1;
		}
		my $out_of_time = 0;
		if ( $result{state} eq 'run_timed_out' && time >= $deadline ) {
			$out_of_time = 1;
		}
		if ( $canceled || $stopping || $out_of_time ) {
			$stopped     = { state => $result{state}, exit => $result{exit} };
			$why_stopped = 'step ' . $name . ' was ' . $result{state};
			next;
		}
		my $on_failure = $step->{on_failure} // $default_on_failure;
		next if $on_failure eq 'ignore';
		$failed //= { state => 'failed', exit => $result{exit} // 1 };
		if ( $on_failure eq 'stop' ) {
			$why_stopped = 'step ' . $name . ' ' . $result{state};
		}
	} ## end foreach my $step ( @{ $details->{steps} // [] })

	write_output( $out, 'stdout', _multi_summary( \@results, $dry_run ) );
	my $result;
	if ( defined($stopped) ) {
		$result = $stopped;
	} elsif ( defined($failed) ) {
		$result = $failed;
	} else {
		$result = { state => 'ok', exit => 0 };
	}

	return { %{$result}, step_results => \@results, start_time => $start_time, end_time => time };
} ## end sub run

# _when_met
#
# Checks a multi step's when condition against how the step it names
# went.
#
# Args...
#   - condition :: changed, unchanged, or failed.
#   - earlier :: The result hash ref of the step named, as run builds, or undef.
#
# Returns 1 if met, else 0. A step skipped or not run meets none.
#
# Example...
#   _when_met( 'changed', { state => 'ok', changed => 1 } );    # 1
sub _when_met {
	my ( $condition, $earlier ) = @_;

	return 0 if !defined($earlier);
	if ( $earlier->{state} eq 'skipped' || $earlier->{state} eq 'not_run' ) {
		return 0;
	}

	if ( $condition eq 'changed' ) {
		if ( $earlier->{changed} ) {
			return 1;
		}
	} elsif ( $condition eq 'unchanged' ) {
		if ( !$earlier->{changed} && $earlier->{state} eq 'ok' ) {
			return 1;
		}
	} elsif ( $condition eq 'failed' ) {
		if ( $earlier->{state} ne 'ok' ) {
			return 1;
		}
	}

	return 0;
} ## end sub _when_met

# _multi_summary
#
# Says how each step of a multi task went, for the end of its stdout.
#
# Args...
#   - results :: The step results array ref from run.
#   - dry_run :: 1 for a dry run.
#
# Returns the text, a line per step.
#
# Example...
#   _multi_summary( [ { name => 'nginx', state => 'ok', changed => 1 } ], 0 );
#   # "=== summary ===\nnginx: ok, changed\n"
sub _multi_summary {
	my ( $results, $dry_run ) = @_;

	my $text = "=== summary ===\n";
	if ($dry_run) {
		$text .= "dry run, nothing was changed\n";
	}
	foreach my $result ( @{$results} ) {
		my $line = $result->{name} . ': ' . $result->{state};
		if ( defined( $result->{exit} ) && $result->{state} ne 'ok' ) {
			$line .= ', exit ' . $result->{exit};
		}
		if ( $result->{changed} ) {
			$line .= ', changed';
		}
		if ( defined( $result->{why} ) ) {
			$line .= ', ' . $result->{why};
		}
		$text .= $line . "\n";
	} ## end foreach my $result ( @{$results} )

	return $text;
} ## end sub _multi_summary

1;
