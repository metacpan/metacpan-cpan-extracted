#!/usr/bin/env perl
#
# A design whose cell count, rows times columns, is past 2**32 is refused where
# a size_t has 32 bits.
#
# Provenance: hand-written; R has no such case.  Through 0.3508 lm() and glm()
# on the 32-bit perls of the local matrix (5.44.0-i686) multiplied the two in a
# size_t, allocated what was left after the wrap (2,704 cells for this design)
# and segfaulted filling it.  429,497 rows and a factor of 10,000 levels are
# 4,294,970,000 cells, 2,704 more than 2**32.  10,000 columns are fewer than
# lm_max_cols() allows at any NV width, so it is the cells that are refused.
#
# Where a size_t has 64 bits the product cannot wrap, and the fit would ask for
# 32 GB, so only the 32-bit perls run the fits.
require 5.010; use strict; use warnings FATAL => 'all';
use Config;
use Test::More;
use Stats::LikeR qw(lm glm);

plan skip_all => "a size_t has $Config{sizesize} bytes here, and the product cannot wrap" if $Config{sizesize} != 4;
my ($n, $p) = (429_497, 10_000);
my %d = (y => [map { $_ % 7 } 1 .. $n], g => [map { 'L' . $_ % $p } 1 .. $n]);
for (['lm', \&lm], ['glm', \&glm]) {
	my ($name, $f) = @$_;
	my $lived = eval { $f->(formula => 'y ~ g', data => \%d); 1 };
	ok(!$lived, "$name() refuses the design");
	like($@, qr/^\Q$name\E: a design of 429497 rows and 10000 columns is too large for this perl/, "$name() says why");
}
done_testing();
