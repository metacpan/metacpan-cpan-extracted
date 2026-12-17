package System::InvAndConf::Storage::Inventory::StoragePools;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::StoragePools - ZFS pools, mdraid, LVM, gmirror, gconcat, gstripe, and graid

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::StoragePools;

    my $pools = System::InvAndConf::Storage::Inventory::StoragePools->collect;
    # { pools => [ ... ], pools_unread => ['lvm'], pools_unread_errors => { lvm => 'vgs failed' } }

=head1 DESCRIPTION

Collects the software storage pools, as hash refs, under C<pools>. Each
kind is read on its own, one whose tool is there but fails, such as LVM
when not root, being listed in C<pools_unread> with why in
C<pools_unread_errors>, so its pools are left alone rather than looking
removed, and the rest still read.

- name :: Such as C<zroot>, C<md0>, C<vg0>, or C<gm0>.

- kind :: C<zfs>, C<mdraid>, C<lvm>, C<gmirror>, C<gconcat>, C<gstripe>, or C<graid>.

- uuid :: The pool's GUID, UUID, or ID.

- level :: Such as C<mirror>, C<raidz2>, C<raid5>, C<concat>, or C<stripe>.
Undef for LVM and graid, whose volumes each have their own.

- size :: In bytes.

- members :: The devices in it, comma separated.

- trim :: For ZFS, 1 if C<autotrim> is on, else 0. Undef for the rest,
whose TRIM is up to the filesystem on them.

- raw :: Hash ref of extras, such as the ZFS C<vdevs>, the gmirror
C<balance>, the gstripe C<stripesize>, and the graid C<metadata>.

What is carved out of a pool, LVM logical volumes, ZFS zvols, and graid
volumes, is in
L<System::InvAndConf::Storage::Inventory::Volumes>.

Health is not collected, being monitoring, not inventory.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::StoragePools::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=cut

1;
