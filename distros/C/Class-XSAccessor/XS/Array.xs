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
weak_setter(self, newvalue)
    SV* self;
    SV* newvalue;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV* out_sv;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(weak_setter);
    out_sv = cxsa_array_store_weak(aTHX_ (AV *)SvRV(self), index, newvalue);
    if (GIMME_V == G_VOID)
      XSRETURN_EMPTY;
    ST(0) = out_sv;
    XSRETURN(1);

void
weak_chained_setter(self, newvalue)
    SV* self;
    SV* newvalue;
  ALIAS:
  INIT:
    const I32 index = ix;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(weak_chained_setter);
    (void)cxsa_array_store_weak(aTHX_ (AV *)SvRV(self), index, newvalue);
    if (GIMME_V == G_VOID)
      XSRETURN_EMPTY;
    ST(0) = self;
    XSRETURN(1);

void
weak_accessor(self, ...)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(weak_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      SV* out_sv;
      out_sv = cxsa_array_store_weak(aTHX_ (AV *)SvRV(self), index, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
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
weak_chained_accessor(self, ...)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(weak_chained_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      (void)cxsa_array_store_weak(aTHX_ (AV *)SvRV(self), index, newvalue);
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
    if ((svp = cxsa_array_fetch_fast(aTHX_ (AV *)SvRV(self), index))
        && cxsa_sv_is_defined(aTHX_ *svp)) {
      XSRETURN_YES;
    }
    XSRETURN_NO;

void
clearer(self)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(clearer);
    if (GIMME_V == G_VOID) {
      (void)av_delete((AV *)SvRV(self), index, G_DISCARD);
      XSRETURN_EMPTY;
    }
    else {
      SV * const deleted = av_delete((AV *)SvRV(self), index, 0);
      if (deleted != NULL) {
        ST(0) = deleted;
        XSRETURN(1);
      }
      XSRETURN_UNDEF;
    }

void
lazy_getter(self)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(lazy_getter);
    if (LIKELY((svp = cxsa_array_fetch_if_exists_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = svp[0];
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_array_lazy_miss(aTHX_ cv, self, index, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
lazy_accessor(self, ...)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(lazy_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_ARRAY_STORE((AV *)SvRV(self), index, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = newvalue;
      XSRETURN(1);
    }
    else if (LIKELY((svp = cxsa_array_fetch_if_exists_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = svp[0];
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_array_lazy_miss(aTHX_ cv, self, index, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
lazy_chained_accessor(self, ...)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(lazy_chained_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_ARRAY_STORE((AV *)SvRV(self), index, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = self;
      XSRETURN(1);
    }
    else if (LIKELY((svp = cxsa_array_fetch_if_exists_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = svp[0];
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_array_lazy_miss(aTHX_ cv, self, index, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
lazy_weak_accessor(self, ...)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(lazy_weak_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      SV* out_sv = cxsa_array_store_weak(aTHX_ (AV *)SvRV(self), index, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }
    else if (LIKELY((svp = cxsa_array_fetch_if_exists_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = svp[0];
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_array_lazy_miss(aTHX_ cv, self, index, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
lazy_weak_chained_accessor(self, ...)
    SV* self;
  ALIAS:
  INIT:
    const I32 index = ix;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_ARRAY(self);
    CXAA_OPTIMIZE_ENTERSUB(lazy_weak_chained_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      (void)cxsa_array_store_weak(aTHX_ (AV *)SvRV(self), index, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = self;
      XSRETURN(1);
    }
    else if (LIKELY((svp = cxsa_array_fetch_if_exists_fast(aTHX_ (AV *)SvRV(self), index)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = svp[0];
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_array_lazy_miss(aTHX_ cv, self, index, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
constructor(class, ...)
    SV* class;
  PREINIT:
    AV* array;
    SV* obj;
    HV* stash;
  PPCODE:
    CXAA_OPTIMIZE_ENTERSUB(constructor);

    stash = cxsa_resolve_ctor_stash(aTHX_ class);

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

    stash = cxsa_resolve_ctor_stash(aTHX_ class);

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
    Class::XSAccessor::Array::newxs_clearer         = 3
  CODE:
    switch (ix) {
    case 0: /* newxs_getter */
      (void)cxsa_install_array_xsub(aTHX_ namesv, CXAA(getter), index);
      break;
    case 1: /* newxs_lvalue_accessor */
      {
        CV * const installed = cxsa_install_array_xsub(aTHX_ namesv, CXAA(lvalue_accessor), index);
        CvLVALUE_on(installed);
        break;
      }
    case 2: /* newxs_predicate */
      (void)cxsa_install_array_xsub(aTHX_ namesv, CXAA(predicate), index);
      break;
    case 3: /* newxs_clearer */
      (void)cxsa_install_array_xsub(aTHX_ namesv, CXAA(clearer), index);
      break;
    default:
      croak("Invalid alias of newxs_getter called");
      break;
    }

void
newxs_setter(namesv, index, chained, flags = 0)
    SV *namesv;
    IV index;
    bool chained;
    UV flags;
  ALIAS:
    Class::XSAccessor::Array::newxs_accessor = 1
  PREINIT:
    bool is_chained;
    bool is_weak;
  CODE:
    is_chained = chained || cBOOL(flags & CXSA_FLAG_CHAINED);
    is_weak = cBOOL(flags & CXSA_FLAG_WEAK_REF);
    if (ix == 0) { /* newxs_setter */
      if (is_weak) {
        (void)cxsa_install_array_xsub(aTHX_ namesv, is_chained ? CXAA(weak_chained_setter) : CXAA(weak_setter), index);
      }
      else {
        (void)cxsa_install_array_xsub(aTHX_ namesv, is_chained ? CXAA(chained_setter) : CXAA(setter), index);
      }
    }
    else { /* newxs_accessor */
      if (is_weak) {
        (void)cxsa_install_array_xsub(aTHX_ namesv, is_chained ? CXAA(weak_chained_accessor) : CXAA(weak_accessor), index);
      }
      else {
        (void)cxsa_install_array_xsub(aTHX_ namesv, is_chained ? CXAA(chained_accessor) : CXAA(accessor), index);
      }
    }

void
newxs_constructor(namesv)
    SV *namesv;
  ALIAS:
    Class::XSAccessor::Array::newxs_positional_constructor = 1
  CODE:
    (void)cxsa_install_xsub(aTHX_ namesv, ix == 1 ? CXAA(positional_constructor) : CXAA(constructor));

void
newxs_lazy_getter(namesv, index, mode, specsv, flags = 0)
    SV *namesv;
    IV index;
    IV mode;
    SV *specsv;
    UV flags;
  ALIAS:
    Class::XSAccessor::Array::newxs_lazy_accessor = 1
  PREINIT:
    AV *lav;
    CV *installed;
  CODE:
    lav = cxsa_build_lazy_spec_av(aTHX_ mode, specsv, flags);
    if (ix == 0) {
      installed = cxsa_install_array_xsub(aTHX_ namesv, CXAA(lazy_getter), index);
    }
    else {
      const bool is_chained = cBOOL(flags & CXSA_FLAG_CHAINED);
      const bool is_weak    = cBOOL(flags & CXSA_FLAG_WEAK_REF);
      if (is_weak) {
        installed = cxsa_install_array_xsub(aTHX_ namesv, is_chained ? CXAA(lazy_weak_chained_accessor) : CXAA(lazy_weak_accessor), index);
      }
      else {
        installed = cxsa_install_array_xsub(aTHX_ namesv, is_chained ? CXAA(lazy_chained_accessor) : CXAA(lazy_accessor), index);
      }
    }
    cxsa_attach_lazy_spec_av(aTHX_ installed, lav);
