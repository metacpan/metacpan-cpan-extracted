#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include <math.h>
#include "ddsketch.h"

/* The referent of a sketch object, or NULL; runs get-magic on sv exactly once. */
static SV *sketch_object(pTHX_ SV *sv) {
    SvGETMAGIC(sv);
    if (!SvROK(sv) || !SvOBJECT(SvRV(sv))) return NULL;
    SV *ref = SvGMAGICAL(sv) ? sv_2mortal(newRV_inc(SvRV(sv))) : sv;
    return sv_derived_from(ref, "Data::DDSketch::Shared") ? SvRV(ref) : NULL;
}

#define EXTRACT(sv) \
    SV *sketch_sv = sketch_object(aTHX_ sv); \
    if (!sketch_sv) croak("Expected a Data::DDSketch::Shared object"); \
    DdHandle *h = INT2PTR(DdHandle*, SvIV(sketch_sv)); \
    if (!h) croak("Attempted to use a destroyed Data::DDSketch::Shared object"); \
    DdHandle *h0 = h; PERL_UNUSED_VAR(h0); \
    sv_2mortal(SvREFCNT_inc(sketch_sv))   /* pin the referent so a reentrant DESTROY (from overload/tie on an arg) can't free the handle mid-method */

/* The pin above only blocks REFCOUNT-driven destruction. Perl run from argument
 * magic can still call $obj->DESTROY explicitly, which frees the handle and
 * zeroes the IV, leaving the local `h` dangling. Re-read it wherever such magic
 * can intervene before `h` is used. Sources of that magic here: SvGETMAGIC on an
 * argument, av_len on a TIED array (AvFILL -> mg_size -> FETCHSIZE), element
 * fetches, and sketch_object on another argument.
 * The same Perl can also REPLACE the invocant ($obj = 42 mutates ST(0), because
 * Perl passes aliases), hence the SvROK re-check before SvRV. */
#define REEXTRACT(sv) \
    if (!SvROK(sv)) \
        croak("Data::DDSketch::Shared object was replaced during the call"); \
    h = INT2PTR(DdHandle*, SvIV(SvRV(sv))); \
    if (h != h0) croak("Data::DDSketch::Shared object replaced or destroyed during the call")

#define MAKE_OBJ(class, handle) \
    SV *obj = newSViv(PTR2IV(handle)); \
    SV *ref = newRV_noinc(obj); \
    sv_bless(ref, gv_stashpv(class, GV_ADD)); \
    RETVAL = ref

/* Re-read the class-name PV immediately before blessing the new object.
 * `class` is captured by the typemap in the INPUT section; a tied/overloaded
 * later constructor argument can run get-magic that reallocs or frees ST(0)'s
 * PV, dangling that pointer before it is used to bless.  Same fix as
 * Data::CuckooFilter::Shared already carries. */
#define REREAD_CLASS() \
    class = SvPV_nomg_nolen(ST(0))

typedef struct {
    double alpha, window;
    UV num_buckets;
    uint32_t time_buckets;
    mode_t mode;
} DdOptions;

static int window_option(pTHX_ SV *arg) {
    if (!SvPOK(arg)) return 0;
    STRLEN len;
    const char *name = SvPV_nomg_const(arg, len);
    if (len == 6 && memEQ(name, "window", 6)) return 1;
    if (len == 7 && memEQ(name, "buckets", 7)) return 2;
    return 0;
}

static DdOptions constructor_options(pTHX_ I32 start, I32 end, int file, const char *method) {
    DdOptions opt = { .alpha = 0.01, .num_buckets = 2048, .mode = 0600 };
    int positional = 0, seen = 0;
    for (I32 i = start; i < end; i++) {
        SV *arg = PL_stack_base[i];
        SvGETMAGIC(arg);
        int option = window_option(aTHX_ arg);
        if (!option && !seen && positional < (file ? 3 : 2)) {
            switch (positional++) {
                case 0: opt.alpha = SvNV_nomg(arg); break;
                case 1: opt.num_buckets = SvUV_nomg(arg); break;
                case 2: if (SvOK(arg)) opt.mode = (mode_t)SvUV_nomg(arg); break;
            }
            continue;
        }
        if (!option || (seen & option) || ++i == end)
            croak("Data::DDSketch::Shared->%s: expected unique window and buckets options", method);
        seen |= option;
        arg = PL_stack_base[i];
        SvGETMAGIC(arg);
        if (!looks_like_number(arg))
            croak("Data::DDSketch::Shared->%s: window and buckets must be numeric", method);
        double v = SvNV_nomg(arg);
        if (option == 1) {
            if (!isfinite(v) || v <= 0.0)
                croak("Data::DDSketch::Shared->%s: window must be positive and finite", method);
            opt.window = v;
        } else {
            if (!(v >= 1.0 && v <= UINT32_MAX && v == floor(v)))
                croak("Data::DDSketch::Shared->%s: buckets must be a positive integer up to 2^32-1", method);
            opt.time_buckets = (uint32_t)v;
        }
    }
    if (seen && seen != 3)
        croak("Data::DDSketch::Shared->%s: window and buckets must be supplied together", method);
    return opt;
}

static double timestamp(pTHX_ SV *time, const char *method) {
    SvGETMAGIC(time);
    if (!SvOK(time)) return -1.0;
    if (SvROK(time)) {
        time = SvAMAGIC(time) ? AMG_CALLunary(time, numer_amg) : NULL;
        if (time) SvGETMAGIC(time);
    }
    if (!time || SvROK(time) || !looks_like_number(time))
        croak("Data::DDSketch::Shared->%s: time must be nonnegative and finite", method);
    double now = SvNV_nomg(time);
    if (!isfinite(now) || now < 0.0)
        croak("Data::DDSketch::Shared->%s: time must be nonnegative and finite", method);
    return now;
}

static uint64_t read_epoch(pTHX_ DdHandle *h, double now, const char *method, int *locked) {
    *locked = !h->readonly && !__atomic_load_n(&h->hdr->sealed, __ATOMIC_ACQUIRE);
    if (*locked) dd_rwlock_rdlock(h);
    uint64_t epoch = dd_epoch(h, now);
    if (epoch == DD_EPOCH_DIRTY) {
        if (*locked) dd_rwlock_rdunlock(h);
        croak("Data::DDSketch::Shared->%s: cannot resolve window epoch", method);
    }
    return epoch;
}

static DdSummary read_summary(pTHX_ DdHandle *h, double now, const char *method) {
    int locked;
    uint64_t epoch = read_epoch(aTHX_ h, now, method, &locked);
    DdSummary summary = dd_window_summary(h, epoch);
    if (locked) dd_rwlock_rdunlock(h);
    return summary;
}

static uint64_t write_epoch(pTHX_ DdHandle *h, double now, const char *method) {
    if (h->readonly || __atomic_load_n(&h->hdr->sealed, __ATOMIC_ACQUIRE))
        croak("Data::DDSketch::Shared->%s: sketch is frozen (read-only)", method);
    dd_rwlock_wrlock(h);
    if (h->hdr->sealed) {
        dd_rwlock_wrunlock(h);
        croak("Data::DDSketch::Shared->%s: sketch is frozen (read-only)", method);
    }
    uint64_t epoch = dd_epoch(h, now);
    if (epoch == DD_EPOCH_DIRTY) {
        dd_rwlock_wrunlock(h);
        croak("Data::DDSketch::Shared->%s: cannot resolve window epoch", method);
    }
    return epoch;
}

static uint32_t insert_slot(pTHX_ DdHandle *h, uint64_t epoch, const char *method) {
    uint64_t latest = dd_latest_epoch(h);
    if (latest > epoch && !dd_epoch_live(h, epoch, latest)) {
        dd_rwlock_wrunlock(h);
        croak("Data::DDSketch::Shared->%s: time precedes the retained window", method);
    }
    return dd_prepare_slot(h, epoch);
}

MODULE = Data::DDSketch::Shared  PACKAGE = Data::DDSketch::Shared

PROTOTYPES: DISABLE

SV *
new(class, path = &PL_sv_undef, ...)
    const char *class
    SV *path
  PREINIT:
    char errbuf[DD_ERR_BUFLEN];
  CODE:
    DdOptions opt = constructor_options(aTHX_ ax + 2, ax + items, 1, "new");
    path = items > 1 ? ST(1) : &PL_sv_undef;
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    DdHandle *h = dd_create(p, opt.alpha, opt.num_buckets, opt.mode,
                            opt.window, opt.time_buckets, errbuf);
    if (!h) croak("Data::DDSketch::Shared->new: %s", errbuf[0] ? errbuf : "out of memory");
    REREAD_CLASS();
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_memfd(class, name = &PL_sv_undef, ...)
    const char *class
    SV *name
  PREINIT:
    char errbuf[DD_ERR_BUFLEN];
  CODE:
    DdOptions opt = constructor_options(aTHX_ ax + 2, ax + items, 0, "new_memfd");
    name = items > 1 ? ST(1) : &PL_sv_undef;
    const char *nm = (SvGETMAGIC(name), SvOK(name)) ? SvPV_nomg_nolen(name) : NULL;
    DdHandle *h = dd_create_memfd(nm, opt.alpha, opt.num_buckets,
                                  opt.window, opt.time_buckets, errbuf);
    if (!h) croak("Data::DDSketch::Shared->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
    REREAD_CLASS();
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[DD_ERR_BUFLEN];
  CODE:
    DdHandle *h = dd_open_fd(fd, errbuf);
    if (!h) croak("Data::DDSketch::Shared->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    REREAD_CLASS();
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_readonly(class, path)
    const char *class
    SV *path
  PREINIT:
    char errbuf[DD_ERR_BUFLEN];
  CODE:
    /* Open a FROZEN (sealed) file read-only: O_RDONLY + PROT_READ, no lock
       ever.  A sealed file is immutable and no read path writes the mapping,
       so queries take no reader-slot / rwlock traffic and any number of
       processes can share one PROT_READ mapping (same architecture; the
       magic rejects a wrong-endian file). */
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    if (!p) croak("Data::DDSketch::Shared->new_readonly: path is required");
    DdHandle *h = dd_open_readonly(p, errbuf);
    if (!h) croak("Data::DDSketch::Shared->new_readonly: %s", errbuf);
    REREAD_CLASS();
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::DDSketch::Shared")) {
        DdHandle *h = INT2PTR(DdHandle*, SvIV(SvRV(self)));
        if (h) { sv_setiv(SvRV(self), 0); dd_destroy(h); }   /* null first: activates EXTRACT's use-after-destroy croak + makes a double DESTROY a no-op */
    }

UV
add(self, value, time = &PL_sv_undef)
    SV *self
    double value
    SV *time
  PREINIT:
    EXTRACT(self);
  CODE:
    double now = timestamp(aTHX_ time, "add");
    REEXTRACT(self);
    if (h->readonly) croak("Data::DDSketch::Shared->add: sketch is frozen (read-only)");
    if (!isfinite(value))                  /* reject NaN/Inf BEFORE the lock */
        croak("Data::DDSketch::Shared->add: value must be finite");
    uint64_t epoch = write_epoch(aTHX_ h, now, "add");
    uint32_t slot = insert_slot(aTHX_ h, epoch, "add");
    dd_insert_locked(h, slot, value);
    h->hdr->stat_ops++;
    RETVAL = (UV)dd_window_summary(h, epoch).total_count;
    dd_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

UV
add_many(self, values, time = &PL_sv_undef)
    SV *self
    SV *values
    SV *time
  PREINIT:
    EXTRACT(self);
    AV *av;
    IV  top;
  CODE:
    double now = timestamp(aTHX_ time, "add_many");
    REEXTRACT(self);
    if (h->readonly) croak("Data::DDSketch::Shared->add_many: sketch is frozen (read-only)");
    SvGETMAGIC(values);
    if (!SvROK(values) || SvTYPE(SvRV(values)) != SVt_PVAV)
        croak("Data::DDSketch::Shared->add_many: expected an array reference");
    av = (AV *)SvRV(values);
    sv_2mortal(SvREFCNT_inc((SV *)av));   /* pin the arrayref: element magic below cannot free it mid-loop */
    top = av_len(av);                     /* last index, -1 if empty */
    {
        STRLEN cnt = (top >= 0) ? (STRLEN)(top + 1) : 0, i;
        double *vs = NULL;
        if (cnt) {                                       /* resolve + validate all values BEFORE locking */
            Newx(vs, cnt, double); SAVEFREEPV(vs);       /* freed on return OR unwind */
            for (i = 0; i < cnt; i++) {
                SV **el = av_fetch(av, (SSize_t)i, 0);
                double v = (el && *el) ? SvNV(*el) : 0.0;
                if (!isfinite(v))                        /* a croak here holds NO lock */
                    croak("Data::DDSketch::Shared->add_many: value at index %u is not finite", (unsigned)i);
                vs[i] = v;
            }
        }
        /* SvGETMAGIC(values), av_len (tied FETCHSIZE) and the element SvNV
         * above all run Perl that can have destroyed self. This must sit
         * OUTSIDE the `if (cnt)` block: an empty (or tied, size-0) array
         * skips the loop but still reaches the lock below. */
        REEXTRACT(self);
        uint64_t epoch = write_epoch(aTHX_ h, now, "add_many");
        if (cnt) {
            uint32_t slot = insert_slot(aTHX_ h, epoch, "add_many");
            for (i = 0; i < cnt; i++) dd_insert_locked(h, slot, vs[i]);
        }
        h->hdr->stat_ops++;
        dd_rwlock_wrunlock(h);
        RETVAL = (UV)cnt;
    }
  OUTPUT:
    RETVAL

SV *
quantile(self, q, time = &PL_sv_undef)
    SV *self
    double q
    SV *time
  PREINIT:
    EXTRACT(self);
  CODE:
    if (!(q >= 0.0 && q <= 1.0))
        croak("Data::DDSketch::Shared->quantile: q must be between 0 and 1");
    double now = timestamp(aTHX_ time, "quantile");
    REEXTRACT(self);
    int locked;
    uint64_t epoch = read_epoch(aTHX_ h, now, "quantile", &locked);
    DdSummary summary = dd_window_summary(h, epoch);
    double value = 0.0;
    int found = 0;
    if (summary.total_count) {
        uint64_t last = summary.total_count - 1;
        double rank = q * (double)last;
        value = dd_value_at_rank(h, epoch, summary.zero_count,
                                 rank < (double)last ? (uint64_t)rank : last, &found);
    }
    if (locked) dd_rwlock_rdunlock(h);
    RETVAL = found ? newSVnv(value) : &PL_sv_undef;
  OUTPUT:
    RETVAL

SV *
min(self, time = &PL_sv_undef)
    SV *self
    SV *time
  ALIAS:
    max = 1
    mean = 2
  PREINIT:
    EXTRACT(self);
  CODE:
    static const char *const methods[] = { "min", "max", "mean" };
    double now = timestamp(aTHX_ time, methods[ix]);
    REEXTRACT(self);
    DdSummary summary = read_summary(aTHX_ h, now, methods[ix]);
    double v = ix == 0 ? summary.min_value : summary.max_value;
    if (ix == 2 && summary.total_count) v = summary.sum / (double)summary.total_count;
    RETVAL = summary.total_count ? newSVnv(v) : &PL_sv_undef;
  OUTPUT:
    RETVAL

NV
sum(self, time = &PL_sv_undef)
    SV *self
    SV *time
  PREINIT:
    EXTRACT(self);
  CODE:
    double now = timestamp(aTHX_ time, "sum");
    REEXTRACT(self);
    RETVAL = read_summary(aTHX_ h, now, "sum").sum;
  OUTPUT:
    RETVAL

UV
count(self, time = &PL_sv_undef)
    SV *self
    SV *time
  ALIAS:
    zero_count = 1
  PREINIT:
    EXTRACT(self);
  CODE:
    const char *method = ix ? "zero_count" : "count";
    double now = timestamp(aTHX_ time, method);
    REEXTRACT(self);
    DdSummary summary = read_summary(aTHX_ h, now, method);
    RETVAL = (UV)(ix ? summary.zero_count : summary.total_count);
  OUTPUT:
    RETVAL

void
merge(self, other, time = &PL_sv_undef)
    SV *self
    SV *other
    SV *time
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::DDSketch::Shared->merge: sketch is frozen (read-only)");
    double now = timestamp(aTHX_ time, "merge");
    SV *other_sv = sketch_object(aTHX_ other);
    if (!other_sv)
        croak("Data::DDSketch::Shared->merge: expected a Data::DDSketch::Shared object");
    DdHandle *o = INT2PTR(DdHandle*, SvIV(other_sv));
    if (!o) croak("Attempted to use a destroyed Data::DDSketch::Shared object");
    REEXTRACT(self);
    if (o->num_buckets != h->num_buckets || o->gamma != h->gamma ||
        o->time_buckets != h->time_buckets || o->window != h->window)
        croak("Data::DDSketch::Shared->merge: geometry mismatch (num_buckets/alpha or window/buckets differ)");

    uint32_t slots = o->time_buckets ? o->time_buckets : 1;
    size_t counters = 2 * (size_t)o->num_buckets;
    uint64_t *stores;
    DdTimeBucket *snapshot;
    Newx(stores, slots * counters, uint64_t); SAVEFREEPV(stores);
    Newx(snapshot, slots, DdTimeBucket); SAVEFREEPV(snapshot);

    /* Release the source before locking the destination, including self-merge. */
    int locked;
    uint64_t source_epoch = read_epoch(aTHX_ o, now, "merge", &locked);
    for (uint32_t i = 0; i < slots; i++) {
        uint64_t epoch = o->time_buckets ? o->time_slots[i].epoch : 0;
        snapshot[i].epoch = 0;
        if (o->time_buckets && !dd_epoch_live(o, epoch, source_epoch)) continue;
        snapshot[i].epoch = epoch;
        snapshot[i].summary = *dd_summary(o, i);
        memcpy(stores + i * counters, dd_neg(o, i), counters * sizeof(uint64_t));
    }
    if (locked) dd_rwlock_rdunlock(o);

    uint64_t dest_epoch = write_epoch(aTHX_ h, now, "merge");
    uint64_t latest = dd_latest_epoch(h);
    if (latest > dest_epoch) dest_epoch = latest;
    for (uint32_t i = 0; i < slots; i++) {
        uint64_t epoch = snapshot[i].epoch;
        if (h->time_buckets && !dd_epoch_live(h, epoch, dest_epoch)) continue;
        uint32_t slot = dd_prepare_slot(h, epoch);
        dd_merge_slot_locked(h, slot, stores + i * counters, &snapshot[i].summary);
    }
    h->hdr->stat_ops++;
    dd_rwlock_wrunlock(h);

void
clear(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::DDSketch::Shared->clear: sketch is frozen (read-only)");
    dd_rwlock_wrlock(h);
    if (h->hdr->sealed) { dd_rwlock_wrunlock(h); croak("Data::DDSketch::Shared->clear: sketch is frozen (read-only)"); }
    dd_clear_locked(h);
    h->hdr->stat_ops++;
    dd_rwlock_wrunlock(h);

void
freeze(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (h->readonly) croak("Data::DDSketch::Shared->freeze: cannot freeze a read-only handle");
    if (dd_freeze(h) != 0) croak("Data::DDSketch::Shared->freeze: msync: %s", strerror(errno));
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

NV
alpha(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->hdr->alpha;
  OUTPUT:
    RETVAL

NV
gamma(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->gamma;                 /* cached, not the peer-writable header */
  OUTPUT:
    RETVAL

UV
num_buckets(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)h->num_buckets;       /* cached */
  OUTPUT:
    RETVAL

SV *
stats(self, time = &PL_sv_undef)
    SV *self
    SV *time
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        double now = timestamp(aTHX_ time, "stats");
        REEXTRACT(self);
        int locked;
        uint64_t epoch = read_epoch(aTHX_ h, now, "stats", &locked);
        DdSummary summary = dd_window_summary(h, epoch);
        uint64_t ops = h->hdr->stat_ops;
        double alpha = h->hdr->alpha;
        uint8_t sealed = __atomic_load_n(&h->hdr->sealed, __ATOMIC_ACQUIRE);
        if (locked) dd_rwlock_rdunlock(h);
        uint64_t total = summary.total_count;

        HV *hv = newHV();
        hv_stores(hv, "alpha",       newSVnv(alpha));
        hv_stores(hv, "gamma",       newSVnv(h->gamma));
        hv_stores(hv, "num_buckets", newSVuv((UV)h->num_buckets));
        hv_stores(hv, "count",       newSVuv((UV)total));
        hv_stores(hv, "zero_count",  newSVuv((UV)summary.zero_count));
        hv_stores(hv, "sum",         newSVnv(summary.sum));
        hv_stores(hv, "min",         total ? newSVnv(summary.min_value) : newSV(0));
        hv_stores(hv, "max",         total ? newSVnv(summary.max_value) : newSV(0));
        hv_stores(hv, "mean",        total ? newSVnv(summary.sum / (double)total) : newSV(0));
        hv_stores(hv, "ops",         newSVuv((UV)ops));
        hv_stores(hv, "mmap_size",   newSVuv((UV)h->mmap_size));
        hv_stores(hv, "frozen",      newSVuv(sealed ? 1 : 0));
        hv_stores(hv, "readonly",    newSVuv(h->readonly ? 1 : 0));
        if (h->time_buckets) {
            hv_stores(hv, "window",  newSVnv(h->window));
            hv_stores(hv, "buckets", newSVuv((UV)h->time_buckets));
        }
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
    if (!h->readonly && dd_msync(h) != 0) croak("sync: %s", strerror(errno));

void
unlink(self, ...)
    SV *self
  CODE:
    SV *obj = sketch_object(aTHX_ self);
    if (obj) {
        DdHandle *h = INT2PTR(DdHandle*, SvIV(obj));
        if (h && h->path && unlink(h->path) != 0 && errno != ENOENT)
            croak("Data::DDSketch::Shared->unlink(%s): %s", h->path, strerror(errno));
    } else if (items >= 2 && (SvGETMAGIC(ST(1)), SvOK(ST(1)))) {
        {
            const char *up = SvPV_nomg_nolen(ST(1));
            if (unlink(up) != 0 && errno != ENOENT)
                croak("Data::DDSketch::Shared->unlink(%s): %s", up, strerror(errno));
        }
    }
