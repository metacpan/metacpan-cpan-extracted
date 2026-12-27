package RocksDB::XS::WriteBatch;
use strict;
use warnings;

sub CLONE_SKIP {1}

# Objects are released in C, this is only for subclasses that call SUPER::DESTROY
sub DESTROY { }

sub new {
  my $class = shift;
  return bless $class->_new, ref $class || $class;
}

sub new_from_data {
  my ($class, $data) = @_;
  return bless $class->_new($data // ''), ref $class || $class;
}

1;

=encoding utf8

=head1 NAME

RocksDB::XS::WriteBatch - Atomic batches of writes

=head1 SYNOPSIS

  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->put('a', 1);
  $batch->put('b', 2, {column_family => $cf});
  $batch->delete('c');
  $db->write($batch);

=head1 DESCRIPTION

A batch collects writes and applies them atomically with L<RocksDB::XS/"write">. See L<Write
Batch|https://github.com/facebook/rocksdb/wiki/Basic-Operations#atomic-updates>.

Write methods take an optional hash reference with a C<column_family> (a L<RocksDB::XS::ColumnFamily>), the default
column family is used without one. A batch that uses a column family belongs to that database, keeps it open until
the batch is destroyed or cleared, and croaks when written to another database, or after one of its column families
has been dropped. Batches recreated with
L</"new_from_data"> are not checked.

=head1 METHODS

=head2 new

  my $batch = RocksDB::XS::WriteBatch->new;

=head2 new_from_data

  my $copy = RocksDB::XS::WriteBatch->new_from_data($batch->data);

Recreates a batch from its serialized form, for example to replicate writes.

Do not use it for batches containing C<single_delete> that are written to a database with C<ttl> or pessimistic
transactions. Such writes are normally refused, but cannot be recognized in serialized data: with C<ttl> RocksDB
silently skips the deletion, with pessimistic transactions it ignores locks.

Only use data you trust to be complete, and databases with the same column families and merge operators. RocksDB
notices damaged data, unknown column families, missing merge operators and reversed or unsupported ranges too late: the
write fails, and so do all later ones until the database is reopened.

=head2 put

  $batch->put($key, $value);

=head2 merge

  $batch->merge($key, $operand);

Fails with C<NotSupported> if the column family has no merge operator. Without a C<column_family> that is only known
when the batch is written.

=head2 delete

  $batch->delete($key);

=head2 single_delete

  $batch->single_delete($key);

Batches containing one cannot be written to databases with C<ttl> or pessimistic transactions.

=head2 delete_range

  $batch->delete_range($start, $limit);

Fails with C<InvalidArgument> if C<$limit> sorts before C<$start>. Without a C<column_family> that is only known when
the batch is written. Not all table formats support it, see L<RocksDB::XS/"delete_range">.

=head2 count

  my $count = $batch->count;

Number of operations in the batch.

=head2 clear

  $batch->clear;

Removes all operations, so the batch can be reused.

=head2 data

  my $bytes = $batch->data;

The serialized form of the batch.

=head1 SEE ALSO

L<RocksDB::XS>.

=cut
