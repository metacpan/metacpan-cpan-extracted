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
use System::InvAndConf::Storage::Inventory::Encryption;
use System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux;
use System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::Partitions::backends::Linux;
use System::InvAndConf::Storage::Inventory::Partitions::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux;
use System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD;
use System::InvAndConf::Storage;

# The encryption map from fixtures, and the fields the collectors get
# from it, on both OSes.

my $E     = 'System::InvAndConf::Storage::Inventory::Encryption';
my $slurp = sub {
	my ($path) = @_;
	open( my $fh, '<', $path ) or die($OS_ERROR);
	local $INPUT_RECORD_SEPARATOR;
	my $text = <$fh>;
	close($fh);
	return $text;
};
my $put_in = sub {
	my ( $root, $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
my $fields = sub {
	my ($found) = @_;
	return [ @{$found}{qw(encrypted encryption)} ];
};

# lsblk
my $lsblk_json = $slurp->('t/data/encryption-lsblk-luks-lvm.json');
my $nodes      = $E->can('lsblk_nodes')->( JSON->new->decode($lsblk_json)->{blockdevices} );
is_deeply(
	[ map { $_->{name} } @{$nodes} ],
	[qw(sda sda1 sda2 sda3 luks-0a1b2c3d vg0-root vg0-swap sdb sdb1 data sdc sdc1 sdd sdd1 sdd2 plainswap)],
	'lsblk nodes, parents first'
);
is_deeply(
	[ @{ $nodes->[3] }{qw(type fstype fsver pkname)} ],
	[ 'part', 'crypto_LUKS', '2', 'sda' ],
	'lsblk node fields'
);

# the dm tree in sysfs
my $dm_root = tempdir( CLEANUP => 1 );
my $dm      = sub {
	my ( $name, $alias, $uuid, @slaves ) = @_;
	$put_in->( $dm_root, "/sys/block/$name/dm/name",   $alias . "\n" );
	$put_in->( $dm_root, "/sys/block/$name/dm/uuid",   $uuid . "\n" );
	$put_in->( $dm_root, "/sys/block/$name/slaves/$_", '' ) foreach (@slaves);
};
$dm->( 'dm-0', 'luks-0a1b2c3d', 'CRYPT-LUKS2-0a1b2c3d0a1b2c3d-luks-0a1b2c3d', 'sda3' );
$dm->( 'dm-1', 'vg0-root',      'LVM-AbCdEfGhIjKlMnOpQrStUvWxYz0123456789',   'dm-0' );
$dm->( 'dm-2', 'vg0-swap',      'LVM-AbCdEfGhIjKlMnOpQrStUvWxYz9876543210',   'dm-0' );
$dm->( 'dm-3', 'data',          'CRYPT-LUKS1-1234567812345678-data',          'sdb1' );
$dm->( 'dm-4', 'plainswap',     'CRYPT-PLAIN-plainswap',                      'sdd2' );
my $dm_devices;
{
	local $System::InvAndConf::Util::ROOT = $dm_root;
	$dm_devices = $E->can('dm_devices')->();
}
is_deeply(
	$dm_devices->[0],
	{
		name   => 'dm-0',
		alias  => 'luks-0a1b2c3d',
		uuid   => 'CRYPT-LUKS2-0a1b2c3d0a1b2c3d-luks-0a1b2c3d',
		slaves => ['sda3']
	},
	'dm device'
);
is( scalar( @{$dm_devices} ), 5, 'dm devices' );

# the Linux map, from both, from lsblk alone, and from sysfs alone
my $map = $E->can('linux_map')->( $nodes, $dm_devices );
is_deeply( $map->{containers}, { sda3 => 'luks2', sdb1 => 'luks1', sdc1 => 'luks2', sdd2 => 'dm-crypt' },
	'containers' );
is_deeply(
	$map->{stacks},
	{
		'dm-0'          => 'luks2',
		'luks-0a1b2c3d' => 'luks2',
		'dm-1'          => 'luks2',
		'vg0-root'      => 'luks2',
		'dm-2'          => 'luks2',
		'vg0-swap'      => 'luks2',
		'dm-3'          => 'luks1',
		'data'          => 'luks1',
		'dm-4'          => 'dm-crypt',
		'plainswap'     => 'dm-crypt',
	},
	'stacks, LVM on LUKS included'
);
my $lsblk_only = $E->can('linux_map')->( $nodes, [] );
is_deeply( $lsblk_only->{containers}, $map->{containers}, 'containers from lsblk alone' );
is_deeply(
	$lsblk_only->{stacks},
	{
		'luks-0a1b2c3d' => 'luks2',
		'vg0-root'      => 'luks2',
		'vg0-swap'      => 'luks2',
		data            => 'luks1',
		plainswap       => 'dm-crypt'
	},
	'stacks from lsblk alone'
);
my $sysfs_only = $E->can('linux_map')->( [], $dm_devices );
is_deeply(
	$sysfs_only->{containers},
	{ sda3 => 'luks2', sdb1 => 'luks1', sdd2 => 'dm-crypt' },
	'sysfs alone misses the closed container'
);
is( $sysfs_only->{stacks}{'vg0-root'}, 'luks2', 'sysfs alone still follows LVM' );
my $no_version = $E->can('linux_map')->(
	[
		{ name => 'sdc',  type => 'disk' },
		{ name => 'sdc1', type => 'part', fstype => 'crypto_LUKS', pkname => 'sdc' }
	],
	[]
);
is( $no_version->{containers}{sdc1}, 'luks', 'luks without a version from an old lsblk' );

# lookups on Linux
{
	local $System::InvAndConf::Storage::Inventory::Encryption::MAP = $map;
	is_deeply( $fields->( $E->can('device_fields')->('sda3') ),      [ 1, 'luks2' ],    'LUKS2 partition' );
	is_deeply( $fields->( $E->can('device_fields')->('/dev/sdb1') ), [ 1, 'luks1' ],    'LUKS1 partition by path' );
	is_deeply( $fields->( $E->can('device_fields')->('sdc1') ),      [ 1, 'luks2' ],    'closed container' );
	is_deeply( $fields->( $E->can('device_fields')->('sdd2') ),      [ 1, 'dm-crypt' ], 'plain dm-crypt' );
	is_deeply( $fields->( $E->can('device_fields')->('sda') ),  [ 0, undef ], 'disk holding a container is not one' );
	is_deeply( $fields->( $E->can('device_fields')->('sda2') ), [ 0, undef ], 'plain partition' );
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( '/dev/mapper/vg0-root', 'ext4' ) ),
		[ 1, 'luks2' ],
		'LVM on LUKS'
	);
	is_deeply( $fields->( $E->can('filesystem_fields')->( '/dev/dm-1', 'ext4' ) ), [ 1, 'luks2' ], 'by dm name' );
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( '/dev/mapper/data', 'xfs' ) ),
		[ 1, 'luks1' ],
		'LUKS directly under a filesystem'
	);
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( '/dev/sda2', 'ext4' ) ),
		[ 0, undef ],
		'unencrypted filesystem'
	);
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( 'nas:/export', 'nfs' ) ),
		[ undef, undef ],
		'remote filesystem'
	);
	is_deeply( $fields->( $E->can('filesystem_fields')->( 'tmpfs', 'tmpfs' ) ), [ undef, undef ], 'pseudo filesystem' );
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( '/dev/zd0', 'ext4' ) ),
		[ undef, undef ],
		'zvol on Linux can not be placed'
	);
	is_deeply( $fields->( $E->can('filesystem_fields')->( undef, 'ext4' ) ), [ undef, undef ], 'no source' );

	# ZFS on top, a pool on LUKS and a dataset with its own encryption
	$E->can('add_zfs')->( $map, "tank\toff\ntank/home\taes-256-gcm\ntank/vol\t-\nscratch\toff\n", <<'EOF_ZPOOL' );
  pool: scratch
 state: ONLINE
config:

	NAME        STATE     READ WRITE CKSUM
	scratch     ONLINE       0     0     0
	  sdd1      ONLINE       0     0     0

errors: No known data errors

  pool: tank
 state: ONLINE
config:

	NAME        STATE     READ WRITE CKSUM
	tank        ONLINE       0     0     0
	  data      ONLINE       0     0     0

errors: No known data errors
EOF_ZPOOL
	is_deeply( $map->{datasets}, { 'tank/home' => 'zfs' },   'datasets with encryption on' );
	is_deeply( $map->{pools},    { tank        => 'luks1' }, 'pool on an encrypted member' );
	is_deeply( $fields->( $E->can('filesystem_fields')->( 'tank/home', 'zfs' ) ), [ 1, 'zfs' ], 'dataset encryption' );
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( 'tank/other', 'zfs' ) ),
		[ 1, 'luks1' ],
		'dataset on an encrypted pool'
	);
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( 'scratch/x', 'zfs' ) ),
		[ 0, undef ],
		'dataset on a plain pool'
	);
	{
		local $map->{datasets_known} = 0;
		is_deeply(
			$fields->( $E->can('filesystem_fields')->( 'scratch/x', 'zfs' ) ),
			[ undef, undef ],
			'zfs get failed, so a dataset not listed is not known'
		);
		is_deeply(
			$fields->( $E->can('filesystem_fields')->( 'tank/other', 'zfs' ) ),
			[ 1, 'luks1' ],
			'though its pool still tells'
		);
	}

	# swap on Linux
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	is( $E->swap_encryption( os => 'linux' ), undef, 'no /proc/swaps' );
	my $header = "Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n";
	$put_in->( $root, '/proc/swaps', $header );
	is_deeply( $E->swap_encryption( os => 'linux' ), { present => 0, encrypted => undef }, 'no swap' );
	$put_in->( $root, '/proc/swaps', $header . "/dev/mapper/vg0-swap                    partition\t8388604\t0\t-2\n" );
	is( $E->swap_encryption( os => 'linux' )->{encrypted}, 1, 'swap on LVM on LUKS' );
	$put_in->( $root, '/proc/swaps', $header . "/dev/dm-4                               partition\t8388604\t0\t-2\n" );
	is( $E->swap_encryption( os => 'linux' )->{encrypted}, 1, 'swap on plain dm-crypt' );
	$put_in->(
		$root, '/proc/swaps',
		$header . "/dev/mapper/vg0-swap partition\t8388604\t0\t-2\n/dev/sda2 partition\t1000444\t1024\t-3\n"
	);
	is( $E->swap_encryption( os => 'linux' )->{encrypted}, 0, 'one swap not encrypted' );
	$put_in->( $root, '/proc/swaps', $header . "/swapfile                               file\t2097148\t0\t-2\n" );
	is_deeply( $E->swap_encryption( os => 'linux' ), { present => 1, encrypted => undef }, 'swap file without mounts' );
	$put_in->(
		$root, '/proc/self/mounts', "/dev/mapper/vg0-root / ext4 rw,relatime 0 0\n/dev/sda2 /boot ext4 rw 0 0\n"
	);
	is( $E->swap_encryption( os => 'linux' )->{encrypted}, 1, 'swap file on an encrypted filesystem' );
	$put_in->( $root, '/proc/swaps', $header . "/boot/swapfile                          file\t2097148\t0\t-2\n" );
	is( $E->swap_encryption( os => 'linux' )->{encrypted}, 0, 'swap file on a plain filesystem, longest mount wins' );

	# as the storage part
	$put_in->( $root, '/proc/swaps', $header . "/dev/mapper/vg0-swap partition\t8388604\t0\t-2\n" );
	is_deeply(
		System::InvAndConf::Storage->collect( os => 'linux', want => ['storage.swap'] )->{swap},
		{ present => 1, encrypted => 1 },
		'storage.swap'
	);
}
is_deeply(
	$E->can('parse_proc_swaps')->(
		"Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n/dev/sda3 partition 1000444 0 -2\n/swapfile file 2097148 0 -3\n"
	),
	[ { device => '/dev/sda3', type => 'partition' }, { device => '/swapfile', type => 'file' } ],
	'/proc/swaps'
);

# the collectors on Linux
{
	local $System::InvAndConf::Storage::Inventory::Encryption::MAP = $map;
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub { return undef };
	foreach my $disk (qw(sda sdc)) {
		$put_in->( $root, "/sys/block/$disk/size", "1000215216\n" );
		make_path("$root/sys/block/$disk/device");
	}
	$put_in->( $root, '/sys/block/sda/sda1/partition', "1\n" );
	$put_in->( $root, '/sys/block/sda/sda3/partition', "3\n" );
	$put_in->( $root, '/sys/block/sdc/sdc1/partition', "1\n" );
	is_deeply(
		[
			map { $_->{name} . ' ' . ( $_->{encrypted} // 'undef' ) }
				@{ System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux->collect }
		],
		[ 'sda 0', 'sdc 0' ],
		'Linux disks not containers'
	);
	is_deeply(
		[
			map { join( ' ', $_->{name}, $_->{encrypted}, $_->{encryption} // 'undef' ) }
				@{ System::InvAndConf::Storage::Inventory::Partitions::backends::Linux->collect }
		],
		[ 'sda1 0 undef', 'sda3 1 luks2', 'sdc1 1 luks2' ],
		'Linux partitions'
	);
	$put_in->(
		$root, '/proc/self/mounts',
		"/dev/mapper/vg0-root / ext4 rw,relatime 0 0\n/dev/sda2 /boot ext4 rw 0 0\nnas:/export /nas nfs4 rw 0 0\nproc /proc proc rw 0 0\n"
	);
	is_deeply(
		[
			map { join( ' ', $_->{mountpoint}, $_->{encrypted} // 'undef', $_->{encryption} // 'undef' ) }
				@{ System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux->collect }
		],
		[ '/ 1 luks2', '/boot 0 undef', '/nas undef undef' ],
		'Linux filesystems'
	);

	# a map that could not be built
	local $System::InvAndConf::Storage::Inventory::Encryption::MAP
		= { known => 0, containers => {}, stacks => {}, datasets => {}, pools => {} };
	is_deeply(
		$fields->( System::InvAndConf::Storage::Inventory::Partitions::backends::Linux->collect->[1] ),
		[ undef, undef ],
		'unknown map, null fields'
	);
	is_deeply(
		$fields->( System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux->collect->[1] ),
		[ undef, undef ],
		'unknown map, null filesystem fields'
	);
}

# building the Linux map
{
	no warnings 'redefine';
	$E->can('reset')->();
	my @ran;
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return $lsblk_json if $_[0] eq 'lsblk' && join( ' ', @_ ) =~ /FSVER/;
		return undef;
	};
	local $System::InvAndConf::Util::ROOT = $dm_root;
	my $built = $E->can('build')->( os => 'linux' );
	is( $built->{known},              1,       'built from lsblk and sysfs' );
	is( $built->{containers}{sdc1},   'luks2', 'built map has lsblk containers' );
	is( $built->{stacks}{'vg0-root'}, 'luks2', 'built map has the dm stacks' );
	is_deeply( $built->{datasets}, {}, 'zfs not asked without its module' );
	is( $E->can('device_map')->(), $built, 'kept for the process' );
	ok( !grep( { /\Azfs|\Azpool/ } @ran ), 'zfs not run' );
	$put_in->( $dm_root, '/sys/module/zfs/version', "2.2.0\n" );
	$E->can('reset')->();
	$E->can('build')->( os => 'linux' );
	ok( grep( { $_ eq 'zfs get -H -o name,value encryption' } @ran ), 'zfs asked with the module loaded' );
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	$E->can('reset')->();
	is( $E->can('build')->( os => 'linux' )->{known}, 0, 'nothing to read, unknown' );
	$E->can('reset')->();
}

# FreeBSD
my $geli_text = <<'EOF_GELI';
      Name  Status  Components
ada0p3.eli  ACTIVE  ada0p3
ada0p2.eli  ACTIVE  ada0p2
   da0.eli  ACTIVE  da0
mirror/gm0.eli  ACTIVE  mirror/gm0
EOF_GELI
my $geli = $E->can('parse_geli_status')->($geli_text);
is_deeply(
	$geli,
	[
		{ provider => 'ada0p3.eli',     component => 'ada0p3' },
		{ provider => 'ada0p2.eli',     component => 'ada0p2' },
		{ provider => 'da0.eli',        component => 'da0' },
		{ provider => 'mirror/gm0.eli', component => 'mirror/gm0' },
	],
	'geli status'
);
is_deeply( $E->can('parse_geli_status')->(undef), [], 'geli status of nothing' );
my $freebsd_map = $E->can('freebsd_map')->($geli);
is_deeply(
	$freebsd_map->{containers},
	{ ada0p3 => 'geli', ada0p2 => 'geli', da0 => 'geli', 'mirror/gm0' => 'geli' },
	'GELI containers'
);
is_deeply( $freebsd_map->{stacks}{'ada0p3.eli'}, 'geli', 'GELI stack' );
is_deeply(
	$E->can('parse_zfs_encryption')->("zroot\toff\nzroot/home\taes-256-gcm\nzroot/vol\t-\n"),
	{ 'zroot/home' => 'zfs' },
	'zfs get encryption'
);
is_deeply( $E->can('parse_zfs_encryption')->(undef), {}, 'zfs get of nothing' );
$E->can('add_zfs')->( $freebsd_map, "zroot\toff\nzroot/home\taes-256-gcm\nzdata\toff\n", <<'EOF_ZPOOL' );
  pool: zdata
 state: ONLINE
config:

	NAME        STATE     READ WRITE CKSUM
	zdata       ONLINE       0     0     0
	  ada1p1    ONLINE       0     0     0

errors: No known data errors

  pool: zroot
 state: ONLINE
config:

	NAME            STATE     READ WRITE CKSUM
	zroot           ONLINE       0     0     0
	  ada0p3.eli    ONLINE       0     0     0

errors: No known data errors
EOF_ZPOOL
is_deeply( $freebsd_map->{pools}, { zroot => 'geli' }, 'pool on GELI' );
{
	local $System::InvAndConf::Storage::Inventory::Encryption::MAP = $freebsd_map;
	is_deeply( $fields->( $E->can('device_fields')->('ada0p3') ), [ 1, 'geli' ], 'GELI partition' );
	is_deeply( $fields->( $E->can('device_fields')->('da0') ),    [ 1, 'geli' ], 'GELI whole disk' );
	is_deeply(
		$fields->( $E->can('device_fields')->('ada0') ),
		[ 0, undef ],
		'disk holding GELI partitions is not one'
	);
	is_deeply( $fields->( $E->can('device_fields')->('ada1p1') ), [ 0, undef ], 'plain partition' );
	is_deeply( $fields->( $E->can('filesystem_fields')->( '/dev/ada0p2.eli', 'ufs' ) ), [ 1, 'geli' ], 'UFS on GELI' );
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( 'zroot/ROOT/default', 'zfs' ) ),
		[ 1, 'geli' ],
		'ZFS on GELI'
	);
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( 'zroot/home', 'zfs' ) ),
		[ 1, 'zfs' ],
		'dataset encryption wins'
	);
	is_deeply( $fields->( $E->can('filesystem_fields')->( 'zdata/x', 'zfs' ) ), [ 0, undef ], 'plain pool' );
	is_deeply(
		$fields->( $E->can('filesystem_fields')->( '/dev/zvol/zroot/vol', 'ufs' ) ),
		[ 1, 'geli' ],
		'UFS on a zvol'
	);
	is_deeply( $fields->( $E->can('filesystem_fields')->( '/dev/ada1p1', 'ufs' ) ), [ 0,     undef ], 'plain UFS' );
	is_deeply( $fields->( $E->can('filesystem_fields')->( 'nas:/export', 'nfs' ) ), [ undef, undef ], 'NFS' );

	no warnings 'redefine';
	my %commands;
	local *System::InvAndConf::Util::run_command = sub { return $commands{ $_[0] } };
	local *System::InvAndConf::Sysctl::sysctl    = sub { return undef };
	is( $E->swap_encryption( os => 'freebsd' ), undef, 'swapctl failing' );
	my $header = "Device:       1024-blocks     Used:\n";
	$commands{swapctl} = $header;
	is_deeply( $E->swap_encryption( os => 'freebsd' ), { present => 0, encrypted => undef }, 'no swap' );
	$commands{swapctl} = $header . "/dev/ada0p2.eli    4194304         0\n";
	is( $E->swap_encryption( os => 'freebsd' )->{encrypted}, 1, 'swap on GELI' );
	$commands{swapctl} = $header . "/dev/ada0p2.eli    4194304         0\n/dev/ada1p2    4194304         0\n";
	is( $E->swap_encryption( os => 'freebsd' )->{encrypted}, 0, 'one swap not encrypted' );
	$commands{swapctl} = $header . "/dev/zvol/zroot/swap    4194304         0\n";
	is( $E->swap_encryption( os => 'freebsd' )->{encrypted}, 1, 'swap on a zvol on GELI' );
	is_deeply(
		$E->can('parse_swapctl')->( $commands{swapctl} ),
		[ { device => '/dev/zvol/zroot/swap', type => 'partition' } ],
		'swapctl -l'
	);

	# the collectors
	$commands{geom} = <<'EOF_GEOM';
Geom name: ada0
Providers:
1. Name: ada0
   Mediasize: 500107862016 (466G)
   Sectorsize: 512
   descr: Samsung SSD 860 EVO 500GB
   rotationrate: 0

Geom name: da0
Providers:
1. Name: da0
   Mediasize: 4000787030016 (3.6T)
   Sectorsize: 512
   descr: WDC WD40EFRX-68N32N0
   rotationrate: 5400
EOF_GEOM
	local *System::InvAndConf::Storage::Inventory::CAM::devlist          = sub { return undef };
	local *System::InvAndConf::Storage::Inventory::CAM::disk_controllers = sub { return {} };
	local *System::InvAndConf::Storage::Inventory::CAM::disk_firmware    = sub { return {} };
	is_deeply(
		[
			map { join( ' ', $_->{name}, $_->{encrypted}, $_->{encryption} // 'undef' ) }
				@{ System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD->collect }
		],
		[ 'ada0 0 undef', 'da0 1 geli' ],
		'FreeBSD disks'
	);
	$commands{gpart} = <<'EOF_GPART';
Geom name: ada0
scheme: GPT
Providers:
1. Name: ada0p1
   Mediasize: 524288 (512K)
   type: efi
   index: 1
2. Name: ada0p3
   Mediasize: 499584409600 (465G)
   type: freebsd-zfs
   index: 3
Consumers:
1. Name: ada0
   Mediasize: 500107862016 (466G)
EOF_GPART
	is_deeply(
		[
			map { join( ' ', $_->{name}, $_->{encrypted}, $_->{encryption} // 'undef' ) }
				@{ System::InvAndConf::Storage::Inventory::Partitions::backends::FreeBSD->collect }
		],
		[ 'ada0p1 0 undef', 'ada0p3 1 geli' ],
		'FreeBSD partitions'
	);
	my @mounted = (
		[ 'zroot/ROOT/default', '/',     'zfs' ],
		[ '/dev/ada0p2.eli',    '/var',  'ufs' ],
		[ '/dev/ada1p1',        '/data', 'ufs' ],
		[ 'nas:/export',        '/nas',  'nfs' ],
		[ 'devfs',              '/dev',  'devfs' ],
	);
	$commands{mount} = JSON->new->encode(
		{
			mount => {
				fstab => [
					map { { device => $_->[0], mntpoint => $_->[1], fstype => $_->[2], opts => 'rw' } } @mounted
				]
			}
		}
	);
	is_deeply(
		[
			map { join( ' ', $_->{mountpoint}, $_->{encrypted} // 'undef', $_->{encryption} // 'undef' ) }
				@{ System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD->collect }
		],
		[ '/ 1 geli', '/var 1 geli', '/data 0 undef', '/nas undef undef' ],
		'FreeBSD filesystems'
	);
	$commands{swapctl} = $header . "/dev/ada0p2.eli    4194304         0\n";
	is_deeply(
		System::InvAndConf::Storage->collect( os => 'freebsd', want => ['storage.swap'] )->{swap},
		{ present => 1, encrypted => 1 },
		'storage.swap'
	);
}

# building the FreeBSD map
{
	no warnings 'redefine';
	my %sysctls;
	my %commands;
	local *System::InvAndConf::Sysctl::sysctl    = sub { return $sysctls{ $_[0] } };
	local *System::InvAndConf::Util::run_command = sub { return $commands{ $_[0] } };
	$E->can('reset')->();
	my $built = $E->can('build')->( os => 'freebsd' );
	is_deeply( [ $built->{known}, $built->{containers} ], [ 1, {} ], 'no GELI module, nothing encrypted and known' );
	$sysctls{'kern.geom.eli.version'} = '7';
	$E->can('reset')->();
	is( $E->can('build')->( os => 'freebsd' )->{known}, 0, 'GELI loaded but geli status failing, unknown' );
	$commands{geli}                 = $geli_text;
	$sysctls{'vfs.zfs.version.spa'} = '5000';
	$commands{zfs}                  = "zroot\toff\nzroot/home\taes-256-gcm\n";
	$commands{zpool}
		= "  pool: zroot\n state: ONLINE\nconfig:\n\n\tNAME          STATE\n\tzroot         ONLINE\n\t  ada0p3.eli  ONLINE\n";
	$E->can('reset')->();
	$built = $E->can('build')->( os => 'freebsd' );
	is_deeply(
		[ $built->{known}, $built->{containers}{ada0p3}, $built->{datasets}{'zroot/home'}, $built->{pools}{zroot} ],
		[ 1,               'geli',                       'zfs',                            'geli' ],
		'built from geli status, zfs get, and zpool status'
	);
	$E->can('reset')->();
}

done_testing;
