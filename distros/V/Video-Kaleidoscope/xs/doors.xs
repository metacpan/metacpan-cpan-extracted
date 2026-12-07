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
_shape(what, kind, size, other, sides, x, y, turn, swell, u, v, edge = 0, solid = 256, hollow = 0, far = 256)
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
    UV far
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
    s.far    = (uint32_t)far;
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

