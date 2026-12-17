#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use JSON;
use System::InvAndConf::Storage::Inventory::Filesystems;
use System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux;
use System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD;
use System::InvAndConf::Storage::Inventory::ZFSPools;

my $F = 'System::InvAndConf::Storage::Inventory::Filesystems';
my $L = 'System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux';
my $B = 'System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD';

# what the mocked run_command answers, by the command line joined with spaces
my %commands;
my @ran;
no warnings 'redefine';
*System::InvAndConf::Util::run_command = sub {
	my $line = join( ' ', @_ );
	push( @ran, $line );
	return $commands{$line};
};
use warnings 'redefine';

# trim and trim_by of each item, as 'mountpoint trim trim_by'
my $trim_of = sub {
	my ($items) = @_;
	return [ map { join( ' ', $_->{mountpoint}, $_->{trim} // 'undef', $_->{trim_by} // 'undef' ) } @{$items} ];
};

my @mounts = (
	{ source => '/dev/sda2',   mountpoint => '/',     fstype => 'ext4',    options => 'rw,relatime' },
	{ source => '/dev/sda3',   mountpoint => '/srv',  fstype => 'xfs',     options => 'rw,discard' },
	{ source => '/dev/sdb1',   mountpoint => '/data', fstype => 'btrfs',   options => 'rw,ssd,discard=async' },
	{ source => '/dev/sdc1',   mountpoint => '/old',  fstype => 'ext4',    options => 'rw,nodiscard' },
	{ source => 'tank/home',   mountpoint => '/home', fstype => 'zfs',     options => 'rw' },
	{ source => 'backup',      mountpoint => '/bak',  fstype => 'zfs',     options => 'rw' },
	{ source => 'gone/x',      mountpoint => '/gone', fstype => 'zfs',     options => 'rw' },
	{ source => 'nas:/export', mountpoint => '/nas',  fstype => 'nfs4',    options => 'rw' },
	{ source => '/dev/sr0',    mountpoint => '/cd',   fstype => 'iso9660', options => 'ro' },
);
$commands{'zpool get -H -o name,value autotrim'} = "tank\ton\nbackup\toff\n";

is_deeply(
	$trim_of->( $F->can('add_trim')->( $F->can('items')->( \@mounts ) ) ),
	[
		'/ 0 undef',
		'/srv 1 mount',
		'/data 1 mount',
		'/old 0 undef',
		'/home 1 autotrim',
		'/bak 0 undef',
		'/gone undef undef',
		'/nas undef undef',
		'/cd undef undef',
	],
	'mount option, nodiscard, autotrim on and off, pool not known, and types it does not apply to'
);
my $with_fstrim = $F->can('add_trim')->( $F->can('items')->( \@mounts ), fstrim => 1 );
is_deeply(
	[ map { $_->{trim_by} // 'undef' } @{$with_fstrim}[ 0 .. 4 ] ],
	[ 'fstrim', 'mount,fstrim', 'mount,fstrim', 'fstrim', 'autotrim' ],
	'fstrim for all but ZFS'
);

@ran = ();
$F->can('add_trim')->( $F->can('items')->( [ $mounts[0] ] ) );
is_deeply( \@ran, [], 'zpool not run without ZFS' );

# UFS
my @ufs_mounts = (
	{ source => '/dev/ada0p2', mountpoint => '/',    fstype => 'ufs', options => 'rw' },
	{ source => '/dev/ada1p1', mountpoint => '/var', fstype => 'ufs', options => 'rw' },
	{ source => '/dev/ada2p1', mountpoint => '/usr', fstype => 'ufs', options => 'rw' },
);
is_deeply(
	$trim_of->(
		$F->can('add_trim')->(
			$F->can('items')->( \@ufs_mounts ),
			ufs => { '/dev/ada0p2' => 1, '/dev/ada1p1' => 0, '/dev/ada2p1' => undef }
		)
	),
	[ '/ 1 ufs', '/var 0 undef', '/usr undef undef' ],
	'UFS trim flag on, off, and not read'
);

my $tunefs = <<'EOF_TUNEFS';
tunefs: POSIX.1e ACLs: (-a)                                disabled
tunefs: soft updates: (-n)                                 enabled
tunefs: soft update journaling: (-j)                       enabled
tunefs: trim: (-t)                                         enabled
tunefs: maximum blocks per file in a cylinder group: (-e)  4096
EOF_TUNEFS
$commands{'sh -c exec tunefs -p "$1" 2>&1 sh /dev/ada0p2'} = $tunefs;
( my $tunefs_off = $tunefs ) =~ s/(trim: \(-t\)\s+)enabled/${1}disabled/;
$commands{'sh -c exec tunefs -p "$1" 2>&1 sh /dev/ada1p1'} = $tunefs_off;
is( $B->can('ufs_trim')->('/dev/ada0p2'), 1,     'tunefs trim enabled' );
is( $B->can('ufs_trim')->('/dev/ada1p1'), 0,     'tunefs trim disabled' );
is( $B->can('ufs_trim')->('/dev/ada2p1'), undef, 'tunefs failing, unknown' );

$commands{'mount --libxo json -p'} = JSON->new->encode(
	{
		mount => {
			fstab => [
				map { { device => $_->{source}, mntpoint => $_->{mountpoint}, fstype => 'ufs', opts => 'rw' } }
					@ufs_mounts
			]
		}
	}
);
$commands{'df --libxo json -k -l'} = JSON->new->encode(
	{
		'storage-system-information' => {
			filesystem => [ { name => '/dev/ada0p2', 'total-blocks' => 1048576, 'mounted-on' => '/' } ]
		}
	}
);
{
	no warnings 'redefine';
	local *System::InvAndConf::Storage::Inventory::Filesystems::add_encryption = sub { return $_[0] };
	my $collected = $B->collect;
	is_deeply(
		$trim_of->($collected),
		[ '/ 1 ufs', '/var 0 undef', '/usr undef undef' ],
		'FreeBSD collect reads each UFS trim flag'
	);
	is_deeply(
		[ map { $_->{size} } @{$collected} ],
		[ 1048576 * 1024, undef, undef ],
		'df 1024 byte blocks as bytes, by mountpoint'
	);
}

# fstrim on Linux
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	is( $L->can('fstrim_scheduled')->(), 0, 'no timer or cron job' );
	local $commands{'systemctl is-enabled fstrim.timer'} = "enabled\n";
	is( $L->can('fstrim_scheduled')->(), 1, 'fstrim.timer enabled' );
	delete( $commands{'systemctl is-enabled fstrim.timer'} );
	make_path( $root . '/etc/cron.weekly' );
	open( my $fh, '>', $root . '/etc/cron.weekly/fstrim' ) or die($OS_ERROR);
	close($fh);
	is( $L->can('fstrim_scheduled')->(), 1, 'weekly cron job' );
}

# ZFS pools, autotrim as trim
$commands{'zpool get -H -p -o name,property,value all'}
	= "tank\tsize\t1000\t-\ntank\tguid\t42\t-\ntank\tautotrim\ton\tdefault\n" . "old\tsize\t500\t-\nold\tguid\t7\t-\n";
$commands{'zpool status'} = "  pool: tank\n config:\n\n\tNAME  STATE\n\ttank  ONLINE\n\t  da0  ONLINE\n"
	. "  pool: old\n config:\n\n\tNAME  STATE\n\told  ONLINE\n\t  da1  ONLINE\n";
is_deeply(
	[
		map { [ $_->{name}, $_->{size}, $_->{trim} ] }
			@{ System::InvAndConf::Storage::Inventory::ZFSPools::pools() }
	],
	[ [ 'tank', 1000, 1 ], [ 'old', 500, undef ] ],
	'pool trim from autotrim, undef without it'
);

done_testing;
