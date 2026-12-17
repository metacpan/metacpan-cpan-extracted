package System::InvAndConf::Firmware;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Firmware - firmware and driver versions of devices, the BIOS, and the BMC

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	firmware => {
		index  => ['firmware'],
		path   => 'firmware.devices',
		find   => [qw(firmware driver_version)],
		fields => {
			kind           => 'text',
			device         => 'text',
			pci_address    => 'text',
			vendor         => 'text',
			model          => 'text',
			driver         => 'text',
			driver_version => 'text',
			firmware       => 'text',
		},
		key => [qw(kind device)],
		max => 1024,
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = ( { key => 'devices', module => 'System::InvAndConf::Firmware::Inventory::Firmware' }, );

=head1 SYNOPSIS

    use System::InvAndConf::Firmware;

    my $firmware = System::InvAndConf::Firmware->collect;
    # { devices => ... }

=head1 DESCRIPTION

The entry point of the firmware area, C<firmware> in the report of
L<System::InvAndConf/collect>. The area only reads, so has no C<Config>
yet.

The parts are...

- devices :: L<System::InvAndConf::Firmware::Inventory::Firmware>,
firmware and driver versions of NICs, GPUs, and storage controllers,
and the BIOS, BMC, TPM, and Intel ME firmware.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>.
Collects the parts and returns the area's tree, a hash ref with a key
for each part collected, holding what its module gives. Takes the
options of L<System::InvAndConf::Area/collect_parts>, such as C<want>,
C<os>, and C<family>, and options for a part under its key...

- devices :: C<kernel>, the running kernel's release, as driver
versions that are just that are reported as undef, default from
C<uname -r>, C<timeout>, seconds C<ipmitool mc info> may take if C<bmc>
was not collected, default 30, and C<bmc>, 0 to leave the BMC out,
default 1, or 0 if C<bmc> is in C<skip>. See
L<System::InvAndConf::Firmware::Inventory::Firmware/collect>.

A part that could not be collected is left out and its path put in
C<skipped> of C<collected>, if given.

    my $firmware = System::InvAndConf::Firmware->collect( want => ['firmware.devices'] );

=cut

1;
