package System::InvAndConf::PCI::Inventory::PCI::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                 qw(-no_match_vars);
use File::Basename                          qw(basename dirname);
use System::InvAndConf::Util                qw();
use System::InvAndConf::PCIIDs              qw();
use System::InvAndConf::PCI::Inventory::PCI qw();

=head1 NAME

System::InvAndConf::PCI::Inventory::PCI::backends::Linux - Linux PCI devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</sys/bus/pci/devices/*>, with names from C<pci.ids> if found, see
L<System::InvAndConf::PCIIDs>. The IOMMU group is where the device's
C<iommu_group> link points, and the physical slot is the name of the
C</sys/bus/pci/slots/*> entry whose C<address> matches it. The PCIe
link is from its C<current_link_speed>, C<max_link_speed>,
C<current_link_width>, and C<max_link_width>, see
L<System::InvAndConf::PCI::Inventory::PCI/link_fields>. SR-IOV is from
C<sriov_totalvfs> and C<sriov_numvfs>, and a VF's physical function is
where its C<physfn> link points. The NUMA node is from C<numa_node>.

=head1 METHODS

=head2 collect

Returns an array ref of PCI device items.

=cut

sub collect {
	my $pci_ids = System::InvAndConf::PCIIDs::load();

	# Device item fields and the sysfs files they are read from.
	my %sysfs_file_for = (
		vendor_id    => 'vendor',
		device_id    => 'device',
		subvendor_id => 'subsystem_vendor',
		subdevice_id => 'subsystem_device',
		class_code   => 'class',
		revision     => 'revision',
	);

	my $slot_for = physical_slots();

	my @devices;
	foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path('/sys/bus/pci/devices/*') ) ) ) {
		my %device;
		$device{address} = basename($dir);
		foreach my $device_field ( sort( keys(%sysfs_file_for) ) ) {
			my $value = System::InvAndConf::Util::read_text( $dir . '/' . $sysfs_file_for{$device_field} );
			$value =~ s/\A0x//i if defined($value);
			$device{$device_field} = $value;
		}
		my $driver = readlink( $dir . '/driver' );
		$device{driver} = undef;
		if ( defined($driver) ) {
			$device{driver} = basename($driver);
		}
		# SR-IOV, on a physical function, the VFs it can have and has on, and
		# on a VF, where its physfn link points.
		foreach my $sriov_field ( [ sriov_total_vfs => 'sriov_totalvfs' ], [ sriov_vfs => 'sriov_numvfs' ] ) {
			my ( $device_field, $sysfs_file ) = @{$sriov_field};
			my $count = System::InvAndConf::Util::read_text( $dir . '/' . $sysfs_file );
			$device{$device_field} = defined($count) && $count =~ /\A[0-9]+\z/ ? $count + 0 : undef;
		}
		my $physical_function = readlink( $dir . '/physfn' );
		$device{physical_function} = defined($physical_function) ? basename($physical_function) : undef;
		my $iommu_group = readlink( $dir . '/iommu_group' );
		$device{iommu_group} = undef;
		if ( defined($iommu_group) && basename($iommu_group) =~ /\A([0-9]+)\z/ ) {
			$device{iommu_group} = $1 + 0;
		}
		# -1 when the device is tied to no NUMA node, and no file without NUMA
		# in the kernel.
		my $numa_node = System::InvAndConf::Util::read_text( $dir . '/numa_node' );
		$device{numa_node} = defined($numa_node) && $numa_node =~ /\A[0-9]+\z/ ? $numa_node + 0 : undef;
		# Slots are by domain, bus, and device, without the function.
		$device{physical_slot} = undef;
		if ( $device{address} =~ /\A(.+)\.[0-9a-f]\z/i ) {
			$device{physical_slot} = $slot_for->{ lc($1) };
		}

		my $vendor_id = lc( $device{vendor_id} // '' );
		my $device_id = lc( $device{device_id} // '' );
		$device{vendor_name} = $pci_ids->{vendors}{$vendor_id}{name};
		$device{device_name} = $pci_ids->{vendors}{$vendor_id}{devices}{$device_id};
		# The class code is class, subclass, and programming interface, two
		# hex digits each, such as 020000.
		$device{class_name} = undef;
		my $class_code = lc( $device{class_code} // '' );
		if ( $class_code =~ /\A([0-9a-f]{2})([0-9a-f]{2})/ ) {
			my $class      = $1;
			my $subclass   = $2;
			my $class_info = $pci_ids->{classes}{$class};
			if ( defined( $class_info->{subclasses}{$subclass} ) ) {
				$device{class_name} = $class_info->{subclasses}{$subclass};
			} else {
				$device{class_name} = $class_info->{name};
			}
		} ## end if ( $class_code =~ /\A([0-9a-f]{2})([0-9a-f]{2})/)
		# Such as "8.0 GT/s PCIe" and "8", or "Unknown" with no PCIe link.
		my @link_values = map {
			my $text = System::InvAndConf::Util::read_text( $dir . '/' . $_ ) // '';
			$text =~ /\A([0-9]+(?:\.[0-9]+)?)/ ? $1 + 0 : undef
		} qw(current_link_speed max_link_speed current_link_width max_link_width);
		%device = ( %device, %{ System::InvAndConf::PCI::Inventory::PCI::link_fields(@link_values) } );
		$device{raw} = {};

		push( @devices, \%device );
	} ## end foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path...)))

	return \@devices;
} ## end sub collect

=head2 physical_slots

Returns a hash ref of the C<address> of each C</sys/bus/pci/slots/*>
entry, lower cased, such as C<0000:3d:00>, to the slot's name, such as
C<12>. Empty if the firmware names no slots.

    my $slot_for = physical_slots();
    # { '0000:3d:00' => '12' }

=cut

sub physical_slots {
	my %slot_for;
	foreach my $address_file ( glob( System::InvAndConf::Util::root_path('/sys/bus/pci/slots/*/address') ) ) {
		my $address = System::InvAndConf::Util::read_text($address_file);
		next if !defined($address);
		$slot_for{ lc($address) } = basename( dirname($address_file) );
	}

	return \%slot_for;
} ## end sub physical_slots

1;
