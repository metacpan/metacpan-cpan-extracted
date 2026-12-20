#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "sphash.h"

#define EXTRACT(sv) \
    if (!sv_isobject(sv) || !sv_derived_from(sv, "Data::SpatialHash::Shared")) \
        croak("Expected a Data::SpatialHash::Shared object"); \
    SpatialHandle *h = INT2PTR(SpatialHandle*, SvIV(SvRV(sv))); \
    if (!h) croak("Attempted to use a destroyed Data::SpatialHash::Shared object"); \
    SpatialHandle *h0 = h; PERL_UNUSED_VAR(h0); \
    sv_2mortal(SvREFCNT_inc(SvRV(sv)))

/* Re-read the handle after a call that can run Perl code (tied/overloaded
 * argument magic, tied-array fetches).  That code may call $obj->DESTROY
 * explicitly, which frees the handle and zeroes the IV; EXTRACT's mortal
 * pins the referent only against refcount-driven destruction, not an
 * explicit DESTROY, so the local `h` would dangle.  Used only where magic
 * can actually intervene between EXTRACT and the first use of h. */
#define REEXTRACT(sv) \
    if (!SvROK(sv)) \
        croak("Data::SpatialHash::Shared object was replaced during the call"); \
    h = INT2PTR(SpatialHandle*, SvIV(SvRV(sv))); \
    if (h != h0) croak("Data::SpatialHash::Shared object replaced or destroyed during the call")

#define MAKE_OBJ(class, handle) \
    SV *obj = newSViv(PTR2IV(handle)); \
    SV *ref = newRV_noinc(obj); \
    sv_bless(ref, gv_stashpv(class, GV_ADD)); \
    RETVAL = ref

#define REQUIRE_LIVE(h, idx) do { \
    if (!sph_is_live((h), (idx))) { sph_rwlock_wrunlock(h); \
        croak("invalid or freed handle %u", (unsigned)(idx)); } \
} while (0)

/* read-lock counterpart of REQUIRE_LIVE (releases the read lock before croaking) */
#define REQUIRE_LIVE_RD(h, idx) do { \
    if (!sph_is_live((h), (idx))) { sph_rwlock_rdunlock(h); \
        croak("invalid or freed handle %u", (unsigned)(idx)); } \
} while (0)

/* frozen-read-only-view counterpart of REQUIRE_LIVE (no lock was taken, so none to release) */
#define REQUIRE_LIVE_RO(h, idx) do { \
    if (!sph_is_live((h), (idx))) \
        croak("invalid or freed handle %u", (unsigned)(idx)); \
} while (0)

/* Shared croak message for the SPH_Q_TOOBIG cap (EMIT_QUERY, EMIT_PAIRS, each_in_radius, query_radius_many);
   takes (unsigned)SPH_MAX_QUERY_CELLS as its %u argument. */
#define SPH_TOOBIG_MSG "query region spans more than %u cells; increase cell_size or shrink the query"

/* Run a collector-filling query under the read lock, then push its values as
   mortal IVs. `CALL` must be an expression filling sph_collect_t `col`. */
#define EMIT_QUERY(CALL) do { \
    sph_collect_t col = { NULL, 0, 0 }; \
    int rc; \
    if (h->readonly) { rc = (CALL); }                                              /* frozen: immutable, no lock */ \
    else { sph_rwlock_rdlock(h); rc = (CALL); sph_rwlock_rdunlock(h); } \
    if (rc == SPH_Q_OOM)    { free(col.vals); croak("query: out of memory"); } \
    if (rc == SPH_Q_TOOBIG) { free(col.vals); croak(SPH_TOOBIG_MSG, (unsigned)SPH_MAX_QUERY_CELLS); } \
    EXTEND(SP, (SSize_t)col.n); \
    for (size_t i = 0; i < col.n; i++) PUSHs(sv_2mortal(newSViv((IV)col.vals[i]))); \
    free(col.vals); \
} while (0)

/* Collect pairs (flattened va,vb,...) under the read lock, then -- after the
   lock is released -- invoke `cb` once per pair. G_EVAL so a die in the callback
   still frees the buffer; re-throw after cleanup (matches each_in_radius). */
#define EMIT_PAIRS(CALL) do { \
    sph_collect_t col = { NULL, 0, 0 }; \
    int rc; \
    if (h->readonly) { rc = (CALL); }                                              /* frozen: immutable, no lock */ \
    else { sph_rwlock_rdlock(h); rc = (CALL); sph_rwlock_rdunlock(h); } \
    if (rc == SPH_Q_OOM)    { free(col.vals); croak("each pair: out of memory"); } \
    if (rc == SPH_Q_TOOBIG) { free(col.vals); croak(SPH_TOOBIG_MSG, (unsigned)SPH_MAX_QUERY_CELLS); } \
    for (size_t i = 0; i + 1 < col.n; i += 2) { \
        dSP; ENTER; SAVETMPS; PUSHMARK(SP); \
        XPUSHs(sv_2mortal(newSViv((IV)col.vals[i]))); \
        XPUSHs(sv_2mortal(newSViv((IV)col.vals[i+1]))); \
        PUTBACK; \
        call_sv(cb, G_VOID|G_DISCARD|G_EVAL); \
        FREETMPS; LEAVE; \
        if (SvTRUE(ERRSV)) { free(col.vals); croak_sv(ERRSV); } \
    } \
    free(col.vals); \
} while (0)

/* parse optional trailing "wrap => [Wx, Wy(, Wz)]" and "sphere => R" args;
   returns world pointer (or NULL) and sets *sphere if a sphere radius is given */
static const double *sph_parse_opts(pTHX_ SV **sp, int first, int items, double world[3], double *sphere, mode_t *mode, const char *who) {
    const double *wp = NULL;
    if ((items - first) % 2 != 0) croak("%s: odd number of option arguments", who);
    for (int ai = first; ai + 1 < items; ai += 2) {
        const char *key = SvPV_nolen(sp[ai]);
        if (strcmp(key, "wrap") == 0) {
            SV *wv = sp[ai + 1];
            SvGETMAGIC(wv);   /* a tied/overloaded scalar may FETCH to an arrayref */
            if (!SvROK(wv) || SvTYPE(SvRV(wv)) != SVt_PVAV)
                croak("%s: wrap must be an arrayref [Wx, Wy] or [Wx, Wy, Wz]", who);
            AV *av = (AV *)SvRV(wv);
            sv_2mortal(SvREFCNT_inc((SV *)av));   /* pin the arrayref: element magic below cannot free it mid-loop */
            SSize_t n = av_len(av) + 1;
            if (n < 2 || n > 3) croak("%s: wrap needs 2 or 3 extents", who);
            world[0] = world[1] = world[2] = 0.0;
            for (SSize_t i = 0; i < n; i++) { SV **e = av_fetch(av, i, 0); world[(int)i] = e ? SvNV(*e) : 0.0; }
            wp = world;
        } else if (strcmp(key, "sphere") == 0) {
            *sphere = (double)SvNV(sp[ai + 1]);
            if (!(*sphere > 0.0) || !isfinite(*sphere)) croak("%s: sphere radius must be finite and > 0", who);
        } else if (strcmp(key, "mode") == 0) {
            /* opt-in file permission bits for a path-backed create (default 0600);
               ignored by new_memfd (mode == NULL) since a memfd has no path mode */
            if (mode) *mode = (mode_t)SvUV(sp[ai + 1]);
        } else {
            croak("%s: unknown option '%s'", who, key);
        }
    }
    return wp;
}

static int sph_packed_dims(pTHX_ SV *sv, const char *who) {
    if (!sv) return 0;
    NV dims = SvNV(sv);
    if (dims != 2 && dims != 3) croak("%s: dimensions must be 2 or 3", who);
    return (int)dims;
}

static int sph_packed_may_coerce(SV *sv) {
    return SvGMAGICAL(sv) || !SvPOK(sv) || SvUTF8(sv);
}

static const char *sph_packed_bytes(pTHX_ SV *sv, STRLEN *len, int snapshot) {
    const char *p = SvPVbyte(sv, *len);
    /* A later argument's magic can replace an earlier argument's PV. */
    return snapshot ? SvPVX(sv_2mortal(newSVpvn(p, *len))) : p;
}

static size_t sph_packed_count(pTHX_ STRLEN len, size_t stride, const char *arg, const char *who) {
    if (len % stride) croak("%s: %s length must be a multiple of %" UVuf, who, arg, (UV)stride);
    return len / stride;
}

static SV *sph_packed_output(pTHX_ STRLEN len) {
    SV *out = sv_2mortal(newSVpvn("", 0));
    char *p = SvGROW(out, len + 1);
    p[len] = '\0';
    SvCUR_set(out, len);
    return out;
}

MODULE = Data::SpatialHash::Shared  PACKAGE = Data::SpatialHash::Shared

PROTOTYPES: DISABLE

SV *
new(class, path, max_entries, num_buckets, cell_size, ...)
    const char *class
    SV *path
    UV max_entries
    UV num_buckets
    NV cell_size
  PREINIT:
    char errbuf[SPH_ERR_BUFLEN];
    double world[3] = {0,0,0};
    double sphere_radius = 0;
  CODE:
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    if (max_entries > UINT32_MAX || num_buckets > UINT32_MAX)
        croak("Data::SpatialHash::Shared->new: max_entries/num_buckets exceed 2^32");
    mode_t mode = 0600;
    const double *worldp = sph_parse_opts(aTHX_ &ST(0), 5, items, world, &sphere_radius,
                                          &mode, "Data::SpatialHash::Shared->new");
    SpatialHandle *h = sph_create(p, (uint32_t)max_entries, (uint32_t)num_buckets,
                                  (double)cell_size, worldp, sphere_radius, mode, errbuf);
    if (!h) croak("Data::SpatialHash::Shared->new: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_memfd(class, name, max_entries, num_buckets, cell_size, ...)
    const char *class
    const char *name
    UV max_entries
    UV num_buckets
    NV cell_size
  PREINIT:
    char errbuf[SPH_ERR_BUFLEN];
    double world[3] = {0,0,0};
    double sphere_radius = 0;
  CODE:
    if (max_entries > UINT32_MAX || num_buckets > UINT32_MAX)
        croak("Data::SpatialHash::Shared->new_memfd: max_entries/num_buckets exceed 2^32");
    const double *worldp = sph_parse_opts(aTHX_ &ST(0), 5, items, world, &sphere_radius,
                                          NULL, "Data::SpatialHash::Shared->new_memfd");
    SpatialHandle *h = sph_create_memfd(name, (uint32_t)max_entries, (uint32_t)num_buckets,
                                        (double)cell_size, worldp, sphere_radius, errbuf);
    if (!h) croak("Data::SpatialHash::Shared->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[SPH_ERR_BUFLEN];
  CODE:
    SpatialHandle *h = sph_open_fd(fd, errbuf);
    if (!h) croak("Data::SpatialHash::Shared->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_readonly(class, path)
    const char *class
    SV *path
  PREINIT:
    char errbuf[SPH_ERR_BUFLEN];
  CODE:
    /* Open a FROZEN (sealed) file read-only: O_RDONLY + PROT_READ, no lock
       ever.  A sealed file is immutable and no read path writes the mapping,
       so queries take no reader-slot / rwlock traffic and any number of
       processes can share one PROT_READ mapping (same architecture; the
       magic rejects a wrong-endian file). */
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    if (!p) croak("Data::SpatialHash::Shared->new_readonly: path is required");
    SpatialHandle *h = sph_open_readonly(p, errbuf);
    if (!h) croak("Data::SpatialHash::Shared->new_readonly: %s", errbuf);
    class = SvPV_nolen(ST(0));   /* re-read: SvGETMAGIC(path) above can run Perl that reallocs/frees ST(0)'s PV */
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    if (!sv_isobject(self) || !sv_derived_from(self, "Data::SpatialHash::Shared")) return;
    SpatialHandle *h = INT2PTR(SpatialHandle*, SvIV(SvRV(self)));
    if (!h) return;
    sv_setiv(SvRV(self), 0);
    sph_destroy(h);

void
sync(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (!h->readonly && sph_msync(h) != 0) croak("msync: %s", strerror(errno));

void
unlink(self_or_class, ...)
    SV *self_or_class
  CODE:
    const char *p = NULL;
    if (sv_isobject(self_or_class) && sv_derived_from(self_or_class, "Data::SpatialHash::Shared")) {
        SpatialHandle *h = INT2PTR(SpatialHandle*, SvIV(SvRV(self_or_class)));
        if (!h) croak("Attempted to use a destroyed object");
        p = h->path;
    } else {
        if (items < 2) croak("Usage: ...->unlink($path)");
        p = SvPV_nolen(ST(1));
    }
    if (!p) croak("cannot unlink anonymous or memfd object");
    if (unlink(p) != 0 && errno != ENOENT) croak("unlink(%s): %s", p, strerror(errno));

IV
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
    RETVAL = sph_create_eventfd(h);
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
    RETVAL = sph_notify(h);
  OUTPUT:
    RETVAL

SV *
eventfd_consume(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    int64_t n = sph_eventfd_consume(h);
    RETVAL = (n >= 0) ? newSViv((IV)n) : &PL_sv_undef;
  OUTPUT:
    RETVAL

UV
max_entries(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->hdr->max_entries;
  OUTPUT:
    RETVAL

UV
num_buckets(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->hdr->num_buckets;
  OUTPUT:
    RETVAL

NV
cell_size(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->cell_size;
  OUTPUT:
    RETVAL

void
world(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    if (h->wrap) {
        int dims = (h->hdr->world[2] > 0.0) ? 3 : 2;
        EXTEND(SP, dims);
        for (int i = 0; i < dims; i++) PUSHs(sv_2mortal(newSVnv(h->hdr->world[i])));
    }

NV
sphere(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->hdr->sphere_radius;
  OUTPUT:
    RETVAL

UV
count(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = __atomic_load_n(&h->hdr->count, __ATOMIC_ACQUIRE);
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

SV *
insert(self, x, y, ...)
    SV *self
    NV x
    NV y
  PREINIT:
    EXTRACT(self);
    double z, radius;
    int64_t val;
    uint32_t idx;
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->insert: spatial hash is frozen (read-only)");
    /* (x,y,value)=4 2D ; (x,y,z,value)=5 3D ; (x,y,z,value,radius)=6 3D+radius */
    z = 0; radius = 0;
    if (items == 4) { val = (int64_t)SvIV(ST(3)); }
    else if (items == 5) { z = (double)SvNV(ST(3)); val = (int64_t)SvIV(ST(4)); }
    else if (items == 6) { z = (double)SvNV(ST(3)); val = (int64_t)SvIV(ST(4)); radius = (double)SvNV(ST(5)); }
    else croak("insert: expected (x,y,value), (x,y,z,value), or (x,y,z,value,radius)");
    if (radius < 0 || !isfinite(radius)) croak("insert: radius must be a finite number >= 0");
    REEXTRACT(self);
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->insert: spatial hash is frozen (read-only)"); }
    idx = sph_insert_locked(h, x, y, z, val, radius);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
    RETVAL = (idx == SPH_NONE) ? &PL_sv_undef : newSVuv(idx);
  OUTPUT:
    RETVAL

bool
move(self, handle, x, y, ...)
    SV *self
    UV handle
    NV x
    NV y
  PREINIT:
    EXTRACT(self);
    double z;
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->move: spatial hash is frozen (read-only)");
    z = 0;
    if (items == 5) z = (double)SvNV(ST(4));
    else if (items != 4) croak("move: expected (handle,x,y) or (handle,x,y,z)");
    REEXTRACT(self);
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->move: spatial hash is frozen (read-only)"); }
    RETVAL = sph_move_locked(h, sph_idx(handle), x, y, z);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

bool
remove(self, handle)
    SV *self
    UV handle
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->remove: spatial hash is frozen (read-only)");
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->remove: spatial hash is frozen (read-only)"); }
    RETVAL = sph_remove_locked(h, sph_idx(handle));
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

bool
has(self, handle)
    SV *self
    UV handle
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) {
        RETVAL = sph_is_live(h, sph_idx(handle));
    } else {
        sph_rwlock_rdlock(h);
        RETVAL = sph_is_live(h, sph_idx(handle));
        sph_rwlock_rdunlock(h);
    }
  OUTPUT:
    RETVAL

IV
value(self, handle)
    SV *self
    UV handle
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) {
        REQUIRE_LIVE_RO(h, sph_idx(handle));
        RETVAL = (IV)h->entries[sph_idx(handle)].value;
    } else {
        sph_rwlock_rdlock(h);
        REQUIRE_LIVE_RD(h, sph_idx(handle));
        RETVAL = (IV)h->entries[sph_idx(handle)].value;
        sph_rwlock_rdunlock(h);
    }
  OUTPUT:
    RETVAL

void
set_value(self, handle, v)
    SV *self
    UV handle
    IV v
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->set_value: spatial hash is frozen (read-only)");
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->set_value: spatial hash is frozen (read-only)"); }
    REQUIRE_LIVE(h, sph_idx(handle));
    h->entries[sph_idx(handle)].value = (int64_t)v;
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);

void
set_radius(self, handle, radius)
    SV *self
    UV handle
    NV radius
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->set_radius: spatial hash is frozen (read-only)");
    if (radius < 0 || !isfinite(radius)) croak("set_radius: radius must be a finite number >= 0");
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->set_radius: spatial hash is frozen (read-only)"); }
    REQUIRE_LIVE(h, sph_idx(handle));
    h->entries[sph_idx(handle)].radius = (double)radius;
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);

NV
get_radius(self, handle)
    SV *self
    UV handle
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) {
        REQUIRE_LIVE_RO(h, sph_idx(handle));
        RETVAL = h->entries[sph_idx(handle)].radius;
    } else {
        sph_rwlock_rdlock(h);
        REQUIRE_LIVE_RD(h, sph_idx(handle));
        RETVAL = h->entries[sph_idx(handle)].radius;
        sph_rwlock_rdunlock(h);
    }
  OUTPUT:
    RETVAL

IV
move_many(self, rows)
    SV *self
    SV *rows
  PREINIT:
    EXTRACT(self);
    IV moved;
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->move_many: spatial hash is frozen (read-only)");
    SvGETMAGIC(rows);
    if (!SvROK(rows) || SvTYPE(SvRV(rows)) != SVt_PVAV)
        croak("move_many: expected an arrayref of [handle,x,y] or [handle,x,y,z]");
    {
    AV *av = (AV *)SvRV(rows);
    sv_2mortal(SvREFCNT_inc((SV *)av));   /* pin the arrayref: element magic below cannot free it mid-loop */
    SSize_t nr = av_len(av) + 1;
    struct mm_row { uint32_t handle; double x, y, z; int valid; } *R = NULL;
    moved = 0;
    if (nr > 0) { Newxz(R, nr, struct mm_row); SAVEFREEPV(R); }
    /* Phase 1: resolve all user-controlled conversions with NO lock held.
       SvUV/SvNV run get-magic/overload = arbitrary Perl that may die; doing it
       here (lock-free) means a longjmp can't strand the write lock. */
    for (SSize_t i = 0; i < nr; i++) {
        SV **rv = av_fetch(av, i, 0);
        if (rv) SvGETMAGIC(*rv);   /* a tied-array element is a deferred-magic PVLV */
        if (!rv || !SvROK(*rv) || SvTYPE(SvRV(*rv)) != SVt_PVAV) continue;
        AV *row = (AV *)SvRV(*rv);
        SSize_t rl = av_len(row) + 1;
        if (rl != 3 && rl != 4) continue;
        SV **hp = av_fetch(row, 0, 0), **xp = av_fetch(row, 1, 0), **yp = av_fetch(row, 2, 0);
        SV **zp = (rl == 4) ? av_fetch(row, 3, 0) : NULL;
        if (!hp || !xp || !yp) continue;
        R[i].handle = sph_idx(SvUV(*hp));
        R[i].x = SvNV(*xp);
        R[i].y = SvNV(*yp);
        R[i].z = zp ? SvNV(*zp) : 0.0;
        R[i].valid = 1;
    }
    /* Phase 2: pure C under the write lock, using pre-resolved values only. */
    REEXTRACT(self);
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->move_many: spatial hash is frozen (read-only)"); }
    for (SSize_t i = 0; i < nr; i++) {
        if (!R[i].valid) continue;
        if (sph_move_locked(h, R[i].handle, R[i].x, R[i].y, R[i].z)) moved++;
    }
    if (nr > 0) __atomic_fetch_add(&h->hdr->stat_ops, (uint64_t)nr, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
    }
    RETVAL = moved;
  OUTPUT:
    RETVAL

void
insert_many(self, rows)
    SV *self
    SV *rows
  PREINIT:
    EXTRACT(self);
  PPCODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->insert_many: spatial hash is frozen (read-only)");
    SvGETMAGIC(rows);
    if (!SvROK(rows) || SvTYPE(SvRV(rows)) != SVt_PVAV)
        croak("insert_many: expected an arrayref of [x,y,value] or [x,y,value,radius]");
    {
    AV *av = (AV *)SvRV(rows);
    sv_2mortal(SvREFCNT_inc((SV *)av));   /* pin the arrayref: element magic below cannot free it mid-loop */
    SSize_t nr = av_len(av) + 1;
    struct im_row { double x, y, rad; int64_t val; int valid; } *R = NULL;
    uint32_t *ids = NULL;
    EXTEND(SP, nr);
    if (nr > 0) {
        Newxz(R, nr, struct im_row);   SAVEFREEPV(R);
        Newx(ids, nr, uint32_t);       SAVEFREEPV(ids);
    }
    /* Phase 1: resolve all user-controlled conversions with NO lock held.
       SvNV/SvIV run get-magic/overload = arbitrary Perl that may die; doing it
       here (lock-free) means a longjmp can't strand the write lock. */
    for (SSize_t i = 0; i < nr; i++) {
        SV **rv = av_fetch(av, i, 0);
        if (rv) SvGETMAGIC(*rv);   /* a tied-array element is a deferred-magic PVLV */
        if (rv && SvROK(*rv) && SvTYPE(SvRV(*rv)) == SVt_PVAV) {
            AV *row = (AV *)SvRV(*rv);
            SSize_t rl = av_len(row) + 1;
            if (rl == 3 || rl == 4) {
                SV **xp = av_fetch(row, 0, 0), **yp = av_fetch(row, 1, 0), **vp = av_fetch(row, 2, 0);
                SV **rp = (rl == 4) ? av_fetch(row, 3, 0) : NULL;
                if (xp && yp && vp) {
                    double rad = rp ? SvNV(*rp) : 0.0;
                    /* a row with a bad radius yields an undef handle, like other
                       malformed rows */
                    if (rad >= 0 && isfinite(rad)) {
                        R[i].x = SvNV(*xp);
                        R[i].y = SvNV(*yp);
                        R[i].val = (int64_t)SvIV(*vp);
                        R[i].rad = rad;
                        R[i].valid = 1;
                    }
                }
            }
        }
    }
    /* Phase 2: pure C under the write lock into a C result buffer. */
    REEXTRACT(self);
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->insert_many: spatial hash is frozen (read-only)"); }
    for (SSize_t i = 0; i < nr; i++)
        ids[i] = R[i].valid
            ? sph_insert_locked(h, R[i].x, R[i].y, 0.0, R[i].val, R[i].rad)
            : SPH_NONE;
    if (nr > 0) __atomic_fetch_add(&h->hdr->stat_ops, (uint64_t)nr, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
    /* Phase 3: build result SVs after the lock is released. */
    for (SSize_t i = 0; i < nr; i++)
        PUSHs(ids[i] == SPH_NONE ? &PL_sv_undef : sv_2mortal(newSVuv(ids[i])));
    }

SV *
insert_packed(self, ids, coords, radii = NULL, dims = NULL)
    SV *self
    SV *ids
    SV *coords
    SV *radii
    SV *dims
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->insert_packed: spatial hash is frozen (read-only)");
    int nd = sph_packed_dims(aTHX_ dims, "insert_packed");
    STRLEN id_len, coord_len, rad_len = 0;
    int snapshot = sph_packed_may_coerce(ids) || sph_packed_may_coerce(coords)
        || (radii && (SvGMAGICAL(radii) || (SvOK(radii) && sph_packed_may_coerce(radii))));
    const char *values = sph_packed_bytes(aTHX_ ids, &id_len, snapshot);
    const char *points = sph_packed_bytes(aTHX_ coords, &coord_len, snapshot);
    if (radii && SvGMAGICAL(radii)) radii = sv_2mortal(newSVsv(radii));
    const char *rr = radii && SvOK(radii) ? SvPVbyte(radii, rad_len) : NULL;
    REEXTRACT(self);
    if (!nd) nd = h->wrap_cells[2] ? 3 : 2;
    size_t stride = nd * sizeof(double);
    size_t nr = sph_packed_count(aTHX_ coord_len, stride, "coords", "insert_packed");
    if (sph_packed_count(aTHX_ id_len, sizeof(int64_t), "ids", "insert_packed") != nr)
        croak("insert_packed: ids and coords counts must match");
    if (rr && sph_packed_count(aTHX_ rad_len, sizeof(double), "radii", "insert_packed") != nr)
        croak("insert_packed: radii and coords counts must match");
    SV *result = sph_packed_output(aTHX_ nr * sizeof(uint32_t));
    char *out = SvPVX(result);
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->insert_packed: spatial hash is frozen (read-only)"); }
    for (size_t i = 0; i < nr; i++) {
        double radius = 0.0;
        if (rr) memcpy(&radius, rr + i * sizeof(radius), sizeof(radius));
        uint32_t idx = SPH_NONE;
        if (radius >= 0 && isfinite(radius)) {
            double c[3] = {0, 0, 0};
            int64_t value;
            memcpy(c, points + i * stride, stride);
            memcpy(&value, values + i * sizeof(value), sizeof(value));
            idx = sph_insert_locked(h, c[0], c[1], c[2], value, radius);
        }
        memcpy(out + i * sizeof(idx), &idx, sizeof(idx));
    }
    if (nr > 0) __atomic_fetch_add(&h->hdr->stat_ops, (uint64_t)nr, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
    RETVAL = SvREFCNT_inc(result);
  OUTPUT:
    RETVAL

SV *
move_packed(self, handles, coords, dims = NULL)
    SV *self
    SV *handles
    SV *coords
    SV *dims
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->move_packed: spatial hash is frozen (read-only)");
    int nd = sph_packed_dims(aTHX_ dims, "move_packed");
    STRLEN handle_len, coord_len;
    int snapshot = sph_packed_may_coerce(handles) || sph_packed_may_coerce(coords);
    const char *indices = sph_packed_bytes(aTHX_ handles, &handle_len, snapshot);
    const char *points = SvPVbyte(coords, coord_len);
    REEXTRACT(self);
    if (!nd) nd = h->wrap_cells[2] ? 3 : 2;
    size_t stride = nd * sizeof(double);
    size_t nr = sph_packed_count(aTHX_ coord_len, stride, "coords", "move_packed");
    if (sph_packed_count(aTHX_ handle_len, sizeof(uint32_t), "handles", "move_packed") != nr)
        croak("move_packed: handles and coords counts must match");
    SV *result = sph_packed_output(aTHX_ nr);
    char *out = SvPVX(result);
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->move_packed: spatial hash is frozen (read-only)"); }
    for (size_t i = 0; i < nr; i++) {
        double c[3] = {0, 0, 0};
        uint32_t idx;
        memcpy(c, points + i * stride, stride);
        memcpy(&idx, indices + i * sizeof(idx), sizeof(idx));
        out[i] = sph_move_locked(h, idx, c[0], c[1], c[2]);
    }
    if (nr > 0) __atomic_fetch_add(&h->hdr->stat_ops, (uint64_t)nr, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
    RETVAL = SvREFCNT_inc(result);
  OUTPUT:
    RETVAL

void
position(self, handle)
    SV *self
    UV handle
  PREINIT:
    EXTRACT(self);
    double px, py, pz;
  PPCODE:
    if (h->readonly) {
        REQUIRE_LIVE_RO(h, sph_idx(handle));
        px = h->entries[sph_idx(handle)].pos[0];
        py = h->entries[sph_idx(handle)].pos[1];
        pz = h->entries[sph_idx(handle)].pos[2];
    } else {
        sph_rwlock_rdlock(h);
        REQUIRE_LIVE_RD(h, sph_idx(handle));
        px = h->entries[sph_idx(handle)].pos[0];
        py = h->entries[sph_idx(handle)].pos[1];
        pz = h->entries[sph_idx(handle)].pos[2];
        sph_rwlock_rdunlock(h);
    }
    EXTEND(SP, 3);
    PUSHs(sv_2mortal(newSVnv(px)));
    PUSHs(sv_2mortal(newSVnv(py)));
    PUSHs(sv_2mortal(newSVnv(pz)));

void
query_cell(self, x, y, ...)
    SV *self
    NV x
    NV y
  PREINIT:
    EXTRACT(self);
  PPCODE:
    if (items != 3 && items != 4) croak("query_cell: (x,y) or (x,y,z)");
    int dims = (items == 4) ? 3 : 2;
    double p[3] = { x, y, dims==3 ? (double)SvNV(ST(3)) : 0 };
    REEXTRACT(self);
    EMIT_QUERY(sph_query_cell(h, p, dims, &col));

void
query_aabb(self, ...)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    double lo[3], hi[3]; int dims;
    if (items == 5) { dims = 2;
        lo[0]=SvNV(ST(1)); lo[1]=SvNV(ST(2)); hi[0]=SvNV(ST(3)); hi[1]=SvNV(ST(4)); lo[2]=hi[2]=0;
    } else if (items == 7) { dims = 3;
        lo[0]=SvNV(ST(1)); lo[1]=SvNV(ST(2)); lo[2]=SvNV(ST(3));
        hi[0]=SvNV(ST(4)); hi[1]=SvNV(ST(5)); hi[2]=SvNV(ST(6));
    } else croak("query_aabb: (x0,y0,x1,y1) or (x0,y0,z0,x1,y1,z1)");
    REEXTRACT(self);
    EMIT_QUERY(sph_query_aabb(h, lo, hi, dims, &col));

void
query_radius(self, ...)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    double c[3] = {0,0,0}, r; int dims;
    if (items == 4) { dims = 2; c[0]=SvNV(ST(1)); c[1]=SvNV(ST(2)); r=SvNV(ST(3)); }
    else if (items == 5) { dims = 3; c[0]=SvNV(ST(1)); c[1]=SvNV(ST(2)); c[2]=SvNV(ST(3)); r=SvNV(ST(4)); }
    else croak("query_radius: (x,y,r) or (x,y,z,r)");
    if (r < 0 || !isfinite(r)) croak("query_radius: r must be a finite number >= 0");
    REEXTRACT(self);
    EMIT_QUERY(sph_query_radius(h, c, r, dims, &col));

# Batched broad-phase: N radius queries under ONE read lock. Returns an arrayref of
# id-list arrayrefs, one per query in input order (each == [query_radius(@$q)]). A
# malformed row (not a 3/4-elem arrayref, or a negative/non-finite r) yields an empty
# list for that slot -- can't croak under the lock, mirrors insert_many. OOM/TOOBIG
# from any query croak after freeing the partial result tree.
SV *
query_radius_many(self, queries)
    SV *self
    SV *queries
  PREINIT:
    EXTRACT(self);
  CODE:
    SvGETMAGIC(queries);
    if (!SvROK(queries) || SvTYPE(SvRV(queries)) != SVt_PVAV)
        croak("query_radius_many: expected an arrayref of [x,y,r] or [x,y,z,r]");
    {
    AV *qav = (AV *)SvRV(queries);
    sv_2mortal(SvREFCNT_inc((SV *)qav));   /* pin the arrayref: element magic below cannot free it mid-loop */
    SSize_t nq = av_len(qav) + 1;
    int err = 0;                                  /* 0 ok, 1 OOM, 2 TOOBIG */
    struct qr_row { double c[3]; double r; int dims; } *Q = NULL;
    if (nq > 0) { Newxz(Q, nq, struct qr_row); SAVEFREEPV(Q); }
    /* Phase 1: resolve all user-controlled conversions with NO lock held.
       SvNV runs get-magic/overload = arbitrary Perl that may die; doing it here
       (lock-free) means a longjmp can't strand the read lock. dims stays 0 for a
       malformed query -> an empty result slot. */
    for (SSize_t i = 0; i < nq; i++) {
        SV **qp = av_fetch(qav, i, 0);
        if (qp) SvGETMAGIC(*qp);   /* a tied-array element is a deferred-magic PVLV */
        if (qp && SvROK(*qp) && SvTYPE(SvRV(*qp)) == SVt_PVAV) {
            AV *q = (AV *)SvRV(*qp);
            SSize_t ql = av_len(q) + 1;
            double c[3] = {0,0,0}, r = 0; int dims = 0;
            if (ql == 3) {
                SV **x=av_fetch(q,0,0), **y=av_fetch(q,1,0), **rr=av_fetch(q,2,0);
                if (x && y && rr) { dims=2; c[0]=SvNV(*x); c[1]=SvNV(*y); r=SvNV(*rr); }
            } else if (ql == 4) {
                SV **x=av_fetch(q,0,0), **y=av_fetch(q,1,0), **z=av_fetch(q,2,0), **rr=av_fetch(q,3,0);
                if (x && y && z && rr) { dims=3; c[0]=SvNV(*x); c[1]=SvNV(*y); c[2]=SvNV(*z); r=SvNV(*rr); }
            }
            if (dims && r >= 0 && isfinite(r)) {
                Q[i].c[0]=c[0]; Q[i].c[1]=c[1]; Q[i].c[2]=c[2]; Q[i].r=r; Q[i].dims=dims;
            }
        }
    }
    /* Phase 2: run the queries under one read lock, collecting raw ids into C
       buffers only.  Building the Perl result tree here (newAV/newSViv/av_push)
       could hit an allocation failure -> Perl longjmps out with the read lock
       still held, permanently stranding this process's rdepth (a later writer
       then hangs forever draining it).  So we defer ALL SV building to Phase 3,
       after rdunlock -- matching EMIT_QUERY and every sibling query method. */
    sph_collect_t *R = NULL;
    if (nq > 0) { Newxz(R, nq, sph_collect_t); SAVEFREEPV(R); }
    REEXTRACT(self);
    if (!h->readonly) sph_rwlock_rdlock(h);        /* one lock for the whole batch (frozen: immutable, no lock) */
    for (SSize_t i = 0; i < nq && !err; i++) {
        if (Q[i].dims) {
            sph_collect_t col = { NULL, 0, 0 };
            int rc = sph_query_radius(h, Q[i].c, Q[i].r, Q[i].dims, &col);
            if (rc == SPH_Q_OOM)         { free(col.vals); err = 1; }
            else if (rc == SPH_Q_TOOBIG) { free(col.vals); err = 2; }
            else R[i] = col;                       /* transfer ownership of col.vals */
        }
    }
    if (!h->readonly) sph_rwlock_rdunlock(h);
    if (err) {
        for (SSize_t i = 0; i < nq; i++) free(R[i].vals);   /* free what Phase 2 collected */
        if (err == 1) croak("query_radius_many: out of memory");
        croak(SPH_TOOBIG_MSG, (unsigned)SPH_MAX_QUERY_CELLS);
    }
    /* Phase 3: build the Perl result tree with NO lock held. */
    AV *out = newAV();
    if (nq > 0) av_extend(out, nq - 1);
    for (SSize_t i = 0; i < nq; i++) {
        AV *res = newAV();
        if (R[i].n) {
            av_extend(res, (SSize_t)R[i].n - 1);
            for (size_t k = 0; k < R[i].n; k++) av_push(res, newSViv((IV)R[i].vals[k]));
        }
        free(R[i].vals);                           /* malloc'd by sph_query_radius */
        av_push(out, newRV_noinc((SV *)res));      /* out owns res */
    }
    RETVAL = newRV_noinc((SV *)out);
    }
  OUTPUT:
    RETVAL

void
query_radius_packed(self, coords, radius, dims = NULL)
    SV *self
    SV *coords
    SV *radius
    SV *dims
  ALIAS:
    query_radius_packed_radii = 1
  PREINIT:
    EXTRACT(self);
  PPCODE:
    const char *who = ix ? "query_radius_packed_radii" : "query_radius_packed";
    int nd = sph_packed_dims(aTHX_ dims, who);
    double r = ix ? 0.0 : (double)SvNV(radius);
    if (r < 0 || !isfinite(r)) croak("%s: r must be a finite number >= 0", who);
    STRLEN coord_len, rad_len = 0;
    int snapshot = ix && (sph_packed_may_coerce(coords) || sph_packed_may_coerce(radius));
    const char *points = sph_packed_bytes(aTHX_ coords, &coord_len, snapshot);
    const char *rr = ix ? SvPVbyte(radius, rad_len) : NULL;
    REEXTRACT(self);
    if (!nd) nd = h->wrap_cells[2] ? 3 : 2;
    size_t stride = nd * sizeof(double);
    size_t nq = sph_packed_count(aTHX_ coord_len, stride, "coords", who);
    if (rr && sph_packed_count(aTHX_ rad_len, sizeof(double), "radii", who) != nq)
        croak("%s: radii and coords counts must match", who);
    SV *counts = sph_packed_output(aTHX_ nq * sizeof(uint64_t));
    char *out = SvPVX(counts);
    sph_collect_t col = { NULL, 0, 0 };
    int rc = SPH_Q_OK;
    if (!h->readonly) sph_rwlock_rdlock(h);
    for (size_t i = 0; i < nq && rc == SPH_Q_OK; i++) {
        size_t start = col.n;
        if (rr) memcpy(&r, rr + i * sizeof(r), sizeof(r));
        if (r >= 0 && isfinite(r)) {
            double c[3] = {0, 0, 0};
            memcpy(c, points + i * stride, stride);
            rc = sph_query_radius(h, c, r, nd, &col);
        }
        uint64_t count = col.n - start;
        memcpy(out + i * sizeof(count), &count, sizeof(count));
    }
    if (!h->readonly) sph_rwlock_rdunlock(h);
    ENTER;
    if (col.vals) SAVEDESTRUCTOR(free, col.vals);
    if (rc == SPH_Q_OOM) croak("%s: out of memory", who);
    if (rc == SPH_Q_TOOBIG) croak(SPH_TOOBIG_MSG, (unsigned)SPH_MAX_QUERY_CELLS);
    SV *values = sv_2mortal(newSVpvn(col.vals ? (const char *)col.vals : "", col.n * sizeof(*col.vals)));
    LEAVE;
    SPAGAIN;
    SP -= items;
    EXTEND(SP, 2);
    PUSHs(counts);
    PUSHs(values);

SV *
insert_geo(self, lat, lon, alt, value)
    SV *self
    NV lat
    NV lon
    NV alt
    IV value
  PREINIT:
    EXTRACT(self);
    double xyz[3];
    uint32_t idx;
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->insert_geo: spatial hash is frozen (read-only)");
    if (!(h->hdr->sphere_radius > 0.0)) croak("insert_geo: map was not created with sphere => R");
    sph_geo_to_xyz(h->hdr->sphere_radius, lat, lon, alt, xyz);
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->insert_geo: spatial hash is frozen (read-only)"); }
    idx = sph_insert_locked(h, xyz[0], xyz[1], xyz[2], (int64_t)value, 0.0);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
    RETVAL = (idx == SPH_NONE) ? &PL_sv_undef : newSVuv(idx);
  OUTPUT:
    RETVAL

bool
move_geo(self, handle, lat, lon, alt)
    SV *self
    UV handle
    NV lat
    NV lon
    NV alt
  PREINIT:
    EXTRACT(self);
    double xyz[3];
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->move_geo: spatial hash is frozen (read-only)");
    if (!(h->hdr->sphere_radius > 0.0)) croak("move_geo: map was not created with sphere => R");
    sph_geo_to_xyz(h->hdr->sphere_radius, lat, lon, alt, xyz);
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->move_geo: spatial hash is frozen (read-only)"); }
    RETVAL = sph_move_locked(h, sph_idx(handle), xyz[0], xyz[1], xyz[2]);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

void
position_geo(self, handle)
    SV *self
    UV handle
  PREINIT:
    EXTRACT(self);
    double p[3], lat, lon, alt;
  PPCODE:
    if (!(h->hdr->sphere_radius > 0.0)) croak("position_geo: map was not created with sphere => R");
    if (h->readonly) {
        REQUIRE_LIVE_RO(h, sph_idx(handle));
        p[0] = h->entries[sph_idx(handle)].pos[0];
        p[1] = h->entries[sph_idx(handle)].pos[1];
        p[2] = h->entries[sph_idx(handle)].pos[2];
    } else {
        sph_rwlock_rdlock(h);
        REQUIRE_LIVE_RD(h, sph_idx(handle));
        p[0] = h->entries[sph_idx(handle)].pos[0];
        p[1] = h->entries[sph_idx(handle)].pos[1];
        p[2] = h->entries[sph_idx(handle)].pos[2];
        sph_rwlock_rdunlock(h);
    }
    sph_geo_of_xyz(h->hdr->sphere_radius, p, &lat, &lon, &alt);
    EXTEND(SP, 3);
    PUSHs(sv_2mortal(newSVnv(lat)));
    PUSHs(sv_2mortal(newSVnv(lon)));
    PUSHs(sv_2mortal(newSVnv(alt)));

void
query_geo_radius(self, lat, lon, alt, dist)
    SV *self
    NV lat
    NV lon
    NV alt
    NV dist
  PREINIT:
    EXTRACT(self);
    double c[3];
  PPCODE:
    if (!(h->hdr->sphere_radius > 0.0)) croak("query_geo_radius: map was not created with sphere => R");
    if (dist < 0 || !isfinite(dist)) croak("query_geo_radius: dist must be a finite number >= 0");
    sph_geo_to_xyz(h->hdr->sphere_radius, lat, lon, alt, c);
    EMIT_QUERY(sph_query_radius(h, c, (double)dist, 3, &col));

UV
cube_cell(self, x, y, z, level)
    SV *self
    NV x
    NV y
    NV z
    IV level
  PREINIT:
    EXTRACT(self);
    double dir[3];
  CODE:
    (void)h;
    if (level < 0 || level > SPH_CUBE_MAX_LEVEL) croak("cube_cell: level must be in 0..%d", SPH_CUBE_MAX_LEVEL);
    dir[0] = x; dir[1] = y; dir[2] = z;
    RETVAL = (UV)sph_cube_cell(dir, (int)level);
  OUTPUT:
    RETVAL

UV
cube_cell_geo(self, lat, lon, level)
    SV *self
    NV lat
    NV lon
    IV level
  PREINIT:
    EXTRACT(self);
    double dir[3];
  CODE:
    (void)h;
    if (level < 0 || level > SPH_CUBE_MAX_LEVEL) croak("cube_cell_geo: level must be in 0..%d", SPH_CUBE_MAX_LEVEL);
    sph_geo_to_xyz(1.0, lat, lon, 0.0, dir);   /* unit direction */
    RETVAL = (UV)sph_cube_cell(dir, (int)level);
  OUTPUT:
    RETVAL

IV
cube_level(self, cell)
    SV *self
    UV cell
  PREINIT:
    EXTRACT(self);
  CODE:
    (void)h;
    if (!sph_cube_valid((uint64_t)cell)) croak("cube_level: not a valid cube cell id");
    RETVAL = (IV)sph_cube_level((uint64_t)cell);
  OUTPUT:
    RETVAL

void
cube_center(self, cell)
    SV *self
    UV cell
  PREINIT:
    EXTRACT(self);
    double d[3];
  PPCODE:
    (void)h;
    if (!sph_cube_valid((uint64_t)cell)) croak("cube_center: not a valid cube cell id");
    sph_cube_center((uint64_t)cell, d);
    EXTEND(SP, 3);
    PUSHs(sv_2mortal(newSVnv(d[0])));
    PUSHs(sv_2mortal(newSVnv(d[1])));
    PUSHs(sv_2mortal(newSVnv(d[2])));

void
cube_center_geo(self, cell)
    SV *self
    UV cell
  PREINIT:
    EXTRACT(self);
    double d[3], lat, lon, alt;
  PPCODE:
    (void)h;
    if (!sph_cube_valid((uint64_t)cell)) croak("cube_center_geo: not a valid cube cell id");
    sph_cube_center((uint64_t)cell, d);
    sph_geo_of_xyz(1.0, d, &lat, &lon, &alt);
    EXTEND(SP, 2);
    PUSHs(sv_2mortal(newSVnv(lat)));
    PUSHs(sv_2mortal(newSVnv(lon)));

SV *
cube_parent(self, cell)
    SV *self
    UV cell
  PREINIT:
    EXTRACT(self);
    uint64_t p;
  CODE:
    (void)h;
    if (!sph_cube_valid((uint64_t)cell)) croak("cube_parent: not a valid cube cell id");
    RETVAL = sph_cube_parent((uint64_t)cell, &p) ? newSVuv((UV)p) : &PL_sv_undef;
  OUTPUT:
    RETVAL

void
cube_children(self, cell)
    SV *self
    UV cell
  PREINIT:
    EXTRACT(self);
    uint64_t kids[4];
  PPCODE:
    (void)h;
    if (!sph_cube_valid((uint64_t)cell)) croak("cube_children: not a valid cube cell id");
    if (sph_cube_children((uint64_t)cell, kids)) {
        EXTEND(SP, 4);
        for (int k = 0; k < 4; k++) PUSHs(sv_2mortal(newSVuv((UV)kids[k])));
    }

void
cube_neighbors(self, cell)
    SV *self
    UV cell
  PREINIT:
    EXTRACT(self);
    uint64_t nb[4];
  PPCODE:
    (void)h;
    if (!sph_cube_valid((uint64_t)cell)) croak("cube_neighbors: not a valid cube cell id");
    sph_cube_neighbors((uint64_t)cell, nb);
    EXTEND(SP, 4);
    for (int k = 0; k < 4; k++) PUSHs(sv_2mortal(newSVuv((UV)nb[k])));

void query_knn(self, ...)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    double c[3] = {0,0,0}; uint32_t k; int dims; IV kiv;
    if (items == 4) { dims = 2; c[0]=SvNV(ST(1)); c[1]=SvNV(ST(2)); kiv=SvIV(ST(3)); }
    else if (items == 5) { dims = 3; c[0]=SvNV(ST(1)); c[1]=SvNV(ST(2)); c[2]=SvNV(ST(3)); kiv=SvIV(ST(4)); }
    else croak("query_knn: (x,y,k) or (x,y,z,k)");
    if (kiv < 1) croak("query_knn: k must be >= 1");   /* SvIV so a negative k is caught (SvUV would wrap it to a huge k) */
    k = kiv > (IV)UINT32_MAX ? UINT32_MAX : (uint32_t)kiv;   /* clamp an absurd k; knn caps at count anyway */
    REEXTRACT(self);
    EMIT_QUERY(sph_query_knn(h, c, k, dims, &col));

void each_in_radius(self, ...)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    /* items: self,x,y,r,cb (5)=2D ; self,x,y,z,r,cb (6)=3D. cb is last. */
    double c[3] = {0,0,0}, r; int dims; SV *cb;
    if (items == 5) { dims=2; c[0]=SvNV(ST(1)); c[1]=SvNV(ST(2)); r=SvNV(ST(3)); cb=ST(4); }
    else if (items == 6) { dims=3; c[0]=SvNV(ST(1)); c[1]=SvNV(ST(2)); c[2]=SvNV(ST(3)); r=SvNV(ST(4)); cb=ST(5); }
    else croak("each_in_radius: (x,y,r,cb) or (x,y,z,r,cb)");
    SvGETMAGIC(cb);   /* a tied/overloaded scalar may FETCH to a coderef */
    if (!SvROK(cb) || SvTYPE(SvRV(cb)) != SVt_PVCV) croak("each_in_radius: last arg must be a coderef");
    if (r < 0 || !isfinite(r)) croak("each_in_radius: r must be a finite number >= 0");
    /* snapshot under lock (frozen: immutable, no lock) */
    sph_collect_t col = { NULL, 0, 0 };
    REEXTRACT(self);
    int rc;
    if (h->readonly) { rc = sph_query_radius(h, c, r, dims, &col); }
    else { sph_rwlock_rdlock(h); rc = sph_query_radius(h, c, r, dims, &col); sph_rwlock_rdunlock(h); }
    if (rc == SPH_Q_OOM)    { free(col.vals); croak("each_in_radius: out of memory"); }
    if (rc == SPH_Q_TOOBIG) { free(col.vals); croak(SPH_TOOBIG_MSG, (unsigned)SPH_MAX_QUERY_CELLS); }
    /* invoke callback per value AFTER releasing the lock; G_EVAL so a die in
     * the callback does not skip free(col.vals) -- re-throw after cleanup. */
    for (size_t i = 0; i < col.n; i++) {
        dSP; ENTER; SAVETMPS; PUSHMARK(SP);
        XPUSHs(sv_2mortal(newSViv((IV)col.vals[i])));
        PUTBACK;
        call_sv(cb, G_VOID|G_DISCARD|G_EVAL);
        FREETMPS; LEAVE;
        if (SvTRUE(ERRSV)) { free(col.vals); croak_sv(ERRSV); }
    }
    free(col.vals);

void
each_pair_within(self, max_r, cb)
    SV *self
    NV max_r
    SV *cb
  PREINIT:
    EXTRACT(self);
  PPCODE:
    SvGETMAGIC(cb);   /* a tied/overloaded scalar may FETCH to a coderef */
    if (!SvROK(cb) || SvTYPE(SvRV(cb)) != SVt_PVCV) croak("each_pair_within: last arg must be a coderef");
    if (max_r < 0 || !isfinite(max_r)) croak("each_pair_within: max_r must be a finite number >= 0");
    REEXTRACT(self);
    EMIT_PAIRS(sph_pairs(h, (double)max_r, sph_pair_to_collect, &col));

void
each_colliding_pair(self, cb)
    SV *self
    SV *cb
  PREINIT:
    EXTRACT(self);
  PPCODE:
    SvGETMAGIC(cb);   /* a tied/overloaded scalar may FETCH to a coderef */
    if (!SvROK(cb) || SvTYPE(SvRV(cb)) != SVt_PVCV) croak("each_colliding_pair: arg must be a coderef");
    REEXTRACT(self);
    EMIT_PAIRS(sph_pairs(h, -1.0, sph_pair_to_collect, &col));

void clear(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->clear: spatial hash is frozen (read-only)");
    sph_rwlock_wrlock(h);
    if (h->hdr->sealed) { sph_rwlock_wrunlock(h); croak("Data::SpatialHash::Shared->clear: spatial hash is frozen (read-only)"); }
    sph_clear_locked(h);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    sph_rwlock_wrunlock(h);

void
freeze(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::SpatialHash::Shared->freeze: cannot freeze a read-only handle");
    if (sph_freeze(h) != 0) croak("Data::SpatialHash::Shared->freeze: msync: %s", strerror(errno));
    h->readonly = 1;   /* this handle now rejects mutation too (the file is sealed) */

UV
frozen(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->hdr->sealed ? 1 : 0;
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

SV *stats(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    uint32_t occ, mx, mxcell, cnt, me, nb;
    if (h->readonly) {                     /* frozen: immutable, no lock */
        sph_chain_stats(h, &occ, &mx, &mxcell);
        cnt = h->hdr->count; me = h->hdr->max_entries; nb = h->hdr->num_buckets;
    } else {
        sph_rwlock_rdlock(h);
        sph_chain_stats(h, &occ, &mx, &mxcell);
        cnt = h->hdr->count; me = h->hdr->max_entries; nb = h->hdr->num_buckets;
        sph_rwlock_rdunlock(h);
    }
    HV *hv = newHV();
    hv_store(hv, "count", 5, newSVuv(cnt), 0);
    hv_store(hv, "max_entries", 11, newSVuv(me), 0);
    hv_store(hv, "num_buckets", 11, newSVuv(nb), 0);
    hv_store(hv, "cell_size", 9, newSVnv(h->cell_size), 0);
    hv_store(hv, "free_slots", 10, newSVuv(me - cnt), 0);
    hv_store(hv, "occupied_buckets", 16, newSVuv(occ), 0);
    hv_store(hv, "max_chain", 9, newSVuv(mx), 0);
    hv_store(hv, "max_cell", 8, newSVuv(mxcell), 0);
    hv_store(hv, "load_factor", 11, newSVnv(nb ? (double)cnt / nb : 0), 0);
    hv_store(hv, "ops", 3, newSVuv((UV)__atomic_load_n(&h->hdr->stat_ops, __ATOMIC_RELAXED)), 0);
    hv_store(hv, "mmap_size", 9, newSVuv((UV)h->mmap_size), 0);
    hv_store(hv, "frozen", 6, newSVuv(h->hdr->sealed ? 1 : 0), 0);
    hv_store(hv, "readonly", 8, newSVuv(h->readonly ? 1 : 0), 0);
    RETVAL = newRV_noinc((SV *)hv);
  OUTPUT: RETVAL
