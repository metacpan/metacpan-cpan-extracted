package System::InvAndConf::Firmware::Inventory::Firmware::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                           qw(-no_match_vars);
use File::Basename                                    qw(basename);
use JSON                                              qw(decode_json);
use System::InvAndConf::Area                          qw();
use System::InvAndConf::Util                          qw();
use System::InvAndConf::Firmware::Inventory::Firmware qw();

=head1 NAME

System::InvAndConf::Firmware::Inventory::Firmware::backends::Linux - Linux device, BIOS, and BMC firmware

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# devlink running versions that hold the firmware version, first found
# wins.
our @DEVLINK_FIRMWARE_KEYS = qw(fw.version fw fw.mgmt fw.bundle_id);

=head1 DESCRIPTION

- NICs :: C<ethtool -i> for each, if installed. For those it gives no
firmware for, or without it, C<devlink -j dev info>, which only drivers
with devlink support answer, such as mlx5, ice, bnxt, and nfp, matched
by PCI address.

- GPUs :: C<vbios_version> under the PCI device in sysfs, from amdgpu,
then for NVIDIA's driver, the C<Video BIOS> in
C</proc/driver/nvidia/gpus/ADDRESS/information> and the version in
C</proc/driver/nvidia/version>, then C<nvidia-smi>. Intel and nouveau
give no video BIOS version.

- Storage controllers :: See
L<System::InvAndConf::Firmware::Inventory::Firmware/storage_items>, with
the driver version from C</sys/module/DRIVER/version>.

- BIOS :: C<host.system> in C<collected>, else
C</sys/class/dmi/id/bios_vendor>, C<bios_version>, and C<bios_date>.

- BMC :: See L<System::InvAndConf::Firmware::Inventory::Firmware/bmc_item>.

- TPM :: For a TPM 1.2, the C<caps> sysfs gives, see L</tpm>, and for a
TPM 2.0, C<tpm2_getcap>, see
L<System::InvAndConf::Firmware::Inventory::Firmware/tpm2_info>.

- ME :: See L</me_item>.

Paths go through L<System::InvAndConf::Util/root_path>, for tests.

=head1 METHODS

=head2 collect

Returns an array ref of firmware items, see
L<System::InvAndConf::Firmware::Inventory::Firmware>. Dies if the network interfaces or PCI
devices can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my ( $interfaces, $pci_devices ) = System::InvAndConf::Firmware::Inventory::Firmware::sources(%opts);

	my $have_ethtool = defined( System::InvAndConf::Util::find_in_path('ethtool') );
	my $devlink;
	my @nics;
	foreach my $interface ( @{$interfaces} ) {
		my $nic = System::InvAndConf::Firmware::Inventory::Firmware::nic_item($interface);
		if ($have_ethtool) {
			my $info = parse_ethtool( System::InvAndConf::Util::run_command( 'ethtool', '-i', $interface->{name} ) );
			$nic->{driver}             = $info->{driver} // $nic->{driver};
			$nic->{driver_version}     = $info->{version};
			$nic->{firmware}           = $info->{'firmware-version'};
			$nic->{raw}{expansion_rom} = $info->{'expansion-rom-version'};
		}
		if ( !defined( $nic->{firmware} ) && defined( $interface->{pci_address} ) ) {
			$devlink //= parse_devlink( System::InvAndConf::Util::run_command( 'devlink', '-j', 'dev', 'info' ) );
			my $info = $devlink->{ $interface->{pci_address} };
			if ( defined($info) ) {
				$nic->{firmware} = devlink_firmware( $info->{running} );
				$nic->{raw}{versions} = $info->{running};
			}
		}
		push( @nics, $nic );
	} ## end foreach my $interface ( @{$interfaces} )

	my $gpus = System::InvAndConf::Firmware::Inventory::Firmware::gpu_items($pci_devices);
	foreach my $gpu ( @{$gpus} ) {
		my $address = $gpu->{pci_address};
		$gpu->{firmware} = System::InvAndConf::Util::read_root( '/sys/bus/pci/devices/' . $address . '/vbios_version' );
		my $information
			= System::InvAndConf::Util::read_root( '/proc/driver/nvidia/gpus/' . $address . '/information' );
		if ( defined($information) ) {
			$gpu->{firmware} //= parse_nvidia_vbios($information);
			$gpu->{driver_version}
				= parse_nvidia_version( System::InvAndConf::Util::read_root('/proc/driver/nvidia/version') );
		}
	} ## end foreach my $gpu ( @{$gpus} )
	System::InvAndConf::Firmware::Inventory::Firmware::add_nvidia_smi($gpus);

	my $storage = System::InvAndConf::Firmware::Inventory::Firmware::storage_items(%opts);
	foreach my $controller ( @{$storage} ) {
		next if !defined( $controller->{driver} );
		$controller->{driver_version}
			= System::InvAndConf::Util::read_root( '/sys/module/' . $controller->{driver} . '/version' );
	}

	my $system = System::InvAndConf::Area::found( $opts{collected}, 'host.system' ) // bios();
	my @others = grep { defined($_) } (
		System::InvAndConf::Firmware::Inventory::Firmware::bios_item($system),
		System::InvAndConf::Firmware::Inventory::Firmware::bmc_item(%opts),
		System::InvAndConf::Firmware::Inventory::Firmware::tpm_item( tpm() ),
		me_item(),
	);

	return System::InvAndConf::Firmware::Inventory::Firmware::finish( [ @nics, @{$gpus}, @{$storage}, @others ],
		$pci_devices, $opts{kernel} );
} ## end sub collect

=head2 bios

Returns a hash ref of C<bios_vendor>, C<bios_version>, and C<bios_date>
from C</sys/class/dmi/id>, as C<host.system> has them, each undef if
not there.

    bios();    # { bios_vendor => 'Dell Inc.', bios_version => '2.19.0', bios_date => '03/07/2024' }

=cut

sub bios {
	my %bios;
	foreach my $field (qw(bios_vendor bios_version bios_date)) {
		$bios{$field} = System::InvAndConf::Util::read_root( '/sys/class/dmi/id/' . $field );
	}

	return \%bios;
}

=head2 tpm

Returns what can be read of the first TPM, C</sys/class/tpm/tpm0>, as a
hash ref for L<System::InvAndConf::Firmware::Inventory::Firmware/tpm_item>,
or undef if there is none or nothing could be read. Only a TPM 1.2 has
C<caps>, under the TPM or its device, by kernel, see L</parse_tpm12_caps>.
A TPM 2.0 is asked via C</dev/tpmrm0>, the kernel's resource manager, or
C</dev/tpm0> on kernels without one, see
L<System::InvAndConf::Firmware::Inventory::Firmware/tpm2_info>.

    tpm();    # { manufacturer_id => 'STM', firmware => '13.12', tcg_version => '1.2' }

=cut

sub tpm {
	my $tpm_dir = '/sys/class/tpm/tpm0';
	return undef if !-d System::InvAndConf::Util::root_path($tpm_dir);

	my $caps = System::InvAndConf::Util::read_root( $tpm_dir . '/caps' )
		// System::InvAndConf::Util::read_root( $tpm_dir . '/device/caps' );
	return parse_tpm12_caps($caps) if defined($caps);

	my $device = -e System::InvAndConf::Util::root_path('/dev/tpmrm0') ? '/dev/tpmrm0' : '/dev/tpm0';

	return System::InvAndConf::Firmware::Inventory::Firmware::tpm2_info($device);
} ## end sub tpm

=head2 parse_tpm12_caps

Parses the C<caps> of a TPM 1.2 into a hash ref of C<manufacturer_id>,
such as C<STM>, C<firmware>, and C<tcg_version>. Returns undef if it
has no manufacturer.

    parse_tpm12_caps("Manufacturer: 0x53544d20\nTCG version: 1.2\nFirmware version: 13.12\n");
    # { manufacturer_id => 'STM', firmware => '13.12', tcg_version => '1.2' }

=cut

sub parse_tpm12_caps {
	my ($text) = @_;

	my %caps;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$caps{$1} = $2 if $line =~ /\A([^:]+):\s*(.*?)\s*\z/;
	}
	return undef if ( $caps{Manufacturer} // '' ) !~ /\A0x([0-9a-fA-F]{1,8})\z/;
	my $manufacturer_id = System::InvAndConf::Firmware::Inventory::Firmware::tpm_string( hex($1) ) =~ s/\A\s+|\s+\z//gr;

	return {
		manufacturer_id => $manufacturer_id,
		firmware        => $caps{'Firmware version'},
		tcg_version     => $caps{'TCG version'},
	};
} ## end sub parse_tpm12_caps

=head2 me_item

Returns the Intel Management Engine item, or undef if there is none, or
its version can not be read. Its C<fw_ver>, under C</sys/class/mei>, is
the C<mei_me> driver's, as Intel's discrete GPUs have an MEI device of
their own, on C<mei_gsc>. C<fw_ver> has a line for each firmware part,
such as C<0:16.1.25.1885>, the platform then the version, the first
being the running ME firmware. Many servers hide the ME from the OS, in
which case there is none.

C<firmware> is the first version, and C<raw> has C<versions>, all of
them, without the platform. The vendor and model come from the PCI
device.

    me_item();
    # { kind => 'me', device => 'me', pci_address => '0000:00:16.0', driver => 'mei_me', firmware => '16.1.25.1885',
    #   raw => { versions => [ '16.1.25.1885', '16.1.25.1885', '16.0.15.1518' ] }, ... }

=cut

sub me_item {
	foreach my $mei_dir ( sort( glob( System::InvAndConf::Util::root_path('/sys/class/mei/mei*') ) ) ) {
		my $driver = readlink( $mei_dir . '/device/driver' );
		next if !defined($driver) || basename($driver) ne 'mei_me';
		my @versions = map { s/\A[0-9]+://r } grep { /\A[0-9]+:[0-9.]+\z/ }
			split( /\n/, System::InvAndConf::Util::read_text( $mei_dir . '/fw_ver' ) // '' );
		next if !@versions;
		my $device = readlink( $mei_dir . '/device' );

		return {
			kind           => 'me',
			device         => 'me',
			pci_address    => ( defined($device) ? basename($device) : undef ),
			driver         => 'mei_me',
			driver_version => undef,
			firmware       => $versions[0],
			raw            => { versions => \@versions },
		};
	} ## end foreach my $mei_dir ( sort( glob( System::InvAndConf::Util::root_path...)))

	return undef;
} ## end sub me_item

=head2 parse_ethtool

Parses C<ethtool -i> into a hash ref of its fields, such as C<driver>,
C<version>, C<firmware-version>, and C<expansion-rom-version>, empty
ones left out.

    parse_ethtool("driver: igb\nversion: 6.12.48\nfirmware-version: 3.25, 0x800005d0\n");
    # { driver => 'igb', version => '6.12.48', 'firmware-version' => '3.25, 0x800005d0' }

=cut

sub parse_ethtool {
	my ($text) = @_;

	my %info;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A([a-z\-]+):\s*(.*?)\s*\z/;
		my ( $name, $value ) = ( $1, $2 );
		next if $value eq '' || $value eq 'N/A';
		$info{$name} = $value;
	}

	return \%info;
} ## end sub parse_ethtool

=head2 parse_devlink

Parses C<devlink -j dev info> into a hash ref of PCI addresses to hash
refs of C<driver> and C<running>, its running versions. Devices not on
PCI are left out. Returns an empty hash ref if the text is not JSON.

    parse_devlink('{"info":{"pci/0000:3b:00.0":{"driver":"ice","versions":{"running":{"fw.mgmt":"7.3.4"}}}}}');
    # { '0000:3b:00.0' => { driver => 'ice', running => { 'fw.mgmt' => '7.3.4' } } }

=cut

sub parse_devlink {
	my ($text) = @_;

	my $data = eval { decode_json( $text // '' ) };
	return {} if ref($data) ne 'HASH' || ref( $data->{info} ) ne 'HASH';

	my %devices;
	foreach my $handle ( keys( %{ $data->{info} } ) ) {
		next if $handle !~ m{\Apci/([0-9a-fA-F:.]+)\z};
		my $address = lc($1);
		my $info    = $data->{info}{$handle};
		next if ref($info) ne 'HASH';
		my $running = ref( $info->{versions} ) eq 'HASH' ? $info->{versions}{running} : undef;
		$devices{$address} = { driver => $info->{driver}, running => ( ref($running) eq 'HASH' ? $running : {} ) };
	}

	return \%devices;
} ## end sub parse_devlink

=head2 devlink_firmware

Takes devlink's running versions and returns the firmware version, the
first of C<@DEVLINK_FIRMWARE_KEYS> there, or undef.

    devlink_firmware( { 'fw.mgmt' => '7.3.4', 'fw.undi' => '1.3429.0' } );    # '7.3.4'

=cut

sub devlink_firmware {
	my ($running) = @_;

	foreach my $key (@DEVLINK_FIRMWARE_KEYS) {
		return $running->{$key} if defined( $running->{$key} ) && $running->{$key} ne '';
	}

	return undef;
}

=head2 parse_nvidia_vbios

Takes C</proc/driver/nvidia/gpus/ADDRESS/information> and returns its
C<Video BIOS>, or undef.

    parse_nvidia_vbios("Model: \t\t NVIDIA GeForce RTX 3060\nVideo BIOS: \t 94.06.2f.00.9a\n");    # '94.06.2f.00.9a'

=cut

sub parse_nvidia_vbios {
	my ($text) = @_;

	return undef if ( $text // '' ) !~ /^Video BIOS:\s*(\S.*?)\s*$/m;
	my $vbios = $1;
	# Shown as ??.??.??.??.?? when it can not be read.
	return undef if $vbios =~ /\A[?.]+\z/;

	return $vbios;
} ## end sub parse_nvidia_vbios

=head2 parse_nvidia_version

Takes C</proc/driver/nvidia/version> and returns the driver version, from
the proprietary or open kernel module, or undef.

    parse_nvidia_version("NVRM version: NVIDIA UNIX x86_64 Kernel Module  550.54.14  Thu Feb 22 01:44:30 UTC 2024\n");
    # '550.54.14'

=cut

sub parse_nvidia_version {
	my ($text) = @_;

	return $1 if ( $text // '' ) =~ /Kernel Module(?:\s+for\s+\S+)?\s+([0-9][0-9.]*)/;

	return undef;
}

1;
