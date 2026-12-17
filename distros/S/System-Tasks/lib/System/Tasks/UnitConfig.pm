package System::Tasks::UnitConfig;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English            qw(-no_match_vars);
use File::Path         qw(remove_tree);
use Time::HiRes        qw(time);
use System::InvAndConf qw();
use System::Tasks      qw(write_output job_config plan_failed);

=head1 NAME

System::Tasks::UnitConfig - config unit tasks, setting a System::InvAndConf config unit up from the job details

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Units whose job type is not KEY_config, named before job types
# followed the unit.
our %JOB_TYPES = (
	mounts   => 'mount_config',
	shares   => 'share_config',
	users    => 'user_config',
	services => 'service_config',
);

# Job types ending in _config that are not a unit's, so no unit's may be
# one of them.
our %TAKEN = map { $_ => 1 } qw(package_config repo_config);

# Units whose plan is given the tmp_dir to protect, so it is not destroyed
# under the task, nor unmounted without force.
our %PROTECT_TMP = map { $_ => 1 } qw(mounts zfs);

# 1 once the installed areas have been registered, which is done once.
my $registered = 0;

=head1 SYNOPSIS

    use System::Tasks::UnitConfig;

    my $unit = System::Tasks::UnitConfig::unit_of('kernel_config');
    my $plan = System::Tasks::UnitConfig::plan( unit => $unit->{unit}, details => $task->{job_details} );
    # run the steps of $plan->{plan}
    print System::Tasks::UnitConfig::report( $plan, \@results );

=head1 DESCRIPTION

Each config unit of L<System::InvAndConf>, see
L<System::InvAndConf/config_units>, those of every area installed
included, has a job type, C<KEY_config>, such as C<kernel_config> or
C<time_config>, except C<mount_config>, C<share_config>,
C<user_config>, and C<service_config>, for the units mounts, shares,
users, and services. The areas installed are registered via
L<System::InvAndConf/register_installed> the first time the units are
asked for.

A task of one sets the host up as the C<config> in the job details says, see
the unit's docs for what it holds. It is checked by the unit's
C<check_config>, and planned by its C<plan>, then L<System::Tasks> does the
steps.

The units network, users, services, locale, boot, and bmc have task
types of their own, such as L<System::Tasks::Type::boot_config>, as
there is more to them, so are not run by this. They still do their steps
via L</run_plan>.

The job details are...

- config :: The unit's config, its flags included, such as C<force>
and C<allow_remove> for the kernel unit, or C<allow_daemon_change> for
time. See the unit's docs.

- dry_run :: Only say what would be done.

=head1 FUNCTIONS

=head2 units

Returns the config units as a array ref, in the order they are applied,
of hash refs of...

- unit :: Its key, such as C<kernel>.

- module :: The module planning it, such as
C<System::InvAndConf::Kernel::Config>.

- job_type :: Its job type, such as C<kernel_config>.

- registered :: 1 if it is of a area from another distro, see
L<System::InvAndConf/config_units>, else 0.

A unit whose job type would be one taken by another job, C<package_config>
or C<repo_config>, is left out.

    my $units = units();
    # [ { unit => 'kernel', module => 'System::InvAndConf::Kernel::Config', job_type => 'kernel_config', registered => 0 }, ... ]

=cut

sub units {
	if ( !$registered ) {
		System::InvAndConf->register_installed;
		$registered = 1;
	}

	my @units;
	foreach my $entry ( @{ System::InvAndConf->config_units } ) {
		my $job_type = $JOB_TYPES{ $entry->{key} } // $entry->{key} . '_config';
		next if $TAKEN{$job_type};
		push(
			@units,
			{
				unit       => $entry->{key},
				module     => $entry->{module},
				job_type   => $job_type,
				registered => $entry->{registered} ? 1 : 0,
			}
		);
	} ## end foreach my $entry ( @{ System::InvAndConf->config_units...})

	return \@units;
} ## end sub units

=head2 unit_of

Returns the unit of a job type, as a hash ref from L</units>, or undef
if it is not a unit's.

    unit_of('mount_config');    # { unit => 'mounts', module => 'System::InvAndConf::Storage::Config::Mounts', ... }
    unit_of('shell');           # undef

=cut

sub unit_of {
	my ($job_type) = @_;

	return undef if !defined($job_type);
	my ($unit) = grep { $_->{job_type} eq $job_type } @{ units() };

	return $unit;
}

=head2 plan

Works out what a unit's task does. Dies if the unit is not known, or
the config is not valid, before anything is changed.

- unit :: The unit's key, such as C<kernel>. Required.

- details :: The job details, with C<config>.

- protect :: Passed on to the unit's plan, such as the dirs the mounts
and zfs units must leave be.

- facts :: The facts, as from the unit's C<facts>, for tests. Found if
not given.

- os :: The OS, for tests. Default :: C<$OSNAME>

Returns a hash ref of C<unit>, C<dry_run>, C<missing>, 1 if there was
no config, C<error>, why it can not be done, if so, such as not
running as root, and C<plan>, the plan from the unit's C<plan>, undef
with a error.

    my $plan = plan( unit => 'kernel', details => { config => { %{$kernel_config}, allow_remove => 1 } } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = ref( $opts{details} ) eq 'HASH' ? $opts{details} : {};
	my ($unit) = grep { $_->{unit} eq ( $opts{unit} // '' ) } @{ units() };
	die( 'no config unit ' . ( $opts{unit} // '' ) . "\n" ) if !defined($unit);
	my %plan = (
		unit    => $unit->{unit},
		dry_run => ( $details->{dry_run} ? 1 : 0 ),
		missing => 0,
		error   => undef,
		plan    => undef
	);

	( my $module_file = $unit->{module} . '.pm' ) =~ s{::}{/}g;
	require $module_file;
	my $config = job_config( $details, $unit->{module} );
	if ( !defined($config) ) {
		$plan{missing} = 1;
		return \%plan;
	}

	my %manage = ( config => $config, dry_run => $plan{dry_run} );
	foreach my $key (qw(protect facts os)) {
		$manage{$key} = $opts{$key} if defined( $opts{$key} );
	}
	$plan{plan} = eval { $unit->{module}->plan(%manage) };
	if ( !defined( $plan{plan} ) ) {
		$plan{error} = $EVAL_ERROR || 'unknown error';
		$plan{error} =~ s/\s+\z//;
	}

	return \%plan;
} ## end sub plan

=head2 report

Says how a unit's task went, what was done, what failed, and what was
skipped and why, or for a dry run what would have been done.

- plan :: The plan from L</plan>.

- results :: Array ref of hash refs of C<summary> and C<state>, C<ok>,
or how the step ended, in the order run. Not needed for a dry run.

    print report( $plan, [ { summary => 'set vm.swappiness to 10', state => 'ok' } ] );
    # did: set vm.swappiness to 10

=cut

sub report {
	my ( $plan, $results ) = @_;

	( my $label = $plan->{unit} // '' ) =~ tr/_/ /;
	return 'no ' . $label . " config given, nothing to do\n" if $plan->{missing};
	return 'not done, ' . $plan->{error} . "\n"              if defined( $plan->{error} );

	my @lines;
	push( @lines, 'dry run, nothing was changed' ) if $plan->{dry_run};
	foreach my $skipped ( @{ $plan->{plan}{skipped} } ) {
		push( @lines,
			join( ' ', grep { defined($_) && $_ ne '' } $skipped->{kind}, $skipped->{name} ) . ': '
				. $skipped->{why} );
	}
	if ( $plan->{dry_run} ) {
		push( @lines, map { 'would ' . $_->{summary} } @{ $plan->{plan}{not_run} } );
	} else {
		my @done = @{ $results // [] };
		foreach my $index ( 0 .. $#{ $plan->{plan}{steps} } ) {
			my $step   = $plan->{plan}{steps}[$index];
			my $result = $done[$index];
			# not run, as one before it failed or the rest were stopped
			if ( !defined($result) || $result->{state} eq 'not_run' ) {
				push( @lines, 'not done: ' . $step->{summary} );
			} elsif ( $result->{state} eq 'ok' ) {
				push( @lines, 'did: ' . $step->{summary} );
			} else {
				push( @lines, 'failed, ' . $result->{state} . ': ' . $step->{summary} );
			}
		} ## end foreach my $index ( 0 .. $#{ $plan->{plan}{steps...}})
	} ## end else [ if ( $plan->{dry_run} ) ]
	return "nothing changed\n" if !defined( $lines[0] );

	return join( '', map { $_ . "\n" } @lines );
} ## end sub report

=head1 METHODS

=head2 run

Runs the task of a config unit that has no task type module of its own,
see L<System::Tasks/TASK TYPES>, such as kernel_config or time_config, or
the unit of a area from another distro. It is planned via L</plan>, the
C<tmp_dir> being protected for the units in C<%PROTECT_TMP>, mounts and
zfs, so the task's own dir is not destroyed under it, nor unmounted
without C<force>. Then
it is done via L</run_plan>.

Takes and returns what a type's C<run> does. Dies if the job type is not
a unit's, or the plan can not be made at all, such as a config that is
not valid.

    my $result = System::Tasks::UnitConfig->run( $tasks, { id => 4, job_type => 'kernel_config', job_details => { config => $kernel_config } },
        $out, $opts );
    # { state => 'ok', exit => 0, start_time => ..., end_time => ... }

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $unit = unit_of( $task->{job_type} );
	die( 'no config unit has the job type "' . ( $task->{job_type} // '' ) . '"' . "\n" ) if !defined($unit);
	my %plan_opts = ( unit => $unit->{unit}, details => $task->{job_details} );
	if ( $PROTECT_TMP{ $unit->{unit} } ) {
		$plan_opts{protect} = [ $tasks->{tmp_dir} ];
	}
	my $plan = plan(%plan_opts);

	return $class->run_plan( $tasks, $task, $out, $opts, $plan, \&report );
} ## end sub run

=head2 run_plan

Does the steps of a config unit's plan and reports how it went, for
L</run> and the config unit types with a planner of their own, such as
L<System::Tasks::Type::boot_config>. Each step is done in turn, files
written via L<System::InvAndConf::Steps> and commands run via
L<System::Tasks/apply_steps>, with what is left of the run timeout. What
a failed step stops goes by the steps' groups and needs, such as a daemon
not being restarted if writing its config failed, or a check failing
putting its files back. Then what was done, or for a dry run what would
have been, is written to stdout.

- tasks, task, out, opts :: As a type's C<run> gets them.

- plan :: The plan, a hash ref as from L</plan>, of C<error>, C<missing>,
C<dry_run>, and C<plan>, the library's plan.

- report :: Code ref called with the plan and the step results, as
L<System::Tasks/apply_steps> gives them, returning the text to write,
such as L</report>.

Returns what a type's C<run> does. The task fails with exit 1 if it
could not be planned or a change was refused, else with the first
failed step's state and exit. A timeout or cancel stops the rest.

    my $plan = System::Tasks::Type::boot_config::plan( details => $task->{job_details} );
    return System::Tasks::UnitConfig->run_plan( $tasks, $task, $out, $opts, $plan,
        \&System::Tasks::Type::boot_config::report );

=cut

sub run_plan {
	my ( $class, $tasks, $task, $out, $opts, $plan, $report ) = @_;

	my $start_time = time;
	my $dir        = $tasks->task_dir($task);
	my $deadline   = $start_time + ( $task->{run_timeout} // 3600 );
	my @steps;
	if ( defined( $plan->{plan} ) ) {
		@steps = @{ $plan->{plan}{steps} };
	}
	my $applied = $tasks->apply_steps( $task, $dir, $out, { %{$opts} }, $deadline, \@steps );
	my $failed  = $applied->{failed};
	# A refused change fails it with exit 1, unless a step timed out or was
	# canceled, which keeps its state.
	if ( plan_failed($plan) && !defined( $applied->{stopped} ) ) {
		$failed = { state => 'failed', exit => 1 };
	}
	remove_tree($dir);

	write_output( $out, 'stdout', "\n" . $report->( $plan, $applied->{results} ) );

	my $result = $failed // { state => 'ok', exit => 0 };

	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run_plan

1;
