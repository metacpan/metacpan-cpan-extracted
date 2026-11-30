void
_container_limits()
  PREINIT:
    const piclock_limits *limits;
  PPCODE:
    limits = piclock_container_limits();
    EXTEND(SP, 7);
    mPUSHu(limits->memory_min);
    mPUSHu(limits->memory_max);
    mPUSHu(limits->passes_min);
    mPUSHu(limits->passes_max);
    mPUSHu(limits->lanes_min);
    mPUSHu(limits->lanes_max);
    mPUSHu(limits->cells);
    XSRETURN(7);

void
_container_cost()
  PREINIT:
    piclock_cost cost;
  PPCODE:
    piclock_container_cost(&cost);
    EXTEND(SP, 3);
    mPUSHu(cost.memory_kib);
    mPUSHu(cost.passes);
    mPUSHu(cost.lanes);
    XSRETURN(3);

void
_random_script(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    const uint8_t *given;
  CODE:
    bytes = bytes_of(aTHX_ bytes);
    given = bytes_at(aTHX_ bytes, &len);
    piclock_set_random(NULL);
    free(script_bytes);
    script_bytes = (unsigned char *)malloc(len ? len : 1);
    if (!script_bytes)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    memcpy(script_bytes, given, len);
    script_len = len;
    script_at  = 0;
    piclock_set_random(scripted_random);

UV
_random_script_left()
  CODE:
    RETVAL = (UV)(script_len - script_at);
  OUTPUT:
    RETVAL

SV *
_unlock_key(...)
  PREINIT:
    static const named known[] = {
        { "purpose", 1 }, { "encoded", 1 }, { "passphrase", 1 }, { "image_hash", 1 },
        { "salt", 1 }, { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "bound", 1 }
    };
    SV *slot[9];
    const char *door = "_unlock_key";
    const uint8_t *purpose, *encoded, *hash, *salt, *passphrase = NULL, *bound = NULL;
    STRLEN purpose_len, encoded_len, passphrase_len = 0, bound_len = 0;
    piclock_cost cost;
    piclock_purpose what;
    uint8_t key[PICLOCK_KEY_BYTES];
    int code;
  CODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 9, slot);
    if (!slot[0] || !slot[1])
        croak("%s needs a purpose and the encoded clicks", door);
    cost.memory_kib = number_named(aTHX_ door, "memory", slot[5]);
    cost.passes     = number_named(aTHX_ door, "passes", slot[6]);
    cost.lanes      = number_named(aTHX_ door, "lanes", slot[7]);
    purpose = bytes_at(aTHX_ slot[0], &purpose_len);
    if (purpose_len == 9 && memcmp(purpose, "container", 9) == 0)
        what = PICLOCK_FOR_CONTAINER;
    else if (purpose_len == 8 && memcmp(purpose, "password", 8) == 0)
        what = PICLOCK_FOR_PASSWORD;
    else
        croak("%s: a purpose is container or password", door);
    hash = bytes_exactly(aTHX_ door, "image_hash", slot[3], PICLOCK_HASH_BYTES);
    salt = bytes_exactly(aTHX_ door, "salt", slot[4], PICLOCK_SALT_BYTES);
    if (slot[2])
        passphrase = bytes_at(aTHX_ slot[2], &passphrase_len);
    if (slot[8])
        bound = bytes_at(aTHX_ slot[8], &bound_len);
    encoded = bytes_at(aTHX_ slot[1], &encoded_len);
    code = piclock_unlock_key(what, encoded, encoded_len, passphrase, passphrase_len,
                              hash, salt, &cost, bound, bound_len, key);
    if (code != PICLOCK_OK)
        keys_refused(aTHX_ code, cost.memory_kib);
    RETVAL = newSVpvn((const char *)key, sizeof key);
    piclock_wipe(key, sizeof key);
  OUTPUT:
    RETVAL

SV *
_stream_key(master)
    SV *master
  PREINIT:
    const uint8_t *given;
    uint8_t key[PICLOCK_KEY_BYTES];
  CODE:
    master = bytes_of(aTHX_ master);
    given = bytes_exactly(aTHX_ "_stream_key", "the master key", master, PICLOCK_KEY_BYTES);
    piclock_stream_key(given, key);
    RETVAL = newSVpvn((const char *)key, sizeof key);
    piclock_wipe(key, sizeof key);
  OUTPUT:
    RETVAL

SV *
_header_build(...)
  PREINIT:
    static const named known[] = {
        { "image_hash", 1 }, { "clicks", 0 }, { "passphrase", 1 },
        { "radius", 0 }, { "width", 0 }, { "height", 0 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "limits", 0 },
        { "salt", 1 }, { "nonce", 1 }, { "prefix", 1 }, { "master", 1 }
    };
    SV *slot[14];
    const char *door = "_header_build", *wrong;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_secret secret;
    piclock_cost cost;
    piclock_limits given;
    const piclock_limits *limits;
    piclock_header_seed seed;
    uint8_t header[PICLOCK_HEADER_BYTES];
    const uint8_t *salt, *nonce, *prefix, *master;
    STRLEN salt_len = 0, nonce_len = 0, prefix_len = 0, master_len = 0;
    uint32_t radius, width, height;
    int code;
  CODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 14, slot);
    radius          = number_named(aTHX_ door, "radius", slot[3]);
    width           = number_named(aTHX_ door, "width", slot[4]);
    height          = number_named(aTHX_ door, "height", slot[5]);
    cost.memory_kib = number_named(aTHX_ door, "memory", slot[6]);
    cost.passes     = number_named(aTHX_ door, "passes", slot[7]);
    cost.lanes      = number_named(aTHX_ door, "lanes", slot[8]);
    limits = limits_from(aTHX_ door, slot[9], &given);
    wrong = secret_from(aTHX_ door, slot[1], held, &secret);
    /* From here no Perl code runs. */
    salt   = bytes_at_or_null(slot[10], &salt_len);
    nonce  = bytes_at_or_null(slot[11], &nonce_len);
    prefix = bytes_at_or_null(slot[12], &prefix_len);
    master = bytes_at_or_null(slot[13], &master_len);
    if (!wrong && ((slot[10] && !salt) || (slot[11] && !nonce) || (slot[12] && !prefix) || (slot[13] && !master)))
        wrong = changed_meanwhile;
    if (!wrong && (!salt || salt_len != PICLOCK_SALT_BYTES || !nonce || nonce_len != PICLOCK_NONCE_BYTES
                   || !prefix || prefix_len != PICLOCK_PREFIX_BYTES || !master || master_len != PICLOCK_KEY_BYTES))
        wrong = "_header_build takes a salt of 16 bytes, a nonce of 24, a prefix of 19 and a master of 32";
    if (!wrong)
        wrong = secret_at(slot[0], slot[2], &secret);
    if (wrong) {
        piclock_wipe(held, sizeof held);
        croak("%s: %s", door, wrong);
    }
    memcpy(seed.salt, salt, PICLOCK_SALT_BYTES);
    memcpy(seed.nonce, nonce, PICLOCK_NONCE_BYTES);
    memcpy(seed.prefix, prefix, PICLOCK_PREFIX_BYTES);
    memcpy(seed.master, master, PICLOCK_KEY_BYTES);
    code = piclock_header_build(&secret, radius, width, height, &cost, limits, &seed, header);
    piclock_wipe(held, sizeof held);
    piclock_wipe(&seed, sizeof seed);
    if (code != PICLOCK_OK)
        keys_refused(aTHX_ code, cost.memory_kib);
    RETVAL = newSVpvn((const char *)header, sizeof header);
  OUTPUT:
    RETVAL

void
_header_make(...)
  PREINIT:
    static const named known[] = {
        { "image_hash", 1 }, { "clicks", 0 }, { "passphrase", 1 },
        { "radius", 0 }, { "width", 0 }, { "height", 0 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "limits", 0 }
    };
    SV *slot[10];
    const char *door = "_header_make", *wrong;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_secret secret;
    piclock_cost cost;
    piclock_limits given;
    const piclock_limits *limits;
    uint8_t header[PICLOCK_HEADER_BYTES], master[PICLOCK_KEY_BYTES];
    uint32_t radius, width, height;
    int code;
  PPCODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 10, slot);
    radius          = number_named(aTHX_ door, "radius", slot[3]);
    width           = number_named(aTHX_ door, "width", slot[4]);
    height          = number_named(aTHX_ door, "height", slot[5]);
    cost.memory_kib = number_named(aTHX_ door, "memory", slot[6]);
    cost.passes     = number_named(aTHX_ door, "passes", slot[7]);
    cost.lanes      = number_named(aTHX_ door, "lanes", slot[8]);
    limits = limits_from(aTHX_ door, slot[9], &given);
    wrong = secret_from(aTHX_ door, slot[1], held, &secret);
    if (!wrong)
        wrong = secret_at(slot[0], slot[2], &secret);
    if (wrong) {
        piclock_wipe(held, sizeof held);
        croak("%s: %s", door, wrong);
    }
    code = piclock_header_make(&secret, radius, width, height, &cost, limits, header, master);
    piclock_wipe(held, sizeof held);
    if (code != PICLOCK_OK)
        keys_refused(aTHX_ code, cost.memory_kib);
    EXTEND(SP, 2);
    PUSHs(sv_2mortal(newSVpvn((const char *)header, sizeof header)));
    PUSHs(sv_2mortal(newSVpvn((const char *)master, sizeof master)));
    piclock_wipe(master, sizeof master);
    XSRETURN(2);

void
_header_read(header, ...)
    SV *header
  PREINIT:
    static const named known[] = { { "limits", 0 } };
    SV *slot[1];
    const char *door = "_header_read";
    const uint8_t *bytes;
    STRLEN len;
    piclock_limits given;
    const piclock_limits *limits;
    piclock_header_info info;
    int code;
  PPCODE:
    header = bytes_of(aTHX_ header);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 1, slot);
    limits = limits_from(aTHX_ door, slot[0], &given);
    bytes = bytes_at(aTHX_ header, &len);
    code = piclock_header_read(bytes, len, limits, &info);
    if (code != PICLOCK_OK)
        croak("%s", piclock_error_message(code));
    EXTEND(SP, 16);
    mPUSHp("passphrase", 10);
    mPUSHi(info.passphrase);
    mPUSHp("affordable", 10);
    mPUSHi(info.affordable);
    mPUSHp("memory", 6);
    mPUSHu(info.cost.memory_kib);
    mPUSHp("passes", 6);
    mPUSHu(info.cost.passes);
    mPUSHp("lanes", 5);
    mPUSHu(info.cost.lanes);
    mPUSHp("radius", 6);
    mPUSHu(info.radius);
    mPUSHp("count", 5);
    mPUSHu(info.count);
    mPUSHp("prefix", 6);
    mPUSHp((const char *)info.prefix, PICLOCK_PREFIX_BYTES);
    XSRETURN(16);

void
_header_open(header, ...)
    SV *header
  PREINIT:
    static const named known[] = {
        { "image_hash", 1 }, { "clicks", 0 }, { "passphrase", 1 }, { "longer", 0 }, { "limits", 0 }
    };
    SV *slot[5];
    const char *door = "_header_open", *wrong;
    const uint8_t *bytes;
    STRLEN len = 0;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_secret secret;
    piclock_limits given;
    const piclock_limits *limits;
    piclock_header_info info;
    uint8_t master[PICLOCK_KEY_BYTES], prefix[PICLOCK_PREFIX_BYTES];
    uint32_t longer;
    int code;
  PPCODE:
    header = bytes_of(aTHX_ header);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 5, slot);
    longer = number_named(aTHX_ door, "longer", slot[3]);
    limits = limits_from(aTHX_ door, slot[4], &given);
    wrong = secret_from(aTHX_ door, slot[1], held, &secret);
    /* From here no Perl code runs. */
    bytes = bytes_at_or_null(header, &len);
    if (!wrong && !bytes)
        wrong = changed_meanwhile;
    if (!wrong)
        wrong = secret_at(slot[0], slot[2], &secret);
    if (wrong) {
        piclock_wipe(held, sizeof held);
        croak("%s: %s", door, wrong);
    }
    code = piclock_header_open(bytes, len, &secret, longer, limits, master, prefix);
    piclock_wipe(held, sizeof held);
    if (code != PICLOCK_OK) {
        info.cost.memory_kib = 0;
        if (code == PICLOCK_E_MEMORY)
            (void)piclock_header_read(bytes, len, limits, &info);
        keys_refused(aTHX_ code, info.cost.memory_kib);
    }
    EXTEND(SP, 2);
    PUSHs(sv_2mortal(newSVpvn((const char *)master, sizeof master)));
    PUSHs(sv_2mortal(newSVpvn((const char *)prefix, sizeof prefix)));
    piclock_wipe(master, sizeof master);
    XSRETURN(2);

SV *
_header_rekey(header, ...)
    SV *header
  PREINIT:
    static const named known[] = {
        { "image_hash", 1 }, { "clicks", 0 }, { "passphrase", 1 }, { "longer", 0 }, { "limits", 0 },
        { "new_image_hash", 1 }, { "new_clicks", 0 }, { "new_passphrase", 1 },
        { "radius", 0 }, { "width", 0 }, { "height", 0 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }
    };
    SV *slot[14];
    const char *door = "_header_rekey", *wrong;
    const uint8_t *bytes;
    STRLEN len = 0;
    piclock_click held[PICLOCK_CLICKS_MAX + 1], held_new[PICLOCK_CLICKS_MAX + 1];
    piclock_secret secret, secret_new;
    piclock_cost cost;
    piclock_limits given;
    const piclock_limits *limits;
    piclock_header_info info;
    uint8_t made[PICLOCK_HEADER_BYTES];
    uint32_t longer, radius, width, height, wanted;
    int code;
  CODE:
    header = bytes_of(aTHX_ header);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 14, slot);
    longer          = number_named(aTHX_ door, "longer", slot[3]);
    limits          = limits_from(aTHX_ door, slot[4], &given);
    radius          = number_named(aTHX_ door, "radius", slot[8]);
    width           = number_named(aTHX_ door, "width", slot[9]);
    height          = number_named(aTHX_ door, "height", slot[10]);
    cost.memory_kib = number_named(aTHX_ door, "memory", slot[11]);
    cost.passes     = number_named(aTHX_ door, "passes", slot[12]);
    cost.lanes      = number_named(aTHX_ door, "lanes", slot[13]);
    wrong = secret_from(aTHX_ door, slot[1], held, &secret);
    if (wrong)
        croak("%s: %s", door, wrong);
    if (!slot[6]) {
        piclock_wipe(held, sizeof held);
        croak("%s needs new_clicks", door);
    }
    secret_new.clicks = held_new;
    wrong = clicks_read(aTHX_ slot[6], held_new, &secret_new.count);
    /* From here no Perl code runs. */
    bytes = bytes_at_or_null(header, &len);
    if (!wrong && !bytes)
        wrong = changed_meanwhile;
    if (!wrong)
        wrong = secret_at(slot[0], slot[2], &secret);
    if (!wrong)
        wrong = secret_at(slot[5], slot[7], &secret_new);
    if (wrong) {
        piclock_wipe(held, sizeof held);
        piclock_wipe(held_new, sizeof held_new);
        croak("%s: %s", door, wrong);
    }
    code = piclock_header_rekey(bytes, len, &secret, longer, limits, &secret_new,
                                radius, width, height, &cost, made);
    piclock_wipe(held, sizeof held);
    piclock_wipe(held_new, sizeof held_new);
    if (code != PICLOCK_OK) {
        /* Either derivation may be the one that could not get its memory.
         * The larger of the two amounts is the one to name. */
        wanted = cost.memory_kib;
        if (code == PICLOCK_E_MEMORY && piclock_header_read(bytes, len, limits, &info) == PICLOCK_OK
            && info.cost.memory_kib > wanted)
            wanted = info.cost.memory_kib;
        keys_refused(aTHX_ code, wanted);
    }
    RETVAL = newSVpvn((const char *)made, sizeof made);
  OUTPUT:
    RETVAL
