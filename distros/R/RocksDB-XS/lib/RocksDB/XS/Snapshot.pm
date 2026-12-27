package RocksDB::XS::Snapshot;
use strict;
use warnings;

sub CLONE_SKIP {1}

# Objects are released in C, this is only for subclasses that call SUPER::DESTROY
sub DESTROY { }

1;

=encoding utf8

=head1 NAME

RocksDB::XS::Snapshot - A consistent view of a database

=head1 SYNOPSIS

  my $snapshot = $db->snapshot;
  my $value    = $db->get('key', {snapshot => $snapshot});
  my $it       = $db->iterator({snapshot => $snapshot});

=head1 DESCRIPTION

Snapshots come from L<RocksDB::XS/"snapshot"> and are used with the C<snapshot> read option. They are released
automatically when they go out of scope. Long-lived snapshots keep old data from being compacted away, so release
them when done. See L<Snapshot|https://github.com/facebook/rocksdb/wiki/Snapshot>.

=head1 METHODS

=head2 release

  $snapshot->release;

Releases the snapshot early. Croaks while iterators still use it.

=head1 SEE ALSO

L<RocksDB::XS>.

=cut
