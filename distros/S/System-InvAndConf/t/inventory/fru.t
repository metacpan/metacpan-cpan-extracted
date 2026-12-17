#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use File::Slurp qw(read_file);
use FindBin     qw($Bin);
use Test::More;
use System::InvAndConf::Host;
use System::InvAndConf::Host::Inventory::FRU;

no warnings 'redefine';

my $F = 'System::InvAndConf::Host::Inventory::FRU';

sub fixture {
	my ($name) = @_;

	return scalar( read_file( $Bin . '/../data/' . $name ) );
}

my $ipmi = System::InvAndConf::Host::Inventory::FRU::parse_ipmi( fixture('ipmitool-fru-print.txt') );
is_deeply(
	$ipmi,
	[
		{
			fru_id       => 0,
			name         => 'Builtin FRU Device',
			kind         => 'board',
			manufacturer => 'Supermicro',
			product      => 'X11SPL-F',
			part_number  => 'SYS-5019P-MR',
			serial       => 'S123456X8A01234',
			version      => '0123456789',
			wattage      => undef,
			source       => 'ipmi',
		},
		{
			fru_id       => 1,
			name         => 'PS1',
			kind         => 'psu',
			manufacturer => 'DELTA',
			product      => 'PWS-706P-1R',
			part_number  => 'PWS-706P-1R',
			serial       => 'P706P1234567890',
			version      => 'REV1.2',
			wattage      => undef,
			source       => 'ipmi',
		},
		{
			fru_id       => 3,
			name         => 'Backplane',
			kind         => 'other',
			manufacturer => 'Supermicro',
			product      => 'BPN-SAS3-815TQ',
			part_number  => 'BPN-SAS3-815TQ',
			serial       => undef,
			version      => undef,
			wattage      => undef,
			source       => 'ipmi',
		},
	],
	'ipmitool, product fields over board ones, fillers undef, not present left out'
);

my $smbios = System::InvAndConf::Host::Inventory::FRU::parse_smbios(
	System::InvAndConf::DMIDecode::parse( fixture('dmidecode-39.txt') ) );
is_deeply(
	$smbios,
	[
		{
			fru_id       => 'PSU1',
			name         => 'PWR SPLY,750W,RDNT,DELTA',
			kind         => 'psu',
			manufacturer => 'DELL',
			product      => 'PWR SPLY,750W,RDNT,DELTA',
			part_number  => '0J1CTPA02',
			serial       => 'CNDED0012345678',
			version      => undef,
			wattage      => 750,
			source       => 'smbios',
		},
		{
			fru_id       => 'PSU',
			name         => 'PSU',
			kind         => 'psu',
			manufacturer => undef,
			product      => 'PSU',
			part_number  => undef,
			serial       => undef,
			version      => undef,
			wattage      => undef,
			source       => 'smbios',
		},
	],
	'SMBIOS, not present left out, the name as the id without a location'
);

# collect, which source is used
my $detected;
my $ipmitool;
my %ipmitool_answer;
my $dmidecode_39;
my @ran;
local *System::InvAndConf::BMC::Detect::detect      = sub { return $detected };
local *System::InvAndConf::Util::find_in_path       = sub { return $_[0] eq 'ipmitool' ? $ipmitool : undef };
local *System::InvAndConf::DMIDecode::run           = sub { push( @ran, 'dmidecode ' . $_[0] ); return $dmidecode_39 };
local *System::InvAndConf::Util::run_command_status = sub {
	my ( $command, @args ) = @_;
	push( @ran, join( ' ', $command, @args ) );
	return @ipmitool_answer{qw(text exit)};
};

$detected     = undef;
$dmidecode_39 = undef;
is( $F->collect, undef, 'nothing to go by, undef' );

$dmidecode_39 = System::InvAndConf::DMIDecode::parse( fixture('dmidecode-39.txt') );
is_deeply( $F->collect, $smbios, 'no BMC, SMBIOS' );

$detected        = { present => 1, device => '/dev/ipmi0' };
$ipmitool        = '/usr/bin/ipmitool';
%ipmitool_answer = ( text => fixture('ipmitool-fru-print.txt'), exit => 1 );
@ran             = ();
is_deeply( $F->collect, $ipmi,                  'a BMC, ipmitool, a non-zero exit with FRUs printed is fine' );
is_deeply( \@ran,       ['ipmitool fru print'], 'and SMBIOS not read' );

%ipmitool_answer = ( text => "FRU Device Description : DIMM_A1 (ID 2)\n Device not present\n", exit => 0 );
is_deeply( $F->collect, $smbios, 'nothing from ipmitool, SMBIOS' );
$dmidecode_39 = undef;
is_deeply( $F->collect, [], 'nothing from either, but ipmitool usable, empty' );

%ipmitool_answer = ( text => '', exit => 1 );
eval { $F->collect };
like( $@, qr/ipmitool fru print failed/, 'ipmitool failing dies' );

$detected = { present => 1, device => undef, reason => 'no IPMI device' };
@ran      = ();
is( $F->collect, undef, 'BMC without its device, ipmitool not run' );
is_deeply( \@ran, ['dmidecode 39'], 'only SMBIOS tried' );

is_deeply( [ map { $_->{key} } @System::InvAndConf::Host::PARTS ], [qw(system fru watchdog slots)], 'a part of host' );

done_testing;
