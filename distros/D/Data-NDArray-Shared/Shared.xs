#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "ndarray.h"

#ifdef HAVE_PDL
#include <pdlcore.h>
static Core *PDL;

/* Keep the mapping alive until PDL releases the external data. */
static void nda_pdl_nofree(pdl *p, Size_t param) {
    dTHX;
    p->data = 0;
    SvREFCNT_dec(INT2PTR(SV *, param));
}

static Core *nda_boot_pdl(pTHX) {
    perl_require_pv("PDL/Core.pm");
    if (SvTRUE(ERRSV)) croak("%s", SvPV_nolen(ERRSV));
    Core *core = __atomic_load_n(&PDL, __ATOMIC_ACQUIRE);
    if (core) return core;
    SV *coresv = get_sv("PDL::SHARE", 0);
    if (!coresv) croak("Data::NDArray::Shared: PDL::Core not loadable (needed for as_pdl_alias)");
    core = INT2PTR(Core *, SvIV(coresv));
    if (!core) croak("Data::NDArray::Shared: got a NULL PDL Core pointer");
    if (core->Version != PDL_CORE_VERSION)
        croak("Data::NDArray::Shared: please rebuild against the installed PDL (Core version mismatch)");
    __atomic_store_n(&PDL, core, __ATOMIC_RELEASE);
    return core;
}
#endif

#define EXTRACT(sv) \
    if (!sv_isobject(sv) || !sv_derived_from(sv, "Data::NDArray::Shared")) \
        croak("Expected a Data::NDArray::Shared object"); \
    NdaHandle *h = INT2PTR(NdaHandle*, SvIV(SvRV(sv))); \
    if (!h) croak("Attempted to use a destroyed Data::NDArray::Shared object"); \
    NdaHandle *h0 = h; PERL_UNUSED_VAR(h0); \
    sv_2mortal(SvREFCNT_inc(SvRV(sv)))

/* Re-read the handle after a call that can run Perl code (tied/overloaded
 * argument magic, tied-array fetches).  That code may call $obj->DESTROY
 * explicitly, which frees the handle and zeroes the IV; EXTRACT's mortal
 * pins the referent only against refcount-driven destruction, not an
 * explicit DESTROY, so the local `h` would dangle.  Used only where magic
 * can actually intervene between EXTRACT and the first use of h.
 * The same Perl can also REPLACE the invocant ($obj = 42 mutates ST(0),
 * because Perl passes aliases), hence the SvROK re-check before SvRV. */
#define REEXTRACT(sv) \
    if (!SvROK(sv)) \
        croak("Data::NDArray::Shared object was replaced during the call"); \
    h = INT2PTR(NdaHandle*, SvIV(SvRV(sv))); \
    if (h != h0) croak("Data::NDArray::Shared object replaced or destroyed during the call")

#define MAKE_OBJ(class, handle) \
    SV *obj = newSViv(PTR2IV(handle)); \
    SV *ref = newRV_noinc(obj); \
    sv_bless(ref, gv_stashpv(class, GV_ADD)); \
    RETVAL = ref

static int nda_timespec_before(const struct timespec *a, const struct timespec *b) {
    return a->tv_sec < b->tv_sec || (a->tv_sec == b->tv_sec && a->tv_nsec < b->tv_nsec);
}

/* ----------------------------------------------------------------
 * Typed element get: read element e of dtype dt, return the dtype-correct SV
 * (float -> newSVnv, signed -> newSViv, unsigned -> newSVuv).
 * ---------------------------------------------------------------- */
static uint32_t nda_dtype_bytes(int dt) {
    switch (dt) {
        case NDA_F64: case NDA_I64: case NDA_U64: return 8;
        case NDA_F32: case NDA_I32: case NDA_U32: return 4;
        case NDA_I16: case NDA_U16:               return 2;
        default:                                  return 1;   /* I8 / U8 */
    }
}

/* Copy element e's raw bytes into buf (caller holds a lock).  Building the SV is
   deferred to nda_sv_from_raw so a croak-capable alloc never runs under the lock
   (an OOM longjmp there would strand this process's read lock -> writers hang). */
static void nda_read_raw(NdaHandle *h, uint64_t e, char buf[8]) {
    uint32_t nb = nda_dtype_bytes(h->dtype);   /* cached: peer hdr->dtype must not resize the element */
    memcpy(buf, nda_data(h) + e * nb, nb);
}

/* Build an SV from raw element bytes (NO lock needed). */
static SV *nda_sv_from_raw(pTHX_ int dtype, const char *buf) {
    switch (dtype) {
        case NDA_F64: { double   v; memcpy(&v, buf, 8); return newSVnv(v); }
        case NDA_F32: { float    v; memcpy(&v, buf, 4); return newSVnv((double)v); }
        case NDA_I64: { int64_t  v; memcpy(&v, buf, 8); return newSViv((IV)v); }
        case NDA_I32: { int32_t  v; memcpy(&v, buf, 4); return newSViv((IV)v); }
        case NDA_I16: { int16_t  v; memcpy(&v, buf, 2); return newSViv((IV)v); }
        case NDA_I8:  { int8_t   v = (int8_t)buf[0];    return newSViv((IV)v); }
        case NDA_U64: { uint64_t v; memcpy(&v, buf, 8); return newSVuv((UV)v); }
        case NDA_U32: { uint32_t v; memcpy(&v, buf, 4); return newSVuv((UV)v); }
        case NDA_U16: { uint16_t v; memcpy(&v, buf, 2); return newSVuv((UV)v); }
        case NDA_U8:  { uint8_t  v = (uint8_t)buf[0];   return newSVuv((UV)v); }
    }
    return newSViv(0);
}

/* Read + build in one step (only for callers that already build after unlock). */
static SV *nda_get_sv(pTHX_ NdaHandle *h, uint64_t e) {
    char buf[8]; nda_read_raw(h, e, buf); return nda_sv_from_raw(aTHX_ h->dtype, buf);
}

/* ----------------------------------------------------------------
 * Typed element set: write element e from an SV, casting/truncating to the
 * element width (float -> SvNV, signed -> (intN)SvIV, unsigned -> (uintN)SvUV).
 * Out-of-range integer values wrap to the element width per C cast rules.
 * ---------------------------------------------------------------- */
/* Encode val to its dtype's raw bytes BEFORE locking: SvNV/SvIV/SvUV can croak
 * (overload/FATAL-numeric/tied FETCH), which under the wrlock would leak it. */
static uint32_t nda_encode(pTHX_ uint8_t dtype, SV *val, char *out) {
    switch (dtype) {
        case NDA_F64: { double   v = (double)SvNV(val);   memcpy(out, &v, 8); return 8; }
        case NDA_F32: { float    v = (float)SvNV(val);    memcpy(out, &v, 4); return 4; }
        case NDA_I64: { int64_t  v = (int64_t)SvIV(val);  memcpy(out, &v, 8); return 8; }
        case NDA_I32: { int32_t  v = (int32_t)SvIV(val);  memcpy(out, &v, 4); return 4; }
        case NDA_I16: { int16_t  v = (int16_t)SvIV(val);  memcpy(out, &v, 2); return 2; }
        case NDA_I8:  { int8_t   v = (int8_t)SvIV(val);   out[0] = (char)v;   return 1; }
        case NDA_U64: { uint64_t v = (uint64_t)SvUV(val); memcpy(out, &v, 8); return 8; }
        case NDA_U32: { uint32_t v = (uint32_t)SvUV(val); memcpy(out, &v, 4); return 4; }
        case NDA_U16: { uint16_t v = (uint16_t)SvUV(val); memcpy(out, &v, 2); return 2; }
        case NDA_U8:  { uint8_t  v = (uint8_t)SvUV(val);  out[0] = (char)v;   return 1; }
    }
    return 0;
}
/* Store pre-encoded bytes at element e (call under the write lock). */
static void nda_store_bytes(NdaHandle *h, uint64_t e, const char *enc, uint32_t nb) {
    memcpy(nda_data(h) + e * nb, enc, nb);
}

/* ----------------------------------------------------------------
 * Fill every element with the typed value of val.
 * ---------------------------------------------------------------- */
/* Splat pre-encoded bytes across every element (call under the write lock).
 * The croak-prone numeric conversion is done by nda_encode BEFORE locking. */
static void nda_fill_bytes(NdaHandle *h, const char *enc, uint32_t nb) {
    uint64_t size = h->size, e;   /* cached immutable count, not peer hdr->size */
    char *base = nda_data(h);
    if (nb == 1) { memset(base, (unsigned char)enc[0], (size_t)size); return; }
#define NDA_FILL_WIDTH(CT) do { \
    CT v; memcpy(&v, enc, sizeof v); \
    for (e = 0; e < size; e++) memcpy(base + e * sizeof v, &v, sizeof v); \
} while (0)
    switch (nb) {
        case 2: NDA_FILL_WIDTH(uint16_t); break;
        case 4: NDA_FILL_WIDTH(uint32_t); break;
        case 8: NDA_FILL_WIDTH(uint64_t); break;
    }
#undef NDA_FILL_WIDTH
}

/* ----------------------------------------------------------------
 * In-place scalar op over every element: e = e OP s, in the dtype's arithmetic
 * (float dtypes use double; int dtypes use integer arithmetic in the element
 * width, wrapping per C rules).  `op` is '+' or '*'.
 * ---------------------------------------------------------------- */
/* Integer arithmetic is done in UT -- an unsigned type of at least `unsigned int`
 * rank -- so overflow is a defined wrap (no signed-overflow UB, and no u16/u8
 * promotion to signed int) and the narrowing cast back to CT gives the documented
 * two's-complement wrap.  UT must be uint32_t for the <=32-bit dtypes, uint64_t
 * for the 64-bit ones. */
#define NDA_SCALAR_INT(CT, UT) do { \
    CT *p = (CT *)base; \
    if (op == '+') { CT s = (CT)siv; for (e=0;e<size;e++) p[e] = (CT)((UT)p[e] + (UT)s); } \
    else           { CT s = (CT)siv; for (e=0;e<size;e++) p[e] = (CT)((UT)p[e] * (UT)s); } \
} while (0)
#define NDA_SCALAR_UINT(CT, UT) do { \
    CT *p = (CT *)base; \
    if (op == '+') { CT s = (CT)suv; for (e=0;e<size;e++) p[e] = (CT)((UT)p[e] + (UT)s); } \
    else           { CT s = (CT)suv; for (e=0;e<size;e++) p[e] = (CT)((UT)p[e] * (UT)s); } \
} while (0)

/* Read the scalar into its dtype form BEFORE the wrlock: SvNV/SvIV/SvUV can
 * croak (overload / FATAL-numeric / tied FETCH), which under the lock leaks it. */
static void nda_read_scalar(pTHX_ uint8_t dt, SV *sv, double *s, int64_t *siv, uint64_t *suv) {
    SvGETMAGIC(sv);
    if (nda_is_float(dt)) *s = SvNV_nomg(sv);
    else if (nda_is_signed(dt)) *siv = SvIV_nomg(sv);
    else *suv = SvUV_nomg(sv);
}
static void nda_scalar_op_locked(NdaHandle *h, double s, int64_t siv, uint64_t suv, int op) {
    uint64_t size = h->size, e;   /* cached immutable count, not peer hdr->size */
    char *base = nda_data(h);
    uint32_t dt = h->dtype;   /* cached: peer hdr->dtype must not resize the element */
    if (nda_is_float(dt)) {
        if (dt == NDA_F64) {
            double *p = (double *)base;
            if (op == '+') for (e=0;e<size;e++) p[e] += s; else for (e=0;e<size;e++) p[e] *= s;
        } else { /* F32 */
            float *p = (float *)base; float fs = (float)s;
            if (op == '+') for (e=0;e<size;e++) p[e] += fs; else for (e=0;e<size;e++) p[e] *= fs;
        }
    } else if (nda_is_signed(dt)) {
        switch (dt) {
            case NDA_I64: NDA_SCALAR_INT(int64_t, uint64_t); break;
            case NDA_I32: NDA_SCALAR_INT(int32_t, uint32_t); break;
            case NDA_I16: NDA_SCALAR_INT(int16_t, uint32_t); break;
            case NDA_I8:  NDA_SCALAR_INT(int8_t,  uint32_t); break;
        }
    } else {
        switch (dt) {
            case NDA_U64: NDA_SCALAR_UINT(uint64_t, uint64_t); break;
            case NDA_U32: NDA_SCALAR_UINT(uint32_t, uint32_t); break;
            case NDA_U16: NDA_SCALAR_UINT(uint16_t, uint32_t); break;
            case NDA_U8:  NDA_SCALAR_UINT(uint8_t,  uint32_t); break;
        }
    }
}

/* ----------------------------------------------------------------
 * In-place element-wise array op: a[i] = a[i] OP b[i] (same dtype + size).
 * `op` is '+', '-' or '*'.  Both buffers are interpreted in the shared dtype.
 * ---------------------------------------------------------------- */
/* float dtypes: native arithmetic (overflow -> +-inf, well-defined) */
#define NDA_EW_FLT(CT) do { \
    CT *pa = (CT *)da; const CT *pb = (const CT *)db; \
    if      (op == '+') for (e=0;e<size;e++) pa[e] = (CT)(pa[e] + pb[e]); \
    else if (op == '-') for (e=0;e<size;e++) pa[e] = (CT)(pa[e] - pb[e]); \
    else                for (e=0;e<size;e++) pa[e] = (CT)(pa[e] * pb[e]); \
} while (0)
/* integer dtypes: compute in UT (unsigned, >= int rank) for defined wrap -- see
 * the NDA_SCALAR_INT note above. */
#define NDA_EW_INT(CT, UT) do { \
    CT *pa = (CT *)da; const CT *pb = (const CT *)db; \
    if      (op == '+') for (e=0;e<size;e++) pa[e] = (CT)((UT)pa[e] + (UT)pb[e]); \
    else if (op == '-') for (e=0;e<size;e++) pa[e] = (CT)((UT)pa[e] - (UT)pb[e]); \
    else                for (e=0;e<size;e++) pa[e] = (CT)((UT)pa[e] * (UT)pb[e]); \
} while (0)

static void nda_elementwise_op_locked(NdaHandle *a, NdaHandle *b, int op) {
    uint64_t size = a->size, e;   /* cached immutable count (== b->size, checked), not peer hdr->size */
    char *da = nda_data(a);
    const char *db = nda_data(b);
    switch (a->dtype) {   /* cached: peer hdr->dtype must not resize the element */
        case NDA_F64: NDA_EW_FLT(double);   break;
        case NDA_F32: NDA_EW_FLT(float);    break;
        case NDA_I64: NDA_EW_INT(int64_t,  uint64_t); break;
        case NDA_I32: NDA_EW_INT(int32_t,  uint32_t); break;
        case NDA_I16: NDA_EW_INT(int16_t,  uint32_t); break;
        case NDA_I8:  NDA_EW_INT(int8_t,   uint32_t); break;
        case NDA_U64: NDA_EW_INT(uint64_t, uint64_t); break;
        case NDA_U32: NDA_EW_INT(uint32_t, uint32_t); break;
        case NDA_U16: NDA_EW_INT(uint16_t, uint32_t); break;
        case NDA_U8:  NDA_EW_INT(uint8_t,  uint32_t); break;
    }
}

/* Acquire receiver `a`'s WRITE lock and other `b`'s READ lock in a
 * globally-consistent order keyed on each array's shared identity (array_id),
 * NOT the process-local handle pointer, so two unrelated processes mapping the
 * same pair agree on order and cannot deadlock.  a and b must be DISTINCT
 * underlying arrays (the caller has already handled the same-array case).
 *
 * `b` may be a frozen/readonly (PROT_READ) handle: its reader-slot/wlock
 * bookkeeping lives in the header region, which such a handle cannot WRITE to,
 * so rdlock/rdunlock on it would SIGSEGV.  Once sealed, b's data can never
 * change (every mutator on it is refused), so skipping its lock entirely is
 * safe -- only `a` (never readonly; the caller already refused that) takes a
 * lock.  `a` is always the caller's own (mutable) handle, so array_id ordering
 * is only needed -- and only meaningful -- when both sides actually lock. */
static int nda_array_before(const NdaHandle *a, const NdaHandle *b) {
    if (a->hdr->array_id != b->hdr->array_id)
        return a->hdr->array_id < b->hdr->array_id;
    if (a->device != b->device) return a->device < b->device;
    return a->inode < b->inode;   /* copied files retain array_id */
}

static void nda_lock_pair(NdaHandle *a, NdaHandle *b) {
    if (b->readonly) {
        nda_rwlock_wrlock(a);
        return;
    }
    if (nda_array_before(a, b)) {
        nda_rwlock_wrlock(a);
        nda_rwlock_rdlock(b);
    } else {
        nda_rwlock_rdlock(b);
        nda_rwlock_wrlock(a);
    }
}
static void nda_unlock_pair(NdaHandle *a, NdaHandle *b, int changed) {
    int reader_first = !b->readonly && nda_array_before(a, b);
    if (reader_first) nda_rwlock_rdunlock(b);
    if (changed) nda_rwlock_wrcommit(a);
    else nda_rwlock_wrunlock(a);
    if (!b->readonly && !reader_first) nda_rwlock_rdunlock(b);
}

static int nda_same_array(pTHX_ NdaHandle *a, NdaHandle *b) {
    if (a->hdr->array_id != b->hdr->array_id) return 0;
    NdaHandle *pair[2] = { a, b };
    for (int i = 0; i < 2; i++) {
        NdaHandle *h = pair[i];
        if (!h->inode && h->backing_fd >= 0) {
            struct stat st;
            if (fstat(h->backing_fd, &st) < 0) croak("Data::NDArray::Shared: fstat: %s", strerror(errno));
            h->device = st.st_dev;
            h->inode = st.st_ino;
        }
    }
    return a->inode && a->inode == b->inode && a->device == b->device;
}

/* Shared body of add/subtract/multiply: validate `other`, take the locks in a
 * deadlock-free id order (or a single wrlock for the same mapping), apply the
 * element-wise op, bump stat_ops, and unlock.  `op` is '+', '-' or '*'; `who`
 * is the fully-qualified method name used in croak messages. */
static void nda_do_elementwise(pTHX_ SV *self_sv, NdaHandle *h, SV *other, int op, const char *who) {
    NdaHandle *h0 = h; PERL_UNUSED_VAR(h0);   /* identity anchor for the REEXTRACT below */
    if (h->readonly) croak("%s: array is frozen (read-only)", who);
    if (!sv_isobject(other) || !sv_derived_from(other, "Data::NDArray::Shared"))
        croak("%s: expected a Data::NDArray::Shared object", who);
    NdaHandle *o = INT2PTR(NdaHandle*, SvIV(SvRV(other)));
    if (!o) croak("Attempted to use a destroyed Data::NDArray::Shared object");
    /* sv_isobject/sv_derived_from above begin with SvGETMAGIC(other), so a tied
     * `other` can have run Perl that destroyed self before h is used below.
     * `h` is this function's own parameter, so re-reading it here is enough;
     * `o` was read after the magic and needs no re-read. */
    REEXTRACT(self_sv);
    if (o->dtype != h->dtype)   /* cached: the kernel interprets both in the cached dtype */
        croak("%s: dtype mismatch", who);
    if (o->size != h->size)   /* cached immutable counts, not peer hdr->size */
        croak("%s: size mismatch (%" UVuf " vs %" UVuf ")",
              who, (UV)h->size, (UV)o->size);
    if (o == h || nda_same_array(aTHX_ h, o)) {
        nda_rwlock_wrlock(h);
        if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h); croak("%s: array is frozen (read-only)", who); }
        nda_elementwise_op_locked(h, h, op);   /* self: +=->double, -=->zero, *=->square */
        __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
        nda_rwlock_wrcommit(h);
    } else {
        /* o may be a frozen/readonly (PROT_READ) other -- nda_lock_pair/
         * nda_unlock_pair skip its lock in that case (see their comment);
         * its data is immutable so reading it lock-free is safe. */
        nda_lock_pair(h, o);
        if (nda_sealed(h->hdr)) { nda_unlock_pair(h, o, 0); croak("%s: array is frozen (read-only)", who); }
        nda_elementwise_op_locked(h, o, op);
        __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
        nda_unlock_pair(h, o, 1);
    }
}

/* Resolve the uniform (path, dtype, @shape) argument convention shared by new
 * and new_memfd, matching the rest of the Data::*::Shared family:
 *   ($path_or_undef, $dtype, @shape)
 * ST(1) is ALWAYS the path/memfd label (an SV that may carry undef for an
 * anonymous mapping), ST(2) is ALWAYS the dtype name string, and ST(3).. are
 * the dimensions.  Sets *out_label, *out_dt, fills dims[] and returns ndim.
 * Croaks (no resource held) on a missing/unknown dtype or bad dims. */
static uint32_t nda_resolve_ctor_args(pTHX_ I32 ax, I32 items, const char *who,
                                      SV **out_label, int *out_dt,
                                      uint64_t dims[NDA_MAX_DIMS]) {
    SV **sp_mark = PL_stack_base + ax;   /* ST(0) == class */
    if (items < 3) croak("%s: dtype required", who);
    SV *label = sp_mark[1];              /* path/name SV (may be undef) */
    SV *dsv   = sp_mark[2];              /* dtype name */
    STRLEN dlen; const char *dname = SvPVbyte(dsv, dlen);
    int dt = nda_dtype_from_name(dname, dlen);
    if (dt < 0) croak("%s: unknown dtype", who);
    /* parse @shape from ST(3).. */
    I32 nd = items - 3;
    if (nd < 1) croak("%s: at least one dimension required", who);
    if (nd > NDA_MAX_DIMS) croak("%s: too many dimensions (max %d)", who, NDA_MAX_DIMS);
    for (I32 i = 0; i < nd; i++) {
        IV iv = SvIV(sp_mark[3 + i]);
        if (iv < 1) croak("%s: dimension %d must be >= 1", who, (int)i);
        dims[i] = (uint64_t)iv;
    }
    *out_label = label;
    *out_dt = dt;
    return (uint32_t)nd;
}

MODULE = Data::NDArray::Shared  PACKAGE = Data::NDArray::Shared

PROTOTYPES: DISABLE

SV *
new(class, ...)
    const char *class
  PREINIT:
    char errbuf[NDA_ERR_BUFLEN];
    uint64_t dims[NDA_MAX_DIMS];
  CODE:
    {
        SV *label; int dt;
        /* Opt-in cross-user sharing: an optional trailing \%opts (e.g.
           { mode => 0660 }) sets the backing-file mode; default 0600.  @shape
           is greedy, so mode cannot be a bare trailing positional (0600 is a
           valid u8 dimension) -- it rides in a hashref, unambiguous and inert
           for every existing ($path,$dtype,@shape) call. */
        mode_t mode = 0600;
        I32 eff_items = items;
        if (items > 3) SvGETMAGIC(ST(items - 1));   /* a tied/overloaded scalar may FETCH to the opts hashref */
        if (items > 3 && SvROK(ST(items - 1))
                      && SvTYPE(SvRV(ST(items - 1))) == SVt_PVHV) {
            HV *opts = (HV *)SvRV(ST(items - 1));
            SV **msv = hv_fetchs(opts, "mode", 0);
            if (msv && (SvGETMAGIC(*msv), SvOK(*msv))) mode = (mode_t)SvUV(*msv);
            eff_items = items - 1;
        }
        uint32_t ndim = nda_resolve_ctor_args(aTHX_ ax, eff_items,
            "Data::NDArray::Shared->new", &label, &dt, dims);   /* croaks before any alloc */
        const char *p = (SvGETMAGIC(label), SvOK(label)) ? SvPV_nolen(label) : NULL;
        NdaHandle *h = nda_create(p, dt, dims, ndim, mode, errbuf);
        if (!h) croak("Data::NDArray::Shared->new: %s", errbuf[0] ? errbuf : "out of memory");
        MAKE_OBJ(class, h);
    }
  OUTPUT:
    RETVAL

SV *
new_memfd(class, ...)
    const char *class
  PREINIT:
    char errbuf[NDA_ERR_BUFLEN];
    uint64_t dims[NDA_MAX_DIMS];
  CODE:
    {
        SV *label; int dt;
        uint32_t ndim = nda_resolve_ctor_args(aTHX_ ax, items,
            "Data::NDArray::Shared->new_memfd", &label, &dt, dims);
        const char *nm = (SvGETMAGIC(label), SvOK(label)) ? SvPV_nolen(label) : NULL;
        NdaHandle *h = nda_create_memfd(nm, dt, dims, ndim, errbuf);
        if (!h) croak("Data::NDArray::Shared->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
        MAKE_OBJ(class, h);
    }
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[NDA_ERR_BUFLEN];
  CODE:
    NdaHandle *h = nda_open_fd(fd, errbuf);
    if (!h) croak("Data::NDArray::Shared->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_readonly(class, path)
    const char *class
    SV *path
  PREINIT:
    char errbuf[NDA_ERR_BUFLEN];
  CODE:
    /* Open a FROZEN (sealed) file read-only: O_RDONLY + PROT_READ, no lock
       ever.  A sealed file is immutable and no read path writes the mapping,
       so queries take no reader-slot / rwlock traffic and any number of
       processes can share one PROT_READ mapping (same architecture; the
       magic rejects a wrong-endian file). */
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nolen(path) : NULL;
    if (!p) croak("Data::NDArray::Shared->new_readonly: path is required");
    NdaHandle *h = nda_open_readonly(p, errbuf);
    if (!h) croak("Data::NDArray::Shared->new_readonly: %s", errbuf);
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::NDArray::Shared")) {
        NdaHandle *h = INT2PTR(NdaHandle*, SvIV(SvRV(self)));
        if (h) { sv_setiv(SvRV(self), 0); nda_destroy(h); }   /* null first: activates EXTRACT's use-after-destroy croak + makes a double DESTROY a no-op */
    }

SV *
get(self, ...)
    SV *self
  ALIAS:
    ptr_at = 1
  PREINIT:
    EXTRACT(self);
    uint64_t idx[NDA_MAX_DIMS];
  CODE:
    {
        const char *who = ix ? "ptr_at" : "get";
        uint32_t nix = (uint32_t)(items - 1);
        if (nix > NDA_MAX_DIMS)
            croak("Data::NDArray::Shared->%s: too many indices (%u)", who, nix);
        for (uint32_t d = 0; d < nix; d++)
            idx[d] = (uint64_t)SvUV(ST(1 + d));
        REEXTRACT(self);
        if (!h->readonly) nda_rwlock_rdlock(h);
        uint32_t ndim = h->hdr->ndim;
        if (!nix || nix != ndim) {
            if (!h->readonly) nda_rwlock_rdunlock(h);
            croak("Data::NDArray::Shared->%s: expected %u indices, got %u", who, ndim, nix);
        }
        for (uint32_t d = 0; d < nix; d++) {
            uint64_t sz = h->hdr->shape[d];
            if (sz > h->size) sz = h->size;
            if (idx[d] >= sz) {
                if (!h->readonly) nda_rwlock_rdunlock(h);
                croak("Data::NDArray::Shared->%s: index %u = %" UVuf " out of range (dim size %" UVuf ")",
                      who, d, (UV)idx[d], (UV)sz);
            }
        }
        uint64_t off = nda_flat_offset(h, idx, nix);
        if (off >= h->size) {
            if (!h->readonly) nda_rwlock_rdunlock(h);
            croak("Data::NDArray::Shared->%s: computed offset out of range", who);
        }
        char raw[8];
        if (!ix) nda_read_raw(h, off, raw);
        if (!h->readonly) nda_rwlock_rdunlock(h);
        RETVAL = ix ? newSVuv(PTR2UV(nda_data(h) + off * h->itemsize))
                    : nda_sv_from_raw(aTHX_ h->dtype, raw);
    }
  OUTPUT:
    RETVAL

UV
ptr(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = PTR2UV(nda_data(h));
  OUTPUT:
    RETVAL

void
set(self, ...)
    SV *self
  PREINIT:
    EXTRACT(self);
    uint64_t idx[NDA_MAX_DIMS];
  CODE:
    {
        if (h->readonly) croak("Data::NDArray::Shared->set: array is frozen (read-only)");
        if (items < 2) croak("Data::NDArray::Shared->set: expected indices + value");
        uint32_t nix = (uint32_t)(items - 2);       /* self + ndim indices + value */
        if (nix > NDA_MAX_DIMS)
            croak("Data::NDArray::Shared->set: too many indices (%u)", nix);
        SV *val = ST(items - 1);
        for (uint32_t d = 0; d < nix; d++)          /* read the args before locking */
            idx[d] = (uint64_t)SvUV(ST(1 + d));
        REEXTRACT(self);
        char enc[8]; uint32_t nb = nda_encode(aTHX_ h->dtype, val, enc);  /* encode val lock-free */
        /* Validate + compute the offset UNDER the write lock (see get: serializes the
           shape read + offset against a concurrent reshape to prevent an OOB index). */
        REEXTRACT(self);
        nda_rwlock_wrlock(h);
        if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h);
            croak("Data::NDArray::Shared->set: array is frozen (read-only)"); }
        uint32_t ndim = h->hdr->ndim;
        if (nix != ndim) { nda_rwlock_wrunlock(h);
            croak("Data::NDArray::Shared->set: expected %u indices + value, got %u args", ndim, nix); }
        for (uint32_t d = 0; d < ndim; d++)
            if (idx[d] >= h->hdr->shape[d]) { uint64_t sz = h->hdr->shape[d]; nda_rwlock_wrunlock(h);
                croak("Data::NDArray::Shared->set: index %u = %" UVuf " out of range (dim size %" UVuf ")",
                      d, (UV)idx[d], (UV)sz); }
        uint64_t off = nda_flat_offset(h, idx, ndim);
        /* Layer B: bound the strides-derived flat offset against the element
           count before writing -- corrupted strides in the shared segment must
           not drive an OOB write (see get; never fires for canonical data). */
        if (off >= h->size) { nda_rwlock_wrunlock(h);   /* cached immutable count, not peer hdr->size */
            croak("Data::NDArray::Shared->set: computed offset out of range"); }
        nda_store_bytes(h, off, enc, nb);
        __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
        nda_rwlock_wrcommit(h);
    }

SV *
get_flat(self, e)
    SV *self
    UV e
  PREINIT:
    EXTRACT(self);
  CODE:
    if (e >= h->size)   /* cached immutable count, not peer hdr->size */
        croak("Data::NDArray::Shared->get_flat: index %" UVuf " out of range (size %" UVuf ")",
              e, (UV)h->size);
    {
        char _raw[8];
        if (h->readonly) {
            nda_read_raw(h, (uint64_t)e, _raw);
        } else {
            nda_rwlock_rdlock(h);
            nda_read_raw(h, (uint64_t)e, _raw);
            nda_rwlock_rdunlock(h);
        }
        RETVAL = nda_sv_from_raw(aTHX_ h->dtype, _raw);
    }
  OUTPUT:
    RETVAL

void
set_flat(self, e, val)
    SV *self
    UV e
    SV *val
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::NDArray::Shared->set_flat: array is frozen (read-only)");
    if (e >= h->size)   /* cached immutable count, not peer hdr->size */
        croak("Data::NDArray::Shared->set_flat: index %" UVuf " out of range (size %" UVuf ")",
              e, (UV)h->size);
    char enc[8]; uint32_t nb = nda_encode(aTHX_ h->dtype, val, enc);  /* encode before locking */
    REEXTRACT(self);
    nda_rwlock_wrlock(h);
    if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h);
        croak("Data::NDArray::Shared->set_flat: array is frozen (read-only)"); }
    nda_store_bytes(h, (uint64_t)e, enc, nb);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    nda_rwlock_wrcommit(h);

SV *
fill(self, val)
    SV *self
    SV *val
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::NDArray::Shared->fill: array is frozen (read-only)");
    char enc[8]; uint32_t nb = nda_encode(aTHX_ h->dtype, val, enc);  /* encode before locking */
    REEXTRACT(self);
    nda_rwlock_wrlock(h);
    if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h);
        croak("Data::NDArray::Shared->fill: array is frozen (read-only)"); }
    nda_fill_bytes(h, enc, nb);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    nda_rwlock_wrcommit(h);
    SvREFCNT_inc(self);
    RETVAL = self;
  OUTPUT:
    RETVAL

SV *
zero(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::NDArray::Shared->zero: array is frozen (read-only)");
    nda_rwlock_wrlock(h);
    if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h);
        croak("Data::NDArray::Shared->zero: array is frozen (read-only)"); }
    memset(nda_data(h), 0, (size_t)(h->size * h->itemsize));   /* cached immutable geometry, not peer hdr fields */
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    nda_rwlock_wrcommit(h);
    SvREFCNT_inc(self);
    RETVAL = self;
  OUTPUT:
    RETVAL

SV *
reshape(self, ...)
    SV *self
  PREINIT:
    EXTRACT(self);
    uint64_t dims[NDA_MAX_DIMS];
    uint64_t strides[NDA_MAX_DIMS];
  CODE:
    {
        if (h->readonly) croak("Data::NDArray::Shared->reshape: array is frozen (read-only)");
        I32 nd = items - 1;
        if (nd < 1) croak("Data::NDArray::Shared->reshape: at least one dimension required");
        if (nd > NDA_MAX_DIMS) croak("Data::NDArray::Shared->reshape: too many dimensions (max %d)", NDA_MAX_DIMS);
        uint64_t newsize = 1;
        for (I32 i = 0; i < nd; i++) {
            IV iv = SvIV(ST(1 + i));
            if (iv < 1) croak("Data::NDArray::Shared->reshape: dimension %d must be >= 1", (int)i);
            dims[i] = (uint64_t)iv;
            if (dims[i] > UINT64_MAX / newsize) croak("Data::NDArray::Shared->reshape: shape too large");
            newsize *= dims[i];
        }
        REEXTRACT(self);
        if (newsize != h->size)   /* cached immutable count: reshape must preserve element count */
            croak("Data::NDArray::Shared->reshape: total size %" UVuf " does not match current size %" UVuf,
                  (UV)newsize, (UV)h->size);
        /* row-major strides for the new shape */
        strides[nd - 1] = 1;
        for (int d = nd - 2; d >= 0; d--) strides[d] = strides[d + 1] * dims[d + 1];
        nda_rwlock_wrlock(h);
        if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h);
            croak("Data::NDArray::Shared->reshape: array is frozen (read-only)"); }
        h->hdr->ndim = (uint32_t)nd;
        for (I32 i = 0; i < nd; i++) { h->hdr->shape[i] = dims[i]; h->hdr->strides[i] = strides[i]; }
        __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
        nda_rwlock_wrcommit(h);
        SvREFCNT_inc(self);
        RETVAL = self;
    }
  OUTPUT:
    RETVAL

NV
sum(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) {
        RETVAL = nda_sum_locked(h);   /* frozen: immutable, no lock needed */
    } else {
        nda_rwlock_rdlock(h);
        RETVAL = nda_sum_locked(h);
        nda_rwlock_rdunlock(h);
    }
  OUTPUT:
    RETVAL

NV
mean(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        double acc;
        if (h->readonly) {
            acc = nda_sum_locked(h);   /* frozen: immutable, no lock needed */
        } else {
            nda_rwlock_rdlock(h);
            acc = nda_sum_locked(h);
            nda_rwlock_rdunlock(h);
        }
        RETVAL = acc / (double)h->size;   /* cached immutable count (>= 1); matches the summed span */
    }
  OUTPUT:
    RETVAL

SV *
min(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        uint64_t best; char _raw[8];
        if (h->readonly) {
            best = nda_argextreme_locked(h, 0);   /* frozen: immutable, no lock needed */
            nda_read_raw(h, best, _raw);
        } else {
            nda_rwlock_rdlock(h);
            best = nda_argextreme_locked(h, 0);   /* compare in native dtype */
            nda_read_raw(h, best, _raw);          /* copy the min element under the lock */
            nda_rwlock_rdunlock(h);
        }
        RETVAL = nda_sv_from_raw(aTHX_ h->dtype, _raw);   /* build SV after unlock */
    }
  OUTPUT:
    RETVAL

SV *
max(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        uint64_t best; char _raw[8];
        if (h->readonly) {
            best = nda_argextreme_locked(h, 1);   /* frozen: immutable, no lock needed */
            nda_read_raw(h, best, _raw);
        } else {
            nda_rwlock_rdlock(h);
            best = nda_argextreme_locked(h, 1);   /* compare in native dtype */
            nda_read_raw(h, best, _raw);          /* copy the max element under the lock */
            nda_rwlock_rdunlock(h);
        }
        RETVAL = nda_sv_from_raw(aTHX_ h->dtype, _raw);   /* build SV after unlock */
    }
  OUTPUT:
    RETVAL

SV *
add_scalar(self, s)
    SV *self
    SV *s
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::NDArray::Shared->add_scalar: array is frozen (read-only)");
    double sd=0; int64_t si=0; uint64_t su=0;
    nda_read_scalar(aTHX_ h->dtype, s, &sd, &si, &su);  /* pre-read lock-free */
    REEXTRACT(self);
    nda_rwlock_wrlock(h);
    if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h);
        croak("Data::NDArray::Shared->add_scalar: array is frozen (read-only)"); }
    nda_scalar_op_locked(h, sd, si, su, '+');
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    nda_rwlock_wrcommit(h);
    SvREFCNT_inc(self);
    RETVAL = self;
  OUTPUT:
    RETVAL

SV *
mul_scalar(self, s)
    SV *self
    SV *s
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::NDArray::Shared->mul_scalar: array is frozen (read-only)");
    double sd=0; int64_t si=0; uint64_t su=0;
    nda_read_scalar(aTHX_ h->dtype, s, &sd, &si, &su);  /* pre-read lock-free */
    REEXTRACT(self);
    nda_rwlock_wrlock(h);
    if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h);
        croak("Data::NDArray::Shared->mul_scalar: array is frozen (read-only)"); }
    nda_scalar_op_locked(h, sd, si, su, '*');
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    nda_rwlock_wrcommit(h);
    SvREFCNT_inc(self);
    RETVAL = self;
  OUTPUT:
    RETVAL

SV *
add(self, other)
    SV *self
    SV *other
  PREINIT:
    EXTRACT(self);
  CODE:
    nda_do_elementwise(aTHX_ self, h, other, '+', "Data::NDArray::Shared->add");
    SvREFCNT_inc(self);
    RETVAL = self;
  OUTPUT:
    RETVAL

SV *
subtract(self, other)
    SV *self
    SV *other
  PREINIT:
    EXTRACT(self);
  CODE:
    nda_do_elementwise(aTHX_ self, h, other, '-', "Data::NDArray::Shared->subtract");
    SvREFCNT_inc(self);
    RETVAL = self;
  OUTPUT:
    RETVAL

SV *
multiply(self, other)
    SV *self
    SV *other
  PREINIT:
    EXTRACT(self);
  CODE:
    nda_do_elementwise(aTHX_ self, h, other, '*', "Data::NDArray::Shared->multiply");
    SvREFCNT_inc(self);
    RETVAL = self;
  OUTPUT:
    RETVAL

SV *
to_list(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        uint64_t size = h->size, e;   /* cached immutable count, not peer hdr->size */
        int dt = h->dtype;
        uint32_t nb = nda_dtype_bytes(dt);
        char *snap = NULL;
        AV *av = newAV();
        if (size) {
            av_extend(av, (SSize_t)(size - 1));   /* pre-extend BEFORE the lock */
            Newx(snap, size * (STRLEN)nb, char);
            SAVEFREEPV(snap);                     /* freed on scope exit / croak */
        }
        if (h->readonly) {
            if (size) memcpy(snap, nda_data(h), (size_t)(size * nb));   /* frozen: immutable, no lock needed */
        } else {
            nda_rwlock_rdlock(h);
            if (size) memcpy(snap, nda_data(h), (size_t)(size * nb));   /* snapshot raw bytes under the lock */
            nda_rwlock_rdunlock(h);
        }
        for (e = 0; e < size; e++)                /* build the SVs AFTER unlocking */
            av_store(av, (SSize_t)e, nda_sv_from_raw(aTHX_ dt, snap + e * nb));
        RETVAL = newRV_noinc((SV *)av);
    }
  OUTPUT:
    RETVAL

void
shape(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    {
        uint64_t snap[NDA_MAX_DIMS]; uint32_t ndim, d;
        /* Snapshot ndim+shape under the read lock: reshape mutates them under
         * the write lock, so an unlocked read could tear (a new ndim with a
         * stale shape[]).  Copy out, unlock, then build the SVs.  Frozen: reshape
         * is refused, so ndim/shape can never change -- read lock-free (the
         * rwlock would WRITE into the PROT_READ header and SIGSEGV). */
        if (h->readonly) {
            ndim = h->hdr->ndim;
            if (ndim > NDA_MAX_DIMS) ndim = NDA_MAX_DIMS;   /* clamp a peer-corrupted ndim */
            for (d = 0; d < ndim; d++) snap[d] = (uint64_t)h->hdr->shape[d];
        } else {
            nda_rwlock_rdlock(h);
            ndim = h->hdr->ndim;
            if (ndim > NDA_MAX_DIMS) ndim = NDA_MAX_DIMS;   /* clamp a peer-corrupted ndim */
            for (d = 0; d < ndim; d++) snap[d] = (uint64_t)h->hdr->shape[d];
            nda_rwlock_rdunlock(h);
        }
        EXTEND(SP, (SSize_t)ndim);
        for (d = 0; d < ndim; d++)
            PUSHs(sv_2mortal(newSVuv((UV)snap[d])));
    }

void
strides(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    {
        uint64_t snap[NDA_MAX_DIMS]; uint32_t ndim, d;
        /* Snapshot ndim+strides under the read lock (see shape): reshape mutates
         * them under the write lock; an unlocked read could tear.  Frozen: lock-free
         * (see shape). */
        if (h->readonly) {
            ndim = h->hdr->ndim;
            if (ndim > NDA_MAX_DIMS) ndim = NDA_MAX_DIMS;   /* clamp a peer-corrupted ndim */
            for (d = 0; d < ndim; d++) snap[d] = (uint64_t)h->hdr->strides[d];
        } else {
            nda_rwlock_rdlock(h);
            ndim = h->hdr->ndim;
            if (ndim > NDA_MAX_DIMS) ndim = NDA_MAX_DIMS;   /* clamp a peer-corrupted ndim */
            for (d = 0; d < ndim; d++) snap[d] = (uint64_t)h->hdr->strides[d];
            nda_rwlock_rdunlock(h);
        }
        EXTEND(SP, (SSize_t)ndim);
        for (d = 0; d < ndim; d++)
            PUSHs(sv_2mortal(newSVuv((UV)snap[d])));
    }

UV
ndim(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)h->hdr->ndim;   /* current rank (1..8); reshape() can change it */
  OUTPUT:
    RETVAL

UV
size(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)h->hdr->size;   /* immutable after creation -- lock-free */
  OUTPUT:
    RETVAL

UV
itemsize(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)h->hdr->itemsize;   /* immutable after creation -- lock-free */
  OUTPUT:
    RETVAL

# Raw contiguous data region as a byte string (read-locked snapshot copy).  The
# bytes are row-major C-order; pair with shape()/dtype() to interpret them.
SV *
buffer(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        uint64_t bytes = h->size * h->itemsize;   /* cached immutable geometry, not peer hdr fields */
        char *base = nda_data(h);
        RETVAL = newSVpvn("", 0);
        (void)SvGROW(RETVAL, (STRLEN)(bytes + 1));   /* size the buffer BEFORE the lock */
        if (h->readonly) {
            Copy(base, SvPVX(RETVAL), bytes, char);   /* frozen: immutable, no lock needed */
        } else {
            nda_rwlock_rdlock(h);
            Copy(base, SvPVX(RETVAL), bytes, char);
            nda_rwlock_rdunlock(h);
        }
        SvCUR_set(RETVAL, (STRLEN)bytes);
        *SvEND(RETVAL) = '\0';
    }
  OUTPUT:
    RETVAL

# Overwrite the whole data region from a byte string of exactly size*itemsize
# bytes (write-locked).  Used by from_pdl/update_from_pdl.
void
update_from_bytes(self, src)
    SV *self
    SV *src
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        if (h->readonly) croak("Data::NDArray::Shared->update_from_bytes: array is frozen (read-only)");
        STRLEN slen;
        const char *sbytes = SvPVbyte(src, slen);   /* resolve + any croak BEFORE the lock */
        REEXTRACT(self);
        uint64_t bytes = h->size * h->itemsize;   /* cached immutable geometry, not peer hdr fields */
        char *base;
        if ((uint64_t)slen != bytes)
            croak("Data::NDArray::Shared->update_from_bytes: got %" UVuf
                  " bytes, expected %" UVuf, (UV)slen, (UV)bytes);
        base = nda_data(h);
        nda_rwlock_wrlock(h);
        if (nda_sealed(h->hdr)) { nda_rwlock_wrunlock(h);
            croak("Data::NDArray::Shared->update_from_bytes: array is frozen (read-only)"); }
        Copy(sbytes, base, bytes, char);
        nda_rwlock_wrcommit(h);
    }

bool
built_with_pdl()
  CODE:
#ifdef HAVE_PDL
    RETVAL = 1;
#else
    RETVAL = 0;
#endif
  OUTPUT:
    RETVAL

SV *
_alias_pdl_create(self, datatype_sv, dims_sv)
    SV *self
    SV *datatype_sv
    SV *dims_sv
  PREINIT:
    EXTRACT(self);
  CODE:
#ifdef HAVE_PDL
    {
        IV datatype = SvIV(datatype_sv);
        SvGETMAGIC(dims_sv);
        if (!SvROK(dims_sv) || SvTYPE(SvRV(dims_sv)) != SVt_PVAV)
            croak("Data::NDArray::Shared::_alias_pdl_create: dims_av is not an ARRAY reference");
        AV *dims_av = (AV *)sv_2mortal(SvREFCNT_inc(SvRV(dims_sv)));
        SSize_t last = av_len(dims_av);
        if (last < 0 || last >= NDA_MAX_DIMS)
            croak("Data::NDArray::Shared: bad dim count %" UVuf, (UV)last + 1);
        IV nd = last + 1;
        IV extents[NDA_MAX_DIMS];
        for (IV i = 0; i < nd; i++) {
            SV **e = av_fetch(dims_av, (SSize_t)i, 0);
            extents[i] = e ? SvIV(*e) : 0;
        }
        REEXTRACT(self);
        Core *core = nda_boot_pdl(aTHX);
        REEXTRACT(self);
        /* PDL's readonly flag does not cover every write path. */
        if (h->readonly || nda_sealed(h->hdr))
            croak("Data::NDArray::Shared->as_pdl_alias: array is frozen (read-only); "
                  "use to_pdl for a safe copy instead");
        uint64_t size = h->size;
        uint32_t itemsize = h->itemsize;
        if (datatype < 0 || datatype >= PDL_NTYPES || core->howbig((pdl_datatypes)datatype) != itemsize)
            croak("Data::NDArray::Shared->as_pdl_alias: dtype mismatch");
        if (size > (uint64_t)PTRDIFF_MAX / itemsize)
            croak("Data::NDArray::Shared->as_pdl_alias: array too large");
        PDL_Indx dims[NDA_MAX_DIMS];
        uint64_t nelem = 1;
        for (IV i = 0; i < nd; i++) {
            IV dim = extents[i];
            if (dim < 1 || (uint64_t)dim > size / nelem)
                croak("Data::NDArray::Shared->as_pdl_alias: shape does not match array size");
            dims[i] = (PDL_Indx)dim;
            nelem *= (uint64_t)dim;
        }
        if (nelem != size) croak("Data::NDArray::Shared->as_pdl_alias: shape does not match array size");
        pdl *p = core->pdlnew();
        if (!p) croak("Data::NDArray::Shared: PDL->pdlnew failed");
        p->datatype = (pdl_datatypes)datatype;
        pdl_error err = core->setdims(p, dims, (PDL_Indx)nd);
        if (err.error) { core->destroy(p); croak("Data::NDArray::Shared: PDL->setdims failed"); }
        p->data = nda_data(h);
        p->nbytes = p->nvals * itemsize;
        p->state |= PDL_DONTTOUCHDATA | PDL_ALLOCATED;
        SV *owner = SvREFCNT_inc(SvRV(self));
        err = core->add_deletedata_magic(p, nda_pdl_nofree, (Size_t)PTR2UV(owner));
        if (err.error) {
            SvREFCNT_dec(owner);
            core->destroy(p);
            croak("Data::NDArray::Shared: PDL->add_deletedata_magic failed");
        }
        RETVAL = newSV(0);
        core->SetSV_PDL(RETVAL, p);
    }
#else
    PERL_UNUSED_VAR(datatype_sv);
    PERL_UNUSED_VAR(dims_sv);
    croak("Data::NDArray::Shared: as_pdl_alias unavailable (built without PDL)");
    RETVAL = &PL_sv_undef;
#endif
  OUTPUT:
    RETVAL

SV *
dtype(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = newSVpv(nda_name_tab[h->dtype], 0);   /* immutable */
  OUTPUT:
    RETVAL

void
freeze(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::NDArray::Shared->freeze: cannot freeze a read-only handle");
    if (nda_freeze(h) != 0) croak("Data::NDArray::Shared->freeze: msync: %s", strerror(errno));
    h->readonly = 1;   /* this handle now rejects mutation too (the file is sealed) */

UV
frozen(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = nda_sealed(h->hdr);
  OUTPUT:
    RETVAL

UV
readonly(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->readonly ? 1 : 0;
  OUTPUT:
    RETVAL

SV *
stats(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        uint32_t dtype, ndim, itemsize, d;
        uint64_t size, ops, shp[NDA_MAX_DIMS];
        uint8_t sealed;
        /* Snapshot under the lock; build the HV after releasing it so an OOM
           in newHV/newSV* can never strand the lock.  Frozen: immutable, no
           lock needed (the rwlock would WRITE into the PROT_READ header). */
        if (h->readonly) {
            dtype    = h->dtype;   /* cached + in-range: safe to index nda_name_tab */
            ndim     = h->hdr->ndim;
            if (ndim > NDA_MAX_DIMS) ndim = NDA_MAX_DIMS;   /* clamp a peer-corrupted ndim */
            itemsize = h->hdr->itemsize;
            size     = h->hdr->size;
            ops      = h->hdr->stat_ops;
            sealed   = nda_sealed(h->hdr);
            for (d = 0; d < ndim; d++) shp[d] = h->hdr->shape[d];
        } else {
            nda_rwlock_rdlock(h);
            dtype    = h->dtype;   /* cached + in-range: safe to index nda_name_tab */
            ndim     = h->hdr->ndim;
            if (ndim > NDA_MAX_DIMS) ndim = NDA_MAX_DIMS;   /* clamp a peer-corrupted ndim */
            itemsize = h->hdr->itemsize;
            size     = h->hdr->size;
            ops      = h->hdr->stat_ops;
            sealed   = nda_sealed(h->hdr);
            for (d = 0; d < ndim; d++) shp[d] = h->hdr->shape[d];
            nda_rwlock_rdunlock(h);
        }

        AV *shape_av = newAV();
        /* Guard the low side: a peer-corrupted ndim==0 would wrap ndim-1 to
           UINT32_MAX -> a ~34GB av_extend -> uncatchable OOM abort.  ndim==0 is
           handled gracefully (empty shape), matching shape()/strides(). */
        if (ndim > 0) av_extend(shape_av, (SSize_t)(ndim - 1));
        for (d = 0; d < ndim; d++) av_store(shape_av, (SSize_t)d, newSVuv((UV)shp[d]));

        HV *hv = newHV();
        hv_stores(hv, "dtype",     newSVpv(nda_name_tab[dtype], 0));
        hv_stores(hv, "ndim",      newSVuv((UV)ndim));
        hv_stores(hv, "size",      newSVuv((UV)size));
        hv_stores(hv, "itemsize",  newSVuv((UV)itemsize));
        hv_stores(hv, "shape",     newRV_noinc((SV *)shape_av));
        hv_stores(hv, "ops",       newSVuv((UV)ops));
        hv_stores(hv, "mmap_size", newSVuv((UV)h->mmap_size));
        hv_stores(hv, "frozen",    newSVuv(sealed ? 1 : 0));
        hv_stores(hv, "readonly",  newSVuv(h->readonly ? 1 : 0));
        RETVAL = newRV_noinc((SV *)hv);
    }
  OUTPUT:
    RETVAL

SV *
path(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->path ? newSVpv(h->path, 0) : &PL_sv_undef;
  OUTPUT:
    RETVAL

int
memfd(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->backing_fd;
  OUTPUT:
    RETVAL

IV
eventfd(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = nda_create_eventfd(h);
    if (RETVAL < 0) croak("eventfd: %s", strerror(errno));
  OUTPUT:
    RETVAL

void
eventfd_set(self, fd)
    SV *self
    int fd
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->notify_fd >= 0 && h->notify_fd != fd) close(h->notify_fd);
    h->notify_fd = fd;

IV
fileno(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->notify_fd;
  OUTPUT:
    RETVAL

bool
notify(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = nda_notify(h);
  OUTPUT:
    RETVAL

SV *
eventfd_consume(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    int64_t v = nda_eventfd_consume(h);
    RETVAL = (v >= 0) ? newSViv((IV)v) : &PL_sv_undef;
  OUTPUT:
    RETVAL

UV
generation(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = nda_generation(h);
  OUTPUT:
    RETVAL

void
touch(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (!nda_touch(h))
        croak("Data::NDArray::Shared->touch: array is frozen (read-only)");

SV *
wait_for_change(self, gen, timeout_sv = &PL_sv_undef)
    SV *self
    SV *gen
    SV *timeout_sv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV expected = SvUV(gen);
    REEXTRACT(self);
    int final = nda_generation_final(h);
    double timeout = 0;
    if (!final) {
        SvGETMAGIC(timeout_sv);
        timeout = SvOK(timeout_sv) ? SvNV_nomg(timeout_sv) : -1;
        REEXTRACT(self);
        final = nda_generation_final(h);
        if (!final && isnan(timeout)) croak("Data::NDArray::Shared->wait_for_change: invalid timeout");
    }
    uint32_t current = nda_generation(h);
    if (!final && current == expected && timeout != 0) {
        struct timespec deadline;
        struct timespec *dl = NULL;
        if (timeout > 0) {
            if (clock_gettime(CLOCK_MONOTONIC, &deadline) < 0)
                croak("clock_gettime: %s", strerror(errno));
            if (timeout > 1e9) timeout = 1e9;
            time_t seconds = (time_t)timeout;
            deadline.tv_sec += seconds;
            deadline.tv_nsec += (long)((timeout - seconds) * 1e9);
            if (deadline.tv_nsec >= 1000000000L) {
                deadline.tv_sec++;
                deadline.tv_nsec -= 1000000000L;
            }
            dl = &deadline;
        }
        /* A publisher can die between incrementing the generation and waking waiters. */
        int op = dl ? FUTEX_WAIT_BITSET : FUTEX_WAIT;
        do {
            PERL_ASYNC_CHECK();
            REEXTRACT(self);
            struct timespec slice;
            const struct timespec *wait = &nda_lock_timeout;
            if (dl) {
                if (clock_gettime(CLOCK_MONOTONIC, &slice) < 0)
                    croak("clock_gettime: %s", strerror(errno));
                if (!nda_timespec_before(&slice, dl)) {
                    current = nda_generation(h);
                    break;
                }
                slice.tv_sec += NDA_LOCK_TIMEOUT_SEC;
                wait = nda_timespec_before(&slice, dl) ? &slice : dl;
            }
            if (nda_generation_wait(h, (uint32_t)expected, op, wait) < 0 &&
                errno != EINTR && errno != ETIMEDOUT && errno != EAGAIN)
                croak("futex wait: %s", strerror(errno));
            final = nda_generation_final(h);
            current = nda_generation(h);
        } while (!final && current == expected);
    }
    RETVAL = current != expected ? newSVuv(current) : &PL_sv_undef;
  OUTPUT:
    RETVAL

void
sync(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (!h->readonly && nda_msync(h) != 0) croak("sync: %s", strerror(errno));

void
unlink(self, ...)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::NDArray::Shared")) {
        NdaHandle *h = INT2PTR(NdaHandle*, SvIV(SvRV(self)));
        if (h && h->path && unlink(h->path) != 0 && errno != ENOENT)
            croak("Data::NDArray::Shared->unlink(%s): %s", h->path, strerror(errno));
    } else if (items >= 2 && (SvGETMAGIC(ST(1)), SvOK(ST(1)))) {
        {
            const char *up = SvPV_nolen(ST(1));
            if (unlink(up) != 0 && errno != ENOENT)
                croak("Data::NDArray::Shared->unlink(%s): %s", up, strerror(errno));
        }
    }
