void
_planes(rgba, width, height)
    SV *rgba
    SV *width
    SV *height
  PREINIT:
    vidfrm_planes p;
    uint32_t w, h;
    const uint8_t *at;
    STRLEN len;
    int code;
  PPCODE:
    rgba = bytes_of(aTHX_ rgba);
    w = number_between(aTHX_ "_planes", "width", settled(aTHX_ width), 0, 0xFFFFFFFFUL);
    h = number_between(aTHX_ "_planes", "height", settled(aTHX_ height), 0, 0xFFFFFFFFUL);
    at = bytes_at(aTHX_ rgba, &len);
    if (!vidfrm_size_allowed(w, h))
        XSRETURN_EMPTY;
    if ((uint64_t)len != (uint64_t)w * h * 4)
        croak("_planes: %lu bytes are not a frame of %lu by %lu", (unsigned long)len, (unsigned long)w, (unsigned long)h);
    code = vidfrm_planes_make(&p, w, h);
    if (code != VIDFRM_OK)
        croak("_planes: %s", vidfrm_error_message(code));
    vidfrm_planes_from_rgba(&p, at);
    EXTEND(SP, 3);
    mPUSHp((const char *)p.y, (STRLEN)w * h);
    mPUSHp((const char *)p.cb, (STRLEN)w * h / 4);
    mPUSHp((const char *)p.cr, (STRLEN)w * h / 4);
    vidfrm_planes_free(&p);
    XSRETURN(3);

void
_rgba(y, cb, cr, width, height)
    SV *y
    SV *cb
    SV *cr
    SV *width
    SV *height
  PREINIT:
    vidfrm_planes p;
    uint32_t w, h;
    STRLEN len_y, len_cb, len_cr, len;
    SV *made;
  PPCODE:
    y  = bytes_of(aTHX_ y);
    cb = bytes_of(aTHX_ cb);
    cr = bytes_of(aTHX_ cr);
    w = number_between(aTHX_ "_rgba", "width", settled(aTHX_ width), 2, 0xFFFFUL);
    h = number_between(aTHX_ "_rgba", "height", settled(aTHX_ height), 2, 0xFFFFUL);
    p.width  = w;
    p.height = h;
    p.y  = (uint8_t *)bytes_at(aTHX_ y, &len_y);
    p.cb = (uint8_t *)bytes_at(aTHX_ cb, &len_cb);
    p.cr = (uint8_t *)bytes_at(aTHX_ cr, &len_cr);
    if ((w & 1) || (h & 1) || (uint64_t)len_y != (uint64_t)w * h || len_cb != len_y / 4 || len_cr != len_y / 4)
        croak("_rgba: the planes are not those of a frame of %lu by %lu", (unsigned long)w, (unsigned long)h);
    len  = frame_length(aTHX_ "_rgba", w, h);
    made = sv_2mortal(newSV(len + 1));
    SvPOK_only(made);
    vidfrm_rgba_from_planes((uint8_t *)SvPVX(made), &p);
    SvCUR_set(made, len);
    *SvEND(made) = 0;
    PUSHs(made);
    XSRETURN(1);

void
_filled(y, cb, cr, width, height)
    SV *y
    SV *cb
    SV *cr
    SV *width
    SV *height
  PREINIT:
    vidfrm_planes shown, coded;
    uint32_t w, h;
    STRLEN len_y, len_cb, len_cr;
    int code;
  PPCODE:
    y  = bytes_of(aTHX_ y);
    cb = bytes_of(aTHX_ cb);
    cr = bytes_of(aTHX_ cr);
    w = number_between(aTHX_ "_filled", "width", settled(aTHX_ width), 0, 0xFFFFFFFFUL);
    h = number_between(aTHX_ "_filled", "height", settled(aTHX_ height), 0, 0xFFFFFFFFUL);
    shown.width  = w;
    shown.height = h;
    shown.y  = (uint8_t *)bytes_at(aTHX_ y, &len_y);
    shown.cb = (uint8_t *)bytes_at(aTHX_ cb, &len_cb);
    shown.cr = (uint8_t *)bytes_at(aTHX_ cr, &len_cr);
    if (!vidfrm_size_allowed(w, h))
        XSRETURN_EMPTY;
    if ((uint64_t)len_y != (uint64_t)w * h || len_cb != len_y / 4 || len_cr != len_y / 4)
        croak("_filled: the planes are not those of a frame of %lu by %lu", (unsigned long)w, (unsigned long)h);
    code = vidfrm_planes_make(&coded, VIDFRM_SIDE_CODED(w), VIDFRM_SIDE_CODED(h));
    if (code != VIDFRM_OK)
        croak("_filled: %s", vidfrm_error_message(code));
    vidfrm_planes_filled(&coded, &shown);
    EXTEND(SP, 5);
    mPUSHp((const char *)coded.y, (STRLEN)coded.width * coded.height);
    mPUSHp((const char *)coded.cb, (STRLEN)coded.width * coded.height / 4);
    mPUSHp((const char *)coded.cr, (STRLEN)coded.width * coded.height / 4);
    mPUSHu(coded.width);
    mPUSHu(coded.height);
    vidfrm_planes_free(&coded);
    XSRETURN(5);

