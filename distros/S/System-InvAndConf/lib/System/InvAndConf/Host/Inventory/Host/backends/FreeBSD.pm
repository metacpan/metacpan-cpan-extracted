package System::InvAndConf::Host::Inventory::Host::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                       qw(-no_match_vars);
use File::Basename                qw(basename);
use POSIX                         ();
use Sys::Hostname                 qw(hostname);
use System::InvAndConf::Util      qw();
use System::InvAndConf::OSRelease qw();
use System::InvAndConf::Sysctl    qw();

=head1 NAME

System::InvAndConf::Host::Inventory::Host::backends::FreeBSD - FreeBSD host facts

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Sources, see L<System::InvAndConf::Host::Inventory::Host> for the fields:

- os_release, distro_version :: C<freebsd-version -u>, falling back to
C</etc/os-release>, which is only rewritten at boot and so can lag
behind an update. C<distro> is always C<freebsd>.

- SMBIOS :: C<kenv>.

- boot_time :: C<kern.boottime>.

- machine_id :: C<kern.hostuuid>.

- virtualization :: A jail if C<security.jail.jailed> is 1, otherwise
C<kern.vm_guest>, via L</vm_guest_virtualization>.

- reboot_required :: The installed and running kernels,
C<freebsd-version -k> and C<-r>, differing.

- mac, mac_mode, mac_profiles :: See L</security>.

=head1 METHODS

=head2 collect

Returns the host hash ref.

=cut

sub collect {
	my ($class) = @_;

	my @uname = POSIX::uname();
	my %host  = (
		os             => 'freebsd',
		os_release     => $class->os_release,
		distro         => 'freebsd',
		distro_version => $class->distro_version,
		distro_like    => undef,
		kernel         => $uname[2],
		arch           => $uname[4],
		hostname       => hostname(),
	);

	my $kenv   = parse_kenv( System::InvAndConf::Util::run_command('kenv') );
	my %smbios = (
		system_vendor     => 'smbios.system.maker',
		system_product    => 'smbios.system.product',
		system_version    => 'smbios.system.version',
		system_serial     => 'smbios.system.serial',
		system_uuid       => 'smbios.system.uuid',
		board_vendor      => 'smbios.planar.maker',
		board_name        => 'smbios.planar.product',
		board_version     => 'smbios.planar.version',
		board_serial      => 'smbios.planar.serial',
		chassis_vendor    => 'smbios.chassis.maker',
		chassis_type      => 'smbios.chassis.type',
		chassis_serial    => 'smbios.chassis.serial',
		chassis_asset_tag => 'smbios.chassis.tag',
		bios_vendor       => 'smbios.bios.vendor',
		bios_version      => 'smbios.bios.version',
		bios_date         => 'smbios.bios.reldate',
	);
	foreach my $field ( keys(%smbios) ) {
		$host{$field} = $kenv->{ $smbios{$field} };
	}

	$host{boot_time} = undef;
	my $boottime = System::InvAndConf::Sysctl::sysctl('kern.boottime');
	if ( defined($boottime) && $boottime =~ /\bsec\s*=\s*([0-9]+)/ ) {
		my $boot_seconds = $1;
		$host{boot_time} = $boot_seconds;
	}
	my $host_uuid = System::InvAndConf::Sysctl::sysctl('kern.hostuuid');
	$host{machine_id} = defined($host_uuid) ? lc($host_uuid) : undef;

	# virtualization is empty if it can not be told, so both start undef
	$host{virtualization_type} = undef;
	$host{virtualization}      = undef;
	my $virtualization = $class->virtualization;
	foreach my $virtualization_key ( keys( %{$virtualization} ) ) {
		$host{$virtualization_key} = $virtualization->{$virtualization_key};
	}
	$host{reboot_required} = $class->reboot_required;
	my $security = $class->security;
	foreach my $security_key ( keys( %{$security} ) ) {
		$host{$security_key} = $security->{$security_key};
	}

	return \%host;
} ## end sub collect

=head2 security

Returns a hash ref of C<mac>, C<mac_mode>, C<mac_profiles>, and C<raw>,
see L<System::InvAndConf::Host::Inventory::Host>. C<mac> is C<mac> when a C<mac_*> module
is loaded, by C<kldstat -v>, with how many in C<mac_profiles> and their
names in C<raw> as C<mac_modules>, else C<none>. All undef if kldstat
fails. C<mac_mode> is always undef, as the framework has no mode of its
own.

    System::InvAndConf::Host::Inventory::Host::backends::FreeBSD->security;
    # { mac => 'mac', mac_mode => undef, mac_profiles => 2, raw => { mac_modules => 'mac_ntpd,mac_portacl' } }

=cut

sub security {
	my %security = ( mac => undef, mac_mode => undef, mac_profiles => undef, raw => {} );

	my $kldstat = System::InvAndConf::Util::run_command( 'kldstat', '-v' );
	return \%security if !defined($kldstat);

	my @modules = mac_modules($kldstat);
	$security{mac} = 'none';
	if (@modules) {
		$security{mac}              = 'mac';
		$security{mac_profiles}     = scalar(@modules);
		$security{raw}{mac_modules} = join( ',', @modules );
	}

	return \%security;
} ## end sub security

=head2 mac_modules

Takes C<kldstat -v> output and returns the C<mac_*> modules loaded,
sorted, from the file names without C<.ko> and the module names each
file holds, so one built into the kernel counts too.

    mac_modules($output);    # ( 'mac_ntpd', 'mac_portacl' )

=cut

sub mac_modules {
	my ($text) = @_;

	my %modules;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		# A file line, such as " 2    1 0xffffffff82140000     3d58 mac_ntpd.ko (/boot/kernel/mac_ntpd.ko)".
		if ( $line =~ /\A\s*[0-9]+\s+[0-9]+\s+0x[0-9a-fA-F]+\s+[0-9a-fA-F]+\s+(\S+)/ ) {
			my $file = $1;
			$file =~ s/\.ko\z//;
			$modules{$file} = 1 if $file =~ /\Amac_/;
			next;
		}
		# A module line under a file, such as "   35 mac_ntpd" or "   13 pci/em".
		if ( $line =~ /\A\s+[0-9]+\s+(\S+)\s*\z/ ) {
			my $name = basename($1);
			$modules{$name} = 1 if $name =~ /\Amac_/;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return sort( keys(%modules) );
} ## end sub mac_modules

=head2 identity

See L<System::InvAndConf::Host::Inventory::Host/identity>.

=cut

sub identity {
	my ($class) = @_;

	my @uname  = POSIX::uname();
	my $kernel = $uname[2];

	return { os => 'freebsd', os_release => $class->os_release, kernel => $kernel };
}

=head2 os_release

Returns C<FreeBSD $version> from C<freebsd-version -u>, or the
C<PRETTY_NAME> from os-release if that fails, or undef.

    System::InvAndConf::Host::Inventory::Host::backends::FreeBSD->os_release;    # 'FreeBSD 14.3-RELEASE-p4'

=cut

sub os_release {
	my ($class) = @_;

	my $version = $class->userland_version;
	return 'FreeBSD ' . $version if defined($version);

	return System::InvAndConf::OSRelease::pretty_name( System::InvAndConf::OSRelease::read_os_release() );
}

=head2 distro_version

Returns the version from C<freebsd-version -u>, or the C<VERSION_ID>
from os-release if that fails, or undef.

    System::InvAndConf::Host::Inventory::Host::backends::FreeBSD->distro_version;    # '14.3-RELEASE-p4'

=cut

sub distro_version {
	my ($class) = @_;

	my $version = $class->userland_version;
	return $version if defined($version);

	return System::InvAndConf::OSRelease::distro_version( System::InvAndConf::OSRelease::read_os_release() );
}

=head2 userland_version

Returns the userland version from C<freebsd-version -u>, such as
C<14.3-RELEASE-p4>, or undef if it can not be run or prints nothing.

    System::InvAndConf::Host::Inventory::Host::backends::FreeBSD->userland_version;

=cut

sub userland_version {
	my $version = System::InvAndConf::Util::run_command( 'freebsd-version', '-u' );
	return undef if !defined($version);
	$version =~ s/\s+\z//;
	return undef if $version eq '';

	return $version;
}

=head2 virtualization

Returns a hash ref with C<virtualization_type> and C<virtualization>.
Empty if not in a jail and C<kern.vm_guest> can not be read.

    System::InvAndConf::Host::Inventory::Host::backends::FreeBSD->virtualization;
    # { virtualization_type => 'container', virtualization => 'jail' }

=cut

sub virtualization {
	my $jailed = System::InvAndConf::Sysctl::sysctl('security.jail.jailed');
	if ( defined($jailed) && $jailed eq '1' ) {
		return { virtualization_type => 'container', virtualization => 'jail' };
	}

	my $guest = System::InvAndConf::Sysctl::sysctl('kern.vm_guest');
	return {} if !defined($guest);

	return vm_guest_virtualization($guest);
} ## end sub virtualization

=head2 reboot_required

Returns 1 if the installed and running kernels differ, 0 if not, or
undef if either can not be found.

=cut

sub reboot_required {
	return kernels_differ(
		System::InvAndConf::Util::run_command( 'freebsd-version', '-k' ),
		System::InvAndConf::Util::run_command( 'freebsd-version', '-r' )
	);
}

=head2 vm_guest_virtualization

Turns a C<kern.vm_guest> value into C<virtualization_type> and
C<virtualization>, renaming them to match C<systemd-detect-virt> on
Linux, such as C<hv> to C<microsoft> and C<vbox> to C<oracle>.
C<generic> becomes C<unknown>.

    vm_guest_virtualization('hv');      # { virtualization_type => 'vm', virtualization => 'microsoft' }
    vm_guest_virtualization('none');    # { virtualization_type => 'none', virtualization => 'none' }

=cut

sub vm_guest_virtualization {
	my ($guest) = @_;

	return { virtualization_type => 'none', virtualization => 'none' } if $guest eq 'none';
	my %names = ( hv => 'microsoft', vbox => 'oracle', generic => 'unknown' );

	return { virtualization_type => 'vm', virtualization => $names{$guest} // $guest };
}

=head2 kernels_differ

Compares the installed and running kernel versions, as from
C<freebsd-version -k> and C<-r>. Returns 1 if they differ, 0 if not, or
undef if either is undef or empty.

    kernels_differ( "14.3-RELEASE-p4\n", "14.3-RELEASE-p3\n" );    # 1

=cut

sub kernels_differ {
	my ( $installed, $running ) = @_;

	return undef if !defined($installed);
	return undef if !defined($running);
	$installed =~ s/\A\s+|\s+\z//g;
	$running   =~ s/\A\s+|\s+\z//g;
	return undef if $installed eq '';
	return undef if $running eq '';

	return 0 if $installed eq $running;
	return 1;
} ## end sub kernels_differ

=head2 parse_kenv

Parses C<kenv> output, lines of C<name="value">, into a hash ref.

    parse_kenv(qq{smbios.system.maker="LENOVO"\n});    # { 'smbios.system.maker' => 'LENOVO' }

=cut

sub parse_kenv {
	my ($text) = @_;

	my %kenv;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A([^=]+)="(.*)"\z/ ) {
			$kenv{$1} = $2;
		}
	}

	return \%kenv;
} ## end sub parse_kenv

1;
