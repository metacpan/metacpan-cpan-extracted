#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <vips/vips.h>

#include "vips_perl.h"

typedef VipsTarget * Vips__Target;

/* Perl string with the data of the blob of a finished memory target. The
 * memory is taken over, as vips_image_write_to_buffer() does, when it is
 * plain malloc memory nobody else holds (the target and our reference) and
 * Perl strings use the same allocator; the blob is left empty. Otherwise the
 * data is copied. */
static SV *
vp_steal_area(pTHX_ VipsArea *area)
{
#if !defined(MYMALLOC) && !defined(PERL_TRACK_MEMPOOL) && GLIB_CHECK_VERSION(2, 46, 0)
    if (area->data && area->count == 2 &&
            area->free_fn == (VipsCallbackFn) vips_area_free_cb) {
        size_t len = area->length;
        char *data = (char *) g_realloc(area->data, len + 1);
        SV *sv = newSV(0);

        area->data = NULL;
        area->length = 0;
        area->free_fn = NULL;
        data[len] = '\0';
        sv_usepvn_flags(sv, data, len, SV_HAS_TRAILING_NUL);
        return sv;
    }
#endif
    return newSVpvn(area->data ? (const char *) area->data : "", area->length);
}

MODULE = Vips::Target		PACKAGE = Vips::Target

PROTOTYPES: DISABLE

BOOT:
    VP_CALLBACK_BOOT();

Vips::Target
new_to_file(const char *class, const char* filename)
    CODE:
        PERL_UNUSED_VAR(class);
        if (!(RETVAL = vips_target_new_to_file(filename)))
            vp_croak_vips(aTHX_ "Can't create target for %s", filename);
    OUTPUT:
        RETVAL

Vips::Target
new_to_descriptor(const char *class, SV *fh)
    PREINIT:
        int fd;
    CODE:
        PERL_UNUSED_VAR(class);
        fd = vp_fh_fd(aTHX_ fh, 1);
        if (!(RETVAL = vips_target_new_to_descriptor(fd)))
            vp_croak_vips(aTHX_ "Can't create target for descriptor %d", fd);
    OUTPUT:
        RETVAL

Vips::Target
new_to_memory(const char *class)
    CODE:
        PERL_UNUSED_VAR(class);
        if (!(RETVAL = vips_target_new_to_memory()))
            vp_croak_vips(aTHX_ "Can't create target for %s", "memory");
    OUTPUT:
        RETVAL

# Internal: see new_to_callbacks() in Target.pm.
Vips::Target
_new_custom(const char *class, SV *write_cb, SV *end_cb, SV *read_cb, SV *seek_cb)
    PREINIT:
        VipsTargetCustom *custom;
    CODE:
        PERL_UNUSED_VAR(class);
        custom = vips_target_custom_new();
        RETVAL = VIPS_TARGET(custom);
        vp_callback_connect(aTHX_ custom, "write", G_CALLBACK(vp_signal_write), write_cb);
        if (SvOK(end_cb))
            vp_callback_connect(aTHX_ custom, "end", G_CALLBACK(vp_signal_end), end_cb);
        if (SvOK(read_cb))
            vp_callback_connect(aTHX_ custom, "read", G_CALLBACK(vp_signal_read), read_cb);
        if (SvOK(seek_cb))
            vp_callback_connect(aTHX_ custom, "seek", G_CALLBACK(vp_signal_seek), seek_cb);
    OUTPUT:
        RETVAL

SV *
blob(Vips::Target self)
    PREINIT:
        VipsBlob *blob = NULL;
        size_t size;
        const void *data;
    CODE:
        g_object_get(self, "blob", &blob, NULL);
        if (!blob)
            XSRETURN_UNDEF;
        data = vips_blob_get(blob, &size);
        RETVAL = newSVpvn(data ? (const char *) data : "", size);
        vips_area_unref(VIPS_AREA(blob));
    OUTPUT:
        RETVAL

# Internal, for write_to_buffer(): the result of a private memory target,
# without a copy where possible. The target's blob is empty afterwards.
SV *
_steal_blob(Vips::Target self)
    PREINIT:
        VipsBlob *blob = NULL;
    CODE:
        g_object_get(self, "blob", &blob, NULL);
        if (!blob)
            XSRETURN_UNDEF;
        RETVAL = vp_steal_area(aTHX_ VIPS_AREA(blob));
        vips_area_unref(VIPS_AREA(blob));
    OUTPUT:
        RETVAL
