void
info(bytes)
    SV *bytes
  PREINIT:
    imgpix_image_info about;
    STRLEN len;
    const uint8_t *given;
    const char *kind;
    HV *said;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    given = bytes_at(aTHX_ bytes, &len);
    if (imgpix_image_read(given, len, &about) != IMGPIX_OK)
        XSRETURN_UNDEF;
    kind = imgpix_image_format_name(about.format);
    said = newHV();
    ST(0) = sv_2mortal(newRV_noinc((SV *)said));
    (void)hv_stores(said, "format", newSVpvn(kind, strlen(kind)));
    (void)hv_stores(said, "width", newSVuv(about.width));
    (void)hv_stores(said, "height", newSVuv(about.height));
    (void)hv_stores(said, "turned", newSViv(about.orientation));
    XSRETURN(1);

SV *
_tells_files()
  CODE:
#ifdef IMGPIX_HAVE_FSTAT
    RETVAL = &PL_sv_yes;
#else
    RETVAL = &PL_sv_no;
#endif
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL
