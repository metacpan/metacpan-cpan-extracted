UV
_abi_ptr(version, size)
    SV *version
    SV *size
  PREINIT:
    const piclock_abi *table;
    uint32_t asked, room;
  CODE:
    /* What another extension asks for when it loads: the table of
     * piclock_abi.h, at the version it was written against or any later,
     * and no shorter than the table it was compiled with. It is never asked
     * to be equal: the table only grows at its end. The address is unsigned,
     * since where the loader put this object decides its top bit. */
    asked = number_between(aTHX_ "_abi_ptr", "the version", settled(aTHX_ version), 1, 0xFFFFFFFFUL);
    room  = number_between(aTHX_ "_abi_ptr", "the size", settled(aTHX_ size), 8, 0xFFFFFFFFUL);
    table = piclock_abi_table();
    if (asked > table->abi_version)
        croak("Picture::Lock: version %lu of the C interface was asked for and this is version %lu",
              (unsigned long)asked, (unsigned long)table->abi_version);
    if (room > table->size)
        croak("Picture::Lock: a C interface table of %lu bytes was asked for and this one is %lu",
              (unsigned long)room, (unsigned long)table->size);
    RETVAL = PTR2UV(table);
  OUTPUT:
    RETVAL

UV
_abi_version()
  CODE:
    RETVAL = piclock_abi_table()->abi_version;
  OUTPUT:
    RETVAL
