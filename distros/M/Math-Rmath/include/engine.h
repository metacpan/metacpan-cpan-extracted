/* Vector algorithms. GPL-2-or-later. */
#ifndef MATH_RMATH_ENGINE_H
#define MATH_RMATH_ENGINE_H
#include <float.h>
#include "uniform.h"
#include "reductions.h"

/* Standalone Wilcoxon caches are process-global and the upstream cache does
 * not invalidate all coefficients on dimension decreases. Called under the
 * Mathlib lock, including between elements with vectorized parameters. */
static double mv_wilcox_m = -1, mv_wilcox_n = -1;
static void mv_wilcox_prepare(double m, double n) {
    double a = fmin(m,n), b = fmax(m,n);
    if (a != mv_wilcox_m || b != mv_wilcox_n) {
        wilcox_free();
        mv_wilcox_m = a;
        mv_wilcox_n = b;
    }
}
#include "dispatch.h"

static int mv_cmp_double(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
typedef struct { double value; size_t index; int rank; } MVOrdered;
static int mv_cmp_order(const void *a, const void *b) {
    const MVOrdered *x = a, *y = b;
    if (x->rank != y->rank) return x->rank - y->rank;
    int cmp = mv_cmp_double(&x->value, &y->value);
    return cmp ? cmp : (x->index > y->index) - (x->index < y->index);
}
/* Iterative quickselect, median-of-three pivot. Input is private scratch. */
static double mv_kth(double *x, size_t n, size_t k) {
    size_t lo = 0, hi = n - 1;
    while (lo < hi) {
        double a = x[lo], b = x[lo + (hi-lo)/2], c = x[hi];
        double pivot = a < b ? (b < c ? b : (a < c ? c : a)) :
                              (a < c ? a : (b < c ? c : b));
        size_t left = lo, scan = lo, right = hi;
        while (scan <= right) {
            if (x[scan] < pivot) {
                double t = x[left]; x[left++] = x[scan]; x[scan++] = t;
            } else if (x[scan] > pivot) {
                double t = x[right]; x[right] = x[scan]; x[scan] = t;
                if (right == 0) break;
                right--;
            } else scan++;
        }
        if (k < left) hi = left - 1;
        else if (k > right) lo = right + 1;
        else return pivot;
    }
    return x[lo];
}
static void mv_param_check(const char *family, const char *name, double x) {
    if (isnan(x)) return;
    int ok = 1;
    if (!strcmp(name,"sd") || !strcmp(name,"sdlog") || !strcmp(name,"lambda") ||
        !strcmp(name,"shape") || !strcmp(name,"shape1") || !strcmp(name,"shape2"))
        ok = x >= 0;
    else if (!strcmp(name,"rate") || !strcmp(name,"scale") || !strcmp(name,"df1") ||
             !strcmp(name,"df2")) ok = x > 0;
    else if (!strcmp(name,"df")) ok = !strcmp(family,"chisq") ? x >= 0 : x > 0;
    else if (!strcmp(name,"prob")) ok = x >= 0 && x <= 1 &&
        (strcmp(family,"geom") || x > 0);
    else if (!strcmp(name,"ncp")) ok = !strcmp(family,"t") || x >= 0;
    else if (!strcmp(name,"mu")) ok = x >= 0;
    else if (!strcmp(name,"size"))
        ok = !strcmp(family,"binom") ? isfinite(x) && x >= 0 && floor(x) == x : x >= 0;
    else if (!strcmp(family,"hyper") || !strcmp(family,"wilcox") || !strcmp(family,"signrank"))
        ok = isfinite(x) && x >= 0 && floor(x) == x &&
            (!strcmp(family,"hyper") || x <= INT_MAX);
    else if (!strcmp(name,"nmeans")) ok = isfinite(x) && x >= 2;
    else if (!strcmp(name,"nranges")) ok = isfinite(x) && x >= 1;
    else if (!strcmp(name,"deriv"))
        ok = isfinite(x) && x >= 0 && x <= INT_MAX && floor(x) == x;
    if (!ok) {
        char error[160];
        my_snprintf(error,sizeof error,"Invalid distribution parameter '%s'",name);
        mv_fail("Domain",error);
    }
}
/* R interpreter floor-remainder semantics, including signed infinities.
 * The correction for cases such as 1 %% 0.1 depends on LDBL_MANT_DIG and
 * libm: equal-width long double may round to the other remainder endpoint. */
static double mv_modulo(double a, double b) {
    if (b == 0) return NAN;
    if (fabs(b) * LDBL_EPSILON > 1 && isfinite(a) && fabs(a) <= fabs(b)) {
        if (fabs(a) == fabs(b)) return 0;
        return ((a < 0 && b > 0) || (b < 0 && a > 0)) ? a+b : a;
    }
    double q = a/b;
    long double remainder = (long double)a - floor(q)*(long double)b;
    return (double)(remainder - floorl(remainder/b)*b);
}
static double mv_binary_value(const char *op, double a, double b) {
    if (!strcmp(op,"+")) return a+b;
    if (!strcmp(op,"-")) return a-b;
    if (!strcmp(op,"*")) return a*b;
    if (!strcmp(op,"/")) return a/b;
    if (!strcmp(op,"**")) return R_pow(a,b);
    if (!strcmp(op,"%")) return mv_modulo(a,b);
    if (!strcmp(op,">")) return a>b;
    if (!strcmp(op,">=")) return a>=b;
    if (!strcmp(op,"<")) return a<b;
    if (!strcmp(op,"<=")) return a<=b;
    if (!strcmp(op,"==")) return a==b;
    if (!strcmp(op,"!=")) return a!=b;
    if (!strcmp(op,"&")) return a != 0 && b != 0;
    if (!strcmp(op,"|")) return a != 0 || b != 0;
    mv_fail("Unsupported","Unknown vector operator");
    return NAN;
}
static SV *mv_binary(MathVector *a, MathVector *b, const char *op) {
    size_t n = a->length && b->length ? (a->length > b->length ? a->length : b->length) : 0;
    if (n) { mv_compatible(n,a->length); mv_compatible(n,b->length); }
    SV *result = sv_2mortal(mv_new(n));
    MathVector *out = mv_get(result);
    int comparison = strchr("<>=!",op[0]) != NULL;
    for (size_t i = 0; i < n; i++) {
        size_t ai = i % a->length, bi = i % b->length;
        double x = mv_value(a,ai), y = mv_value(b,bi);
        int valid = mv_valid(a,ai) && mv_valid(b,bi);
        if (!strcmp(op,"**") && ((mv_valid(b,bi) && y == 0) || (mv_valid(a,ai) && x == 1))) {
            mv_put(out,i,1,1);
        } else if ((!strcmp(op,"&") && ((mv_valid(a,ai) && x == 0) || (mv_valid(b,bi) && y == 0))) ||
                   (!strcmp(op,"|") && ((mv_valid(a,ai) && !isnan(x) && x != 0) ||
                                       (mv_valid(b,bi) && !isnan(y) && y != 0)))) {
            mv_put(out,i,!strcmp(op,"|"),1);
        } else if (!valid || isnan(x) || isnan(y)) {
            mv_put(out,i,NAN, valid && !comparison && strcmp(op,"&") && strcmp(op,"|"));
        } else mv_put(out,i,mv_binary_value(op,x,y),1);
    }
    return SvREFCNT_inc(result);
}
static SV *mv_summary(MathVector *v, const char *op, int na_rm) {
    size_t n = 0;
    int has_na = 0, has_nan = 0;
    MVExactSum sum = {0};
    int want_sum = !strcmp(op,"sum") || !strcmp(op,"mean");
    double min = INFINITY, max = -INFINITY;
    for (size_t i = 0; i < v->length; i++) {
        double x = mv_value(v,i);
        if (!mv_valid(v,i)) { has_na = 1; continue; }
        if (isnan(x)) { has_nan = 1; continue; }
        n++;
        if (want_sum) mv_exact_add(&sum,x);
        if (x < min) min = x;
        if (x > max) max = x;
    }
    double value = NAN;
    int valid = 1;
    if (!na_rm && has_na) valid = 0;
    else if (!na_rm && has_nan) value = NAN;
    else if (!strcmp(op,"sum")) value = mv_exact_finish(&sum,1);
    else if (!strcmp(op,"mean")) value = n ? mv_exact_finish(&sum,n) : NAN;
    else if (!strcmp(op,"min")) value = min;
    else if (!strcmp(op,"max")) value = max;
    else if (!strcmp(op,"logspace_sum")) {
        value = max;
        if (isfinite(max)) {
            long double scaled = 0;
            for (size_t i = 0; i < v->length; i++)
                if (mv_valid(v,i) && !isnan(mv_value(v,i)))
                    scaled += expl((long double)mv_value(v,i)-max);
            value = (double)((long double)max + logl(scaled));
        }
    }
    else if (!strcmp(op,"var") || !strcmp(op,"sd")) {
        if (n < 2) valid = 0;
        else {
            if (isfinite(min) && isfinite(max)) {
                int exponent = 0;
                double variance = mv_scaled_variance(v,fmax(fabs(min),fabs(max)),&exponent);
                value = !strcmp(op,"sd") ? scalbn(sqrt(variance),exponent) :
                    scalbn(variance,2*exponent);
            }
        }
    } else if (!strcmp(op,"median")) {
        if (!n) valid = 0;
        else {
            SV *scratch = sv_2mortal(mv_new(n));
            double *a = mv_get(scratch)->buffer->data;
            size_t j = 0;
            for (size_t i = 0; i < v->length; i++)
                if (mv_valid(v,i) && !isnan(mv_value(v,i))) a[j++] = mv_value(v,i);
            value = mv_kth(a,n,n/2);
            if (!(n%2)) {
                double other = mv_kth(a,n,n/2-1);
                if (value != other) {
                    MVExactSum middle = {0};
                    mv_exact_add(&middle,value);
                    mv_exact_add(&middle,other);
                    value = mv_exact_finish(&middle,2);
                }
            }
        }
    } else mv_fail("InvalidArgument","Unknown summary operation");
    SV *result = mv_new(1);
    mv_put(mv_get(result),0,value,valid);
    return result;
}
static SV *mv_quantile(MathVector *v, MathVector *p, int na_rm) {
    for (size_t i = 0; i < p->length; i++)
        MV_REQUIRE(mv_valid(p,i) && isfinite(mv_value(p,i)) &&
            mv_value(p,i) >= 0 && mv_value(p,i) <= 1, "Quantile probabilities must be in [0,1]");
    size_t n = 0;
    int has_na = 0, has_nan = 0;
    SV *scratch = sv_2mortal(mv_new(v->length));
    double *data = mv_get(scratch)->buffer->data;
    for (size_t i = 0; i < v->length; i++) {
        if (!mv_valid(v,i)) has_na = 1;
        else if (isnan(mv_value(v,i))) has_nan = 1;
        else data[n++] = mv_value(v,i);
    }
    qsort(data,n,sizeof(double),mv_cmp_double);
    SV *result = sv_2mortal(mv_new(p->length));
    MathVector *out = mv_get(result);
    for (size_t i = 0; i < p->length; i++) {
        double value = NAN;
        int valid = n > 0;
        if (!na_rm && has_na) valid = 0;
        else if (!na_rm && has_nan) { valid = 1; }
        else if (n) {
            double position = (n-1)*mv_value(p,i);
            size_t lo = (size_t)floor(position), hi = (size_t)ceil(position);
            double t = position-lo;
            value = data[lo] == data[hi] ? data[lo] :
                (lo == hi ? data[lo] : (1-t)*data[lo] + t*data[hi]);
        }
        mv_put(out,i,value,valid);
    }
    return SvREFCNT_inc(result);
}
static SV *mv_ordered(MathVector *v, int na_last, int decreasing, int indices, int base) {
    /* na_last: -1 removes missing; 0 first; 1 last. Order NA before NaN. */
    SV *storage = sv_2mortal(newSVpvn("",0));
    MV_REQUIRE(v->length <= (size_t)IV_MAX/sizeof(MVOrdered), "Ordering allocation overflow");
    SvGROW(storage,(v->length ? v->length : 1)*sizeof(MVOrdered)+1);
    MVOrdered *data = (MVOrdered *)SvPVX(storage);
    size_t n = 0;
    for (size_t i = 0; i < v->length; i++) {
        int missing = !mv_valid(v,i) ? 1 : isnan(mv_value(v,i)) ? 2 : 0;
        if (missing && na_last < 0) continue;
        int rank = missing ? (na_last ? missing : missing-3) : 0;
        data[n++] = (MVOrdered){ mv_value(v,i), i, rank };
    }
    qsort(data,n,sizeof(MVOrdered),mv_cmp_order);
    /* Reverse numeric groups only; NA/NaN remain at the requested end. */
    if (decreasing) {
        size_t first = 0, end = n;
        while (first < n && data[first].rank) first++;
        while (end > first && data[end-1].rank) end--;
        /* Reverse groups, then restore stable tie ordering. */
        for (size_t i = first, j = end; i < j && i < --j; i++) {
            MVOrdered t = data[i]; data[i] = data[j]; data[j] = t;
        }
        for (size_t i = first; i < end;) {
            size_t j = i+1;
            while (j < end && data[j].value == data[i].value) j++;
            for (size_t a = i,b = j; a < b && a < --b; a++) {
                MVOrdered t = data[a]; data[a] = data[b]; data[b] = t;
            }
            i = j;
        }
    }
    SV *result = sv_2mortal(mv_new(n));
    MathVector *out = mv_get(result);
    for (size_t i = 0; i < n; i++) {
        if (indices) mv_put(out,i,(double)data[i].index+base,1);
        else mv_put(out,i,data[i].value,mv_valid(v,data[i].index));
    }
    return SvREFCNT_inc(result);
}
#endif
