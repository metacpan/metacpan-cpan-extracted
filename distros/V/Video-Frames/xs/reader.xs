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
CLONE_SKIP(...)
  PPCODE:
    PERL_UNUSED_VAR(items);
    XSRETURN_YES;

