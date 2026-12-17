#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use System::InvAndConf::Kernel::Inventory::Modules;
use System::InvAndConf::Kernel::Inventory::Modules::backends::FreeBSD;
use System::InvAndConf::Kernel::Inventory::Modules::backends::Linux;

my $M = 'System::InvAndConf::Kernel::Inventory::Modules';

ok( $M->can('valid_name')->('if_wg'),        'valid' );
ok( $M->can('valid_name')->('nf-conntrack'), 'dashes' );
ok( !$M->can('valid_name')->('-r'),          'no leading -' );
ok( !$M->can('valid_name')->('../x'),        'no paths' );
is( $M->can('linux_name')->('nf-conntrack'), 'nf_conntrack', 'Linux name' );

is_deeply(
	$M->can('parse_loader')
		->(qq{zfs_load="YES"\nif_wg_load="NO"\ncuse_load=yes # x\nautoboot_delay="3"\nzfs_load="NO"\n}),
	{ cuse => 1 },
	'loader.conf, last line wins'
);
is(
	$M->can('edit_loader')->(
		qq{autoboot_delay="3"\nif_wg_load="NO"\ncuse_load="YES"\nif_wg_load="YES"\n},
		load   => [ 'if_wg', 'zfs' ],
		remove => ['cuse']
	),
	qq{autoboot_delay="3"\nif_wg_load="YES"\nzfs_load="YES"\n},
	'edit loader.conf'
);
is_deeply( $M->can('parse_list')->("# c\nwireguard\n  dummy \n"), { wireguard => 1, dummy => 1 }, 'modules-load.d' );
is(
	$M->can('owned_list')->( [ 'wireguard', 'dummy', 'dummy' ] ),
	"# Managed by DangerNoodle, changes here are overwritten.\ndummy\nwireguard\n",
	'owned list'
);
is( $M->can('owned_list')->( [] ), '', 'owned list empty' );
is_deeply( $M->can('parse_blacklist')->("blacklist usb_storage\ninstall usb_storage /bin/false\n# blacklist x\n"),
	{ usb_storage => 1 }, 'blacklist' );
is(
	$M->can('owned_blacklist')->( ['usb_storage'] ),
	"# Managed by DangerNoodle, changes here are overwritten.\nblacklist usb_storage\ninstall usb_storage /bin/false\n",
	'owned blacklist'
);

# FreeBSD
my $kldstat = <<'EOF_KLD';
Id Refs Address                Size Name
 1   40 0xffffffff80200000  1f3e2d0 kernel (/boot/kernel/kernel)
	Contains modules:
		 Id Name
		 13 pci/em
		 20 ahci
 2    1 0xffffffff8213f000   5d0f88 zfs.ko (/boot/kernel/zfs.ko)
	Contains modules:
		 Id Name
		 401 zfsctrl
 3    2 0xffffffff82710000     3218 cuse.ko (/boot/kernel/cuse.ko)
	Contains modules:
		 Id Name
		 402 cuse
 4    1 0xffffffff82714000    1a2b8 if_wg.ko (/boot/modules/if_wg.ko)
	Contains modules:
		 Id Name
		 403 if_wg
EOF_KLD
is_deeply(
	System::InvAndConf::Kernel::Inventory::Modules::backends::FreeBSD::parse_kldstat($kldstat),
	{
		kernel => { refs => 40, path => '/boot/kernel/kernel',    modules => [ 'em', 'ahci' ] },
		zfs    => { refs => 1,  path => '/boot/kernel/zfs.ko',    modules => ['zfsctrl'] },
		cuse   => { refs => 2,  path => '/boot/kernel/cuse.ko',   modules => ['cuse'] },
		if_wg  => { refs => 1,  path => '/boot/modules/if_wg.ko', modules => ['if_wg'] },
	},
	'kldstat -v, with paths'
);
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Util::run_command = sub {
		my ( $command, @args ) = @_;
		return $kldstat                       if $command eq 'kldstat';
		return "nexus0\n  cuse0\n  unknown\n" if $command eq 'devinfo';
		return '{"mount": {"fstab": [{"device":"tank/root","mntpoint":"/","fstype":"zfs","opts":"rw"}]}}'
			if $command eq 'mount';
		return undef;
	};
	local *System::InvAndConf::Util::run_command_status = sub {
		return ( '', 0 ) if $_[-1] eq 'if_bridge';
		return ( '', 1 );
	};
	my $root = tempdir( CLEANUP => 1 );
	make_path("$root/boot");
	write_file( "$root/boot/loader.conf", qq{zfs_load="YES"\n} );
	local $System::InvAndConf::Util::ROOT = $root;
	my $facts = $M->collect( os => 'freebsd', names => [ 'if_bridge', 'if_wg' ] );
	is_deeply(
		$facts->{loaded},
		{
			zfs   => { refs => 1, taint => [],              path => '/boot/kernel/zfs.ko' },
			cuse  => { refs => 2, taint => [],              path => '/boot/kernel/cuse.ko' },
			if_wg => { refs => 1, taint => ['out_of_tree'], path => '/boot/modules/if_wg.ko' },
		},
		'FreeBSD loaded, a port module out of tree'
	);
	is_deeply(
		$facts->{builtin},
		{ em => 1, ahci => 1, if_bridge => 1 },
		'built in, by module name, and by kldstat -m'
	);
	is_deeply( $facts->{in_use}, { cuse => 'used by other modules', zfs => 'a filesystem of type zfs is mounted' }, 'in use' );
	is_deeply( $facts->{persisted}, { zfs => 1 }, 'loader.conf' );
	is( $facts->{blacklist_path}, undef, 'no blacklisting' );
}

# a fake Linux root
my $root = tempdir( CLEANUP => 1 );
make_path(
	"$root/proc",                                    "$root/lib/modules/6.1.0",
	"$root/etc/modprobe.d",                          "$root/etc/modules-load.d",
	"$root/sys/bus/pci/devices/0000:00:1f.6/driver", "$root/sys/bus/pci/drivers/e1000e",
	"$root/sys/module/xfs",                          "$root/sys/module/wireguard"
);
write_file( "$root/sys/module/wireguard/taint", "OE\n" );
write_file( "$root/sys/module/xfs/taint",       "\n" );
write_file( "$root/proc/modules",
	"e1000e 286720 0 - Live 0x0\nxfs 1949696 1 - Live 0x0\nnf_conntrack 172032 2 nf_nat,xt_conntrack, Live 0x0\nwireguard 98304 0 - Live 0x0\n"
);
write_file( "$root/proc/mounts", "/dev/sda1 / xfs rw 0 0\nproc /proc proc rw 0 0\n" );
write_file( "$root/lib/modules/6.1.0/modules.builtin",
	"kernel/drivers/usb/storage/usb-storage.ko\nkernel/fs/ext4/ext4.ko\n" );
write_file( "$root/etc/modules-load.d/dangernoodle.conf", "wireguard\n" );
write_file( "$root/etc/modprobe.d/dangernoodle.conf",     "blacklist dccp\ninstall dccp /bin/false\n" );
symlink( '../../../../module/e1000e', "$root/sys/bus/pci/devices/0000:00:1f.6/driver/module" );
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $facts = $M->collect( os => 'linux', release => '6.1.0' );
	is_deeply( [ sort( keys( %{ $facts->{loaded} } ) ) ], [qw(e1000e nf_conntrack wireguard xfs)], 'Linux loaded' );
	is_deeply( $facts->{builtin},                         { usb_storage => 1, ext4 => 1 },         'built in, - as _' );
	is_deeply(
		$facts->{in_use},
		{
			e1000e       => 'a device is bound to it',
			xfs          => 'its use count is 1',
			nf_conntrack => 'used by nf_nat, xt_conntrack'
		},
		'in use, by count, users, and devices'
	);
	is_deeply( $facts->{loaded}{wireguard}{taint}, [ 'out_of_tree', 'unsigned' ], 'taint from sysfs' );
	is_deeply( $facts->{loaded}{xfs}{taint},       [],                            'none' );
	is_deeply( $facts->{loaded}{e1000e}{taint},    [],                            'none without a taint file' );
	is_deeply( $facts->{persisted},                { wireguard => 1 },            'modules-load.d' );
	is_deeply( $facts->{blacklisted},              { dccp => 1 },                 'modprobe.d' );
}

# the inventory listing, one item per module named anywhere
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Kernel::Inventory::Modules::collect = sub {
		return {
			loaded      => { wireguard => { refs => 0, taint => ['O'] }, dccp => { refs => 2 } },
			builtin     => { ext4      => 1 },
			persisted   => { wireguard => 1 },
			blacklisted => { dccp      => 1, nouveau => 1 },
		};
	};
	is_deeply(
		System::InvAndConf::Kernel::Inventory::Modules->inventory,
		[
			{ name => 'dccp', loaded => 1, builtin => 0, persisted => 0, blacklisted => 1, refs => 2, taint => [] },
			{
				name        => 'ext4',
				loaded      => 1,
				builtin     => 1,
				persisted   => 0,
				blacklisted => 0,
				refs        => undef,
				taint       => []
			},
			{
				name        => 'nouveau',
				loaded      => 0,
				builtin     => 0,
				persisted   => 0,
				blacklisted => 1,
				refs        => undef,
				taint       => []
			},
			{
				name        => 'wireguard',
				loaded      => 1,
				builtin     => 0,
				persisted   => 1,
				blacklisted => 0,
				refs        => 0,
				taint       => ['O']
			},
		],
		'inventory'
	);
}

done_testing;
