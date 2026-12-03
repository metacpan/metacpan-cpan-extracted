#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <vips/vips.h>

#include "vips_perl.h"

MODULE = Vips		PACKAGE = Vips

PROTOTYPES: DISABLE

BOOT:
    if (VIPS_INIT("Vips::Image"))
        vips_error_exit("unable to start libvips");
    atexit(vips_shutdown);
    vp_lock_init();

# Internal: the libvips error buffer without trailing newlines; the buffer
# is cleared. Used to build Vips::Error from Perl code.
SV *
_take_error()
    PREINIT:
        const char *buffer;
        STRLEN len;
    CODE:
        buffer = vips_error_buffer();
        len = strlen(buffer);
        while (len > 0 && buffer[len - 1] == '\n')
            len--;
        RETVAL = newSVpvn(buffer, len);
        vips_error_clear();
    OUTPUT:
        RETVAL

# Internal: (file, line) of the first statement outside the binding.
void
_caller_location()
    PREINIT:
        const COP *cop;
    PPCODE:
        cop = vp_caller_cop(aTHX);
        if (!cop)
            XSRETURN_EMPTY;
        EXTEND(SP, 2);
        mPUSHp(CopFILE(cop), strlen(CopFILE(cop)));
        mPUSHu(CopLINE(cop));

void
version()
    PPCODE:
        EXTEND(SP, 3);
        mPUSHi(vips_version(0));
        mPUSHi(vips_version(1));
        mPUSHi(vips_version(2));

const char *
version_string()
    CODE:
        RETVAL = vips_version_string();
    OUTPUT:
        RETVAL

void
cache_set_max(int value)
    ALIAS:
        cache_set_max_files = 1
        concurrency_set     = 2
    CODE:
        switch (ix) {
        case 0:  vips_cache_set_max(value);       break;
        case 1:  vips_cache_set_max_files(value); break;
        default: vips_concurrency_set(value);     break;
        }

int
cache_get_max()
    ALIAS:
        cache_get_max_files = 1
        cache_get_size      = 2
        concurrency_get     = 3
    CODE:
        switch (ix) {
        case 0:  RETVAL = vips_cache_get_max();       break;
        case 1:  RETVAL = vips_cache_get_max_files(); break;
        case 2:  RETVAL = vips_cache_get_size();      break;
        default: RETVAL = vips_concurrency_get();     break;
        }
    OUTPUT:
        RETVAL

void
cache_set_max_mem(UV max_mem)
    CODE:
        vips_cache_set_max_mem((size_t) max_mem);

UV
cache_get_max_mem()
    CODE:
        RETVAL = vips_cache_get_max_mem();
    OUTPUT:
        RETVAL

void
leak_set(bool state)
    ALIAS:
        block_untrusted_set = 1
    CODE:
        if (ix == 0)
            vips_leak_set(state);
        else
            vips_block_untrusted_set(state);

void
operation_block_set(const char *name, bool state)
    CODE:
        vips_operation_block_set(name, state);

# No cache_drop_all(): libvips frees the cache table for good in it (it is
# meant for shutdown), and every operation crashes afterwards. To empty the
# cache, set cache_set_max(0) and then the wanted size again.

# Internal: suffixes of all savers, with repeats (file, buffer and target
# savers of one format); Vips::get_suffixes() sorts them and drops repeats.
void
_get_suffixes()
    PREINIT:
        gchar **suffixes;
        int i;
    PPCODE:
        suffixes = vips_foreign_get_suffixes();
        for (i = 0; suffixes[i]; i++)
            mXPUSHp(suffixes[i], strlen(suffixes[i]));
        g_strfreev(suffixes);

# True when libvips is at least major.minor.
bool
at_least(int major, int minor = 0)
    CODE:
        RETVAL = vips_version(0) > major
            || (vips_version(0) == major && vips_version(1) >= minor);
    OUTPUT:
        RETVAL

# Internal: prepare large string arguments, in place, to be shared rather
# than copied by the Perl code between the caller and libvips (vp_share_ready).
void
_share_ready(...)
    PREINIT:
        I32 i;
    CODE:
        for (i = 0; i < items; i++)
            if (!SvROK(ST(i)) && !SvGMAGICAL(ST(i)))
                vp_share_ready(aTHX_ ST(i));

# Internal, for tests: address of a string's buffer.
UV
_pv_address(SV *sv)
    CODE:
        RETVAL = SvPOK(sv) ? PTR2UV(SvPVX(sv)) : 0;
    OUTPUT:
        RETVAL


MODULE = Vips		PACKAGE = Vips::Object

# One DESTROY for all wrapper classes (Vips::Image, Vips::Source and
# Vips::Target inherit from Vips::Object). Only our own
# objects reach it, so there is no class check.
void
DESTROY(SV *self)
    CODE:
        if (SvROK(self))
            g_object_unref(INT2PTR(GObject *, SvIV(SvRV(self))));
