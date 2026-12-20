#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include <math.h>
#include "kdtree.h"

#define EXTRACT(sv) \
    if (!sv_isobject(sv) || !sv_derived_from(sv, "Data::KDTree::Shared")) \
        croak("Expected a Data::KDTree::Shared object"); \
    KdHandle *h = INT2PTR(KdHandle*, SvIV(SvRV(sv))); \
    if (!h) croak("Attempted to use a destroyed Data::KDTree::Shared object"); \
    KdHandle *h0 = h; PERL_UNUSED_VAR(h0); \
    sv_2mortal(SvREFCNT_inc(SvRV(sv)))

/* Re-read the handle after a call that can run Perl code. EXTRACT's
 * sv_2mortal(SvREFCNT_inc(...)) pin only blocks REFCOUNT-driven destruction;
 * an explicit $obj->DESTROY frees the handle regardless and zeroes the IV.
 * Magic reaches us through kd_read_point: SvGETMAGIC on the arrayref, av_len
 * on a TIED array (AvFILL -> mg_size -> FETCHSIZE), and SvNV on each element.
 * The same Perl can also REPLACE the invocant ($obj = 42 mutates ST(0),
 * because Perl passes aliases), hence the SvROK re-check before SvRV. */
#define REEXTRACT(sv) \
    if (!SvROK(sv)) \
        croak("Data::KDTree::Shared object was replaced during the call"); \
    h = INT2PTR(KdHandle*, SvIV(SvRV(sv))); \
    if (h != h0) croak("Data::KDTree::Shared object replaced or destroyed during the call")

#define MAKE_OBJ(class, handle) \
    SV *obj = newSViv(PTR2IV(handle)); \
    SV *ref = newRV_noinc(obj); \
    sv_bless(ref, gv_stashpv(class, GV_ADD)); \
    RETVAL = ref

/* Take a lock suitable for a query: read lock if the tree is already built,
 * otherwise upgrade to the write lock and (re)build a balanced tree.  Returns 1
 * if holding the write lock, 0 if holding the read lock. */
static int kd_query_lock(KdHandle *h) {
    kd_rwlock_rdlock(h);
    if (!__atomic_load_n(&h->hdr->dirty, __ATOMIC_ACQUIRE)) return 0;
    kd_rwlock_rdunlock(h);
    kd_rwlock_wrlock(h);
    if (__atomic_load_n(&h->hdr->dirty, __ATOMIC_ACQUIRE)) kd_build_locked(h);
    return 1;
}
static void kd_query_unlock(KdHandle *h, int wr) {
    if (wr) kd_rwlock_wrunlock(h); else kd_rwlock_rdunlock(h);
}

/* read an arrayref of exactly dims finite coordinates into buf (croaks on error) */
/* `dims` is immutable geometry, so it is snapshotted ONCE up front rather than
 * re-read from the handle after each magic-capable step: the arrayref's
 * get-magic, a tied array's FETCHSIZE, and every element's SvNV can all run
 * Perl that destroys the object. The caller re-reads its own handle after this
 * returns (see REEXTRACT at each call site) -- `h` here is by value, so a
 * re-read inside this function would not reach the caller's copy. */
static void kd_read_point(pTHX_ KdHandle *h, SV *aref, double *buf, const char *what) {
    uint32_t dims = h->dims;
    SvGETMAGIC(aref);   /* a tied/overloaded container FETCHes its arrayref here */
    if (!SvROK(aref) || SvTYPE(SvRV(aref)) != SVt_PVAV)
        croak("Data::KDTree::Shared->%s: expected an array reference of %u coordinates", what, (unsigned)dims);
    AV *av = (AV *)SvRV(aref);
    sv_2mortal(SvREFCNT_inc((SV *)av));   /* pin the arrayref: element magic below cannot free it mid-loop */
    SSize_t n = av_len(av) + 1;
    if (n != (SSize_t)dims)
        croak("Data::KDTree::Shared->%s: expected %u coordinates, got %ld", what, (unsigned)dims, (long)n);
    for (uint32_t d = 0; d < dims; d++) {
        SV **el = av_fetch(av, (SSize_t)d, 0);
        if (!el || !*el)
            croak("Data::KDTree::Shared->%s: coordinate %u is missing", what, (unsigned)d);
        SV *coord = *el;
        SvGETMAGIC(coord);
        if (!SvOK(coord))
            croak("Data::KDTree::Shared->%s: coordinate %u is missing", what, (unsigned)d);
        double v = SvNV_nomg(coord);
        if (!isfinite(v)) croak("Data::KDTree::Shared->%s: coordinate %u is not finite", what, (unsigned)d);
        buf[d] = v;
    }
}

/* sort KdRes ascending by distance (tiebreak by id) for knn/radius results */
static int kd_res_cmp(const void *pa, const void *pb) {
    const KdRes *a = (const KdRes *)pa, *b = (const KdRes *)pb;
    if (a->dist2 < b->dist2) return -1;
    if (a->dist2 > b->dist2) return  1;
    return (a->id < b->id) ? -1 : (a->id > b->id ? 1 : 0);
}

static void kd_require_mutable(pTHX_ KdHandle *h, const char *what) {
    if (h->readonly) croak("Data::KDTree::Shared->%s: tree is frozen (read-only)", what);
}

static void kd_mutation_lock(pTHX_ KdHandle *h, const char *what) {
    kd_rwlock_wrlock(h);
    if (__atomic_load_n(&h->hdr->sealed, __ATOMIC_ACQUIRE)) {
        kd_rwlock_wrunlock(h);
        croak("Data::KDTree::Shared->%s: tree is frozen (read-only)", what);
    }
}

static uint64_t kd_edit_id(pTHX_ SV *id, const char *what) {
    SvGETMAGIC(id);
    if (!SvOK(id)) croak("Data::KDTree::Shared->%s: id is required", what);
    return (uint64_t)SvUV_nomg(id);
}

static const char *kd_packed_bytes(pTHX_ SV *sv, STRLEN *len, const char *what, const char *arg) {
    if (SvGMAGICAL(sv)) sv = sv_2mortal(newSVsv(sv));
    if (!SvOK(sv)) croak("Data::KDTree::Shared->%s: packed %s are required", what, arg);
    return SvPVbyte(sv, *len);
}

static STRLEN kd_packed_points(pTHX_ const char *bytes, STRLEN len, uint32_t dims, const char *what) {
    size_t stride = dims * sizeof(double);
    if (len % stride)
        croak("Data::KDTree::Shared->%s: invalid packed coordinates length (expected a multiple of %zu)", what, stride);
    for (STRLEN i = 0; i < len; i += sizeof(double)) {
        double coord;
        memcpy(&coord, bytes + i, sizeof(coord));
        if (!isfinite(coord))
            croak("Data::KDTree::Shared->%s: packed coordinate %zu is not finite", what, (size_t)(i / sizeof(double)));
    }
    return len / stride;
}

typedef struct {
    uint64_t *ids;
    double *dists;
    size_t used, space;
} KdPackedResults;

static void kd_packed_free(pTHX_ void *ptr) {
    KdPackedResults *out = ptr;
    free(out->ids);
    free(out->dists);
}

static const char *kd_packed_append(KdPackedResults *out, KdRes *res, size_t got) {
    size_t limit = (SIZE_MAX - 1) / sizeof(uint64_t);
    if (got > limit - out->used) return "packed results are too large";
    if (out->used + got > out->space) {
        size_t space = out->space + out->space / 2;
        if (space < out->used + got) space = out->used + got;
        if (space > limit) space = limit;
        uint64_t *ids = realloc(out->ids, space * sizeof(*ids));
        if (!ids) return "out of memory";
        out->ids = ids;
        double *dists = realloc(out->dists, space * sizeof(*dists));
        if (!dists) return "out of memory";
        out->dists = dists;
        out->space = space;
    }
    for (size_t i = 0; i < got; i++) {
        out->ids[out->used] = res[i].id;
        out->dists[out->used++] = sqrt(res[i].dist2);
    }
    return NULL;
}

static void kd_packed_query(pTHX_ KdHandle *h, const char *bytes, STRLEN points, uint32_t cap,
                            int ball, double r, SV **result) {
    KdPackedResults *out;
    KdRes *res = NULL;
    char *counts = NULL;
    const char *err = NULL;
    size_t stride = h->dims * sizeof(double);

    ENTER;
    Newxz(out, 1, KdPackedResults);
    SAVEFREEPV(out);
    SAVEDESTRUCTOR_X(kd_packed_free, out);
    if (ball) {
        STRLEN len = points * sizeof(uint32_t);
        result[2] = sv_2mortal(newSVpvn("", 0));
        counts = SvGROW(result[2], len + 1);
        memset(counts, 0, len + 1);
        SvCUR_set(result[2], len);
    }
    if (points && cap) {
        int wr = h->readonly ? 0 : kd_query_lock(h);
        uint32_t count = kd_count(h);
        if (cap > count) cap = count;
        if (cap) {
            res = malloc(cap * sizeof(*res));
            if (!res) err = "out of memory";
        }
        for (STRLEN i = 0; res && i < points; i++) {
            double q[KD_MAX_DIMS];
            memcpy(q, bytes + i * stride, stride);
            uint32_t got = ball ? kd_radius_locked(h, q, r, res, cap) : kd_knn_locked(h, q, cap, res);
            if (counts) memcpy(counts + i * sizeof(got), &got, sizeof(got));
            if (got) {
                qsort(res, got, sizeof(*res), kd_res_cmp);
                err = kd_packed_append(out, res, got);
                if (err) break;
            }
        }
        if (!h->readonly) kd_query_unlock(h, wr);
        free(res);
    }
    if (err) croak("Data::KDTree::Shared->%s: %s", ball ? "radius_packed" : "knn_packed", err);
    result[0] = sv_2mortal(newSVpvn(out->ids ? (const char *)out->ids : "", out->used * sizeof(*out->ids)));
    result[1] = sv_2mortal(newSVpvn(out->dists ? (const char *)out->dists : "", out->used * sizeof(*out->dists)));
    LEAVE;
}

MODULE = Data::KDTree::Shared  PACKAGE = Data::KDTree::Shared

PROTOTYPES: DISABLE

SV *
new(class, path = &PL_sv_undef, dims = 2, capacity = 0, ...)
    const char *class
    SV *path
    UV dims
    UV capacity
  PREINIT:
    char errbuf[KD_ERR_BUFLEN];
  CODE:
    if (capacity < 1)
        croak("Data::KDTree::Shared->new: capacity must be >= 1");
    /* Optional 5th arg: file mode for a newly-created file-backed segment
     * (default 0600, owner-only). Pass e.g. 0660 for cross-user sharing. */
    mode_t mode = (items > 4 && (SvGETMAGIC(ST(4)), SvOK(ST(4)))) ? (mode_t)SvUV_nomg(ST(4)) : 0600;
    /* Capture the path PV only after every trailing arg is resolved: the
     * get-magic above can run Perl code that reallocs/frees path's PV. */
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    KdHandle *h = kd_create(p, (uint64_t)dims, (uint64_t)capacity, mode, errbuf);
    if (!h) croak("Data::KDTree::Shared->new: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_memfd(class, name = &PL_sv_undef, dims = 2, capacity = 0)
    const char *class
    SV *name
    UV dims
    UV capacity
  PREINIT:
    char errbuf[KD_ERR_BUFLEN];
  CODE:
    const char *nm = (SvGETMAGIC(name), SvOK(name)) ? SvPV_nomg_nolen(name) : NULL;   /* undef -> default label */
    if (capacity < 1)
        croak("Data::KDTree::Shared->new_memfd: capacity must be >= 1");
    KdHandle *h = kd_create_memfd(nm, (uint64_t)dims, (uint64_t)capacity, errbuf);
    if (!h) croak("Data::KDTree::Shared->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[KD_ERR_BUFLEN];
  CODE:
    KdHandle *h = kd_open_fd(fd, errbuf);
    if (!h) croak("Data::KDTree::Shared->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_readonly(class, path)
    const char *class
    SV *path
  PREINIT:
    char errbuf[KD_ERR_BUFLEN];
  CODE:
    /* Open a FROZEN (sealed) file read-only: O_RDONLY + PROT_READ, no lock
       ever.  A sealed file is immutable and no read path writes the mapping,
       so queries take no reader-slot / rwlock traffic and any number of
       processes can share one PROT_READ mapping (same architecture; the
       magic rejects a wrong-endian file). */
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    if (!p) croak("Data::KDTree::Shared->new_readonly: path is required");
    KdHandle *h = kd_open_readonly(p, errbuf);
    if (!h) croak("Data::KDTree::Shared->new_readonly: %s", errbuf);
    class = SvPV_nolen(ST(0));   /* re-read the class PV after path's get-magic (may realloc ST(0)) */
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::KDTree::Shared")) {
        KdHandle *h = INT2PTR(KdHandle*, SvIV(SvRV(self)));
        if (h) { sv_setiv(SvRV(self), 0); kd_destroy(h); }   /* null first: activates EXTRACT's use-after-destroy croak + makes a double DESTROY a no-op */
    }

UV
add(self, coords, id = &PL_sv_undef)
    SV *self
    SV *coords
    SV *id
  PREINIT:
    EXTRACT(self);
    double buf[KD_MAX_DIMS];
  CODE:
    kd_require_mutable(aTHX_ h, "add");
    kd_read_point(aTHX_ h, coords, buf, "add");     /* may croak -- BEFORE the lock */
    REEXTRACT(self);   /* kd_read_point ran arbitrary Perl */
    /* Resolve the id BEFORE locking: SvUV on a tied/overloaded SV can run Perl
     * code that dies, and a longjmp past the wrlock would strand it on a live
     * PID (dead-owner recovery never fires) -- a permanent shared-segment deadlock. */
    int have_id = (SvGETMAGIC(id), SvOK(id));
    uint64_t id_val = have_id ? (uint64_t)SvUV_nomg(id) : 0;
    REEXTRACT(self);   /* the id's get-magic is a second window */
    kd_mutation_lock(aTHX_ h, "add");
    uint32_t slot = kd_count(h);
    if (slot < h->capacity) {
        kd_write_point(h, slot, buf, have_id ? id_val : slot);
        kd_publish_append(h, slot + 1);
    }
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    kd_rwlock_wrunlock(h);
    if (slot == h->capacity) croak("Data::KDTree::Shared->add: tree is full (capacity %u)", (unsigned)h->capacity);
    RETVAL = (UV)slot;
  OUTPUT:
    RETVAL

UV
add_packed(self, ids, coords)
    SV *self
    SV *ids
    SV *coords
  PREINIT:
    EXTRACT(self);
    STRLEN ids_len, coords_len;
  CODE:
    kd_require_mutable(aTHX_ h, "add_packed");
    const char *id_bytes = kd_packed_bytes(aTHX_ ids, &ids_len, "add_packed", "ids");
    if (ids_len % sizeof(uint64_t))
        croak("Data::KDTree::Shared->add_packed: invalid packed ids length (expected a multiple of %zu)", sizeof(uint64_t));
    /* Coordinate magic can invalidate the id argument's PV. */
    SV *saved_ids = sv_2mortal(newSVpvn(id_bytes, ids_len));
    const char *bytes = kd_packed_bytes(aTHX_ coords, &coords_len, "add_packed", "coordinates");
    REEXTRACT(self);
    STRLEN points = kd_packed_points(aTHX_ bytes, coords_len, h->dims, "add_packed");
    if (points != ids_len / sizeof(uint64_t))
        croak("Data::KDTree::Shared->add_packed: packed ids and coordinates have different point counts");
    id_bytes = SvPVX(saved_ids);

    kd_mutation_lock(aTHX_ h, "add_packed");
    uint32_t slot = kd_count(h);
    if (points > h->capacity - slot) {
        kd_rwlock_wrunlock(h);
        croak("Data::KDTree::Shared->add_packed: batch does not fit (capacity %u)", (unsigned)h->capacity);
    }
    if (points) {
        size_t stride = h->dims * sizeof(double);
        for (uint32_t i = 0; i < points; i++) {
            uint64_t id;
            memcpy(&id, id_bytes + i * sizeof(id), sizeof(id));
            kd_write_point(h, slot + i, bytes + i * stride, id);
        }
        kd_publish_append(h, slot + (uint32_t)points);
        __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    }
    kd_rwlock_wrunlock(h);
    RETVAL = (UV)points;
  OUTPUT:
    RETVAL

bool
remove(self, id)
    SV *self
    SV *id
  PREINIT:
    EXTRACT(self);
  CODE:
    kd_require_mutable(aTHX_ h, "remove");
    uint64_t payload = kd_edit_id(aTHX_ id, "remove");
    REEXTRACT(self);
    kd_mutation_lock(aTHX_ h, "remove");
    RETVAL = kd_edit_locked(h, payload, NULL);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    kd_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

bool
move(self, id, coords)
    SV *self
    SV *id
    SV *coords
  PREINIT:
    EXTRACT(self);
    double buf[KD_MAX_DIMS];
  CODE:
    kd_require_mutable(aTHX_ h, "move");
    uint64_t payload = kd_edit_id(aTHX_ id, "move");
    REEXTRACT(self);
    kd_read_point(aTHX_ h, coords, buf, "move");
    REEXTRACT(self);
    kd_mutation_lock(aTHX_ h, "move");
    RETVAL = kd_edit_locked(h, payload, buf);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    kd_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

void
build(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    kd_require_mutable(aTHX_ h, "build");
    kd_mutation_lock(aTHX_ h, "build");
    if (__atomic_load_n(&h->hdr->dirty, __ATOMIC_ACQUIRE)) kd_build_locked(h);
    kd_rwlock_wrunlock(h);

SV *
nearest(self, coords)
    SV *self
    SV *coords
  PREINIT:
    EXTRACT(self);
    double buf[KD_MAX_DIMS];
    KdRes best;
    uint64_t found;
  CODE:
    kd_read_point(aTHX_ h, coords, buf, "nearest");
    REEXTRACT(self);   /* kd_read_point ran arbitrary Perl */
    if (h->readonly) {   /* frozen: freeze() force-built the tree, so it is never dirty here -- lock-free, no build */
        found = kd_knn_locked(h, buf, 1, &best);
    } else {
        int wr = kd_query_lock(h);
        found = kd_knn_locked(h, buf, 1, &best);
        kd_query_unlock(h, wr);
    }
    if (found) {
        HV *hv = newHV();
        hv_stores(hv, "id",   newSVuv((UV)best.id));
        hv_stores(hv, "dist", newSVnv(sqrt(best.dist2)));
        RETVAL = newRV_noinc((SV *)hv);
    } else {
        RETVAL = &PL_sv_undef;      /* empty tree */
    }
  OUTPUT:
    RETVAL

void
knn(self, coords, m)
    SV *self
    SV *coords
    UV m
  PREINIT:
    EXTRACT(self);
    double buf[KD_MAX_DIMS];
  PPCODE:
    kd_read_point(aTHX_ h, coords, buf, "knn");
    REEXTRACT(self);   /* kd_read_point ran arbitrary Perl */
    {
        KdRes *res = NULL;
        uint64_t got = 0, i;
        if (m > h->capacity) m = h->capacity;   /* at most all points */
        if (m) { Newx(res, (size_t)m, KdRes); SAVEFREEPV(res); }   /* alloc BEFORE the lock */
        if (h->readonly) {   /* frozen: never dirty -- lock-free, no build */
            got = m ? kd_knn_locked(h, buf, m, res) : 0;
        } else {
            int wr = kd_query_lock(h);
            got = m ? kd_knn_locked(h, buf, m, res) : 0;
            kd_query_unlock(h, wr);
        }
        if (got) qsort(res, (size_t)got, sizeof(KdRes), kd_res_cmp);
        EXTEND(SP, (SSize_t)got);
        for (i = 0; i < got; i++) {
            HV *hv = newHV();
            hv_stores(hv, "id",   newSVuv((UV)res[i].id));
            hv_stores(hv, "dist", newSVnv(sqrt(res[i].dist2)));
            PUSHs(sv_2mortal(newRV_noinc((SV *)hv)));
        }
    }

void
knn_packed(self, coords, k)
    SV *self
    SV *coords
    SV *k
  PREINIT:
    EXTRACT(self);
    STRLEN len;
    SV *result[2];
  PPCODE:
    UV m = SvUV(k);
    REEXTRACT(self);
    const char *bytes = kd_packed_bytes(aTHX_ coords, &len, "knn_packed", "coordinates");
    REEXTRACT(self);
    STRLEN points = kd_packed_points(aTHX_ bytes, len, h->dims, "knn_packed");
    if (m > h->capacity) m = h->capacity;
    kd_packed_query(aTHX_ h, bytes, points, (uint32_t)m, 0, 0.0, result);
    SPAGAIN;
    SP -= items;
    EXTEND(SP, 2);
    PUSHs(result[0]);
    PUSHs(result[1]);

void
range(self, lo, hi)
    SV *self
    SV *lo
    SV *hi
  PREINIT:
    EXTRACT(self);
    double blo[KD_MAX_DIMS], bhi[KD_MAX_DIMS];
  PPCODE:
    kd_read_point(aTHX_ h, lo, blo, "range");
    REEXTRACT(self);   /* kd_read_point ran arbitrary Perl */
    kd_read_point(aTHX_ h, hi, bhi, "range");
    REEXTRACT(self);   /* kd_read_point ran arbitrary Perl */
    {
        uint64_t *ids = NULL, got = 0, i, cap = h->capacity;
        if (cap) { Newx(ids, (size_t)cap, uint64_t); SAVEFREEPV(ids); }   /* alloc BEFORE the lock */
        if (h->readonly) {   /* frozen: never dirty -- lock-free, no build */
            got = cap ? kd_range_locked(h, blo, bhi, ids, cap) : 0;
        } else {
            int wr = kd_query_lock(h);
            got = cap ? kd_range_locked(h, blo, bhi, ids, cap) : 0;
            kd_query_unlock(h, wr);
        }
        EXTEND(SP, (SSize_t)got);
        for (i = 0; i < got; i++) PUSHs(sv_2mortal(newSVuv((UV)ids[i])));
    }

void
radius(self, coords, r)
    SV *self
    SV *coords
    double r
  PREINIT:
    EXTRACT(self);
    double buf[KD_MAX_DIMS];
  PPCODE:
    if (!(r >= 0)) croak("Data::KDTree::Shared->radius: radius must be >= 0");
    kd_read_point(aTHX_ h, coords, buf, "radius");
    REEXTRACT(self);   /* kd_read_point ran arbitrary Perl */
    {
        KdRes *res = NULL;
        uint64_t got = 0, i, cap = h->capacity;
        if (cap) { Newx(res, (size_t)cap, KdRes); SAVEFREEPV(res); }   /* alloc BEFORE the lock */
        if (h->readonly) {   /* frozen: never dirty -- lock-free, no build */
            got = cap ? kd_radius_locked(h, buf, r, res, cap) : 0;
        } else {
            int wr = kd_query_lock(h);
            got = cap ? kd_radius_locked(h, buf, r, res, cap) : 0;
            kd_query_unlock(h, wr);
        }
        if (got) qsort(res, (size_t)got, sizeof(KdRes), kd_res_cmp);
        EXTEND(SP, (SSize_t)got);
        for (i = 0; i < got; i++) {
            HV *hv = newHV();
            hv_stores(hv, "id",   newSVuv((UV)res[i].id));
            hv_stores(hv, "dist", newSVnv(sqrt(res[i].dist2)));
            PUSHs(sv_2mortal(newRV_noinc((SV *)hv)));
        }
    }

void
radius_packed(self, coords, radius)
    SV *self
    SV *coords
    SV *radius
  PREINIT:
    EXTRACT(self);
    STRLEN len;
    SV *result[3];
  PPCODE:
    double r = SvNV(radius);
    REEXTRACT(self);
    if (!(r >= 0)) croak("Data::KDTree::Shared->radius_packed: radius must be >= 0");
    const char *bytes = kd_packed_bytes(aTHX_ coords, &len, "radius_packed", "coordinates");
    REEXTRACT(self);
    STRLEN points = kd_packed_points(aTHX_ bytes, len, h->dims, "radius_packed");
    kd_packed_query(aTHX_ h, bytes, points, h->capacity, 1, r, result);
    SPAGAIN;
    SP -= items;
    EXTEND(SP, 3);
    PUSHs(result[0]);
    PUSHs(result[1]);
    PUSHs(result[2]);

void
clear(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::KDTree::Shared->clear: tree is frozen (read-only)");
    kd_rwlock_wrlock(h);
    if (h->hdr->sealed) { kd_rwlock_wrunlock(h); croak("Data::KDTree::Shared->clear: tree is frozen (read-only)"); }
    kd_clear_locked(h);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    kd_rwlock_wrunlock(h);

void
freeze(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::KDTree::Shared->freeze: cannot freeze a read-only handle");
    if (kd_freeze(h) != 0) croak("Data::KDTree::Shared->freeze: msync: %s", strerror(errno));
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
        n = (UV)kd_count(h);
    } else {
        kd_rwlock_rdlock(h);
        n = (UV)kd_count(h);
        kd_rwlock_rdunlock(h);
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
    RETVAL = (UV)h->capacity;
  OUTPUT:
    RETVAL

UV
dims(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)h->dims;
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
        uint32_t dims, cap, dirty;
        /* Snapshot under the lock; do all (croak-capable) Perl allocation after
           releasing it -- so an OOM in newHV/newSVuv can never strand the lock. */
        if (!h->readonly) kd_rwlock_rdlock(h);   /* frozen: immutable, no lock */
        count = kd_count(h);
        dims  = h->dims;
        cap   = h->capacity;
        dirty = h->hdr->dirty;
        ops   = h->hdr->stat_ops;
        if (!h->readonly) kd_rwlock_rdunlock(h);
        HV *hv = newHV();
        hv_stores(hv, "count",     newSVuv((UV)count));
        hv_stores(hv, "dims",      newSVuv((UV)dims));
        hv_stores(hv, "capacity",  newSVuv((UV)cap));
        hv_stores(hv, "dirty",     newSVuv((UV)dirty));
        hv_stores(hv, "ops",       newSVuv((UV)ops));
        hv_stores(hv, "mmap_size", newSVuv((UV)h->mmap_size));
        hv_stores(hv, "frozen",    newSVuv(h->hdr->sealed ? 1 : 0));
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
    if (!h->readonly && kd_msync(h) != 0) croak("sync: %s", strerror(errno));

void
unlink(self, ...)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::KDTree::Shared")) {
        KdHandle *h = INT2PTR(KdHandle*, SvIV(SvRV(self)));
        if (h && h->path && unlink(h->path) != 0 && errno != ENOENT)
            croak("Data::KDTree::Shared->unlink(%s): %s", h->path, strerror(errno));
    } else if (items >= 2 && (SvGETMAGIC(ST(1)), SvOK(ST(1)))) {
        {
            const char *up = SvPV_nomg_nolen(ST(1));
            if (unlink(up) != 0 && errno != ENOENT)
                croak("Data::KDTree::Shared->unlink(%s): %s", up, strerror(errno));
        }
    }
