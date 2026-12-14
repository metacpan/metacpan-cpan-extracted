void
meta(path)
    SV *path
  PREINIT:
    vidfrm_meta *read = NULL;
    const char *where;
    SV *made;
    int code, why = 0;
  PPCODE:
    path  = bytes_for(aTHX_ "meta", "a path", path);
    where = path_for(aTHX_ "meta", path);
    code  = vidfrm_meta_open(&read, where, &why);
    if (code == VIDFRM_E_FILE)
        croak("meta: %s could not be read: %s", where, Strerror(why));
    if (code == VIDFRM_E_VIDEO)
        croak("meta: %s is not an MP4", where);
    if (code != VIDFRM_OK)
        croak("meta: %s", vidfrm_error_message(code));
    made = meta_made(aTHX_ read);
    vidfrm_meta_close(read);
    PUSHs(made);
    XSRETURN(1);

void
amend(path, ...)
    SV *path
  PREINIT:
    gathering given;
    vidfrm_amended about;
    const vidfrm_item *listed;
    const char *where, *there = NULL;
    HV *pairs, *made;
    HE *each;
    SV *to = NULL;
    size_t count;
    unsigned flags = 0;
    I32 i;
    int code, why = 0;
  PPCODE:
    path = bytes_for(aTHX_ "amend", "a path", path);
    if (!(items & 1))
        croak("amend takes name and value pairs");
    /* A name given twice is taken as a hash would take it, the last one
     * standing. */
    pairs = (HV *)sv_2mortal((SV *)newHV());
    for (i = 1; i < items; i += 2)
        (void)hv_store_ent(pairs, sv_2mortal(newSVsv(settled(aTHX_ ST(i)))), newSVsv(settled(aTHX_ ST(i + 1))), 0);
    gathering_begun(aTHX_ &given, "amend", 1);
    hv_iterinit(pairs);
    while ((each = hv_iternext(pairs)) != NULL) {
        SV *name = hv_iterkeysv(each), *value = hv_iterval(pairs, each);
        STRLEN len;
        const char *spelt = SvPV(name, len);

        if (len == 2 && memEQ(spelt, "to", 2)) {
            if (SvOK(value))
                to = bytes_for(aTHX_ "amend", "a path", value);
        } else if (len == 5 && memEQ(spelt, "clear", 5)) {
            flags = SvTRUE(value) ? VIDFRM_AMEND_CLEAR : 0;
        } else {
            meta_pair(aTHX_ &given, name, value);
        }
    }
    listed = meta_items(aTHX_ &given, 0, &count);
    where  = path_for(aTHX_ "amend", path);
    if (to)
        there = path_for(aTHX_ "amend", to);
    code = vidfrm_amend(where, there, listed, count, flags, &about, &why);
    if (code == VIDFRM_E_FILE)
        croak("amend: %s could not be read: %s", where, Strerror(why));
    if (code == VIDFRM_E_WRITE)
        croak("amend: %s could not be written: %s", there ? there : where, Strerror(why));
    if (code == VIDFRM_E_VIDEO && about.reason == VIDFRM_AMEND_FRAGMENTS)
        croak("amend: %s is in fragments", where);
    if (code == VIDFRM_E_VIDEO && about.reason == VIDFRM_AMEND_PLACES)
        croak("amend: %s holds places that are not moved here", where);
    if (code == VIDFRM_E_VIDEO && about.reason == VIDFRM_AMEND_FAR)
        croak("amend: a frame of %s would lie past 4 GiB, where its place is held in 32 bits", where);
    if (code == VIDFRM_E_VIDEO && about.reason == VIDFRM_AMEND_NO_VIDEO)
        croak("amend: %s has no video track to take that, or none whose frames all last the same", where);
    /* The engine says the next of an index of nearly 4 GiB, which no test
     * here holds in memory. */
    if (code == VIDFRM_E_VIDEO && about.reason == VIDFRM_AMEND_LONG) /* # uncoverable branch true */
        croak("amend: the index of %s would pass 4 GiB", where); /* # uncoverable statement */
    if (code == VIDFRM_E_VIDEO)
        croak("amend: %s is not an MP4", where);
    if (code == VIDFRM_E_ARGUMENT)
        croak("amend: chapters begin where the video does, rise, and each begins before it ends");
    if (code != VIDFRM_OK)
        croak("amend: %s", vidfrm_error_message(code));
    made = newHV();
    (void)hv_stores(made, "bytes", newSVnv((NV)about.bytes));
    mPUSHs(newRV_noinc((SV *)made));
    XSRETURN(1);
