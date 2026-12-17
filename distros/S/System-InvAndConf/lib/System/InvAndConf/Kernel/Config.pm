package System::InvAndConf::Kernel::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Steps                      qw();
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Kernel::Inventory::Sysctl  qw();
use System::InvAndConf::Kernel::Inventory::Modules qw();

=head1 NAME

System::InvAndConf::Kernel::Config - setting sysctls and loading, unloading, and blacklisting kernel modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# What a module may be wanted as.
our %MODULE_STATES = (
	present     => 1,
	absent      => 1,
	blacklisted => 1,
);

# Sysctls that only go one way, or can cut a host off, so are only
# changed with force.
our %FORCE_SYSCTLS = (
	'kern.securelevel'             => 1,
	'kernel.modules_disabled'      => 1,
	'kernel.kexec_load_disabled'   => 1,
	'net.inet.ip.forwarding'       => 1,
	'net.inet6.ip6.forwarding'     => 1,
	'net.ipv4.ip_forward'          => 1,
	'net.ipv4.conf.all.forwarding' => 1,
	'net.ipv6.conf.all.forwarding' => 1,
);

=head1 SYNOPSIS

    use System::InvAndConf::Kernel::Config;

    my @errors = System::InvAndConf::Kernel::Config->check_config($config);
    # a Linux config, as blacklisting is Linux only
    my $plan   = System::InvAndConf::Kernel::Config->plan(
        config => {
            sysctl  => { set => { 'net.core.somaxconn' => 4096 }, absent => ['vm.swappiness'] },
            modules => { wireguard => 'present', usb_storage => 'blacklisted' },
            allow_remove => 1,
        },
    );
    my $result = System::InvAndConf::Kernel::Config->apply($plan);

=head1 DESCRIPTION

Sets sysctls and kernel modules up as a config says, both now and for
the next boot, in two steps, so what will be done can be looked at or
logged first:

- L</plan> :: Works out the steps from what is there now. Nothing is
changed.

- L</apply> :: Does them.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Files are written via
L<System::InvAndConf::Steps/apply_file_step>, to a temp file renamed
into place, an edit checked to still be what the plan was made from.
Anything but a dry-run plan needs root. Paths go through
L<System::InvAndConf::Util/root_path>, for tests.

Only the host is managed. Most sysctls are the same for its jails and
containers, and modules are the host's.

=head2 Config

A hash ref of...

- sysctl :: A hash ref of...

=over 4

- set :: Names to values, set now and kept for the next boot.

- absent :: Names no longer kept for the next boot. Their values now are
left alone, as there is no telling what they were before.

=back

- modules :: Names to...

=over 4

- present :: Loaded now if not, and at boot.

- absent :: Unloaded now, with C<allow_remove>, and no longer loaded at
boot from the file managed here.

- blacklisted :: Linux only. As absent, and blacklisted, so it is not
loaded for a device or on demand.

=back

- force :: Do what is otherwise refused, see L</Refused>.

- allow_remove :: Unload modules wanted absent or blacklisted.

Names left out are left alone, except that the Linux files are owned
whole, so a name dropped from the config is dropped from them too. A
config without C<sysctl> or C<modules> leaves their files alone.

=head2 Order

Module files, loading modules, the sysctl file, setting sysctls, so
those of a module just loaded can be set, then unloading modules.

=head2 Refused

These are skipped and fail the plan...

- A sysctl that does not exist, unless a module is being loaded that
may add it.

- A read only sysctl, or on FreeBSD a boot time tunable, which goes in
C</boot/loader.conf>.

- Changing a sysctl in C<%FORCE_SYSCTLS> without C<force>, such as
C<kern.securelevel>, which can only go up, C<kernel.modules_disabled>,
which can not be undone, or IP forwarding, which can cut off a router.

- Unloading or blacklisting a module in use without C<force>, one other
modules depend on, a device is bound to, or whose filesystem is mounted,
as that could take a disk or network away. Unloading one others depend
on fails even with it.

- Unloading or blacklisting a module built into the kernel, which can
not be done.

- Blacklisting on FreeBSD, which has none.

Unloading without C<allow_remove> is skipped without failing.

=head2 Per OS

- FreeBSD :: C<sysctl name=value>, C<kldload>, and C<kldunload>. Edits
C</etc/sysctl.conf> and the C<NAME_load> lines of C</boot/loader.conf>.

- Linux :: C<sysctl -w name=value>, C<modprobe>, and C<modprobe -r>.
Owns C</etc/sysctl.d/zz-NAME.conf>,
C</etc/modules-load.d/NAME.conf>, and
C</etc/modprobe.d/NAME.conf>, removing them when empty, NAME being
L<System::InvAndConf::Util/tool_name>.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Kernel::Config->check_config( { modules => { if_wg => 'loaded' } } );
    # ( 'state of module if_wg "loaded" is not absent, blacklisted, or present' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push( @errors, System::InvAndConf::Util::unknown_keys( $config, undef, qw(sysctl modules force allow_remove) ) );
	push( @errors, System::InvAndConf::Util::flag_errors( $config, qw(force allow_remove) ) );

	my $sysctl = $config->{sysctl} // {};
	if ( ref($sysctl) ne 'HASH' ) {
		push( @errors, 'sysctl is not a hash of set and absent' );
		$sysctl = {};
	}
	push( @errors, System::InvAndConf::Util::unknown_keys( $sysctl, 'sysctl', qw(set absent) ) );
	my $set = $sysctl->{set} // {};
	if ( ref($set) ne 'HASH' ) {
		push( @errors, 'sysctl set is not a hash of names to values' );
		$set = {};
	}
	foreach my $name ( sort( keys( %{$set} ) ) ) {
		if ( !System::InvAndConf::Kernel::Inventory::Sysctl::valid_name($name) ) {
			push( @errors, 'sysctl name "' . $name . '" is not valid' );
		} elsif ( !System::InvAndConf::Kernel::Inventory::Sysctl::valid_value( $set->{$name} ) ) {
			push( @errors, 'value of sysctl ' . $name . ' may not have newlines, #, ;, or control characters' );
		}
	}
	my $absent = $sysctl->{absent} // [];
	if ( ref($absent) ne 'ARRAY' ) {
		push( @errors, 'sysctl absent is not an array of names' );
		$absent = [];
	}
	foreach my $name ( @{$absent} ) {
		if ( !System::InvAndConf::Kernel::Inventory::Sysctl::valid_name($name) ) {
			push( @errors, 'sysctl name "' . ( $name // '' ) . '" is not valid' );
		} elsif ( exists( $set->{$name} ) ) {
			push( @errors, 'sysctl ' . $name . ' is both set and absent' );
		}
	}

	my $modules = $config->{modules} // {};
	if ( ref($modules) ne 'HASH' ) {
		push( @errors, 'modules is not a hash of names to states' );
		return @errors;
	}
	foreach my $name ( sort( keys( %{$modules} ) ) ) {
		if ( !System::InvAndConf::Kernel::Inventory::Modules::valid_name($name) ) {
			push( @errors, 'module name "' . $name . '" is not valid' );
			next;
		}
		my $wanted = $modules->{$name};
		if ( !defined($wanted) || ref($wanted) || !$MODULE_STATES{$wanted} ) {
			push( @errors,
					  'state of module '
					. $name . ' "'
					. ( $wanted // 'null' )
					. '" is not absent, blacklisted, or present' );
		}
	} ## end foreach my $name ( sort( keys( %{$modules} ) ) )

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs for a config. Returns a hash ref of C<os>,
C<root>, true if running as root, C<sysctl>, as from
L<System::InvAndConf::Kernel::Inventory::Sysctl/collect> for the names in the config, and
C<modules>, as from L<System::InvAndConf::Kernel::Inventory::Modules/collect>. Takes C<config>
and the options of L<System::InvAndConf::Type/backend>.

    my $facts = System::InvAndConf::Kernel::Config->facts( config => $config );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $config        = $opts{config}     // {};
	my $sysctl        = $config->{sysctl} // {};
	my $sysctl_set    = $sysctl->{set}    // {};
	my $sysctl_absent = $sysctl->{absent} // [];
	my @names         = keys( %{$sysctl_set} );
	push( @names, @{$sysctl_absent} );
	my $config_modules = $config->{modules} // {};
	my @module_names   = keys( %{$config_modules} );
	my $os             = $opts{os};

	if ( !defined($os) ) {
		$os = $OSNAME;
	}

	# 1 if running as root, as changes need it.
	my $root = 0;
	if ( $EUID == 0 ) {
		$root = 1;
	}

	return {
		os      => $os,
		root    => $root,
		sysctl  => System::InvAndConf::Kernel::Inventory::Sysctl->collect( %opts, names => \@names ),
		modules => System::InvAndConf::Kernel::Inventory::Modules->collect( %opts, names => \@module_names ),
	};
} ## end sub facts

=head2 plan

Works out how to set the host up as a config says. Nothing is changed.
Dies saying why if it can not be done at all, such as a config that is
not valid.

- config :: See L</Config>. Required.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

- the options of L</facts> :: Such as C<os> and C<family>, which also pick
the backend. Used to find the facts when C<facts> is not given.

Returns a hash ref of...

- dry_run :: As given.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<sysctl> or C<module>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<sysctl>, C<module>, or C<file>. Commands
are C<sysctl>, C<load>, or C<unload>, their C<item> the sysctl or
module. Files are C<write>, C<edit>, or C<delete> steps.

- not_run :: For a dry run, the steps.

    # on Linux, with dccp loaded and no sysctls kept yet
    my $plan = System::InvAndConf::Kernel::Config->plan(
        config => { sysctl => { set => { 'vm.swappiness' => 10 } }, modules => { dccp => 'absent' } } );
    # { dry_run => 0, not_run => [],
    #   skipped => [ { kind => 'module', name => 'dccp', why => 'still loaded, unloading is not allowed', fail => 0 } ],
    #   steps => [ { name => 'write', kind => 'file', path => '/etc/sysctl.d/zz-dangernoodle.conf',
    #                summary => 'write /etc/sysctl.d/zz-dangernoodle.conf',
    #                content => "# Managed by DangerNoodle, changes here are overwritten.\nvm.swappiness = 10\n" },
    #              { name => 'sysctl', kind => 'sysctl', item => 'vm.swappiness', summary => 'set vm.swappiness to 10',
    #                command => [ 'sysctl', '-w', 'vm.swappiness=10' ], env => { ... } } ] }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'kernel', %opts );
	my $config = $opts{config};
	# the os given wins, then the one the facts were found on, then this host
	my $os      = $opts{os} // $facts->{os} // $OSNAME;
	my $backend = $class->backend( %opts, os => $os );

	my %state = ( plan => $plan, os => $os, backend => $backend, facts => $facts, config => $config, steps => {} );
	# A part left out of the config leaves its files alone.
	$state{loading} = 0;
	_plan_modules( \%state, $config->{modules} ) if defined( $config->{modules} );
	_plan_sysctls( \%state, $config->{sysctl} )  if defined( $config->{sysctl} );

	foreach my $group (qw(module_files load sysctl_file sysctl unload)) {
		System::InvAndConf::Steps::add_steps( $plan, @{ $state{steps}{$group} // [] } );
	}

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. Each sysctl and module is its
own, so a failure does not stop the rest.

    my $result = System::InvAndConf::Kernel::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

# _plan_modules
#
# Plans loading, unloading, and blacklisting modules, and the files
# loading them at boot and blacklisting them, for plan.
#
# Args...
#   - state :: The planning state hash ref, as plan makes it, of plan,
#     os, backend, facts, config, and steps, a hash ref of step groups to
#     array refs of steps.
#   - modules :: The config's modules hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped, and sets
# state's loading, 1 if any module is being loaded.
#
# Example...
#   _plan_modules( \%state, { if_wg => 'present' } );
sub _plan_modules {
	my ( $state, $modules ) = @_;

	my $facts   = $state->{facts}{modules};
	my $os      = $state->{os};
	my $backend = $state->{backend};

	# The facts keyed by module id, so names that differ only by - and _
	# on Linux match.
	my %loaded;
	foreach my $name ( keys( %{ $facts->{loaded} // {} } ) ) {
		$loaded{ _module_id( $os, $name ) } = $facts->{loaded}{$name};
	}
	my %builtin;
	foreach my $name ( keys( %{ $facts->{builtin} // {} } ) ) {
		$builtin{ _module_id( $os, $name ) } = 1;
	}
	my %in_use;
	foreach my $name ( keys( %{ $facts->{in_use} // {} } ) ) {
		$in_use{ _module_id( $os, $name ) } = $facts->{in_use}{$name};
	}
	my %persisted;
	foreach my $name ( keys( %{ $facts->{persisted} // {} } ) ) {
		$persisted{ _module_id( $os, $name ) } = $name;
	}
	my %listed;
	foreach my $name ( keys( %{ $facts->{blacklisted} // {} } ) ) {
		$listed{ _module_id( $os, $name ) } = $name;
	}

	# What the files should hold for the names in the config. Those
	# skipped keep what they have.
	my %load_at_boot;
	my %blacklist;
	my @remove_at_boot;
	my @loads;
	my @unloads;
	# Keeps a skipped module's current load at boot and blacklist lines.
	my $keep_current_file_lines = sub {
		my ($id) = @_;
		$load_at_boot{$id} = $persisted{$id} if defined( $persisted{$id} );
		$blacklist{$id}    = $listed{$id}    if defined( $listed{$id} );
	};
	foreach my $name ( sort( keys( %{$modules} ) ) ) {
		my $wanted = $modules->{$name};
		my $id     = _module_id( $os, $name );
		if ( $wanted eq 'present' ) {
			next if $builtin{$id};
			$load_at_boot{$id} = $name;
			push( @loads, $name ) if !$loaded{$id};
			next;
		}
		if ( $wanted eq 'blacklisted' && $os ne 'linux' ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'module', $name, 'blacklisting is only on Linux', 1 );
			$keep_current_file_lines->($id);
			next;
		}
		if ( $builtin{$id} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'module', $name,
				'built into the kernel, so it can not be unloaded or blacklisted', 1 );
			$keep_current_file_lines->($id);
			next;
		}
		if ( $loaded{$id} && $in_use{$id} && !$state->{config}{force} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'module', $name,
				'in use, ' . $in_use{$id} . ', so it needs force', 1 );
			$keep_current_file_lines->($id);
			next;
		}
		push( @remove_at_boot, $name );
		if ( $wanted eq 'blacklisted' ) {
			$blacklist{$id} = $name;
		}
		next if !$loaded{$id};
		if ( !$state->{config}{allow_remove} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'module', $name, 'still loaded, unloading is not allowed',
				0 );
			next;
		}
		push( @unloads, $name );
	} ## end foreach my $name ( sort( keys( %{$modules} ) ) )

	push(
		@{ $state->{steps}{module_files} },
		$backend->module_files(
			facts     => $facts,
			load      => [ sort( values(%load_at_boot) ) ],
			remove    => \@remove_at_boot,
			blacklist => [ sort( values(%blacklist) ) ],
		)
	);
	foreach my $name (@loads) {
		push(
			@{ $state->{steps}{load} },
			{
				name    => 'load',
				kind    => 'module',
				item    => $name,
				summary => 'load module ' . $name,
				command => $backend->load($name)
			}
		);
	} ## end foreach my $name (@loads)
	foreach my $name (@unloads) {
		push(
			@{ $state->{steps}{unload} },
			{
				name    => 'unload',
				kind    => 'module',
				item    => $name,
				summary => 'unload module ' . $name,
				command => $backend->unload($name)
			}
		);
	} ## end foreach my $name (@unloads)
	$state->{loading} = 0;
	if ( defined( $loads[0] ) ) {
		$state->{loading} = 1;
	}

	return;
} ## end sub _plan_modules

# _module_id
#
# Returns the name a module is matched by. Linux treats - and _ in module
# names the same, so there it is the name with - turned into _. Elsewhere
# it is the name as is.
#
# Args...
#   - os :: The OS name, such as 'linux' or 'freebsd'.
#   - name :: The module name.
#
# Returns...
#   The module id string.
#
# Example...
#   _module_id( 'linux', 'nf-conntrack' );    # 'nf_conntrack'
#   _module_id( 'freebsd', 'if_wg' );         # 'if_wg'
sub _module_id {
	my ( $os, $name ) = @_;

	if ( $os eq 'linux' ) {
		return System::InvAndConf::Kernel::Inventory::Modules::linux_name($name);
	}

	return $name;
}

# _plan_sysctls
#
# Plans setting sysctls and the file keeping them for the next boot, for
# plan, after _plan_modules.
#
# Args...
#   - state :: The planning state hash ref.
#   - sysctl :: The config's sysctl hash ref.
#
# Returns nothing. Adds to the steps and the plan's skipped.
#
# Example...
#   _plan_sysctls( \%state, { set => { 'vm.swappiness' => 10 } } );
sub _plan_sysctls {
	my ( $state, $sysctl ) = @_;

	my $facts            = $state->{facts}{sysctl};
	my $set              = $sysctl->{set}      // {};
	my $current_values   = $facts->{values}    // {};
	my $persisted_values = $facts->{persisted} // {};
	my $tunable          = $facts->{tunable}   // {};
	my $writable         = $facts->{writable}  // {};
	my %keep;

	foreach my $name ( sort( keys( %{$set} ) ) ) {
		# stringified, as the config may hold it as a number
		my $wanted_value = "$set->{$name}";
		my $want         = System::InvAndConf::Kernel::Inventory::Sysctl::normalize_value($wanted_value);
		my $current      = $current_values->{$name};
		my $persisted    = $persisted_values->{$name};
		my $now_differs  = 0;
		if ( !defined($current) || $current ne $want ) {
			$now_differs = 1;
		}
		my $boot_differs = 0;
		if ( !defined($persisted)
			|| System::InvAndConf::Kernel::Inventory::Sysctl::normalize_value($persisted) ne $want )
		{
			$boot_differs = 1;
		}
		my $why;
		if ( !defined($current) && !$state->{loading} ) {
			$why = 'no such sysctl, is its module loaded?';
		} elsif ( $tunable->{$name} && !$writable->{$name} ) {
			$why = 'a boot time tunable, which goes in /boot/loader.conf';
		} elsif ( defined($current) && !$writable->{$name} ) {
			$why = 'read only';
		} elsif ( $FORCE_SYSCTLS{$name} && ( $now_differs || $boot_differs ) && !$state->{config}{force} ) {
			$why = 'changing it needs force';
		}
		if ( defined($why) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'sysctl', $name, $why, 1 );
			# Left as it is in the file.
			$keep{$name} = $persisted if defined($persisted);
			next;
		}
		$keep{$name} = $want;
		next if !$now_differs;
		push(
			@{ $state->{steps}{sysctl} },
			{
				name    => 'sysctl',
				kind    => 'sysctl',
				item    => $name,
				summary => 'set ' . $name . ' to ' . $want,
				command => $state->{backend}->sysctl( $name, $want )
			}
		);
	} ## end foreach my $name ( sort( keys( %{$set} ) ) )

	push(
		@{ $state->{steps}{sysctl_file} },
		$state->{backend}->sysctl_file( facts => $facts, set => \%keep, absent => $sysctl->{absent} // [] )
	);

	return;
} ## end sub _plan_sysctls

1;
