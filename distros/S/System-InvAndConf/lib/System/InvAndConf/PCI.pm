package System::InvAndConf::PCI;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::PCI - PCI devices and slots

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	pci_devices => {
		path   => 'pci.devices',
		fields => {
			address           => 'str',
			vendor_id         => 'hex',
			device_id         => 'hex',
			subvendor_id      => 'hex',
			subdevice_id      => 'hex',
			class_code        => 'hex',
			vendor_name       => 'str',
			device_name       => 'str',
			class_name        => 'str',
			revision          => 'hex',
			driver            => 'str',
			iommu_group       => 'bigint',
			physical_slot     => 'text',
			held_by           => 'text',
			link_speed        => 'double precision',
			link_speed_max    => 'double precision',
			link_width        => 'bigint',
			link_width_max    => 'bigint',
			sriov_total_vfs   => 'bigint',
			sriov_vfs         => 'bigint',
			physical_function => 'str',
			numa_node         => 'bigint',
		},
		# Power saving drops the link speed and width of idle devices, and a
		# GPU asleep, as laptops put theirs, gives none of them.
		volatile => [qw(link_speed link_speed_max link_width link_width_max)],
		key      => ['address'],
	},
	pci_slots => {
		path   => 'pci.slots',
		fields => {
			name         => 'str',
			address      => 'str',
			card_present => 'boolean',
			power        => 'boolean',
			latch        => 'boolean',
			speed        => 'double precision',
			speed_max    => 'double precision',
		},
		# Power saving lowers the bus speed of an idle slot.
		volatile => ['speed'],
		key      => ['name'],
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = (
	{ key => 'devices', module => 'System::InvAndConf::PCI::Inventory::PCI' },
	{ key => 'slots',   module => 'System::InvAndConf::PCI::Inventory::Slots' },
);

=head1 SYNOPSIS

    use System::InvAndConf::PCI;

    my $pci = System::InvAndConf::PCI->collect;
    # { devices => [ ... ], slots => [ ... ] }

=head1 DESCRIPTION

The entry point of the PCI area, C<pci> in the report of
L<System::InvAndConf/collect>. The area only reads, so has no C<Config>
yet.

The parts are...

- devices :: L<System::InvAndConf::PCI::Inventory::PCI>, PCI devices.

- slots :: L<System::InvAndConf::PCI::Inventory::Slots>, the PCI slots
the kernel knows of, Linux only.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>, which collects the
parts and returns the area's tree. It takes such options as C<want>
and C<os>.

    my $pci = System::InvAndConf::PCI->collect( want => ['pci.devices'] );

=cut

1;
