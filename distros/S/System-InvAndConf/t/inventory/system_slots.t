#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use File::Slurp qw(read_file);
use FindBin     qw($Bin);
use Test::More;
use System::InvAndConf::DMIDecode;
use System::InvAndConf::Host::Inventory::Slots;

my $S = 'System::InvAndConf::Host::Inventory::Slots';

sub slots_of {
	my ($fixture) = @_;

	return System::InvAndConf::Host::Inventory::Slots::parse_slots(
		System::InvAndConf::DMIDecode::parse( scalar( read_file( $Bin . '/../data/' . $fixture ) ) ) );
}

# By designation, type width in_use length slot_id address.
my $summary = sub {
	my ($fixture) = @_;
	return [ map { [ @{$_}{qw(designation type width in_use length slot_id address)} ] } @{ slots_of($fixture) } ];
};

# dmidecode 3.7, the width as "16x or x16" and "32 bit", and a structure
# with no blank line before the next, as copied output can lose
is_deeply(
	$summary->('dmidecode-9-intel.txt'),
	[
		[ 'J6B2', 'PCI Express', 'x16',    1, 'Long',  '0', '0000:00:01.0' ],
		[ 'J6B1', 'PCI Express', 'x1',     1, 'Short', '1', '0000:00:1c.3' ],
		[ 'J6D1', 'PCI Express', 'x1',     1, 'Short', '2', '0000:00:1c.4' ],
		[ 'J7B1', 'PCI Express', 'x1',     1, 'Short', '3', '0000:00:1c.5' ],
		[ 'J8B4', 'PCI Express', 'x1',     1, 'Short', '4', '0000:00:1c.6' ],
		[ 'J8D1', 'PCI Express', 'x1',     1, 'Short', '5', '0000:00:1c.7' ],
		[ 'J8B3', 'PCI',         '32-bit', 1, 'Short', '6', '0000:00:1e.0' ],
	],
	'dmidecode 3.7, widths from Data Bus Width, a missing blank line'
);
my $first = slots_of('dmidecode-9-intel.txt')->[0];
is( $first->{characteristics}, '3.3 V is provided,Opening is shared,PME signal is supported', 'characteristics' );
is_deeply( $first->{raw}, { current_usage => 'In Use' }, 'Data Bus Width not in raw once it is the width' );

is_deeply(
	$summary->('dmidecode-9-amd.txt'),
	[
		[ 'PCIE1', 'PCI Express x8', 'x8', 1, 'Short', '1',  '0000:00:01.1' ],
		[ 'J3502', 'PCI Express x4', 'x4', 0, 'Short', '0',  '0000:00:1f.7' ],
		[ 'PCIE4', 'PCI Express x4', 'x4', 1, 'Short', '6',  '0000:00:02.1' ],
		[ 'PCIE3', 'PCI Express x4', 'x4', 0, 'Short', '54', '0000:00:1f.7' ],
	],
	'dmidecode 3.7, SMBIOS 3.5, the connector in the type'
);

# dmidecode 3.5, the width at the start of the type and no Data Bus Width
is_deeply(
	$summary->('dmidecode-9-3.5.txt'),
	[
		[ 'M.2 PCI-E 3.0 X4',    'M.2 Socket 1-DP',   'x4',  0, 'Long', undef, '0000:01:00.0' ],
		[ 'SLOT7 PCI-E 3.0 X16', 'PCI Express 3 x16', 'x16', 1, 'Long', '1',   '0000:05:00.0' ],
	],
	'dmidecode 3.5, the width moved from the type, no ID'
);

is_deeply(
	$summary->('dmidecode-9-ffff.txt'),
	[ [ 'PCIE1', 'PCI Express', 'x4', 1, 'Short', '0', undef ] ],
	'a ffff segment as no address'
);
is_deeply( slots_of('dmidecode-9-ffff.txt')->[0]{raw}, { current_usage => 'In Use' }, 'raw, the rest' );
my $odd = System::InvAndConf::Host::Inventory::Slots::parse_slots(
	[ { _type => 'System Slot Information', Designation => 'X', 'Data Bus Width' => 'Wide' } ] );
is_deeply(
	[ $odd->[0]{width}, $odd->[0]{raw}{data_bus_width} ],
	[ undef,            'Wide' ],
	'a width it can not read kept in raw'
);

# a laptop's, the width on its own line, slots that are not PCI, and the
# host bridge as their address
is_deeply(
	slots_of('dmidecode-9-laptop.txt'),
	[
		{
			designation     => 'Media Card Slot',
			type            => 'Other',
			width           => 'Other',
			in_use          => 0,
			length          => 'Other',
			slot_id         => undef,
			address         => undef,
			characteristics => 'Hot-plug devices are supported',
			raw             => { current_usage => 'Available' },
		},
		{
			designation     => 'SimCard Slot',
			type            => 'Other',
			width           => 'Other',
			in_use          => 0,
			length          => 'Other',
			slot_id         => undef,
			address         => undef,
			characteristics => '',
			raw             => { current_usage => 'Available' },
		},
	],
	'laptop, width on its own line, 0000:00:00.0 undef, None as no characteristics'
);
is_deeply( System::InvAndConf::Host::Inventory::Slots::parse_slots( [] ), [], 'a board listing none' );

{
	no warnings 'redefine';
	local *System::InvAndConf::DMIDecode::run = sub { return undef };
	is( $S->collect, undef, 'undef without dmidecode' );
	local *System::InvAndConf::DMIDecode::run = sub { return [ { _type => 'OEM Strings' } ] };
	is_deeply( $S->collect, [], 'empty with no type 9' );
}

done_testing;
