package System::Tasks::Type::package;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Target qw();
use System::InvAndConf::Packages::Inventory::Installed;
use System::InvAndConf::Packages::Inventory::Holds;
use System::InvAndConf::Packages::Config;
use File::Path    qw(remove_tree);
use Time::HiRes   qw(time);
use System::Tasks qw(write_output);

=head1 NAME

System::Tasks::Type::package - installing, removing, upgrading, and holding packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The PATH the package tools are run with.
our $PATH = '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task       => { id => 4, job_type => 'package', job_details => { action => 'install', packages => ['tmux'], update_db => 1 } },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Installs, removes, upgrades, holds, or unholds the packages named, or
refreshes the package database, on the host and in FreeBSD jails, via
L<System::InvAndConf::Packages::Config>, which knows what to run for
each OS family. For setting every package up from one config, see
L<System::Tasks::Type::package_config>. package_upgrade tasks are these
with C<action> always C<upgrade>.

The job details are...

- action :: For package tasks, C<install>, C<remove>, C<upgrade>,
C<refresh>, C<hold>, or C<unhold>. Only names not installed are
installed, only installed ones that are not held are removed, upgraded,
or held, and only held ones are unheld. Upgrading never installs
anything new, unless a full upgrade needs it.

- dry_run :: If true, only says what would be done. Refreshing,
holding, and unholding can not be shown without doing them, so they are
not run, and the rest goes by the package database as it is. See
L<System::InvAndConf::Packages::Config/Dry Runs>.

- packages :: Names of packages to act on. The rest are reported as
skipped.

- full :: If true, everything is upgraded instead and C<packages> is
ignored.

- allow_full :: If true, on families that can not upgrade only some
packages, or install after a refresh without upgrading, Arch, a full
upgrade is done instead. Without it, those refuse.

- update_db :: If true, the package database is refreshed first. Off by
default. Not for hold or unhold.

- include_phased :: If true, updates being phased in are taken too, which
Ubuntu otherwise holds back until a machine's turn. Only apt has them.

- jails :: FreeBSD only. A hash of jail names to the packages to act on
inside each, via C<pkg -j>, or for refresh, to empty arrays. A jail
that is not running, or has no pkg, has its names reported as skipped.
C<full> does not reach into jails. With only jails given, the host is
left alone.

Anything but a dry run needs root.

=head1 METHODS

=head2 run

Runs the task, its C<action> being C<install>, C<remove>, C<upgrade>,
C<refresh>, C<hold>, or C<unhold>. See L<System::Tasks/TASK TYPES>.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	return $class->run_action( $tasks, $task, $out, $opts, $task->{job_details}{action} // '' );
}

=head2 run_action

Runs the task as a given action, for this and package_upgrade tasks.
Takes what L</run> does, plus the action. Dies if the plan can not be
made, such as a bad action or not running as root, which
L<System::Tasks/run> turns into errored.

    my $result = System::Tasks::Type::package->run_action( $tasks, $task, $out, $opts, 'upgrade' );
    # { state => 'ok', exit => 0, start_time => ..., end_time => ... }

=cut

sub run_action {
	my ( $class, $tasks, $task, $out, $opts, $action ) = @_;

	my $start_time = time;
	my @jails;
	if ( ref( $task->{job_details}{jails} ) eq 'HASH' ) {
		@jails = sort( keys( %{ $task->{job_details}{jails} } ) );
	}
	my $facts = facts( jails => \@jails );
	my $plan  = plan(
		%{$facts},
		action  => $action,
		details => $task->{job_details}
	);

	my $dir       = $tasks->task_dir($task);
	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my $applied   = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, $plan->{steps} );
	my $result    = $applied->{failed};
	remove_tree($dir);

	require System::InvAndConf::Packages::Inventory::Installed;
	require System::InvAndConf::Packages::Inventory::Holds;
	my $after       = System::InvAndConf::Packages::Inventory::Installed->collect;
	my $jails_after = {};
	if ( defined( $jails[0] ) ) {
		$jails_after = jail_facts( \@jails );
	}
	my $held_after;
	if ( $action =~ /\A(?:un)?hold\z/ ) {
		$held_after = System::InvAndConf::Packages::Inventory::Holds->collect;
	}
	my @step_states = map { $_->{state} } @{ $applied->{results} };
	write_output( $out, 'stdout',
		"\n"
			. report( $facts->{installed}, $after, $plan, $facts->{jails}, $jails_after, $held_after, \@step_states ) );

	$result //= { state => 'ok', exit => 0 };

	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run_action

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 facts

Finds what L</plan> needs about this system, as from
L<System::InvAndConf::Packages::Config/facts>. Takes optional C<jails>, a array ref
of jail names, adding C<jails>, as from L</jail_facts>.

    my $facts = facts( jails => [ 'www', 'db' ] );

=cut

sub facts {
	my (%opts) = @_;

	my $facts = System::InvAndConf::Packages::Config->facts;
	$facts->{installed} //= [];
	$facts->{jails} = {};
	if ( defined( $opts{jails} ) ) {
		$facts->{jails} = jail_facts( $opts{jails} );
	}

	return $facts;
} ## end sub facts

=head2 jail_facts

Finds what is installed and locked inside each jail, via C<pkg -j>.
Takes a array ref of jail names. Returns a hash ref of jail names to
hash refs of C<installed> and C<held>. Jails that are not running, have
no pkg, or have a name that is not valid, are left out.

    my $jails = jail_facts( ['www'] );
    # { www => { installed => [ { name => 'nginx', version => '1.26.1', ... } ], held => [] } }

=cut

sub jail_facts {
	my ($names) = @_;

	my %jails;
	foreach my $name ( @{$names} ) {
		next if !System::InvAndConf::Util::valid_jail_name($name);
		my $target = { jail => $name };
		my $installed
			= System::InvAndConf::Packages::Inventory::Installed->collect( os => 'freebsd', target => $target );
		next if !defined($installed);
		$jails{$name} = {
			installed => $installed,
			held      => System::InvAndConf::Packages::Inventory::Holds->collect( os => 'freebsd', target => $target )
				// []
		};
	} ## end foreach my $name ( @{$names} )

	return \%jails;
} ## end sub jail_facts

=head2 plan

Works out the steps of a package or package_upgrade task. Takes the keys
from L</facts>, C<details>, the job details, and C<action>, C<install>,
C<remove>, C<upgrade>, C<refresh>, C<hold>, or C<unhold>. Default ::
upgrade, as for
package_upgrade
Returns a hash ref with the keys below. Dies saying why if it can not be
done, before anything is run.

- action, dry_run :: As asked.

- family :: The host's family, as given, for saying what changed.

- steps :: Array ref of hash refs of C<name>, C<command>, a array ref,
C<env>, a hash ref, and optionally C<ok_exits>, the host's first, then
each jail's.

- not_run :: For a dry run, the refresh, hold, and unhold steps left
out, the same as steps.

- full :: 1 if everything on the host is upgraded.

- packages :: Array ref of the names asked for that are being acted on,
on the host, empty for full.

- skipped :: Array ref of hash refs of C<name> and C<why>.

- host_steps :: How many of C<steps> are the host's, at the front, the
jails' following in the order of their names.

- jails :: Hash ref of jail names to hash refs of C<packages>,
C<skipped>, and C<steps>, how many of C<steps> are the jail's.

    my $plan = plan( %{ facts() }, details => { packages => ['openssl'] } );
    my $plan = plan( %{ facts() }, details => { action => 'install', packages => ['tmux'], dry_run => 1 } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = {};
	if ( ref( $opts{details} ) eq 'HASH' ) {
		$details = $opts{details};
	}
	my $jails = {};
	if ( ref( $details->{jails} ) eq 'HASH' ) {
		$jails = $details->{jails};
	}
	my $action = $opts{action} // 'upgrade';
	my $family = $opts{family};
	if ( !$System::InvAndConf::Packages::Config::ACTIONS{$action} ) {
		die( 'action "' . $action . "\" is not install, remove, upgrade, refresh, hold, or unhold\n" );
	}
	my $full = 0;
	if ( $action eq 'upgrade' && $details->{full} ) {
		$full = 1;
	}
	my $names = [];
	if ( ref( $details->{packages} ) eq 'ARRAY' ) {
		$names = $details->{packages};
	}

	if ( $action ne 'refresh' && !$full && !defined( $names->[0] ) && !%{$jails} ) {
		my $error = 'no packages given to ' . $action;
		if ( $action eq 'upgrade' ) {
			$error .= ', and not a full upgrade';
		}
		die( $error . "\n" );
	}
	if ( %{$jails} && ( $family // '' ) ne 'freebsd' ) {
		die("jails are only managed on FreeBSD\n");
	}

	local $System::InvAndConf::Steps::PATH = $PATH;
	my %not_facts = (
		details => 1,
		jails   => 1,
		action  => 1,
	);
	my %facts;
	foreach my $opt_name ( keys(%opts) ) {
		next if $not_facts{$opt_name};
		$facts{$opt_name} = $opts{$opt_name};
	}
	my $os = 'linux';
	if ( ( $family // '' ) eq 'freebsd' ) {
		$os = 'freebsd';
	}
	my %common = (
		action         => $action,
		os             => $os,
		refresh        => $details->{update_db},
		dry_run        => $details->{dry_run},
		include_phased => $details->{include_phased}
	);

	# Worked out first, so a bad jail or package name is refused before
	# anything runs.
	my %plan = (
		action     => $action,
		family     => $family,
		dry_run    => 0,
		full       => 0,
		packages   => [],
		skipped    => [],
		steps      => [],
		not_run    => [],
		jails      => {},
		host_steps => 0,
	);
	if ( $details->{dry_run} ) {
		$plan{dry_run} = 1;
	}
	my @jail_steps;
	foreach my $jail ( sort( keys( %{$jails} ) ) ) {
		System::InvAndConf::Target::normalize( { jail => $jail }, qw(root jail) );
		my $packages = [];
		if ( ref( $jails->{$jail} ) eq 'ARRAY' ) {
			$packages = $jails->{$jail};
		}
		my $jail_facts = $opts{jails}{$jail};
		if ( $action ne 'refresh' && !defined( $packages->[0] ) ) {
			$plan{jails}{$jail} = { packages => [], skipped => [], steps => 0 };
			next;
		}
		if ( $action eq 'refresh' && !defined($jail_facts) ) {
			$plan{jails}{$jail} = {
				packages => [],
				skipped  => [ { name => 'refresh', why => 'jail not running or without pkg' } ],
				steps    => 0
			};
			next;
		}
		my %jail_plan_facts = ( %facts, installed => undef, held => [] );
		if ( defined($jail_facts) ) {
			$jail_plan_facts{installed} = $jail_facts->{installed};
			$jail_plan_facts{held}      = $jail_facts->{held};
		}
		my $jail_plan = System::InvAndConf::Packages::Config->plan(
			%common,
			family   => undef,
			packages => $packages,
			target   => { jail => $jail },
			facts    => \%jail_plan_facts,
		);
		$plan{jails}{$jail} = {
			packages => $jail_plan->{packages},
			skipped  => $jail_plan->{skipped},
			steps    => scalar( @{ $jail_plan->{steps} } ),
		};
		push( @jail_steps,         @{ $jail_plan->{steps} } );
		push( @{ $plan{not_run} }, @{ $jail_plan->{not_run} } );
	} ## end foreach my $jail ( sort( keys( %{$jails} ) ) )

	# Only jails were asked for, so the host itself is left alone.
	if ( $full || defined( $names->[0] ) || ( $action eq 'refresh' && !%{$jails} ) ) {
		my $host = System::InvAndConf::Packages::Config->plan(
			%common,
			family     => $family,
			packages   => $names,
			full       => $full,
			allow_full => $details->{allow_full},
			facts      => \%facts,
		);
		foreach my $key (qw(full packages skipped steps)) {
			$plan{$key} = $host->{$key};
		}
		$plan{host_steps} = scalar( @{ $host->{steps} } );
		unshift( @{ $plan{not_run} }, @{ $host->{not_run} } );
	} ## end if ( $full || defined( $names->[0] ) || ( ...))
	push( @{ $plan{steps} }, @jail_steps );

	return \%plan;
} ## end sub plan

=head2 report

Says what changed, comparing the installed packages before and after,
via L<System::InvAndConf::Packages::Config/changes>. For a dry run, it says what
would be done instead, as nothing changed, along with the refresh,
hold, and unhold steps left out. Returns the text, a line per package.

- before, after :: Array refs of installed packages.

- plan :: The plan from L</plan>.

- jails_before, jails_after :: Optional hash refs of jail names to hash
refs with C<installed>, as from L</jail_facts>, for the jails in the
plan. Their lines start with C<jail $name:>. For hold and unhold,
C<jails_after> also has C<held>, to say if each took.

- held_after :: For hold and unhold, optional array ref of the names
held on the host after, to say if each took.

- step_states :: Optional array ref of the state of each step, in the
order of the plan's C<steps>, as from L<System::Tasks/apply_steps>, so
a refresh task that failed is said to have.

    print report( $before, $after, $plan, $jails_before, $jails_after );
    # upgraded openssl 3.0.13-1 -> 3.0.15-1
    # skipped curl, not installed
    # jail www: upgraded nginx 1.26.1 -> 1.26.2

    print report( $before, $after, $hold_plan, {}, {}, ['curl'] );
    # held curl

=cut

sub report {
	my ( $before, $after, $plan, $jails_before, $jails_after, $held_after, $step_states ) = @_;

	my $action = $plan->{action};
	if ( !defined($action) ) {
		$action = 'upgrade';
	}
	my $plan_jails = {};
	if ( ref( $plan->{jails} ) eq 'HASH' ) {
		$plan_jails = $plan->{jails};
	}

	my $text = '';
	if ( $plan->{dry_run} ) {
		$text .= 'dry run, nothing was changed' . "\n";
		my $not_run = [];
		if ( ref( $plan->{not_run} ) eq 'ARRAY' ) {
			$not_run = $plan->{not_run};
		}
		foreach my $step ( @{$not_run} ) {
			$text .= 'not run, as it is a change: ' . join( ' ', @{ $step->{command} } ) . "\n";
		}
	} ## end if ( $plan->{dry_run} )
	# Each target's step states, the host's first, then each jail's in turn,
	# as plan puts their steps, or undef if not given.
	my ( $host_states, %jail_states );
	if ( ref($step_states) eq 'ARRAY' ) {
		my @states = @{$step_states};
		$host_states = [ splice( @states, 0, $plan->{host_steps} // 0 ) ];
		foreach my $jail ( sort( keys( %{$plan_jails} ) ) ) {
			$jail_states{$jail} = [ splice( @states, 0, $plan_jails->{$jail}{steps} // 0 ) ];
		}
	}
	my $host_asked = 0;
	# The steps are the jails' too, so only say the host was asked with none.
	if ( defined( $plan->{steps}[0] ) && !%{$plan_jails} ) {
		$host_asked = 1;
	} elsif ( defined( $plan->{packages}[0] ) ) {
		$host_asked = 1;
	} elsif ( defined( $plan->{skipped}[0] ) ) {
		$host_asked = 1;
	} elsif ( $plan->{full} ) {
		$host_asked = 1;
	} elsif ( $action eq 'refresh' && !%{$plan_jails} ) {
		$host_asked = 1;
	}
	if ($host_asked) {
		$text .= _describe_changes(
			plan             => $plan,
			action           => $action,
			installed_before => $before,
			installed_after  => $after,
			packages         => $plan->{packages},
			skipped          => $plan->{skipped},
			full             => $plan->{full},
			family           => $plan->{family},
			held_after       => $held_after,
			states           => $host_states,
		);
	} ## end if ($host_asked)
	foreach my $jail ( sort( keys( %{$plan_jails} ) ) ) {
		my $jail_lines = _describe_changes(
			plan             => $plan,
			action           => $action,
			installed_before => _jail_field( $jails_before, $jail, 'installed' ),
			installed_after  => _jail_field( $jails_after,  $jail, 'installed' ),
			packages         => $plan_jails->{$jail}{packages},
			skipped          => $plan_jails->{$jail}{skipped},
			full             => 0,
			held_after       => _jail_field( $jails_after, $jail, 'held' ),
			states           => $jail_states{$jail},
		);
		foreach my $line ( split( /\n/, $jail_lines ) ) {
			$text .= 'jail ' . $jail . ': ' . $line . "\n";
		}
	} ## end foreach my $jail ( sort( keys( %{$plan_jails} )...))
	if ( $text eq '' ) {
		$text = "nothing changed\n";
	}

	return $text;
} ## end sub report

# _describe_changes
#
# Says what changed for the host or one jail, for report. For a dry run
# or a refresh it says what would be done or was skipped, otherwise it
# compares the installed packages via System::InvAndConf::Packages::Config->changes.
#
# Args...
#   - plan :: The plan hash ref from plan, for dry_run.
#   - action :: The action, such as 'upgrade' or 'refresh'.
#   - installed_before :: Array ref of installed packages before, or undef.
#   - installed_after :: Array ref of installed packages after, or undef.
#   - packages :: Array ref of package names planned, or undef.
#   - skipped :: Array ref of hash refs of name and why, or undef.
#   - full :: 1 if it is a full upgrade, otherwise 0.
#   - family :: The family, so a name given matches what it is installed
#     as, such as openssl for dev-libs/openssl on Gentoo, or undef, as
#     for a jail.
#   - held_after :: Array ref of names held after, for hold and unhold,
#     or undef.
#   - states :: Array ref of the states of its steps, as apply_steps gave
#     them, or undef if not known. For the refresh action, one not ok
#     has it said to have failed.
#
# Returns the text, a line per change, each ending in a newline. May be ''.
#
# Example...
#   my $text = _describe_changes( plan => $plan, action => 'upgrade', installed_before => $before,
#       installed_after => $after, packages => ['openssl'], skipped => [], full => 0 );
#   # "upgraded openssl 3.0.13-1 -> 3.0.15-1\n"
sub _describe_changes {
	my (%opts) = @_;

	my $action   = $opts{action};
	my $packages = $opts{packages};
	my $skipped  = $opts{skipped};
	my $dry_run  = $opts{plan}{dry_run};

	my $text = '';
	if ($dry_run) {
		if ( $action eq 'refresh' ) {
			$text .= 'would refresh the package database' . "\n";
		}
		if ( $opts{full} ) {
			$text .= 'would upgrade everything' . "\n";
		}
		if ( ref($packages) eq 'ARRAY' ) {
			foreach my $package ( @{$packages} ) {
				$text .= 'would ' . $action . ' ' . $package . "\n";
			}
		}
	} elsif ( $action eq 'refresh' ) {
		if ( grep { $_ ne 'ok' } @{ $opts{states} // [] } ) {
			$text .= 'could not refresh the package database' . "\n";
		} elsif ( !defined( $skipped->[0] ) ) {
			$text .= 'refreshed the package database' . "\n";
		}
	}
	if ( $dry_run || $action eq 'refresh' ) {
		if ( ref($skipped) eq 'ARRAY' ) {
			foreach my $skip ( @{$skipped} ) {
				$text .= 'skipped ' . $skip->{name} . ', ' . $skip->{why} . "\n";
			}
		}
		return $text;
	}

	return System::InvAndConf::Packages::Config->changes(
		$opts{installed_before},
		$opts{installed_after},
		{
			action   => $action,
			full     => $opts{full},
			packages => $packages,
			skipped  => $skipped,
			family   => $opts{family}
		},
		held_after => $opts{held_after}
	);
} ## end sub _describe_changes

# _jail_field
#
# Reads one field of one jail's facts, without making a entry for a jail
# with none, which would make it look running to anything looking at
# them after.
#
# Args...
#   - jails :: Hash ref of jail names to hash refs of facts, as from
#     jail_facts, or undef.
#   - jail :: The jail name.
#   - name :: The field, such as 'installed' or 'held'.
#
# Returns the value, or undef if the jail or field is not there.
#
# Example...
#   my $installed = _jail_field( $jails_before, 'www', 'installed' );
sub _jail_field {
	my ( $jails, $jail, $name ) = @_;

	if ( ref($jails) ne 'HASH' ) {
		return undef;
	}
	if ( ref( $jails->{$jail} ) ne 'HASH' ) {
		return undef;
	}

	return $jails->{$jail}{$name};
} ## end sub _jail_field

1;
