#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Basename qw();
use File::Path     qw();
use File::Slurp    qw();
use File::Temp     qw();
use System::InvAndConf::DMIDecode;
use System::InvAndConf::CPU::Inventory::CPUID;
use System::InvAndConf::PCIIDs;
use System::InvAndConf::Sysfs;
use System::InvAndConf::Sysctl;
use System::InvAndConf::Storage::Inventory::GEOM;
use System::InvAndConf::Storage::Inventory::CAM;
use System::InvAndConf::Storage::Inventory::ZFSPools;

# dmidecode
my $dmidecode = <<'EOF_DMI';
# dmidecode 3.6
Getting SMBIOS data from sysfs.
SMBIOS 2.8 present.

Handle 0x003F, DMI type 17, 40 bytes
Memory Device
	Array Handle: 0x003E
	Total Width: 64 bits
	Data Width: 64 bits
	Size: 16 GB
	Form Factor: SODIMM
	Locator: ChannelA-DIMM0
	Bank Locator: BANK 0
	Type: DDR4
	Speed: 3200 MT/s
	Manufacturer: Samsung
	Serial Number: 1234ABCD
	Part Number: M471A2K43DB1-CWE
	Rank: 2
	Configured Memory Speed: 2933 MT/s

Handle 0x0040, DMI type 17, 40 bytes
Memory Device
	Size: No Module Installed
	Locator: ChannelB-DIMM0
	Bank Locator: BANK 2

Handle 0x0041, DMI type 17, 40 bytes
Memory Device
	Size: 8192 MB
	Locator: ChannelB-DIMM1
	Speed: Unknown

Handle 0x0004, DMI type 4, 48 bytes
Processor Information
	Socket Designation: CPU0
	Manufacturer: Intel(R) Corporation
	Signature: Type 0, Family 6, Model 158, Stepping 10
	Version: Intel(R) Core(TM) i7-8700 CPU @ 3.20GHz
	Max Speed: 4600 MHz
	Status: Populated, Enabled
	Core Count: 6
	Thread Count: 12

Handle 0x0005, DMI type 4, 48 bytes
Processor Information
	Socket Designation: CPU1
	Status: Unpopulated
EOF_DMI

my $D          = 'System::InvAndConf::DMIDecode';
my $structures = $D->can('parse')->($dmidecode);
is( scalar( @{$structures} ), 5, 'dmidecode structures' );
my $modules = $D->can('memory_modules')->($structures);
is( scalar( @{$modules} ),                2,           'empty slot skipped' );
is( $modules->[0]{size},                  17179869184, 'size in GB' );
is( $modules->[0]{speed},                 3200,        'speed' );
is( $modules->[0]{bank_locator},          'BANK 0',    'bank locator' );
is( $modules->[0]{serial},                '1234ABCD',  'serial' );
is( $modules->[0]{raw}{configured_speed}, '2933 MT/s', 'raw configured speed' );
is( $modules->[1]{size},                  8589934592,  'size in MB' );
is( $modules->[1]{speed},                 undef,       'unknown speed' );
my $cpus = $D->can('processors')->($structures);
is( scalar( @{$cpus} ), 1, 'unpopulated socket skipped' );
is_deeply(
	[ @{ $cpus->[0] }{qw(package_id family model_number stepping cores threads max_mhz)} ],
	[ 0, 6, 158, 10, 6, 12, 4600 ],
	'processor fields'
);
ok( exists( $cpus->[0]{microcode} ) && !defined( $cpus->[0]{microcode} ), 'microcode undef, not left out' );
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is( $D->can('run')->(17), undef, 'no dmidecode' );
}
is( $structures->[0]{_handle}, '0x003F', 'handle' );
my $slot_text
	= "Handle 0x0026, DMI type 9, 17 bytes\nSystem Slot Information\n\tDesignation: Media Card Slot\n\tCharacteristics:\n\t\t3.3 V is provided\n\t\tPME signal is supported\n\tBus Address: 0000:00:00.0\n\tLength: \n";
my $listed = $D->can('parse')->($slot_text);
is_deeply(
	$listed->[0],
	{
		_type           => 'System Slot Information',
		_handle         => '0x0026',
		Designation     => 'Media Card Slot',
		Characteristics => [ '3.3 V is provided', 'PME signal is supported' ],
		'Bus Address'   => '0000:00:00.0',
		Length          => '',
	},
	'an indented list under a field, a field with nothing and no list left empty'
);

# CPUID
my $C = 'System::InvAndConf::CPU::Inventory::CPUID';
is_deeply(
	$C->can('parse_cpucontrol')->("cpuid level 0x1: 0x000906ea 0x00100800 0x7ffafbff 0xbfebfbff\n"),
	[ 0x906ea, 0x100800, 0x7ffafbff, 0xbfebfbff ],
	'cpucontrol leaf'
);
is_deeply(
	$C->can('parse_cpucontrol')->("cpuid level 0xb, level_type 0x1: 0x00000001 0x00000002 0x00000100 0x00000006\n"),
	[ 1, 2, 0x100, 6 ],
	'cpucontrol subleaf'
);
is( $C->can('parse_cpucontrol')->("cpucontrol: open: No such file\n"), undef, 'cpucontrol error' );
is( $C->can('vendor')->( [ 0x16, 0x756e6547, 0x6c65746e, 0x49656e69 ] ), 'GenuineIntel', 'Intel vendor' );
is( $C->can('vendor')->( [ 0x10, 0x68747541, 0x444d4163, 0x69746e65 ] ), 'AuthenticAMD', 'AMD vendor' );
is_deeply( $C->can('signature')->(0x906ea), { family => 6, model_number => 158, stepping => 10 }, 'Intel signature' );
is_deeply(
	$C->can('signature')->(0xa20f12),
	{ family => 25, model_number => 33, stepping => 2 },
	'AMD Zen 3 signature'
);
my %subleaves = ( 0 => [ 1, 2, 0x100, 0 ], 1 => [ 4, 12, 0x201, 0 ], 2 => [ 0, 0, 2, 0 ] );
is_deeply(
	$C->can('topology_shifts')->( sub { $subleaves{ $_[0] } } ),
	{ thread_shift => 1, package_shift => 4 },
	'topology shifts'
);
is( $C->can('topology_shifts')->( sub { undef } ), undef, 'no leaf 0xB' );
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return '/usr/sbin/cpucontrol' };
	local $System::InvAndConf::Util::ROOT         = '/nonexistent';
	is( $C->can('available')->(), 0, 'no cpuctl device, not available' );
}

# pci.ids
my $ids
	= System::InvAndConf::PCIIDs::parse(
	"8086  Intel Corporation\n\t15bc  Ethernet Connection (7) I219-V\n\t\t17aa 312d  ThinkPad\nC 02  Network controller\n\t00  Ethernet controller\n"
	);
is( $ids->{vendors}{8086}{name},            'Intel Corporation',              'pci.ids vendor' );
is( $ids->{vendors}{8086}{devices}{'15bc'}, 'Ethernet Connection (7) I219-V', 'pci.ids device' );
is( System::InvAndConf::PCIIDs::subsystem_name( $ids, '8086', '15BC', '17aa', '312d' ),
	'ThinkPad', 'pci.ids subsystem' );
is( System::InvAndConf::PCIIDs::subsystem_name( $ids, '8086', '15bc', '17aa', '0000' ),
	undef, 'pci.ids subsystem not listed' );
is( $ids->{classes}{'02'}{subclasses}{'00'}, 'Ethernet controller', 'pci.ids class' );

# pci.ids read under the fake root
{
	my $fake_root = File::Temp::tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $fake_root;
	is_deeply(
		System::InvAndConf::PCIIDs::load(),
		{ vendors => {}, classes => {} },
		'pci.ids not under the root, none'
	);
	my $listed_path = $System::InvAndConf::PCIIDs::PATHS[0];
	File::Path::make_path( $fake_root . File::Basename::dirname($listed_path) );
	File::Slurp::write_file( $fake_root . $listed_path, "abcd  Fake Vendor\n" );
	is( System::InvAndConf::PCIIDs::load()->{vendors}{abcd}{name}, 'Fake Vendor', 'pci.ids under the root' );
}

# sysfs
my $S = 'System::InvAndConf::Sysfs';
is( $S->can('pci_host_address')->('../devices/pci0000:00/0000:00:17.0/ata3/host2/target2:0:0/2:0:0:0/block/sda'),
	'0000:00:17.0', 'disk behind a SATA host' );
is(
	$S->can('pci_host_address')->(
		'../devices/pci0000:00/0000:00:01.0/0000:01:00.0/host0/port-0:0/end_device-0:0/target0:0:0/0:0:0:0/block/sdb'),
	'0000:01:00.0',
	'disk behind an HBA behind a bridge'
);
is( $S->can('pci_host_address')->('../devices/pci0000:00/0000:00:1d.0/nvme/nvme0/nvme0n1'), undef, 'NVMe has no host' );
is(
	$S->can('pci_host_address')
		->('../devices/pci0000:00/0000:00:14.0/usb2/2-1/2-1:1.0/host6/target6:0:0/6:0:0:0/block/sdc'),
	undef, 'USB storage left out'
);
{
	no warnings 'redefine';
	my @tried;
	local *System::InvAndConf::Util::run_command = sub {
		push( @tried, $_[-1] );
		return undef if $_[-1] eq 'NEW';
		return '{"blockdevices":[{"name":"sda1","pttype":"gpt"}]}';
	};
	is_deeply(
		$S->can('lsblk')->( [ '-o', 'NEW' ], [ '-o', 'OLD' ] ),
		{ sda1 => { name => 'sda1', pttype => 'gpt' } },
		'lsblk falls back'
	);
	is_deeply( \@tried, [qw(NEW OLD)], 'lsblk tries in order' );
}

# sysctl
is( System::InvAndConf::Sysctl::pci_address( 0, 3, 0,  0 ), '0000:03:00.0', 'pci_address' );
is( System::InvAndConf::Sysctl::pci_address( 0, 0, 31, 6 ), '0000:00:1f.6', 'pci_address hex' );
is( System::InvAndConf::Sysctl::location_pci_address('slot=0 function=0 dbsf=pci0:1:0:0 handle=\_SB_.PCI0'),
	'0000:01:00.0', 'location' );
is( System::InvAndConf::Sysctl::location_pci_address('port=1'), undef, 'location without PCI' );
{
	no warnings 'redefine';
	my %sysctls = (
		'dev.ahcich.0.%location' => 'channel=0',
		'dev.ahcich.0.%parent'   => 'ahci0',
		'dev.ahci.0.%location'   => 'slot=23 function=0 dbsf=pci0:0:23:0',
	);
	local *System::InvAndConf::Sysctl::sysctl = sub { return $sysctls{ $_[0] } };
	is_deeply(
		System::InvAndConf::Sysctl::pci_device('ahcich0'),
		{
			name        => 'ahci0',
			driver      => 'ahci',
			unit        => 0,
			pci_address => '0000:00:17.0'
		},
		'AHCI channel resolves to its controller'
	);
}

# geom
my $geoms = System::InvAndConf::Storage::Inventory::GEOM::parse_list(<<'EOF_GEOM');
Geom name: gm0
State: COMPLETE
ID: 3094012345
Providers:
1. Name: mirror/gm0
   Mediasize: 500107861504 (466G)
Consumers:
1. Name: ada1
   State: ACTIVE
2. Name: ada0
   State: ACTIVE
EOF_GEOM
is_deeply(
	[ $geoms->[0]{name}, $geoms->[0]{fields}{ID}, map { $_->{Name} } @{ $geoms->[0]{consumers} } ],
	[ 'gm0', '3094012345', 'ada1', 'ada0' ],
	'geom list'
);

# camcontrol
my $devlist = System::InvAndConf::Storage::Inventory::CAM::parse_devlist(<<'EOF_CAM');
scbus0 on mpr0 bus 0:
<ATA ST4000NM0035-1V4 TN03>        at scbus0 target 0 lun 0 (pass0,da0)
<ATA ST4000NM0035-1V4 TN03>        at scbus0 target 1 lun 0 (da1,pass1)
<LSI SAS3x28 0601>                 at scbus0 target 8 lun 0 (ses0,pass2)
scbus1 on ahcich0 bus 0:
<Samsung SSD 860 EVO 500GB RVT02B6Q>  at scbus1 target 0 lun 0 (ada0,pass3)
scbus2 on ahcich1 bus 0:
scbus-1 on xpt0 bus 0:
<>                                 at scbus-1 target -1 lun ffffffff (xpt0)
EOF_CAM
is_deeply(
	$devlist,
	[
		{
			bus       => 'scbus0',
			sim       => 'mpr0',
			sim_bus   => 0,
			devices   => [ 'da0', 'da1', 'ses0' ],
			inquiries => {
				da0  => 'ATA ST4000NM0035-1V4 TN03',
				da1  => 'ATA ST4000NM0035-1V4 TN03',
				ses0 => 'LSI SAS3x28 0601'
			},
			addresses => {
				da0  => { target => 0, lun => 0 },
				da1  => { target => 1, lun => 0 },
				ses0 => { target => 8, lun => 0 }
			}
		},
		{
			bus       => 'scbus1',
			sim       => 'ahcich0',
			sim_bus   => 0,
			devices   => ['ada0'],
			inquiries => { ada0 => 'Samsung SSD 860 EVO 500GB RVT02B6Q' },
			addresses => { ada0 => { target => 0, lun => 0 } }
		},
		{ bus => 'scbus2',  sim => 'ahcich1', sim_bus => 0, devices => [],       inquiries => {}, addresses => {} },
		{ bus => 'scbus-1', sim => 'xpt0',    sim_bus => 0, devices => ['xpt0'], inquiries => {}, addresses => {} },
	],
	'camcontrol devlist'
);

# firmware from the devlist, with the whole of it asked for for ATA disks
# behind the HBA
{
	no warnings 'redefine';
	my @identified;
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, @args ) = @_;
		push( @identified, $args[1] );
		return ( "device model          ST4000NM0035-1V4107\nfirmware revision     TNC3TN03\n", 0 )
			if $args[1] eq 'da0';
		return ( '', 1 );
	};
	is_deeply(
		System::InvAndConf::Storage::Inventory::CAM::disk_firmware($devlist),
		{ da0 => 'TNC3TN03', da1 => 'TN03', ada0 => 'RVT02B6Q' },
		'disk firmware, identify for ATA behind the HBA, ses0 left out'
	);
	is_deeply( \@identified, [ 'da0', 'da1' ], 'disk firmware, identify only asked for ATA da disks' );
}
is( System::InvAndConf::Storage::Inventory::CAM::parse_identify_firmware("firmware revision     RVT04B6Q  \n"),
	'RVT04B6Q', 'identify firmware' );
is( System::InvAndConf::Storage::Inventory::CAM::parse_identify_firmware(''), undef, 'identify firmware, none' );

# zpool
my $zpool = System::InvAndConf::Storage::Inventory::ZFSPools::parse_status(<<'EOF_ZPOOL');
  pool: tank
 state: ONLINE
  scan: scrub repaired 0B in 01:02:03 with 0 errors on Sun Oct 19 01:02:03 2026
config:

	NAME        STATE     READ WRITE CKSUM
	tank        ONLINE       0     0     0
	  raidz2-0  ONLINE       0     0     0
	    ada0p3  ONLINE       0     0     0
	    ada1p3  ONLINE       0     0     0
	    replacing-2  ONLINE  0     0     0
	      ada2p3  ONLINE     0     0     0
	      ada4p3  ONLINE     0     0     0
	    ada3p3  ONLINE       0     0     0
	logs
	  mirror-1  ONLINE       0     0     0
	    nda0p1  ONLINE       0     0     0
	    nda1p1  ONLINE       0     0     0
	cache
	  nda0p2    ONLINE       0     0     0
	spares
	  ada5p3    AVAIL

errors: No known data errors

  pool: zroot
 state: ONLINE
config:

	NAME        STATE     READ WRITE CKSUM
	zroot       ONLINE       0     0     0
	  nda2p3    ONLINE       0     0     0

errors: No known data errors
EOF_ZPOOL
is( scalar( @{$zpool} ), 2,        'zpool pools' );
is( $zpool->[0]{level},  'raidz2', 'zpool level' );
is(
	join( ',', @{ $zpool->[0]{members} } ),
	'ada0p3,ada1p3,ada2p3,ada4p3,ada3p3,nda0p1,nda1p1,nda0p2,ada5p3',
	'zpool members, replacing included'
);
is_deeply( [ map { $_->{role} } @{ $zpool->[0]{vdevs} } ], [qw(data log cache spare)], 'zpool vdev roles' );
is( $zpool->[0]{vdevs}[1]{type}, 'mirror', 'zpool log mirror' );
is( $zpool->[1]{level},          'stripe', 'single disk pool' );

done_testing;
