#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use JSON;
use System::InvAndConf::Storage::Inventory::Enclosures;
use System::InvAndConf::Storage::Inventory::Enclosures::backends::Linux;
use System::InvAndConf::Storage::Inventory::Enclosures::backends::FreeBSD;

my $E = 'System::InvAndConf::Storage::Inventory::Enclosures';
my $L = 'System::InvAndConf::Storage::Inventory::Enclosures::backends::Linux';
my $F = 'System::InvAndConf::Storage::Inventory::Enclosures::backends::FreeBSD';

is( $E->can('enclosure_id')->('0x500605B00AB12345'), '500605b00ab12345', 'enclosure ID' );
is( $E->can('enclosure_id')->('0000000000000000'),   undef,              'zero ID' );
is( $E->can('slot_number')->( undef, 'Slot 07', 8 ), 7,                  'slot from the description' );
is( $E->can('slot_number')->( 3, 'Disk', 5 ),        3,                  'slot as reported' );
is( $E->can('slot_number')->( -1, 'Disk', 5 ),       5,                  'slot from its place' );

# Linux, from a fake sysfs
{
	my $root = tempdir( CLEANUP => 1 );
	my $put  = sub {
		my ( $path, $content ) = @_;
		( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
		make_path($dir);
		open( my $fh, '>', $root . $path ) or die($OS_ERROR);
		print $fh $content;
		close($fh);
	};
	my $enclosure = '/sys/class/enclosure/0:0:8:0';
	$put->( $enclosure . '/id',            "0x500605b00ab12345\n" );
	$put->( $enclosure . '/components',    "3\n" );
	$put->( $enclosure . '/device/vendor', "LSI     \n" );
	$put->( $enclosure . '/device/model',  "SAS3x40         \n" );
	my %slots = (
		'Slot 00' => { slot => 0,  status => 'OK',            fault => 0, locate => 0, disk => 'sdb' },
		'Slot 01' => { slot => 1,  status => 'not installed', fault => 0, locate => 1 },
		'Slot 10' => { slot => 10, status => 'Critical',      fault => 1, locate => 0, disk => 'sdk' },
	);
	foreach my $name ( keys(%slots) ) {
		my $slot = $slots{$name};
		$put->( "$enclosure/$name/$_",   $slot->{$_} . "\n" ) foreach (qw(slot status fault locate));
		$put->( "$enclosure/$name/type", "array device\n" );
		make_path( "$root$enclosure/$name/device/block/" . $slot->{disk} ) if defined( $slot->{disk} );
	}
	make_path( $root . $enclosure . '/power' );

	$put->( '/sys/class/enclosure/0:0:9:0/Disk/status', "OK\n" );
	$put->( '/sys/class/enclosure/0:0:9:0/Disk/slot',   "-1\n" );

	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		$L->collect,
		[
			{
				enclosure      => '0:0:9:0',
				enclosure_name => undef,
				slot           => 0,
				description    => 'Disk',
				device         => undef,
				status         => 'ok',
				fault          => 0,
				locate         => 0,
			},
			{
				enclosure      => '500605b00ab12345',
				enclosure_name => 'LSI SAS3x40',
				slot           => 0,
				description    => 'Slot 00',
				device         => 'sdb',
				status         => 'ok',
				fault          => 0,
				locate         => 0,
			},
			{
				enclosure      => '500605b00ab12345',
				enclosure_name => 'LSI SAS3x40',
				slot           => 1,
				description    => 'Slot 01',
				device         => undef,
				status         => 'not installed',
				fault          => 0,
				locate         => 1,
			},
			{
				enclosure      => '500605b00ab12345',
				enclosure_name => 'LSI SAS3x40',
				slot           => 10,
				description    => 'Slot 10',
				device         => 'sdk',
				status         => 'critical',
				fault          => 1,
				locate         => 0,
			},
		],
		'sysfs enclosure slots, no ID falls back to the name'
	);
}

# FreeBSD, as sesutil --libxo json map gives it
my $element = sub {
	my ( $id, $type, $status, $status_code, $description, $device_names ) = @_;
	return {
		id           => $id,
		type         => $type,
		status       => $status,
		status_code  => $status_code,
		description  => $description,
		device_names => $device_names
	};
};
my $map = {
	sesutil => {
		enclosures => [
			{
				enc      => 'ses0',
				name     => 'LSI SAS3x40 0601',
				id       => '500605b00ab12345',
				elements => [
					$element->( 0, 'Array Device Slot', 'Unsupported', '0x00 0x00 0x00 0x00', 'Drive Slots', '' ),
					$element->( 1, 'Array Device Slot', 'OK',          '0x01 0x00 0x00 0x00', 'Slot 00', 'da0,pass0' ),
					$element->( 2, 'Array Device Slot', 'Not Installed', '0x05 0x00 0x02 0x00', 'Slot 01', '' ),
					$element->( 3, 'Array Device Slot', 'Critical',    '0x02 0x00 0x00 0x20', 'Slot 07', 'pass9,da7' ),
					$element->( 4, 'Power Supply',      'OK',          '0x01 0x00 0x00 0x80', 'PSU 0',   '' ),
				],
			},
			{
				enc      => 'ses1',
				name     => 'AHCI SGPIO Enclosure 2.00 0001',
				id       => '3061686369656d30',
				elements => [
					$element->( 0, 'Array Device Slot', 'Unsupported', '0x00 0x00 0x00 0x00', 'Drive Slots', '' ),
					$element->( 1, 'Array Device Slot', 'OK',          '0x01 0x00 0x00 0x00', 'Slot 00', 'ada0,pass1' ),
				],
			},
		]
	}
};
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(enclosure slot description device status fault locate)} )
		} @{ $F->can('parse_sesutil_map')->($map) }
	],
	[
		'3061686369656d30 0 Slot 00 ada0 ok 0 0',
		'500605b00ab12345 0 Slot 00 da0 ok 0 0',
		'500605b00ab12345 1 Slot 01 - not installed 0 1',
		'500605b00ab12345 7 Slot 07 da7 critical 1 0',
	],
	'sesutil map, overall elements and other types left out, LEDs from the status bytes'
);
is( $F->can('parse_sesutil_map')->($map)->[1]{enclosure_name}, 'LSI SAS3x40 0601', 'enclosure name' );
is_deeply( $F->can('parse_sesutil_map')->(undef), [], 'no output' );
{
	no warnings 'redefine';
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	local *System::InvAndConf::Util::run_command = sub {
		return join( ' ', @_ ) eq 'sesutil --libxo json map' ? JSON->new->encode($map) : undef;
	};
	is_deeply( $F->collect, [], 'no /dev/ses*, no slots' );
	make_path( $root . '/dev' );
	open( my $fh, '>', $root . '/dev/ses0' ) or die($OS_ERROR);
	close($fh);
	is( scalar( @{ $F->collect } ), 4, 'sesutil run with libxo' );
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is( $F->collect, undef, 'sesutil failing' );
}

done_testing;
