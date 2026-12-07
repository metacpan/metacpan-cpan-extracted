/* Overflow-safe adapters for finite uniform intervals. GPL-2-or-later.
 * Ordinary intervals retain upstream algorithms and seeded consumption.
 * The vendor tree remains unmodified. */
#ifndef MATH_RMATH_UNIFORM_H
#define MATH_RMATH_UNIFORM_H

static int mv_wide_uniform(double a, double b) {
    return isfinite(a) && isfinite(b) && a < b && isinf(b-a);
}
static double mv_dunif(double x, double a, double b, int log_p) {
    if (!mv_wide_uniform(a,b)) return dunif(x,a,b,log_p);
    if (x < a || x > b) return log_p ? -INFINITY : 0.0;
    double half_width = b/2-a/2;
    return log_p ? -log(half_width)-0.693147180559945309417232121458 :
        0.5/half_width;
}
static double mv_punif(double x, double a, double b, int lower, int log_p) {
    if (!mv_wide_uniform(a,b)) return punif(x,a,b,lower,log_p);
    double tail;
    if (x <= a) tail = lower ? 0.0 : 1.0;
    else if (x >= b) tail = lower ? 1.0 : 0.0;
    else tail = (lower ? x/2-a/2 : b/2-x/2)/(b/2-a/2);
    return log_p ? log(tail) : tail;
}
static double mv_qunif(double p, double a, double b, int lower, int log_p) {
    if (!mv_wide_uniform(a,b)) return qunif(p,a,b,lower,log_p);
    /* Keep both weights, including accurate tiny complementary log tails. */
    double small = log_p ? -expm1(p) : 1-p;
    double direct = log_p ? exp(p) : p;
    double weight_a = lower ? small : direct;
    double weight_b = lower ? direct : small;
    return weight_a*a+weight_b*b;
}
static double mv_runif(double a, double b) {
    if (!mv_wide_uniform(a,b)) return runif(a,b);
    double u;
    do { u = unif_rand(); } while (u <= 0 || u >= 1);
    return (1-u)*a+u*b;
}
#endif
