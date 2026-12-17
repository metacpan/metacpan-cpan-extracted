package System::InvAndConf::Storage::Config::Mounts;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Storage::Fstab             qw();
use System::InvAndConf::Storage::Inventory::Mounts qw();
use System::InvAndConf::Steps                      qw();

=head1 NAME

System::InvAndConf::Storage::Config::Mounts - setting mounts, swap, and FreeBSD jail mounts up in fstab and mounting them

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# What a mount or swap may be wanted as.
our %MOUNT_STATES = (
	mounted   => 1,
	unmounted => 1,
	absent    => 1,
);
our %SWAP_STATES = (
	present => 1,
	absent  => 1,
);

# The keys a mount and a swap entry may have.
our %MOUNT_KEYS = (
	state   => 1,
	device  => 1,
	fstype  => 1,
	options => 1,
	dump    => 1,
	pass    => 1,
);
our %SWAP_KEYS = (
	state   => 1,
	options => 1,
);

# Mount points never unmounted without force, nor those holding them.
our @PROTECT = qw(/ /bin /boot /dev /etc /home /lib /lib64 /proc /root /run /sbin /sys /tmp /usr /usr/local /var);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Config::Mounts;

    my @errors = System::InvAndConf::Storage::Config::Mounts->check_config($config);
    my $plan   = System::InvAndConf::Storage::Config::Mounts->plan(
        config => {
            mounts => { '/srv/nfs' => { device => 'nas:/export/srv', fstype => 'nfs', options => 'ro,soft' } },
            swap   => { '/dev/ada0p3.eli' => {} },
            jails  => { www => { mounts => { '/srv/data' => { device => '/data/www', fstype => 'nullfs' } } } },
            allow_remove => 1,
        },
    );
    my $result = System::InvAndConf::Storage::Config::Mounts->apply($plan);

=head1 DESCRIPTION

Sets mounts and swap up as a config says, in fstab and now, in two
steps, so what will be done can be looked at first:

- L</plan> :: Works out the steps from what is there now. Nothing is
changed.

- L</apply> :: Does them.

Only the mounts and swap the config names are touched. The other lines
of an fstab, comments included, are left as they are, and other mounts
are never unmounted. Doing anything but planning needs root.

=head2 Config

A hash ref of...

- mounts :: Mount points to hash refs of...

=over 4

- state :: C<mounted>, in fstab and mounted, C<unmounted>, in fstab
with C<noauto> and not mounted, or C<absent>, removed from fstab and
unmounted, with C<allow_remove>. Default :: mounted

- device :: What is mounted, such as C<nas:/export/srv>, C<UUID=...>,
C</dev/ada1p1>, or C<tmpfs>. Required unless absent.

- fstype :: Such as C<nfs>, C<ext4>, C<tmpfs>, or C<nullfs>. Required
unless absent.

- options :: Comma separated. Default :: defaults on Linux, rw on
FreeBSD

- dump, pass :: The fifth and sixth fields. Default :: 0

=back

- swap :: The host's swap devices to hash refs of...

=over 4

- state :: C<present>, in fstab and swapped on, or C<absent>, with
C<allow_remove>. Default :: present

- options :: Default :: sw

=back

- jails :: FreeBSD only. Jail names to hash refs of C<mounts>, as above,
with the mount points as seen inside the jail. They go in the fstab its
C<mount.fstab> names, mounted by the host under the jail's path, so the
jail must be running and have one. A mount point reached through a
symlink inside the jail is refused, as the host would follow it. This
is checked when planning, so a symlink made in the jail after that is
not caught.

- force :: Do what is otherwise refused, see L</Refused>.

- allow_remove :: Remove what is wanted absent.

Mounts and swap not given are left alone.

=head2 Order

The fstab is written, then on Linux with systemd, C<systemctl
daemon-reload>, so the units it makes match. Then mounts are unmounted
and swap turned off, then mount points made, then mounts mounted or
remounted and swap turned on.

A mount whose fstab line changed while mounted is remounted, so new
options take. Its device changing needs it unmounted and mounted again,
which is only done with C<force>. A changed type is remounted.

=head2 Refused

These are skipped and fail the plan...

- A mount point a systemd C<.mount> unit already owns, or swap a C<.swap>
unit does.

- A device that does not exist, such as a C<UUID=> not found, for a
mount or swap wanted on, unless C<force>. Remote and pseudo filesystems
are not checked.

- Unmounting a mount point in C<@PROTECT>, or one holding one of them or
the paths given as C<protect>, unless C<force>.

- Turning off the last swap, unless C<force>.

- Changing the device of a mounted mount, unless C<force>, and even with
it for a protected mount point, as that would unmount it. A changed type
is remounted, not refused.

- A jail not running, or without C<mount.fstab>.

- A jail mount point reached through a symlink inside the jail.

Removing without C<allow_remove> is skipped without failing. A busy
mount can not be unmounted, so that step fails.

=head2 Per OS

- FreeBSD :: C<mount -F FSTAB PATH>, C<mount -u -F FSTAB PATH> to
remount, C<umount>, C<swapon>, and C<swapoff>.

- Linux :: C<mount PATH>, C<mount -o remount PATH>, C<umount>,
C<swapon>, C<swapoff>, and C<systemctl daemon-reload>.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Config::Mounts::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Config::Mounts::backends::Linux>

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Storage::Config::Mounts->check_config( { mounts => { '/srv' => { state => 'up' } } } );

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push( @errors, System::InvAndConf::Util::unknown_keys( $config, undef, qw(mounts swap jails force allow_remove) ) );
	push( @errors, System::InvAndConf::Util::flag_errors( $config, qw(force allow_remove) ) );
	push( @errors, _mount_errors( $config->{mounts}, '' ) );

	my $swap = $config->{swap} // {};
	if ( ref($swap) ne 'HASH' ) {
		push( @errors, 'swap is not a hash of devices to hashes' );
	} else {
		foreach my $device ( sort( keys( %{$swap} ) ) ) {
			my $entry = $swap->{$device};
			if ( !System::InvAndConf::Storage::Fstab::valid_device($device) || $device !~ m{\A(?:/|[A-Z]+=)} ) {
				push( @errors, 'swap device "' . $device . '" is not valid' );
				next;
			}
			if ( ref($entry) ne 'HASH' ) {
				push( @errors, 'swap ' . $device . ' is not a hash' );
				next;
			}
			push( @errors,
				System::InvAndConf::Util::unknown_keys( $entry, 'swap ' . $device, sort( keys(%SWAP_KEYS) ) ) );
			my $state = $entry->{state} // 'present';
			if ( ref($state) || !$SWAP_STATES{$state} ) {
				push( @errors, 'state of swap ' . $device . ' "' . $state . '" is not absent or present' );
			}
			if ( defined( $entry->{options} )
				&& !System::InvAndConf::Storage::Fstab::valid_options( $entry->{options} ) )
			{
				push( @errors, 'options of swap ' . $device . ' are not valid' );
			}
		} ## end foreach my $device ( sort( keys( %{$swap} ) ) )
	} ## end else [ if ( ref($swap) ne 'HASH' ) ]

	my $jails = $config->{jails} // {};
	if ( ref($jails) ne 'HASH' ) {
		push( @errors, 'jails is not a hash' );
		return @errors;
	}
	foreach my $jail ( sort( keys( %{$jails} ) ) ) {
		if ( !System::InvAndConf::Util::valid_jail_name($jail) ) {
			push( @errors, 'jail name "' . $jail . '" is not valid' );
			next;
		}
		if ( ref( $jails->{$jail} ) ne 'HASH' ) {
			push( @errors, 'jail ' . $jail . ' is not a hash with mounts' );
			next;
		}
		push( @errors, System::InvAndConf::Util::unknown_keys( $jails->{$jail}, 'jail ' . $jail, 'mounts' ) );
		push( @errors, _mount_errors( $jails->{$jail}{mounts}, ' in jail ' . $jail ) );
	} ## end foreach my $jail ( sort( keys( %{$jails} ) ) )

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of C<os>, C<root>, true if
running as root, C<host>, from L<System::InvAndConf::Storage::Inventory::Mounts/collect>, and
C<jails>, jail names in the config to the same for each. Takes
C<config> and C<os>, as C<$OSNAME>, defaulting to this system's.

    my $facts = System::InvAndConf::Storage::Config::Mounts->facts( config => $config );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $config = $opts{config} // {};
	my %jails;
	foreach my $jail ( sort( keys( %{ $config->{jails} // {} } ) ) ) {
		$jails{$jail} = System::InvAndConf::Storage::Inventory::Mounts->collect( %opts, target => { jail => $jail } );
	}

	# 1 if running as root, as changes need it.
	my $root = 0;
	if ( $EUID == 0 ) {
		$root = 1;
	}

	return {
		os    => $opts{os} // $OSNAME,
		root  => $root,
		host  => System::InvAndConf::Storage::Inventory::Mounts->collect( %opts, target => {} ),
		jails => \%jails,
	};
} ## end sub facts

=head2 plan

Works out how to set mounts and swap up as a config says. Nothing is
changed. Dies saying why if it can not be done at all, such as a config
that is not valid.

- config :: See L</Config>. Required.

- protect :: Array ref of more paths whose mounts, and those holding
them, are not unmounted without force, such as the agent's own dir.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

- the options of L</facts> :: Such as C<os>, which also picks the
backend. Used to find the facts when C<facts> is not given.

Returns a hash ref of...

- dry_run :: As given.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<mount>, C<swap>, or C<jail>. For a jail's mount, C<name>
is C<jail/NAME|PATH>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<name> is C<write>, C<edit>, C<mkdir>, C<reload>, C<mount>,
C<remount>, C<umount>, C<swapon>, or C<swapoff>.

- not_run :: For a dry run, the steps.

    my $plan = System::InvAndConf::Storage::Config::Mounts->plan( config => { mounts => { '/scratch' => { device => 'tmpfs', fstype => 'tmpfs' } } } );

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'mount', %opts );
	my $config = $opts{config};
	# the os given wins, then the one the facts were found on, then this host
	my $os           = $opts{os} // $facts->{os} // $OSNAME;
	my $backend      = $class->backend( %opts, os => $os );
	my $config_jails = $config->{jails} // {};
	if ( %{$config_jails} && $os ne 'freebsd' ) {
		die("jails are only managed on FreeBSD\n");
	}

	my %state = (
		plan    => $plan,
		backend => $backend,
		config  => $config,
		groups  => {},
		protect => [ @PROTECT, @{ $opts{protect} // [] } ],
	);

	_plan_target( \%state, '', $facts->{host}, $config->{mounts} // {}, $config->{swap} // {} );
	foreach my $jail ( sort( keys( %{ $config->{jails} // {} } ) ) ) {
		my $collected = $facts->{jails}{$jail} // { error => 'jail ' . $jail . ' was not looked at' };
		if ( defined( $collected->{error} ) ) {
			System::InvAndConf::Steps::skip( $plan, 'jail', $jail, $collected->{error}, 1 );
			next;
		}
		_plan_target( \%state, 'jail/' . $jail, $collected, $config->{jails}{$jail}{mounts} // {}, {} );
	}

	foreach my $group (qw(fstab reload unmount mkdir mount)) {
		# a mount or swap is its own, a failure stopping only its later steps
		$_->{group} //= $_->{item} foreach @{ $state{groups}{$group} // [] };
		System::InvAndConf::Steps::add_steps( $plan, @{ $state{groups}{$group} // [] } );
	}

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. Each mount and swap is a group,
so a failure stops only the rest of its own, and a mount needs the fstab
it is in.

    my $result = System::InvAndConf::Storage::Config::Mounts->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 protected

Returns 1 if unmounting a path would take away a protected one, it
being one or holding one, else 0. Takes the path and an array ref of
protected paths. C</> holds everything, so is always protected.

    protected( '/var/db', [ '/var/db/dangernoodle_agent' ] );    # 1

=cut

sub protected {
	my ( $path, $protect ) = @_;

	return 1 if $path eq '/';
	foreach my $protected_path ( @{$protect} ) {
		return 1 if $protected_path eq $path;
		# a protected path under it
		return 1 if index( $protected_path, $path . '/' ) == 0;
	}

	return 0;
} ## end sub protected

# _mount_errors
#
# Checks a mounts hash of a config, for check_config.
#
# Args...
#   - mounts :: Hash ref of mount points to hashes, may be undef for none.
#   - where :: What to add to errors to say where it is, such as
#     ' in jail www', or '' for the host.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _mount_errors( { '/srv' => { state => 'mounted' } }, '' );
#   # ( 'mount /srv needs a device', 'mount /srv needs a fstype' )
sub _mount_errors {
	my ( $mounts, $where ) = @_;

	return ()                                                                 if !defined($mounts);
	return ( 'mounts' . $where . ' is not a hash of mount points to hashes' ) if ref($mounts) ne 'HASH';

	my @errors;
	foreach my $path ( sort( keys( %{$mounts} ) ) ) {
		my $entry = $mounts->{$path};
		my $name  = 'mount ' . $path . $where;
		if ( !System::InvAndConf::Storage::Fstab::valid_mountpoint($path) ) {
			push( @errors, 'mount point "' . $path . '"' . $where . ' is not valid' );
			next;
		}
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $name . ' is not a hash' );
			next;
		}
		push( @errors, System::InvAndConf::Util::unknown_keys( $entry, $name, sort( keys(%MOUNT_KEYS) ) ) );
		my $state = $entry->{state} // 'mounted';
		if ( ref($state) || !$MOUNT_STATES{$state} ) {
			push( @errors, 'state of ' . $name . ' "' . $state . '" is not absent, mounted, or unmounted' );
			next;
		}
		next if $state eq 'absent';
		if ( !System::InvAndConf::Storage::Fstab::valid_device( $entry->{device} ) ) {
			push( @errors, $name . ' needs a device' );
		}
		if ( !System::InvAndConf::Storage::Fstab::valid_fstype( $entry->{fstype} ) ) {
			push( @errors, $name . ' needs a fstype' );
		} elsif ( $entry->{fstype} eq 'swap' ) {
			push( @errors, $name . ' is swap, which goes under swap' );
		}
		if ( defined( $entry->{options} ) && !System::InvAndConf::Storage::Fstab::valid_options( $entry->{options} ) ) {
			push( @errors, 'options of ' . $name . ' are not valid' );
		}
		foreach my $field (qw(dump pass)) {
			next if !defined( $entry->{$field} );
			if ( ref( $entry->{$field} ) || $entry->{$field} !~ /\A[0-9]\z/ ) {
				push( @errors, $field . ' of ' . $name . ' must be 0 to 9' );
			}
		}
	} ## end foreach my $path ( sort( keys( %{$mounts} ) ) )

	return @errors;
} ## end sub _mount_errors

# _plan_target
#
# Plans the mounts and swap of the host or a jail, for plan.
#
# Args...
#   - state :: The planning state hash ref, of plan, backend, config,
#     protect, and groups, a hash ref of step groups to array refs of
#     steps.
#   - label :: '' for the host, else jail/NAME.
#   - collected :: What System::InvAndConf::Storage::Inventory::Mounts->collect found for it.
#   - mounts :: The config's mounts for it.
#   - swap :: The config's swap for it, only the host's.
#
# Returns nothing. Adds to the step groups and the plan's skipped.
#
# Example...
#   _plan_target( \%state, '', $facts->{host}, $config->{mounts}, $config->{swap} );
sub _plan_target {
	my ( $state, $label, $collected, $mounts, $swap ) = @_;

	my $backend = $state->{backend};
	my $config  = $state->{config};
	my $skipped = $state->{plan}{skipped};
	my $root    = $collected->{root} // '';
	my $fstab   = $collected->{fstab_path};
	my $prefix  = '';
	if ( $label ne '' ) {
		$prefix = $label . '|';
	}
	my $fstab_item = 'fstab:' . $fstab;

	my %existing;
	foreach my $fstab_entry ( @{ $collected->{entries} } ) {
		$existing{ System::InvAndConf::Storage::Fstab::key($fstab_entry) } = $fstab_entry;
	}
	# What is mounted, by where, the last mount on a path being the one seen.
	my %mounted;
	foreach my $mount ( @{ $collected->{mounted} // [] } ) {
		$mounted{ $mount->{mountpoint} } = $mount;
	}
	my %swapped;
	foreach my $swap_device ( @{ $collected->{swap} // [] } ) {
		$swapped{$swap_device} = 1;
	}
	# The kernel lists the node, such as /dev/dm-1, so a UUID= or /dev/mapper
	# name is matched by what it resolves to. Gives the swap it is on as, or
	# undef.
	my $swapped_as = sub {
		my ($device) = @_;
		return $device if $swapped{$device};
		foreach my $swap_device ( sort( keys(%swapped) ) ) {
			return $swap_device if _same_device( $backend, $swap_device, $device );
		}
		return undef;
	};
	my %set;
	my @absent;
	my $skip = sub {
		my ( $kind, $name, $why, $fail ) = @_;
		push( @{$skipped}, { kind => $kind, name => $prefix . $name, why => $why, fail => $fail } );
	};
	my $add = sub {
		my ( $group, $step ) = @_;
		push( @{ $state->{groups}{$group} }, $step );
	};

	# Not knowing what is mounted or swapped on, every check against what is
	# live would pass without meaning anything, so all of it is refused.
	if ( !defined( $collected->{mounted} ) ) {
		$skip->( 'mount', $_, 'the mount table could not be read', 1 ) foreach sort( keys( %{$mounts} ) );
		$mounts = {};
	}
	if ( !defined( $collected->{swap} ) ) {
		$skip->( 'swap', $_, 'what is swapped on could not be read', 1 ) foreach sort( keys( %{$swap} ) );
		$swap = {};
	}

	foreach my $path ( sort( keys( %{$mounts} ) ) ) {
		my $entry  = $mounts->{$path};
		my $wanted = $entry->{state} // 'mounted';
		my $key    = 'mount:' . $root . $path;
		my $where  = $root . $path;
		my $item   = $prefix . $path;
		if ( defined( $collected->{units}{ 'mount:' . $path } ) ) {
			$skip->( 'mount', $path, 'defined by the systemd unit ' . $collected->{units}{ 'mount:' . $path }, 1 );
			next;
		}
		# a jail's mountpoint, refused if a part of it is a symlink inside the
		# jail, as mount would follow it out onto the host
		if ( $root ne '' && !defined( System::InvAndConf::Util::under_root( $root, $path ) ) ) {
			$skip->( 'mount', $path, 'reached through a symlink inside the jail', 1 );
			next;
		}
		my $current_mount = $mounted{$where};
		if ( $wanted eq 'absent' ) {
			# already gone
			if ( !defined( $existing{$key} ) && !defined($current_mount) ) {
				next;
			}
			if ( !$config->{allow_remove} ) {
				$skip->( 'mount', $path, 'wanted absent, but removing is not allowed', 0 );
				next;
			}
			if ( defined($current_mount) && protected( $where, $state->{protect} ) && !$config->{force} ) {
				$skip->( 'mount', $path, 'protected, so is only unmounted with force', 1 );
				next;
			}
			push( @absent, $key ) if defined( $existing{$key} );
			if ( defined($current_mount) ) {
				$add->( 'unmount', _command( $backend->umount($where), 'umount', $item, 'unmount ' . $where ) );
			}
			next;
		} ## end if ( $wanted eq 'absent' )

		my $options = $entry->{options} // $backend->default_options;
		if ( $wanted eq 'unmounted' && !System::InvAndConf::Storage::Fstab::has_option( $options, 'noauto' ) ) {
			$options .= ',noauto';
		}
		my %line = (
			device     => $entry->{device},
			mountpoint => $where,
			fstype     => $entry->{fstype},
			options    => $options,
			dump       => $entry->{dump} // 0,
			pass       => $entry->{pass} // 0,
		);
		if ( $wanted eq 'mounted' && !$config->{force} ) {
			# device_exists is undef when it can not tell, which is not a miss
			my $device_exists = $backend->device_exists( $entry->{device} );
			if ( defined($device_exists) && !$device_exists ) {
				$skip->( 'mount', $path, 'device ' . $entry->{device} . ' not found', 1 );
				next;
			}
		}
		my $old     = $existing{$key};
		my $changed = 0;
		if ( !defined($old)
			|| System::InvAndConf::Storage::Fstab::line($old) ne System::InvAndConf::Storage::Fstab::line( \%line )
			)
		{
			$changed = 1;
		}
		if ( $wanted eq 'unmounted' ) {
			if ( defined($current_mount) && protected( $where, $state->{protect} ) && !$config->{force} ) {
				$skip->( 'mount', $path, 'protected, so is only unmounted with force', 1 );
				next;
			}
			$set{$key} = \%line if $changed;
			if ( defined($current_mount) ) {
				$add->( 'unmount', _command( $backend->umount($where), 'umount', $item, 'unmount ' . $where ) );
			}
			next;
		} ## end if ( $wanted eq 'unmounted' )

		if ( defined($current_mount) && !_same_device( $backend, $current_mount->{source}, $entry->{device}, $where ) )
		{
			if ( !$config->{force} ) {
				$skip->(
					'mount',
					$path,
					'mounted from '
						. $current_mount->{source}
						. ', so changing it to '
						. $entry->{device}
						. ' needs force',
					1
				);
				next;
			} ## end if ( !$config->{force} )
			if ( protected( $where, $state->{protect} ) ) {
				$skip->( 'mount', $path, 'protected, so is never unmounted to change its device', 1 );
				next;
			}
			$set{$key} = \%line if $changed;
			# not unmounted unless the fstab took, so it is not left off with
			# the fstab still saying the old device
			$add->( 'unmount',
				_command( $backend->umount($where), 'umount', $item, 'unmount ' . $where, $fstab_item ) );
			$add->(
				'mount',
				_command( $backend->mount( $fstab, $where ), 'mount', $item, 'mount ' . $where, $fstab_item )
			);
			next;
		} ## end if ( defined($current_mount) && !_same_device...)
		$set{$key} = \%line if $changed;
		if ( !defined($current_mount) ) {
			if ( !-d System::InvAndConf::Util::root_path($where) ) {
				$add->(
					'mkdir',
					{
						name => 'mkdir',
						kind => 'dir',
						path => $where,
						( $root ne '' ? ( root => $root, relative => $path ) : () ),
						item    => $item,
						summary => 'make ' . $where
					}
				);
			} ## end if ( !-d System::InvAndConf::Util::root_path...)
			$add->(
				'mount',
				_command( $backend->mount( $fstab, $where ), 'mount', $item, 'mount ' . $where, $fstab_item )
			);
		} elsif ($changed) {
			$add->(
				'mount',
				_command( $backend->remount( $fstab, $where ), 'remount', $item, 'remount ' . $where, $fstab_item )
			);
		}
	} ## end foreach my $path ( sort( keys( %{$mounts} ) ) )

	my @going_off;
	foreach my $device ( sort( keys( %{$swap} ) ) ) {
		my $entry = $swap->{$device};
		my $key   = 'swap:' . $device;
		if ( defined( $collected->{units}{$key} ) ) {
			$skip->( 'swap', $device, 'defined by the systemd unit ' . $collected->{units}{$key}, 1 );
			next;
		}
		my $wanted = $entry->{state} // 'present';
		if ( $wanted eq 'absent' ) {
			# already gone
			my $on_as = $swapped_as->($device);
			if ( !defined( $existing{$key} ) && !defined($on_as) ) {
				next;
			}
			if ( !$config->{allow_remove} ) {
				$skip->( 'swap', $device, 'wanted absent, but removing is not allowed', 0 );
				next;
			}
			push( @absent,    $key )    if defined( $existing{$key} );
			push( @going_off, $device ) if defined($on_as);
			next;
		} ## end if ( $wanted eq 'absent' )
		if ( !$config->{force} ) {
			# device_exists is undef when it can not tell, which is not a miss
			my $device_exists = $backend->device_exists($device);
			if ( defined($device_exists) && !$device_exists ) {
				$skip->( 'swap', $device, 'device not found', 1 );
				next;
			}
		}
		my %line = (
			device     => $device,
			mountpoint => 'none',
			fstype     => 'swap',
			options    => $entry->{options} // 'sw',
			dump       => 0,
			pass       => 0,
		);
		my $old = $existing{$key};
		if ( !defined($old)
			|| System::InvAndConf::Storage::Fstab::line($old) ne System::InvAndConf::Storage::Fstab::line( \%line )
			)
		{
			$set{$key} = \%line;
		}
		if ( !defined( $swapped_as->($device) ) ) {
			$add->(
				'mount',
				_command(
					$backend->swapon($device),
					'swapon',
					'swap ' . $device,
					'swap on ' . $device, $fstab_item
				)
			);
		} ## end if ( !defined( $swapped_as->($device) ) )
	} ## end foreach my $device ( sort( keys( %{$swap} ) ) )
	# Turning off every swap there is could leave it short of memory.
	if ( defined( $going_off[0] ) && scalar(@going_off) >= scalar( keys(%swapped) ) && !$config->{force} ) {
		my %kept;
		foreach my $device (@going_off) {
			$skip->( 'swap', $device, 'the last swap, so is only turned off with force', 1 );
			$kept{ 'swap:' . $device } = 1;
		}
		# leave their fstab lines too
		my @still_absent;
		foreach my $key (@absent) {
			next if $kept{$key};
			push( @still_absent, $key );
		}
		@absent    = @still_absent;
		@going_off = ();
	} ## end if ( defined( $going_off[0] ) && scalar(@going_off...))
	foreach my $device (@going_off) {
		$add->( 'unmount',
			_command( $backend->swapoff($device), 'swapoff', 'swap ' . $device, 'swap off ' . $device ) );
	}

	# nothing to change in the fstab
	if ( !%set && !defined( $absent[0] ) ) {
		return;
	}
	my $content = System::InvAndConf::Storage::Fstab::edit( $collected->{fstab}, set => \%set, absent => \@absent );
	my @file    = System::InvAndConf::Steps::file_step(
		path    => $fstab,
		current => $collected->{fstab},
		content => $content,
		item    => $fstab_item
	);
	return if !defined( $file[0] );
	push( @{ $state->{groups}{fstab} }, @file );
	if ( $label eq '' && $collected->{systemd} ) {
		my $reload = _command( $backend->reload, 'reload', $fstab_item, 'reload systemd, for the new fstab' );
		push( @{ $state->{groups}{reload} }, $reload );
	}

	return;
} ## end sub _plan_target

# _command
#
# Builds a command step.
#
# Args...
#   - command :: The command array ref.
#   - name :: The step name, such as mount.
#   - item :: What it is for.
#   - summary :: What it does, said plainly.
#   - needs :: Optional item it needs done first.
#
# Returns the step, a hash ref of name, kind 'command', command, item,
# summary, and needs if given.
#
# Example...
#   my $step = _command( [ 'umount', '/srv' ], 'umount', '/srv', 'unmount /srv' );
#   # { name => 'umount', kind => 'command', command => [ 'umount', '/srv' ], item => '/srv', summary => 'unmount /srv' }
sub _command {
	my ( $command, $name, $item, $summary, $needs ) = @_;

	my %step = (
		name    => $name,
		kind    => 'command',
		command => $command,
		item    => $item,
		summary => $summary,
	);
	$step{needs} = $needs if defined($needs);

	return \%step;
} ## end sub _command

# _same_device
#
# Checks if what is mounted is the device wanted, resolving UUID= and the
# like on Linux, and following /dev links. A source that does not
# resolve, such as the /dev/root of a Pi or OpenWrt, is matched by the
# device of the mountpoint, if given, being the wanted device node.
# A dir, as a bind mount has, is matched by the mountpoint, if given,
# having its device and inode, as Linux lists the block device it is on.
#
# Args...
#   - backend :: The backend class.
#   - source :: What is mounted now.
#   - device :: The device wanted.
#   - mountpoint :: Optional, where it is mounted, with any root.
#
# Returns 1 if the same, else 0.
#
# Example...
#   _same_device( $backend, '/dev/sdb1', 'UUID=3f1c...' );    # 1 if that UUID is sdb1
#   _same_device( $backend, '/dev/sda1', '/data', '/srv/data' );    # 1 if /data is bind mounted there
sub _same_device {
	my ( $backend, $source, $device, $mountpoint ) = @_;

	return 1 if $source eq $device;
	# A dir, as a bind mount has, which Linux lists as the block device it
	# is on. The mountpoint then has the device and inode of that dir.
	if ( defined($mountpoint) && $device =~ m{\A/} && $device !~ m{\A/dev/} ) {
		my @mounted_on = stat( System::InvAndConf::Util::root_path($mountpoint) );
		my @wanted_dir = stat( System::InvAndConf::Util::root_path($device) );
		return 0 if !@mounted_on || !@wanted_dir;
		return ( $mounted_on[0] == $wanted_dir[0] && $mounted_on[1] == $wanted_dir[1] ) ? 1 : 0;
	}
	my $have = $backend->resolve_device($source);
	my $want = $backend->resolve_device($device);
	# realpath gives back a missing /dev/root as is
	$have = undef if defined($have) && !-e $have;

	return 0 if !defined($want);
	if ( !defined($have) && defined($mountpoint) ) {
		my $mounted_on  = ( stat( System::InvAndConf::Util::root_path($mountpoint) ) )[0];
		my $wanted_node = ( stat($want) )[6];
		return ( defined($mounted_on) && $wanted_node && $mounted_on == $wanted_node ) ? 1 : 0;
	}
	return 0 if !defined($have);
	return 1 if $have eq $want;
	return 0;
} ## end sub _same_device

1;
