#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path               qw(make_path);
use File::Temp               qw(tempdir);
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Virtualization::Inventory::VirtualMachines;
use System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::Linux;
use System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::FreeBSD;

my $V = 'System::InvAndConf::Virtualization::Inventory::VirtualMachines';
my $L = 'System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::Linux';
my $F = 'System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::FreeBSD';

my $root = tempdir( CLEANUP => 1 );
my $put  = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
local $System::InvAndConf::Util::ROOT = $root;

# incus and lxd, VMs only, containers being OSLVMs
my $incus = $L->can('parse_incus_vms')->(
	'incus',
	[
		{ name => 'web', type => 'container', status => 'Running' },
		{
			name            => 'win',
			type            => 'virtual-machine',
			status          => 'Stopped',
			expanded_config => {
				'boot.autostart'       => 'true',
				'limits.cpu'           => '0-3',
				'limits.memory'        => '4GiB',
				'volatile.uuid'        => '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5d',
				'volatile.eth0.hwaddr' => '00:16:3E:00:00:01',
			},
			expanded_devices => {
				gpu0 => { type => 'gpu',  pci     => '0000:41:00.0' },
				nvme => { type => 'pci',  address => '3d:00.0' },
				root => { type => 'disk', path    => '/', pool => 'default', size => '20GiB' },
				data => {
					type     => 'disk',
					pool     => 'fast',
					source   => 'win-data',
					readonly => 'true',
					'io.bus' => 'nvme'
				},
				seed => { type => 'disk', source  => 'cloud-init:config' },
				vgpu => { type => 'gpu',  gputype => 'mdev' },
			},
		},
		{ name => 'old', status => 'Stopped',        config => {} },
		{ name => 'odd', type   => 'something-else', status => 'Running' },
	]
);
is_deeply(
	[ map { [ @{$_}{qw(name kind vcpus memory uuid mac_addresses running)} ] } @{$incus} ],
	[ [ 'win', 'incus', 4, 4 * 1024**3, '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5d', '00:16:3e:00:00:01', 0 ] ],
	'only incus VMs, containers and other types left out'
);
is( $incus->[0]{pci_devices}, '0000:3d:00.0,0000:41:00.0', 'incus pci and gpu devices passed through' );
is( $incus->[0]{autostart},   1,                           'incus boot.autostart' );
is( $incus->[0]{disks},       'fast/win-data,default/win', 'incus disks, config drive left out' );
is_deeply(
	$incus->[0]{raw}{disks},
	[
		{
			source    => 'fast/win-data',
			target    => 'data',
			bus       => 'nvme',
			format    => undef,
			size      => undef,
			allocated => undef,
			readonly  => 1
		},
		{
			source    => 'default/win',
			target    => 'root',
			bus       => undef,
			format    => undef,
			size      => 20 * 1024**3,
			allocated => undef,
			readonly  => 0
		},
	],
	'incus disk rows, the root disk as POOL/INSTANCE'
);

# libvirt
my $domain = $L->can('parse_virsh_dumpxml')->(<<'EOF_XML');
<domain type='kvm' id='3'>
  <name>db1</name>
  <uuid>6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5e</uuid>
  <metadata>
    <libosinfo:libosinfo xmlns:libosinfo="http://libosinfo.org/xmlns/libvirt/domain/1.0">
      <libosinfo:os id="http://debian.org/debian/12"/>
    </libosinfo:libosinfo>
  </metadata>
  <memory unit='KiB'>2097152</memory>
  <vcpu placement='static'>2</vcpu>
  <devices>
    <disk type='file' device='disk'>
      <driver name='qemu' type='qcow2'/>
      <source file='/var/lib/libvirt/images/db1.qcow2'/>
      <target dev='vda' bus='virtio'/>
    </disk>
    <disk type='file' device='cdrom'>
      <source file='/var/lib/libvirt/images/debian.iso'/>
    </disk>
    <disk type='block' device='disk'>
      <driver name='qemu' type='raw'/>
      <source dev='/dev/zvol/tank/db1-data'/>
      <target dev='sda' bus='sata'/>
      <readonly/>
    </disk>
    <disk type='volume' device='disk'>
      <source pool='default' volume='db1-logs.qcow2'/>
      <target dev='vdb' bus='virtio'/>
    </disk>
    <interface type='bridge'>
      <mac address='52:54:00:AA:BB:CC'/>
    </interface>
    <hostdev mode='subsystem' type='pci' managed='yes'>
      <source>
        <address domain='0x0000' bus='0x41' slot='0x00' function='0x1'/>
      </source>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x07' function='0x0'/>
    </hostdev>
    <hostdev mode='subsystem' type='usb' managed='yes'>
      <source>
        <vendor id='0x0781'/>
        <address bus='1' device='4'/>
      </source>
    </hostdev>
    <interface type='hostdev' managed='yes'>
      <mac address='52:54:00:AA:BB:CD'/>
      <source>
        <address type='pci' domain='0x0000' bus='0x3b' slot='0x02' function='0x3'/>
      </source>
    </interface>
  </devices>
</domain>
EOF_XML
is_deeply(
	$domain,
	{
		hypervisor    => 'kvm',
		uuid          => '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5e',
		vcpus         => 2,
		memory        => 2 * 1024**3,
		os            => 'http://debian.org/debian/12',
		mac_addresses => [ '52:54:00:aa:bb:cc', '52:54:00:aa:bb:cd' ],
		disks         => [
			{
				source   => '/var/lib/libvirt/images/db1.qcow2',
				target   => 'vda',
				bus      => 'virtio',
				format   => 'qcow2',
				readonly => 0
			},
			{ source => '/dev/zvol/tank/db1-data', target => 'sda', bus => 'sata', format => 'raw', readonly => 1 },
			{
				source   => 'default/db1-logs.qcow2',
				target   => 'vdb',
				bus      => 'virtio',
				format   => undef,
				readonly => 0
			},
		],
		pci_devices => [ '0000:3b:02.3', '0000:41:00.1' ],
	},
	'virsh dumpxml, CD-ROM and USB hostdev left out, host side PCI addresses kept'
);

# bhyve
my $conf = $F->can('parse_vm_bhyve_conf')->(<<'EOF_CONF');
# vm-bhyve
loader="uefi"
guest="linux"
cpu=2
memory=2G
network0_type="virtio-net"
network0_switch="public"
network0_mac="58:9C:FC:00:11:22"
disk0_type="virtio-blk"
disk0_name="disk0.img"
disk1_type="virtio-blk"
disk1_dev="zvol"
disk1_name="disk1"
uuid="6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5f"
passthru0="2/0/0"
passthru1="65/0/1"
EOF_CONF
my $bhyve = $F->can('vm_bhyve_item')->( 'web', '/vm/web', $conf, 'tank/vm/web' );
is( $bhyve->{disks}, '/vm/web/disk0.img,/dev/zvol/tank/vm/web/disk1', 'vm-bhyve disks, files and zvols as paths' );
is_deeply(
	[ map { [ @{$_}{qw(target bus format readonly)} ] } @{ $bhyve->{raw}{disks} } ],
	[ [ 'disk0', 'virtio-blk', 'file', 0 ], [ 'disk1', 'virtio-blk', 'zvol', 0 ] ],
	'vm-bhyve disk rows, bus from diskN_type, format from diskN_dev'
);
is( $F->can('vm_bhyve_item')->( 'web', '/vm/web', $conf )->{raw}{disks}[1]{source},
	'disk1', 'zvol left as named without the dataset' );
is_deeply(
	[ @{$bhyve}{qw(name kind vcpus memory mac_addresses uuid managed_by)} ],
	[ 'web', 'bhyve', 2, 2 * 1024**3, '58:9c:fc:00:11:22', '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5f', 'vm-bhyve' ],
	'vm-bhyve VM'
);
is( $bhyve->{raw}{guest},  'linux',                     'vm-bhyve guest type' );
is( $bhyve->{pci_devices}, '0000:02:00.0,0000:41:00.1', 'vm-bhyve passthru, decimal bus/slot/function' );

# A running VM vm-bhyve does not know about, as sysrc is not found here.
$put->( '/dev/vmm/other', '' );
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is_deeply(
		$F->collect,
		[ { name => 'other', kind => 'bhyve', hypervisor => 'bhyve', running => 1, autostart => undef } ],
		'running bhyve VM from /dev/vmm'
	);
}

# vm-bhyve VMs, autostart from vm_list, sizes from the file and ZFS
$put->( '/vm/web/web.conf',  qq{cpu=1\nmemory=512M\ndisk0_name="disk0.img"\ndisk1_dev="zvol"\ndisk1_name="disk1"\n} );
$put->( '/vm/web/disk0.img', 'x' x 1000 );
$put->( '/vm/db/db.conf',    qq{cpu=1\nmemory=512M\n} );
{
	no warnings 'redefine';
	my %answers = (
		'sysrc -n vm_dir'                                     => "zfs:tank/vm\n",
		'sysrc -n vm_list'                                    => "web other\n",
		'zfs get -H -o value mountpoint tank/vm'              => "/vm\n",
		'zfs get -Hp -o value volsize,used tank/vm/web/disk1' => "21474836480\n1073741824\n",
	);
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%answers );
	my $vms = $F->collect;
	is_deeply(
		[ map { [ @{$_}{qw(name autostart running)} ] } @{$vms} ],
		[ [ 'db', 0, 0 ], [ 'other', undef, 1 ], [ 'web', 1, 0 ] ],
		'vm-bhyve autostart, from vm_list'
	);
	is_deeply(
		[ map { [ @{$_}{qw(source size)} ] } @{ $vms->[2]{raw}{disks} } ],
		[ [ '/vm/web/disk0.img', 1000 ], [ '/dev/zvol/tank/vm/web/disk1', 21474836480 ] ],
		'vm-bhyve disk sizes'
	);
	is( $vms->[2]{raw}{disks}[1]{allocated}, 1073741824, 'zvol allocated, its used' );
	my @web_disks = map { { vm => 'web', kind => 'bhyve', %{$_} } } @{ $vms->[2]{raw}{disks} };
	is_deeply( $V->collect_disks( collected => { virtualization => { virtual_machines => $vms } } ),
		\@web_disks, 'collect_disks, the disks of each VM from what was collected' );
	ok( !exists( $vms->[2]{raw}{disks} ), 'and taken out of the VMs of the report' );
}

# libvirt, with autostart and the disk sizes from domblkinfo
{
	require IO::Socket::UNIX;
	make_path( $root . '/run/libvirt' );
	my $socket = IO::Socket::UNIX->new( Local => $root . '/run/libvirt/libvirt-sock', Listen => 1 )
		or die($OS_ERROR);
	my $xml = <<'EOF_XML';
<domain type='kvm'>
  <uuid>6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a60</uuid>
  <devices>
    <disk type='file' device='disk'>
      <driver name='qemu' type='qcow2'/>
      <source file='/var/lib/libvirt/images/app1.qcow2'/>
      <target dev='vda' bus='virtio'/>
    </disk>
    <disk type='file' device='disk'>
      <source file='/var/lib/libvirt/images/gone.img'/>
      <target dev='vdb' bus='virtio'/>
    </disk>
  </devices>
</domain>
EOF_XML
	my $virsh   = 'virsh -r -c qemu:///system';
	my %answers = (
		$virsh . ' list --all --name'             => "app1\napp2\n\n",
		$virsh . ' list --name'                   => "app1\n",
		$virsh . ' list --all --autostart --name' => "app2\n",
		$virsh . ' dumpxml app1'                  => $xml,
		$virsh . ' dumpxml app2'                  => '<domain type="kvm"></domain>',
		$virsh
			. ' domblkinfo app1 vda' =>
			"Capacity:       21474836480\nAllocation:     3221225472\nPhysical:       3221487616\n",
	);
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return '/usr/bin/' . $_[0] };
	local *System::InvAndConf::Util::run_command  = sub { return $answers{ join( ' ', @_ ) } };
	my $vms = $L->libvirt;
	is_deeply(
		[ map { [ @{$_}{qw(name running autostart)} ] } @{$vms} ],
		[ [ 'app1', 1, 0 ], [ 'app2', 0, 1 ] ],
		'libvirt running and autostart'
	);
	is_deeply(
		[ map { [ @{$_}{qw(target size allocated)} ] } @{ $vms->[0]{raw}{disks} } ],
		[ [ 'vda', 21474836480, 3221225472 ], [ 'vdb', undef, undef ] ],
		'libvirt disk sizes, undef where domblkinfo fails'
	);
	delete( $answers{ $virsh . ' list --all --autostart --name' } );
	is( $L->libvirt->[0]{autostart}, undef, 'autostart unknown without virsh list --autostart' );
	close($socket);
}

# sizes and counts
is( $V->can('cpu_count')->('4'),     4,     'cpu count' );
is( $V->can('cpu_count')->('0,2-3'), 3,     'cpu list' );
is( $V->can('cpu_count')->('max'),   undef, 'not a count' );

# nothing installed means nothing found, not a failure
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is_deeply( $L->collect, [], 'no VM tools' );
}

done_testing;
