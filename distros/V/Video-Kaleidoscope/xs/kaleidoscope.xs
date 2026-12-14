void
kaleidoscope(...)
  ALIAS:
    _kaleidoscope = 1
  PREINIT:
    static const named known[] = {
        { "colours", 0 }, { "seed", 0 }, { "size", 0 }, { "rate", 0 }, { "seconds", 0 }, { "quality", 0 },
        { "seeds", 0 }, { "blend", 0 }, { "width", 0 }, { "height", 0 }, { "mirrors", 0 }, { "solid", 0 }, { "depth", 0 },
        { "threads", 0 }, { "tube", 0 }, { "length", 0 }, { "shapes", 0 }, { "solids", 0 }, { "motion", 0 }, { "eye", 0 }, { "lens", 0 },
        { "zoom", 0 }, { "ratio", 0 }, { "realms", 0 }
    };
    SV *slot[24], *seed[KALEID_LINKS_MOST], *mirrors[KALEID_LINKS_MOST], *own_said[KALEID_LINKS_MOST][SETTINGS];
    unsigned which;
    kaleid_link link[KALEID_LINKS_MOST];
    kaleid_colours colours;
    kaleid_how how;
    kaleid_choice choice;
    kaleid *made = NULL;
    uint32_t count = 1, blend, shortest = 3600, i;
    STRLEN len;
    int code, choose;
  PPCODE:
    named_arguments(aTHX_ "kaleidoscope", &ST(0), items, known, 24, slot);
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
    how.side = side_said(aTHX_ slot[2]);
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
    if (slot[12])
        how.depth = number_between(aTHX_ "kaleidoscope", "depth", slot[12], 1, KALEID_DEPTH_MOST);
    if (slot[13])
        how.threads = number_between(aTHX_ "kaleidoscope", "threads", slot[13], 1, KALEID_THREADS_MOST);
    /* Zooming in: each realm is 4 times the one inside it where it is not
     * said, and one seed gives 4 realms where it is not said how many. */
    if (slot[21] && SvTRUE(slot[21])) {
        uint32_t ratio = slot[22] ? number_between(aTHX_ "kaleidoscope", "ratio", slot[22], 2, 8) : 4;

        if (ratio != 2 && ratio != 4 && ratio != 8)
            croak("kaleidoscope: ratio is 2, 4 or 8");
        how.zoom = ratio;
        if (slot[7])
            croak("kaleidoscope: a kaleidoscope that zooms in has no blend: each realm is inside the one before it");
        if (slot[23] && !slot[1])
            croak("kaleidoscope: realms is how many are made from one seed, and seeds are each a realm already");
    } else if (slot[22] || slot[23]) {
        croak("kaleidoscope: %s is of a kaleidoscope that zooms in, and this is not one", slot[22] ? "ratio" : "realms");
    }
    memset(link, 0, sizeof link);
    memset(own_said, 0, sizeof own_said);
    /* Solid, and mirrors that are named, are of every seed unless a seed
     * says otherwise for itself. Nine numbers are the door of the tests. */
    choose = ix && slot[10] && SvROK(slot[10]);
    for (i = 0; i < KALEID_LINKS_MOST; i++) {
        link[i].solid = slot[11] && SvTRUE(slot[11]);
        link[i].tube  = slot[14] && SvTRUE(slot[14]);
        mirrors[i]    = choose ? NULL : slot[10];
    }
    if (slot[1]) {
        seed[0] = seed_for(aTHX_ "kaleidoscope", slot[1]);
        if (how.zoom) {
            /* The realms of one seed: its own, and then for each after it
             * the seed's bytes, a zero byte and the realm's number. */
            STRLEN own_len;
            const char *own = (const char *)bytes_at(aTHX_ seed[0], &own_len);

            count = slot[23] ? number_between(aTHX_ "kaleidoscope", "realms", slot[23], 1, KALEID_LINKS_MOST) : 4;
            for (i = 1; i < count; i++) {
                seed[i] = sv_2mortal(newSVpvn(own, own_len));
                sv_catpvn(seed[i], "\0", 1);
                sv_catpvf(seed[i], "%lu", (unsigned long)(i + 1));
            }
        }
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
            } else if (SvROK(entry) && !SvAMAGIC(entry) && SvTYPE(SvRV(entry)) == SVt_PVHV) {
                /* A seed with what is its own: its seconds, whether it is
                 * solid and its mirrors. */
                HV *own = (HV *)SvRV(entry);
                SV **said;
                HE *each;

                hv_iterinit(own);
                while ((each = hv_iternext(own)) != NULL) {
                    const char *name = SvPV_nolen(hv_iterkeysv(each));

                    for (which = 0; which < SETTINGS && !strEQ(name, settings[which].name); which++)
                        ;
                    if (which == SETTINGS && !strEQ(name, "seed") && !strEQ(name, "seconds") && !strEQ(name, "solid") && !strEQ(name, "mirrors") && !strEQ(name, "tube"))
                        croak("kaleidoscope: a seed has seed, seconds, solid, tube, mirrors, length, shapes, solids, motion, eye and lens, and not %s", name);
                }
                for (which = 0; which < SETTINGS; which++) {
                    SV **value = hv_fetch(own, settings[which].name, (I32)strlen(settings[which].name), 0);

                    if (value && SvOK(settled(aTHX_ *value)))
                        own_said[i][which] = *value;
                }
                /* As with any argument, undef is as good as not said. */
                if ((said = hv_fetchs(own, "seconds", 0)) != NULL && SvOK(settled(aTHX_ *said)))
                    link[i].seconds = number_between(aTHX_ "kaleidoscope", "seconds", *said, 1, 3600);
                if ((said = hv_fetchs(own, "solid", 0)) != NULL && SvOK(settled(aTHX_ *said)))
                    link[i].solid = SvTRUE(*said);
                if ((said = hv_fetchs(own, "tube", 0)) != NULL && SvOK(settled(aTHX_ *said)))
                    link[i].tube = SvTRUE(*said);
                if ((said = hv_fetchs(own, "mirrors", 0)) != NULL && SvOK(settled(aTHX_ *said)))
                    mirrors[i] = *said;
                said  = hv_fetchs(own, "seed", 0);
                entry = settled(aTHX_ said ? *said : &PL_sv_undef);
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
    /* A seed is flat, solid or seen down a tube. */
    for (i = 0; i < count; i++) {
        if (link[i].solid && link[i].tube)
            croak("kaleidoscope: a seed is solid or is seen down a tube, and not both");
        if (how.zoom && (link[i].solid || link[i].tube))
            croak("kaleidoscope: every seed of a kaleidoscope that zooms in is a realm, and none is solid or seen down a tube");
    }
    /* What is said in a seed's place: by the seed for itself, or of the
     * whole for every seed of the kind it is of. A thing said that is of
     * no seed here is a mistake, and is not passed over. */
    for (which = 0; which < SETTINGS; which++) {
        SV *whole = slot[15 + which];
        int any = 0;

        for (i = 0; i < count; i++) {
            int fits = setting_fits(&link[i], which);

            if (own_said[i][which] && !fits)
                croak("kaleidoscope: %s is of %s, and the seed that says it is not one", settings[which].name, settings[which].of);
            if (own_said[i][which] || (whole && fits)) {
                setting_said(aTHX_ &link[i], which, own_said[i][which] ? own_said[i][which] : whole);
                any = 1;
            }
        }
        if (whole && !any)
            croak("kaleidoscope: %s is of %s, and no seed here is one", settings[which].name, settings[which].of);
    }
    for (i = 0; i < count; i++)
        if (mirrors[i])
            mirrors_named(aTHX_ "kaleidoscope", mirrors[i], (int)link[i].solid, &link[i].named, &link[i].copies);
    if (choose) {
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
    code = kaleid_make_chain(&made, &colours, link, count, blend, &how, choose ? &choice : NULL);
    if (code == KALEID_E_ARGUMENT)
        croak("kaleidoscope: a video of that rate and that many seconds has no frames, or more than a file can say");
    if (code != KALEID_OK)
        refused(aTHX_ "kaleidoscope", code);
    {
        /* The object holds the kaleidoscope from here, whatever follows. */
        SV *object = handle_made(aTHX_ made);

        recipe_kept(aTHX_ object, slot, seed, slot[1] ? 1 : count, &colours, kaleid_how_of(made));
        PUSHs(object);
    }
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
still(k, path, ...)
    SV *k
    SV *path
  ALIAS:
    tile = 1
  PREINIT:
    static const named known[] = { { "frame", 0 }, { "size", 0 } };
    const char *door = ix ? "tile" : "still";
    const imgpix_abi *pixels;
    imgpix_abi_how how;
    SV *slot[2], *made;
    kaleid *mine;
    const char *where;
    uint8_t *rgba;
    HV *about;
    int64_t which = 0;
    uint32_t side, wide, high, across, down, frames, j;
    int code, why = 0;
  PPCODE:
    /* One frame written as a picture, or the piece of it that repeats
     * with no seam. The kind of file is the ending of the path. */
    mine   = handle_of(aTHX_ door, k);
    frames = kaleid_frames_of(mine);
    path   = bytes_for(aTHX_ door, "a path", path);
    named_arguments(aTHX_ door, &ST(2), items - 2, known, 2, slot);
    if (slot[0] && (!whole_number(aTHX_ slot[0], &which) || which < 0 || which >= (int64_t)frames))
        croak("%s: there are %lu frames, numbered from 0", door, (unsigned long)frames);
    side  = slot[1] ? side_given(aTHX_ door, slot[1]) : 0;
    where = path_for(aTHX_ door, path);
    if (!picture_ending(where))
        croak("%s: %s does not end as a picture's file does: .png, .jpg, .jpeg, .gif, .bmp or .webp", door, where);
    frame_sized(aTHX_ door, mine, side, &wide, &high);
    across = wide;
    down   = high;
    if (ix) {
        code = kaleid_tile_of(mine, side, &across, &down);
        if (code == KALEID_E_ARGUMENT)
            croak("tile: only a kaleidoscope of one flat seed, whose mirrors are a rectangle or a 45-45-90 triangle, has a tile");
        if (code != KALEID_OK)
            refused(aTHX_ door, code);
    }
    pixels = pictures(aTHX_ door);
    made   = sv_2mortal(newSV((STRLEN)wide * high * 4 + 1));
    rgba   = (uint8_t *)SvPVX(made);
    code   = kaleid_frame(mine, (uint32_t)which, side, rgba);
    if (code != KALEID_OK)
        refused(aTHX_ door, code);
    /* A tile is the top left of the frame, each of its rows brought up
     * to follow the one before. */
    for (j = 1; j < down && across < wide; j++)
        memmove(rgba + (size_t)j * across * 4, rgba + (size_t)j * wide * 4, (size_t)across * 4);
    memset(&how, 0, sizeof how);
    how.size = (uint32_t)sizeof how;
    code = (pixels->encode_file)(where, rgba, across, down, &how, &why);
    if (code == IMGPIX_ABI_E_WRITE)
        croak("%s: %s could not be written: %s", door, where, Strerror(why));
    if (code != IMGPIX_ABI_OK)
        croak("%s: Image::Pixels refused: %s", door, (pixels->error_message)(code));
    about = newHV();
    (void)hv_stores(about, "path", newSVpvn(where, strlen(where)));
    (void)hv_stores(about, "width", newSVuv(across));
    (void)hv_stores(about, "height", newSVuv(down));
    (void)hv_stores(about, "frame", newSVuv((UV)which));
    mXPUSHs(newRV_noinc((SV *)about));
    XSRETURN(1);

void
write(k, path, ...)
    SV *k
    SV *path
  ALIAS:
    decodes = 1
  PREINIT:
    static const named known[] = { { "each", 0 }, { "meta", 0 }, { "recipe", 0 }, { "chapters", 0 } };
    const char *door = ix ? "decodes" : "write";
    SV *slot[4] = { NULL, NULL, NULL, NULL }, *said;
    const vidfrm_abi_item *listed = NULL;
    size_t count = 0;
    handle *whole;
    kaleid *mine;
    kaleid_written written;
    kaleid_decoded read;
    each_with each;
    const char *where;
    HV *made;
    int code, why = 0;
  PPCODE:
    whole = handle_whole(aTHX_ door, k);
    mine  = whole->k;
    /* The path as it is now, in a scalar of this call's own: the caller's
     * may be changed by what runs while the hash is read. */
    path  = sv_mortalcopy(bytes_for(aTHX_ door, "a path", path));
    named_arguments(aTHX_ door, &ST(2), items - 2, known, ix ? 1 : 4, slot);
    if (slot[0] && !(SvROK(slot[0]) && SvTYPE(SvRV(slot[0])) == SVt_PVCV))
        croak("%s: each is code", door);
    /* What the video says of itself is made a list of items before
     * anything is pointed at: Video::Frames reads the hash, which may run
     * Perl and move the stack this was called with. */
    said = said_of(aTHX_ whole, slot[1], slot[2], slot[3]);
    if (said) {
        listed = items_of(aTHX_ "write", said, mine, &count, 0);
        SP     = PL_stack_base + ax - 1;
    }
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
        code = kaleid_write_with(mine, where, listed, count, slot[0] ? each_called : NULL, &each, &written, &why);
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
        for (n = 0; n < kaleid_colours_of(mine)->count + 2; n++)
            mXPUSHu(w.of[n]);
    } else if (strEQ(name, "ring")) {
        /* Zooming in: the ring the pixel is in, the seed that is its
         * realm, its place in that realm and how much of it is the ink
         * line between rings. */
        uint32_t ring = 0, realm = 0, inked = 0;
        int32_t x = 0, y = 0;

        code = kaleid_ring_at(mine, (uint32_t)number, (uint32_t)size, (uint32_t)i, (uint32_t)j, &ring, &realm, &x, &y, &inked);
        if (code != KALEID_OK)
            XSRETURN_EMPTY;
        mXPUSHu(ring);
        mXPUSHu(realm);
        mXPUSHi(x);
        mXPUSHi(y);
        mXPUSHu(inked);
    } else if (strEQ(name, "tube")) {
        /* Down a tube: how the pixel's ray ended, how many walls it
         * passed and how much ink they leave on it, of 256. */
        kaleid_arrived arrived;

        code = kaleid_arrived_at(mine, (uint32_t)number, (uint32_t)size, (uint32_t)i, (uint32_t)j, &arrived);
        if (code != KALEID_OK)
            XSRETURN_EMPTY;
        mXPUSHi(arrived.ended);
        mXPUSHu(arrived.walls);
        mXPUSHu(arrived.dark);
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
    const kaleid_scene3 *space = NULL;
  PPCODE:
    /* What the seed chose, as _scene gives it, or as _scene3 does where
     * the seed is a solid one. */
    mine = handle_of(aTHX_ "_seen", k);
    if (kaleid_part_solid(mine, 0, &space, NULL))
        PUSHs(scene3_made(aTHX_ space));
    else
        PUSHs(scene_made(aTHX_ kaleid_scene_of(mine)));
    XSRETURN(1);

void
CLONE_SKIP(...)
  PPCODE:
    PERL_UNUSED_VAR(items);
    XSRETURN_YES;

