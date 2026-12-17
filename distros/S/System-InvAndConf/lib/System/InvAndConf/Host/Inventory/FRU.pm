package System::InvAndConf::Host::Inventory::FRU;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Util          qw();
use System::InvAndConf::DMIDecode     qw();
use System::InvAndConf::BMC::Detect   qw();
use System::InvAndConf::BMC::IPMItool qw();

=head1 NAME

System::InvAndConf::Host::Inventory::FRU - replaceable parts, such as power supplies and backplanes, from IPMI or SMBIOS

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Values vendors fill in for nothing, matched whole, any case.
my $NOTHING = qr/\A(?:|Not Specified|To Be Filled By O\.E\.M\.|Unknown|N\/A)\z/i;

=head1 SYNOPSIS

    use System::InvAndConf::Host::Inventory::FRU;

    my $fru = System::InvAndConf::Host::Inventory::FRU->collect;
    # [ { fru_id => '1', name => 'PS1', kind => 'psu', manufacturer => 'DELTA', ... } ]

=head1 DESCRIPTION

The parts of a machine with FRU data, read in band from the BMC with
C<ipmitool fru print>, or without a BMC, the power supplies of SMBIOS
type 39 from dmidecode. Both need root.

Each part is a hash ref of...

- fru_id :: The IPMI FRU ID, or for SMBIOS, its C<Location>, else C<Name>.

- name :: The IPMI C<FRU Device Description> without its C<(ID n)>, or
the SMBIOS C<Name>.

- kind :: C<psu> for a power supply, C<board> for IPMI FRU 0, the
board, or C<other>. Every SMBIOS part is a C<psu>, and an IPMI one is if
its name has C<PSU>, C<PWS>, or C<Power Supply> in it, or starts with
C<PS> and a number.

- manufacturer :: C<Product Manufacturer>, else C<Board Mfg>, or the
SMBIOS C<Manufacturer>.

- product :: C<Product Name>, else C<Board Product>, or the SMBIOS
C<Name>.

- part_number :: C<Product Part Number>, else C<Board Part Number>, or
the SMBIOS C<Model Part Number>.

- serial :: C<Product Serial>, else C<Board Serial>, or the SMBIOS
C<Serial Number>.

- version :: C<Product Version>, else C<Board Version>, or the SMBIOS
C<Revision>.

- wattage :: The SMBIOS C<Max Power Capacity> in watts, else undef.

- source :: C<ipmi> or C<smbios>.

Values such as C<Not Specified>, C<To Be Filled By O.E.M.>, and
C<Unknown> are undef.

=head1 METHODS

=head2 collect

Returns the array ref of parts, empty if there is a source but nothing
in it. IPMI is used if L<System::InvAndConf::BMC::Detect/detect> finds a
BMC with its device there and ipmitool is installed. If it gives
nothing, SMBIOS is used. Returns undef if neither can be used. Dies if
ipmitool fails.

Takes...

- timeout :: Seconds ipmitool may take. Default :: 30

- os :: As C<$OSNAME>, see L<System::InvAndConf::BMC::Detect/detect>.

    my $fru = System::InvAndConf::Host::Inventory::FRU->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $detected = System::InvAndConf::BMC::Detect::detect(%opts);
	my $ipmi_usable
		= defined($detected)
		&& $detected->{present}
		&& defined( $detected->{device} )
		&& defined( System::InvAndConf::Util::find_in_path('ipmitool') );

	if ($ipmi_usable) {
		local $System::InvAndConf::Util::TIMEOUT = $opts{timeout} // 30;
		my ( $text, $exit ) = System::InvAndConf::Util::run_command_status( 'ipmitool', 'fru', 'print' );
		# It exits non-zero if any FRU could not be read, even with the
		# rest printed.
		if ( !defined($text) || ( $exit != 0 && $text !~ /^FRU Device Description/m ) ) {
			die("ipmitool fru print failed\n");
		}
		my $parts = parse_ipmi($text);
		return $parts if @{$parts};
	} ## end if ($ipmi_usable)

	my $structures = System::InvAndConf::DMIDecode::run(39);
	if ( !defined($structures) ) {
		return [] if $ipmi_usable;
		return undef;
	}

	return parse_smbios($structures);
} ## end sub collect

=head1 FUNCTIONS

=head2 parse_ipmi

Turns the text of C<ipmitool fru print> into parts. FRUs that are not
present, or have no fields, are left out.

    my $parts = parse_ipmi($text);
    # [ { fru_id => '0', name => 'Builtin FRU Device', kind => 'board', source => 'ipmi', ... } ]

=cut

sub parse_ipmi {
	my ($text) = @_;

	my @parts;
	foreach my $block ( split( /^(?=FRU Device Description)/m, $text // '' ) ) {
		next if $block !~ /\AFRU Device Description\s*:\s*(.*?)\s*\(ID\s+([0-9]+)\)/;
		my ( $name, $id ) = ( $1, $2 );
		my $fields = System::InvAndConf::BMC::IPMItool::parse_fields($block);
		delete( $fields->{'FRU Device Description'} );
		next if !%{$fields};

		# The product's field if it says something, else the board's.
		my $either = sub {
			my ( $product_field, $board_field ) = @_;
			return _value( $fields->{$product_field} ) // _value( $fields->{$board_field} );
		};

		my $kind = 'other';
		if ( $id == 0 ) {
			$kind = 'board';
		} elsif ( $name =~ /\b(?:PSU|PWS|Power Supply)|\APS\s*[0-9]+\b/i ) {
			$kind = 'psu';
		}
		push(
			@parts,
			{
				fru_id       => $id,
				name         => $name,
				kind         => $kind,
				manufacturer => $either->( 'Product Manufacturer', 'Board Mfg' ),
				product      => $either->( 'Product Name',         'Board Product' ),
				part_number  => $either->( 'Product Part Number',  'Board Part Number' ),
				serial       => $either->( 'Product Serial',       'Board Serial' ),
				version      => $either->( 'Product Version',      'Board Version' ),
				wattage      => undef,
				source       => 'ipmi',
			}
		);
	} ## end foreach my $block ( split( /^(?=FRU Device Description)/m...))

	return \@parts;
} ## end sub parse_ipmi

=head2 parse_smbios

Turns parsed SMBIOS structures, as from
L<System::InvAndConf::DMIDecode/parse>, into parts, one per
C<System Power Supply> that is present.

    my $parts = parse_smbios( System::InvAndConf::DMIDecode::parse($text) );
    # [ { fru_id => 'PSU1', name => 'PWR SPLY,750W', kind => 'psu', wattage => 750, source => 'smbios', ... } ]

=cut

sub parse_smbios {
	my ($structures) = @_;

	my @parts;
	foreach my $structure ( @{ $structures // [] } ) {
		next if $structure->{_type} ne 'System Power Supply';
		next if ( $structure->{Status} // '' ) =~ /\ANot (?:Present|Installed)/i;
		my $wattage;
		if ( ( $structure->{'Max Power Capacity'} // '' ) =~ /\A([0-9]+)\s*W\z/ ) {
			$wattage = $1 + 0;
		}
		my $name = _value( $structure->{Name} );
		push(
			@parts,
			{
				fru_id       => _value( $structure->{Location} ) // $name,
				name         => $name,
				kind         => 'psu',
				manufacturer => _value( $structure->{Manufacturer} ),
				product      => $name,
				part_number  => _value( $structure->{'Model Part Number'} ),
				serial       => _value( $structure->{'Serial Number'} ),
				version      => _value( $structure->{Revision} ),
				wattage      => $wattage,
				source       => 'smbios',
			}
		);
	} ## end foreach my $structure ( @{ $structures // [] } )

	return \@parts;
} ## end sub parse_smbios

# _value
#
# Cleans up an FRU field, as vendors fill in words for nothing.
#
# Args...
#   - value :: The value as parsed, or undef.
#
# Returns the value with spaces trimmed, or undef if it is undef or a
# filler such as 'Not Specified', 'To Be Filled By O.E.M.', or 'Unknown'.
#
# Example...
#   _value('Not Specified');    # undef
#   _value(' DELTA ');          # 'DELTA'
sub _value {
	my ($value) = @_;

	return undef if !defined($value);
	$value =~ s/\A\s+|\s+\z//g;
	return undef if $value =~ $NOTHING;

	return $value;
}

1;
