#!/usr/bin/perl

use strict;
use warnings;
use diagnostics;

use Test::More tests => 15;

# File       : GO-TermFinder-Native.t
# Author     : Ihab A.B. Awad
# Date Begun : October 13th 2004
#
# This file tests the native math functions in
# GO::TermFinder::Native.

use GO::TermFinder::Native;

$| = 1;

my $d = GO::TermFinder::Native::Distributions->new(8192);

# Allow for floating-point differences arising from
# calculations performed in log space.

my $relativeTolerance = 1e-10;

sub checkClose {
    my ($observed, $expected, $description) = @_;

    my $absoluteError = abs($observed - $expected);
    my $allowedError = $relativeTolerance * abs($expected);

    ok($absoluteError <= $allowedError, $description)
        or diag(
            sprintf(
                "Expected: %.17g\nObserved: %.17g\n" .
                "Absolute error: %.17g\nAllowed error: %.17g",
                $expected,
                $observed,
                $absoluteError,
                $allowedError
            )
        );
}

# ------------------------------------------------------------
# Tests 1-11: log factorials
# ------------------------------------------------------------

my @factorials = (1, 1);

for (my $i = 2; $i <= 10; $i++) {
    $factorials[$i] = $factorials[$i-1] * $i;
}

for (my $i = 0; $i <= 10; $i++) {
    checkClose(
        $d->logFactorial($i),
        log($factorials[$i]),
        "logFactorial($i)"
    );
}

# ------------------------------------------------------------
# Test 12: log binomial coefficient
# ------------------------------------------------------------

{
    my $n = 10;
    my $r = 6;

    my $nChooseR =
        $factorials[$n] /
        ($factorials[$r] * $factorials[$n-$r]);

    checkClose(
        $d->logNCr($n, $r),
        log($nChooseR),
        "logNCr(10, 6)"
    );
}

# ------------------------------------------------------------
# Test 13: hypergeometric probability mass
# ------------------------------------------------------------
#
# N = population size
# M = successes in the population
# n = sample size
# x = observed successes
#
# P(X = x) = C(M,x) * C(N-M,n-x) / C(N,n)
#
# For this example:
#
# P(X = 3) = C(4,3) * C(6,2) / C(10,5)
#          = 4 * 15 / 252
#          = 60 / 252

my $M = 4;
my $N = 10;
my $n = 5;
my $x = 3;

my $expectedProbability = 60 / 252;

checkClose(
    $d->hypergeometric($x, $n, $M, $N),
    $expectedProbability,
    "Hypergeometric probability mass"
);

# ------------------------------------------------------------
# Test 14: upper-tail probability by direct summation
# ------------------------------------------------------------
#
# The maximum possible number of successes is min(n,M).
# In this example, X can be 3 or 4 in the upper tail.
#
# P(X = 3) = 60 / 252
# P(X = 4) =  6 / 252
#
# P(X >= 3) = 66 / 252 = 11 / 42

my $expectedUpperTail = (60 + 6) / 252;

my $observedPvalue =
    $d->pValueByHypergeometric($x, $n, $M, $N);

checkClose(
    $observedPvalue,
    $expectedUpperTail,
    "Hypergeometric upper-tail probability"
);

# ------------------------------------------------------------
# Test 15: upper-tail probability by complementary calculation
# ------------------------------------------------------------
#
# P(X = 0) = C(4,0) * C(6,5) / 252 =   6 / 252
# P(X = 1) = C(4,1) * C(6,4) / 252 =  60 / 252
# P(X = 2) = C(4,2) * C(6,3) / 252 = 120 / 252
#
# P(X >= 3) = 1 - P(X < 3)

my $expectedComplement = 1 - (6 + 60 + 120) / 252;

checkClose(
    $observedPvalue,
    $expectedComplement,
    "Hypergeometric upper-tail probability by complement"
);
