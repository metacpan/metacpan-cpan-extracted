#!/usr/bin/env python3
"""Exact values for t/binom_test.edges.R.mpmath.t (mpmath, 60 digits).

Run: python3 t/binom_test.edges.py
and paste the rows into @EXACT of t/binom_test.edges.R.mpmath.t, which never
runs this file.  Every probability is a multiple of a power of two, so that it
is the same number on a double, a long double and a __float128 perl.

p-value: the sum of the binomial pmf over the tail, or for two.sided over R's
set { i : pmf(i) <= pmf(x) * (1 + 1e-7) }.  Bounds: the root, by bisection, of
the Clopper-Pearson equation P(X >= x; lo) = alpha, P(X <= x; hi) = alpha.
"""
from mpmath import mp, mpf, loggamma, exp, log, floor, ceil

mp.dps = 60


def pmf(k, n, p):
    return exp(loggamma(n + 1) - loggamma(k + 1) - loggamma(n - k + 1)
               + k * log(p) + (n - k) * log(1 - p))


def run(k, n, p, step):
    """Sum of the pmf from k away from the mean, k stepping by +1 or -1."""
    t = s = pmf(k, n, p)
    while 0 <= k + step <= n:
        if step > 0:
            t = t * (n - k) * p / ((k + 1) * (1 - p))
        else:
            t = t * k * (1 - p) / ((n - k + 1) * p)
        k += step
        s += t
        if t < s * mpf(10) ** -55:
            break
    return s


def upper(k, n, p):  # P(X >= k)
    if k <= 0:
        return mpf(1)
    if k > n:
        return mpf(0)
    return run(k, n, p, 1) if k > n * p else 1 - run(k - 1, n, p, -1)


def lower(k, n, p):  # P(X <= k)
    if k < 0:
        return mpf(0)
    if k >= n:
        return mpf(1)
    return run(k, n, p, -1) if k < n * p else 1 - run(k + 1, n, p, 1)


def two_sided(x, n, p):
    m = n * p
    if x == m:
        return mpf(1)
    lim = pmf(x, n, p) * (1 + mpf(10) ** -7)
    if x < m:
        far = sum(1 for i in range(int(ceil(m)), n + 1) if pmf(i, n, p) <= lim)
        v = lower(x, n, p) + upper(n - far + 1, n, p)
    else:
        far = sum(1 for i in range(0, int(floor(m)) + 1) if pmf(i, n, p) <= lim)
        v = lower(far - 1, n, p) + upper(x, n, p)
    return min(v, mpf(1))


def root(f):
    """The zero of an increasing f on (0, 1), to 25 digits relative."""
    lo, hi = mpf(0), mpf(1)
    while hi - lo > hi * mpf(10) ** -25:
        mid = (lo + hi) / 2
        if f(mid) < 0:
            lo = mid
        else:
            hi = mid
    return (lo + hi) / 2


HALF = (1, 1)
C95 = (15, 4)  # 15/16: an ordinary level that is exact in binary
CASES = [  # x, n, p = a/2**b, conf_level = a/2**b
    # conf_level near 1, where 1 - alpha rounds
    (0, 1917, (1, 10), (2**50 - 1, 50)), (0, 59, (3, 10), (2**48 - 1, 48)),
    (277, 505, (239, 8), (2**49 - 1, 49)), (29, 94, HALF, (2**50 - 1, 50)),
    (6, 10, HALF, (2**53 - 1, 53)), (0, 10, HALF, (2**53 - 1, 53)),
    (6, 10, HALF, (2**33 - 1, 33)), (1, 14, (3, 3), (2**47 - 1, 47)),
    (13, 14, (3, 3), (2**47 - 1, 47)),
    # conf_level near 0
    (6, 12, (1, 4), (1, 34)), (55, 254, HALF, (1, 33)), (6, 10, HALF, (1, 60)),
    # each side of the mean, with p on each side of 1/2 and of 1/10
    (3, 20, (3, 3), C95), (12, 20, (3, 3), C95), (1, 20, (3, 5), C95),
    (5, 20, (3, 5), C95), (19, 20, (29, 5), C95), (15, 20, (29, 5), C95),
    (0, 20, (3, 5), C95), (20, 20, (29, 5), C95), (0, 20, (29, 5), C95),
    (20, 20, (3, 5), C95), (0, 7, (3, 3), C95), (7, 7, (5, 3), C95),
    (40, 100, (5, 3), C95), (80, 100, (5, 3), C95), (62, 100, (5, 3), C95),
    (63, 100, (5, 3), C95), (3, 1000, (1, 10), C95), (0, 1000, (1, 10), C95),
    (999, 1000, (1023, 10), C95), (995, 1000, (1023, 10), C95),
    (330, 1000, (3, 3), C95), (420, 1000, (3, 3), C95),
    # x at the mean, and pmf ties across it
    (8, 32, (1, 2), C95), (9, 20, HALF, C95), (11, 20, HALF, C95),
    (1, 3, HALF, C95), (0, 1, (1, 2), C95), (1, 1, (1, 2), C95),
    # x = 0 and x = n, where a pmf of the wrong size moves the far boundary
    (0, 256, (25, 8), C95), (0, 235, (23, 8), C95),
    (256, 256, (231, 8), C95), (235, 235, (233, 8), C95),
    # far tails
    (190, 200, (1, 4), C95), (5, 200, (15, 4), C95),
]

if __name__ == '__main__':
    def lit(v):
        return '0' if v == 0 else '1' if v == 1 else mp.nstr(v, 21)

    for x, n, (pa, pb), (ca, cb) in CASES:
        p, c = mpf(pa) / mpf(2) ** pb, mpf(ca) / mpf(2) ** cb
        for alt in ('two.sided', 'less', 'greater'):
            pv = {'two.sided': two_sided, 'less': lower, 'greater': upper}[alt](x, n, p)
            al = (1 - c) / (2 if alt == 'two.sided' else 1)
            lo = mpf(0) if alt == 'less' or x == 0 else root(lambda q: upper(x, n, q) - al)
            hi = mpf(1) if alt == 'greater' or x == n else root(lambda q: al - lower(x, n, q))
            print("\t[ %d, %d, [%d, %d], [%d, %d], '%s', %s, %s, %s ]," % (
                x, n, pa, pb, ca, cb, alt, lit(pv), lit(lo), lit(hi)))
