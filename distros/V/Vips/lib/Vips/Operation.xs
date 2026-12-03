#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <vips/vips.h>
#include <vips/operation.h>

#include "vips_perl.h"

typedef VipsSource    * Vips__Source;

/* Collects non-abstract operation types for _operations(). */
static void *
vp_collect_type(GType type, void *a)
{
    if (!G_TYPE_IS_ABSTRACT(type))
        g_array_append_val((GArray *) a, type);
    return NULL;
}

/* Look up argument name of op and check its direction (VIPS_ARGUMENT_INPUT
 * or VIPS_ARGUMENT_OUTPUT); croaks otherwise. */
static void
vp_op_argument(pTHX_ VipsOperation *op, const char *name, int direction,
    GParamSpec **pspec, VipsArgumentInstance **instance)
{
    VipsArgumentClass *argument_class;

    if (vips_object_get_argument(VIPS_OBJECT(op), name, pspec,
            &argument_class, instance)) {
        vips_error_clear();
        vp_croak_error(aTHX_ NULL, "Can't get argument '%s'", name);
    }
    if (!(argument_class->flags & direction))
        vp_croak_error(aTHX_ NULL, "Argument '%s' is not for %s", name,
            direction == VIPS_ARGUMENT_INPUT ? "input" : "output");
}

/* The operation of _execute(); released by vp_exec_cleanup() from the Perl
 * save stack, so a croak anywhere in _execute() frees it too. */
typedef struct {
    VipsOperation *op;
} VpExec;

static void
vp_exec_cleanup(pTHX_ void *p)
{
    VpExec *exec = (VpExec *) p;

    if (exec->op) {
        vips_object_unref_outputs(VIPS_OBJECT(exec->op));
        g_object_unref(exec->op);
    }
}

/* Push the (nick, value) pairs of an enum or flags type. */
static int
vp_push_enum_values(pTHX_ SV **sp, GType gtype)
{
    guint i;
    int count = 0;

    if (G_TYPE_IS_ENUM(gtype)) {
        GEnumClass *klass = g_type_class_ref(gtype);
        EXTEND(sp, 2 * klass->n_values);
        for (i = 0; i < klass->n_values; i++) {
            mPUSHp(klass->values[i].value_nick, strlen(klass->values[i].value_nick));
            mPUSHi(klass->values[i].value);
        }
        count = 2 * klass->n_values;
        g_type_class_unref(klass);
    }
    else {
        GFlagsClass *klass = g_type_class_ref(gtype);
        EXTEND(sp, 2 * klass->n_values);
        for (i = 0; i < klass->n_values; i++) {
            mPUSHp(klass->values[i].value_nick, strlen(klass->values[i].value_nick));
            mPUSHu(klass->values[i].value);
        }
        count = 2 * klass->n_values;
        g_type_class_unref(klass);
    }
    return count;
}

MODULE = Vips::Operation		PACKAGE = Vips::Operation

PROTOTYPES: DISABLE

BOOT:
    VP_CALLBACK_BOOT();

# Internal (loading and saving in Vips::Image): "x.jpg[Q=90]" -> ("x.jpg", "[Q=90]"),
# with the public libvips API.
void
_filename_split(const char *name)
    PREINIT:
        char *filename, *options;
    PPCODE:
        filename = vips_filename_get_filename(name);
        options = vips_filename_get_options(name);
        EXTEND(SP, 2);
        mPUSHp(filename ? filename : "", filename ? strlen(filename) : 0);
        mPUSHp(options ? options : "", options ? strlen(options) : 0);
        g_free(filename);
        g_free(options);
        XSRETURN(2);

# Internal (Vips::Image::_find): loader / saver lookup. All return the operation
# name, or undef; with noerror the failure leaves no message in the libvips
# buffer of errors, otherwise Vips::Image::_find turns it into a Vips::Error.
const char *
_foreign_find_load(const char *name, bool noerror = 0)
    ALIAS:
        _foreign_find_save        = 1
        _foreign_find_save_target = 2
        _foreign_find_save_buffer = 3
    CODE:
        if (noerror)
            vips_error_freeze();
        switch (ix) {
        case 0:  RETVAL = vips_foreign_find_load(name);        break;
        case 1:  RETVAL = vips_foreign_find_save(name);        break;
        case 2:  RETVAL = vips_foreign_find_save_target(name); break;
        default: RETVAL = vips_foreign_find_save_buffer(name); break;
        }
        if (noerror)
            vips_error_thaw();
        if (!RETVAL)
            XSRETURN_UNDEF;
    OUTPUT:
        RETVAL

const char *
_foreign_find_load_buffer(SV *data, bool noerror = 0)
    PREINIT:
        STRLEN len;
        const char *buf;
    CODE:
        buf = SvPVbyte(data, len);
        if (noerror)
            vips_error_freeze();
        RETVAL = vips_foreign_find_load_buffer(buf, len);
        if (noerror)
            vips_error_thaw();
        if (!RETVAL)
            XSRETURN_UNDEF;
    OUTPUT:
        RETVAL

const char *
_foreign_find_load_source(Vips::Source source, bool noerror = 0)
    CODE:
        if (noerror)
            vips_error_freeze();
        RETVAL = vips_foreign_find_load_source(source);
        if (noerror)
            vips_error_thaw();
        if (!RETVAL)
            XSRETURN_UNDEF;
    OUTPUT:
        RETVAL

# Internal: GType of an operation, for _execute(); croaks if there is no
# such operation.
UV
_gtype(const char *name)
    PREINIT:
        GType gtype;
    CODE:
        if (!(gtype = vips_type_find("VipsOperation", name))) {
            vips_error_clear();
            vp_croak_error(aTHX_ NULL, "Can't find operation %s", name);
        }
        RETVAL = (UV) gtype;
    OUTPUT:
        RETVAL

# Internal: the whole run of an operation in one call - create, set the
# inputs (names / values in parallel arrays), build through the libvips
# cache, read the outputs (undef for an unassigned one), release. The Perl
# side (Vips::Operation::_run) prepares the arguments and the output list.
void
_execute(UV gtype, const char *name, AV *names, AV *values, SV *option_string, AV *outputs)
    PREINIT:
        VpExec exec;
        VipsOperation *built;
        GParamSpec *pspec;
        VipsArgumentInstance *instance;
        GValue gvalue = G_VALUE_INIT;
        SSize_t i, n_in, n_out;
    PPCODE:
        n_in = av_len(names) + 1;
        if (av_len(values) + 1 != n_in)
            vp_croak_error(aTHX_ NULL, "Operation %s: argument names and values differ in number", name);

        if (!(exec.op = (VipsOperation *) g_object_new((GType) gtype, NULL)))
            vp_croak_error(aTHX_ NULL, "Can't create operation %s", name);
        ENTER;
        SAVEDESTRUCTOR_X(vp_exec_cleanup, &exec);

        if (SvOK(option_string)) {
            STRLEN len;
            const char *options = SvPV(option_string, len);
            if (len && vips_object_set_from_string(VIPS_OBJECT(exec.op), options))
                vp_croak_vips(aTHX_ "Can't set options '%s'", options);
        }

        for (i = 0; i < n_in; i++) {
            SV **name_sv = av_fetch(names, i, 0);
            SV **value_sv = av_fetch(values, i, 0);
            const char *arg = name_sv ? SvPV_nolen(*name_sv) : "";

            vp_op_argument(aTHX_ exec.op, arg, VIPS_ARGUMENT_INPUT, &pspec, &instance);
            g_value_init(&gvalue, G_PARAM_SPEC_VALUE_TYPE(pspec));
            vp_sv_to_gvalue(aTHX_ &gvalue, value_sv ? *value_sv : &PL_sv_undef, arg);
            g_object_set_property(G_OBJECT(exec.op), arg, &gvalue);
            g_value_unset(&gvalue);
        }

        /* A new reference, possibly to a cached operation; ours goes. */
        if (!(built = vips_cache_operation_build(exec.op)))
            vp_croak_vips(aTHX_ "Can't build operation %s", name);
        g_object_unref(exec.op);
        exec.op = built;

        n_out = av_len(outputs) + 1;
        EXTEND(SP, n_out);
        for (i = 0; i < n_out; i++) {
            SV **name_sv = av_fetch(outputs, i, 0);
            const char *arg = name_sv ? SvPV_nolen(*name_sv) : "";

            vp_op_argument(aTHX_ exec.op, arg, VIPS_ARGUMENT_OUTPUT, &pspec, &instance);
            if (!instance->assigned) {
                PUSHs(&PL_sv_undef);
                continue;
            }
            g_value_init(&gvalue, G_PARAM_SPEC_VALUE_TYPE(pspec));
            g_object_get_property(G_OBJECT(exec.op), arg, &gvalue);
            mPUSHs(vp_gvalue_to_sv(aTHX_ &gvalue));
            g_value_unset(&gvalue);
        }

        LEAVE;    /* vp_exec_cleanup: unref the outputs and the operation */
        XSRETURN(n_out);

# Internal, for t/operation-types.t: set input argument arg of a new
# operation op_name to value, converted as by _execute(), without building.
# Croaks on a value of the wrong type.
void
_set_input(const char *op_name, const char *arg, SV *value)
    PREINIT:
        VpExec exec;
        GParamSpec *pspec;
        VipsArgumentInstance *instance;
        GValue gvalue = G_VALUE_INIT;
    CODE:
        if (!(exec.op = vips_operation_new(op_name)))
            vp_croak_vips(aTHX_ "Can't create operation %s", op_name);
        ENTER;
        SAVEDESTRUCTOR_X(vp_exec_cleanup, &exec);
        vp_op_argument(aTHX_ exec.op, arg, VIPS_ARGUMENT_INPUT, &pspec, &instance);
        g_value_init(&gvalue, G_PARAM_SPEC_VALUE_TYPE(pspec));
        vp_sv_to_gvalue(aTHX_ &gvalue, value, arg);
        g_object_set_property(G_OBJECT(exec.op), arg, &gvalue);
        g_value_unset(&gvalue);
        LEAVE;

# Internal: list of (nick, value) pairs of an enum/flags type (t/const.t,
# tools/gen-const.pl, tools/gen-operations-pod.pl).
void
_enum_values(const char *type_name)
    PREINIT:
        GType gtype;
    PPCODE:
        gtype = vp_type_from_name(type_name);
        if (!gtype)
            vp_croak_error(aTHX_ NULL, "Unknown type %s", type_name);
        if (!G_TYPE_IS_ENUM(gtype) && !G_TYPE_IS_FLAGS(gtype))
            vp_croak_error(aTHX_ NULL, "%s is not an enum or flags type", type_name);
        XSRETURN(vp_push_enum_values(aTHX_ SP, gtype));

# Internal, for the POD generator: list of [nickname, description, flags]
# for every operation class.
void
_operations()
    PREINIT:
        GArray *types;
        guint i;
    PPCODE:
        types = g_array_new(FALSE, FALSE, sizeof(GType));
        vips_type_map_all(VIPS_TYPE_OPERATION, vp_collect_type, types);
        EXTEND(SP, types->len);
        for (i = 0; i < types->len; i++) {
            GType type = g_array_index(types, GType, i);
            VipsOperationClass *klass = g_type_class_ref(type);
            VipsObjectClass *object_class = VIPS_OBJECT_CLASS(klass);
            AV *row = newAV();

            av_push(row, newSVpv(object_class->nickname, 0));
            av_push(row, newSVpv(object_class->description
                ? object_class->description : "", 0));
            av_push(row, newSVuv(klass->flags));
            mPUSHs(newRV_noinc((SV *) row));
        }
        g_array_free(types, TRUE);

# Internal: one hashref per argument of an operation with name, flags,
# type, kind (enum / flags), blurb, and default / minimum / maximum for
# scalar types. Used by introspect() and the POD generator.
void
_arg_info(const char *name)
    PREINIT:
        VipsOperation *op;
        const char **names;
        int *flags;
        int n_args, i;
    PPCODE:
        if (!(op = vips_operation_new(name)))
            vp_croak_vips(aTHX_ "Can't create operation %s", name);
        if (vips_object_get_args(VIPS_OBJECT(op), &names, &flags, &n_args)) {
            g_object_unref(op);
            vp_croak_vips(aTHX_ "Can't get arguments of operation %s", name);
        }
        EXTEND(SP, n_args);
        for (i = 0; i < n_args; i++) {
            GParamSpec *pspec;
            VipsArgumentClass *argument_class;
            VipsArgumentInstance *argument_instance;
            GType gtype, fundamental;
            HV *hv;

            if (vips_object_get_argument(VIPS_OBJECT(op), names[i],
                    &pspec, &argument_class, &argument_instance))
                continue;
            gtype = G_PARAM_SPEC_VALUE_TYPE(pspec);
            fundamental = G_TYPE_FUNDAMENTAL(gtype);

            hv = newHV();
            hv_stores(hv, "name", newSVpv(names[i], 0));
            hv_stores(hv, "flags", newSViv(flags[i]));
            hv_stores(hv, "type", newSVpv(g_type_name(gtype), 0));
            if (fundamental == G_TYPE_ENUM)
                hv_stores(hv, "kind", newSVpvs("enum"));
            else if (fundamental == G_TYPE_FLAGS)
                hv_stores(hv, "kind", newSVpvs("flags"));
            hv_stores(hv, "blurb", newSVpv(g_param_spec_get_blurb(pspec)
                ? g_param_spec_get_blurb(pspec) : "", 0));

            if (fundamental == G_TYPE_ENUM || fundamental == G_TYPE_FLAGS
                || gtype == G_TYPE_BOOLEAN || gtype == G_TYPE_STRING
                || gtype == G_TYPE_INT || gtype == G_TYPE_UINT
                || gtype == G_TYPE_INT64 || gtype == G_TYPE_UINT64
                || gtype == G_TYPE_DOUBLE || gtype == G_TYPE_FLOAT) {
                const GValue *value = g_param_spec_get_default_value(pspec);
                if (gtype != G_TYPE_STRING || g_value_get_string(value))
                    hv_stores(hv, "default", vp_gvalue_to_sv(aTHX_ value));
            }
            if (G_IS_PARAM_SPEC_INT(pspec)) {
                hv_stores(hv, "minimum", newSViv(G_PARAM_SPEC_INT(pspec)->minimum));
                hv_stores(hv, "maximum", newSViv(G_PARAM_SPEC_INT(pspec)->maximum));
            }
            else if (G_IS_PARAM_SPEC_DOUBLE(pspec)) {
                hv_stores(hv, "minimum", newSVnv(G_PARAM_SPEC_DOUBLE(pspec)->minimum));
                hv_stores(hv, "maximum", newSVnv(G_PARAM_SPEC_DOUBLE(pspec)->maximum));
            }
            mPUSHs(newRV_noinc((SV *) hv));
        }
        g_object_unref(op);
