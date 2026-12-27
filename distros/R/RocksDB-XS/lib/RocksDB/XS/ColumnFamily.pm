package RocksDB::XS::ColumnFamily;
use strict;
use warnings;

# Column families share their implementation with the database object, which is the default column family
for my $method (qw(DESTROY approximate_sizes compact_range delete delete_range flush get ingest iterator key_may_exist
  merge multi_get name property property_int put single_delete))
{
  no strict 'refs';
  *{$method} = \&{"RocksDB::XS::$method"};
}

sub CLONE_SKIP {1}

1;

=encoding utf8

=head1 NAME

RocksDB::XS::ColumnFamily - A RocksDB column family

=head1 SYNOPSIS

  my $users = $db->column_family('users');
  $users->put('alice', 'Alice');
  my $name = $users->get('alice');

  my $it = $users->iterator;
  for ($it->seek_to_first; $it->valid; $it->next) { say $it->key }

=head1 DESCRIPTION

A column family is a separate key space within a database. Objects of this class come from
L<RocksDB::XS/"column_family"> and L<RocksDB::XS/"create_column_family">, and keep their database open. See
L<Column Families|https://github.com/facebook/rocksdb/wiki/Column-Families>.

=head1 METHODS

These work exactly like the L<RocksDB::XS> methods of the same name, on this column family.

=head2 get

  my $value = $cf->get($key);

See L<RocksDB::XS/"get">.

=head2 put

  $cf->put($key, $value);

See L<RocksDB::XS/"put">.

=head2 delete

  $cf->delete($key);

See L<RocksDB::XS/"delete">.

=head2 single_delete

  $cf->single_delete($key);

See L<RocksDB::XS/"single_delete">.

=head2 delete_range

  $cf->delete_range($start, $limit);

See L<RocksDB::XS/"delete_range">.

=head2 merge

  $cf->merge($key, $operand);

See L<RocksDB::XS/"merge">.

=head2 multi_get

  my $values = $cf->multi_get([$key1, $key2]);

See L<RocksDB::XS/"multi_get">.

=head2 key_may_exist

  my $maybe = $cf->key_may_exist($key);

See L<RocksDB::XS/"key_may_exist">.

=head2 iterator

  my $it = $cf->iterator({iterate_upper_bound => $limit});

See L<RocksDB::XS/"iterator">.

=head2 ingest

  $cf->ingest(['data.sst']);

See L<RocksDB::XS/"ingest">.

=head2 flush

  $cf->flush;

See L<RocksDB::XS/"flush">.

=head2 compact_range

  $cf->compact_range;

See L<RocksDB::XS/"compact_range">.

=head2 property

  print $cf->property('rocksdb.stats');

See L<RocksDB::XS/"property">.

=head2 property_int

  my $keys = $cf->property_int('rocksdb.estimate-num-keys');

See L<RocksDB::XS/"property_int">.

=head2 approximate_sizes

  my $sizes = $cf->approximate_sizes([[$start, $limit]]);

See L<RocksDB::XS/"approximate_sizes">.

=head2 name

  my $name = $cf->name;

The name of the column family.

=head1 SEE ALSO

L<RocksDB::XS>.

=cut
