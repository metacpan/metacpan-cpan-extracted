void
encode(picture, ...)
    SV *picture
  PREINIT:
    static const named known[] = { { "format", 1 }, { "quality", 0 }, { "colour", 1 }, { "over", 0 }, { "meta", 0 } };
    SV *slot[5], *rgba, *carried, *answer;
    said_beside said;
    imgpix_meta beside;
    imgpix_how how;
    imgpix_bytes made;
    const uint8_t *pixels;
    uint32_t width, height;
    int code, by_name;
  PPCODE:
    picture_given(aTHX_ "encode", picture, &width, &height, &rgba, &carried);
    named_arguments(aTHX_ "encode", &ST(1), items - 1, known, 5, slot);
    by_name = beside_chosen(aTHX_ "encode", slot[4], carried, &said);
    how_given(aTHX_ "encode", slot, NULL, &how);
    beside_set(aTHX_ "encode", &said, by_name, &beside, &how);
    pixels = pixels_at(aTHX_ "encode", rgba, width, height);
    imgpix_bytes_begin(&made);
    code = imgpix_pixels_encode(pixels, width, height, &how, &made);
    if (code != IMGPIX_OK) {
        imgpix_bytes_free(&made);
        not_written(aTHX_ "encode", code, width, height, &how);
    }
    /* The file's bytes are copied into memory of perl's own, and the
     * engine's are wiped and given back. */
    answer = newSVpvn((const char *)made.at, made.len);
    imgpix_bytes_free(&made);
    ST(0) = sv_2mortal(answer);
    XSRETURN(1);

void
encode_file(path, picture, ...)
    SV *path
    SV *picture
  PREINIT:
    static const named known[] = { { "format", 1 }, { "quality", 0 }, { "colour", 1 }, { "over", 0 }, { "meta", 0 } };
    SV *slot[5], *rgba, *carried;
    said_beside said;
    imgpix_meta beside;
    imgpix_how how;
    const uint8_t *pixels;
    const char *named_file;
    uint32_t width, height;
    int code, why, by_name;
  PPCODE:
    /* A path is bytes, as it is for decode_file. */
    path = bytes_of(aTHX_ path);
    picture_given(aTHX_ "encode_file", picture, &width, &height, &rgba, &carried);
    named_arguments(aTHX_ "encode_file", &ST(2), items - 2, known, 5, slot);
    by_name = beside_chosen(aTHX_ "encode_file", slot[4], carried, &said);
    named_file = path_at(aTHX_ path);
    if (!named_file)
        croak("cannot write a path with a zero byte in it");
    how_given(aTHX_ "encode_file", slot, named_file, &how);
    beside_set(aTHX_ "encode_file", &said, by_name, &beside, &how);
    pixels = pixels_at(aTHX_ "encode_file", rgba, width, height);
    code = imgpix_pixels_write(named_file, pixels, width, height, &how);
    if (code == IMGPIX_E_WRITE) {
        why = errno;
        croak("cannot write %s: %s", named_file, Strerror(why));
    }
    if (code != IMGPIX_OK)
        not_written(aTHX_ "encode_file", code, width, height, &how);
    XSRETURN_EMPTY;

void
_bmp_size(width, height)
    SV *width
    SV *height
  PREINIT:
    uint32_t wide, high;
    uint64_t size;
    int solid;
  PPCODE:
    /* How long the file of a BMP of these sides is, in each of its two
     * forms: where every pixel is solid, and where one is not. undef for a
     * form whose file would be longer than a BMP can be, and for a side of
     * 0. No picture is asked for. A test asks of sides whose pixels no
     * machine it runs on could hold. */
    wide = number_between(aTHX_ "_bmp_size", "width", settled(aTHX_ width), 0, 0xFFFFFFFFUL);
    high = number_between(aTHX_ "_bmp_size", "height", settled(aTHX_ height), 0, 0xFFFFFFFFUL);
    EXTEND(SP, 2);
    for (solid = 1; solid >= 0; solid--) {
        size = imgpix_bmp_size(wide, high, solid);
        if (size)
            mPUSHu((UV)size);
        else
            PUSHs(&PL_sv_undef);
    }

void
_webp_one(picture, way)
    SV *picture
    SV *way
  PREINIT:
    SV *rgba, *answer;
    imgpix_bytes made;
    const uint8_t *pixels;
    uint32_t width, height;
    int code, which;
  PPCODE:
    /* A WebP written in one of the three ways its writer chooses between:
     * 0 for a table of colours, 1 for green taken from red and blue and no
     * pixel guessed, 2 for the same with every pixel guessed. undef where
     * the picture has no such way, which is a table asked of a picture
     * with more than 256 colours. A test asks for all three, and holds
     * what encode gives to the one that makes the shortest file. */
    picture_given(aTHX_ "_webp_one", picture, &width, &height, &rgba, NULL);
    which  = (int)number_between(aTHX_ "_webp_one", "way", settled(aTHX_ way), 0, 2);
    pixels = pixels_at(aTHX_ "_webp_one", rgba, width, height);
    imgpix_bytes_begin(&made);
    code = imgpix_webp_write_one(pixels, width, height, which, &made);
    if (code != IMGPIX_OK) {
        imgpix_bytes_free(&made);
        croak("%s", imgpix_error_message(code));
    }
    answer = made.len ? newSVpvn((const char *)made.at, made.len) : newSV(0);
    imgpix_bytes_free(&made);
    ST(0) = sv_2mortal(answer);
    XSRETURN(1);
