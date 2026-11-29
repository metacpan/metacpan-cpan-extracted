#ifndef SC_ABI_H
#define SC_ABI_H

/* Public C ABI for Struct::Codec and its XS consumers.
 *
 * A versioned function-pointer table resolved at runtime through
 * Struct::Codec::_abi_ptr, so nothing is linked and each dist upgrades on its
 * own. The table only grows at the end: check abi_version >= SC_ABI_VERSION,
 * never ==, or every provider release breaks every consumer.
 *
 * Every entry takes pTHX_, so include this after perl.h. No member is named
 * after a libc function that XSUB.h turns into a macro under
 * PERL_IMPLICIT_SYS; call through the table as (SC->encode)(aTHX_ v) anyway.
 *
 * Ownership:
 *   - A returned SV has a refcount of one and is the caller's. It may also be
 *     mortal, as an XSUB's return value is; keep your own reference to hold
 *     it past the statement.
 *   - encode_to writes only inside [buf, buf + cap) and allocates no output
 *     when the value does not fit.
 *   - The table is stateless.
 *
 * Resolve it once, at BOOT:
 *
 *     static const sc_abi *SC = NULL;
 *
 *     BOOT:
 *     {
 *         SV *err;
 *         SV *sv = eval_pv("require Struct::Codec; Struct::Codec::_abi_ptr()", 0);
 *         err = get_sv("@", 0);
 *         if (sv && SvOK(sv) && (!err || !SvTRUE(err))) {
 *             const sc_abi *t = INT2PTR(const sc_abi *, SvUV(sv));
 *             if (t && t->abi_version >= SC_ABI_VERSION) SC = t;
 *         }
 *     }
 *
 * Use the value eval_pv returns, not the stack; SPAGAIN after it if you hold
 * SP; and SvUV, not SvIV, since the address may have its sign bit set. A NULL
 * SC means Struct::Codec is missing or too old.
 *
 * An entry can run Perl code - FREEZE, THAW, B::Deparse, the regexp compiler
 * - so SPAGAIN after any call if you hold SP. The bytes are what the Perl
 * surface writes and reads; see the POD for what they carry. Contents are
 * trusted, corrupt bytes are always a croak.
 */

#define SC_ABI_VERSION 1

typedef struct sc_abi {
    int abi_version;                  /* consumers compare >= what they need */

    /* An owned byte string. Croaks on a value it cannot encode. */
    SV     *(*encode)(pTHX_ SV *value);

    /* Returns the bytes written, or 0 when `cap` is too small; either way
     * *need (which may be NULL) is the size the value takes. */
    STRLEN  (*encode_to)(pTHX_ SV *value, char *buf, STRLEN cap, STRLEN *need);

    /* An owned SV. Croaks on corrupt input, naming the byte. */
    SV     *(*decode)(pTHX_ const char *bytes, STRLEN len);
} sc_abi;

#endif /* SC_ABI_H */
