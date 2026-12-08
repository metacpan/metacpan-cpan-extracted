use strict;
use warnings;

use Test::More;

eval { require Test::Pod::Coverage; Test::Pod::Coverage->VERSION(1.08); 1 }
  or plan skip_all => 'Test::Pod::Coverage 1.08 required for testing POD coverage';

# The all-caps subs are internal constants (use constant), not methods
Test::Pod::Coverage::all_pod_coverage_ok({ also_private => [ qr/^[A-Z_]+$/ ] });
