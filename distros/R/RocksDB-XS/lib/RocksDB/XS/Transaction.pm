package RocksDB::XS::Transaction;
use strict;
use warnings;

sub CLONE_SKIP {1}

# Objects are released in C, this is only for subclasses that call SUPER::DESTROY
sub DESTROY { }

1;

=encoding utf8

=head1 NAME

RocksDB::XS::Transaction - A RocksDB transaction

=head1 SYNOPSIS

  my $db  = RocksDB::XS->open('mydb', options => {create_if_missing => 1}, transactions => 'pessimistic');
  my $txn = $db->begin_transaction;
  my $balance = $txn->get_for_update('balance');
  $txn->put('balance', $balance + 10);
  $txn->commit;

=head1 DESCRIPTION

Transactions come from L<RocksDB::XS/"begin_transaction">. They see their own uncommitted writes, and are rolled
back if they go out of scope without being committed. See
L<Transactions|https://github.com/facebook/rocksdb/wiki/Transactions> and the retry example in
L<RocksDB::XS/"Transactions with retries">.

Read methods take the L<read options|RocksDB::XS/"Read and write options">, write methods an optional hash
reference, and both accept a C<column_family>.

=head1 METHODS

=head2 get

  my $value = $txn->get($key);
  my $value = $txn->get($key, {column_family => $cf});

=head2 get_for_update

  my $value = $txn->get_for_update($key);
  my $value = $txn->get_for_update($key, {exclusive => 0});

Reads a key and makes the transaction conflict with other writes to it. Pessimistic transactions lock the key,
exclusively unless C<exclusive> is false. C<exclusive> is only valid here.

=head2 put

  $txn->put($key, $value);
  $txn->put($key, $value, {column_family => $cf});

=head2 merge

  $txn->merge($key, $operand);

=head2 delete

  $txn->delete($key);

=head2 iterator

  my $it = $txn->iterator;

A L<RocksDB::XS::Iterator> that includes the transaction's uncommitted writes. When writing while iterating, read the
L<value|RocksDB::XS::Iterator/"value"> first. The next move sees what was written, so a loop that keeps adding keys
ahead of the iterator does not end.

The C<prefix_same_as_start> read option is not supported, because RocksDB ignores it for uncommitted writes. Use
C<iterate_upper_bound> instead.

=head2 commit

  $txn->commit;

Commits. Optimistic transactions fail with C<Busy> when another write conflicts, after which the transaction can
be rolled back and retried. Croaks while iterators still use the transaction. Once committed or rolled back, a
transaction no longer keeps its database from being closed.

=head2 rollback

  $txn->rollback;

=head2 set_savepoint

  $txn->set_savepoint;

=head2 rollback_to_savepoint

  $txn->rollback_to_savepoint;

Undoes everything since the last savepoint. Fails with C<NotFound> if there is none. Like C<commit> and
C<rollback>, it croaks while iterators of this transaction still exist.

=head1 SEE ALSO

L<RocksDB::XS>.

=cut
