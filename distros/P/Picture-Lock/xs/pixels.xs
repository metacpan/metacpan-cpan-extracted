int
_pixels_here()
  CODE:
    /* Whether Image::Pixels handed over its decoders when this loaded. */
    RETVAL = piclock_pixels_here();
  OUTPUT:
    RETVAL

void
_pixels(bytes, ...)
    SV *bytes
  PREINIT:
    piclock_pixels shown;
    STRLEN len;
    const uint8_t *given;
    uint32_t most = 0;
    int code;
  PPCODE:
    /* A picture's pixels, as Image::Pixels draws it and as the picker is
     * handed it: what was answered, in this engine's words, then the width,
     * the height and four bytes a pixel. */
    if (items > 2)
        croak("Usage: Picture::Lock::_pixels(bytes, most)");
    bytes = bytes_of(aTHX_ bytes);
    if (items > 1)
        most = number_named(aTHX_ "_pixels", "the most pixels", settled(aTHX_ ST(1)));
    given = bytes_at(aTHX_ bytes, &len);
    code = piclock_pixels_decode(given, len, items > 1 ? most : PICLOCK_PIXELS_MOST, &shown);
    EXTEND(SP, 4);
    mPUSHp(piclock_error_message(code), strlen(piclock_error_message(code)));
    if (code == PICLOCK_OK) {
        mPUSHu(shown.width);
        mPUSHu(shown.height);
        PUSHs(sv_2mortal(newSVpvn((const char *)shown.rgba, (STRLEN)shown.width * shown.height * 4)));
        piclock_pixels_free(&shown);
        XSRETURN(4);
    }
    XSRETURN(1);
