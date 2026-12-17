package System::InvAndConf::Host::Inventory::Slots;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::DMIDecode qw();

=head1 NAME

System::InvAndConf::Host::Inventory::Slots - the slots on the board, from SMBIOS

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Fields of an SMBIOS type 9 structure that have their own key, by the
# key, the rest going in raw.
our %SLOT_FIELDS = (
	designation     => 'Designation',
	type            => 'Type',
	length          => 'Length',
	slot_id         => 'ID',
	address         => 'Bus Address',
	characteristics => 'Characteristics',
);

# Values vendors fill in for nothing, matched whole, any case. Other is a
# value, saying it is none of the kinds SMBIOS names, so is kept.
my $NOTHING = qr/\A(?:|Not Specified|Not Provided|To Be Filled By O\.E\.M\.|Unknown|N\/A)\z/i;

# The width dmidecode 3.5 and older put at the start of the type, such
# as the x16 of "x16 PCI Express 3 x16", or the 32-bit of "32-bit PCI".
my $TYPE_WIDTH = qr/(?:x[0-9]+|[0-9]+-bit)/;

=head1 SYNOPSIS

    use System::InvAndConf::Host::Inventory::Slots;

    my $slots = System::InvAndConf::Host::Inventory::Slots->collect;
    # [ { designation => 'PCIe Slot 1', type => 'PCI Express 3 x16', width => 'x8', in_use => 1, ... } ]

=head1 DESCRIPTION

The slots the board says it has, SMBIOS type 9 from dmidecode, the same
on Linux and FreeBSD. It needs root. These are every kind of slot, PCIe,
M.2, a media card reader, or a SIM, as the board lists them, so one can
be missing, or listed but not there, and some boards list none. The
slots the kernel's PCI hot plug knows of are
L<System::InvAndConf::PCI::Inventory::Slots>.

Each slot is a hash ref of...

- designation :: The name on the board, such as C<PCIe Slot 1> or
C<SimCard Slot>.

- type :: Such as C<PCI Express 3 x16>, the connector, or C<Other> for
a slot that is none of the kinds SMBIOS names, such as a SIM.

- width :: The lanes or bits wired to it, such as C<x8> or C<32-bit>,
or C<Other>. dmidecode 3.6 on gives it on a C<Data Bus Width> line of
its own, such as C<16x or x16> or C<32 bit>, and older at the start of
C<type>, from where it is moved here. A C<Data Bus Width> that is none
of these is left in C<raw>.

- in_use :: 1 for C<In Use>, 0 for C<Available>, else undef.

- length :: Such as C<Long>, C<Short>, or C<Other>.

- slot_id :: The slot's number in SMBIOS, often the one printed by it.

- address :: The PCI address, C<DDDD:BB:SS.F>, of what is in it or of
the port above it, depending on the board. Undef if the board gives
none, which some give as C<0000:00:00.0>, the host bridge, or with a
segment of C<ffff> or bus of C<ff>.

- characteristics :: Comma separated, such as C<3.3 V is provided,PME
signal is supported>, empty for C<None>, or undef if not given.

- raw :: Every other field dmidecode gave a value for, its name lower
cased with spaces as C<_>, such as C<current_usage>.

Values such as C<Not Specified> and C<Unknown> are undef.

=head1 METHODS

=head2 collect

Returns an array ref of slots, empty if the board lists none, or undef if
dmidecode is not installed or fails.

    my $slots = System::InvAndConf::Host::Inventory::Slots->collect;

=cut

sub collect {
	my $structures = System::InvAndConf::DMIDecode::run(9);
	return undef if !defined($structures);

	return parse_slots($structures);
}

=head1 FUNCTIONS

=head2 parse_slots

Turns structures from L<System::InvAndConf::DMIDecode/parse> into slots,
skipping any not type 9.

    my $slots = parse_slots( System::InvAndConf::DMIDecode::parse($text) );

=cut

sub parse_slots {
	my ($structures) = @_;

	my %used = map { $_ => 1 } ( values(%SLOT_FIELDS), '_type', '_handle' );
	my @slots;
	foreach my $structure ( @{$structures} ) {
		next if $structure->{_type} ne 'System Slot Information';
		my %slot = map {
			my $value = $structure->{ $SLOT_FIELDS{$_} };
			$_ => ( defined($value) && ( ref($value) || $value !~ $NOTHING ) ? $value : undef )
		} keys(%SLOT_FIELDS);

		my $usage = $structure->{'Current Usage'} // '';
		$slot{in_use} = $usage eq 'In Use' ? 1 : $usage eq 'Available' ? 0 : undef;

		# Such as "16x or x16", "32 bit", or "Other".
		my $bus_width = $structure->{'Data Bus Width'} // '';
		$slot{width} = undef;
		if ( $bus_width =~ /\bx([0-9]+)\b/ ) {
			$slot{width} = 'x' . $1;
		} elsif ( $bus_width =~ /\A([0-9]+)[- ]bit\z/ ) {
			$slot{width} = $1 . '-bit';
		} elsif ( $bus_width eq 'Other' ) {
			$slot{width} = 'Other';
		}
		my %used_here = ( %used, 'Data Bus Width' => defined( $slot{width} ) );
		if ( defined( $slot{type} ) && $slot{type} =~ /\A($TYPE_WIDTH) (.+)\z/ ) {
			$slot{width} //= $1;
			$slot{type} = $2;
		}

		# Such as 0000:3b:00.0.
		my $address = lc( $slot{address} // '' );
		$slot{address} = undef;
		if ( $address =~ /\A([0-9a-f]{4}):([0-9a-f]{2}):([0-9a-f]{2}\.[0-7])\z/ ) {
			my ( $segment, $bus, $device ) = ( $1, $2, $3 );
			if ( $segment ne 'ffff' && $bus ne 'ff' && "$bus:$device" ne '00:00.0' ) {
				$slot{address} = $address;
			}
		}

		# A list under it, or None on its line.
		my $characteristics = $slot{characteristics};
		if ( ref($characteristics) eq 'ARRAY' ) {
			$slot{characteristics} = join( ',', @{$characteristics} );
		} elsif ( defined($characteristics) ) {
			$slot{characteristics} = $characteristics eq 'None' ? '' : $characteristics;
		}

		$slot{raw} = {
			map  { ( lc($_) =~ s/\s+/_/gr ) => $structure->{$_} }
			grep { !$used_here{$_} && length( $structure->{$_} ) } keys( %{$structure} )
		};
		push( @slots, \%slot );
	} ## end foreach my $structure ( @{$structures} )

	return \@slots;
} ## end sub parse_slots

1;
