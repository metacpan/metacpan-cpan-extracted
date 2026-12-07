/* Owned RNG contexts around the vendored R kernels. GPL-2-or-later. */
#ifndef MATH_RMATH_RNG_H
#define MATH_RMATH_RNG_H
#include <stdatomic.h>
#include <R_ext/Random.h>

typedef struct {
    int kind;
    int normal_kind;
    double normal_cache;
    Int32 state[625];
    SV *uniform, *init, *normal;
} MVRng;
static MVRng *mv_active_rng = NULL;
static atomic_flag mv_math_lock = ATOMIC_FLAG_INIT;
static _Thread_local int mv_inside_math = 0;
static _Thread_local SV *mv_callback_error = NULL;
static _Thread_local uint32_t mv_cleanup_rng = 1;
static const int mv_seed_lengths[8] = {3,2,2,625,101,0,101,6};
static RNGtype RNG_kind = MERSENNE_TWISTER;
static Sampletype Sample_kind = REJECTION;
static Int32 dummy[628];
typedef struct { int n_seed; Int32 *i_seed; } RNGTAB;
static RNGTAB RNG_Table[8] = {
    {3,dummy}, {2,dummy}, {2,dummy}, {625,dummy},
    {101,dummy}, {0,dummy}, {101,dummy}, {6,dummy}
};
#define RNG_DEFAULT MERSENNE_TWISTER
#define I1 (RNG_Table[RNG_kind].i_seed[0])
#define I2 (RNG_Table[RNG_kind].i_seed[1])
#define I3 (RNG_Table[RNG_kind].i_seed[2])
#define d2_32 4294967296.
#define i2_32m1 2.328306437080797e-10
#define KT 9.31322574615479e-10
#define KT_pos (RNG_Table[KNUTH_TAOCP].i_seed[100])
#define error(...) croak(__VA_ARGS__)
#ifdef _
#undef _
#endif
#define _(x) x
#define R_INLINE inline
static double MT_genrand(void);
static Int32 KT_next(void);
static void RNG_Init_R_KT(Int32);
static void RNG_Init_KT2(Int32);
static void Randomize(RNGtype kind) {
    PERL_UNUSED_ARG(kind);
    mv_fail("InvalidArgument", "Invalid all-zero RNG state");
}
static double mv_user_uniform(void) {
    dSP;
    MV_REQUIRE(mv_active_rng && mv_active_rng->uniform, "User RNG has no uniform callback");
    /* Never longjmp through a kernel that owns malloc/calloc scratch. After
     * failure, finish this one kernel with a varying cleanup-only stream. */
    if (mv_callback_error) {
        mv_cleanup_rng = mv_cleanup_rng * 1664525u + 1013904223u;
        return ((double)mv_cleanup_rng + .5) / 4294967296.;
    }
    ENTER; SAVETMPS;
    PUSHMARK(SP); PUTBACK;
    int count = call_sv(mv_active_rng->uniform, G_SCALAR | G_EVAL);
    SPAGAIN;
    SV *result = count ? POPs : &PL_sv_undef;
    double value = .5;
    if (SvROK(ERRSV) || SvTRUE(ERRSV)) {
        mv_callback_error = newSVsv(ERRSV);
        sv_setsv(ERRSV,&PL_sv_undef);
    } else if (SvROK(result) || !SvOK(result) || !looks_like_number(result)) {
        mv_callback_error = mv_exception("InvalidArgument","User uniform callback must return a numeric scalar");
    } else {
        value = SvNV(result);
        if (!isfinite(value) || value <= 0 || value >= 1)
            mv_callback_error = mv_exception("InvalidArgument",
                "User uniform callback must return a number strictly between zero and one");
    }
    PUTBACK; FREETMPS; LEAVE;
    if (mv_callback_error) {
        mv_cleanup_rng = mv_cleanup_rng * 1664525u + 1013904223u;
        return ((double)mv_cleanup_rng + .5) / 4294967296.;
    }
    return value;
}
static void mv_check_callback(void) {
    if (mv_callback_error) {
        SV *error_sv = sv_2mortal(mv_callback_error);
        mv_callback_error = NULL;
        croak_sv(error_sv);
    }
}
/* Keep the upstream file byte-identical, including its private BM cache.
 * Only the exported entry point is adapted for Perl-owned normal callbacks. */
#define norm_rand mv_builtin_norm_rand
#define N01_kind mv_normal_kind
#undef _
#include "../vendor/R/src/nmath/snorm.c"
#undef N01_kind
#undef norm_rand
#undef repeat
#undef C1
#undef C2
#undef g
#undef BIG

double norm_rand(void) {
    if (mv_normal_kind != USER_NORM) return mv_builtin_norm_rand();
    dTHX;
    dSP;
    MV_REQUIRE(mv_active_rng && mv_active_rng->normal, "User normal generator has no normal callback");
    if (mv_callback_error) return 0.0; /* finish current kernel before propagating */
    ENTER; SAVETMPS;
    PUSHMARK(SP); PUTBACK;
    int count = call_sv(mv_active_rng->normal, G_SCALAR | G_EVAL);
    SPAGAIN;
    SV *result = count ? POPs : &PL_sv_undef;
    double value = 0.0;
    if (SvROK(ERRSV) || SvTRUE(ERRSV)) {
        mv_callback_error = newSVsv(ERRSV);
        sv_setsv(ERRSV,&PL_sv_undef);
    } else if (SvROK(result) || !SvOK(result) || !looks_like_number(result) ||
               !isfinite(value = SvNV(result))) {
        mv_callback_error = mv_exception("InvalidArgument","User normal callback must return a finite numeric scalar");
    }
    PUTBACK; FREETMPS; LEAVE;
    return mv_callback_error ? 0.0 : value;
}
#include "rng-kernels.h"
#undef long
#undef error
#undef I1
#undef I2
#undef I3
#undef m1
#undef m2
#undef a12
#undef a13n
#undef a21
#undef a23n
#undef normc
#undef N
#undef M

/* C translation of base/R/TAOCP.R, preserving its 1-based indexing. */
static void RNG_Init_R_KT(Int32 seed) {
    Int32 x[200] = {0};
    Int32 ss = seed % 1073741821, s = ss - ss % 2 + 2;
    for (int j = 1; j <= 100; j++) {
        x[j] = s; s += s; if (s >= 1073741824) s = s - 1073741824 + 2;
    }
    x[2]++;
    for (int t = 69; t > 0;) {
        for (int j = 100; j >= 2; j--) x[2*j-1] = x[j];
        for (int j = 199; j >= 64; j -= 2) x[201-j] = x[j] - x[j] % 2;
        for (int j = 199; j >= 101; j--) if (x[j] % 2) {
            x[j-63] = (x[j-63] - x[j]) & 1073741823;
            x[j-100] = (x[j-100] - x[j]) & 1073741823;
        }
        if (ss % 2) {
            for (int j = 100; j >= 1; j--) x[j+1] = x[j];
            x[1] = x[101];
            if (x[101] % 2) x[38] = (x[38] - x[101]) & 1073741823;
        }
        if (ss) ss /= 2; else t--;
    }
    for (int j = 0; j < 63; j++) dummy[j] = x[j+38];
    for (int j = 0; j < 37; j++) dummy[j+63] = x[j+1];
    KT_pos = 100;
}
#include "jump-matrices.h"

static int mv_rng_free(pTHX_ SV *sv, MAGIC *mg) {
    PERL_UNUSED_ARG(sv);
    MVRng *r = (MVRng *)mg->mg_ptr;
    if (r) {
        SvREFCNT_dec(r->uniform); SvREFCNT_dec(r->init); SvREFCNT_dec(r->normal);
        Safefree(r); mg->mg_ptr = NULL;
    }
    return 0;
}
static MGVTBL mv_rng_vtable = { .svt_free = mv_rng_free };
static MVRng *mv_rng_get(SV *obj) {
    MAGIC *m = SvROK(obj) ? mg_findext(SvRV(obj), PERL_MAGIC_ext, &mv_rng_vtable) : NULL;
    MV_REQUIRE(m && m->mg_ptr, "Expected a live Math::Rmath::RNG");
    return (MVRng *)m->mg_ptr;
}
static SV *mv_rng_new(int kind, SV *uniform, SV *init) {
    MV_REQUIRE(kind >= 0 && kind <= 7, "Unknown RNG kind");
    MVRng *r;
    Newxz(r, 1, MVRng);
    r->kind = kind;
    r->normal_kind = INVERSION;
    r->uniform = SvOK(uniform) ? SvREFCNT_inc(uniform) : NULL;
    r->init = SvOK(init) ? SvREFCNT_inc(init) : NULL;
    SV *sv = newSV(0);
    MAGIC *mg = sv_magicext(sv, NULL, PERL_MAGIC_ext, &mv_rng_vtable, NULL, 0);
    mg->mg_ptr = (char *)r;
    SV *obj = sv_bless(newRV_noinc(sv), gv_stashpv("Math::Rmath::RNG", GV_ADD));
    SvREADONLY_on(sv);
    return obj;
}
static void mv_math_leave(pTHX_ void *unused) {
    PERL_UNUSED_ARG(unused);
    if (mv_active_rng) {
        Copy(dummy, mv_active_rng->state, mv_seed_lengths[mv_active_rng->kind], Int32);
        mv_active_rng->normal_cache = BM_norm_keep;
        mv_active_rng = NULL;
    }
    mv_inside_math = 0;
    SvREFCNT_dec(mv_callback_error);
    mv_callback_error = NULL;
    atomic_flag_clear_explicit(&mv_math_lock, memory_order_release);
}
/* Caller establishes an ENTER/LEAVE scope. SAVEDESTRUCTOR handles callback
 * exceptions too, so a failed user generator cannot strand the native lock. */
static void mv_math_enter(MVRng *r) {
    MV_REQUIRE(!mv_inside_math, "Reentrant Rmath calls inside RNG callbacks are unsupported");
    while (atomic_flag_test_and_set_explicit(&mv_math_lock, memory_order_acquire)) { }
    mv_inside_math = 1;
    SAVEDESTRUCTOR_X(mv_math_leave, NULL);
    mv_active_rng = r;
    if (r) {
        RNG_kind = (RNGtype)r->kind;
        mv_normal_kind = (N01type)r->normal_kind;
        BM_norm_keep = r->normal_cache;
        Copy(r->state, dummy, mv_seed_lengths[r->kind], Int32);
    }
}
static void mv_rng_seed(MVRng *r, Int32 seed) {
    MV_REQUIRE(!mv_inside_math, "Cannot reseed an RNG inside an RNG callback");
    if (r->kind == USER_UNIF) {
        if (r->init) {
            dSP;
            ENTER; SAVETMPS; PUSHMARK(SP);
            XPUSHs(sv_2mortal(newSViv((IV)(int32_t)seed))); PUTBACK;
            call_sv(r->init, G_DISCARD);
            FREETMPS; LEAVE;
        }
        r->normal_cache = 0.0;
        return;
    }
    ENTER;
    mv_math_enter(r);
    BM_norm_keep = 0.0;
    RNG_Init((RNGtype)r->kind, seed);
    LEAVE;
}
static void mv_rng_validate(MVRng *r) {
    if (r->kind == 3) {
        MV_REQUIRE(r->state[0] <= 624, "Mersenne-Twister position must be between 0 and 624");
        Int32 nonzero = 0;
        for (int j = 1; j <= 624; j++) nonzero |= r->state[j];
        MV_REQUIRE(nonzero, "Mersenne-Twister state must not be all zero");
    } else if (r->kind == 7) {
        Int32 nz1 = 0, nz2 = 0;
        for (int j = 0; j < 3; j++) {
            MV_REQUIRE(r->state[j] < 4294967087u, "CMRG first component out of range");
            MV_REQUIRE(r->state[j+3] < 4294944443u, "CMRG second component out of range");
            nz1 |= r->state[j]; nz2 |= r->state[j+3];
        }
        MV_REQUIRE(nz1 && nz2, "CMRG components must not be all zero");
    } else if (r->kind == 4 || r->kind == 6) {
        MV_REQUIRE(r->state[100] <= 100, "Knuth state position out of range");
        Int32 nz = 0;
        for (int j = 0; j < 100; j++) {
            MV_REQUIRE(r->state[j] < 1073741824, "Knuth state value out of range");
            nz |= r->state[j];
        }
        MV_REQUIRE(nz, "Knuth state must not be all zero");
    } else if (r->kind == 0) {
        MV_REQUIRE(r->state[0] > 0 && r->state[0] < 30269 &&
                   r->state[1] > 0 && r->state[1] < 30307 &&
                   r->state[2] > 0 && r->state[2] < 30323, "Wichmann-Hill state out of range");
    } else if (r->kind == 1 || r->kind == 2) {
        MV_REQUIRE(r->state[0] && r->state[1], "RNG state must be nonzero");
        if (r->kind == 2) MV_REQUIRE(r->state[1] & 1, "Super-Duper second state must be odd");
    }
}
static void mv_rng_jump(MVRng *r, int substream) {
    if (r->kind != LECUYER_CMRG)
        mv_fail("Unsupported", "This RNG does not support streams; use L'Ecuyer-CMRG");
    Uint64 (*a)[3] = substream ? A1p76 : A1p127;
    Uint64 (*b)[3] = substream ? A2p76 : A2p127;
    Int32 next[6];
    for (int i = 0; i < 3; i++) {
        Uint64 x = 0, y = 0;
        for (int j = 0; j < 3; j++) {
            x = (x + a[i][j] * r->state[j]) % 4294967087u;
            y = (y + b[i][j] * r->state[j+3]) % 4294944443u;
        }
        next[i] = (Int32)x; next[i+3] = (Int32)y;
    }
    Copy(next, r->state, 6, Int32);
    r->normal_cache = 0.0;
}
#endif
