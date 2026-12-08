SV *
lock(class, ...)
    SV *class
  PREINIT:
    static const named known[] = {
        { "directory", 1 }, { "to", 1 },
        { "image", 1 }, { "image_bytes", 1 }, { "image_hash", 1 }, { "width", 0 }, { "height", 0 },
        { "clicks", 0 }, { "passphrase", 1 }, { "radius", 0 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "remove", 0 },
        { "file", 1 }, { "data", 1 }, { "pictures", 0 }, { "bake", 0 }, { "name", 1 }
    };
    SV *slot[19], *wrong;
    const char *door = "lock", *directory, *to, *clicks_wrong;
    offered o;
    piclock_cost cost;
    piclock_lock_options options;
    piclock_report report;
    piclock_notes notes;
    uint32_t radius = 0;
    HV *said;
    int code, why, taking;
  CODE:
    /* The class is read as every argument is, and is not looked at. */
    (void)settled(aTHX_ class);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 19, slot);
    /* One file, bytes, a list of pictures and pictures inside have a door
     * of their own. A directory locked with one picture that stays outside
     * goes the way it always has. */
    if (slot[14] || slot[15] || slot[16] || slot[17] || slot[18]) {
        ST(0) = sv_2mortal(lock_general(aTHX_ door, slot));
        XSRETURN(1);
    }
    if (!slot[0] || !slot[1])
        croak("%s needs directory and to", door);
    memset(&o, 0, sizeof o);
    o.path = slot[2]; o.bytes = slot[3]; o.hash = slot[4]; o.width = slot[5]; o.height = slot[6];
    o.clicks = slot[7]; o.passphrase = slot[8];
    offered_named(aTHX_ door, &o);
    container_cost_from(aTHX_ door, slot[10], slot[11], slot[12], 0, &cost);
    if (slot[9])
        radius = number_named(aTHX_ door, "radius", slot[9]);
    taking = slot[13] && SvTRUE(slot[13]);
    clicks_wrong = offered_clicks(aTHX_ &o);
    if (clicks_wrong)
        croak("%s: %s", door, clicks_wrong);
    /* From here no Perl code runs. */
    directory = path_at(aTHX_ slot[0]);
    to        = path_at(aTHX_ slot[1]);
    wrong     = directory && to ? offered_at(aTHX_ door, &o) : sv_2mortal(newSVpvf("%s: a path may not hold a zero byte", door));
    if (wrong) {
        offered_wiped(&o);
        croak("%" SVf, SVfARG(wrong));
    }
    if (!slot[9])
        radius = piclock_clicks_default_radius(o.width_px, o.height_px);
    memset(&notes, 0, sizeof notes);
    options.note     = piclock_notes_note;
    options.note_ctx = &notes;
    options.remove   = taking;
    code = piclock_lock(directory, to, &o.secret, radius, o.width_px, o.height_px, &cost, NULL, &options, &report);
    why  = errno;
    offered_wiped(&o);
    if (code == PICLOCK_E_ARGUMENT) {
        piclock_notes_free(&notes);
        croak("%s: the radius is one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841 and 29524, and sixteen cells of it must fit along the longer side of the image", door);
    }
    if (code != PICLOCK_OK)
        container_refused(aTHX_ door, code, why, &report, &notes, directory, NULL, to, cost.memory_kib);
    said = newHV();
    (void)hv_stores(said, "records", newSVnv((NV)report.records));
    (void)hv_stores(said, "bytes", newSVnv((NV)report.bytes));
    (void)hv_stores(said, "length", newSVnv((NV)report.length));
    if (taking) {
        (void)hv_stores(said, "removed", newSVnv((NV)report.removed));
        (void)hv_stores(said, "kept", newSVnv((NV)report.kept));
    }
    (void)hv_stores(said, "told", notes_told(aTHX_ &notes));
    RETVAL = newRV_noinc((SV *)said);
  OUTPUT:
    RETVAL

SV *
unlock(class, ...)
    SV *class
  ALIAS:
    verify = 1
    list = 2
  CODE:
    /* The class is read as every argument is, and is not looked at. */
    (void)settled(aTHX_ class);
    RETVAL = opened_general(aTHX_ ix, &ST(1), items - 1);
  OUTPUT:
    RETVAL

SV *
rekey(class, ...)
    SV *class
  PREINIT:
    static const named known[] = {
        { "file", 1 },
        { "image", 1 }, { "image_bytes", 1 }, { "image_hash", 1 }, { "width", 0 }, { "height", 0 },
        { "clicks", 0 }, { "passphrase", 1 },
        { "new_image", 1 }, { "new_image_bytes", 1 }, { "new_image_hash", 1 }, { "new_width", 0 }, { "new_height", 0 },
        { "new_clicks", 0 }, { "new_passphrase", 1 },
        { "radius", 0 }, { "memory", 0 }, { "passes", 0 }, { "lanes", 0 },
        { "pictures", 0 }, { "new_pictures", 0 }, { "bake", 0 }
    };
    SV *slot[22], *wrong;
    const char *door = "rekey", *file, *clicks_wrong;
    offered *was, *now;
    piclock_cost cost;
    piclock_report report;
    piclock_notes notes;
    uint32_t radius = 0;
    int code, why;
  CODE:
    /* The class is read as every argument is, and is not looked at. */
    (void)settled(aTHX_ class);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 22, slot);
    if (!slot[0])
        croak("%s needs file", door);
    /* A new header over the old, where the file stands, is for a directory
     * locked with one picture that stays outside and is to stay so. Every
     * other rekey makes a new file beside the old. */
    if (slot[19] || slot[20] || slot[21] || !(slot[1] || slot[2] || slot[3]) || !rekey_in_place(aTHX_ slot[0])) {
        ST(0) = sv_2mortal(rekey_general(aTHX_ door, slot));
        XSRETURN(1);
    }
    Newxz(was, 2, offered);
    SAVEFREEPV(was);
    now = was + 1;
    was->path = slot[1]; was->bytes = slot[2]; was->hash = slot[3]; was->width = slot[4]; was->height = slot[5];
    was->clicks = slot[6]; was->passphrase = slot[7];
    /* What is not said of the new is as the old: the same picture when no
     * new one is named, and the same clicks. A passphrase is not carried
     * over: none named is none. */
    if (slot[8] || slot[9] || slot[10]) {
        now->path = slot[8]; now->bytes = slot[9]; now->hash = slot[10]; now->width = slot[11]; now->height = slot[12];
    } else {
        if (slot[11] || slot[12])
            croak("%s: new_width and new_height go with a new picture", door);
        now->path = slot[1]; now->bytes = slot[2]; now->hash = slot[3]; now->width = slot[4]; now->height = slot[5];
    }
    now->clicks     = slot[13] ? slot[13] : slot[6];
    now->passphrase = slot[14];
    offered_named(aTHX_ door, was);
    offered_named(aTHX_ door, now);
    container_cost_from(aTHX_ door, slot[16], slot[17], slot[18], 0, &cost);
    if (slot[15])
        radius = number_named(aTHX_ door, "radius", slot[15]);
    clicks_wrong = offered_clicks(aTHX_ was);
    if (!clicks_wrong) {
        clicks_wrong = offered_clicks(aTHX_ now);
        if (clicks_wrong)
            piclock_wipe(was->held, sizeof was->held);
    }
    if (clicks_wrong)
        croak("%s: %s", door, clicks_wrong);
    /* From here no Perl code runs. */
    file  = path_at(aTHX_ slot[0]);
    wrong = file ? offered_at(aTHX_ door, was) : sv_2mortal(newSVpvf("%s: a path may not hold a zero byte", door));
    if (!wrong)
        wrong = offered_at(aTHX_ door, now);
    if (wrong) {
        offered_wiped(was);
        offered_wiped(now);
        croak("%" SVf, SVfARG(wrong));
    }
    if (!slot[15])
        radius = piclock_clicks_default_radius(now->width_px, now->height_px);
    memset(&notes, 0, sizeof notes);
    code = piclock_rekey(file, &was->secret, was->width_px > was->height_px ? was->width_px : was->height_px, NULL,
                         &now->secret, radius, now->width_px, now->height_px, &cost, &report);
    why  = errno;
    offered_wiped(was);
    offered_wiped(now);
    if (code == PICLOCK_E_ARGUMENT)
        croak("%s: the radius is one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841 and 29524, and sixteen cells of it must fit along the longer side of the image", door);
    if (code != PICLOCK_OK)
        container_refused(aTHX_ door, code, why, &report, &notes, NULL, file, file, cost.memory_kib);
    RETVAL = &PL_sv_yes;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

SV *
info(class, ...)
    SV *class
  PREINIT:
    static const named known[] = { { "from", 1 }, { "locked", 1 } };
    SV *slot[2];
    piclock_front_info info;
    uint64_t length = 0;
    const char *path = NULL;
    const uint8_t *locked = NULL;
    STRLEN locked_len = 0;
    HV *said, *one;
    AV *all;
    NV body;
    size_t i;
    int code, why;
  CODE:
    /* The class is read as every argument is, and is not looked at. A file
     * is named by itself or as from, and one that is in memory is locked. */
    (void)settled(aTHX_ class);
    if (items == 2) {
        slot[0] = bytes_of(aTHX_ ST(1));
        slot[1] = NULL;
    } else {
        named_arguments(aTHX_ "info", &ST(1), items - 1, known, 2, slot);
    }
    if ((slot[0] != NULL) == (slot[1] != NULL))
        croak("info takes a file, or one of from and locked");
    if (slot[0]) {
        path = path_at(aTHX_ slot[0]);
        if (!path)
            croak("info: a path may not hold a zero byte");
    } else {
        locked = bytes_at(aTHX_ slot[1], &locked_len);
    }
    code = piclock_info_set(path, locked, locked_len, NULL, &info, &length);
    why  = errno;
    if (code == PICLOCK_E_FILE)
        croak("cannot read %s: %s", path ? path : "", Strerror(why));
    if (code != PICLOCK_OK)
        croak("%s", piclock_error_message(code));
    body = (NV)length - PICLOCK_HEADER_BYTES - (NV)info.more;
    all  = newAV();
    for (i = 0; i < info.pictures; i++) {
        one = newHV();
        (void)hv_stores(one, "clicks", newSVuv(info.clicks[i]));
        (void)hv_stores(one, "radius", newSVuv(info.radius[i]));
        if (info.inside) {
            (void)hv_stores(one, "length", newSVuv(info.inside_len[i]));
            body -= (NV)info.inside_len[i];
        }
        av_push(all, newRV_noinc((SV *)one));
    }
    said = newHV();
    (void)hv_stores(said, "version", newSViv(PICLOCK_HEADER_VERSION));
    (void)hv_stores(said, "memory", newSVuv(info.cost.memory_kib));
    (void)hv_stores(said, "passes", newSVuv(info.cost.passes));
    (void)hv_stores(said, "lanes", newSVuv(info.cost.lanes));
    (void)hv_stores(said, "radius", newSVuv(info.radius[0]));
    (void)hv_stores(said, "clicks", newSVuv(info.clicks[0]));
    (void)hv_stores(said, "passphrase", newSViv(info.passphrase ? 1 : 0));
    (void)hv_stores(said, "affordable", newSViv(info.affordable ? 1 : 0));
    (void)hv_stores(said, "holds", newSVpv(holds_word(info.holds), 0));
    (void)hv_stores(said, "named", newSViv(info.named ? 1 : 0));
    (void)hv_stores(said, "inside", newSViv(info.inside ? 1 : 0));
    (void)hv_stores(said, "pictures", newRV_noinc((SV *)all));
    (void)hv_stores(said, "length", newSVnv((NV)length));
    (void)hv_stores(said, "chunks", newSVnv(body < PICLOCK_AEAD_TAG ? 0 : Perl_floor(body / PICLOCK_CHUNK_SEALED) + 1));
    RETVAL = newRV_noinc((SV *)said);
  OUTPUT:
    RETVAL

void
pictures(class, ...)
    SV *class
  PREINIT:
    static const named known[] = { { "from", 1 }, { "locked", 1 } };
    SV *slot[2];
    uint8_t *bytes[PICLOCK_PICTURES_MAX];
    size_t len[PICLOCK_PICTURES_MAX], count = 0, i;
    const char *path = NULL;
    const uint8_t *locked = NULL;
    STRLEN locked_len = 0;
    int code, why;
  PPCODE:
    /* The pictures a locked file has inside it, for anyone who has the
     * file: their bytes, in order, and none where it keeps them outside. */
    (void)settled(aTHX_ class);
    if (items == 2) {
        slot[0] = bytes_of(aTHX_ ST(1));
        slot[1] = NULL;
    } else {
        named_arguments(aTHX_ "pictures", &ST(1), items - 1, known, 2, slot);
    }
    if ((slot[0] != NULL) == (slot[1] != NULL))
        croak("pictures takes a file, or one of from and locked");
    if (slot[0]) {
        path = path_at(aTHX_ slot[0]);
        if (!path)
            croak("pictures: a path may not hold a zero byte");
    } else {
        locked = bytes_at(aTHX_ slot[1], &locked_len);
    }
    code = piclock_pictures(path, locked, locked_len, NULL, bytes, len, &count);
    why  = errno;
    if (code == PICLOCK_E_FILE)
        croak("cannot read %s: %s", path ? path : "", Strerror(why));
    if (code != PICLOCK_OK)
        croak("%s", piclock_error_message(code));
    EXTEND(SP, (SSize_t)count);
    for (i = 0; i < count; i++) {
        mPUSHp((const char *)bytes[i], len[i]);
        piclock_free(bytes[i]);
    }
    XSRETURN(count);

SV *
_container_supported()
  CODE:
    RETVAL = piclock_container_supported() ? &PL_sv_yes : &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

void
_container_hook(...)
  PREINIT:
    static const named known[] = { { "at", 0 }, { "how", 1 }, { "file", 1 } };
    static const char *const ways[] = { "count", "fail", "kill", "corrupt", "append" };
    SV *slot[3];
    const char *door = "_container_hook", *path = NULL;
    uint32_t at = 0;
    int how = STEPS_COUNT;
  PPCODE:
    /* FOR TESTS. With nothing, the hook is taken away. */
    named_arguments(aTHX_ door, &ST(0), items, known, 3, slot);
    if (slot[0])
        at = number_between(aTHX_ door, "the step", slot[0], 0, 1000000);
    if (slot[1])
        how = word_among(slot[1], ways, 5);
    if (slot[2])
        path = path_at(aTHX_ slot[2]);
    if (how < 0 || (slot[2] && !path))
        croak("%s takes a way it knows, and a path with no zero byte in it", door);
    free(steps_file);
    steps_file  = path ? strdup(path) : NULL;
    steps_count = 0;
    steps_at    = (int)at;
    steps_how   = how;
    piclock_container_set_hook(items ? container_stepping : NULL, NULL);
    XSRETURN_EMPTY;

void
_container_steps()
  PREINIT:
    int i, count;
  PPCODE:
    /* The steps since the hook was set, by their names, and the hook is
     * taken away. */
    count = steps_count < 256 ? steps_count : 256;
    piclock_container_set_hook(NULL, NULL);
    EXTEND(SP, count);
    for (i = 0; i < count; i++)
        mPUSHp(step_name(steps_seen[i]), strlen(step_name(steps_seen[i])));
    steps_count = 0;
    XSRETURN(count);
