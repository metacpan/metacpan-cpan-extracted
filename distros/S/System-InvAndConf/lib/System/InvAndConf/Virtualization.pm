package System::InvAndConf::Virtualization;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Virtualization - jails, containers, and hosted VMs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	oslvms => {
		path    => 'virtualization.oslvms',
		partial => { by => 'kind', path => 'virtualization.oslvms_unread' },
		find    => [qw(image_digest ip_addresses)],
		fields  => {
			name         => 'text',
			kind         => 'text',
			runtime_id   => 'text',
			hostname     => 'text',
			path         => 'text',
			os_release   => 'text',
			image        => 'text',
			image_digest => 'hex_digest',
			ip_addresses => 'list',
			managed_by   => 'text',
			running      => 'boolean',
		},
		key => [qw(kind name)],
	},
	virtual_machines => {
		path   => 'virtualization.virtual_machines',
		find   => [qw(uuid mac_addresses pci_devices)],
		fields => {
			name          => 'text',
			kind          => 'text',
			hypervisor    => 'text',
			uuid          => 'str',
			vcpus         => 'bigint',
			memory        => 'bigint',
			mac_addresses => 'list',
			disks         => 'text',
			pci_devices   => 'list',
			managed_by    => 'text',
			running       => 'boolean',
			autostart     => 'boolean',
		},
		key => [qw(kind name)],
	},
	vm_disks => {
		path   => 'virtualization.vm_disks',
		find   => ['source'],
		fields => {
			vm       => 'text',
			kind     => 'text',
			target   => 'text',
			source   => 'text',
			format   => 'text',
			bus      => 'text',
			size     => 'bigint',
			readonly => 'boolean',
		},
		key => [qw(kind vm target)],
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = (
	{
		keys   => [qw(oslvms oslvms_unread oslvms_unread_errors)],
		module => 'System::InvAndConf::Virtualization::Inventory::OSLVMs'
	},
	{ key => 'virtual_machines', module => 'System::InvAndConf::Virtualization::Inventory::VirtualMachines' },
	{
		key    => 'vm_disks',
		module => 'System::InvAndConf::Virtualization::Inventory::VirtualMachines',
		method => 'collect_disks'
	},
);

=head1 SYNOPSIS

    use System::InvAndConf::Virtualization;

    my $virtualization = System::InvAndConf::Virtualization->collect;
    # { oslvms => [ ... ], virtual_machines => [ ... ], vm_disks => [ ... ] }

=head1 DESCRIPTION

The entry point of the virtualization area, C<virtualization> in the
report of
L<System::InvAndConf/collect>. The area only reads, so has no C<Config>.

The parts are...

- oslvms :: L<System::InvAndConf::Virtualization::Inventory::OSLVMs>,
jails and containers. With C<oslvms_unread>, the kinds that could not be read,
and C<oslvms_unread_errors>, why.

- virtual_machines ::
L<System::InvAndConf::Virtualization::Inventory::VirtualMachines>,
hosted VMs.

- vm_disks ::
L<System::InvAndConf::Virtualization::Inventory::VirtualMachines/collect_disks>,
the disks of the hosted VMs, from C<virtual_machines> when collected
with it.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>, which collects the
parts and returns the area's tree. It takes such options as C<want>
and C<os>.

    my $virtualization = System::InvAndConf::Virtualization->collect( want => ['virtualization.oslvms'] );

=cut

1;
