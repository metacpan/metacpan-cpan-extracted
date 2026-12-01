SV *
_tree_supported()
  CODE:
    RETVAL = piclock_tree_supported() ? &PL_sv_yes : &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

int
_clock_bits(bits)
    SV *bits
  PREINIT:
    uint32_t pretended;
  CODE:
    pretended = number_between(aTHX_ "_clock_bits", "the bits of a clock", settled(aTHX_ bits), 0, 32);
    if (pretended != 0 && pretended != 32)
        croak("_clock_bits: a clock is taken to have 32 bits, or 0 for its own");
    RETVAL = piclock_clock_bits((int)pretended);
  OUTPUT:
    RETVAL

void
_clock_begins(year)
    SV *year
  PREINIT:
    uint32_t pretended;
  CODE:
    pretended = number_between(aTHX_ "_clock_begins", "the year a clock begins in", settled(aTHX_ year), 0, 1970);
    if (pretended != 0 && pretended != 1970)
        croak("_clock_begins: a clock is taken to begin in 1970, or 0 for where its own does");
    piclock_clock_begins((int)pretended);

void
_tree_check(root)
    SV *root
  PREINIT:
    const char *path;
    piclock_tree_options options;
    piclock_tree_totals totals;
    piclock_notes notes;
    const char *said;
    int code, why;
  PPCODE:
    root = bytes_of(aTHX_ root);
    path = path_at(aTHX_ root);
    if (!path)
        croak("_tree_check: a path may not hold a zero byte");
    memset(&options, 0, sizeof options);
    memset(&totals, 0, sizeof totals);
    memset(&notes, 0, sizeof notes);
    options.note     = piclock_notes_note;
    options.note_ctx = &notes;
    code = piclock_tree_check(path, &options, &totals);
    why  = errno;
    said = piclock_error_message(code);
    EXTEND(SP, 5);
    mPUSHp(said, strlen(said));
    PUSHs(sv_2mortal(tree_told(aTHX_ &notes)));
    mPUSHn((NV)totals.records);
    mPUSHn((NV)totals.bytes);
    mPUSHi(code == PICLOCK_E_FILE ? why : 0);
    XSRETURN(5);

void
_tree_pack(root, ...)
    SV *root
  PREINIT:
    static const named known[] = { { "leave_out", 1 }, { "touch", 1 }, { "touch_file", 1 },
        { "touch_when", 1 }, { "touch_how", 1 }, { "touch_with", 1 } };
    static const char *const moments[] = { "listed", "opened", "read" };
    static const char *const ways[] = { "append", "cut", "time", "swap", "grow" };
    SV *slot[6];
    const char *door = "_tree_pack", *path, *left = NULL, *said;
    piclock_tree_options options;
    piclock_tree_totals totals;
    piclock_notes notes;
    byte_buffer made;
#ifdef PICLOCK_HAVE_OPENAT
    struct stat st;
#endif
    STRLEN len;
    int code, why, when = PICLOCK_TREE_READ, how = TOUCH_APPEND;
  PPCODE:
    root = bytes_of(aTHX_ root);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 6, slot);
    /* From here no Perl code runs. */
    path = path_at(aTHX_ root);
    if (slot[0])
        left = path_at(aTHX_ slot[0]);
    if (slot[3])
        when = word_among(slot[3], moments, 3);
    if (slot[4])
        how = word_among(slot[4], ways, 5);
    if (!path || (slot[0] && !left) || (slot[2] && !path_at(aTHX_ slot[2])) || (slot[5] && !path_at(aTHX_ slot[5]))
        || (!slot[1] != !slot[2]) || when < 0 || how < 0 || ((how == TOUCH_SWAP) != !!slot[5]))
        croak("%s takes paths with no zero byte in them, touch and touch_file together, and a moment and a way it knows", door);
    memset(&options, 0, sizeof options);
    memset(&totals, 0, sizeof totals);
    memset(&notes, 0, sizeof notes);
    memset(&made, 0, sizeof made);
    options.note     = piclock_notes_note;
    options.note_ctx = &notes;
#ifdef PICLOCK_HAVE_OPENAT
    if (left && lstat(left, &st) == 0) {
        options.leave_out    = 1;
        options.leave_device = (uint64_t)st.st_dev;
        options.leave_inode  = (uint64_t)st.st_ino;
    }
#endif
    if (slot[1]) {
        touch_path  = (const char *)bytes_at(aTHX_ slot[1], &len);
        touch_len   = len;
        touch_file  = path_at(aTHX_ slot[2]);
        touch_with  = slot[5] ? path_at(aTHX_ slot[5]) : NULL;
        touch_stage = when;
        touch_how   = how;
        piclock_tree_set_hook(tree_touching);
    }
    code = piclock_tree_write(path, &options, bytes_append, &made, &totals);
    why  = errno;
    piclock_tree_set_hook(NULL);
    touch_path = touch_file = touch_with = NULL;
    touch_len  = 0;
    said = piclock_error_message(code);
    EXTEND(SP, 6);
    mPUSHp(said, strlen(said));
    if (code == PICLOCK_OK)
        mPUSHp((const char *)made.bytes, made.len);
    else
        PUSHs(&PL_sv_undef);
    free(made.bytes);
    PUSHs(sv_2mortal(tree_told(aTHX_ &notes)));
    mPUSHn((NV)totals.records);
    mPUSHn((NV)totals.bytes);
    mPUSHi(code == PICLOCK_E_FILE ? why : 0);
    XSRETURN(6);

void
_tree_unpack(stream, target, ...)
    SV *stream
    SV *target
  PREINIT:
    const uint8_t *bytes;
    const char *path, *said;
    STRLEN len, at, take;
    uint32_t piece = 0;
    piclock_tree_extractor *x;
    piclock_notes notes;
    uint64_t records = 0, total = 0;
    SV *where = NULL;
    int code, why = 0;
  PPCODE:
    stream = bytes_of(aTHX_ stream);
    target = bytes_of(aTHX_ target);
    if (items > 2)
        piece = number_between(aTHX_ "_tree_unpack", "the size of a piece", settled(aTHX_ ST(2)), 1, 16777216);
    /* From here no Perl code runs. */
    bytes = bytes_at(aTHX_ stream, &len);
    path  = path_at(aTHX_ target);
    if (!path)
        croak("_tree_unpack: a path may not hold a zero byte");
    x = (piclock_tree_extractor *)malloc(sizeof *x);
    if (!x)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    memset(&notes, 0, sizeof notes);
    code = piclock_tree_extract_begin(x, path);
    if (code == PICLOCK_OK) {
        piclock_tree_extract_tell(x, piclock_notes_note, &notes);
        for (at = 0; code == PICLOCK_OK && at < len; at += take) {
            take = piece && piece < len - at ? piece : len - at;
            code = piclock_tree_extract_feed(x, bytes + at, take);
        }
        if (code == PICLOCK_OK)
            code = piclock_tree_extract_end(x, &records, &total);
        why = errno;
        if (x->where)
            where = newSVpvn((const char *)x->where, x->where_len);
        piclock_tree_extract_free(x);
    } else {
        why = errno;
    }
    free(x);
    said = piclock_error_message(code);
    EXTEND(SP, 6);
    mPUSHp(said, strlen(said));
    mPUSHn((NV)records);
    mPUSHn((NV)total);
    PUSHs(where ? sv_2mortal(where) : &PL_sv_undef);
    mPUSHi(code == PICLOCK_E_FILE ? why : 0);
    PUSHs(sv_2mortal(tree_told(aTHX_ &notes)));
    XSRETURN(6);

void
_tree_list(stream, ...)
    SV *stream
  PREINIT:
    const uint8_t *bytes;
    const char *said;
    STRLEN len, at, take;
    uint32_t piece = 0;
    piclock_tree_parser *p;
    tree_listing listing;
    uint64_t records = 0, total = 0;
    int code;
  PPCODE:
    stream = bytes_of(aTHX_ stream);
    if (items > 1)
        piece = number_between(aTHX_ "_tree_list", "the size of a piece", settled(aTHX_ ST(1)), 1, 16777216);
    /* From here no Perl code runs: what the reader tells is gathered into
     * scalars of this call's own making. */
    bytes = bytes_at(aTHX_ stream, &len);
    p = (piclock_tree_parser *)malloc(sizeof *p);
    if (!p)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    listing.all  = (AV *)sv_2mortal((SV *)newAV());
    listing.data = NULL;
    code = piclock_tree_parser_begin(p, &tree_listing_events, &listing);
    if (code == PICLOCK_OK) {
        for (at = 0; code == PICLOCK_OK && at < len; at += take) {
            take = piece && piece < len - at ? piece : len - at;
            code = piclock_tree_parser_feed(p, bytes + at, take);
        }
        if (code == PICLOCK_OK)
            code = piclock_tree_parser_end(p, &records, &total);
        piclock_tree_parser_free(p);
    }
    free(p);
    said = piclock_error_message(code);
    EXTEND(SP, 4);
    mPUSHp(said, strlen(said));
    PUSHs(sv_2mortal(newRV_inc((SV *)listing.all)));
    mPUSHn((NV)records);
    mPUSHn((NV)total);
    XSRETURN(4);

void
_tree_encode(...)
  PREINIT:
    piclock_tree_writer *w;
    piclock_tree_entry e;
    byte_buffer made;
    SV **held;
    AV *one;
    SV **item;
    const char *said;
    const uint8_t *text;
    STRLEN len;
    int64_t number;
    I32 i, j;
    int code;
  PPCODE:
    /* Each entry is [type, path, mode, seconds, nanoseconds, size, target or
     * data]. Every one is read, and made plain bytes, before the first is
     * written. */
    Newx(held, items ? 7 * items : 1, SV *);
    SAVEFREEPV(held);
    for (i = 0; i < items; i++) {
        SV *entry = settled(aTHX_ ST(i));

        if (!SvROK(entry) || SvTYPE(SvRV(entry)) != SVt_PVAV || av_len((AV *)SvRV(entry)) != 6)
            croak("_tree_encode takes entries of seven things each");
        one = (AV *)sv_2mortal(SvREFCNT_inc(SvRV(entry)));
        for (j = 0; j < 7; j++) {
            item = av_fetch(one, j, 0);
            if (!item)
                croak("_tree_encode takes entries of seven things each");
            held[7 * i + j] = (j == 0 || j == 1 || j == 6)
                ? bytes_of(aTHX_ sv_2mortal(SvREFCNT_inc(*item)))
                : settled(aTHX_ sv_2mortal(SvREFCNT_inc(*item)));
            if (j >= 2 && j <= 5 && !whole_number(aTHX_ held[7 * i + j], &number))
                croak("_tree_encode: a mode, a time and a size are whole numbers");
        }
    }
    /* From here no Perl code runs. */
    w = (piclock_tree_writer *)malloc(sizeof *w);
    if (!w)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    memset(&made, 0, sizeof made);
    code = piclock_tree_writer_begin(w, bytes_append, &made);
    for (i = 0; code == PICLOCK_OK && i < items; i++) {
        memset(&e, 0, sizeof e);
        text   = bytes_at_or_null(held[7 * i], &len);
        e.type = text && len == 1 ? text[0] : 0;
        e.path = bytes_at_or_null(held[7 * i + 1], &len);
        e.path_len = len;
        (void)whole_number(aTHX_ held[7 * i + 2], &number);
        e.mode = number < 0 || number > INT64_C(0xFFFFFFFF) ? 0xFFFFFFFFUL : (uint32_t)number;
        (void)whole_number(aTHX_ held[7 * i + 3], &number);
        e.seconds = number;
        (void)whole_number(aTHX_ held[7 * i + 4], &number);
        e.nanoseconds = number < 0 || number > INT64_C(0xFFFFFFFF) ? 0xFFFFFFFFUL : (uint32_t)number;
        (void)whole_number(aTHX_ held[7 * i + 5], &number);
        e.size = number < 0 ? UINT64_MAX : (uint64_t)number;
        text = bytes_at_or_null(held[7 * i + 6], &len);
        if (e.type == PICLOCK_TREE_LINK) {
            e.target     = text;
            e.target_len = len;
        }
        code = piclock_tree_writer_entry(w, &e);
        if (code == PICLOCK_OK && e.type == PICLOCK_TREE_FILE)
            code = piclock_tree_writer_data(w, text, len);
    }
    if (code == PICLOCK_OK)
        code = piclock_tree_writer_end(w);
    piclock_tree_writer_free(w);
    free(w);
    said = piclock_error_message(code);
    EXTEND(SP, 2);
    mPUSHp(said, strlen(said));
    if (code == PICLOCK_OK)
        mPUSHp((const char *)made.bytes, made.len);
    else
        PUSHs(&PL_sv_undef);
    free(made.bytes);
    XSRETURN(2);
