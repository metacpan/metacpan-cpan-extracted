void
metadata(bytes)
    SV *bytes
  PREINIT:
    imgpix_meta found;
    STRLEN len;
    const uint8_t *given;
    int code;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    given = bytes_at(aTHX_ bytes, &len);
    code = imgpix_meta_read(given, len, &found);
    /* Bytes that are no picture's file are nobody's mistake. */
    if (code == IMGPIX_E_IMAGE)
        XSRETURN_UNDEF;
    if (code != IMGPIX_OK)
        croak("%s", imgpix_error_message(code));
    ST(0) = sv_2mortal(meta_of(aTHX_ &found));
    imgpix_meta_free(&found);
    XSRETURN(1);

void
metadata_file(path)
    SV *path
  PREINIT:
    imgpix_meta found;
    const char *named_file;
    int code, why;
  PPCODE:
    /* A path is bytes, as it is for decode_file. */
    path = bytes_of(aTHX_ path);
    named_file = path_at(aTHX_ path);
    if (!named_file)
        croak("cannot read a path with a zero byte in it");
    code = imgpix_meta_file(named_file, &found);
    if (code == IMGPIX_E_FILE) {
        why = errno;
        croak("cannot read %s: %s", named_file, Strerror(why));
    }
    if (code == IMGPIX_E_IMAGE)
        XSRETURN_UNDEF;
    if (code != IMGPIX_OK)
        croak("%s", imgpix_error_message(code));
    ST(0) = sv_2mortal(meta_of(aTHX_ &found));
    imgpix_meta_free(&found);
    XSRETURN(1);

void
exif(bytes)
    SV *bytes
  PREINIT:
    static const char *const units[4] = { NULL, "none", "inch", "centimetre" };
    imgpix_exif read;
    STRLEN len;
    const uint8_t *given;
    HV *said;
  PPCODE:
    /* A file that has no Exif block has none to ask about, and asking
     * about it all the same is no mistake. */
    bytes = settled(aTHX_ bytes);
    if (!SvOK(bytes))
        XSRETURN_UNDEF;
    bytes = bytes_of(aTHX_ bytes);
    given = bytes_at(aTHX_ bytes, &len);
    if (imgpix_exif_read(given, len, &read) != IMGPIX_OK)
        XSRETURN_UNDEF;
    said = newHV();
    ST(0) = sv_2mortal(newRV_noinc((SV *)said));
    exif_number(aTHX_ said, "orientation", read.orientation);
    if (read.resolution_unit)
        (void)hv_stores(said, "resolution_unit", newSVpv(units[read.resolution_unit], 0));
    exif_number(aTHX_ said, "iso", read.iso);
    exif_number(aTHX_ said, "pixel_width", read.pixel_width);
    exif_number(aTHX_ said, "pixel_height", read.pixel_height);
    exif_pair(aTHX_ said, "x_resolution", read.x_resolution, 0);
    exif_pair(aTHX_ said, "y_resolution", read.y_resolution, 0);
    exif_pair(aTHX_ said, "exposure_time", read.exposure_time, 0);
    exif_pair(aTHX_ said, "f_number", read.f_number, 0);
    exif_pair(aTHX_ said, "focal_length", read.focal_length, 0);
    exif_pair(aTHX_ said, "altitude", read.altitude, (int)read.below);
    exif_place(aTHX_ said, "latitude", read.latitude, (int)read.south);
    exif_place(aTHX_ said, "longitude", read.longitude, (int)read.west);
    exif_text(aTHX_ said, "make", given, read.make);
    exif_text(aTHX_ said, "model", given, read.model);
    exif_text(aTHX_ said, "software", given, read.software);
    exif_text(aTHX_ said, "date", given, read.date);
    exif_text(aTHX_ said, "date_original", given, read.date_original);
    exif_text(aTHX_ said, "date_digitized", given, read.date_digitized);
    exif_text(aTHX_ said, "artist", given, read.artist);
    exif_text(aTHX_ said, "copyright", given, read.copyright);
    exif_text(aTHX_ said, "description", given, read.description);
    exif_text(aTHX_ said, "lens", given, read.lens);
    XSRETURN(1);

void
exif_turned(bytes, turned)
    SV *bytes
    SV *turned
  PREINIT:
    STRLEN len;
    const uint8_t *given;
    uint32_t way;
    SV *answer;
    int found;
  PPCODE:
    /* The first half: both are read before anything is pointed at. */
    bytes = settled(aTHX_ bytes);
    way   = number_between(aTHX_ "exif_turned", "turned", settled(aTHX_ turned), 1, 8);
    if (!SvOK(bytes))
        XSRETURN_UNDEF;
    bytes = bytes_of(aTHX_ bytes);
    given = bytes_at(aTHX_ bytes, &len);
    /* The caller's own block is left as it is. What is written into is a
     * copy, which is the answer. */
    answer = sv_2mortal(newSVpvn((const char *)given, len));
    if (imgpix_exif_turn((uint8_t *)SvPVX(answer), len, way, &found) != IMGPIX_OK)
        XSRETURN_UNDEF;
    /* A block that says nothing of how the picture is turned says that it
     * is as it is stored, which is what 1 says. Any other way would have to
     * be said by an entry that is not there. */
    if (!found && way != 1)
        croak("exif_turned: the Exif block has no entry that says how the picture is turned, and none is added");
    ST(0) = answer;
    XSRETURN(1);
