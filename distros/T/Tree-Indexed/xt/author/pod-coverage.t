use strict;
use warnings;
use Test::More;

# every public method is documented (XS and PP are documented in Tree::Indexed)
eval 'use Test::Pod::Coverage 1.00; 1'
  or plan skip_all => 'Test::Pod::Coverage required';

plan tests => 4;
pod_coverage_ok($_, { also_private => [qr/^[A-Z_]+$/] })
  for qw(Tree::Indexed Tree::Indexed::Data Tree::Indexed::Node Tree::Indexed::Simple);
