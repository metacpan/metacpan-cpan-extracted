SV *
argon2id(...)
  PREINIT:
    static const named known[] = {
        { "password", 1 }, { "salt", 1 }, { "secret", 1 }, { "data", 1 },
        { "memory", 0 }, { "passes", 0 }, { "lanes", 0 }, { "bytes", 0 }
    };
    SV *slot[8];
    const char *door = "Crypt::Symmetric::Primitives::argon2id";
    symprim_argon2_in in;
    uint32_t bytes = 32;
    STRLEN len;
    int code;
  CODE:
    /* A name given twice is taken as a hash would take it: the last one
     * stands, and an undef last one means it was not given. */
    named_arguments(aTHX_ door, &ST(0), items, known, 8, slot);
    if (!slot[0])
        croak("argon2id needs a password");
    if (!slot[1])
        croak("argon2id needs a salt");
    if (!slot[4])
        croak("argon2id needs a memory cost");
    if (!slot[5])
        croak("argon2id needs a number of passes");
    memset(&in, 0, sizeof in);
    in.memory_kib = number_between(aTHX_ "argon2id", "memory", slot[4], 8, 0xFFFFFFFFUL);
    in.passes     = number_between(aTHX_ "argon2id", "passes", slot[5], 1, 0xFFFFFFFFUL);
    in.lanes      = slot[6] ? number_between(aTHX_ "argon2id", "lanes", slot[6], 1, SYMPRIM_ARGON2_LANES_MAX) : 1;
    if (slot[7])
        bytes = number_between(aTHX_ "argon2id", "bytes", slot[7], SYMPRIM_ARGON2_TAG_MIN, 1024 * 1024);
    if (in.memory_kib / 8 < in.lanes)
        croak("argon2id needs at least 8 KiB of memory a lane");
    in.password = bytes_at(aTHX_ slot[0], &len);
    in.password_len = len;
    in.salt = bytes_at(aTHX_ slot[1], &len);
    in.salt_len = len;
    if (in.salt_len < SYMPRIM_ARGON2_SALT_MIN)
        croak("an argon2id salt is at least 8 bytes");
    if (slot[2]) {
        in.secret = bytes_at(aTHX_ slot[2], &len);
        in.secret_len = len;
    }
    if (slot[3]) {
        in.data = bytes_at(aTHX_ slot[3], &len);
        in.data_len = len;
    }
    RETVAL = newSV(bytes);
    SvPOK_only(RETVAL);
    code = symprim_argon2id(&in, (uint8_t *)SvPVX(RETVAL), bytes);
    if (code == SYMPRIM_E_MEMORY) {
        SvREFCNT_dec(RETVAL);
        croak("argon2id could not get %lu KiB of memory", (unsigned long)in.memory_kib);
    }
    engine_agreed(aTHX_ code, RETVAL, NULL, 0);
    SvPVX(RETVAL)[bytes] = '\0';
    SvCUR_set(RETVAL, bytes);
  OUTPUT:
    RETVAL

void
_allocator_hook(fail_after)
    IV fail_after
  CODE:
    hook_fail_after = fail_after;
    hook_calls = 0;
    hook_live = 0;
    symprim_set_allocator(&hooked_allocator);

void
_allocator_restore()
  CODE:
    symprim_set_allocator(NULL);

IV
_allocator_calls()
  CODE:
    RETVAL = hook_calls;
  OUTPUT:
    RETVAL

IV
_allocator_live()
  CODE:
    RETVAL = hook_live;
  OUTPUT:
    RETVAL

IV
_allocator_resize(from, to)
    SV *from
    SV *to
  PREINIT:
    uint32_t first, second, i, kept = 0;
    uint8_t *p = NULL, *q;
  CODE:
    /* What the engine's realloc does through whichever allocator is set, for
     * a test of the one above: a block of from bytes, or none at all when
     * from is 0, made to bytes long. The answer is how many of the bytes
     * written to the first block are still there in the second, or -1 where
     * memory was refused. */
    first  = number_between(aTHX_ "_allocator_resize", "the first size", settled(aTHX_ from), 0, 65536);
    second = number_between(aTHX_ "_allocator_resize", "the second size", settled(aTHX_ to), 1, 65536);
    if (first) {
        p = (uint8_t *)symprim_malloc(first);
        if (p)
            memset(p, 0x5A, first);
    }
    q = (uint8_t *)symprim_realloc(p, second);
    if (!q) {
        symprim_free(p);
        RETVAL = -1;
    } else {
        for (i = 0; i < first && i < second; i++)
            kept += q[i] == 0x5A;
        symprim_free(q);
        RETVAL = (IV)kept;
    }
  OUTPUT:
    RETVAL
