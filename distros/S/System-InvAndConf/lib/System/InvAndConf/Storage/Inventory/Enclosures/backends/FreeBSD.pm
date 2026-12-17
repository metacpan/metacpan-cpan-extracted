package System::InvAndConf::Storage::Inventory::Enclosures::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                            qw(-no_match_vars);
use System::InvAndConf::Util                           qw();
use System::InvAndConf::Storage::Inventory::Enclosures qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Enclosures::backends::FreeBSD - FreeBSD disk enclosure slots

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The element types that hold disks.
our %DISK_TYPES = ( 'Array Device Slot' => 1, 'Device Slot' => 1 );

=head1 DESCRIPTION

C<sesutil --libxo json map>, see L</parse_sesutil_map>. Empty if there
are no C</dev/ses*> devices.

=head1 METHODS

=head2 collect

Returns an array ref of slot items, see L<System::InvAndConf::Storage::Inventory::Enclosures>,
or undef if sesutil fails with enclosures there.

=cut

sub collect {
	# In list context, as a scalar glob is an iterator that gives undef every other call.
	my @devices = glob( System::InvAndConf::Util::root_path('/dev/ses*') );
	return [] if !@devices;

	my $data = System::InvAndConf::Util::libxo_json( 'sesutil', 'map' );
	return undef if !defined($data);

	return parse_sesutil_map($data);
}

=head2 parse_sesutil_map

Turns the decoded C<sesutil --libxo json map> output into slot items.
It has a C<sesutil.enclosures> array of C<enc>, the device such as
C<ses0>, C<name>, C<id>, and C<elements>, each with C<type>,
C<status>, C<status_code>, C<description>, and C<device_names>, such
as C<da0,pass0>. Only the disk slot types are kept.

The LEDs come from C<status_code>, the four SES status bytes, the
locate one being bit 0x02 of the third and the fault one bit 0x20 of
the fourth. sesutil also gives them as C<led> in C<extra_status>, but
with both on that key is there twice and JSON keeps only the last.

The first element of each type is its overall element, which is not a
slot, so is left out. It is kept if a disk is in it, or if its status is
not C<Unsupported> and its description ends in a number.

    my $slots = parse_sesutil_map( { sesutil => { enclosures => [ { enc => 'ses0', elements => [ ... ] } ] } } );

=cut

sub parse_sesutil_map {
	my ($data) = @_;

	my $enclosures = ref($data) eq 'HASH' && ref( $data->{sesutil} ) eq 'HASH' ? $data->{sesutil}{enclosures} : undef;
	return [] if ref($enclosures) ne 'ARRAY';

	my @slots;
	foreach my $enclosure ( grep { ref($_) eq 'HASH' } @{$enclosures} ) {
		my $device = $enclosure->{enc} // '';
		my $name   = defined( $enclosure->{name} ) && $enclosure->{name} =~ /\S/ ? $enclosure->{name} : undef;
		my $id     = System::InvAndConf::Storage::Inventory::Enclosures::enclosure_id( $enclosure->{id} );
		my $elements = ref( $enclosure->{elements} ) eq 'ARRAY' ? $enclosure->{elements} : [];
		my $last_type = '';
		my $place     = 0;
		foreach my $element ( grep { ref($_) eq 'HASH' } @{$elements} ) {
			my $type          = $element->{type} // '';
			my $first_of_type = $type ne $last_type;
			$last_type = $type;
			next if !$DISK_TYPES{$type};

			my $description = defined( $element->{description} ) && $element->{description} ne ''
				? $element->{description}
				: undef;
			my ($disk) = grep { $_ ne '' && !/\A(?:pass|ses)[0-9]+\z/ } split( /[\s,]+/, $element->{device_names} // '' );
			my $status = defined( $element->{status} ) && $element->{status} ne '' ? lc( $element->{status} ) : undef;
			if ( $first_of_type && !defined($disk) ) {
				next if ( $status // '' ) eq 'unsupported' || ( $description // '' ) !~ /[0-9]\s*\z/;
			}
			my @status_bytes = map { hex($_) } ( $element->{status_code} // '' ) =~ /0x([0-9a-f]{2})/gi;
			push(
				@slots,
				{
					enclosure      => $id // $device,
					enclosure_name => $name,
					slot           => System::InvAndConf::Storage::Inventory::Enclosures::slot_number(
						undef, $description, $place++
					),
					description => $description,
					device      => $disk,
					status      => $status,
					fault       => ( ( $status_bytes[3] // 0 ) & 0x20 ? 1 : 0 ),
					locate      => ( ( $status_bytes[2] // 0 ) & 0x02 ? 1 : 0 ),
				}
			);
		} ## end foreach my $element ( grep { ref($_) eq 'HASH' } @{$elements} )
	} ## end foreach my $enclosure ( grep { ref($_) eq 'HASH' } @{$enclosures} )

	return System::InvAndConf::Storage::Inventory::Enclosures::sort_slots( \@slots );
} ## end sub parse_sesutil_map

1;
