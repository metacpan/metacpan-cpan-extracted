use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);
my $db  = RocksDB::XS->open(
  "$dir/db",
  options         => {create_if_missing => 1, create_missing_column_families => 1, merge_operator => 'uint64add'},
  column_families => {other             => {merge_operator => 'uint64add'}}
);
my $other = $db->column_family('other');

subtest 'basics' => sub {
  my $batch = RocksDB::XS::WriteBatch->new;
  is $batch->count, 0, 'empty';
  $batch->put("k$_", "v$_") for 1 .. 5;
  $batch->delete('k2');
  $batch->single_delete('k3');
  $batch->delete_range('k4', 'k5');
  $batch->merge('n', pack('Q<', 2));
  $batch->merge('n', pack('Q<', 3));
  is $batch->count,  10,    'ten operations';
  is $db->get('k1'), undef, 'nothing written yet';

  $db->write($batch);
  is_deeply [map { $db->get("k$_") } 1 .. 5], ['v1', undef, undef, undef, 'v5'], 'applied in order';
  is unpack('Q<', $db->get('n')), 5, 'merged';

  $batch->clear;
  is $batch->count, 0, 'cleared';
};

subtest 'column families' => sub {
  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->put('cf',   'default');
  $batch->put('cf',   'other', {column_family => $other});
  $batch->put('gone', 1,       {column_family => $other});
  $batch->delete('gone', {column_family => $other});
  $batch->put("r$_", 1, {column_family => $other}) for 1 .. 3;
  $batch->delete_range('r1', 'r3', {column_family => $other});
  $batch->single_delete('r3', {column_family => $other});
  $batch->merge('n', pack('Q<', 7), {column_family => $other});
  $batch->put('default-explicit', 1, {column_family => $db});
  $db->write($batch, {sync => 1});

  is $db->get('cf'),      'default', 'default column family';
  is $other->get('cf'),   'other',   'other column family';
  is $other->get('gone'), undef,     'deleted in other';
  is_deeply [map { $other->get("r$_") } 1 .. 3], [undef, undef, undef], 'ranges and single deletes';
  is unpack('Q<', $other->get('n')), 7, 'merged in other';
  is $db->get('default-explicit'),   1, 'database object as column family';

  eval { $batch->put('a', 'b', {cf => $other}) };
  like $@, qr/unknown option 'cf'/, 'unknown key';
  eval { $batch->put('a', 'b', {column_family => 'other'}) };
  like $@, qr/column_family must be a/, 'name instead of object';
};

subtest 'serialized data' => sub {
  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->put('replicated', 'yes');
  $batch->delete('k1');
  my $data = $batch->data;
  ok length $data > 12, 'has data';

  my $copy = RocksDB::XS::WriteBatch->new_from_data($data);
  is $copy->count, 2,     'same operations';
  is $copy->data,  $data, 'same bytes';
  $db->write($copy);
  is $db->get('replicated'), 'yes', 'applied';
  is $db->get('k1'),         undef, 'deleted';

  eval { RocksDB::XS::WriteBatch->new_from_data('short') };
  like $@, qr/too short/, 'invalid data is refused instead of crashing';
  eval { RocksDB::XS::WriteBatch->new_from_data(undef) };
  like $@, qr/too short/, 'undef data';
};

subtest 'invalid input' => sub {
  my $batch = RocksDB::XS::WriteBatch->new;
  eval { $batch->put(undef, 1) };
  like $@, qr/key must be defined/, 'undef key';
  eval { $batch->put('k', "\x{263a}") };
  like $@, qr/Wide character/, 'wide character';
  eval { $db->write('not a batch') };
  like $@, qr/must be a RocksDB::XS::WriteBatch object/, 'not a batch';
  is $batch->count, 0, 'nothing was added';
};

subtest 'different databases' => sub {
  my %options = (create_if_missing => 1, create_missing_column_families => 1);
  my $a       = RocksDB::XS->open("$dir/a", options => \%options, column_families => {users => {}});
  my $b       = RocksDB::XS->open("$dir/b", options => \%options, column_families => {logs  => {}});

  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->put('alice', 'secret', {column_family => $a->column_family('users')});
  eval { $b->write($batch) };
  like $@, qr/write batch belongs to a different database/, 'write to another database';
  is $b->column_family('logs')->get('alice'), undef, 'nothing written to the column family with the same id';
  eval { $batch->put('bob', 1, {column_family => $b->column_family('logs')}) };
  like $@, qr/column_family belongs to a different database than the batch/, 'mixed databases';

  $a->write($batch);
  is $a->column_family('users')->get('alice'), 'secret', 'own database';
  $batch->clear;
  $batch->put('bob', 1, {column_family => $b->column_family('logs')});
  $b->write($batch);
  is $b->column_family('logs')->get('bob'), 1, 'clear unbinds the batch';

  my $plain = RocksDB::XS::WriteBatch->new;
  $plain->put('x', 1);
  $a->write($plain);
  $b->write($plain);
  is $b->get('x'), 1, 'batches without column families work anywhere';
};

subtest 'options from tied hashes' => sub {
  require Tie::Hash;
  tie my %cf, 'Tie::StdHash';
  $cf{column_family} = $other;
  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->put('tied', 1, \%cf);
  $db->write($batch);
  is $other->get('tied'), 1,     'column family applied';
  is $db->get('tied'),    undef, 'not in the default column family';

  $db->put('tied', 'old');
  my $snap = $db->snapshot;
  $db->put('tied', 'new');
  tie my %ro, 'Tie::StdHash';
  $ro{snapshot} = $snap;
  is $db->get('tied', \%ro), 'old', 'snapshot applied';
};

subtest 'batches RocksDB would choke on' => sub {
  my $plain = RocksDB::XS->open("$dir/plain", options => {create_if_missing => 1});
  my $cf    = $plain->create_column_family('x');
  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->merge('n', pack('Q<', 1));
  eval { $plain->write($batch) };
  is $@->code, 'NotSupported', 'no merge operator';
  ok eval { $plain->put('a', 1); 1 }, 'database still accepts writes' or diag $@;

  $batch->clear;
  eval { $batch->merge('n', pack('Q<', 1), {column_family => $cf}) };
  is $@->code,      'NotSupported', 'no merge operator in the column family';
  is $batch->count, 0,              'not added';

  my $counters = $plain->create_column_family('counters', {merge_operator => 'uint64add'});
  $batch->merge('n', pack('Q<', 1), {column_family => $counters});
  my $other = RocksDB::XS::WriteBatch->new;
  $other->put('k', 1, {column_family => $cf});
  $plain->drop_column_family($cf);
  eval { $plain->write($other) };
  like $@, qr/write batch uses column family 'x', which has been dropped/, 'dropped column family';
  ok eval { $plain->write($batch); 1 }, 'batch for another column family is fine' or diag $@;
  is unpack('Q<', $counters->get('n') // ''), 1, 'merged';
  $other->clear;
  $other->put('k', 1);
  ok eval { $plain->write($other); 1 }, 'cleared batch can be reused' or diag $@;

  my $later = $db->create_column_family('later');
  $batch->clear;
  $batch->merge('n', pack('Q<', 3), {column_family => $later});
  $db->write($batch);
  is unpack('Q<', $later->get('n')), 3, 'merge operator inherited from the database options';
};

subtest 'reversed ranges' => sub {
  my $mixed = RocksDB::XS->open("$dir/mixed", options => {create_if_missing => 1});
  my $cf    = $mixed->create_column_family('reverse', {comparator => 'rocksdb.ReverseBytewiseComparator'});
  my $batch = RocksDB::XS::WriteBatch->new;

  $batch->put('a', 1);
  $batch->delete_range('z', 'b');
  eval { $mixed->write($batch) };
  is ref $@ && $@->code, 'InvalidArgument', 'default column family';
  ok eval { $mixed->put('x', 1); 1 }, 'database still accepts writes' or diag $@;
  is $mixed->get('a'), undef, 'nothing was written';

  $batch->clear;
  eval { $batch->delete_range('b', 'z', {column_family => $cf}) };
  is ref $@ && $@->code, 'InvalidArgument', 'column family with reverse order';
  is $batch->count,      0,                 'not added';
  $cf->put('c', 1);
  $batch->delete_range('z', 'b', {column_family => $cf});
  $batch->delete_range('b', 'z');
  ok eval { $mixed->write($batch); 1 }, 'both orders in one batch' or diag $@;
  is $cf->get('c'),    undef, 'deleted in reverse order';
  is $mixed->get('x'), undef, 'deleted in normal order';

  my $reverse = RocksDB::XS->open("$dir/reverse",
    options => {create_if_missing => 1, comparator => {id => 'rocksdb.ReverseBytewiseComparator'}});
  $batch->clear;
  $batch->delete_range('a', 'b');
  eval { $reverse->write($batch) };
  is ref $@ && $@->code, 'InvalidArgument', 'database with reverse order';
  ok eval { $reverse->put('x', 1); 1 }, 'database still accepts writes' or diag $@;
  my $later = $reverse->create_column_family('later');
  ok eval { $later->delete_range('b', 'a'); 1 }, 'order inherited from the database options' or diag $@;
};

subtest 'merge operator disabled for a column family' => sub {
  for my $none ('nullptr', '') {
    my $cf    = $db->create_column_family("none$none", {merge_operator => $none});
    my $batch = RocksDB::XS::WriteBatch->new;
    eval { $batch->merge('n', pack('Q<', 1), {column_family => $cf}); $db->write($batch) };
    is ref $@ && $@->code, 'NotSupported', "refused with '$none'";
    ok eval { $db->put('a', 1); 1 }, 'database still accepts writes' or diag $@;
  }
};

done_testing;
