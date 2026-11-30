MODULE = Picture::Lock  PACKAGE = Picture::Lock::Picker

SV *
pick(...)
  PREINIT:
    static const named known[] = {
        { "image", 1 }, { "enrol", 0 }, { "radius", 0 }, { "count", 0 }, { "marks", 0 }, { "zoom", 0 },
        { "image_bytes", 1 }, { "which", 0 }, { "of", 0 }, { "again", 0 }
    };
    SV *slot[10], *said;
    const char *door = "pick";
    piclock_cli_asked asked;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_image_reader reader;
    piclock_image_info info;
    piclock_text why;
    uint8_t hash[PICLOCK_IMAGE_HASH];
    STRLEN len;
    size_t count = 0, i;
    int status, code, wrong;
    AV *list, *pair;
  CODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 10, slot);
    if ((slot[0] != NULL) == (slot[6] != NULL))
        croak("%s takes one of image and image_bytes", door);
    if ((slot[7] != NULL) != (slot[8] != NULL))
        croak("%s: which and of go together", door);
    memset(&asked, 0, sizeof asked);
    asked.enrol = slot[1] && SvTRUE(slot[1]);
    asked.marks = slot[4] && SvTRUE(slot[4]);
    asked.again = slot[9] && SvTRUE(slot[9]);
    /* One picture of several is asked for by itself, and takes as few as
     * one click: new clicks on it are then whoever asks to ask for again. */
    if (slot[8]) {
        asked.of    = number_between(aTHX_ door, "of", slot[8], 1, PICLOCK_PICTURES_MAX);
        asked.which = number_between(aTHX_ door, "which", slot[7], 1, (uint32_t)asked.of);
        if (asked.of > 1 && asked.enrol)
            croak("%s: clicks that are new on one picture of several are asked for with count, and again with again", door);
        asked.least = asked.of > 1 ? 1 : 0;
        if (asked.of == 1)
            asked.which = asked.of = 0;
    }
    if (slot[2])
        asked.radius = number_named(aTHX_ door, "radius", slot[2]);
    if (slot[3])
        asked.count = number_between(aTHX_ door, "count", slot[3], asked.of ? 1 : PICLOCK_CLICKS_MIN, PICLOCK_CLICKS_MAX);
    if (slot[5]) {
        asked.zoom = number_named(aTHX_ door, "zoom", slot[5]);
        if (asked.zoom != 2 && asked.zoom != 4 && asked.zoom != 8)
            croak("%s: zoom is 2, 4 or 8", door);
    }
    /* The radius, where none was given, is the one a picture of this size
     * is given everywhere else. */
    if (slot[0]) {
        asked.image = (const char *)bytes_at(aTHX_ slot[0], &len);
        if (strlen(asked.image) != len)
            croak("%s: a path may not hold a zero byte", door);
        code = piclock_image_file(asked.image, hash, &info);
    } else {
        asked.bytes = bytes_at(aTHX_ slot[6], &len);
        asked.len   = len;
        piclock_image_begin(&reader);
        piclock_image_feed(&reader, asked.bytes, asked.len);
        code = piclock_image_end(&reader, hash, &info);
    }
    piclock_wipe(hash, sizeof hash);
    if (code == PICLOCK_E_FILE) {
        wrong = errno;
        croak("cannot read %s: %s", asked.image, Strerror(wrong));
    }
    if (code != PICLOCK_OK)
        croak("%s: %s", door, piclock_error_message(code));
    if (!slot[2])
        asked.radius = piclock_clicks_default_radius(info.width, info.height);
    /* What perl has waiting for the terminal is sent before the picture is
     * drawn over it. */
    (void)PerlIO_flush(NULL);
    piclock_text_begin(&why);
    status = piclock_picker_pick(NULL, &asked, held, PICLOCK_CLICKS_MAX + 1, &count, &why);
    if (status != PICLOCK_EXIT_DONE && status != PICLOCK_EXIT_REFUSED) {
        said = sv_2mortal(newSVpvn(why.len ? why.text : "the picker could not ask for clicks",
                                   why.len ? why.len : 35));
        piclock_text_free(&why);
        piclock_wipe(held, sizeof held);
        croak("%s: %s", door, SvPV_nolen(said));
    }
    piclock_text_free(&why);
    if (status == PICLOCK_EXIT_REFUSED) {
        piclock_wipe(held, sizeof held);
        XSRETURN_UNDEF;
    }
    list = newAV();
    for (i = 0; i < count && i < PICLOCK_CLICKS_MAX; i++) {
        pair = newAV();
        av_push(pair, newSViv((IV)held[i].x));
        av_push(pair, newSViv((IV)held[i].y));
        av_push(list, newRV_noinc((SV *)pair));
    }
    piclock_wipe(held, sizeof held);
    RETVAL = newRV_noinc((SV *)list);
  OUTPUT:
    RETVAL

int
_here()
  CODE:
    /* Whether this system has a terminal picker at all. */
    RETVAL = piclock_picker_here();
  OUTPUT:
    RETVAL

void
_view(...)
  PREINIT:
    piclock_view view;
  PPCODE:
    /* How a picture lies in the cells: the numbers of a view, or nothing
     * where there is no such view. */
    if (!view_from(aTHX_ "_view", &ST(0), items, &view))
        XSRETURN_EMPTY;
    EXTEND(SP, 12);
    mPUSHu(view.wide);
    mPUSHu(view.high);
    mPUSHu(view.left);
    mPUSHu(view.top);
    mPUSHu(view.across);
    mPUSHu(view.down);
    mPUSHu(view.x0);
    mPUSHu(view.y0);
    mPUSHu(view.num_x);
    mPUSHu(view.den_x);
    mPUSHu(view.num_y);
    mPUSHu(view.den_y);
    XSRETURN(12);

void
_press(col, row, ...)
    SV *col
    SV *row
  PREINIT:
    const char *door = "_press";
    piclock_view view;
    piclock_click click;
    uint32_t c, r;
  PPCODE:
    /* The click a press on a cell is, as a pixel of the picture as stored,
     * or nothing for a cell that shows none of the picture. */
    c = number_named(aTHX_ door, "col", settled(aTHX_ col));
    r = number_named(aTHX_ door, "row", settled(aTHX_ row));
    if (!view_from(aTHX_ door, &ST(2), items - 2, &view) || !piclock_view_click(&view, c, r, &click))
        XSRETURN_EMPTY;
    EXTEND(SP, 2);
    mPUSHi((IV)click.x);
    mPUSHi((IV)click.y);
    XSRETURN(2);

void
_cell(x, y, ...)
    SV *x
    SV *y
  PREINIT:
    const char *door = "_cell";
    piclock_view view;
    piclock_click click;
    uint32_t col, row;
  PPCODE:
    /* The cell a pixel of the picture as stored is drawn in, or nothing
     * where the view does not show it. */
    click.x = number_named(aTHX_ door, "x", settled(aTHX_ x));
    click.y = number_named(aTHX_ door, "y", settled(aTHX_ y));
    if (!view_from(aTHX_ door, &ST(2), items - 2, &view) || !piclock_view_cell(&view, &click, &col, &row))
        XSRETURN_EMPTY;
    EXTEND(SP, 2);
    mPUSHu(col);
    mPUSHu(row);
    XSRETURN(2);

void
_image(image, cell_wide, cell_high, ...)
    SV *image
    SV *cell_wide
    SV *cell_high
  PREINIT:
    const char *door = "_image";
    piclock_view view;
    piclock_pixels shown;
    STRLEN len;
    const uint8_t *given;
    SV *rgb;
    uint32_t wide, high;
    uint64_t all;
    int code, there;
  PPCODE:
    /* What a view of a picture is drawn from: a picture of its own, each
     * cell so many pixels wide and high. Its width, its height and three
     * bytes a pixel. */
    image = bytes_of(aTHX_ image);
    wide  = number_between(aTHX_ door, "the width of a cell", settled(aTHX_ cell_wide), 1, 64);
    high  = number_between(aTHX_ door, "the height of a cell", settled(aTHX_ cell_high), 1, 64);
    there = view_from(aTHX_ door, &ST(3), items - 3, &view);
    given = bytes_at(aTHX_ image, &len);
    if (!piclock_pixels_here())
        croak("%s: %s", door, piclock_pixels_missing());
    code  = piclock_pixels_decode(given, len, PICLOCK_PIXELS_MOST, &shown);
    if (code != PICLOCK_OK)
        croak("%s: %s", door, piclock_error_message(code));
    all = (uint64_t)view.across * wide * ((view.down + 1) / 2) * high * 3;
    if (!there || all > 100000000) {
        piclock_pixels_free(&shown);
        XSRETURN_EMPTY;
    }
    rgb = sv_2mortal(newSV((STRLEN)all + 1));
    SvPOK_only(rgb);
    piclock_view_image(&view, &shown, wide, high, (uint8_t *)SvPVX(rgb));
    SvCUR_set(rgb, (STRLEN)all);
    *SvEND(rgb) = '\0';
    piclock_pixels_free(&shown);
    EXTEND(SP, 3);
    mPUSHu(view.across * wide);
    mPUSHu(((view.down + 1) / 2) * high);
    PUSHs(rgb);
    XSRETURN(3);

void
_session(...)
  PREINIT:
    static const named known[] = {
        { "image_bytes", 1 }, { "turn", 0 }, { "script", 0 }, { "cols", 0 }, { "rows", 0 },
        { "colours", 0 }, { "blocks", 0 }, { "enrol", 0 }, { "radius", 0 }, { "count", 0 },
        { "marks", 0 }, { "zoom", 0 }, { "writes", 0 }, { "pictures", 0 }, { "cell_wide", 0 },
        { "cell_high", 0 }, { "which", 0 }, { "of", 0 }, { "again", 0 }, { "least", 0 }, { "note", 1 }
    };
    SV *slot[21], **held, **item, *one;
    const char *door = "_session";
    scripted_terminal t;
    piclock_picker_io io;
    piclock_cli_asked asked;
    piclock_pixels shown;
    piclock_text why;
    piclock_click clicks[PICLOCK_CLICKS_MAX + 1];
    AV *script, *size, *list, *pair;
    STRLEN len;
    const uint8_t *given;
    size_t count = 0, i, steps;
    int64_t writes = -1;
    int code, status, turn;
  PPCODE:
    /* The picker, run against a terminal that is not there. script is what
     * that terminal does, a step at a time: bytes that come with no wait
     * between them, or [cols, rows] for a change of its size, or undef for
     * the signal that ends a process. pictures is how it is sent a picture:
     * 0 for not at all, 1 as iTerm2 is, 2 as kitty is. What comes back is
     * how it ended, why in words, the clicks, and every byte that was
     * written. */
    named_arguments(aTHX_ door, &ST(0), items, known, 21, slot);
    if (!slot[0] || !slot[2] || !slot[3] || !slot[4])
        croak("%s needs image_bytes, script, cols and rows", door);
    if (!SvROK(slot[2]) || SvTYPE(SvRV(slot[2])) != SVt_PVAV)
        croak("%s: script is a list", door);
    memset(&t, 0, sizeof t);
    memset(&asked, 0, sizeof asked);
    turn         = slot[1] ? (int)number_between(aTHX_ door, "turn", slot[1], 0, 9) : 1;
    t.cols       = number_named(aTHX_ door, "cols", slot[3]);
    t.rows       = number_named(aTHX_ door, "rows", slot[4]);
    io.colours   = slot[5] ? (int)number_between(aTHX_ door, "colours", slot[5], 0, 2) : PICLOCK_PICKER_FULL;
    io.blocks    = slot[6] ? SvTRUE(slot[6]) : 1;
    io.pictures  = slot[13] ? (int)number_between(aTHX_ door, "pictures", slot[13], 0, 2) : PICLOCK_PICKER_CHARACTERS;
    t.cell_wide  = slot[14] ? number_named(aTHX_ door, "cell_wide", slot[14]) : 0;
    t.cell_high  = slot[15] ? number_named(aTHX_ door, "cell_high", slot[15]) : 0;
    asked.enrol  = slot[7] && SvTRUE(slot[7]);
    asked.radius = slot[8] ? number_named(aTHX_ door, "radius", slot[8]) : 0;
    asked.count  = slot[9] ? number_between(aTHX_ door, "count", slot[9], 0, 99) : 0;
    asked.marks  = slot[10] && SvTRUE(slot[10]);
    asked.zoom   = slot[11] ? number_named(aTHX_ door, "zoom", slot[11]) : 0;
    asked.which  = slot[16] ? number_between(aTHX_ door, "which", slot[16], 0, 99) : 0;
    asked.of     = slot[17] ? number_between(aTHX_ door, "of", slot[17], 0, 99) : 0;
    asked.again  = slot[18] && SvTRUE(slot[18]);
    asked.least  = slot[19] ? number_between(aTHX_ door, "least", slot[19], 0, 99) : 0;
    if (slot[12] && !whole_number(aTHX_ slot[12], &writes))
        croak("%s: writes is a whole number", door);
    t.writes = (IV)writes;
    /* Every step is read before the bytes of any are pointed at. */
    script = (AV *)SvRV(slot[2]);
    steps  = (size_t)(av_len(script) + 1);
    Newxz(t.steps, steps ? steps : 1, script_step);
    SAVEFREEPV(t.steps);
    Newxz(held, steps ? steps : 1, SV *);
    SAVEFREEPV(held);
    for (i = 0; i < steps; i++) {
        item = av_fetch(script, (SSize_t)i, 0);
        one  = item ? settled(aTHX_ *item) : &PL_sv_undef;
        if (!SvOK(one)) {
            t.steps[i].kind = STEP_STOP;
        } else if (SvROK(one) && SvTYPE(SvRV(one)) == SVt_PVAV) {
            size = (AV *)SvRV(one);
            item = av_fetch(size, 0, 0);
            t.steps[i].cols = number_named(aTHX_ door, "the columns of a size", item ? settled(aTHX_ *item) : NULL);
            item = av_fetch(size, 1, 0);
            t.steps[i].rows = number_named(aTHX_ door, "the rows of a size", item ? settled(aTHX_ *item) : NULL);
            t.steps[i].kind = STEP_SIZE;
        } else {
            held[i] = bytes_of(aTHX_ one);
            t.steps[i].kind = STEP_BYTES;
        }
    }
    t.count = steps;
    for (i = 0; i < steps; i++)
        if (t.steps[i].kind == STEP_BYTES) {
            t.steps[i].bytes = bytes_at(aTHX_ held[i], &len);
            t.steps[i].len   = len;
        }
    if (slot[20]) {
        asked.note = (const char *)bytes_at(aTHX_ slot[20], &len);
        if (strlen(asked.note) != len)
            croak("%s: a note may not hold a zero byte", door);
    }
    given = bytes_at(aTHX_ slot[0], &len);
    if (!piclock_pixels_here())
        croak("%s: %s", door, piclock_pixels_missing());
    code  = piclock_pixels_decode(given, len, PICLOCK_PIXELS_MOST, &shown);
    if (code != PICLOCK_OK)
        croak("%s: %s", door, piclock_error_message(code));
    io.ctx   = &t;
    io.size  = scripted_size;
    io.read  = scripted_read;
    io.write = scripted_write;
    piclock_text_begin(&why);
    status = piclock_picker_run(&io, &shown, turn, &asked, clicks, PICLOCK_CLICKS_MAX + 1, &count, &why);
    piclock_pixels_free(&shown);
    list = newAV();
    for (i = 0; i < count && i < PICLOCK_CLICKS_MAX; i++) {
        pair = newAV();
        av_push(pair, newSViv((IV)clicks[i].x));
        av_push(pair, newSViv((IV)clicks[i].y));
        av_push(list, newRV_noinc((SV *)pair));
    }
    piclock_wipe(clicks, sizeof clicks);
    EXTEND(SP, 4);
    mPUSHi(status);
    mPUSHp(why.len ? why.text : "", why.len);
    PUSHs(sv_2mortal(newRV_noinc((SV *)list)));
    PUSHs(sv_2mortal(newSVpvn(t.said ? (const char *)t.said : "", t.said_len)));
    piclock_text_free(&why);
    free(t.said);
    XSRETURN(4);

MODULE = Picture::Lock  PACKAGE = Picture::Lock
