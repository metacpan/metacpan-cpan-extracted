
#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 12;
use GO::TermFinder::Native;

# GTF-015:
#
# Constructing a Distributions object with a maximum
# population size of zero previously caused an
# out-of-bounds write during factorial cache
# initialization.
#
# This test verifies the expected public behavior.
# AddressSanitizer is required to reliably detect
# the original invalid memory write.

# Zero-sized population.

my $zero =
    GO::TermFinder::Native::Distributions->new(0);

isa_ok(
    $zero,
    'GO::TermFinder::Native::Distributions'
);

is(
    $zero->logFactorial(0),
    0,
    'Zero population: log(0!) is zero'
);

is(
    $zero->logNCr(0, 0),
    0,
    'Zero population: log(C(0,0)) is zero'
);

is(
    $zero->hypergeometric(0, 0, 0, 0),
    1,
    'Zero population: PMF is one'
);

is(
    $zero->pValueByHypergeometric(0, 0, 0, 0),
    1,
    'Zero population: upper-tail probability is one'
);

# Population of one, to verify that removing the
# special-case initialization of index 1 has not
# changed the behavior for small positive populations.

my $one =
    GO::TermFinder::Native::Distributions->new(1);

isa_ok(
    $one,
    'GO::TermFinder::Native::Distributions'
);

is(
    $one->logFactorial(0),
    0,
    'Population of one: log(0!) is zero'
);

is(
    $one->logFactorial(1),
    0,
    'Population of one: log(1!) is zero'
);

is(
    $one->logNCr(1, 0),
    0,
    'Population of one: log(C(1,0)) is zero'
);

is(
    $one->logNCr(1, 1),
    0,
    'Population of one: log(C(1,1)) is zero'
);

is(
    $one->hypergeometric(1, 1, 1, 1),
    1,
    'Population of one: PMF is one'
);

is(
    $one->pValueByHypergeometric(1, 1, 1, 1),
    1,
    'Population of one: upper-tail probability is one'
);
