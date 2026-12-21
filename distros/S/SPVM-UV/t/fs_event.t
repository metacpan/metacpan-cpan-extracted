use Test::More;

use strict;
use warnings;
use lib 't/lib';

use File::Temp ();

use SPVM 'TestCase::UV::FsEvent';

my $api = SPVM::api();

# $api->enable_record_object;

my $start_memory_blocks_count = $api->get_memory_blocks_count;

{
  {
    my $tmp_dir = File::Temp->newdir;
    my $tmp_dir_path = "$tmp_dir";
    # Convert short path to long path on Windows to avoid libuv fs-event assertion failure
    if ($^O eq 'MSWin32') {
      require Win32;
      $tmp_dir_path = Win32::GetLongPathName($tmp_dir_path);
    }
    ok(SPVM::TestCase::UV::FsEvent->fs_event($tmp_dir_path));
  }
  {
    my $tmp_dir = File::Temp->newdir;
    my $tmp_dir_path = "$tmp_dir";
    # Convert short path to long path on Windows to avoid libuv fs-event assertion failure
    if ($^O eq 'MSWin32') {
      require Win32;
      $tmp_dir_path = Win32::GetLongPathName($tmp_dir_path);
    }
    ok(SPVM::TestCase::UV::FsEvent->fs_event_constants($tmp_dir_path));
  }
}

$api->destroy_runtime_permanent_vars;

my $end_memory_blocks_count = $api->get_memory_blocks_count;
is($end_memory_blocks_count, $start_memory_blocks_count);

# warn $api->dump_recorded_objects;

done_testing;
