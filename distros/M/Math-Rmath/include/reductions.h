/* Range-safe binary64 reductions. GPL-2-or-later.
 * Exact signed integer accumulation uses units of the least double subnormal.
 * Extra limbs cover every possible size_t-length vector without overflowing.
 * No wider floating-point format or compiler-specific integer type is needed. */
#ifndef MATH_RMATH_REDUCTIONS_H
#define MATH_RMATH_REDUCTIONS_H
_Static_assert(FLT_RADIX == 2 && DBL_MANT_DIG == 53,
    "MathVector reductions require binary64 doubles");
#define MV_SUM_UNIT (DBL_MIN_EXP-DBL_MANT_DIG)
#define MV_SUM_LIMBS ((DBL_MAX_EXP-DBL_MIN_EXP+DBL_MANT_DIG+sizeof(size_t)*CHAR_BIT+31)/32)
typedef struct {
    uint32_t positive[MV_SUM_LIMBS], negative[MV_SUM_LIMBS];
    int positive_inf, negative_inf;
} MVExactSum;

static void mv_exact_add(MVExactSum *sum, double x) {
    if (isinf(x)) {
        if (x > 0) sum->positive_inf = 1; else sum->negative_inf = 1;
        return;
    }
    if (x == 0) return;
    int exponent;
    uint64_t mantissa = (uint64_t)ldexp(frexp(fabs(x),&exponent),DBL_MANT_DIG);
    int shift = exponent-DBL_MANT_DIG-MV_SUM_UNIT;
    if (shift < 0) { mantissa >>= -shift; shift = 0; }
    uint32_t *words = x < 0 ? sum->negative : sum->positive;
    size_t index = (size_t)shift/32;
    unsigned offset = (unsigned)shift%32;
    while (mantissa) {
        uint64_t carry = (mantissa & UINT32_MAX) << offset;
        size_t j = index;
        while (carry) {
            carry += words[j];
            words[j++] = (uint32_t)carry;
            carry >>= 32;
        }
        mantissa >>= 32;
        index++;
    }
}
static double mv_exact_finish(const MVExactSum *sum, size_t divisor) {
    if (sum->positive_inf || sum->negative_inf)
        return sum->positive_inf && sum->negative_inf ? NAN :
            sum->positive_inf ? INFINITY : -INFINITY;
    int comparison = 0;
    for (int i = (int)MV_SUM_LIMBS-1; i >= 0; i--)
        if (sum->positive[i] != sum->negative[i]) {
            comparison = sum->positive[i] > sum->negative[i] ? 1 : -1;
            break;
        }
    if (!comparison) return 0;
    const uint32_t *large = comparison > 0 ? sum->positive : sum->negative;
    const uint32_t *small = comparison > 0 ? sum->negative : sum->positive;
    uint32_t difference[MV_SUM_LIMBS];
    uint64_t borrow = 0;
    for (size_t i = 0; i < MV_SUM_LIMBS; i++) {
        uint64_t subtrahend = (uint64_t)small[i]+borrow;
        difference[i] = (uint32_t)((uint64_t)large[i]-subtrahend);
        borrow = large[i] < subtrahend;
    }
    int word = (int)MV_SUM_LIMBS-1;
    while (!difference[word]) word--;
    int top = word*32;
    for (uint32_t bits = difference[word]; bits >>= 1;) top++;
    /* Divide the integer before rounding. Rounding an oversized sum first
     * can corrupt even the mean of several identical DBL_MAX observations.
     * Vector allocation bounds keep divisor below UINT64_MAX/2. */
    uint64_t remainder = 0;
    if (divisor != 1) {
        for (int bit = top; bit >= 0; bit--) {
            uint32_t mask = UINT32_C(1) << (bit%32);
            remainder = (remainder << 1) | !!(difference[bit/32] & mask);
            difference[bit/32] &= ~mask;
            if (remainder >= divisor) {
                remainder -= divisor;
                difference[bit/32] |= mask;
            }
        }
        while (top >= 0 && !((difference[top/32] >> (top%32)) & 1)) top--;
        if (top < 0)
            return comparison * (remainder*2 > divisor ? scalbn(1,MV_SUM_UNIT) : 0);
    }
    int low = top >= DBL_MANT_DIG ? top-(DBL_MANT_DIG-1) : 0;
    uint64_t mantissa = 0;
    for (int bit = top; bit >= low; bit--)
        mantissa = (mantissa << 1) | ((difference[bit/32] >> (bit%32)) & 1);
    if (low && ((difference[(low-1)/32] >> ((low-1)%32)) & 1)) {
        int sticky = remainder != 0;
        for (int bit = 0; bit < low-1; bit++)
            if ((difference[bit/32] >> (bit%32)) & 1) { sticky = 1; break; }
        if (sticky || (mantissa & 1)) mantissa++;
    } else if (!low && (remainder*2 > divisor ||
            (remainder*2 == divisor && (mantissa & 1)))) {
        mantissa++;
    }
    return comparison * scalbn((double)mantissa,low+MV_SUM_UNIT);
}
/* Center after power-of-two scaling. Shifted values and their squared
 * deviations are bounded against large-value overflow. Tiny normalized
 * contributions can still round/underflow; moments are not exact arithmetic.
 * Final variance and SD are rescaled separately to their double range. */
static double mv_scaled_variance(MathVector *v, double magnitude, int *exponent) {
    frexp(magnitude,exponent);
    size_t n = 0;
    double origin = 0, mean = 0, m2 = 0;
    for (size_t i = 0; i < v->length; i++) {
        double x = mv_value(v,i);
        if (!mv_valid(v,i) || isnan(x)) continue;
        x = scalbn(x,-*exponent);
        if (!n) origin = x;
        n++;
        double shifted = x-origin, delta = shifted-mean;
        mean += delta/n;
        m2 += delta*(shifted-mean);
    }
    return m2/(n-1);
}
#endif
