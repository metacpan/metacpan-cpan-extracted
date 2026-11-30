void
_inflate(bytes, length)
    SV *bytes
    SV *length
  PREINIT:
    STRLEN len;
    const uint8_t *given;
    const char *said;
    uint32_t want;
    SV *out;
    int code;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    want = number_between(aTHX_ "_inflate", "the length", settled(aTHX_ length), 0, 16777216);
    /* Room of perl's own, made before any pointer is taken. */
    out = sv_2mortal(newSV((STRLEN)want + 1));
    given = bytes_at(aTHX_ bytes, &len);
    code = imgpix_inflate(given, len, (uint8_t *)SvPVX(out), want);
    said = imgpix_error_message(code);
    EXTEND(SP, 2);
    mPUSHp(said, strlen(said));
    if (code != IMGPIX_OK)
        XSRETURN(1);
    SvPVX(out)[want] = 0;
    SvCUR_set(out, want);
    SvPOK_only(out);
    PUSHs(out);
    XSRETURN(2);
