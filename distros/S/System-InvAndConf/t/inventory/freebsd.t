#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::Host::Inventory::Host::backends::FreeBSD;
use System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD;
use System::InvAndConf::PCI::Inventory::PCI::backends::FreeBSD;
use System::InvAndConf::USB::Inventory::USB::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::Partitions::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::GEOM;

# These are the parsers and logic, which do not need FreeBSD to test.

# host
my $H    = 'System::InvAndConf::Host::Inventory::Host::backends::FreeBSD';
my $kenv = $H->can('parse_kenv')
	->(qq{smbios.system.maker="LENOVO"\nsmbios.system.serial="PC0ABCDE"\nsmbios.chassis.type="Notebook"\n});
is( $kenv->{'smbios.system.maker'}, 'LENOVO',   'kenv' );
is( $kenv->{'smbios.chassis.type'}, 'Notebook', 'kenv chassis' );
is_deeply(
	$H->can('vm_guest_virtualization')->('hv'),
	{ virtualization_type => 'vm', virtualization => 'microsoft' },
	'vm_guest hv'
);
is( $H->can('vm_guest_virtualization')->('none')->{virtualization_type}, 'none', 'vm_guest none' );
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command        = sub { return undef };
	local *System::InvAndConf::Util::run_command_status = sub { return ( undef, -1 ) };
	local *System::InvAndConf::Sysctl::sysctl           = sub { return undef };
	my $host = $H->collect;
	is_deeply(
		[
			map { exists( $host->{$_} ) ? $host->{$_} : 'missing' }
				qw(machine_id virtualization_type virtualization)
		],
		[ undef, undef, undef ],
		'nothing known, the fields are undef, not left out'
	);
}
is( $H->can('kernels_differ')->( "14.3-RELEASE-p4\n", "14.3-RELEASE-p3\n" ), 1,     'kernels differ' );
is( $H->can('kernels_differ')->( "14.3-RELEASE-p4\n", '14.3-RELEASE-p4' ),   0,     'kernels match' );
is( $H->can('kernels_differ')->( undef,               '14.3-RELEASE' ),      undef, 'kernel unknown' );
is( $H->can('kernels_differ')->( '',                  '14.3-RELEASE' ),      undef, 'kernel empty' );

# CPUs
my $C = 'System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD';
is( $C->can('max_mhz')->('3201/45000 3200/45000 2400/30000'), 3201,  'max from freq_levels' );
is( $C->can('max_mhz')->(undef),                              undef, 'no freq_levels' );
is_deeply(
	$C->can('packages_from_x2apic')->( { thread_shift => 1, package_shift => 4 }, 0, 1, 2, 3, 16, 17, 18, 19 ),
	[ { package_id => 0, cores => 2, threads => 4 }, { package_id => 1, cores => 2, threads => 4 } ],
	'two packages from x2APIC IDs'
);
is_deeply(
	$C->can('packages_from_x2apic')->( { thread_shift => 0, package_shift => 3 }, 0 .. 5 ),
	[ { package_id => 0, cores => 6, threads => 6 } ],
	'no SMT'
);
{
	no warnings 'redefine';
	my %sysctls = ( 'hw.ncpu' => 4, 'kern.smp.cores' => 2, 'hw.model' => 'Some CPU', 'hw.clockrate' => 3000 );
	# A fake root with its own dmesg.boot, so the host's is never read.
	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/var/run' );
	open( my $dmesg_fh, '>', $root . '/var/run/dmesg.boot' ) or die($OS_ERROR);
	print $dmesg_fh "CPU: Some CPU (3000.00-MHz K8-class CPU)\n"
		. "  Features=0x178bfbff<FPU,VME,SSE2>\n"
		. "  Features2=0x7ef8320b<SSE3,SSE4.1,AESNI>\n"
		. "  VT-x: PAT,HLT\n";
	close($dmesg_fh);
	local $System::InvAndConf::Util::ROOT                       = $root;
	local *System::InvAndConf::Sysctl::sysctl                   = sub { return $sysctls{ $_[0] } };
	local *System::InvAndConf::DMIDecode::run                   = sub { return undef };
	local *System::InvAndConf::CPU::Inventory::CPUID::available = sub { return 0 };
	is_deeply(
		$C->collect,
		[
			{
				package_id   => 0,
				vendor       => undef,
				model        => 'Some CPU',
				family       => undef,
				model_number => undef,
				stepping     => undef,
				cores        => 2,
				threads      => 4,
				max_mhz      => 3000,
				microcode    => undef,
				flags        => 'aesni,fpu,sse2,sse3,sse4_1,vme',
				raw          => {},
			}
		],
		'sysctl only, flags from dmesg.boot'
	);

	# a 2 package, 2 core, 2 thread box via cpuctl
	my %leaves = (
		'0:0'    => [ 0x16,    0x756e6547, 0x6c65746e, 0x49656e69 ],
		'0:1'    => [ 0x906ea, 0,          0,          0 ],
		'0:11:0' => [ 1,       2,          0x100,      0 ],
		'0:11:1' => [ 4,       4,          0x201,      0 ],
		'0:11:2' => [ 0,       0,          2,          0 ],
	);
	my @x2apic = ( 0, 1, 2, 3, 16, 17, 18, 19 );
	$sysctls{'hw.ncpu'} = 8;
	local *System::InvAndConf::CPU::Inventory::CPUID::available = sub { return 1 };
	local *System::InvAndConf::CPU::Inventory::CPUID::cpuid     = sub {
		return $leaves{ join( ':', grep { defined } @_ ) };
	};
	local *System::InvAndConf::CPU::Inventory::CPUID::x2apic_id = sub { return $x2apic[ $_[0] ] };
	my $cpus = $C->collect;
	is( scalar( @{$cpus} ), 2, 'cpuctl packages' );
	is_deeply(
		[ @{ $cpus->[1] }{qw(package_id vendor family model_number stepping cores threads model)} ],
		[ 1, 'GenuineIntel', 6, 158, 10, 2, 4, 'Some CPU' ],
		'cpuctl package fields'
	);

	# with dmidecode, cpufreq's max and cpuctl's microcode still used
	local *System::InvAndConf::DMIDecode::run = sub { return [] };
	local *System::InvAndConf::DMIDecode::processors
		= sub { return [ { package_id => 0, max_mhz => 4000, microcode => undef } ] };
	no warnings qw(once);
	local *System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD::microcode = sub { return 'f4' };
	$sysctls{'dev.cpu.0.freq_levels'} = '3201/45000 800/8000';
	is_deeply(
		[ map { @{$_}{qw(max_mhz microcode flags)} } @{ $C->collect } ],
		[ 3201, 'f4', 'aesni,fpu,sse2,sse3,sse4_1,vme' ],
		'dmidecode, max from cpufreq and microcode from cpuctl'
	);
	delete( $sysctls{'dev.cpu.0.freq_levels'} );
	is( $C->collect->[0]{max_mhz}, 4000, 'dmidecode, max from DMI without cpufreq' );
}

# PCI, new and old formats
my $pci = System::InvAndConf::PCI::Inventory::PCI::backends::FreeBSD::parse_pciconf(<<'EOF_PCI');
hostb0@pci0:0:0:0:	class=0x060000 rev=0x07 hdr=0x00 vendor=0x8086 device=0x3ec2 subvendor=0x17aa subdevice=0x312d
    vendor     = 'Intel Corporation'
    device     = '8th Gen Core Processor Host Bridge/DRAM Registers'
    class      = bridge
    subclass   = HOST-PCI
em0@pci0:0:31:6:	class=0x020000 rev=0x10 hdr=0x00 vendor=0x8086 device=0x15bc subvendor=0x17aa subdevice=0x312d
    vendor     = 'Intel Corporation'
    device     = 'Ethernet Connection (7) I219-V'
    class      = network
    subclass   = ethernet
    cap 01[c8] = powerspec 3  supports D0 D3  current D0
    cap 10[a0] = PCI-Express 2 endpoint max data 256(512) FLR RO NS
                 max read 512
                 link x4(x8) speed 8.0(8.0) ASPM disabled(L0s/L1)
none0@pci0:0:20:2:	class=0x118000 rev=0x10 hdr=0x00 vendor=0x8086 device=0xa379 subvendor=0x17aa subdevice=0x312d
    vendor     = 'Intel Corporation'
    class      = dasp
igb0@pci0:3:0:0:	class=0x020000 card=0x00008086 chip=0x15338086 rev=0x03 hdr=0x00
    vendor     = 'Intel Corporation'
EOF_PCI
is( scalar( @{$pci} ), 4, 'pciconf devices' );
is_deeply(
	[
		@{ $pci->[1] }{
			qw(address vendor_id device_id subvendor_id subdevice_id class_code revision driver class_name device_name)}
	],
	[
		'0000:00:1f.6', '8086', '15bc', '17aa', '312d', '020000', '10', 'em', 'ethernet',
		'Ethernet Connection (7) I219-V'
	],
	'pciconf fields'
);
is( $pci->[1]{raw}{device}, 'em0', 'pciconf device unit' );
is_deeply(
	[ @{ $pci->[1] }{qw(link_speed link_speed_max link_width link_width_max)} ],
	[ 8, 8, 4, 8 ],
	'pciconf PCIe link'
);
is_deeply(
	[ @{ $pci->[0] }{qw(link_speed link_speed_max link_width link_width_max)} ],
	[ undef, undef, undef, undef ],
	'pciconf no PCIe link'
);
is_deeply(
	System::InvAndConf::PCI::Inventory::PCI::link_fields( 0, 8, 0, 4 ),
	{ link_speed => undef, link_speed_max => 8, link_width => 0, link_width_max => 4 },
	'link down, as pciconf gives it'
);
is_deeply(
	[ @{ $pci->[1] }{qw(sriov_total_vfs sriov_vfs physical_function)} ],
	[ undef, undef, undef ],
	'pciconf no SR-IOV'
);

# SR-IOV, a physical function with two VFs on, at RID offset 0x80 and
# stride 2, so devfn 0x80 and 0x82
my $sriov = System::InvAndConf::PCI::Inventory::PCI::backends::FreeBSD::parse_pciconf(<<'EOF_SRIOV');
ix0@pci0:3:0:0:	class=0x020000 rev=0x01 hdr=0x00 vendor=0x8086 device=0x10fb subvendor=0x8086 subdevice=0x0003
    vendor     = 'Intel Corporation'
    cap 10[a0] = PCI-Express 2 endpoint max data 256(512) FLR RO NS
                 link x8(x8) speed 5.0(5.0) ASPM disabled(L0s)
    ecap 0010[160] = SR-IOV 1 IOV enabled, Memory Space enabled, ARI disabled
                     2 VFs configured out of 64 supported
                     First VF RID Offset 0x0080, VF RID Stride 0x0002
                     VF Device ID 0x10ed
ixv0@pci0:3:16:0:	class=0x020000 rev=0x01 hdr=0x00 vendor=0x8086 device=0x10ed subvendor=0x8086 subdevice=0x0003
    vendor     = 'Intel Corporation'
ixv1@pci0:3:16:2:	class=0x020000 rev=0x01 hdr=0x00 vendor=0x8086 device=0x10ed subvendor=0x8086 subdevice=0x0003
    vendor     = 'Intel Corporation'
EOF_SRIOV
is_deeply(
	{ map { $_->{address} => [ @{$_}{qw(sriov_total_vfs sriov_vfs physical_function)} ] } @{$sriov} },
	{
		'0000:03:00.0' => [ 64,    2,     undef ],
		'0000:03:10.0' => [ undef, undef, '0000:03:00.0' ],
		'0000:03:10.2' => [ undef, undef, '0000:03:00.0' ],
	},
	'pciconf SR-IOV, the VFs found from the RID offset and stride'
);
is_deeply(
	[ @{ $sriov->[0]{raw} }{qw(vf_rid_offset vf_rid_stride)} ],
	[ 0x80, 2 ],
	'pciconf SR-IOV RID offset and stride in raw'
);
is( $pci->[2]{driver},     undef,  'no driver for none' );
is( $pci->[2]{class_name}, 'dasp', 'class used without subclass' );
is_deeply(
	[ @{ $pci->[3] }{qw(address vendor_id device_id subvendor_id subdevice_id)} ],
	[ '0000:03:00.0', '8086', '1533', '8086', '0000' ],
	'old chip/card format'
);

# USB
my $U        = 'System::InvAndConf::USB::Inventory::USB::backends::FreeBSD';
my $usb_list = $U->can('parse_usbconfig_list')->(<<'EOF_USB');
ugen0.1: <Intel XHCI root HUB> at usbus0, cfg=0 md=HOST spd=SUPER (5.0Gbps) pwr=SAVE (0mA)
ugen0.2: <Logitech USB Receiver> at usbus0, cfg=0 md=HOST spd=FULL (12Mbps) pwr=ON (98mA)
EOF_USB
is( scalar( @{$usb_list} ), 2, 'usbconfig list' );
is_deeply(
	[ @{ $usb_list->[1] }{qw(name address description bus speed)} ],
	[ 'ugen0.2', 2, 'Logitech USB Receiver', 'usbus0', '12Mbps' ],
	'usbconfig list fields'
);
is( $usb_list->[0]{address}, 1, 'root hub address' );
my $usb_desc = $U->can('parse_usbconfig_descriptor')->(<<'EOF_DESC');
ugen0.2: <Logitech USB Receiver> at usbus0, cfg=0 md=HOST spd=FULL (12Mbps) pwr=ON (98mA)

  bLength = 0x0012
  bDescriptorType = 0x0001
  bcdUSB = 0x0200
  bDeviceClass = 0x0000  <Probed by interface class>
  idVendor = 0x046d
  idProduct = 0xc52b
  iManufacturer = 0x0001  <Logitech>
  iProduct = 0x0002  <USB Receiver>
  iSerialNumber = 0x0000  <no string>
EOF_DESC
is_deeply(
	[ @{$usb_desc}{qw(idVendor idProduct bDeviceClass iManufacturer iProduct iSerialNumber bcdUSB)} ],
	[ '046d', 'c52b', '00', 'Logitech', 'USB Receiver', undef, '0200' ],
	'usbconfig descriptor'
);
is( $U->can('_bcd_version')->('0200'), '2.00', 'bcd 2.00' );
is( $U->can('_bcd_version')->('0310'), '3.10', 'bcd 3.10' );
SKIP: {
	skip( 'needs to not be root', 1 ) if $EUID == 0;
	no warnings qw(redefine once);
	local *System::InvAndConf::Util::run_command_status
		= sub { return ( "No device match or lack of permissions.\n", 0 ) };
	is( $U->collect, undef, 'usbconfig listing nothing when not root is not knowing' );
}

# disks
my $geom = System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD::parse_geom_disk_list(
	<<'EOF_GEOM', sub { 'ata' } );
Geom name: ada0
Providers:
1. Name: ada0
   Mediasize: 500107862016 (466G)
   Sectorsize: 512
   Stripesize: 4096
   Stripeoffset: 0
   Mode: r2w2e3
   descr: Samsung SSD 860 EVO 500GB
   lunid: 5002538e4095f1fc
   ident: S3Z1NB0K123456X
   rotationrate: 0
   fwsectors: 63
   fwheads: 16

Geom name: ada1
Providers:
1. Name: ada1
   Mediasize: 4000787030016 (3.6T)
   Sectorsize: 512
   Stripesize: 0
   Mode: r0w0e0
   descr: WDC WD40EFRX-68N32N0
   lunid:
   ident: (null)
   rotationrate: 5400

Geom name: cd0
Providers:
1. Name: cd0
   Mediasize: 0 (0B)
   Sectorsize: 2048
   Mode: r0w0e0
   descr: HL-DT-ST DVDRAM GUD0N
   rotationrate: unknown
EOF_GEOM
is( scalar( @{$geom} ), 3, 'geom disks' );
is_deeply(
	[
		@{ $geom->[0] }
			{qw(name size model serial wwn rotational logical_sector_size physical_sector_size transport)}
	],
	[
		'ada0', 500107862016, 'Samsung SSD 860 EVO 500GB',
		'S3Z1NB0K123456X', '5002538e4095f1fc', 0, 512, 4096, 'ata'
	],
	'geom SSD'
);
is_deeply( [ @{ $geom->[1] }{qw(serial wwn rotational physical_sector_size)} ], [ undef, undef, 1, 512 ], 'geom HDD' );
is( $geom->[2]{rotational}, undef, 'geom unknown rotation' );
ok( exists( $geom->[0]{vendor} ) && !defined( $geom->[0]{vendor} ), 'geom vendor undef, not left out' );

# partitions
my $gpart = System::InvAndConf::Storage::Inventory::Partitions::backends::FreeBSD::gpart_partitions(
	System::InvAndConf::Storage::Inventory::GEOM::parse_list(<<'EOF_GPART') );
Geom name: ada0
modified: false
state: OK
scheme: GPT
Providers:
1. Name: ada0p1
   Mediasize: 524288 (512K)
   Sectorsize: 512
   Mode: r0w0e0
   rawuuid: 1A2B3C4D-1111-2222-3333-444455556666
   rawtype: 83bd6b9d-7f41-11dc-be0b-001560b84f0f
   label: gptboot0
   length: 524288
   offset: 20480
   type: freebsd-boot
   index: 1
2. Name: ada0p2
   Mediasize: 499584409600 (465G)
   rawuuid: 5a6b7c8d-1111-2222-3333-444455556666
   rawtype: 516e7cba-6ecf-11d6-8ff8-00022d09712b
   label: (null)
   offset: 544768
   type: freebsd-zfs
   index: 2
Consumers:
1. Name: ada0
   Mediasize: 500107862016 (466G)
EOF_GPART
is( scalar( @{$gpart} ), 2, 'gpart partitions' );
is_deeply(
	[ @{ $gpart->[0] }{qw(name disk scheme number start size type type_name label uuid)} ],
	[
		'ada0p1',       'ada0',     'gpt', 1, 20480, 524288, '83bd6b9d-7f41-11dc-be0b-001560b84f0f',
		'freebsd-boot', 'gptboot0', '1a2b3c4d-1111-2222-3333-444455556666'
	],
	'gpart partition'
);
is( $gpart->[1]{label}, undef, 'gpart null label' );

# filesystems
is_deeply(
	System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD::parse_mount_p(
		{
			mount => {
				fstab => [
					{ device => 'zroot/ROOT/default', mntpoint => '/',        fstype => 'zfs', opts => 'rw,noatime' },
					{ device => '/srv/src',           mntpoint => '/mnt/a b', fstype => 'nullfs', opts => 'ro' },
					{ device => 'broken' },
				]
			}
		}
	),
	[
		{ source => 'zroot/ROOT/default', mountpoint => '/',        fstype => 'zfs',    options => 'rw,noatime' },
		{ source => '/srv/src',           mountpoint => '/mnt/a b', fstype => 'nullfs', options => 'ro' },
	],
	'mount -p, a space kept, one without a mountpoint left out'
);
is_deeply( System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD::parse_mount_p( {} ),
	[], 'mount -p, nothing' );

# gmirror
my $gmirror = System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD::geom_pools( 'gmirror',
	System::InvAndConf::Storage::Inventory::GEOM::parse_list(<<'EOF_GMIRROR') );
Geom name: gm0
State: COMPLETE
Components: 2
Balance: load
ID: 3094012345
Providers:
1. Name: mirror/gm0
   Mediasize: 500107861504 (466G)
Consumers:
1. Name: ada1
   Mediasize: 500107862016 (466G)
   State: ACTIVE
2. Name: ada0
   Mediasize: 500107862016 (466G)
   State: ACTIVE
EOF_GMIRROR
is_deeply( [ @{ $gmirror->[0] }{qw(name kind uuid level size members)} ],
	[ 'gm0', 'gmirror', '3094012345', 'mirror', 500107861504, 'ada0,ada1' ], 'gmirror' );

# storage controllers
my $K = 'System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD';
is( $K->can('controller_kind')->( 'mpr', 0 ),       'sas',              'FreeBSD SAS kind' );
is( $K->can('controller_kind')->( 'isp', 1 ),       'fc',               'FreeBSD FC kind' );
is( $K->can('controller_kind')->( 'mrsas', 0 ),     'raid',             'FreeBSD RAID kind' );
is( $K->can('sysctl_wwn')->('2377900762149827670'), '21000024ff123456', 'decimal WWN' );
is( $K->can('sysctl_wwn')->('0x21000024FF123456'),  '21000024ff123456', 'hex WWN' );
is( $K->can('sysctl_wwn')->('0'),                   undef,              'zero WWN' );

# mfi controllers have no CAM bus, so are found from their sysctls, outside jails
{
	no warnings 'redefine';
	my %sysctls = (
		'security.jail.jailed' => '0',
		'dev.mfi.0.%location'  => 'slot=0 function=0 dbsf=pci0:3:0:0 handle=\_SB_.PCI0.BR3A',
		'dev.mfi.0.%desc'      => 'Dell PERC H710 Mini',
	);
	local *System::InvAndConf::Storage::Inventory::CAM::buses = sub { return [] };
	local *System::InvAndConf::Sysctl::sysctl                 = sub { return $sysctls{ $_[0] } };
	is_deeply(
		[ map { join( ' ', @{$_}{qw(name pci_address driver kind model)} ) } @{ $K->collect } ],
		['mfi0 0000:03:00.0 mfi raid Dell PERC H710 Mini'],
		'mfi found without a CAM bus'
	);
	$sysctls{'security.jail.jailed'} = '1';
	is_deeply( $K->collect, [], 'mfi not looked for in a jail' );
}

# device commands failing in a jail mean nothing was forwarded to it
{
	my $jailed;
	my %ran;
	local *System::InvAndConf::Sysctl::sysctl = sub {
		return $jailed if $_[0] eq 'security.jail.jailed';
		return undef;
	};
	local *System::InvAndConf::Util::run_command_status = sub { return @{ $ran{ $_[0] } } };
	my %collectors = (
		pciconf    => sub { System::InvAndConf::PCI::Inventory::PCI::backends::FreeBSD->collect },
		usbconfig  => sub { System::InvAndConf::USB::Inventory::USB::backends::FreeBSD->collect },
		camcontrol =>
			sub { System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD->collect },
	);
	foreach my $command ( sort( keys(%collectors) ) ) {
		$jailed = '1';
		$ran{$command} = [ '', 1 ];
		is_deeply( $collectors{$command}->(), [], $command . ' failing in a jail, nothing to see' );
		$ran{$command} = [ undef, -1 ];
		is( $collectors{$command}->(), undef, $command . ' not run in a jail, a failure' );
		$jailed = '0';
		$ran{$command} = [ '', 1 ];
		is( $collectors{$command}->(), undef, $command . ' failing outside a jail, a failure' );
		$ran{$command} = [ '', 0 ];
		# usbconfig not run as root lists nothing, which is not knowing
		my $nothing = ( $command eq 'usbconfig' && $EUID != 0 ) ? undef : [];
		is_deeply( $collectors{$command}->(), $nothing, $command . ' finding nothing' );
	} ## end foreach my $command ( sort( keys(%collectors) ))
	$jailed = '1';
	$ran{camcontrol} = [ '', 1 ];
	is_deeply( System::InvAndConf::Storage::Inventory::CAM::disk_controllers(), {}, 'no disk controllers in a jail' );
	is( System::InvAndConf::Sysctl::jail_hidden(0),     0, 'not hidden when it worked' );
	is( System::InvAndConf::Sysctl::jail_hidden(undef), 0, 'nor without an exit code' );
}

# PCI NUMA nodes, from the unit's %domain sysctl, and none for a device
# without a driver or a kernel without the sysctl
{
	no warnings 'redefine';
	my %dev_sysctls;
	my @trees;
	local *System::InvAndConf::Sysctl::sysctl_tree      = sub { push( @trees, $_[0] ); return \%dev_sysctls };
	local *System::InvAndConf::Util::run_command_status = sub {
		return (
			"em0\@pci0:0:31:6:\tclass=0x020000 rev=0x10 hdr=0x00 vendor=0x8086 device=0x15bc\n"
				. "ix1\@pci0:129:0:1:\tclass=0x020000 rev=0x01 hdr=0x00 vendor=0x8086 device=0x10fb\n"
				. "none0\@pci0:0:20:2:\tclass=0x118000 rev=0x10 hdr=0x00 vendor=0x8086 device=0xa379\n",
			0
		);
	};
	my $numa_nodes = sub {
		return { map { $_->{address} => $_->{numa_node} }
				@{ System::InvAndConf::PCI::Inventory::PCI::backends::FreeBSD->collect } };
	};
	%dev_sysctls = ( 'dev.em.0.%domain' => '0', 'dev.ix.1.%domain' => '1' );
	is_deeply(
		$numa_nodes->(),
		{ '0000:00:1f.6' => 0, '0000:81:00.1' => 1, '0000:00:14.2' => undef },
		'pciconf NUMA nodes from %domain'
	);
	is_deeply( \@trees, ['dev'], 'one sysctl tree for all' );
	%dev_sysctls = ();
	is_deeply(
		$numa_nodes->(),
		{ '0000:00:1f.6' => undef, '0000:81:00.1' => undef, '0000:00:14.2' => undef },
		'pciconf NUMA nodes, no %domain'
	);
}

# nvd disks, not in CAM, have their firmware from nvmecontrol
{
	no warnings 'redefine';
	my $B = 'System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD';
	is(
		$B->can('parse_nvme_firmware')
			->("Model Number:                Samsung SSD 970 EVO Plus 1TB\nFirmware Version:            2B2QEXM7\n"),
		'2B2QEXM7', 'nvmecontrol firmware'
	);
	is( $B->can('parse_nvme_firmware')->(''), undef, 'nvmecontrol firmware, none' );
	local *System::InvAndConf::Sysctl::sysctl = sub { return $_[0] eq 'dev.nvd.0.%parent' ? 'nvme1' : undef };
	my @ran;
	local *System::InvAndConf::Util::run_command_status = sub {
		push( @ran, join( ' ', @_ ) );
		return ( "Firmware Version:            2B2QEXM7\n", 0 );
	};
	is( $B->can('nvd_firmware')->(0), '2B2QEXM7', 'nvd firmware' );
	is_deeply( \@ran, ['nvmecontrol identify nvme1'], 'nvd firmware, from its controller' );
	is( $B->can('nvd_firmware')->(1), undef, 'nvd firmware, no controller' );
}

# microcode, from MSR 0x8b via cpuctl
is( $C->can('parse_cpucontrol_msr')->("MSR 0x8b: 0x000000f4 0x00000000\n"), 'f4', 'Intel revision in the high half' );
is( $C->can('parse_cpucontrol_msr')->("MSR 0x8b: 0x00000000 0x0a201210\n"), 'a201210', 'AMD revision in the low half' );
is( $C->can('parse_cpucontrol_msr')->("MSR 0x8b: 0x00000000 0x00000000\n"), undef,     'no revision' );
is( $C->can('parse_cpucontrol_msr')->("cpucontrol: /dev/cpuctl0: No such file or directory\n"),
	undef, 'cpucontrol error' );
is( $C->can('parse_cpucontrol_msr')->(undef), undef, 'no cpucontrol' );
{
	no warnings 'redefine';
	my @ran;
	local *System::InvAndConf::CPU::Inventory::CPUID::available = sub { return 1 };
	local *System::InvAndConf::Util::run_command                = sub {
		push( @ran, join( ' ', @_ ) );
		return "MSR 0x8b: 0x000000f4 0x00000000\n";
	};
	is( $C->microcode, 'f4', 'microcode via cpucontrol' );
	is_deeply( \@ran, ['cpucontrol -m 0x8b /dev/cpuctl0'], 'microcode asked of cpuctl0' );
	local *System::InvAndConf::CPU::Inventory::CPUID::available = sub { return 0 };
	is( $C->microcode, undef, 'no cpuctl, no microcode' );
}

# the MAC framework, by the mac_* modules loaded
my $kldstat = <<'EOF_KLD';
Id Refs Address                Size Name
 1   40 0xffffffff80200000  1f3e2d0 kernel (/boot/kernel/kernel)
	Contains modules:
		 Id Name
		 13 pci/em
		 20 ahci
		 21 mac_biba
 2    1 0xffffffff8213f000   5d0f88 zfs.ko (/boot/kernel/zfs.ko)
	Contains modules:
		 Id Name
		 401 zfsctrl
 3    1 0xffffffff82710000     3d58 mac_ntpd.ko (/boot/kernel/mac_ntpd.ko)
	Contains modules:
		 Id Name
		 402 mac_ntpd
 4    1 0xffffffff82714000     4348 mac_portacl.ko (/boot/kernel/mac_portacl.ko)
	Contains modules:
		 Id Name
		 403 mac_portacl
EOF_KLD
is_deeply(
	[ $H->can('mac_modules')->($kldstat) ],
	[qw(mac_biba mac_ntpd mac_portacl)],
	'mac modules, built in and loaded'
);
is_deeply(
	[
		$H->can('mac_modules')
			->("Id Refs Address                Size Name\n 1   40 0xffffffff80200000  1f3e2d0 kernel\n")
	],
	[],
	'no mac modules'
);
{
	no warnings 'redefine';
	my $kldstat_output = $kldstat;
	local *System::InvAndConf::Util::run_command = sub { return $_[0] eq 'kldstat' ? $kldstat_output : undef };
	is_deeply(
		$H->security,
		{
			mac          => 'mac',
			mac_mode     => undef,
			mac_profiles => 3,
			raw          => { mac_modules => 'mac_biba,mac_ntpd,mac_portacl' }
		},
		'security with mac modules'
	);
	$kldstat_output
		= "Id Refs Address                Size Name\n 1   40 0xffffffff80200000  1f3e2d0 kernel (/boot/kernel/kernel)\n";
	is_deeply(
		$H->security,
		{ mac => 'none', mac_mode => undef, mac_profiles => undef, raw => {} },
		'security without'
	);
	$kldstat_output = undef;
	is_deeply(
		$H->security,
		{ mac => undef, mac_mode => undef, mac_profiles => undef, raw => {} },
		'security unknown without kldstat'
	);
}

done_testing;
