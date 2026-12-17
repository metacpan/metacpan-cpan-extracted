package System::InvAndConf::Firmware::Inventory::Firmware;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                    qw(-no_match_vars);
use POSIX                                                      qw();
use System::InvAndConf::Area                                   qw();
use System::InvAndConf::Util                                   qw();
use System::InvAndConf::BMC::Detect                            qw();
use System::InvAndConf::BMC::IPMItool                          qw();
use System::InvAndConf::Network::Inventory::Links              qw();
use System::InvAndConf::PCI::Inventory::PCI                    qw();
use System::InvAndConf::Storage::Inventory::StorageControllers qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Firmware::Inventory::Firmware - firmware and driver versions of devices, the BIOS, and the BMC

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# NVIDIA's PCI vendor ID.
our $NVIDIA = '10de';

# TPM manufacturer IDs, as in the TCG vendor ID registry, to their names.
# One not here is given as its ID.
our %TPM_VENDORS = (
	AMD  => 'AMD',
	ATML => 'Atmel',
	BRCM => 'Broadcom',
	GOOG => 'Google',
	HPE  => 'HPE',
	IBM  => 'IBM',
	IFX  => 'Infineon',
	INTC => 'Intel',
	LEN  => 'Lenovo',
	MSFT => 'Microsoft',
	NSM  => 'National Semiconductor',
	NTC  => 'Nuvoton',
	NTZ  => 'Nationz',
	QCOM => 'Qualcomm',
	ROCC => 'Fuzhou Rockchip',
	SMSC => 'SMSC',
	SMSN => 'Samsung',
	SNS  => 'Sinosun',
	STM  => 'STMicroelectronics',
	TXN  => 'Texas Instruments',
	WEC  => 'Winbond',
);

=head1 SYNOPSIS

    use System::InvAndConf::Firmware::Inventory::Firmware;

    my $components = System::InvAndConf::Firmware::Inventory::Firmware->collect;

=head1 DESCRIPTION

Collects an array ref, sorted by kind then device, of hash refs, one
for each of...

- The physical NICs, as from L<System::InvAndConf::Network::Inventory::Links>,
except for SR-IOV VFs, which share their physical function's firmware.

- The GPUs, the PCI devices of class C<03>, except for VFs.

- The storage controllers, RAID cards and HBAs, see L</storage_items>.

- The BIOS, see L</bios_item>.

- The BMC, see L</bmc_item>.

- The TPM, see L</tpm_item>.

- The Intel Management Engine, on Linux, see
L<System::InvAndConf::Firmware::Inventory::Firmware::backends::Linux/me_item>.

One with neither a firmware nor a driver version, such as a NIC on an
in-tree Linux driver that gives no firmware version, is left out, but
for a BMC that can not be read.
Each has...

- kind :: C<nic>, C<gpu>, C<storage>, C<bios>, C<bmc>, C<tpm>, or C<me>.

- device :: The interface name for NICs. The PCI address for GPUs and
storage controllers, as card and SCSI host numbers can change from boot
to boot. The kind for the others, as there is only one of each.

- pci_address :: Or undef.

- vendor, model :: Those the item knows, else the PCI vendor and device
names, if known.

- driver :: Such as C<igb>, C<amdgpu>, or C<mpt3sas>.

- driver_version :: Or undef. One that is the kernel release, as
in-tree Linux drivers give, is left out, as it says nothing more and
would change with each kernel.

- firmware :: The NIC firmware, GPU video BIOS, storage controller
firmware, BIOS, BMC, TPM, or ME firmware version, or undef.

- raw :: Hash ref of extras. For NICs, C<expansion_rom>, from ethtool,
and C<versions>, the running versions devlink gives. For the others,
see their functions.

Disk firmware is in L<System::InvAndConf::Storage::Inventory::BlockDevices>
and L<System::InvAndConf::Storage::Inventory::RAID>, as there can be
hundreds of disks. CPU microcode is in L<System::InvAndConf::CPU::Inventory::CPUs>.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Firmware::Inventory::Firmware::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Firmware::Inventory::Firmware::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>. Also takes...

- kernel :: The running kernel's release, such as C<6.12.48+deb13-amd64>.
A driver version that is just this, as in-tree Linux drivers give, says
nothing about the driver and changes with every kernel, so it is
reported as undef. Default :: from C<uname -r>

- container :: 1 or 0, to say if in a jail or container instead of
finding out, for tests.

- timeout :: Seconds C<ipmitool mc info> may take, when the BMC is not
in C<collected>, see L</bmc_item>. Default :: 30

- bmc :: 0 to leave the BMC out, neither taking it from C<collected> nor
probing for it, as when the BMC is not wanted or ipmitool hangs on it.
Default :: 1, or 0 if C<bmc> is in C<skip>, the list of paths not to
collect

Returns undef in a jail or container, see L</in_container>, as the
devices seen there are the host's.

Dies if the network interfaces or PCI devices can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if in_container(%opts);

	return $class->SUPER::collect(%opts);
}

=head1 FUNCTIONS

Shared by the backends.

=head2 in_container

Returns 1 if running in a jail or container, else 0. Uses the
C<virtualization_type> of C<host.system> in C<collected>, the report
so far, if there, else on FreeBSD C<security.jail.jailed>, and on Linux
L<System::InvAndConf::Host::Inventory::Host::backends::Linux/virtualization>.

Takes C<os>, C<collected>, and C<container>, which if given is returned
instead, for tests.

    in_container( collected => { host => { system => { virtualization_type => 'container' } } } );    # 1

=cut

sub in_container {
	my (%opts) = @_;

	return $opts{container} ? 1 : 0 if defined( $opts{container} );
	my $host = System::InvAndConf::Area::found( $opts{collected}, 'host.system' );
	if ( ref($host) eq 'HASH' && defined( $host->{virtualization_type} ) ) {
		return $host->{virtualization_type} eq 'container' ? 1 : 0;
	}
	my $os = $opts{os} // $OSNAME;
	if ( $os eq 'freebsd' ) {
		require System::InvAndConf::Sysctl;
		return System::InvAndConf::Sysctl::jailed();
	}
	return 0 if $os ne 'linux';
	require System::InvAndConf::Host::Inventory::Host::backends::Linux;
	my $virtualization = System::InvAndConf::Host::Inventory::Host::backends::Linux->virtualization;

	return ( ( $virtualization->{virtualization_type} // '' ) eq 'container' ) ? 1 : 0;
} ## end sub in_container

=head2 sources

Returns a list of the physical network interfaces, those of kind
C<physical> or with no C<kind>, and the PCI devices, both array refs, as from
L<System::InvAndConf::Network::Inventory::Links> and L<System::InvAndConf::PCI::Inventory::PCI>. Dies if
either can not be read. SR-IOV VFs, and the interfaces on them, are left
out.

Takes the options of L<System::InvAndConf::Type/backend>, and
C<collected>, the report so far, whose C<network.interfaces> and
C<pci.devices> are used if there, rather than finding them again.

    my ( $interfaces, $pci_devices ) = sources(%opts);

=cut

sub sources {
	my (%opts) = @_;

	my $interfaces = System::InvAndConf::Area::found( $opts{collected}, 'network.interfaces' );
	if ( ref($interfaces) ne 'ARRAY' ) {
		my $network = System::InvAndConf::Network::Inventory::Links->collect(%opts);
		$interfaces = $network->{interfaces} if ref($network) eq 'HASH';
	}
	die("network interfaces could not be read\n") if ref($interfaces) ne 'ARRAY';

	my $pci_devices = System::InvAndConf::Area::found( $opts{collected}, 'pci.devices' )
		// System::InvAndConf::PCI::Inventory::PCI->collect(%opts);
	die("PCI devices could not be read\n") if ref($pci_devices) ne 'ARRAY';

	# SR-IOV VFs share their physical function's firmware, and a card can
	# have dozens.
	my @functions = grep { !defined( $_->{physical_function} ) } @{$pci_devices};
	my %vf_address
		= map { $_->{address} => 1 } grep { defined( $_->{physical_function} ) } @{$pci_devices};
	my @physical = grep {
		( !defined( $_->{kind} ) || $_->{kind} eq 'physical' )
			&& !( defined( $_->{pci_address} ) && $vf_address{ $_->{pci_address} } )
	} @{$interfaces};

	return ( \@physical, \@functions );
} ## end sub sources

=head2 nic_item

Returns a NIC item for an interface, with what the interface already
says, C<driver_version> and C<firmware> undef.

    nic_item( { name => 'igb0', driver => 'igb', pci_address => '0000:03:00.0' } );
    # { kind => 'nic', device => 'igb0', pci_address => '0000:03:00.0', driver => 'igb', ... }

=cut

sub nic_item {
	my ($interface) = @_;

	return {
		kind           => 'nic',
		device         => $interface->{name},
		pci_address    => $interface->{pci_address},
		driver         => $interface->{driver},
		driver_version => undef,
		firmware       => undef,
		raw            => { expansion_rom => undef, versions => undef },
	};
} ## end sub nic_item

=head2 gpu_items

Returns an array ref of GPU items, one per PCI device of class C<03>,
with C<driver_version> and C<firmware> undef, and C<_vendor_id> for the
backends, removed by L</finish>.

    my $gpus = gpu_items($pci_devices);

=cut

sub gpu_items {
	my ($pci_devices) = @_;

	my @gpus;
	foreach my $device ( @{ $pci_devices // [] } ) {
		next if ( $device->{class_code} // '' ) !~ /\A03/;
		next if !defined( $device->{address} );
		push(
			@gpus,
			{
				kind           => 'gpu',
				device         => $device->{address},
				pci_address    => $device->{address},
				driver         => $device->{driver},
				driver_version => undef,
				firmware       => undef,
				raw            => {},
				_vendor_id     => $device->{vendor_id},
			}
		);
	} ## end foreach my $device ( @{ $pci_devices // [] } )

	return \@gpus;
} ## end sub gpu_items

=head2 storage_items

Returns an array ref of storage controller items, one per controller
with a PCI address. The controllers are from C<storage.controllers> in
C<collected>, if there, else L<System::InvAndConf::Storage::Inventory::StorageControllers>.
Empty if they can not be read.

The firmware is the RAID tool's, from C<storage.raid.controllers> in
C<collected>, where it read the controller, as for MegaRAID that is
the package build, which is what releases are named by, else the
driver's. RAID tools are not run here, as they are slow and some need
root, so without C<storage.raid> it is always the driver's. The model
is likewise the tool's, such as C<PERC H710 Mini>, else the
controller's.

C<driver_version> is undef, for the backend to fill in. C<raw> has...

- name :: Such as C<host2> or C<mpr0>.

- controller_kind :: As C<kind> of the controller, such as C<sas> or
C<raid>.

- bios_version :: The option ROM, where the driver gives it.

- driver_firmware :: The firmware as the driver gives it, which may be
worded differently to the tool's.

- tool :: The RAID tool C<firmware> is from, or undef.

Takes the options of L</collect>, of which C<collected> and C<os> are
used.

    my $storage = storage_items( collected => $collected );
    # [ { kind => 'storage', device => '0000:03:00.0', driver => 'mpt3sas', firmware => '16.00.12.00', ... } ]

=cut

sub storage_items {
	my (%opts) = @_;

	my $controllers = System::InvAndConf::Area::found( $opts{collected}, 'storage.controllers' )
		// System::InvAndConf::Storage::Inventory::StorageControllers->collect(%opts);
	return [] if ref($controllers) ne 'ARRAY';

	my %raid_by_address;
	my $raid_controllers = System::InvAndConf::Area::found( $opts{collected}, 'storage.raid.controllers' );
	foreach my $raid_controller ( @{ ref($raid_controllers) eq 'ARRAY' ? $raid_controllers : [] } ) {
		next if !defined( $raid_controller->{controller} );
		$raid_by_address{ $raid_controller->{controller} } = $raid_controller;
	}

	my @items;
	foreach my $controller ( @{$controllers} ) {
		my $address = $controller->{pci_address};
		next if !defined($address);
		my $raid_controller = $raid_by_address{$address} // {};
		push(
			@items,
			{
				kind           => 'storage',
				device         => $address,
				pci_address    => $address,
				model          => $raid_controller->{model} // $controller->{model},
				driver         => $controller->{driver},
				driver_version => undef,
				firmware       => $raid_controller->{firmware} // $controller->{firmware},
				raw            => {
					name            => $controller->{name},
					controller_kind => $controller->{kind},
					bios_version    => $controller->{bios_version},
					driver_firmware => $controller->{firmware},
					tool            => $raid_controller->{tool},
				},
			}
		);
	} ## end foreach my $controller ( @{$controllers} )

	return \@items;
} ## end sub storage_items

=head2 bios_item

Returns the BIOS item, or undef if there is no BIOS version, as on
hardware without SMBIOS. Takes a hash ref with C<bios_vendor>,
C<bios_version>, and C<bios_date>, as C<host.system> has them, which a
backend reads itself when that is not in C<collected>.

The item's C<vendor> is the BIOS vendor, C<firmware> its version, and
C<raw> has C<date>, the release date as SMBIOS gives it.

    bios_item( { bios_vendor => 'Dell Inc.', bios_version => '2.19.0', bios_date => '03/07/2024' } );
    # { kind => 'bios', device => 'bios', vendor => 'Dell Inc.', firmware => '2.19.0', raw => { date => '03/07/2024' }, ... }

=cut

sub bios_item {
	my ($system) = @_;

	return undef if ref($system) ne 'HASH' || !defined( $system->{bios_version} );

	return {
		kind           => 'bios',
		device         => 'bios',
		pci_address    => undef,
		vendor         => $system->{bios_vendor},
		model          => undef,
		driver         => undef,
		driver_version => undef,
		firmware       => $system->{bios_version},
		raw            => { date => $system->{bios_date} },
	};
} ## end sub bios_item

=head2 bmc_item

Returns the BMC item, or undef if there is no BMC or no telling,
or if C<bmc> is 0.

The BMC is C<bmc> in C<collected>, if there. Else it is found with
L<System::InvAndConf::BMC::Detect/detect> and, if ipmitool is
installed, read with L<System::InvAndConf::BMC::IPMItool/mc_info>
alone, not the LAN channels and users. A BMC that is there but can not
be read, as ipmitool is missing, its driver is not loaded, or not
running as root, still gives an item, with C<firmware> undef, so it
does not look removed.

The item's C<vendor> and C<model> are the manufacturer and product
names ipmitool gives, C<firmware> the firmware revision, and C<raw> has
C<aux_firmware>, where some vendors put their build number, and
C<ipmi_version>.

Takes the options of L</collect>, of which C<bmc>, C<collected>, C<os>,
and C<timeout> are used.

    bmc_item( collected => { bmc => { present => 1, firmware_revision => '1.71', ... } } );
    # { kind => 'bmc', device => 'bmc', firmware => '1.71', ... }

=cut

sub bmc_item {
	my (%opts) = @_;

	return undef if !( $opts{bmc} // !System::InvAndConf::Area::skipped( $opts{skip}, 'bmc' ) );

	my $bmc = System::InvAndConf::Area::found( $opts{collected}, 'bmc' );
	if ( ref($bmc) ne 'HASH' ) {
		$bmc = System::InvAndConf::BMC::Detect::detect(%opts);
		return undef if !defined($bmc);
		if (   $bmc->{present}
			&& defined( $bmc->{device} )
			&& defined( System::InvAndConf::Util::find_in_path('ipmitool') ) )
		{
			local $System::InvAndConf::Util::TIMEOUT = $opts{timeout} // 30;
			my $mc = eval { System::InvAndConf::BMC::IPMItool::mc_info() };
			$bmc = { %{$bmc}, %{$mc} } if ref($mc) eq 'HASH';
		}
	} ## end if ( ref($bmc) ne 'HASH' )
	return undef if !$bmc->{present};

	return {
		kind           => 'bmc',
		device         => 'bmc',
		pci_address    => undef,
		vendor         => $bmc->{manufacturer_name},
		model          => $bmc->{product_name},
		driver         => undef,
		driver_version => undef,
		firmware       => $bmc->{firmware_revision},
		raw            => { aux_firmware => $bmc->{aux_firmware}, ipmi_version => $bmc->{ipmi_version} },
	};
} ## end sub bmc_item

=head2 tpm_item

Returns the TPM item, or undef if nothing could be read of it, as there
is none, or it is a TPM 2.0 and C<tpm2_getcap> is not installed or can
not open it, as when not root or in the C<tss> group. Its presence and
version are in C<boot.firmware> and C<boot.summary> either way.

Takes a hash ref as from L</parse_tpm2_getcap>, or a backend's own
reading of a TPM 1.2, or undef. Its C<vendor> is the name in
C<%TPM_VENDORS> for C<manufacturer_id>, else that ID. C<raw> has all of
the hash ref but C<model> and C<firmware>.

    tpm_item( { manufacturer_id => 'IFX', model => 'SLB9670', firmware => '7.61', family => '2.0' } );
    # { kind => 'tpm', device => 'tpm', vendor => 'Infineon', model => 'SLB9670', firmware => '7.61', ... }

=cut

sub tpm_item {
	my ($tpm) = @_;

	return undef if ref($tpm) ne 'HASH' || !defined( $tpm->{manufacturer_id} );

	my %raw = %{$tpm};
	delete( @raw{qw(model firmware)} );

	return {
		kind           => 'tpm',
		device         => 'tpm',
		pci_address    => undef,
		vendor         => $TPM_VENDORS{ $tpm->{manufacturer_id} } // $tpm->{manufacturer_id},
		model          => $tpm->{model},
		driver         => undef,
		driver_version => undef,
		firmware       => $tpm->{firmware},
		raw            => \%raw,
	};
} ## end sub tpm_item

=head2 tpm2_info

Asks a TPM 2.0 what it is with C<tpm2_getcap properties-fixed>, opening
the device given directly, rather than through tpm2-abrmd, which is
seldom running. Returns a hash ref as from L</parse_tpm2_getcap>, or
undef if tpm2-tools is not installed or it fails. Takes the device, such
as C</dev/tpmrm0>.

    tpm2_info('/dev/tpmrm0');    # { manufacturer_id => 'IFX', model => 'SLB9670', firmware => '7.61', ... }

=cut

sub tpm2_info {
	my ($device) = @_;

	return undef if !defined( System::InvAndConf::Util::find_in_path('tpm2_getcap') );

	return parse_tpm2_getcap(
		System::InvAndConf::Util::run_command( 'tpm2_getcap', '-T', 'device:' . $device, 'properties-fixed' ) );
}

=head2 parse_tpm2_getcap

Parses C<tpm2_getcap properties-fixed>, as tpm2-tools 4 and later give
it, into a hash ref of...

- manufacturer_id :: Such as C<IFX> or C<NTC>, see C<%TPM_VENDORS>.

- model :: The vendor strings run together, such as C<SLB9670>, or
undef if empty.

- firmware :: The major and minor version, the two halves of
C<TPM2_PT_FIRMWARE_VERSION_1>, such as C<7.61>. What the second word
holds differs by vendor, so it is only in C<firmware_version_2>.

- family :: Such as C<2.0>.

- firmware_version_1, firmware_version_2 :: The two firmware words, as
eight hex digits.

Returns undef if it has no manufacturer, as when tpm2_getcap failed.

    parse_tpm2_getcap($text);
    # { manufacturer_id => 'IFX', model => 'SLB9670', firmware => '7.61', family => '2.0',
    #   firmware_version_1 => '0007003d', firmware_version_2 => '000ae100' }

=cut

sub parse_tpm2_getcap {
	my ($text) = @_;

	# Each property is its name on a line, then its raw value, and for
	# some a decoded value, on the lines after.
	my %raw_of;
	my $property;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A(TPM2?_PT_\w+):\s*\z/ ) {
			$property = $1;
		} elsif ( defined($property) && $line =~ /\A\s+raw:\s*(0x[0-9a-fA-F]+|[0-9]+)\s*\z/ ) {
			my $value = $1;
			$raw_of{$property} = $value =~ /\A0x/i ? hex($value) : $value + 0;
		}
	}
	return undef if !$raw_of{TPM2_PT_MANUFACTURER};

	my %tpm = (
		manufacturer_id    => tpm_string( $raw_of{TPM2_PT_MANUFACTURER} ),
		model              => join( '', map { tpm_string( $raw_of{ 'TPM2_PT_VENDOR_STRING_' . $_ } ) // '' } 1 .. 4 ),
		family             => tpm_string( $raw_of{TPM2_PT_FAMILY_INDICATOR} ),
		firmware           => undef,
		firmware_version_1 => undef,
		firmware_version_2 => undef,
	);
	# trimmed only now, as a vendor string may have a space in its middle
	foreach my $field (qw(manufacturer_id model family)) {
		$tpm{$field} =~ s/\A\s+|\s+\z//g if defined( $tpm{$field} );
		$tpm{$field} = undef             if defined( $tpm{$field} ) && $tpm{$field} eq '';
	}
	my $firmware_1 = $raw_of{TPM2_PT_FIRMWARE_VERSION_1};
	if ( defined($firmware_1) ) {
		$tpm{firmware}           = ( $firmware_1 >> 16 ) . '.' . ( $firmware_1 & 0xffff );
		$tpm{firmware_version_1} = sprintf( '%08x', $firmware_1 );
	}
	if ( defined( $raw_of{TPM2_PT_FIRMWARE_VERSION_2} ) ) {
		$tpm{firmware_version_2} = sprintf( '%08x', $raw_of{TPM2_PT_FIRMWARE_VERSION_2} );
	}

	return \%tpm;
} ## end sub parse_tpm2_getcap

=head2 tpm_string

Returns the four ASCII characters a TPM packs into a 32 bit number, as
for its manufacturer ID and vendor strings, with the NULs it pads with
removed, or undef if it is undef. Spaces are kept, as a vendor string
split over several numbers can have one in the middle, so callers trim
what they make of them.

    tpm_string(0x49465800);    # 'IFX'
    tpm_string(0x53544d20);    # 'STM '

=cut

sub tpm_string {
	my ($number) = @_;

	return undef if !defined($number);

	return pack( 'N', $number ) =~ s/\0//gr;
}

=head2 finish

Fills in C<vendor> and C<model>, where not already set, from the PCI
devices, drops driver versions that are the kernel release, removes
C<_vendor_id>, and returns the items sorted by kind then device. Items
then with neither C<firmware> nor C<driver_version> are left out, as
they say nothing, except for the BMC, see L</bmc_item>.

Takes the items, the PCI devices, and the kernel release, undef for
C<uname>'s.

    my $components = finish( [ @nics, @gpus ], $pci_devices, $opts{kernel} );

=cut

sub finish {
	my ( $items, $pci_devices, $kernel ) = @_;

	$kernel //= ( POSIX::uname() )[2];
	my %pci;
	foreach my $device ( @{ $pci_devices // [] } ) {
		$pci{ $device->{address} } = $device if defined( $device->{address} );
	}

	foreach my $item ( @{$items} ) {
		my $device = defined( $item->{pci_address} ) ? $pci{ $item->{pci_address} } : undef;
		$item->{vendor} //= defined($device) ? $device->{vendor_name} : undef;
		$item->{model} //= defined($device) ? $device->{device_name} : undef;
		if ( defined( $item->{driver_version} ) && $item->{driver_version} eq $kernel ) {
			$item->{driver_version} = undef;
		}
		delete( $item->{_vendor_id} );
	}

	return [
		sort { $a->{kind} cmp $b->{kind} || $a->{device} cmp $b->{device} }
		grep { $_->{kind} eq 'bmc' || defined( $_->{firmware} ) || defined( $_->{driver_version} ) } @{$items}
	];
} ## end sub finish

=head2 nvidia_smi

Asks C<nvidia-smi> for each GPU's video BIOS and driver version.
Returns a hash ref as from L</parse_nvidia_smi>, empty if it is not
installed or fails.

    nvidia_smi();    # { '0000:01:00.0' => { vbios => '94.02.71.00.0E', driver_version => '550.54.14' } }

=cut

sub nvidia_smi {
	return {} if !defined( System::InvAndConf::Util::find_in_path('nvidia-smi') );

	return parse_nvidia_smi(
		System::InvAndConf::Util::run_command(
			'nvidia-smi', '--query-gpu=pci.bus_id,vbios_version,driver_version',
			'--format=csv,noheader'
		)
	);
} ## end sub nvidia_smi

=head2 add_nvidia_smi

Fills in the firmware and driver version of NVIDIA GPUs without
firmware from L</nvidia_smi>, asking it once and only if there are any.
A GPU on C<vgapci>, as on FreeBSD, or without a driver, gets C<nvidia>
as its driver.

    add_nvidia_smi($gpus);

=cut

sub add_nvidia_smi {
	my ($gpus) = @_;

	my $smi;
	foreach my $gpu ( @{$gpus} ) {
		next if ( $gpu->{_vendor_id} // '' ) ne $NVIDIA || defined( $gpu->{firmware} );
		$smi //= nvidia_smi();
		my $found = $smi->{ $gpu->{pci_address} };
		next if !defined($found);
		$gpu->{firmware} = $found->{vbios};
		$gpu->{driver_version} //= $found->{driver_version};
		$gpu->{driver} = 'nvidia' if ( $gpu->{driver} // '' ) eq '' || $gpu->{driver} =~ /\Avgapci/;
	}

	return;
} ## end sub add_nvidia_smi

=head2 parse_nvidia_smi

Parses C<nvidia-smi --query-gpu=pci.bus_id,vbios_version,driver_version
--format=csv,noheader> into a hash ref of PCI addresses, in the
C<DDDD:BB:SS.F> form used elsewhere, to hash refs of C<vbios> and
C<driver_version>.

    parse_nvidia_smi("00000000:01:00.0, 94.02.71.00.0E, 550.54.14\n");
    # { '0000:01:00.0' => { vbios => '94.02.71.00.0E', driver_version => '550.54.14' } }

=cut

sub parse_nvidia_smi {
	my ($text) = @_;

	my %gpus;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my ( $bus_id, $vbios, $driver_version ) = map { s/\A\s+|\s+\z//gr } split( /,/, $line );
		next if !defined($bus_id) || $bus_id !~ /\A([0-9a-fA-F]+):([0-9a-fA-F]{2}):([0-9a-fA-F]{2})\.([0-7])\z/;
		# nvidia-smi gives the domain as 8 digits.
		my $address = lc( join( ':', substr( '0000' . $1, -4 ), $2, $3 ) . '.' . $4 );
		$gpus{$address} = {
			vbios => ( defined($vbios) && $vbios ne '' && $vbios ne '[N/A]' ? $vbios : undef ),
			driver_version => ( defined($driver_version) && $driver_version ne '' ? $driver_version : undef ),
		};
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%gpus;
} ## end sub parse_nvidia_smi

1;
