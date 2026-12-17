package System::Tasks::Type::repo_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Packages::Config;
use System::InvAndConf::Steps qw();
use System::InvAndConf::Util  qw();
use System::InvAndConf::Packages::Inventory::Repos;
use System::InvAndConf::Packages::Config::Repos;
use English       qw(-no_match_vars);
use File::Path    qw(remove_tree);
use Time::HiRes   qw(time);
use System::Tasks qw(write_output job_config);

=head1 NAME

System::Tasks::Type::repo_config - setting package repos up from a config

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The states a repo may be wanted in, to the action doing it.
our %STATES = (
	present  => 'add',
	absent   => 'remove',
	enabled  => 'enable',
	disabled => 'disable',
);

# The keys of a repo only taken with present.
our @ADD_KEYS = qw(url url_type key key_name allow_unsigned suites components priority);

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'repo_config',
            job_details => { config => { repos => { epel => { state => 'disabled' } } } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets package repos up as the C<config> in the job details says, a hash of...

- repos :: Repo names to hashes of...

- state :: C<present>, added, or if added before, updated to what is
given, C<absent>, removed, C<enabled>, or C<disabled>. Default :: present

- url, url_type, key, key_name, allow_unsigned, suites, components,
priority :: For C<present>, as for L<System::InvAndConf::Packages::Config::Repos/plan>.
C<url> is required.

- jails :: FreeBSD only. Jail names to hashes with C<repos> of their
own, done inside each running jail.

- allow_remove :: Remove repos wanted absent. Without it, each is
skipped saying so.

- update_db :: Refresh the package database of each host or jail where
something changed.

These flags are for the host and every jail.

Repos not given are left alone. Only repos added by System::InvAndConf can be
C<present> or C<absent>, others only enabled or disabled. The host is
done first, then each jail, a repo at a time, each planned after those
before it were done, as some families keep every repo in one file. A
repo failing does not stop the rest, but fails the task.

The job details are...

- config :: See above.

- dry_run :: Only say what would be done.

Anything but a dry run needs root.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
The task fails with exit 1 if anything failed. A timeout or cancel stops
the rest. Dies if the plan can not be made at all, such as a repos config
that is not valid, which L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $plan       = plan( details => $task->{job_details} );

	my $dir       = $tasks->task_dir($task);
	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my $stopped;

TARGET: foreach my $target ( @{ $plan->{targets} } ) {
		next if defined( $target->{error} );
		my $target_changed = 0;
		foreach my $item ( @{ $target->{items} } ) {
			my $item_plan = eval { plan_item( $plan, $target, $item ) };
			if ( !defined($item_plan) ) {
				my $error = $EVAL_ERROR;
				if ( !$error ) {
					$error = 'unknown error';
				}
				$error =~ s/\s+\z//;
				$item->{error} = $error;
				next;
			}
			my $applied = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, $item_plan->{steps} );
			$stopped = $applied->{stopped};
			last TARGET if defined($stopped);
			$item->{failed} = 1 if !$applied->{ok};
			$target_changed = 1 if grep { $_->{state} eq 'ok' } @{ $applied->{results} };
		} ## end foreach my $item ( @{ $target->{items} } )
		next if !$plan->{update_db};
		next if !$target_changed;
		my $steps = eval { refresh_steps( $plan, $target ) };
		if ( !defined($steps) ) {
			write_output( $out, 'stderr', 'refresh not done, ' . $EVAL_ERROR );
			$target->{refresh_failed} = 1;
			next;
		}
		my $applied = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, $steps );
		$stopped = $applied->{stopped};
		last TARGET if defined($stopped);
		$target->{refresh_failed} = 1 if !$applied->{ok};
		$target->{refreshed}      = 1 if !$target->{refresh_failed};
	} ## end TARGET: foreach my $target ( @{ $plan->{targets} } )
	remove_tree($dir);

	my $after = after($plan);
	write_output( $out, 'stdout', "\n" . report( $plan, $after ) );

	my $result = $stopped // { state => 'ok', exit => 0 };
	if ( !defined($stopped) && failed($plan) ) {
		$result = { state => 'failed', exit => 1 };
	}

	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 plan

Works out what a repo_config task does, other than the steps of each
repo, which L</plan_item> works out as each is reached. Dies if
the config is not valid, before anything is changed.

- details :: The job details, with C<config>.

- os :: The OS, for tests. Default :: C<$OSNAME>

- running :: Code ref taking a jail name, returning true if it is
running, for tests. Default :: if L<System::InvAndConf::Packages::Inventory::Repos/fs_root>
finds its path.

Returns a hash ref of C<dry_run>, C<update_db>, C<missing>, 1 if there
was no config, and C<targets>, a array ref, the host first, of
hash refs of...

- label :: C<''> for the host, else C<jail/NAME>.

- target :: The System::InvAndConf::Packages target.

- error :: Why it can not be done, if so, such as a jail not running.

- skipped :: Array ref of hash refs of C<name> and C<why>, those wanted
absent without C<allow_remove>.

- items :: Array ref, sorted by name, of hash refs of C<name>,
C<action>, and C<manage>, the options for
L<System::InvAndConf::Packages::Config::Repos/plan>.

    my $plan = plan( details => { config => { %{$config}, allow_remove => 1 } } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = {};
	if ( ref( $opts{details} ) eq 'HASH' ) {
		$details = $opts{details};
	}
	my %plan = ( dry_run => 0, update_db => 0, missing => 0, targets => [] );
	if ( $details->{dry_run} ) {
		$plan{dry_run} = 1;
	}

	my $config = job_config( $details, \&check_config );
	if ( !defined($config) ) {
		$plan{missing} = 1;
		return \%plan;
	}
	if ( $config->{update_db} ) {
		$plan{update_db} = 1;
	}

	my $os      = $opts{os} // $OSNAME;
	my $running = $opts{running};
	if ( !defined($running) ) {
		$running = sub {
			my ($jail_name) = @_;
			return defined( System::InvAndConf::Packages::Inventory::Repos->fs_root( { jail => $jail_name } ) );
		};
	}
	my $host_repos = $config->{repos};
	if ( !defined($host_repos) ) {
		$host_repos = {};
	}
	my $config_jails = $config->{jails};
	if ( !defined($config_jails) ) {
		$config_jails = {};
	}
	if ( %{$host_repos} ) {
		push( @{ $plan{targets} }, _target( '', {}, $config->{repos}, $config->{allow_remove}, $plan{dry_run} ) );
	}
	foreach my $jail ( sort( keys( %{$config_jails} ) ) ) {
		my $repos = $config->{jails}{$jail}{repos} // {};
		next if !%{$repos};
		my $target = _target( 'jail/' . $jail, { jail => $jail }, $repos, $config->{allow_remove}, $plan{dry_run} );
		if ( $os ne 'freebsd' ) {
			$target->{error} = 'jails are only managed on FreeBSD';
		} elsif ( !$running->($jail) ) {
			$target->{error} = 'jail not running';
		}
		push( @{ $plan{targets} }, $target );
	} ## end foreach my $jail ( sort( keys( %{$config_jails}...)))

	return \%plan;
} ## end sub plan

=head2 plan_item

Plans one repo of a target, from how the target is now, via
L<System::InvAndConf::Packages::Config::Repos/plan>, keeping the repos before on the
item as C<before> and the plan as C<plan>. Returns the plan. Dies saying
why if it can not be done, such as a repo of that name not added by System::InvAndConf.

- plan :: The plan from L</plan>.

- target :: One of its targets.

- item :: One of the target's items.

Also takes C<os> and C<family>, for tests.

    my $repo_plan = plan_item( $plan, $plan->{targets}[0], $plan->{targets}[0]{items}[0] );

=cut

sub plan_item {
	my ( $plan, $target, $item, %opts ) = @_;

	my %backend;
	foreach my $key (qw(os family)) {
		if ( exists( $opts{$key} ) ) {
			$backend{$key} = $opts{$key};
		}
	}

	my $facts = System::InvAndConf::Packages::Config::Repos->facts( %backend, target => $target->{target} );
	$item->{before} = undef;
	if ( $facts->{repos_known} ) {
		$item->{before} = $facts->{repos};
	}
	$item->{plan} = System::InvAndConf::Packages::Config::Repos->plan(
		%backend, %{ $item->{manage} },
		target => $target->{target},
		facts  => $facts,
	);

	return $item->{plan};
} ## end sub plan_item

=head2 refresh_steps

Returns a array ref of the steps refreshing a target's package
database, for after its repos changed with C<update_db>, the same as a
repo job's.

- plan :: The plan from L</plan>.

- target :: One of its targets.

Also takes C<os> and C<family>, for tests.

    my $steps = refresh_steps( $plan, $plan->{targets}[0] );

=cut

sub refresh_steps {
	my ( $plan, $target, %opts ) = @_;

	my %refresh = ( action => 'refresh', target => $target->{target}, dry_run => $plan->{dry_run} );
	foreach my $key (qw(os family)) {
		if ( exists( $opts{$key} ) ) {
			$refresh{$key} = $opts{$key};
		}
	}
	my $refresh = System::InvAndConf::Packages::Config->plan(%refresh);
	my @steps   = ( @{ $refresh->{steps} }, @{ $refresh->{not_run} } );
	foreach my $step (@steps) {
		# Whatever the step already sets wins over the defaults.
		$step->{env} = System::InvAndConf::Steps::command_env( $step->{env} );
	}

	return \@steps;
} ## end sub refresh_steps

=head2 check_config

Checks a repo_config task's config, see L</DESCRIPTION>, for
L<System::Tasks/job_config>. Returns a list of what is not valid,
empty if it is. What each family takes is checked when planned.

    my @errors = check_config( { repos => { epel => { state => 'disabled' } } } );
    # ()

=cut

sub check_config {
	my ($config) = @_;

	my @errors;
	foreach my $key ( sort( keys( %{$config} ) ) ) {
		if ( $key !~ /\A(?:repos|jails|allow_remove|update_db)\z/ ) {
			push( @errors, 'unknown key "' . $key . '"' );
		}
	}
	push( @errors, System::InvAndConf::Util::flag_errors( $config, qw(allow_remove update_db) ) );
	push( @errors, _repos_errors( $config->{repos}, '' ) );
	my $jails = $config->{jails} // {};
	if ( ref($jails) ne 'HASH' ) {
		push( @errors, 'jails is not a hash' );
	} else {
		foreach my $jail ( sort( keys( %{$jails} ) ) ) {
			if ( $jail !~ /\A[A-Za-z0-9_][A-Za-z0-9_.\-]*\z/ ) {
				push( @errors, 'jail name "' . $jail . '" is not valid' );
				next;
			}
			if ( ref( $jails->{$jail} ) ne 'HASH' ) {
				push( @errors, 'jail ' . $jail . ' is not a hash' );
				next;
			}
			foreach my $key ( sort( keys( %{ $jails->{$jail} } ) ) ) {
				push( @errors, 'jail ' . $jail . ' has a unknown key "' . $key . '"' ) if $key ne 'repos';
			}
			push( @errors, _repos_errors( $jails->{$jail}{repos}, ' in jail ' . $jail ) );
		} ## end foreach my $jail ( sort( keys( %{$jails} ) ) )
	} ## end else [ if ( ref($jails) ne 'HASH' ) ]
	return @errors;
} ## end sub check_config

=head2 failed

Returns 1 if anything of a plan, as run, fails the task, a target that
could not be done, a repo that could not be planned or whose steps
failed, or a refresh that failed, else 0.

    my $failed = failed($plan);

=cut

sub failed {
	my ($plan) = @_;

	foreach my $target ( @{ $plan->{targets} } ) {
		return 1 if defined( $target->{error} );
		return 1 if $target->{refresh_failed};
		foreach my $item ( @{ $target->{items} } ) {
			return 1 if defined( $item->{error} );
			return 1 if $item->{failed};
		}
	}

	return 0;
} ## end sub failed

=head2 after

Reads the repos of each target where steps were run, for L</report> to
say if each change took. Returns a hash ref of labels to array refs of
repos, as from L<System::InvAndConf::Packages::Inventory::Repos>, undef where they could not be
read. Also takes C<os> and C<family>, for tests.

    my $after = after($plan);

=cut

sub after {
	my ( $plan, %opts ) = @_;

	my %backend;
	foreach my $key (qw(os family)) {
		if ( exists( $opts{$key} ) ) {
			$backend{$key} = $opts{$key};
		}
	}

	my %after;
	return \%after if $plan->{dry_run};
	foreach my $target ( @{ $plan->{targets} } ) {
		my $has_steps = 0;
		foreach my $item ( @{ $target->{items} } ) {
			if ( defined( $item->{plan} ) && defined( $item->{plan}{steps}[0] ) ) {
				$has_steps = 1;
				last;
			}
		}
		next if !$has_steps;
		$after{ $target->{label} }
			= eval { System::InvAndConf::Packages::Inventory::Repos->collect( %backend, target => $target->{target} ) };
	} ## end foreach my $target ( @{ $plan->{targets} } )

	return \%after;
} ## end sub after

=head2 report

Says how a repo_config task went, those not on the host prefixed by
their target, such as C<jail/www: added vendor ...>. For a dry run, it
says nothing was changed and shows what would have been done. Repos
already as wanted are not mentioned.

- plan :: The plan from L</plan>, as run.

- after :: The hash ref from L</after>. Not needed for a dry run.

    print report( $plan, $after );
    # added docker https://download.docker.com/linux/debian

=cut

sub report {
	my ( $plan, $after ) = @_;

	return "no repos given, nothing to do\n" if $plan->{missing};

	if ( !defined($after) ) {
		$after = {};
	}

	my @lines;
	if ( $plan->{dry_run} ) {
		push( @lines, 'dry run, nothing was changed' );
	}
	foreach my $target ( @{ $plan->{targets} } ) {
		my $prefix = '';
		if ( $target->{label} ne '' ) {
			$prefix = $target->{label} . ': ';
		}
		if ( defined( $target->{error} ) ) {
			push( @lines, $prefix . 'not done, ' . $target->{error} );
			next;
		}
		foreach my $skipped ( @{ $target->{skipped} } ) {
			push( @lines, $prefix . 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} );
		}
		foreach my $item ( @{ $target->{items} } ) {
			if ( defined( $item->{error} ) ) {
				push( @lines, $prefix . 'not done ' . $item->{name} . ', ' . $item->{error} );
				next;
			}
			my $item_plan = $item->{plan};
			next if !defined($item_plan);
			# Already as wanted is not news.
			my @shown_skipped;
			foreach my $skipped ( @{ $item_plan->{skipped} } ) {
				next if $skipped->{why} =~ /\Aalready /;
				push( @shown_skipped, $skipped );
			}
			my %shown = %{$item_plan};
			$shown{skipped} = \@shown_skipped;
			if ( $plan->{dry_run} ) {
				foreach my $step ( @{ $item_plan->{not_run} } ) {
					my $would = 'would ';
					if ( defined( $step->{command} ) ) {
						$would = 'would run: ';
					}
					my $described = $would . System::InvAndConf::Steps::describe_step($step);
					foreach my $described_line ( split( /\n/, $described ) ) {
						push( @lines, $prefix . $described_line );
					}
				} ## end foreach my $step ( @{ $item_plan->{not_run} } )
				foreach my $skipped (@shown_skipped) {
					push( @lines, $prefix . 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} );
				}
				next;
			} ## end if ( $plan->{dry_run} )
			if ( $item->{failed} ) {
				push( @lines, $prefix . 'failed ' . $item->{name} . ', see the output above' );
				next;
			}
			my $target_after = $after->{ $target->{label} };
			my $changes
				= System::InvAndConf::Packages::Config::Repos->changes( $item->{before}, $target_after, \%shown );
			foreach my $change_line ( split( /\n/, $changes ) ) {
				push( @lines, $prefix . $change_line );
			}
		} ## end foreach my $item ( @{ $target->{items} } )
		if ( $target->{refresh_failed} ) {
			push( @lines, $prefix . 'refreshing the package database failed' );
		} elsif ( $target->{refreshed} ) {
			push( @lines, $prefix . 'refreshed the package database' );
		}
	} ## end foreach my $target ( @{ $plan->{targets} } )
	# A dry run always has its "dry run" header line, so that alone is nothing.
	my $only_dry_run_header = 0;
	if ( $plan->{dry_run} && !defined( $lines[1] ) ) {
		$only_dry_run_header = 1;
	}
	return "nothing changed\n" if !defined( $lines[0] );
	return "nothing changed\n" if $only_dry_run_header;

	my $text = '';
	foreach my $line (@lines) {
		$text .= $line . "\n";
	}
	return $text;
} ## end sub report

# _target
#
# Builds a target of the plan, with an item per repo, for plan.
#
# Args...
#   - label :: '' for the host, else jail/NAME.
#   - target :: The System::InvAndConf::Packages target, {} or { jail => NAME }.
#   - repos :: Hash ref of repo names to their hashes, already valid.
#   - allow_remove :: The config's allow_remove, true to remove repos
#     wanted absent.
#   - dry_run :: 1 for a dry run.
#
# Returns the target hash ref, as described under plan, without error.
#
# Example...
#   _target( '', {}, { epel => { state => 'disabled' } }, 0, 0 );
#   # { label => '', target => {}, error => undef, skipped => [],
#   #   items => [ { name => 'epel', action => 'disable', manage => { action => 'disable', name => 'epel', ... } } ] }
sub _target {
	my ( $label, $target, $repos, $allow_remove, $dry_run ) = @_;

	my %built = ( label => $label, target => $target, error => undef, skipped => [], items => [] );
	foreach my $name ( sort( keys( %{$repos} ) ) ) {
		my $repo   = $repos->{$name};
		my $action = $STATES{ $repo->{state} // 'present' };
		if ( $action eq 'remove' && !$allow_remove ) {
			push(
				@{ $built{skipped} },
				{ name => $name, why => 'wanted absent, but the config does not allow removing' }
			);
			next;
		}
		my %manage = (
			action         => $action,
			name           => $name,
			allow_unsigned => 0,
			refresh        => 0,
			dry_run        => $dry_run,
		);
		foreach my $key (@ADD_KEYS) {
			next if $key eq 'allow_unsigned';
			next if !defined( $repo->{$key} );
			$manage{$key} = $repo->{$key};
		}
		if ( $repo->{allow_unsigned} ) {
			$manage{allow_unsigned} = 1;
		}
		push( @{ $built{items} }, { name => $name, action => $action, manage => \%manage } );
	} ## end foreach my $name ( sort( keys( %{$repos} ) ) )

	return \%built;
} ## end sub _target

# _repos_errors
#
# Checks a repos hash of the config, for check_config.
#
# Args...
#   - repos :: Hash ref of repo names to hashes, may be undef for none.
#   - where :: What to add to errors to say where it is, such as
#     ' in jail www', or '' for the host.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _repos_errors( { epel => { state => 'gone' } }, '' );
#   # ( 'state of epel "gone" is not absent, disabled, enabled, present' )
sub _repos_errors {
	my ( $repos, $where ) = @_;

	return ()                                                              if !defined($repos);
	return ( 'repos' . $where . ' is not a hash of repo names to hashes' ) if ref($repos) ne 'HASH';

	my %known = ( state => 1 );
	foreach my $add_key (@ADD_KEYS) {
		$known{$add_key} = 1;
	}
	my @errors;
	foreach my $name ( sort( keys( %{$repos} ) ) ) {
		if ( !System::InvAndConf::Packages::Config::Repos::valid_repo_name($name) ) {
			push( @errors, 'repo name "' . $name . '"' . $where . ' is not valid' );
			next;
		}
		my $repo = $repos->{$name};
		if ( ref($repo) ne 'HASH' ) {
			push( @errors, 'repo ' . $name . $where . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$repo} ) ) ) {
			push( @errors, 'repo ' . $name . $where . ' has a unknown key "' . $key . '"' ) if !$known{$key};
		}
		my $state = $repo->{state} // 'present';
		if ( ref($state) || !$STATES{$state} ) {
			push( @errors,
				'state of ' . $name . $where . ' "' . $state . '" is not ' . join( ', ', sort( keys(%STATES) ) ) );
			next;
		}
		if ( $state eq 'present' ) {
			push( @errors, 'repo ' . $name . $where . ' is present without a url' ) if !defined( $repo->{url} );
			next;
		}
		foreach my $key (@ADD_KEYS) {
			next if !defined( $repo->{$key} );
			push( @errors, $key . ' of ' . $name . $where . ' is only for present' );
		}
	} ## end foreach my $name ( sort( keys( %{$repos} ) ) )

	return @errors;
} ## end sub _repos_errors

1;
