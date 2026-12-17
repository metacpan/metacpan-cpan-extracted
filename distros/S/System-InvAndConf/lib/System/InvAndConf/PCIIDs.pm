package System::InvAndConf::PCIIDs;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Slurp              qw(read_file);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::PCIIDs - pci.ids loading

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where pci.ids is looked for, in order.
# FreeBSD's pci_vendors is the same file.
our @PATHS = qw(
	/usr/share/misc/pci.ids /usr/share/hwdata/pci.ids /usr/share/pci.ids /usr/local/share/pciids/pci.ids
	/usr/share/misc/pci_vendors
);

=head1 SYNOPSIS

    use System::InvAndConf::PCIIDs;

    my $ids  = System::InvAndConf::PCIIDs::load();
    my $name = $ids->{vendors}{8086}{devices}{'15bc'};
    my $card = System::InvAndConf::PCIIDs::subsystem_name( $ids, '1000', '00a5', '1000', '4670' );

=head1 DESCRIPTION

Names for PCI IDs, for systems where the kernel only gives the numbers,
such as Linux, and for subsystems, the card a chip is on, which no OS
names.

=head1 FUNCTIONS

=head2 load

Loads the first C<pci.ids> found in C<@PATHS>, under C<$ROOT> of
L<System::InvAndConf::Util>, and returns it parsed, as
from L</parse>, or if none is found,
C<< { vendors => {}, classes => {} } >>.

    my $ids = load();
    # { vendors => { 8086 => { name => 'Intel Corporation', devices => { ... }, subsystems => { ... } }, ... },
    #   classes => { '02' => { name => 'Network controller', subclasses => { '00' => 'Ethernet controller', ... } }, ... } }

=cut

sub load {
	foreach my $listed_path (@PATHS) {
		my $path = System::InvAndConf::Util::root_path($listed_path);
		next if !-f $path;
		my $text = read_file( $path, err_mode => 'quiet' );
		next if !defined($text);
		return parse($text);
	}

	return { vendors => {}, classes => {} };
} ## end sub load

=head2 parse

Parses the text of a C<pci.ids> file into a hash ref of the below. IDs
are lower case hex.

- vendors :: Vendor IDs to hash refs of C<name>, C<devices>, device IDs
to names, and C<subsystems>, device IDs to hash refs of
C<SUBVENDOR SUBDEVICE> to names.

- classes :: Class IDs to hash refs of C<name> and C<subclasses>,
subclass IDs to names.

    my $ids = parse("8086  Intel Corporation\n\t15bc  Ethernet Connection (7) I219-V\n\t\t17aa 312d  ThinkPad\n");
    # { vendors => { 8086 => { name => 'Intel Corporation', devices => { '15bc' => 'Ethernet Connection (7) I219-V' },
    #   subsystems => { '15bc' => { '17aa 312d' => 'ThinkPad' } } } }, classes => {} }

=cut

sub parse {
	my ($text) = @_;

	my %ids = ( vendors => {}, classes => {} );
	my ( $vendor, $device, $class );
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:#|\z)/;
		if ( $line =~ /\AC ([0-9a-f]{2})\s+(.*)\z/ ) {
			$class                = $1;
			$vendor               = undef;
			$ids{classes}{$class} = { name => $2, subclasses => {} };
		} elsif ( $line =~ /\A([0-9a-f]{4})\s+(.*)\z/ ) {
			$vendor                = $1;
			$device                = undef;
			$class                 = undef;
			$ids{vendors}{$vendor} = { name => $2, devices => {}, subsystems => {} };
		} elsif ( $line =~ /\A\t([0-9a-f]{4})\s+(.*)\z/ && defined($vendor) ) {
			$device = $1;
			$ids{vendors}{$vendor}{devices}{$1} = $2;
		} elsif ( $line =~ /\A\t\t([0-9a-f]{4}) ([0-9a-f]{4})\s+(.*)\z/ && defined($device) ) {
			$ids{vendors}{$vendor}{subsystems}{$device}{ $1 . ' ' . $2 } = $3;
		} elsif ( $line =~ /\A\t([0-9a-f]{2})\s+(.*)\z/ && defined($class) ) {
			$ids{classes}{$class}{subclasses}{$1} = $2;
		} elsif ( $line !~ /\A\t/ ) {
			$vendor = undef;
			$device = undef;
			$class  = undef;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%ids;
} ## end sub parse

=head2 subsystem_name

Returns the name of a subsystem, the card a chip is on, from parsed
C<pci.ids>, or undef if it is not listed.

- ids :: As from L</load> or L</parse>.

- vendor_id, device_id, subvendor_id, subdevice_id :: Four hex digits
each, as from L<System::InvAndConf::PCI::Inventory::PCI>.

    subsystem_name( $ids, '1000', '00a5', '1000', '4670' );    # 'eHBA 9600-16i Tri-Mode Storage Adapter'

=cut

sub subsystem_name {
	my ( $ids, $vendor_id, $device_id, $subvendor_id, $subdevice_id ) = @_;

	return undef if grep { !defined($_) } ( $vendor_id, $device_id, $subvendor_id, $subdevice_id );
	my $subsystems = ( ( $ids->{vendors}{ lc($vendor_id) } // {} )->{subsystems} // {} )->{ lc($device_id) };

	return ( $subsystems // {} )->{ lc($subvendor_id) . ' ' . lc($subdevice_id) };
}

1;
