# Generator for the %MPMATH lower limits of t/age_standardize.edges.R.mpmath.t.
# Run with
#     python3 t/age_standardize.edges.R.mpmath.py
# mpmath 1.3.0 at mp.dps = 60.  Each lower limit solves the defining equation
# P(shape, x) = alpha / 2 (the regularized lower incomplete gamma, mpmath's
# gammainc(..., regularized=True)) by bisection on log x, not through a library
# inverse, with shape = dsr^2 / v and scale = v / dsr as in the Fay-Feuer
# interval of t/age_standardize.R.fayfeuer.R.  The inputs are the dyadic counts,
# populations and weights of the "tiny" rows of t/age_standardize.edges.R.mpmath.R;
# alpha is 1 - conf_level with conf_level the double nearest 0.95 (the double
# build's value; a wider NV moves the quantile by about 5e-14 relative at the
# smallest shape here), or 2**-20 exactly.
# Each value is printed as [mantissa, binary exponent], so that the test can
# form it as mantissa * 2**exponent: on a build whose NV cannot hold it that
# product is 0, which is the answer R gives there.
from mpmath import mp, mpf, gammainc, exp, frexp, nstr

mp.dps = 60

def P(a, x):
    return gammainc(a, 0, x, regularized=True)

def lower(name, c, n, w, alpha, per=1):
    c = [mpf(x) for x in c]; n = [mpf(x) for x in n]; w = [mpf(x) for x in w]
    W = [x / sum(w) for x in w]
    dsr = sum(W[i] * c[i] / n[i] for i in range(len(c)))
    v = sum(W[i] ** 2 * c[i] / n[i] ** 2 for i in range(len(c)))
    shape, scale, p = dsr ** 2 / v, v / dsr, alpha / 2
    lo, hi = mpf(-60000), mpf(60)    # log x; the smallest quantile here is e^-30223
    for _ in range(400):             # 2**-400 of the bracket: far below 1e-17 relative
        m = (lo + hi) / 2
        if P(shape, exp(m)) < p:
            lo = m
        else:
            hi = m
    x = exp((lo + hi) / 2) * scale * per
    mant, e = frexp(x)
    print("\t'%s' => [ %s, %d ]," % (name, nstr(mant, 17), e))

a95 = 1 - mpf(0.95)
lower('tiny.c4',    [2**-4] * 2,  [128] * 2, [1, 1], a95)
lower('tiny.c7',    [2**-7] * 2,  [128] * 2, [1, 1], a95)
lower('tiny.c10',   [2**-10] * 2, [128] * 2, [1, 1], a95)
lower('tiny.c14',   [2**-14] * 2, [128] * 2, [1, 1], a95)
lower('tiny.c6.cl', [2**-6] * 2,  [128] * 2, [1, 1], mpf(2) ** -20)
lower('tiny.mixed', [2**-8, 3 * 2**-8, 0], [64, 128, 256], [1, 1, 2], a95, per=1024)
