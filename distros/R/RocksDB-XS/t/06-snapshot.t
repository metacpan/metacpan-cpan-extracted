use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);
my $db  = RocksDB::XS->open("$dir/db", options => {create_if_missing => 1});

subtest 'isolation' => sub {
  $db->put('a', 1);
  my $snap = $db->snapshot;
  $db->put('a', 2);
  $db->put('b', 3);
  is $db->get('a', {snapshot => $snap}), 1,     'old value';
  is $db->get('b', {snapshot => $snap}), undef, 'later write is invisible';
  is_deeply $db->multi_get([qw(a b)], {snapshot => $snap}), [1, undef], 'multi_get';

  my $it = $db->iterator({snapshot => $snap});
  my @keys;
  for ($it->seek_to_first; $it->valid; $it->next) { push @keys, $it->key }
  is_deeply \@keys, ['a'], 'iterator';
  is $db->get('a'), 2, 'current value';
};

subtest 'release' => sub {
  my $snap = $db->snapshot;
  my $it   = $db->iterator({snapshot => $snap});
  eval { $snap->release };
  like $@, qr/cannot release snapshot, 1 iterator\(s\) still use it/, 'in use';
  undef $it;
  $snap->release;
  $snap->release;
  pass 'releasing twice is fine';
  eval { $db->get('a', {snapshot => $snap}) };
  like $@, qr/snapshot has been released/, 'released snapshot cannot be used';
};

subtest 'iterator keeps its snapshot alive' => sub {
  my $it = do {
    my $snap = $db->snapshot;
    $db->iterator({snapshot => $snap});
  };
  $db->put('c', 4);
  my @keys;
  for ($it->seek_to_first; $it->valid; $it->next) { push @keys, $it->key }
  ok !grep({ $_ eq 'c' } @keys), 'snapshot still in effect';
};

subtest 'wrong snapshot' => sub {
  my $other = RocksDB::XS->open("$dir/other", options => {create_if_missing => 1});
  my $snap  = $other->snapshot;
  eval { $db->get('a', {snapshot => $snap}) };
  like $@, qr/snapshot belongs to a different database/, 'different database';
  eval { $db->get('a', {snapshot => 'yesterday'}) };
  like $@, qr/snapshot must be a RocksDB::XS::Snapshot object/, 'not a snapshot';
};

subtest 'close waits for snapshots' => sub {
  my $snap = $db->snapshot;
  eval { $db->close };
  like $@, qr/cannot close database/, 'snapshot pins the database';
  undef $snap;
  $db->close;
  ok $db->is_closed, 'closed after release';
};

subtest 'in-place updates' => sub {
  my %options = (create_if_missing => 1, create_missing_column_families => 1, allow_concurrent_memtable_write => 0);
  my %inplace = (inplace_update_support => 1);
  my $refused = sub {
    my ($db, $name) = @_;
    eval { $db->snapshot };
    like $@, qr/snapshots are not supported with inplace_update_support/, $name;
  };
  $refused->(RocksDB::XS->open("$dir/inplace", options => {%options, %inplace}), 'database option');
  $refused->(
    RocksDB::XS->open("$dir/inplace-cf", options => \%options, column_families => {x => \%inplace}),
    'column family option'
  );

  my $later = RocksDB::XS->open("$dir/inplace-later", options => \%options);
  ok $later->snapshot, 'supported without it';
  $later->create_column_family('x', \%inplace);
  $refused->($later, 'column family created later');
};

done_testing;
