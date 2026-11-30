void
_clicks_enrol(clicks, width, height, radius)
    SV *clicks
    SV *width
    SV *height
    SV *radius
  PREINIT:
    const char *door = "_clicks_enrol";
    piclock_click given[PICLOCK_CLICKS_MAX + 1];
    piclock_offset offsets[PICLOCK_CLICKS_MAX];
    uint8_t encoded[PICLOCK_CLICKS_ENCODED_MAX];
    uint32_t w, h, r;
    size_t count, i;
    int code;
    AV *list, *pair;
  PPCODE:
    /* The size and the radius are whole numbers as a click is, and for the
     * same reason: they are in the encoding. */
    w = number_named(aTHX_ door, "width", settled(aTHX_ width));
    h = number_named(aTHX_ door, "height", settled(aTHX_ height));
    r = number_named(aTHX_ door, "radius", settled(aTHX_ radius));
    count = clicks_from(aTHX_ clicks, given);
    code = piclock_clicks_enrol(given, count, w, h, r, offsets, encoded);
    piclock_wipe(given, sizeof given);
    if (code != PICLOCK_OK)
        croak("%s", piclock_error_message(code));
    list = newAV();
    for (i = 0; i < count; i++) {
        pair = newAV();
        av_push(pair, newSVuv(offsets[i].x));
        av_push(pair, newSVuv(offsets[i].y));
        av_push(list, newRV_noinc((SV *)pair));
    }
    EXTEND(SP, 2);
    PUSHs(sv_2mortal(newRV_noinc((SV *)list)));
    PUSHs(sv_2mortal(newSVpvn((const char *)encoded, PICLOCK_CLICKS_ENCODED(count))));
    piclock_wipe(encoded, sizeof encoded);
    XSRETURN(2);

SV *
_clicks_locate(clicks, width, height, radius, offsets)
    SV *clicks
    SV *width
    SV *height
    SV *radius
    SV *offsets
  PREINIT:
    const char *door = "_clicks_locate", *wrong = NULL;
    piclock_click given[PICLOCK_CLICKS_MAX + 1];
    piclock_offset stored[PICLOCK_CLICKS_MAX];
    uint8_t encoded[PICLOCK_CLICKS_ENCODED_MAX];
    uint32_t w, h, r;
    size_t count;
    int code;
  CODE:
    w = number_named(aTHX_ door, "width", settled(aTHX_ width));
    h = number_named(aTHX_ door, "height", settled(aTHX_ height));
    r = number_named(aTHX_ door, "radius", settled(aTHX_ radius));
    memset(stored, 0, sizeof stored);
    /* The offsets are read before the clicks, so that nothing which can
     * die is read with clicks in hand. How many are wanted is not known
     * yet: every pair there is, up to sixteen, is read, and the count is
     * held to the clicks afterwards. */
    {
        SV *held[2 * PICLOCK_CLICKS_MAX];
        int64_t x, y;
        IV pairs = pairs_held(aTHX_ offsets, held, PICLOCK_CLICKS_MAX), i;

        if (pairs < 0)
            croak("offsets are an array of [x, y] pairs, one for each click");
        count = clicks_from(aTHX_ clicks, given);
        if (count >= PICLOCK_CLICKS_MIN && count <= PICLOCK_CLICKS_MAX) {
            if ((size_t)pairs < count)
                wrong = "offsets are an array of [x, y] pairs, one for each click";
            for (i = 0; !wrong && i < (IV)count; i++) {
                /* One too big for 32 bits becomes the largest 32 bit number,
                 * which is past every cell: it is never cut down to one
                 * that would fit. */
                if (!whole_number(aTHX_ held[2 * i], &x) || !whole_number(aTHX_ held[2 * i + 1], &y)
                    || x < 0 || y < 0)
                    wrong = "an offset is two whole numbers, zero or more";
                else {
                    stored[i].x = x > INT64_C(0xFFFFFFFF) ? 0xFFFFFFFFUL : (uint32_t)x;
                    stored[i].y = y > INT64_C(0xFFFFFFFF) ? 0xFFFFFFFFUL : (uint32_t)y;
                }
            }
        }
    }
    if (wrong) {
        piclock_wipe(given, sizeof given);
        croak("%s", wrong);
    }
    code = piclock_clicks_locate(given, count, w, h, r, stored, encoded);
    piclock_wipe(given, sizeof given);
    if (code != PICLOCK_OK)
        croak("%s", piclock_error_message(code));
    RETVAL = newSVpvn((const char *)encoded, PICLOCK_CLICKS_ENCODED(count));
    piclock_wipe(encoded, sizeof encoded);
  OUTPUT:
    RETVAL

SV *
_clicks_default_radius(width, height)
    SV *width
    SV *height
  PREINIT:
    uint32_t w, h;
  CODE:
    w = number_named(aTHX_ "_clicks_default_radius", "width", settled(aTHX_ width));
    h = number_named(aTHX_ "_clicks_default_radius", "height", settled(aTHX_ height));
    RETVAL = newSVuv(piclock_clicks_default_radius(w, h));
  OUTPUT:
    RETVAL

SV *
_radius_fits(radius)
    SV *radius
  CODE:
    RETVAL = piclock_radius_fits(number_named(aTHX_ "_radius_fits", "radius", settled(aTHX_ radius)))
        ? &PL_sv_yes : &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL
