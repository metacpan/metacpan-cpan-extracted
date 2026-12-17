package System::InvAndConf::Storage;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Storage - disks, controllers, pools, volumes, SAN, mounts, and ZFS datasets on Linux and FreeBSD, and setting mounts and datasets up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending. zfs goes after the
# kernel unit, so a zfs module it loads is in place first.
our %AREA = (
	configs => [
		{ key => 'zfs',    module => 'System::InvAndConf::Storage::Config::ZFS',    after => ['kernel'] },
		{ key => 'mounts', module => 'System::InvAndConf::Storage::Config::Mounts', needs => ['zfs'] },
	],
);

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	block_devices => {
		path   => 'storage.block_devices',
		find   => [qw(serial wwn)],
		fields => {
			name                 => 'str',
			size                 => 'bigint',
			vendor               => 'str',
			model                => 'str',
			serial               => 'str',
			wwn                  => 'wwn',
			firmware             => 'str',
			rotational           => 'boolean',
			transport            => 'str',
			logical_sector_size  => 'bigint',
			physical_sector_size => 'bigint',
			controller           => 'text',
			encrypted            => 'boolean',
			encryption           => 'text',
			trim                 => 'boolean',
			smart_supported      => 'boolean',
			smart_enabled        => 'boolean',
			smart_passed         => 'boolean',
			bad_sectors          => 'bigint',
			wear                 => 'bigint',
			available_spare      => 'bigint',
			power_on_hours       => 'bigint',
			data_written         => 'bigint',
			enclosure            => 'text',
			slot                 => 'bigint',
		},
		# A disk asleep gives no health, so it is undef until the next look
		# at it awake, and the hours and bytes written grow on their own.
		volatile => [qw(smart_passed bad_sectors wear available_spare power_on_hours data_written)],
		key      => [ [qw(wwn serial name)] ],
	},
	raid_controllers => {
		path    => 'storage.raid.controllers',
		partial => { by => 'controller', path => 'storage.raid.unread' },
		find    => ['serial'],
		fields  => {
			controller     => 'text',
			name           => 'text',
			driver         => 'text',
			tool           => 'text',
			model          => 'str',
			serial         => 'str',
			firmware       => 'str',
			status         => 'text',
			cache_status   => 'text',
			cache_size     => 'bigint',
			battery_status => 'text',
		},
		key => ['controller'],
	},
	raid_volumes => {
		path    => 'storage.raid.volumes',
		partial => { by => 'controller', path => 'storage.raid.unread' },
		fields  => {
			controller   => 'text',
			volume       => 'bigint',
			device       => 'text',
			name         => 'str',
			level        => 'text',
			size         => 'bigint',
			state        => 'text',
			status       => 'text',
			spare        => 'text',
			cache_policy => 'text',
		},
		key => [qw(controller volume)],
	},
	raid_disks => {
		path    => 'storage.raid.disks',
		partial => { by => 'controller', path => 'storage.raid.unread' },
		find    => [qw(serial wwn)],
		fields  => {
			controller => 'text',
			slot       => 'text',
			vendor     => 'str',
			model      => 'str',
			serial     => 'str',
			firmware   => 'str',
			size       => 'bigint',
			media      => 'text',
			interface  => 'text',
			wwn        => 'wwn',
			state      => 'text',
			status     => 'text',
			volumes    => 'list',
		},
		key => [qw(controller slot)],
	},
	enclosure_slots => {
		path   => 'storage.enclosures',
		fields => {
			enclosure      => 'text',
			enclosure_name => 'str',
			slot           => 'bigint',
			description    => 'text',
			device         => 'text',
			status         => 'text',
			fault          => 'boolean',
			locate         => 'boolean',
		},
		key => [qw(enclosure slot)],
	},
	iscsi_sessions => {
		path   => 'storage.san.iscsi.sessions',
		find   => ['target'],
		fields => {
			target    => 'text',
			portal    => 'text',
			initiator => 'text',
			state     => 'text',
			devices   => 'list',
		},
		key => [qw(target portal)],
	},
	fc_ports => {
		path   => 'storage.san.fc.ports',
		find   => [qw(wwpn wwnn)],
		fields => {
			kind    => 'text',
			host    => 'text',
			wwpn    => 'wwn',
			wwnn    => 'wwn',
			port_id => 'text',
			roles   => 'list',
			state   => 'text',
			speed   => 'text',
			fabric  => 'wwn',
		},
		key => [qw(kind host wwpn)],
	},
	iscsi_targets => {
		path   => 'storage.san.iscsi.targets',
		find   => ['target'],
		fields => {
			target     => 'text',
			kind       => 'text',
			portals    => 'list',
			auth       => 'text',
			initiators => 'list',
			enabled    => 'boolean',
			persisted  => 'boolean',
		},
		key => ['target'],
	},
	iscsi_luns => {
		path   => 'storage.san.iscsi.luns',
		find   => ['serial'],
		fields => {
			target  => 'text',
			lun     => 'bigint',
			backend => 'text',
			path    => 'text',
			size    => 'bigint',
			serial  => 'str',
			name    => 'text',
		},
		key => [qw(target lun)],
	},
	iscsi_target_sessions => {
		path   => 'storage.san.iscsi.target_sessions',
		fields => {
			target    => 'text',
			initiator => 'text',
			address   => 'inet',
		},
		key => [qw(target initiator address)],
	},
	multipath => {
		path   => 'storage.multipath',
		find   => ['wwid'],
		fields => {
			name         => 'text',
			wwid         => 'text',
			device       => 'text',
			size         => 'bigint',
			policy       => 'text',
			state        => 'text',
			paths        => 'list',
			active_paths => 'bigint',
			total_paths  => 'bigint',
			failed_paths => 'list',
		},
		key    => [ [qw(wwid name)] ],
		key_lc => 1,
		max    => 4096,
	},
	partitions => {
		path   => 'storage.partitions',
		find   => ['uuid'],
		fields => {
			name       => 'text',
			disk       => 'text',
			scheme     => 'text',
			number     => 'bigint',
			start      => 'bigint',
			size       => 'bigint',
			type       => 'text',
			type_name  => 'text',
			label      => 'text',
			uuid       => 'str',
			encrypted  => 'boolean',
			encryption => 'text',
		},
		key => [ [qw(uuid name)] ],
	},
	filesystems => {
		path   => 'storage.filesystems',
		fields => {
			mountpoint => 'text',
			source     => 'text',
			fstype     => 'text',
			size       => 'bigint',
			read_only  => 'boolean',
			options    => 'text',
			encrypted  => 'boolean',
			encryption => 'text',
			trim       => 'boolean',
			trim_by    => 'list',
		},
		key => ['mountpoint'],
	},
	storage_pools => {
		path    => 'storage.pools',
		partial => { by => 'kind', path => 'storage.pools_unread' },
		find    => ['uuid'],
		fields  => {
			name    => 'text',
			kind    => 'text',
			uuid    => 'str',
			level   => 'text',
			size    => 'bigint',
			members => 'text',
			trim    => 'boolean',
		},
		key => [qw(kind name)],
	},
	storage_volumes => {
		path    => 'storage.volumes',
		partial => { by => 'kind', path => 'storage.volumes_unread' },
		find    => ['uuid'],
		fields  => {
			kind   => 'text',
			pool   => 'text',
			name   => 'text',
			device => 'text',
			size   => 'bigint',
			type   => 'text',
			thin   => 'boolean',
			origin => 'text',
			uuid   => 'text',
		},
		key => [qw(pool name)],
	},
	storage_controllers => {
		path   => 'storage.controllers',
		find   => [qw(wwpn wwnn sas_address)],
		fields => {
			name         => 'text',
			pci_address  => 'text',
			driver       => 'text',
			kind         => 'text',
			model        => 'str',
			firmware     => 'str',
			bios_version => 'str',
			wwpn         => 'wwn',
			wwnn         => 'wwn',
			sas_address  => 'wwn',
		},
		key => [ [qw(pci_address name)] ],
	},
	fstab => {
		index  => ['device'],
		path   => 'storage.mounts.items',
		oslvm  => { skipped_list => 'skipped_oslvm_fstab', max => 50000 },
		fields => {
			kind         => 'text',
			mountpoint   => 'text',
			device       => 'text',
			fstype       => 'text',
			options      => 'text',
			dump         => 'bigint',
			pass         => 'bigint',
			mounted      => 'boolean',
			mounted_from => 'text',
		},
		key => [ 'kind', [qw(mountpoint device)] ],
	},
	zfs_datasets => {
		index  => ['name'],
		path   => 'storage.zfs.items',
		fields => {
			name       => 'text',
			type       => 'text',
			mountpoint => 'text',
		},
		key => ['name'],
		max => 50000,
	},
);

# What this area adds to the system section, see
# System::InvAndConf/System row. encrypted is undef without swap.
our %SYSTEM = ( 'storage.swap' => { encrypted => [ swap_encrypted => 'boolean' ] } );

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected. RAID looks at the
# controllers and block devices, so comes after them.
our @PARTS = (
	{ key => 'block_devices', module => 'System::InvAndConf::Storage::Inventory::BlockDevices' },
	{ key => 'partitions',    module => 'System::InvAndConf::Storage::Inventory::Partitions' },
	{ key => 'filesystems',   module => 'System::InvAndConf::Storage::Inventory::Filesystems' },
	{
		keys   => [qw(pools pools_unread pools_unread_errors)],
		module => 'System::InvAndConf::Storage::Inventory::StoragePools'
	},
	{
		keys   => [qw(volumes volumes_unread volumes_unread_errors)],
		module => 'System::InvAndConf::Storage::Inventory::Volumes'
	},
	{ key => 'controllers', module => 'System::InvAndConf::Storage::Inventory::StorageControllers' },
	{ key => 'raid',        module => 'System::InvAndConf::Storage::Inventory::RAID' },
	{ key => 'enclosures',  module => 'System::InvAndConf::Storage::Inventory::Enclosures' },
	{ key => 'san',         module => 'System::InvAndConf::Storage::Inventory::SAN' },
	{ key => 'multipath',   module => 'System::InvAndConf::Storage::Inventory::Multipath' },
	{ key => 'mounts',      module => 'System::InvAndConf::Storage::Inventory::Mounts' },
	{ key => 'zfs',  module => 'System::InvAndConf::Storage::Inventory::ZFS',        method => 'inventory' },
	{ key => 'swap', module => 'System::InvAndConf::Storage::Inventory::Encryption', method => 'swap_encryption' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Storage;
    use System::InvAndConf::Storage::Config::Mounts;
    use System::InvAndConf::Storage::Config::ZFS;

    # everything
    my $storage = System::InvAndConf::Storage->collect;
    # { block_devices => [ ... ], raid => { ... }, san => { ... }, mounts => { ... }, zfs => { ... }, ... }

    # only the datasets, leaving the jails' out
    $storage = System::InvAndConf::Storage->collect( want => ['storage.zfs'], zfs => { ignore => ['zroot/iocage/**'] } );

    # mounting an NFS share fleet wide
    my $plan = System::InvAndConf::Storage::Config::Mounts->plan(
        config => { mounts => { '/srv/nfs' => { device => 'nas:/export/srv', fstype => 'nfs', options => 'ro,soft' } } } );
    my $result = System::InvAndConf::Storage::Config::Mounts->apply($plan);

    # setting datasets up
    $plan = System::InvAndConf::Storage::Config::ZFS->plan(
        config => { datasets => { 'zroot/srv/pg' => { properties => { recordsize => '16K' } } } } );
    $result = System::InvAndConf::Storage::Config::ZFS->apply($plan);

=head1 DESCRIPTION

The entry point of the storage area, C<storage> in the report of
L<System::InvAndConf/collect>. Lists what storage a host has and how it
is used, and sets mounts and datasets up as a config says, planned first
so the steps can be looked at before anything is changed. Only what a
config names is touched.

=head2 Parts

- block_devices :: L<System::InvAndConf::Storage::Inventory::BlockDevices>,
disks.

- partitions :: L<System::InvAndConf::Storage::Inventory::Partitions>,
disk partitions.

- filesystems :: L<System::InvAndConf::Storage::Inventory::Filesystems>,
mounted filesystems.

These three say what is encrypted, via
L<System::InvAndConf::Storage::Inventory::Encryption>.

- pools :: L<System::InvAndConf::Storage::Inventory::StoragePools>, ZFS
pools, mdraid, LVM, gmirror, gconcat, gstripe, and graid. With
C<pools_unread>, the kinds that could not be read, and
C<pools_unread_errors>, why.

- volumes :: L<System::InvAndConf::Storage::Inventory::Volumes>, LVM
logical volumes, ZFS zvols, and graid volumes. With
C<volumes_unread> and C<volumes_unread_errors>, as for pools.

- controllers ::
L<System::InvAndConf::Storage::Inventory::StorageControllers>, HBAs,
RAID, and SATA controllers.

- raid :: L<System::InvAndConf::Storage::Inventory::RAID>, hardware RAID
controllers, with their cache and battery, volumes, and the disks behind
them.

- enclosures :: L<System::InvAndConf::Storage::Inventory::Enclosures>,
the slots of disk enclosures and which disk is in each.

- san :: L<System::InvAndConf::Storage::Inventory::SAN>, iSCSI sessions,
the iSCSI targets served, and Fibre Channel ports.

- multipath :: L<System::InvAndConf::Storage::Inventory::Multipath>,
dm-multipath and gmultipath devices, and which of their paths are up.

- mounts :: L<System::InvAndConf::Storage::Inventory::Mounts>, the
fstab, what is mounted, swap, and systemd mount units, for the host
unless given a C<target>.

- zfs :: L<System::InvAndConf::Storage::Inventory::ZFS>, datasets and
their properties.

- swap ::
L<System::InvAndConf::Storage::Inventory::Encryption/swap_encryption>,
if there is active swap and if it is all encrypted. How much is in
C<memory.totals>, and which devices in C<mounts>.

=head2 Config

- L<System::InvAndConf::Storage::Config::Mounts> :: Mounts and swap in
fstab and now, and FreeBSD jail mounts.

- L<System::InvAndConf::Storage::Config::ZFS> :: Creating, setting up,
and destroying datasets.

- L<System::InvAndConf::Storage::Fstab> :: Parsing and editing fstab
files an entry at a time.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>.
Collects the parts and returns the area's tree, a hash ref with a key
for each part collected, holding what its module gives. Takes the
options of L<System::InvAndConf::Area/collect_parts>, such as C<want>,
C<os>, and C<family>, and options for a part under its key...

- zfs :: C<ignore>, an array ref of globs of datasets to leave out, and
C<inherited>, if true the properties a dataset inherits from a parent
are given too, not only those set on it. C<names> is for planning, not
the inventory, as it gives every property of only the datasets named.
See L<System::InvAndConf::Storage::Inventory::ZFS/collect>.

- mounts :: C<target>, such as C<< { jail => 'www' } >>, whose fstab to
read. Default :: the host. See
L<System::InvAndConf::Storage::Inventory::Mounts/collect>.

A part that could not be collected is left out and its path put in
C<skipped> of C<collected>, if given.

    my $storage = System::InvAndConf::Storage->collect( want => [qw(storage.raid storage.controllers)] );
    # { controllers => [ ... ], raid => { controllers => [ ... ], volumes => [ ... ], disks => [ ... ] } }

=cut

1;
