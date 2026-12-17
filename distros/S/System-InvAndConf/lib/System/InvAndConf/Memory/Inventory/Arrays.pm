package System::InvAndConf::Memory::Inventory::Arrays;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::DMIDecode qw();
use System::InvAndConf::Util      qw();

=head1 NAME

System::InvAndConf::Memory::Inventory::Arrays - the memory arrays of the board, their ECC, most memory, and slots

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Values vendors fill in for nothing, matched whole, any case.
my $NOTHING = qr/\A(?:|Not Specified|Not Provided|To Be Filled By O\.E\.M\.|Unknown|N\/A)\z/i;

=head1 SYNOPSIS

    use System::InvAndConf::Memory::Inventory::Arrays;

    my $arrays = System::InvAndConf::Memory::Inventory::Arrays->collect;
    # [ { array_id => 0, use => 'System Memory', error_correction => 'Multi-bit ECC', slots => 24, slots_used => 12, ... } ]

=head1 DESCRIPTION

The memory arrays the board lists, SMBIOS type 16, with the memory
devices of type 17 counted against them, from C<dmidecode -t 16,17>,
the same on Linux and FreeBSD. It needs root. A server with more than
one socket often has an array for each. The modules in them are
L<System::InvAndConf::Memory::Inventory::Memory>.

Each array is a hash ref of...

- array_id :: Its number, in the order dmidecode gives them, from 0, as
a board's arrays can be the same in all else.

- location :: Such as C<System Board Or Motherboard>.

- use :: Such as C<System Memory>, or C<Flash Memory> for the one some
laptops list for the BIOS chip.

- error_correction :: Such as C<None>, C<Single-bit ECC>, or
C<Multi-bit ECC>.

- max_capacity :: The most memory it takes, in bytes, as the board says,
which on some boards is less than is in it.

- slots :: The memory slots it has.

- slots_used :: Those with a module in them, the type 17 devices of the
array with a size.

Values such as C<Not Specified> and C<Unknown> are undef.

=head1 METHODS

=head2 collect

Returns an array ref of arrays, empty if the board lists none, or undef
if dmidecode is not installed or fails.

    my $arrays = System::InvAndConf::Memory::Inventory::Arrays->collect;

=cut

sub collect {
	my $structures = System::InvAndConf::DMIDecode::run('16,17');
	return undef if !defined($structures);

	return parse_arrays($structures);
}

=head1 FUNCTIONS

=head2 parse_arrays

Turns structures from L<System::InvAndConf::DMIDecode/parse> into
arrays, counting the memory devices with a size against the array whose
handle is their C<Array Handle>. Structures of other types are skipped.

    my $arrays = parse_arrays( System::InvAndConf::DMIDecode::parse($text) );

=cut

sub parse_arrays {
	my ($structures) = @_;

	my %used_by_handle;
	foreach my $device ( grep { $_->{_type} eq 'Memory Device' } @{$structures} ) {
		next if !defined( System::InvAndConf::Util::size_bytes( $device->{Size} ) );
		$used_by_handle{ lc( $device->{'Array Handle'} // '' ) }++;
	}

	my @arrays;
	foreach my $structure ( grep { $_->{_type} eq 'Physical Memory Array' } @{$structures} ) {
		my %text = map {
			my $value = $structure->{$_};
			$_ => ( defined($value) && $value !~ $NOTHING ? $value : undef )
		} ( 'Location', 'Use', 'Error Correction Type', 'Number Of Devices' );
		my $handle = lc( $structure->{_handle} // '' );
		push(
			@arrays,
			{
				array_id         => scalar(@arrays),
				location         => $text{Location},
				use              => $text{Use},
				error_correction => $text{'Error Correction Type'},
				max_capacity     => System::InvAndConf::Util::size_bytes( $structure->{'Maximum Capacity'} ),
				slots            => ( $text{'Number Of Devices'} // '' ) =~ /\A([0-9]+)\z/ ? $1 + 0 : undef,
				slots_used       => $handle eq '' ? undef : $used_by_handle{$handle} // 0,
			}
		);
	} ## end foreach my $structure ( grep { $_->{_type} eq 'Physical Memory Array'...})

	return \@arrays;
} ## end sub parse_arrays

1;
