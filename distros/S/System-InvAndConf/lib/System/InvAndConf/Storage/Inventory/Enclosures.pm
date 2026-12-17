package System::InvAndConf::Storage::Inventory::Enclosures;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::Enclosures - disk enclosure slots, and which disk is in each

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::Enclosures;

    my $slots = System::InvAndConf::Storage::Inventory::Enclosures->collect;
    # [ { enclosure => '500605b00ab12345', enclosure_name => 'LSI SAS3x40 0601', slot => 7,
    #     description => 'Slot 07', device => 'da7', status => 'ok', fault => 0, locate => 0 } ]

=head1 DESCRIPTION

Collects an array ref of the disk slots of the SES enclosures the host
sees, as hash refs, empty slots included, sorted by enclosure and slot.
Empty with no enclosures.

Which enclosure is the front and which the back is not something the
hardware says, so that is left to whoever reads it, going by the
enclosure's ID.

- enclosure :: The enclosure's logical ID, 16 lower case hex digits,
usually its SAS address, else the OS's name for it, such as C<ses0> or
C<0:0:8:0>.

- enclosure_name :: The vendor and model, or the name it gives itself.

- slot :: The slot number. The one the enclosure reports where it does,
else the number at the end of the description, such as 7 for
C<Slot 07>, else its place among the slots, from 0.

- description :: The enclosure's text for the slot, such as C<Slot 07>.

- device :: The disk in it, such as C<sdc> or C<da7>, or undef if empty.

- status :: The slot status lower cased, such as C<ok>,
C<not installed>, or C<critical>.

- fault, locate :: 1 if the slot's fault or locate light is on, else 0.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::Enclosures::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::Enclosures::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=head1 FUNCTIONS

Shared by the backends.

=head2 enclosure_id

Turns an enclosure's logical ID, with or without C<0x>, into 16 lower
case hex digits. Returns undef for undef, all zeros, or anything else.

    enclosure_id('0x500605B00AB12345');    # '500605b00ab12345'

=cut

sub enclosure_id {
	my ($value) = @_;

	return undef if !defined($value);
	return undef if $value !~ /\A\s*(?:0x)?([0-9a-f]{16})\s*\z/i;
	my $hex = lc($1);
	return undef if $hex =~ /\A0+\z/;

	return $hex;
} ## end sub enclosure_id

=head2 slot_number

Works out a slot's number, from what the enclosure reports if it is a
number of 0 or more, else the digits at the end of its description,
else its place among the enclosure's slots.

- reported :: The slot number the enclosure gave, may be undef.

- description :: The slot's description, may be undef.

- place :: Its place among the enclosure's slots, from 0.

    slot_number( undef, 'Slot 07', 8 );    # 7
    slot_number( 3, 'Disk', 3 );           # 3

=cut

sub slot_number {
	my ( $reported, $description, $place ) = @_;

	return $reported + 0 if defined($reported)    && $reported    =~ /\A[0-9]+\z/;
	return $1 + 0        if defined($description) && $description =~ /([0-9]+)\s*\z/;

	return $place;
}

=head2 sort_slots

Sorts slot items by enclosure and then slot, in place, and returns the
array ref.

    sort_slots($slots);

=cut

sub sort_slots {
	my ($slots) = @_;

	@{$slots} = sort { $a->{enclosure} cmp $b->{enclosure} || $a->{slot} <=> $b->{slot} } @{$slots};

	return $slots;
}

1;
