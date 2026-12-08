void
decode(bytes, ...)
    SV *bytes
  PREINIT:
    static const named known[] = { { "most", 0 } };
    SV *slot[1];
    imgpix_pixels shown;
    imgpix_meta found;
    STRLEN len;
    const uint8_t *given;
    uint64_t most;
    int code;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    named_arguments(aTHX_ "decode", &ST(1), items - 1, known, 1, slot);
    most = most_of(aTHX_ "decode", slot[0]);
    given = bytes_at(aTHX_ bytes, &len);
    code = imgpix_pixels_decode_meta(given, len, most, &shown, &found);
    /* Bytes that are no picture drawn here are nobody's mistake. */
    if (code == IMGPIX_E_IMAGE)
        XSRETURN_UNDEF;
    if (code != IMGPIX_OK)
        croak("%s", imgpix_error_message(code));
    ST(0) = picture_of(aTHX_ &shown, &found);
    imgpix_pixels_free(&shown);
    imgpix_meta_free(&found);
    XSRETURN(1);

void
decode_file(path, ...)
    SV *path
  PREINIT:
    static const named known[] = { { "most", 0 } };
    SV *slot[1];
    imgpix_pixels shown;
    imgpix_meta found;
    const char *named_file;
    uint64_t most;
    int code, why;
  PPCODE:
    /* A path is bytes, as every other argument is: the caller encodes it,
     * and one string names one file however perl happens to hold it. */
    path = bytes_of(aTHX_ path);
    named_arguments(aTHX_ "decode_file", &ST(1), items - 1, known, 1, slot);
    most = most_of(aTHX_ "decode_file", slot[0]);
    named_file = path_at(aTHX_ path);
    if (!named_file)
        croak("cannot read a path with a zero byte in it");
    code = imgpix_pixels_file_meta(named_file, most, &shown, &found);
    if (code == IMGPIX_E_FILE) {
        why = errno;
        croak("cannot read %s: %s", named_file, Strerror(why));
    }
    if (code == IMGPIX_E_IMAGE)
        XSRETURN_UNDEF;
    if (code != IMGPIX_OK)
        croak("%s", imgpix_error_message(code));
    ST(0) = picture_of(aTHX_ &shown, &found);
    imgpix_pixels_free(&shown);
    imgpix_meta_free(&found);
    XSRETURN(1);
