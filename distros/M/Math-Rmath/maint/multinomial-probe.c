/* Exercise the production helper, optionally with a double-only accumulator.
 * No compiler-wide long-double flags or mismatched Perl/libm calls. */
#include <float.h>
#include <stddef.h>
#include <math.h>
#include <stdio.h>
#ifdef MV_TEST_DOUBLE_TOTAL
#define MV_MULTINOM_TOTAL_TYPE double
#endif
typedef struct { size_t length; const double *data; } MathVector;
static double mv_value(MathVector *v, size_t i) { return v->data[i]; }
#include "multinomial.h"

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"Multinomial probe failed at line %d: %s\n",__LINE__,#test); \
    return 1; \
} } while (0)

int main(void) {
    double output[5];
    double ordinary[] = {2,3,5};
    MathVector v = {3,ordinary};
    CHECK(mv_multinom_normalize(&v,output));
    CHECK(output[0] == .2 && output[1] == .3 && output[2] == .5);

    double huge[] = {1e308,1e308};
    v = (MathVector){2,huge};
    CHECK(mv_multinom_normalize(&v,output));
    CHECK(output[0] == .5 && output[1] == .5);

    double mixed[] = {DBL_MAX,0,DBL_MAX/2,DBL_MAX,0x1p-1074};
    v = (MathVector){5,mixed};
    CHECK(mv_multinom_normalize(&v,output));
    CHECK(output[0] == .4 && output[1] == 0 && output[2] == .2 &&
        output[3] == .4 && output[4] == 0);

    double tiny[] = {0,0x1p-1074,0x1p-1073};
    v = (MathVector){3,tiny};
    CHECK(mv_multinom_normalize(&v,output));
    CHECK(output[0] == 0 && output[1] == 1./3 && output[2] == 2./3);

    double singleton[] = {0,DBL_MAX,0};
    v = (MathVector){3,singleton};
    CHECK(mv_multinom_normalize(&v,output));
    CHECK(output[0] == 0 && output[1] == 1 && output[2] == 0);

    double zero[] = {0,0};
    v = (MathVector){2,zero};
    CHECK(!mv_multinom_normalize(&v,output));
    puts("Multinomial normalization probe passed");
    return 0;
}
