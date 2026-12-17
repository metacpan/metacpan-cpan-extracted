package System::InvAndConf::Host::Inventory::Host::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                       qw(-no_match_vars);
use List::Util                    qw(first);
use POSIX                         ();
use Sys::Hostname                 qw(hostname);
use System::InvAndConf::Util      qw();
use System::InvAndConf::OSRelease qw();

=head1 NAME

System::InvAndConf::Host::Inventory::Host::backends::Linux - Linux host facts

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where kernel modules are installed, one dir per kernel.
our $MODULES_DIR = '/lib/modules';

my %CHASSIS_TYPES = (
	1  => 'Other',
	2  => 'Unknown',
	3  => 'Desktop',
	4  => 'Low Profile Desktop',
	5  => 'Pizza Box',
	6  => 'Mini Tower',
	7  => 'Tower',
	8  => 'Portable',
	9  => 'Laptop',
	10 => 'Notebook',
	11 => 'Hand Held',
	12 => 'Docking Station',
	13 => 'All in One',
	14 => 'Sub Notebook',
	15 => 'Space-saving',
	16 => 'Lunch Box',
	17 => 'Main Server Chassis',
	18 => 'Expansion Chassis',
	19 => 'Sub Chassis',
	20 => 'Bus Expansion Chassis',
	21 => 'Peripheral Chassis',
	22 => 'RAID Chassis',
	23 => 'Rack Mount Chassis',
	24 => 'Sealed-case PC',
	25 => 'Multi-system',
	26 => 'CompactPCI',
	27 => 'AdvancedTCA',
	28 => 'Blade',
	29 => 'Blade Enclosure',
	30 => 'Tablet',
	31 => 'Convertible',
	32 => 'Detachable',
	33 => 'IoT Gateway',
	34 => 'Embedded PC',
	35 => 'Mini PC',
	36 => 'Stick PC',
);

=head1 DESCRIPTION

Sources, see L<System::InvAndConf::Host::Inventory::Host> for the fields:

- os_release, distro, distro_version, distro_like :: C</etc/os-release>,
its C<PRETTY_NAME>, C<ID>, C<VERSION_ID>, and C<ID_LIKE>.

- SMBIOS :: C</sys/class/dmi/id/*>.

- system_product, board_name, system_serial without SMBIOS :: The device
tree, as on ARM and MIPS boards, see L</devicetree_identity>.

- boot_time :: C<btime> in C</proc/stat>.

- machine_id :: C</etc/machine-id>, or C</var/lib/dbus/machine-id>.

- virtualization :: See L</virtualization>.

- reboot_required :: See L</reboot_required>. The distro backends
check their own way first.

- mac, mac_mode, mac_profiles :: See L</security>.

=head1 METHODS

=head2 collect

Returns the host hash ref.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my @uname   = POSIX::uname();
	my $release = System::InvAndConf::OSRelease::read_os_release();
	my %host    = (
		os             => 'linux',
		os_release     => System::InvAndConf::OSRelease::pretty_name($release),
		distro         => System::InvAndConf::OSRelease::distro($release),
		distro_version => System::InvAndConf::OSRelease::distro_version($release),
		distro_like    => System::InvAndConf::OSRelease::distro_like($release),
		kernel         => $uname[2],
		arch           => $uname[4],
		hostname       => hostname(),
	);

	my %dmi = (
		system_vendor     => 'sys_vendor',
		system_product    => 'product_name',
		system_version    => 'product_version',
		system_serial     => 'product_serial',
		system_uuid       => 'product_uuid',
		board_vendor      => 'board_vendor',
		board_name        => 'board_name',
		board_version     => 'board_version',
		board_serial      => 'board_serial',
		chassis_vendor    => 'chassis_vendor',
		chassis_type      => 'chassis_type',
		chassis_serial    => 'chassis_serial',
		chassis_asset_tag => 'chassis_asset_tag',
		bios_vendor       => 'bios_vendor',
		bios_version      => 'bios_version',
		bios_date         => 'bios_date',
	);
	foreach my $field ( keys(%dmi) ) {
		$host{$field} = System::InvAndConf::Util::read_root( '/sys/class/dmi/id/' . $dmi{$field} );
	}
	if ( defined( $host{chassis_type} ) && defined( $CHASSIS_TYPES{ $host{chassis_type} } ) ) {
		$host{chassis_type} = $CHASSIS_TYPES{ $host{chassis_type} };
	}
	my $devicetree = devicetree_identity();
	foreach my $field ( sort( keys( %{$devicetree} ) ) ) {
		if ( !defined( $host{$field} ) ) {
			$host{$field} = $devicetree->{$field};
		}
	}

	$host{boot_time} = undef;
	my $stat = System::InvAndConf::Util::read_root('/proc/stat') // '';
	if ( $stat =~ /^btime\s+([0-9]+)/m ) {
		my $boot_seconds = $1;
		$host{boot_time} = $boot_seconds + 0;
	}

	$host{machine_id} = undef;
	foreach my $path ( '/etc/machine-id', '/var/lib/dbus/machine-id' ) {
		my $machine_id = System::InvAndConf::Util::read_root($path);
		if ( defined($machine_id) && $machine_id =~ /\A[0-9a-f]{32}\z/i ) {
			$host{machine_id} = lc($machine_id);
			last;
		}
	}

	my $virtualization = $class->virtualization;
	foreach my $virtualization_key ( keys( %{$virtualization} ) ) {
		$host{$virtualization_key} = $virtualization->{$virtualization_key};
	}
	$host{reboot_required} = $class->reboot_required($release);
	my $security = $class->security;
	foreach my $security_key ( keys( %{$security} ) ) {
		$host{$security_key} = $security->{$security_key};
	}

	return \%host;
} ## end sub collect

=head2 security

Returns a hash ref of C<mac>, C<mac_mode>, C<mac_profiles>, and C<raw>,
see L<System::InvAndConf::Host::Inventory::Host>.

SELinux is in use when C</sys/fs/selinux/enforce> is there, selinuxfs
being mounted, enforcing or permissive by its value, and disabled when
C</sys/fs/selinux> is there without it, as when no policy is loaded.
Otherwise AppArmor when C</sys/module/apparmor/parameters/enabled> is
there, enforcing if it is C<Y>, with the profiles counted from
C</sys/kernel/security/apparmor/profiles>, which only root can read.
Otherwise C<none>. All undef without C</sys/module> to look in.

    System::InvAndConf::Host::Inventory::Host::backends::Linux->security;
    # { mac => 'apparmor', mac_mode => 'enforcing', mac_profiles => 42,
    #   raw => { apparmor_enforce => 40, apparmor_complain => 2 } }

=cut

sub security {
	my %security = ( mac => undef, mac_mode => undef, mac_profiles => undef, raw => {} );
	return \%security if !-d System::InvAndConf::Util::root_path('/sys/module');

	my $enforce = System::InvAndConf::Util::read_root('/sys/fs/selinux/enforce');
	if ( defined($enforce) || -d System::InvAndConf::Util::root_path('/sys/fs/selinux') ) {
		$security{mac} = 'selinux';
		if ( !defined($enforce) ) {
			$security{mac_mode} = 'disabled';
		} elsif ( $enforce eq '1' ) {
			$security{mac_mode} = 'enforcing';
		} elsif ( $enforce eq '0' ) {
			$security{mac_mode} = 'permissive';
		}
		my $policy = selinux_policy( System::InvAndConf::Util::read_root('/etc/selinux/config') );
		if ( defined($policy) ) {
			$security{raw}{selinux_policy} = $policy;
		}
		return \%security;
	} ## end if ( defined($enforce) || -d System::InvAndConf::Util::root_path...)

	my $apparmor = System::InvAndConf::Util::read_root('/sys/module/apparmor/parameters/enabled');
	if ( defined($apparmor) ) {
		$security{mac}      = 'apparmor';
		$security{mac_mode} = 'disabled';
		if ( $apparmor eq 'Y' ) {
			$security{mac_mode} = 'enforcing';
		}
		# Read directly rather than via read_text, as an empty file means no
		# profiles while a failed read, such as EACCES when not root, means
		# unknown, and read_text gives undef for both.
		my $profiles_text = System::InvAndConf::Util::read_raw('/sys/kernel/security/apparmor/profiles');
		if ( defined($profiles_text) ) {
			my $profiles = apparmor_profiles($profiles_text);
			$security{mac_profiles}           = $profiles->{total};
			$security{raw}{apparmor_enforce}  = $profiles->{enforce};
			$security{raw}{apparmor_complain} = $profiles->{complain};
		}
		return \%security;
	} ## end if ( defined($apparmor) )

	$security{mac} = 'none';

	return \%security;
} ## end sub security

=head2 selinux_policy

Takes the text of C</etc/selinux/config> and returns its
C<SELINUXTYPE>, such as C<targeted>, or undef.

    selinux_policy("SELINUX=enforcing\nSELINUXTYPE=targeted\n");    # 'targeted'

=cut

sub selinux_policy {
	my ($text) = @_;

	return $1 if ( $text // '' ) =~ /^\s*SELINUXTYPE\s*=\s*(\S+)/m;

	return undef;
}

=head2 apparmor_profiles

Takes the text of C</sys/kernel/security/apparmor/profiles>, a line per
loaded profile ending in its mode in parens, and returns a hash ref of
C<total>, C<enforce>, and C<complain>, the counts of all of them and of
those in each mode.

    apparmor_profiles("/usr/sbin/cupsd (enforce)\nlsb_release (complain)\n");
    # { total => 2, enforce => 1, complain => 1 }

=cut

sub apparmor_profiles {
	my ($text) = @_;

	my %counts = ( total => 0, enforce => 0, complain => 0 );
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\S/;
		$counts{total}++;
		if ( $line =~ /\((enforce|complain)\)\s*\z/ ) {
			$counts{$1}++;
		}
	}

	return \%counts;
} ## end sub apparmor_profiles

=head2 identity

See L<System::InvAndConf::Host::Inventory::Host/identity>.

=cut

sub identity {
	my ($class) = @_;

	my @uname  = POSIX::uname();
	my $kernel = $uname[2];

	return {
		os         => 'linux',
		os_release =>
			System::InvAndConf::OSRelease::pretty_name( System::InvAndConf::OSRelease::read_os_release() ),
		kernel => $kernel,
	};
} ## end sub identity

=head2 virtualization

Returns a hash ref with C<virtualization_type> and C<virtualization>.

Uses C<systemd-detect-virt> if installed. Otherwise containers are found
by PID 1's C<container> env var, C</.dockerenv>, C</run/.containerenv>,
WSL's kernel release, and OpenVZ's C</proc/vz>, and VMs by
C</sys/hypervisor/type>, L</dmi_virtualization>, and the CPU's
hypervisor flag, which gives C<unknown> if nothing else says what it
is.

    my $virtualization = System::InvAndConf::Host::Inventory::Host::backends::Linux->virtualization;
    # { virtualization_type => 'vm', virtualization => 'kvm' }

=cut

sub virtualization {
	my ($class) = @_;

	my $detect_virt_path = System::InvAndConf::Util::find_in_path('systemd-detect-virt');
	if ( defined($detect_virt_path) && $System::InvAndConf::Util::ROOT eq '' ) {
		# systemd-detect-virt exits non-zero when it finds nothing, so the
		# exit code is ignored and only the output is used.
		my @container_status = System::InvAndConf::Util::run_command_status( $detect_virt_path, '--container' );
		my $container        = $container_status[0];
		my @vm_status        = System::InvAndConf::Util::run_command_status( $detect_virt_path, '--vm' );
		my $vm               = $vm_status[0];
		if ( defined($container) && defined($vm) ) {
			$container =~ s/\s+\z//;
			$vm        =~ s/\s+\z//;
			if ( $container ne '' && $container ne 'none' ) {
				return { virtualization_type => 'container', virtualization => $container };
			}
			if ( $vm ne '' && $vm ne 'none' ) {
				return { virtualization_type => 'vm', virtualization => $vm };
			}
			return { virtualization_type => 'none', virtualization => 'none' };
		} ## end if ( defined($container) && defined($vm) )
	} ## end if ( defined($detect_virt_path) && $System::InvAndConf::Util::ROOT...)

	my $exists = sub {
		my ($path) = @_;
		return -e System::InvAndConf::Util::root_path($path);
	};
	my $container = container_from_environ( System::InvAndConf::Util::read_root('/proc/1/environ') );
	if ( !defined($container) && $exists->('/.dockerenv') ) {
		$container = 'docker';
	}
	if ( !defined($container) && $exists->('/run/.containerenv') ) {
		$container = 'podman';
	}
	if ( !defined($container) ) {
		my $kernel_osrelease = System::InvAndConf::Util::read_root('/proc/sys/kernel/osrelease') // '';
		if ( $kernel_osrelease =~ /microsoft|wsl/i ) {
			$container = 'wsl';
		}
	}
	# OpenVZ hosts have /proc/bc as well as /proc/vz, while guests only
	# have /proc/vz.
	if ( !defined($container) && $exists->('/proc/vz') && !$exists->('/proc/bc') ) {
		$container = 'openvz';
	}
	if ( defined($container) ) {
		return { virtualization_type => 'container', virtualization => $container };
	}

	my $vm;
	if (   ( System::InvAndConf::Util::read_root('/sys/hypervisor/type') // '' ) eq 'xen'
		&& ( System::InvAndConf::Util::read_root('/proc/xen/capabilities') // '' ) !~ /control_d/ )
	{
		$vm = 'xen';
	}
	if ( !defined($vm) ) {
		my %dmi;
		foreach my $dmi_field (qw(product_name sys_vendor board_vendor bios_vendor)) {
			$dmi{$dmi_field} = System::InvAndConf::Util::read_root( '/sys/class/dmi/id/' . $dmi_field );
		}
		$vm = dmi_virtualization( \%dmi );
	}
	if ( !defined($vm) ) {
		my $cpuinfo = System::InvAndConf::Util::read_root('/proc/cpuinfo') // '';
		if ( $cpuinfo =~ /^flags\s*:.*\bhypervisor\b/m ) {
			$vm = 'unknown';
		}
	}
	if ( defined($vm) ) {
		return { virtualization_type => 'vm', virtualization => $vm };
	}

	return { virtualization_type => 'none', virtualization => 'none' };
} ## end sub virtualization

=head2 reboot_required

Works out if a reboot is needed to finish updates. Takes the hash ref
from L<System::InvAndConf::OSRelease/read_os_release>, which the distro
backends use. Returns 1, 0, or undef if it could not be told.

Here it is the kernel check, L</modules_reboot_required> on the running
kernel and the dirs in C<$MODULES_DIR>, C</lib/modules>.

    my $needed = System::InvAndConf::Host::Inventory::Host::backends::Linux->reboot_required($release);

=cut

sub reboot_required {
	my ($class) = @_;

	my @uname          = POSIX::uname();
	my $running_kernel = $uname[2];
	my @module_dirs    = _module_dirs();

	return modules_reboot_required( $running_kernel, @module_dirs );
}

=head2 devicetree_identity

Reads what the device tree says the board is, for boards without
SMBIOS, such as most ARM and MIPS ones, including the routers OpenWrt
runs on. Returns a hash ref of...

- system_product :: C<model>, such as C<GL.iNet GL-MT6000>.

- board_name :: The first C<compatible> entry, such as
C<glinet,gl-mt6000>, which is what OpenWrt calls the board name.

- system_serial :: C<serial-number>, which few boards have.

Each is undef if not there, as they all are without a device tree. Read
from C</sys/firmware/devicetree/base>, the NUL ending each string taken
off.

    devicetree_identity();
    # { system_product => 'GL.iNet GL-MT6000', board_name => 'glinet,gl-mt6000', system_serial => undef }

=cut

sub devicetree_identity {
	my $base = '/sys/firmware/devicetree/base/';

	# the strings each end in a NUL, and compatible is a NUL separated list
	my %raw;
	foreach my $name (qw(model compatible serial-number)) {
		$raw{$name} = undef;
		my $value = System::InvAndConf::Util::read_root( $base . $name );
		next if !defined($value);
		my @strings = grep { /\S/ } split( /\0/, $value );
		next if !@strings;
		$raw{$name} = $strings[0];
	}

	return {
		system_product => $raw{model},
		board_name     => $raw{compatible},
		system_serial  => $raw{'serial-number'},
	};
} ## end sub devicetree_identity

=head2 dmi_virtualization

Works out the hypervisor from DMI values, the way
C<systemd-detect-virt> does. Takes a hash ref with any of
C<product_name>, C<sys_vendor>, C<board_vendor>, and C<bios_vendor>,
checked in that order. Returns the name, such as C<kvm> or C<vmware>,
or undef if none matches.

    dmi_virtualization( { sys_vendor => 'QEMU', product_name => 'Standard PC (Q35 + ICH9, 2009)' } );    # 'qemu'
    dmi_virtualization( { sys_vendor => 'Dell Inc.' } );                                                 # undef

=cut

sub dmi_virtualization {
	my ($dmi) = @_;

	my $sys_vendor   = $dmi->{sys_vendor}   // '';
	my $product_name = $dmi->{product_name} // '';
	if ( $sys_vendor eq 'Microsoft Corporation' && $product_name eq 'Virtual Machine' ) {
		return 'microsoft';
	}

	my @vendors = (
		[ 'KVM',                   'kvm' ],
		[ 'OpenStack',             'kvm' ],
		[ 'KubeVirt',              'kvm' ],
		[ 'Amazon EC2',            'amazon' ],
		[ 'QEMU',                  'qemu' ],
		[ 'VMware',                'vmware' ],
		[ 'VMW',                   'vmware' ],
		[ 'innotek GmbH',          'oracle' ],
		[ 'VirtualBox',            'oracle' ],
		[ 'Xen',                   'xen' ],
		[ 'Bochs',                 'bochs' ],
		[ 'Parallels',             'parallels' ],
		[ 'BHYVE',                 'bhyve' ],
		[ 'Hyper-V',               'microsoft' ],
		[ 'Apple Virtualization',  'apple' ],
		[ 'Google Compute Engine', 'google' ],
	);
	foreach my $field (qw(product_name sys_vendor board_vendor bios_vendor)) {
		next if !defined( $dmi->{$field} );
		my $value = $dmi->{$field};
		foreach my $vendor (@vendors) {
			return $vendor->[1] if index( $value, $vendor->[0] ) == 0;
		}
	}

	return undef;
} ## end sub dmi_virtualization

=head2 container_from_environ

Gets the C<container> var from the NUL separated env of PID 1, as set
by LXC, systemd-nspawn, podman, and others. Returns it, or undef if it
is not set.

    container_from_environ("PATH=/bin\0container=lxc\0");    # 'lxc'

=cut

sub container_from_environ {
	my ($environ) = @_;

	foreach my $pair ( split( /\0/, $environ // '' ) ) {
		return $1 if $pair =~ /\Acontainer=(.+)\z/;
	}

	return undef;
}

=head2 modules_reboot_required

Works out from the installed kernels if a reboot is needed. Takes the
running kernel's release, as from C<uname -r>, followed by the names of
the installed kernels' module dirs. Returns 1 if the running kernel's
dir is missing, as when its package was upgraded in place, or a newer
kernel of the same flavor is installed, as when old kernels are kept, 0
if not, or undef if no installed kernels were given, such as in a
container.

Flavors are compared by the release with its digits removed, so
C<6.12.57+deb13-amd64> is newer than C<6.12.48+deb13-amd64>, while
C<6.6.52-1-lts> is never compared with C<6.11.1-arch1-1>.

    modules_reboot_required( '6.12.48+deb13-amd64', '6.12.48+deb13-amd64', '6.12.57+deb13-amd64' );    # 1

=cut

sub modules_reboot_required {
	my ( $running, @installed ) = @_;

	return undef if !defined($running);
	return undef if !defined( $installed[0] );

	my $running_installed = first { $_ eq $running } @installed;
	return 1 if !defined($running_installed);

	my $flavor = _flavor($running);
	foreach my $release (@installed) {
		next     if _flavor($release) ne $flavor;
		return 1 if _version_compare( $release, $running ) > 0;
	}

	return 0;
} ## end sub modules_reboot_required

# _module_dirs
#
# Lists the installed kernels in $MODULES_DIR, under $ROOT, being dirs whose names
# start with a digit and that hold a modules.dep or kernel dir, which
# leaves out leftovers such as Arch's extramodules dirs and dirs DKMS
# left behind after a kernel was removed.
#
# Args...
#   None.
#
# Returns a list of dir names, such as kernel releases, or an empty list
# if $MODULES_DIR can not be read.
#
# Example...
#   my @kernels = _module_dirs();
#   # ( '6.12.48+deb13-amd64', '6.12.57+deb13-amd64' )
sub _module_dirs {
	my $modules_dir = System::InvAndConf::Util::root_path($MODULES_DIR);
	opendir( my $dh, $modules_dir ) or return;
	my @entries = readdir($dh);
	closedir($dh);

	my @dirs;
	foreach my $entry (@entries) {
		next if $entry !~ /\A[0-9]/;
		my $has_modules_dep = -e "$modules_dir/$entry/modules.dep";
		my $has_kernel_dir  = -d "$modules_dir/$entry/kernel";
		if ( $has_modules_dep || $has_kernel_dir ) {
			push( @dirs, $entry );
		}
	}

	return @dirs;
} ## end sub _module_dirs

# _flavor
#
# Reduces a kernel release to its flavor, for only comparing kernels of
# the same kind, such as Debian's amd64 and cloud-amd64 or Arch's linux
# and linux-lts.
#
# Args...
#   - release :: A kernel release, as from uname -r.
#
# Returns the release with its digits removed.
#
# Example...
#   _flavor('6.12.48+deb13-amd64');
#   # '..+deb-amd'
sub _flavor {
	my ($release) = @_;

	my $flavor = $release;
	$flavor =~ s/[0-9]+//g;

	return $flavor;
}

# _version_compare
#
# Compares two kernel releases, the runs of digits as numbers and the
# rest as text.
#
# Args...
#   - first, second :: Kernel releases, as from uname -r.
#
# Returns -1, 0, or 1, as for <=>.
#
# Example...
#   _version_compare( '6.12.57+deb13-amd64', '6.12.48+deb13-amd64' );
#   # 1
sub _version_compare {
	my ( $first, $second ) = @_;

	my @first  = $first  =~ /([0-9]+|[^0-9]+)/g;
	my @second = $second =~ /([0-9]+|[^0-9]+)/g;
	while ( @first && @second ) {
		my $a_part = shift(@first);
		my $b_part = shift(@second);
		my $compared;
		if ( $a_part =~ /\A[0-9]/ && $b_part =~ /\A[0-9]/ ) {
			$compared = $a_part <=> $b_part;
		} else {
			$compared = $a_part cmp $b_part;
		}
		return $compared if $compared;
	} ## end while ( @first && @second )

	# Equal so far, so the one with parts left over is the newer.
	return scalar(@first) <=> scalar(@second);
} ## end sub _version_compare

1;
