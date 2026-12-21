use Test::More;

use strict;
use warnings;
use lib 't/lib';

use SPVM 'TestCase::UV::TCP';

ok(SPVM::TestCase::UV::TCP->tcp);

my $api = SPVM::api();

# $api->enable_record_object;

my $start_memory_blocks_count = $api->get_memory_blocks_count;

ok(SPVM::TestCase::UV::TCP->tcp);

ok(SPVM::TestCase::UV::TCP->connect);

$api->destroy_runtime_permanent_vars;

my $end_memory_blocks_count = $api->get_memory_blocks_count;
is($end_memory_blocks_count, $start_memory_blocks_count);

# warn $api->dump_recorded_objects;

done_testing;
