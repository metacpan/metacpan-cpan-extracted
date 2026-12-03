/*
 * vips_perl.h - helpers shared by all XS modules of PerlVips.
 *
 *   - GType lookup with caching
 *   - errors: Vips::Error exceptions
 *   - wrapping GObjects into Perl objects, filehandle -> fd
 *   - conversion between Perl values (SV) and GValue: only builtin Perl
 *     types (numbers, strings, array refs) and the wrapper classes
 *     Vips::Image / Vips::Source / Vips::Target cross the boundary
 *   - Perl code and data used by libvips threads: callbacks of custom
 *     sources / targets, strings kept by zero-copy new_from_memory
 *
 * Every XS file includes this header after perl.h / XSUB.h. All functions
 * are static, so each .so gets its own copy; VP_STATIC marks them unused-ok,
 * as no module uses all of them.
 */
#ifndef VIPS_PERL_H
#define VIPS_PERL_H

#include <vips/vips.h>

#define VP_STATIC static G_GNUC_UNUSED

#ifndef newSVbool
#define newSVbool(b) newSViv((b) ? 1 : 0)
#endif

/* ------------------------------------------------------------------------
 * GType lookup
 */

/* Enum GTypes are registered when the classes using them are initialised,
 * so after vips_init() g_type_from_name("VipsKernel") may still return 0.
 * On a miss, reference every operation class once and look again. */
static void *
vp_class_ref(GType type, void *a)
{
    (void) a;
    if (!G_TYPE_IS_ABSTRACT(type))
        g_type_class_ref(type);
    return NULL;
}

VP_STATIC GType
vp_type_from_name(const char *name)
{
    static int all_classes = 0;
    GType gtype = g_type_from_name(name);

    if (!gtype && !all_classes) {
        all_classes = 1;
        vips_type_map_all(VIPS_TYPE_OPERATION, vp_class_ref, NULL);
        gtype = g_type_from_name(name);
    }
    return gtype;
}

/* Boxed GTypes are looked up by name (the VIPS_TYPE_ARRAY_* macros can be
 * truncated to 0 on some libvips builds, see CLAUDE.md) and cached: the
 * lookup is a hash search, and these are compared for every argument. */
#define VP_CACHED_TYPE(fn, name)                    \
    VP_STATIC GType fn(void)                        \
    {                                               \
        static GType type = 0;                      \
        if (!type)                                  \
            type = vp_type_from_name(name);         \
        return type;                                \
    }
VP_CACHED_TYPE(vp_type_array_double, "VipsArrayDouble")
VP_CACHED_TYPE(vp_type_array_int,    "VipsArrayInt")
VP_CACHED_TYPE(vp_type_array_image,  "VipsArrayImage")
VP_CACHED_TYPE(vp_type_blob,         "VipsBlob")
VP_CACHED_TYPE(vp_type_ref_string,   "VipsRefString")
#define VP_TYPE_ARRAY_DOUBLE (vp_type_array_double())
#define VP_TYPE_ARRAY_INT    (vp_type_array_int())
#define VP_TYPE_ARRAY_IMAGE  (vp_type_array_image())
#define VP_TYPE_BLOB         (vp_type_blob())
#define VP_TYPE_REF_STRING   (vp_type_ref_string())

/* ------------------------------------------------------------------------
 * Errors: every error raised by the binding is a Vips::Error object with
 * message, detail (the libvips error text, may be empty), file and line.
 * The location is the first statement outside the binding's own packages,
 * found by walking the Perl call stack, so an error is reported at the
 * user's line even when it happens deep inside Vips::Image code - no
 * eval / rethrow wrappers are needed for that.
 */

static int
vp_internal_package(const char *name)
{
    static const char *const internal[] = {
        "Vips", "Vips::Error", "Vips::Object", "Vips::Operation", "Vips::Image",
        "Vips::MutableImage", "Vips::Source", "Vips::Target", "Vips::Const", NULL
    };
    int i;

    if (!name || strncmp(name, "Vips", 4) != 0)
        return 0;
    for (i = 0; internal[i]; i++)
        if (strEQ(name, internal[i]))
            return 1;
    return 0;
}

/* The statement of the user's code that (indirectly) called us. */
VP_STATIC const COP *
vp_caller_cop(pTHX)
{
    const COP *cop = PL_curcop;
    const PERL_CONTEXT *cx;
    I32 level = 0;

    while (cop && vp_internal_package(CopSTASHPV(cop))
        && (cx = caller_cx(level++, NULL)))
        cop = cx->blk_oldcop;
    return cop;
}

static SV *
vp_error_new(pTHX_ SV *message, const char *detail, STRLEN detail_len)
{
    HV *hv = newHV();
    const COP *cop = vp_caller_cop(aTHX);
    const char *file = cop ? CopFILE(cop) : NULL;

    hv_stores(hv, "message", message);
    hv_stores(hv, "detail", newSVpvn(detail ? detail : "", detail ? detail_len : 0));
    hv_stores(hv, "file", newSVpv(file ? file : "?", 0));
    hv_stores(hv, "line", newSVuv(cop ? CopLINE(cop) : 0));
    return sv_bless(newRV_noinc((SV *) hv), gv_stashpvs("Vips::Error", GV_ADD));
}

/* Throw a Vips::Error with a formatted message and an optional detail. */
G_GNUC_NORETURN VP_STATIC void
vp_croak_error(pTHX_ const char *detail, const char *fmt, ...)
{
    va_list args;
    SV *message;

    va_start(args, fmt);
    message = vnewSVpvf(fmt, &args);
    va_end(args);
    croak_sv(sv_2mortal(vp_error_new(aTHX_ message, detail,
        detail ? strlen(detail) : 0)));
}

/* Throw a Vips::Error whose detail is the libvips error buffer (which is
 * cleared). */
G_GNUC_NORETURN VP_STATIC void
vp_croak_vips(pTHX_ const char *fmt, ...)
{
    va_list args;
    SV *message, *detail;
    const char *buffer = vips_error_buffer();
    STRLEN len = strlen(buffer);

    while (len > 0 && buffer[len - 1] == '\n')
        len--;
    detail = sv_2mortal(newSVpvn(buffer, len));
    vips_error_clear();

    va_start(args, fmt);
    message = vnewSVpvf(fmt, &args);
    va_end(args);
    croak_sv(sv_2mortal(vp_error_new(aTHX_ message, SvPVX(detail), len)));
}

/* ------------------------------------------------------------------------
 * Objects and filehandles
 */

/* Wrap a GObject into a blessed Perl ref. Takes a NEW reference. */
VP_STATIC SV *
vp_wrap_object(pTHX_ gpointer object, const char *klass)
{
    SV *sv;

    if (!object)
        return newSV(0);
    g_object_ref(object);
    sv = newSV(0);
    sv_setref_pv(sv, klass, object);
    return sv;
}

/* Is sv a ref blessed into klass or a subclass? The exact class is checked
 * by comparing names (the common case: no stash lookup, no ISA walk);
 * subclasses such as Vips::MutableImage go through sv_derived_from(). */
static int
vp_isa(pTHX_ SV *sv, const char *klass)
{
    SV *rv;
    const char *name;

    if (!SvROK(sv))
        return 0;
    rv = SvRV(sv);
    if (!SvOBJECT(rv))
        return 0;
    name = HvNAME_get(SvSTASH(rv));
    return (name && strEQ(name, klass)) || sv_derived_from(sv, klass);
}

/* Unwrap a blessed Perl ref; croaks on a wrong type. No new reference. */
VP_STATIC gpointer
vp_unwrap_object(pTHX_ SV *sv, const char *klass, const char *name)
{
    if (!vp_isa(aTHX_ sv, klass))
        vp_croak_error(aTHX_ NULL, "Argument '%s' must be a %s", name, klass);
    return INT2PTR(gpointer, SvIV(SvRV(sv)));
}

VP_STATIC int
vp_is_image(pTHX_ SV *sv)
{
    return vp_isa(aTHX_ sv, "Vips::Image");
}

/* File descriptor of a Perl filehandle (glob, glob ref, IO::Handle). */
VP_STATIC int
vp_fh_fd(pTHX_ SV *fh, int output)
{
    SV *sv = SvROK(fh) ? SvRV(fh) : fh;
    IO *io = NULL;
    PerlIO *pio;
    int fd;

    if (isGV_with_GP(sv))
        io = GvIO((GV *) sv);
    else if (SvTYPE(sv) == SVt_PVIO)
        io = (IO *) sv;
    if (!io)
        vp_croak_error(aTHX_ NULL, "Not a filehandle");
    if (!(pio = output ? IoOFP(io) : IoIFP(io)))
        vp_croak_error(aTHX_ NULL, "Filehandle is not open for %s",
            output ? "output" : "input");
    if ((fd = PerlIO_fileno(pio)) < 0)
        vp_croak_error(aTHX_ NULL, "Filehandle has no file descriptor "
            "(in-memory handle?): use new_%s_handle",
            output ? "to" : "from");
    return fd;
}

/* ------------------------------------------------------------------------
 * SV <-> GValue
 */

/* Scalar or array ref -> list of SV*. A non-ref scalar becomes a list of
 * one element. Returns the number of elements; *items points into the AV
 * (or to the scalar itself). */
static SSize_t
vp_list(pTHX_ SV *sv, SV ***items, SV **single)
{
    if (SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVAV) {
        AV *av = (AV *) SvRV(sv);
        *items = AvARRAY(av);
        return av_len(av) + 1;
    }
    *single = sv;
    *items = single;
    return 1;
}

static int
vp_is_number(pTHX_ SV *sv)
{
    return sv && SvOK(sv) && !SvROK(sv) && looks_like_number(sv);
}

/* Numbers of a scalar or an array ref; *out is g_free()d by the caller. */
static SSize_t
vp_numbers(pTHX_ SV *sv, const char *name, double **out)
{
    SV **items, *single;
    SSize_t i, n = vp_list(aTHX_ sv, &items, &single);
    double *data = g_new(double, n > 0 ? n : 1);

    for (i = 0; i < n; i++) {
        if (!vp_is_number(aTHX_ items[i])) {
            g_free(data);
            vp_croak_error(aTHX_ NULL, "Argument '%s': element %ld is not a number",
                name, (long) i);
        }
        data[i] = SvNV(items[i]);
    }
    *out = data;
    return n;
}

/* Defined with the callbacks below. */
struct VpCallback;
static struct VpCallback *vp_keep_sv(pTHX_ SV *sv, const char **data, STRLEN *len);
static int vp_blob_free(void *data, void *area);

/* Set an already initialised GValue from a Perl value. Croaks on error;
 * the caller must g_value_unset() the value in any case it initialised. */
VP_STATIC void
vp_sv_to_gvalue(pTHX_ GValue *gvalue, SV *sv, const char *name)
{
    GType gtype = G_VALUE_TYPE(gvalue);
    GType fundamental = G_TYPE_FUNDAMENTAL(gtype);

    switch (gtype) {
    case G_TYPE_BOOLEAN:
        g_value_set_boolean(gvalue, SvTRUE(sv));
        return;

    case G_TYPE_INT:  case G_TYPE_UINT:
    case G_TYPE_LONG: case G_TYPE_ULONG:
    case G_TYPE_INT64: case G_TYPE_UINT64:
    case G_TYPE_FLOAT: case G_TYPE_DOUBLE:
        if (!vp_is_number(aTHX_ sv))
            vp_croak_error(aTHX_ NULL, "Argument '%s' must be a number", name);
        switch (gtype) {
        case G_TYPE_INT:    g_value_set_int(gvalue, SvIV(sv));    break;
        case G_TYPE_UINT:   g_value_set_uint(gvalue, SvUV(sv));   break;
        case G_TYPE_LONG:   g_value_set_long(gvalue, SvIV(sv));   break;
        case G_TYPE_ULONG:  g_value_set_ulong(gvalue, SvUV(sv));  break;
        case G_TYPE_INT64:  g_value_set_int64(gvalue, SvIV(sv));  break;
        case G_TYPE_UINT64: g_value_set_uint64(gvalue, SvUV(sv)); break;
        case G_TYPE_FLOAT:  g_value_set_float(gvalue, SvNV(sv));  break;
        default:            g_value_set_double(gvalue, SvNV(sv)); break;
        }
        return;

    case G_TYPE_STRING:
        if (SvROK(sv))
            vp_croak_error(aTHX_ NULL, "Argument '%s' must be a string", name);
        g_value_set_string(gvalue, SvOK(sv) ? SvPV_nolen(sv) : NULL);
        return;
    }

    if (fundamental == G_TYPE_ENUM) {
        GEnumClass *klass;
        int valid;
        IV v;

        if (!vp_is_number(aTHX_ sv))
            vp_croak_error(aTHX_ NULL, "Argument '%s' must be a number", name);
        v = SvIV(sv);
        klass = g_type_class_ref(gtype);
        valid = g_enum_get_value(klass, (gint) v) != NULL;
        g_type_class_unref(klass);
        if (!valid)
            vp_croak_error(aTHX_ NULL, "Invalid value %" IVdf " for argument '%s' (%s)",
                v, name, g_type_name(gtype));
        g_value_set_enum(gvalue, (gint) v);
    }
    else if (fundamental == G_TYPE_FLAGS) {
        GFlagsClass *klass;
        guint mask;
        UV v;

        if (!vp_is_number(aTHX_ sv))
            vp_croak_error(aTHX_ NULL, "Argument '%s' must be a number", name);
        v = SvUV(sv);
        klass = g_type_class_ref(gtype);
        mask = klass->mask;
        g_type_class_unref(klass);
        if (v & ~(UV) mask)
            vp_croak_error(aTHX_ NULL, "Invalid flags %" UVuf " for argument '%s' (%s)",
                v, name, g_type_name(gtype));
        g_value_set_flags(gvalue, (guint) v);
    }
    else if (gtype == VIPS_TYPE_IMAGE)
        g_value_set_object(gvalue,
            vp_unwrap_object(aTHX_ sv, "Vips::Image", name));
    else if (gtype == VIPS_TYPE_SOURCE)
        g_value_set_object(gvalue,
            vp_unwrap_object(aTHX_ sv, "Vips::Source", name));
    else if (gtype == VIPS_TYPE_TARGET)
        g_value_set_object(gvalue,
            vp_unwrap_object(aTHX_ sv, "Vips::Target", name));
    else if (gtype == VIPS_TYPE_INTERPOLATE) {
        VipsInterpolate *interpolate;

        if (!SvOK(sv) || SvROK(sv))
            vp_croak_error(aTHX_ NULL, "Argument '%s' must be an interpolator name "
                "(nearest, bilinear, bicubic, lbb, nohalo, vsqbs)", name);
        if (!(interpolate = vips_interpolate_new(SvPV_nolen(sv))))
            vp_croak_vips(aTHX_ "Unknown interpolator '%s' for argument '%s'",
                SvPV_nolen(sv), name);
        g_value_set_object(gvalue, interpolate);
        g_object_unref(interpolate);
    }
    else if (gtype == VP_TYPE_ARRAY_DOUBLE) {
        double *data;
        SSize_t n = vp_numbers(aTHX_ sv, name, &data);
        VipsArrayDouble *array = vips_array_double_new(data, n);

        g_free(data);
        g_value_set_boxed(gvalue, array);
        vips_area_unref(VIPS_AREA(array));
    }
    else if (gtype == VP_TYPE_ARRAY_INT) {
        double *data;
        SSize_t i, n = vp_numbers(aTHX_ sv, name, &data);
        int *ints = g_new(int, n > 0 ? n : 1);
        VipsArrayInt *array;

        for (i = 0; i < n; i++)
            ints[i] = (int) data[i];
        g_free(data);
        array = vips_array_int_new(ints, n);
        g_free(ints);
        g_value_set_boxed(gvalue, array);
        vips_area_unref(VIPS_AREA(array));
    }
    else if (gtype == VP_TYPE_ARRAY_IMAGE) {
        SV **items, *single;
        SSize_t i, n = vp_list(aTHX_ sv, &items, &single);
        VipsImage **images = g_new(VipsImage *, n > 0 ? n : 1);
        VipsArrayImage *array;

        for (i = 0; i < n; i++) {
            if (!items[i] || !vp_is_image(aTHX_ items[i])) {
                g_free(images);
                vp_croak_error(aTHX_ NULL, "Argument '%s': element %ld is not a Vips::Image",
                    name, (long) i);
            }
            images[i] = INT2PTR(VipsImage *, SvIV(SvRV(items[i])));
        }
        /* vips_array_image_new() refs every image */
        array = vips_array_image_new(images, n);
        g_free(images);
        g_value_set_boxed(gvalue, array);
        vips_area_unref(VIPS_AREA(array));
    }
    else if (gtype == VP_TYPE_BLOB) {
        STRLEN len;
        const char *data;
        VipsBlob *blob;
        struct VpCallback *kept;

        if (!SvOK(sv) || SvROK(sv))
            vp_croak_error(aTHX_ NULL, "Argument '%s' must be a string of bytes", name);
        /* Zero-copy: the blob shares the buffer of a copy-on-write copy of
         * the string, released with the blob (vp_blob_free). */
        kept = vp_keep_sv(aTHX_ sv, &data, &len);
        blob = vips_blob_new(vp_blob_free, data, len);
        VIPS_AREA(blob)->client = kept;
        g_value_set_boxed(gvalue, blob);
        vips_area_unref(VIPS_AREA(blob));
    }
    else if (gtype == VP_TYPE_REF_STRING) {
        if (!SvOK(sv) || SvROK(sv))
            vp_croak_error(aTHX_ NULL, "Argument '%s' must be a string", name);
        vips_value_set_ref_string(gvalue, SvPV_nolen(sv));
    }
    else
        vp_croak_error(aTHX_ NULL, "Argument '%s' has unsupported type %s",
            name, g_type_name(gtype));
}

/* Convert a GValue to a new Perl value (refcount 1). */
VP_STATIC SV *
vp_gvalue_to_sv(pTHX_ const GValue *gvalue)
{
    GType gtype = G_VALUE_TYPE(gvalue);
    GType fundamental = G_TYPE_FUNDAMENTAL(gtype);

    switch (gtype) {
    case G_TYPE_BOOLEAN: return newSVbool(g_value_get_boolean(gvalue));
    case G_TYPE_INT:     return newSViv(g_value_get_int(gvalue));
    case G_TYPE_UINT:    return newSVuv(g_value_get_uint(gvalue));
    case G_TYPE_LONG:    return newSViv(g_value_get_long(gvalue));
    case G_TYPE_ULONG:   return newSVuv(g_value_get_ulong(gvalue));
    case G_TYPE_INT64:   return newSViv(g_value_get_int64(gvalue));
    case G_TYPE_UINT64:  return newSVuv(g_value_get_uint64(gvalue));
    case G_TYPE_FLOAT:   return newSVnv(g_value_get_float(gvalue));
    case G_TYPE_DOUBLE:  return newSVnv(g_value_get_double(gvalue));
    case G_TYPE_STRING: {
        const char *s = g_value_get_string(gvalue);
        return s ? newSVpv(s, 0) : newSV(0);
    }
    }

    if (fundamental == G_TYPE_ENUM)
        return newSViv(g_value_get_enum(gvalue));
    if (fundamental == G_TYPE_FLAGS)
        return newSVuv(g_value_get_flags(gvalue));
    if (gtype == VIPS_TYPE_IMAGE)
        return vp_wrap_object(aTHX_ g_value_get_object(gvalue), "Vips::Image");
    if (gtype == VIPS_TYPE_SOURCE)
        return vp_wrap_object(aTHX_ g_value_get_object(gvalue), "Vips::Source");
    if (gtype == VIPS_TYPE_TARGET)
        return vp_wrap_object(aTHX_ g_value_get_object(gvalue), "Vips::Target");
    if (gtype == VP_TYPE_ARRAY_DOUBLE) {
        int i, n = 0;
        double *data;
        AV *av = newAV();

        if (g_value_get_boxed(gvalue)
            && (data = vips_value_get_array_double(gvalue, &n)))
            for (i = 0; i < n; i++)
                av_push(av, newSVnv(data[i]));
        return newRV_noinc((SV *) av);
    }
    if (gtype == VP_TYPE_ARRAY_INT) {
        int i, n = 0;
        int *data;
        AV *av = newAV();

        if (g_value_get_boxed(gvalue)
            && (data = vips_value_get_array_int(gvalue, &n)))
            for (i = 0; i < n; i++)
                av_push(av, newSViv(data[i]));
        return newRV_noinc((SV *) av);
    }
    if (gtype == VP_TYPE_ARRAY_IMAGE) {
        int i, n = 0;
        VipsImage **images;
        AV *av = newAV();

        if (g_value_get_boxed(gvalue)
            && (images = vips_value_get_array_image(gvalue, &n)))
            for (i = 0; i < n; i++)
                av_push(av, vp_wrap_object(aTHX_ images[i], "Vips::Image"));
        return newRV_noinc((SV *) av);
    }
    if (gtype == VP_TYPE_BLOB) {
        size_t len = 0;
        const void *data;

        if (!g_value_get_boxed(gvalue))
            return newSV(0);
        data = vips_value_get_blob(gvalue, &len);
        return newSVpvn(data ? (const char *) data : "", len);
    }
    if (gtype == VP_TYPE_REF_STRING) {
        size_t len = 0;
        const char *s;

        if (!g_value_get_boxed(gvalue))
            return newSV(0);
        s = vips_value_get_ref_string(gvalue, &len);
        return s ? newSVpvn(s, len) : newSV(0);
    }

    vp_croak_error(aTHX_ NULL, "Unsupported value type %s", g_type_name(gtype));
}

/* ------------------------------------------------------------------------
 * Perl code and Perl data used by libvips (custom source / target signals,
 * string buffers of new_from_memory).
 *
 * libvips may emit the signals - and drop the last reference to an object -
 * from its worker threads while the Perl thread is blocked inside a libvips
 * call, so the interpreter is saved when the callback is made and made
 * current in the worker thread.
 *
 * Several worker threads may do that at the same time (e.g. two images from
 * custom sources composited together), and with ithreads several
 * interpreters exist. One interpreter must never run in two threads at
 * once, so every entry into Perl from a libvips thread holds one
 * process-wide recursive lock (vp_lock).
 *
 * A Perl exception never unwinds through libvips: callbacks run under G_EVAL
 * and errors are turned into libvips errors (-1 result).
 */
typedef struct VpCallback {
#ifdef MULTIPLICITY
    PerlInterpreter *perl;
#endif
    SV *code;           /* code ref, or the kept string for vp_keep_sv() */
} VpCallback;

#ifdef MULTIPLICITY
#define VP_CALLBACK_CONTEXT(cb) \
    dTHXa((cb)->perl); PERL_SET_CONTEXT((cb)->perl)
#else
#define VP_CALLBACK_CONTEXT(cb) dNOOP
#endif

/* The lock is shared by all PerlVips .so files: it is created once by
 * Vips.xs BOOT (vp_lock_init) and stored as qdata of a GType, which is
 * process-wide in GObject. */
#define VP_LOCK_QUARK "perl-vips-callback-lock"

static GRecMutex *
vp_lock(void)
{
    static GRecMutex *lock = NULL;

    if (!lock)
        lock = (GRecMutex *) g_type_get_qdata(VIPS_TYPE_OBJECT,
            g_quark_from_static_string(VP_LOCK_QUARK));
    if (!lock)
        g_error("PerlVips: callback lock is not initialised");
    return lock;
}

VP_STATIC void
vp_lock_init(void)
{
    GQuark quark = g_quark_from_static_string(VP_LOCK_QUARK);

    if (!g_type_get_qdata(VIPS_TYPE_OBJECT, quark)) {
        GRecMutex *lock = g_new0(GRecMutex, 1);
        g_rec_mutex_init(lock);
        g_type_set_qdata(VIPS_TYPE_OBJECT, quark, lock);
    }
}

#define VP_LOCK()   g_rec_mutex_lock(vp_lock())
#define VP_UNLOCK() g_rec_mutex_unlock(vp_lock())

/* Set from perl_destruct(): after that, callbacks freed by libvips at exit
 * (e.g. from its operation cache in vips_shutdown) must not touch Perl. */
static int vp_perl_gone G_GNUC_UNUSED = 0;

VP_STATIC void
vp_mark_perl_gone(pTHX_ void *ptr)
{
    PERL_UNUSED_VAR(ptr);
    vp_perl_gone = 1;
}

/* Call from BOOT of every module that creates callbacks or kept strings. */
#define VP_CALLBACK_BOOT() call_atexit(vp_mark_perl_gone, NULL)

VP_STATIC void
vp_callback_destroy(gpointer data)
{
    VpCallback *cb = (VpCallback *) data;

    if (!vp_perl_gone) {
        VP_LOCK();
        {
            VP_CALLBACK_CONTEXT(cb);
            SvREFCNT_dec(cb->code);
        }
        VP_UNLOCK();
    }
    g_free(cb);
}

static void
vp_callback_free(gpointer data, GClosure *closure)
{
    PERL_UNUSED_VAR(closure);
    vp_callback_destroy(data);
}

static VpCallback *
vp_callback_alloc(pTHX_ SV *sv)
{
    VpCallback *cb = g_new0(VpCallback, 1);

#ifdef MULTIPLICITY
    cb->perl = aTHX;
#endif
    cb->code = sv;
    return cb;
}

/* Connect a Perl code ref to a signal of a custom source / target. */
VP_STATIC void
vp_callback_connect(pTHX_ gpointer object, const char *signal,
    GCallback handler, SV *code)
{
    if (!SvROK(code) || SvTYPE(SvRV(code)) != SVt_PVCV)
        vp_croak_error(aTHX_ NULL, "Callback '%s' must be a code reference", signal);
    g_signal_connect_data(object, signal, handler,
        vp_callback_alloc(aTHX_ newSVsv(code)), vp_callback_free, 0);
}

/* Perl shares a string buffer through copy-on-write only when it has a spare
 * byte for the share count and little unused room: it would rather copy than
 * pin the waste. A string built by appending (an HTTP body, a file read in
 * chunks) has a lot, so every copy of it, in Perl code or in vp_keep_sv(),
 * is a full one. Trim the room of a large string; its value does not change. */
#define VP_SHARE_MIN 16384

VP_STATIC void
vp_share_ready(pTHX_ SV *sv)
{
    if (SvPOK(sv) && !SvIsCOW(sv) && !SvOOK(sv) && !SvREADONLY(sv) && SvLEN(sv)
            && SvCUR(sv) >= VP_SHARE_MIN
            && (SvLEN(sv) < SvCUR(sv) + 2 || SvLEN(sv) > SvCUR(sv) + 64))
        SvPV_renew(sv, SvCUR(sv) + 2);
}

/* Keep a Perl string alive, unchanged, for as long as object uses its buffer
 * (zero-copy new_from_memory). The private copy shares the buffer through
 * Perl's copy-on-write, so usually nothing is copied; if the caller changes
 * its string later, Perl copies on the caller's side and our buffer stays
 * as it was.
 *
 * vp_keep_sv() returns the holder and sets *data / *len to the buffer to hand
 * to libvips; vp_keep_attach() ties the holder to the object made from it
 * (on failure to make the object, release it with vp_callback_destroy()). */
static VpCallback *
vp_keep_sv(pTHX_ SV *sv, const char **data, STRLEN *len)
{
    SV *copy;

    if (!SvOK(sv) || SvROK(sv))
        vp_croak_error(aTHX_ NULL, "Data must be a string of bytes");
    SvGETMAGIC(sv);
    vp_share_ready(aTHX_ sv);
    /* Perl enables copy-on-write sharing in sv_setsv only for the core, as
     * old XS code may write into SvPVX directly. We never write into this
     * buffer, so ask for it explicitly. */
    copy = newSV(0);
    sv_setsv_flags(copy, sv, SV_COW_SHARED_HASH_KEYS | SV_COW_OTHER_PVS);
    if (SvUTF8(copy) && !sv_utf8_downgrade(copy, TRUE)) {
        SvREFCNT_dec(copy);
        vp_croak_error(aTHX_ NULL, "Wide character in data: data must be a string of bytes");
    }
    *data = SvPV(copy, *len);
    return vp_callback_alloc(aTHX_ copy);
}

/* VipsBlob free function for a string kept by vp_keep_sv() (area->client). */
static int
vp_blob_free(void *data, void *area)
{
    PERL_UNUSED_VAR(data);
    vp_callback_destroy(((VipsArea *) area)->client);
    return 0;
}

VP_STATIC void
vp_keep_attach(gpointer object, VpCallback *kept)
{
    g_object_set_data_full(G_OBJECT(object), "perl-vips-data", kept,
        vp_callback_destroy);
}

/* Call cb->code with the arguments already pushed by the caller between
 * PUSHMARK and PUTBACK. Returns the scalar result (mortal, may be undef),
 * or NULL when the callback died; in that case the error is recorded in the
 * libvips error buffer. Must be called between ENTER/SAVETMPS and
 * FREETMPS/LEAVE. */
static SV *
vp_callback_call(pTHX_ VpCallback *cb, const char *what)
{
    dSP;
    int count;
    SV *result = NULL;

    count = call_sv(cb->code, G_SCALAR | G_EVAL);
    SPAGAIN;
    if (count == 1)
        result = POPs;
    PUTBACK;

    if (SvTRUE(ERRSV)) {
        vips_error("perl", "%s callback died: %s", what, SvPV_nolen(ERRSV));
        return NULL;
    }
    return result ? result : &PL_sv_undef;
}

/* Bytes of a callback result without croaking (a croak must not unwind
 * through libvips). Returns NULL and records a libvips error otherwise. */
static const char *
vp_callback_bytes(pTHX_ SV *sv, const char *what, STRLEN *len)
{
    if (!SvOK(sv)) {
        vips_error("perl", "%s callback returned undef", what);
        return NULL;
    }
    if (SvROK(sv)) {
        vips_error("perl", "%s callback must return a string", what);
        return NULL;
    }
    if (SvUTF8(sv) && !sv_utf8_downgrade(sv, TRUE)) {
        vips_error("perl", "%s callback returned wide characters", what);
        return NULL;
    }
    return SvPV(sv, *len);
}

/*
 * Signal handlers of VipsSourceCustom and VipsTargetCustom. The "read" and
 * "seek" signals have the same signature in both classes, so one handler
 * serves both; the instance is not used. Each one enters Perl under the
 * process-wide lock.
 */

/* "read": callback gets the wanted length and returns a string of at most
 * that many bytes; '' means end of file, undef or die an error. */
VP_STATIC gint64
vp_signal_read(gpointer instance, void *buffer, gint64 length, gpointer user_data)
{
    VpCallback *cb = (VpCallback *) user_data;
    gint64 result = -1;

    PERL_UNUSED_VAR(instance);
    VP_LOCK();
    {
        VP_CALLBACK_CONTEXT(cb);
        dSP;
        SV *ret;
        const char *data;
        STRLEN len;

        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        mXPUSHi((IV) length);
        PUTBACK;

        if ((ret = vp_callback_call(aTHX_ cb, "read"))
            && (data = vp_callback_bytes(aTHX_ ret, "read", &len))) {
            if ((gint64) len > length)
                vips_error("perl", "read callback returned %lu bytes, %ld requested",
                    (unsigned long) len, (long) length);
            else {
                memcpy(buffer, data, len);
                result = len;
            }
        }

        FREETMPS;
        LEAVE;
    }
    VP_UNLOCK();
    return result;
}

/* "seek": callback (offset, whence) returns the new position, or -1 /
 * undef when the stream can't seek. */
VP_STATIC gint64
vp_signal_seek(gpointer instance, gint64 offset, int whence, gpointer user_data)
{
    VpCallback *cb = (VpCallback *) user_data;
    gint64 result = -1;

    PERL_UNUSED_VAR(instance);
    VP_LOCK();
    {
        VP_CALLBACK_CONTEXT(cb);
        dSP;
        SV *ret;

        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        mXPUSHi((IV) offset);
        mXPUSHi(whence);
        PUTBACK;

        if ((ret = vp_callback_call(aTHX_ cb, "seek")) && vp_is_number(aTHX_ ret))
            result = SvIV(ret);

        FREETMPS;
        LEAVE;
    }
    VP_UNLOCK();
    return result;
}

/* "write" (targets): callback gets a byte string and returns the number of
 * bytes written (undef means all of them); -1 or die means an error. */
VP_STATIC gint64
vp_signal_write(gpointer instance, const void *data, gint64 length, gpointer user_data)
{
    VpCallback *cb = (VpCallback *) user_data;
    gint64 result = -1;

    PERL_UNUSED_VAR(instance);
    VP_LOCK();
    {
        VP_CALLBACK_CONTEXT(cb);
        dSP;
        SV *ret;

        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        mXPUSHp((const char *) data, (STRLEN) length);
        PUTBACK;

        if ((ret = vp_callback_call(aTHX_ cb, "write"))) {
            if (!SvOK(ret))
                result = length;
            else if (vp_is_number(aTHX_ ret))
                result = SvIV(ret);
            else
                vips_error("perl", "%s", "write callback must return a number");
        }

        FREETMPS;
        LEAVE;
    }
    VP_UNLOCK();
    return result;
}

/* "end" (targets): return value ignored, die means an error. */
VP_STATIC int
vp_signal_end(gpointer instance, gpointer user_data)
{
    VpCallback *cb = (VpCallback *) user_data;
    int result;

    PERL_UNUSED_VAR(instance);
    VP_LOCK();
    {
        VP_CALLBACK_CONTEXT(cb);
        dSP;

        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        PUTBACK;

        result = vp_callback_call(aTHX_ cb, "end") ? 0 : -1;

        FREETMPS;
        LEAVE;
    }
    VP_UNLOCK();
    return result;
}

/* "eval" / "posteval" of an image with progress reporting: the callback
 * gets percent, eta, run, tpels, npels as name => value pairs; a defined
 * false result (or an exception) cancels the evaluation with
 * vips_image_set_kill(), and the operation being evaluated then fails. */
VP_STATIC void
vp_signal_eval(VipsImage *image, VipsProgress *progress, gpointer user_data)
{
    VpCallback *cb = (VpCallback *) user_data;

    VP_LOCK();
    {
        VP_CALLBACK_CONTEXT(cb);
        dSP;
        SV *ret;

        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        EXTEND(SP, 10);
        mPUSHp("percent", 7); mPUSHi(progress->percent);
        mPUSHp("eta", 3);     mPUSHi(progress->eta);
        mPUSHp("run", 3);     mPUSHi(progress->run);
        mPUSHp("tpels", 5);   mPUSHi((IV) progress->tpels);
        mPUSHp("npels", 5);   mPUSHi((IV) progress->npels);
        PUTBACK;

        ret = vp_callback_call(aTHX_ cb, "progress");
        if (!ret || (SvOK(ret) && !SvTRUE(ret)))
            vips_image_set_kill(image, TRUE);

        FREETMPS;
        LEAVE;
    }
    VP_UNLOCK();
}

#endif /* VIPS_PERL_H */
