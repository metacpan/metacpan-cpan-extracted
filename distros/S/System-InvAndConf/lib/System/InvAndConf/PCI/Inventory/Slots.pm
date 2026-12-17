package System::InvAndConf::PCI::Inventory::Slots;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::PCI::Inventory::Slots - the PCI slots the kernel knows of

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Slot item fields and the sysfs files they are read from, each 0 or 1.
our %FLAG_FILES = (
	card_present => 'adapter',
	power        => 'power',
	latch        => 'latch',
);

=head1 SYNOPSIS

    use System::InvAndConf::PCI::Inventory::Slots;

    my $slots = System::InvAndConf::PCI::Inventory::Slots->collect;
    # [ { name => '12', address => '0000:3d:00', card_present => 1, power => 1, speed => 8, ... } ]

=head1 DESCRIPTION

The PCI slots the kernel knows of, Linux only, from
C</sys/bus/pci/slots/*>. These are the ones the firmware names, or with
PCI hot plug, such as NVMe bays, Thunderbolt, and ExpressCard. The
slots the board lists in SMBIOS, every kind, are
L<System::InvAndConf::Host::Inventory::Slots>. The PCI devices in a
slot have its name as their C<physical_slot>, see
L<System::InvAndConf::PCI::Inventory::PCI>.

Each slot is a hash ref of...

- name :: The slot's name, such as C<12> or C<1-1>.

- address :: The domain, bus, and device of what is in it, such as
C<0000:3d:00>, without the function.

- card_present, power, latch :: 1 or 0, if a card is in it, if it has
power, and if its latch is closed, or undef where the hot plug driver
does not say, as for a slot only named by the firmware.

- speed, speed_max :: The bus speed now and the most it can do, in
GT/s, or undef if not known. The speed now is volatile, as power saving
lowers it.

=head1 METHODS

=head2 collect

Returns an array ref of slots, empty if there are none, or undef on an
OS other than Linux.

Takes...

- os :: As C<$OSNAME>. Default :: C<$OSNAME>

    my $slots = System::InvAndConf::PCI::Inventory::Slots->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if ( $opts{os} // $OSNAME ) ne 'linux';

	my @slots;
	foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path('/sys/bus/pci/slots/*') ) ) ) {
		my %slot    = ( name => basename($dir) );
		my $address = System::InvAndConf::Util::read_text( $dir . '/address' );
		$slot{address} = defined($address) ? lc($address) : undef;
		foreach my $field ( sort( keys(%FLAG_FILES) ) ) {
			my $flag = System::InvAndConf::Util::read_text( $dir . '/' . $FLAG_FILES{$field} );
			$slot{$field} = defined($flag) && $flag =~ /\A[01]\z/ ? $flag + 0 : undef;
		}
		# Such as "8.0 GT/s PCIe", or "Unknown".
		foreach my $speed_field ( [ speed => 'cur_bus_speed' ], [ speed_max => 'max_bus_speed' ] ) {
			my ( $field, $file ) = @{$speed_field};
			my $text = System::InvAndConf::Util::read_text( $dir . '/' . $file ) // '';
			$slot{$field} = $text =~ /\A([0-9]+(?:\.[0-9]+)?) GT\/s/ ? $1 + 0 : undef;
		}
		push( @slots, \%slot );
	} ## end foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path...)))

	return \@slots;
} ## end sub collect

1;
