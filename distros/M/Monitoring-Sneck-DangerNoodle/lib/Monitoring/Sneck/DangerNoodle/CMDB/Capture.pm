package Monitoring::Sneck::DangerNoodle::CMDB::Capture;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use JSON;
use Monitoring::Sneck::DangerNoodle::CMDB;

=head1 NAME

Monitoring::Sneck::DangerNoodle::CMDB::Capture - CMDB vars from what a host has

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::CMDB::Capture;

    my $captured = Monitoring::Sneck::DangerNoodle::CMDB::Capture::capture( inventory => \%inventory );
    # { vars => { kernel => { sysctl => { set => { 'kern.ipc.somaxconn' => '4096' } } }, ... }, left_out => [] }

    my $common = Monitoring::Sneck::DangerNoodle::CMDB::Capture::intersect(
        [ { name => 'foo:web0', vars => $web0 }, { name => 'foo:web1', vars => $web1 } ] );

=head1 DESCRIPTION

The inverse of the drift functions of L<Monitoring::Sneck::DangerNoodle::CMDB>.
Given an instance's inventory, works out the vars its CMDB system would
need for C<cmdb drift> to find it as it is, so a golden host, or what a
group has in common, can be written into the CMDB. Nothing is written,
the vars are only returned.

Each area is a var of L<Monitoring::Sneck::DangerNoodle::CMDB>:

- services :: C<state> of the services not at their default, those
enabled that are not by default, or the other way around, as
L<System::InvAndConf::Services/list> tells it. Where the default is not
known, as under OpenRC or with an older agent, enabled services are
taken. Services sharing a FreeBSD rcvar, such as C<zfs> and C<zvol> on
C<zfs_enable>, get one state, see L</services_capture>. Also C<vars>,
every var of every service, less those the agent hid and the var that
enables it, which the state covers, unless set to something other than
yes or no, such as C<sendmail_enable=NONE>.

- packages :: C<state>, C<held> for those held, else C<present> for
those not installed only as a dependency. C<jails> the same, for jails.

- kernel :: C<sysctl> C<set>, the sysctls kept for the next boot, and
C<modules>, C<present> for those loaded at boot, and on Linux
C<blacklisted> for those blacklisted and not loaded.

- mounts :: C<mounts> and C<swap>, the fstab entries, less pseudo file
systems such as C<tmpfs> and C<devfs>. C<jails> the same, for jails.

- zfs :: C<datasets>, those with properties set on them, the properties
whose source is local.

- time :: C<timezone>, C<rtc_local>, C<daemon>, and C<servers> and
C<pools>.

- boot :: C<kernel_params>, those every configured command line has,
less those naming the host's own disks, such as C<root> and C<resume>,
C<grub>, C<systemd_boot>, and C<loader>.

- shares :: C<nfs>, the clients of each path in C</etc/exports>, C<smb>,
the Samba shares C<testparm> gives, and C<smb_global>, the C<[global]>
settings not at their default, those two only if Samba is enabled
or running.

- bmc :: C<users>, their state and privilege, C<anonymous>, if it is off,
C<cipher_suite_privileges>, and C<lan>. Never passwords.

- logging :: C<remote>, C<journald>, and C<rotate>, as logging_config
tasks set them up, those changed by hand since left out.

What can not be put in a var, such as a value the var's checks refuse or
a mount that is in fstab but not mounted, is left out and listed as
such, so it can be looked at by hand.

=head1 FUNCTIONS

=cut

# The areas, in the order captured, the var each sets.
our @AREAS = qw(services packages kernel mounts zfs time boot shares bmc logging);

# The inventory types each area is worked out from, so one the last
# report skipped is left out.
our %AREA_TYPES = (
	services => ['services'],
	packages => [qw(packages holds)],
	kernel   => [qw(sysctls kernel_modules)],
	mounts   => ['fstab'],
	zfs      => ['zfs_datasets'],
	time     => [qw(time time_servers)],
	boot     => [qw(boot boot_settings)],
	shares   => [qw(shares share_clients share_settings)],
	bmc      => [qw(bmc bmc_lan bmc_users)],
	logging  => ['logging'],
);

# Pseudo file systems, left out of mounts, as the OS sets them up.
our %PSEUDO_FSTYPES = map { $_ => 1 } qw(tmpfs devfs procfs proc sysfs fdescfs devpts linprocfs linsysfs mqueue
	cgroup cgroup2 securityfs debugfs tracefs pstore efivarfs bpf hugetlbfs configfs fusectl);

# Kernel params naming the host's own disks or images, left out of boot.
our %HOST_BOOT_PARAMS = map { $_ => 1 } qw(BOOT_IMAGE initrd root rootflags rootfstype init resume resume_offset
	cryptdevice rd.luks.uuid rd.luks.name rd.lvm.lv rd.lvm.vg rd.md.uuid);

# The services Samba runs as, without .service, any of which enabled or
# running means Samba is in use.
our %SAMBA_SERVICES = map { $_ => 1 } qw(samba_server samba smbd smb);

# Samba options taken from a share's path rather than its options.
our %SMB_NOT_OPTIONS = ( path => 1 );

# Arrays that are sets, so intersect takes the items all have. Others
# must be the same on all.
our @SET_ARRAYS = ( [qw(time servers)], [qw(time pools)], [qw(boot kernel_params flags)] );

# Hashes that must be the same on all, as one is not valid with only some
# of its keys. * matches any key.
our @WHOLE_HASHES = (
	[qw(mounts mounts *)], [qw(mounts swap *)], [qw(mounts jails * mounts *)],
	[qw(bmc lan *)],       [qw(bmc users *)],   [qw(shares smb *)],
);

=head2 capture

Works out the vars of one instance. Returns a hash ref of C<vars>, the
vars, each area left out if it has nothing, and C<left_out>, a array ref
of hash refs of C<area>, C<name>, what in it, or C<''> for all of it,
and C<why>.

- inventory :: A hash ref of the instance's inventory, as below.

- areas :: Optional array ref of the areas, all of L</DESCRIPTION> if
not given.

The inventory hash has, each optional:

- skipped :: Hash ref of the inventory types the last report skipped, to
1. An area judged on any of them is left out.

- services :: Array ref of the host's services, hash refs of C<name>,
C<enabled>, C<default_enabled>, C<rcvar>, C<running>, C<vars>,
C<hidden_vars>, and C<any_vars>.

- packages, holds :: Array refs of the host's packages, hash refs of
C<name> and C<automatic>, and of the names held.

- jails :: Hash ref of jail names to hash refs of their own
C<packages>, C<holds>, and C<fstab>.

- sysctls, kernel_modules :: Array refs as the inventory has them.

- fstab :: Array ref of the host's fstab entries.

- zfs_datasets :: Array ref of hash refs of C<name>, C<type>, and
C<raw>.

- time, time_servers :: The time row, a hash ref, or undef, and a array
ref of the time servers.

- boot :: The boot row, a hash ref with C<kernel_params>, or undef.

- boot_settings :: Array ref of the boot settings.

- shares, share_clients, share_settings :: Array refs as the inventory
has them, shares with C<raw>.

- bmc :: True if there is a BMC.

- bmc_lan, bmc_users :: Array refs as the inventory has them, LAN
channels with C<raw>.

- logging :: The logging row, a hash ref with C<managed>, or undef.

    my $captured = capture( inventory => { sysctls => [ { name => 'vm.swappiness', value => '10', persisted => '10' } ] },
        areas => ['kernel'] );
    # { vars => { kernel => { sysctl => { set => { 'vm.swappiness' => '10' } } } }, left_out => [] }

=cut

sub capture {
	my (%opts) = @_;

	my $inventory = $opts{inventory}      // {};
	my $skipped   = $inventory->{skipped} // {};
	my %functions = (
		services => sub { services_capture( services => $inventory->{services} ) },
		packages => sub {
			packages_capture(
				packages => $inventory->{packages},
				holds    => $inventory->{holds},
				jails    => $inventory->{jails}
			);
		},
		kernel =>
			sub { kernel_capture( sysctls => $inventory->{sysctls}, modules => $inventory->{kernel_modules} ) },
		mounts => sub { mounts_capture( fstab => $inventory->{fstab}, jails => $inventory->{jails} ) },
		zfs    => sub { zfs_capture( datasets => $inventory->{zfs_datasets} ) },
		time   => sub { time_capture( have => $inventory->{time}, servers => $inventory->{time_servers} ) },
		boot   => sub {
			boot_capture(
				settings      => $inventory->{boot_settings},
				kernel_params => ( $inventory->{boot} // {} )->{kernel_params},
				known         => defined( $inventory->{boot} ),
			);
		},
		shares => sub {
			shares_capture(
				items    => $inventory->{shares},
				clients  => $inventory->{share_clients},
				settings => $inventory->{share_settings},
				services => ( $skipped->{services} ? undef : $inventory->{services} ),
			);
		},
		logging => sub { logging_capture( have => $inventory->{logging} ) },
		bmc     => sub {
			bmc_capture(
				lan   => $inventory->{bmc_lan},
				users => $inventory->{bmc_users},
				known => $inventory->{bmc}
			);
		},
	);

	my %vars;
	my @left_out;
	foreach my $area ( @{ $opts{areas} // \@AREAS } ) {
		die( 'unknown area "' . $area . '"' . "\n" ) if !defined( $functions{$area} );
		my @skipped_types = grep { $skipped->{$_} } @{ $AREA_TYPES{$area} };
		if (@skipped_types) {
			push( @left_out,
				{ area => $area, name => '', why => 'the last inventory skipped ' . join( ', ', @skipped_types ) }
			);
			next;
		}
		my $result = $functions{$area}->();
		push( @left_out, @{ $result->{left_out} } );
		$vars{$area} = $result->{var} if %{ $result->{var} };
	} ## end foreach my $area ( @{ $opts{areas} // \@AREAS })

	# A time daemon set via time may not also have its service's state set.
	if ( defined( Monitoring::Sneck::DangerNoodle::CMDB::time_conflict( \%vars ) ) ) {
		my $state = $vars{services}{state};
		foreach my $service ( sort( keys( %{$state} ) ) ) {
			( my $bare = $service ) =~ s/\.service\z//;
			next if !$Monitoring::Sneck::DangerNoodle::CMDB::TIME_SERVICES{$bare};
			delete( $state->{$service} );
			push( @left_out, { area => 'services', name => $service, why => 'its state is set by the time daemon' } );
		}
		delete( $vars{services}{state} ) if !%{$state};
		delete( $vars{services} )        if !%{ $vars{services} };
	} ## end if ( defined( Monitoring::Sneck::DangerNoodle::CMDB::time_conflict...))

	return { vars => \%vars, left_out => \@left_out };
} ## end sub capture

=head2 services_capture

Works out the C<services> var. Returns a hash ref of C<var> and
C<left_out>, as each of the area functions do, C<left_out> being hash
refs of C<area>, C<name>, and C<why>.

- services :: Array ref of the host's services, hash refs of C<name>,
C<enabled>, C<default_enabled>, C<rcvar>, C<running>, C<vars>, and
C<hidden_vars>.

A service enabled but not by default is C<enabled_started>, or
C<enabled> if not running. One disabled but enabled by default is
C<disabled_stopped>, or C<disabled> if running.

Services sharing a C<rcvar> are one setting, so only one gets a state,
the one the rcvar is named after, such as C<zfs> for C<zfs_enable>, else
the first by name. The others that differ go in C<left_out>.

The C<rcvar> is left out of the vars, as the state covers it, unless set
to something other than yes or no, such as C<NONE>. Without a C<rcvar>,
from a older agent, it is guessed as the name then C<_enable>.

A service with C<any_vars>, vars the agent saw through the CMDB's
C<any_var>, gets C<any_var> true, so setting those again is allowed.

    services_capture( services => [ { name => 'nginx', enabled => 1, default_enabled => 0, running => 1,
        vars => { nginx_enable => 'YES', nginx_flags => '-q' } } ] );
    # { var => { state => { nginx => 'enabled_started' }, vars => { nginx => { nginx_flags => '-q' } } },
    #   left_out => [] }

=cut

sub services_capture {
	my (%opts) = @_;

	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_services;
	my ( %state, %vars, %any_var, @left_out );
	# Services sharing a rcvar, such as zfs, zvol, and zpool all on
	# zfs_enable, are one setting, so only one gets a state, the one whose
	# name the rcvar is, else the first.
	my %rows_of_rcvar;
	foreach my $row ( grep { defined( $_->{name} ) && ( $_->{rcvar} // '' ) ne '' } @{ $opts{services} // [] } ) {
		push( @{ $rows_of_rcvar{ $row->{rcvar} } }, $row );
	}
	my %state_by;
	foreach my $rcvar ( keys(%rows_of_rcvar) ) {
		my @names = sort( map { $_->{name} } @{ $rows_of_rcvar{$rcvar} } );
		my ($own) = grep { ( my $var = $_ ) =~ s/[^A-Za-z0-9_]/_/g; $var . '_enable' eq $rcvar } @names;
		$state_by{$rcvar} = $own // $names[0];
	}
	foreach my $row ( sort { $a->{name} cmp $b->{name} } grep { defined( $_->{name} ) } @{ $opts{services} // [] } ) {
		my $name = $row->{name};
		if ( defined( $row->{enabled} ) ) {
			my $enabled = $row->{enabled} ? 1 : 0;
			my $differs
				= defined( $row->{default_enabled} ) ? $enabled != ( $row->{default_enabled} ? 1 : 0 ) : $enabled;
			my $rcvar = $row->{rcvar} // '';
			if ( $differs && $rcvar ne '' && $state_by{$rcvar} ne $name ) {
				push(
					@left_out,
					{
						area => 'services',
						name => $name,
						why  => 'shares ' . $rcvar . ' with ' . $state_by{$rcvar} . ', which has its state'
					}
				);
				$differs = 0;
			} ## end if ( $differs && $rcvar ne '' && $state_by...)
			if ($differs) {
				my $wanted
					= $enabled
					? ( $row->{running} ? 'enabled_started' : 'enabled' )
					: ( $row->{running} ? 'disabled'        : 'disabled_stopped' );
				my $checked = { state => { $name => $wanted } };
				$state{$name} = $wanted if _valid_or_left_out( $validate, $checked, \@left_out, 'services', $name );
			}
		} ## end if ( defined( $row->{enabled} ) )

		# Vars the agent got through any_var need it again to be set.
		$any_var{$name} = JSON::true() if ( $row->{any_vars} // '' ) ne '';
		next                           if ref( $row->{vars} ) ne 'HASH';
		my %hidden = map { $_ => 1 } split( /,/, $row->{hidden_vars} // '' );
		# FreeBSD's rc.conf var turning it on, which state covers, its rcvar
		# where the agent says, else guessed from its name. A value other than
		# yes or no, such as sendmail_enable=NONE, says more than the state
		# can, so is kept.
		my $enable_var = $row->{rcvar} // '';
		if ( $enable_var eq '' ) {
			( $enable_var = $name ) =~ s/[^A-Za-z0-9_]/_/g;
			$enable_var .= '_enable';
		}
		foreach my $var ( sort( keys( %{ $row->{vars} } ) ) ) {
			my $value = $row->{vars}{$var};
			next if $hidden{$var} || !defined($value) || ref($value);
			next if lc($var) eq lc($enable_var) && $value =~ /\A\s*(?:yes|true|on|1|no|false|off|0)?\s*\z/i;
			my $checked = { vars => { $name => { $var => $value } } };
			next if !_valid_or_left_out( $validate, $checked, \@left_out, 'services', $name . ' ' . $var );
			$vars{$name}{$var} = $value;
		}
	} ## end foreach my $row ( sort { $a->{name} cmp $b->{name...}})

	my %var;
	$var{state}   = \%state   if %state;
	$var{vars}    = \%vars    if %vars;
	$var{any_var} = \%any_var if %any_var;

	return { var => \%var, left_out => \@left_out };
} ## end sub services_capture

=head2 packages_capture

Works out the C<packages> var.

- packages :: Array ref of the host's packages, hash refs of C<name>
and C<automatic>.

- holds :: Array ref of the names held.

- jails :: Optional hash ref of jail names to hash refs of their own
C<packages> and C<holds>.

    packages_capture( packages => [ { name => 'sudo', automatic => 0 }, { name => 'libffi', automatic => 1 } ],
        holds => [] );
    # { var => { state => { sudo => 'present' } }, left_out => [] }

=cut

sub packages_capture {
	my (%opts) = @_;

	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_packages;
	my @left_out;
	# The state hash of one set of packages and holds, the host's or a jail's.
	my $states_of = sub {
		my ( $packages, $holds, $jail ) = @_;
		my %held = map { $_ => 1 } @{ $holds // [] };
		my %state;
		foreach my $row ( grep { defined( $_->{name} ) } @{ $packages // [] } ) {
			my $name = $row->{name};
			next if !$held{$name} && $row->{automatic};
			my $wanted = $held{$name} ? 'held' : 'present';
			my $test   = { state => { $name => $wanted } };
			my $label  = $name;
			if ( defined($jail) ) {
				$test  = { jails => { $jail => $test } };
				$label = 'jail/' . $jail . ' ' . $name;
			}
			next if !_valid_or_left_out( $validate, $test, \@left_out, 'packages', $label );
			$state{$name} = $wanted;
		} ## end foreach my $row ( grep { defined( $_->{name} ) ...})
		return \%state;
	}; ## end $states_of = sub

	my %var;
	my $state = $states_of->( $opts{packages}, $opts{holds} );
	$var{state} = $state if %{$state};
	foreach my $jail ( sort( keys( %{ $opts{jails} // {} } ) ) ) {
		my $jail_inventory = $opts{jails}{$jail};
		my $jail_state     = $states_of->( $jail_inventory->{packages}, $jail_inventory->{holds}, $jail );
		$var{jails}{$jail} = { state => $jail_state } if %{$jail_state};
	}

	return { var => \%var, left_out => \@left_out };
} ## end sub packages_capture

=head2 kernel_capture

Works out the C<kernel> var.

- sysctls :: Array ref of hash refs of C<name>, C<value>, and
C<persisted>.

- modules :: Array ref of hash refs of C<name>, C<loaded>, C<builtin>,
C<persisted>, and C<blacklisted>.

A sysctl whose value now is not the one kept for the next boot is left
out. Modules only loaded, not at boot, are left alone, as the kernel or
udev loaded them.

    kernel_capture( sysctls => [ { name => 'vm.swappiness', value => '10', persisted => '10' } ], modules => [] );
    # { var => { sysctl => { set => { 'vm.swappiness' => '10' } } }, left_out => [] }

=cut

sub kernel_capture {
	my (%opts) = @_;

	my $validate  = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_kernel;
	my $normalize = sub {
		my ($value) = @_;
		$value = '' . $value;
		$value =~ s/\A\s+//;
		$value =~ s/\s+\z//;
		$value =~ s/\s+/ /g;
		return $value;
	};
	my ( %set, %modules, @left_out );
	foreach my $row ( grep { defined( $_->{name} ) && defined( $_->{persisted} ) } @{ $opts{sysctls} // [] } ) {
		my $persisted = $normalize->( $row->{persisted} );
		my $now       = defined( $row->{value} ) ? $normalize->( $row->{value} ) : undef;
		if ( !defined($now) || $now ne $persisted ) {
			push(
				@left_out,
				{
					area => 'kernel',
					name => $row->{name},
					why  => 'is ' . ( $now // 'unknown' ) . ' now, but kept for the next boot as ' . $persisted
				}
			);
			next;
		} ## end if ( !defined($now) || $now ne $persisted )
		my $checked = { sysctl => { set => { $row->{name} => $persisted } } };
		next if !_valid_or_left_out( $validate, $checked, \@left_out, 'kernel', $row->{name} );
		$set{ $row->{name} } = $persisted;
	} ## end foreach my $row ( grep { defined( $_->{name} ) ...})
	foreach my $row ( grep { defined( $_->{name} ) } @{ $opts{modules} // [] } ) {
		my $wanted;
		if ( $row->{persisted} && $row->{loaded} && !$row->{blacklisted} ) {
			$wanted = 'present';
		} elsif ( $row->{blacklisted} && !$row->{loaded} && !$row->{persisted} && !$row->{builtin} ) {
			$wanted = 'blacklisted';
		}
		next if !defined($wanted);
		my $checked = { modules => { $row->{name} => $wanted } };
		next if !_valid_or_left_out( $validate, $checked, \@left_out, 'kernel', $row->{name} );
		$modules{ $row->{name} } = $wanted;
	} ## end foreach my $row ( grep { defined( $_->{name} ) ...})

	my %var;
	$var{sysctl}  = { set => \%set } if %set;
	$var{modules} = \%modules        if %modules;

	return { var => \%var, left_out => \@left_out };
} ## end sub kernel_capture

=head2 mounts_capture

Works out the C<mounts> var.

- fstab :: Array ref of the host's fstab entries, hash refs of C<kind>,
C<mountpoint>, C<device>, C<fstype>, C<options>, C<dump>, C<pass>,
C<mounted>, and C<mounted_from>.

- jails :: Optional hash ref of jail names to hash refs with C<fstab>,
their own entries.

A mount mounted is C<mounted>, the default, so not given. One with
C<noauto> not mounted is C<unmounted>. One neither, or mounted from
other than its device, is left out.

    mounts_capture( fstab => [ { kind => 'mount', mountpoint => '/srv', device => 'nas:/srv', fstype => 'nfs',
        options => 'ro', mounted => 1, mounted_from => 'nas:/srv' } ] );
    # { var => { mounts => { '/srv' => { device => 'nas:/srv', fstype => 'nfs', options => 'ro' } } }, left_out => [] }

=cut

sub mounts_capture {
	my (%opts) = @_;

	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_mounts;
	my @left_out;
	# The mounts and swap of one fstab, the host's or a jail's.
	my $entries_of = sub {
		my ( $fstab, $jail ) = @_;
		my ( %mounts, %swap );
		foreach my $row ( @{ $fstab // [] } ) {
			my $kind = $row->{kind} // '';
			if ( $kind eq 'swap' && !defined($jail) && defined( $row->{device} ) ) {
				my $checked = { swap => { $row->{device} => {} } };
				next if !_valid_or_left_out( $validate, $checked, \@left_out, 'mounts', $row->{device} );
				$swap{ $row->{device} } = {};
				next;
			}
			next if $kind ne 'mount' || !defined( $row->{mountpoint} );
			next if $PSEUDO_FSTYPES{ $row->{fstype} // '' };
			my $label = ( defined($jail) ? 'jail/' . $jail . ' ' : '' ) . $row->{mountpoint};
			my %entry = ( device => $row->{device} // '', fstype => $row->{fstype} // '' );
			$entry{options} = $row->{options} if defined( $row->{options} ) && $row->{options} ne '';
			foreach my $field (qw(dump pass)) {
				$entry{$field} = $row->{$field} if defined( $row->{$field} );
			}
			my $noauto = grep { $_ eq 'noauto' } split( /,/, $row->{options} // '' );
			if ( !$row->{mounted} ) {
				if ( !$noauto ) {
					push( @left_out, { area => 'mounts', name => $label, why => 'in fstab, but not mounted' } );
					next;
				}
				$entry{state} = 'unmounted';
			} elsif ( defined( $row->{mounted_from} )
				&& $entry{device} !~ /=/
				&& $row->{mounted_from} ne $entry{device} )
			{
				push(
					@left_out,
					{
						area => 'mounts',
						name => $label,
						why  => 'mounted from ' . $row->{mounted_from} . ', not its fstab device'
					}
				);
				next;
			} ## end elsif ( defined( $row->{mounted_from} ) && $entry...)
			my $test = { mounts => { $row->{mountpoint} => \%entry } };
			$test = { jails => { $jail => $test } } if defined($jail);
			next if !_valid_or_left_out( $validate, $test, \@left_out, 'mounts', $label );
			$mounts{ $row->{mountpoint} } = \%entry;
		} ## end foreach my $row ( @{ $fstab // [] } )
		return ( \%mounts, \%swap );
	}; ## end $entries_of = sub

	my %var;
	my ( $mounts, $swap ) = $entries_of->( $opts{fstab} );
	$var{mounts} = $mounts if %{$mounts};
	$var{swap}   = $swap   if %{$swap};
	foreach my $jail ( sort( keys( %{ $opts{jails} // {} } ) ) ) {
		my ($jail_mounts) = $entries_of->( $opts{jails}{$jail}{fstab}, $jail );
		$var{jails}{$jail} = { mounts => $jail_mounts } if %{$jail_mounts};
	}

	return { var => \%var, left_out => \@left_out };
} ## end sub mounts_capture

=head2 zfs_capture

Works out the C<zfs> var, the datasets with properties set on them, the
properties whose source is local. Those not taken yet, such as
C<encryption>, are left out.

- datasets :: Array ref of hash refs of C<name>, C<type>, and C<raw>,
with C<properties> and C<sources>.

    zfs_capture( datasets => [ { name => 'zroot/srv', type => 'filesystem',
        raw => { properties => { compression => 'zstd' }, sources => { compression => 'local' } } } ] );
    # { var => { datasets => { 'zroot/srv' => { properties => { compression => 'zstd' } } } }, left_out => [] }

=cut

sub zfs_capture {
	my (%opts) = @_;

	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_zfs;
	my ( %datasets, @left_out );
	foreach my $row ( sort { $a->{name} cmp $b->{name} } grep { defined( $_->{name} ) } @{ $opts{datasets} // [] } ) {
		my $type = $row->{type} // '';
		next if $type ne 'filesystem' && $type ne 'volume';
		my $raw        = ref( $row->{raw} ) eq 'HASH'        ? $row->{raw}        : {};
		my $properties = ref( $raw->{properties} ) eq 'HASH' ? $raw->{properties} : {};
		my $sources    = ref( $raw->{sources} ) eq 'HASH'    ? $raw->{sources}    : {};
		my %entry;
		$entry{type} = 'volume' if $type eq 'volume';
		foreach my $property ( sort( keys( %{$properties} ) ) ) {
			next if ( $sources->{$property} // '' ) ne 'local';
			next if $Monitoring::Sneck::DangerNoodle::CMDB::ZFS_LATER{$property};
			my $value   = $properties->{$property};
			my $checked = { datasets => { $row->{name} => { %entry, properties => { $property => $value } } } };
			next if !_valid_or_left_out( $validate, $checked, \@left_out, 'zfs', $row->{name} . ' ' . $property );
			$entry{properties}{$property} = $value;
		}
		$datasets{ $row->{name} } = \%entry if defined( $entry{properties} );
	} ## end foreach my $row ( sort { $a->{name} cmp $b->{name...}})

	my %var;
	$var{datasets} = \%datasets if %datasets;

	return { var => \%var, left_out => \@left_out };
} ## end sub zfs_capture

=head2 time_capture

Works out the C<time> var.

- have :: Hash ref of the time row, C<timezone>, C<rtc_local>, and
C<daemon>, or undef.

- servers :: Array ref of hash refs of C<name>, C<kind>, and
C<configured>.

Servers and pools are only given if some are configured. They are left
out if a peer is configured, as the var can not set those, so the
daemon's sources being made exactly those given would drop it. Under
timesyncd, which does not tell pools from servers, all are servers.

    time_capture( have => { timezone => 'UTC', rtc_local => 0, daemon => 'chrony' },
        servers => [ { name => 'pool.ntp.org', kind => 'pool', configured => 1 } ] );
    # { var => { timezone => 'UTC', rtc_local => 0, daemon => 'chrony', pools => [ 'pool.ntp.org' ] }, left_out => [] }

=cut

sub time_capture {
	my (%opts) = @_;

	my $have = $opts{have};
	return { var => {}, left_out => [] } if ref($have) ne 'HASH';

	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_time;
	my ( %var, @left_out );
	$var{timezone}  = $have->{timezone}          if defined( $have->{timezone} );
	$var{rtc_local} = $have->{rtc_local} ? 1 : 0 if defined( $have->{rtc_local} );
	$var{daemon}    = $have->{daemon}            if defined( $have->{daemon} );

	my $timesyncd = ( $have->{daemon} // '' ) eq 'timesyncd';
	my ( %lists, @peers );
	foreach my $row ( sort { $a->{name} cmp $b->{name} } grep { defined( $_->{name} ) } @{ $opts{servers} // [] } ) {
		next if !$row->{configured};
		my $kind = $row->{kind} // 'server';
		next if $kind =~ /\A(?:fallback|dhcp|refclock)\z/;
		if ( $kind eq 'peer' ) {
			push( @peers, $row->{name} );
			next;
		}
		$kind = 'server' if $timesyncd;
		push( @{ $lists{ $kind eq 'pool' ? 'pools' : 'servers' } }, $row->{name} );
	} ## end foreach my $row ( sort { $a->{name} cmp $b->{name...}})
	if (@peers) {
		push(
			@left_out,
			{
				area => 'time',
				name => 'servers',
				why  => 'peers are configured, ' . join( ', ', @peers ) . ', which the time var can not set'
			}
		);
	} else {
		%var = ( %var, %lists );
	}

	foreach my $key ( sort( keys(%var) ) ) {
		next if _valid_or_left_out( $validate, { $key => $var{$key} }, \@left_out, 'time', $key );
		delete( $var{$key} );
	}

	return { var => \%var, left_out => \@left_out };
} ## end sub time_capture

=head2 boot_capture

Works out the C<boot> var.

- settings :: Array ref of hash refs of C<source>, C<name>, and
C<value>.

- kernel_params :: The params the host booted with, or undef.

- known :: If false, the inventory has no boot info, so nothing is
given.

Kernel params are those every configured command line has, see
L<Monitoring::Sneck::DangerNoodle::CMDB/boot_cmdlines>, less those of
C<%HOST_BOOT_PARAMS>, as C<root> and C<resume>, which name the host's
own disks. A systemd-boot key set by C<bootctl> is left out, as the
agent refuses editing it in C<loader.conf>.

    boot_capture( settings => [ { source => '/etc/default/grub', name => 'GRUB_CMDLINE_LINUX', value => 'quiet' },
        { source => '/etc/default/grub', name => 'GRUB_TIMEOUT', value => '3' } ], kernel_params => 'quiet', known => 1 );
    # { var => { kernel_params => { flags => [ 'quiet' ] }, grub => { GRUB_TIMEOUT => '3' } }, left_out => [] }

=cut

sub boot_capture {
	my (%opts) = @_;

	return { var => {}, left_out => [] } if !$opts{known};

	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_boot;
	my %by_source;
	foreach my $row ( @{ $opts{settings} // [] } ) {
		next if !defined( $row->{source} ) || !defined( $row->{name} );
		$by_source{ $row->{source} }{ $row->{name} } = $row->{value} // '';
	}
	my ( %var, @left_out );
	# Adds one setting to the var if valid, $path being the keys to it.
	my $add = sub {
		my ( $label, $value, @path ) = @_;
		my $test = $value;
		$test = { $_ => $test } foreach reverse(@path);
		return if !_valid_or_left_out( $validate, $test, \@left_out, 'boot', $label );
		my $into = \%var;
		$into = ( $into->{$_} //= {} ) foreach @path[ 0 .. $#path - 1 ];
		$into->{ $path[-1] } = $value;
		return;
	}; ## end $add = sub

	my @cmdlines = Monitoring::Sneck::DangerNoodle::CMDB::boot_cmdlines( $opts{settings} );
	my %first    = %{ $cmdlines[0]{params} };
	my @flags;
	foreach my $name ( sort( keys(%first) ) ) {
		next if $HOST_BOOT_PARAMS{$name};
		my $param = $first{$name};
		next if grep { ( $_->{params}{$name} // '' ) ne $param } @cmdlines;
		if ( $param =~ /\A[^=]+=(.*)\z/ ) {
			$add->( $name, $1, 'kernel_params', 'set', $name );
		} elsif ( my @flag_errors = $validate->( { kernel_params => { flags => [$name] } } ) ) {
			push( @left_out, { area => 'boot', name => $name, why => 'kernel param name is not valid' } );
		} else {
			push( @flags, $name );
		}
	} ## end foreach my $name ( sort( keys(%first) ) )
	$var{kernel_params}{flags} = \@flags if @flags;

	my $grub = $by_source{'/etc/default/grub'} // {};
	foreach my $name ( sort( keys( %{$grub} ) ) ) {
		next if $name =~ /\AGRUB_CMDLINE_LINUX(?:_DEFAULT)?\z/;
		$add->( $name, $grub->{$name}, 'grub', $name );
	}

	my %systemd_boot;
	foreach my $source ( grep { m{/loader/loader\.conf\z} } sort( keys(%by_source) ) ) {
		%systemd_boot = ( %systemd_boot, %{ $by_source{$source} } );
	}
	foreach my $name ( sort( keys(%systemd_boot) ) ) {
		if ( exists( $by_source{efivars}{$name} ) ) {
			push( @left_out, { area => 'boot', name => $name, why => 'set by bootctl' } );
			next;
		}
		$add->( $name, $systemd_boot{$name}, 'systemd_boot', $name );
	}

	# loader.conf, then its drop-ins, then loader.conf.local, the last read winning.
	my %loader = %{ $by_source{'/boot/loader.conf'} // {} };
	foreach my $source ( sort( grep { m{\A/boot/loader\.conf\.d/} } keys(%by_source) ), '/boot/loader.conf.local' ) {
		%loader = ( %loader, %{ $by_source{$source} // {} } );
	}
	foreach my $name ( sort( keys(%loader) ) ) {
		next if $name =~ /_load\z/;
		$add->( $name, $loader{$name}, 'loader', 'set', $name );
	}

	return { var => \%var, left_out => \@left_out };
} ## end sub boot_capture

=head2 shares_capture

Works out the C<shares> var. C<whole_nfs> and C<whole_smb> are never
given.

- items :: Array ref of hash refs of C<protocol>, C<name>, C<path>,
C<source>, and C<raw>.

- clients :: Array ref of hash refs of C<protocol>, C<name>, C<client>,
C<options>, and C<source>.

- settings :: Array ref of hash refs of C<protocol>, C<name>, and
C<value>.

- services :: Optional array ref of the host's services, hash refs of
C<name>, C<enabled>, and C<running>. Given some, Samba shares and
settings are left out unless a Samba service, C<samba_server>,
C<samba>, C<smbd>, or C<smb>, is enabled or running, so a host with
Samba installed but unused does not claim its C<smb.conf>.

NFS clients are only those from C</etc/exports>, as share_config only
changes those. FreeBSD's C<V4:> line is left out. Samba shares are only
those from C<testparm>, not usershares.

    shares_capture( items => [], settings => [],
        clients => [ { protocol => 'nfs', name => '/srv', client => '*', options => 'ro', source => '/etc/exports:3' } ] );
    # { var => { nfs => { '/srv' => { clients => { '*' => [ 'ro' ] } } } }, left_out => [] }

=cut

sub shares_capture {
	my (%opts) = @_;

	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_shares;
	my ( %var, @left_out );
	foreach my $row ( @{ $opts{clients} // [] } ) {
		next if ( $row->{protocol} // '' ) ne 'nfs' || ( $row->{source} // '' ) !~ m{\A/etc/exports:};
		my ( $path, $client ) = ( $row->{name} // '', $row->{client} // '' );
		if ( $path eq 'V4:' ) {
			push( @left_out, { area => 'shares', name => 'V4:', why => 'the NFSv4 root is not captured' } );
			next;
		}
		my @options = grep { $_ ne '' } split( /,/, $row->{options} // '' );
		my $checked = { nfs => { $path => { clients => { $client => \@options } } } };
		next if !_valid_or_left_out( $validate, $checked, \@left_out, 'shares', $path . ' ' . $client );
		$var{nfs}{$path}{clients}{$client} = \@options;
	} ## end foreach my $row ( @{ $opts{clients} // [] } )

	# Samba only where it runs, when the services say.
	my $services = $opts{services};
	if ( ref($services) eq 'ARRAY' && @{$services} ) {
		my $samba_on = grep {
			( my $bare = $_->{name} // '' ) =~ s/\.service\z//;
			$SAMBA_SERVICES{$bare} && ( $_->{enabled} || $_->{running} )
		} @{$services};
		if ( !$samba_on ) {
			my $has_smb = grep { ( $_->{protocol} // '' ) eq 'smb' } @{ $opts{items} // [] },
				@{ $opts{settings} // [] };
			push( @left_out, { area => 'shares', name => 'smb', why => 'Samba is not enabled or running' } )
				if $has_smb;
			return { var => \%var, left_out => \@left_out };
		}
	} ## end if ( ref($services) eq 'ARRAY' && @{$services...})

	foreach my $item ( @{ $opts{items} // [] } ) {
		next if ( $item->{protocol} // '' ) ne 'smb' || ( $item->{source} // '' ) ne 'testparm';
		next if !defined( $item->{name} );
		my %share;
		$share{path} = $item->{path} if defined( $item->{path} ) && $item->{path} ne '';
		my $options
			= ref( $item->{raw} ) eq 'HASH' && ref( $item->{raw}{options} ) eq 'HASH' ? $item->{raw}{options} : {};
		foreach my $option ( sort( keys( %{$options} ) ) ) {
			next if $SMB_NOT_OPTIONS{$option};
			my $checked = { smb => { $item->{name} => { %share, options => { $option => $options->{$option} } } } };
			next if !_valid_or_left_out( $validate, $checked, \@left_out, 'shares', $item->{name} . ' ' . $option );
			$share{options}{$option} = $options->{$option};
		}
		my $checked = { smb => { $item->{name} => \%share } };
		next if !_valid_or_left_out( $validate, $checked, \@left_out, 'shares', $item->{name} );
		$var{smb}{ $item->{name} } = \%share;
	} ## end foreach my $item ( @{ $opts{items} // [] } )

	foreach my $row ( @{ $opts{settings} // [] } ) {
		next if ( $row->{protocol} // '' ) ne 'smb' || !defined( $row->{name} );
		my $checked = { smb_global => { $row->{name} => $row->{value} } };
		next if !_valid_or_left_out( $validate, $checked, \@left_out, 'shares', '[global] ' . $row->{name} );
		$var{smb_global}{ $row->{name} } = $row->{value};
	}

	return { var => \%var, left_out => \@left_out };
} ## end sub shares_capture

=head2 bmc_capture

Works out the C<bmc> var.

- lan :: Array ref of hash refs of C<channel>, C<ip_source>, C<ip>,
C<netmask>, C<gateway>, C<vlan_id>, and C<raw>.

- users :: Array ref of hash refs of C<channel>, C<user_id>, C<name>,
C<enabled>, C<privilege>, and C<ipmi_messaging>.

- known :: If false, there is no BMC, so nothing is given.

A user's privilege is given if it is the same on each channel it has
access on, with C<channels> if that is not all of them, and it can do
IPMI messaging there. C<anonymous> is only given as C<disabled>, the one
value the var takes. A LAN channel whose IP source is neither static
nor DHCP is left out.

    bmc_capture( known => 1, lan => [ { channel => 1, ip_source => 'dhcp', vlan_id => undef } ],
        users => [ { channel => 1, user_id => 2, name => 'ops', enabled => 1, privilege => 'administrator',
        ipmi_messaging => 1 } ] );
    # { var => { users => { ops => { privilege => 'administrator' } },
    #     lan => { 1 => { ip_source => 'dhcp', vlan_id => undef } } }, left_out => [] }

=cut

sub bmc_capture {
	my (%opts) = @_;

	return { var => {}, left_out => [] } if !$opts{known};

	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_bmc;
	my %lan      = map  { $_->{channel} => $_ } grep { defined( $_->{channel} ) } @{ $opts{lan} // [] };
	my @channels = sort { $a <=> $b } keys(%lan);
	my ( %var, @left_out );
	# Adds one part of the var if valid.
	my $add = sub {
		my ( $label, $key, $name, $value ) = @_;
		return if !_valid_or_left_out( $validate, { $key => { $name => $value } }, \@left_out, 'bmc', $label );
		$var{$key}{$name} = $value;
		return;
	};

	# User names, and user 1, to channels to their rows.
	my %users;
	foreach my $row ( @{ $opts{users} // [] } ) {
		next if !defined( $row->{channel} );
		my $key = ( $row->{user_id} // 0 ) == 1 ? '#1' : $row->{name};
		next if !defined($key) || $key eq '';
		$users{$key}{ $row->{channel} } = $row;
	}
	foreach my $name ( sort( grep { $_ ne '#1' } keys(%users) ) ) {
		my $rows = $users{$name};
		my %user;
		my ($any) = values( %{$rows} );
		$user{state} = 'disabled' if defined( $any->{enabled} ) && !$any->{enabled};
		my %privileges
			= map { $_ => ( defined( $rows->{$_} ) ? $rows->{$_}{privilege} // 'no_access' : 'no_access' ) } @channels;
		my @with_access = grep  { $privileges{$_} ne 'no_access' } @channels;
		my %distinct    = map   { $privileges{$_} => 1 } @with_access;
		my $messaging   = !grep { !$rows->{$_}{ipmi_messaging} } @with_access;

		if ( !@with_access && @channels ) {
			$user{privilege} = 'no_access';
		} elsif ( keys(%distinct) == 1 && $messaging ) {
			$user{privilege} = $privileges{ $with_access[0] };
			$user{channels}  = [ map { $_ + 0 } @with_access ] if @with_access != @channels;
		} elsif (@with_access) {
			push(
				@left_out,
				{
					area => 'bmc',
					name => $name . ' privilege',
					why  => 'not the same on each channel, or without IPMI messaging'
				}
			);
		} ## end elsif (@with_access)
		$add->( $name, 'users', $name, \%user );
	} ## end foreach my $name ( sort( grep { $_ ne '#1' } keys...))

	my @anonymous = values( %{ $users{'#1'} // {} } );
	if ( @anonymous
		&& !grep { $_->{enabled} || ( ( $_->{privilege} // 'no_access' ) ne 'no_access' && $_->{ipmi_messaging} ) }
		@anonymous )
	{
		$var{anonymous} = 'disabled';
	}

	foreach my $channel (@channels) {
		my $row = $lan{$channel};
		my $raw = ref( $row->{raw} ) eq 'HASH' ? $row->{raw} : {};
		if ( defined( $raw->{cipher_suite_privileges} ) && $raw->{cipher_suite_privileges} ne '' ) {
			$add->(
				'channel ' . $channel . ' cipher suites',
				'cipher_suite_privileges', $channel, $raw->{cipher_suite_privileges}
			);
		}
		my $source = $row->{ip_source} // '';
		if ( $source ne 'static' && $source ne 'dhcp' ) {
			push(
				@left_out,
				{
					area => 'bmc',
					name => 'channel ' . $channel,
					why  => 'its IP source is ' . ( $source eq '' ? 'unknown' : $source )
				}
			);
			next;
		} ## end if ( $source ne 'static' && $source ne 'dhcp')
		my %settings = ( ip_source => $source, vlan_id => $row->{vlan_id} );
		if ( $source eq 'static' ) {
			foreach my $field (qw(ip netmask gateway)) {
				$settings{$field} = $row->{$field} if defined( $row->{$field} );
			}
		}
		$add->( 'channel ' . $channel, 'lan', $channel, \%settings );
	} ## end foreach my $channel (@channels)

	return { var => \%var, left_out => \@left_out };
} ## end sub bmc_capture

=head2 logging_capture

Works out the C<logging> var, from what logging_config tasks set up, as
the agents' drop-ins say, as there is no telling which of a syslog
daemon's own settings are its defaults. A part whose drop-in was changed
by hand since is left out.

- have :: Hash ref of the inventory's logging row, with C<managed>, or
undef.

    logging_capture( have => { managed => { journald => { SystemMaxUse => '2G' }, journald_intact => 1 } } );
    # { var => { journald => { SystemMaxUse => '2G' } }, left_out => [] }

=cut

sub logging_capture {
	my (%opts) = @_;

	my $managed  = ref( ( $opts{have} // {} )->{managed} ) eq 'HASH' ? $opts{have}{managed} : {};
	my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_logging;
	my ( %var, @left_out );
	foreach my $part (qw(remote journald rotate)) {
		next if !exists( $managed->{$part} );
		if ( !$managed->{ $part . '_intact' } ) {
			push( @left_out, { area => 'logging', name => $part, why => 'its drop-in was changed by hand' } );
			next;
		}
		next if !_valid_or_left_out( $validate, { $part => $managed->{$part} }, \@left_out, 'logging', $part );
		$var{$part} = $managed->{$part};
	}

	return { var => \%var, left_out => \@left_out };
} ## end sub logging_capture

=head2 intersect

Works out what the vars of several instances have in common, for a
group. Returns a hash ref of C<vars>, what is the same on all, and
C<disagree>, a array ref of hash refs of C<path>, a array ref of the
keys to what differs, and C<values>, a hash ref of each instance's name
to its value there, undef if it has none.

- captures :: Array ref of hash refs of C<name>, the instance's full
name, and C<vars>, as from L</capture>.

Values are compared as a whole, except for hashes of names to values,
such as sysctls, where each name is compared on its own, and the
arrays of C<@SET_ARRAYS>, such as time servers, where each item is. The
hashes of C<@WHOLE_HASHES>, such as a mount, are compared as a whole.
An item of a set array is shown in C<path> as C<[]> then the item.

    my $common = intersect( [ { name => 'foo:web0', vars => { time => { timezone => 'UTC' } } },
        { name => 'foo:web1', vars => { time => { timezone => 'America/Chicago' } } } ] );
    # { vars => {}, disagree => [ { path => [ 'time', 'timezone' ],
    #     values => { 'foo:web0' => 'UTC', 'foo:web1' => 'America/Chicago' } } ] }

=cut

sub intersect {
	my ($captures) = @_;

	my $json = JSON->new->canonical(1)->allow_nonref(1);
	my @flat = map { _flatten( $_->{vars}, [], {}, $json ) } @{$captures};
	return { vars => {}, disagree => [] } if !@flat;

	my %union;
	foreach my $flat (@flat) {
		$union{$_} = 1 foreach keys( %{$flat} );
	}
	my %common;
	my @disagree;
	foreach my $key ( sort( keys(%union) ) ) {
		my @values = map { exists( $_->{$key} ) ? $json->encode( $_->{$key} ) : undef } @flat;
		if ( !grep { !defined($_) } @values and !grep { $_ ne $values[0] } @values ) {
			$common{$key} = $flat[0]{$key};
			next;
		}
		my %values;
		foreach my $index ( 0 .. $#flat ) {
			$values{ $captures->[$index]{name} } = $flat[$index]{$key};
		}
		push( @disagree, { path => $json->decode($key), values => \%values } );
	} ## end foreach my $key ( sort( keys(%union) ) )

	return { vars => _unflatten( \%common, $json ), disagree => \@disagree };
} ## end sub intersect

# _flatten
#
# Turns vars into a hash of the paths to each value intersect compares,
# keyed by the canonical JSON of the path array.
#
# Args...
#   - data :: The value at path.
#   - path :: Array ref of the keys to it.
#   - into :: Hash ref the paths are added to.
#   - json :: A canonical JSON object.
#
# Returns into. The items of a set array are each a path of the array's,
# then '[]', then the item, with the value 1.
#
# Example...
#   _flatten( { time => { timezone => 'UTC', servers => ['ntp1'] } }, [], {}, $json );
#   # { '["time","servers","[]","ntp1"]' => 1, '["time","timezone"]' => 'UTC' }
sub _flatten {
	my ( $data, $path, $into, $json ) = @_;

	if ( ref($data) eq 'HASH' && %{$data} && !_path_matches( $path, \@WHOLE_HASHES ) ) {
		_flatten( $data->{$_}, [ @{$path}, $_ ], $into, $json ) foreach keys( %{$data} );
	} elsif ( ref($data) eq 'ARRAY' && _path_matches( $path, \@SET_ARRAYS ) ) {
		$into->{ $json->encode( [ @{$path}, '[]', $_ ] ) } = 1 foreach @{$data};
	} else {
		$into->{ $json->encode($path) } = $data;
	}

	return $into;
} ## end sub _flatten

# _unflatten
#
# Turns the paths from _flatten back into vars.
#
# Args...
#   - flat :: Hash ref as from _flatten.
#   - json :: A canonical JSON object.
#
# Returns the vars hash ref, set arrays sorted.
#
# Example...
#   _unflatten( { '["time","servers","[]","ntp1"]' => 1 }, $json );    # { time => { servers => ['ntp1'] } }
sub _unflatten {
	my ( $flat, $json ) = @_;

	my %vars;
	foreach my $key ( sort( keys( %{$flat} ) ) ) {
		my @path = @{ $json->decode($key) };
		my $item;
		if ( @path > 2 && $path[-2] eq '[]' && _path_matches( [ @path[ 0 .. $#path - 2 ] ], \@SET_ARRAYS ) ) {
			$item = pop(@path);
			pop(@path);
		}
		my $into = \%vars;
		$into = ( $into->{$_} //= {} ) foreach @path[ 0 .. $#path - 1 ];
		if ( defined($item) ) {
			push( @{ $into->{ $path[-1] } }, $item );
		} else {
			$into->{ $path[-1] } = $flat->{$key};
		}
	} ## end foreach my $key ( sort( keys( %{$flat} ) ) )

	return \%vars;
} ## end sub _unflatten

# _path_matches
#
# Checks a path against patterns of keys, * matching any one key.
#
# Args...
#   - path :: Array ref of keys.
#   - patterns :: Array ref of array refs of keys or *.
#
# Returns 1 if any pattern is the same length and matches, else 0.
#
# Example...
#   _path_matches( [ 'mounts', 'mounts', '/srv' ], \@WHOLE_HASHES );    # 1
sub _path_matches {
	my ( $path, $patterns ) = @_;

	foreach my $pattern ( @{$patterns} ) {
		next if @{$pattern} != @{$path};
		next if grep { $pattern->[$_] ne '*' && $pattern->[$_] ne $path->[$_] } 0 .. $#{$pattern};
		return 1;
	}

	return 0;
} ## end sub _path_matches

# _valid_or_left_out
#
# Checks part of a var with its validate function, so what the var does
# not take can be left out on its own. What is not valid is added to the
# left out list, its errors as the why.
#
# Args...
#   - validate :: Code ref of a validate function of
#     Monitoring::Sneck::DangerNoodle::CMDB, such as validate_kernel.
#   - var :: The var, with only the part being checked.
#   - left_out :: Array ref of left out hash refs, added to if not valid.
#   - area :: The area, such as 'kernel'.
#   - name :: What would be left out, such as 'vm.swappiness'.
#
# Returns 1 if it is valid, else 0.
#
# Example...
#   next if !_valid_or_left_out( $validate, { modules => { 'bad name' => 'present' } }, \@left_out, 'kernel', 'bad name' );
#   # @left_out gets { area => 'kernel', name => 'bad name', why => 'module name "bad name" is not valid' }
sub _valid_or_left_out {
	my ( $validate, $var, $left_out, $area, $name ) = @_;

	my @errors = $validate->($var);
	return 1 if !@errors;
	push( @{$left_out}, { area => $area, name => $name, why => join( ', ', @errors ) } );

	return 0;
}

1;
