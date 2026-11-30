SV *
_image_hash(data)
    SV *data
  PREINIT:
    STRLEN len;
    const uint8_t *in;
    piclock_image_reader reader;
    piclock_image_info info;
    uint8_t hash[PICLOCK_IMAGE_HASH];
  CODE:
    data = bytes_of(aTHX_ data);
    in = bytes_at(aTHX_ data, &len);
    piclock_image_begin(&reader);
    piclock_image_feed(&reader, in, len);
    (void)piclock_image_end(&reader, hash, &info);
    RETVAL = newSVpvn((const char *)hash, sizeof hash);
    piclock_wipe(hash, sizeof hash);
  OUTPUT:
    RETVAL

void
_image_size(data)
    SV *data
  PREINIT:
    STRLEN len;
    const uint8_t *in;
    const char *name;
    piclock_image_reader reader;
    piclock_image_info info;
    uint8_t hash[PICLOCK_IMAGE_HASH];
    int code;
  PPCODE:
    data = bytes_of(aTHX_ data);
    in = bytes_at(aTHX_ data, &len);
    piclock_image_begin(&reader);
    piclock_image_feed(&reader, in, len);
    code = piclock_image_end(&reader, hash, &info);
    piclock_wipe(hash, sizeof hash);
    if (code != PICLOCK_OK)
        croak("%s", piclock_error_message(code));
    name = piclock_image_format_name(info.format);
    EXTEND(SP, 4);
    mPUSHu(info.width);
    mPUSHu(info.height);
    mPUSHp(name, strlen(name));
    mPUSHi(info.orientation);
    XSRETURN(4);

void
_image_chunks(...)
  PREINIT:
    STRLEN len;
    const uint8_t *in;
    const char *name;
    piclock_image_reader reader;
    piclock_image_info info;
    uint8_t hash[PICLOCK_IMAGE_HASH];
    int i, fine = 1;
  PPCODE:
    /* Every piece is read before the first is hashed, so the reader holds
     * nothing when a piece cannot be read. */
    for (i = 0; i < items; i++)
        ST(i) = bytes_of(aTHX_ ST(i));
    piclock_image_begin(&reader);
    for (i = 0; i < items && fine; i++) {
        in = bytes_at_or_null(ST(i), &len);
        if (in)
            piclock_image_feed(&reader, in, len);
        else
            fine = 0;
    }
    (void)piclock_image_end(&reader, hash, &info);
    if (!fine) {
        piclock_wipe(hash, sizeof hash);
        croak("an argument was changed while the others were being read");
    }
    name = piclock_image_format_name(info.format);
    EXTEND(SP, 5);
    PUSHs(sv_2mortal(newSVpvn((const char *)hash, sizeof hash)));
    mPUSHu(info.width);
    mPUSHu(info.height);
    mPUSHp(name, strlen(name));
    mPUSHi(info.orientation);
    piclock_wipe(hash, sizeof hash);
    XSRETURN(5);

void
_image_file(path)
    SV *path
  PREINIT:
    piclock_image_info info;
    STRLEN len;
    const uint8_t *given;
    const char *name;
    uint8_t hash[PICLOCK_IMAGE_HASH];
    int code, why;
  PPCODE:
    /* A path is bytes, as every other argument is: the caller encodes it,
     * and one string names one file however perl happens to hold it. */
    path = bytes_of(aTHX_ path);
    given = bytes_at(aTHX_ path, &len);
    if (strlen((const char *)given) != len)
        croak("cannot read a path with a zero byte in it");
    code = piclock_image_file((const char *)given, hash, &info);
    if (code == PICLOCK_E_FILE) {
        why = errno;
        croak("cannot read %s: %s", (const char *)given, Strerror(why));
    }
    if (code == PICLOCK_E_MEMORY)
        croak("%s", piclock_error_message(code));
    name = piclock_image_format_name(info.format);
    EXTEND(SP, 5);
    PUSHs(sv_2mortal(newSVpvn((const char *)hash, sizeof hash)));
    mPUSHu(info.width);
    mPUSHu(info.height);
    mPUSHp(name, strlen(name));
    mPUSHi(info.orientation);
    piclock_wipe(hash, sizeof hash);
    XSRETURN(5);

SV *
_image_tells_files()
  CODE:
#ifdef PICLOCK_HAVE_FSTAT
    RETVAL = &PL_sv_yes;
#else
    RETVAL = &PL_sv_no;
#endif
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL
