package System::InvAndConf::Packages::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';
use System::InvAndConf::Steps                          qw();
use System::InvAndConf::Target                         qw();
use System::InvAndConf::Packages::Target               qw();
use System::InvAndConf::Packages::Inventory::Installed qw();
use System::InvAndConf::Packages::Inventory::Holds     qw();
use System::InvAndConf::Packages::Names                qw();

=head1 NAME

System::InvAndConf::Packages::Config - installing, removing, and upgrading packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# What plan can do.
our %ACTIONS = (
	install => 1,
	remove  => 1,
	upgrade => 1,
	refresh => 1,
	hold    => 1,
	unhold  => 1,
);

# Actions whose steps are only changes, with no way to just show them, so
# a dry run lists them as not run.
our %NO_DRY_RUN = (
	refresh => 1,
	hold    => 1,
	unhold  => 1,
);

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Config;

    my $before = System::InvAndConf::Packages::Inventory::Installed->collect;
    my $plan   = System::InvAndConf::Packages::Config->plan( action => 'upgrade', packages => [ 'openssl', 'curl' ] );
    my $result = System::InvAndConf::Packages::Config->apply($plan);
    print System::InvAndConf::Packages::Config->changes( $before, System::InvAndConf::Packages::Inventory::Installed->collect, $plan );

    # inside a FreeBSD jail
    my $plan = System::InvAndConf::Packages::Config->plan( action => 'install', packages => ['nginx'], target => { jail => 'www' } );

=head1 DESCRIPTION

Changes packages with the package manager of the OS family, in two
steps, so what will be run can be looked at, logged, or run some other
way first:

- L</plan> :: Works out the commands, checking names, what is installed,
and what is held. Nothing is run.

- L</apply> :: Runs them.

It does an action, not a config, so is not a config unit, see
L<System::InvAndConf/Actions>.

The commands are run without a shell, so package names can never be
read as anything else, with stdin on C</dev/null>, C<LC_ALL=C>, and a
PATH including the sbin dirs. Doing anything but planning needs root.

The targets are the host and, on FreeBSD, a running C<jail>, via C<pkg
-j>, so the jail's own pkg config and ABI are used. A C<root> is not
managed.

=head2 Actions

- install :: Installs packages not installed. Those that are, are
skipped.

- remove :: Removes installed packages that are not held. Packages that
depend on them may be removed too, as the package manager decides.

- upgrade :: Upgrades installed packages that are not held, never
installing anything new, or with C<full>, everything. A full upgrade may
install or remove packages to finish, as the package manager decides,
but never moves to a new OS release.

- refresh :: Only refreshes the package database.

- hold :: Holds installed packages that are not held, so upgrades leave
them alone and removing them is refused.

- unhold :: Releases held packages.

Holding is done on FreeBSD, Debian, RHEL, and SUSE. Arch's
C<IgnorePkg> can be listed, but not changed, as that means editing
pacman.conf, and Alpine and Gentoo have none.

=head2 Dry Runs

With C<dry_run>, L</plan> gives steps that only show what would be
done, so L</apply> changes nothing. Refreshing, holding, and
unholding can not be shown without doing them, so those steps are put
in C<not_run> instead, and the rest go by the package database as it
is. Dry runs do not need root.

- FreeBSD :: C<-n>, which exits 1 when it would change something, so 0
and 1 both count as done.

- Debian :: C<apt-get -s>.

- RHEL :: C<--assumeno>, which exits 1 when it would change something,
so 0 and 1 both count as done.

- SUSE :: C<--dry-run>.

- Arch :: C<--print>, with an upgrade being C<pacman -Su>, as C<-y> would
refresh.

- Alpine :: C<--simulate>.

- Gentoo :: C<--pretend>.

=head2 Per Family

- FreeBSD :: C<pkg install>, C<pkg delete>, and C<pkg upgrade>, with
C<-y> and C<ASSUME_ALWAYS_YES=yes>, C<-U> unless refreshing so pkg does
not refresh on its own, C<pkg update> to refresh, and C<pkg lock> and
C<pkg unlock> to hold. Only packages, never the base system.

- Debian :: C<apt-get install>, C<apt-get remove>, C<apt-get install
--only-upgrade>, or C<apt-get dist-upgrade> for full, C<apt-get
update> to refresh, and C<apt-mark hold> and C<unhold>. Changed config
files keep the local version, apt
waits up to five minutes for the dpkg lock, and debconf, listchanges,
listbugs, and needrestart are kept from prompting. If dpkg was
interrupted it refuses, saying to run C<dpkg --configure -a>. With
C<include_phased>, C<APT::Get::Always-Include-Phased-Updates> is set for
installs and upgrades.

- RHEL :: C<dnf -y install>, C<remove>, and C<upgrade>, C<dnf
makecache> to refresh, and C<dnf versionlock add> and C<delete> to
hold, or yum without dnf. Holding needs dnf5, or the versionlock
plugin, python3-dnf-plugin-versionlock or yum-plugin-versionlock, and
is refused without it.

- SUSE :: C<zypper -n install>, C<remove>, and C<update>, or C<dup>
for a full upgrade of Tumbleweed or Slowroll, as rolling releases are
upgraded that way, C<zypper refresh> to refresh, with C<--no-refresh>
otherwise, and C<zypper addlock> and C<removelock> to hold.

- Arch :: C<pacman -S --needed>, C<pacman -R>, and C<pacman -Syu>, and
C<pacman --noprogressbar -Sy> to refresh. Arch does not
support upgrading only some packages, so that needs C<allow_full> and
does a full upgrade. Installing after a refresh without upgrading is a
partial upgrade, which Arch does not support either.

- Alpine :: C<apk add>, C<apk del>, and C<apk upgrade>, and C<apk
update> to refresh.

- Gentoo :: C<emerge>, C<emerge --depclean>, C<emerge --oneshot
--update>, or C<emerge --update --deep --newuse @world> for full, with
C<--ask=n>, and C<emaint sync -a> to refresh. Builds can take a while.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Packages::Config::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Packages::Config::backends::Linux>, which can not
manage any, with L<System::InvAndConf::Packages::Config::backends::Linux::Debian>,
L<System::InvAndConf::Packages::Config::backends::Linux::RHEL>,
L<System::InvAndConf::Packages::Config::backends::Linux::SUSE>,
L<System::InvAndConf::Packages::Config::backends::Linux::Arch>,
L<System::InvAndConf::Packages::Config::backends::Linux::Alpine>, and
L<System::InvAndConf::Packages::Config::backends::Linux::Gentoo>.

=head1 METHODS

=head2 facts

Finds what L</plan> needs about a target. Returns a hash ref of
C<family>, C<release>, the os-release hash ref, C<installed>, as from
L<System::InvAndConf::Packages::Inventory::Installed>, undef if they can not be listed,
C<held>, as from L<System::InvAndConf::Packages::Inventory::Holds>, empty if they can not be
listed, C<held_known>, 1 if they could be, C<root>, true if running as
root, and what the backend adds, such as C<dpkg_interrupted> on Debian.
Takes C<target> and the options of L<System::InvAndConf::Packages::Type/backend>.

    my $facts = System::InvAndConf::Packages::Config->facts( target => { jail => 'www' } );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $target  = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $os      = $opts{os} // $OSNAME;
	my $backend = $class->backend( %opts, target => $target );
	my $held    = System::InvAndConf::Packages::Inventory::Holds->collect( %opts, target => $target );

	my $family = 'freebsd';
	if ( $os ne 'freebsd' ) {
		$family = System::InvAndConf::Packages::Target::family( $target, $os );
	}
	my $held_known = 0;
	if ( defined($held) ) {
		$held_known = 1;
	}

	# 1 if running as root, as changes need it.
	my $root = 0;
	if ( $EUID == 0 ) {
		$root = 1;
	}

	my %facts = (
		family     => $family,
		release    => System::InvAndConf::Packages::Target::os_release($target) // {},
		installed  => System::InvAndConf::Packages::Inventory::Installed->collect( %opts, target => $target ),
		held       => $held // [],
		held_known => $held_known,
		root       => $root,
	);
	# the backend's own facts, which win
	my $backend_facts = $backend->facts( target => $target );
	foreach my $key ( keys( %{$backend_facts} ) ) {
		$facts{$key} = $backend_facts->{$key};
	}

	return \%facts;
} ## end sub facts

=head2 plan

Works out how to do an action. Nothing is run. Dies saying why if it can
not be done.

- action :: C<install>, C<remove>, C<upgrade>, C<refresh>, C<hold>, or
C<unhold>. Required.

- packages :: Array ref of package names. Needed unless upgrading
C<full> or refreshing.

- full :: For upgrade, upgrade everything, ignoring C<packages>.

- allow_full :: Where only a full upgrade is possible, Arch, do one
instead of refusing.

- refresh :: Refresh the package database first. Off by default,
leaving that to the system's own timers. Holding does not refresh.

- dry_run :: Only show what would be done, see L</Dry Runs>.

- include_phased :: Also take updates being phased in, which Ubuntu
holds back until a machine's turn comes. Only apt has them, so the
other families leave it be.

- target :: See L<System::InvAndConf::Packages::Target>. Default :: the host

- facts :: The hash ref from L</facts>, found if not given.

- the options of L</facts> :: Such as C<os> and C<family>, which also pick
the backend. Used to find the facts when C<facts> is not given.

- versions, mapping :: For names of language modules, such as
C<python:requests>, and those to map to each OS's own, see
L<System::InvAndConf::Packages::Names/resolve>. Those resolving to no
package, as a core perl module, are skipped.

Returns a hash ref of...

- action, target, full, dry_run :: As done. C<full> is 1 if everything
is upgraded.

- family :: The OS family, as in the facts, which L</changes> uses to
match the names given to those installed.

- packages :: Array ref of the names acted on, empty for full.

- skipped :: Array ref of hash refs of C<name> and C<why>, the names not
acted on, such as C<not installed>, C<held>, C<already held>, or C<not
held>.

- steps :: Array ref of hash refs, empty if there is nothing to do,
of...

=over 4

- name :: C<refresh> or the action.

- command :: Array ref of the command and its args.

- env :: Hash ref of environment variables to set.

- group :: C<packages>, so a failure stops the rest.

- ok_exits :: Array ref of the exit codes that count as done, if not
only 0.

- fail_pattern :: A regexp that fails a step that exited fine if its
output matches, see L<System::InvAndConf::Steps/apply>. Only on a dry
run, for the families whose dry run exits 1 on both a change and an
error, FreeBSD and RHEL.

=back

- not_run :: For a dry run, array ref of the refresh, hold, and unhold
steps it leaves out, the same as steps.

- resolved :: Only if names were resolved, the C<names> hash ref from
L<System::InvAndConf::Packages::Names/resolve>, each name given to what
it became.

    my $plan = System::InvAndConf::Packages::Config->plan( action => 'remove', packages => ['telnet'] );
    # { action => 'remove', family => 'debian', full => 0, dry_run => 0, packages => ['telnet'], skipped => [],
    #   not_run => [],
    #   steps => [ { name => 'remove', command => [ 'apt-get', 'remove', ... ], env => { ... } } ], target => {} }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my $action = $opts{action} // '';
	die( 'action "' . $action . "\" is not install, remove, upgrade, refresh, hold, or unhold\n" )
		if !$ACTIONS{$action};
	my $holding = 0;
	if ( $action eq 'hold' || $action eq 'unhold' ) {
		$holding = 1;
	}
	my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $os     = $opts{os} // $OSNAME;
	die("a root can not be managed, only the host or a jail\n") if defined( $target->{root} );
	if ( defined( $target->{jail} ) && $os ne 'freebsd' ) {
		die("jails are only managed on FreeBSD\n");
	}

	my $backend = $class->backend( %opts, target => $target );
	die("no supported package manager found\n") if !$backend->can_manage;
	my $facts   = $opts{facts} // $class->facts( %opts, target => $target );
	my $dry_run = 0;
	if ( $opts{dry_run} ) {
		$dry_run = 1;
	}
	if ( $holding && !$backend->can_hold ) {
		my $family = $facts->{family} // 'this family';
		die( 'holding packages is not supported for ' . $family . "\n" );
	}
	if ( !$facts->{root} && !$dry_run ) {
		die("package changes need to run as root\n");
	}
	$backend->check( $facts, $action );
	# facts given by the caller may not say, taken as known
	my $held_known = 1;
	if ( defined( $facts->{held_known} ) ) {
		$held_known = $facts->{held_known};
	}
	if ( $holding && !$held_known ) {
		die("held packages could not be listed\n");
	}

	my $full = 0;
	if ( $action eq 'upgrade' && $opts{full} ) {
		$full = 1;
	}
	my $refresh = 0;
	if ( !$holding && ( $opts{refresh} || $action eq 'refresh' ) ) {
		$refresh = 1;
	}
	my $packages = [];
	if ( ref( $opts{packages} ) eq 'ARRAY' ) {
		$packages = $opts{packages};
	}
	if ( $action ne 'refresh' && !$full && !defined( $packages->[0] ) ) {
		die( 'no packages given to ' . $action . "\n" );
	}
	# LANGUAGE:MODULE names and those mapped become the target's own,
	# those resolving to none being skipped.
	my $resolved;
	my @resolved_skips;
	if ( defined( $opts{mapping} )
		|| grep { defined( System::InvAndConf::Packages::Names::split_name($_) ) } @{$packages} )
	{
		$resolved = System::InvAndConf::Packages::Names->resolve(
			%opts,
			target    => $target,
			state     => { map { $_ => $action } @{$packages} },
			installed => $facts->{installed},
		);
		die( join( '; ', @{ $resolved->{errors} } ) . "\n" ) if defined( $resolved->{errors}[0] );
		foreach my $name ( @{$packages} ) {
			next if defined( $resolved->{names}{$name}[0] );
			push( @resolved_skips, { name => $name, why => 'resolves to no package here' } );
		}
		$packages = [ sort( keys( %{ $resolved->{state} } ) ) ];
	} ## end if ( defined( $opts{mapping} ) || grep { defined...})
	foreach my $name ( @{$packages} ) {
		die( 'package name "' . ( $name // '' ) . "\" is not valid\n" )
			if !valid_package_name( $name, $facts->{family} );
	}
	if ( $backend->full_only( $action, $refresh ) && !$full ) {
		die(      'Arch can not '
				. $action
				. ( $action eq 'install' ? ' after a refresh without upgrading' : ' only some packages' )
				. ', a full upgrade needs allow_full'
				. "\n" )
			if !$opts{allow_full};
		# an install so done keeps its packages, the backend upgrading with it
		$full = 1 if $action eq 'upgrade';
	} ## end if ( $backend->full_only( $action, $refresh...))

	my %plan = (
		action   => $action,
		family   => $facts->{family},
		target   => $target,
		full     => $full,
		dry_run  => $dry_run,
		packages => [],
		skipped  => [@resolved_skips],
		steps    => [],
		not_run  => [],
	);
	if ( defined($resolved) ) {
		$plan{resolved} = $resolved->{names};
	}
	# every name the package manager takes for one installed, such as
	# name:arch for apt, or for emerge, a name without its category
	my $installed
		= System::InvAndConf::Packages::Inventory::Installed->aliases( $facts->{installed}, $facts->{family} );
	my %held;
	foreach my $held_name ( @{ $facts->{held} // [] } ) {
		$held{$held_name} = 1;
	}
	if ( !$full && $action ne 'refresh' ) {
		foreach my $name ( @{$packages} ) {
			my $why;
			if ( !defined( $facts->{installed} ) ) {
				if ( defined( $target->{jail} ) ) {
					$why = 'jail not running or without pkg';
				} else {
					$why = 'installed packages could not be listed';
				}
			} elsif ( $action eq 'install' ) {
				$why = 'already installed' if $installed->{$name};
			} elsif ( $action eq 'unhold' ) {
				$why = 'not held' if !$held{$name};
			} elsif ( !$installed->{$name} ) {
				$why = 'not installed';
			} elsif ( $action eq 'hold' ) {
				$why = 'already held' if $held{$name};
			} elsif ( $held{$name} ) {
				$why = 'held';
			}
			if ( defined($why) ) {
				push( @{ $plan{skipped} }, { name => $name, why => $why } );
			} else {
				push( @{ $plan{packages} }, $name );
			}
		} ## end foreach my $name ( @{$packages} )
		return \%plan if !defined( $plan{packages}[0] );
	} ## end if ( !$full && $action ne 'refresh' )

	my $include_phased = 0;
	if ( $opts{include_phased} ) {
		$include_phased = 1;
	}
	my @steps = $backend->steps(
		action         => $action,
		packages       => $plan{packages},
		full           => $full,
		refresh        => $refresh,
		dry_run        => $dry_run,
		include_phased => $include_phased,
		facts          => $facts,
		target         => $target,
	);
	foreach my $step (@steps) {
		# the step's own env wins over the defaults
		my %step = %{$step};
		$step{env} = System::InvAndConf::Steps::command_env( $step->{env} );
		# a failure stops the rest, as each builds on the one before
		$step{group} = 'packages';
		my $bucket = 'steps';
		if ( $dry_run && $NO_DRY_RUN{ $step{name} } ) {
			$bucket = 'not_run';
		}
		push( @{ $plan{$bucket} }, \%step );
	} ## end foreach my $step (@steps)

	return \%plan;
} ## end sub plan

=head2 update_package_db

Refreshes the package database, planning and applying the C<refresh>
action in one go. Dies with the output if it fails.

- target :: See L<System::InvAndConf::Packages::Target>. Default :: the host

- timeout :: Seconds it may take. Default :: 3600

Also takes C<facts> and the options of L<System::InvAndConf::Packages::Type/backend>.
Returns the hash ref from L</apply>.

    System::InvAndConf::Packages::Config->update_package_db;
    System::InvAndConf::Packages::Config->update_package_db( target => { jail => 'www' } );

=cut

sub update_package_db {
	my ( $class, %opts ) = @_;

	my $timeout = delete( $opts{timeout} );
	my $plan    = $class->plan( %opts, action => 'refresh' );
	my $result  = $class->apply( $plan, timeout => $timeout );
	if ( !$result->{ok} ) {
		my $step = $result->{steps}[-1] // {};
		die(      'updating the package database failed, '
				. join( ' ', @{ $step->{command} // [] } )
				. ' exited '
				. ( $step->{exit}   // -1 ) . "\n"
				. ( $step->{output} // '' ) );
	}

	return $result;
} ## end sub update_package_db

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same, but with a C<timeout> of 3600
by default. The steps are all in the C<packages> group, so a failure
stops the rest. A command is done if it exits with one of its
C<ok_exits>.

    my $result = System::InvAndConf::Packages::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	# a timeout given as undef, as update_package_db passes on, is the default
	return System::InvAndConf::Steps::apply( $plan, %opts, timeout => $opts{timeout} // 3600 );
}

=head2 changes

Says what changed, comparing the installed packages before and after.
Returns the text, a line per package, or an empty string if there is
nothing to say.

- before, after :: Array refs of installed packages, as from
L<System::InvAndConf::Packages::Inventory::Installed>, may be undef.

- plan :: The plan from L</plan>. For a full upgrade, every package
that changed is listed, else those acted on, followed by those skipped.
A name acted on is said as the one or more installed it is, so
C<libssl3t64:amd64> as C<libssl3t64>, and for Gentoo, C<openssl> as
C<dev-libs/openssl>, see L<System::InvAndConf::Packages::Inventory::Installed/aliases>.

- held_after :: For hold and unhold, array ref of the names held after,
as from L<System::InvAndConf::Packages::Inventory::Holds>, to say if each took. Without it,
each is assumed to have taken effect.

    print System::InvAndConf::Packages::Config->changes( $before, $after, $plan );
    # upgraded openssl 3.0.13-1 -> 3.0.15-1
    # skipped curl, held

    print System::InvAndConf::Packages::Config->changes( $before, $after, $hold_plan, held_after => ['curl'] );
    # held curl

=cut

sub changes {
	my ( $class, $before, $after, $plan, %opts ) = @_;

	my $action = $plan->{action} // '';
	if ( $action eq 'hold' || $action eq 'unhold' ) {
		my %held;
		foreach my $held_name ( @{ $opts{held_after} // [] } ) {
			$held{$held_name} = 1;
		}
		my $text = '';
		foreach my $name ( @{ $plan->{packages} // [] } ) {
			my $status;
			if ( !defined( $opts{held_after} ) ) {
				if ( $action eq 'hold' ) {
					$status = 'held';
				} else {
					$status = 'unheld';
				}
			} elsif ( $action eq 'hold' ) {
				if ( $held{$name} ) {
					$status = 'held';
				} else {
					$status = 'not held';
				}
			} elsif ( $held{$name} ) {
				$status = 'still held';
			} else {
				$status = 'unheld';
			}
			$text .= $status . ' ' . $name . "\n";
		} ## end foreach my $name ( @{ $plan->{packages} // [] })
		foreach my $skipped ( @{ $plan->{skipped} // [] } ) {
			$text .= 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} . "\n";
		}
		return $text;
	} ## end if ( $action eq 'hold' || $action eq 'unhold')

	my %old = %{ System::InvAndConf::Packages::Inventory::Installed->versions($before) };
	my %new = %{ System::InvAndConf::Packages::Inventory::Installed->versions($after) };
	my %all;
	foreach my $name ( keys(%old), keys(%new) ) {
		$all{$name} = 1;
	}
	# A name given, such as libssl3t64:amd64 or for Gentoo openssl, said as
	# the one or more installed it is, listed before or after.
	my $names_of
		= System::InvAndConf::Packages::Inventory::Installed->aliases( [ @{ $before // [] }, @{ $after // [] } ],
			$plan->{family} );
	my @names;
	my %listed;
	foreach my $given ( @{ $plan->{packages} // [] } ) {
		foreach my $name ( exists( $all{$given} ) ? ($given) : @{ $names_of->{$given} // [$given] } ) {
			push( @names, $name ) if !$listed{$name}++;
		}
	}
	if ( $plan->{full} ) {
		# a full upgrade lists every package that changed
		@names = ();
		foreach my $name ( sort( keys(%all) ) ) {
			my $unchanged = 0;
			if ( exists( $old{$name} ) && exists( $new{$name} ) && $old{$name} eq $new{$name} ) {
				$unchanged = 1;
			}
			next if $unchanged;
			push( @names, $name );
		}
	} ## end if ( $plan->{full} )

	my $text = '';
	foreach my $name (@names) {
		if ( !exists( $new{$name} ) && !exists( $old{$name} ) ) {
			$text .= 'not installed ' . $name . "\n";
		} elsif ( !exists( $new{$name} ) ) {
			$text .= 'removed ' . $name . ' ' . ( $old{$name} // '' ) . "\n";
		} elsif ( !exists( $old{$name} ) ) {
			$text .= 'installed ' . $name . ' ' . $new{$name} . "\n";
		} elsif ( $old{$name} ne $new{$name} ) {
			$text .= 'upgraded ' . $name . ' ' . $old{$name} . ' -> ' . $new{$name} . "\n";
		} elsif ( $action eq 'remove' ) {
			$text .= 'not removed ' . $name . ' ' . $new{$name} . "\n";
		} else {
			$text .= 'unchanged ' . $name . ' ' . $new{$name} . ", already the newest\n";
		}
	} ## end foreach my $name (@names)
	foreach my $skipped ( @{ $plan->{skipped} // [] } ) {
		$text .= 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} . "\n";
	}

	return $text;
} ## end sub changes

=head1 FUNCTIONS

=head2 valid_package_name

Returns 1 if a package name is safe to hand to the package manager of a
family, otherwise 0. Letters, digits, and C<+ _ . @ : -> are allowed,
not starting or ending with C<->, as apt takes a trailing C<-> as
remove, and C</> only for Gentoo atoms such as C<dev-libs/openssl>. A
trailing C<+> is allowed, as in C<g++>. Versions are not, as they
differ in form between package managers.

    valid_package_name( 'libssl3:amd64', 'debian' );    # 1
    valid_package_name( '-y', 'debian' );               # 0

=cut

sub valid_package_name {
	my ( $name, $family ) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 200;
	return 0 if $name !~ /\A[A-Za-z0-9+_.\@:][A-Za-z0-9+_.\@:\/\-]*\z/;
	# apt removes a name given with a - after it
	return 0 if $name =~ /-\z/;
	# only Gentoo names have a category/ before them
	if ( $name =~ /\// ) {
		return 0 if !defined($family);
		return 0 if $family ne 'gentoo';
	}

	return 1;
} ## end sub valid_package_name

1;
