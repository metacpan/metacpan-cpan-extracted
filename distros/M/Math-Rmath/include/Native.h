/* Public read-only interoperability ABI. GPL-2-or-later.
 * Include AFTER EXTERN.h, perl.h, XSUB.h in another XS extension.
 * This helper copies only metadata; it does not copy the numeric buffer.
 */
#ifndef MATH_RMATH_NATIVE_V1
#define MATH_RMATH_NATIVE_V1
#include <stdint.h>
#include <stddef.h>

typedef struct {
    const double *data;
    const unsigned char *validity;
    size_t length;
    unsigned validity_bit_offset;
    SV *anchor; /* retained descriptor; release when no longer borrowing */
} MathVectorNativeV1;

static inline SV *mathvector_field(pTHX_ HV *hv, const char *key, I32 length) {
    SV **value = hv_fetch(hv,key,length,0);
    if (!value) croak("Invalid MathVector native descriptor");
    return *value;
}
static inline MathVectorNativeV1 mathvector_borrow_v1(pTHX_ SV *vector) {
    dSP;
    MathVectorNativeV1 view;
    ENTER; SAVETMPS;
    PUSHMARK(SP); XPUSHs(vector); PUTBACK;
    if (call_method("as_native",G_SCALAR) != 1)
        croak("MathVector as_native returned no descriptor");
    SPAGAIN;
    SV *descriptor = POPs;
    if (!SvROK(descriptor) || SvTYPE(SvRV(descriptor)) != SVt_PVHV)
        croak("Expected MathVector native descriptor");
    HV *hv = (HV *)SvRV(descriptor);
    if (SvIV(mathvector_field(aTHX_ hv,"abi_version",11)) != 1)
        croak("Unsupported MathVector native ABI");
    view.data = INT2PTR(const double *,SvUV(mathvector_field(aTHX_ hv,"data_ptr",8)));
    view.validity = INT2PTR(const unsigned char *,SvUV(mathvector_field(aTHX_ hv,"validity_ptr",12)));
    view.length = (size_t)SvUV(mathvector_field(aTHX_ hv,"length",6));
    view.validity_bit_offset = (unsigned)SvUV(mathvector_field(aTHX_ hv,"validity_bit_offset",19));
    view.anchor = SvREFCNT_inc(descriptor);
    PUTBACK; FREETMPS; LEAVE;
    return view;
}
static inline int mathvector_is_valid_v1(const MathVectorNativeV1 *view, size_t i) {
    size_t bit = view->validity_bit_offset+i;
    return (view->validity[bit>>3] >> (bit&7)) & 1;
}
static inline void mathvector_release_v1(pTHX_ MathVectorNativeV1 *view) {
    SvREFCNT_dec(view->anchor);
    view->anchor = NULL;
    view->data = NULL; view->validity = NULL; view->length = 0;
}
#endif
