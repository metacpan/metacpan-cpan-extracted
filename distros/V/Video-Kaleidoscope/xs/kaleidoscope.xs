void
kaleidoscope(...)
  ALIAS:
    _kaleidoscope = 1
  PREINIT:
    static const named known[] = {
        { "colours", 0 }, { "seed", 0 }, { "size", 0 }, { "rate", 0 }, { "seconds", 0 }, { "quality", 0 },
        { "seeds", 0 }, { "blend", 0 }, { "width", 0 }, { "height", 0 }, { "mirrors", 0 }
    };
    SV *slot[11], *seed[KALEID_LINKS_MOST];
    kaleid_link link[KALEID_LINKS_MOST];
    kaleid_colours colours;
    kaleid_how how;
    kaleid_choice choice;
    kaleid *made = NULL;
    uint32_t count = 1, blend, shortest = 3600, i;
    STRLEN len;
    int code;
  PPCODE:
    named_arguments(aTHX_ "kaleidoscope", &ST(0), items, known, ix ? 11 : 10, slot);
    if (!ix)
        slot[10] = NULL;
    if (!slot[0])
        croak("kaleidoscope needs colours");
    if (!slot[1] && !slot[6])
        croak("kaleidoscope needs seed");
    if (slot[1] && slot[6])
        croak("kaleidoscope: give seed or seeds, and not both");
    colours_given(aTHX_ "kaleidoscope", slot[0], &colours);
    memset(&how, 0, sizeof how);
    how.size = (uint32_t)sizeof how;
    /* A frame is square, of size, unless width or height says otherwise:
     * each of the two is the size where it is not given. */
    if (slot[2])
        how.side = side_given(aTHX_ "kaleidoscope", slot[2]);
    if (slot[8])
        how.wide = length_given(aTHX_ "kaleidoscope", "width", slot[8]);
    if (slot[9])
        how.tall = length_given(aTHX_ "kaleidoscope", "height", slot[9]);
    if (slot[3])
        rate_given(aTHX_ "kaleidoscope", slot[3], &how);
    if (slot[4])
        how.seconds = number_between(aTHX_ "kaleidoscope", "seconds", slot[4], 1, 3600);
    if (slot[5])
        how.quality = number_between(aTHX_ "kaleidoscope", "quality", slot[5], 1, 100);
    memset(link, 0, sizeof link);
    if (slot[1]) {
        seed[0] = seed_for(aTHX_ "kaleidoscope", slot[1]);
    } else {
        /* A chain: each of its seeds, or a seed and how many seconds it
         * plays as a list of the two. */
        AV *list = SvROK(slot[6]) && SvTYPE(SvRV(slot[6])) == SVt_PVAV ? (AV *)SvRV(slot[6]) : NULL;

        if (!list || av_len(list) < 0 || av_len(list) >= KALEID_LINKS_MOST)
            croak("kaleidoscope: seeds are a list of 1 to 64 seeds");
        count = (uint32_t)(av_len(list) + 1);
        for (i = 0; i < count; i++) {
            SV **held = av_fetch(list, (SSize_t)i, 0);
            SV *entry = settled(aTHX_ held ? *held : &PL_sv_undef);

            if (SvROK(entry) && !SvAMAGIC(entry) && SvTYPE(SvRV(entry)) == SVt_PVAV) {
                AV *pair = (AV *)SvRV(entry);
                SV **first = av_fetch(pair, 0, 0), **second = av_fetch(pair, 1, 0);

                if (av_len(pair) != 1 || !first || !second)
                    croak("kaleidoscope: a seed with its seconds is a list of the two");
                link[i].seconds = number_between(aTHX_ "kaleidoscope", "seconds", *second, 1, 3600);
                entry = settled(aTHX_ *first);
            }
            if (!SvOK(entry))
                croak("kaleidoscope: a seed is bytes, and undef was given");
            seed[i] = seed_for(aTHX_ "kaleidoscope", entry);
        }
    }
    /* A transition is a second where it is not said, and no longer than
     * the shortest seed plays. */
    for (i = 0; i < count; i++) {
        uint32_t plays = link[i].seconds ? link[i].seconds : how.seconds ? how.seconds : KALEID_SECONDS_DEFAULT;

        if (plays < shortest)
            shortest = plays;
    }
    blend = slot[7] ? number_between(aTHX_ "kaleidoscope", "blend", slot[7], 0, 3600) : 1;
    if (count > 1 && blend > shortest)
        croak("kaleidoscope: blend is no longer than the shortest seed plays, which is %lu seconds", (unsigned long)shortest);
    if (slot[10]) {
        /* For the tests: the mirrors named, as nine numbers. */
        AV *list = SvROK(slot[10]) && SvTYPE(SvRV(slot[10])) == SVt_PVAV ? (AV *)SvRV(slot[10]) : NULL;
        uint32_t value[9];

        if (!list || av_len(list) != 8)
            croak("_kaleidoscope: mirrors are nine numbers");
        for (i = 0; i < 9; i++)
            value[i] = (uint32_t)SvUV(*av_fetch(list, (SSize_t)i, 0));
        memset(&choice, 0, sizeof choice);
        choice.kind        = (int)value[0];
        choice.copies      = value[1];
        choice.turn        = value[2];
        choice.part_upper  = value[3];
        choice.part_lower  = value[4];
        choice.shape_upper = value[5];
        choice.shape_lower = value[6];
        choice.tall        = value[7];
        choice.corner      = value[8];
    }
    for (i = 0; i < count; i++) {
        link[i].seed = bytes_at(aTHX_ seed[i], &len);
        link[i].len  = len;
    }
    code = kaleid_make_chain(&made, &colours, link, count, blend, &how, slot[10] ? &choice : NULL);
    if (code == KALEID_E_ARGUMENT)
        croak("kaleidoscope: a video of that rate and that many seconds has no frames, or more than a file can say");
    if (code != KALEID_OK)
        refused(aTHX_ "kaleidoscope", code);
    PUSHs(handle_made(aTHX_ made));
    XSRETURN(1);

void
about(k)
    SV *k
  PPCODE:
    mPUSHs(newRV_noinc((SV *)about_made(aTHX_ handle_of(aTHX_ "about", k))));
    XSRETURN(1);

void
frame(k, number, ...)
    SV *k
    SV *number
  PREINIT:
    static const named known[] = { { "size", 0 } };
    SV *slot[1], *made;
    kaleid *mine;
    int64_t which;
    uint32_t side, wide, high, frames;
    int code;
  PPCODE:
    mine   = handle_of(aTHX_ "frame", k);
    frames = kaleid_frames_of(mine);
    named_arguments(aTHX_ "frame", &ST(2), items - 2, known, 1, slot);
    if (!whole_number(aTHX_ number, &which) || which < 0 || which >= (int64_t)frames)
        croak("frame: there are %lu frames, numbered from 0", (unsigned long)frames);
    side = slot[0] ? side_given(aTHX_ "frame", slot[0]) : 0;
    frame_sized(aTHX_ "frame", mine, side, &wide, &high);
    made = sv_2mortal(newSV((STRLEN)wide * high * 4 + 1));
    SvPOK_only(made);
    code = kaleid_frame(mine, (uint32_t)which, side, (uint8_t *)SvPVX(made));
    if (code != KALEID_OK)
        refused(aTHX_ "frame", code);
    SvCUR_set(made, (STRLEN)wide * high * 4);
    *SvEND(made) = 0;
    PUSHs(made);
    XSRETURN(1);

void
write(k, path, ...)
    SV *k
    SV *path
  ALIAS:
    decodes = 1
  PREINIT:
    static const named known[] = { { "each", 0 } };
    const char *door = ix ? "decodes" : "write";
    SV *slot[1];
    kaleid *mine;
    kaleid_written written;
    kaleid_decoded read;
    each_with each;
    const char *where;
    HV *made;
    int code, why = 0;
  PPCODE:
    mine = handle_of(aTHX_ door, k);
    path = bytes_for(aTHX_ door, "a path", path);
    named_arguments(aTHX_ door, &ST(2), items - 2, known, 1, slot);
    if (slot[0] && !(SvROK(slot[0]) && SvTYPE(SvRV(slot[0])) == SVt_PVCV))
        croak("%s: each is code", door);
    where = path_for(aTHX_ door, path);
    each.code    = slot[0];
    each.died    = NULL;
    each.stopped = 0;
    /* The callback runs Perl, which may move the stack this was called
     * with. Nothing of it is read after here, and the place to answer is
     * worked out again when the engine returns. */
    PUTBACK;
    if (ix)
        code = kaleid_decodes(mine, where, slot[0] ? each_called : NULL, &each, &read, &why);
    else
        code = kaleid_write(mine, where, slot[0] ? each_called : NULL, &each, &written, &why);
    SPAGAIN;
    if (each.died) {
        /* Given on as it was caught, whether words or an object. */
        sv_setsv(ERRSV, sv_2mortal(each.died));
        croak(NULL);
    }
    if (each.stopped)
        XSRETURN_UNDEF;
    if (code != KALEID_OK)
        croak("%" SVf, SVfARG(refusal_of(aTHX_ door, mine, code, where, why)));
    made = newHV();
    if (ix) {
        (void)hv_stores(made, "ok", newSVuv(read.ok));
        (void)hv_stores(made, "said", newSVuv(read.said));
        (void)hv_stores(made, "frames", newSVuv(read.frames));
        (void)hv_stores(made, "exact", newSVuv(read.exact));
        (void)hv_stores(made, "largest", newSVnv((NV)read.largest));
        (void)hv_stores(made, "bound", newSVnv((NV)read.bound));
        (void)hv_stores(made, "first", read.first < 0 ? newSV(0) : newSViv((IV)read.first));
    } else {
        (void)hv_stores(made, "path", newSVpvn(where, strlen(where)));
        (void)hv_stores(made, "frames", newSVuv(written.frames));
        (void)hv_stores(made, "bytes", newSVnv((NV)written.bytes));
        (void)hv_stores(made, "level", newSVuv(written.level));
    }
    mXPUSHs(newRV_noinc((SV *)made));
    XSRETURN(1);

void
play(k, ...)
    SV *k
  PREINIT:
    static const named known[] = { { "loops", 0 }, { "out", 0 }, { "in", 0 } };
    SV *slot[3];
    kaleid *mine;
    uint32_t loops = 1;
    int32_t out = 0, in = 0;
    int key = 0, said;
  PPCODE:
    mine = handle_of(aTHX_ "play", k);
    named_arguments(aTHX_ "play", &ST(1), items - 1, known, 3, slot);
    if (slot[0])
        loops = number_between(aTHX_ "play", "loops", slot[0], 1, 1000000);
    if (slot[1])
        out = (int32_t)number_between(aTHX_ "play", "out", slot[1], 0, 0x7FFFFFFFUL);
    if (slot[2])
        in = (int32_t)number_between(aTHX_ "play", "in", slot[2], 0, 0x7FFFFFFFUL);
    said = played(mine, loops, out, in, &key, NULL);
    /* With no terminal: undef, and not a byte written. */
    if (said > 0)
        XSRETURN_UNDEF;
    if (said < 0)
        croak("play: the frames could not be shown");
    mPUSHi(key);
    XSRETURN(1);

void
mirrors_hold(k, number, ...)
    SV *k
    SV *number
  PREINIT:
    static const named known[] = { { "size", 0 } };
    SV *slot[1];
    kaleid *mine;
    kaleid_held held;
    HV *made;
    int64_t which;
    uint32_t frames, side;
    int code, i;
  PPCODE:
    mine   = handle_of(aTHX_ "mirrors_hold", k);
    frames = kaleid_frames_of(mine);
    named_arguments(aTHX_ "mirrors_hold", &ST(2), items - 2, known, 1, slot);
    if (!whole_number(aTHX_ number, &which) || which < 0 || which >= (int64_t)frames)
        croak("mirrors_hold: there are %lu frames, numbered from 0", (unsigned long)frames);
    side = slot[0] ? side_given(aTHX_ "mirrors_hold", slot[0]) : 0;
    frame_sized(aTHX_ "mirrors_hold", mine, side, NULL, NULL);
    code = kaleid_mirrors_hold(mine, (uint32_t)which, side, &held);
    if (code != KALEID_OK)
        refused(aTHX_ "mirrors_hold", code);
    made = newHV();
    (void)hv_stores(made, "ok", newSVuv(held.differ == 0));
    (void)hv_stores(made, "walls", newSVuv(held.walls));
    (void)hv_stores(made, "compared", newSVnv((NV)held.compared));
    (void)hv_stores(made, "differ", newSVnv((NV)held.differ));
    if (held.differ) {
        HV *first = newHV();
        AV *pixel = newAV(), *image = newAV();

        for (i = 0; i < 4; i++) {
            av_push(pixel, newSVuv(held.first_pixel[i]));
            av_push(image, newSVuv(held.first_image[i]));
        }
        (void)hv_stores(first, "wall", newSVuv(held.first_wall));
        (void)hv_stores(first, "across", newSVuv(held.first_i));
        (void)hv_stores(first, "down", newSVuv(held.first_j));
        (void)hv_stores(first, "pixel", newRV_noinc((SV *)pixel));
        (void)hv_stores(first, "image", newRV_noinc((SV *)image));
        (void)hv_stores(made, "first", newRV_noinc((SV *)first));
    } else {
        (void)hv_stores(made, "first", newSV(0));
    }
    mPUSHs(newRV_noinc((SV *)made));
    XSRETURN(1);

void
_pixel(k, what, number, i, j, size = 0)
    SV *k
    SV *what
    UV number
    UV i
    UV j
    UV size
  PREINIT:
    const char *name = SvPV_nolen(what);
    kaleid *mine;
    const kaleid_arrangement *a = NULL;
    kaleid_weights w;
    kaleid_point p;
    uint8_t rgba[4];
    int32_t u, v;
    uint32_t n;
    int code;
  PPCODE:
    /* One pixel of a frame, for the tests: its weights, its cell point, or
     * the picture asked for at its own centre as an exact point. */
    mine = handle_of(aTHX_ "_pixel", k);
    if (strEQ(name, "weights")) {
        code = kaleid_weights_at(mine, (uint32_t)number, (uint32_t)size, (uint32_t)i, (uint32_t)j, &w);
        if (code != KALEID_OK)
            XSRETURN_EMPTY;
        /* One for each colour given, then ink's and light's. */
        for (n = 0; n < kaleid_scene_of(mine)->colours + 2; n++)
            mXPUSHu(w.of[n]);
    } else if (strEQ(name, "fold")) {
        code = kaleid_fold_of(mine, (uint32_t)size, (uint32_t)i, (uint32_t)j, &u, &v);
        if (code != KALEID_OK)
            XSRETURN_EMPTY;
        mXPUSHi(u);
        mXPUSHi(v);
    } else if (strEQ(name, "at")) {
        code = kaleid_arrangement_of(mine, (uint32_t)size, &a);
        if (code != KALEID_OK)
            XSRETURN_EMPTY;
        {
            /* A size that has mirrors made for it is a size a frame has. */
            uint32_t wide = 0, high = 0;

            (void)kaleid_size_of(mine, (uint32_t)size, &wide, &high);
            kaleid_point_of_place(&p, a, wide, high, (uint32_t)i, (uint32_t)j);
        }
        /* The centre of a pixel of a frame that was made has a fold. */
        memset(rgba, 0, sizeof rgba);
        (void)kaleid_colour_at(mine, (uint32_t)number, (uint32_t)size, &p, rgba);
        for (n = 0; n < 4; n++)
            mXPUSHu(rgba[n]);
    } else {
        croak("_pixel: no such thing as %s", name);
    }
    PUTBACK;
    return;

void
_wall_moved(k, wall, by)
    SV *k
    UV wall
    IV by
  CODE:
    kaleid_check_wall_moved(handle_of(aTHX_ "_wall_moved", k), (unsigned)wall, (int32_t)by);

void
_seen(k)
    SV *k
  PREINIT:
    kaleid *mine;
  PPCODE:
    /* What the seed chose, as _scene gives it. */
    mine = handle_of(aTHX_ "_seen", k);
    PUSHs(scene_made(aTHX_ kaleid_scene_of(mine)));
    XSRETURN(1);

void
CLONE_SKIP(...)
  PPCODE:
    PERL_UNUSED_VAR(items);
    XSRETURN_YES;

