SV *
compress(data)
    SV *data
  PREINIT:
    STRLEN len;
    const uint8_t *in;
    size_t cap, written;
  CODE:
    data = bytes_of(aTHX_ data);
    in = bytes_at(aTHX_ data, &len);
    cap = piclock_lz4_bound(len);
    if (!cap)
        croak("compress takes at most 2113929216 bytes");
    RETVAL = newSV(cap);
    SvPOK_only(RETVAL);
    written = piclock_lz4_compress(in, len, (uint8_t *)SvPVX(RETVAL), cap);
    if (!written) {
        SvREFCNT_dec(RETVAL);
        croak("%s", piclock_error_message(PICLOCK_E_ARGUMENT));
    }
    SvPVX(RETVAL)[written] = '\0';
    SvCUR_set(RETVAL, written);
    SvPV_shrink_to_cur(RETVAL);
  OUTPUT:
    RETVAL

SV *
decompress(data, length)
    SV *data
    SV *length
  PREINIT:
    STRLEN len;
    const uint8_t *in;
    NV asked;
    UV want;
  CODE:
    data   = bytes_of(aTHX_ data);
    length = settled(aTHX_ length);
    if (!SvOK(length) || SvROK(length) || !looks_like_number(length))
        croak("decompress needs the length the block decodes to");
    asked = SvNV(length);
    if (!(asked >= 0) || asked != Perl_floor(asked))
        croak("decompress needs the length the block decodes to");
    in = bytes_at(aTHX_ data, &len);
    RETVAL = &PL_sv_undef;
    if (asked <= (NV)PICLOCK_LZ4_MAX_INPUT) {
        want = (UV)asked;
        /* A length no block of this size can reach is refused before any
         * memory is asked for. */
        if (piclock_lz4_plausible(len, (size_t)want)) {
            RETVAL = newSV(want ? want : 1);
            SvPOK_only(RETVAL);
            if (piclock_lz4_decompress(in, len, (uint8_t *)SvPVX(RETVAL), (size_t)want) == PICLOCK_OK) {
                SvPVX(RETVAL)[want] = '\0';
                SvCUR_set(RETVAL, want);
            } else {
                SvREFCNT_dec(RETVAL);
                RETVAL = &PL_sv_undef;
            }
        }
    }
    if (RETVAL == &PL_sv_undef)
        SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

SV *
_lz4_plausible(len, out_len)
    SV *len
    SV *out_len
  PREINIT:
    uint32_t block, whole;
  CODE:
    /* A length past 32 bits becomes the largest 32 bit number, which is
     * past the longest input there is, so nothing is cut down to fit. */
    block = number_named(aTHX_ "_lz4_plausible", "a length", settled(aTHX_ len));
    whole = number_named(aTHX_ "_lz4_plausible", "a length", settled(aTHX_ out_len));
    RETVAL = piclock_lz4_plausible((size_t)block, (size_t)whole) ? &PL_sv_yes : &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

UV
_lz4_bound(len)
    SV *len
  CODE:
    RETVAL = (UV)piclock_lz4_bound((size_t)number_named(aTHX_ "_lz4_bound", "a length", settled(aTHX_ len)));
  OUTPUT:
    RETVAL

SV *
_lz4_compress_into(data, cap)
    SV *data
    SV *cap
  PREINIT:
    STRLEN len;
    const uint8_t *in;
    uint8_t *out;
    uint32_t room;
    size_t written;
  CODE:
    data = bytes_of(aTHX_ data);
    room = number_between(aTHX_ "_lz4_compress_into", "the room", settled(aTHX_ cap), 0, 16 * 1024 * 1024);
    in = bytes_at(aTHX_ data, &len);
    out = (uint8_t *)piclock_malloc(room ? room : 1);
    if (!out)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    written = piclock_lz4_compress(in, len, out, (size_t)room);
    RETVAL = written ? newSVpvn((const char *)out, written) : &PL_sv_undef;
    piclock_free(out);
    if (RETVAL == &PL_sv_undef)
        SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL
