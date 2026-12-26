MODULE = Class::XSAccessor        PACKAGE = Class::XSAccessor
PROTOTYPES: DISABLE


void
array_setter(self, ...)
    SV* self;
  INIT:
    /* NOTE: This method is for Class::Accessor compatibility only. It's not
     *       part of the normal API! */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(array_setter);
    if (items == 2) {
      SV * const newvalue = ST(1);
      CXSA_HASH_STORE((HV *)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = newvalue;
      XSRETURN(1);
    }
    else if (items > 2) {
      I32 i;
      AV * const tmp = newAV();
      SV * const arr_ref = sv_2mortal(newRV_noinc((SV *)tmp));
      av_extend(tmp, items - 2);
      for (i = 1; i < items; ++i) {
        SV * const val = newSVsv(ST(i));
        if (UNLIKELY(!av_store(tmp, i - 1, val))) {
          SvREFCNT_dec(val);
          croak("Failure to store value in array");
        }
      }
      CXSA_HASH_STORE((HV *)SvRV(self), readfrom, arr_ref);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = arr_ref;
      XSRETURN(1);
    }
    else {
      croak_xs_usage(cv, "self, newvalue(s)");
    }

void
array_accessor(self, ...)
    SV* self;
  INIT:
    /* NOTE: This method is for Class::Accessor compatibility only. It's not
     *       part of the normal API! */
    const autoxs_hashkey * readfrom = CXAH_GET_HASHKEY;
  PPCODE:
    CXSA_CHECK_NOT_LVALUE();
    CXA_CHECK_HASH(self);
    CXAH_OPTIMIZE_ENTERSUB(array_accessor);
    if (items == 1) {
      SV ** const svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      if (LIKELY(svp != NULL)) {
        ST(0) = *svp;
        XSRETURN(1);
      }
      XSRETURN_UNDEF;
    }
    else if (items == 2) {
      SV * const newvalue = ST(1);
      CXSA_HASH_STORE((HV *)SvRV(self), readfrom, newvalue);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = newvalue;
      XSRETURN(1);
    }
    else { /* items > 2 */
      I32 i;
      AV * const tmp = newAV();
      SV * const arr_ref = sv_2mortal(newRV_noinc((SV *)tmp));
      av_extend(tmp, items - 2);
      for (i = 1; i < items; ++i) {
        SV * const val = newSVsv(ST(i));
        if (UNLIKELY(!av_store(tmp, i - 1, val))) {
          SvREFCNT_dec(val);
          croak("Failure to store value in array");
        }
      }
      CXSA_HASH_STORE((HV *)SvRV(self), readfrom, arr_ref);
      if (GIMME_V == G_VOID)
        XSRETURN_EMPTY;
      ST(0) = arr_ref;
      XSRETURN(1);
    }

void
_newxs_compat_setter(namesv, keysv)
    SV *namesv;
    SV *keysv;
  CODE:
    /* WARNING: If this is called in your code, you're doing it WRONG! */
    (void)cxsa_install_hash_xsub(aTHX_ namesv, CXAH(array_setter), keysv);

void
_newxs_compat_accessor(namesv, keysv)
    SV *namesv;
    SV *keysv;
  CODE:
    /* WARNING: If this is called in your code, you're doing it WRONG! */
    (void)cxsa_install_hash_xsub(aTHX_ namesv, CXAH(array_accessor), keysv);
