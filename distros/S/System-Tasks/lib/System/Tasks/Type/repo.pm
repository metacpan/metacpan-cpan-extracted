package System::Tasks::Type::repo;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Packages::Inventory::Repos;
use System::InvAndConf::Packages::Config::Repos;
use System::InvAndConf::Steps qw();
use File::Path                qw(remove_tree);
use Time::HiRes               qw(time);
use System::Tasks             qw(write_output);

=head1 NAME

System::Tasks::Type::repo - adding, removing, enabling, or disabling a package repo

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task       => { id => 4, job_type => 'repo', job_details => { action => 'disable', name => 'epel' } },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Adds, removes, enables, or disables one package repo, on the host or
in FreeBSD jails, via L<System::InvAndConf::Packages::Config::Repos>,
which knows how each OS family keeps its repos. For setting every repo
up from one config, see L<System::Tasks::Type::repo_config>.

The job details are...

- action :: C<add>, C<remove>, C<enable>, or C<disable>.

- name :: The repo.

- url, url_type, key, key_name, allow_unsigned, suites, components,
priority :: For add, as for L<System::InvAndConf::Packages::Config::Repos/plan>.

- jails :: FreeBSD only. Names of jails to act inside, instead of the
host. A name given twice is acted on once.

- host :: With C<jails>, act on the host too.

- update_db :: Refresh the package database after, if anything changed.

- dry_run :: If true, only says what would be done.

Anything but a dry run needs root.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
Dies if the plan can not be made, such as a bad name, a repo not added by
System::InvAndConf to remove, or not running as root, which
L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $plan       = plan( details => $task->{job_details} );

	my $dir       = $tasks->task_dir($task);
	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my $result;
	foreach my $target ( @{ $plan->{targets} } ) {
		my $applied = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, $target->{plan}{steps} );
		$result //= $applied->{failed};
		# a failure stops the rest, the targets too
		last if !$applied->{ok};
	}
	remove_tree($dir);

	write_output( $out, 'stdout', "\n" . report($plan) );

	$result //= { state => 'ok', exit => 0 };

	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 plan

Works out the steps of a repo task, for each target. Dies saying why if
any can not be done, before anything is changed.

- details :: The job details.

Also takes C<os> and C<family>, for tests. Returns a hash ref of:

- action, name, dry_run :: As asked.

- targets :: Array ref of hash refs of C<label>, C<host> or C<jail
www>, C<target>, the System::InvAndConf::Packages target, C<before>, the repos
before, and C<plan>, from L<System::InvAndConf::Packages::Config::Repos/plan>. The
host first, then jails.

    my $plan = plan( details => { action => 'enable', name => 'crb' } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = {};
	if ( ref( $opts{details} ) eq 'HASH' ) {
		$details = $opts{details};
	}
	# Each jail once, and none that is not a name, as undef or '' would be
	# the host again.
	my $jails = [];
	if ( ref( $details->{jails} ) eq 'ARRAY' ) {
		my %seen;
		foreach my $jail ( @{ $details->{jails} } ) {
			die( 'jail name "' . ( $jail // '' ) . "\" is not valid\n" )
				if !defined($jail) || ref($jail) || $jail eq '';
			push( @{$jails}, $jail ) if !$seen{$jail}++;
		}
	}

	my %backend;
	foreach my $key (qw(os family)) {
		if ( exists( $opts{$key} ) ) {
			$backend{$key} = $opts{$key};
		}
	}

	my @targets;
	if ( $details->{host} || !defined( $jails->[0] ) ) {
		push( @targets, { label => 'host', target => {} } );
	}
	foreach my $jail ( sort( @{$jails} ) ) {
		push( @targets, { label => 'jail ' . $jail, target => { jail => $jail } } );
	}

	my %manage = (
		allow_unsigned => 0,
		refresh        => 0,
		dry_run        => 0,
	);
	foreach my $key (qw(action name url url_type key key_name suites components priority)) {
		if ( defined( $details->{$key} ) ) {
			$manage{$key} = $details->{$key};
		}
	}
	if ( $details->{allow_unsigned} ) {
		$manage{allow_unsigned} = 1;
	}
	if ( $details->{update_db} ) {
		$manage{refresh} = 1;
	}
	if ( $details->{dry_run} ) {
		$manage{dry_run} = 1;
	}

	foreach my $target (@targets) {
		my $facts = System::InvAndConf::Packages::Config::Repos->facts( %backend, target => $target->{target} );
		$target->{plan} = System::InvAndConf::Packages::Config::Repos->plan(
			%backend, %manage,
			target => $target->{target},
			facts  => $facts,
		);
		$target->{before} = undef;
		if ( $facts->{repos_known} ) {
			$target->{before} = $facts->{repos};
		}
	} ## end foreach my $target (@targets)

	return {
		action  => $details->{action} // '',
		name    => $details->{name},
		dry_run => $manage{dry_run},
		targets => \@targets
	};
} ## end sub plan

=head2 report

Says how a repo task went, those not on the host prefixed by their
target, such as C<jail www: disabled FreeBSD>. Reads the repos again to
say if each change took. For a dry run, it says nothing was changed and
shows what would have been done, file contents and edits included.

- plan :: The plan from L</plan>.

Also takes C<os> and C<family>, for tests.

    print report($plan);
    # added docker https://download.docker.com/linux/debian

=cut

sub report {
	my ( $plan, %opts ) = @_;

	my %backend;
	foreach my $key (qw(os family)) {
		if ( exists( $opts{$key} ) ) {
			$backend{$key} = $opts{$key};
		}
	}

	my $text = '';
	if ( $plan->{dry_run} ) {
		$text .= 'dry run, nothing was changed' . "\n";
	}
	foreach my $target ( @{ $plan->{targets} } ) {
		my $prefix = '';
		if ( $target->{label} ne 'host' ) {
			$prefix = $target->{label} . ': ';
		}

		if ( $plan->{dry_run} ) {
			foreach my $step ( @{ $target->{plan}{not_run} } ) {
				my $would = 'would ';
				if ( defined( $step->{command} ) ) {
					$would = 'would run: ';
				}
				# a step may be several lines, such as a file's contents, each prefixed
				my $described = $would . System::InvAndConf::Steps::describe_step($step);
				foreach my $described_line ( split( /\n/, $described ) ) {
					$text .= $prefix . $described_line . "\n";
				}
			} ## end foreach my $step ( @{ $target->{plan}{not_run} ...})
			foreach my $skipped ( @{ $target->{plan}{skipped} } ) {
				$text .= $prefix . 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} . "\n";
			}
			next;
		} ## end if ( $plan->{dry_run} )

		# Read again to say if each change took.
		my $after;
		if ( defined( $target->{plan}{steps}[0] ) ) {
			$after = eval {
				System::InvAndConf::Packages::Inventory::Repos->collect( %backend, target => $target->{target} );
			};
		}
		my $changes
			= System::InvAndConf::Packages::Config::Repos->changes( $target->{before}, $after, $target->{plan} );
		foreach my $line ( split( /\n/, $changes ) ) {
			$text .= $prefix . $line . "\n";
		}
	} ## end foreach my $target ( @{ $plan->{targets} } )
	if ( $text eq '' ) {
		$text = "nothing changed\n";
	}

	return $text;
} ## end sub report

1;
