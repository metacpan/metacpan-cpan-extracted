UV
_abi_ptr(version, size)
    SV *version
    SV *size
  PREINIT:
    const vidfrm_abi *table;
    uint32_t asked, room;
  CODE:
    /* What another extension asks for when it loads: the table of
     * vidfrm_abi.h, at the version it was written against or any later,
     * and no shorter than the table it was compiled with. It is never asked
     * to be equal: the table only grows at its end. The address is unsigned,
     * since where the loader put this object decides its top bit. */
    asked = number_between(aTHX_ "_abi_ptr", "the version", settled(aTHX_ version), 1, 0xFFFFFFFFUL);
    room  = number_between(aTHX_ "_abi_ptr", "the size", settled(aTHX_ size), 8, 0xFFFFFFFFUL);
    table = vidfrm_abi_table();
    if (asked > table->abi_version)
        croak("Video::Frames: version %lu of the C interface was asked for and this is version %lu",
              (unsigned long)asked, (unsigned long)table->abi_version);
    if (room > table->size)
        croak("Video::Frames: a C interface table of %lu bytes was asked for and this one is %lu",
              (unsigned long)room, (unsigned long)table->size);
    RETVAL = PTR2UV(table);
  OUTPUT:
    RETVAL

void
_abi_items(door, meta, frames, rate_upper, rate_lower)
    SV *door
    SV *meta
    SV *frames
    SV *rate_upper
    SV *rate_lower
  PREINIT:
    gathering given;
    const vidfrm_item *listed;
    vidfrm_abi_item *out;
    const char *name;
    AV *list;
    SV *packed;
    uint32_t count_of, upper, lower;
    size_t count = 0, n;
  PPCODE:
    /* What another extension asks for when a person has given it the hash
     * that writer takes: the list of items that writer_begin_with of
     * vidfrm_abi.h takes, made by the rules writer has and refused in the
     * words writer has, with the caller's own name before the colon.
     *
     * It gives a list. The first member is the structures, one after
     * another, and the members after it are copies of what the caller gave,
     * which the structures point at: they are good for as long as the list
     * is held and nothing in it is changed. */
    door     = bytes_for(aTHX_ "_abi_items", "the name of a function", door);
    name     = SvPV_nolen(door);
    count_of = number_between(aTHX_ name, "frames", settled(aTHX_ frames), 1, 0xFFFFFFFFUL);
    upper    = number_between(aTHX_ name, "the rate's upper number", settled(aTHX_ rate_upper), 1, 0x7FFFFFFFUL);
    lower    = number_between(aTHX_ name, "the rate's lower number", settled(aTHX_ rate_lower), 1, 0x7FFFFFFFUL);
    gathering_begun(aTHX_ &given, name, 0);
    given.rate_upper = upper;
    given.rate_lower = lower;
    meta_hash(aTHX_ &given, meta);
    listed = meta_items(aTHX_ &given, count_of, &count);
    list   = newAV();
    sv_2mortal((SV *)list);
    packed = newSV(count * sizeof(vidfrm_abi_item) + 1);
    SvPOK_only(packed);
    SvCUR_set(packed, count * sizeof(vidfrm_abi_item));
    *SvEND(packed) = 0;
    av_push(list, packed);
    out = (vidfrm_abi_item *)(void *)SvPVX(packed);
    for (n = 0; n < count; n++) {
        memset(&out[n], 0, sizeof out[n]);
        out[n].kind   = listed[n].kind;
        out[n].type   = listed[n].type;
        out[n].from   = listed[n].from;
        out[n].name   = listed[n].name;
        out[n].space  = listed[n].space;
        out[n].bytes  = listed[n].bytes;
        out[n].len    = listed[n].len;
        out[n].number = listed[n].number;
        out[n].second = listed[n].second;
        /* What an item points at may be a scalar of the caller's own.
         * Each is copied into the list, so that nothing done to the
         * caller's afterwards is seen through a structure. */
        if (given.names[n]) {
            SV *kept = newSVpvn(listed[n].name, strlen(listed[n].name));

            av_push(list, kept);
            out[n].name = SvPVX(kept);
        }
        if (given.spaces[n]) {
            SV *kept = newSVpvn(listed[n].space, strlen(listed[n].space));

            av_push(list, kept);
            out[n].space = SvPVX(kept);
        }
        if (given.values[n]) {
            SV *kept = newSVpvn((const char *)listed[n].bytes, listed[n].len);

            av_push(list, kept);
            out[n].bytes = (const uint8_t *)SvPVX(kept);
        }
    }
    mXPUSHs(newRV_inc((SV *)list));
    XSRETURN(1);

UV
_abi_version()
  CODE:
    RETVAL = vidfrm_abi_table()->abi_version;
  OUTPUT:
    RETVAL

