use strict;
use warnings;
use Test::More;

plan skip_all => 'Test::Pod::Coverage 1.04+ required' unless eval 'use Test::Pod::Coverage 1.04; 1';

# Private (underscore) helpers, DESTROY and CLONE_SKIP are implementation details
all_pod_coverage_ok({trustme => [qr/^(?:DESTROY|CLONE_SKIP)$/]});
