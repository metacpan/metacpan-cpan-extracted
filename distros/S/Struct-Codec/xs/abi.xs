# The C ABI's Perl-visible ends: the table's address, its version, and the
# selftest that walks it.

MODULE = Struct::Codec    PACKAGE = Struct::Codec

# UV, not IV: the address may have its sign bit set.
UV
_abi_ptr()
    CODE:
        RETVAL = PTR2UV(&SC_ABI);
    OUTPUT:
        RETVAL

IV
_abi_version()
    CODE:
        RETVAL = SC_ABI.abi_version;
    OUTPUT:
        RETVAL

# What each entry of the table answered; see sc_abi_selftest.
HV *
_abi_selftest()
    CODE:
        RETVAL = sc_abi_selftest(aTHX);
        sv_2mortal((SV *)RETVAL);
    OUTPUT:
        RETVAL
