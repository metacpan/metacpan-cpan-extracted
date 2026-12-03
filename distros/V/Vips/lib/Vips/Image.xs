#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <vips/vips.h>

#include "vips_perl.h"

typedef VipsImage * Vips__Image;

/* Type names accepted by set_type() -> GType. */
static GType
vp_meta_type(pTHX_ const char *type)
{
    if (strEQ(type, "int"))
        return G_TYPE_INT;
    if (strEQ(type, "double"))
        return G_TYPE_DOUBLE;
    if (strEQ(type, "string"))
        return VP_TYPE_REF_STRING;
    if (strEQ(type, "blob"))
        return VP_TYPE_BLOB;
    if (strEQ(type, "array_int"))
        return VP_TYPE_ARRAY_INT;
    if (strEQ(type, "array_double"))
        return VP_TYPE_ARRAY_DOUBLE;
    if (strEQ(type, "image"))
        return VIPS_TYPE_IMAGE;
    vp_croak_error(aTHX_ NULL, "Unknown metadata type '%s' (expected int, double, "
        "string, blob, array_int, array_double or image)", type);
}

MODULE = Vips::Image		PACKAGE = Vips::Image

PROTOTYPES: DISABLE

BOOT:
    VP_CALLBACK_BOOT();

int
width(Vips::Image self)
    ALIAS:
        height         = 1
        bands          = 2
        format         = 3
        interpretation = 4
        coding         = 5
        xoffset        = 6
        yoffset        = 7
    CODE:
        switch (ix) {
        case 0:  RETVAL = vips_image_get_width(self);          break;
        case 1:  RETVAL = vips_image_get_height(self);         break;
        case 2:  RETVAL = vips_image_get_bands(self);          break;
        case 3:  RETVAL = vips_image_get_format(self);         break;
        case 4:  RETVAL = vips_image_get_interpretation(self); break;
        case 5:  RETVAL = vips_image_get_coding(self);         break;
        case 6:  RETVAL = vips_image_get_xoffset(self);        break;
        default: RETVAL = vips_image_get_yoffset(self);        break;
        }
    OUTPUT:
        RETVAL

double
xres(Vips::Image self)
    ALIAS:
        yres = 1
    CODE:
        RETVAL = ix == 0 ? vips_image_get_xres(self) : vips_image_get_yres(self);
    OUTPUT:
        RETVAL

SV *
filename(Vips::Image self)
    PREINIT:
        const char *name;
    CODE:
        name = vips_image_get_filename(self);
        RETVAL = name ? newSVpv(name, 0) : newSV(0);
    OUTPUT:
        RETVAL

bool
hasalpha(Vips::Image self)
    CODE:
        RETVAL = vips_image_hasalpha(self);
    OUTPUT:
        RETVAL

SV *
get(Vips::Image self, const char *name)
    PREINIT:
        GValue gvalue = G_VALUE_INIT;
    CODE:
        if (vips_image_get(self, name, &gvalue))
            vp_croak_vips(aTHX_ "Can't get metadata field '%s'", name);
        RETVAL = vp_gvalue_to_sv(aTHX_ &gvalue);
        g_value_unset(&gvalue);
    OUTPUT:
        RETVAL

# GType name of a metadata field ('gint', 'VipsRefString', 'VipsBlob', ...),
# or undef when the field is missing.
SV *
get_typeof(Vips::Image self, const char *name)
    ALIAS:
        _get_typeof = 1
    PREINIT:
        GType gtype;
    CODE:
        PERL_UNUSED_VAR(ix);
        gtype = vips_image_get_typeof(self, name);
        RETVAL = gtype ? newSVpv(g_type_name(gtype), 0) : newSV(0);
    OUTPUT:
        RETVAL

void
get_fields(Vips::Image self)
    PREINIT:
        gchar **fields;
        int i;
    PPCODE:
        fields = vips_image_get_fields(self);
        for (i = 0; fields[i]; i++)
            mXPUSHp(fields[i], strlen(fields[i]));
        g_strfreev(fields);

# Internal: public set_type() lives in Vips::MutableImage.
void
_set_type(Vips::Image self, const char *type, const char *name, SV *value)
    PREINIT:
        GValue gvalue = G_VALUE_INIT;
    CODE:
        g_value_init(&gvalue, vp_meta_type(aTHX_ type));
        vp_sv_to_gvalue(aTHX_ &gvalue, value, name);
        vips_image_set(self, name, &gvalue);
        g_value_unset(&gvalue);

# Internal: public remove() lives in Vips::MutableImage.
bool
_remove(Vips::Image self, const char *name)
    CODE:
        RETVAL = vips_image_remove(self, name);
    OUTPUT:
        RETVAL

# Internal: matrix image from a flat arrayref of numbers.
Vips::Image
_new_matrix(const char *class, int width, int height, SV *values)
    PREINIT:
        double *data;
        SSize_t n;
    CODE:
        PERL_UNUSED_VAR(class);
        n = vp_numbers(aTHX_ values, "matrix", &data);
        if (n != (SSize_t) width * height) {
            g_free(data);
            vp_croak_error(aTHX_ NULL, "Matrix needs %d values, got %ld",
                width * height, (long) n);
        }
        RETVAL = vips_image_new_matrix_from_array(width, height, data, n);
        g_free(data);
        if (!RETVAL)
            vp_croak_vips(aTHX_ "Can't create %s image", "matrix");
    OUTPUT:
        RETVAL

# Constant image matching self: size, format, interpretation, resolution
# and offset from self, one band per value (vips_image_new_from_image).
Vips::Image
new_from_image(SV *self, SV *value)
    PREINIT:
        double *c;
        SSize_t n;
    CODE:
        if (!vp_is_image(aTHX_ self))
            vp_croak_error(aTHX_ NULL, "new_from_image must be called on an image");
        n = vp_numbers(aTHX_ value, "value", &c);
        if (n < 1) {
            g_free(c);
            vp_croak_error(aTHX_ NULL, "new_from_image: no values");
        }
        RETVAL = vips_image_new_from_image(
            (VipsImage *) vp_unwrap_object(aTHX_ self, "Vips::Image", "self"), c, (int) n);
        g_free(c);
        if (!RETVAL)
            vp_croak_vips(aTHX_ "Can't create %s image", "constant");
    OUTPUT:
        RETVAL

Vips::Image
copy_memory(Vips::Image self)
    CODE:
        if (!(RETVAL = vips_image_copy_memory(self)))
            vp_croak_vips(aTHX_ "Can't copy image to %s", "memory");
    OUTPUT:
        RETVAL

# Zero-copy: the image uses the buffer of a private copy of the Perl string
# (shared with the caller through copy-on-write), kept until the image is
# finalised. Changing the caller's string later does not affect the image.
Vips::Image
new_from_memory(const char *class, SV *data, int width, int height, int bands, int format)
    PREINIT:
        STRLEN len;
        const char *buf;
        VpCallback *kept;
    CODE:
        PERL_UNUSED_VAR(class);
        kept = vp_keep_sv(aTHX_ data, &buf, &len);
        if (!(RETVAL = vips_image_new_from_memory(buf, len,
                width, height, bands, (VipsBandFormat) format))) {
            vp_callback_destroy(kept);
            vp_croak_vips(aTHX_ "Can't create image from %s", "memory");
        }
        vp_keep_attach(RETVAL, kept);
    OUTPUT:
        RETVAL

# The pixels are written straight into the Perl string: a memory image is
# made over the string's buffer and the image is written into it (what
# vips_image_write_to_memory() does with a buffer of its own, which would
# then have to be copied).
SV *
write_to_memory(Vips::Image self)
    PREINIT:
        VipsImage *out;
        size_t len;
    CODE:
        len = VIPS_IMAGE_SIZEOF_IMAGE(self);
        RETVAL = newSV(len + 1);
        SvPOK_on(RETVAL);
        out = vips_image_new_from_memory(SvPVX(RETVAL), len,
            vips_image_get_width(self), vips_image_get_height(self),
            vips_image_get_bands(self), vips_image_get_format(self));
        if (!out || vips_image_write(self, out)) {
            if (out)
                g_object_unref(out);
            SvREFCNT_dec(RETVAL);
            vp_croak_vips(aTHX_ "Can't write image to %s", "memory");
        }
        g_object_unref(out);
        SvCUR_set(RETVAL, len);
        *SvEND(RETVAL) = '\0';
    OUTPUT:
        RETVAL

# '309x309 uchar, 3 bands, srgb' - for logs and debugging.
SV *
describe(Vips::Image self)
    CODE:
        RETVAL = newSVpvf("%dx%d %s, %d band%s, %s",
            vips_image_get_width(self), vips_image_get_height(self),
            vips_enum_nick(VIPS_TYPE_BAND_FORMAT, vips_image_get_format(self)),
            vips_image_get_bands(self), vips_image_get_bands(self) == 1 ? "" : "s",
            vips_enum_nick(VIPS_TYPE_INTERPRETATION, vips_image_get_interpretation(self)));
    OUTPUT:
        RETVAL

# Raw pixels of a rectangle, computed through a region (no operation, no
# copy besides the one into the string): width * height * bands pixels in
# the image's format, row by row.
SV *
fetch(Vips::Image self, int left, int top, int width, int height)
    PREINIT:
        VipsRect rect, image_rect;
        VipsRegion *region;
        size_t line;
        char *dst;
        int y;
    CODE:
        rect.left = left; rect.top = top; rect.width = width; rect.height = height;
        image_rect.left = 0; image_rect.top = 0;
        image_rect.width = vips_image_get_width(self);
        image_rect.height = vips_image_get_height(self);
        if (width <= 0 || height <= 0 || !vips_rect_includesrect(&image_rect, &rect))
            vp_croak_error(aTHX_ NULL, "fetch: rectangle %dx%d at %d,%d is outside "
                "the %dx%d image", width, height, left, top,
                image_rect.width, image_rect.height);

        if (!(region = vips_region_new(self)))
            vp_croak_vips(aTHX_ "Can't make a region of the %s", "image");
        if (vips_region_prepare(region, &rect)) {
            g_object_unref(region);
            vp_croak_vips(aTHX_ "Can't compute the %s", "rectangle");
        }
        line = (size_t) width * VIPS_IMAGE_SIZEOF_PEL(self);
        RETVAL = newSV(line * height + 1);
        SvPOK_on(RETVAL);
        dst = SvPVX(RETVAL);
        for (y = 0; y < height; y++)
            memcpy(dst + (size_t) y * line, VIPS_REGION_ADDR(region, left, top + y), line);
        SvCUR_set(RETVAL, line * height);
        *SvEND(RETVAL) = '\0';
        g_object_unref(region);
    OUTPUT:
        RETVAL

# Internal: a private copy of the pixels in memory, for a draw operation
# outside mutate() (vips_image_write into a new memory image: one call, no
# operation cache involved).
Vips::Image
_private_copy(Vips::Image self)
    CODE:
        RETVAL = vips_image_new_memory();
        if (vips_image_write(self, RETVAL)) {
            g_object_unref(RETVAL);
            vp_croak_vips(aTHX_ "Can't copy the image to %s", "memory");
        }
    OUTPUT:
        RETVAL

# Internal: see with_progress() in Image.pm. Progress signals of the
# pipeline downstream of self go to the callback.
void
_set_progress(Vips::Image self, SV *code)
    CODE:
        vp_callback_connect(aTHX_ self, "eval", G_CALLBACK(vp_signal_eval), code);
        vp_callback_connect(aTHX_ self, "posteval", G_CALLBACK(vp_signal_eval), code);
        vips_image_set_progress(self, TRUE);

# Internal, for tests: address of the pixels of a memory image (0 if none).
UV
_data_address(Vips::Image self)
    CODE:
        RETVAL = PTR2UV(self->data);
    OUTPUT:
        RETVAL

# Internal, for tests: address of the data of a blob field (0 if none).
UV
_blob_address(Vips::Image self, const char *name)
    PREINIT:
        const void *data;
        size_t len;
    CODE:
        RETVAL = vips_image_get_blob(self, name, &data, &len) ? 0 : PTR2UV(data);
        vips_error_clear();
    OUTPUT:
        RETVAL
