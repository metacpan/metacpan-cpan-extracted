void
frame(video, rgba, data = NULL)
    SV *video
    SV *rgba
    SV *data
  PREINIT:
    handle *h;
    vidfrm_writer *writer;
    const vidfrm_how *how;
    const uint8_t *at, *data_at = NULL;
    STRLEN data_len = 0;
    uint32_t so_far;
    int code, why = 0;
  PPCODE:
    h = handle_of(aTHX_ "frame", video, HANDLE_WRITER);
    rgba = bytes_for(aTHX_ "frame", "a frame", rgba);
    /* Data of undef is no data. */
    if (data && !SvOK(settled(aTHX_ data)))
        data = NULL;
    if (data)
        data = bytes_for(aTHX_ "frame", "a frame's data", data);
    /* Reading the frame may have run code that ended the video. */
    writer = (vidfrm_writer *)h->engine;
    if (!writer)
        croak("frame: the video has been ended");
    how = vidfrm_writer_how(writer);
    at  = frame_at(aTHX_ "frame", rgba, how);
    if (data)
        data_at = bytes_at(aTHX_ data, &data_len);
    if (data_len > how->frame_data)
        croak("frame: this video takes %lu bytes of data a frame and %lu were given", (unsigned long)how->frame_data, (unsigned long)data_len);
    if (vidfrm_writer_frames(writer) >= how->frames)
        croak("frame: all %lu frames have been written", (unsigned long)how->frames);
    code = vidfrm_writer_frame_with(writer, at, data_at, data_len, &why);
    if (code != VIDFRM_OK) {
        /* What was written is gone, and so is the writer. */
        h->engine = NULL;
        vidfrm_writer_abandon(writer);
        /* A frame of the right size, handed to a writer that is not ended
         * and has room for it, is refused by the file alone. */
        croak("frame: %s could not be written: %s", h->path, Strerror(why));
    }
    so_far = vidfrm_writer_frames(writer);
    mPUSHu(so_far);
    XSRETURN(1);

void
end(video)
    SV *video
  PREINIT:
    handle *h;
    vidfrm_writer *writer;
    vidfrm_written about;
    HV *made;
    uint32_t so_far;
    int code, why = 0;
  PPCODE:
    h = handle_of(aTHX_ "end", video, HANDLE_WRITER);
    writer = (vidfrm_writer *)h->engine;
    if (!writer)
        croak("end: the video has been ended");
    so_far = vidfrm_writer_frames(writer);
    h->engine = NULL;
    if (so_far != h->frames) {
        vidfrm_writer_abandon(writer);
        croak("end: %lu of %lu frames were written", (unsigned long)so_far, (unsigned long)h->frames);
    }
    code = vidfrm_writer_end(writer, &about, &why);
    if (code != VIDFRM_OK)
        croak("end: %s could not be written: %s", h->path, Strerror(why));
    made = newHV();
    (void)hv_stores(made, "frames", newSVuv(about.frames));
    (void)hv_stores(made, "bytes", newSVnv((NV)about.bytes));
    (void)hv_stores(made, "level", newSVuv(about.level));
    mPUSHs(newRV_noinc((SV *)made));
    XSRETURN(1);

void
abandon(video)
    SV *video
  PREINIT:
    handle *h;
  PPCODE:
    h = handle_of(aTHX_ "abandon", video, HANDLE_WRITER);
    handle_let_go(h);
    XSRETURN_EMPTY;

void
CLONE_SKIP(...)
  PPCODE:
    PERL_UNUSED_VAR(items);
    XSRETURN_YES;

