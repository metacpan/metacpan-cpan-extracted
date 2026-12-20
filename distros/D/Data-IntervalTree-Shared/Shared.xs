#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "intervaltree.h"

#define EXTRACT(sv) \
    if (!sv_isobject(sv) || !sv_derived_from(sv, "Data::IntervalTree::Shared")) \
        croak("Expected a Data::IntervalTree::Shared object"); \
    ItHandle *h = INT2PTR(ItHandle*, SvIV(SvRV(sv))); \
    if (!h) croak("Attempted to use a destroyed Data::IntervalTree::Shared object"); \
    ItHandle *h0 = h; PERL_UNUSED_VAR(h0); \
    sv_2mortal(SvREFCNT_inc(SvRV(sv)))

/* Re-read the handle after a call that can run Perl code (tied/overloaded
 * argument magic, tied-array fetches).  That code may call $obj->DESTROY
 * explicitly, which frees the handle and zeroes the IV; EXTRACT's mortal
 * pins the referent only against refcount-driven destruction, not an
 * explicit DESTROY, so the local `h` would dangle.  Used only where magic
 * can actually intervene between EXTRACT and the first use of h. */
#define REEXTRACT(sv) \
    if (!SvROK(sv)) \
        croak("Data::IntervalTree::Shared object was replaced during the call"); \
    h = INT2PTR(ItHandle*, SvIV(SvRV(sv))); \
    if (h != h0) croak("Data::IntervalTree::Shared object replaced or destroyed during the call")

/* Blessed into the base class first so a dying '""' overload on the class
 * still frees the handle through DESTROY of the mortal. */
#define MAKE_OBJ(handle) \
    SV *obj = newSViv(PTR2IV(handle)); \
    SV *ref = sv_2mortal(newRV_noinc(obj)); \
    sv_bless(ref, gv_stashpvs("Data::IntervalTree::Shared", GV_ADD)); \
    class = SvPV_nolen(ST(0)); \
    sv_bless(ref, gv_stashpv(class, GV_ADD)); \
    RETVAL = SvREFCNT_inc_simple_NN(ref)

/* Take a lock suitable for a query: read lock if the tree is already built,
 * otherwise upgrade to the write lock and (re)build a balanced tree.  Returns 1
 * if holding the write lock, 0 if holding the read lock. */
static int it_query_lock(ItHandle *h) {
    it_rwlock_rdlock(h);
    if (!h->hdr->dirty) return 0;
    it_rwlock_rdunlock(h);
    it_rwlock_wrlock(h);
    if (h->hdr->dirty) it_build_locked(h);
    return 1;
}
static void it_query_unlock(ItHandle *h, int wr) {
    if (wr) it_rwlock_wrunlock(h); else it_rwlock_rdunlock(h);
}

static uint64_t it_query(ItHandle *h, int64_t lo, int64_t hi, ItRes *res) {
    if (h->readonly) return it_overlaps_locked(h, lo, hi, res, h->capacity);
    int wr = it_query_lock(h);
    uint64_t got = it_overlaps_locked(h, lo, hi, res, h->capacity);
    it_query_unlock(h, wr);
    return got;
}

static int it_parse_endpoints(pTHX_ const char *method, SV *key, SV *value) {
    STRLEN len;
    const char *k = SvPV(key, len);
    if (len != 9 || !memEQ(k, "endpoints", 9))
        croak("Data::IntervalTree::Shared->%s: expected endpoints option", method);
    const char *v = SvPV(value, len);
    if (len == 3 && memEQ(v, "f64", 3)) return 1;
    if (len == 3 && memEQ(v, "i64", 3)) return 0;
    croak("Data::IntervalTree::Shared->%s: endpoints must be i64 or f64", method);
}

static int64_t it_input_endpoint(pTHX_ int f64, SV *sv, const char *method) {
    if (!f64) return (int64_t)SvIV(sv);
    double value = (double)SvNV(sv);
    if (isnan(value)) croak("Data::IntervalTree::Shared->%s: endpoint must not be NaN", method);
    return it_double_bits(value);
}

static void it_check_range(pTHX_ int f64, int64_t lo, int64_t hi, const char *method) {
    if (it_endpoint_key(f64, lo) <= it_endpoint_key(f64, hi)) return;
    if (f64)
        croak("Data::IntervalTree::Shared->%s: lo (%" NVgf ") > hi (%" NVgf ")",
              method, (NV)it_double(lo), (NV)it_double(hi));
    croak("Data::IntervalTree::Shared->%s: lo (%" IVdf ") > hi (%" IVdf ")", method, (IV)lo, (IV)hi);
}

/* sort matching intervals by lo ascending (tiebreak hi, then id) */
static int it_res_cmp(const void *pa, const void *pb, void *arg) {
    const ItRes *a = (const ItRes *)pa, *b = (const ItRes *)pb;
    int f64 = *(const int *)arg;
    int64_t la = it_endpoint_key(f64, a->lo), lb = it_endpoint_key(f64, b->lo);
    if (la != lb) return la < lb ? -1 : 1;
    int64_t ha = it_endpoint_key(f64, a->hi), hb = it_endpoint_key(f64, b->hi);
    if (ha != hb) return ha < hb ? -1 : 1;
    return (a->id < b->id) ? -1 : (a->id > b->id ? 1 : 0);
}

/* push the matched intervals (sorted) as { id, lo, hi } hashrefs; must run after
 * the query lock is released (builds Perl values). */
#define PUSH_RESULTS(res, got, f64) STMT_START {                   \
    uint64_t _i;                                                   \
    if (got) qsort_r(res, (size_t)(got), sizeof(ItRes), it_res_cmp, &(f64)); \
    EXTEND(SP, (SSize_t)(got));                                    \
    for (_i = 0; _i < (got); _i++) {                              \
        HV *hv = newHV();                                          \
        hv_stores(hv, "id", newSVuv((UV)(res)[_i].id));            \
        hv_stores(hv, "lo", (f64) ? newSVnv((NV)it_double((res)[_i].lo)) : newSViv((IV)(res)[_i].lo)); \
        hv_stores(hv, "hi", (f64) ? newSVnv((NV)it_double((res)[_i].hi)) : newSViv((IV)(res)[_i].hi)); \
        PUSHs(sv_2mortal(newRV_noinc((SV *)hv)));                  \
    }                                                              \
} STMT_END

MODULE = Data::IntervalTree::Shared  PACKAGE = Data::IntervalTree::Shared

PROTOTYPES: DISABLE

SV *
new(class, path = &PL_sv_undef, capacity = 0, ...)
    const char *class
    SV *path
    UV capacity
  PREINIT:
    char errbuf[IT_ERR_BUFLEN];
  CODE:
    if (capacity < 1)
        croak("Data::IntervalTree::Shared->new: capacity must be >= 1");
    /* Optional 4th arg: file mode for a newly-created file-backed segment
     * (default 0600, owner-only). Pass e.g. 0660 for cross-user sharing.
     * Resolved BEFORE the path PV is captured: this get-magic runs arbitrary
     * Perl that could realloc/free that PV, so the path is captured last. */
    if (items > 6) croak("Data::IntervalTree::Shared->new: expected path, capacity, optional mode and endpoints");
    int have_mode = items == 4 || items == 6;
    mode_t mode = (have_mode && (SvGETMAGIC(ST(3)), SvOK(ST(3)))) ? (mode_t)SvUV_nomg(ST(3)) : 0600;
    int option = 3 + have_mode;
    int endpoints = items > option ? it_parse_endpoints(aTHX_ "new", ST(option), ST(option + 1)) : -1;
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    ItHandle *h = it_create(p, (uint64_t)capacity, mode, endpoints, errbuf);
    if (!h) croak("Data::IntervalTree::Shared->new: %s", errbuf[0] ? errbuf : "out of memory");
    /* MAKE_OBJ re-reads the class PV from ST(0) now that all argument magic
     * (capacity, mode, path) has run: xsubpp captured `class` in the INPUT
     * section, before that magic, and the magic can realloc or free the PV it
     * points into.  SvPV_nolen, NOT SvPV_nomg: an overloaded class must
     * stringify through its '""' overload. */
    MAKE_OBJ(h);
  OUTPUT:
    RETVAL

SV *
new_memfd(class, name = &PL_sv_undef, capacity = 0, ...)
    const char *class
    SV *name
    UV capacity
  PREINIT:
    char errbuf[IT_ERR_BUFLEN];
  CODE:
    if (capacity < 1)
        croak("Data::IntervalTree::Shared->new_memfd: capacity must be >= 1");
    if (items > 3 && items != 5)
        croak("Data::IntervalTree::Shared->new_memfd: expected name, capacity and optional endpoints");
    int endpoints = items == 5 ? it_parse_endpoints(aTHX_ "new_memfd", ST(3), ST(4)) : -1;
    const char *nm = (SvGETMAGIC(name), SvOK(name)) ? SvPV_nomg_nolen(name) : NULL;   /* undef -> default label */
    ItHandle *h = it_create_memfd(nm, (uint64_t)capacity, endpoints, errbuf);
    if (!h) croak("Data::IntervalTree::Shared->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(h);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[IT_ERR_BUFLEN];
  CODE:
    ItHandle *h = it_open_fd(fd, errbuf);
    if (!h) croak("Data::IntervalTree::Shared->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(h);
  OUTPUT:
    RETVAL

SV *
new_readonly(class, path)
    const char *class
    SV *path
  PREINIT:
    char errbuf[IT_ERR_BUFLEN];
  CODE:
    /* Open a FROZEN (sealed) file read-only: O_RDONLY + PROT_READ, no lock
       ever.  A sealed file is immutable and no read path writes the mapping,
       so queries take no reader-slot / rwlock traffic and any number of
       processes can share one PROT_READ mapping (same architecture; the
       magic rejects a wrong-endian file). */
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    if (!p) croak("Data::IntervalTree::Shared->new_readonly: path is required");
    ItHandle *h = it_open_readonly(p, errbuf);
    if (!h) croak("Data::IntervalTree::Shared->new_readonly: %s", errbuf);
    MAKE_OBJ(h);
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::IntervalTree::Shared")) {
        ItHandle *h = INT2PTR(ItHandle*, SvIV(SvRV(self)));
        if (h) { sv_setiv(SvRV(self), 0); it_destroy(h); }   /* null first: activates EXTRACT's use-after-destroy croak + makes a double DESTROY a no-op */
    }

UV
add(self, lo, hi, id = &PL_sv_undef)
    SV *self
    SV *lo
    SV *hi
    SV *id
  PREINIT:
    EXTRACT(self);
    int64_t slot;
    uint64_t payload;
  CODE:
    if (h->readonly) croak("Data::IntervalTree::Shared->add: tree is frozen (read-only)");
    int f64 = h->f64;
    int64_t low = it_input_endpoint(aTHX_ f64, lo, "add");
    int64_t high = it_input_endpoint(aTHX_ f64, hi, "add");
    it_check_range(aTHX_ f64, low, high, "add");
    /* resolve the id BEFORE locking: SvUV on a tied/overloaded SV can run Perl
     * code that dies, and a longjmp past the wrlock would strand it on a live PID. */
    int have_id = (SvGETMAGIC(id), SvOK(id));
    uint64_t id_val = have_id ? (uint64_t)SvUV_nomg(id) : 0;
    REEXTRACT(self);
    it_rwlock_wrlock(h);
    if (h->hdr->sealed) { it_rwlock_wrunlock(h); croak("Data::IntervalTree::Shared->add: tree is frozen (read-only)"); }
    payload = have_id ? id_val : it_count(h);
    slot = it_add_locked(h, low, high, payload);
    h->hdr->stat_ops++;   /* protected by the write lock */
    it_rwlock_wrunlock(h);
    if (slot < 0) croak("Data::IntervalTree::Shared->add: tree is full (capacity %u)", (unsigned)h->capacity);
    RETVAL = (UV)slot;
  OUTPUT:
    RETVAL

bool
remove(self, id)
    SV *self
    SV *id
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::IntervalTree::Shared->remove: tree is frozen (read-only)");
    if (SvGETMAGIC(id), !SvOK(id)) croak("Data::IntervalTree::Shared->remove: id is required");
    uint64_t id_val = (uint64_t)SvUV_nomg(id);
    REEXTRACT(self);
    it_rwlock_wrlock(h);
    if (h->hdr->sealed) { it_rwlock_wrunlock(h); croak("Data::IntervalTree::Shared->remove: tree is frozen (read-only)"); }
    RETVAL = it_edit_id_locked(h, id_val, IT_EDIT_REMOVE, 0, 0);
    h->hdr->stat_ops++;
    it_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

bool
update(self, id, lo, hi)
    SV *self
    SV *id
    SV *lo
    SV *hi
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::IntervalTree::Shared->update: tree is frozen (read-only)");
    int f64 = h->f64;
    int64_t low = it_input_endpoint(aTHX_ f64, lo, "update");
    int64_t high = it_input_endpoint(aTHX_ f64, hi, "update");
    it_check_range(aTHX_ f64, low, high, "update");
    if (SvGETMAGIC(id), !SvOK(id)) croak("Data::IntervalTree::Shared->update: id is required");
    uint64_t id_val = (uint64_t)SvUV_nomg(id);
    REEXTRACT(self);
    it_rwlock_wrlock(h);
    if (h->hdr->sealed) { it_rwlock_wrunlock(h); croak("Data::IntervalTree::Shared->update: tree is frozen (read-only)"); }
    RETVAL = it_edit_id_locked(h, id_val, IT_EDIT_UPDATE, low, high);
    h->hdr->stat_ops++;
    it_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

void
build(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::IntervalTree::Shared->build: tree is frozen (read-only)");
    it_rwlock_wrlock(h);
    if (h->hdr->sealed) { it_rwlock_wrunlock(h); croak("Data::IntervalTree::Shared->build: tree is frozen (read-only)"); }
    if (h->hdr->dirty) it_build_locked(h);
    it_rwlock_wrunlock(h);

void
stab(self, point)
    SV *self
    SV *point
  PREINIT:
    EXTRACT(self);
  PPCODE:
    {
        int f64 = h->f64;
        int64_t p = it_input_endpoint(aTHX_ f64, point, "stab");
        REEXTRACT(self);
        ItRes *res;
        Newx(res, (size_t)h->capacity, ItRes);
        SAVEFREEPV(res);
        uint64_t got = it_query(h, p, p, res);
        SPAGAIN;
        SP -= items;
        PUSH_RESULTS(res, got, f64);
    }

void
overlaps(self, lo, hi)
    SV *self
    SV *lo
    SV *hi
  PREINIT:
    EXTRACT(self);
  PPCODE:
    {
        int f64 = h->f64;
        int64_t low = it_input_endpoint(aTHX_ f64, lo, "overlaps");
        int64_t high = it_input_endpoint(aTHX_ f64, hi, "overlaps");
        it_check_range(aTHX_ f64, low, high, "overlaps");
        REEXTRACT(self);
        ItRes *res;
        Newx(res, (size_t)h->capacity, ItRes);
        SAVEFREEPV(res);
        uint64_t got = it_query(h, low, high, res);
        SPAGAIN;
        SP -= items;
        PUSH_RESULTS(res, got, f64);
    }

void
clear(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::IntervalTree::Shared->clear: tree is frozen (read-only)");
    it_rwlock_wrlock(h);
    if (h->hdr->sealed) { it_rwlock_wrunlock(h); croak("Data::IntervalTree::Shared->clear: tree is frozen (read-only)"); }
    it_clear_locked(h);
    h->hdr->stat_ops++;
    it_rwlock_wrunlock(h);

void
freeze(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::IntervalTree::Shared->freeze: cannot freeze a read-only handle");
    if (it_freeze(h) != 0) croak("Data::IntervalTree::Shared->freeze: msync: %s", strerror(errno));
    h->readonly = 1;   /* this handle now rejects mutation too (the file is sealed) */

UV
frozen(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = __atomic_load_n(&h->hdr->sealed, __ATOMIC_ACQUIRE) ? 1 : 0;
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

UV
count(self)
    SV *self
  PREINIT:
    EXTRACT(self);
    UV n;
  CODE:
    if (h->readonly) {                     /* frozen: immutable, no lock needed */
        n = (UV)h->hdr->count;
    } else {
        it_rwlock_rdlock(h);
        n = (UV)h->hdr->count;
        it_rwlock_rdunlock(h);
    }
    RETVAL = n;
  OUTPUT:
    RETVAL

UV
capacity(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)h->hdr->capacity;
  OUTPUT:
    RETVAL

SV *
stats(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        uint64_t count, ops;
        uint32_t cap, dirty;
        uint8_t sealed;
        /* Snapshot under the lock; do all (croak-capable) Perl allocation after
           releasing it -- so an OOM in newHV/newSVuv can never strand the lock. */
        if (!h->readonly) it_rwlock_rdlock(h);   /* frozen: immutable, no lock */
        count = h->hdr->count;
        cap   = h->hdr->capacity;
        dirty = h->hdr->dirty;
        ops   = h->hdr->stat_ops;
        sealed = __atomic_load_n(&h->hdr->sealed, __ATOMIC_ACQUIRE);
        if (!h->readonly) it_rwlock_rdunlock(h);
        HV *hv = newHV();
        hv_stores(hv, "count",     newSVuv((UV)count));
        hv_stores(hv, "capacity",  newSVuv((UV)cap));
        hv_stores(hv, "dirty",     newSVuv((UV)dirty));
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

void
sync(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (!h->readonly && it_msync(h) != 0) croak("sync: %s", strerror(errno));

void
unlink(self, ...)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::IntervalTree::Shared")) {
        ItHandle *h = INT2PTR(ItHandle*, SvIV(SvRV(self)));
        if (h && h->path && unlink(h->path) != 0 && errno != ENOENT)
            croak("Data::IntervalTree::Shared->unlink(%s): %s", h->path, strerror(errno));
    } else if (items >= 2 && (SvGETMAGIC(ST(1)), SvOK(ST(1)))) {
        {
            const char *up = SvPV_nomg_nolen(ST(1));
            if (unlink(up) != 0 && errno != ENOENT)
                croak("Data::IntervalTree::Shared->unlink(%s): %s", up, strerror(errno));
        }
    }
