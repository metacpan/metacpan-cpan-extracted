NV
_padme(length)
    SV *length
  PREINIT:
    int64_t value;
  CODE:
    length = settled(aTHX_ length);
    if (!whole_number(aTHX_ length, &value) || value < 0)
        croak("_padme takes a whole number that is not negative");
    RETVAL = (NV)piclock_padme((uint64_t)value);
  OUTPUT:
    RETVAL

void
_stream_seal(key, prefix, plain, ...)
    SV *key
    SV *prefix
    SV *plain
  PREINIT:
    static const named known[] = { { "piece", 0 }, { "first", 0 } };
    SV *slot[2];
    const char *door = "_stream_seal", *said;
    const uint8_t *k, *p, *bytes;
    STRLEN len, at, take = 0;
    uint32_t piece = 0, first = 0;
    piclock_stream_writer *w;
    byte_buffer made;
    int code;
  PPCODE:
    /* FOR TESTS: the key and the prefix are the caller's, and one pair must
     * seal one stream. */
    key    = bytes_of(aTHX_ key);
    prefix = bytes_of(aTHX_ prefix);
    plain  = bytes_of(aTHX_ plain);
    named_arguments(aTHX_ door, &ST(3), items - 3, known, 2, slot);
    if (slot[0])
        piece = number_between(aTHX_ door, "the size of a piece", slot[0], 1, 16777216);
    if (slot[1])
        first = number_between(aTHX_ door, "the number of the first chunk", slot[1], 0, PICLOCK_CHUNK_TOP);
    /* From here no Perl code runs. */
    k     = bytes_exactly(aTHX_ door, "the key", key, PICLOCK_KEY_BYTES);
    p     = bytes_exactly(aTHX_ door, "the prefix", prefix, PICLOCK_PREFIX_BYTES);
    bytes = bytes_at(aTHX_ plain, &len);
    w = (piclock_stream_writer *)malloc(sizeof *w);
    if (!w)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    memset(&made, 0, sizeof made);
    code = piclock_stream_writer_begin(w, k, p, bytes_append, &made);
    if (code == PICLOCK_OK) {
        piclock_stream_writer_start_at(w, first);
        for (at = 0; code == PICLOCK_OK && at < len; at += take) {
            take = piece && piece < len - at ? piece : len - at;
            code = piclock_stream_writer_feed(w, bytes + at, take);
        }
        if (code == PICLOCK_OK)
            code = piclock_stream_writer_end(w);
    }
    piclock_stream_writer_free(w);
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

void
_stream_open(key, prefix, sealed, ...)
    SV *key
    SV *prefix
    SV *sealed
  PREINIT:
    static const named known[] = { { "piece", 0 }, { "first", 0 } };
    SV *slot[2];
    const char *door = "_stream_open", *said;
    const uint8_t *k, *p, *bytes;
    STRLEN len, at, take = 0;
    uint32_t piece = 0, first = 0;
    piclock_stream_reader *r;
    byte_buffer made;
    uint64_t chunk = 0;
    int code;
  PPCODE:
    key    = bytes_of(aTHX_ key);
    prefix = bytes_of(aTHX_ prefix);
    sealed = bytes_of(aTHX_ sealed);
    named_arguments(aTHX_ door, &ST(3), items - 3, known, 2, slot);
    if (slot[0])
        piece = number_between(aTHX_ door, "the size of a piece", slot[0], 1, 16777216);
    if (slot[1])
        first = number_between(aTHX_ door, "the number of the first chunk", slot[1], 0, PICLOCK_CHUNK_TOP);
    /* From here no Perl code runs. */
    k     = bytes_exactly(aTHX_ door, "the key", key, PICLOCK_KEY_BYTES);
    p     = bytes_exactly(aTHX_ door, "the prefix", prefix, PICLOCK_PREFIX_BYTES);
    bytes = bytes_at(aTHX_ sealed, &len);
    r = (piclock_stream_reader *)malloc(sizeof *r);
    if (!r)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    memset(&made, 0, sizeof made);
    code = piclock_stream_reader_begin(r, k, p, bytes_append, &made);
    if (code == PICLOCK_OK) {
        piclock_stream_reader_start_at(r, first);
        for (at = 0; code == PICLOCK_OK && at < len; at += take) {
            take = piece && piece < len - at ? piece : len - at;
            code = piclock_stream_reader_feed(r, bytes + at, take);
        }
        if (code == PICLOCK_OK)
            code = piclock_stream_reader_end(r);
        chunk = piclock_stream_reader_chunk(r);
    }
    piclock_stream_reader_free(r);
    free(r);
    /* What was handed on before a refusal is given back with the refusal:
     * a test has to see that it is no more than it should be. */
    said = piclock_error_message(code);
    EXTEND(SP, 3);
    mPUSHp(said, strlen(said));
    mPUSHp(made.bytes ? (const char *)made.bytes : "", made.len);
    mPUSHn((NV)chunk);
    if (made.bytes) {
        piclock_wipe(made.bytes, made.len);
        free(made.bytes);
    }
    XSRETURN(3);
