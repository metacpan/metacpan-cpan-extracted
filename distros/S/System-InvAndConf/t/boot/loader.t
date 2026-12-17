#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Boot::Inventory::Loader;

require( $Bin . '/lib_fixtures.pl' );

no warnings 'redefine';

my $L = 'System::InvAndConf::Boot::Inventory::Loader';

my $linux = $L->can('parse_efibootmgr')->( fixture('efibootmgr-linux.txt') );
is( $linux->{current}, '0016', 'efibootmgr current' );
is_deeply( $linux->{order}, [qw(0018 0016 0017 0000 0007)], 'efibootmgr order' );
is_deeply(
	$linux->{entries}{'0016'},
	{ label => 'debian', path => '\EFI\debian\shimx64.efi', active => 1 },
	'efibootmgr entry'
);
is_deeply(
	$linux->{entries}{'0000'},
	{ label => 'Setup', path => undef, active => 0 },
	'efibootmgr entry, no file, not active'
);
is( $linux->{entries}{'0017'}{path}, '\EFI\Microsoft\Boot\bootmgfw.efi', 'efibootmgr path, data after it' );

my $freebsd = $L->can('parse_efibootmgr')->( fixture('efibootmgr-freebsd.txt') );
is( $freebsd->{current}, '0004', 'FreeBSD efibootmgr current' );
is_deeply( $freebsd->{order}, [qw(0004 0000 0001)], 'FreeBSD efibootmgr order' );
is_deeply(
	{ map { $_ => $freebsd->{entries}{$_}{label} } keys( %{ $freebsd->{entries} } ) },
	{ '0004' => 'FreeBSD', '0000' => 'UEFI: PXE IPv4 Intel(R) Ethernet', '0001' => 'EFI Shell' },
	'FreeBSD efibootmgr labels, parens in one kept'
);
is( $freebsd->{entries}{'0004'}{path}, '\efi\freebsd\loader.efi', 'FreeBSD efibootmgr path' );

is( $L->can('loader_from_path')->('\EFI\debian\shimx64.efi'),          'grub',         'shim is GRUB' );
is( $L->can('loader_from_path')->('\EFI\rocky\grubx64.efi'),           'grub',         'GRUB' );
is( $L->can('loader_from_path')->('\EFI\systemd\systemd-bootx64.efi'), 'systemd-boot', 'systemd-boot' );
is( $L->can('loader_from_path')->('\EFI\BOOT\BOOTX64.EFI'),            undef,          'fallback path' );
is( $L->can('loader_from_path')->(undef),                              undef,          'no path' );

is_deeply(
	$L->can('parse_shell_vars')->( fixture('grub') ),
	[
		{ name => 'GRUB_DEFAULT',               value => '0' },
		{ name => 'GRUB_TIMEOUT',               value => '5' },
		{ name => 'GRUB_DISTRIBUTOR',           value => '`lsb_release -i -s 2> /dev/null || echo Debian`' },
		{ name => 'GRUB_CMDLINE_LINUX_DEFAULT', value => 'mitigations=off' },
		{ name => 'GRUB_CMDLINE_LINUX',         value => '' },
	],
	'GRUB defaults'
);
is_deeply(
	$L->can('parse_shell_vars')->( fixture('loader.conf') ),
	[
		{ name => 'zfs_load',                              value => 'YES' },
		{ name => 'kern.geom.label.disk_ident.enable',     value => '0' },
		{ name => 'kern.geom.label.gptid.enable',          value => '0' },
		{ name => 'cryptodev_load',                        value => 'YES' },
		{ name => 'security.bsd.allow_destructive_dtrace', value => '0' },
		{ name => 'autoboot_delay',                        value => '2' },
	],
	'loader.conf, comments, last wins'
);
is_deeply(
	[ map { $_->{value} } @{ $L->can('parse_shell_vars')->( qq{X=1\nX=2\n}, all => 1 ) } ],
	[ 1, 2 ],
	'every one kept, in order, with all'
);

# commands, as 'name args', to their output
my %commands;
my %installed;
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );
local *System::InvAndConf::Util::find_in_path       = sub { return $installed{ $_[0] } ? '/usr/bin/' . $_[0] : undef };

# Debian on UEFI
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/default/grub'            => fixture('grub'),
			'/etc/default/grub.d/init.cfg' =>
				qq{GRUB_CMDLINE_LINUX_DEFAULT="\$GRUB_CMDLINE_LINUX_DEFAULT init=/bin/systemd"\n},
			'/etc/default/grub.d/README' => 'GRUB_TIMEOUT=99',
		}
	);
	%installed = ( efibootmgr      => 1 );
	%commands  = ( 'efibootmgr -v' => fixture('efibootmgr-linux.txt') );
	my $loader = $L->collect( os => 'linux', firmware => 'uefi' );
	is( $loader->{loader}, 'grub', 'Debian, GRUB' );
	is_deeply(
		$loader->{raw},
		{
			boot_current => 'debian',
			boot_path    => '\EFI\debian\shimx64.efi',
			boot_order   => [ 'Ubuntu', 'debian', 'Windows Boot Manager', 'Setup', 'USB CD' ],
		},
		'Debian, EFI boot entries'
	);
	is_deeply(
		[ map { $_->{source} . ' ' . $_->{name} } @{ $loader->{settings} } ],
		[
			(
				map { '/etc/default/grub ' . $_ }
					qw(GRUB_DEFAULT GRUB_TIMEOUT GRUB_DISTRIBUTOR GRUB_CMDLINE_LINUX_DEFAULT GRUB_CMDLINE_LINUX)
			),
			'/etc/default/grub.d/init.cfg GRUB_CMDLINE_LINUX_DEFAULT',
		],
		'Debian, GRUB settings and drop-ins, not the README'
	);

	# the same on BIOS, without efibootmgr being asked
	%commands = ();
	$loader   = $L->collect( os => 'linux', firmware => 'bios' );
	is( $loader->{loader}, 'grub', 'BIOS, GRUB from its files' );
	is_deeply(
		$loader->{raw},
		{ boot_current => undef, boot_path => undef, boot_order => [] },
		'BIOS, no EFI boot entries'
	);
}

# RHEL, grubby
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/etc/default/grub' => "GRUB_TIMEOUT=5\n" } );
	%installed = ( grubby                  => 1 );
	%commands  = ( 'grubby --info=DEFAULT' => fixture('grubby-info.txt') );
	is_deeply(
		$L->collect( os => 'linux', firmware => 'bios' )->{settings},
		[
			{ source => '/etc/default/grub', name => 'GRUB_TIMEOUT', value => '5' },
			{ source => 'grubby', name => 'args', value => 'ro crashkernel=1G-4G:192M,4G-64G:256M rhgb quiet' },
		],
		'RHEL, grubby args'
	);
}

# systemd-boot
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/efi/loader/loader.conf'       => "# x\ntimeout 3\ndefault  arch.conf\nconsole-mode max\ntimeout 4\n",
			'/etc/kernel/cmdline'           => "root=UUID=x rw\n  quiet\n",
			'/efi/loader/entries/arch.conf' =>
				"title Arch\nlinux /vmlinuz-linux\noptions root=UUID=x rw\n# options nope\noptions quiet\n",
			'/boot/loader/entries/arch-lts.conf' =>
				"title Arch LTS\nlinux /vmlinuz-linux-lts\noptions root=UUID=x\n",
			'/boot/loader/entries/uki.conf' => "title UKI\nefi /EFI/Linux/other.efi\n",
			'/efi/EFI/Linux/arch-linux.efi' => 'MZ',
			'/sys/firmware/efi/efivars/LoaderEntryDefault-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f' => pack( "V", 7 )
				. join( "", map { pack( "v", ord($_) ) } split( //, "arch-lts.conf\0" ) ),
		}
	);
	%installed = ( efibootmgr => 1, bootctl => 1 );
	%commands  = (
		'efibootmgr -v'             => fixture('efibootmgr-systemd-boot.txt'),
		'bootctl --print-esp-path'  => "/efi\n",
		'bootctl --print-boot-path' => "/boot\n",
	);
	my $loader = $L->collect( os => 'linux', firmware => 'uefi' );
	is( $loader->{loader}, 'systemd-boot', 'systemd-boot from its EFI entry' );
	is_deeply(
		$loader->{settings},
		[
			{ source => '/efi/loader/loader.conf',            name => 'default',      value => 'arch.conf' },
			{ source => '/efi/loader/loader.conf',            name => 'console-mode', value => 'max' },
			{ source => '/efi/loader/loader.conf',            name => 'timeout',      value => '4' },
			{ source => '/efi/loader/entries/arch.conf',      name => 'options',      value => 'root=UUID=x rw quiet' },
			{ source => '/boot/loader/entries/arch-lts.conf', name => 'options',      value => 'root=UUID=x' },
			{ source => '/boot/loader/entries/uki.conf',      name => 'options',      value => '' },
			{ source => '/etc/kernel/cmdline',                name => 'cmdline',      value => 'root=UUID=x rw quiet' },
			{ source => 'efivars',                            name => 'default',      value => 'arch-lts.conf' },
		],
		'systemd-boot settings, entries from both partitions, EFI variable'
	);
	is_deeply(
		$loader->{raw}{uki},
		[ '/efi/EFI/Linux/arch-linux.efi', '/boot/loader/entries/uki.conf' ],
		'systemd-boot unified kernel images'
	);
	is_deeply(
		$L->can('parse_entry')->("title A\n  options  a=1 \noptions b\nefi /x.efi\n"),
		{ options => 'a=1 b', uki => 1 },
		'entry parsed'
	);
	%installed = ();
	is( $L->collect( os => 'linux', firmware => 'uefi' )->{loader},
		'systemd-boot', 'systemd-boot from the ESP, without efibootmgr or bootctl' );
}

my $own_entries = [
	{ path => '/efi/loader/entries/abc-6.1.conf', text => "title A\n" },
	{ path => '/efi/loader/entries/b.conf',       text => "title B\nmachine-id abc\n" },
	{ path => '/efi/loader/entries/other.conf',   text => "title C\n" },
];
is_deeply(
	[ map { $_->{path} } @{ $L->can('own_entries')->( $own_entries, 'abc' ) } ],
	[ '/efi/loader/entries/abc-6.1.conf', '/efi/loader/entries/b.conf' ],
	'own entries, by name and machine-id line'
);
is( scalar( @{ $L->can('own_entries')->( $own_entries, 'zzz' ) } ), 3, 'own entries, all if none match' );

# nothing to go by
{
	local $System::InvAndConf::Util::ROOT = fake_root( {} );
	%installed = ();
	is_deeply(
		$L->collect( os => 'linux', firmware => 'bios' ),
		{ loader => undef, settings => [], raw => { boot_current => undef, boot_path => undef, boot_order => [] } },
		'unknown loader'
	);
}

# FreeBSD
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/boot/loader.conf'                  => fixture('loader.conf'),
			'/boot/loader.conf.local'            => qq{hw.usb.no_boot_wait="1"\n},
			'/boot/loader.conf.d/microcode.conf' =>
				qq{cpu_microcode_load="YES"\ncpu_microcode_name="/boot/firmware/intel-ucode.bin"\n},
		}
	);
	%installed = ( efibootmgr      => 1 );
	%commands  = ( 'efibootmgr -v' => fixture('efibootmgr-freebsd.txt') );
	my $loader = $L->collect( os => 'freebsd', firmware => 'uefi' );
	is( $loader->{loader},            'loader',  'FreeBSD loader' );
	is( $loader->{raw}{boot_current}, 'FreeBSD', 'FreeBSD EFI entry' );
	is_deeply(
		[ map { $_->{name} . '=' . $_->{value} } @{ $loader->{settings} } ],
		[
			'kern.geom.label.disk_ident.enable=0',     'kern.geom.label.gptid.enable=0',
			'security.bsd.allow_destructive_dtrace=0', 'autoboot_delay=2',
			'hw.usb.no_boot_wait=1',                   'cpu_microcode_name=/boot/firmware/intel-ucode.bin',
		],
		'FreeBSD settings, *_load left out'
	);
}

done_testing;
