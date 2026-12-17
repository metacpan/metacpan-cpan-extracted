package System::Tasks::Type::gen_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Path  qw(remove_tree);
use Time::HiRes qw(time);
use System::InvAndConf;
use System::Tasks                       qw(write_output job_config);
use System::Tasks::UnitConfig           ();
use System::Tasks::Type::service_config ();

=head1 NAME

System::Tasks::Type::gen_config - setting several config units up in one task, as System::InvAndConf plans them

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Config units not done here, to the job type that does them, as
# network_config needs a confirm window of its own.
our %REFUSED = ( network => 'network_config' );

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'gen_config',
            job_details => {
                config => {
                    services => { state => { nginx => 'enabled_started' }, on_change => 'reload' },
                    time     => { timezone => 'UTC', daemon => 'chrony', allow_daemon_change => 1 },
                    users    => { users => { deploy => { groups => ['wheel'] } }, allow_remove => 1 },
                },
            },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets up any number of L<System::InvAndConf> config units in one task,
handing the C<config> in the job details, unit keys to their configs,
to L<System::InvAndConf/plan> as it is. The library plans the units in
its own order, see L<System::InvAndConf/Config units>, each knowing what
those before it will do, such as a dataset made for a mount. Each
unit's config is as its own docs say, its flags, such as C<force> or
C<allow_remove>, included.

Unlike L<System::Tasks::Type::ensure>, which runs a step per config var
via each var's job type and also does repos, packages, and files, this
only does config units, and leaves how they fit together to the
library. Units of areas from other distros, registered via
L<System::InvAndConf/register_installed>, are taken too.

Each unit's steps are done in turn via L<System::Tasks/apply_steps>,
with what is left of the run timeout. A unit is not done if one it
needs, by its C<needs>, could not be planned, had a step fail, or was
not done itself, as L<System::InvAndConf/apply> goes by. One it only
goes C<after> or C<before> failing does not stop it. A refused change,
a unit that could not be planned, or a failed step fails the task, but
the rest are still done. The first two fail it with exit 1, else it
fails with the first failed step's state and exit. A timeout or cancel stops the rest, and is
what the task ends with. Then what
was done for each unit, or for a dry run what would have been, is
written to stdout, as L<System::Tasks::UnitConfig/report> says it.

As the other config types do, the task's own dir is never destroyed by
zfs, and only unmounted by mounts with C<force>, the user it runs as is
only removed or locked by users with C<force>, and the services in
C<@System::Tasks::Type::service_config::REFUSE> are never changed.

The network unit is refused, as changing the network needs the confirm
window and rollback of L<System::Tasks::Type::network_config>.

The job details are...

- config :: Hash ref of config unit keys, such as C<users> or C<time>,
to their configs. A unit left out, or given as null, is left alone.

- dry_run :: Only say what would be done.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>. Dies if the config is
not a hash, names a unit that does not exist, or names network, which
L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $deadline   = $start_time + ( $task->{run_timeout} // 3600 );
	my $plan       = plan( details => $task->{job_details}, tmp_dir => $tasks->{tmp_dir} );
	if ( $plan->{missing} ) {
		write_output( $out, 'stdout', "\nno config given, nothing to do\n" );
		return { state => 'ok', exit => 0, start_time => $start_time, end_time => time };
	}
	my $planned = $plan->{plan};

	# The units each unit needs, as System::InvAndConf->apply goes by. Its
	# after and before only order it, so one of those failing does not
	# stop it. Those it needs are planned first, so are done by the time
	# it comes up.
	my %needs = map { $_->{key} => $_->{needs} } @{ System::InvAndConf->config_units };

	my $dir       = $tasks->task_dir($task);
	my $step_opts = { %{$opts} };
	# units that could not be planned or had a step fail
	my %failed = map { $_ => 1 } @{ $planned->{skipped} };
	# 1 if a unit could not be planned or a change was refused, which fails
	# the task with exit 1, over a failed step
	my $refused = %failed ? 1 : 0;
	# the state and exit of the first failed step
	my $step_failed;
	# the state and exit of a timeout or cancel, which stops the rest and
	# is what the task ends with, over any failure
	my $stopped;
	my $report = '';
	foreach my $unit ( @{ $planned->{order} } ) {
		my %unit_plan = (
			unit    => $unit,
			dry_run => $plan->{dry_run},
			missing => 0,
			error   => undef,
			plan    => $planned->{plans}{$unit},
		);
		my ($failed_need) = grep { $failed{$_} } @{ $needs{$unit} // [] };
		my $results = [];
		if ( defined($stopped) ) {
			$unit_plan{error} = 'the task was stopped first';
		} elsif ( defined($failed_need) ) {
			$unit_plan{error} = 'it needs ' . $failed_need . ', which failed';
			$failed{$unit} = 1;
		} else {
			# a refused change fails the task, but the rest of the unit is done
			if ( System::Tasks::plan_failed( \%unit_plan ) ) {
				$refused = 1;
			}
			my $applied = $tasks->apply_steps( $task, $dir, $out, $step_opts, $deadline, $unit_plan{plan}{steps} );
			$results = $applied->{results};
			if ( defined( $applied->{failed} ) ) {
				$step_failed //= $applied->{failed};
				$failed{$unit} = 1;
			}
			if ( defined( $applied->{stopped} ) ) {
				$stopped = { state => $applied->{stopped}{state}, exit => $applied->{stopped}{exit} };
			}
		} ## end else [ if ( defined($stopped) ) ]
		$report .= "\n" . $unit . ":\n" . System::Tasks::UnitConfig::report( \%unit_plan, $results );
	} ## end foreach my $unit ( @{ $planned->{order} } )
	foreach my $unit ( @{ $planned->{skipped} } ) {
		$report .= "\n" . $unit . ":\n" . 'not done, ' . $planned->{errors}{$unit} . "\n";
	}
	remove_tree($dir);
	write_output( $out, 'stdout', $report );

	my $result = $stopped;
	if ( !defined($result) && $refused ) {
		$result = { state => 'failed', exit => 1 };
	}
	$result //= $step_failed // { state => 'ok', exit => 0 };
	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run

=head1 FUNCTIONS

=head2 plan

Works out what a gen_config task does, via L<System::InvAndConf/plan>.
Nothing is changed.

- details :: The job details, see L</DESCRIPTION>.

- tmp_dir :: The task's tmp dir, protected from mounts and zfs.

Returns a hash ref of C<dry_run>, 1 or 0, C<missing>, 1 if there was no
config or it named no unit, and C<plan>, what
L<System::InvAndConf/plan> returned, its C<order>, C<plans>,
C<skipped>, and C<errors>, undef if missing.

Dies if the config is not a hash, names a unit that does not exist, or
names network.

    my $plan = plan( details => { config => { time => { timezone => 'UTC' } }, dry_run => 1 } );
    # { dry_run => 1, missing => 0,
    #   plan => { order => ['time'], plans => { time => { ... } }, skipped => [], errors => {} } }

=cut

sub plan {
	my (%opts) = @_;

	my $details = $opts{details};
	if ( ref($details) ne 'HASH' ) {
		$details = {};
	}
	my %plan = ( dry_run => 0, missing => 0, plan => undef );
	if ( $details->{dry_run} ) {
		$plan{dry_run} = 1;
	}
	my $config = job_config($details);
	my @given_units;
	if ( defined($config) ) {
		@given_units = grep { defined( $config->{$_} ) } keys( %{$config} );
	}
	if ( !defined( $given_units[0] ) ) {
		$plan{missing} = 1;
		return \%plan;
	}
	foreach my $unit ( sort( keys(%REFUSED) ) ) {
		if ( defined( $config->{$unit} ) ) {
			die( $unit . ' is not done by gen_config, see ' . $REFUSED{$unit} . "\n" );
		}
	}

	# registers the units of areas from other distros, once
	System::Tasks::UnitConfig::units();

	# what each unit must never touch, as the other config types have it
	my %unit_opts;
	if ( defined( $opts{tmp_dir} ) ) {
		foreach my $unit ( keys(%System::Tasks::UnitConfig::PROTECT_TMP) ) {
			$unit_opts{$unit} = { protect => [ $opts{tmp_dir} ] };
		}
	}
	my $running_user = getpwuid($UID);
	if ( defined($running_user) ) {
		$unit_opts{users} = { protect => [$running_user] };
	}
	$unit_opts{services} = { protect => { map { $_ => 'refuse' } @System::Tasks::Type::service_config::REFUSE } };

	$plan{plan} = System::InvAndConf->plan( config => $config, dry_run => $plan{dry_run}, %unit_opts );

	return \%plan;
} ## end sub plan

1;
