package System::InvAndConf::Storage::Inventory::Partitions;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::Partitions - disk partitions

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::Partitions;

    my $partitions = System::InvAndConf::Storage::Inventory::Partitions->collect;

=head1 DESCRIPTION

Collects an array ref of partitions on the disks
L<System::InvAndConf::Storage::Inventory::BlockDevices> covers, as hash refs.

- name :: Such as C<sda1> or C<ada0p1>.

- disk :: The disk it is on.

- scheme :: The partition table, lower cased, such as C<gpt>, C<mbr>, or
C<bsd>.

- number :: The index in the table.

- start, size :: In bytes.

- type :: The type GUID or code, lower cased.

- type_name :: Such as C<freebsd-zfs> or C<Linux filesystem>.

- label :: The partition label, or undef.

- uuid :: The partition UUID, lower cased.

- encrypted :: 1 if the partition is itself a LUKS or GELI container, 0
if not, or undef if it could not be told, see
L<System::InvAndConf::Storage::Inventory::Encryption>.

- encryption :: What encrypts it, C<luks1>, C<luks2>, C<luks>,
C<dm-crypt>, or C<geli>, or undef when C<encrypted> is not 1.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::Partitions::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::Partitions::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=cut

1;
