use strict;
use warnings;
use Test::More;

plan skip_all => 'Test::Pod::Coverage 1.04+ required' unless eval 'use Test::Pod::Coverage 1.04; 1';

# Everything public is documented
all_pod_coverage_ok();
