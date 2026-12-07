void
_index(path, most = 16777216)
    SV *path
    UV most
  PREINIT:
    vidfrm_reader *reader = NULL;
    vidfrm_info info;
    const uint8_t *sps, *pps;
    size_t sps_len, pps_len;
    unsigned length_bytes;
    const char *where;
    uint32_t frame;
    int code, why = 0;
  PPCODE:
    path  = bytes_of(aTHX_ path);
    where = path_at(aTHX_ path);
    memset(&info, 0, sizeof info);
    code = where ? vidfrm_reader_open(&reader, where, (uint64_t)most, &info, &why) : VIDFRM_E_ARGUMENT;
    EXTEND(SP, 10);
    mPUSHi(code);
    mPUSHi(why);
    if (code != VIDFRM_OK)
        XSRETURN(2);
    vidfrm_reader_sets(reader, &sps, &sps_len, &pps, &pps_len, &length_bytes);
    mPUSHu(info.width);
    mPUSHu(info.height);
    mPUSHu(info.rate_upper);
    mPUSHu(info.rate_lower);
    mPUSHu(info.frames);
    mPUSHp((const char *)sps, sps_len);
    mPUSHp((const char *)pps, pps_len);
    mPUSHu(length_bytes);
    {
        AV *places = newAV();

        for (frame = 0; frame < info.frames; frame++) {
            uint64_t place;
            uint32_t len;

            vidfrm_reader_place(reader, frame, &place, &len);
            av_push(places, newSVnv((NV)place));
            av_push(places, newSVuv(len));
        }
        mXPUSHs(newRV_noinc((SV *)places));
    }
    vidfrm_reader_close(reader);
    XSRETURN(11);

void
_decode(path, number, most = 16777216)
    SV *path
    UV number
    UV most
  PREINIT:
    vidfrm_video *video = NULL;
    vidfrm_info info;
    vidfrm_planes p;
    const char *where;
    int code, why = 0;
  PPCODE:
    path  = bytes_of(aTHX_ path);
    where = path_at(aTHX_ path);
    memset(&p, 0, sizeof p);
    code = where ? vidfrm_video_open(&video, where, (uint64_t)most, &info, &why) : VIDFRM_E_ARGUMENT;
    if (code == VIDFRM_OK)
        code = number < info.frames ? vidfrm_video_frame(video, (uint32_t)number, &p, &why) : VIDFRM_E_ARGUMENT;
    vidfrm_video_close(video);
    EXTEND(SP, 7);
    mPUSHi(code);
    mPUSHi(why);
    if (code != VIDFRM_OK)
        XSRETURN(2);
    mPUSHp((const char *)p.y, (STRLEN)p.width * p.height);
    mPUSHp((const char *)p.cb, (STRLEN)p.width * p.height / 4);
    mPUSHp((const char *)p.cr, (STRLEN)p.width * p.height / 4);
    mPUSHu(p.width);
    mPUSHu(p.height);
    vidfrm_planes_free(&p);
    XSRETURN(7);

