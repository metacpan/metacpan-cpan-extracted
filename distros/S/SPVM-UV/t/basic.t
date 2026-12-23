use Test::More;

use strict;
use warnings;
use lib 't/lib';

use SPVM 'TestCase::UV';

use SPVM 'UV';
use SPVM::UV;

my $api = SPVM::api();

# $api->enable_record_object;

my $start_memory_blocks_count = $api->get_memory_blocks_count;

ok(SPVM::TestCase::UV->close);

ok(SPVM::TestCase::UV->stop);

ok(SPVM::TestCase::UV->init_exception);

ok(SPVM::TestCase::UV->translate_sys_error);

if ($^O eq 'linux') {
  ok(SPVM::TestCase::UV->loop_fork);
}

# Version check
is($SPVM::UV::VERSION, $api->get_version_string("UV"));

$api->destroy_runtime_permanent_vars;

my $end_memory_blocks_count = $api->get_memory_blocks_count;
is($end_memory_blocks_count, $start_memory_blocks_count);

# warn $api->dump_recorded_objects;

done_testing;
