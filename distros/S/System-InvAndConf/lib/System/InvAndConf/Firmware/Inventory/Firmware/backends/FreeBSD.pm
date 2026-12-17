package System::InvAndConf::Firmware::Inventory::Firmware::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                      qw(-no_match_vars);
use System::InvAndConf::Area                                     qw();
use System::InvAndConf::Sysctl                                   qw();
use System::InvAndConf::Util                                     qw();
use System::InvAndConf::Host::Inventory::Host::backends::FreeBSD qw();
use System::InvAndConf::Firmware::Inventory::Firmware            qw();

=head1 NAME

System::InvAndConf::Firmware::Inventory::Firmware::backends::FreeBSD - FreeBSD device, BIOS, and BMC firmware

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Sysctls under a NIC, or its parent, that hold its firmware version,
# first found wins.
our @FIRMWARE_SYSCTLS = qw(fw_version firmware_version fw_ver ver.hwrm_fw_ver ver.fw_ver);

=head1 DESCRIPTION

- NICs :: The driver's sysctls, C<dev.DRIVER.UNIT.fw_version> and the
like, as in C<@FIRMWARE_SYSCTLS>, on the interface and then its
parent, as cxgbe has it on its nexus, C<t5nex0> or C<t6nex0>. The
driver version is from C<%desc>, if it says.

- GPUs :: C<nvidia-smi> for NVIDIA ones, if installed. Others give no
video BIOS version.

- Storage controllers :: See
L<System::InvAndConf::Firmware::Inventory::Firmware/storage_items>.

- BIOS :: C<host.system> in C<collected>, else the C<smbios.bios.*>
kenv variables.

- BMC :: See L<System::InvAndConf::Firmware::Inventory::Firmware/bmc_item>.

- TPM :: A TPM 2.0, via C</dev/tpm0> and C<tpm2_getcap>, see
L<System::InvAndConf::Firmware::Inventory::Firmware/tpm2_info>. A TPM 1.2
says nothing of itself to FreeBSD, so is left out.

- ME :: Left out, as FreeBSD has no MEI driver.

=head1 METHODS

=head2 collect

Returns an array ref of firmware items, see
L<System::InvAndConf::Firmware::Inventory::Firmware>. Dies if the network interfaces or PCI
devices can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my ( $interfaces, $pci_devices ) = System::InvAndConf::Firmware::Inventory::Firmware::sources(%opts);

	my @nics;
	foreach my $interface ( @{$interfaces} ) {
		my $nic   = System::InvAndConf::Firmware::Inventory::Firmware::nic_item($interface);
		my $found = versions( $interface->{name} );
		$nic->{firmware}       = $found->{firmware};
		$nic->{driver_version} = $found->{driver_version};
		push( @nics, $nic );
	}

	my $gpus = System::InvAndConf::Firmware::Inventory::Firmware::gpu_items($pci_devices);
	System::InvAndConf::Firmware::Inventory::Firmware::add_nvidia_smi($gpus);

	my $storage = System::InvAndConf::Firmware::Inventory::Firmware::storage_items(%opts);
	my $system  = System::InvAndConf::Area::found( $opts{collected}, 'host.system' ) // bios();
	my @others  = grep { defined($_) } (
		System::InvAndConf::Firmware::Inventory::Firmware::bios_item($system),
		System::InvAndConf::Firmware::Inventory::Firmware::bmc_item(%opts),
		System::InvAndConf::Firmware::Inventory::Firmware::tpm_item(
			-e System::InvAndConf::Util::root_path('/dev/tpm0')
			? System::InvAndConf::Firmware::Inventory::Firmware::tpm2_info('/dev/tpm0')
			: undef
		),
	);

	return System::InvAndConf::Firmware::Inventory::Firmware::finish( [ @nics, @{$gpus}, @{$storage}, @others ],
		$pci_devices, $opts{kernel} );
} ## end sub collect

=head2 bios

Returns a hash ref of C<bios_vendor>, C<bios_version>, and C<bios_date>
from the C<smbios.bios.vendor>, C<smbios.bios.version>, and
C<smbios.bios.reldate> kenv variables, as C<host.system> has them, each
undef if not there.

    bios();    # { bios_vendor => 'Dell Inc.', bios_version => '2.19.0', bios_date => '03/07/2024' }

=cut

sub bios {
	my $kenv = System::InvAndConf::Host::Inventory::Host::backends::FreeBSD::parse_kenv(
		System::InvAndConf::Util::run_command('kenv') );

	return {
		bios_vendor  => $kenv->{'smbios.bios.vendor'},
		bios_version => $kenv->{'smbios.bios.version'},
		bios_date    => $kenv->{'smbios.bios.reldate'},
	};
} ## end sub bios

=head2 versions

Returns a hash ref of C<firmware> and C<driver_version> for an
interface, such as C<ix0>, from its sysctls, either undef if not found.

    versions('ixl0');    # { firmware => 'fw 8.84.66032 api 1.15 nvm 8.40', driver_version => undef }

=cut

sub versions {
	my ($name) = @_;

	my %found = ( firmware => undef, driver_version => undef );
	return \%found if !defined($name) || $name !~ /\A([a-z_][a-z0-9_]*?)([0-9]+)\z/;
	my @prefixes = ( 'dev.' . $1 . '.' . $2 . '.' );

	my $parent = System::InvAndConf::Sysctl::sysctl( $prefixes[0] . '%parent' ) // '';
	if ( $parent =~ /\A([a-z_][a-z0-9_]*?)([0-9]+)\z/ && $parent !~ /\A(?:pci|pcib|nexus)[0-9]/ ) {
		push( @prefixes, 'dev.' . $1 . '.' . $2 . '.' );
	}

PREFIX: foreach my $prefix (@prefixes) {
		foreach my $sysctl (@FIRMWARE_SYSCTLS) {
			my $value = System::InvAndConf::Sysctl::sysctl( $prefix . $sysctl );
			next if !defined($value);
			$found{firmware} = $value;
			last PREFIX;
		}
	}

	$found{driver_version} = parse_desc_version( System::InvAndConf::Sysctl::sysctl( $prefixes[0] . '%desc' ) );

	return \%found;
} ## end sub versions

=head2 parse_desc_version

Takes a device's C<%desc> and returns the driver version at its end, as
some drivers put it there, or undef.

    parse_desc_version('Intel(R) PRO/10GbE PCI-Express Network Driver, Version - 3.3.14');    # '3.3.14'

=cut

sub parse_desc_version {
	my ($desc) = @_;

	return $1 if ( $desc // '' ) =~ /\bVersion\s*-?\s*v?([0-9][0-9A-Za-z.\-_]*)\s*\z/i;

	return undef;
}

1;
