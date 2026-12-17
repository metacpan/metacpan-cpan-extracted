#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Boot;
use System::InvAndConf::Boot::Inventory::Firmware;
use System::InvAndConf::Boot::Inventory::Loader;
use System::InvAndConf::Boot::Inventory::Environments;

require( $Bin . '/lib_fixtures.pl' );

no warnings 'redefine';

is(
	System::InvAndConf::Boot::kernel_params(
		'BOOT_IMAGE=/boot/vmlinuz-6.12.48+deb13-amd64 root=UUID=x ro initrd=/initrd.img mitigations=off'),
	'root=UUID=x ro mitigations=off',
	'kernel params'
);
is( System::InvAndConf::Boot::kernel_params('BOOT_IMAGE=/boot/vmlinuz'), undef, 'kernel params, none' );

is( System::InvAndConf::Boot->collect( container => 1 ), undef, 'nothing in a container' );
{
	local *System::InvAndConf::Sysctl::jailed = sub { return 1 };
	is( System::InvAndConf::Boot->collect( os => 'freebsd' ), undef, 'nothing in a jail' );
}

local *System::InvAndConf::Util::find_in_path       = sub { return undef };
local *System::InvAndConf::Util::run_command_status = sub { return ( undef, -1 ) };
local $System::InvAndConf::Util::ROOT               = fake_root(
	{
		'/proc/cmdline'     => "BOOT_IMAGE=/boot/vmlinuz-6.12.48+deb13-amd64 root=UUID=x ro  mitigations=off\n",
		'/etc/default/grub' => fixture('grub'),
	}
);
my %report  = ( skipped => [], errors => {} );
my $linux   = System::InvAndConf::Boot->collect( os => 'linux', container => 0, collected => \%report );
my $summary = delete( $linux->{summary} );
is_deeply(
	$summary,
	{
		firmware      => 'bios',
		secure_boot   => 0,
		tpm           => 0,
		tpm_version   => undef,
		loader        => 'grub',
		cmdline       => 'BOOT_IMAGE=/boot/vmlinuz-6.12.48+deb13-amd64 root=UUID=x ro mitigations=off',
		kernel_params => 'root=UUID=x ro mitigations=off',
		raw           => { boot_current => undef, boot_path => undef, boot_order => [] },
	},
	'the summary, one row from the firmware, loader, and command line'
);
is( System::InvAndConf::Boot->summary( collected => { boot => { firmware => {} }, errors => {} } ),
	undef, 'no summary without the loader' );
ok(
	!eval {
		System::InvAndConf::Boot->summary(
			collected => { boot => { firmware => {} }, errors => { 'boot.loader' => 'efibootmgr failed' } } );
		1;
	},
	'dying if the loader failed'
);
like( $EVAL_ERROR, qr/\Aefibootmgr failed/, 'with its error' );
is_deeply(
	$linux,
	{
		firmware => { firmware => 'bios', secure_boot => 0, tpm => 0, tpm_version => undef },
		loader   => {
			loader   => 'grub',
			settings => System::InvAndConf::Boot::Inventory::Loader::grub_settings(),
			raw      => { boot_current => undef, boot_path => undef, boot_order => [] },
		},
		cmdline => {
			cmdline       => 'BOOT_IMAGE=/boot/vmlinuz-6.12.48+deb13-amd64 root=UUID=x ro mitigations=off',
			kernel_params => 'root=UUID=x ro mitigations=off',
		},
	},
	'Linux'
);
is_deeply( $report{skipped}, ['boot.environments'], 'Linux, no boot environments' );

{
	local *System::InvAndConf::Sysctl::sysctl = sub { return $_[0] eq 'machdep.bootmethod' ? 'BIOS' : undef };
	local *System::InvAndConf::Util::run_command_status
		= fake_commands( { 'mount --libxo json -p' => fixture('mount-p-zfs.json') }, missing => [ '', 1 ] );

	%report = ( skipped => [], errors => {} );
	my $boot = System::InvAndConf::Boot->collect( os => 'freebsd', container => 0, collected => \%report );
	is_deeply( $boot->{cmdline}, { cmdline => undef, kernel_params => undef }, 'FreeBSD, no cmdline' );
	is( $boot->{loader}{loader}, 'loader', 'FreeBSD loader' );
	ok( !exists( $boot->{environments} ), 'FreeBSD, bectl failing' );
	is_deeply( $report{errors}, { 'boot.environments' => 'bectl list failed' }, 'FreeBSD, bectl error' );
}

done_testing;
