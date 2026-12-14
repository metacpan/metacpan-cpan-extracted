void
_boxes(bytes)
    SV *bytes
  PREINIT:
    vidfrm_span in, whole, inside;
    STRLEN len;
    char name[4];
    I32 count = 0;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    in.at  = bytes_at(aTHX_ bytes, &len);
    in.len = len;
    while (vidfrm_box_next(&in, name, &whole, &inside)) {
        EXTEND(SP, 3);
        mPUSHp(name, 4);
        mPUSHn((NV)whole.len);
        mPUSHu((UV)(whole.len - inside.len));
        count += 3;
    }
    mXPUSHu((UV)in.len);
    XSRETURN(count + 1);

void
_box_child(bytes, name, skip = 0)
    SV *bytes
    SV *name
    UV skip
  PREINIT:
    vidfrm_span in, found;
    STRLEN len, name_len;
    const char *spelt;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    name  = bytes_of(aTHX_ name);
    spelt = (const char *)bytes_at(aTHX_ name, &name_len);
    if (name_len != 4)
        croak("_box_child: a name is four bytes");
    in.at  = bytes_at(aTHX_ bytes, &len);
    in.len = len;
    if (!vidfrm_box_child(in, spelt, (unsigned)skip, &found))
        XSRETURN_EMPTY;
    EXTEND(SP, 2);
    mPUSHu((UV)(found.at - in.at));
    mPUSHu((UV)found.len);
    XSRETURN(2);

void
_items(given, frames = 0, flags = 0)
    SV *given
    UV frames
    UV flags
  PREINIT:
    const vidfrm_item *list, **order;
    size_t count, which = 0, n;
    int code;
  PPCODE:
    list = items_given(aTHX_ "_items", given, &count);
    Newx(order, count + 1, const vidfrm_item *);
    SAVEFREEPV(order);
    vidfrm_set_allocator(&hooked_allocator);
    hook_fail_after = -1;
    hook_calls = 0;
    code = vidfrm_items_held(list, count, (uint32_t)frames, (unsigned)flags, &which);
    if (code == VIDFRM_OK)
        vidfrm_items_ordered(list, count, order);
    vidfrm_set_allocator(NULL);
    EXTEND(SP, (SSize_t)count + 3);
    mPUSHi(code);
    mPUSHu((UV)which);
    mPUSHi(hook_calls);
    if (code != VIDFRM_OK)
        XSRETURN(3);
    for (n = 0; n < count; n++)
        mPUSHu((UV)(order[n] - list));
    XSRETURN((I32)count + 3);

void
_tags()
  PREINIT:
    const vidfrm_tag *tag;
    const char *head;
    size_t n;
    I32 count = 0;
  PPCODE:
    for (n = 0; (tag = vidfrm_tag_at(n)) != NULL; n++) {
        const vidfrm_tag *back = vidfrm_tag_coded((const uint8_t *)tag->code);
        AV *row = newAV();

        av_push(row, newSVpv(tag->name, 0));
        av_push(row, newSVpvn(tag->code, 4));
        av_push(row, newSVuv(tag->form));
        av_push(row, newSVuv(tag->width));
        av_push(row, newSVpv(back ? back->name : "", 0));
        mXPUSHs(newRV_noinc((SV *)row));
        count++;
    }
    for (n = 0; (head = vidfrm_head_at(n)) != NULL; n++) {
        mXPUSHp(head, strlen(head));
        mXPUSHi(vidfrm_head_named(head));
        count += 2;
    }
    XSRETURN(count);

void
_text(what, bytes, little = 0)
    SV *what
    SV *bytes
    IV little
  PREINIT:
    const char *name;
    const uint8_t *at;
    STRLEN len;
  PPCODE:
    name  = SvPV_nolen(what);
    bytes = bytes_of(aTHX_ bytes);
    at    = bytes_at(aTHX_ bytes, &len);
    if (strEQ(name, "held")) {
        mPUSHi(vidfrm_text_held(at, len));
    } else if (strEQ(name, "picture")) {
        mPUSHu(vidfrm_picture_kind(at, len));
    } else if (strEQ(name, "utf16")) {
        SV *made = sv_2mortal(newSV(vidfrm_text_from_utf16(at, len, (int)little, NULL) + 1));

        SvPOK_only(made);
        SvCUR_set(made, vidfrm_text_from_utf16(at, len, (int)little, (uint8_t *)SvPVX(made)));
        *SvEND(made) = 0;
        PUSHs(made);
    } else {
        croak("_text: no such thing as %s", name);
    }
    XSRETURN(1);

void
_place_before(a, a_second, b, b_second)
    NV a
    NV a_second
    NV b
    NV b_second
  PPCODE:
    mPUSHi(vidfrm_place_before((uint64_t)a, (uint64_t)a_second, (uint64_t)b, (uint64_t)b_second));
    XSRETURN(1);

void
_file_with(path, frames, given, ...)
    SV *path
    SV *frames
    SV *given
  PREINIT:
    SV *slot[HOW_DOORS];
    AV *list;
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    vidfrm_written about;
    const vidfrm_item *listed;
    const uint8_t **at;
    const char *where;
    size_t item_count;
    unsigned flags;
    SSize_t i, count;
    int code, why = 0;
  PPCODE:
    path  = bytes_of(aTHX_ path);
    list  = frames_given(aTHX_ "_file_with", frames);
    count = av_len(list) + 1;
    named_arguments(aTHX_ "_file_with", &ST(3), items - 3, how_names, HOW_DOORS, slot);
    flags = how_given(aTHX_ "_file_with", slot, (uint32_t)(count ? count : 1), &how);
    listed = items_given(aTHX_ "_file_with", given, &item_count);
    Newx(at, count + 1, const uint8_t *);
    SAVEFREEPV(at);
    for (i = 0; i < count; i++)
        at[i] = frame_at(aTHX_ "_file_with", *av_fetch(list, i, 0), &how);
    where = path_at(aTHX_ path);
    memset(&about, 0, sizeof about);
    code = where ? vidfrm_writer_begin_with(&writer, where, &how, flags, listed, item_count, &why) : VIDFRM_E_ARGUMENT;
    for (i = 0; i < count && code == VIDFRM_OK; i++)
        code = vidfrm_writer_frame(writer, at[i], &why);
    if (code == VIDFRM_OK)
        code = vidfrm_writer_end(writer, &about, &why);
    else
        vidfrm_writer_abandon(writer);
    EXTEND(SP, 5);
    mPUSHi(code);
    mPUSHi(why);
    mPUSHn((NV)about.bytes);
    mPUSHu(about.frames);
    mPUSHu(about.level);
    XSRETURN(5);

void
_added(given, ...)
    SV *given
  PREINIT:
    SV *slot[HOW_DOORS];
    vidfrm_how how;
    const vidfrm_item *listed, **order;
    size_t count;
  PPCODE:
    named_arguments(aTHX_ "_added", &ST(1), items - 1, how_names, HOW_DOORS, slot);
    how_given(aTHX_ "_added", slot, 1, &how);
    listed = items_given(aTHX_ "_added", given, &count);
    if (vidfrm_items_held(listed, count, how.frames, 0, NULL) != VIDFRM_OK)
        XSRETURN_EMPTY;
    Newx(order, count + 1, const vidfrm_item *);
    SAVEFREEPV(order);
    vidfrm_items_ordered(listed, count, order);
    mPUSHn((NV)vidfrm_file_added(&how, order, count));
    XSRETURN(1);

void
_meta_items(from)
    SV *from
  PREINIT:
    vidfrm_meta *meta = NULL;
    vidfrm_item item;
    size_t n, count;
    int code, why = 0;
  PPCODE:
    if (SvROK(from)) {
        handle *h = handle_of(aTHX_ "_meta_items", from, HANDLE_READER);

        code = vidfrm_meta_of(&meta, vidfrm_video_reader((vidfrm_video *)h->engine), &why);
    } else {
        const char *where;

        from  = bytes_of(aTHX_ from);
        where = path_at(aTHX_ from);
        code  = where ? vidfrm_meta_open(&meta, where, &why) : VIDFRM_E_ARGUMENT;
    }
    count = vidfrm_meta_count(meta);
    EXTEND(SP, (SSize_t)count + 2);
    mPUSHi(code);
    mPUSHi(why);
    for (n = 0; n < count; n++) {
        vidfrm_meta_item(meta, n, &item);
        mPUSHs(item_made(aTHX_ &item));
    }
    vidfrm_meta_close(meta);
    XSRETURN((I32)count + 2);

void
_chpl(given, starts, timescale)
    SV *given
    SV *starts
    UV timescale
  PREINIT:
    const vidfrm_item *listed, **each;
    uint64_t *at;
    vidfrm_bytes out;
    AV *list;
    SV *made;
    size_t count, n, length;
  PPCODE:
    listed = items_given(aTHX_ "_chpl", given, &count);
    if (!SvROK(starts) || SvTYPE(SvRV(starts)) != SVt_PVAV || (size_t)(av_len((AV *)SvRV(starts)) + 1) != count || !timescale)
        croak("_chpl: a start for each chapter, and a timescale");
    list = (AV *)SvRV(starts);
    Newx(each, count + 1, const vidfrm_item *);
    SAVEFREEPV(each);
    Newx(at, count + 1, uint64_t);
    SAVEFREEPV(at);
    for (n = 0; n < count; n++) {
        each[n] = &listed[n];
        /* A number past what 64 bits hold is the last that they do. */
        {
            NV given = SvNV(*av_fetch(list, (SSize_t)n, 0));

            at[n] = given >= 18446744073709551615.0 ? UINT64_MAX : given < 0 ? 0 : (uint64_t)given;
        }
    }
    length = vidfrm_chpl_length(each, count);
    made = sv_2mortal(newSV(length + 1));
    SvPOK_only(made);
    vidfrm_bytes_begin(&out, (uint8_t *)SvPVX(made), length);
    vidfrm_chpl_build(&out, each, count, at, (uint32_t)timescale);
    SvCUR_set(made, out.len);
    *SvEND(made) = 0;
    PUSHs(made);
    XSRETURN(1);

void
_sei(id, data, room = -1)
    SV *id
    SV *data
    IV room
  PREINIT:
    vidfrm_bytes out;
    const uint8_t *id_at, *data_at;
    STRLEN id_len, data_len;
    SV *made;
    size_t size;
    int code;
  PPCODE:
    id      = bytes_of(aTHX_ id);
    data    = bytes_of(aTHX_ data);
    id_at   = bytes_at(aTHX_ id, &id_len);
    data_at = bytes_at(aTHX_ data, &data_len);
    if (id_len != 16 && id_len != 0)
        croak("_sei: an id is 16 bytes, or none for this module's own");
    size = room >= 0 ? (size_t)room : vidfrm_sei_room((uint32_t)data_len + 1);
    made = sv_2mortal(newSV(size + 1));
    SvPOK_only(made);
    vidfrm_bytes_begin(&out, (uint8_t *)SvPVX(made), size);
    code = vidfrm_sei_write(&out, vidfrm_sei_id(id_len ? id_at : NULL), data_at, data_len);
    SvCUR_set(made, out.len);
    *SvEND(made) = 0;
    EXTEND(SP, 2);
    mPUSHi(code);
    PUSHs(made);
    XSRETURN(2);

void
_sei_find(sample, which = 0, length_bytes = 4)
    SV *sample
    UV which
    UV length_bytes
  PREINIT:
    const uint8_t *at;
    uint8_t id[16], *room;
    STRLEN len;
    size_t found = 0;
  PPCODE:
    sample = bytes_of(aTHX_ sample);
    at = bytes_at(aTHX_ sample, &len);
    Newx(room, len + 1, uint8_t);
    SAVEFREEPV(room);
    if (!vidfrm_sei_find(at, len, (unsigned)length_bytes, (unsigned)which, room, len, id, &found))
        XSRETURN_EMPTY;
    EXTEND(SP, 2);
    mPUSHp((const char *)id, 16);
    mPUSHp((const char *)room, found);
    XSRETURN(2);

void
_file_data(path, frames, datas, ...)
    SV *path
    SV *frames
    SV *datas
  PREINIT:
    SV *slot[HOW_DOORS];
    AV *list, *with;
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    vidfrm_written about;
    const uint8_t **at, **data_at;
    STRLEN *data_len;
    const char *where;
    unsigned flags;
    SSize_t i, count;
    int code, why = 0;
  PPCODE:
    path  = bytes_of(aTHX_ path);
    list  = frames_given(aTHX_ "_file_data", frames);
    with  = frames_given(aTHX_ "_file_data", datas);
    count = av_len(list) + 1;
    if (av_len(with) + 1 != count)
        croak("_file_data: data for each frame, of no bytes where it has none");
    named_arguments(aTHX_ "_file_data", &ST(3), items - 3, how_names, HOW_DOORS, slot);
    flags = how_given(aTHX_ "_file_data", slot, (uint32_t)(count ? count : 1), &how);
    Newx(at, count + 1, const uint8_t *);
    SAVEFREEPV(at);
    Newx(data_at, count + 1, const uint8_t *);
    SAVEFREEPV(data_at);
    Newx(data_len, count + 1, STRLEN);
    SAVEFREEPV(data_len);
    for (i = 0; i < count; i++) {
        at[i]      = frame_at(aTHX_ "_file_data", *av_fetch(list, i, 0), &how);
        data_at[i] = bytes_at(aTHX_ *av_fetch(with, i, 0), &data_len[i]);
    }
    where = path_at(aTHX_ path);
    memset(&about, 0, sizeof about);
    code = where ? vidfrm_writer_begin(&writer, where, &how, flags, &why) : VIDFRM_E_ARGUMENT;
    for (i = 0; i < count && code == VIDFRM_OK; i++)
        code = vidfrm_writer_frame_with(writer, at[i], data_at[i], data_len[i], &why);
    if (code == VIDFRM_OK)
        code = vidfrm_writer_end(writer, &about, &why);
    else
        vidfrm_writer_abandon(writer);
    EXTEND(SP, 5);
    mPUSHi(code);
    mPUSHi(why);
    mPUSHn((NV)about.bytes);
    mPUSHu(about.frames);
    mPUSHu(about.level);
    XSRETURN(5);

void
_data(path, number, which = 0, most = 16777216)
    SV *path
    UV number
    UV which
    UV most
  PREINIT:
    vidfrm_video *video = NULL;
    vidfrm_info info;
    const uint8_t *bytes = NULL;
    uint8_t id[16];
    const char *where;
    size_t len = 0;
    int code, why = 0;
  PPCODE:
    path  = bytes_of(aTHX_ path);
    where = path_at(aTHX_ path);
    code = where ? vidfrm_video_open(&video, where, (uint64_t)most, &info, &why) : VIDFRM_E_ARGUMENT;
    if (code == VIDFRM_OK)
        code = vidfrm_video_data(video, (uint32_t)number, (unsigned)which, id, &bytes, &len, &why);
    EXTEND(SP, 4);
    mPUSHi(code);
    mPUSHi(why);
    if (code == VIDFRM_OK && bytes) {
        mPUSHp((const char *)id, 16);
        mPUSHp((const char *)bytes, len);
    }
    vidfrm_video_close(video);
    XSRETURN(code == VIDFRM_OK && bytes ? 4 : 2);

void
_amend(path, to, given, flags = 0)
    SV *path
    SV *to
    SV *given
    UV flags
  PREINIT:
    const vidfrm_item *listed;
    vidfrm_amended about;
    const char *where, *there = NULL;
    size_t count;
    int code, why = 0, said;
  PPCODE:
    path   = bytes_of(aTHX_ path);
    said   = SvOK(to);
    if (said)
        to = bytes_of(aTHX_ to);
    listed = items_given(aTHX_ "_amend", given, &count);
    where  = path_at(aTHX_ path);
    if (said)
        there = path_at(aTHX_ to);
    memset(&about, 0, sizeof about);
    code = where && (!said || there) ? vidfrm_amend(where, there, listed, count, (unsigned)flags, &about, &why) : VIDFRM_E_ARGUMENT;
    EXTEND(SP, 4);
    mPUSHi(code);
    mPUSHi(why);
    mPUSHu(about.reason);
    mPUSHn((NV)about.bytes);
    XSRETURN(4);
