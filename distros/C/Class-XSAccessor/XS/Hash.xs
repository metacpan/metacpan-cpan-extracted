MODULE = Class::XSAccessor        PACKAGE = Class::XSAccessor
PROTOTYPES: DISABLE

void
getter(self)
    SV* self;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(getter);
    if (LIKELY((svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
      ST(0) = *svp;
      XSRETURN(1);
    }
    else
      XSRETURN_UNDEF;

void
lvalue_accessor(self)
    SV* self;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(lvalue_accessor);
    if (LIKELY((svp = cxsa_hash_fetch_lvalue_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
      ST(0) = *svp;
      XSRETURN(1);
    }
    else
      XSRETURN_UNDEF;

void
setter(self, newvalue)
    SV* self;
    SV* newvalue;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(setter);
    CXSA_HASH_STORE((HV*)SvRV(self), readfrom, newvalue);
    if (GIMME_V == G_VOID)
      XSRETURN_EMPTY;
    ST(0) = newvalue;
    XSRETURN(1);

void
chained_setter(self, newvalue)
    SV* self;
    SV* newvalue;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(chained_setter);
    CXSA_HASH_STORE((HV*)SvRV(self), readfrom, newvalue);
    if (GIMME_V == G_VOID)
      XSRETURN_EMPTY;
    ST(0) = self;
    XSRETURN(1);

void
accessor(self, ...)
    SV* self;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_HASH_STORE((HV*)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = newvalue;
      XSRETURN(1);
    }
    else {
      if (LIKELY((svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
        ST(0) = *svp;
        XSRETURN(1);
      }
      else
        XSRETURN_UNDEF;
    }

void
chained_accessor(self, ...)
    SV* self;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(chained_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_HASH_STORE((HV*)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = self;
      XSRETURN(1);
    }
    else {
      if (LIKELY((svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
        ST(0) = *svp;
        XSRETURN(1);
      }
      else
        XSRETURN_UNDEF;
    }

void
weak_setter(self, newvalue)
    SV* self;
    SV* newvalue;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV* out_sv;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(weak_setter);
    out_sv = cxsa_hash_store_weak(aTHX_ (HV*)SvRV(self), readfrom, newvalue);
    if (GIMME_V == G_VOID)
      XSRETURN_EMPTY;
    ST(0) = out_sv;
    XSRETURN(1);

void
weak_chained_setter(self, newvalue)
    SV* self;
    SV* newvalue;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(weak_chained_setter);
    (void)cxsa_hash_store_weak(aTHX_ (HV*)SvRV(self), readfrom, newvalue);
    if (GIMME_V == G_VOID)
      XSRETURN_EMPTY;
    ST(0) = self;
    XSRETURN(1);

void
weak_accessor(self, ...)
    SV* self;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(weak_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      SV* out_sv;
      out_sv = cxsa_hash_store_weak(aTHX_ (HV*)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }
    else {
      if (LIKELY((svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
        ST(0) = *svp;
        XSRETURN(1);
      }
      else
        XSRETURN_UNDEF;
    }

void
weak_chained_accessor(self, ...)
    SV* self;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(weak_chained_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      (void)cxsa_hash_store_weak(aTHX_ (HV*)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = self;
      XSRETURN(1);
    }
    else {
      if (LIKELY((svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
        ST(0) = *svp;
        XSRETURN(1);
      }
      else
        XSRETURN_UNDEF;
    }

void
exists_predicate(self)
    SV* self;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(exists_predicate);
    if (cxsa_hash_exists_fast(aTHX_ (HV *)SvRV(self), readfrom))
      XSRETURN_YES;
    else
      XSRETURN_NO;

void
defined_predicate(self)
    SV* self;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(defined_predicate);
    if ((svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom))
        && cxsa_sv_is_defined(aTHX_ *svp)) {
      XSRETURN_YES;
    }
    XSRETURN_NO;

void
clearer(self)
    SV* self;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(clearer);
    if (GIMME_V == G_VOID) {
      (void)CXSA_HASH_DELETE((HV *)SvRV(self), readfrom->key, readfrom->len, readfrom->hash, G_DISCARD);
      XSRETURN_EMPTY;
    }
    else {
      SV * const deleted = CXSA_HASH_DELETE((HV *)SvRV(self), readfrom->key, readfrom->len, readfrom->hash, 0);
      if (deleted != NULL) {
        ST(0) = deleted;
        XSRETURN(1);
      }
      XSRETURN_UNDEF;
    }

void
lazy_getter(self)
    SV* self;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(lazy_getter);
    if (LIKELY((svp = cxsa_hash_fetch_if_exists_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = *svp;
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_hash_lazy_miss(aTHX_ cv, self, readfrom, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
lazy_accessor(self, ...)
    SV* self;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(lazy_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_HASH_STORE((HV*)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = newvalue;
      XSRETURN(1);
    }
    else if (LIKELY((svp = cxsa_hash_fetch_if_exists_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = *svp;
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_hash_lazy_miss(aTHX_ cv, self, readfrom, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
lazy_chained_accessor(self, ...)
    SV* self;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(lazy_chained_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_HASH_STORE((HV*)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = self;
      XSRETURN(1);
    }
    else if (LIKELY((svp = cxsa_hash_fetch_if_exists_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = *svp;
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_hash_lazy_miss(aTHX_ cv, self, readfrom, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
lazy_weak_accessor(self, ...)
    SV* self;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(lazy_weak_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      SV* out_sv = cxsa_hash_store_weak(aTHX_ (HV*)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }
    else if (LIKELY((svp = cxsa_hash_fetch_if_exists_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = *svp;
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_hash_lazy_miss(aTHX_ cv, self, readfrom, GIMME_V);
      SPAGAIN;
      if (out_sv == NULL)
        XSRETURN_EMPTY;
      ST(0) = out_sv;
      XSRETURN(1);
    }

void
lazy_weak_chained_accessor(self, ...)
    SV* self;
  INIT:
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(lazy_weak_chained_accessor);
    if (items > 1) {
      SV* newvalue = ST(1);
      (void)cxsa_hash_store_weak(aTHX_ (HV*)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = self;
      XSRETURN(1);
    }
    else if (LIKELY((svp = cxsa_hash_fetch_if_exists_fast(aTHX_ (HV *)SvRV(self), readfrom)) != NULL)) {
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = *svp;
      XSRETURN(1);
    }
    else {
      SV * const out_sv = cxsa_hash_lazy_miss(aTHX_ cv, self, readfrom, GIMME_V);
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
    int iStack;
    HV* hash;
    SV* obj;
    HV* stash;
  PPCODE:
    CXAH_OPTIMIZE_ENTERSUB(constructor);

    stash = cxsa_resolve_ctor_stash(aTHX_ class);

    if (UNLIKELY(items > 1 && !(items & 1))) {
      croak("Uneven number of arguments to constructor.");
    }

    hash = newHV();
    obj = sv_2mortal(sv_bless(newRV_noinc((SV *)hash), stash));

    if (items > 1) {
      if (items >= 13)
        hv_ksplit(hash, (IV)((items - 1) >> 1));
      for (iStack = 1; iStack < items; iStack += 2) {
        SV * const key = ST(iStack);
        SV * const val = newSVsv(ST(iStack+1));
        if (UNLIKELY(SvMAGICAL(key) || SvAMAGIC(key))) {
          ENTER;
          SAVEFREESV(val);
          if (hv_store_ent(hash, key, val, 0) != NULL)
            SvREFCNT_inc(val);
          LEAVE;
        }
        else if (UNLIKELY(hv_store_ent(hash, key, val, 0) == NULL)) {
          SvREFCNT_dec(val);
        }
      }
    }

    ST(0) = obj;
    XSRETURN(1);

void
constant_false(self)
  SV *self;
  PPCODE:
    PERL_UNUSED_VAR(self);
    CXSA_CHECK_NOT_LVALUE();
    CXAH_OPTIMIZE_ENTERSUB(constant_false);
    {
      XSRETURN_NO;
    }

void
constant_true(self)
    SV* self;
  PPCODE:
    PERL_UNUSED_VAR(self);
    CXSA_CHECK_NOT_LVALUE();
    CXAH_OPTIMIZE_ENTERSUB(constant_true);
    {
      XSRETURN_YES;
    }

void
test(self, ...)
    SV* self;
  INIT:
    /* Get the const hash key struct from the global storage */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
    SV** svp;
  PPCODE:
    CXA_CHECK_HASH(self);
    warn("cxah: accessor: inside test");
    CXAH_OPTIMIZE_ENTERSUB_TEST(test);
    if (items > 1) {
      SV* newvalue = ST(1);
      CXSA_HASH_STORE((HV*)SvRV(self), readfrom, newvalue);
      sp = PL_stack_base + ax - 1;
      PUSHs(newvalue);
    }
    else {
      if ((svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom))) {
        sp = PL_stack_base + ax - 1;
        PUSHs(*svp);
      }
      else
        XSRETURN_UNDEF;
    }

void
newxs_getter(namesv, keysv)
    SV *namesv;
    SV *keysv;
  ALIAS:
    Class::XSAccessor::newxs_lvalue_accessor = 1
    Class::XSAccessor::newxs_predicate = 2
    Class::XSAccessor::newxs_defined_predicate = 3
    Class::XSAccessor::newxs_exists_predicate = 4
    Class::XSAccessor::newxs_clearer = 5
  CODE:
    switch (ix) {
    case 0: /* newxs_getter */
      (void)cxsa_install_hash_xsub(aTHX_ namesv, CXAH(getter), keysv);
      break;
    case 1: { /* newxs_lvalue_accessor */
        CV * const installed = cxsa_install_hash_xsub(aTHX_ namesv, CXAH(lvalue_accessor), keysv);
        CvLVALUE_on(installed);
      }
      break;
    case 2:
    case 3:
      (void)cxsa_install_hash_xsub(aTHX_ namesv, CXAH(defined_predicate), keysv);
      break;
    case 4:
      (void)cxsa_install_hash_xsub(aTHX_ namesv, CXAH(exists_predicate), keysv);
      break;
    case 5:
      (void)cxsa_install_hash_xsub(aTHX_ namesv, CXAH(clearer), keysv);
      break;
    default:
      croak("Invalid alias of newxs_getter called");
      break;
    }

void
newxs_setter(namesv, keysv, chained, flags = 0)
    SV *namesv;
    SV *keysv;
    bool chained;
    UV flags;
  ALIAS:
    Class::XSAccessor::newxs_accessor = 1
  PREINIT:
    bool is_chained;
    bool is_weak;
  CODE:
    is_chained = chained || cBOOL(flags & CXSA_FLAG_CHAINED);
    is_weak = cBOOL(flags & CXSA_FLAG_WEAK_REF);
    if (ix == 0) { /* newxs_setter */
      if (is_weak) {
        (void)cxsa_install_hash_xsub(aTHX_ namesv, is_chained ? CXAH(weak_chained_setter) : CXAH(weak_setter), keysv);
      }
      else {
        (void)cxsa_install_hash_xsub(aTHX_ namesv, is_chained ? CXAH(chained_setter) : CXAH(setter), keysv);
      }
    }
    else { /* newxs_accessor */
      if (is_weak) {
        (void)cxsa_install_hash_xsub(aTHX_ namesv, is_chained ? CXAH(weak_chained_accessor) : CXAH(weak_accessor), keysv);
      }
      else {
        (void)cxsa_install_hash_xsub(aTHX_ namesv, is_chained ? CXAH(chained_accessor) : CXAH(accessor), keysv);
      }
    }

void
newxs_constructor(namesv)
    SV *namesv;
  CODE:
    (void)cxsa_install_xsub(aTHX_ namesv, CXAH(constructor));

void
newxs_boolean(namesv, truth)
    SV *namesv;
    bool truth;
  CODE:
    (void)cxsa_install_xsub(aTHX_ namesv, truth ? CXAH(constant_true) : CXAH(constant_false));

void
newxs_test(namesv, keysv)
    SV *namesv;
    SV *keysv;
  CODE:
    (void)cxsa_install_hash_xsub(aTHX_ namesv, CXAH(test), keysv);

void
newxs_lazy_getter(namesv, keysv, mode, specsv, flags = 0)
    SV *namesv;
    SV *keysv;
    IV mode;
    SV *specsv;
    UV flags;
  ALIAS:
    Class::XSAccessor::newxs_lazy_accessor = 1
  PREINIT:
    AV *lav;
    CV *installed;
  CODE:
    lav = cxsa_build_lazy_spec_av(aTHX_ mode, specsv, flags);
    if (ix == 0) {
      installed = cxsa_install_hash_xsub(aTHX_ namesv, CXAH(lazy_getter), keysv);
    }
    else {
      const bool is_chained = cBOOL(flags & CXSA_FLAG_CHAINED);
      const bool is_weak    = cBOOL(flags & CXSA_FLAG_WEAK_REF);
      if (is_weak) {
        installed = cxsa_install_hash_xsub(aTHX_ namesv, is_chained ? CXAH(lazy_weak_chained_accessor) : CXAH(lazy_weak_accessor), keysv);
      }
      else {
        installed = cxsa_install_hash_xsub(aTHX_ namesv, is_chained ? CXAH(lazy_chained_accessor) : CXAH(lazy_accessor), keysv);
      }
    }
    cxsa_attach_lazy_spec_av(aTHX_ installed, lav);


