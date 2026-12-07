/* Binding-side normalization; inputs have already been validated as finite
 * and nonnegative. No Perl or long-double libm ABI is needed by this helper.
 */
#ifndef MATH_RMATH_MULTINOMIAL_H
#define MATH_RMATH_MULTINOMIAL_H

/* The standalone regression probe can select double for this accumulator
 * alone, without changing the host compiler's long-double ABI. */
#ifndef MV_MULTINOM_TOTAL_TYPE
#define MV_MULTINOM_TOTAL_TYPE long double
#endif

static int mv_multinom_normalize(MathVector *prob, double *p) {
    MV_MULTINOM_TOTAL_TYPE total = 0;
    double maximum = 0;
    size_t k = prob->length;
    for (size_t i = 0; i < k; i++) {
        double x = mv_value(prob,i);
        total += x;
        if (x > maximum) maximum = x;
    }
    if (maximum == 0) return 0;
    if (isfinite(total)) {
        /* Keep the original order and arithmetic for ordinary inputs:
         * rounding changes here can change R's seeded multinomial draws. */
        for (size_t i = 0; i < k; i++)
            p[i] = (double)(mv_value(prob,i)/total);
    } else {
        /* Each scaled weight is <= 1 and k <= INT_MAX, so this sum cannot
         * overflow even when long double has only double's range. */
        total = 0;
        for (size_t i = 0; i < k; i++)
            total += (MV_MULTINOM_TOTAL_TYPE)mv_value(prob,i)/maximum;
        for (size_t i = 0; i < k; i++)
            p[i] = (double)(((MV_MULTINOM_TOTAL_TYPE)mv_value(prob,i)/maximum)/total);
    }
    return 1;
}
#endif
