void
writer(path, ...)
    SV *path
  PREINIT:
    SV *slot[HOW_DOORS] = { NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL };
    vidfrm_how how;
    vidfrm_writer *made = NULL;
    const vidfrm_item *listed = NULL, **order;
    gathering given;
    const char *where;
    handle *h;
    SV *object;
    size_t count = 0;
    int code, why = 0;
  PPCODE:
    path = bytes_for(aTHX_ "writer", "a path", path);
    named_arguments(aTHX_ "writer", &ST(1), items - 1, how_names, HOW_NAMES, slot);
    how_given(aTHX_ "writer", slot, 0, &how);
    if (slot[HOW_META]) {
        gathering_begun(aTHX_ &given, "writer", 0);
        given.rate_upper = how.rate_upper;
        given.rate_lower = how.rate_lower;
        meta_hash(aTHX_ &given, slot[HOW_META]);
        listed = meta_items(aTHX_ &given, how.frames, &count);
        /* What the list adds is said in bytes where it is too much. */
        Newx(order, count + 1, const vidfrm_item *);
        SAVEFREEPV(order);
        vidfrm_items_ordered(listed, count, order);
        if (vidfrm_file_added(&how, order, count) > VIDFRM_BEFORE_MOST)
            croak("writer: the metadata is %lu bytes, and a file holds at most %lu of it", (unsigned long)vidfrm_file_added(&how, order, count),
                  (unsigned long)VIDFRM_BEFORE_MOST);
    }
    where = path_for(aTHX_ "writer", path);
    code = vidfrm_writer_begin_with(&made, where, &how, 0, listed, count, &why);
    if (code == VIDFRM_E_WRITE)
        croak("writer: %s could not be written: %s", where, Strerror(why));
    if (code == VIDFRM_E_ARGUMENT)
        croak("writer: a video of %lu frames is longer than a file can hold", (unsigned long)how.frames);
    if (code != VIDFRM_OK)
        croak("writer: %s", vidfrm_error_message(code));
    object = handle_made(aTHX_ "Video::Frames::Writer", HANDLE_WRITER, made, where);
    h = handle_of(aTHX_ "writer", object, HANDLE_WRITER);
    h->frames = how.frames;
    h->info.width  = how.width;
    h->info.height = how.height;
    PUSHs(object);
    XSRETURN(1);

void
reader(path, ...)
    SV *path
  PREINIT:
    static const named known[] = { { "most", 0 } };
    SV *slot[1];
    vidfrm_video *made = NULL;
    vidfrm_info info;
    const char *where;
    handle *h;
    SV *object;
    int64_t most = INT64_C(16777216);
    int code, why = 0;
  PPCODE:
    path = bytes_for(aTHX_ "reader", "a path", path);
    named_arguments(aTHX_ "reader", &ST(1), items - 1, known, 1, slot);
    if (slot[0] && (!whole_number(aTHX_ slot[0], &most) || most < 0))
        croak("reader: most is a whole number from 0 to 9007199254740992");
    where = path_for(aTHX_ "reader", path);
    code = vidfrm_video_open(&made, where, (uint64_t)most, &info, &why);
    if (code == VIDFRM_E_FILE)
        croak("reader: %s could not be read: %s", where, Strerror(why));
    if (code == VIDFRM_E_VIDEO)
        croak("reader: %s is not a video of a kind read here", where);
    if (code != VIDFRM_OK)
        croak("reader: %s", vidfrm_error_message(code));
    object = handle_made(aTHX_ "Video::Frames::Reader", HANDLE_READER, made, where);
    h = handle_of(aTHX_ "reader", object, HANDLE_READER);
    h->frames = info.frames;
    h->info   = info;
    PUSHs(object);
    XSRETURN(1);

void
planes(rgba, ...)
    SV *rgba
  PREINIT:
    static const named known[] = { { "width", 0 }, { "height", 0 } };
    SV *slot[HOW_DOORS] = { NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL };
    vidfrm_how how;
    vidfrm_planes p;
    const uint8_t *at;
    int code;
  PPCODE:
    rgba = bytes_for(aTHX_ "planes", "a frame", rgba);
    named_arguments(aTHX_ "planes", &ST(1), items - 1, known, 2, slot);
    how_given(aTHX_ "planes", slot, 1, &how);
    at = frame_at(aTHX_ "planes", rgba, &how);
    code = vidfrm_planes_make(&p, how.width, how.height);
    if (code != VIDFRM_OK)
        croak("planes: %s", vidfrm_error_message(code));
    vidfrm_planes_from_rgba(&p, at);
    PUSHs(planes_made(aTHX_ &p));
    vidfrm_planes_free(&p);
    XSRETURN(1);

void
rgba(planes)
    SV *planes
  PREINIT:
    SV *part[3], *made;
    vidfrm_planes p;
    uint32_t width, height;
  PPCODE:
    planes_given(aTHX_ "rgba", planes, &width, &height, part);
    planes_at(aTHX_ "rgba", part, width, height, &p);
    made = frame_made(aTHX_ "rgba", &p);
    PUSHs(made);
    XSRETURN(1);

void
coded(rgba, ...)
    SV *rgba
  PREINIT:
    static const named known[] = { { "width", 0 }, { "height", 0 }, { "frames", 0 }, { "rate", 0 }, { "quality", 0 }, { "coding", 0 } };
    SV *slot[HOW_DOORS] = { NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL };
    vidfrm_how how;
    vidfrm_planes p;
    const uint8_t *at;
    int code;
  PPCODE:
    rgba = bytes_for(aTHX_ "coded", "a frame", rgba);
    named_arguments(aTHX_ "coded", &ST(1), items - 1, known, HOW_CODED, slot);
    how_given(aTHX_ "coded", slot, 1, &how);
    at = frame_at(aTHX_ "coded", rgba, &how);
    code = vidfrm_coded(at, &how, &p);
    if (code != VIDFRM_OK)
        croak("coded: %s", vidfrm_error_message(code));
    PUSHs(planes_made(aTHX_ &p));
    vidfrm_planes_free(&p);
    XSRETURN(1);

void
player(...)
  PREINIT:
    static const named known[] = { { "rate", 0 }, { "out", 0 }, { "in", 0 } };
    SV *slot[3];
    vidfrm_how rate;
    vidfrm_show show;
    vidfrm_player *made = NULL;
    int code;
  PPCODE:
    named_arguments(aTHX_ "player", &ST(0), items, known, 3, slot);
    memset(&show, 0, sizeof show);
    memset(&rate, 0, sizeof rate);
    show.size = (uint32_t)sizeof show;
    if (slot[0]) {
        rate_given(aTHX_ "player", slot[0], &rate);
        show.rate_upper = rate.rate_upper;
        show.rate_lower = rate.rate_lower;
    }
    if (slot[1])
        show.out = (int32_t)number_between(aTHX_ "player", "out", slot[1], 0, 0x7FFFFFFFUL);
    if (slot[2])
        show.in = (int32_t)number_between(aTHX_ "player", "in", slot[2], 0, 0x7FFFFFFFUL);
    code = vidfrm_player_begin(&made, &show);
    /* Nothing here to show a frame on: no player, and a program goes
     * straight to its file. */
    if (code == VIDFRM_E_TERMINAL)
        XSRETURN_UNDEF;
    if (code == VIDFRM_E_ARGUMENT)
        croak("player: one player plays at a time");
    if (code != VIDFRM_OK)
        croak("player: %s", vidfrm_error_message(code));
    PUSHs(handle_made(aTHX_ "Video::Frames::Player", HANDLE_PLAYER, made, NULL));
    XSRETURN(1);

