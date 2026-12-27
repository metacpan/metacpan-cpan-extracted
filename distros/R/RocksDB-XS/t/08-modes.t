use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir  = tempdir(CLEANUP => 1);
my $path = "$dir/db";
my $db   = RocksDB::XS->open(
  $path,
  options         => {create_if_missing => 1, create_missing_column_families => 1},
  column_families => {extra             => undef}
);
$db->put('a', 1);
$db->column_family('extra')->put('x', 'y');
$db->flush;

subtest 'read-only alongside a writer' => sub {
  my $ro = RocksDB::XS->open($path, read_only => 1);
  ok $ro->snapshot, 'read-only instances support snapshots';
  is $ro->get('a'),                         1,   'reads';
  is $ro->column_family('extra')->get('x'), 'y', 'column families are opened';
  for my $write (
    sub { $ro->put('b', 2) },
    sub { $ro->delete('a') },
    sub { $ro->merge('a', 1) },
    sub { $ro->delete_range('a', 'b') },
    sub { $ro->write(RocksDB::XS::WriteBatch->new) },
    sub { $ro->flush },
    sub { $ro->compact_range },
    sub { $ro->flush_wal },
    sub { $ro->create_column_family('new') },
    sub { $ro->drop_column_family($ro->column_family('extra')) },
    sub { $ro->begin_transaction },
    sub { $ro->ingest(['x.sst']) },
    sub { $ro->column_family('extra')->put('b', 2) }
    )
  {
    eval { $write->() };
    like $@, qr/opened read-only/, 'write refused';
  }
  eval { $ro->try_catch_up_with_primary };
  like $@, qr/needs a secondary instance/, 'not a secondary';
};

subtest 'secondary follows the primary' => sub {
  my $secondary = RocksDB::XS->open($path, secondary => "$dir/secondary", options => {max_open_files => -1});
  is $secondary->get('a'), 1, 'sees existing data';
  $db->put('b', 2);
  $db->flush;
  is $secondary->get('b'), undef, 'not yet';
  $secondary->try_catch_up_with_primary;
  is $secondary->get('b'), 2, 'after catching up';
  eval { $secondary->put('c', 3) };
  like $@, qr/opened read-only/, 'secondaries cannot write';
  eval { $db->try_catch_up_with_primary };
  like $@, qr/needs a secondary instance/, 'primary cannot catch up';
  eval { $secondary->snapshot };
  like $@, qr/snapshots are not supported by secondary instances/, 'no silently ignored snapshots';
};

subtest 'readers cannot make copies' => sub {
  $db->put('unflushed', 1);
  my $backups = RocksDB::XS::BackupEngine->open("$dir/backups");
  for my $args ([read_only => 1], [secondary => "$dir/secondary2", options => {max_open_files => -1}]) {
    my $reader = RocksDB::XS->open($path, @$args);
    is $reader->get('unflushed'), 1, "$args->[0] sees unflushed data";
    eval { $reader->checkpoint("$dir/copy") };
    like $@, qr/opened read-only/, 'checkpoint would lack it';
    eval { $backups->create_new_backup($reader) };
    like $@, qr/opened read-only/, 'backup would lack it';
  }
};

subtest 'ttl' => sub {
  my $ttl = RocksDB::XS->open("$dir/ttl", options => {create_if_missing => 1}, ttl => 1);
  my $cf  = $ttl->create_column_family('later');
  $ttl->put('short', 'lived');
  $cf->put('short', 'lived');
  is $ttl->get('short'), 'lived', 'still there';
  sleep 2;
  $ttl->compact_range;
  $cf->compact_range;
  is $ttl->get('short'), undef, 'expired entries are dropped by compaction';
  is $cf->get('short'),  undef, 'column families created later expire too';

  my $writer = RocksDB::XS::SstFileWriter->new;
  $writer->open("$dir/ttl.sst");
  $writer->put('k', 'hello world');
  $writer->finish;
  eval { $ttl->ingest(["$dir/ttl.sst"]) };
  like $@, qr/ingest is not supported with ttl/, 'ingested values would lose their last 4 bytes';
  eval { $cf->ingest(["$dir/ttl.sst"]) };
  like $@, qr/ingest is not supported with ttl/, 'also for column families';

  my $keep = RocksDB::XS->open("$dir/ttl-keep", options => {create_if_missing => 1}, ttl => 3600);
  $keep->put($_, 'hello') for qw(a b c);
  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->single_delete('a');
  eval { $keep->write($batch) };
  like $@, qr/single_delete in write batches is not supported with ttl/, 'RocksDB would skip the deletion';
  $batch->clear;
  $batch->delete('b');
  $keep->write($batch);
  is $keep->get('b'), undef, 'cleared batch can be written';
  $keep->single_delete('a');
  is $keep->get('a'), undef, 'direct single_delete works';
  $keep->flush;
  is length(RocksDB::XS->open("$dir/ttl-keep", read_only => 1)->get('c')), 9, 'documented: timestamps without ttl';
};

subtest 'ttl with values written without it' => sub {
  RocksDB::XS->open("$dir/short", options => {create_if_missing => 1})->put('a', 1);
  my $ttl = RocksDB::XS->open("$dir/short", ttl => 3600);
  eval { $ttl->get('a') };
  is ref $@ && $@->code, 'Corruption', 'get';
  $ttl->close;

  # Its own process, because RocksDB aborts if it was built with assertions, like in Debian
  my $code = <<'EOF';
open STDERR, '>&', \*STDOUT;
my $it = RocksDB::XS->open(shift, ttl => 3600)->iterator;
$it->seek_to_first;
eval { $it->value };
print ref $@ && $@->code;
EOF
  open my $fh, '-|', $^X, (map {"-I$_"} @INC), '-MRocksDB::XS', '-e', $code, "$dir/short" or die $!;
  like join('', <$fh>), qr/^Corruption|Assertion.*SanityCheckTimestamp/m, 'iterator';
};

subtest 'destroy and repair' => sub {
  my $tmp = RocksDB::XS->open("$dir/tmp", options => {create_if_missing => 1});
  $tmp->put('a', 1);
  $tmp->close;
  RocksDB::XS->repair("$dir/tmp");
  is(RocksDB::XS->open("$dir/tmp")->get('a'), 1, 'repaired database works');
  RocksDB::XS->destroy("$dir/tmp");
  eval { RocksDB::XS->open("$dir/tmp") };
  is $@->code, 'InvalidArgument', 'destroyed';
  eval { RocksDB::XS->destroy("$dir/tmp", options => {bogus => 1}) };
  is $@->code, 'InvalidArgument', 'bad options';
  eval { RocksDB::XS->repair("$dir/tmp", options => {bogus => 1}) };
  is $@->code, 'InvalidArgument', 'bad options';
};

subtest 'paths and arguments are checked' => sub {
  my $victim = "$dir/victim";
  RocksDB::XS->open($victim, options => {create_if_missing => 1})->put('a', 1);
  eval { RocksDB::XS->destroy("$victim\0other") };
  like $@, qr/path must not contain zero bytes/, 'destroy with zero byte';
  eval { RocksDB::XS->destroy(undef) };
  like $@, qr/path must be defined/, 'destroy without path';
  eval { RocksDB::XS->open("$victim\0other") };
  like $@, qr/path must not contain zero bytes/, 'open with zero byte';
  eval { RocksDB::XS->open($victim, secondary => "$dir/s\0x") };
  like $@, qr/secondary must not contain zero bytes/, 'secondary with zero byte';

  for my $method (qw(destroy repair list_column_families)) {
    eval { RocksDB::XS->$method($victim, option => {}) };
    like $@, qr/unknown $method option 'option' at \Q${\__FILE__}\E line/, "$method with unknown argument";
  }
  is(RocksDB::XS->open($victim)->get('a'), 1, 'database is untouched');
};

# RocksDB takes only one set of options for all column families
subtest 'documented: limits of repair' => sub {
  my $families = "$dir/repair-families";
  {
    my $tmp = RocksDB::XS->open($families, options => {create_if_missing => 1});
    $tmp->put('a', 1);
    $tmp->create_column_family('unflushed')->put('a', 1);
  }
  RocksDB::XS->repair($families);
  is_deeply [RocksDB::XS->list_column_families($families)], ['default'], 'unflushed column family is lost';
  is(RocksDB::XS->open($families)->get('a'), 1, 'default column family is not');

  my $mixed = "$dir/repair-mixed";
  my %rev   = (column_families => {rev => {comparator => 'rocksdb.ReverseBytewiseComparator'}});
  {
    my $tmp = RocksDB::XS->open($mixed, options => {create_if_missing => 1, create_missing_column_families => 1}, %rev);
    $tmp->column_family('rev')->put($_, 1) for qw(a b);
    $tmp->column_family('rev')->flush;
  }
  ok(RocksDB::XS->open($mixed, %rev), 'opens before');
  RocksDB::XS->repair($mixed);
  eval { RocksDB::XS->open($mixed, %rev) };
  is ref $@ && $@->code, 'InvalidArgument', 'but not after repairing with another comparator';
};

done_testing;
