void
info(video)
    SV *video
  PREINIT:
    handle *h;
    HV *made;
    AV *rate;
  PPCODE:
    h = handle_of(aTHX_ "info", video, HANDLE_READER);
    made = newHV();
    rate = newAV();
    av_push(rate, newSVuv(h->info.rate_upper));
    av_push(rate, newSVuv(h->info.rate_lower));
    (void)hv_stores(made, "width", newSVuv(h->info.width));
    (void)hv_stores(made, "height", newSVuv(h->info.height));
    (void)hv_stores(made, "rate", newRV_noinc((SV *)rate));
    (void)hv_stores(made, "frames", newSVuv(h->info.frames));
    (void)hv_stores(made, "rotation", newSVuv(h->info.rotation));
    mPUSHs(newRV_noinc((SV *)made));
    XSRETURN(1);

void
frame(video, number)
    SV *video
    SV *number
  ALIAS:
    planes = 1
  PREINIT:
    handle *h;
    vidfrm_planes p;
    int64_t which;
    const char *door = ix ? "planes" : "frame";
    int code, why = 0;
  PPCODE:
    h = handle_of(aTHX_ door, video, HANDLE_READER);
    if (!whole_number(aTHX_ number, &which) || which < 0 || which >= (int64_t)h->frames)
        croak("%s: there are %lu frames, numbered from 0", door, (unsigned long)h->frames);
    code = vidfrm_video_frame((vidfrm_video *)h->engine, (uint32_t)which, &p, &why);
    if (code == VIDFRM_E_FILE)
        croak("%s: %s could not be read: %s", door, h->path, Strerror(why));
    if (code == VIDFRM_E_VIDEO)
        croak("%s: frame %lu of %s is not a frame of a kind read here", door, (unsigned long)which, h->path);
    if (code != VIDFRM_OK)
        croak("%s: %s", door, vidfrm_error_message(code));
    PUSHs(ix ? planes_made(aTHX_ &p) : frame_made(aTHX_ door, &p));
    vidfrm_planes_free(&p);
    XSRETURN(1);

void
meta(video)
    SV *video
  PREINIT:
    handle *h;
    vidfrm_meta *read = NULL;
    SV *made;
    int code, why = 0;
  PPCODE:
    h = handle_of(aTHX_ "meta", video, HANDLE_READER);
    code = vidfrm_meta_of(&read, vidfrm_video_reader((vidfrm_video *)h->engine), &why);
    if (code == VIDFRM_E_FILE)
        croak("meta: %s could not be read: %s", h->path, Strerror(why));
    if (code != VIDFRM_OK)
        croak("meta: %s", vidfrm_error_message(code));
    made = meta_made(aTHX_ read);
    vidfrm_meta_close(read);
    PUSHs(made);
    XSRETURN(1);

void
data(video, number, id = NULL)
    SV *video
    SV *number
    SV *id
  ALIAS:
    data_all = 1
  PREINIT:
    handle *h;
    const uint8_t *bytes, *wanted;
    uint8_t found[16];
    int64_t which;
    const char *door = ix ? "data_all" : "data";
    STRLEN id_len = 16;
    size_t len;
    unsigned unit;
    I32 given = 0;
    int code, why = 0;
  PPCODE:
    h = handle_of(aTHX_ door, video, HANDLE_READER);
    if (!whole_number(aTHX_ number, &which) || which < 0 || which >= (int64_t)h->frames)
        croak("%s: there are %lu frames, numbered from 0", door, (unsigned long)h->frames);
    if (id && !SvOK(settled(aTHX_ id)))
        id = NULL;
    if (id && ix)
        croak("data_all takes a frame's number and nothing more");
    if (id)
        id = bytes_for(aTHX_ door, "an id", id);
    wanted = id ? bytes_at(aTHX_ id, &id_len) : vidfrm_sei_id(NULL);
    if (id_len != 16)
        croak("data: an id is 16 bytes");
    /* Each unit of the frame in turn: for data the first behind the id
     * that is wanted, and for data_all every one, with its id. */
    for (unit = 0; ; unit++) {
        code = vidfrm_video_data((vidfrm_video *)h->engine, (uint32_t)which, unit, found, &bytes, &len, &why);
        if (code == VIDFRM_E_FILE)
            croak("%s: %s could not be read: %s", door, h->path, Strerror(why));
        if (code != VIDFRM_OK)
            croak("%s: %s", door, vidfrm_error_message(code));
        if (!bytes)
            break;
        if (ix) {
            AV *pair = newAV();

            av_push(pair, newSVpvn((const char *)found, 16));
            av_push(pair, newSVpvn((const char *)bytes, len));
            mXPUSHs(newRV_noinc((SV *)pair));
            given++;
        } else if (memEQ(found, wanted, 16)) {
            mPUSHp((const char *)bytes, len);
            XSRETURN(1);
        }
    }
    if (!ix)
        XSRETURN_UNDEF;
    XSRETURN(given);

void
CLONE_SKIP(...)
  PPCODE:
    PERL_UNUSED_VAR(items);
    XSRETURN_YES;

