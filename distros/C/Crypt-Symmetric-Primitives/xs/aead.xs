SV *
seal(key, nonce, plaintext, ...)
    SV *key
    SV *nonce
    SV *plaintext
  PREINIT:
    STRLEN keylen, noncelen, len, adlen = 0;
    const uint8_t *k, *n, *in, *ad = NULL;
    SV *bound = NULL;
    uint8_t *out;
    int code;
  CODE:
    if (items > 4)
        croak("Usage: Crypt::Symmetric::Primitives::seal(key, nonce, plaintext, data)");
    key       = bytes_of(aTHX_ key);
    nonce     = bytes_of(aTHX_ nonce);
    plaintext = bytes_of(aTHX_ plaintext);
    if (items > 3) {
        bound = settled(aTHX_ ST(3));
        bound = SvOK(bound) ? bytes_of(aTHX_ bound) : NULL;
    }
    k = bytes_at(aTHX_ key, &keylen);
    if (keylen != SYMPRIM_AEAD_KEY)
        croak("a seal key is 32 bytes");
    n = bytes_at(aTHX_ nonce, &noncelen);
    if (noncelen != SYMPRIM_AEAD_NONCE)
        croak("a seal nonce is 24 bytes");
    if (bound)
        ad = bytes_at(aTHX_ bound, &adlen);
    in = bytes_at(aTHX_ plaintext, &len);
    RETVAL = newSV(len + SYMPRIM_AEAD_TAG);
    SvPOK_only(RETVAL);
    out = (uint8_t *)SvPVX(RETVAL);
    code = symprim_aead_seal(out, out + len, in, len, ad, adlen, n, k);
    engine_agreed(aTHX_ code, RETVAL, NULL, 0);
    out[len + SYMPRIM_AEAD_TAG] = '\0';
    SvCUR_set(RETVAL, len + SYMPRIM_AEAD_TAG);
  OUTPUT:
    RETVAL

SV *
open_sealed(key, nonce, sealed, ...)
    SV *key
    SV *nonce
    SV *sealed
  PREINIT:
    STRLEN keylen, noncelen, len, adlen = 0;
    const uint8_t *k, *n, *in, *ad = NULL;
    SV *bound = NULL;
    uint8_t *out;
    int code;
  CODE:
    if (items > 4)
        croak("Usage: Crypt::Symmetric::Primitives::open_sealed(key, nonce, sealed, data)");
    key    = bytes_of(aTHX_ key);
    nonce  = bytes_of(aTHX_ nonce);
    sealed = bytes_of(aTHX_ sealed);
    if (items > 3) {
        bound = settled(aTHX_ ST(3));
        bound = SvOK(bound) ? bytes_of(aTHX_ bound) : NULL;
    }
    k = bytes_at(aTHX_ key, &keylen);
    if (keylen != SYMPRIM_AEAD_KEY)
        croak("a seal key is 32 bytes");
    n = bytes_at(aTHX_ nonce, &noncelen);
    if (noncelen != SYMPRIM_AEAD_NONCE)
        croak("a seal nonce is 24 bytes");
    if (bound)
        ad = bytes_at(aTHX_ bound, &adlen);
    in = bytes_at(aTHX_ sealed, &len);
    if (len < SYMPRIM_AEAD_TAG) {
        RETVAL = &PL_sv_undef;
    } else {
        len -= SYMPRIM_AEAD_TAG;
        RETVAL = newSV(len ? len : 1);
        SvPOK_only(RETVAL);
        out = (uint8_t *)SvPVX(RETVAL);
        code = symprim_aead_open(out, in, len, in + len, ad, adlen, n, k);
        if (code == SYMPRIM_E_AUTH) {
            SvREFCNT_dec(RETVAL);
            RETVAL = &PL_sv_undef;
        } else {
            engine_agreed(aTHX_ code, RETVAL, NULL, 0);
            out[len] = '\0';
            SvCUR_set(RETVAL, len);
        }
    }
    if (RETVAL == &PL_sv_undef)
        SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

SV *
_chacha20(key, nonce, counter, data)
    SV *key
    SV *nonce
    SV *counter
    SV *data
  PREINIT:
    STRLEN keylen, noncelen, len;
    const uint8_t *k, *n, *in;
    uint32_t start;
    int code;
  CODE:
    key   = bytes_of(aTHX_ key);
    nonce = bytes_of(aTHX_ nonce);
    data  = bytes_of(aTHX_ data);
    start = number_between(aTHX_ "_chacha20", "the counter", settled(aTHX_ counter), 0, 0xFFFFFFFFUL);
    k  = bytes_at(aTHX_ key, &keylen);
    n  = bytes_at(aTHX_ nonce, &noncelen);
    in = bytes_at(aTHX_ data, &len);
    if (keylen != 32 || noncelen != 12)
        croak("_chacha20 takes a 32 byte key and a 12 byte nonce");
    RETVAL = newSV(len ? len : 1);
    SvPOK_only(RETVAL);
    code = symprim_chacha20((uint8_t *)SvPVX(RETVAL), in, len, k, n, start);
    if (code != SYMPRIM_OK) {
        SvREFCNT_dec(RETVAL);
        croak("%s", symprim_error_message(code));
    }
    SvPVX(RETVAL)[len] = '\0';
    SvCUR_set(RETVAL, len);
  OUTPUT:
    RETVAL

SV *
_hchacha20(key, nonce)
    SV *key
    SV *nonce
  PREINIT:
    STRLEN keylen, noncelen;
    const uint8_t *k, *n;
    uint8_t out[32];
  CODE:
    key   = bytes_of(aTHX_ key);
    nonce = bytes_of(aTHX_ nonce);
    k = bytes_at(aTHX_ key, &keylen);
    n = bytes_at(aTHX_ nonce, &noncelen);
    if (keylen != 32 || noncelen != 16)
        croak("_hchacha20 takes a 32 byte key and a 16 byte nonce");
    symprim_hchacha20(out, k, n);
    RETVAL = newSVpvn((const char *)out, sizeof out);
    symprim_wipe(out, sizeof out);
  OUTPUT:
    RETVAL

SV *
_poly1305(key, ...)
    SV *key
  PREINIT:
    STRLEN keylen, len;
    const uint8_t *k, *in;
    symprim_poly1305_state s;
    uint8_t tag[16];
    int i;
  CODE:
    /* Every piece is read before the key is taken up, so nothing that holds
     * the key is in hand when a piece cannot be read. */
    key = bytes_of(aTHX_ key);
    for (i = 1; i < items; i++)
        ST(i) = bytes_of(aTHX_ ST(i));
    k = bytes_at(aTHX_ key, &keylen);
    if (keylen != 32)
        croak("_poly1305 takes a 32 byte key");
    symprim_poly1305_init(&s, k);
    for (i = 1; i < items; i++) {
        in = bytes_at_or_null(ST(i), &len);
        if (!in) {
            symprim_wipe(&s, sizeof s);
            croak("an argument was changed while the others were being read");
        }
        symprim_poly1305_update(&s, in, len);
    }
    symprim_poly1305_final(&s, tag);
    symprim_wipe(&s, sizeof s);
    RETVAL = newSVpvn((const char *)tag, sizeof tag);
  OUTPUT:
    RETVAL

SV *
_chacha20poly1305(key, nonce, plaintext, data)
    SV *key
    SV *nonce
    SV *plaintext
    SV *data
  PREINIT:
    STRLEN keylen, noncelen, len, adlen;
    const uint8_t *k, *n, *in, *ad;
    uint8_t *out;
  CODE:
    key       = bytes_of(aTHX_ key);
    nonce     = bytes_of(aTHX_ nonce);
    plaintext = bytes_of(aTHX_ plaintext);
    data      = bytes_of(aTHX_ data);
    k  = bytes_at(aTHX_ key, &keylen);
    n  = bytes_at(aTHX_ nonce, &noncelen);
    ad = bytes_at(aTHX_ data, &adlen);
    in = bytes_at(aTHX_ plaintext, &len);
    if (keylen != 32 || noncelen != 12)
        croak("_chacha20poly1305 takes a 32 byte key and a 12 byte nonce");
    RETVAL = newSV(len + 16);
    SvPOK_only(RETVAL);
    out = (uint8_t *)SvPVX(RETVAL);
    symprim_chacha20poly1305_seal(out, out + len, in, len, ad, adlen, n, k);
    out[len + 16] = '\0';
    SvCUR_set(RETVAL, len + 16);
  OUTPUT:
    RETVAL
