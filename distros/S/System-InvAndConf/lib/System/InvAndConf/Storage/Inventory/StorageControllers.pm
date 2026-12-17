package System::InvAndConf::Storage::Inventory::StorageControllers;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::StorageControllers - HBAs, RAID controllers, and SATA controllers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::StorageControllers;

    my $controllers = System::InvAndConf::Storage::Inventory::StorageControllers->collect;

=head1 DESCRIPTION

Collects an array ref of storage controllers, one per PCI device, as
hash refs. USB storage, NVMe, and controllers without a PCI device,
such as iSCSI, are left out. Hardware RAID volumes, and the disks
behind them, are in L<System::InvAndConf::Storage::Inventory::RAID>.

- name :: Such as C<host2> on Linux or C<mpr0> on FreeBSD.

- pci_address :: The PCI device, as in L<System::InvAndConf::PCI::Inventory::PCI>.

- driver :: Such as C<mpt3sas> or C<mpr>.

- kind :: C<fc>, C<raid>, C<sas>, C<sata>, C<virtio>, or C<scsi>.

- model :: The model, from the driver if it says, else, on Linux, from
the PCI IDs.

- firmware, bios_version :: Where the driver gives them.

- sas_address :: For SAS HBAs, on Linux.

- wwpn, wwnn :: For FC HBAs.

- raw :: Hash ref of extras, the SCSI C<hosts> on Linux, or the CAM
C<buses> on FreeBSD, under it, and for FC on Linux,
C<supported_speeds>, from sysfs.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::StorageControllers::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=cut

1;
