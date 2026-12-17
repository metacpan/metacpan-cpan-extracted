#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON       ();
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::Host::Inventory::Host::backends::Linux;
use System::InvAndConf::Memory::Inventory::Totals;
use System::InvAndConf::CPU::Inventory::CPUs::backends::Linux;
use System::InvAndConf::Storage::Inventory::Filesystems;
use System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux;
use System::InvAndConf::Storage::Inventory::StoragePools::backends::Linux;
use System::InvAndConf::Storage::Inventory::StorageControllers::backends::Linux;
use System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux;
use System::InvAndConf::PCI::Inventory::PCI::backends::Linux;
use System::InvAndConf::PCI::Inventory::Slots;

# These are the parsers, and the sysfs readers against a fake tree, which
# do not need Linux to test.

my $put_in = sub {
	my ( $root, $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

# CPUs
my $C = 'System::InvAndConf::CPU::Inventory::CPUs::backends::Linux';
my $cpuinfo
	= $C->can('parse_cpuinfo')
	->(
	"processor\t: 0\nvendor_id\t: GenuineIntel\nmodel name\t: Some CPU\n\nprocessor\t: 1\nvendor_id\t: GenuineIntel\n\nHardware\t: BCM2835\n"
	);
is( $cpuinfo->{0}{'model name'}, 'Some CPU', 'cpuinfo' );
is( $cpuinfo->{1}{Hardware},     'BCM2835',  'cpuinfo global fields added' );
is_deeply(
	$C->can('parse_lscpu')
		->('{"lscpu":[{"field":"Architecture:","data":"aarch64"},{"field":"Vendor ID:","data":"ARM"}]}'),
	{ Architecture => 'aarch64', 'Vendor ID' => 'ARM' },
	'old flat lscpu'
);
is_deeply(
	$C->can('parse_lscpu')->(
		JSON->new->encode(
			{
				lscpu => [
					{
						field    => 'Vendor ID:',
						data     => 'ARM',
						children => [
							{ field => 'Model name:', data => 'Cortex-A53' },
							{ field => 'Model name:', data => 'Cortex-A72' },
						]
					}
				]
			}
		)
	),
	{ 'Vendor ID' => 'ARM', 'Model name' => 'Cortex-A53' },
	'nested lscpu, first kept'
);
is_deeply( $C->can('parse_lscpu')->('not json'), {}, 'bad lscpu' );
{
	my $root = tempdir( CLEANUP => 1 );
	$put_in->(
		$root, '/proc/cpuinfo',
		"processor\t: 0\nCPU implementer\t: 0x41\nCPU part\t: 0xd08\nCPU revision\t: 3\n\n"
			. "processor\t: 1\nCPU implementer\t: 0x41\nCPU part\t: 0xd08\nCPU revision\t: 3\n"
	);
	foreach my $cpu ( 0, 1 ) {
		$put_in->( $root, "/sys/devices/system/cpu/cpu$cpu/topology/physical_package_id", "0\n" );
		$put_in->( $root, "/sys/devices/system/cpu/cpu$cpu/topology/core_id",             "$cpu\n" );
	}
	$put_in->( $root, '/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq', "1800000\n" );
	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT = $root;
	local *System::InvAndConf::Util::run_command
		= sub { return '{"lscpu":[{"field":"Vendor ID:","data":"ARM"},{"field":"Model name:","data":"Cortex-A72"}]}' };
	is_deeply(
		[ map { @{$_}{qw(package_id vendor model model_number stepping cores threads max_mhz)} } @{ $C->collect } ],
		[ 0, 'ARM', 'Cortex-A72', '0xd08', 3, 2, 2, 1800 ],
		'ARM names from lscpu'
	);
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is( $C->collect->[0]{vendor},    '0x41', 'ARM without lscpu' );
	is( $C->collect->[0]{microcode}, undef,  'no microcode line, no microcode' );
}

# microcode
is( System::InvAndConf::CPU::Inventory::CPUs::microcode_revision('0xF4'), 'f4', 'microcode lower cased without 0x' );
is( System::InvAndConf::CPU::Inventory::CPUs::microcode_revision('0x000000f4'),
	'f4', 'microcode without leading zeros' );
is( System::InvAndConf::CPU::Inventory::CPUs::microcode_revision('0xa201210'), 'a201210', 'AMD microcode' );
is( System::InvAndConf::CPU::Inventory::CPUs::microcode_revision('00000000'),  '0',       'zero microcode' );
is( System::InvAndConf::CPU::Inventory::CPUs::microcode_revision('bogus'),     undef,     'not hex' );
is( System::InvAndConf::CPU::Inventory::CPUs::microcode_revision(undef),       undef,     'no microcode' );
{
	my $root = tempdir( CLEANUP => 1 );
	$put_in->(
		$root, '/proc/cpuinfo',
		"processor\t: 0\nvendor_id\t: GenuineIntel\nmodel name\t: Some CPU\nmicrocode\t: 0x28\n\n"
			. "processor\t: 1\nvendor_id\t: GenuineIntel\nmodel name\t: Some CPU\nmicrocode\t: 0x28\n"
	);
	foreach my $cpu ( 0, 1 ) {
		$put_in->( $root, "/sys/devices/system/cpu/cpu$cpu/topology/physical_package_id", "0\n" );
		$put_in->( $root, "/sys/devices/system/cpu/cpu$cpu/topology/core_id",             "0\n" );
	}
	local $System::InvAndConf::Util::ROOT = $root;
	my $cpus = $C->collect;
	is( $cpus->[0]{microcode},      '28',   'microcode from cpuinfo' );
	is( $cpus->[0]{raw}{microcode}, '0x28', 'raw microcode as cpuinfo has it' );
}

# filesystems
my $df = System::InvAndConf::Storage::Inventory::Filesystems::parse_df(<<'EOF_DF');
Filesystem      1024-blocks     Used    Avail Capacity  Mounted on
/dev/ada0p2        20307196  9511164  9171460    51%    /
/dev/ada0p4        10153532        0  9341252     0%    /mnt/back up
EOF_DF
is_deeply( $df, { '/' => 20307196 * 1024, '/mnt/back up' => 10153532 * 1024 }, 'df sizes' );
my $filesystems = System::InvAndConf::Storage::Inventory::Filesystems::items(
	[
		{ source => '/dev/ada0p2',        mountpoint => '/',     fstype => 'ufs',   options => 'ro,noatime' },
		{ source => 'zroot/usr/home',     mountpoint => '/home', fstype => 'zfs',   options => 'rw' },
		{ source => 'devfs',              mountpoint => '/dev',  fstype => 'devfs', options => 'rw' },
		{ source => 'nas:/export/backup', mountpoint => '/nas',  fstype => 'nfs',   options => 'rw' },
	],
	{ '/' => 20794568704, '/home' => 1000 }
);
is_deeply( [ map { $_->{mountpoint} } @{$filesystems} ], [ '/', '/home', '/nas' ], 'pseudo filesystems left out' );
is( $filesystems->[0]{size},      20794568704, 'filesystem size' );
is( $filesystems->[0]{read_only}, 1,           'read only' );
is( $filesystems->[1]{size},      undef,       'no size for zfs' );
is_deeply(
	System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux::parse_mounts(
		"/dev/sdb1 /mnt/back\\040up ext4 rw,relatime 0 0\nproc /proc proc rw 0 0\n")->[0],
	{ source => '/dev/sdb1', mountpoint => '/mnt/back up', fstype => 'ext4', options => 'rw,relatime' },
	'mounts unescaped'
);

# storage pools
my $P      = 'System::InvAndConf::Storage::Inventory::StoragePools::backends::Linux';
my $mdstat = $P->can('parse_mdstat')->(<<'EOF_MD');
Personalities : [raid1] [raid6] [raid5] [raid4]
md1 : active raid5 sdd1[3] sdc1[1] sdb1[0](F)
      1953260544 blocks super 1.2 level 5, 512k chunk, algorithm 2 [3/2] [_UU]

md0 : active (auto-read-only) raid1 sdb2[1] sda2[0]
      976630464 blocks super 1.2 [2/2] [UU]
      bitmap: 0/8 pages [0KB], 65536KB chunk

unused devices: <none>
EOF_MD
is_deeply( [ map { join( ' ', @{$_}{qw(name level size members)} ) } @{$mdstat} ],
	[ 'md1 raid5 ' . 1953260544 * 1024 . ' sdb1,sdc1,sdd1', 'md0 raid1 ' . 976630464 * 1024 . ' sda2,sdb2' ],
	'mdstat' );
my $lvm = $P->can('lvm_pools')
	->( "  vg0|AbCd-1234-EfGh|500103643136\n", "  /dev/sdb2|vg0\n  /dev/sda2|vg0\n  /dev/sdc1|\n" );
is_deeply(
	[ @{ $lvm->[0] }{qw(name kind uuid size members)} ],
	[ 'vg0', 'lvm', 'AbCd-1234-EfGh', 500103643136, 'sda2,sdb2' ],
	'lvm volume group'
);
ok( exists( $lvm->[0]{level} ) && !defined( $lvm->[0]{level} ), 'lvm level undef, not left out' );
is_deeply( $mdstat->[0]{raw}, {}, 'mdraid raw empty, not left out' );

# PCI, a class code that does not parse
{
	my $root = tempdir( CLEANUP => 1 );
	$put_in->( $root, '/sys/bus/pci/devices/0000:00:1f.0/vendor', "0x8086\n" );
	$put_in->( $root, '/sys/bus/pci/devices/0000:00:1f.0/class',  "bogus\n" );
	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT   = $root;
	local *System::InvAndConf::PCIIDs::load = sub { return { vendors => {}, classes => {} } };
	my $pci = System::InvAndConf::PCI::Inventory::PCI::backends::Linux->collect;
	ok( exists( $pci->[0]{class_name} ) && !defined( $pci->[0]{class_name} ), 'PCI class_name undef, not left out' );
}

# host
my $H = 'System::InvAndConf::Host::Inventory::Host::backends::Linux';
is( $H->can('dmi_virtualization')->( { sys_vendor => 'QEMU', product_name => 'Standard PC (Q35 + ICH9, 2009)' } ),
	'qemu', 'dmi qemu' );
is(
	$H->can('dmi_virtualization')->( { sys_vendor => 'Microsoft Corporation', product_name => 'Virtual Machine' } ),
	'microsoft',
	'dmi hyper-v'
);
is( $H->can('dmi_virtualization')->( { sys_vendor => 'Dell Inc.', product_name => 'PowerEdge R650' } ),
	undef, 'dmi bare metal' );
is( $H->can('container_from_environ')->("PATH=/bin\0container=lxc\0"), 'lxc', 'container env' );
{
	my $root = tempdir( CLEANUP => 1 );
	$put_in->( $root, '/sys/class/dmi/id/sys_vendor',   "VMware, Inc.\n" );
	$put_in->( $root, '/sys/class/dmi/id/chassis_type', "23\n" );
	$put_in->( $root, '/proc/cpuinfo',                  "processor\t: 0\nflags\t\t: fpu hypervisor\n" );
	$put_in->( $root, '/proc/stat',                     "cpu  1 2 3\nbtime 1761300000\n" );
	$put_in->( $root, '/proc/meminfo',                  "MemTotal:       16384 kB\nSwapTotal:       2048 kB\n" );
	$put_in->( $root, '/etc/machine-id',                "0F3C9A1E5B7D4C2A8E6F1B3D5A7C9E0F\n" );
	$put_in->( $root, '/etc/os-release', qq{ID=debian\nVERSION_ID="13"\nPRETTY_NAME="Debian GNU/Linux 13 (trixie)"\n} );
	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT                                              = $root;
	local *System::InvAndConf::Host::Inventory::Host::backends::Linux::reboot_required = sub { return 0 };
	my $host = $H->collect;
	is_deeply(
		[
			@{$host}{
				qw(os os_release distro distro_version virtualization_type virtualization boot_time machine_id chassis_type reboot_required)
			}
		],
		[
			'linux',  'Debian GNU/Linux 13 (trixie)',
			'debian', '13', 'vm', 'vmware', 1761300000,
			'0f3c9a1e5b7d4c2a8e6f1b3d5a7c9e0f',
			'Rack Mount Chassis', 0
		],
		'host fields from fixtures'
	);
	$put_in->( $root, '/proc/1/environ', "container=lxc\0" );
	is( $H->virtualization->{virtualization}, 'lxc', 'container wins over the VM' );
	is( $host->{mac},                         undef, 'no /sys/module, MAC unknown' );
	is_deeply(
		System::InvAndConf::Memory::Inventory::Totals->collect( os => 'linux' ),
		{ memory => 16384 * 1024, swap => 2048 * 1024 },
		'memory totals from /proc/meminfo'
	);
	ok( !exists( $host->{memory_total} ), 'not in the host' );
	unlink( $root . '/etc/machine-id' );
	my $without_id = $H->collect;
	ok( exists( $without_id->{machine_id} ) && !defined( $without_id->{machine_id} ),
		'no machine-id, undef not left out' );
}

# the MAC framework
is( $H->can('selinux_policy')->("# comment\nSELINUX=enforcing\nSELINUXTYPE=targeted\n"), 'targeted', 'selinux policy' );
is( $H->can('selinux_policy')->(undef),                                                  undef, 'no selinux config' );
is_deeply(
	$H->can('apparmor_profiles')
		->("/usr/sbin/cupsd (enforce)\nlsb_release (complain)\nnvidia_modprobe (enforce)\nsnap.foo (unconfined)\n"),
	{ total => 4, enforce => 2, complain => 1 },
	'apparmor profiles counted by mode'
);
is_deeply( $H->can('apparmor_profiles')->(''), { total => 0, enforce => 0, complain => 0 }, 'no apparmor profiles' );
{
	my $security = sub {
		my ($root) = @_;
		local $System::InvAndConf::Util::ROOT = $root;
		return $H->security;
	};
	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/sys/module' );
	is_deeply( $security->($root), { mac => 'none', mac_mode => undef, mac_profiles => undef, raw => {} }, 'no MAC' );
	is_deeply(
		$security->( tempdir( CLEANUP => 1 ) ),
		{ mac => undef, mac_mode => undef, mac_profiles => undef, raw => {} },
		'no sysfs, unknown'
	);

	$root = tempdir( CLEANUP => 1 );
	make_path( $root . '/sys/module' );
	$put_in->( $root, '/sys/fs/selinux/enforce', '1' );
	$put_in->( $root, '/etc/selinux/config',     "SELINUX=enforcing\nSELINUXTYPE=targeted\n" );
	is_deeply(
		$security->($root),
		{
			mac          => 'selinux',
			mac_mode     => 'enforcing',
			mac_profiles => undef,
			raw          => { selinux_policy => 'targeted' }
		},
		'SELinux enforcing'
	);
	$put_in->( $root, '/sys/fs/selinux/enforce', '0' );
	is( $security->($root)->{mac_mode}, 'permissive', 'SELinux permissive' );
	unlink( $root . '/sys/fs/selinux/enforce' );
	is_deeply(
		[ @{ $security->($root) }{qw(mac mac_mode)} ],
		[ 'selinux', 'disabled' ],
		'SELinux without a policy loaded'
	);

	$root = tempdir( CLEANUP => 1 );
	$put_in->( $root, '/sys/module/apparmor/parameters/enabled', "Y\n" );
	$put_in->(
		$root,
		'/sys/kernel/security/apparmor/profiles',
		"/usr/sbin/cupsd (enforce)\nlsb_release (complain)\nnvidia_modprobe (enforce)\n"
	);
	is_deeply(
		$security->($root),
		{
			mac          => 'apparmor',
			mac_mode     => 'enforcing',
			mac_profiles => 3,
			raw          => { apparmor_enforce => 2, apparmor_complain => 1 }
		},
		'AppArmor with profiles'
	);
	$put_in->( $root, '/sys/kernel/security/apparmor/profiles', '' );
	is_deeply(
		$security->($root),
		{
			mac          => 'apparmor',
			mac_mode     => 'enforcing',
			mac_profiles => 0,
			raw          => { apparmor_enforce => 0, apparmor_complain => 0 }
		},
		'AppArmor with no profiles loaded'
	);
	unlink( $root . '/sys/kernel/security/apparmor/profiles' );
	is_deeply(
		$security->($root),
		{ mac => 'apparmor', mac_mode => 'enforcing', mac_profiles => undef, raw => {} },
		'AppArmor profiles unreadable'
	);
	$put_in->( $root, '/sys/module/apparmor/parameters/enabled', "N\n" );
	is( $security->($root)->{mac_mode}, 'disabled', 'AppArmor disabled' );
}

# storage controllers
my $K = 'System::InvAndConf::Storage::Inventory::StorageControllers::backends::Linux';
is( $K->can('controller_kind')->( 'qla2xxx',      1, 0 ), 'fc',     'FC kind' );
is( $K->can('controller_kind')->( 'megaraid_sas', 0, 0 ), 'raid',   'RAID kind' );
is( $K->can('controller_kind')->( 'mpt3sas',      0, 1 ), 'sas',    'SAS kind' );
is( $K->can('controller_kind')->( 'ahci',         0, 0 ), 'sata',   'SATA kind' );
is( $K->can('controller_kind')->( 'virtio_scsi',  0, 0 ), 'virtio', 'virtio kind' );
{
	my $root = tempdir( CLEANUP => 1 );
	my $put  = sub { $put_in->( $root, @_ ) };
	my $host = sub {
		my ( $name, $device_path, %attrs ) = @_;
		$put->( "/sys/devices/$device_path/$name/scsi_host/$name/$_", $attrs{$_} . "\n" ) foreach ( keys(%attrs) );
		make_path( $root . '/sys/class/scsi_host' );
		symlink( "../../devices/$device_path/$name/scsi_host/$name", $root . '/sys/class/scsi_host/' . $name )
			or die($OS_ERROR);
	};
	$host->( 'host0', 'pci0000:00/0000:00:17.0/ata1', proc_name => 'ahci' );
	$host->( 'host1', 'pci0000:00/0000:00:17.0/ata2', proc_name => 'ahci' );
	$host->(
		'host2', 'pci0000:00/0000:00:01.0/0000:01:00.0',
		proc_name        => 'mpt3sas',
		board_name       => 'SAS9300-8i',
		version_fw       => '16.00.12.00',
		version_bios     => '08.37.00.00',
		host_sas_address => '0x500605b0012345a0'
	);
	$host->( 'host3', 'pci0000:00/0000:00:02.0/0000:03:00.0', proc_name => 'qla2xxx', fw_version => '8.08.231' );
	$put->( '/sys/class/fc_host/host3/port_name', "0x21000024ff123456\n" );
	$put->( '/sys/class/fc_host/host3/node_name', "0x20000024ff123456\n" );
	$put->( '/sys/class/sas_host/host2/uevent',   "\n" );
	$host->( 'host6', 'pci0000:00/0000:00:14.0/usb2/2-1/2-1:1.0', proc_name => 'usb-storage' );
	$put->( '/sys/bus/pci/devices/0000:00:17.0/vendor', "0x8086\n" );
	$put->( '/sys/bus/pci/devices/0000:00:17.0/device', "0xa352\n" );

	local $System::InvAndConf::Util::ROOT = $root;
	my $controllers = $K->collect;
	is_deeply(
		[ map { join( ' ', $_->{pci_address}, $_->{name}, $_->{kind} ) } @{$controllers} ],
		[ '0000:00:17.0 host0 sata', '0000:01:00.0 host2 sas', '0000:03:00.0 host3 fc' ],
		'controllers, one per PCI device, USB left out'
	);
	is_deeply( $controllers->[0]{raw}{hosts}, [ 'host0', 'host1' ], 'AHCI ports folded together' );
	is_deeply(
		[ @{ $controllers->[1] }{qw(model firmware bios_version sas_address)} ],
		[ 'SAS9300-8i', '16.00.12.00', '08.37.00.00', '0x500605b0012345a0' ],
		'mpt3sas attrs'
	);
	is_deeply(
		[ @{ $controllers->[2] }{qw(firmware wwpn wwnn)} ],
		[ '8.08.231', '0x21000024ff123456', '0x20000024ff123456' ],
		'FC WWNs'
	);
}

# the whole firmware of ATA disks, from their IDENTIFY data
{
	my $L       = 'System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux';
	my $id_text = do { local $/; open( my $fh, '<', 't/data/ata-identify.txt' ) or die($OS_ERROR); <$fh> };
	is( $L->can('parse_ata_firmware')->($id_text),                      'SBFM61.5', 'ATA identify firmware' );
	is( $L->can('parse_ata_firmware')->("0040 3fff\n"),                 undef,      'ATA identify, too short' );
	is( $L->can('parse_ata_firmware')->( join( ' ', ('0000') x 256 ) ), undef,      'ATA identify, blank firmware' );

	my $root = tempdir( CLEANUP => 1 );
	my $port = '/sys/devices/pci0000:00/0000:00:1f.2/ata1';
	my $link = '../devices/pci0000:00/0000:00:1f.2/ata1/host0/target0:0:0/0:0:0:0/block/sda';
	$put_in->( $root, $port . '/link1/dev1.0/ata_device/dev1.0/id', $id_text );
	make_path( $root . '/sys/block' );
	is( $L->can('ata_firmware')->( $root . '/sys/block/sda', $link ), 'SBFM61.5', 'ATA firmware from its port' );
	is(
		$L->can('ata_firmware')
			->( $root . '/sys/block/nvme0n1', '../devices/pci0000:00/0000:00:1d.0/0000:3d:00.0/nvme/nvme0/nvme0n1' ),
		undef,
		'not ATA'
	);
	$put_in->( $root, $port . '/link1.1/dev1.1.0/ata_device/dev1.1.0/id', $id_text );
	is( $L->can('ata_firmware')->( $root . '/sys/block/sda', $link ), undef, 'two devices on the port, can not tell' );
}

# PCI, IOMMU groups and physical slots
{
	my $root       = tempdir( CLEANUP => 1 );
	my $device_dir = '/sys/bus/pci/devices/0000:3d:00.0';
	$put_in->( $root, $device_dir . '/vendor', "0x144d\n" );
	$put_in->( $root, $device_dir . '/device', "0xa80a\n" );
	$put_in->( $root, $device_dir . '/class',  "0x010802\n" );
	make_path( $root . '/sys/kernel/iommu_groups/27' );
	symlink( $root . '/sys/kernel/iommu_groups/27', $root . $device_dir . '/iommu_group' ) or die($OS_ERROR);
	make_path( $root . '/sys/bus/pci/drivers/vfio-pci' );
	symlink( $root . '/sys/bus/pci/drivers/vfio-pci', $root . $device_dir . '/driver' ) or die($OS_ERROR);
	$put_in->( $root, '/sys/bus/pci/devices/0000:00:1f.6/vendor', "0x8086\n" );
	$put_in->( $root, '/sys/bus/pci/slots/12/address',            "0000:3d:00\n" );
	$put_in->( $root, '/sys/bus/pci/slots/3-1/address',           "0000:5e:00\n" );

	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT   = $root;
	local *System::InvAndConf::PCIIDs::load = sub { return { vendors => {}, classes => {} } };
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(address driver iommu_group physical_slot)} )
			} @{ System::InvAndConf::PCI::Inventory::PCI::backends::Linux->collect }
		],
		[ '0000:00:1f.6 - - -', '0000:3d:00.0 vfio-pci 27 12' ],
		'PCI IOMMU group and physical slot'
	);
}

# PCI, the PCIe link, as a x8 card in a x4 slot, an empty slot's port, a
# GPU asleep, and a device with no PCIe link
{
	my $root  = tempdir( CLEANUP => 1 );
	my %links = (
		'0000:3b:00.0' => [ '8.0 GT/s PCIe', '8.0 GT/s PCIe', '4',  '8' ],
		'0000:00:1c.2' => [ '2.5 GT/s PCIe', '5.0 GT/s PCIe', '0',  '1' ],
		'0000:01:00.0' => [ 'Unknown',       '8.0 GT/s PCIe', '63', '63' ],
		'0000:00:1b.0' => [ 'Unknown',       'Unknown',       '0',  '255' ],
	);
	foreach my $address ( sort( keys(%links) ) ) {
		my $dir = '/sys/bus/pci/devices/' . $address;
		$put_in->( $root, $dir . '/vendor', "0x8086\n" );
		my @files = qw(current_link_speed max_link_speed current_link_width max_link_width);
		foreach my $index ( 0 .. $#files ) {
			$put_in->( $root, $dir . '/' . $files[$index], $links{$address}[$index] . "\n" );
		}
	}
	$put_in->( $root, '/sys/bus/pci/devices/0000:00:1f.0/vendor', "0x8086\n" );

	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT   = $root;
	local *System::InvAndConf::PCIIDs::load = sub { return { vendors => {}, classes => {} } };
	is_deeply(
		{
			map { $_->{address} => [ @{$_}{qw(link_speed link_speed_max link_width link_width_max)} ] }
				@{ System::InvAndConf::PCI::Inventory::PCI::backends::Linux->collect }
		},
		{
			'0000:3b:00.0' => [ 8,     8,     4,     8 ],
			'0000:00:1c.2' => [ undef, 5,     0,     1 ],
			'0000:01:00.0' => [ undef, 8,     undef, undef ],
			'0000:00:1b.0' => [ undef, undef, undef, undef ],
			'0000:00:1f.0' => [ undef, undef, undef, undef ],
		},
		'PCIe link, down and asleep and none told apart'
	);
}

# PCI, SR-IOV, a physical function with two of its VFs on, and a device
# without SR-IOV
{
	my $root   = tempdir( CLEANUP => 1 );
	my $pf_dir = '/sys/bus/pci/devices/0000:3b:00.0';
	$put_in->( $root, $pf_dir . '/vendor',         "0x8086\n" );
	$put_in->( $root, $pf_dir . '/sriov_totalvfs', "64\n" );
	$put_in->( $root, $pf_dir . '/sriov_numvfs',   "2\n" );
	foreach my $vf_address (qw(0000:3b:02.0 0000:3b:02.1)) {
		my $vf_dir = '/sys/bus/pci/devices/' . $vf_address;
		$put_in->( $root, $vf_dir . '/vendor', "0x8086\n" );
		symlink( '../0000:3b:00.0', $root . $vf_dir . '/physfn' ) or die($OS_ERROR);
	}
	$put_in->( $root, '/sys/bus/pci/devices/0000:00:1f.6/vendor', "0x8086\n" );

	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT   = $root;
	local *System::InvAndConf::PCIIDs::load = sub { return { vendors => {}, classes => {} } };
	is_deeply(
		{
			map { $_->{address} => [ @{$_}{qw(sriov_total_vfs sriov_vfs physical_function)} ] }
				@{ System::InvAndConf::PCI::Inventory::PCI::backends::Linux->collect }
		},
		{
			'0000:3b:00.0' => [ 64,    2,     undef ],
			'0000:3b:02.0' => [ undef, undef, '0000:3b:00.0' ],
			'0000:3b:02.1' => [ undef, undef, '0000:3b:00.0' ],
			'0000:00:1f.6' => [ undef, undef, undef ],
		},
		'SR-IOV, the VFs of a physical function and the physical function of a VF'
	);
}

# PCI, the NUMA node, one on node 1, one tied to none, and one with no
# numa_node file, as without NUMA in the kernel
{
	my $root = tempdir( CLEANUP => 1 );
	$put_in->( $root, '/sys/bus/pci/devices/0000:81:00.0/numa_node', "1\n" );
	$put_in->( $root, '/sys/bus/pci/devices/0000:00:1f.6/numa_node', "-1\n" );
	$put_in->( $root, '/sys/bus/pci/devices/0000:02:00.0/vendor',    "0x11ab\n" );

	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT   = $root;
	local *System::InvAndConf::PCIIDs::load = sub { return { vendors => {}, classes => {} } };
	my $devices = System::InvAndConf::PCI::Inventory::PCI::backends::Linux->collect;
	is_deeply(
		{ map { $_->{address} => $_->{numa_node} } @{$devices} },
		{ '0000:81:00.0' => 1, '0000:00:1f.6' => undef, '0000:02:00.0' => undef },
		'NUMA node, -1 and no file as none'
	);
	is_deeply( [ map { $_->{raw} } @{$devices} ], [ {}, {}, {} ], 'NUMA node not in raw' );
}

# PCI slots, a hot plug one with a card, an empty one, and one only named by
# the firmware
{
	my $root  = tempdir( CLEANUP => 1 );
	my %slots = (
		'12' => {
			address       => "0000:3D:00\n",
			adapter       => "1\n",
			power         => "1\n",
			latch         => "1\n",
			cur_bus_speed => "16.0 GT/s PCIe\n",
			max_bus_speed => "16.0 GT/s PCIe\n"
		},
		'1-1' => {
			address       => "0000:06:00\n",
			adapter       => "0\n",
			power         => "0\n",
			latch         => "1\n",
			cur_bus_speed => "2.5 GT/s PCIe\n",
			max_bus_speed => "5.0 GT/s PCIe\n"
		},
		'3' => { address => "0000:5e:00\n", cur_bus_speed => "Unknown\n" },
	);
	foreach my $name ( sort( keys(%slots) ) ) {
		foreach my $file ( sort( keys( %{ $slots{$name} } ) ) ) {
			$put_in->( $root, '/sys/bus/pci/slots/' . $name . '/' . $file, $slots{$name}{$file} );
		}
	}

	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		System::InvAndConf::PCI::Inventory::Slots->collect( os => 'linux' ),
		[
			{
				name         => '1-1',
				address      => '0000:06:00',
				card_present => 0,
				power        => 0,
				latch        => 1,
				speed        => 2.5,
				speed_max    => 5
			},
			{
				name         => '12',
				address      => '0000:3d:00',
				card_present => 1,
				power        => 1,
				latch        => 1,
				speed        => 16,
				speed_max    => 16
			},
			{
				name         => '3',
				address      => '0000:5e:00',
				card_present => undef,
				power        => undef,
				latch        => undef,
				speed        => undef,
				speed_max    => undef
			},
		],
		'PCI slots, hot plug with and without a card, and one the firmware only names'
	);
	is( System::InvAndConf::PCI::Inventory::Slots->collect( os => 'freebsd' ), undef, 'PCI slots not on FreeBSD' );
}

# device tree, for boards without SMBIOS
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		$H->can('devicetree_identity')->(),
		{ system_product => undef, board_name => undef, system_serial => undef },
		'no device tree'
	);
	$put_in->( $root, '/sys/firmware/devicetree/base/model',      "GL.iNet GL-MT6000\0" );
	$put_in->( $root, '/sys/firmware/devicetree/base/compatible', "glinet,gl-mt6000\0mediatek,mt7986a\0" );
	is_deeply(
		$H->can('devicetree_identity')->(),
		{ system_product => 'GL.iNet GL-MT6000', board_name => 'glinet,gl-mt6000', system_serial => undef },
		'device tree model and board'
	);
}

done_testing;
