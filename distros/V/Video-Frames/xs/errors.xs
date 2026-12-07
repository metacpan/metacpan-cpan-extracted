void
_errors()
  PREINIT:
    size_t i, count = sizeof error_names / sizeof error_names[0];
    const char *said;
  PPCODE:
    EXTEND(SP, (SSize_t)(2 * count));
    for (i = 0; i < count; i++) {
        said = vidfrm_error_message(error_names[i].code);
        mPUSHp(error_names[i].name, strlen(error_names[i].name));
        mPUSHp(said, strlen(said));
    }
    XSRETURN((int)(2 * count));

IV
_error_count()
  CODE:
    RETVAL = VIDFRM_E_COUNT;
  OUTPUT:
    RETVAL

