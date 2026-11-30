void
picture(...)
  PREINIT:
    static const named known[] = { { "image", 1 }, { "image_bytes", 1 } };
    SV *slot[2];
    const char *door = "picture", *name;
    piclock_image_reader reader;
    piclock_image_info info;
    STRLEN len;
    const uint8_t *given;
    uint8_t hash[PICLOCK_HASH_BYTES];
    int code, why;
  PPCODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 2, slot);
    if ((slot[0] != NULL) + (slot[1] != NULL) != 1)
        croak("%s takes one of image and image_bytes", door);
    given = bytes_at(aTHX_ slot[0] ? slot[0] : slot[1], &len);
    if (slot[1]) {
        piclock_image_begin(&reader);
        piclock_image_feed(&reader, given, len);
        code = piclock_image_end(&reader, hash, &info);
    } else {
        if (strlen((const char *)given) != len)
            croak("%s: a path may not hold a zero byte", door);
        code = piclock_image_file((const char *)given, hash, &info);
        if (code == PICLOCK_E_FILE) {
            why = errno;
            croak("cannot read %s: %s", (const char *)given, Strerror(why));
        }
        if (code == PICLOCK_E_MEMORY)
            croak("%s", piclock_error_message(code));
    }
    name = piclock_image_format_name(info.format);
    EXTEND(SP, 10);
    mPUSHp("image_hash", 10);
    PUSHs(sv_2mortal(newSVpvn((const char *)hash, sizeof hash)));
    mPUSHp("width", 5);
    mPUSHu(info.width);
    mPUSHp("height", 6);
    mPUSHu(info.height);
    mPUSHp("format", 6);
    mPUSHp(name, strlen(name));
    mPUSHp("orientation", 11);
    mPUSHi(info.orientation);
    piclock_wipe(hash, sizeof hash);
    XSRETURN(10);

SV *
generate_password(...)
  PREINIT:
    static const named known[] = {
        { "image", 1 }, { "image_bytes", 1 }, { "image_hash", 1 },
        { "width", 0 }, { "height", 0 }, { "clicks", 0 }, { "radius", 0 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }
    };
    SV *slot[10];
    const char *door = "generate_password", *wrong;
    picture shown;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_cost cost;
    char stored[PICLOCK_PASSWORD_MAX + 1];
    uint32_t radius = 0, width = 0, height = 0;
    size_t count, len = 0;
    int code, sized;
  CODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 10, slot);
    picture_named(aTHX_ door, slot[0], slot[1], slot[2]);
    password_cost_from(aTHX_ door, slot[7], slot[8], slot[9], &cost);
    sized = measures_named(aTHX_ door, slot[3], slot[4], slot[2], &width, &height);
    if (slot[6])
        radius = number_named(aTHX_ door, "radius", slot[6]);
    if (!slot[5])
        croak("%s needs clicks", door);
    wrong = clicks_given(aTHX_ slot[5], held, &count);
    if (wrong)
        croak("%s", wrong);
    /* From here no Perl code runs. */
    picture_from(aTHX_ door, slot[0], slot[1], slot[2], held, &shown);
    wrong = picture_sized(&shown, sized, &width, &height);
    if (wrong) {
        piclock_wipe(held, sizeof held);
        piclock_wipe(&shown, sizeof shown);
        croak("%s: %s", door, wrong);
    }
    if (!slot[6])
        radius = piclock_clicks_default_radius(width, height);
    code = piclock_password_generate(shown.hash, held, count, radius, width, height, &cost, NULL, stored, &len);
    piclock_wipe(held, sizeof held);
    piclock_wipe(&shown, sizeof shown);
    if (code == PICLOCK_E_ARGUMENT)
        croak("%s: the radius is one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841 and 29524, and sixteen cells of it must fit along the longer side of the image", door);
    if (code != PICLOCK_OK)
        keys_refused(aTHX_ code, cost.memory_kib);
    RETVAL = newSVpvn(stored, len);
  OUTPUT:
    RETVAL

SV *
validate_password(stored, ...)
    SV *stored
  PREINIT:
    static const named known[] = {
        { "image", 1 }, { "image_bytes", 1 }, { "image_hash", 1 }, { "clicks", 0 },
        { "width", 0 }, { "height", 0 }
    };
    SV *slot[6];
    const char *door = "validate_password", *text, *fault = NULL;
    STRLEN len = 0;
    picture shown;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_password_info info;
    uint32_t width = 0, height = 0;
    size_t count;
    int code, sized;
  CODE:
    stored = settled(aTHX_ stored);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 6, slot);
    picture_named(aTHX_ door, slot[0], slot[1], slot[2]);
    sized = measures_named(aTHX_ door, slot[4], slot[5], slot[2], &width, &height);
    (void)clicks_given(aTHX_ slot[3], held, &count);
    /* From here no Perl code runs, and a user can be the cause of what
     * goes wrong: the answer for all of it is false. What is cheap and
     * public is looked at first, so a stored value that is not one costs no
     * file and no derivation.
     *
     * Clicks that are not clicks are no clicks at all: a number of them
     * that no string holds. The engine spends its derivation on that and
     * matches nothing, as it does for any wrong number. An answer that came
     * at once would tell whoever sent them that the account is there, since
     * for one that is not the caller runs dummy_validate, which takes its
     * time. */
    text = SvPOK(stored) && !SvROK(stored) ? SvPVX_const(stored) : NULL;
    if (text)
        len = SvCUR(stored);
    code = piclock_password_read(text, len, NULL, &info);
    if (code == PICLOCK_OK) {
        picture_from(aTHX_ door, slot[0], slot[1], slot[2], held, &shown);
        fault = picture_sized(&shown, sized, &width, &height);
        if (!fault)
            code = piclock_password_validate(text, len, shown.hash, held, count,
                                             width > height ? width : height, NULL);
        piclock_wipe(&shown, sizeof shown);
    }
    piclock_wipe(held, sizeof held);
    if (fault)
        croak("%s: %s", door, fault);
    if (code == PICLOCK_E_MEMORY)
        keys_refused(aTHX_ code, info.cost.memory_kib);
    RETVAL = code == PICLOCK_OK ? &PL_sv_yes : &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

SV *
needs_rehash(stored, ...)
    SV *stored
  PREINIT:
    static const named known[] = { { "memory", 0 }, { "passes", 0 }, { "lanes", 0 } };
    SV *slot[3];
    const char *door = "needs_rehash", *text;
    STRLEN len = 0;
    piclock_cost wanted;
  CODE:
    stored = settled(aTHX_ stored);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 3, slot);
    password_cost_from(aTHX_ door, slot[0], slot[1], slot[2], &wanted);
    text = SvPOK(stored) && !SvROK(stored) ? SvPVX_const(stored) : NULL;
    if (text)
        len = SvCUR(stored);
    RETVAL = piclock_password_stale(text, len, &wanted, NULL) ? &PL_sv_yes : &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

SV *
rehash_password(stored, ...)
    SV *stored
  PREINIT:
    static const named known[] = {
        { "image", 1 }, { "image_bytes", 1 }, { "image_hash", 1 }, { "clicks", 0 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "width", 0 }, { "height", 0 }
    };
    SV *slot[9];
    const char *door = "rehash_password", *text, *fault = NULL;
    STRLEN len = 0;
    picture shown;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_password_info info;
    piclock_cost cost;
    char made[PICLOCK_PASSWORD_MAX + 1];
    size_t count, made_len = 0;
    uint32_t wanted, width = 0, height = 0;
    int code, sized;
  CODE:
    stored = settled(aTHX_ stored);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 9, slot);
    picture_named(aTHX_ door, slot[0], slot[1], slot[2]);
    password_cost_from(aTHX_ door, slot[4], slot[5], slot[6], &cost);
    sized = measures_named(aTHX_ door, slot[7], slot[8], slot[2], &width, &height);
    (void)clicks_given(aTHX_ slot[3], held, &count);
    /* From here no Perl code runs. Clicks that are not clicks are refused
     * where wrong clicks are, as validate_password refuses them. */
    text = SvPOK(stored) && !SvROK(stored) ? SvPVX_const(stored) : NULL;
    if (text)
        len = SvCUR(stored);
    code = piclock_password_read(text, len, NULL, &info);
    if (code == PICLOCK_OK) {
        picture_from(aTHX_ door, slot[0], slot[1], slot[2], held, &shown);
        fault = picture_sized(&shown, sized, &width, &height);
        if (!fault)
            code = piclock_password_rehash(text, len, shown.hash, held, count,
                                           width > height ? width : height, &cost, NULL,
                                           made, &made_len);
        piclock_wipe(&shown, sizeof shown);
    }
    piclock_wipe(held, sizeof held);
    if (fault)
        croak("%s: %s", door, fault);
    if (code == PICLOCK_E_MEMORY || code == PICLOCK_E_RANDOM) {
        /* Either derivation may be the one that could not get its memory.
         * The larger of the two amounts is the one to name. */
        wanted = info.cost.memory_kib > cost.memory_kib ? info.cost.memory_kib : cost.memory_kib;
        keys_refused(aTHX_ code, wanted);
    }
    RETVAL = code == PICLOCK_OK ? newSVpvn(made, made_len) : &PL_sv_undef;
    if (RETVAL == &PL_sv_undef)
        SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

SV *
dummy_validate(...)
  PREINIT:
    static const named known[] = { { "memory", 0 }, { "passes", 0 }, { "lanes", 0 } };
    SV *slot[3];
    const char *door = "dummy_validate";
    piclock_cost cost;
    int code;
  CODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 3, slot);
    password_cost_from(aTHX_ door, slot[0], slot[1], slot[2], &cost);
    code = piclock_password_dummy(&cost, NULL);
    if (code != PICLOCK_OK)
        keys_refused(aTHX_ code, cost.memory_kib);
    RETVAL = &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

const char *
_password_dummy(...)
  PREINIT:
    static const named known[] = { { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "limits", 0 } };
    SV *slot[4];
    const char *door = "_password_dummy";
    piclock_limits given;
    const piclock_limits *limits;
    piclock_cost cost;
  CODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 4, slot);
    limits = limits_from(aTHX_ door, slot[3], &given);
    cost.memory_kib = number_named(aTHX_ door, "memory", slot[0]);
    cost.passes     = number_named(aTHX_ door, "passes", slot[1]);
    cost.lanes      = number_named(aTHX_ door, "lanes", slot[2]);
    RETVAL = piclock_error_message(piclock_password_dummy(&cost, limits));
  OUTPUT:
    RETVAL

void
_password_limits()
  PREINIT:
    const piclock_limits *limits;
  PPCODE:
    limits = piclock_password_limits();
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
_password_cost()
  PREINIT:
    piclock_cost cost;
  PPCODE:
    piclock_password_cost(&cost);
    EXTEND(SP, 3);
    mPUSHu(cost.memory_kib);
    mPUSHu(cost.passes);
    mPUSHu(cost.lanes);
    XSRETURN(3);

SV *
_password_build(...)
  PREINIT:
    static const named known[] = {
        { "image_hash", 1 }, { "clicks", 0 }, { "radius", 0 }, { "width", 0 }, { "height", 0 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "limits", 0 }, { "salt", 1 }
    };
    SV *slot[10];
    const char *door = "_password_build", *wrong;
    const uint8_t *hash, *salt;
    STRLEN hash_len = 0, salt_len = 0;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_cost cost;
    piclock_limits given;
    const piclock_limits *limits;
    char stored[PICLOCK_PASSWORD_MAX + 1];
    uint32_t radius, width, height;
    size_t count, len = 0;
    int code;
  CODE:
    named_arguments(aTHX_ door, &ST(0), items, known, 10, slot);
    radius          = number_named(aTHX_ door, "radius", slot[2]);
    width           = number_named(aTHX_ door, "width", slot[3]);
    height          = number_named(aTHX_ door, "height", slot[4]);
    cost.memory_kib = number_named(aTHX_ door, "memory", slot[5]);
    cost.passes     = number_named(aTHX_ door, "passes", slot[6]);
    cost.lanes      = number_named(aTHX_ door, "lanes", slot[7]);
    limits = limits_from(aTHX_ door, slot[8], &given);
    if (!slot[1])
        croak("%s needs clicks", door);
    wrong = clicks_given(aTHX_ slot[1], held, &count);
    /* From here no Perl code runs. */
    hash = bytes_at_or_null(slot[0], &hash_len);
    salt = bytes_at_or_null(slot[9], &salt_len);
    if (!wrong && ((slot[0] && !hash) || (slot[9] && !salt)))
        wrong = changed_meanwhile;
    if (!wrong && (!hash || hash_len != PICLOCK_HASH_BYTES || !salt || salt_len != PICLOCK_SALT_BYTES))
        wrong = "_password_build takes an image_hash of 64 bytes and a salt of 16";
    if (wrong) {
        piclock_wipe(held, sizeof held);
        croak("%s", wrong);
    }
    code = piclock_password_build(hash, held, count, radius, width, height, &cost, limits, salt, stored, &len);
    piclock_wipe(held, sizeof held);
    if (code != PICLOCK_OK)
        keys_refused(aTHX_ code, cost.memory_kib);
    RETVAL = newSVpvn(stored, len);
  OUTPUT:
    RETVAL

void
_password_read(stored, ...)
    SV *stored
  PREINIT:
    static const named known[] = { { "limits", 0 } };
    SV *slot[1];
    const char *door = "_password_read", *text;
    STRLEN len = 0;
    piclock_limits given;
    const piclock_limits *limits;
    piclock_password_info info;
    int code;
  PPCODE:
    stored = settled(aTHX_ stored);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 1, slot);
    limits = limits_from(aTHX_ door, slot[0], &given);
    text = SvPOK(stored) && !SvROK(stored) ? SvPVX_const(stored) : NULL;
    if (text)
        len = SvCUR(stored);
    code = piclock_password_read(text, len, limits, &info);
    if (code != PICLOCK_OK)
        croak("%s", piclock_error_message(code));
    EXTEND(SP, 10);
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
    XSRETURN(10);

const char *
_password_validate(stored, ...)
    SV *stored
  PREINIT:
    static const named known[] = {
        { "image_hash", 1 }, { "clicks", 0 }, { "limits", 0 }, { "longer", 0 }
    };
    SV *slot[4];
    const char *door = "_password_validate", *text, *wrong;
    const uint8_t *hash;
    STRLEN len = 0, hash_len = 0;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_limits given;
    const piclock_limits *limits;
    uint32_t longer;
    size_t count;
    int code;
  CODE:
    stored = settled(aTHX_ stored);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 4, slot);
    limits = limits_from(aTHX_ door, slot[2], &given);
    longer = number_named(aTHX_ door, "longer", slot[3]);
    wrong = clicks_given(aTHX_ slot[1], held, &count);
    /* From here no Perl code runs. */
    hash = bytes_at_or_null(slot[0], &hash_len);
    if (!wrong && slot[0] && !hash)
        wrong = changed_meanwhile;
    if (!wrong && (!hash || hash_len != PICLOCK_HASH_BYTES))
        wrong = "_password_validate takes an image_hash of 64 bytes";
    if (wrong) {
        piclock_wipe(held, sizeof held);
        croak("%s", wrong);
    }
    text = SvPOK(stored) && !SvROK(stored) ? SvPVX_const(stored) : NULL;
    if (text)
        len = SvCUR(stored);
    code = piclock_password_validate(text, len, hash, held, count, longer, limits);
    piclock_wipe(held, sizeof held);
    RETVAL = piclock_error_message(code);
  OUTPUT:
    RETVAL

void
_password_rehash(stored, ...)
    SV *stored
  PREINIT:
    static const named known[] = {
        { "image_hash", 1 }, { "clicks", 0 }, { "limits", 0 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "longer", 0 }
    };
    SV *slot[7];
    const char *door = "_password_rehash", *text, *wrong;
    const uint8_t *hash;
    STRLEN len = 0, hash_len = 0;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_limits given;
    const piclock_limits *limits;
    piclock_cost cost;
    char made[PICLOCK_PASSWORD_MAX + 1];
    uint32_t longer;
    size_t count, made_len = 0;
    int code;
  PPCODE:
    stored = settled(aTHX_ stored);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 7, slot);
    limits = limits_from(aTHX_ door, slot[2], &given);
    longer = number_named(aTHX_ door, "longer", slot[6]);
    cost.memory_kib = number_named(aTHX_ door, "memory", slot[3]);
    cost.passes     = number_named(aTHX_ door, "passes", slot[4]);
    cost.lanes      = number_named(aTHX_ door, "lanes", slot[5]);
    wrong = clicks_given(aTHX_ slot[1], held, &count);
    /* From here no Perl code runs. */
    hash = bytes_at_or_null(slot[0], &hash_len);
    if (!wrong && slot[0] && !hash)
        wrong = changed_meanwhile;
    if (!wrong && (!hash || hash_len != PICLOCK_HASH_BYTES))
        wrong = "_password_rehash takes an image_hash of 64 bytes";
    if (wrong) {
        piclock_wipe(held, sizeof held);
        croak("%s", wrong);
    }
    text = SvPOK(stored) && !SvROK(stored) ? SvPVX_const(stored) : NULL;
    if (text)
        len = SvCUR(stored);
    code = piclock_password_rehash(text, len, hash, held, count, longer, &cost, limits, made, &made_len);
    piclock_wipe(held, sizeof held);
    EXTEND(SP, 2);
    mPUSHp(piclock_error_message(code), strlen(piclock_error_message(code)));
    if (code == PICLOCK_OK)
        mPUSHp(made, made_len);
    else
        PUSHs(&PL_sv_undef);
    XSRETURN(2);

SV *
_password_stale(stored, ...)
    SV *stored
  PREINIT:
    static const named known[] = { { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "limits", 0 } };
    SV *slot[4];
    const char *door = "_password_stale", *text;
    STRLEN len = 0;
    piclock_limits given;
    const piclock_limits *limits;
    piclock_cost wanted;
  CODE:
    stored = settled(aTHX_ stored);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 4, slot);
    limits = limits_from(aTHX_ door, slot[3], &given);
    wanted.memory_kib = number_named(aTHX_ door, "memory", slot[0]);
    wanted.passes     = number_named(aTHX_ door, "passes", slot[1]);
    wanted.lanes      = slot[2] ? number_named(aTHX_ door, "lanes", slot[2]) : 1;
    text = SvPOK(stored) && !SvROK(stored) ? SvPVX_const(stored) : NULL;
    if (text)
        len = SvCUR(stored);
    RETVAL = piclock_password_stale(text, len, &wanted, limits) ? &PL_sv_yes : &PL_sv_no;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

void
_clicks_parse(text)
    SV *text
  PREINIT:
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    STRLEN len;
    const uint8_t *given;
    size_t count, kept, i;
    AV *pair;
  PPCODE:
    text = bytes_of(aTHX_ text);
    given = bytes_at(aTHX_ text, &len);
    if (piclock_clicks_parse((const char *)given, len, held, PICLOCK_CLICKS_MAX + 1, &count) != PICLOCK_OK)
        croak("%s", piclock_error_message(PICLOCK_E_CLICK_TEXT));
    kept = count > PICLOCK_CLICKS_MAX + 1 ? PICLOCK_CLICKS_MAX + 1 : count;
    EXTEND(SP, (SSize_t)kept + 1);
    mPUSHu(count);
    for (i = 0; i < kept; i++) {
        pair = newAV();
        av_push(pair, newSViv((IV)held[i].x));
        av_push(pair, newSViv((IV)held[i].y));
        PUSHs(sv_2mortal(newRV_noinc((SV *)pair)));
    }
    piclock_wipe(held, sizeof held);
    XSRETURN((int)kept + 1);

SV *
_base64url_encode(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    const uint8_t *given;
    size_t chars;
  CODE:
    bytes = bytes_of(aTHX_ bytes);
    given = bytes_at(aTHX_ bytes, &len);
    chars = piclock_base64url_length(len);
    RETVAL = newSV(chars ? chars : 1);
    SvPOK_only(RETVAL);
    piclock_base64url_encode(given, len, SvPVX(RETVAL));
    SvPVX(RETVAL)[chars] = '\0';
    SvCUR_set(RETVAL, chars);
  OUTPUT:
    RETVAL

SV *
_base64url_decode(text, bytes)
    SV *text
    SV *bytes
  PREINIT:
    STRLEN len;
    const uint8_t *given;
    uint32_t want;
  CODE:
    text = bytes_of(aTHX_ text);
    want = number_between(aTHX_ "_base64url_decode", "the length", settled(aTHX_ bytes), 0, 65536);
    given = bytes_at(aTHX_ text, &len);
    RETVAL = newSV(want ? want : 1);
    SvPOK_only(RETVAL);
    if (piclock_base64url_decode((const char *)given, len, (uint8_t *)SvPVX(RETVAL), (size_t)want) == PICLOCK_OK) {
        SvPVX(RETVAL)[want] = '\0';
        SvCUR_set(RETVAL, want);
    } else {
        SvREFCNT_dec(RETVAL);
        RETVAL = &PL_sv_undef;
        SvREFCNT_inc_simple_void_NN(RETVAL);
    }
  OUTPUT:
    RETVAL
