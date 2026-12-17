package System::InvAndConf::PCI::Inventory::PCI;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::PCI::Inventory::PCI - PCI devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::PCI::Inventory::PCI;

    my $devices = System::InvAndConf::PCI::Inventory::PCI->collect;

=head1 DESCRIPTION

Collects an array ref of PCI devices, as hash refs. IDs are lower case
hex without C<0x>.

- address :: C<DDDD:BB:SS.F>, such as C<0000:00:1f.6>, on every OS.

- vendor_id, device_id, subvendor_id, subdevice_id :: Four digits.

- class_code :: Six digits, class, subclass, and interface.

- revision :: Two digits.

- driver :: The driver attached, such as C<em> or C<e1000e>, or undef.
C<vfio-pci> on Linux or C<ppt> on FreeBSD means it is set aside for
passing through to a VM.

- iommu_group :: Linux only, the IOMMU group number, or undef without an
IOMMU. The devices in a group can only be passed through together.

- physical_slot :: Linux only, the name the firmware gives the slot the
device is in, such as C<12>, which for an NVMe drive is often its bay.
Undef if the firmware names none.

- link_speed, link_speed_max :: The PCIe link's speed now and the most
the device can do, in GT/s, such as C<8> for PCIe 3. Undef for a device
with no PCIe link, or asleep. The speed now is undef while the link is
down.

- link_width, link_width_max :: Its lanes now and the most it can use,
such as C<4> and C<8> for a x8 card in a x4 slot. The width now is C<0>
while the link is down, as for an empty slot's port. A link below its
most can be power saving, or a card in the wrong slot or not seated
right. All four are volatile, as power saving changes the ones now, and
a device asleep, such as a laptop's GPU, gives none.

- sriov_total_vfs, sriov_vfs :: For an SR-IOV physical function, the
most VFs it can have, and how many are on now. Undef for a device
without SR-IOV.

- physical_function :: For a VF, the address of its physical function,
else undef.

- numa_node :: The NUMA node the device is attached to, such as C<0>.
Undef if it is tied to none, the kernel has no NUMA, or on FreeBSD, it
has no driver.

- vendor_name, device_name, class_name :: Names, if known. On Linux
these come from C<pci.ids>.

- raw :: Hash ref of extras, such as C<device>, the unit such as
C<em0>, on FreeBSD.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::PCI::Inventory::PCI::backends::FreeBSD>

- Linux :: L<System::InvAndConf::PCI::Inventory::PCI::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=cut

# The lane counts a PCIe link can have. Linux gives 63 or 255 for a
# device asleep or with no PCIe link.
our %LINK_WIDTHS = map { $_ => 1 } qw(1 2 4 8 12 16 32);

=head1 FUNCTIONS

=head2 link_fields

Returns a hash ref of C<link_speed>, C<link_speed_max>, C<link_width>,
and C<link_width_max>, from what a backend read, with those that say
nothing made undef...

- A width not in C<%LINK_WIDTHS> is undef, except for a width now of C<0>,
the link being down. Without a most width, there is no link, so the
width now is undef too.

- A speed of C<0> is undef, as is the speed now of a link that is down,
as Linux still gives the slowest speed for one.

Takes the speed now and the most, in GT/s, and the width now and the
most, in lanes, each a number or undef.

    link_fields( 8, 8, 4, 8 );
    # { link_speed => 8, link_speed_max => 8, link_width => 4, link_width_max => 8 }
    link_fields( 2.5, 5, 0, 1 );
    # { link_speed => undef, link_speed_max => 5, link_width => 0, link_width_max => 1 }
    link_fields( undef, 8, 63, 63 );
    # { link_speed => undef, link_speed_max => 8, link_width => undef, link_width_max => undef }
    link_fields( undef, undef, 0, 255 );
    # { link_speed => undef, link_speed_max => undef, link_width => undef, link_width_max => undef }

=cut

sub link_fields {
	my ( $speed, $speed_max, $width, $width_max ) = @_;

	my %link = (
		link_speed     => $speed,
		link_speed_max => $speed_max,
		link_width     => $width,
		link_width_max => $width_max,
	);
	foreach my $field (qw(link_width link_width_max)) {
		my $lanes = $link{$field};
		next if !defined($lanes) || $LINK_WIDTHS{$lanes};
		next if $field eq 'link_width' && $lanes == 0;
		$link{$field} = undef;
	}
	$link{link_width} = undef if !defined( $link{link_width_max} );
	foreach my $field (qw(link_speed link_speed_max)) {
		$link{$field} = undef if defined( $link{$field} ) && $link{$field} == 0;
	}
	$link{link_speed} = undef if defined( $link{link_width} ) && $link{link_width} == 0;

	return \%link;
} ## end sub link_fields

1;
