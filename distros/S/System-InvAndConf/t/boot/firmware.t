#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use System::InvAndConf::Boot::Inventory::Firmware;

require( $Bin . '/lib_fixtures.pl' );

no warnings 'redefine';

my $F   = 'System::InvAndConf::Boot::Inventory::Firmware';
my $var = $System::InvAndConf::Boot::Inventory::Firmware::SECURE_BOOT_VAR;

is( $F->can('secure_boot_value')->("\x06\x00\x00\x00\x01"), 1,     'Secure Boot on' );
is( $F->can('secure_boot_value')->("\x06\x00\x00\x00\x00"), 0,     'Secure Boot off' );
is( $F->can('secure_boot_value')->("\x06\x00"),             undef, 'Secure Boot, too short' );

# Linux
{
	local $System::InvAndConf::Util::ROOT = fake_root( {} );
	is_deeply(
		$F->collect( os => 'linux' ),
		{ firmware => 'bios', secure_boot => 0, tpm => 0, tpm_version => undef },
		'BIOS, no TPM'
	);
}
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			$var                                    => "\x06\x00\x00\x00\x01",
			'/sys/class/tpm/tpm0/tpm_version_major' => "2\n",
		}
	);
	is_deeply(
		$F->collect( os => 'linux' ),
		{ firmware => 'uefi', secure_boot => 1, tpm => 1, tpm_version => '2.0' },
		'UEFI, Secure Boot on, TPM 2.0'
	);
}
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/sys/firmware/efi/efivars/Boot0000-8be4df61-93ca-11d2-aa0d-00e098032b8c' => 'x',
			'/sys/class/tpm/tpm0/caps'                                                => "Manufacturer: 0x0\n",
		}
	);
	is_deeply(
		$F->collect( os => 'linux' ),
		{ firmware => 'uefi', secure_boot => 0, tpm => 1, tpm_version => '1.2' },
		'UEFI without Secure Boot, TPM 1.2 by caps'
	);
}
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/sys/firmware/efi/systab' => 'x' } );
	is( $F->collect( os => 'linux' )->{secure_boot}, undef, 'UEFI, efivars not mounted' );
}

# FreeBSD
my %sysctls;
local *System::InvAndConf::Sysctl::sysctl = sub { return $sysctls{ $_[0] } };
{
	local $System::InvAndConf::Util::ROOT = fake_root( {} );
	%sysctls = ( 'machdep.bootmethod' => 'BIOS' );
	is_deeply(
		$F->collect( os => 'freebsd' ),
		{ firmware => 'bios', secure_boot => 0, tpm => 0, tpm_version => undef },
		'FreeBSD BIOS'
	);
}
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/dev/tpm0' => '' } );
	%sysctls = ( 'machdep.bootmethod' => 'UEFI', 'dev.tpmcrb.0.%desc' => 'Trusted Platform Module 2.0, CRB mode' );
	is_deeply(
		$F->collect( os => 'freebsd' ),
		{ firmware => 'uefi', secure_boot => undef, tpm => 1, tpm_version => '2.0' },
		'FreeBSD UEFI, TPM 2.0'
	);
	%sysctls = ( 'machdep.bootmethod' => 'UEFI', 'dev.tpm.0.%desc' => 'Infineon SLB9635 TT 1.2' );
	is( $F->collect( os => 'freebsd' )->{tpm_version}, '1.2', 'FreeBSD TPM 1.2' );
}

done_testing;
