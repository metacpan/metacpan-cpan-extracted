package RocksDB::XS::Iterator;
use strict;
use warnings;

sub CLONE_SKIP {1}

# Objects are released in C, this is only for subclasses that call SUPER::DESTROY
sub DESTROY { }

1;

=encoding utf8

=head1 NAME

RocksDB::XS::Iterator - Ordered iteration over keys

=head1 SYNOPSIS

  my $it = $db->iterator({iterate_upper_bound => 'user;'});
  for ($it->seek('user:'); $it->valid; $it->next) {
    printf "%s = %s\n", $it->key, $it->value;
  }

  # Backwards
  for ($it->seek_to_last; $it->valid; $it->prev) { ... }

=head1 DESCRIPTION

Iterators come from L<RocksDB::XS/"iterator"> and L<RocksDB::XS::Transaction/"iterator">. They see a consistent view
of the data from the time they were created (plus all writes of their transaction) and keep their database open. A newly
created iterator is not positioned yet, call one of the seek methods first. See
L<Iterator|https://github.com/facebook/rocksdb/wiki/Iterator>.

Errors encountered while moving (for example, corrupted data) are thrown as L<RocksDB::XS::Error> objects.

=head1 METHODS

=head2 seek

  $it->seek($key);

Moves to the first key at or after C<$key>.

=head2 seek_for_prev

  $it->seek_for_prev($key);

Moves to the last key at or before C<$key>.

=head2 seek_to_first

  $it->seek_to_first;

=head2 seek_to_last

  $it->seek_to_last;

=head2 next

  $it->next;

Moves to the next key. Croaks if the iterator is not L</"valid">.

=head2 prev

  $it->prev;

Moves to the previous key. Croaks if the iterator is not L</"valid">.

=head2 valid

  while ($it->valid) { ... }

True while the iterator is positioned on an entry.

=head2 key

  my $key = $it->key;

The current key, or C<undef> if not L</"valid">.

=head2 value

  my $value = $it->value;

The current value, or C<undef> if not L</"valid">. With iterators of a transaction, read it before writing to the
transaction. Afterwards it croaks until the iterator is moved again.

=head2 refresh

  $it->refresh;

Updates the iterator to see the current data. Only for iterators without a snapshot or transaction.
Croaks once the column family has been dropped. Fails with C<NotSupported> for C<tailing> iterators, and for databases
opened with C<ttl> or C<read_only>.

=head1 SEE ALSO

L<RocksDB::XS>.

=cut
