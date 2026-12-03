#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <vips/vips.h>

#include "vips_perl.h"

typedef VipsSource * Vips__Source;
typedef VipsTarget * Vips__Target;

MODULE = Vips::Source		PACKAGE = Vips::Source

PROTOTYPES: DISABLE

BOOT:
    VP_CALLBACK_BOOT();

Vips::Source
new_from_file(const char *class, const char *filename)
    CODE:
        PERL_UNUSED_VAR(class);
        if (!(RETVAL = vips_source_new_from_file(filename)))
            vp_croak_vips(aTHX_ "Can't create source from %s", filename);
    OUTPUT:
        RETVAL

Vips::Source
new_from_descriptor(const char *class, SV *fh)
    PREINIT:
        int fd;
    CODE:
        PERL_UNUSED_VAR(class);
        fd = vp_fh_fd(aTHX_ fh, 0);
        if (!(RETVAL = vips_source_new_from_descriptor(fd)))
            vp_croak_vips(aTHX_ "Can't create source from descriptor %d", fd);
    OUTPUT:
        RETVAL

# Zero-copy, see Vips::Image::new_from_memory.
Vips::Source
new_from_memory(const char *class, SV *sv)
    PREINIT:
        const char *data;
        STRLEN size;
        VpCallback *kept;
    CODE:
        PERL_UNUSED_VAR(class);
        kept = vp_keep_sv(aTHX_ sv, &data, &size);
        if (!(RETVAL = vips_source_new_from_memory(data, size))) {
            vp_callback_destroy(kept);
            vp_croak_vips(aTHX_ "Can't create source from %s", "memory");
        }
        vp_keep_attach(RETVAL, kept);
    OUTPUT:
        RETVAL

Vips::Source
new_from_target(const char *class, Vips::Target target)
    CODE:
        PERL_UNUSED_VAR(class);
        if (!(RETVAL = vips_source_new_from_target(target)))
            vp_croak_vips(aTHX_ "Can't create source from %s", "target");
    OUTPUT:
        RETVAL

# Internal: see new_from_callbacks() in Source.pm.
Vips::Source
_new_custom(const char *class, SV *read_cb, SV *seek_cb)
    PREINIT:
        VipsSourceCustom *custom;
    CODE:
        PERL_UNUSED_VAR(class);
        custom = vips_source_custom_new();
        RETVAL = VIPS_SOURCE(custom);
        vp_callback_connect(aTHX_ custom, "read", G_CALLBACK(vp_signal_read), read_cb);
        if (SvOK(seek_cb))
            vp_callback_connect(aTHX_ custom, "seek", G_CALLBACK(vp_signal_seek), seek_cb);
    OUTPUT:
        RETVAL

bool
is_file(Vips::Source self)
    ALIAS:
        is_mappable = 1
    CODE:
        RETVAL = ix == 0 ? vips_source_is_file(self) : vips_source_is_mappable(self);
    OUTPUT:
        RETVAL

SV *
filename(Vips::Source self)
    PREINIT:
        const char *name;
    CODE:
        name = vips_connection_filename(VIPS_CONNECTION(self));
        RETVAL = name ? newSVpv(name, 0) : newSV(0);
    OUTPUT:
        RETVAL
