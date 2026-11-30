SV *
blake2b(data, ...)
    SV *data
  PREINIT:
    STRLEN len, keylen = 0;
    const uint8_t *in, *key = NULL;
    uint32_t bytes = SYMPRIM_BLAKE2B_MAX;
    SV *wanted = NULL, *keyed = NULL;
    int code;
  CODE:
    if (items > 3)
        croak("Usage: Crypt::Symmetric::Primitives::blake2b(data, bytes, key)");
    data = bytes_of(aTHX_ data);
    if (items > 1)
        wanted = settled(aTHX_ ST(1));
    if (items > 2)
        keyed = settled(aTHX_ ST(2));
    if (wanted && SvOK(wanted))
        bytes = number_named(aTHX_ "blake2b", "the length", wanted);
    if (bytes < 1 || bytes > SYMPRIM_BLAKE2B_MAX)
        croak("blake2b gives 1 to 64 bytes");
    keyed = keyed && SvOK(keyed) ? bytes_of(aTHX_ keyed) : NULL;
    if (keyed) {
        key = bytes_at(aTHX_ keyed, &keylen);
        if (keylen > SYMPRIM_BLAKE2B_KEY_MAX)
            croak("a blake2b key is at most 64 bytes");
    }
    in = bytes_at(aTHX_ data, &len);
    RETVAL = newSV(bytes);
    SvPOK_only(RETVAL);
    code = symprim_blake2b(SvPVX(RETVAL), bytes, in, len, key, keylen);
    engine_agreed(aTHX_ code, RETVAL, NULL, 0);
    SvPVX(RETVAL)[bytes] = '\0';
    SvCUR_set(RETVAL, bytes);
  OUTPUT:
    RETVAL

SV *
_blake2b_long(data, bytes)
    SV *data
    SV *bytes
  PREINIT:
    STRLEN len;
    const uint8_t *in;
    uint32_t want;
    int code;
  CODE:
    data = bytes_of(aTHX_ data);
    want = number_named(aTHX_ "_blake2b_long", "the length", settled(aTHX_ bytes));
    /* No bytes at all is the engine's to refuse: this door is how a test
     * sees that it does. */
    if (want > 1024 * 1024)
        croak("_blake2b_long gives at most 1 MiB");
    in = bytes_at(aTHX_ data, &len);
    RETVAL = newSV(want ? want : 1);
    SvPOK_only(RETVAL);
    code = symprim_blake2b_long(SvPVX(RETVAL), want, in, len);
    if (code != SYMPRIM_OK) {
        SvREFCNT_dec(RETVAL);
        croak("%s", symprim_error_message(code));
    }
    SvPVX(RETVAL)[want] = '\0';
    SvCUR_set(RETVAL, want);
  OUTPUT:
    RETVAL

SV *
_blake2b_from_counter(data, low, high)
    SV *data
    SV *low
    SV *high
  PREINIT:
    STRLEN len, lowlen, highlen;
    const uint8_t *in, *lo, *hi;
    symprim_blake2b_state s;
    int i;
  CODE:
    data = bytes_of(aTHX_ data);
    low  = bytes_of(aTHX_ low);
    high = bytes_of(aTHX_ high);
    in = bytes_at(aTHX_ data, &len);
    lo = bytes_at(aTHX_ low, &lowlen);
    hi = bytes_at(aTHX_ high, &highlen);
    if (lowlen != 8 || highlen != 8)
        croak("_blake2b_from_counter takes two 8 byte halves");
    symprim_blake2b_init(&s, SYMPRIM_BLAKE2B_MAX, NULL, 0, NULL, NULL);
    for (i = 7; i >= 0; i--) {
        s.t[0] = (s.t[0] << 8) | lo[i];
        s.t[1] = (s.t[1] << 8) | hi[i];
    }
    symprim_blake2b_update(&s, in, len);
    RETVAL = newSV(SYMPRIM_BLAKE2B_MAX);
    SvPOK_only(RETVAL);
    symprim_blake2b_final(&s, SvPVX(RETVAL));
    SvPVX(RETVAL)[SYMPRIM_BLAKE2B_MAX] = '\0';
    SvCUR_set(RETVAL, SYMPRIM_BLAKE2B_MAX);
  OUTPUT:
    RETVAL

MODULE = Crypt::Symmetric::Primitives  PACKAGE = Crypt::Symmetric::Primitives::BLAKE2b

SV *
new(class, ...)
    SV *class
  PREINIT:
    static const named known[] = {
        { "bytes", 0 }, { "key", 1 }, { "salt", 1 }, { "personal", 1 }
    };
    SV *slot[4];
    const char *door = "Crypt::Symmetric::Primitives::BLAKE2b->new";
    uint32_t bytes = SYMPRIM_BLAKE2B_MAX;
    STRLEN keylen = 0, len;
    const uint8_t *key = NULL, *value;
    uint8_t salt[SYMPRIM_BLAKE2B_SALT], personal[SYMPRIM_BLAKE2B_PERSONAL];
    symprim_blake2b_state made, *state;
    HV *stash;
    SV *object;
    int code;
  CODE:
    class = settled(aTHX_ class);
    if (SvROK(class))
        croak("%s is called on the class", door);
    class = bytes_of(aTHX_ class);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 4, slot);
    if (slot[0])
        bytes = number_named(aTHX_ door, "bytes", slot[0]);
    stash = gv_stashsv(class, 0);
    if (!stash || !sv_derived_from(class, "Crypt::Symmetric::Primitives::BLAKE2b"))
        croak("%s is called on the class", door);
    if (bytes < 1 || bytes > SYMPRIM_BLAKE2B_MAX)
        croak("blake2b gives 1 to 64 bytes");
    memset(salt, 0, sizeof salt);
    memset(personal, 0, sizeof personal);
    if (slot[1]) {
        key = bytes_at(aTHX_ slot[1], &keylen);
        if (keylen > SYMPRIM_BLAKE2B_KEY_MAX)
            croak("a blake2b key is at most 64 bytes");
    }
    if (slot[2]) {
        value = bytes_at(aTHX_ slot[2], &len);
        if (len > sizeof salt)
            croak("a blake2b salt is at most 16 bytes");
        memcpy(salt, value, len);
    }
    if (slot[3]) {
        value = bytes_at(aTHX_ slot[3], &len);
        if (len > sizeof personal)
            croak("a blake2b personalisation is at most 16 bytes");
        memcpy(personal, value, len);
    }
    code = symprim_blake2b_init(&made, bytes, key, keylen, salt, personal);
    engine_agreed(aTHX_ code, NULL, &made, sizeof made);
    Newx(state, 1, symprim_blake2b_state);
    Copy(&made, state, 1, symprim_blake2b_state);
    symprim_wipe(&made, sizeof made);
    object = newSV(0);
    blake2b_attach(aTHX_ object, state);
    RETVAL = sv_bless(newRV_noinc(object), stash);
  OUTPUT:
    RETVAL

void
add(self, ...)
    SV *self
  PREINIT:
    symprim_blake2b_state *s;
    STRLEN len;
    const uint8_t *in;
    int i;
  PPCODE:
    /* Every piece is read before the first is hashed, so a piece that
     * cannot be read leaves the object as it was. */
    self = settled(aTHX_ self);
    for (i = 1; i < items; i++)
        ST(i) = bytes_of(aTHX_ ST(i));
    s = blake2b_state(aTHX_ self);
    for (i = 1; i < items; i++) {
        in = bytes_at(aTHX_ ST(i), &len);
        symprim_blake2b_update(s, in, len);
    }
    XSRETURN(1);

SV *
digest(self)
    SV *self
  ALIAS:
    hexdigest = 1
  PREINIT:
    symprim_blake2b_state copy;
    uint8_t out[SYMPRIM_BLAKE2B_MAX];
    char hex[2 * SYMPRIM_BLAKE2B_MAX];
    size_t bytes, i;
  CODE:
    self = settled(aTHX_ self);
    copy = *blake2b_state(aTHX_ self);
    bytes = copy.outlen;
    symprim_blake2b_final(&copy, out);
    if (ix) {
        for (i = 0; i < bytes; i++) {
            hex[2 * i]     = "0123456789abcdef"[out[i] >> 4];
            hex[2 * i + 1] = "0123456789abcdef"[out[i] & 15];
        }
        RETVAL = newSVpvn(hex, 2 * bytes);
    } else {
        RETVAL = newSVpvn((const char *)out, bytes);
    }
    symprim_wipe(out, sizeof out);
    symprim_wipe(hex, sizeof hex);
  OUTPUT:
    RETVAL

MODULE = Crypt::Symmetric::Primitives  PACKAGE = Crypt::Symmetric::Primitives
