/* MathVector native ABI, version 1. GPL-2-or-later.
 * Public consumers must retain the owning Perl SV while borrowing pointers.
 * Never free or realloc borrowed storage. See docs/NATIVE.md.
 */
#ifndef MATH_RMATH_VECTOR_H
#define MATH_RMATH_VECTOR_H
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include <stdlib.h>
#include <limits.h>

typedef struct {
    size_t refs, capacity;
    double *data;
    unsigned char *valid;
} MVBuffer;
typedef struct {
    MVBuffer *buffer;
    size_t offset, length;
    int inplace;
} MathVector;

static SV *mv_exception(const char *kind, const char *message) {
    HV *h = newHV();
    char package[96];
    my_snprintf(package, sizeof package, "X::Rmath::%s", kind);
    hv_stores(h, "message", newSVpv(message, 0));
    return sv_bless(newRV_noinc((SV *)h), gv_stashpv(package, GV_ADD));
}
static void mv_fail(const char *kind, const char *message) {
    croak_sv(sv_2mortal(mv_exception(kind,message)));
}
#define MV_REQUIRE(test, message) do { if (!(test)) mv_fail("InvalidArgument", message); } while(0)

/* Resolve magic once and retain array entries independently of their source.
 * A tied FETCH may resize its array or release earlier native objects. */
static AV *mv_array_ref(SV *array) {
    MV_REQUIRE(array && SvROK(array) && SvTYPE(SvRV(array)) == SVt_PVAV,
        "Expected array reference");
    return (AV *)sv_2mortal(SvREFCNT_inc(SvRV(array)));
}
static AV *mv_array_snapshot(SV *array) {
    AV *source = mv_array_ref(array);
    SSize_t last = av_len(source);
    MV_REQUIRE(last >= -1 && last < IV_MAX/(IV)sizeof(SV *),
        "Array length exceeds addressable storage");
    AV *snapshot = (AV *)sv_2mortal((SV *)newAV());
    if (last >= 0) av_extend(snapshot,last);
    for (SSize_t i = 0; i <= last; i++) {
        SV **item = av_fetch(source,i,0);
        SV *value = item ? sv_2mortal(SvREFCNT_inc(*item)) : NULL;
        av_push(snapshot,value ? newSVsv(value) : newSV(0));
    }
    return snapshot;
}
static SV *mv_array_item(AV *array, SSize_t i) {
    SV **item = av_fetch(array,i,0);
    MV_REQUIRE(item && SvOK(*item), "Missing native array entry");
    return *item;
}

static int mv_magic_free(pTHX_ SV *sv, MAGIC *mg) {
    MathVector *v = (MathVector *)mg->mg_ptr;
    PERL_UNUSED_ARG(sv);
    if (v) {
        if (--v->buffer->refs == 0) {
            Safefree(v->buffer->data);
            Safefree(v->buffer->valid);
            Safefree(v->buffer);
        }
        Safefree(v);
        mg->mg_ptr = NULL;
    }
    return 0;
}
static MGVTBL mv_vtable = { .svt_free = mv_magic_free };

/* Call only while the SV is live; returned pointers are never serialized. */
static MathVector *mv_get(SV *sv) {
    MAGIC *mg = SvROK(sv) ? mg_findext(SvRV(sv), PERL_MAGIC_ext, &mv_vtable) : NULL;
    MV_REQUIRE(mg && mg->mg_ptr, "Expected a live MathVector");
    return (MathVector *)mg->mg_ptr;
}
static int mv_is_vector(SV *sv) {
    return SvROK(sv) && mg_findext(SvRV(sv), PERL_MAGIC_ext, &mv_vtable) != NULL;
}
static int mv_valid(const MathVector *v, size_t i) {
    size_t k = v->offset + i;
    return (v->buffer->valid[k >> 3] >> (k & 7)) & 1;
}
static void mv_set_valid(MathVector *v, size_t i, int valid) {
    size_t k = v->offset + i;
    unsigned char mask = (unsigned char)(1u << (k & 7));
    if (valid) v->buffer->valid[k >> 3] |= mask;
    else v->buffer->valid[k >> 3] &= (unsigned char)~mask;
}
static double mv_value(const MathVector *v, size_t i) {
    return v->buffer->data[v->offset + i];
}
static void mv_put(MathVector *v, size_t i, double x, int valid) {
    v->buffer->data[v->offset + i] = x;
    mv_set_valid(v, i, valid);
}
static SV *mv_wrap(MathVector *v) {
    SV *inner = newSV(0);
    MAGIC *mg = sv_magicext(inner, NULL, PERL_MAGIC_ext, &mv_vtable, NULL, 0);
    mg->mg_ptr = (char *)v;
    SV *obj = sv_bless(newRV_noinc(inner), gv_stashpv("MathVector", GV_ADD));
    SvREADONLY_on(inner);
    return obj;
}
static SV *mv_new(size_t n) {
    MathVector *v;
    MVBuffer *b;
    MV_REQUIRE(n <= (size_t)IV_MAX / sizeof(double), "Vector length exceeds addressable storage");
    Newxz(v, 1, MathVector);
    Newxz(b, 1, MVBuffer);
    v->buffer = b;
    b->refs = 1; b->capacity = n; v->length = n;
    /* Attach before allocating the payload so Perl unwinding owns the metadata. */
    SV *obj = sv_2mortal(mv_wrap(v));
    Newxz(b->data, n ? n : 1, double);
    Newx(b->valid, (n + 7) / 8 + 1, unsigned char);
    memset(b->valid, 255, (n + 7) / 8 + 1);
    return SvREFCNT_inc(obj);
}
static SV *mv_view(MathVector *source, size_t start, size_t n) {
    MathVector *v;
    Newxz(v, 1, MathVector);
    v->buffer = source->buffer;
    v->buffer->refs++;
    v->offset = source->offset + start;
    v->length = n;
    return mv_wrap(v);
}
static SV *mv_copy(MathVector *v) {
    SV *obj = mv_new(v->length);
    MathVector *out = mv_get(obj);
    if (v->length) Copy(v->buffer->data + v->offset, out->buffer->data, v->length, double);
    for (size_t i = 0; i < v->length; i++) mv_set_valid(out, i, mv_valid(v, i));
    return obj;
}
static double mv_number(SV *sv) {
    MV_REQUIRE(!SvROK(sv) && SvOK(sv) && looks_like_number(sv),
        "Only numeric values, undef/NA, arrays, and MathVectors are accepted");
    return SvNV(sv);
}
static SV *mv_element(MathVector *v, size_t i) {
    return mv_valid(v,i) ? newSVnv(mv_value(v,i)) : newSV(0);
}
static size_t mv_index(double x, size_t n) {
    MV_REQUIRE(isfinite(x) && floor(x) == x, "Index must be a finite integer");
    if (x < 0) x += (double)n;
    MV_REQUIRE(x >= 0 && x < (double)n, "Index outside vector bounds");
    return (size_t)x;
}
static void mv_compatible(size_t n, size_t p) {
    MV_REQUIRE(p && n % p == 0, "Vector lengths must divide the longest length exactly");
}
#endif
