package System::Tasks::Type::service_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Services::Config;
use System::InvAndConf::Steps qw();
use File::Path                qw(remove_tree);
use Time::HiRes               qw(time);
use System::Tasks             qw(write_output job_config);

=head1 NAME

System::Tasks::Type::service_config - setting services up from a config

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Services never changed, such as that of the program running the task.
# Empty by default, the caller adding its own.
our @REFUSE = ();

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'service_config',
            job_details => { config => { state => { nginx => 'enabled_started', telnetd => 'disabled_stopped' } } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets the host's services up as the C<config> in the job details
says: whether each is enabled and running, their vars, and their
resource limits, see L<System::InvAndConf::Services::Config/Config>.
Services not in it are left alone. For acting on services named in the job, see
L<System::Tasks::Type::service>.

A service that fails does not stop the rest, but the task fails.

The job details are...

- config :: See L<System::InvAndConf::Services::Config/Config>, with
C<on_change> and C<force>.

- dry_run :: Only say what would be done.

Services in C<@REFUSE> are never changed. Anything but a dry run needs root.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
The task fails with exit 1 if a service could not be planned, else with
the first failed step's state and exit. A timeout or cancel stops the
rest.
Dies if the plan can not be made at all, such as a services config that
is not valid, which L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $plan       = plan( details => $task->{job_details} );

	my $dir       = $tasks->task_dir($task);
	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my $applied   = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, $plan->{steps} );
	remove_tree($dir);
	my $failed = $applied->{failed};
	# A service that could not be planned fails it with exit 1, unless a
	# step timed out or was canceled, which keeps its state.
	if ( System::InvAndConf::Steps::plan_failed($plan) && !defined( $applied->{stopped} ) ) {
		$failed = { state => 'failed', exit => 1 };
	}

	write_output( $out, 'stdout', "\n" . report($plan) );

	my $result = $failed // { state => 'ok', exit => 0 };

	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 plan

Works out the steps of a service_config task, see
L<System::InvAndConf::Services::Config/plan>. Dies if the services
config is not valid or the services can not be checked, before anything
is changed.

- details :: The job details, with C<config>.

Also takes the options of L<System::InvAndConf::Services/backend>, and
C<rctl_conf>, for tests. Returns the hash ref of
L<System::InvAndConf::Services::Config/plan>, plus C<missing>, 1 if
there was no services config, in which case it has no steps and
C<services> is empty.

    my $plan = plan( details => { config => { %{$config}, on_change => 'reload' } } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = ref( $opts{details} ) eq 'HASH' ? $opts{details} : {};
	my %config_opts;
	foreach my $key (qw(os init rctl_conf)) {
		$config_opts{$key} = $opts{$key} if exists( $opts{$key} );
	}
	my $config = job_config($details);
	if ( !defined($config) ) {
		return {
			dry_run   => $details->{dry_run} ? 1 : 0,
			on_change => 'restart',
			missing   => 1,
			services  => [],
			steps     => [],
			not_run   => [],
			skipped   => [],
		};
	} ## end if ( !defined($config) )

	my $plan = System::InvAndConf::Services::Config->plan(
		%config_opts,
		config  => $config,
		dry_run => $details->{dry_run},
		protect => { map { $_ => 'refuse' } @REFUSE },
	);
	$plan->{missing} = 0;

	return $plan;
} ## end sub plan

=head2 report

Says how a service_config task went, see
L<System::InvAndConf::Services::Config/changes>, or that there was
nothing to do without a services config.

- plan :: The plan from L</plan>.

Also takes the options of L<System::InvAndConf::Services/backend>, for tests.

    print report($plan);
    # set nginx_flags="-q" for nginx
    # enabled nginx

=cut

sub report {
	my ( $plan, %opts ) = @_;

	return "no services config given, nothing to do\n" if $plan->{missing};

	return System::InvAndConf::Services::Config->changes( $plan, %opts );
}

1;
