use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);
my $db  = RocksDB::XS->open("$dir/db", options => {create_if_missing => 1});
$db->put(sprintf('key%05d', $_), 'x' x 100) for 1 .. 5000;

subtest 'flush and compaction' => sub {
  $db->flush;
  $db->flush({wait => 0});
  $db->flush_wal;
  $db->flush_wal(1);
  $db->compact_range;
  $db->compact_range('key00001', 'key02000');
  $db->compact_range(undef,      'key01000');
  ok $db->property_int('rocksdb.estimate-num-keys') > 0, 'still has keys';
  eval { $db->flush({wiat => 1}) };
  like $@, qr/unknown flush option 'wiat'/, 'unknown option';
};

subtest 'flush_wal syncs only when asked to' => sub {
  my $wal    = RocksDB::XS->open("$dir/wal", options => {create_if_missing => 1}, statistics => 1);
  my $synced = sub {
    my @args  = @_;
    my $count = sub { $wal->statistics =~ /rocksdb\.wal\.synced COUNT : (\d+)/ ? $1 : die 'no such statistic' };
    $wal->put('a', 1);
    my $before = $count->();
    $wal->flush_wal(@args);
    return $count->() - $before;
  };
  is $synced->(),    0, 'default';
  is $synced->(0),   0, 'false';
  is $synced->(1),   1, 'true';
  is $synced->(256), 1, 'true with a zero low byte';
  eval { $wal->flush_wal({sync => 1}) };
  like $@, qr/flush_wal expects a boolean, not a reference/, 'hash reference';
};

subtest 'properties' => sub {
  like $db->property('rocksdb.stats'), qr/DB Stats/, 'string property';
  is $db->property('rocksdb.no-such-property'), undef, 'unknown property';
  like $db->property_int('rocksdb.estimate-num-keys'), qr/^\d+$/, 'integer property';
  is $db->property_int('rocksdb.no-such-property'), undef, 'unknown integer property';
};

subtest 'approximate sizes' => sub {
  my $sizes = $db->approximate_sizes([['key00001', 'key05000'], ['zzz', 'zzzz']]);
  is scalar @$sizes, 2, 'one size per range';
  ok $sizes->[0] > 0, 'data range has a size';
  is $sizes->[1], 0, 'empty range';
  is_deeply $db->approximate_sizes([]), [], 'no ranges';
  eval { $db->approximate_sizes('a') };
  like $@, qr/array reference of \[start, limit\] pairs/, 'not an array';
  eval { $db->approximate_sizes(['a']) };
  like $@, qr/array reference of \[start, limit\] pairs/, 'not pairs';
  eval { $db->approximate_sizes([['a']]) };
  like $@, qr/limit key must be defined/, 'incomplete pair';

  eval { $db->approximate_sizes([['key00001', 'key05000'], ['key05000', 'key00001']]) };
  is ref $@ && $@->code, 'InvalidArgument', 'reversed range';
  is_deeply $db->approximate_sizes([['key00001', 'key00001']]), [0], 'equal keys';

  my $reverse = RocksDB::XS->open("$dir/reverse",
    options => {create_if_missing => 1, comparator => 'rocksdb.ReverseBytewiseComparator'});
  eval { $reverse->approximate_sizes([['a', 'b']]) };
  is ref $@ && $@->code, 'InvalidArgument', 'reversed range with reverse order';
  ok eval { $reverse->approximate_sizes([['b', 'a']]); 1 }, 'descending range with reverse order' or diag $@;
};

subtest 'sequence numbers' => sub {
  my $seq = $db->latest_sequence_number;
  ok $seq >= 5000, 'counts writes';
  $db->put('one more', 1);
  is $db->latest_sequence_number, $seq + 1, 'incremented';
};

subtest 'checkpoint' => sub {
  $db->checkpoint("$dir/checkpoint");
  $db->put('after', 1);
  my $copy = RocksDB::XS->open("$dir/checkpoint");
  is $copy->get('key00001'), 'x' x 100, 'data is in the checkpoint';
  is $copy->get('after'),    undef,     'later writes are not';

  $db->checkpoint("$dir/checkpoint2", log_size_for_flush => 1);
  ok -e "$dir/checkpoint2/CURRENT", 'checkpoint with flush';
  eval { $db->checkpoint("$dir/checkpoint3", log_size => 1) };
  like $@, qr/unknown checkpoint option 'log_size'/, 'unknown option';
  ok !-e "$dir/checkpoint3", 'nothing was created';
  eval { $db->checkpoint("$dir/checkpoint") };
  isa_ok $@, 'RocksDB::XS::Error', 'existing directory';
};

for my $bad (-1, 'all') {
  eval { $db->checkpoint("$dir/bad-checkpoint", log_size_for_flush => $bad) };
  like $@, qr/log_size_for_flush must (?:not be negative|be an integer)/, "log_size_for_flush => $bad";
}

subtest 'compacting reversed ranges' => sub {
  my %args    = (create_if_missing => 1);
  my $forward = RocksDB::XS->open("$dir/compact", options => {%args});
  my $reverse
    = RocksDB::XS->open("$dir/compact-reverse", options => {%args, comparator => 'rocksdb.ReverseBytewiseComparator'});
  for ([$forward, 'a', 'z'], [$reverse, 'z', 'a']) {
    my ($cdb, $start, $limit) = @$_;
    for (1 .. 2) { $cdb->put($_, 1) for qw(a m z); $cdb->flush }
    eval { $cdb->compact_range($limit, $start) };
    is ref $@ && $@->code, 'InvalidArgument', "$limit to $start is refused";
    ok eval { $cdb->compact_range(@$_); 1 }, 'valid range'
      or diag $@
      for ['m', 'm'], [$start, undef], [undef, $limit], [$start, $limit];
    is $cdb->property('rocksdb.num-files-at-level0'), 0, 'compacted';
  }
};

done_testing;
