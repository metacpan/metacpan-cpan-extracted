#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use File::Slurp qw(read_file);
use FindBin     qw($Bin);
use Test::More;
use System::InvAndConf::DMIDecode;
use System::InvAndConf::Memory::Inventory::Arrays;

my $A = 'System::InvAndConf::Memory::Inventory::Arrays';

sub arrays_of {
	my ($fixture) = @_;

	return System::InvAndConf::Memory::Inventory::Arrays::parse_arrays(
		System::InvAndConf::DMIDecode::parse( scalar( read_file( $Bin . '/../data/' . $fixture ) ) ) );
}

is_deeply(
	arrays_of('dmidecode-16-17.txt'),
	[
		{
			array_id         => 0,
			location         => 'System Board Or Motherboard',
			use              => 'System Memory',
			error_correction => 'None',
			max_capacity     => 32 * 1024**3,
			slots            => 4,
			slots_used       => 2,
		}
	],
	'an array, its slots used counted from its memory devices'
);
is_deeply(
	[ @{ arrays_of('dmidecode-16-17-gib.txt')->[0] }{qw(max_capacity slots slots_used)} ],
	[ 128 * 1024**3, 4, 1 ],
	'dmidecode 3.7, GiB'
);

# the second, a Flash one, added to what a board gave
is_deeply(
	[
		map { [ @{$_}{qw(array_id use error_correction max_capacity slots slots_used)} ] }
			@{ arrays_of('dmidecode-16-two.txt') }
	],
	[ [ 0, 'System Memory', 'None', 4 * 1024**3, 2, 0 ], [ 1, 'Flash Memory', undef, 16 * 1024**2, 1, 0 ] ],
	'two arrays numbered in order, Unknown undef, none used without memory devices'
);

{
	no warnings 'redefine';
	my @asked;
	local *System::InvAndConf::DMIDecode::run = sub { push( @asked, $_[0] ); return undef };
	is( $A->collect, undef, 'undef without dmidecode' );
	is_deeply( \@asked, ['16,17'], 'types 16 and 17 asked for at once' );
}

done_testing;
