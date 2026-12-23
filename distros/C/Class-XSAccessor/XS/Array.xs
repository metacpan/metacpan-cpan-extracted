#define NEED_sv_2pv_flags_GLOBAL
#include "ppport.h"

MODULE = Class::XSAccessor		PACKAGE = Class::XSAccessor::Array
PROTOTYPES: DISABLE

void
getter(self)
    SV* self;
  ALIAS:
  INIT:
    /* ix is the array index stored in XSANY.any_i32 */
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(getter);
    if (LIKELY((svp = cxsa_array_fetch_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
      ST(0) = svp[0];
      XSRETURN(1);
    }
    else
      XSRETURN_UNDEF;

void
lvalue_accessor(self)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(lvalue_accessor);
    if (LIKELY((svp = cxsa_array_fetch_lvalue_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
      ST(0) = *svp;
      XSRETURN(1);
    }
    else
      XSRETURN_UNDEF;

void
setter(self, newvalue)
    SV* self;
    SV* newvalue;
  ALIAS:
  INIT:
    const I32 index = ix;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(setter);
    CXSA_ARRAY_STORE((AV *)SvRV(self), index, newvalue);
    if (GIMME_V == G_VOID)
      XSRETURN_EMPTY;
    ST(0) = newvalue;
    XSRETURN(1);

void
chained_setter(self, newvalue)
    SV* self;
    SV* newvalue;
  ALIAS:
  INIT:
    const I32 index = ix;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(chained_setter);
    CXSA_ARRAY_STORE((AV *)SvRV(self), index, newvalue);
    if (GIMME_V == G_VOID)
      XSRETURN_EMPTY;
    ST(0) = self;
    XSRETURN(1);

void
accessor(self, ...)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_ARRAY_STORE((AV *)SvRV(self), index, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = newvalue;
      XSRETURN(1);
    }
    else {
      if (LIKELY((svp = cxsa_array_fetch_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
        ST(0) = svp[0];
        XSRETURN(1);
      }
      else
        XSRETURN_UNDEF;
    }

void
chained_accessor(self, ...)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(chained_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_ARRAY_STORE((AV *)SvRV(self), index, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = self;
      XSRETURN(1);
    }
    else {
      if (LIKELY((svp = cxsa_array_fetch_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
        ST(0) = svp[0];
        XSRETURN(1);
      }
      else
        XSRETURN_UNDEF;
    }

void
predicate(self)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(predicate);
    if ((svp = cxsa_array_fetch_fast(aTHX_ (AV *)SvRV(self), index))) {
      SV *sv = *svp;
      SvGETMAGIC(sv);
      if (SvOK(sv))
        XSRETURN_YES;
    }
    XSRETURN_NO;

void
constructor(class, ...)
    SV* class;
  PREINIT:
    AV* array;
    SV* obj;
    HV* stash;
  PPCODE:
    CXAA_OPTIMIZE_ENTERSUB(constructor);

    if (UNLIKELY(!SvOK(class))) {
      croak("Can't call constructor on an undefined value");
    }

    if (SvROK(class)) {
      SV* const referent = SvRV(class);
      if (UNLIKELY(!SvOBJECT(referent))) {
        croak("Can't call constructor on an unblessed reference");
      }
      stash = SvSTASH(referent);
    }
    else {
      stash = gv_stashsv(class, GV_ADD);
    }

    if (UNLIKELY(!stash)) {
      croak("Can't bless into an invalid package");
    }

    array = newAV();
    obj = sv_bless( newRV_noinc((SV*)array), stash );
    /* we ignore arguments. See Class::XSAccessor's XS code for
     * how we'd use them in case of bless {@_} => $class.
     */
    ST(0) = sv_2mortal(obj);
    XSRETURN(1);

void
positional_constructor(class, ...)
    SV* class;
  PREINIT:
    AV* array;
    SV* obj;
    HV* stash;
  PPCODE:
    CXAA_OPTIMIZE_ENTERSUB(positional_constructor);

    if (UNLIKELY(!SvOK(class))) {
      croak("Can't call constructor on an undefined value");
    }

    if (SvROK(class)) {
      SV* const referent = SvRV(class);
      if (UNLIKELY(!SvOBJECT(referent))) {
        croak("Can't call constructor on an unblessed reference");
      }
      stash = SvSTASH(referent);
    }
    else {
      stash = gv_stashsv(class, GV_ADD);
    }

    if (UNLIKELY(!stash)) {
      croak("Can't bless into an invalid package");
    }

    array = newAV();
    obj = sv_2mortal(sv_bless(newRV_noinc((SV *)array), stash));
    if (items > 1) {
      I32 i;
      av_extend(array, items - 2);
      for (i = 1; i < items; ++i) {
        SV *val = newSVsv(ST(i));
        if (UNLIKELY(!av_store(array, i - 1, val))) {
          SvREFCNT_dec(val);
          croak("Failure to store value in array");
        }
      }
    }
    ST(0) = obj;
    XSRETURN(1);

void
newxs_getter(namesv, index)
    SV *namesv;
    IV index;
  ALIAS:
    Class::XSAccessor::Array::newxs_lvalue_accessor = 1
    Class::XSAccessor::Array::newxs_predicate       = 2
  PREINIT:
    char *name;
    STRLEN namelen;
  PPCODE:
    name = SvPV(namesv, namelen);
    switch (ix) {
    case 0: /* newxs_getter */
      INSTALL_NEW_CV_ARRAY_OBJ(name, CXAA(getter), index);
      break;
    case 1: /* newxs_lvalue_accessor */
      {
        INSTALL_NEW_CV_ARRAY_OBJ(name, CXAA(lvalue_accessor), index);
        /* Make the CV lvalue-able. "cv" was set by the previous macro */
        CvLVALUE_on(cv);
        break;
      }
    case 2: /* newxs_predicate */
      INSTALL_NEW_CV_ARRAY_OBJ(name, CXAA(predicate), index);
      break;
    default:
      croak("Invalid alias of newxs_getter called");
      break;
    }

void
newxs_setter(namesv, index, chained)
    SV *namesv;
    IV index;
    bool chained;
  ALIAS:
    Class::XSAccessor::Array::newxs_accessor = 1
  PREINIT:
    char *name;
    STRLEN namelen;
  PPCODE:
    name = SvPV(namesv, namelen);
    if (ix == 0) { /* newxs_setter */
      if (chained)
        INSTALL_NEW_CV_ARRAY_OBJ(name, CXAA(chained_setter), index);
      else
        INSTALL_NEW_CV_ARRAY_OBJ(name, CXAA(setter), index);
    }
    else { /* newxs_accessor */
      if (chained)
        INSTALL_NEW_CV_ARRAY_OBJ(name, CXAA(chained_accessor), index);
      else
        INSTALL_NEW_CV_ARRAY_OBJ(name, CXAA(accessor), index);
    }

void
newxs_constructor(namesv)
    SV *namesv;
  ALIAS:
    Class::XSAccessor::Array::newxs_positional_constructor = 1
  PREINIT:
    char *name;
    STRLEN namelen;
  PPCODE:
    name = SvPV(namesv, namelen);
    if (ix == 1) {
      INSTALL_NEW_CV(name, CXAA(positional_constructor));
    }
    else {
      INSTALL_NEW_CV(name, CXAA(constructor));
    }
