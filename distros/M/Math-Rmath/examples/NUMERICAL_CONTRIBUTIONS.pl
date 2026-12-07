#!/usr/bin/env perl
# Author: Dr Suman Khanal
# Run from the distribution root: perl -Mblib examples/NUMERICAL_CONTRIBUTIONS.pl
use v5.36;
use Test::More;
use Math::Rmath;  # Also loads the sole RNG class, Math::Rmath::RNG.

# Preserve normal seeded behavior while allowing a finite-weight sum to overflow.
my $huge_rng = Math::Rmath::RNG->new(seed => 987);
my $unit_rng = Math::Rmath::RNG->new(seed => 987);
my $counts = rmultinom(6, size => 20, prob => [1e308, 1e308], rng => $huge_rng);
my $reference = rmultinom(6, size => 20, prob => [.5, .5], rng => $unit_rng);
is_deeply($counts->to_arrayref, $reference->to_arrayref,
    'equal huge weights match the exactly normalized probabilities');
is_deeply($huge_rng->state, $unit_rng->state, 'equal cases consume the same RNG state');
my $flat = $counts->to_arrayref;  # Each consecutive pair is one sample.
for my $sample (0 .. 5) {
    is($flat->[2*$sample] + $flat->[2*$sample+1], 20, "sample $sample conserves counts");
}
is_deeply(rmultinom(2, size => 7, prob => [0, 1e308, 0])->to_arrayref,
    [0,7,0,0,7,0], 'zero-weight categories stay empty');
my $before = $huge_rng->state;
my $accepted = eval { rmultinom(1, size => 20, prob => [0,0], rng => $huge_rng); 1 };
ok(!$accepted, 'an all-zero weight vector is rejected');
is_deeply($huge_rng->state, $before, 'rejected weights consume no RNG state');

# Exact binary remainders have exact expectations. Decimal quotient boundaries
# need a narrowly scoped portability bound, not relaxed checks for all inputs.
is_deeply((mv(-5.5, 5.5) % 2)->to_arrayref, [.5, 1.5], 'R-style floor remainder');
my $remainder = (mv(1) % .1)->to_scalar;
my $bound = 8 * 2**-52 * .1;
ok($remainder >= 0 && $remainder <= .1 &&
    ($remainder <= $bound || abs($remainder-.1) <= $bound),
    'decimal quotient boundary stays close to either permitted endpoint');

# Stable log-space identities avoid constructing overflowing exp(1000).
cmp_ok(abs(mv(1000,1000)->logspace_sum->to_scalar - (1000+log(2))),
    '<=', 8 * 2**-52 * (1000+log(2)), 'shifted log sum follows the analytical identity');
is(mv([])->logspace_sum->to_scalar, -Inf, 'empty log sum is log(0)');
ok(!defined(mv(NA,NaN,1000)->logspace_sum->to_scalar), 'NA takes precedence over NaN');
is(mv(NA,NaN,1000)->logspace_sum(na_rm => true)->to_scalar, 1000,
    'na_rm removes both missing classes');

# These vector reductions are not standalone Rmath functions. Their public
# storage/results remain double even though the algorithms avoid bad intermediates.
is(mv(1e308,1e308)->mean->to_scalar, 1e308, 'mean avoids intermediate sum overflow');
is(mv(1e308,1e-308,-1e308)->sum->to_scalar, 1e-308, 'integer accumulation retains cancellation');
is(mv(-1e200,1e200)->var->to_scalar, Inf, 'unrepresentable variance overflows');
cmp_ok(abs(mv(-1e200,1e200)->sd->to_scalar/(sqrt(2)*1e200)-1),
    '<', 5e-15, 'SD remains representable because sqrt precedes rescaling');
is(mv(0,1e-200)->var->to_scalar, 0, 'unrepresentable tiny variance underflows');
cmp_ok(abs(mv(0,1e-200)->sd->to_scalar/(sqrt(.5)*1e-200)-1),
    '<', 5e-15, 'tiny SD remains nonzero');
done_testing;
