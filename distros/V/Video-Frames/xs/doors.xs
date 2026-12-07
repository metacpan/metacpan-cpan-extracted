void
_transform(what, qp, ...)
    SV *what
    IV qp
  PREINIT:
    int16_t in[16], out[16];
    const char *name;
    int i, count = -1, n = 16;
  PPCODE:
    name = SvPV_nolen(what);
    memset(in, 0, sizeof in);
    memset(out, 0, sizeof out);
    for (i = 0; i < 16 && i + 2 < items; i++)
        in[i] = (int16_t)SvIV(ST(i + 2));
    if (qp < 0 || qp > 51)
        croak("_transform: a quantiser is 0 to 51");
    if (strEQ(name, "forward4")) {
        vidfrm_forward4(out, in);
    } else if (strEQ(name, "inverse4")) {
        vidfrm_inverse4(out, in);
    } else if (strEQ(name, "dc16_forward")) {
        vidfrm_dc16_forward(in);
        memcpy(out, in, sizeof out);
    } else if (strEQ(name, "dc16_inverse")) {
        vidfrm_dc16_inverse(in, (int)qp);
        memcpy(out, in, sizeof out);
    } else if (strEQ(name, "dc2_forward")) {
        vidfrm_dc2_forward(in);
        memcpy(out, in, sizeof out);
        n = 4;
    } else if (strEQ(name, "dc2_inverse")) {
        vidfrm_dc2_inverse(in, (int)qp);
        memcpy(out, in, sizeof out);
        n = 4;
    } else if (strEQ(name, "quantise")) {
        count = vidfrm_quantise(out, in, (int)qp, 0);
    } else if (strEQ(name, "quantise_dc")) {
        count = vidfrm_quantise(out, in, (int)qp, 1);
    } else if (strEQ(name, "restore")) {
        vidfrm_restore(out, in, (int)qp);
    } else if (strEQ(name, "qp_chroma")) {
        mPUSHi(vidfrm_qp_chroma((int)qp));
        XSRETURN(1);
    } else {
        croak("_transform: no such thing as %s", name);
    }
    EXTEND(SP, n + 1);
    for (i = 0; i < n; i++)
        mPUSHi(out[i]);
    if (count >= 0)
        mPUSHi(count);
    XSRETURN(n + (count >= 0 ? 1 : 0));

void
_predict(side, mode, above, left, corner, there)
    IV side
    IV mode
    SV *above
    SV *left
    UV corner
    UV there
  PREINIT:
    uint8_t out[256];
    const uint8_t *a, *l;
    STRLEN a_len, l_len;
    int made, i;
  PPCODE:
    above = bytes_of(aTHX_ above);
    left  = bytes_of(aTHX_ left);
    a = bytes_at(aTHX_ above, &a_len);
    l = bytes_at(aTHX_ left, &l_len);
    if ((side != 4 && side != 8 && side != 16) || a_len < (STRLEN)(side == 4 ? 8 : side) || l_len < (STRLEN)side)
        croak("_predict: a block of 4, 8 or 16 with its neighbours");
    made = side == 4 ? vidfrm_predict4(out, (int)mode, a, l, (uint8_t)corner, (unsigned)there)
         : side == 8 ? vidfrm_predict8(out, (int)mode, a, l, (uint8_t)corner, (unsigned)there)
         : vidfrm_predict16(out, (int)mode, a, l, (uint8_t)corner, (unsigned)there);
    if (!made)
        XSRETURN_EMPTY;
    EXTEND(SP, side * side);
    for (i = 0; i < side * side; i++)
        mPUSHu(out[i]);
    XSRETURN(side * side);

void
_dpredict(side, mode, picture, stride, at, there)
    IV side
    UV mode
    SV *picture
    UV stride
    UV at
    UV there
  PREINIT:
    SV *copy;
    uint8_t *bytes;
    STRLEN len;
    int made, x, y;
  PPCODE:
    /* A picture of the test's own with the block's neighbours in it, and
     * the block predicted where it stands by the decoder. */
    copy  = sv_2mortal(newSVsv(bytes_of(aTHX_ picture)));
    bytes = (uint8_t *)SvPV_force(copy, len);
    if ((side != 4 && side != 8 && side != 16) || at < stride + 1 || at + (UV)(side - 1) * stride + side + 4 > len)
        croak("_dpredict: the block does not lie inside the picture");
    made = side == 4 ? vidfrm_dpredict4(bytes + at, stride, (unsigned)mode, (unsigned)there)
         : side == 8 ? vidfrm_dpredict8(bytes + at, stride, (unsigned)mode, (unsigned)there)
         : vidfrm_dpredict16(bytes + at, stride, (unsigned)mode, (unsigned)there);
    if (!made)
        XSRETURN_EMPTY;
    EXTEND(SP, side * side);
    for (y = 0; y < side; y++)
        for (x = 0; x < side; x++)
            mPUSHu(bytes[at + (UV)y * stride + x]);
    XSRETURN(side * side);

void
_chosen(rgba, ...)
    SV *rgba
  PREINIT:
    SV *slot[HOW_DOORS];
    vidfrm_how how;
    vidfrm_planes shown, source, rebuilt;
    vidfrm_macroblock made;
    uint8_t *modes;
    const uint8_t *at;
    uint32_t across, down, wide, high;
    int code, qp, i;
  PPCODE:
    rgba = bytes_of(aTHX_ rgba);
    named_arguments(aTHX_ "_chosen", &ST(1), items - 1, how_names, HOW_DOORS, slot);
    how_given(aTHX_ "_chosen", slot, 1, &how);
    at   = frame_at(aTHX_ "_chosen", rgba, &how);
    qp   = vidfrm_qp_of_quality(how.quality);
    wide = VIDFRM_SIDE_CODED(how.width) / 16;
    high = VIDFRM_SIDE_CODED(how.height) / 16;
    memset(&shown, 0, sizeof shown);
    memset(&source, 0, sizeof source);
    memset(&rebuilt, 0, sizeof rebuilt);
    code = vidfrm_planes_make(&shown, how.width, how.height);
    if (code == VIDFRM_OK)
        code = vidfrm_planes_make(&source, wide * 16, high * 16);
    if (code == VIDFRM_OK)
        code = vidfrm_planes_make(&rebuilt, wide * 16, high * 16);
    Newxz(modes, (size_t)wide * high * 16, uint8_t);
    SAVEFREEPV(modes);
    if (code != VIDFRM_OK) {
        vidfrm_planes_free(&shown);
        vidfrm_planes_free(&source);
        vidfrm_planes_free(&rebuilt);
        croak("_chosen: %s", vidfrm_error_message(code));
    }
    vidfrm_planes_from_rgba(&shown, at);
    vidfrm_planes_filled(&source, &shown);
    /* Each macroblock as it was chosen: its kind, its way where it is 16
     * by 16, its colour way, its pattern, the two costs, its sixteen ways
     * where it is 4 by 4, and how many of its levels are not nought. */
    for (down = 0; down < high; down++)
        for (across = 0; across < wide; across++) {
            AV *one = newAV();
            int levels = 0, b, plane;

            vidfrm_choose(&made, &source, &rebuilt, modes, across, down, qp);
            av_push(one, newSViv(made.kind));
            av_push(one, newSViv(made.mode16));
            av_push(one, newSViv(made.mode_chroma));
            av_push(one, newSVuv(made.pattern));
            av_push(one, newSVuv(made.cost16));
            av_push(one, newSVuv(made.cost4));
            for (i = 0; i < 16; i++)
                av_push(one, newSVuv(made.mode4[i]));
            for (i = 0; i < 16; i++) {
                levels += made.dc[i] != 0;
                for (b = 0; b < 16; b++)
                    levels += made.luma[b][i] != 0;
                for (plane = 0; plane < 2; plane++) {
                    levels += made.chroma_dc[plane][i] != 0;
                    for (b = 0; b < 4; b++)
                        levels += made.chroma[plane][b][i] != 0;
                }
            }
            av_push(one, newSViv(levels));
            mXPUSHs(newRV_noinc((SV *)one));
        }
    /* And the frame as it was rebuilt, before any filter. */
    mXPUSHp((const char *)rebuilt.y, (STRLEN)rebuilt.width * rebuilt.height * 3 / 2);
    vidfrm_planes_free(&shown);
    vidfrm_planes_free(&source);
    vidfrm_planes_free(&rebuilt);
    XSRETURN((int)(wide * high) + 1);

void
_block(most, nc, ...)
    IV most
    IV nc
  PREINIT:
    int16_t levels[16];
    int32_t back[16];
    uint8_t room[128];
    vidfrm_bytes out;
    vidfrm_bits bits;
    vidfrm_dbits reader;
    uint64_t wrote;
    int i, said, read;
  PPCODE:
    if ((most != 16 && most != 15 && most != 4) || items - 2 != most)
        croak("_block: sixteen, fifteen or four levels");
    for (i = 0; i < most; i++)
        levels[i] = (int16_t)SvIV(ST(i + 2));
    vidfrm_bytes_begin(&out, room, sizeof room);
    vidfrm_bits_begin(&bits, &out);
    /* Guarded, as the bits of a slice are: the reader takes the guarding
     * bytes out again. */
    bits.guard = 1;
    said = vidfrm_cavlc_block(&bits, levels, (int)most, (int)nc);
    if (said < 0) {
        mPUSHi(said);
        XSRETURN(1);
    }
    wrote = bits.bits;
    /* A closing bit, as a slice has, so that the reader knows where the
     * data ends. */
    vidfrm_bits_put(&bits, 1, 1);
    vidfrm_bits_whole(&bits);
    /* What the encoder wrote, how many bits it took, and what the decoder,
     * which shares nothing with it, reads back from them. */
    vidfrm_dbits_begin(&reader, room, out.len);
    read = vidfrm_dblock(&reader, back, (int)most, (int)nc);
    EXTEND(SP, 5 + 16);
    mPUSHi(said);
    mPUSHp((const char *)room, out.len);
    mPUSHu((UV)wrote);
    mPUSHi(read);
    mPUSHu((UV)reader.used);
    for (i = 0; i < most; i++)
        mPUSHi(read < 0 ? 0 : back[i]);
    XSRETURN(5 + (int)most);

void
_rows(begin = 0)
    IV begin
  PREINIT:
    static uint32_t counted[VIDFRM_ROWS];
    unsigned row;
  PPCODE:
    if (begin) {
        memset(counted, 0, sizeof counted);
        vidfrm_cavlc_counted(counted);
        XSRETURN_EMPTY;
    }
    vidfrm_cavlc_counted(NULL);
    /* For every row the tables have: its number and how often it was
     * written. */
    for (row = 0; row < VIDFRM_ROWS; row++)
        if (vidfrm_cavlc_row_is(row)) {
            mXPUSHu(row);
            mXPUSHu(counted[row]);
        }
    PUTBACK;
    return;

void
_row(row)
    UV row
  PREINIT:
    unsigned length, bits;
  PPCODE:
    vidfrm_cavlc_row((unsigned)row, &length, &bits);
    EXTEND(SP, 2);
    mPUSHu(length);
    mPUSHu(bits);
    XSRETURN(2);

void
_code(kind, table, value)
    IV kind
    IV table
    IV value
  PREINIT:
    unsigned length, bits;
  PPCODE:
    vidfrm_dcode((int)kind, (int)table, (int)value, &length, &bits);
    EXTEND(SP, 2);
    mPUSHu(length);
    mPUSHu(bits);
    XSRETURN(2);

void
_filtered(which, planes, width, height, qp)
    IV which
    SV *planes
    UV width
    UV height
    UV qp
  PREINIT:
    SV *copy;
    uint8_t *bytes, *qps;
    vidfrm_dfilter *of;
    vidfrm_planes p;
    STRLEN len;
    size_t macroblocks, i;
  PPCODE:
    copy  = sv_2mortal(newSVsv(bytes_of(aTHX_ planes)));
    bytes = (uint8_t *)SvPV_force(copy, len);
    if ((width & 15) || (height & 15) || !width || !height || (UV)len != width * height * 3 / 2 || qp > 51)
        croak("_filtered: planes of whole macroblocks, and a quantiser");
    p.width  = (uint32_t)width;
    p.height = (uint32_t)height;
    p.y  = bytes;
    p.cb = bytes + width * height;
    p.cr = p.cb + width * height / 4;
    macroblocks = (size_t)(width / 16) * (height / 16);
    if (which == 0) {
        /* The encoder's filter. */
        Newx(qps, macroblocks, uint8_t);
        SAVEFREEPV(qps);
        memset(qps, (int)qp, macroblocks);
        vidfrm_filter_frame(&p, qps);
    } else {
        /* The decoder's, which shares nothing with it. */
        Newxz(of, macroblocks, vidfrm_dfilter);
        SAVEFREEPV(of);
        for (i = 0; i < macroblocks; i++) {
            of[i].slice = 1;
            of[i].qp    = (uint8_t)qp;
        }
        vidfrm_dfilter_frame(&p, of, 0);
    }
    PUSHs(copy);
    XSRETURN(1);

void
_kind_known(...)
  PREINIT:
    static const named known[] = {
        { "terminal", 0 }, { "forced", 1 }, { "term", 1 }, { "term_program", 1 }, { "lc_terminal", 1 },
        { "iterm_session_id", 1 }, { "kitty_window_id", 1 }, { "colorterm", 1 }, { "tmux", 1 }, { "no_color", 1 },
        { "sixel", 0 }
    };
    SV *slot[11];
    vidfrm_said said;
    const char *name;
    int64_t value;
    int kind;
  PPCODE:
    named_arguments(aTHX_ "_kind_known", &ST(0), items, known, 11, slot);
    memset(&said, 0, sizeof said);
    said.is_terminal      = slot[0] ? SvTRUE(slot[0]) : 0;
    said.forced           = slot[1] ? SvPVX_const(slot[1]) : NULL;
    said.term             = slot[2] ? SvPVX_const(slot[2]) : NULL;
    said.term_program     = slot[3] ? SvPVX_const(slot[3]) : NULL;
    said.lc_terminal      = slot[4] ? SvPVX_const(slot[4]) : NULL;
    said.iterm_session_id = slot[5] ? SvPVX_const(slot[5]) : NULL;
    said.kitty_window_id  = slot[6] ? SvPVX_const(slot[6]) : NULL;
    said.colorterm        = slot[7] ? SvPVX_const(slot[7]) : NULL;
    said.tmux             = slot[8] ? SvPVX_const(slot[8]) : NULL;
    said.no_color         = slot[9] ? SvPVX_const(slot[9]) : NULL;
    said.sixel            = slot[10] && whole_number(aTHX_ slot[10], &value) ? (int)value : -1;
    kind = vidfrm_kind_known(&said);
    name = kind == VIDFRM_KIND_ASK ? "ask" : vidfrm_kind_name(kind);
    mPUSHp(name, strlen(name));
    XSRETURN(1);

void
_show(kind, rgba, width, height, columns, rows, cell_width = 0, cell_height = 0)
    SV *kind
    SV *rgba
    UV width
    UV height
    UV columns
    UV rows
    UV cell_width
    UV cell_height
  PREINIT:
    vidfrm_window window;
    vidfrm_bytes out;
    uint8_t *room;
    const uint8_t *at;
    STRLEN len;
    size_t size;
    uint32_t wide, high, sent;
    int which, code;
  PPCODE:
    kind  = bytes_of(aTHX_ kind);
    rgba  = bytes_of(aTHX_ rgba);
    which = vidfrm_kind_named(SvPVX_const(kind));
    at    = bytes_at(aTHX_ rgba, &len);
    if (which < 1 || (UV)len != width * height * 4)
        croak("_show: a kind, and a frame of its size");
    window.columns     = (uint32_t)columns;
    window.rows        = (uint32_t)rows;
    window.cell_width  = (uint32_t)cell_width;
    window.cell_height = (uint32_t)cell_height;
    size = vidfrm_show_room(which, &window);
    Newx(room, size ? size : 1, uint8_t);
    SAVEFREEPV(room);
    vidfrm_bytes_begin(&out, room, size);
    code = vidfrm_show_bytes(&out, which, at, (uint32_t)width, (uint32_t)height, &window);
    vidfrm_show_size(which, &window, &wide, &high);
    vidfrm_show_sent(which, &window, &sent, NULL);
    EXTEND(SP, 5);
    mPUSHi(code);
    mPUSHp((const char *)room, code == VIDFRM_OK ? out.len : 0);
    mPUSHu(wide);
    mPUSHu(high);
    mPUSHu(sent);
    XSRETURN(5);

void
_scaled(rgba, width, height, to_width, to_height)
    SV *rgba
    UV width
    UV height
    UV to_width
    UV to_height
  PREINIT:
    SV *made;
    const uint8_t *at;
    STRLEN len;
  PPCODE:
    rgba = bytes_of(aTHX_ rgba);
    at   = bytes_at(aTHX_ rgba, &len);
    if ((UV)len != width * height * 4 || !to_width || !to_height || to_width > 4096 || to_height > 4096)
        croak("_scaled: a frame of its size, and a size to bring it to");
    made = sv_2mortal(newSV(to_width * to_height * 3 + 1));
    SvPOK_only(made);
    (void)vidfrm_show_scaled((uint8_t *)SvPVX(made), (uint32_t)to_width, (uint32_t)to_height, at, (uint32_t)width, (uint32_t)height);
    SvCUR_set(made, to_width * to_height * 3);
    *SvEND(made) = 0;
    PUSHs(made);
    XSRETURN(1);

UV
_nearest256(red, green, blue)
    UV red
    UV green
    UV blue
  CODE:
    RETVAL = vidfrm_nearest256((unsigned)red, (unsigned)green, (unsigned)blue);
  OUTPUT:
    RETVAL

void
_keys(bytes)
    SV *bytes
  PREINIT:
    uint8_t held[VIDFRM_KEYS_HELD];
    const uint8_t *at;
    STRLEN len;
    size_t count;
    int key;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    at    = bytes_at(aTHX_ bytes, &len);
    count = len > sizeof held ? sizeof held : len;
    memcpy(held, at, count);
    /* Every key in turn, and then what is left held. */
    while ((key = vidfrm_keys_next(held, &count)) != 0)
        mXPUSHi(key);
    mXPUSHp((const char *)held, count);
    PUTBACK;
    return;

void
_png_stored(rgb, width, height)
    SV *rgb
    UV width
    UV height
  PREINIT:
    SV *made;
    const uint8_t *at;
    STRLEN len;
    size_t size;
  PPCODE:
    rgb = bytes_of(aTHX_ rgb);
    at  = bytes_at(aTHX_ rgb, &len);
    if ((UV)len != width * height * 3 || !len)
        croak("_png_stored: pixels of three bytes");
    size = vidfrm_png_stored_size((uint32_t)width, (uint32_t)height);
    made = sv_2mortal(newSV(size + 1));
    SvPOK_only(made);
    SvCUR_set(made, vidfrm_png_stored((uint8_t *)SvPVX(made), at, (uint32_t)width, (uint32_t)height));
    *SvEND(made) = 0;
    EXTEND(SP, 2);
    PUSHs(made);
    mPUSHu((UV)size);
    XSRETURN(2);

void
_clock_due(frame, rate_upper, rate_lower)
    SV *frame
    SV *rate_upper
    SV *rate_lower
  PREINIT:
    int64_t number;
    uint32_t upper, lower;
    uint64_t due;
  PPCODE:
    if (!whole_number(aTHX_ frame, &number) || number < 0)
        croak("_clock_due: a frame is a whole number from 0");
    upper = number_between(aTHX_ "_clock_due", "the rate's upper number", settled(aTHX_ rate_upper), 1, 0x7FFFFFFFUL);
    lower = number_between(aTHX_ "_clock_due", "the rate's lower number", settled(aTHX_ rate_lower), 1, 0x7FFFFFFFUL);
    /* Whole seconds, and the thousand millionths left of one: each is a
     * number every perl holds. */
    due = vidfrm_clock_due((uint64_t)number, upper, lower);
    EXTEND(SP, 2);
    mPUSHn((NV)(due / UINT64_C(1000000000)));
    mPUSHu((UV)(due % UINT64_C(1000000000)));
    XSRETURN(2);

void
_clock_hook(start = 0)
    UV start
  CODE:
    hook_time = (uint64_t)start * UINT64_C(1000000);
    hook_waited = 0;
    hook_waits = 0;
    vidfrm_set_clock(&hooked_clock);

void
_clock_move(milliseconds)
    UV milliseconds
  CODE:
    hook_time += (uint64_t)milliseconds * UINT64_C(1000000);

void
_clock_restore()
  PPCODE:
    vidfrm_set_clock(NULL);
    EXTEND(SP, 3);
    mPUSHn((NV)hook_time / 1000000.0);
    mPUSHn((NV)hook_waited / 1000000.0);
    mPUSHu((UV)hook_waits);
    XSRETURN(3);

void
_filing_hook(fail_at, number = 5)
    IV fail_at
    IV number
  CODE:
    seam_fail_at = fail_at;
    seam_number  = (int)number;
    seam_calls   = 0;
    vidfrm_set_filing(&hooked_filing);
    vidfrm_set_reading(&hooked_reading);

IV
_filing_restore()
  CODE:
    vidfrm_set_filing(NULL);
    vidfrm_set_reading(NULL);
    RETVAL = seam_calls;
  OUTPUT:
    RETVAL

