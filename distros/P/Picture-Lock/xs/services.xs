SV *
_random(len)
    SV *len
  PREINIT:
    uint32_t want;
    int code;
    char *p;
  CODE:
    want = number_between(aTHX_ "_random", "a length", settled(aTHX_ len), 0, 16 * 1024 * 1024);
    RETVAL = newSV(want ? want : 1);
    SvPOK_only(RETVAL);
    p = SvPVX(RETVAL);
    /* A pattern first: a fill that never happened must not pass for one. */
    memset(p, 0xA5, want);
    code = piclock_random(p, want);
    if (code != PICLOCK_OK) {
        SvREFCNT_dec(RETVAL);
        croak("%s", piclock_error_message(code));
    }
    p[want] = '\0';
    SvCUR_set(RETVAL, want);
  OUTPUT:
    RETVAL

void
_random_fails(on)
    bool on
  CODE:
    piclock_set_random(on ? failing_random : NULL);

void
_errors()
  PREINIT:
    size_t i, count = sizeof error_names / sizeof error_names[0];
    const char *said;
  PPCODE:
    EXTEND(SP, (SSize_t)(2 * count));
    for (i = 0; i < count; i++) {
        said = piclock_error_message(error_names[i].code);
        mPUSHp(error_names[i].name, strlen(error_names[i].name));
        mPUSHp(said, strlen(said));
    }
    XSRETURN((int)(2 * count));

IV
_error_count()
  CODE:
    RETVAL = PICLOCK_E_COUNT;
  OUTPUT:
    RETVAL

void
_allocator_hook(fail_after)
    IV fail_after
  CODE:
    hook_fail_after = fail_after;
    hook_calls = 0;
    hook_live = 0;
    piclock_set_allocator(&hooked_allocator);

void
_allocator_restore()
  CODE:
    piclock_set_allocator(NULL);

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
