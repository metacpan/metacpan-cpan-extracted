#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "tinyexpr.h"
#include "morpher_jit.h"

/* A time this close past the end (relative to the duration) is rounding error, not a new cycle */
#define WRAP_TOLERANCE 1e-12

/* Quadrature resolution per segment for the area under a morphed curve */
#define AREA_PANELS 64

/* Fewest samples per morphed segment when looking for extremes */
#define MIN_SEGMENT_SAMPLES 16

/* Furthest breakpoint simplify tries to reach in one step; bounds its worst case */
#define SIMPLIFY_LOOKAHEAD 1024

/* Bundle rows up to this many values are evaluated without a heap buffer */
#define SMALL_ROW 32

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* Predefined morpher functions */
static double morpher_sine(double t) {
    double s = sin(t * M_PI / 2.0);
    return s * s;
}

static double morpher_linear(double t) {
    return t;
}

static double morpher_smoothstep(double t) {
    return t * t * (3.0 - 2.0 * t);
}

static double morpher_smootherstep(double t) {
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

static double morpher_cubic_in(double t) {
    return t * t * t;
}

static double morpher_cubic_out(double t) {
    double u = 1.0 - t;
    return 1.0 - u * u * u;
}

static double morpher_cubic_inout(double t) {
    if (t < 0.5) {
        return 4.0 * t * t * t;
    } else {
        double u = 2.0 * t - 2.0;
        return 0.5 * u * u * u + 1.0;
    }
}

static double morpher_exp_in(double t) {
    return t == 0.0 ? 0.0 : pow(2.0, 10.0 * (t - 1.0));
}

static double morpher_exp_out(double t) {
    return t == 1.0 ? 1.0 : 1.0 - pow(2.0, -10.0 * t);
}

static double morpher_tanh(double t) {
    return tanh(2.0 * t) / tanh(2.0);
}

static double morpher_welch(double t) {
    return sin(t * M_PI / 2.0);
}

static double morpher_quad_in(double t) {
    return t * t;
}

static double morpher_quad_out(double t) {
    return t * (2.0 - t);
}

static double morpher_quad_inout(double t) {
    if (t < 0.5)
        return 2.0 * t * t;
    return -1.0 + (4.0 - 2.0 * t) * t;
}

static double morpher_circ_in(double t) {
    double d = 1.0 - t * t;
    return (d <= 0.0) ? 1.0 : 1.0 - sqrt(d);
}

static double morpher_circ_out(double t) {
    double u = t - 1.0;
    double d = 1.0 - u * u;
    return (d <= 0.0) ? 0.0 : sqrt(d);
}

static double morpher_circ_inout(double t) {
    if (t < 0.5) {
        double d = 1.0 - 4.0 * t * t;
        return (d <= 0.0) ? 0.5 : (1.0 - sqrt(d)) * 0.5;
    } else {
        double u = 2.0 * t - 2.0;
        double d = 1.0 - u * u;
        return (d <= 0.0) ? 0.5 : (sqrt(d) + 1.0) * 0.5;
    }
}

#define BACK_S 1.70158

static double morpher_back_in(double t) {
    return t * t * ((BACK_S + 1.0) * t - BACK_S);
}

static double morpher_back_out(double t) {
    double u = t - 1.0;
    return u * u * ((BACK_S + 1.0) * u + BACK_S) + 1.0;
}

static double morpher_back_inout(double t) {
    double s2 = BACK_S * 1.525;
    if (t < 0.5) {
        double u = 2.0 * t;
        return (u * u * ((s2 + 1.0) * u - s2)) * 0.5;
    } else {
        double u = 2.0 * t - 2.0;
        return (u * u * ((s2 + 1.0) * u + s2) + 2.0) * 0.5;
    }
}

static double morpher_elastic_in(double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    return -pow(2.0, 10.0 * t - 10.0) * sin((t * 10.0 - 10.75) * (2.0 * M_PI / 3.0));
}

static double morpher_elastic_out(double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    return pow(2.0, -10.0 * t) * sin((t * 10.0 - 0.75) * (2.0 * M_PI / 3.0)) + 1.0;
}

static double morpher_elastic_inout(double t) {
    double c = (2.0 * M_PI) / 4.5;
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    if (t < 0.5)
        return -(pow(2.0, 20.0 * t - 10.0) * sin((20.0 * t - 11.125) * c)) * 0.5;
    return (pow(2.0, -20.0 * t + 10.0) * sin((20.0 * t - 11.125) * c)) * 0.5 + 1.0;
}

static double bounce_out_raw(double t) {
    if (t < 1.0 / 2.75)
        return 7.5625 * t * t;
    if (t < 2.0 / 2.75) {
        t -= 1.5 / 2.75;
        return 7.5625 * t * t + 0.75;
    }
    if (t < 2.5 / 2.75) {
        t -= 2.25 / 2.75;
        return 7.5625 * t * t + 0.9375;
    }
    t -= 2.625 / 2.75;
    return 7.5625 * t * t + 0.984375;
}

static double morpher_bounce_in(double t) {
    return 1.0 - bounce_out_raw(1.0 - t);
}

static double morpher_bounce_out(double t) {
    return bounce_out_raw(t);
}

static double morpher_bounce_inout(double t) {
    if (t < 0.5)
        return (1.0 - bounce_out_raw(1.0 - 2.0 * t)) * 0.5;
    return (1.0 + bounce_out_raw(2.0 * t - 1.0)) * 0.5;
}

typedef double (*morpher_fn)(double);

typedef struct {
    const char *name;
    morpher_fn fn;
} morpher_entry;

static const morpher_entry predefined_morphers[] = {
    {"back_in",       morpher_back_in},
    {"back_inout",    morpher_back_inout},
    {"back_out",      morpher_back_out},
    {"bounce_in",     morpher_bounce_in},
    {"bounce_inout",  morpher_bounce_inout},
    {"bounce_out",    morpher_bounce_out},
    {"circ_in",       morpher_circ_in},
    {"circ_inout",    morpher_circ_inout},
    {"circ_out",      morpher_circ_out},
    {"cubic_in",      morpher_cubic_in},
    {"cubic_inout",   morpher_cubic_inout},
    {"cubic_out",     morpher_cubic_out},
    {"elastic_in",    morpher_elastic_in},
    {"elastic_inout", morpher_elastic_inout},
    {"elastic_out",   morpher_elastic_out},
    {"exp_in",        morpher_exp_in},
    {"exp_out",       morpher_exp_out},
    {"linear",        morpher_linear},
    {"quad_in",       morpher_quad_in},
    {"quad_inout",    morpher_quad_inout},
    {"quad_out",      morpher_quad_out},
    {"sine",          morpher_sine},
    {"smootherstep",  morpher_smootherstep},
    {"smoothstep",    morpher_smoothstep},
    {"tanh",          morpher_tanh},
    {"welch",         morpher_welch},
    {NULL, NULL}
};

static morpher_fn find_predefined_morpher(const char *name) {
    const morpher_entry *e;
    for (e = predefined_morphers; e->name; e++) {
        if (strcmp(e->name, name) == 0)
            return e->fn;
    }
    return NULL;
}

typedef struct {
    double *levels;      /* N+1 level values */
    double *durations;   /* N duration values */
    double *curves;      /* N curve values */
    int segments;        /* N (number of segments) */
    double total_duration;

    /* Flags */
    int is_morph;
    int is_hold;
    int is_fold_over;
    int is_wrap_neg;

    /* Custom morpher: Perl callback, formula expression, predefined fn, or default */
    SV *morpher_cv;
    te_expr *morpher_expr;
    double morpher_expr_t;   /* storage for t when this envelope owns morpher_expr */
    double *morpher_arg;     /* the t morpher_expr reads; the owner's when borrowed */
    char *morpher_formula;
    morpher_fn morpher_fn;
    jit_morpher *morpher_jit;

    /* Border levels for random generation */
    double border_start;
    double border_end;

    /* Cached state for sequential access optimization */
    int current_segment;
    double passed_duration;
} SegmentedEnvelope;

/* Call Perl morpher callback */
static double call_morpher(pTHX_ SV *morpher_cv, double t) {
    dSP;
    int count;
    double result;

    ENTER;
    SAVETMPS;

    PUSHMARK(SP);
    XPUSHs(sv_2mortal(newSVnv(t)));
    PUTBACK;

    count = call_sv(morpher_cv, G_SCALAR);

    SPAGAIN;

    if (count != 1)
        croak("Morpher callback did not return a single value");

    result = POPn;

    PUTBACK;
    FREETMPS;
    LEAVE;

    return result;
}

/* Apply morphing to a value */
/* Priority: morpher_cv > morpher_expr > morpher_fn (predefined or JIT) > default sine */
static double wrap_value(pTHX_ SegmentedEnvelope *env, double t) {
    if (!env->is_morph)
        return t;
    if (env->morpher_cv && SvOK(env->morpher_cv))
        return call_morpher(aTHX_ env->morpher_cv, t);
    if (env->morpher_expr) {
        *env->morpher_arg = t;
        return te_eval(env->morpher_expr);
    }
    if (env->morpher_fn)
        return env->morpher_fn(t);
    return morpher_sine(t);
}

/* Wrap position based on hold/fold/wrap settings */
static double wrap_pos(SegmentedEnvelope *env, double t) {
    double total = env->total_duration;
    double at, ratio;
    int fold_check;

    if (total <= 0.0 || isnan(t))
        return 0.0;

    if (env->is_hold) {
        if (t > 0)
            return (t > total) ? total : t;
        return 0;
    }

    if (isinf(t))
        return 0.0;

    at = fabs(t);
    if (at > total) {
        if (at - total <= total * WRAP_TOLERANCE)
            return total;
        ratio = at / total;
        fold_check = (int)fmod(floor(ratio), 2.0);
        if (t < 0 && env->is_wrap_neg)
            fold_check = !fold_check;

        if (env->is_fold_over && fold_check) {
            return (1.0 - (ratio - floor(ratio))) * total;
        } else {
            return (ratio - floor(ratio)) * total;
        }
    }
    return at;
}

/* Value of segment i at relative position u in [0, 1] */
static double segment_value(pTHX_ SegmentedEnvelope *env, int i, double u) {
    int is_neg = env->curves[i] < 0;
    double curve_abs = fabs(env->curves[i]);
    double val = wrap_value(aTHX_ env, is_neg ? 1.0 - u : u);

    if (curve_abs != 1.0)
        val = (val < 0.0) ? -pow(-val, curve_abs) : pow(val, curve_abs);
    if (is_neg)
        val = 1.0 - val;
    return val * (env->levels[i + 1] - env->levels[i]) + env->levels[i];
}

/* Main evaluation function */
static double envelope_at(pTHX_ SegmentedEnvelope *env, double t) {
    double pd, d;
    int i;

    if (env->segments <= 0)
        return (env->levels) ? env->levels[0] : 0.0;

    if (isnan(t))
        return t;
    if (isinf(t)) {
        if (env->is_hold)
            return (t > 0) ? env->levels[env->segments] : env->levels[0];
        return t - t;
    }
    if (env->is_hold && t >= env->total_duration) {
        if (env->durations[env->segments - 1] > 0.0)
            return segment_value(aTHX_ env, env->segments - 1, 1.0);
        if (t > env->total_duration)
            return env->levels[env->segments];
    }

    t = wrap_pos(env, t);
    pd = env->passed_duration;
    i = env->current_segment;

    /* backward search; a breakpoint belongs to the segment that ends there */
    while (i > 0 && (t <= pd || t <= 0.0)) {
        pd -= env->durations[--i];
    }

    /* remove duration of passed segments */
    if (i == 0)
        pd = 0;
    else
        t -= pd;

    /* forward search - determine segment */
    while (i < env->segments) {
        d = env->durations[i];
        if (t > d && i != env->segments - 1) {
            t -= d;
            pd += d;
            i++;
        } else {
            if (t > d)
                t = d;
            break;
        }
    }

    /* cache state for next call */
    if (pd != env->passed_duration)
        env->passed_duration = pd;
    if (i != env->current_segment)
        env->current_segment = i;

    /* calculate result */
    d = env->durations[i];
    if (d <= 0.0)
        return env->levels[i];
    return segment_value(aTHX_ env, i, t / d);
}

/* Area under segment i: closed form for a plain curve, Gauss-Legendre when morphed */
static double segment_area(pTHX_ SegmentedEnvelope *env, int i) {
    static const double node = 0.77459666924148337704; /* sqrt(3/5) */
    double d = env->durations[i];
    double diff = env->levels[i + 1] - env->levels[i];
    double sum = 0.0;
    int k;

    if (d <= 0.0)
        return 0.0;
    if (diff == 0.0)
        return env->levels[i] * d;

    if (!env->is_morph) {
        double share = 1.0 / (fabs(env->curves[i]) + 1.0);
        if (env->curves[i] < 0)
            share = 1.0 - share;
        return (env->levels[i] + diff * share) * d;
    }

    for (k = 0; k < AREA_PANELS; k++) {
        double mid = (k + 0.5) / AREA_PANELS;
        double off = node * 0.5 / AREA_PANELS;
        sum += 5.0 * segment_value(aTHX_ env, i, mid - off)
             + 8.0 * segment_value(aTHX_ env, i, mid)
             + 5.0 * segment_value(aTHX_ env, i, mid + off);
    }
    return sum / (18.0 * AREA_PANELS) * d;
}

/* Normalize array sum to 1.0 */
static void normalize_sum(double *arr, int len) {
    double sum = 0;
    int i;
    for (i = 0; i < len; i++)
        sum += arr[i];
    if (sum > 0) {
        for (i = 0; i < len; i++)
            arr[i] /= sum;
    }
}

/* Calculate total duration */
static double calc_total_duration(double *durations, int segments) {
    double total = 0;
    int i;
    for (i = 0; i < segments; i++)
        total += durations[i];
    return total;
}

/* Allocate a new zeroed envelope */
static SegmentedEnvelope *new_envelope(void) {
    SegmentedEnvelope *env;
    Newxz(env, 1, SegmentedEnvelope);
    return env;
}

/* Allocate segment arrays; contents are left for the caller to fill */
static void alloc_segments(SegmentedEnvelope *env, int segments) {
    env->segments = segments;
    Newxz(env->levels, segments + 1, double);
    Newxz(env->durations, segments, double);
    Newxz(env->curves, segments, double);
}

static void reset_cache(SegmentedEnvelope *env) {
    env->current_segment = 0;
    env->passed_duration = 0;
}

/* Bless an envelope pointer into a Perl object */
static SV *bless_envelope(pTHX_ SegmentedEnvelope *env, HV *stash) {
    return sv_bless(newRV_noinc(newSViv(PTR2IV(env))), stash);
}

/* Free envelope memory */
static void free_envelope(pTHX_ SegmentedEnvelope *env) {
    if (env) {
        if (env->levels) Safefree(env->levels);
        if (env->durations) Safefree(env->durations);
        if (env->curves) Safefree(env->curves);
        if (env->morpher_cv) SvREFCNT_dec(env->morpher_cv);
        te_free(env->morpher_expr);
        jit_morpher_free(env->morpher_jit);
        if (env->morpher_formula) Safefree(env->morpher_formula);
        Safefree(env);
    }
}

/* Safe array fetching helpers */
static double av_fetch_nv(pTHX_ AV *av, int idx, double default_val) {
    SV **svp = av_fetch(av, idx, 0);
    return (svp && *svp && SvOK(*svp)) ? SvNV(*svp) : default_val;
}

static AV *av_fetch_av(pTHX_ AV *av, int idx) {
    SV **svp = av_fetch(av, idx, 0);
    if (!svp || !*svp || !SvROK(*svp) || SvTYPE(SvRV(*svp)) != SVt_PVAV)
        return NULL;
    return (AV*)SvRV(*svp);
}

/* Safe object unwrapping */
static SegmentedEnvelope *get_envelope(pTHX_ SV *sv, const char *name) {
    SegmentedEnvelope *env;
    if (!sv || !SvROK(sv) || !sv_isobject(sv) || !sv_derived_from(sv, "Math::SegmentedEnvelope"))
        croak("%s: not a Math::SegmentedEnvelope object", name);
    env = INT2PTR(SegmentedEnvelope*, SvIV(SvRV(sv)));
    if (!env)
        croak("%s: uninitialized or freed envelope object", name);
    return env;
}

/* Evaluate the times on the stack from ST(first) on, leaving the values in their place */
static I32 eval_times(pTHX_ SegmentedEnvelope *env, I32 ax, I32 items, I32 first) {
    I32 i;

    if (items - first == 1) {
        dXSTARG;
        double v = envelope_at(aTHX_ env, SvNV(ST(first)));
        sv_setnv(TARG, v);
        ST(0) = TARG;
        return 1;
    }
    for (i = first; i < items; i++) {
        double v = envelope_at(aTHX_ env, SvNV(ST(i)));
        ST(i - first) = sv_2mortal(newSVnv(v));
    }
    return items - first;
}

/* Body of the code reference returned by static() */
XS(static_eval);
XS(static_eval) {
    dXSARGS;
    SegmentedEnvelope *env = (SegmentedEnvelope *)CvXSUBANY(cv).any_ptr;
    if (!env)
        croak("static: freed envelope");
    items = eval_times(aTHX_ env, ax, items, 0);
    XSRETURN(items);
}

static CV *get_static_cv(pTHX_ SV *sv) {
    if (sv && SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVCV && CvISXSUB((CV *)SvRV(sv))
        && CvXSUB((CV *)SvRV(sv)) == static_eval)
        return (CV *)SvRV(sv);
    return NULL;
}

/* Sampling range shared by the table methods: ST(first) = size, cycles, from, to */
typedef struct {
    int size;
    double step, from, range;
} sample_grid;

static sample_grid parse_grid(pTHX_ I32 ax, I32 items, I32 first, double duration) {
    sample_grid g;
    int cycles = (items > first + 1) ? SvIV(ST(first + 1)) : 1;

    g.size = (items > first) ? SvIV(ST(first)) : 1024;
    g.from = (items > first + 2) ? SvNV(ST(first + 2)) : 0.0;
    g.range = ((items > first + 3) ? SvNV(ST(first + 3)) : duration) - g.from;
    if (g.size <= 0)
        croak("table size should be >= 1");
    g.step = (double)cycles / g.size;
    return g;
}

/* Sample n borrowed envelopes over the grid into a mortal string of doubles, interleaved */
static SV *render(pTHX_ SegmentedEnvelope *envs, int n, sample_grid g) {
    size_t row = n * sizeof(double);
    size_t bytes = g.size * row;
    SV *sv;
    double *out;
    int i, k;

    if (bytes / row != (size_t)g.size)
        croak("table is too large");
    sv = sv_2mortal(newSV(bytes));
    SvPOK_only(sv);
    SvCUR_set(sv, bytes);
    *SvEND(sv) = '\0';
    out = (double *)SvPVX(sv);
    for (i = 0; i < g.size; i++) {
        double p = i * g.step;
        double t = g.from + g.range * (p - floor(p));
        for (k = 0; k < n; k++)
            *out++ = envelope_at(aTHX_ &envs[k], t);
    }
    return sv;
}

typedef enum { FORMAT_F64, FORMAT_F32, FORMAT_S16 } sample_format;

static sample_format parse_format(const char *name) {
    if (strEQ(name, "f64")) return FORMAT_F64;
    if (strEQ(name, "f32")) return FORMAT_F32;
    if (strEQ(name, "s16")) return FORMAT_S16;
    croak("packed_table: unknown format '%s' (expected f32, f64 or s16)", name);
    return FORMAT_F64; /* not reached */
}

/* Narrow a string of doubles in place */
static void convert_samples(pTHX_ SV *sv, sample_format format) {
    size_t i, n = SvCUR(sv) / sizeof(double);
    char *buf = SvPVX(sv);
    size_t width = (format == FORMAT_F32) ? sizeof(float) : sizeof(I16);

    if (format == FORMAT_F64)
        return;
    for (i = 0; i < n; i++) {
        double v;
        memcpy(&v, buf + i * sizeof(double), sizeof v);
        if (format == FORMAT_F32) {
            float f = (float)v;
            memcpy(buf + i * width, &f, width);
        } else {
            double mag = isnan(v) ? 0.0 : fabs(v) >= 1.0 ? 32767.0 : floor(fabs(v) * 32767.0 + 0.5);
            I16 s = (I16)(v < 0 ? -mag : mag);
            memcpy(buf + i * width, &s, width);
        }
    }
    SvCUR_set(sv, n * width);
    *SvEND(sv) = '\0';
    SvPV_shrink_to_cur(sv);
}

/* Replace the XSUB's arguments with the doubles packed in sv */
static I32 return_doubles(pTHX_ I32 ax, const double *v, I32 n) {
    SV **sp = PL_stack_base + ax - 1;
    I32 i;
    EXTEND(sp, n);
    for (i = 0; i < n; i++)
        PUSHs(sv_2mortal(newSVnv(v[i])));
    return n;
}

static AV *bundle_envelopes(pTHX_ SV *self) {
    SV **svp = NULL;
    if (SvROK(self) && SvTYPE(SvRV(self)) == SVt_PVHV)
        svp = hv_fetchs((HV *)SvRV(self), "envelopes", 0);
    if (!svp || !SvROK(*svp) || SvTYPE(SvRV(*svp)) != SVt_PVAV || av_len((AV *)SvRV(*svp)) < 0)
        croak("not a Math::SegmentedEnvelope::Bundle object");
    return (AV *)SvRV(*svp);
}

static SegmentedEnvelope *bundle_member(pTHX_ AV *av, I32 i) {
    SV **svp = av_fetch(av, i, 0);
    return get_envelope(aTHX_ svp ? *svp : NULL, "bundle");
}

/* Compile env->morpher_formula, which the caller has already validated */
static void compile_morpher_formula(SegmentedEnvelope *env) {
    int err;
    te_variable vars[] = {{"t", &env->morpher_expr_t, TE_VARIABLE, NULL}};

    env->morpher_jit = jit_morpher_compile(env->morpher_formula);
    if (env->morpher_jit) {
        env->morpher_fn = env->morpher_jit->fn;
        return;
    }
    env->morpher_arg = &env->morpher_expr_t;
    env->morpher_expr = te_compile(env->morpher_formula, vars, 1, &err);
    if (!env->morpher_expr)
        croak("morpher_formula: cannot compile '%s'", env->morpher_formula);
}

/* Validate a morpher formula string (croaks on error, safe to call before allocation) */
static void validate_morpher_formula(const char *formula) {
    double dummy = 0;
    int err;
    te_variable vars[] = {{"t", &dummy, TE_VARIABLE, NULL}};
    te_expr *expr;

    if (find_predefined_morpher(formula))
        return;

    expr = te_compile(formula, vars, 1, &err);
    if (!expr)
        croak("morpher_formula: parse error at position %d in '%s'", err, formula);
    te_free(expr);
}

/* Set morpher formula on an envelope (shared logic for new/spline/accessor).
 * Caller must validate formula first if allocation has already occurred. */
static void set_morpher_formula(SegmentedEnvelope *env, const char *formula, STRLEN flen) {
    morpher_fn pfn;

    te_free(env->morpher_expr); env->morpher_expr = NULL;
    jit_morpher_free(env->morpher_jit); env->morpher_jit = NULL;
    if (env->morpher_formula) { Safefree(env->morpher_formula); env->morpher_formula = NULL; }
    env->morpher_fn = NULL;
    env->is_morph = 1;

    pfn = find_predefined_morpher(formula);
    if (pfn) {
        env->morpher_fn = pfn;
        return;
    }

    Newx(env->morpher_formula, flen + 1, char);
    Copy(formula, env->morpher_formula, flen + 1, char);
    compile_morpher_formula(env);
}

/* Drand01 does not seed itself the way Perl's rand does */
static void ensure_seeded(pTHX) {
    if (!PL_srand_called) {
        U32 value;
#ifdef PERL_SRAND_OVERRIDE_GET
        if (PL_srand_override)
            PERL_SRAND_OVERRIDE_GET(value);
        else
#endif
        value = Perl_seed(aTHX);
        (void)seedDrand01((Rand_seed_t)value);
        PL_srand_called = TRUE;
    }
}

/* Generate random envelope using Perl's RNG for srand() compatibility */
static void generate_random_envelope(pTHX_ SegmentedEnvelope *env) {
    int size = (int)(Drand01() * 5) + 3;
    int i;

    alloc_segments(env, size);

    env->levels[0] = env->border_start;
    for (i = 1; i < size; i++)
        env->levels[i] = Drand01();
    env->levels[size] = env->border_end;

    for (i = 0; i < size; i++)
        env->durations[i] = Drand01() + 0.2;
    normalize_sum(env->durations, size);

    for (i = 0; i < size; i++) {
        double c = Drand01() * 2 + 1;
        if (Drand01() > 0.5)
            c = -c;
        env->curves[i] = c;
    }

    env->total_duration = calc_total_duration(env->durations, env->segments);
}

/* Copy envelope boundary/wrapping flags */
static void copy_flags(SegmentedEnvelope *dst, const SegmentedEnvelope *src) {
    dst->is_hold = src->is_hold;
    dst->is_fold_over = src->is_fold_over;
    dst->is_wrap_neg = src->is_wrap_neg;
}

/* Initialize a zeroed SegmentedEnvelope as a deep copy of another */
static void copy_envelope(pTHX_ SegmentedEnvelope *dst, SegmentedEnvelope *src) {
    alloc_segments(dst, src->segments);
    Copy(src->levels, dst->levels, src->segments + 1, double);
    Copy(src->durations, dst->durations, src->segments, double);
    Copy(src->curves, dst->curves, src->segments, double);
    dst->total_duration = src->total_duration;

    copy_flags(dst, src);
    dst->is_morph = src->is_morph;
    dst->border_start = src->border_start;
    dst->border_end = src->border_end;

    if (src->morpher_cv && SvOK(src->morpher_cv))
        dst->morpher_cv = newSVsv(src->morpher_cv);
    dst->morpher_fn = src->morpher_fn;
    if (src->morpher_formula) {
        STRLEN flen = strlen(src->morpher_formula);
        Newx(dst->morpher_formula, flen + 1, char);
        Copy(src->morpher_formula, dst->morpher_formula, flen + 1, char);
        if (src->morpher_jit)
            dst->morpher_jit = jit_morpher_share(src->morpher_jit);
        else
            compile_morpher_formula(dst);
    }
}

/* Shallow copy with its own segment cache, so sampling does not move src's.
 * Must not outlive src or be passed to free_envelope. */
static void borrow_envelope(pTHX_ SegmentedEnvelope *dst, SegmentedEnvelope *src) {
    *dst = *src;
    reset_cache(dst);
    if (dst->morpher_cv)
        sv_2mortal(SvREFCNT_inc_simple_NN(dst->morpher_cv));
}

/* Sample every member of a bundle; the range defaults to the longest duration */
static SV *render_bundle(pTHX_ SV *self, I32 ax, I32 items, I32 first) {
    AV *av = bundle_envelopes(aTHX_ self);
    I32 i, n = av_len(av) + 1;
    double duration = 0.0;
    SegmentedEnvelope *envs = (SegmentedEnvelope *)SvPVX(sv_2mortal(newSV(n * sizeof(SegmentedEnvelope))));

    for (i = 0; i < n; i++) {
        borrow_envelope(aTHX_ &envs[i], bundle_member(aTHX_ av, i));
        if (envs[i].total_duration > duration)
            duration = envs[i].total_duration;
    }
    return render(aTHX_ envs, n, parse_grid(aTHX_ ax, items, first, duration));
}

/* New envelope of the same class as self, owned by a mortal so a dying morpher
 * callback cannot leak it. Flags are copied, the morpher is not. */
static SV *new_sampled_envelope(pTHX_ SV *self, SegmentedEnvelope *src, int segments, SegmentedEnvelope **out) {
    SegmentedEnvelope *env = new_envelope();
    SV *sv = sv_2mortal(bless_envelope(aTHX_ env, SvSTASH(SvRV(self))));
    int i;

    alloc_segments(env, segments);
    copy_flags(env, src);
    for (i = 0; i < segments; i++)
        env->curves[i] = 1.0;
    *out = env;
    return sv;
}

/* Deep copy of the same class as self */
static SV *clone_envelope(pTHX_ SV *self, SegmentedEnvelope *src, SegmentedEnvelope **out) {
    SegmentedEnvelope *env = new_envelope();
    copy_envelope(aTHX_ env, src);
    *out = env;
    return bless_envelope(aTHX_ env, SvSTASH(SvRV(self)));
}

MODULE = Math::SegmentedEnvelope    PACKAGE = Math::SegmentedEnvelope

PROTOTYPES: DISABLE

SV *
new(class, ...)
    SV *class
PREINIT:
    SegmentedEnvelope *env;
    SV *def_sv = NULL;
    AV *def_av;
    AV *levels_av = NULL, *durs_av = NULL, *curves_av = NULL;
    int i, num_levels = 0, num_durs = 0, num_curves = 0;
    int arg_start = 1;
    int is_morph = -1;
    const char *classname;
CODE:
    /* Parse arguments */
    if (items == 2) {
        def_sv = ST(1);
        arg_start = 2;
    } else if (items > 2) {
        if (SvROK(ST(1)) && SvTYPE(SvRV(ST(1))) == SVt_PVAV) {
            def_sv = ST(1);
            arg_start = 2;
        } else if (SvPOK(ST(1))) {
            STRLEN len;
            const char *key = SvPV(ST(1), len);
            if (strEQ(key, "def") && SvROK(ST(2)) && SvTYPE(SvRV(ST(2))) == SVt_PVAV) {
                def_sv = ST(2);
                arg_start = 3;
            }
        }
    }

    /* Check def in options if not found yet */
    for (i = arg_start; i < items; i += 2) {
        if (i + 1 < items && SvPOK(ST(i))) {
            STRLEN len;
            const char *key = SvPV(ST(i), len);
            if (strEQ(key, "def")) {
                def_sv = ST(i + 1);
            }
        }
    }

    /* Validate def_sv before allocating env */
    if (def_sv) {
        if (!SvROK(def_sv) || SvTYPE(SvRV(def_sv)) != SVt_PVAV)
            croak("def must be an array reference");
        def_av = (AV*)SvRV(def_sv);
        if (av_len(def_av) != 2)
            croak("def must have exactly 3 elements");

        levels_av = av_fetch_av(aTHX_ def_av, 0);
        durs_av   = av_fetch_av(aTHX_ def_av, 1);
        curves_av = av_fetch_av(aTHX_ def_av, 2);

        if (!levels_av || !durs_av || !curves_av)
            croak("def elements must be array references");

        num_levels = av_len(levels_av) + 1;
        num_durs   = av_len(durs_av) + 1;
        num_curves = av_len(curves_av) + 1;

        if (num_durs < 1)
            croak("envelope must have at least 1 segment");

        if (num_levels != num_durs + 1 || num_levels != num_curves + 1 || num_durs != num_curves)
            croak("size mismatch in envelope definition");
    }

    /* Pre-validate morpher_formula before allocating (croak-safe) */
    for (i = arg_start; i < items; i += 2) {
        if (i + 1 < items && SvPOK(ST(i)) && strEQ(SvPV_nolen(ST(i)), "morpher_formula")) {
            if (SvOK(ST(i + 1)))
                validate_morpher_formula(SvPV_nolen(ST(i + 1)));
        }
    }

    /* Allocate and zero-initialize */
    ensure_seeded(aTHX);
    env = new_envelope();
    env->border_start = Drand01();
    env->border_end = Drand01();

    /* Parse remaining key-value pairs */
    for (i = arg_start; i < items; i += 2) {
        if (i + 1 < items && SvPOK(ST(i))) {
            STRLEN len;
            const char *key = SvPV(ST(i), len);
            SV *val = ST(i + 1);

            if (strEQ(key, "is_morph")) {
                is_morph = SvTRUE(val) ? 1 : 0;
            } else if (strEQ(key, "is_hold")) {
                env->is_hold = SvTRUE(val) ? 1 : 0;
            } else if (strEQ(key, "is_fold_over")) {
                env->is_fold_over = SvTRUE(val) ? 1 : 0;
            } else if (strEQ(key, "is_wrap_neg")) {
                env->is_wrap_neg = SvTRUE(val) ? 1 : 0;
            } else if (strEQ(key, "morpher")) {
                if (SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
                    env->morpher_cv = newSVsv(val);
                }
            } else if (strEQ(key, "morpher_formula")) {
                if (SvOK(val)) {
                    STRLEN flen;
                    const char *formula = SvPV(val, flen);
                    set_morpher_formula(env, formula, flen);
                }
            } else if (strEQ(key, "border_level")) {
                if (SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVAV) {
                    AV *bl = (AV*)SvRV(val);
                    if (av_len(bl) >= 0)
                        env->border_start = av_fetch_nv(aTHX_ bl, 0, 0.0);
                    if (av_len(bl) >= 1)
                        env->border_end = av_fetch_nv(aTHX_ bl, 1, env->border_start);
                    else
                        env->border_end = env->border_start;
                } else if (SvOK(val)) {
                    env->border_start = SvNV(val);
                    env->border_end = env->border_start;
                }
            }
        }
    }

    /* An explicit is_morph wins over the one a formula implies */
    if (is_morph >= 0)
        env->is_morph = is_morph;

    /* Initialize envelope data */
    if (def_sv) {
        alloc_segments(env, num_durs);

        for (i = 0; i < num_levels; i++)
            env->levels[i] = av_fetch_nv(aTHX_ levels_av, i, 0.0);
        for (i = 0; i < num_durs; i++)
            env->durations[i] = av_fetch_nv(aTHX_ durs_av, i, 0.0);
        for (i = 0; i < num_curves; i++)
            env->curves[i] = av_fetch_nv(aTHX_ curves_av, i, 1.0);

        env->total_duration = calc_total_duration(env->durations, env->segments);
    } else {
        /* Generate random envelope */
        generate_random_envelope(aTHX_ env);
    }

    /* Create blessed reference */
    classname = (sv_isobject(class)) ? HvNAME(SvSTASH(SvRV(class)))
              : (SvPOK(class) ? SvPV_nolen(class) : "Math::SegmentedEnvelope");
    RETVAL = bless_envelope(aTHX_ env, gv_stashpv(classname, GV_ADD));
OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    if (self && SvROK(self) && sv_isobject(self) && sv_derived_from(self, "Math::SegmentedEnvelope")) {
        env = INT2PTR(SegmentedEnvelope*, SvIV(SvRV(self)));
        free_envelope(aTHX_ env);
    }

void
at(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "at");
    items = eval_times(aTHX_ env, ax, items, 1);
    XSRETURN(items);

int
segment_at(self, t)
    SV *self
    double t
PREINIT:
    SegmentedEnvelope *env;
    double pd, d;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "segment_at");
    if (env->total_duration <= 0.0 || isnan(t)) {
        RETVAL = 0;
    } else if (isinf(t)) {
        RETVAL = (t > 0 && env->segments > 0) ? (env->segments - 1) : 0;
    } else {
        t = wrap_pos(env, t);
        pd = 0;
        for (i = 0; i < env->segments; i++) {
            d = env->durations[i];
            if (t <= pd + d || i == env->segments - 1) {
                RETVAL = i;
                break;
            }
            pd += d;
        }
    }
OUTPUT:
    RETVAL

SV *
static(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
    SegmentedEnvelope *senv;
    CV *code;
CODE:
    env = get_envelope(aTHX_ self, "static");

    senv = new_envelope();
    copy_envelope(aTHX_ senv, env);
    code = newXS(NULL, static_eval, __FILE__);
    CvXSUBANY(code).any_ptr = senv;
    RETVAL = sv_bless(newRV_noinc((SV *)code), gv_stashpv("Math::SegmentedEnvelope::Static", GV_ADD));
OUTPUT:
    RETVAL

void
table(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope senv;
    SV *values;
CODE:
    borrow_envelope(aTHX_ &senv, get_envelope(aTHX_ self, "table"));
    values = render(aTHX_ &senv, 1, parse_grid(aTHX_ ax, items, 1, senv.total_duration));
    items = return_doubles(aTHX_ ax, (double *)SvPVX(values), SvCUR(values) / sizeof(double));
    XSRETURN(items);

SV *
packed_table(self, format, ...)
    SV *self
    const char *format
PREINIT:
    SegmentedEnvelope senv;
    sample_format fmt;
CODE:
    fmt = parse_format(format);
    borrow_envelope(aTHX_ &senv, get_envelope(aTHX_ self, "packed_table"));
    RETVAL = render(aTHX_ &senv, 1, parse_grid(aTHX_ ax, items, 2, senv.total_duration));
    convert_samples(aTHX_ RETVAL, fmt);
    SvREFCNT_inc_simple_void_NN(RETVAL);
OUTPUT:
    RETVAL

void
clean(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "clean");
    env->total_duration = calc_total_duration(env->durations, env->segments);
    reset_cache(env);

double
duration(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "duration");
    RETVAL = env->total_duration;
OUTPUT:
    RETVAL

int
segments(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "segments");
    RETVAL = env->segments;
OUTPUT:
    RETVAL

SV *
level(self, idx, ...)
    SV *self
    int idx
PREINIT:
    SegmentedEnvelope *env;
    int real_idx;
CODE:
    env = get_envelope(aTHX_ self, "level");
    real_idx = (idx >= 0) ? idx : (env->segments + 1 + idx);

    if (real_idx < 0 || real_idx > env->segments)
        croak("no such index '%d' in definition part '0'", idx);

    if (items > 2) {
        env->levels[real_idx] = SvNV(ST(2));
    }

    RETVAL = newSVnv(env->levels[real_idx]);
OUTPUT:
    RETVAL

void
levels(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "levels");

    if (items > 1) {
        if (items - 1 != env->segments + 1)
            croak("size mismatch against initial definition");
        for (i = 0; i <= env->segments; i++)
            env->levels[i] = SvNV(ST(i + 1));
    }

    SP -= items;
    EXTEND(SP, env->segments + 1);
    for (i = 0; i <= env->segments; i++)
        PUSHs(sv_2mortal(newSVnv(env->levels[i])));
    XSRETURN(env->segments + 1);

SV *
dur(self, idx, ...)
    SV *self
    int idx
PREINIT:
    SegmentedEnvelope *env;
    int real_idx;
CODE:
    env = get_envelope(aTHX_ self, "dur");
    real_idx = (idx >= 0) ? idx : (env->segments + idx);

    if (real_idx < 0 || real_idx >= env->segments)
        croak("no such index '%d' in definition part '1'", idx);

    if (items > 2) {
        env->durations[real_idx] = SvNV(ST(2));
        env->total_duration = calc_total_duration(env->durations, env->segments);
        reset_cache(env);
    }

    RETVAL = newSVnv(env->durations[real_idx]);
OUTPUT:
    RETVAL

void
durs(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "durs");

    if (items > 1) {
        if (items - 1 != env->segments)
            croak("size mismatch against initial definition");
        for (i = 0; i < env->segments; i++)
            env->durations[i] = SvNV(ST(i + 1));
        env->total_duration = calc_total_duration(env->durations, env->segments);
        reset_cache(env);
    }

    SP -= items;
    EXTEND(SP, env->segments);
    for (i = 0; i < env->segments; i++)
        PUSHs(sv_2mortal(newSVnv(env->durations[i])));
    XSRETURN(env->segments);

SV *
curve(self, idx, ...)
    SV *self
    int idx
PREINIT:
    SegmentedEnvelope *env;
    int real_idx;
CODE:
    env = get_envelope(aTHX_ self, "curve");
    real_idx = (idx >= 0) ? idx : (env->segments + idx);

    if (real_idx < 0 || real_idx >= env->segments)
        croak("no such index '%d' in definition part '2'", idx);

    if (items > 2) {
        env->curves[real_idx] = SvNV(ST(2));
    }

    RETVAL = newSVnv(env->curves[real_idx]);
OUTPUT:
    RETVAL

void
curves(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "curves");

    if (items > 1) {
        if (items - 1 != env->segments)
            croak("size mismatch against initial definition");
        for (i = 0; i < env->segments; i++)
            env->curves[i] = SvNV(ST(i + 1));
    }

    SP -= items;
    EXTEND(SP, env->segments);
    for (i = 0; i < env->segments; i++)
        PUSHs(sv_2mortal(newSVnv(env->curves[i])));
    XSRETURN(env->segments);

SV *
is_morph(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "is_morph");
    if (items > 1)
        env->is_morph = SvTRUE(ST(1)) ? 1 : 0;
    RETVAL = env->is_morph ? &PL_sv_yes : &PL_sv_no;
OUTPUT:
    RETVAL

SV *
is_hold(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "is_hold");
    if (items > 1)
        env->is_hold = SvTRUE(ST(1)) ? 1 : 0;
    RETVAL = env->is_hold ? &PL_sv_yes : &PL_sv_no;
OUTPUT:
    RETVAL

SV *
is_fold_over(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "is_fold_over");
    if (items > 1)
        env->is_fold_over = SvTRUE(ST(1)) ? 1 : 0;
    RETVAL = env->is_fold_over ? &PL_sv_yes : &PL_sv_no;
OUTPUT:
    RETVAL

SV *
is_wrap_neg(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "is_wrap_neg");
    if (items > 1)
        env->is_wrap_neg = SvTRUE(ST(1)) ? 1 : 0;
    RETVAL = env->is_wrap_neg ? &PL_sv_yes : &PL_sv_no;
OUTPUT:
    RETVAL

SV *
morpher(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "morpher");
    if (items > 1) {
        if (env->morpher_cv) {
            SvREFCNT_dec(env->morpher_cv);
            env->morpher_cv = NULL;
        }
        if (SvOK(ST(1)) && SvROK(ST(1)) && SvTYPE(SvRV(ST(1))) == SVt_PVCV) {
            env->morpher_cv = newSVsv(ST(1));
        }
    }
    if (env->morpher_cv && SvOK(env->morpher_cv))
        RETVAL = newSVsv(env->morpher_cv);
    else
        RETVAL = &PL_sv_undef;
OUTPUT:
    RETVAL

SV *
morpher_formula(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "morpher_formula");
    if (items > 1) {
        if (!SvOK(ST(1))) {
            /* undef = reset to default */
            te_free(env->morpher_expr); env->morpher_expr = NULL;
            jit_morpher_free(env->morpher_jit); env->morpher_jit = NULL;
            if (env->morpher_formula) { Safefree(env->morpher_formula); env->morpher_formula = NULL; }
            env->morpher_fn = NULL;
        } else {
            STRLEN flen;
            const char *formula = SvPV(ST(1), flen);
            validate_morpher_formula(formula);
            set_morpher_formula(env, formula, flen);
        }
    }
    if (env->morpher_formula)
        RETVAL = newSVpv(env->morpher_formula, 0);
    else if (env->morpher_fn) {
        /* Find the name of the predefined morpher */
        const morpher_entry *e;
        RETVAL = &PL_sv_undef;
        for (e = predefined_morphers; e->name; e++) {
            if (e->fn == env->morpher_fn) {
                RETVAL = newSVpv(e->name, 0);
                break;
            }
        }
    }
    else
        RETVAL = &PL_sv_undef;
OUTPUT:
    RETVAL

void
morpher_formulas(...)
CODE:
{
    const morpher_entry *e;
    int count = 0;
    SP -= items;
    for (e = predefined_morphers; e->name; e++)
        count++;
    EXTEND(SP, count);
    for (e = predefined_morphers; e->name; e++)
        PUSHs(sv_2mortal(newSVpv(e->name, 0)));
    XSRETURN(count);
}

SV *
morpher_jit_backend(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "morpher_jit_backend");
    if (env->morpher_jit)
        RETVAL = newSVpv(jit_backend_name(env->morpher_jit), 0);
    else if (env->morpher_fn && !env->morpher_formula)
        RETVAL = newSVpv("builtin", 0);
    else
        RETVAL = newSVpv("none", 0);
OUTPUT:
    RETVAL

SV *
border_level(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
    AV *result;
CODE:
    env = get_envelope(aTHX_ self, "border_level");
    if (items > 1) {
        SV *val = ST(1);
        if (SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVAV) {
            AV *bl = (AV*)SvRV(val);
            if (av_len(bl) >= 0)
                env->border_start = av_fetch_nv(aTHX_ bl, 0, 0.0);
            if (av_len(bl) >= 1)
                env->border_end = av_fetch_nv(aTHX_ bl, 1, env->border_start);
            else
                env->border_end = env->border_start;
        } else if (SvOK(val)) {
            env->border_start = SvNV(val);
            env->border_end = env->border_start;
        }
    }
    result = newAV();
    av_push(result, newSVnv(env->border_start));
    av_push(result, newSVnv(env->border_end));
    RETVAL = newRV_noinc((SV*)result);
OUTPUT:
    RETVAL

SV *
normalize_duration(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "normalize_duration");
    normalize_sum(env->durations, env->segments);
    env->total_duration = calc_total_duration(env->durations, env->segments);
    reset_cache(env);
    RETVAL = newSVsv(self);
OUTPUT:
    RETVAL

SV *
def(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
    AV *result, *levels_av, *durs_av, *curves_av;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "def");

    levels_av = newAV();
    durs_av = newAV();
    curves_av = newAV();

    for (i = 0; i <= env->segments; i++)
        av_push(levels_av, newSVnv(env->levels[i]));
    for (i = 0; i < env->segments; i++) {
        av_push(durs_av, newSVnv(env->durations[i]));
        av_push(curves_av, newSVnv(env->curves[i]));
    }

    result = newAV();
    av_push(result, newRV_noinc((SV*)levels_av));
    av_push(result, newRV_noinc((SV*)durs_av));
    av_push(result, newRV_noinc((SV*)curves_av));

    RETVAL = newRV_noinc((SV*)result);
OUTPUT:
    RETVAL

SV *
spline(...)
PREINIT:
    AV *times_av, *values_av;
    int n, total_segs, res, span, i, idx, arg_start;
    double tension, tau;
    double *times, *vals;
    int is_morph = -1;
    SegmentedEnvelope *env;
    const char *classname;
    SV *times_ref, *values_ref;
CODE:
    /* Detect class method vs instance method vs function call */
    if (items >= 3 && (sv_isobject(ST(0)) || (SvPOK(ST(0)) && !SvROK(ST(0))))) {
        classname = sv_isobject(ST(0)) ? HvNAME(SvSTASH(SvRV(ST(0)))) : SvPV_nolen(ST(0));
        times_ref = ST(1);
        values_ref = ST(2);
        arg_start = 3;
    } else if (items >= 2 && !sv_isobject(ST(0))) {
        classname = "Math::SegmentedEnvelope";
        times_ref = ST(0);
        values_ref = ST(1);
        arg_start = 2;
    } else {
        croak("Usage: spline(\\@times, \\@values, %%opts)");
    }

    if (!SvROK(times_ref) || SvTYPE(SvRV(times_ref)) != SVt_PVAV)
        croak("spline: times must be an array reference");
    if (!SvROK(values_ref) || SvTYPE(SvRV(values_ref)) != SVt_PVAV)
        croak("spline: values must be an array reference");

    times_av = (AV*)SvRV(times_ref);
    values_av = (AV*)SvRV(values_ref);
    n = av_len(times_av) + 1;
    if (n < 2)
        croak("spline requires at least 2 points");
    if (n != av_len(values_av) + 1)
        croak("spline: times and values must have equal length");

    /* Pre-validate morpher_formula before allocating */
    for (i = arg_start; i < items; i += 2) {
        if (i + 1 < items && SvPOK(ST(i)) && strEQ(SvPV_nolen(ST(i)), "morpher_formula")) {
            if (SvOK(ST(i + 1)))
                validate_morpher_formula(SvPV_nolen(ST(i + 1)));
        }
    }

    /* Parse optional key-value args */
    res = 8;
    tension = 0.0;
    for (i = arg_start; i < items; i += 2) {
        if (i + 1 < items && SvPOK(ST(i))) {
            const char *key = SvPV_nolen(ST(i));
            if (strEQ(key, "resolution"))
                res = SvIV(ST(i + 1));
            else if (strEQ(key, "tension"))
                tension = SvNV(ST(i + 1));
        }
    }
    if (res < 1) res = 1;
    if (tension < 0.0) tension = 0.0;
    if (tension > 1.0) tension = 1.0;
    tau = (1.0 - tension) * 0.5;

    /* Read input arrays */
    Newx(times, n, double);
    Newx(vals, n, double);
    for (i = 0; i < n; i++) {
        times[i] = av_fetch_nv(aTHX_ times_av, i, 0.0);
        vals[i] = av_fetch_nv(aTHX_ values_av, i, 0.0);
    }

    /* Allocate envelope: (n-1)*res segments, (n-1)*res+1 levels */
    total_segs = (n - 1) * res;
    env = new_envelope();
    alloc_segments(env, total_segs);

    idx = 0;
    for (span = 0; span < n - 1; span++) {
        double dt = times[span + 1] - times[span];
        double seg_dur = (dt > 0.0) ? dt / res : 0.0;
        double p0 = vals[span > 0 ? span - 1 : span];
        double p1 = vals[span];
        double p2 = vals[span + 1];
        double p3 = vals[span + 2 < n ? span + 2 : span + 1];

        for (i = 0; i <= res; i++) {
            if (span > 0 && i == 0) continue;
            {
                double s = (double)i / res;
                double s2 = s * s;
                double s3 = s2 * s;
                double v = (-tau*s3 + 2*tau*s2 - tau*s) * p0
                         + ((2-tau)*s3 + (tau-3)*s2 + 1) * p1
                         + ((tau-2)*s3 + (3-2*tau)*s2 + tau*s) * p2
                         + (tau*s3 - tau*s2) * p3;

                env->levels[idx] = v;
                if (idx > 0) {
                    env->durations[idx - 1] = seg_dur;
                    env->curves[idx - 1] = 1.0;
                }
                idx++;
            }
        }
    }

    env->total_duration = calc_total_duration(env->durations, env->segments);

    Safefree(times);
    Safefree(vals);

    /* Parse remaining envelope options (is_morph, etc.) */
    for (i = arg_start; i < items; i += 2) {
        if (i + 1 < items && SvPOK(ST(i))) {
            const char *key = SvPV_nolen(ST(i));
            SV *val = ST(i + 1);
            if (strEQ(key, "is_morph"))
                is_morph = SvTRUE(val) ? 1 : 0;
            else if (strEQ(key, "is_hold"))
                env->is_hold = SvTRUE(val) ? 1 : 0;
            else if (strEQ(key, "is_fold_over"))
                env->is_fold_over = SvTRUE(val) ? 1 : 0;
            else if (strEQ(key, "is_wrap_neg"))
                env->is_wrap_neg = SvTRUE(val) ? 1 : 0;
            else if (strEQ(key, "morpher_formula")) {
                if (SvOK(val)) {
                    STRLEN flen;
                    const char *formula = SvPV(val, flen);
                    set_morpher_formula(env, formula, flen);
                }
            } else if (strEQ(key, "morpher")) {
                if (SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV)
                    env->morpher_cv = newSVsv(val);
            }
        }
    }

    if (is_morph >= 0)
        env->is_morph = is_morph;

    RETVAL = bless_envelope(aTHX_ env, gv_stashpv(classname, GV_ADD));
OUTPUT:
    RETVAL

SV *
quantize(self, steps)
    SV *self
    int steps
PREINIT:
    SegmentedEnvelope *env, *nenv;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "quantize");
    if (steps < 2) steps = 2;

    RETVAL = clone_envelope(aTHX_ self, env, &nenv);
    for (i = 0; i <= nenv->segments; i++)
        nenv->levels[i] = floor(nenv->levels[i] * steps + 0.5) / steps;
OUTPUT:
    RETVAL

SV *
trim(self, from_t, to_t, ...)
    SV *self
    double from_t
    double to_t
PREINIT:
    SegmentedEnvelope *env, *nenv;
    SegmentedEnvelope senv;
    int i, segments;
    double dur, seg_dur;
CODE:
    env = get_envelope(aTHX_ self, "trim");

    dur = to_t - from_t;
    if (dur <= 0.0)
        croak("trim: to_t must be greater than from_t");

    segments = 32;
    for (i = 3; i < items; i += 2) {
        if (i + 1 < items && SvPOK(ST(i)) && strEQ(SvPV_nolen(ST(i)), "segments"))
            segments = SvIV(ST(i + 1));
    }
    if (segments < 1) segments = 1;

    seg_dur = dur / segments;

    /* Borrow parent for evaluation */
    borrow_envelope(aTHX_ &senv, env);

    RETVAL = new_sampled_envelope(aTHX_ self, env, segments, &nenv);
    for (i = 0; i <= segments; i++)
        nenv->levels[i] = envelope_at(aTHX_ &senv, from_t + i * seg_dur);
    for (i = 0; i < segments; i++)
        nenv->durations[i] = seg_dur;
    nenv->total_duration = dur;
    SvREFCNT_inc_simple_void_NN(RETVAL);
OUTPUT:
    RETVAL

SV *
lerp(self, other_sv, mix)
    SV *self
    SV *other_sv
    double mix
PREINIT:
    SegmentedEnvelope *a, *b, *nenv;
    int i;
    double imix;
CODE:
    a = get_envelope(aTHX_ self, "lerp");
    b = get_envelope(aTHX_ other_sv, "lerp");

    if (a->segments != b->segments)
        croak("lerp: envelopes must have the same number of segments (use blend for different sizes)");

    imix = 1.0 - mix;

    RETVAL = clone_envelope(aTHX_ self, a, &nenv);
    for (i = 0; i <= a->segments; i++)
        nenv->levels[i] = a->levels[i] * imix + b->levels[i] * mix;
    for (i = 0; i < a->segments; i++) {
        nenv->durations[i] = a->durations[i] * imix + b->durations[i] * mix;
        nenv->curves[i] = a->curves[i] * imix + b->curves[i] * mix;
    }
    nenv->total_duration = calc_total_duration(nenv->durations, nenv->segments);
OUTPUT:
    RETVAL

SV *
resample(self, num_segments)
    SV *self
    int num_segments
PREINIT:
    SegmentedEnvelope *env, *nenv;
    SegmentedEnvelope senv;
    int i;
    double seg_dur;
CODE:
    env = get_envelope(aTHX_ self, "resample");
    if (num_segments < 1) num_segments = 1;

    borrow_envelope(aTHX_ &senv, env);

    seg_dur = env->total_duration / num_segments;

    RETVAL = new_sampled_envelope(aTHX_ self, env, num_segments, &nenv);
    for (i = 0; i <= num_segments; i++)
        nenv->levels[i] = envelope_at(aTHX_ &senv, i * seg_dur);
    for (i = 0; i < num_segments; i++)
        nenv->durations[i] = seg_dur;
    nenv->total_duration = env->total_duration;
    SvREFCNT_inc_simple_void_NN(RETVAL);
OUTPUT:
    RETVAL

SV *
clamp(self, lo, hi)
    SV *self
    double lo
    double hi
PREINIT:
    SegmentedEnvelope *env, *nenv;
    int i;
    double v;
CODE:
    env = get_envelope(aTHX_ self, "clamp");
    if (lo > hi) {
        double tmp = lo;
        lo = hi;
        hi = tmp;
    }

    RETVAL = clone_envelope(aTHX_ self, env, &nenv);
    for (i = 0; i <= nenv->segments; i++) {
        v = nenv->levels[i];
        nenv->levels[i] = (v < lo) ? lo : (v > hi) ? hi : v;
    }
OUTPUT:
    RETVAL

SV *
smooth(self, ...)
    SV *self
PREINIT:
    SegmentedEnvelope *env, *nenv;
    int i, passes, p;
    double *buf;
CODE:
    env = get_envelope(aTHX_ self, "smooth");
    passes = (items > 1) ? SvIV(ST(1)) : 1;
    if (passes < 1) passes = 1;

    RETVAL = clone_envelope(aTHX_ self, env, &nenv);

    /* Moving average smoothing: keep endpoints fixed */
    Newx(buf, env->segments + 1, double);
    for (p = 0; p < passes; p++) {
        Copy(nenv->levels, buf, env->segments + 1, double);
        for (i = 1; i < env->segments; i++)
            nenv->levels[i] = (buf[i-1] + buf[i] + buf[i+1]) / 3.0;
    }
    Safefree(buf);
OUTPUT:
    RETVAL

SV *
derivative(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env, *nenv;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "derivative");

    RETVAL = new_sampled_envelope(aTHX_ self, env, env->segments, &nenv);
    Copy(env->durations, nenv->durations, env->segments, double);
    nenv->total_duration = env->total_duration;

    /* Rate of change at each breakpoint (forward difference) */
    for (i = 0; i < env->segments; i++) {
        double dl = env->levels[i+1] - env->levels[i];
        double dt = env->durations[i];
        nenv->levels[i] = (dt > 0) ? dl / dt : 0;
    }
    /* Last level: same as previous (no forward segment) */
    nenv->levels[env->segments] = nenv->levels[env->segments - 1];
    SvREFCNT_inc_simple_void_NN(RETVAL);
OUTPUT:
    RETVAL

SV *
integrate(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env, *nenv;
    SegmentedEnvelope senv;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "integrate");

    borrow_envelope(aTHX_ &senv, env);

    RETVAL = new_sampled_envelope(aTHX_ self, env, env->segments, &nenv);
    Copy(env->durations, nenv->durations, env->segments, double);
    nenv->total_duration = env->total_duration;
    for (i = 0; i < env->segments; i++)
        nenv->levels[i + 1] = nenv->levels[i] + segment_area(aTHX_ &senv, i);
    SvREFCNT_inc_simple_void_NN(RETVAL);
OUTPUT:
    RETVAL

SV *
from_samples(...)
PREINIT:
    AV *samples_av;
    SegmentedEnvelope *env;
    int n, i;
    double seg_dur, dur;
    SV *samples_ref;
    HV *stash;
    int arg_start = 2;
CODE:
    /* Detect class method vs instance method vs function call */
    if (items >= 3 && (sv_isobject(ST(0)) || (SvPOK(ST(0)) && !SvROK(ST(0))))) {
        stash = sv_isobject(ST(0)) ? SvSTASH(SvRV(ST(0))) : gv_stashsv(ST(0), GV_ADD);
        samples_ref = ST(1);
        dur = SvNV(ST(2));
        arg_start = 3;
    } else if (items >= 2 && !sv_isobject(ST(0))) {
        stash = gv_stashpv("Math::SegmentedEnvelope", GV_ADD);
        samples_ref = ST(0);
        dur = SvNV(ST(1));
        arg_start = 2;
    } else {
        croak("Usage: from_samples(\\@values, $duration)");
    }

    if (!SvROK(samples_ref) || SvTYPE(SvRV(samples_ref)) != SVt_PVAV)
        croak("from_samples: samples must be an array reference");

    samples_av = (AV*)SvRV(samples_ref);
    n = av_len(samples_av) + 1;
    if (n < 2)
        croak("from_samples requires at least 2 samples");
    if (dur <= 0)
        croak("from_samples: duration must be positive");

    seg_dur = dur / (n - 1);

    env = new_envelope();
    alloc_segments(env, n - 1);

    for (i = 0; i < n; i++)
        env->levels[i] = av_fetch_nv(aTHX_ samples_av, i, 0.0);
    for (i = 0; i < n - 1; i++) {
        env->durations[i] = seg_dur;
        env->curves[i] = 1.0;
    }
    env->total_duration = dur;

    for (i = arg_start; i < items; i += 2) {
        if (i + 1 < items && SvPOK(ST(i))) {
            const char *key = SvPV_nolen(ST(i));
            SV *val = ST(i + 1);
            if (strEQ(key, "is_hold"))
                env->is_hold = SvTRUE(val) ? 1 : 0;
            else if (strEQ(key, "is_fold_over"))
                env->is_fold_over = SvTRUE(val) ? 1 : 0;
            else if (strEQ(key, "is_wrap_neg"))
                env->is_wrap_neg = SvTRUE(val) ? 1 : 0;
        }
    }

    RETVAL = bless_envelope(aTHX_ env, stash);
OUTPUT:
    RETVAL

SV *
_raw_levels(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
CODE:
    env = get_envelope(aTHX_ self, "_raw_levels");
    if (!env->levels || env->segments < 1)
        RETVAL = newSVpvn("", 0);
    else
        RETVAL = newSVpvn((const char *)env->levels, (env->segments + 1) * sizeof(double));
OUTPUT:
    RETVAL

SV *
_flatten(self, pieces, first, last)
    SV *self
    int pieces
    int first
    int last
PREINIT:
    SegmentedEnvelope *env, *nenv;
    SegmentedEnvelope senv;
    int i, j, n;
    double total;
CODE:
    env = get_envelope(aTHX_ self, "_flatten");
    borrow_envelope(aTHX_ &senv, env);
    if (pieces < 1) pieces = 1;
    if (first < 0) first = 0;
    if (last >= senv.segments) last = senv.segments - 1;
    total = senv.segments;
    if (last >= first)
        total += ((double)last - first + 1) * (pieces - 1.0);
    if (total >= INT_MAX)
        croak("too many segments");

    RETVAL = new_sampled_envelope(aTHX_ self, env, (int)total, &nenv);
    nenv->levels[0] = senv.levels[0];
    n = 0;
    for (i = 0; i < senv.segments; i++) {
        int straight = senv.durations[i] <= 0.0 || senv.levels[i] == senv.levels[i + 1]
                    || (!senv.is_morph && fabs(senv.curves[i]) == 1.0);
        if (straight || i < first || i > last) {
            nenv->levels[n + 1] = senv.levels[i + 1];
            nenv->durations[n] = senv.durations[i];
            nenv->curves[n++] = senv.curves[i];
            continue;
        }
        for (j = 1; j <= pieces; j++) {
            nenv->levels[n + 1] = segment_value(aTHX_ &senv, i, (double)j / pieces);
            nenv->durations[n++] = senv.durations[i] / pieces;
        }
    }
    nenv->segments = n;
    nenv->total_duration = calc_total_duration(nenv->durations, n);
    SvREFCNT_inc_simple_void_NN(RETVAL);
OUTPUT:
    RETVAL

SV *
simplify(self, tolerance = 1e-3)
    SV *self
    double tolerance
PREINIT:
    SegmentedEnvelope *env, *nenv;
    int a, k, end, n;
CODE:
    env = get_envelope(aTHX_ self, "simplify");
    if (!(tolerance >= 0.0))
        croak("simplify: tolerance must not be negative");

    RETVAL = clone_envelope(aTHX_ self, env, &nenv);
    n = 0;
    for (a = 0; a < env->segments; a = end) {
        double dt = 0.0, end_dt = env->durations[a];
        double lo = -INFINITY, hi = INFINITY; /* slopes that stay within tolerance so far */

        end = a + 1;
        for (k = a; k < env->segments && k - end < SIMPLIFY_LOOKAHEAD; k++) {
            double rise = env->levels[k + 1] - env->levels[a];
            if (env->is_morph || fabs(env->curves[k]) != 1.0 || env->durations[k] <= 0.0)
                break;
            dt += env->durations[k];
            if (rise / dt >= lo && rise / dt <= hi) {
                end = k + 1;
                end_dt = dt;
            }
            if ((rise - tolerance) / dt > lo) lo = (rise - tolerance) / dt;
            if ((rise + tolerance) / dt < hi) hi = (rise + tolerance) / dt;
            if (lo > hi)
                break;
        }
        nenv->levels[n + 1] = env->levels[end];
        nenv->durations[n] = end_dt;
        nenv->curves[n++] = env->curves[a];
    }
    nenv->segments = n;
    nenv->total_duration = calc_total_duration(nenv->durations, n);
OUTPUT:
    RETVAL

SV *
clone(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env, *nenv;
CODE:
    env = get_envelope(aTHX_ self, "clone");
    RETVAL = clone_envelope(aTHX_ self, env, &nenv);
OUTPUT:
    RETVAL

double
area(self)
    SV *self
PREINIT:
    SegmentedEnvelope *env;
    SegmentedEnvelope senv;
    int i;
CODE:
    env = get_envelope(aTHX_ self, "area");
    borrow_envelope(aTHX_ &senv, env);
    RETVAL = 0.0;
    for (i = 0; i < senv.segments; i++)
        RETVAL += segment_area(aTHX_ &senv, i);
OUTPUT:
    RETVAL

void
_extremes(self, samples)
    SV *self
    int samples
PREINIT:
    SegmentedEnvelope *env;
    SegmentedEnvelope senv;
    double lo, hi;
    int i, j, n, seen;
PPCODE:
    env = get_envelope(aTHX_ self, "_extremes");
    borrow_envelope(aTHX_ &senv, env);
    lo = hi = senv.levels[0];
    seen = senv.durations[0] <= 0.0;
    for (i = 0; i < senv.segments; i++) {
        int exact = !senv.is_morph && senv.curves[i] != 0.0;
        if (senv.durations[i] <= 0.0)
            continue;
        n = 1;
        if (senv.is_morph) {
            n = (int)ceil(samples * (senv.durations[i] / senv.total_duration));
            if (n < MIN_SEGMENT_SAMPLES)
                n = MIN_SEGMENT_SAMPLES;
        }
        for (j = 0; j <= n; j++) {
            double v = exact ? senv.levels[i + j] : segment_value(aTHX_ &senv, i, (double)j / n);
            if (isnan(v)) continue;
            if (!seen || v < lo) lo = v;
            if (!seen || v > hi) hi = v;
            seen = 1;
        }
    }
    if (senv.is_hold && senv.durations[senv.segments - 1] <= 0.0) {
        double v = senv.levels[senv.segments];
        if (v < lo) lo = v;
        if (v > hi) hi = v;
    }
    SPAGAIN; /* the callback may have reallocated the Perl stack */
    SP -= items;
    EXTEND(SP, 2);
    mPUSHn(lo);
    mPUSHn(hi);

MODULE = Math::SegmentedEnvelope    PACKAGE = Math::SegmentedEnvelope::Static

void
DESTROY(self)
    SV *self
PREINIT:
    CV *code;
CODE:
    if ((code = get_static_cv(aTHX_ self))) {
        free_envelope(aTHX_ (SegmentedEnvelope *)CvXSUBANY(code).any_ptr);
        CvXSUBANY(code).any_ptr = NULL;
    }

void
call(self, ...)
    SV *self
PREINIT:
    CV *code;
CODE:
    code = get_static_cv(aTHX_ self);
    if (!code || !CvXSUBANY(code).any_ptr)
        croak("call: not a Math::SegmentedEnvelope::Static object");
    items = eval_times(aTHX_ (SegmentedEnvelope *)CvXSUBANY(code).any_ptr, ax, items, 1);
    XSRETURN(items);

MODULE = Math::SegmentedEnvelope    PACKAGE = Math::SegmentedEnvelope::Bundle

void
at(self, ...)
    SV *self
PREINIT:
    AV *av;
    double small[SMALL_ROW];
    double *row = small;
    I32 i, k, n, total;
CODE:
    av = bundle_envelopes(aTHX_ self);
    n = av_len(av) + 1;
    total = (items - 1) * n;
    if (total > SMALL_ROW)
        row = (double *)SvPVX(sv_2mortal(newSV(total * sizeof(double))));
    for (i = 1; i < items; i++) {
        double t = SvNV(ST(i));
        for (k = 0; k < n; k++)
            row[(i - 1) * n + k] = envelope_at(aTHX_ bundle_member(aTHX_ av, k), t);
    }
    items = return_doubles(aTHX_ ax, row, total);
    XSRETURN(items);

void
table(self, ...)
    SV *self
PREINIT:
    SV *values;
CODE:
    values = render_bundle(aTHX_ self, ax, items, 1);
    items = return_doubles(aTHX_ ax, (double *)SvPVX(values), SvCUR(values) / sizeof(double));
    XSRETURN(items);

SV *
packed_table(self, format, ...)
    SV *self
    const char *format
PREINIT:
    sample_format fmt;
CODE:
    fmt = parse_format(format);
    RETVAL = render_bundle(aTHX_ self, ax, items, 2);
    convert_samples(aTHX_ RETVAL, fmt);
    SvREFCNT_inc_simple_void_NN(RETVAL);
OUTPUT:
    RETVAL
