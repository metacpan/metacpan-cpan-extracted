use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);
my $db  = RocksDB::XS->open("$dir/db", options => {create_if_missing => 1});
$db->put($_, uc $_) for qw(a b c d e);

sub collect {
  my ($it, $dir) = @_;
  my @pairs;
  while ($it->valid) {
    push @pairs, $it->key . '=' . $it->value;
    $dir && $dir eq 'prev' ? $it->prev : $it->next;
  }
  return \@pairs;
}

subtest 'forward and backward' => sub {
  my $it = $db->iterator;
  ok !$it->valid, 'not positioned yet';
  is $it->key,   undef, 'no key';
  is $it->value, undef, 'no value';

  $it->seek_to_first;
  is_deeply collect($it), [qw(a=A b=B c=C d=D e=E)], 'forward';
  $it->seek_to_last;
  is_deeply collect($it, 'prev'), [qw(e=E d=D c=C b=B a=A)], 'backward';
  $it->seek('bb');
  is $it->key, 'c', 'seek lands on the next key';
  $it->seek_for_prev('bb');
  is $it->key, 'b', 'seek_for_prev lands on the previous key';
  $it->seek('z');
  ok !$it->valid, 'seek past the end';
};

subtest 'moving an unpositioned iterator croaks instead of crashing' => sub {
  my $it = $db->iterator;
  eval { $it->next };
  like $@, qr/not positioned/, 'next';
  eval { $it->prev };
  like $@, qr/not positioned/, 'prev';
  eval { $it->seek(undef) };
  like $@, qr/key must be defined/, 'seek to undef';
};

subtest 'bounds' => sub {
  my $it = $db->iterator({iterate_lower_bound => 'b', iterate_upper_bound => 'd'});
  $it->seek_to_first;
  is_deeply collect($it), [qw(b=B c=C)], 'forward within [b, d)';
  $it->seek_to_last;
  is_deeply collect($it, 'prev'), [qw(c=C b=B)], 'backward within [b, d)';
};

subtest 'bounds outlive the strings they came from' => sub {
  my $it;
  {
    my %opts = (iterate_upper_bound => 'c' . '');
    $it = $db->iterator(\%opts);
    $opts{iterate_upper_bound} = 'zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz';
  }
  my $junk = 'x' x 1000;    # reuse freed memory
  $it->seek_to_first;
  is_deeply collect($it), [qw(a=A b=B)], 'upper bound still c';
};

subtest 'iterator keeps a consistent view' => sub {
  my $it = $db->iterator;
  $db->put('f', 'F');
  $db->delete('a');
  $it->seek_to_first;
  is_deeply collect($it), [qw(a=A b=B c=C d=D e=E)], 'writes after creation are invisible';
  $it->refresh;
  $it->seek_to_first;
  is_deeply collect($it), [qw(b=B c=C d=D e=E f=F)], 'refresh picks them up';
  $db->put('a', 'A');
  $db->delete('f');
};

subtest 'iterator outlives the database variable' => sub {
  my $it = RocksDB::XS->open("$dir/db2", options => {create_if_missing => 1})->iterator;
  $it->seek_to_first;
  ok !$it->valid, 'empty database, still usable';
  undef $it;
  my $again = RocksDB::XS->open("$dir/db2");
  ok $again, 'database was closed when the iterator went away';
};

subtest 'read options' => sub {
  my $it = $db->iterator({fill_cache => 0, verify_checksums => 1, total_order_seek => 1, readahead_size => 4096});
  $it->seek_to_first;
  is $it->key, 'a', 'works';
  eval { $db->iterator({upper_bound => 'x'}) };
  like $@, qr/unknown read option 'upper_bound'/, 'unknown option';
};

subtest 'tailing iterator' => sub {
  my $it = $db->iterator({tailing => 1});
  $db->put('g', 'G');
  $it->seek('g');
  is $it->key, 'g', 'sees new writes';
  eval { $it->refresh };
  is $@->code, 'NotSupported', 'tailing iterators cannot be refreshed';
  my $snap = $db->snapshot;
  eval { $db->iterator({tailing => 1, snapshot => $snap}) };
  like $@, qr/tailing iterators do not support snapshots/, 'snapshot would be ignored';
  ok $db->iterator({tailing => 0, snapshot => $snap}), 'fine without tailing';
};

subtest 'binary keys' => sub {
  my $bin = RocksDB::XS->open("$dir/bin", options => {create_if_missing => 1});
  $bin->put(pack('Q>', $_), $_) for 255, 256, 1, 65536;
  my $it = $bin->iterator;
  my @numbers;
  for ($it->seek_to_first; $it->valid; $it->next) { push @numbers, unpack 'Q>', $it->key }
  is_deeply \@numbers, [1, 255, 256, 65536], 'big-endian keys sort numerically';
};

done_testing;
