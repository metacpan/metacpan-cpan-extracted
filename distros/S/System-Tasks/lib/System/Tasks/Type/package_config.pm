package System::Tasks::Type::package_config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use System::InvAndConf::Packages::Config;
use System::InvAndConf::Steps qw();
use System::InvAndConf::Util  qw();
use System::InvAndConf::Packages::Inventory::Installed;
use System::InvAndConf::Packages::Inventory::Holds;
use System::InvAndConf::Packages::Inventory::Updates;
use System::InvAndConf::Packages::Names;
use System::Tasks::Type::package;
use File::Path    qw(remove_tree);
use Time::HiRes   qw(time);
use System::Tasks qw(write_output job_config);

=head1 NAME

System::Tasks::Type::package_config - setting packages up from a config

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The states a package may be wanted in.
our %STATES = (
	present => 1,
	latest  => 1,
	held    => 1,
	absent  => 1,
);

# What .manual may be, see check_config. Only drift checks done elsewhere use it.
our %MANUAL = (
	ignore     => 1,
	unexpected => 1,
	all        => 1,
);

# The languages .versions may give versions of.
our %VERSIONED = (
	python => 1,
	php    => 1,
);

# The order the actions of a target are done in, each seeing what those
# before it did.
our @ORDER = qw(refresh unhold remove install upgrade hold);

# Packages the program running the task needs on the host, only removed with force.
our @PROTECT
	= qw(perl perl5 perl-base perl-interpreter pkg apt dpkg dnf rpm yum zypper pacman apk-tools portage openssh-server openssh);

# The same, as patterns, for versioned perl. The caller may add its own,
# such as for the package of the program running the task.
our @PROTECT_PATTERNS = (qr/\Aperl5\.[0-9]+\z/);

# Packages needed inside a jail, only removed there with force.
our @JAIL_PROTECT = ('pkg');

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'package_config',
            job_details => { config => { state => { nginx => 'latest', 'perl:JSON::XS' => 'present', telnet => 'absent' } } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets packages up as the C<config> in the job details says, a hash
of...

- state :: Package names to C<present>, C<latest>, C<held>, or
C<absent>.

- versions :: Optional. C<python> and C<php> to the version, or a array
of them, language modules are installed for, see below.

- mapping :: Optional. Names to hashes of OS or distro names to the
package name there, C<~> for none, see
L<System::InvAndConf::Packages::Names/Mapping>.

- manual :: Optional, C<ignore>, C<unexpected>, or C<all>. Only for drift
checks done elsewhere, so not used here.

- jails :: FreeBSD only. Jail names to hashes with a C<state> of their
own, and optionally C<versions>, C<mapping>, and C<manual>, done inside
each running jail via C<pkg -j>. A jail's mapping is on top of the
host's, but its versions are its own.

- allow_remove :: Remove packages wanted absent.

- update_db :: Refresh the package database first.

- allow_full :: On Arch, allow a full upgrade for C<latest>.

- include_phased :: On Ubuntu, take updates being phased in.

- force :: Allow removing what the program running the task needs.

These flags are for the host and every jail.

Names may be the OS's own, a name in the mapping, or a language module,
C<perl:JSON::XS>, C<python:requests>, or C<php:intl>, with C<@VERSION> if
wanted. Those are resolved to the target's own names via
L<System::InvAndConf::Packages::Names/resolve>, the version of python
and php being the name's, then C<versions>, then what C<python3>,
C<python>, or C<php> points to there. One that can not be resolved fails the task,
with the rest of the target still done. A core perl module resolves to
nothing, as perl has it, but on RHEL, which packages them.

Packages not given are left alone. The host is done first, then each
jail. For each, the actions below are done in this order, via
L<System::InvAndConf::Packages::Config>, each only for the packages needing it...

- refresh :: The package database, if the config has C<update_db>.

- unhold :: Held packages wanted C<latest>, or C<absent> when removing.

- remove :: Installed packages wanted C<absent>. Only with the config's
C<allow_remove>, otherwise each is skipped saying so. The package
manager may remove those depending on them too, which the report lists.

- install :: Packages not installed, whatever else they are wanted as. On
Arch, installing after C<update_db>'s refresh without upgrading is a
partial upgrade, so it needs C<allow_full>, and is then done with a full
upgrade.

- upgrade :: Installed packages wanted C<latest> with a update pending,
as from L<System::InvAndConf::Packages::Inventory::Updates>, or all of them if that can not be
told, or with C<update_db>, as the refresh may bring new ones. Arch can
only upgrade everything, which needs the config's C<allow_full>.

- hold :: Packages wanted C<held> that are not.

A failed action stops the rest of that host or jail, but not the
others, and fails the task.
A host or jail with a action that can not be planned, such as holding
where that is not supported, has none of its actions done.

Removing what the program running the task needs, perl, the package
manager, packages matching C<@PROTECT_PATTERNS>, or the SSH server on the host, and pkg in jails, is
refused unless the config has C<force>, failing the task.

The job details are...

- config :: See above.

- dry_run :: Only say what would be done.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
The task fails with exit 1 if a host or jail could not be planned or a
package was refused, else with the first failed step's state and exit. A
timeout or cancel stops the rest. Dies if the plan can not be made at
all, such as a packages config that is not valid, which
L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $plan       = plan( details => $task->{job_details} );

	my $dir       = $tasks->task_dir($task);
	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my ( $failed, $stopped );
TARGET: foreach my $target ( @{ $plan->{targets} } ) {
		foreach my $action ( @{ $target->{plans} } ) {
			my $applied = $tasks->apply_steps( $task, $dir, $out, \%step_opts, $deadline, $action->{plan}{steps} );
			$failed //= $applied->{failed};
			$stopped = $applied->{stopped};
			last TARGET if defined($stopped);
			# a failed action stops the rest of its target
			next TARGET if !$applied->{ok};
		}
	} ## end TARGET: foreach my $target ( @{ $plan->{targets} } )
	remove_tree($dir);
	# A target not planned or a package refused fails it with exit 1, unless
	# a step timed out or was canceled, which keeps its state.
	if ( failed($plan) && !defined($stopped) ) {
		$failed = { state => 'failed', exit => 1 };
	}

	my $after;
	if ( !$plan->{dry_run} ) {
		$after = after($plan);
	}
	write_output( $out, 'stdout', "\n" . report( $plan, $after ) );

	my $result = $failed // { state => 'ok', exit => 0 };

	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 plan

Works out what a package_config task does. Dies if the config is
not valid, before anything is changed.

- details :: The job details, with C<config>.

- facts :: The host's facts, as from
L<System::Tasks::Type::package/facts> with the jails
named, found if not given, for tests.

- updates :: Hash ref of C<''> for the host, and C<jail/NAME> for each
jail, to the pending updates, as from L<System::InvAndConf::Packages::Inventory::Updates>,
undef if not known. Those not given are found, for tests.

- interpreters :: Hash ref of labels as for C<updates> to interpreters,
as from L<System::InvAndConf::Packages::Inventory::Interpreters>. Those
not given are found if needed, for tests.

Returns a hash ref of C<dry_run>, C<missing>, 1 if there was no
config, and C<targets>, a array ref, the host first, of hash
refs of...

- label :: C<''> for the host, else C<jail/NAME>.

- jail :: The jail's name, or undef for the host.

- family :: The host's family, undef for a jail, for matching the names
the package manager takes, such as C<openssl> for Gentoo's
C<dev-libs/openssl>.

- state :: Its state hash, with names resolved.

- given_state :: Its state hash as in the config.

- resolved :: Hash ref of each name given to what it resolved to, empty
for none, or undef if it could not be.

- error :: Why it can not be done, if so, such as a jail not running.

- skipped :: Array ref of hash refs of C<name>, C<why>, and C<fail>, 1
if it fails the task, such as a protected package.

- plans :: Array ref, in order, of hash refs of C<action> and C<plan>,
from L<System::InvAndConf::Packages::Config/plan>.

- installed, held :: What was installed and held before, for the report.

    my $plan = plan( details => { config => { %{$config}, allow_remove => 1 } } );

=cut

sub plan {
	my (%opts) = @_;

	my $details = {};
	if ( ref( $opts{details} ) eq 'HASH' ) {
		$details = $opts{details};
	}
	my %plan = ( dry_run => 0, missing => 0, targets => [] );
	if ( $details->{dry_run} ) {
		$plan{dry_run} = 1;
	}

	my $config = job_config( $details, \&check_config );
	if ( !defined($config) ) {
		$plan{missing} = 1;
		return \%plan;
	}

	my @jails = sort( keys( %{ $config->{jails} // {} } ) );
	my $facts = $opts{facts} // System::Tasks::Type::package::facts( jails => \@jails );
	my $os    = 'linux';
	if ( ( $facts->{family} // '' ) eq 'freebsd' ) {
		$os = 'freebsd';
	}
	my %host_facts = %{$facts};
	delete( $host_facts{jails} );
	my %common = (
		config       => $config,
		dry_run      => $plan{dry_run},
		os           => $os,
		updates      => $opts{updates},
		interpreters => $opts{interpreters},
	);

	local $System::InvAndConf::Steps::PATH = $System::Tasks::Type::package::PATH;
	my $host_state = $config->{state};
	if ( !defined($host_state) ) {
		$host_state = {};
	}
	if ( %{$host_state} ) {
		push(
			@{ $plan{targets} },
			_plan_target(
				%common,
				label    => '',
				state    => $config->{state},
				versions => $config->{versions},
				mapping  => $config->{mapping},
				facts    => \%host_facts,
				family   => $facts->{family},
				protect  => [@PROTECT],
			)
		);
	} ## end if ( %{$host_state} )
	my $jails_facts = $facts->{jails};
	if ( !defined($jails_facts) ) {
		$jails_facts = {};
	}
	foreach my $jail (@jails) {
		my $jail_config = $config->{jails}{$jail};
		my $state       = $jail_config->{state} // {};
		next if !%{$state};
		# The host's mapping, the jail's on top of it, name by name.
		my %mapping = ( %{ $config->{mapping} // {} }, %{ $jail_config->{mapping} // {} } );
		my %item    = _target_item( 'jail/' . $jail, $jail, $state );
		if ( $os ne 'freebsd' ) {
			$item{error} = 'jails are only managed on FreeBSD';
			push( @{ $plan{targets} }, \%item );
			next;
		}
		my $jail_facts = $jails_facts->{$jail};
		if ( !defined($jail_facts) ) {
			$item{error} = 'jail not running or without pkg';
			push( @{ $plan{targets} }, \%item );
			next;
		}
		push(
			@{ $plan{targets} },
			_plan_target(
				%common,
				label    => 'jail/' . $jail,
				jail     => $jail,
				state    => $state,
				versions => $jail_config->{versions},
				mapping  => \%mapping,
				facts    => {
					%host_facts,
					installed  => $jail_facts->{installed},
					held       => $jail_facts->{held},
					held_known => 1
				},
				family  => undef,
				protect => [@JAIL_PROTECT],
			)
		);
	} ## end foreach my $jail (@jails)

	return \%plan;
} ## end sub plan

=head2 check_config

Checks a package_config task's config, see L</DESCRIPTION>, for
L<System::Tasks/job_config>. Returns a list of what is not valid,
empty if it is.

    my @errors = check_config( { state => { nginx => 'latest' }, jails => { www => { state => { php => 'present' } } } } );
    # ()

=cut

sub check_config {
	my ($config) = @_;

	my @errors;
	foreach my $key ( sort( keys( %{$config} ) ) ) {
		if ( $key
			!~ /\A(?:state|jails|versions|mapping|manual|allow_remove|update_db|allow_full|include_phased|force)\z/
			)
		{
			push( @errors, 'unknown key "' . $key . '"' );
		}
	}
	push(
		@errors,
		System::InvAndConf::Util::flag_errors(
			$config, qw(allow_remove update_db allow_full include_phased force)
		)
	);
	push( @errors, _state_errors( $config->{state}, '' ) );
	push( @errors, _extra_errors( $config, '' ) );
	my $jails = $config->{jails} // {};
	if ( ref($jails) ne 'HASH' ) {
		push( @errors, 'jails is not a hash' );
	} else {
		foreach my $jail ( sort( keys( %{$jails} ) ) ) {
			if ( !System::InvAndConf::Util::valid_jail_name($jail) ) {
				push( @errors, 'jail name "' . $jail . '" is not valid' );
			} elsif ( ref( $jails->{$jail} ) ne 'HASH' ) {
				push( @errors, 'jail ' . $jail . ' is not a hash' );
			} else {
				foreach my $key ( sort( keys( %{ $jails->{$jail} } ) ) ) {
					if ( $key !~ /\A(?:state|versions|mapping|manual)\z/ ) {
						push( @errors, 'unknown key "' . $key . '" in jail ' . $jail );
					}
				}
				push( @errors, _state_errors( $jails->{$jail}{state}, ' in jail ' . $jail ) );
				push( @errors, _extra_errors( $jails->{$jail}, ' in jail ' . $jail ) );
			}
		} ## end foreach my $jail ( sort( keys( %{$jails} ) ) )
	} ## end else [ if ( ref($jails) ne 'HASH' ) ]
	return @errors;
} ## end sub check_config

=head2 after

Lists what is installed and held after a run, for L</report>, for each
target of a plan. Returns a hash ref of labels to hash refs of
C<installed> and C<held>, or undef for a target whose packages could
not be listed.

    my $after = after($plan);

=cut

sub after {
	my ($plan) = @_;

	my %after;
	my @jails;
	foreach my $target ( @{ $plan->{targets} } ) {
		if ( defined( $target->{jail} ) ) {
			push( @jails, $target->{jail} );
			next;
		}
		my $installed = System::InvAndConf::Packages::Inventory::Installed->collect;
		$after{''} = undef;
		if ( defined($installed) ) {
			$after{''}
				= { installed => $installed, held => System::InvAndConf::Packages::Inventory::Holds->collect // [] };
		}
	} ## end foreach my $target ( @{ $plan->{targets} } )
	if ( defined( $jails[0] ) ) {
		my $jail_facts = System::Tasks::Type::package::jail_facts( \@jails );
		foreach my $jail (@jails) {
			$after{ 'jail/' . $jail } = $jail_facts->{$jail};
		}
	}

	return \%after;
} ## end sub after

=head2 failed

Returns 1 if a plan has anything that fails the task before anything is
run, a target that can not be done or a refused package, else 0.

    my $failed = failed($plan);

=cut

sub failed {
	my ($plan) = @_;

	foreach my $target ( @{ $plan->{targets} } ) {
		return 1 if defined( $target->{error} );
		return 1 if System::InvAndConf::Steps::plan_failed($target);
	}

	return 0;
} ## end sub failed

=head2 report

Says how a package_config task went, for each target, what was
installed, removed, upgraded, held, or unheld, with the packages the
package manager removed along with them, or for a dry run what would
have been done, plus what was skipped and why.

- plan :: The plan from L</plan>.

- after :: The hash ref from L</after>. Not needed for a dry run.

    print report( $plan, after($plan) );

=cut

sub report {
	my ( $plan, $after ) = @_;

	return "no packages given, nothing to do\n" if $plan->{missing};

	my $text = '';
	if ( $plan->{dry_run} ) {
		$text .= "dry run, nothing was changed\n";
	}
	foreach my $target ( @{ $plan->{targets} } ) {
		my @lines;
		if ( defined( $target->{error} ) ) {
			push( @lines, 'not done, ' . $target->{error} );
		}
		foreach my $name ( sort( keys( %{ $target->{resolved} // {} } ) ) ) {
			my $natives = $target->{resolved}{$name};
			next if !defined($natives);
			next if defined( $natives->[0] ) && !defined( $natives->[1] ) && $natives->[0] eq $name;
			if ( defined( $natives->[0] ) ) {
				push( @lines, $name . ' is ' . join( ', ', @{$natives} ) );
			} else {
				push( @lines, $name . ' resolves to no package here' );
			}
		} ## end foreach my $name ( sort( keys( %{ $target->{resolved...}})))
		foreach my $skipped ( @{ $target->{skipped} } ) {
			push( @lines, $skipped->{name} . ': ' . $skipped->{why} );
		}
		foreach my $step ( @{ $target->{plans} } ) {
			foreach my $skipped ( @{ $step->{plan}{skipped} } ) {
				push( @lines, $skipped->{name} . ': not ' . $step->{action} . ', ' . $skipped->{why} );
			}
			next if !$plan->{dry_run};
			if ( $step->{action} eq 'refresh' ) {
				push( @lines, 'would refresh the package database' );
			} elsif ( defined( $step->{plan}{packages}[0] ) ) {
				push( @lines, 'would ' . $step->{action} . ' ' . join( ', ', @{ $step->{plan}{packages} } ) );
			}
		} ## end foreach my $step ( @{ $target->{plans} } )
		if ( !$plan->{dry_run} && !defined( $target->{error} ) ) {
			my $after_facts;
			if ( defined($after) ) {
				$after_facts = $after->{ $target->{label} };
			}
			if ( !defined($after_facts) ) {
				push( @lines, 'could not list the packages afterwards' );
			} else {
				push( @lines, _changes( $target, $after_facts ) );
			}
		} ## end if ( !$plan->{dry_run} && !defined( $target...))
		my $prefix = '';
		if ( defined( $target->{jail} ) ) {
			$prefix = 'jail ' . $target->{jail} . ': ';
		}
		foreach my $line (@lines) {
			$text .= $prefix . $line . "\n";
		}
	} ## end foreach my $target ( @{ $plan->{targets} } )
	if ( $text eq '' ) {
		$text = "nothing changed\n";
	}

	return $text;
} ## end sub report

# _target_item
#
# Makes a empty plan item for a target, for plan.
#
# Args...
#   - label :: '' for the host, else jail/NAME.
#   - jail :: The jail's name, or undef for the host.
#   - state :: Its state hash ref from the config.
#
# Returns the item as a list of keys and values, see plan.
#
# Example...
#   my %item = _target_item( 'jail/www', 'www', { nginx => 'present' } );
sub _target_item {
	my ( $label, $jail, $state ) = @_;

	return (
		label       => $label,
		jail        => $jail,
		state       => $state,
		given_state => $state,
		family      => undef,
		resolved    => {},
		error       => undef,
		skipped     => [],
		plans       => [],
		installed   => [],
		held        => [],
	);
} ## end sub _target_item

# _plan_target
#
# Works out the actions for the host or one jail, see the DESCRIPTION
# for which and in what order.
#
# Args...
#   - label, jail, state :: As for _target_item, the state as given, before
#     its names are resolved.
#   - versions, mapping :: The versions and mapping of the config for
#     it, either may be undef.
#   - interpreters :: The interpreters option given to plan, may be undef.
#   - facts :: Its facts, as from System::InvAndConf::Packages::Config facts, with
#     installed and held for it.
#   - family :: The family, from its facts, undef for a jail.
#   - os :: 'freebsd' or 'linux'.
#   - config :: The task's config, for its flags.
#   - dry_run :: 1 for a dry run, else 0.
#   - updates :: The updates option given to plan, may be undef.
#   - protect :: Array ref of the names only removed with force.
#
# Returns the plan item hash ref, see plan, with error set if
# installed packages could not be listed or a action could not be
# planned, in which case plans is empty, so nothing of it is done.
#
# Example...
#   my $item = _plan_target( label => '', state => { curl => 'latest' }, facts => $facts, os => 'linux',
#       config => {}, dry_run => 0, protect => [] );
sub _plan_target {
	my (%opts) = @_;

	my %item = _target_item( $opts{label}, $opts{jail}, $opts{state} );
	$item{family} = $opts{family};
	my $facts  = $opts{facts};
	my $config = $opts{config};
	if ( !defined( $facts->{installed} ) ) {
		$item{error} = 'installed packages could not be listed';
		return \%item;
	}
	$item{installed} = $facts->{installed};
	$item{held}      = $facts->{held} // [];
	my %target;
	if ( defined( $opts{jail} ) ) {
		$target{jail} = $opts{jail};
	}

	# Language modules and mapped names become the target's own, those
	# that can not be failing the task.
	my $needs_resolving = 0;
	if ( ref( $opts{mapping} ) eq 'HASH' && %{ $opts{mapping} } ) {
		$needs_resolving = 1;
	}
	foreach my $name ( keys( %{ $opts{state} } ) ) {
		$needs_resolving = 1 if defined( System::InvAndConf::Packages::Names::split_name($name) );
	}
	if ($needs_resolving) {
		my $release;
		if ( !defined( $opts{jail} ) ) {
			$release = $facts->{release};
		}
		my $resolved = System::InvAndConf::Packages::Names->resolve(
			state        => $opts{state},
			versions     => $opts{versions},
			mapping      => $opts{mapping},
			target       => \%target,
			os           => $opts{os},
			family       => $opts{family},
			installed    => $facts->{installed},
			interpreters => _given( $opts{interpreters}, $opts{label} ),
			release      => $release,
		);
		$item{state}    = $resolved->{state};
		$item{resolved} = $resolved->{names};
		foreach my $error ( @{ $resolved->{errors} } ) {
			my ( $name, $why ) = ( $error, 'could not be resolved' );
			if ( $error =~ /\A([^,]+), (.*)\z/s ) {
				( $name, $why ) = ( $1, $2 );
			}
			push( @{ $item{skipped} }, { name => $name, why => 'not resolved, ' . $why, fail => 1 } );
		}
	} ## end if ($needs_resolving)
	my $state = $item{state};

	# Every name the package manager takes for one installed, such as
	# name:arch for apt, or for emerge, a name without its category, to the
	# names it is installed as.
	my $installed = System::InvAndConf::Packages::Inventory::Installed->aliases( $facts->{installed}, $opts{family} );
	my %held;
	foreach my $held_name ( @{ $item{held} } ) {
		$held{$held_name} = 1;
	}
	my $updates = _updates( $opts{updates}, $opts{label}, $opts{jail} );
	my %pending;
	if ( defined($updates) ) {
		foreach my $update ( @{$updates} ) {
			$pending{ $update->{name} } = 1;
		}
	}

	my %names;
	foreach my $action (@ORDER) {
		$names{$action} = [];
	}
	foreach my $name ( sort( keys( %{$state} ) ) ) {
		my $wanted = $state->{$name};
		if ( $wanted eq 'absent' ) {
			next if !$installed->{$name};
			if ( !$config->{allow_remove} ) {
				push(
					@{ $item{skipped} },
					{ name => $name, why => 'not removed, the config does not allow removing', fail => 0 }
				);
				next;
			}
			if ( !$config->{force} && _protected( $name, $opts{protect} ) ) {
				push(
					@{ $item{skipped} },
					{ name => $name, why => 'not removed, it is needed, so needs force', fail => 1 }
				);
				next;
			}
			push( @{ $names{unhold} }, $name ) if $held{$name};
			push( @{ $names{remove} }, $name );
			next;
		} ## end if ( $wanted eq 'absent' )
		if ( !$installed->{$name} ) {
			push( @{ $names{install} }, $name );
		} elsif ( $wanted eq 'latest' ) {
			push( @{ $names{unhold} }, $name ) if $held{$name};
			# updates are listed by package name, which may not be the name
			# given, such as libc6 for libc6:i386
			my $is_pending = grep { $pending{$_} } ( $name, @{ $installed->{$name} } );
			if ( $config->{update_db} || !defined($updates) || $is_pending ) {
				push( @{ $names{upgrade} }, $name );
			}
		}
		if ( $wanted eq 'held' && !$held{$name} ) {
			push( @{ $names{hold} }, $name );
		}
	} ## end foreach my $name ( sort( keys( %{$state} ) ) )

	# Where installing after a refresh without upgrading is a partial
	# upgrade, as on Arch, a install after update_db's refresh is planned
	# as after one, so it is refused without allow_full, or done as a
	# upgrade with it.
	my $install_after_refresh = 0;
	if ( $config->{update_db} ) {
		my %backend_opts = ( os => $opts{os}, target => \%target );
		$backend_opts{family} = $opts{family} if defined( $opts{family} );
		my $backend = eval { System::InvAndConf::Packages::Config->backend(%backend_opts) };
		$install_after_refresh = 1 if defined($backend) && $backend->full_only( 'install', 1 );
	}

	# What each later action sees, as those before it would have left it.
	my %current_facts = %{$facts};
	$current_facts{installed} = [ @{ $facts->{installed} } ];
	$current_facts{held}      = [ @{ $item{held} } ];
	foreach my $action (@ORDER) {
		my $packages = $names{$action};
		if ( $action eq 'refresh' ) {
			next if !$config->{update_db};
		} else {
			next if !defined( $packages->[0] );
		}
		my $manage = eval {
			System::InvAndConf::Packages::Config->plan(
				action         => $action,
				packages       => $packages,
				os             => $opts{os},
				family         => $opts{family},
				target         => \%target,
				facts          => \%current_facts,
				dry_run        => $opts{dry_run},
				allow_full     => $config->{allow_full},
				include_phased => $config->{include_phased},
				refresh        => ( $action eq 'install' && $install_after_refresh ) ? 1 : 0,
			);
		};
		if ( !defined($manage) ) {
			my $error = $EVAL_ERROR;
			$error =~ s/\n+\z//;
			$item{error} = $action . ' could not be planned, ' . $error;
			# Nothing of it is done, rather than only the actions before.
			$item{plans} = [];
			last;
		}
		push( @{ $item{plans} }, { action => $action, plan => $manage } );
		my %acted;
		foreach my $acted_name ( @{ $manage->{packages} } ) {
			$acted{$acted_name} = 1;
		}
		if ( $action eq 'unhold' ) {
			$current_facts{held} = [ grep { !$acted{$_} } @{ $current_facts{held} } ];
		} elsif ( $action eq 'remove' ) {
			$current_facts{installed} = [ grep { !$acted{ $_->{name} } } @{ $current_facts{installed} } ];
		} elsif ( $action eq 'install' ) {
			foreach my $installed_name ( @{ $manage->{packages} } ) {
				push( @{ $current_facts{installed} }, { name => $installed_name } );
			}
		}
	} ## end foreach my $action (@ORDER)

	return \%item;
} ## end sub _plan_target

# _given
#
# Gives what a option of plan, a hash ref of labels to values, has for a
# target.
#
# Args...
#   - given :: The option, a hash ref, or undef.
#   - label :: '' for the host, else jail/NAME.
#
# Returns its value for the label, or undef if it has none.
#
# Example...
#   _given( { 'jail/www' => [] }, 'jail/www' );    # []
sub _given {
	my ( $given, $label ) = @_;

	return undef if ref($given) ne 'HASH';

	return $given->{$label};
}

# _updates
#
# Gives the pending updates of a target, from those given to plan if
# there, else as System::InvAndConf::Packages::Inventory::Updates finds them.
#
# Args...
#   - given :: The updates option of plan, a hash ref of labels to
#     updates, or undef.
#   - label :: '' for the host, else jail/NAME.
#   - jail :: The jail's name, or undef for the host.
#
# Returns the array ref of pending updates, or undef if not known.
#
# Example...
#   my $updates = _updates( undef, 'jail/www', 'www' );    # [ { name => 'nginx', ... } ]
sub _updates {
	my ( $given, $label, $jail ) = @_;

	if ( ref($given) eq 'HASH' && exists( $given->{$label} ) ) {
		return $given->{$label};
	}
	if ( defined($jail) ) {
		return eval {
			System::InvAndConf::Packages::Inventory::Updates->collect(
				os     => 'freebsd',
				target => { jail => $jail }
			);
		};
	}

	return eval { System::InvAndConf::Packages::Inventory::Updates->collect };
} ## end sub _updates

# _protected
#
# Says if a package is one only removed with force.
#
# Args...
#   - name :: The package name.
#   - protect :: Array ref of the names protected there.
#
# Returns 1 if protected, else 0. On the host, versioned perl and those
# matching the rest of @PROTECT_PATTERNS are too.
#
# Example...
#   _protected( 'perl5.40', [@PROTECT] );    # 1
sub _protected {
	my ( $name, $protect ) = @_;

	my $protects_perl = 0;
	foreach my $protected_name ( @{$protect} ) {
		return 1 if $protected_name eq $name;
		if ( $protected_name eq 'perl' ) {
			$protects_perl = 1;
		}
	}
	# The patterns only apply where perl is, the host.
	return 0 if !$protects_perl;
	foreach my $protect_pattern (@PROTECT_PATTERNS) {
		return 1 if $name =~ $protect_pattern;
	}

	return 0;
} ## end sub _protected

# _state_errors
#
# Checks a state hash of the config, for check_config.
#
# Args...
#   - state :: The state hash ref, may be undef for none.
#   - where :: Added to errors to say where, such as ' in jail www'.
#
# Returns a list of what is wrong, empty if fine. Names may have / as
# Gentoo atoms do, each family's own rule being checked when planning.
#
# Example...
#   _state_errors( { curl => 'newest' }, '' );    # ( 'state of curl "newest" is not valid' )
sub _state_errors {
	my ( $state, $where ) = @_;

	return ()                                      if !defined($state);
	return ( 'state' . $where . ' is not a hash' ) if ref($state) ne 'HASH';

	my @errors;
	foreach my $name ( sort( keys( %{$state} ) ) ) {
		my $split = System::InvAndConf::Packages::Names::split_name($name);
		if ( defined($split) && defined( $split->{error} ) ) {
			push( @errors, 'package name "' . $name . '"' . $where . ' is not valid, ' . $split->{error} );
			next;
		}
		if ( !System::InvAndConf::Packages::Config::valid_package_name( $name, 'gentoo' ) ) {
			push( @errors, 'package name "' . $name . '"' . $where . ' is not valid' );
			next;
		}
		my $wanted          = $state->{$name};
		my $wanted_is_valid = 0;
		if ( defined($wanted) && !ref($wanted) && $STATES{$wanted} ) {
			$wanted_is_valid = 1;
		}
		if ( !$wanted_is_valid ) {
			my $shown = $wanted;
			if ( !defined($shown) ) {
				$shown = 'null';
			}
			push( @errors, 'state of ' . $name . $where . ' "' . $shown . '" is not valid' );
		}
	} ## end foreach my $name ( sort( keys( %{$state} ) ) )

	return @errors;
} ## end sub _state_errors

# _extra_errors
#
# Checks the versions, mapping, and manual of the config or one of its
# jails, for check_config.
#
# Args...
#   - config :: The hash ref holding them.
#   - where :: Added to errors to say where, such as ' in jail www'.
#
# Returns a list of what is wrong, empty if fine.
#
# Example...
#   _extra_errors( { versions => { python => 'new' } }, '' );    # ( 'versions.python "new" is not like 3.12' )
sub _extra_errors {
	my ( $config, $where ) = @_;

	my @errors;
	my $versions = $config->{versions};
	if ( defined($versions) && ref($versions) ne 'HASH' ) {
		push( @errors, 'versions' . $where . ' is not a hash' );
	} elsif ( defined($versions) ) {
		foreach my $language ( sort( keys( %{$versions} ) ) ) {
			if ( !$VERSIONED{$language} ) {
				push( @errors, 'versions' . $where . ' has "' . $language . '", not python or php' );
				next;
			}
			my $given = $versions->{$language};
			my @given = ref($given) eq 'ARRAY' ? @{$given} : ($given);
			push( @errors, 'versions.' . $language . $where . ' is empty' ) if !@given;
			foreach my $version (@given) {
				next if defined($version) && !ref($version) && $version =~ /\A[0-9]+(?:\.[0-9]+)?\z/;
				push( @errors,
					'versions.' . $language . $where . ' "' . ( $version // 'null' ) . '" is not like 3.12' );
			}
		} ## end foreach my $language ( sort( keys( %{$versions}...)))
	} ## end elsif ( defined($versions) )

	my $mapping = $config->{mapping};
	if ( defined($mapping) && ref($mapping) ne 'HASH' ) {
		push( @errors, 'mapping' . $where . ' is not a hash' );
	} elsif ( defined($mapping) ) {
		foreach my $name ( sort( keys( %{$mapping} ) ) ) {
			if ( ref( $mapping->{$name} ) ne 'HASH' ) {
				push( @errors, 'mapping of ' . $name . $where . ' is not a hash of OS names to package names' );
				next;
			}
			foreach my $os ( sort( keys( %{ $mapping->{$name} } ) ) ) {
				my $native = $mapping->{$name}{$os};
				next if defined($native) && !ref($native) && $native eq '~';
				next if System::InvAndConf::Packages::Config::valid_package_name( $native, 'gentoo' );
				push( @errors,
						  'mapping of '
						. $name . ' for '
						. $os
						. $where . ' "'
						. ( $native // 'null' )
						. '" is not valid' );
			} ## end foreach my $os ( sort( keys( %{ $mapping->{$name...}})))
		} ## end foreach my $name ( sort( keys( %{$mapping} ) ) )
	} ## end elsif ( defined($mapping) )

	my $manual = $config->{manual};
	if ( defined($manual) && ( ref($manual) || !$MANUAL{$manual} ) ) {
		push( @errors, 'manual' . $where . ' is not ignore, unexpected, or all' );
	}

	return @errors;
} ## end sub _extra_errors

# _changes
#
# Works out what changed on a target, for report, from what was there
# before and after.
#
# Args...
#   - target :: The target's plan item, with installed, held, state, and
#     family, a name given matching the names it is installed as, such
#     as openssl for dev-libs/openssl on Gentoo, which the lines use.
#   - now :: Hash ref of installed and held after.
#
# Returns a list of lines, the removals first, then the rest, each sorted
# by name, such as 'installed curl 8.9.1',
# 'upgraded curl 8.9.0 to 8.9.1', 'removed telnetd', 'also removed
# libfoo', for one taken along by the package manager, 'held nginx', or
# 'unheld nginx'.
#
# Example...
#   my @lines = _changes( $target, { installed => \@installed, held => ['nginx'] } );
sub _changes {
	my ( $target, $now ) = @_;

	my %before = _versions_by_name( $target->{installed} );
	my %after  = _versions_by_name( $now->{installed} );
	my %held_before;
	foreach my $held_name ( @{ $target->{held} } ) {
		$held_before{$held_name} = 1;
	}
	my %held_after;
	if ( ref( $now->{held} ) eq 'ARRAY' ) {
		foreach my $held_name ( @{ $now->{held} } ) {
			$held_after{$held_name} = 1;
		}
	}
	# Each name given, and the names it is installed as before or after,
	# such as dev-libs/openssl for openssl on Gentoo, as holds may be
	# listed by either.
	my $aliases
		= System::InvAndConf::Packages::Inventory::Installed->aliases(
			[ @{ $target->{installed} // [] }, @{ $now->{installed} // [] } ],
			$target->{family} );
	my %given;
	foreach my $state_name ( keys( %{ $target->{state} } ) ) {
		foreach my $given_name ( $state_name, @{ $aliases->{$state_name} // [] } ) {
			$given{$given_name} = 1;
		}
	}

	my @lines;
	foreach my $name ( sort( keys(%before) ) ) {
		next if exists( $after{$name} );
		if ( $given{$name} ) {
			push( @lines, 'removed ' . $name );
		} else {
			push( @lines, 'also removed ' . $name );
		}
	}
	foreach my $name ( sort( keys(%given) ) ) {
		if ( exists( $after{$name} ) && !exists( $before{$name} ) ) {
			push( @lines, 'installed ' . $name . ' ' . $after{$name} );
		} elsif ( exists( $after{$name} ) && $after{$name} ne $before{$name} ) {
			push( @lines, 'upgraded ' . $name . ' ' . $before{$name} . ' to ' . $after{$name} );
		}
		if ( $held_after{$name} && !$held_before{$name} ) {
			push( @lines, 'held ' . $name );
		} elsif ( $held_before{$name} && !$held_after{$name} && exists( $after{$name} ) ) {
			push( @lines, 'unheld ' . $name );
		}
	} ## end foreach my $name ( sort( keys(%given) ) )

	return @lines;
} ## end sub _changes

# _versions_by_name
#
# Maps installed packages to their versions, for _changes.
#
# Args...
#   - installed :: Array ref of hash refs with name and version, or
#     undef for none.
#
# Returns a list of package names and versions, for a hash. A missing
# version is 'unknown'.
#
# Example...
#   my %versions = _versions_by_name( [ { name => 'curl', version => '8.9.1' } ] );
#   # ( curl => '8.9.1' )
sub _versions_by_name {
	my ($installed) = @_;

	my %versions;
	if ( ref($installed) ne 'ARRAY' ) {
		return %versions;
	}
	foreach my $package ( @{$installed} ) {
		my $version = $package->{version};
		if ( !defined($version) ) {
			$version = 'unknown';
		}
		$versions{ $package->{name} } = $version;
	}

	return %versions;
} ## end sub _versions_by_name

1;
