/* Standalone range-emulation probe: no Perl or long-double math ABI needed.
 * gcc -std=c11 -mlong-double-64 -DRMATH_EXPECT_NARROW_LONG_DOUBLE \
 *     -Iinclude maint/reduction-probe.c -lm -o reduction-probe
 * ./reduction-probe */
#include <float.h>
#include <stdint.h>
#include <stddef.h>
#include <limits.h>
#include <math.h>
/* Test assertions must survive release/toolchain flags such as -DNDEBUG. */
#undef NDEBUG
#include <assert.h>
#include <stdio.h>
#ifdef RMATH_EXPECT_NARROW_LONG_DOUBLE
_Static_assert(LDBL_MAX_EXP == DBL_MAX_EXP && LDBL_MIN_EXP == DBL_MIN_EXP &&
    LDBL_MANT_DIG == DBL_MANT_DIG && sizeof(long double) == sizeof(double),
    "This probe must actually emulate narrow long double");
#endif
typedef struct { size_t length; const double *data; } MathVector;
static double mv_value(MathVector *v, size_t i) { return v->data[i]; }
static int mv_valid(MathVector *v, size_t i) { (void)v; (void)i; return 1; }
#include "reductions.h"
int main(void) {
    MVExactSum sum = {0};
    for (int i = 0; i < 5; i++) mv_exact_add(&sum,DBL_MAX);
    assert(mv_exact_finish(&sum,5) == DBL_MAX);
    assert(isinf(mv_exact_finish(&sum,1)));
    MVExactSum cancellation = {0};
    mv_exact_add(&cancellation,1e308);
    mv_exact_add(&cancellation,0x1p-1074);
    mv_exact_add(&cancellation,-1e308);
    assert(mv_exact_finish(&cancellation,1) == 0x1p-1074);
    MVExactSum midpoint = {0};
    mv_exact_add(&midpoint,0x1p-1074);
    mv_exact_add(&midpoint,0x1p-1073);
    assert(mv_exact_finish(&midpoint,2) == 0x1p-1073);
    double large[] = {-1e308,1e308}, small[] = {0,1e-308};
    MathVector a = {2,large}, b = {2,small};
    int exponent = 0;
    double variance = mv_scaled_variance(&a,1e308,&exponent);
    assert(fabs(scalbn(sqrt(variance),exponent)/(sqrt(2)*1e308)-1) < 1e-14);
    variance = mv_scaled_variance(&b,1e-308,&exponent);
    assert(fabs(scalbn(sqrt(variance),exponent)/(sqrt(.5)*1e-308)-1) < 1e-14);
    printf("Reduction probe passed: DBL_MAX_EXP=%d LDBL_MAX_EXP=%d\n",
        DBL_MAX_EXP,LDBL_MAX_EXP);
    return 0;
}
