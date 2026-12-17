#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English    qw(-no_match_vars);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Test::More;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Firmware::Inventory::Firmware;
use System::InvAndConf::Firmware::Inventory::Firmware::backends::Linux;
use System::InvAndConf::Firmware::Inventory::Firmware::backends::FreeBSD;

no warnings qw(redefine once);

my $F      = 'System::InvAndConf::Firmware::Inventory::Firmware';
my $L      = 'System::InvAndConf::Firmware::Inventory::Firmware::backends::Linux';
my $B      = 'System::InvAndConf::Firmware::Inventory::Firmware::backends::FreeBSD';
my $kernel = '6.12.48+deb13-amd64';

# Reads a fixture from t/data.
my $fixture = sub {
	my ($name) = @_;
	open( my $fh, '<', 't/data/firmware-' . $name ) or die($OS_ERROR);
	local $INPUT_RECORD_SEPARATOR;
	return <$fh>;
};

# Makes a fake root holding the files given.
my $fake_root = sub {
	my ($files) = @_;
	my $root = tempdir( CLEANUP => 1 );
	foreach my $path ( keys( %{$files} ) ) {
		( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
		make_path($dir);
		open( my $fh, '>', $root . $path ) or die($OS_ERROR);
		print $fh $files->{$path};
		close($fh);
	}
	return $root;
}; ## end $fake_root = sub

# parsers
is_deeply(
	$L->can('parse_ethtool')->( $fixture->('ethtool-igb.txt') ),
	{
		driver                   => 'igb',
		version                  => $kernel,
		'firmware-version'       => '3.25, 0x800005d0',
		'bus-info'               => '0000:03:00.0',
		'supports-statistics'    => 'yes',
		'supports-test'          => 'yes',
		'supports-eeprom-access' => 'yes',
		'supports-register-dump' => 'yes',
		'supports-priv-flags'    => 'yes',
	},
	'ethtool, empty expansion ROM left out'
);
my $devlink = $L->can('parse_devlink')->( $fixture->('devlink-info.json') );
is_deeply( [ sort( keys( %{$devlink} ) ) ], [ '0000:3b:00.0', '0000:5e:00.0' ], 'devlink, PCI ones only' );
is( $L->can('devlink_firmware')->( $devlink->{'0000:3b:00.0'}{running} ), '7.3.4',      'devlink firmware, ice' );
is( $L->can('devlink_firmware')->( $devlink->{'0000:5e:00.0'}{running} ), '16.35.2000', 'devlink firmware, mlx5' );
is( $L->can('devlink_firmware')->( {} ),                                  undef,        'devlink firmware, none' );
is_deeply( $L->can('parse_devlink')->('not JSON'), {}, 'devlink, not JSON' );
is( $L->can('parse_nvidia_vbios')->( $fixture->('nvidia-information.txt') ), '94.06.2f.00.9a', 'NVIDIA video BIOS' );
is( $L->can('parse_nvidia_vbios')->("Video BIOS: \t ??.??.??.??.??\n"),      undef, 'NVIDIA video BIOS unreadable' );
is( $L->can('parse_nvidia_version')->( $fixture->('nvidia-version.txt') ),   '550.54.14', 'NVIDIA driver version' );
is( $L->can('parse_nvidia_version')->( $fixture->('nvidia-version-open.txt') ),
	'560.35.03', 'NVIDIA open driver version' );
is_deeply(
	$F->can('parse_nvidia_smi')->( $fixture->('nvidia-smi.csv') ),
	{
		'0000:01:00.0' => { vbios => '94.06.2F.00.9A', driver_version => '550.54.14' },
		'0000:81:00.0' => { vbios => undef,            driver_version => '550.54.14' },
	},
	'nvidia-smi, addresses shortened, N/A undef'
);
is( $B->can('parse_desc_version')->('Intel(R) PRO/10GbE PCI-Express Network Driver, Version - 3.3.14'),
	'3.3.14', 'desc version' );
is( $B->can('parse_desc_version')->('Intel(R) I219-LM SPT-H(2)'), undef, 'desc without a version' );

# what the backends are handed
my $interfaces;
my $pci;
local *System::InvAndConf::Network::Inventory::Links::collect
	= sub { return { interfaces => $interfaces, addresses => [] } };
local *System::InvAndConf::PCI::Inventory::PCI::collect = sub { return $pci };
my %commands;
my %installed;
my @ran;
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands, ran => \@ran );

local *System::InvAndConf::Util::find_in_path = sub { return $installed{ $_[0] } ? '/usr/sbin/' . $_[0] : undef };
my $storage_controllers = [];
my $detected;
my $mc_info;
local *System::InvAndConf::Storage::Inventory::StorageControllers::collect = sub { return $storage_controllers };
local *System::InvAndConf::BMC::Detect::detect                             = sub { return $detected };
local *System::InvAndConf::BMC::IPMItool::mc_info
	= sub { die("ipmitool mc info failed\n") if !defined($mc_info); return $mc_info };

# Linux
$interfaces = [
	{ name => 'enp3s0', driver => 'igb',        pci_address => '0000:03:00.0' },
	{ name => 'enp4s0', driver => 'ixgbe',      pci_address => '0000:04:00.0' },
	{ name => 'ens3',   driver => 'virtio_net', pci_address => '0000:00:03.0' },
	{ name => 'ens1f0', driver => 'ice',        pci_address => '0000:3b:00.0' },
	{ name => 'usb0',   driver => 'cdc_ether',  pci_address => undef },
];
$pci = [
	{
		address     => '0000:03:00.0',
		class_code  => '020000',
		vendor_id   => '8086',
		vendor_name => 'Intel Corporation',
		device_name => 'I210 Gigabit Network Connection',
		driver      => 'igb'
	},
	{
		address     => '0000:00:02.0',
		class_code  => '030000',
		vendor_id   => '8086',
		vendor_name => 'Intel Corporation',
		driver      => 'i915'
	},
	{
		address     => '0000:01:00.0',
		class_code  => '030000',
		vendor_id   => '10de',
		vendor_name => 'NVIDIA Corporation',
		device_name => 'GA106 [GeForce RTX 3060]',
		driver      => 'nvidia'
	},
	{ address => '0000:02:00.0', class_code => '030000', vendor_id => '1002', driver => 'amdgpu' },
	{ address => '0000:05:00.0', class_code => '030200', vendor_id => '10de', driver => 'nouveau' },
];
%installed = ( ethtool => 1 );
%commands  = (
	'ethtool -i enp3s0'   => $fixture->('ethtool-igb.txt'),
	'ethtool -i enp4s0'   => $fixture->('ethtool-ixgbe-oot.txt'),
	'ethtool -i ens3'     => $fixture->('ethtool-virtio.txt'),
	'devlink -j dev info' => $fixture->('devlink-info.json'),
);
{
	local $System::InvAndConf::Util::ROOT = $fake_root->(
		{
			'/sys/bus/pci/devices/0000:02:00.0/vbios_version'   => "113-D4120100-100\n",
			'/proc/driver/nvidia/gpus/0000:01:00.0/information' => $fixture->('nvidia-information.txt'),
			'/proc/driver/nvidia/version'                       => $fixture->('nvidia-version.txt'),
		}
	);
	my $components = $L->collect( kernel => $kernel );
	is_deeply(
		{ map { $_->{kind} . '/' . $_->{device} => [ @{$_}{qw(driver driver_version firmware)} ] } @{$components} },
		{
			'nic/enp3s0'       => [ 'igb',        undef,       '3.25, 0x800005d0' ],
			'nic/enp4s0'       => [ 'ixgbe',      '5.19.9',    '0x800003df, 1.2074.0' ],
			'nic/ens3'         => [ 'virtio_net', '1.0.0',     undef ],
			'nic/ens1f0'       => [ 'ice',        undef,       '7.3.4' ],
			'gpu/0000:01:00.0' => [ 'nvidia',     '550.54.14', '94.06.2f.00.9a' ],
			'gpu/0000:02:00.0' => [ 'amdgpu',     undef,       '113-D4120100-100' ],
		},
		'Linux, kernel driver versions dropped, devlink filling in, those with nothing left out'
	);
	is_deeply(
		[ map { $_->{kind} . '/' . $_->{device} } @{$components} ],
		[ 'gpu/0000:01:00.0', 'gpu/0000:02:00.0', 'nic/enp3s0', 'nic/enp4s0', 'nic/ens1f0', 'nic/ens3' ],
		'sorted by kind then device'
	);
	my %by_device = map { $_->{device} => $_ } @{$components};
	is( $by_device{enp4s0}{raw}{expansion_rom},       '1.2074.0',                        'ethtool expansion ROM' );
	is( $by_device{ens1f0}{raw}{versions}{'fw.undi'}, '1.3429.0',                        'devlink versions in raw' );
	is( $by_device{enp3s0}{model},                    'I210 Gigabit Network Connection', 'NIC model from PCI' );
	is( $by_device{'0000:01:00.0'}{vendor},           'NVIDIA Corporation',              'GPU vendor from PCI' );
	ok( !exists( $by_device{'0000:01:00.0'}{_vendor_id} ), 'vendor ID for the backends removed' );
	is( scalar( grep { $_ eq 'devlink -j dev info' } @ran ), 1, 'devlink asked once' );
	is( scalar( grep { /\Anvidia-smi/ } @ran ),              0, 'nvidia-smi not installed, not run' );

	# without ethtool, and with nvidia-smi for nouveau
	%installed = ( 'nvidia-smi' => 1 );
	@ran       = ();
	$commands{'nvidia-smi --query-gpu=pci.bus_id,vbios_version,driver_version --format=csv,noheader'}
		= "00000000:05:00.0, 80.07.35.00.30, [N/A]\n";
	%by_device = map { $_->{device} => $_ } @{ $L->collect( kernel => $kernel ) };
	is( $by_device{ens1f0}{firmware}, '7.3.4', 'without ethtool, devlink' );
	ok( !exists( $by_device{enp3s0} ), 'without ethtool, igb with nothing left out' );
	is( $by_device{'0000:01:00.0'}{firmware},   '94.06.2f.00.9a', 'proc wins over nvidia-smi' );
	is( $by_device{'0000:05:00.0'}{firmware},   '80.07.35.00.30', 'nvidia-smi for the one without' );
	is( scalar( grep { /\Aethtool/ } @ran ),    0,                'ethtool not run' );
	is( scalar( grep { /\Anvidia-smi/ } @ran ), 1,                'nvidia-smi asked once' );
}

# FreeBSD
my %sysctls = (
	'dev.ixl.0.%parent'            => 'pci2',
	'dev.ixl.0.fw_version'         => 'fw 8.84.66032 api 1.15 nvm 8.40 etid 8000af82 oem 1.269.0',
	'dev.ixl.0.%desc'              => 'Intel(R) Ethernet Controller X710 for 10GbE SFP+ - 2.3.3-k',
	'dev.cxl.0.%parent'            => 't5nex0',
	'dev.t5nex.0.firmware_version' => '1.27.1.0',
	'dev.ix.0.%parent'             => 'pci3',
	'dev.ix.0.%desc'               => 'Intel(R) PRO/10GbE PCI-Express Network Driver, Version - 3.3.14',
	'dev.bnxt.0.%parent'           => 'pci4',
	'dev.bnxt.0.ver.hwrm_fw_ver'   => '218.0.169.0',
);
local *System::InvAndConf::Sysctl::sysctl = sub { return $sysctls{ $_[0] } };
$interfaces
	= [ map { { name => $_, driver => ( $_ =~ s/[0-9]+\z//r ), pci_address => undef } } qw(ixl0 cxl0 ix0 bnxt0 em0) ];
$pci       = [ { address => '0000:01:00.0', class_code => '030000', vendor_id => '10de', driver => 'vgapci0' } ];
%installed = ( 'nvidia-smi' => 1 );
$commands{'nvidia-smi --query-gpu=pci.bus_id,vbios_version,driver_version --format=csv,noheader'}
	= $fixture->('nvidia-smi.csv');
my $freebsd = $B->collect( kernel => '14.3-RELEASE-p4' );
is_deeply(
	{ map { $_->{device} => [ @{$_}{qw(driver driver_version firmware)} ] } @{$freebsd} },
	{
		ixl0           => [ 'ixl',    undef,       'fw 8.84.66032 api 1.15 nvm 8.40 etid 8000af82 oem 1.269.0' ],
		cxl0           => [ 'cxl',    undef,       '1.27.1.0' ],
		ix0            => [ 'ix',     '3.3.14',    undef ],
		bnxt0          => [ 'bnxt',   undef,       '218.0.169.0' ],
		'0000:01:00.0' => [ 'nvidia', '550.54.14', '94.06.2F.00.9A' ],
	},
	'FreeBSD, sysctls with cxgbe from its nexus, nvidia-smi naming vgapci nvidia'
);

# storage controllers, the BIOS, and the BMC, found by the backends
$interfaces          = [];
$pci                 = [ { address => '0000:03:00.0', vendor_name => 'Broadcom / LSI', device_name => 'SAS3008' } ];
$storage_controllers = [
	{
		name         => 'host0',
		pci_address  => '0000:03:00.0',
		driver       => 'mpt3sas',
		kind         => 'sas',
		model        => undef,
		firmware     => '16.00.12.00',
		bios_version => '08.37.00.00',
	},
	{ name => 'host1', pci_address => undef, driver => 'usb-storage', kind => 'scsi' },
];
$detected  = { present => 1, device => '/dev/ipmi0', interface => 'KCS', reason => undef };
$mc_info   = { firmware_revision => '1.71', manufacturer_name => 'Supermicro', ipmi_version => '2.0' };
%installed = ( ipmitool => 1 );
{
	local $System::InvAndConf::Util::ROOT = $fake_root->(
		{
			'/sys/module/mpt3sas/version'    => "43.100.00.00\n",
			'/sys/class/dmi/id/bios_vendor'  => "American Megatrends Inc.\n",
			'/sys/class/dmi/id/bios_version' => "3.4\n",
			'/sys/class/dmi/id/bios_date'    => "11/10/2020\n",
		}
	);
	my %by_kind = map { $_->{kind} => $_ } @{ $L->collect( kernel => $kernel ) };
	is_deeply(
		{
			map { $_ => [ @{ $by_kind{$_} }{qw(device vendor model driver driver_version firmware)} ] }
				keys(%by_kind)
		},
		{
			storage => [ '0000:03:00.0', 'Broadcom / LSI', 'SAS3008',       'mpt3sas', '43.100.00.00', '16.00.12.00' ],
			bios    => [ 'bios',         'American Megatrends Inc.', undef, undef,     undef,          '3.4' ],
			bmc     => [ 'bmc',          'Supermicro',               undef, undef,     undef,          '1.71' ],
		},
		'Linux, storage controller from sysfs, BIOS from DMI, BMC from ipmitool, one without a PCI address left out'
	);
	is_deeply(
		$by_kind{storage}{raw},
		{
			name            => 'host0',
			controller_kind => 'sas',
			bios_version    => '08.37.00.00',
			driver_firmware => '16.00.12.00',
			tool            => undef
		},
		'storage controller raw'
	);
	is( $by_kind{bios}{raw}{date},        '11/10/2020', 'BIOS date in raw' );
	is( $by_kind{bmc}{raw}{ipmi_version}, '2.0',        'BMC IPMI version in raw' );
}

# from the report so far, the RAID tool's firmware and model winning
{
	$storage_controllers = undef;
	$detected            = undef;
	my $collected = {
		host    => { system => { bios_vendor => 'Dell Inc.', bios_version => '2.19.0', bios_date => '03/07/2024' } },
		storage => {
			controllers => [
				{
					name        => 'host2',
					pci_address => '0000:03:00.0',
					driver      => 'megaraid_sas',
					kind        => 'raid',
					model       => 'MegaRAID SAS 2208',
					firmware    => '3.460.05-4565'
				},
			],
			raid => {
				controllers => [
					{
						controller => '0000:03:00.0',
						model      => 'PERC H710 Mini',
						firmware   => '21.3.4-0001',
						tool       => 'storcli64'
					}
				]
			},
		},
		bmc => { present => 1, firmware_revision => '7.10.30.00', manufacturer_name => 'DELL Inc' },
	};
	my %by_kind = map { $_->{kind} => $_ } @{ $B->collect( kernel => '14.3-RELEASE-p4', collected => $collected ) };
	is( $by_kind{storage}{firmware},             '21.3.4-0001',    'RAID tool firmware wins' );
	is( $by_kind{storage}{model},                'PERC H710 Mini', 'RAID tool model wins over PCI' );
	is( $by_kind{storage}{raw}{driver_firmware}, '3.460.05-4565',  'driver firmware kept in raw' );
	is( $by_kind{storage}{raw}{tool},            'storcli64',      'RAID tool in raw' );
	is( $by_kind{bios}{firmware},                '2.19.0',         'BIOS from host.system' );
	is( $by_kind{bmc}{firmware},                 '7.10.30.00',     'BMC from bmc' );
}

# TPM
my $tpm2 = $F->can('parse_tpm2_getcap')->( $fixture->('tpm2-getcap.txt') );
is_deeply(
	$tpm2,
	{
		manufacturer_id    => 'IFX',
		model              => 'SLB9670',
		firmware           => '7.61',
		family             => '2.0',
		firmware_version_1 => '0007003d',
		firmware_version_2 => '000ae100',
	},
	'tpm2_getcap, vendor strings run together, firmware major and minor'
);
is( $F->can('parse_tpm2_getcap')->("ERROR: Esys_Startup(0x101) - tcti:IO failure\n"), undef, 'tpm2_getcap failing' );
is( $F->can('tpm_string')->(0x53544d20), 'STM ', 'tpm string, trailing space kept for the caller' );
is( $F->can('tpm_string')->(0x534c4220), 'SLB ', 'tpm string, a space that may be inside a model' );
is_deeply(
	[ @{ $F->can('tpm_item')->($tpm2) }{qw(kind device vendor model firmware)} ],
	[ 'tpm', 'tpm', 'Infineon', 'SLB9670', '7.61' ],
	'TPM item, vendor named'
);
is( $F->can('tpm_item')->($tpm2)->{raw}{firmware_version_2}, '000ae100', 'second firmware word in raw' );
is( $F->can('tpm_item')->( { manufacturer_id => 'XYZ', firmware => '1.0' } )->{vendor},
	'XYZ', 'unknown TPM vendor, its ID' );
is( $F->can('tpm_item')->(undef), undef, 'no TPM, no item' );
is_deeply(
	$L->can('parse_tpm12_caps')->("Manufacturer: 0x53544d20\nTCG version: 1.2\nFirmware version: 13.12\n"),
	{ manufacturer_id => 'STM', firmware => '13.12', tcg_version => '1.2' },
	'TPM 1.2 caps'
);
is( $L->can('parse_tpm12_caps')->(''), undef, 'TPM 1.2 caps, empty' );
{
	local $System::InvAndConf::Util::ROOT = $fake_root->(
		{
			'/sys/class/tpm/tpm0/device/caps' =>
				"Manufacturer: 0x49465800\nTCG version: 1.2\nFirmware version: 3.19\n"
		}
	);
	is_deeply(
		$L->can('tpm')->(),
		{ manufacturer_id => 'IFX', firmware => '3.19', tcg_version => '1.2' },
		'Linux TPM 1.2, caps under the device on older kernels'
	);
}
{
	local $System::InvAndConf::Util::ROOT
		= $fake_root->( { '/sys/class/tpm/tpm0/tpm_version_major' => "2\n", '/dev/tpmrm0' => '' } );
	%installed = ( tpm2_getcap => 1 );
	$commands{'tpm2_getcap -T device:/dev/tpmrm0 properties-fixed'} = $fixture->('tpm2-getcap.txt');
	is( $L->can('tpm')->()->{model}, 'SLB9670', 'Linux TPM 2.0 via the resource manager' );
	%installed = ();
	is( $L->can('tpm')->(), undef, 'Linux TPM 2.0 without tpm2-tools, nothing read' );
}
{
	local $System::InvAndConf::Util::ROOT = $fake_root->( {} );
	is( $L->can('tpm')->(), undef, 'Linux no TPM' );
}

# ME, the mei_me one, not a discrete GPU's
{
	my $root = $fake_root->(
		{
			'/sys/class/mei/mei0/fw_ver'                 => "0:16.1.25.1885\n0:16.1.25.1885\n0:16.0.15.1518\n",
			'/sys/class/mei/mei1/fw_ver'                 => "0:100.4.0.1066\n",
			'/sys/bus/pci/drivers/mei_me/.keep'          => '',
			'/sys/bus/pci/drivers/mei_gsc/.keep'         => '',
			'/sys/devices/pci0000:00/0000:00:16.0/.keep' => '',
			'/sys/devices/pci0000:00/0000:03:00.0/.keep' => '',
		}
	);
	symlink( $root . '/sys/devices/pci0000:00/0000:03:00.0', $root . '/sys/class/mei/mei1/device' ) or die($OS_ERROR);
	symlink( $root . '/sys/bus/pci/drivers/mei_gsc',         $root . '/sys/devices/pci0000:00/0000:03:00.0/driver' )
		or die($OS_ERROR);
	local $System::InvAndConf::Util::ROOT = $root;
	is( $L->can('me_item')->(), undef, 'only a discrete GPU\'s MEI, no ME' );
	symlink( $root . '/sys/devices/pci0000:00/0000:00:16.0', $root . '/sys/class/mei/mei0/device' ) or die($OS_ERROR);
	symlink( $root . '/sys/bus/pci/drivers/mei_me',          $root . '/sys/devices/pci0000:00/0000:00:16.0/driver' )
		or die($OS_ERROR);
	my $me = $L->can('me_item')->();
	is_deeply(
		[ @{$me}{qw(kind device pci_address driver firmware)} ],
		[ 'me', 'me', '0000:00:16.0', 'mei_me', '16.1.25.1885' ],
		'ME from mei_me, the running version'
	);
	is_deeply( $me->{raw}{versions}, [ '16.1.25.1885', '16.1.25.1885', '16.0.15.1518' ], 'all versions in raw' );
}

# FreeBSD TPM 2.0
{
	local $System::InvAndConf::Util::ROOT = $fake_root->( { '/dev/tpm0' => '' } );
	%installed                                                    = ( tpm2_getcap => 1 );
	$commands{'tpm2_getcap -T device:/dev/tpm0 properties-fixed'} = $fixture->('tpm2-getcap.txt');
	$storage_controllers                                          = [];
	$interfaces                                                   = [];
	$pci                                                          = [];
	my %by_kind = map { $_->{kind} => $_ } @{ $B->collect( kernel => '14.3-RELEASE-p4' ) };
	is( $by_kind{tpm}{vendor}, 'Infineon', 'FreeBSD TPM 2.0 via /dev/tpm0' );
	%installed = ();
	delete( @commands{ grep { /\Atpm2_getcap/ } keys(%commands) } );
}

# FreeBSD BIOS from kenv
$commands{kenv} = qq{smbios.bios.vendor="HPE"\nsmbios.bios.version="U30"\nsmbios.bios.reldate="01/18/2024"\n};
is_deeply(
	$B->can('bios')->(),
	{ bios_vendor => 'HPE', bios_version => 'U30', bios_date => '01/18/2024' },
	'FreeBSD BIOS from kenv'
);
delete( $commands{kenv} );

# the BIOS and BMC when there is none or it can not be read
is( $F->can('bios_item')->( { bios_vendor => undef, bios_version => undef } ), undef, 'no BIOS version, no item' );
is( $F->can('bios_item')->(undef),                                             undef, 'no BIOS, no item' );
{
	$detected = undef;
	is( $F->can('bmc_item')->(), undef, 'no telling if there is a BMC, no item' );
	$detected = { present => 0 };
	is( $F->can('bmc_item')->(), undef, 'no BMC, no item' );
	$detected = { present => 1, device => '/dev/ipmi0' };
	$mc_info  = undef;
	my $bmc = $F->can('bmc_item')->();
	is( $bmc->{device},   'bmc', 'BMC ipmitool can not read still listed' );
	is( $bmc->{firmware}, undef, 'with no firmware' );
	is_deeply(
		[
			map { $_->{kind} } @{
				$F->can('finish')->(
					[ $bmc, { kind => 'nic', device => 'em0', firmware => undef, driver_version => undef } ],
					[], '6.12.0'
				)
			}
		],
		['bmc'],
		'finish keeps it, but not a NIC with nothing'
	);
	is( $F->can('bmc_item')->( collected => { bmc => { present => 0 } } ), undef, 'no BMC in bmc, no item' );
	$mc_info = { firmware_revision => '1.71' };
	@ran     = ();
	is( $F->can('bmc_item')->( bmc => 0, collected => { bmc => { present => 1, firmware_revision => '1.71' } } ),
		undef, 'bmc 0, left out even when collected' );
	my $probed = 0;
	local *System::InvAndConf::BMC::Detect::detect = sub { $probed++; return $detected };
	is( $F->can('bmc_item')->( bmc => 0 ), undef, 'bmc 0, no item' );
	is( $probed,                           0,     'bmc 0, not probed for' );
}
$storage_controllers = [];
$detected            = undef;
%installed           = ();

# sources failing
$interfaces = undef;
ok( !eval { $L->collect; 1 }, 'dies without interfaces' );
like( $EVAL_ERROR, qr/network interfaces could not be read/, 'why' );
$interfaces = [];
$pci        = undef;
ok( !eval { $L->collect; 1 }, 'dies without PCI devices' );
like( $EVAL_ERROR, qr/PCI devices could not be read/, 'why, PCI' );

# sources only hand the backends the physical interfaces
{
	$interfaces = [
		{ name => 'igb0',  kind => 'physical', driver => 'igb' },
		{ name => 'lagg0', kind => 'lagg',     driver => undef },
		{ name => 'iwm0',  kind => 'physical', driver => 'iwm' },
	];
	$pci = [];
	my @sources = System::InvAndConf::Firmware::Inventory::Firmware::sources( os => 'freebsd' );
	is_deeply( [ map { $_->{name} } @{ $sources[0] } ],
		[qw(igb0 iwm0)], 'firmware sources are the physical interfaces' );

	# from the report so far, nothing found again
	$interfaces = undef;
	$pci        = undef;
	@sources    = System::InvAndConf::Firmware::Inventory::Firmware::sources(
		os        => 'freebsd',
		collected => {
			network => { interfaces => [ { name    => 'ix0', kind => 'physical', driver => 'ix' } ] },
			pci     => { devices    => [ { address => '0000:03:00.0' } ] },
		}
	);
	is_deeply( [ map { $_->{name} } @{ $sources[0] } ], ['ix0'], 'interfaces from network.interfaces' );
	is_deeply( $sources[1], [ { address => '0000:03:00.0' } ],   'PCI devices from pci.devices' );

	# SR-IOV VFs, and the interfaces on them, left out
	@sources = System::InvAndConf::Firmware::Inventory::Firmware::sources(
		os        => 'freebsd',
		collected => {
			network => {
				interfaces => [
					{ name => 'ix0',  kind => 'physical', driver => 'ix',  pci_address => '0000:03:00.0' },
					{ name => 'ixv0', kind => 'physical', driver => 'ixv', pci_address => '0000:03:10.0' },
					{ name => 'em0',  kind => 'physical', driver => 'em' },
				]
			},
			pci => {
				devices => [
					{ address => '0000:03:00.0', physical_function => undef, sriov_vfs => 1 },
					{ address => '0000:03:10.0', physical_function => '0000:03:00.0' },
				]
			},
		}
	);
	is_deeply( [ map { $_->{name} } @{ $sources[0] } ],    [qw(ix0 em0)],    'interfaces on VFs left out' );
	is_deeply( [ map { $_->{address} } @{ $sources[1] } ], ['0000:03:00.0'], 'VFs left out of the PCI devices' );
}

done_testing;
