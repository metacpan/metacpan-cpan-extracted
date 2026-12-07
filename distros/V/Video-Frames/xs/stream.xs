void
_golomb(kind, ...)
    SV *kind
  PREINIT:
    uint8_t *room;
    vidfrm_bytes out;
    vidfrm_bits bits;
    int64_t value;
    int is_signed, code = VIDFRM_OK;
    I32 i;
  PPCODE:
    kind = bytes_of(aTHX_ kind);
    is_signed = SvCUR(kind) == 2 && memEQ(SvPVX_const(kind), "se", 2);
    Newx(room, (items - 1) * 8 + 1, uint8_t);
    SAVEFREEPV(room);
    vidfrm_bytes_begin(&out, room, (size_t)(items - 1) * 8 + 1);
    vidfrm_bits_begin(&bits, &out);
    for (i = 1; i < items && code == VIDFRM_OK; i++) {
        if (!whole_number(aTHX_ ST(i), &value) || value < -INT64_C(2147483648) || value > INT64_C(4294967295))
            croak("_golomb: a number is 32 bits");
        if (is_signed)
            code = value > INT64_C(2147483647) ? VIDFRM_E_ARGUMENT : vidfrm_put_se(&bits, (int32_t)value);
        else
            code = value < 0 ? VIDFRM_E_ARGUMENT : vidfrm_put_ue(&bits, (uint32_t)value);
    }
    if (code != VIDFRM_OK)
        XSRETURN_EMPTY;
    value = (int64_t)bits.bits;
    vidfrm_bits_whole(&bits);
    EXTEND(SP, 2);
    mPUSHp((const char *)room, out.len);
    mPUSHi((IV)value);
    XSRETURN(2);

void
_guarded(bytes)
    SV *bytes
  PREINIT:
    uint8_t *room;
    vidfrm_bytes out;
    vidfrm_bits bits;
    const uint8_t *at;
    STRLEN len;
  PPCODE:
    bytes = bytes_of(aTHX_ bytes);
    at = bytes_at(aTHX_ bytes, &len);
    Newx(room, len * 2 + 1, uint8_t);
    SAVEFREEPV(room);
    vidfrm_bytes_begin(&out, room, len * 2 + 1);
    vidfrm_bits_begin(&bits, &out);
    bits.guard = 1;
    vidfrm_bits_bytes(&bits, at, len);
    mPUSHp((const char *)room, out.len);
    XSRETURN(1);

void
_level(across, down, rate_upper, rate_lower, bits)
    UV across
    UV down
    UV rate_upper
    UV rate_lower
    SV *bits
  PREINIT:
    int64_t value;
  PPCODE:
    if (!whole_number(aTHX_ bits, &value) || value < 0)
        croak("_level: bits are a whole number");
    mPUSHu(vidfrm_level((uint32_t)across, (uint32_t)down, (uint32_t)rate_upper, (uint32_t)rate_lower, (uint64_t)value));
    XSRETURN(1);

void
_level_rows()
  PREINIT:
    uint32_t limits[5];
    unsigned row, i;
  PPCODE:
    EXTEND(SP, VIDFRM_LEVELS);
    for (row = 0; row < VIDFRM_LEVELS; row++) {
        AV *made = newAV();

        vidfrm_level_row(row, limits);
        for (i = 0; i < 5; i++)
            av_push(made, newSVuv(limits[i]));
        mPUSHs(newRV_noinc((SV *)made));
    }
    XSRETURN(VIDFRM_LEVELS);

void
_qp(quality)
    UV quality
  PPCODE:
    if (vidfrm_qp_of_quality((uint32_t)quality) < 0)
        XSRETURN_UNDEF;
    mPUSHi(vidfrm_qp_of_quality((uint32_t)quality));
    XSRETURN(1);

void
_sets(level, ...)
    UV level
  PREINIT:
    SV *slot[HOW_DOORS];
    vidfrm_how how;
    uint8_t sps_room[VIDFRM_SETS_ROOM], pps_room[VIDFRM_SETS_ROOM];
    vidfrm_bytes sps, pps;
  PPCODE:
    named_arguments(aTHX_ "_sets", &ST(1), items - 1, how_names, HOW_DOORS, slot);
    how_given(aTHX_ "_sets", slot, 1, &how);
    vidfrm_bytes_begin(&sps, sps_room, sizeof sps_room);
    vidfrm_bytes_begin(&pps, pps_room, sizeof pps_room);
    /* Settings that are settled, into rooms the two sets fit. */
    (void)vidfrm_sps_write(&sps, &how, (unsigned)level);
    (void)vidfrm_pps_write(&pps, &how);
    EXTEND(SP, 2);
    mPUSHp((const char *)sps.at, sps.len);
    mPUSHp((const char *)pps.at, pps.len);
    XSRETURN(2);

void
_stream(frames, ...)
    SV *frames
  PREINIT:
    SV *slot[HOW_DOORS], *made;
    AV *list;
    vidfrm_how how;
    vidfrm_encoder *encoder = NULL;
    uint8_t sps_room[VIDFRM_SETS_ROOM], pps_room[VIDFRM_SETS_ROOM];
    vidfrm_bytes sps, pps;
    const uint8_t **at;
    unsigned flags;
    SSize_t i, count;
    int code;
  PPCODE:
    list  = frames_given(aTHX_ "_stream", frames);
    count = av_len(list) + 1;
    named_arguments(aTHX_ "_stream", &ST(1), items - 1, how_names, HOW_DOORS, slot);
    flags = how_given(aTHX_ "_stream", slot, (uint32_t)(count ? count : 1), &how);
    Newx(at, count + 1, const uint8_t *);
    SAVEFREEPV(at);
    for (i = 0; i < count; i++)
        at[i] = frame_at(aTHX_ "_stream", *av_fetch(list, i, 0), &how);
    vidfrm_bytes_begin(&sps, sps_room, sizeof sps_room);
    vidfrm_bytes_begin(&pps, pps_room, sizeof pps_room);
    (void)vidfrm_sps_write(&sps, &how, vidfrm_level(VIDFRM_SIDE_CODED(how.width) / 16, VIDFRM_SIDE_CODED(how.height) / 16,
                                                    how.rate_upper, how.rate_lower, 0));
    (void)vidfrm_pps_write(&pps, &how);
    code = vidfrm_encoder_make(&encoder, &how, flags);
    if (code != VIDFRM_OK)
        croak("_stream: %s", vidfrm_error_message(code));
    made = sv_2mortal(newSVpvn("\0\0\0\1", 4));
    sv_catpvn(made, (const char *)sps.at, sps.len);
    sv_catpvn(made, "\0\0\0\1", 4);
    sv_catpvn(made, (const char *)pps.at, pps.len);
    for (i = 0; i < count; i++) {
        const uint8_t *nal;
        size_t len;

        /* An encoder that was made refuses no frame of its own size. */
        (void)vidfrm_encoder_frame(encoder, at[i], &nal, &len);
        sv_catpvn(made, "\0\0\0\1", 4);
        sv_catpvn(made, (const char *)nal, len);
    }
    vidfrm_encoder_free(encoder);
    PUSHs(made);
    XSRETURN(1);

void
_file(path, frames, ...)
    SV *path
    SV *frames
  PREINIT:
    SV *slot[HOW_DOORS];
    AV *list;
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    vidfrm_written about;
    const uint8_t **at;
    const char *where;
    unsigned flags;
    SSize_t i, count;
    int code, why = 0;
  PPCODE:
    path  = bytes_of(aTHX_ path);
    list  = frames_given(aTHX_ "_file", frames);
    count = av_len(list) + 1;
    named_arguments(aTHX_ "_file", &ST(2), items - 2, how_names, HOW_DOORS, slot);
    flags = how_given(aTHX_ "_file", slot, (uint32_t)(count ? count : 1), &how);
    Newx(at, count + 1, const uint8_t *);
    SAVEFREEPV(at);
    for (i = 0; i < count; i++)
        at[i] = frame_at(aTHX_ "_file", *av_fetch(list, i, 0), &how);
    where = path_at(aTHX_ path);
    memset(&about, 0, sizeof about);
    code = where ? vidfrm_writer_begin(&writer, where, &how, flags, &why) : VIDFRM_E_ARGUMENT;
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
_coded(rgba, ...)
    SV *rgba
  PREINIT:
    SV *slot[HOW_DOORS];
    vidfrm_how how;
    vidfrm_encoder *encoder = NULL;
    vidfrm_planes p;
    const uint8_t *at, *nal;
    size_t len;
    unsigned flags;
    int code;
  PPCODE:
    rgba = bytes_of(aTHX_ rgba);
    named_arguments(aTHX_ "_coded", &ST(1), items - 1, how_names, HOW_DOORS, slot);
    flags = how_given(aTHX_ "_coded", slot, 1, &how);
    at = frame_at(aTHX_ "_coded", rgba, &how);
    memset(&p, 0, sizeof p);
    code = vidfrm_encoder_make(&encoder, &how, flags);
    if (code == VIDFRM_OK)
        code = vidfrm_encoder_frame(encoder, at, &nal, &len);
    if (code == VIDFRM_OK)
        code = vidfrm_planes_make(&p, how.width, how.height);
    if (code == VIDFRM_OK)
        code = vidfrm_encoder_shown(encoder, &p);
    vidfrm_encoder_free(encoder);
    if (code != VIDFRM_OK) {
        vidfrm_planes_free(&p);
        croak("_coded: %s", vidfrm_error_message(code));
    }
    EXTEND(SP, 5);
    mPUSHp((const char *)p.y, (STRLEN)p.width * p.height);
    mPUSHp((const char *)p.cb, (STRLEN)p.width * p.height / 4);
    mPUSHp((const char *)p.cr, (STRLEN)p.width * p.height / 4);
    mPUSHu((UV)len);
    /* How far the frame a decoder gives is from the one that went in: the
     * squares of the differences of every sample, summed. */
    {
        vidfrm_planes went;
        size_t i, samples = (size_t)p.width * p.height * 3 / 2;
        NV how_far = 0;

        code = vidfrm_planes_make(&went, how.width, how.height);
        if (code != VIDFRM_OK) {
            vidfrm_planes_free(&p);
            croak("_coded: %s", vidfrm_error_message(code));
        }
        vidfrm_planes_from_rgba(&went, at);
        for (i = 0; i < samples; i++) {
            int d = (int)went.y[i] - (int)p.y[i];

            how_far += (NV)(d * d);
        }
        vidfrm_planes_free(&went);
        mPUSHn(how_far);
    }
    vidfrm_planes_free(&p);
    XSRETURN(5);

void
_charges(...)
  PREINIT:
    static unsigned short measured[52];
    I32 i;
  PPCODE:
    if (items == 0) {
        vidfrm_choose_charges(NULL);
        XSRETURN_EMPTY;
    }
    if (items != 52)
        croak("_charges: 52 numbers, or none to put the table's back");
    for (i = 0; i < 52; i++)
        measured[i] = (unsigned short)SvUV(ST(i));
    vidfrm_choose_charges(measured);
    XSRETURN_EMPTY;

