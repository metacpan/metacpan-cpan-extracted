use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir     = tempdir(CLEANUP => 1);
my %options = (create_if_missing => 1, create_missing_column_families => 1, merge_operator => 'uint64add');

subtest 'bulk load' => sub {
  my $db = RocksDB::XS->open("$dir/db", options => \%options, column_families => {other => \%options});

  my $writer = RocksDB::XS::SstFileWriter->new(options => \%options);
  $writer->open("$dir/1.sst");
  $writer->put(pack('Q>', $_), "value $_") for 1 .. 1000;
  ok $writer->file_size > 0, 'file has a size';
  $writer->finish;

  $db->put(pack('Q>', 1), 'overwritten by ingest');
  $db->ingest(["$dir/1.sst"]);
  is $db->get(pack('Q>', 1)),    'value 1',    'ingested data wins';
  is $db->get(pack('Q>', 1000)), 'value 1000', 'all keys ingested';

  my $more = RocksDB::XS::SstFileWriter->new(options => \%options);
  $more->open("$dir/2.sst");
  $more->delete('a');
  $more->delete_range('b', 'c');
  $more->merge('n', pack('Q<', 5));
  $more->finish;
  $db->column_family('other')->ingest(["$dir/2.sst"], {move_files => 1, allow_blocking_flush => 1});
  ok !-e "$dir/2.sst", 'file was moved';
  is unpack('Q<', $db->column_family('other')->get('n')), 5, 'ingested into a column family';
};

subtest 'ingest options' => sub {
  my $db     = RocksDB::XS->open("$dir/opts", options => \%options);
  my $writer = RocksDB::XS::SstFileWriter->new;
  $writer->open("$dir/3.sst");
  $writer->put('k', 'v');
  $writer->finish;
  $db->ingest(["$dir/3.sst"],
    {snapshot_consistency => 1, allow_global_seqno => 1, allow_blocking_flush => 1, ingest_behind => 0});
  is $db->get('k'), 'v', 'ingested';
  eval { $db->ingest(["$dir/3.sst"], {move => 1}) };
  like $@, qr/unknown ingest option 'move'/, 'unknown option';
  eval { $db->ingest([]) };
  like $@, qr/at least one file/, 'no files';
  eval { $db->ingest("$dir/3.sst") };
  like $@, qr/array reference of file names/, 'not an array';
  eval { $db->ingest(["$dir/missing.sst"]) };
  isa_ok $@, 'RocksDB::XS::Error', 'missing file';
};

subtest 'file names' => sub {
  my $db = RocksDB::XS->open("$dir/names", options => \%options);
  utf8::upgrade(my $latin1 = "caf\x{e9}");
  my %names = (latin1 => $latin1, wide => "\x{65e5}");
  for my $key (sort keys %names) {
    my $file   = "$dir/$names{$key}.sst";
    my $writer = RocksDB::XS::SstFileWriter->new;
    $writer->open($file);
    $writer->put($key, 1);
    $writer->finish;
    ok eval { $db->ingest([$file]); 1 }, "$key: same file as the writer" or diag $@;
    is $db->get($key), 1, "$key: ingested";
  }
  eval { $db->ingest([undef]) };
  like $@, qr/file name must be defined/, 'undef';
  eval { $db->ingest(["$dir/3.sst\0x"]) };
  like $@, qr/file name must not contain zero bytes/, 'zero byte';
};

subtest 'errors' => sub {
  my $writer = RocksDB::XS::SstFileWriter->new;
  $writer->open("$dir/4.sst");
  $writer->put('b', 1);
  eval { $writer->put('a', 2) };
  is $@->code, 'InvalidArgument', 'keys must be added in order';
  eval { $writer->put(undef, 1) };
  like $@, qr/key must be defined/, 'undef key';
  eval { $writer->merge('c', 1) };
  is ref $@ && $@->code, 'NotSupported', 'merge needs a merge operator';
  eval { $writer->delete_range('c', undef) };
  like $@, qr/limit key must be defined/, 'undef range limit';

  my $empty = RocksDB::XS::SstFileWriter->new;
  $empty->open("$dir/5.sst");
  eval { $empty->finish };
  isa_ok $@, 'RocksDB::XS::Error', 'empty file';

  eval { RocksDB::XS::SstFileWriter->new(options => {bogus => 1}) };
  is $@->code, 'InvalidArgument', 'bad options';
  eval { RocksDB::XS::SstFileWriter->new(opts => {}) };
  like $@, qr/unknown option 'opts'/, 'unknown argument';
  eval { RocksDB::XS::SstFileWriter->new->open("$dir/no/such/dir/x.sst") };
  isa_ok $@, 'RocksDB::XS::Error', 'bad path';
};

done_testing;
