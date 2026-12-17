#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use System::InvAndConf::Storage::Inventory::Volumes;
use System::InvAndConf::Storage::Inventory::Volumes::backends::Linux;
use System::InvAndConf::Storage::Inventory::Volumes::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::StoragePools::backends::Linux;
use System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::GEOM;

my $V = 'System::InvAndConf::Storage::Inventory::Volumes';
my $L = 'System::InvAndConf::Storage::Inventory::Volumes::backends::Linux';
my $B = 'System::InvAndConf::Storage::Inventory::Volumes::backends::FreeBSD';

# LVM, a plain volume, a thin pool, a thin volume in it, and a snapshot
my $lvs = <<'EOF_LVS';
  vg0|root|/dev/vg0/root|53687091200|linear|-wi-ao----|||AbCd-0001
  vg0|pool0||107374182400|thin-pool|twi-aotz--|||AbCd-0002
  vg0|vm1|/dev/vg0/vm1|21474836480|thin|Vwi-a-tz--||pool0|AbCd-0003
  vg0|root-snap|/dev/vg0/root-snap|5368709120|linear|swi-a-s---|root||AbCd-0004
  data|srv|/dev/data/srv|1099511627776|raid1|rwi-aor---|||AbCd-0005
EOF_LVS
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(pool name device type thin origin uuid)} )
		} @{ $L->can('parse_lvs')->($lvs) }
	],
	[
		'lvm/vg0 root /dev/vg0/root linear 0 - AbCd-0001',
		'lvm/vg0 pool0 - thin-pool 0 - AbCd-0002',
		'lvm/vg0 vm1 /dev/vg0/vm1 thin 1 pool0 AbCd-0003',
		'lvm/vg0 root-snap /dev/vg0/root-snap snapshot 0 root AbCd-0004',
		'lvm/data srv /dev/data/srv raid1 0 - AbCd-0005',
	],
	'lvs, thin pools, thin volumes, snapshots, and RAID'
);
is( $L->can('parse_lvs')->($lvs)->[0]{size}, 53687091200, 'lvs size' );

# zvols, thick, sparse, and a clone
my $zfs
	= "tank/vm/db1-disk0\t21474836480\t22011707392\t-\t111\n"
	. "tank/vol1\t10737418240\tnone\t-\t222\n"
	. "backup/clone\t10737418240\t0\ttank/vol1\@snap\t333\n";
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(pool name device type thin origin uuid)} )
		} @{ $V->can('parse_zfs_volumes')->($zfs) }
	],
	[
		'zfs/backup clone /dev/zvol/backup/clone zvol 1 tank/vol1@snap 333',
		'zfs/tank vm/db1-disk0 /dev/zvol/tank/vm/db1-disk0 zvol 0 - 111',
		'zfs/tank vol1 /dev/zvol/tank/vol1 zvol 1 - 222',
	],
	'zvols, sorted, thin without a refreservation, clone origin'
);

# collect on each OS, only running what is there
my %commands;
my @ran;
no warnings 'redefine';
local *System::InvAndConf::Util::run_command = sub {
	my $line = join( ' ', @_ );
	push( @ran, $line );
	return $commands{ $_[0] };
};
local *System::InvAndConf::Util::find_in_path = sub { return defined( $commands{ $_[0] } ) ? '/sbin/' . $_[0] : undef };
my %sysctls;
local *System::InvAndConf::Sysctl::sysctl = sub { return $sysctls{ $_[0] } };
use warnings 'redefine';

{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		$L->collect,
		{ volumes => [], volumes_unread => [], volumes_unread_errors => {} },
		'Linux, no LVM or ZFS, nothing'
	);
	is_deeply( \@ran, [], 'and nothing run' );
	$commands{lvs} = $lvs;
	$commands{zfs} = $zfs;
	make_path( $root . '/sys/module/zfs' );
	is_deeply(
		[ map { $_->{kind} . ' ' . $_->{pool} . ' ' . $_->{name} } @{ $L->collect->{volumes} } ],
		[
			'lvm lvm/data srv',
			'lvm lvm/vg0 pool0',
			'lvm lvm/vg0 root',
			'lvm lvm/vg0 root-snap',
			'lvm lvm/vg0 vm1',
			'zfs zfs/backup clone',
			'zfs zfs/tank vm/db1-disk0',
			'zfs zfs/tank vol1',
		],
		'Linux, LVM and zvols, sorted by pool and name'
	);
	delete( $commands{zfs} );
	$commands{lvs} = undef;
	local *System::InvAndConf::Util::find_in_path = sub { return '/sbin/' . $_[0] };
	make_path( $root . '/sys/module/zfs' );
	$commands{zfs} = $zfs;
	my $read = $L->collect;
	is_deeply( $read->{volumes_unread}, ['lvm'], 'lvs failing, LVM unread' );
	is( $read->{volumes_unread_errors}{lvm}, 'lvs failed', 'with why' );
	is_deeply( [ map { $_->{kind} } @{ $read->{volumes} } ], [qw(zfs zfs zfs)], 'the zvols still read' );
	delete( $commands{zfs} );
}

delete( $commands{lvs} );
is_deeply( $B->collect->{volumes}, [], 'FreeBSD without ZFS, nothing' );
$sysctls{'vfs.zfs.version.spa'} = '5000';
$commands{zfs}                  = $zfs;
is( scalar( @{ $B->collect->{volumes} } ), 3, 'FreeBSD zvols' );
$sysctls{'kern.geom.raid.debug'} = '0';
my $freebsd_read = $B->collect;
is_deeply( $freebsd_read->{volumes_unread}, ['graid'], 'graid failing, unread' );
is( scalar( @{ $freebsd_read->{volumes} } ), 3, 'the zvols still read' );
delete( $sysctls{'kern.geom.raid.debug'} );

# gconcat and gstripe pools
my $gstripe = System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD::geom_pools( 'gstripe',
	System::InvAndConf::Storage::Inventory::GEOM::parse_list(<<'EOF_GSTRIPE') );
Geom name: st0
State: UP
Status: Total=2, Online=2
Type: AUTOMATIC
Stripesize: 131072
ID: 2911874623
Providers:
1. Name: stripe/st0
   Mediasize: 1000204853248 (932G)
Consumers:
1. Name: ada2
   Mediasize: 500107862016 (466G)
2. Name: ada1
   Mediasize: 500107862016 (466G)
EOF_GSTRIPE
is_deeply(
	[ @{ $gstripe->[0] }{qw(name kind level size members raw)} ],
	[ 'st0', 'gstripe', 'stripe', 1000204853248, 'ada1,ada2', { stripesize => 131072 } ],
	'gstripe pool'
);
my $gconcat = System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD::geom_pools(
	'gconcat',
	System::InvAndConf::Storage::Inventory::GEOM::parse_list(
		"Geom name: c0\nProviders:\n1. Name: concat/c0\n   Mediasize: 2000 (2K)\nConsumers:\n1. Name: da0\n")
);
is_deeply(
	[ @{ $gconcat->[0] }{qw(kind level size members raw)} ],
	[ 'gconcat', 'concat', 2000, 'da0', {} ],
	'gconcat pool'
);

# graid, an Intel RST array with a RAID1 volume and an unlabeled RAID0 one
my $graid = <<'EOF_GRAID';
Geom name: Intel-a1b2c3d4
State: OPTIMAL
Metadata: Intel
Providers:
1. Name: raid/r0
   Mediasize: 500107862016 (466G)
   Sectorsize: 512
   Mode: r1w1e1
   Subdisks: ada0 (ACTIVE), ada1 (ACTIVE)
   Dirty: No
   State: OPTIMAL
   Strip: 131072
   Components: 2
   Transformation: RAID1
   RAIDLevel: RAID1
   Label: data
   descr: Intel RAID1 volume
2. Name: raid/r1
   Mediasize: 1000215724032 (932G)
   State: OPTIMAL
   RAIDLevel: RAID0
Consumers:
1. Name: ada1
   Mediasize: 1000204886016 (932G)
   State: ACTIVE (ACTIVE)
2. Name: ada0
   Mediasize: 1000204886016 (932G)
   State: ACTIVE (ACTIVE)
EOF_GRAID
my $graid_pools = System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD::geom_pools( 'graid',
	System::InvAndConf::Storage::Inventory::GEOM::parse_list($graid) );
is_deeply(
	[ @{ $graid_pools->[0] }{qw(name kind level size members raw)} ],
	[ 'Intel-a1b2c3d4', 'graid', undef, 2000409772032, 'ada0,ada1', { metadata => 'Intel' } ],
	'graid array as a pool, its disks added up'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(pool name device size type thin)} )
		} @{ $B->can('graid_volumes')->( System::InvAndConf::Storage::Inventory::GEOM::parse_list($graid) ) }
	],
	[
		'graid/Intel-a1b2c3d4 data /dev/raid/r0 500107862016 raid1 0',
		'graid/Intel-a1b2c3d4 r1 /dev/raid/r1 1000215724032 raid0 0',
	],
	'graid volumes, by label else provider name'
);
$sysctls{'kern.geom.raid.debug'} = '0';
$commands{graid}                 = $graid;
is_deeply(
	[ map { $_->{pool} . ' ' . $_->{name} } @{ $B->collect->{volumes} } ],
	[
		'graid/Intel-a1b2c3d4 data',
		'graid/Intel-a1b2c3d4 r1',
		'zfs/backup clone',
		'zfs/tank vm/db1-disk0',
		'zfs/tank vol1',
	],
	'FreeBSD collect, graid volumes and zvols, sorted'
);
$commands{graid} = undef;
is( $B->collect->{volumes_unread_errors}{graid}, 'graid list failed', 'graid list failing, why' );

# pools, each kind read on its own
{
	my $linux_pools = 'System::InvAndConf::Storage::Inventory::StoragePools::backends::Linux';
	my $root        = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	make_path( $root . '/proc' );
	open( my $mdstat_fh, '>', $root . '/proc/mdstat' ) or die($OS_ERROR);
	print $mdstat_fh "md0 : active raid1 sdb1[1] sda1[0]\n      976630464 blocks super 1.2 [2/2] [UU]\n";
	close($mdstat_fh);
	%commands = ();
	my $read = $linux_pools->collect;
	is_deeply(
		[ [ map { $_->{kind} . ' ' . $_->{name} } @{ $read->{pools} } ], $read->{pools_unread} ],
		[ ['mdraid md0'],                                                [] ],
		'Linux pools, md, no LVM installed'
	);
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return '/sbin/' . $_[0] };
	$read = $linux_pools->collect;
	is_deeply(
		[ [ map { $_->{kind} } @{ $read->{pools} } ], $read->{pools_unread}, $read->{pools_unread_errors} ],
		[ ['mdraid'],                                 ['lvm'],               { lvm => 'vgs failed' } ],
		'vgs failing, LVM unread, md still read'
	);

	my $freebsd_pools = 'System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD';
	%sysctls = ( 'kern.geom.mirror.debug' => '0' );
	$read    = $freebsd_pools->collect;
	is_deeply(
		[ $read->{pools}, $read->{pools_unread}, $read->{pools_unread_errors} ],
		[ [],             ['gmirror'],           { gmirror => 'gmirror list failed' } ],
		'FreeBSD, gmirror failing, unread'
	);
	%sysctls = ();
}

# read_sources, a source dying or giving nothing is not read
is_deeply(
	System::InvAndConf::Area::read_sources(
		'pools',
		[ [ a => sub { [ { kind => 'a' } ] } ], [ b => sub { die("b failed\n") } ], [ c => sub { undef } ] ]
	),
	{
		pools               => [ { kind => 'a' } ],
		pools_unread        => [qw(b c)],
		pools_unread_errors => { b => 'b failed', c => 'gave nothing' }
	},
	'read_sources'
);

done_testing;
