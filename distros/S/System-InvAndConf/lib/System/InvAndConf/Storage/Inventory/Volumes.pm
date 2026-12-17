package System::InvAndConf::Storage::Inventory::Volumes;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::Volumes - LVM logical volumes, ZFS zvols, and graid volumes

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::Volumes;

    my $volumes = System::InvAndConf::Storage::Inventory::Volumes->collect;
    # { volumes => [ ... ], volumes_unread => [], volumes_unread_errors => {} }

=head1 DESCRIPTION

Collects the volumes carved out of storage pools, the block devices a
pool gives, as hash refs, sorted by pool and name, under C<volumes>. With
the pools, see L<System::InvAndConf::Storage::Inventory::StoragePools>,
a filesystem's C<source> can be followed to its volume, its pool, and
the disks under it. ZFS datasets that are not zvols are in
L<System::InvAndConf::Storage::Inventory::ZFS>. Each kind is read on its
own, one whose tool is there but fails being listed in
C<volumes_unread> with why in C<volumes_unread_errors>, so its volumes
are left alone rather than looking removed.

- kind :: The kind of pool it is in, C<lvm>, C<zfs>, or C<graid>, as
C<kind> of its storage pool.

- pool :: The pool it is in, as C<kind/name>, such as C<lvm/vg0>,
C<zfs/tank>, or C<graid/Intel-a1b2c3d4>, the C<kind> and C<name> of its
storage pool.

- name :: Its name in the pool, such as C<root> or C<vm/db1-disk0>.

- device :: Its device, such as C</dev/vg0/root> or
C</dev/zvol/tank/vm/db1-disk0>, undef for one without, such as an LVM
thin pool.

- size :: Its size in bytes, as those using it see it.

- type :: For LVM its segment type, such as C<linear>, C<striped>,
C<raid1>, C<thin>, C<thin-pool>, or C<cache>, or C<snapshot> for a
snapshot. For ZFS C<zvol>. For graid its RAID level, such as C<raid1>.

- thin :: 1 if space is only taken as it is written, an LVM thin volume
or a ZFS zvol without a C<refreservation>, else 0.

- origin :: What it comes from, the volume an LVM snapshot or ZFS clone
was made from, or the thin pool an LVM thin volume is in, else undef.

- uuid :: The LVM volume's UUID, or the zvol's C<guid>.

How full a thin pool is, is left to monitoring, as it changes all the
time.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::Volumes::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::Volumes::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=head1 FUNCTIONS

Shared by the backends.

=head2 zvols

Returns an array ref of volume items for the ZFS zvols, from
C<zfs list -H -p -t volume>. Dies if zfs fails. The callers check ZFS
is loaded first, as running zfs can load it.

    my $zvols = zvols();
    # [ { kind => 'zfs', pool => 'zfs/tank', name => 'vm/db1-disk0', device => '/dev/zvol/tank/vm/db1-disk0',
    #     size => 21474836480, type => 'zvol', thin => 1, origin => undef, uuid => '1234567890' } ]

=cut

sub zvols {
	my $output = System::InvAndConf::Util::run_command( 'zfs', 'list', '-H', '-p', '-t', 'volume', '-o',
		'name,volsize,refreservation,origin,guid' );
	die( 'zfs list failed' . "\n" ) if !defined($output);

	return parse_zfs_volumes($output);
}

=head2 parse_zfs_volumes

Turns C<zfs list -H -p -t volume -o name,volsize,refreservation,origin,guid>
output into volume items. A C<refreservation> of 0 or C<none> is thin,
and an C<origin> of C<-> is none.

    parse_zfs_volumes("tank/vol0\t21474836480\t0\t-\t1234567890\n");
    # [ { kind => 'zfs', pool => 'zfs/tank', name => 'vol0', device => '/dev/zvol/tank/vol0', size => 21474836480,
    #     type => 'zvol', thin => 1, origin => undef, uuid => '1234567890' } ]

=cut

sub parse_zfs_volumes {
	my ($text) = @_;

	my @volumes;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my ( $dataset, $size, $reservation, $origin, $guid ) = split( /\t/, $line );
		next if !defined($guid);
		my ( $pool, $name ) = split( /\//, $dataset, 2 );
		next if !defined($name);
		push(
			@volumes,
			{
				kind   => 'zfs',
				pool   => 'zfs/' . $pool,
				name   => $name,
				device => '/dev/zvol/' . $dataset,
				size   => $size,
				type   => 'zvol',
				thin   => ( $reservation eq '0' || $reservation eq 'none' ) ? 1     : 0,
				origin => $origin eq '-'                                    ? undef : $origin,
				uuid   => $guid,
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return [ sort { $a->{pool} cmp $b->{pool} || $a->{name} cmp $b->{name} } @volumes ];
} ## end sub parse_zfs_volumes

1;
