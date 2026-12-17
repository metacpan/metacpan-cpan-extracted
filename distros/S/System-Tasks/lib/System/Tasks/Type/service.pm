package System::Tasks::Type::service;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Services;
use System::InvAndConf::Services::Stale;
use System::InvAndConf::Steps qw();
use File::Path                qw(remove_tree);
use Time::HiRes               qw(time);
use System::Tasks             qw(write_output);

=head1 NAME

System::Tasks::Type::service - starting, stopping, enabling, and setting the vars of services

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Services on the host a task may never stop, restart, disable, or mask,
# such as that of the program running the task. Empty by default, the
# caller adding its own.
our @REFUSE = ();

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task       => { id => 4, job_type => 'service', job_details => { action => 'restart', services => ['nginx'] } },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Acts on services on the host, in FreeBSD jails, and in systemd
machines, via L<System::InvAndConf::Services>, which knows what to run
for each service manager. What was done, or for a dry run what would
be, is written to stdout.

The job details are...

- action :: C<start>, C<stop>, C<restart>, C<reload>, C<enable>,
C<disable>, C<mask>, C<unmask>, C<set>, or C<unset>. Mask and unmask
are systemd only. Set and unset change the vars of one service a
target, see L<System::InvAndConf::Services/Vars>.

- services :: Names of services on the host to act on.

- jails :: FreeBSD only. A hash of jail names to the services to act on
inside each, via C<service -j>.

- machines :: systemd only. A hash of machine names, such as nspawn
containers, to the services to act on inside each, via C<systemctl -M>.

- dry_run :: If true, only says what would be done.

- force :: If true, protected services such as sshd may be stopped,
restarted, disabled, masked, or have their vars set or unset.

- vars :: For set, a hash of var names to values. For unset, a array of
var names. The same for every target.

- append, remove :: For set, hashes of var names to space separated
words to add to the var, or take out of it, such as C<kld_list>. See
L<System::InvAndConf::Services/Vars>.

- any_var :: For set and unset on FreeBSD, allow any rc.conf var, not
only those starting with the service's name.

- then :: For set and unset, C<restart> or C<reload> the service after,
if anything changed.

- only_stale :: For restart and reload, only act on the services running
a binary or library an upgrade replaced or removed, as
L<System::InvAndConf::Services::Stale> finds right then. Those given that
are not are skipped. With no services, jails, or machines given, every
stale one on the host is, and with an empty array for a jail, every
stale one there. Not for machines.

Services already in the state asked for are skipped, as are those that
do not exist, or are in a jail or machine that can not be reached, and
for set and unset, vars already so. Any skip but one for it already
being so, or for stopping or disabling one that does not exist, fails
the task once the rest are done, such as starting one that does not
exist or is masked, or one in a jail that is not running. Those in
C<@REFUSE>,
such as the service of the program running the task, are never stopped,
restarted, disabled, masked, or have their vars changed on the host, even
with C<force>. Anything but a dry run needs root.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
The task fails with exit 1 if a service was skipped as it could not be
done, else with the first failed step's state and exit. A timeout or
cancel stops the rest. Dies if the plan can not be
made, such as a bad action, a protected service without C<force>, or not
running as root, which L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $plan       = plan( details => $task->{job_details} );

	my $dir       = $tasks->task_dir($task);
	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my ( $failed, $stopped );
	foreach my $target ( @{ $plan->{targets} } ) {
		my $applied = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, $target->{plan}{steps} );
		$failed //= $applied->{failed};
		$stopped = $applied->{stopped};
		last if defined($stopped);
	}
	remove_tree($dir);
	# A service skipped as it could not be done, such as starting one not
	# found or masked, fails it with exit 1, unless a step timed out or was
	# canceled, which keeps its state.
	if (  !defined($stopped)
		&& grep { System::InvAndConf::Steps::plan_failed( $_->{plan} ) } @{ $plan->{targets} } )
	{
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

Works out the steps of a service task. Dies saying why if it can not be
done, before anything is run.

- details :: The job details.

Also takes the options of L<System::InvAndConf::Services/backend>, for tests.
Returns a hash ref of:

- action, dry_run :: As asked.

- only_stale :: As asked, and C<not_stale>, a array ref of the services
given that are not, prefixed by their target, such as C<jail www: nginx>.
A target with none stale is left out of C<targets>.

- targets :: Array ref of hash refs of C<label>, such as C<host> or
C<jail www>, C<target>, the System::InvAndConf::Services target, and C<plan>, from
L<System::InvAndConf::Services/plan>. The host first, then jails, then machines.

    my $plan = plan( details => { action => 'stop', services => ['sshd'], force => 1 } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = {};
	if ( ref( $opts{details} ) eq 'HASH' ) {
		$details = $opts{details};
	}
	my $action = $details->{action} // '';
	my %backend;
	foreach my $backend_option (qw(os init)) {
		if ( exists( $opts{$backend_option} ) ) {
			$backend{$backend_option} = $opts{$backend_option};
		}
	}

	my @targets;
	my $services = [];
	if ( ref( $details->{services} ) eq 'ARRAY' ) {
		$services = $details->{services};
	}
	if ( defined( $services->[0] ) ) {
		push( @targets, { label => 'host', target => {}, services => $services } );
	}
	my %details_key_for_kind = (
		jail    => 'jails',
		machine => 'machines',
	);
	foreach my $kind (qw(jail machine)) {
		my $services_by_name = $details->{ $details_key_for_kind{$kind} };
		next if ref($services_by_name) ne 'HASH';
		foreach my $name ( sort( keys( %{$services_by_name} ) ) ) {
			my $named_services = [];
			if ( ref( $services_by_name->{$name} ) eq 'ARRAY' ) {
				$named_services = $services_by_name->{$name};
			}
			push(
				@targets,
				{
					label    => $kind . ' ' . $name,
					target   => { $kind => $name },
					services => $named_services
				}
			);
		} ## end foreach my $name ( sort( keys( %{$services_by_name...})))
	} ## end foreach my $kind (qw(jail machine))
	my $only_stale = $details->{only_stale} ? 1 : 0;
	if ($only_stale) {
		die("only_stale is only for restart and reload\n") if $action ne 'restart' && $action ne 'reload';
		die("only_stale can not tell which services of machines are stale\n")
			if grep { defined( $_->{target}{machine} ) } @targets;
		# With nothing given, every stale service on the host.
		push( @targets, { label => 'host', target => {}, services => [] } ) if !@targets;
	}
	die("no services given\n") if !defined( $targets[0] );
	my @not_stale;
	if ($only_stale) {
		my $stale_of = _stale_services( \@targets, %backend );
		my @kept;
		foreach my $target (@targets) {
			my $stale  = $stale_of->{ $target->{target}{jail} // '' } // {};
			my $is     = sub { $stale->{ $_[0] } || $stale->{ $_[0] . '.service' } };
			my @given  = @{ $target->{services} };
			my @wanted = @given                     ? grep { $is->($_) } @given : sort( keys( %{$stale} ) );
			my $prefix = $target->{label} eq 'host' ? ''                        : $target->{label} . ': ';
			push( @not_stale, map { $prefix . $_ } grep { !$is->($_) } @given );
			push( @kept,      { %{$target}, services => \@wanted } ) if @wanted;
		}
		@targets = @kept;
	} ## end if ($only_stale)

	my $dry_run = 0;
	if ( $details->{dry_run} ) {
		$dry_run = 1;
	}
	my $force = 0;
	if ( $details->{force} ) {
		$force = 1;
	}
	my $any_var = 0;
	if ( $details->{any_var} ) {
		$any_var = 1;
	}
	my %var_opts;
	if ( $action eq 'set' || $action eq 'unset' ) {
		%var_opts = ( vars => $details->{vars}, any_var => $any_var );
		foreach my $key (qw(then append remove)) {
			if ( defined( $details->{$key} ) ) {
				$var_opts{$key} = $details->{$key};
			}
		}
	}

	my @planned;
	foreach my $target (@targets) {
		my %protect;
		if ( $target->{label} eq 'host' ) {
			foreach my $refused_service (@REFUSE) {
				$protect{$refused_service} = 'refuse';
			}
		}
		my $plan = System::InvAndConf::Services->plan(
			%backend,
			action   => $action,
			services => $target->{services},
			target   => $target->{target},
			dry_run  => $dry_run,
			force    => $force,
			protect  => \%protect,
			%var_opts,
		);
		push( @planned, { label => $target->{label}, target => $target->{target}, plan => $plan } );
	} ## end foreach my $target (@targets)

	return {
		action     => $action,
		dry_run    => $dry_run,
		any_var    => $any_var,
		targets    => \@planned,
		only_stale => $only_stale,
		not_stale  => \@not_stale,
	};
} ## end sub plan

# _stale_services
#
# Finds which services of the targets of a only_stale task are stale.
#
# Args...
#   - targets :: Array ref of the targets of plan, hash refs with target,
#     a System::InvAndConf::Services target such as { jail => 'www' }.
#   - backend :: The options of System::InvAndConf::Services::backend, os
#     and init, for tests.
#
# Returns a hash ref of jail names, '' for the host, to hash refs of the
# names of their stale services to 1. Dies if it can not be told.
#
# Example...
#   _stale_services( [ { target => {} } ] );    # { '' => { 'nginx.service' => 1 } }
sub _stale_services {
	my ( $targets, %backend ) = @_;

	# FreeBSD tells which processes are a service's by its pid.
	my @services;
	if ( lc( $backend{os} // $OSNAME ) eq 'freebsd' ) {
		foreach my $target ( @{$targets} ) {
			my $list = eval { System::InvAndConf::Services->list( %backend, target => $target->{target} ) } // [];
			push( @services,
				map { { name => $_->{name}, pid => $_->{pid}, jail => $target->{target}{jail} } } @{$list} );
		}
	}
	my $found = System::InvAndConf::Services::Stale->find(
		services => \@services,
		( defined( $backend{os} ) ? ( os => $backend{os} ) : () )
	);
	die("could not tell which services are stale\n") if ref($found) ne 'ARRAY';

	my %stale;
	foreach my $process ( @{$found} ) {
		next if !defined( $process->{service} );
		$stale{ $process->{jail} // '' }{ $process->{service} } = 1;
	}

	return \%stale;
} ## end sub _stale_services

=head2 report

Says how a service task went, a line per service, those not on the host
prefixed by their target, such as C<jail www: started nginx>. For a dry
run, it says nothing was changed and lists the commands it would have
run. Reads the status of the services acted on again, so a action that
did not take, such as a service that died right after starting, says
so.

- plan :: The plan from L</plan>.

Also takes the options of L<System::InvAndConf::Services/backend>, for tests.

    print report($plan);
    # started nginx
    # skipped redis, already running
    # jail www: started nginx

=cut

sub report {
	my ( $plan, %opts ) = @_;

	my %backend;
	foreach my $backend_option (qw(os init)) {
		if ( exists( $opts{$backend_option} ) ) {
			$backend{$backend_option} = $opts{$backend_option};
		}
	}

	my $text = '';
	if ( $plan->{dry_run} ) {
		$text .= 'dry run, nothing was changed' . "\n";
		foreach my $target ( @{ $plan->{targets} } ) {
			foreach my $step ( @{ $target->{plan}{not_run} } ) {
				my $would = 'would ';
				if ( defined( $step->{command} ) ) {
					$would = 'would run: ';
				}
				$text .= $would . System::InvAndConf::Steps::describe_step($step);
			}
		}
	} ## end if ( $plan->{dry_run} )
	foreach my $target ( @{ $plan->{targets} } ) {
		my $after;
		my $vars_after;
		if ( !$plan->{dry_run} && defined( $target->{plan}{services}[0] ) ) {
			$after = eval {
				System::InvAndConf::Services->status(
					%backend,
					target   => $target->{target},
					services => $target->{plan}{services}
				);
			};
			if ( $plan->{action} eq 'set' || $plan->{action} eq 'unset' ) {
				$vars_after = eval {
					System::InvAndConf::Services->vars(
						%backend,
						target  => $target->{target},
						service => $target->{plan}{services}[0],
						any_var => $plan->{any_var},
					);
				};
			} ## end if ( $plan->{action} eq 'set' || $plan->{action...})
		} ## end if ( !$plan->{dry_run} && defined( $target...))
		my $prefix = '';
		if ( $target->{label} ne 'host' ) {
			$prefix = $target->{label} . ': ';
		}
		my $changes = System::InvAndConf::Services->changes( $target->{plan}, $after, $vars_after );
		foreach my $change_line ( split( /\n/, $changes ) ) {
			$text .= $prefix . $change_line . "\n";
		}
	} ## end foreach my $target ( @{ $plan->{targets} } )
	foreach my $name ( @{ $plan->{not_stale} // [] } ) {
		( my $label = $name ) =~ s/\A(.*: )?//;
		$text .= ( $1 // '' ) . 'skipped ' . $label . ', not stale' . "\n";
	}
	$text .= "nothing stale\n"   if $plan->{only_stale} && !@{ $plan->{targets} };
	$text .= "nothing changed\n" if $text eq '';

	return $text;
} ## end sub report

1;
