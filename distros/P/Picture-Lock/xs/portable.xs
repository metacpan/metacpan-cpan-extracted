MODULE = Picture::Lock  PACKAGE = Picture::Lock

void
_name_folded(name)
    SV *name
  PREINIT:
    const uint8_t *bytes;
    uint8_t *folded;
    size_t folded_len;
    STRLEN len;
    SV *made;
    int is_text;
  PPCODE:
    name = bytes_of(aTHX_ name);
    /* From here no Perl code runs. */
    bytes   = bytes_at(aTHX_ name, &len);
    is_text = piclock_name_folded(bytes, len, &folded, &folded_len);
    if (is_text < 0)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    made = newSVpvn((const char *)folded, folded_len);
    piclock_wipe(folded, folded_len);
    piclock_free(folded);
    EXTEND(SP, 2);
    PUSHs(sv_2mortal(made));
    mPUSHi(is_text);
    XSRETURN(2);

const char *
_name_windows(name)
    SV *name
  PREINIT:
    const uint8_t *bytes;
    STRLEN len;
    int why;
  CODE:
    name = bytes_of(aTHX_ name);
    /* From here no Perl code runs. */
    bytes  = bytes_at(aTHX_ name, &len);
    why    = piclock_name_windows(bytes, len);
    RETVAL = why ? piclock_portable_word(why) : "";
  OUTPUT:
    RETVAL

const char *
_portable_unicode()
  CODE:
    RETVAL = piclock_portable_unicode();
  OUTPUT:
    RETVAL

void
_portable(stream)
    SV *stream
  PREINIT:
    const uint8_t *bytes;
    const char *said;
    STRLEN len;
    piclock_tree_parser *p;
    piclock_portable *carried = NULL;
    piclock_carried found;
    int code;
  PPCODE:
    stream = bytes_of(aTHX_ stream);
    /* From here no Perl code runs: what is found is gathered into scalars of
     * this call's own making. */
    bytes = bytes_at(aTHX_ stream, &len);
    piclock_carried_begin(&found);
    p = (piclock_tree_parser *)malloc(sizeof *p);
    if (!p)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    code = piclock_portable_begin(&carried, piclock_carried_note, &found);
    if (code == PICLOCK_OK) {
        code = piclock_tree_parser_begin(p, &entries_carried, carried);
        if (code == PICLOCK_OK) {
            code = piclock_tree_parser_feed(p, bytes, len);
            if (code == PICLOCK_OK)
                code = piclock_tree_parser_end(p, NULL, NULL);
            piclock_tree_parser_free(p);
        }
        if (code == PICLOCK_OK)
            code = piclock_portable_end(carried, NULL);
        piclock_portable_free(carried);
    }
    free(p);
    said = piclock_error_message(code);
    EXTEND(SP, 2);
    mPUSHp(said, strlen(said));
    PUSHs(sv_2mortal(carried_told(aTHX_ &found)));
    XSRETURN(2);
