use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);

subtest 'error objects' => sub {
  eval { RocksDB::XS->open("$dir/missing") };
  my $line = __LINE__ - 1;
  my $err  = $@;
  isa_ok $err, 'RocksDB::XS::Error';
  is $err->code, 'InvalidArgument', 'code';
  like $err->message, qr/^Invalid argument: .*does not exist/, 'message is the RocksDB status';
  is $err->file, __FILE__,                                          'file';
  is $err->line, $line,                                             'line';
  is "$err",     $err->message . " at @{[__FILE__]} line $line.\n", 'stringifies like die';
  ok !!$err, 'true in boolean context';
};

subtest 'database lock' => sub {
  my $db = RocksDB::XS->open("$dir/locked", options => {create_if_missing => 1});
  eval { RocksDB::XS->open("$dir/locked") };
  is $@->code, 'IOError', 'second writer is refused';
  like $@->message, qr/lock/i, 'about the lock';
};

subtest 'corruption' => sub {
  my $path = "$dir/corrupt";
  my $db   = RocksDB::XS->open($path, options => {create_if_missing => 1, compression => 'kNoCompression'});
  $db->put("key$_", 'v' x 100) for 1 .. 100;
  $db->flush;
  $db->close;

  opendir my $dh, $path or die "$path: $!";
  my ($sst) = grep {/\.sst$/} readdir $dh;
  ok $sst, 'flushed to an SST file';
  open my $fh, '+<', "$path/$sst" or die "$sst: $!";
  binmode $fh;
  seek $fh, 10, 0;
  print {$fh} "\xff" x 100;
  close $fh;

  $db = RocksDB::XS->open($path);
  eval { $db->get('key1', {verify_checksums => 1}) };
  isa_ok $@, 'RocksDB::XS::Error';
  is $@->code, 'Corruption', 'corrupted block detected';
  eval { $db->multi_get([qw(key1 key10)], {verify_checksums => 1}) };
  is ref $@ && $@->code, 'Corruption', 'multi_get throws instead of returning undef';
};

subtest 'all codes are recognized' => sub {
  my %prefixes = (
    'NotFound: x'                      => 'NotFound',
    'Corruption: x'                    => 'Corruption',
    'Not implemented: x'               => 'NotSupported',
    'Invalid argument: x'              => 'InvalidArgument',
    'IO error: x'                      => 'IOError',
    'Merge in progress: x'             => 'MergeInProgress',
    'Result incomplete: x'             => 'Incomplete',
    'Shutdown in progress: x'          => 'ShutdownInProgress',
    'Operation timed out: x'           => 'TimedOut',
    'Operation aborted: x'             => 'Aborted',
    'Resource busy: x'                 => 'Busy',
    'Operation expired: x'             => 'Expired',
    'Operation failed. Try again.: x'  => 'TryAgain',
    'Compaction too large: x'          => 'CompactionTooLarge',
    'Column family dropped: x'         => 'ColumnFamilyDropped',
    'Something RocksDB added later: x' => 'Unknown'
  );
  for my $message (sort keys %prefixes) {
    eval { RocksDB::XS::_test_throw($message) };
    is $@->code,    $prefixes{$message}, $prefixes{$message};
    is $@->message, $message,            'message is kept';
  }
};

done_testing;
