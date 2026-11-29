/* Codec.xs - root XS file for Struct::Codec.
 *
 * It sits at the top of the dist, not under lib/, because Strawberry's MinGW
 * import-library rule looks for $(BASEEXT).def there. The headers under
 * include/sc/ are C89, every function takes pTHX_, and corrupt input is a
 * croak naming the byte, never a crash.
 */

#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "sc/sc_format.h"    /* the tags and the header: what the bytes mean */
#include "sc/sc_codec.h"     /* the encoder and the decoder                  */
#include "sc_abi.h"          /* the PUBLIC table a consumer resolves         */
#include "sc/sc_abi_impl.h"  /* and what it points at                        */

/* for 5.10 and 5.12 */
#ifndef GvCV_set
#  define GvCV_set(gv, cv) (GvCV(gv) = (cv))
#endif

MODULE = Struct::Codec    PACKAGE = Struct::Codec

PROTOTYPES: DISABLE

# A byte string. `encode` is the same XSUB, never exported, so it cannot
# collide with Encode's. Options are pairs; an unknown one is an error.
SV *
struct_encode(value, ...)
        SV *value
    ALIAS:
        encode = 1
    PREINIT:
        U32 flags = 0;
        I32 i;
    CODE:
        PERL_UNUSED_VAR(ix);
        if (!(items & 1)) croak("Struct::Codec: options come in pairs");
        for (i = 1; i < items; i += 2) {
            STRLEN n;
            const char *k = SvPV(ST(i), n);
            if (n == 14 && memEQ(k, "strip_pointers", 14)) {
                if (SvTRUE(ST(i + 1))) flags |= SC_STRIP_POINTERS;
                else                   flags &= ~SC_STRIP_POINTERS;
            }
            else if (n == 9 && memEQ(k, "canonical", 9)) {
                if (SvTRUE(ST(i + 1))) flags |= SC_CANONICAL;
                else                   flags &= ~SC_CANONICAL;
            }
            else {
                croak("Struct::Codec: unknown option '%" SVf "'", SVfARG(ST(i)));
            }
        }
        RETVAL = sc_encode_flags(aTHX_ value, flags);
    OUTPUT:
        RETVAL

# The value back, or a croak naming the reason and the byte.
SV *
struct_decode(bytes)
        SV *bytes
    ALIAS:
        decode = 1
    PREINIT:
        const char *p;
        STRLEN len;
    CODE:
        PERL_UNUSED_VAR(ix);
        p = SvPV(bytes, len);
        RETVAL = sc_decode(aTHX_ p, len);
    OUTPUT:
        RETVAL

# Exports those two names on request, and refuses any other. The caller's
# package is PL_curcop's while import runs.
void
import(class, ...)
        SV *class
    PREINIT:
        const char *pkg;
        I32 i;
    CODE:
        PERL_UNUSED_VAR(class);
        pkg = CopSTASHPV(PL_curcop);
        for (i = 1; i < items; i++) {
            STRLEN nlen;
            const char *name = SvPV(ST(i), nlen);
            GV *gv;
            CV *cv;
            if (!(nlen == 13 && memEQ(name, "struct_encode", 13))
             && !(nlen == 13 && memEQ(name, "struct_decode", 13)))
                croak("Struct::Codec does not export '%" SVf "'", SVfARG(ST(i)));
            cv = get_cv(name[7] == 'e' ? "Struct::Codec::struct_encode"
                                       : "Struct::Codec::struct_decode", 0);
            gv = gv_fetchpv(Perl_form(aTHX_ "%s::%s", pkg, name), GV_ADD, SVt_PVCV);
            SvREFCNT_inc_simple_void_NN((SV *)cv);
            GvCV_set(gv, cv);
            GvIMPORTED_CV_on(gv);
        }

# Private: the decoder compiles a pattern through this under G_EVAL, to catch
# the engine's croak. Returns an unblessed reference to the regexp.
SV *
_regcomp(pattern, flags)
        SV *pattern
        UV flags
    PREINIT:
        REGEXP *rx;
    CODE:
#if SC_HAVE_REGEXP
        rx = pregcomp(pattern, (U32)flags);
        /*
         # uncoverable branch true
         # uncoverable condition left */
        if (!rx) croak("Struct::Codec: regexp did not compile"); /* pregcomp croaks instead */
        RETVAL = newRV_noinc((SV *)rx);
#else
        PERL_UNUSED_VAR(pattern);
        PERL_UNUSED_VAR(flags);
        rx = NULL;
        croak("Struct::Codec: a regexp needs perl 5.12 or later");
        RETVAL = &PL_sv_undef;
#endif
    OUTPUT:
        RETVAL

# Private, for the tests: encode_to into `cap` bytes. (bytes or undef, need).
void
_encode_to(value, cap)
        SV *value
        UV cap
    PREINIT:
        SV *buf;
        STRLEN need = 0, got;
    PPCODE:
        buf = sv_2mortal(newSV((STRLEN)cap + 1));
        got = sc_encode_to(aTHX_ value, SvPVX(buf), (STRLEN)cap, &need);
        EXTEND(SP, 2);
        if (got) {
            SvPOK_only(buf);
            SvCUR_set(buf, got);
            SvPVX(buf)[got] = '\0';
            PUSHs(buf);
        }
        else {
            PUSHs(&PL_sv_undef);
        }
        mPUSHu((UV)need);

INCLUDE: xs/abi.xs
