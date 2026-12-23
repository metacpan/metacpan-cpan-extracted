#include "ppport.h"

#ifndef croak_xs_usage
#define croak_xs_usage(cv,msg) croak("Usage: %s(%s)", GvNAME(CvGV(cv)), msg)
#endif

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
    if ((svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom))) {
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
    int iStack;
    HV* hash;
    SV* obj;
    HV* stash;
  PPCODE:
    CXAH_OPTIMIZE_ENTERSUB(constructor);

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

    if (UNLIKELY(items > 1 && !(items & 1))) {
      croak("Uneven number of arguments to constructor.");
    }

    hash = newHV();
    obj = sv_2mortal(sv_bless(newRV_noinc((SV *)hash), stash));

    if (items > 1) {
      if (items >= 13)
        hv_ksplit(hash, (IV)((items - 1) >> 1));
      for (iStack = 1; iStack < items; iStack += 2) {
        /* we could check for the hv_store_ent return value, but perl doesn't in this situation (see pp_anonhash) */
        (void)hv_store_ent(hash, ST(iStack), newSVsv(ST(iStack+1)), 0);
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
  PREINIT:
    char *name;
    char *key;
    STRLEN namelen, keylen;
    bool is_utf8;
  PPCODE:
    name = SvPV(namesv, namelen);
    key = SvPV(keysv, keylen);
    is_utf8 = cBOOL(SvUTF8(keysv));
    switch (ix) {
    case 0: /* newxs_getter */
      INSTALL_NEW_CV_HASH_OBJ(name, CXAH(getter), key, keylen, is_utf8);
      break;
    case 1: { /* newxs_lvalue_accessor */
        INSTALL_NEW_CV_HASH_OBJ(name, CXAH(lvalue_accessor), key, keylen, is_utf8);
        /* Make the CV lvalue-able. "cv" was set by the previous macro */
        CvLVALUE_on(cv);
      }
      break;
    case 2:
    case 3:
      INSTALL_NEW_CV_HASH_OBJ(name, CXAH(defined_predicate), key, keylen, is_utf8);
      break;
    case 4:
      INSTALL_NEW_CV_HASH_OBJ(name, CXAH(exists_predicate), key, keylen, is_utf8);
      break;
    default:
      croak("Invalid alias of newxs_getter called");
      break;
    }

void
newxs_setter(namesv, keysv, chained)
    SV *namesv;
    SV *keysv;
    bool chained;
  ALIAS:
    Class::XSAccessor::newxs_accessor = 1
  PREINIT:
    char *name;
    char *key;
    STRLEN namelen, keylen;
    bool is_utf8;
  PPCODE:
    name = SvPV(namesv, namelen);
    key = SvPV(keysv, keylen);
    is_utf8 = cBOOL(SvUTF8(keysv));
    if (ix == 0) { /* newxs_setter */
      if (chained)
        INSTALL_NEW_CV_HASH_OBJ(name, CXAH(chained_setter), key, keylen, is_utf8);
      else
        INSTALL_NEW_CV_HASH_OBJ(name, CXAH(setter), key, keylen, is_utf8);
    }
    else { /* newxs_accessor */
      if (chained)
        INSTALL_NEW_CV_HASH_OBJ(name, CXAH(chained_accessor), key, keylen, is_utf8);
      else
        INSTALL_NEW_CV_HASH_OBJ(name, CXAH(accessor), key, keylen, is_utf8);
    }

void
newxs_constructor(namesv)
    SV *namesv;
  PREINIT:
    char *name;
    STRLEN namelen;
  PPCODE:
    name = SvPV(namesv, namelen);
    INSTALL_NEW_CV(name, CXAH(constructor));

void
newxs_boolean(namesv, truth)
    SV *namesv;
    bool truth;
  PREINIT:
    char *name;
    STRLEN namelen;
  PPCODE:
    name = SvPV(namesv, namelen);
    if (truth)
      INSTALL_NEW_CV(name, CXAH(constant_true));
    else
      INSTALL_NEW_CV(name, CXAH(constant_false));

void
newxs_test(namesv, keysv)
    SV *namesv;
    SV *keysv;
  PREINIT:
    char *name;
    char *key;
    STRLEN namelen, keylen;
    bool is_utf8;
  PPCODE:
    name = SvPV(namesv, namelen);
    key = SvPV(keysv, keylen);
    is_utf8 = cBOOL(SvUTF8(keysv));
    INSTALL_NEW_CV_HASH_OBJ(name, CXAH(test), key, keylen, is_utf8);


