void
_allocator_hook(fail_after, pattern = 0xA5)
    IV fail_after
    IV pattern
  CODE:
    hook_fail_after = fail_after;
    hook_calls = 0;
    hook_live = 0;
    hook_bytes = 0;
    hook_pattern = (int)(pattern & 0xFF);
    kaleid_set_allocator(&hooked_allocator);

void
_allocator_restore()
  CODE:
    kaleid_set_allocator(NULL);

IV
_allocator_calls()
  CODE:
    RETVAL = hook_calls;
  OUTPUT:
    RETVAL

IV
_allocator_live()
  CODE:
    RETVAL = hook_live;
  OUTPUT:
    RETVAL

UV
_allocator_bytes()
  CODE:
    RETVAL = hook_bytes;
  OUTPUT:
    RETVAL

void
_errors()
  PREINIT:
    size_t i, count = sizeof error_names / sizeof error_names[0];
    const char *said;
  PPCODE:
    EXTEND(SP, (SSize_t)(2 * count));
    for (i = 0; i < count; i++) {
        said = kaleid_error_message(error_names[i].code);
        mPUSHp(error_names[i].name, strlen(error_names[i].name));
        mPUSHp(said, strlen(said));
    }
    XSRETURN((int)(2 * count));

void
_frames()
  PPCODE:
    /* Whether the table of Video::Frames was had, its version and size,
     * and the version and size this module was built with. */
    EXTEND(SP, 5);
    mPUSHi(kaleid_frames_had());
    mPUSHu(kaleid_frames()->abi_version);
    mPUSHu(kaleid_frames()->size);
    mPUSHu(VIDFRM_ABI_VERSION);
    mPUSHu(sizeof(vidfrm_abi));
    XSRETURN(5);

void
_frames_older(older)
    IV older
  PREINIT:
    static vidfrm_abi copy;
    SV *at;
  PPCODE:
    /* For the tests: the table of Video::Frames as an install from before
     * lists of items would have handed it, seventeen members long. With 0
     * the whole table is asked for again and put back. */
    at = eval_pv(Perl_form(aTHX_ "Video::Frames::_abi_ptr(%lu, %lu)", (unsigned long)VIDFRM_ABI_VERSION, (unsigned long)sizeof(vidfrm_abi)), TRUE);
    if (older) {
        copy      = *INT2PTR(const vidfrm_abi *, SvUV(at));
        copy.size = (uint32_t)offsetof(vidfrm_abi, writer_begin_with);
        kaleid_set_frames(&copy);
    } else {
        kaleid_set_frames(INT2PTR(const vidfrm_abi *, SvUV(at)));
    }
    XSRETURN_EMPTY;

void
_answers()
  PPCODE:
    /* The seven answers of Video::Frames as this module was built with them. */
    EXTEND(SP, 7);
    mPUSHi(VIDFRM_ABI_OK);
    mPUSHi(VIDFRM_ABI_E_ARGUMENT);
    mPUSHi(VIDFRM_ABI_E_MEMORY);
    mPUSHi(VIDFRM_ABI_E_VIDEO);
    mPUSHi(VIDFRM_ABI_E_FILE);
    mPUSHi(VIDFRM_ABI_E_WRITE);
    mPUSHi(VIDFRM_ABI_E_TERMINAL);
    XSRETURN(7);

void
_stream(name, seed, count, what = 0)
    SV *name
    SV *seed
    UV count
    IV what
  PREINIT:
    kaleid_stream s;
    const uint8_t *bytes;
    const char *named;
    STRLEN len;
    uint64_t state;
    UV i;
    char hex[17];
  PPCODE:
    /* Numbers of 64 bits, each as sixteen hex digits. what 0: the stream
     * of a name and a seed. 1: SplitMix64 from the seed as a number in hex.
     * 2: xoshiro256** whose four words are SplitMix64's first four. 3: the
     * hash of the seed's bytes. */
    name  = bytes_of(aTHX_ name);
    seed  = bytes_of(aTHX_ seed);
    named = SvPVX_const(name);
    bytes = bytes_at(aTHX_ seed, &len);
    state = what == 1 || what == 2 ? (uint64_t)strtoull((const char *)bytes, NULL, 16) : 0;
    if (what == 0)
        kaleid_stream_begin(&s, named, bytes, len);
    else if (what == 2)
        kaleid_stream_seeded(&s, state);
    for (i = 0; i < count; i++) {
        uint64_t value = what == 1 ? kaleid_splitmix(&state)
                       : what == 3 ? kaleid_fnv1a(KALEID_FNV_BEGIN, bytes, len)
                       : kaleid_stream_next(&s);

        my_snprintf(hex, sizeof hex, "%08lx%08lx", (unsigned long)(value >> 32), (unsigned long)(value & 0xFFFFFFFFu));
        mXPUSHp(hex, 16);
    }
    PUTBACK;
    return;

void
_below(name, seed, n, count)
    SV *name
    SV *seed
    UV n
    UV count
  PREINIT:
    kaleid_stream s;
    const uint8_t *bytes;
    STRLEN len;
    UV i, counts[16];
    uint32_t over = 0;
  PPCODE:
    /* So many numbers below n: how many were n or over, which is none,
     * and how often each of the first sixteen answers came up. */
    name  = bytes_of(aTHX_ name);
    seed  = bytes_of(aTHX_ seed);
    bytes = bytes_at(aTHX_ seed, &len);
    kaleid_stream_begin(&s, SvPVX_const(name), bytes, len);
    memset(counts, 0, sizeof counts);
    for (i = 0; i < count; i++) {
        uint32_t value = kaleid_stream_below(&s, (uint32_t)n);

        if (value >= n)
            over++;
        if (value < 16)
            counts[value]++;
    }
    EXTEND(SP, 17);
    mPUSHu(over);
    for (i = 0; i < 16; i++)
        mPUSHu(counts[i]);
    XSRETURN(17);

void
_below_from(n, ...)
    UV n
  PREINIT:
    I32 i;
  PPCODE:
    /* The draws handed in, each as hex: which is the first that is kept
     * for a number below n, and what it gives. */
    for (i = 1; i < items; i++) {
        uint64_t drawn = (uint64_t)strtoull(SvPV_nolen(ST(i)), NULL, 16);

        if (kaleid_below_kept(drawn, (uint32_t)n)) {
            EXTEND(SP, 2);
            mPUSHi(i - 1);
            mPUSHu((UV)(n ? drawn % n : 0));
            XSRETURN(2);
        }
    }
    XSRETURN_EMPTY;

void
_between(name, seed, low, high, count)
    SV *name
    SV *seed
    IV low
    IV high
    UV count
  PREINIT:
    kaleid_stream s;
    const uint8_t *bytes;
    STRLEN len;
    UV i;
    IV least = 0, most = 0;
  PPCODE:
    name  = bytes_of(aTHX_ name);
    seed  = bytes_of(aTHX_ seed);
    bytes = bytes_at(aTHX_ seed, &len);
    kaleid_stream_begin(&s, SvPVX_const(name), bytes, len);
    for (i = 0; i < count; i++) {
        IV value = kaleid_stream_between(&s, (int32_t)low, (int32_t)high);

        if (!i || value < least)
            least = value;
        if (!i || value > most)
            most = value;
    }
    EXTEND(SP, 2);
    mPUSHi(least);
    mPUSHi(most);
    XSRETURN(2);

void
_fixed(what, a, b = 0)
    SV *what
    SV *a
    SV *b
  PREINIT:
    const char *name = SvPV_nolen(what);
  PPCODE:
    if (strEQ(name, "sin"))
        mPUSHi(kaleid_sin((uint32_t)SvUV(a)));
    else if (strEQ(name, "cos"))
        mPUSHi(kaleid_cos((uint32_t)SvUV(a)));
    else if (strEQ(name, "mul"))
        mPUSHi(kaleid_mul((int32_t)SvIV(a), (int32_t)SvIV(b)));
    else if (strEQ(name, "div"))
        mPUSHi(kaleid_div((int32_t)SvIV(a), (int32_t)SvIV(b)));
    else if (strEQ(name, "by_sine"))
        mPUSHi(kaleid_by_sine((int32_t)SvIV(a), (int32_t)SvIV(b)));
    else if (strEQ(name, "power"))
        mPUSHu(kaleid_power((uint32_t)SvUV(a)));
    else if (strEQ(name, "root"))
        mPUSHu(kaleid_root((uint64_t)strtoull(SvPV_nolen(a), NULL, 16)));
    else if (strEQ(name, "phase"))
        mPUSHu(kaleid_phase((uint32_t)SvUV(a), (uint32_t)SvUV(b)));
    else if (strEQ(name, "table"))
        mPUSHi(kaleid_sine_table((unsigned)SvUV(a)));
    else
        croak("_fixed: no such thing as %s", name);
    XSRETURN(1);

void
_ring(n)
    UV n
  PREINIT:
    const kaleid_ring *ring = kaleid_ring_of((unsigned)n);
    unsigned k, r;
    char text[40];
  PPCODE:
    /* Its rank, each power of z as a list, and each wide sine as text. */
    if (!ring)
        XSRETURN_EMPTY;
    mXPUSHu(ring->rank);
    for (k = 0; k < ring->n; k++) {
        AV *power = newAV();

        for (r = 0; r < ring->rank; r++)
            av_push(power, newSViv(ring->powers[k * ring->rank + r]));
        mXPUSHs(newRV_noinc((SV *)power));
    }
    for (k = 0; k < 2 * ring->n; k++) {
        my_snprintf(text, sizeof text, "%ld %lu", (long)ring->sine_high[k], (unsigned long)ring->sine_low[k]);
        mXPUSHp(text, strlen(text));
    }
    PUTBACK;
    return;

void
_sine_bits(bits)
    UV bits
  CODE:
    kaleid_set_sine_bits((unsigned)bits);

UV
_length_near(kind, side, upper, lower)
    IV kind
    UV side
    UV upper
    UV lower
  CODE:
    RETVAL = kaleid_length_near((int)kind, (uint32_t)side, (uint32_t)upper, (uint32_t)lower);
  OUTPUT:
    RETVAL

void
_arranged(kind, a, b, turn, corner, side = 0)
    IV kind
    UV a
    UV b
    UV turn
    UV corner
    UV side
  PREINIT:
    kaleid_arrangement made;
    unsigned i, r;
    int code;
  PPCODE:
    /* Everything of an arrangement: its answer, its N, how many whole
     * numbers a point has, its length, the most images of a fold, each
     * corner, and each wall as its steps, its inside and the point it
     * passes through. */
    code = arrangement_made(&made, (int)kind, (uint32_t)a, (uint32_t)b, (uint32_t)turn, (unsigned)corner, (uint32_t)side);
    mXPUSHi(code);
    if (code != KALEID_OK)
        XSRETURN(1);
    mXPUSHu(made.ring->n);
    mXPUSHu(made.ring->rank);
    mXPUSHu(made.length);
    mXPUSHu(made.most);
    {
        AV *corners = newAV(), *walls = newAV();

        for (i = 0; i < made.corners; i++) {
            AV *point = newAV();

            for (r = 0; r < made.ring->rank; r++)
                av_push(point, newSViv(made.corner[i].whole[r]));
            av_push(corners, newRV_noinc((SV *)point));
        }
        for (i = 0; i < made.walls; i++) {
            AV *wall = newAV();

            av_push(wall, newSVuv(made.wall[i].steps));
            av_push(wall, newSViv(made.wall[i].inside));
            for (r = 0; r < made.ring->rank; r++)
                av_push(wall, newSViv(made.wall[i].through.whole[r]));
            av_push(walls, newRV_noinc((SV *)wall));
        }
        mXPUSHs(newRV_noinc((SV *)corners));
        mXPUSHs(newRV_noinc((SV *)walls));
    }
    XSRETURN(7);

void
_point(what, kind, a, b, turn, corner, side, ...)
    SV *what
    IV kind
    UV a
    UV b
    UV turn
    UV corner
    UV side
  PREINIT:
    const char *name = SvPV_nolen(what);
    kaleid_arrangement made;
    kaleid_point p, out;
    unsigned r, rank;
    uint32_t images = 0;
    int32_t u = 0, v = 0;
    int code, said = 0;
    I32 at = 7;
  PPCODE:
    /* One thing done to one exact point of an arrangement. The point is
     * the centre of a pixel (pixel, i, j) or its whole numbers. After
     * them, for an image and a side, the wall. */
    code = arrangement_made(&made, (int)kind, (uint32_t)a, (uint32_t)b, (uint32_t)turn, (unsigned)corner, (uint32_t)side);
    if (code != KALEID_OK)
        croak("_point: no such arrangement");
    rank = made.ring->rank;
    memset(&p, 0, sizeof p);
    if (strEQ(name, "pixel") || strEQ(name, "fold_pixel")) {
        if (items < 9)
            croak("_point: a pixel is two numbers");
        kaleid_point_of_pixel(&p, &made, (uint32_t)side, (uint32_t)SvUV(ST(7)), (uint32_t)SvUV(ST(8)));
        at = 9;
    } else {
        if (items < 7 + (I32)rank)
            croak("_point: a point here is %u whole numbers", rank);
        for (r = 0; r < rank; r++)
            p.whole[r] = (int32_t)SvIV(ST(7 + r));
        at = 7 + (I32)rank;
    }
    if (strEQ(name, "pixel")) {
        out = p;
    } else if (strEQ(name, "image")) {
        kaleid_image(&out, &made, (unsigned)SvUV(ST(at)), &p);
    } else if (strEQ(name, "side")) {
        code = kaleid_side(&said, &made, (unsigned)SvUV(ST(at)), &p);
        EXTEND(SP, 2);
        mPUSHi(code);
        mPUSHi(said);
        XSRETURN(2);
    } else if (strEQ(name, "turned")) {
        kaleid_point_turned(&out, made.ring, &p, (unsigned)SvUV(ST(at)));
    } else if (strEQ(name, "conjugate")) {
        kaleid_point_conjugate(&out, made.ring, &p);
    } else if (strEQ(name, "fold") || strEQ(name, "fold_pixel")) {
        code = kaleid_fold(&p, &made, &images);
        if (code == KALEID_OK)
            kaleid_cell_point(&u, &v, &made, &p);
        out = p;
        mXPUSHi(code);
        mXPUSHu(images);
        mXPUSHi(u);
        mXPUSHi(v);
    } else {
        croak("_point: no such thing as %s", name);
    }
    for (r = 0; r < rank; r++)
        mXPUSHi(out.whole[r]);
    PUTBACK;
    return;

void
_folds_agree(kind, a, b, turn, corner, side, moved_wall = -1, moved_by = 0)
    IV kind
    UV a
    UV b
    UV turn
    UV corner
    UV side
    IV moved_wall
    IV moved_by
  PREINIT:
    kaleid_arrangement made, mirrors;
    uint32_t i, j, images, most = 0;
    unsigned wall;
    UV differ = 0, refused = 0, on_walls = 0, outside = 0, not_own = 0, compared = 0;
    IV largest = 0;
    unsigned r;
    int code;
  PPCODE:
    /* For every pixel of a frame and every wall: the fold of the pixel's
     * image in the wall is the fold of the pixel, whole number for whole
     * number. And every fold is inside or on every wall, and its own fold.
     * For the control, the wall the images are taken in can be moved. */
    code = arrangement_made(&made, (int)kind, (uint32_t)a, (uint32_t)b, (uint32_t)turn, (unsigned)corner, (uint32_t)side);
    if (code != KALEID_OK)
        croak("_folds_agree: no such arrangement");
    mirrors = made;
    if (moved_wall >= 0)
        kaleid_wall_moved(&mirrors, (unsigned)moved_wall, (int32_t)moved_by);
    for (j = 0; j < side; j++)
        for (i = 0; i < side; i++) {
            kaleid_point p, folded, again;
            int said;

            kaleid_point_of_pixel(&p, &made, (uint32_t)side, i, j);
            folded = p;
            if (kaleid_fold(&folded, &made, &images) != KALEID_OK) {
                refused++;
                continue;
            }
            if (images > most)
                most = images;
            /* Counted with no branch, since none of these is ever so. */
            again = folded;
            said  = kaleid_fold(&again, &made, &images) != KALEID_OK;
            said |= images != 0;
            said |= !kaleid_point_same(made.ring, &again, &folded);
            not_own += (UV)said;
            for (wall = 0; wall < made.walls; wall++) {
                kaleid_point image;

                int refused_side = kaleid_side(&said, &made, wall, &folded) != KALEID_OK;

                outside += (UV)(refused_side | (said < 0));
                if (kaleid_side(&said, &made, wall, &p) == KALEID_OK && said == 0)
                    on_walls++;
                kaleid_image(&image, &mirrors, wall, &p);
                if (kaleid_fold(&image, &made, NULL) != KALEID_OK) {
                    refused++;
                    continue;
                }
                compared++;
                if (!kaleid_point_same(made.ring, &image, &folded))
                    differ++;
                for (r = 0; r < made.ring->rank; r++) {
                    IV size = image.whole[r] < 0 ? -(IV)image.whole[r] : image.whole[r];

                    if (size > largest)
                        largest = size;
                }
            }
            for (r = 0; r < made.ring->rank; r++) {
                IV size = p.whole[r] < 0 ? -(IV)p.whole[r] : p.whole[r];

                if (size > largest)
                    largest = size;
            }
        }
    EXTEND(SP, 8);
    mPUSHu(compared);
    mPUSHu(differ);
    mPUSHu(refused);
    mPUSHu(outside);
    mPUSHu(not_own);
    mPUSHu(on_walls);
    mPUSHu(most);
    mPUSHi(largest);
    XSRETURN(8);

void
_folds(kind, a, b, turn, corner, side, most = 0)
    IV kind
    UV a
    UV b
    UV turn
    UV corner
    UV side
    UV most
  PREINIT:
    kaleid_arrangement made;
    uint32_t i, j, images, longest = 0;
    UV refused = 0;
    int code;
  PPCODE:
    /* The fold of every pixel of a frame and no more: how many were
     * refused, the most images any took, and the most that may be taken.
     * A most that is given takes the place of the arrangement's own. */
    code = arrangement_made(&made, (int)kind, (uint32_t)a, (uint32_t)b, (uint32_t)turn, (unsigned)corner, (uint32_t)side);
    if (code != KALEID_OK)
        croak("_folds: no such arrangement");
    if (most)
        made.most = (uint32_t)most;
    for (j = 0; j < side; j++)
        for (i = 0; i < side; i++) {
            kaleid_point p;

            kaleid_point_of_pixel(&p, &made, (uint32_t)side, i, j);
            if (kaleid_fold(&p, &made, &images) != KALEID_OK)
                refused++;
            else if (images > longest)
                longest = images;
        }
    EXTEND(SP, 3);
    mPUSHu(refused);
    mPUSHu(longest);
    mPUSHu(made.most);
    XSRETURN(3);

void
_colour(text)
    SV *text
  PREINIT:
    uint8_t rgb[3];
    const uint8_t *at;
    STRLEN len;
  PPCODE:
    text = bytes_of(aTHX_ text);
    at = bytes_at(aTHX_ text, &len);
    if (!kaleid_colour_read(rgb, (const char *)at, len))
        XSRETURN_EMPTY;
    EXTEND(SP, 3);
    mPUSHu(rgb[0]);
    mPUSHu(rgb[1]);
    mPUSHu(rgb[2]);
    XSRETURN(3);

void
_weights(what, count, ...)
    SV *what
    UV count
  PREINIT:
    const char *name = SvPV_nolen(what);
    kaleid_weights w, over;
    kaleid_colours colours;
    uint8_t rgba[4];
    UV i;
  PPCODE:
    /* between: first, second, part. mix: the weights, the weights laid
     * over, the cover. pixel: the weights, then three bytes a colour. */
    if (count < 1 || count > KALEID_COLOURS_MOST)
        croak("_weights: from 1 to 16 colours");
    memset(&w, 0, sizeof w);
    memset(&over, 0, sizeof over);
    if (strEQ(name, "between")) {
        kaleid_weights_between(&w, (uint32_t)count, (unsigned)SvUV(ST(2)), (unsigned)SvUV(ST(3)), (uint32_t)SvUV(ST(4)));
    } else if (strEQ(name, "mix")) {
        if ((UV)items != 2 + 2 * count + 1)
            croak("_weights: mix takes the weights twice and a cover");
        for (i = 0; i < count; i++) {
            w.of[i]    = (uint32_t)SvUV(ST(2 + i));
            over.of[i] = (uint32_t)SvUV(ST(2 + count + i));
        }
        kaleid_weights_mix(&w, &over, (uint32_t)SvUV(ST(2 + 2 * count)), (uint32_t)count);
    } else if (strEQ(name, "pixel")) {
        if ((UV)items != 2 + 4 * count)
            croak("_weights: pixel takes the weights and three bytes a colour");
        colours.count = (uint32_t)count;
        for (i = 0; i < count; i++) {
            w.of[i] = (uint32_t)SvUV(ST(2 + i));
            colours.rgb[i][0] = (uint8_t)SvUV(ST(2 + count + 3 * i));
            colours.rgb[i][1] = (uint8_t)SvUV(ST(2 + count + 3 * i + 1));
            colours.rgb[i][2] = (uint8_t)SvUV(ST(2 + count + 3 * i + 2));
        }
        kaleid_weights_pixel(rgba, &w, &colours);
        EXTEND(SP, 4);
        for (i = 0; i < 4; i++)
            mPUSHu(rgba[i]);
        XSRETURN(4);
    } else {
        croak("_weights: no such thing as %s", name);
    }
    EXTEND(SP, (SSize_t)count);
    for (i = 0; i < count; i++)
        mPUSHu(w.of[i]);
    XSRETURN((int)count);

void
_shape(what, kind, size, other, sides, x, y, turn, swell, u, v, edge = 0, solid = 256, hollow = 0, how_far = 256)
    SV *what
    IV kind
    IV size
    IV other
    UV sides
    IV x
    IV y
    UV turn
    IV swell
    IV u
    IV v
    IV edge
    UV solid
    IV hollow
    UV how_far
  PREINIT:
    const char *name = SvPV_nolen(what);
    kaleid_shape s;
    kaleid_placed at;
    kaleid_ready ready;
    int32_t distance;
  PPCODE:
    memset(&s, 0, sizeof s);
    s.kind  = (int)kind;
    s.size  = (int32_t)size;
    s.other = (int32_t)other;
    s.sides = (uint32_t)sides;
    s.solid = (uint32_t)solid;
    s.hollow = (int32_t)hollow;
    s.how_far = (uint32_t)how_far;
    s.second = 1;
    at.x = (int32_t)x;
    at.y = (int32_t)y;
    at.turn  = (uint32_t)turn;
    at.swell = (int32_t)swell;
    distance = kaleid_shape_distance(&s, &at, (int32_t)u, (int32_t)v);
    if (strEQ(name, "distance")) {
        mPUSHi(distance);
    } else if (strEQ(name, "cover")) {
        mPUSHu(kaleid_shape_cover(&s, distance, (int32_t)edge));
    } else if (strEQ(name, "depth")) {
        mPUSHi(kaleid_shape_depth(&s));
    } else if (strEQ(name, "beyond")) {
        kaleid_shape_ready(&ready, &s, &at, (int32_t)edge);
        mPUSHi(kaleid_ready_beyond(&ready, (int32_t)u, (int32_t)v));
    } else if (strEQ(name, "weights")) {
        kaleid_weights w;

        kaleid_shape_weights(&w, &s, distance, 2);
        EXTEND(SP, 2);
        mPUSHu(w.of[0]);
        mPUSHu(w.of[1]);
        XSRETURN(2);
    } else {
        croak("_shape: no such thing as %s", name);
    }
    XSRETURN(1);

void
_cover(distance, edge, solid = 256)
    IV distance
    IV edge
    UV solid
  PPCODE:
    mPUSHu(kaleid_cover((int32_t)distance, (int32_t)edge, (uint32_t)solid));
    XSRETURN(1);

void
_rim_part(distance, depth)
    IV distance
    IV depth
  PPCODE:
    mPUSHu(kaleid_rim_part((int32_t)distance, (int32_t)depth));
    XSRETURN(1);

void
_scene(seed, colours, extra = 0)
    SV *seed
    UV colours
    UV extra
  PREINIT:
    kaleid_scene scene;
    const uint8_t *bytes;
    STRLEN len;
  PPCODE:
    seed  = bytes_of(aTHX_ seed);
    bytes = bytes_at(aTHX_ seed, &len);
    if (kaleid_scene_make_with(&scene, bytes, len, (uint32_t)colours, (uint32_t)extra) != KALEID_OK)
        XSRETURN_UNDEF;
    PUSHs(scene_made(aTHX_ &scene));
    XSRETURN(1);

void
_path_at(seed, colours, shape, frame, frames, along = 65536, across = 65536)
    SV *seed
    UV colours
    UV shape
    UV frame
    UV frames
    IV along
    IV across
  PREINIT:
    kaleid_scene scene;
    kaleid_placed at;
    kaleid_slid now;
    const uint8_t *bytes;
    STRLEN len;
  PPCODE:
    /* Where one shape of a seed's scene is at a frame of a loop of so
     * many: its place, its turn and its swell. The frame is not brought
     * inside the loop first, so that a frame past its end can be asked. */
    seed  = bytes_of(aTHX_ seed);
    bytes = bytes_at(aTHX_ seed, &len);
    if (kaleid_scene_make(&scene, bytes, len, (uint32_t)colours) != KALEID_OK || shape >= scene.shapes)
        XSRETURN_EMPTY;
    kaleid_slide_at(&now, &scene.slide, kaleid_phase((uint32_t)frame, (uint32_t)frames), (int32_t)along, (int32_t)across);
    kaleid_path_at(&at, &scene.path[shape], &now, kaleid_phase((uint32_t)frame, (uint32_t)frames));
    EXTEND(SP, 4);
    mPUSHi(at.x);
    mPUSHi(at.y);
    mPUSHu(at.turn);
    mPUSHi(at.swell);
    XSRETURN(4);

void
_ranges()
  PREINIT:
    unsigned i;
  PPCODE:
    for (i = 0; i < kaleid_ranges_count; i++) {
        mXPUSHp(kaleid_ranges[i].name, strlen(kaleid_ranges[i].name));
        mXPUSHi(kaleid_ranges[i].least);
        mXPUSHi(kaleid_ranges[i].most);
    }
    PUTBACK;
    return;

void
_near(a, b)
    IV a
    IV b
  PPCODE:
    if (b <= 0)
        croak("_near: the second is over nought");
    mPUSHi((IV)kaleid_near((int64_t)a, (int64_t)b));
    XSRETURN(1);

void
_ray_followed(box, balls, at, way, depth, outline = 0, grain = 0)
    SV *box
    SV *balls
    SV *at
    SV *way
    UV depth
    IV outline
    IV grain
  PREINIT:
    kaleid_room room;
    kaleid_solid solid[KALEID_SOLIDS_MOST];
    kaleid_ray ray;
    kaleid_met met;
    kaleid_sight sight;
    int32_t eye[3], going[3];
    unsigned solids;
    int code;
  PPCODE:
    /* A ray followed through a box of balls: how it ended, which ball,
     * how far, how many mirrors it passed, where, and the nearest it came
     * to a ball it passed. Nothing where the ray is no ray. */
    solids = room_given(aTHX_ "_ray_followed", box, balls, &room, solid);
    numbers_of(aTHX_ "_ray_followed", at, eye, 3);
    numbers_of(aTHX_ "_ray_followed", way, going, 3);
    sight.depth   = (uint32_t)depth;
    sight.outline = (int32_t)outline;
    sight.grain   = (int32_t)grain;
    code = kaleid_room_ray(&ray, &room, eye, going);
    if (code == KALEID_OK)
        code = kaleid_ray_followed(&room, solid, solids, &ray, &sight, &met);
    if (code != KALEID_OK)
        XSRETURN_EMPTY;
    EXTEND(SP, 9);
    mPUSHi(met.ended);
    mPUSHi(met.solid);
    mPUSHi((IV)met.how_far);
    mPUSHu(met.mirrors);
    mPUSHi(met.at[0]);
    mPUSHi(met.at[1]);
    mPUSHi(met.at[2]);
    mPUSHi(met.nearest < KALEID_FAR_OFF ? (IV)met.nearest : -1);
    mPUSHu(met.nearest_mirrors);
    XSRETURN(9);

void
_ray_image(box, at, way, mirror)
    SV *box
    SV *at
    SV *way
    UV mirror
  PREINIT:
    kaleid_room room;
    kaleid_ray ray;
    int32_t size[3], eye[3], going[3];
    int64_t upper = 0, lower = 0;
    int first, k;
  PPCODE:
    /* A ray's image in one mirror of a box, or of a room given as its
     * kind and one more taken from nought, its length and its height, and
     * which mirror
     * the ray itself meets first, with where as a fraction. */
    numbers_of(aTHX_ "_ray_image", box, size, 3);
    numbers_of(aTHX_ "_ray_image", at, eye, 3);
    numbers_of(aTHX_ "_ray_image", way, going, 3);
    if ((size[0] >= 0 ? kaleid_room_box(&room, size[0], size[1], size[2]) : kaleid_room_made(&room, -size[0] - 1, size[1], size[2])) != KALEID_OK
        || room.turns || mirror >= room.mirrors || kaleid_room_ray(&ray, &room, eye, going) != KALEID_OK)
        XSRETURN_EMPTY;
    first = kaleid_first_of(&ray, room.mirror, room.mirrors, room.dims, &upper, &lower);
    kaleid_ray_image(&ray, &room.mirror[mirror], room.dims);
    EXTEND(SP, 9);
    /* As the room holds them: on a floor of 60 degrees the image is said
     * as the place and the way it is, which a door takes. */
    if (room.dims == 4) {
        int32_t place[3], way[3];

        kaleid_room_three(place, &ray.eye, &room);
        kaleid_room_three(way, &ray.way, &room);
        for (k = 0; k < 3; k++)
            mPUSHi(place[k]);
        for (k = 0; k < 3; k++)
            mPUSHi(way[k]);
    } else {
        for (k = 0; k < 3; k++)
            mPUSHi(ray.eye.at[k]);
        for (k = 0; k < 3; k++)
            mPUSHi(ray.way.at[k]);
    }
    mPUSHi(first);
    PUSHs(sv_2mortal(newSVpvf("%" IVdf, (IV)upper)));
    PUSHs(sv_2mortal(newSVpvf("%" IVdf, (IV)lower)));
    XSRETURN(9);

void
_room_frame(colours, box, balls, at, toward, lens, light, depth, wide, high)
    SV *colours
    SV *box
    SV *balls
    SV *at
    SV *toward
    IV lens
    SV *light
    UV depth
    UV wide
    UV high
  PREINIT:
    kaleid_colours given, palette;
    kaleid_room room;
    kaleid_solid solid[KALEID_SOLIDS_MOST];
    kaleid_eye eye;
    kaleid_light lamp;
    int32_t place[3], target[3], lit[7];
    unsigned solids;
    SV *made;
    int code;
  PPCODE:
    /* A frame of a box of balls from an eye that looks toward a place.
     * The light is the way to it and then how much light, how much ink,
     * how wide an outline and how dark a mirror. */
    colours_given(aTHX_ "_room_frame", colours, &given);
    (void)kaleid_palette(&palette, &given);
    solids = room_given(aTHX_ "_room_frame", box, balls, &room, solid);
    numbers_of(aTHX_ "_room_frame", at, place, 3);
    numbers_of(aTHX_ "_room_frame", toward, target, 3);
    numbers_of(aTHX_ "_room_frame", light, lit, 7);
    if (kaleid_eye_looking(&eye, place, target, (int32_t)lens) != KALEID_OK || wide < 2 || high < 2 || wide > 4096 || high > 4096)
        XSRETURN_EMPTY;
    memset(&lamp, 0, sizeof lamp);
    lamp.from[0] = lit[0];
    lamp.from[1] = lit[1];
    lamp.from[2] = lit[2];
    lamp.lit     = (uint32_t)lit[3];
    lamp.shade   = (uint32_t)lit[4];
    lamp.outline = lit[5];
    lamp.dim     = (uint32_t)lit[6];
    made = sv_2mortal(newSV((STRLEN)wide * high * 4 + 1));
    SvPOK_only(made);
    code = kaleid_space_frame((uint8_t *)SvPVX(made), &room, solid, solids, &eye, &lamp, &palette, (uint32_t)depth, (uint32_t)wide, (uint32_t)high);
    if (code != KALEID_OK)
        XSRETURN_EMPTY;
    SvCUR_set(made, (STRLEN)wide * high * 4);
    *SvEND(made) = 0;
    PUSHs(made);
    XSRETURN(1);

void
_solid(what, made, x, y, z)
    SV *what
    SV *made
    IV x
    IV y
    IV z
  PREINIT:
    const char *name = SvPV_nolen(what);
    kaleid_solid solid;
    int32_t at[3], facing[3];
  PPCODE:
    /* One solid, as a list of five or of fourteen numbers, and a place:
     * how far the place is from it, which way its surface faces there,
     * or the radius of the ball that bounds it. */
    solid_given(aTHX_ "_solid", made, &solid);
    at[0] = (int32_t)x;
    at[1] = (int32_t)y;
    at[2] = (int32_t)z;
    if (strEQ(name, "distance")) {
        mPUSHi(kaleid_solid_distance(&solid, at));
    } else if (strEQ(name, "reach")) {
        mPUSHi(solid.reach);
    } else if (strEQ(name, "faces")) {
        kaleid_solid_faces(facing, &solid, at);
        EXTEND(SP, 3);
        mPUSHi(facing[0]);
        mPUSHi(facing[1]);
        mPUSHi(facing[2]);
        XSRETURN(3);
    } else {
        croak("_solid: distance, reach or faces");
    }
    XSRETURN(1);

void
_scene3(seed, colours, room = -1, extra = 0, copies = 0)
    SV *seed
    UV colours
    IV room
    UV extra
    UV copies
  PREINIT:
    kaleid_scene3 scene;
    const uint8_t *bytes;
    STRLEN len;
  PPCODE:
    /* Everything a seed chooses in space. A room that is named takes the
     * seed's place, by its kind. */
    seed  = bytes_of(aTHX_ seed);
    bytes = bytes_at(aTHX_ seed, &len);
    if (kaleid_scene3_make(&scene, bytes, len, (uint32_t)colours, room < 0 ? -1 : (int)room, (uint32_t)copies, (uint32_t)extra) != KALEID_OK)
        XSRETURN_UNDEF;
    PUSHs(scene3_made(aTHX_ &scene));
    XSRETURN(1);

void
_scene3_at(seed, colours, room, frame, frames, copies = 0)
    SV *seed
    UV colours
    IV room
    UV frame
    UV frames
    UV copies
  PREINIT:
    kaleid_scene3 scene;
    kaleid_room made;
    kaleid_solid solid[KALEID_BODIES_HELD];
    kaleid_eye eye;
    kaleid_light light;
    const uint8_t *bytes;
    STRLEN len;
    int64_t inside = INT64_MAX, clear = INT64_MAX;
    uint32_t i;
    SV *all;
  PPCODE:
    /* A scene at a frame of a loop of so many: where the eye is, how far
     * inside the nearest mirror of its room it is, how far it is from the
     * nearest solid, and every number of the scene there as bytes, so
     * that two frames can be held to each other. The frame is not brought
     * inside the loop first. */
    seed  = bytes_of(aTHX_ seed);
    bytes = bytes_at(aTHX_ seed, &len);
    if (kaleid_scene3_make(&scene, bytes, len, (uint32_t)colours, room < 0 ? -1 : (int)room, (uint32_t)copies, 0) != KALEID_OK)
        XSRETURN_EMPTY;
    (void)kaleid_scene3_room(&made, &scene);
    (void)kaleid_scene3_at(&scene, &made, kaleid_phase((uint32_t)frame, (uint32_t)frames), solid, &eye, &light);
    if (made.closed) {
        kaleid_ray ray;
        static const int32_t way[3] = { 1, 0, 0 };

        (void)kaleid_room_ray(&ray, &made, eye.at, way);
        for (i = 0; i < made.mirrors; i++) {
            /* How far inside, as a length: a mirror's side is that times
             * how long its way across is. */
            int64_t side = kaleid_mirror_side(&made.mirror[i], &ray.eye, made.dims) * 65536 / (int64_t)kaleid_root((uint64_t)made.mirror[i].over << 32);

            if (side < inside)
                inside = side;
        }
    }
    all = sv_2mortal(newSVpvn((const char *)&eye, sizeof eye));
    sv_catpvn(all, (const char *)&light, sizeof light);
    for (i = 0; i < scene.solids; i++) {
        int32_t distance = kaleid_solid_distance(&solid[i], eye.at);

        if (distance < clear)
            clear = distance;
        sv_catpvn(all, (const char *)solid[i].at, sizeof solid[i].at);
        sv_catpvn(all, (const char *)solid[i].own, sizeof solid[i].own);
    }
    EXTEND(SP, 7);
    mPUSHi(eye.at[0]);
    mPUSHi(eye.at[1]);
    mPUSHi(eye.at[2]);
    mPUSHi((IV)inside);
    mPUSHi((IV)clear);
    mPUSHi(made.closed);
    PUSHs(all);
    XSRETURN(7);

void
_ranges3()
  PREINIT:
    unsigned i;
  PPCODE:
    for (i = 0; i < kaleid_ranges3_count; i++) {
        mXPUSHp(kaleid_ranges3[i].name, strlen(kaleid_ranges3[i].name));
        mXPUSHi(kaleid_ranges3[i].least);
        mXPUSHi(kaleid_ranges3[i].most);
    }
    PUTBACK;
    return;

void
_room(box)
    SV *box
  PREINIT:
    kaleid_room room;
    kaleid_solid none[1];
    const char *name;
    AV *mirrors, *corners;
    unsigned n, k;
  PPCODE:
    /* A room as it is made: its name, whether it closes, each mirror as
     * the way across it, where it is along that way and the square of
     * how long the way is, each corner, and how many images of its cell
     * and how many planes it keeps where it keeps them. A mirror kept
     * some other way than across x, y and z is said across those. */
    (void)room_given(aTHX_ "_room", box, sv_2mortal(newRV_noinc((SV *)newAV())), &room, none);
    name    = kaleid_room_name(room.kind);
    mirrors = newAV();
    corners = newAV();
    for (n = 0; n < room.mirrors; n++) {
        AV *one = newAV();

        if (room.turns) {
            for (k = 0; k < 3; k++)
                av_push(one, newSVnv((NV)room.lies[n][k] / KALEID_SINE_ONE));
            av_push(one, newSViv(0));
            av_push(one, newSViv(1));
        } else if (room.dims == 4) {
            const kaleid_mirror *m = &room.mirror[n];

            av_push(one, newSVnv(((NV)m->across[0] - m->across[1]) / sqrt(2.0)));
            av_push(one, newSVnv(((NV)m->across[0] + m->across[1] - 2.0 * m->across[2]) / sqrt(6.0)));
            av_push(one, newSViv(m->across[3]));
            av_push(one, newSViv(m->at));
            av_push(one, newSViv(m->over));
        } else {
            for (k = 0; k < 3; k++)
                av_push(one, newSViv(room.mirror[n].across[k]));
            av_push(one, newSViv(room.mirror[n].at));
            av_push(one, newSViv(room.mirror[n].over));
        }
        av_push(mirrors, newRV_noinc((SV *)one));
    }
    for (n = 0; n < room.corners; n++) {
        AV *one = newAV();

        for (k = 0; k < 3; k++)
            av_push(one, newSViv(room.corner[n][k]));
        av_push(corners, newRV_noinc((SV *)one));
    }
    EXTEND(SP, 6);
    mPUSHp(name, strlen(name));
    mPUSHi(room.closed);
    mPUSHs(newRV_noinc((SV *)mirrors));
    mPUSHs(newRV_noinc((SV *)corners));
    mPUSHu(room.turns);
    mPUSHu(room.planes);
    XSRETURN(6);

void
_room_within(box, at)
    SV *box
    SV *at
  PREINIT:
    kaleid_room room;
    kaleid_solid none[1];
    int32_t place[3], in[3];
    uint32_t images = 0;
  PPCODE:
    /* A place brought into a room by its mirrors: where its image in the
     * cell is, and of how many mirrors that is the image. Nothing where
     * it is too far outside to be brought in. */
    (void)room_given(aTHX_ "_room_within", box, sv_2mortal(newRV_noinc((SV *)newAV())), &room, none);
    numbers_of(aTHX_ "_room_within", at, place, 3);
    if (kaleid_room_brought(&room, place, in, &images) != KALEID_OK)
        XSRETURN_EMPTY;
    EXTEND(SP, 4);
    mPUSHi(in[0]);
    mPUSHi(in[1]);
    mPUSHi(in[2]);
    mPUSHu(images);
    XSRETURN(4);

void
_threads(refused = -1)
    IV refused
  PPCODE:
    /* How many threads this machine runs at once, and how many the last
     * frame or check started beside the caller's own. With a number, no
     * sharing starts more than that many from now on, and with one under
     * nought any number again. */
    if (items)
        kaleid_threads_refused(refused < 0 ? UINT_MAX : (unsigned)refused);
    EXTEND(SP, 2);
    mPUSHu(kaleid_threads_here());
    mPUSHu(kaleid_threads_started());
    XSRETURN(2);

void
_reached(box, walls, at, way, depth, high, mirror = -1, moved = 0)
    SV *box
    UV walls
    SV *at
    SV *way
    UV depth
    IV high
    IV mirror
    IV moved
  PREINIT:
    kaleid_room room;
    kaleid_solid none[1];
    kaleid_reached reached;
    int32_t place[3], going[3];
  PPCODE:
    /* A ray followed past the first so many mirrors of a room, which are
     * its upright walls, until it is so high: how it ended, how many
     * walls it passed, how far it went and where it then is. With a
     * mirror, it is the ray's image in that wall that is followed, the
     * wall moved by so much. Nothing where there is no such ray. */
    (void)room_given(aTHX_ "_reached", box, sv_2mortal(newRV_noinc((SV *)newAV())), &room, none);
    numbers_of(aTHX_ "_reached", at, place, 3);
    numbers_of(aTHX_ "_reached", way, going, 3);
    if (walls < room.mirrors)
        room.mirrors = (unsigned)walls;
    if (kaleid_room_reached(&room, place, going, mirror < 0 ? -1 : (int)mirror, (int32_t)moved, (uint32_t)depth, (int32_t)high, &reached) != KALEID_OK)
        XSRETURN_EMPTY;
    EXTEND(SP, 6);
    mPUSHi(reached.ended);
    mPUSHu(reached.mirrors);
    mPUSHi((IV)reached.how_far);
    mPUSHi(reached.at[0]);
    mPUSHi(reached.at[1]);
    mPUSHi(reached.at[2]);
    XSRETURN(6);

void
_ranges_tube()
  PREINIT:
    unsigned i;
  PPCODE:
    for (i = 0; i < kaleid_ranges_tube_count; i++) {
        mXPUSHp(kaleid_ranges_tube[i].name, strlen(kaleid_ranges_tube[i].name));
        mXPUSHi(kaleid_ranges_tube[i].least);
        mXPUSHi(kaleid_ranges_tube[i].most);
    }
    PUTBACK;
    return;

void
_zoom(wide, high, ratio, part)
    UV wide
    UV high
    UV ratio
    UV part
  PREINIT:
    kaleid_zoomed z;
    unsigned k;
  PPCODE:
    /* The rings of a frame, so far through a realm's time: how many are
     * told apart, half the width of the ink line, and then for each how
     * far out its edge is, both in 65,536ths of a half pixel, and how
     * wide a pixel is in its realm's lengths. Nothing for a frame or a
     * ratio there is none of. */
    if (kaleid_zoom_at(&z, (uint32_t)wide, (uint32_t)high, ratio == 2 ? 1 : ratio == 4 ? 2 : ratio == 8 ? 3 : 0, (uint32_t)part) != KALEID_OK)
        XSRETURN_EMPTY;
    mXPUSHu(z.rings);
    mXPUSHn((NV)z.line);
    for (k = 0; k < KALEID_RINGS_MOST; k++) {
        mXPUSHn((NV)z.out[k]);
        mXPUSHi(z.edge[k]);
    }
    PUTBACK;
    return;

