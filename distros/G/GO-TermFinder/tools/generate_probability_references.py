#!/usr/bin/env python3

from math import comb
from fractions import Fraction
from decimal import Decimal, localcontext


def hypergeometric(x, n, M, N):
    lower = max(0, n + M - N)
    upper = min(n, M)

    if not lower <= x <= upper:
        return Fraction(0)

    return Fraction(
        comb(M, x) * comb(N - M, n - x),
        comb(N, n)
    )


def upper_tail(x, n, M, N):
    lower = max(x, 0, n + M - N)
    upper = min(n, M)

    numerator = sum(
        comb(M, i) * comb(N - M, n - i)
        for i in range(lower, upper + 1)
    )

    return Fraction(numerator, comb(N, n))


def format_probability(value):
    with localcontext() as ctx:
        ctx.prec = 50

        result = (
            Decimal(value.numerator)
            / Decimal(value.denominator)
        )

        return format(result, ".20e")


# Arguments: x, n, M, N

cases = [
    (3,       5,      4,     10),
    (2,      10,     20,    100),
    (8,      10,     20,    100),
    (5,      50,    100,   6000),
    (20,     50,    100,   6000),
    (100,   100,    100,   6000),
    (250,   500,   3000,   6000),
    (10,    100,    200,  20000),
    (100,   500,   1000,  20000),
    (500,   500,    500,  20000),
    (1,     100,     10,  30000),
    (600,  1000,  15000,  30000),
    (20,    500,   1000, 100000),
    (1,       1,      1, 100000),

    # Valid boundary conditions

    (0,       0,     20,    100),
    (0,      10,      0,    100),
    (10,     10,    100,    100),
    (20,    100,     20,    100),
    (0,      10,     20,    100),
    (8,      10,     98,    100),
]


print("x\tn\tM\tN\tPMF\tUpperTail")

for x, n, M, N in cases:
    pmf = hypergeometric(x, n, M, N)
    tail = upper_tail(x, n, M, N)

    print(
        x,
        n,
        M,
        N,
        format_probability(pmf),
        format_probability(tail),
        sep="\t"
    )
