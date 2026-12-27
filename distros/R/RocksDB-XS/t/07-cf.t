use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir  = tempdir(CLEANUP => 1);
my $path = "$dir/db";

# Needed whenever the database is opened, once the column family exists
my %counters = (column_families => {counters => {merge_operator => 'uint64add'}});

subtest 'create and use' => sub {
  my $db = RocksDB::XS->open($path, options => {create_if_missing => 1});
  is_deeply [$db->column_families], ['default'], 'only default';
  is $db->name, 'default', 'database is the default column family';

  my $users = $db->create_column_family('users');
  isa_ok $users, 'RocksDB::XS::ColumnFamily';
  is $users->name, 'users', 'name';
  my $logs = $db->create_column_family('logs', {write_buffer_size => 1024 * 1024});
  is_deeply [$db->column_families], [qw(default users logs)], 'listed';

  $db->put('k', 'default');
  $users->put('k', 'users');
  is $db->get('k'),    'default', 'separate namespaces';
  is $users->get('k'), 'users',   'separate namespaces';
  is $logs->get('k'),  undef,     'separate namespaces';

  is $db->column_family('users')->get('k'), 'users', 'lookup by name';
  is $db->column_family('nope'),            undef,   'unknown name';

  eval { $db->create_column_family('users') };
  isa_ok $@, 'RocksDB::XS::Error', 'duplicate';
};

subtest 'reopen opens all column families' => sub {
  is_deeply [sort(RocksDB::XS->list_column_families($path))], [qw(default logs users)], 'list_column_families';
  my $db = RocksDB::XS->open($path);
  is_deeply [sort $db->column_families], [qw(default logs users)], 'all opened';
  is $db->column_family('users')->get('k'), 'users', 'data is there';
};

subtest 'per column family options' => sub {
  my $db = RocksDB::XS->open(
    $path,
    options         => {create_missing_column_families => 1},
    column_families => {counters => {merge_operator => 'uint64add'}, users => 'write_buffer_size=2097152'}
  );
  my $counters = $db->column_family('counters');
  $counters->merge('n', pack('Q<', 2)) for 1 .. 3;
  is unpack('Q<', $counters->get('n')), 6, 'merge operator only on counters';
  eval { $db->merge('n', pack('Q<', 1)) };
  is $@->code, 'NotSupported', 'default has none';
};

subtest 'shared methods' => sub {
  my $db = RocksDB::XS->open($path, %counters);
  my $cf = $db->column_family('logs');
  $cf->put("l$_", $_) for 1 .. 5;
  $cf->delete('l1');
  $cf->single_delete('l2');
  $cf->delete_range('l3', 'l4');
  is_deeply $cf->multi_get([map {"l$_"} 1 .. 5]), [undef, undef, undef, 4, 5], 'writes and multi_get';
  ok $cf->key_may_exist('l5'), 'key_may_exist';
  my $it = $cf->iterator;
  $it->seek_to_first;
  is $it->key, 'l4', 'iterator';
  undef $it;
  $cf->flush;
  $cf->compact_range;
  like $cf->property('rocksdb.stats'), qr/Compaction/, 'property';
  ok defined $cf->property_int('rocksdb.estimate-num-keys'), 'property_int';
  is ref $cf->approximate_sizes([['l0', 'l9']]), 'ARRAY', 'approximate_sizes';
};

subtest 'drop' => sub {
  my $db   = RocksDB::XS->open($path, %counters);
  my $logs = $db->column_family('logs');
  $db->drop_column_family($logs);
  is_deeply [sort $db->column_families], [qw(counters default users)], 'gone';
  is $db->column_family('logs'), undef, 'no longer found by name';
  eval { $logs->get('l4') };
  like $@, qr/column family 'logs' has been dropped/, 'handle is unusable';
  eval { $db->drop_column_family($logs) };
  like $@, qr/has been dropped/, 'dropping twice';
  eval { $db->drop_column_family($db) };
  like $@, qr/default column family cannot be dropped/, 'default';
  my $other = RocksDB::XS->open("$dir/other", options => {create_if_missing => 1});
  eval { $other->drop_column_family($db->column_family('users')) };
  like $@, qr/different database/, 'foreign column family';
  $db->close;
  is_deeply [sort(RocksDB::XS->list_column_families($path))], [qw(counters default users)], 'gone after reopen';
};

subtest 'column family outlives database variable' => sub {
  my $users = RocksDB::XS->open($path, %counters)->column_family('users');
  is $users->get('k'), 'users', 'database stays open';
};

subtest 'closed database' => sub {
  my $db    = RocksDB::XS->open($path, %counters);
  my $users = $db->column_family('users');
  $db->close;
  eval { $users->get('k') };
  like $@, qr/database is closed/, 'column family of a closed database';
};

subtest 'errors' => sub {
  eval { RocksDB::XS->list_column_families("$dir/missing") };
  isa_ok $@, 'RocksDB::XS::Error', 'missing database';
};

subtest 'drop frees disk space' => sub {
  my $db  = RocksDB::XS->open("$dir/space", options => {create_if_missing => 1});
  my $sst = sub { [glob "$dir/space/*.sst"] };
  my $day = sub {
    my $cf = $db->create_column_family(shift);
    $cf->put("k$_", 'x' x 100) for 1 .. 100;
    $cf->flush;
    return $cf;
  };

  my $day1  = $day->('day1');
  my $files = $sst->();
  is scalar @$files, 1, 'one table file';
  $db->drop_column_family($day1);
  is_deeply $sst->(), [], 'deleted without closing the database';

  my $day2 = $day->('day2');
  $files = $sst->();
  my $it = $day2->iterator;
  $it->seek_to_first;
  $db->drop_column_family($day2);
  is $it->key, 'k1', 'iterator still works after drop';
  $db->create_column_family("reuses memory $_") for 1 .. 5;
  $it->seek('k2');
  is $it->key, 'k2', 'seek after drop';
  $it->seek_for_prev('k1');
  is $it->key, 'k1', 'seek_for_prev after drop';
  eval { $it->refresh };
  like $@, qr/column family 'day2' has been dropped/, 'but cannot be refreshed';
  undef $it;
  $db->put('a', 1);
  $db->flush;
  ok !(grep {-e} @$files), 'deleted with the next flush once the iterator is gone';
};

subtest 'names are bytes' => sub {
  my $name     = "caf\xe9";
  my $upgraded = $name;
  utf8::upgrade $upgraded;
  my $db = RocksDB::XS->open(
    "$dir/names",
    options         => {create_if_missing => 1, create_missing_column_families => 1},
    column_families => {$name             => {}}
  );
  ok $db->column_family($upgraded), 'upgraded name finds the column family';
  eval { $db->create_column_family($upgraded) };
  isa_ok $@, 'RocksDB::XS::Error', 'same name cannot be created twice';
  is_deeply [sort $db->column_families], [sort 'default', $name], 'one column family';
  eval { $db->column_family("\x{263a}") };
  like $@, qr/Wide character/, 'wide characters are refused';
  eval { $db->create_column_family("a\0b") };
  like $@, qr/column family name must not contain zero bytes/, 'zero bytes are refused';
  eval { RocksDB::XS->open("$dir/names0", options => {create_if_missing => 1}, column_families => {"a\0b" => {}}) };
  like $@, qr/column family name must not contain zero bytes/, 'also by open';
};

done_testing;
