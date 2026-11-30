SV *
random_bytes(len)
    SV *len
  PREINIT:
    uint32_t want;
    int code;
    char *p;
  CODE:
    want = number_between(aTHX_ "random_bytes", "a length", settled(aTHX_ len), 0, 16 * 1024 * 1024);
    RETVAL = newSV(want ? want : 1);
    SvPOK_only(RETVAL);
    p = SvPVX(RETVAL);
    /* A pattern first: a fill that never happened must not pass for one. */
    memset(p, 0xA5, want);
    code = symprim_random(p, want);
    if (code != SYMPRIM_OK) {
        SvREFCNT_dec(RETVAL);
        croak("%s", symprim_error_message(code));
    }
    p[want] = '\0';
    SvCUR_set(RETVAL, want);
  OUTPUT:
    RETVAL

const char *
_random_source()
  CODE:
    RETVAL = symprim_random_source();
  OUTPUT:
    RETVAL

void
_random_fails(on)
    bool on
  CODE:
    symprim_set_random(on ? failing_random : NULL);

SV *
equal(a, b)
    SV *a
    SV *b
  PREINIT:
    STRLEN alen, blen;
    const uint8_t *ap, *bp;
  CODE:
    a = bytes_of(aTHX_ a);
    b = bytes_of(aTHX_ b);
    ap = bytes_at(aTHX_ a, &alen);
    bp = bytes_at(aTHX_ b, &blen);
    /* A length is not a secret, so two lengths are answered at once. Two of
     * one length are read whole, wherever they differ. */
    RETVAL = alen == blen && symprim_equal(ap, bp, alen) ? &PL_sv_yes : &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

void
_wipe(buffer)
    SV *buffer
  PREINIT:
    STRLEN len;
    char *p;
  CODE:
    /* The one door that writes to what it is given. The string is wiped
     * where it lies, in whatever form it is held: nothing is converted
     * first, since a conversion that failed would leave it as it was, and
     * one that worked would leave the longer form behind the shorter. All
     * that the scalar holds is wiped and not only the part in use: a string
     * that was cut short still has the rest after its end, and one that was
     * cut at the front has it before its start. What is not a string is
     * refused. */
    SvGETMAGIC(buffer);
    /* The private flag: before perl 5.18 it is the only one that a scalar
     * whose value was just fetched shows. */
    if (!SvPOKp(buffer))
        croak("_wipe takes a string");
    p = SvPV_force_nomg(buffer, len);
    if (SvOOK(buffer)) {
        SvOOK_off(buffer);
        p = SvPVX(buffer);
    }
    symprim_wipe(p, SvLEN(buffer) > len ? SvLEN(buffer) : len);
    SvSETMAGIC(buffer);

SV *
_lock_memory(len)
    SV *len
  PREINIT:
    uint32_t want;
    void *p;
    int code;
  CODE:
    want = number_between(aTHX_ "_lock_memory", "a length", settled(aTHX_ len), 0, 16 * 1024 * 1024);
    p = symprim_malloc(want ? want : 1);
    if (!p)
        croak("%s", symprim_error_message(SYMPRIM_E_MEMORY));
    code = symprim_lock_memory(p, want);
    /* Let go whether or not it was had: letting go what was never held does
     * nothing. */
    symprim_unlock_memory(p, want);
    symprim_free(p);
    RETVAL = code == SYMPRIM_OK ? &PL_sv_yes : &PL_sv_no; /* # uncoverable condition right class:ignore_covered_err */
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

void
_errors()
  PREINIT:
    size_t i, count = sizeof error_names / sizeof error_names[0];
    const char *said;
  PPCODE:
    EXTEND(SP, (SSize_t)(2 * count));
    for (i = 0; i < count; i++) {
        said = symprim_error_message(error_names[i].code);
        mPUSHp(error_names[i].name, strlen(error_names[i].name));
        mPUSHp(said, strlen(said));
    }
    XSRETURN((int)(2 * count));

IV
_error_count()
  CODE:
    RETVAL = SYMPRIM_E_COUNT;
  OUTPUT:
    RETVAL
