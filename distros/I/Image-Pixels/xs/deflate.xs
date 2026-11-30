void
_deflate(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    const uint8_t *given;
    const char *said;
    imgpix_bytes made;
    imgpix_deflate_seen seen;
    SV *blocks;
    int code;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    /* A string of perl's own for what is shown of each block, made before
     * any pointer is taken. */
    blocks = sv_2mortal(newSVpvn("", 0));
    given = bytes_at(aTHX_ bytes, &len);
    imgpix_bytes_begin(&made);
    code = imgpix_deflate_watched(given, len, &made, &seen, deflate_shown, (void *)blocks);
    said = imgpix_error_message(code);
    EXTEND(SP, 6);
    mPUSHp(said, strlen(said));
    if (code != IMGPIX_OK) {
        imgpix_bytes_free(&made);
        XSRETURN(1);
    }
    /* The stream is copied into memory of perl's own, and the engine's is
     * wiped and given back. */
    mPUSHp((const char *)made.at, made.len);
    imgpix_bytes_free(&made);
    mPUSHu(seen.stored);
    mPUSHu(seen.fixed);
    mPUSHu(seen.built);
    PUSHs(blocks);
    XSRETURN(6);

UV
_crc32(bytes, so_far = NULL)
    SV *bytes
    SV *so_far
  PREINIT:
    STRLEN len;
    const uint8_t *given;
    uint32_t from;
  CODE:
    bytes = bytes_of(aTHX_ bytes);
    from  = so_far ? number_between(aTHX_ "_crc32", "the sum so far", settled(aTHX_ so_far), 0, 0xFFFFFFFFUL) : 0;
    given = bytes_at(aTHX_ bytes, &len);
    RETVAL = imgpix_crc32(from, given, len);
  OUTPUT:
    RETVAL

UV
_adler32(bytes, so_far = NULL)
    SV *bytes
    SV *so_far
  PREINIT:
    STRLEN len;
    const uint8_t *given;
    uint32_t from;
  CODE:
    bytes = bytes_of(aTHX_ bytes);
    from  = so_far ? number_between(aTHX_ "_adler32", "the sum so far", settled(aTHX_ so_far), 0, 0xFFFFFFFFUL) : 1;
    given = bytes_at(aTHX_ bytes, &len);
    RETVAL = imgpix_adler32(from, given, len);
  OUTPUT:
    RETVAL
