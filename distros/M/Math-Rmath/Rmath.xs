/* Perl/XS binding author: Dr Suman Khanal. Upstream R notices are preserved. */
/* Perl's config must enable libc features before Rmath includes math.h. */
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include <Rmath.h>
#include "vector.h"
#include "Native.h"
#include "rng.h"
#include "engine.h"
#include "multinomial.h"

void math_rmath_kernel_abort(int status) {
    dTHX;
    croak("Standalone Rmath kernel failed (status %d); host interpreter preserved",status);
}

MODULE = Math::Rmath PACKAGE = Math::Rmath
PROTOTYPES: DISABLE

void
_check_output(output, n)
    SV *output
    UV n
  CODE:
    MathVector *v = mv_get(output);
    MV_REQUIRE(v->length == n, "out vector has the wrong length");
    MV_REQUIRE(v->buffer->refs == 1, "Output has shared views; copy before writing in place");

SV *
_copy_into(input, output)
    SV *input
    SV *output
  CODE:
    MathVector *v = mv_get(input), *out = mv_get(output);
    MV_REQUIRE(v->length == out->length, "out vector has the wrong length");
    MV_REQUIRE(out->buffer->refs == 1, "Output has shared views");
    for (size_t i = 0; i < v->length; i++) mv_put(out,i,mv_value(v,i),mv_valid(v,i));
    RETVAL = SvREFCNT_inc(output);
  OUTPUT: RETVAL

SV *
_multinom(n, size, probabilities, generator, output)
    UV n
    int size
    SV *probabilities
    SV *generator
    SV *output
  CODE:
    MathVector *prob = mv_get(probabilities);
    size_t k = prob->length;
    MV_REQUIRE(k > 0 && k <= INT_MAX,"Multinomial requires at least one category");
    MV_REQUIRE(n <= (size_t)IV_MAX/sizeof(double)/k,"Multinomial size overflows vector storage");
    for (size_t i = 0; i < k; i++) {
        MV_REQUIRE(mv_valid(prob,i) && isfinite(mv_value(prob,i)) && mv_value(prob,i) >= 0,
            "Multinomial probabilities must be finite and nonnegative");
    }
    SV *scratch = sv_2mortal(mv_new(k));
    double *p = mv_get(scratch)->buffer->data;
    MV_REQUIRE(mv_multinom_normalize(prob,p),"Multinomial probabilities must have positive sum");
    SV *counts_sv = sv_2mortal(newSVpvn("",0));
    SvGROW(counts_sv,k*sizeof(int)+1);
    int *counts = (int *)SvPVX(counts_sv);
    RETVAL = sv_2mortal(SvOK(output) ? SvREFCNT_inc(output) : mv_new(n*k));
    MathVector *out = mv_get(RETVAL);
    MV_REQUIRE(out->length == n*k,"out vector has the wrong length");
    MV_REQUIRE(out->buffer->refs == 1,"Output has shared views");
    ENTER;
    mv_math_enter(mv_rng_get(generator));
    for (size_t j = 0; j < n; j++) {
        rmultinom(size,p,(int)k,counts);
        mv_check_callback();
        for (size_t i = 0; i < k; i++) mv_put(out,j*k+i,(double)counts[i],1);
    }
    LEAVE;
    SvREFCNT_inc(RETVAL);
  OUTPUT: RETVAL

void
_probabilities(vector, log_p)
    SV *vector
    int log_p
  CODE:
    MathVector *v = mv_get(vector);
    for (size_t i = 0; i < v->length; i++) {
        double x = mv_value(v,i);
        if (mv_valid(v,i) && !isnan(x))
            MV_REQUIRE(log_p ? x <= 0 : x >= 0 && x <= 1,
                "Quantile probability outside its domain");
    }

void
_validate_boolean_vector(vector)
    SV *vector
  CODE:
    MathVector *v = mv_get(vector);
    for (size_t i = 0; i < v->length; i++)
        if (mv_valid(v,i) && !isnan(mv_value(v,i)))
            MV_REQUIRE(mv_value(v,i) == 0 || mv_value(v,i) == 1, "Expected a boolean parameter");

void
_bounds(minimum, maximum, n)
    SV *minimum
    SV *maximum
    UV n
  CODE:
    MathVector *a = mv_get(minimum), *b = mv_get(maximum);
    if (n) {
        mv_compatible((size_t)n,a->length);
        mv_compatible((size_t)n,b->length);
    }
    for (size_t i = 0; i < n; i++) {
        size_t j = i%a->length, k = i%b->length;
        double x = mv_value(a,j), y = mv_value(b,k);
        if (mv_valid(a,j) && mv_valid(b,k) && !isnan(x) && !isnan(y))
            MV_REQUIRE(isfinite(x) && isfinite(y) && x <= y,"Uniform bounds must be finite with min <= max");
    }

void
_hyper_bounds(m, n, k, length)
    SV *m
    SV *n
    SV *k
    UV length
  CODE:
    MathVector *a = mv_get(m), *b = mv_get(n), *c = mv_get(k);
    if (length) {
        mv_compatible((size_t)length,a->length);
        mv_compatible((size_t)length,b->length);
        mv_compatible((size_t)length,c->length);
    }
    for (size_t i = 0; i < length; i++) {
        size_t ai = i%a->length, bi = i%b->length, ci = i%c->length;
        if (mv_valid(a,ai) && mv_valid(b,bi) && mv_valid(c,ci)) {
            double x = mv_value(a,ai), y = mv_value(b,bi), z = mv_value(c,ci);
            if (!isnan(x) && !isnan(y) && !isnan(z))
                MV_REQUIRE(z <= x+y,"Hypergeometric k exceeds m+n");
        }
    }

SV *
_from_array(array)
    SV *array
  CODE:
    AV *av = mv_array_ref(array);
    size_t n = (size_t)(av_len(av)+1);
    RETVAL = sv_2mortal(mv_new(n));
    MathVector *v = mv_get(RETVAL);
    for (size_t i = 0; i < n; i++) {
        SV **s = av_fetch(av,(SSize_t)i,0);
        SV *item = s ? *s : NULL;
        if (item && SvGMAGICAL(item))
            item = sv_mortalcopy(sv_2mortal(SvREFCNT_inc(item)));
        if (!item || !SvOK(item)) mv_put(v,i,0,0);
        else mv_put(v,i,mv_number(item),1);
    }
    SvREFCNT_inc(RETVAL);
  OUTPUT: RETVAL

SV *
_concat(array)
    SV *array
  CODE:
    AV *av = mv_array_snapshot(array);
    size_t n = 0;
    for (SSize_t j = 0; j <= av_len(av); j++) {
        MathVector *v = mv_get(mv_array_item(av,j));
        MV_REQUIRE(n <= (size_t)IV_MAX-v->length,"Combined vector length overflow");
        n += v->length;
    }
    RETVAL = sv_2mortal(mv_new(n));
    MathVector *out = mv_get(RETVAL);
    size_t k = 0;
    for (SSize_t j = 0; j <= av_len(av); j++) {
        MathVector *v = mv_get(mv_array_item(av,j));
        for (size_t i = 0; i < v->length; i++,k++) mv_put(out,k,mv_value(v,i),mv_valid(v,i));
    }
    SvREFCNT_inc(RETVAL);
  OUTPUT: RETVAL

SV *
_allocate(n)
    UV n
  CODE:
    RETVAL = mv_new((size_t)n);
  OUTPUT: RETVAL

SV *
_sequence(from, to, n)
    double from
    double to
    UV n
  CODE:
    MV_REQUIRE(isfinite(from) && isfinite(to), "seq endpoints must be finite");
    RETVAL = mv_new((size_t)n);
    MathVector *out = mv_get(RETVAL);
    for (size_t i = 0; i < n; i++) mv_put(out,i,
        i == n-1 && n > 1 ? to : (n > 1 ? (1.0-(double)i/(n-1))*from+((double)i/(n-1))*to : from),1);
  OUTPUT: RETVAL

SV *
_constant(which)
    int which
  CODE:
    RETVAL = newSVnv(which == 0 ? NAN : INFINITY);
  OUTPUT: RETVAL

void
_validate(vector, family, name)
    SV *vector
    const char *family
    const char *name
  CODE:
    MathVector *v = mv_get(vector);
    for (size_t i = 0; i < v->length; i++)
        if (mv_valid(v,i)) mv_param_check(family,name,mv_value(v,i));

void
_rank_bounds(family, random, vectors, length)
    const char *family
    int random
    SV *vectors
    UV length
  CODE:
    AV *av = mv_array_snapshot(vectors);
    MV_REQUIRE(!strcmp(family,"wilcox") || !strcmp(family,"signrank"),
        "Unknown rank family");
    int first = random ? 0 : 1;
    MathVector *a = mv_get(mv_array_item(av,first));
    MathVector *b = !strcmp(family,"wilcox") ? mv_get(mv_array_item(av,first+1)) : NULL;
    if (length) {
        mv_compatible((size_t)length,a->length);
        if (b) mv_compatible((size_t)length,b->length);
    }
    for (size_t i = 0; i < length; i++) {
        size_t ai = i%a->length;
        double x = mv_value(a,ai);
        if (!mv_valid(a,ai) || isnan(x)) continue;
        if (b) {
            size_t bi = i%b->length;
            double y = mv_value(b,bi);
            if (!mv_valid(b,bi) || isnan(y)) continue;
            MV_REQUIRE(x+y <= INT_MAX,"Wilcoxon m+n exceeds native integer range");
            MV_REQUIRE(random || x*y <= INT_MAX,"Wilcoxon m*n exceeds native cache integer range");
        } else {
            MV_REQUIRE(random || x <= 46340,"Signrank n*(n+1) exceeds native cache integer range");
        }
    }

SV *
_apply(op, vectors, length, lt, lp, output, generator)
    int op
    SV *vectors
    UV length
    int lt
    int lp
    SV *output
    SV *generator
  CODE:
    AV *av = mv_array_snapshot(vectors);
    SSize_t count = av_len(av)+1;
    MV_REQUIRE(count > 0 && count <= 8, "Native parameter count is invalid");
    MV_REQUIRE(count == mv_dispatch_arity(op), "Native parameter count does not match operation");
    MathVector *v[8];
    size_t n = (size_t)length;
    for (SSize_t j = 0; j < count; j++) {
        v[j] = mv_get(mv_array_item(av,j));
        if (n) mv_compatible(n,v[j]->length);
    }
    RETVAL = sv_2mortal(SvOK(output) ? SvREFCNT_inc(output) : mv_new(n));
    MathVector *out = mv_get(RETVAL);
    MV_REQUIRE(out->length == n, "out vector has the wrong length");
    MV_REQUIRE(out->buffer->refs == 1, "Output has shared views; copy before writing in place");
    for (SSize_t j = 0; j < count; j++)
        if (out->buffer == v[j]->buffer)
            MV_REQUIRE(out->offset == v[j]->offset && out->length == v[j]->length,
                "out overlaps a recycled or sliced input");
    MVRng *r = SvOK(generator) ? mv_rng_get(generator) : NULL;
    MV_REQUIRE(!mv_dispatch_random(op) || r, "Random operation requires an RNG");
    /* User callbacks may mutate otherwise validated parameter vectors. Keep
     * this kernel's arguments stable, including native integer safety bounds.
     * Built-in generators retain the ordinary zero-copy input path. */
    if (r && (r->kind == USER_UNIF || r->normal_kind == USER_NORM)) {
        for (SSize_t j = 0; j < count; j++)
            v[j] = mv_get(sv_2mortal(mv_copy(v[j])));
    }
    ENTER;
    mv_math_enter(r);
    for (size_t i = 0; i < n; i++) {
        double a[8];
        int valid = 1, nan = 0;
        for (SSize_t j = 0; j < count; j++) {
            size_t k = i % v[j]->length;
            valid &= mv_valid(v[j],k);
            a[j] = mv_value(v[j],k);
            nan |= isnan(a[j]);
        }
        double value = valid && !nan ? mv_dispatch(op,a,lt,lp) : NAN;
        mv_check_callback();
        mv_put(out,i,value,valid);
    }
    LEAVE;
    SvREFCNT_inc(RETVAL);
  OUTPUT: RETVAL

SV *
_binary(left, right, op)
    SV *left
    SV *right
    const char *op
  CODE:
    RETVAL = mv_binary(mv_get(left),mv_get(right),op);
  OUTPUT: RETVAL

SV *
_rng_new(kind, uniform, init)
    int kind
    SV *uniform
    SV *init
  CODE:
    RETVAL = mv_rng_new(kind,uniform,init);
  OUTPUT: RETVAL

int
_rng_kind(obj)
    SV *obj
  CODE:
    RETVAL = mv_rng_get(obj)->kind;
  OUTPUT: RETVAL

int
_rng_normal_kind(obj)
    SV *obj
  CODE:
    RETVAL = mv_rng_get(obj)->normal_kind;
  OUTPUT: RETVAL

void
_rng_normal(obj, kind, callback)
    SV *obj
    int kind
    SV *callback
  CODE:
    MVRng *r = mv_rng_get(obj);
    MV_REQUIRE(!mv_inside_math,"Cannot change normal kind inside an RNG callback");
    MV_REQUIRE(kind >= 0 && kind <= 5,"Unknown normal kind");
    MV_REQUIRE(kind != USER_NORM || (SvROK(callback) && SvTYPE(SvRV(callback)) == SVt_PVCV),
        "user-supplied normal kind requires normal => coderef");
    SV *next = kind == USER_NORM ? SvREFCNT_inc(callback) : NULL;
    SvREFCNT_dec(r->normal);
    r->normal = next;
    r->normal_kind = kind;
    r->normal_cache = 0.0;

double
_rng_cache(obj, ...)
    SV *obj
  CODE:
    MVRng *r = mv_rng_get(obj);
    MV_REQUIRE(!mv_inside_math,"Cannot access a checkpoint inside an RNG callback");
    if (items > 1) {
        double value = mv_number(ST(1));
        MV_REQUIRE(items == 2 && isfinite(value),"Invalid normal cache");
        MV_REQUIRE(r->normal_kind == BOX_MULLER || value == 0,"Cache only valid for Box-Muller");
        r->normal_cache = value;
    }
    RETVAL = r->normal_cache;
  OUTPUT: RETVAL

void
_rng_switch(previous, next)
    SV *previous
    SV *next
  CODE:
    MVRng *old = mv_rng_get(previous), *r = mv_rng_get(next);
    MV_REQUIRE(r->kind != USER_UNIF, "Create user-supplied RNGs with an explicit callback");
    ENTER;
    mv_math_enter(old);
    Int32 seed = (Int32)(unif_rand()*UINT_MAX);
    mv_check_callback();
    Copy(dummy,old->state,mv_seed_lengths[old->kind],Int32);
    old->normal_cache = BM_norm_keep;
    mv_active_rng = r;
    RNG_kind = (RNGtype)r->kind;
    mv_normal_kind = (N01type)r->normal_kind;
    BM_norm_keep = 0.0;
    RNG_Init((RNGtype)r->kind,seed);
    LEAVE;

void
_rng_seed(obj, seed)
    SV *obj
    IV seed
  CODE:
    MV_REQUIRE(seed > INT32_MIN && seed <= INT32_MAX, "Seed must be a non-NA signed 32-bit integer");
    mv_rng_seed(mv_rng_get(obj),(Int32)seed);

SV *
_rng_state(obj)
    SV *obj
  CODE:
    MVRng *r = mv_rng_get(obj);
    MV_REQUIRE(!mv_inside_math,"Cannot read RNG state inside an RNG callback");
    if (r->kind == USER_UNIF || r->normal_kind == USER_NORM)
        mv_fail("Unsupported","User-supplied RNG state is owned by its callbacks");
    AV *av = newAV();
    av_push(av,newSViv(10000+100*r->normal_kind+r->kind));
    for (int i = 0; i < mv_seed_lengths[r->kind]; i++)
        av_push(av,newSViv((IV)(int32_t)r->state[i]));
    RETVAL = newRV_noinc((SV *)av);
  OUTPUT: RETVAL

void
_rng_restore(obj, state)
    SV *obj
    SV *state
  CODE:
    MVRng *r = mv_rng_get(obj);
    MV_REQUIRE(!mv_inside_math,"Cannot restore RNG state inside an RNG callback");
    MV_REQUIRE(SvROK(state) && SvTYPE(SvRV(state)) == SVt_PVAV, "RNG state must be an array reference");
    AV *av = mv_array_snapshot(state);
    if (r->kind == USER_UNIF || r->normal_kind == USER_NORM)
        mv_fail("Unsupported","User-supplied RNG has no serializable native state");
    MV_REQUIRE(av_len(av) == mv_seed_lengths[r->kind], "Incorrect RNG state length");
    MVRng candidate = *r;
    for (SSize_t i = 0; i <= av_len(av); i++) {
        SV **value = av_fetch(av,i,0);
        MV_REQUIRE(value && SvOK(*value), "RNG state must contain integers");
        double x = mv_number(*value);
        MV_REQUIRE(isfinite(x) && floor(x) == x && x >= INT32_MIN && x <= INT32_MAX,
            "RNG state must contain signed 32-bit integers");
        if (i == 0) {
            int header = (int)x, normal = (header % 10000)/100;
            MV_REQUIRE(header >= 10000 && header < 10600 && header % 100 == r->kind &&
                normal != USER_NORM, "State kind/normal/sample mode does not match RNG");
            candidate.normal_kind = normal;
        }
        else candidate.state[i-1] = (Int32)(int32_t)x;
    }
    mv_rng_validate(&candidate);
    Copy(candidate.state,r->state,625,Int32);
    r->normal_kind = candidate.normal_kind;
    r->normal_cache = 0.0; /* R integer state has no Box-Muller cache */

void
_rng_jump(obj, substream)
    SV *obj
    int substream
  CODE:
    MV_REQUIRE(!mv_inside_math,"Cannot jump an RNG inside an RNG callback");
    mv_rng_jump(mv_rng_get(obj),substream);

MODULE = Math::Rmath PACKAGE = MathVector

UV
length(self)
    SV *self
  CODE:
    RETVAL = (UV)mv_get(self)->length;
  OUTPUT: RETVAL

SV *
copy(self)
    SV *self
  CODE:
    RETVAL = mv_copy(mv_get(self));
  OUTPUT: RETVAL

SV *
inplace(self)
    SV *self
  CODE:
    MathVector *v = mv_get(self);
    MV_REQUIRE(v->buffer->refs == 1,"Shared view cannot be made inplace; use copy");
    v->inplace = 1;
    RETVAL = SvREFCNT_inc(self);
  OUTPUT: RETVAL

SV *
not_inplace(self)
    SV *self
  CODE:
    mv_get(self)->inplace = 0;
    RETVAL = SvREFCNT_inc(self);
  OUTPUT: RETVAL

int
_is_inplace(self)
    SV *self
  CODE:
    RETVAL = mv_get(self)->inplace;
  OUTPUT: RETVAL

SV *
to_arrayref(self)
    SV *self
  CODE:
    MathVector *v = mv_get(self);
    AV *av = newAV();
    if (v->length) av_extend(av,(SSize_t)v->length-1);
    for (size_t i = 0; i < v->length; i++) av_push(av,mv_element(v,i));
    RETVAL = newRV_noinc((SV *)av);
  OUTPUT: RETVAL

SV *
to_scalar(self)
    SV *self
  CODE:
    MathVector *v = mv_get(self);
    MV_REQUIRE(v->length == 1,"to_scalar requires exactly one element");
    RETVAL = mv_element(v,0);
  OUTPUT: RETVAL

SV *
at(self, index)
    SV *self
    SV *index
  CODE:
    MathVector *v = mv_get(self);
    RETVAL = mv_element(v,mv_index(mv_number(index),v->length));
  OUTPUT: RETVAL

SV *
_slice_range(self, first, last, step)
    SV *self
    double first
    double last
    IV step
  CODE:
    MathVector *v = mv_get(self);
    MV_REQUIRE(step != 0,"Slice step must not be zero");
    size_t a = mv_index(first,v->length), b = mv_index(last,v->length);
    size_t distance = a > b ? a-b : b-a;
    UV stride = step < 0 ? (UV)(-(step+1))+1 : (UV)step;
    size_t n = ((a <= b && step > 0) || (a >= b && step < 0)) ? distance/stride+1 : 0;
    if (step == 1) RETVAL = mv_view(v,a,n);
    else {
        RETVAL = mv_new(n);
        MathVector *out = mv_get(RETVAL);
        for (size_t i = 0; i < n; i++) {
            size_t k = step > 0 ? a+i*stride : a-i*stride;
            mv_put(out,i,mv_value(v,k),mv_valid(v,k));
        }
    }
  OUTPUT: RETVAL

SV *
_slice_indices(self, positions)
    SV *self
    SV *positions
  CODE:
    MathVector *v = mv_get(self), *idx = mv_get(positions);
    for (size_t i = 0; i < idx->length; i++) {
        MV_REQUIRE(mv_valid(idx,i),"Missing slice index is invalid");
        (void)mv_index(mv_value(idx,i),v->length);
    }
    RETVAL = mv_new(idx->length);
    MathVector *out = mv_get(RETVAL);
    for (size_t i = 0; i < idx->length; i++) {
        size_t k = mv_index(mv_value(idx,i),v->length);
        mv_put(out,i,mv_value(v,k),mv_valid(v,k));
    }
  OUTPUT: RETVAL

SV *
_set(self, positions, values)
    SV *self
    SV *positions
    SV *values
  CODE:
    MathVector *v = mv_get(self), *idx = mv_get(positions), *value = mv_get(values);
    if (idx->length) mv_compatible(idx->length,value->length);
    for (size_t i = 0; i < idx->length; i++) {
        MV_REQUIRE(mv_valid(idx,i),"Missing assignment index is invalid");
        (void)mv_index(mv_value(idx,i),v->length);
    }
    /* Snapshot aliased RHS and indices: assignment must not change later reads. */
    if (v->buffer == value->buffer) value = mv_get(sv_2mortal(mv_copy(value)));
    if (v->buffer == idx->buffer) idx = mv_get(sv_2mortal(mv_copy(idx)));
    for (size_t i = 0; i < idx->length; i++) {
        size_t k = mv_index(mv_value(idx,i),v->length), j = i%value->length;
        mv_put(v,k,mv_value(value,j),mv_valid(value,j));
    }
    RETVAL = SvREFCNT_inc(self);
  OUTPUT: RETVAL

SV *
_where(self, condition)
    SV *self
    SV *condition
  CODE:
    MathVector *v = mv_get(self), *mask = mv_get(condition);
    if (v->length) mv_compatible(v->length,mask->length);
    size_t n = 0;
    for (size_t i = 0; i < v->length; i++) {
        size_t k = i % mask->length;
        if (!mv_valid(mask,k) || isnan(mv_value(mask,k)) || mv_value(mask,k) != 0) n++;
    }
    RETVAL = mv_new(n);
    MathVector *out = mv_get(RETVAL);
    n = 0;
    for (size_t i = 0; i < v->length; i++) {
        size_t k = i%mask->length;
        int unknown = !mv_valid(mask,k) || isnan(mv_value(mask,k));
        if (unknown || mv_value(mask,k) != 0) {
            mv_put(out,n++,mv_value(v,i),unknown ? 0 : mv_valid(v,i));
        }
    }
  OUTPUT: RETVAL

SV *
_missing(self, nan_only)
    SV *self
    int nan_only
  CODE:
    MathVector *v = mv_get(self);
    RETVAL = mv_new(v->length);
    MathVector *out = mv_get(RETVAL);
    for (size_t i = 0; i < v->length; i++) {
        int nan = mv_valid(v,i) && isnan(mv_value(v,i));
        mv_put(out,i,nan_only ? nan : (!mv_valid(v,i) || nan),1);
    }
  OUTPUT: RETVAL

SV *
_summary(self, op, na_rm)
    SV *self
    const char *op
    int na_rm
  CODE:
    RETVAL = mv_summary(mv_get(self),op,na_rm);
  OUTPUT: RETVAL

SV *
_quantile(self, probabilities, na_rm)
    SV *self
    SV *probabilities
    int na_rm
  CODE:
    RETVAL = mv_quantile(mv_get(self),mv_get(probabilities),na_rm);
  OUTPUT: RETVAL

SV *
_order(self, na_last, decreasing, indices, base)
    SV *self
    int na_last
    int decreasing
    int indices
    int base
  CODE:
    RETVAL = mv_ordered(mv_get(self),na_last,decreasing,indices,base);
  OUTPUT: RETVAL

SV *
_native(self)
    SV *self
  CODE:
    MathVector *v = mv_get(self);
    HV *h = newHV();
    hv_stores(h,"abi_version",newSViv(1));
    hv_stores(h,"dtype",newSVpv("double",0));
    hv_stores(h,"length",newSVuv(v->length));
    hv_stores(h,"data_ptr",newSVuv(PTR2UV(v->buffer->data+v->offset)));
    hv_stores(h,"validity_ptr",newSVuv(PTR2UV(v->buffer->valid+(v->offset>>3))));
    hv_stores(h,"validity_bit_offset",newSVuv(v->offset & 7));
    hv_stores(h,"owner",SvREFCNT_inc(self));
    RETVAL = newRV_noinc((SV *)h);
  OUTPUT: RETVAL
