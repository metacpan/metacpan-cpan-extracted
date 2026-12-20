#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "hiertimingwheel.h"

#define EXTRACT(sv) \
    if (!sv_isobject(sv) || !sv_derived_from(sv, "Data::HierTimingWheel::Shared")) \
        croak("Expected a Data::HierTimingWheel::Shared object"); \
    HwHandle *h = INT2PTR(HwHandle*, SvIV(SvRV(sv))); \
    if (!h) croak("Attempted to use a destroyed Data::HierTimingWheel::Shared object"); \
    HwHandle *h0 = h; PERL_UNUSED_VAR(h0); \
    sv_2mortal(SvREFCNT_inc(SvRV(sv)))

/* Re-read the handle after a call that can run Perl code. EXTRACT's
 * sv_2mortal(SvREFCNT_inc(...)) pin only blocks REFCOUNT-driven destruction;
 * an explicit $obj->DESTROY frees the handle regardless and zeroes the IV.
 * NOTE: a typed parameter with a DEFAULT (e.g. `ticks = 1`) is converted by
 * xsubpp AFTER the PREINIT block, not in INPUT -- so its magic runs after
 * EXTRACT captured the handle, unlike a typed parameter with no default.
 * The same Perl can also REPLACE the invocant ($obj = 42 mutates ST(0),
 * because Perl passes aliases), hence the SvROK re-check before SvRV. */
#define REEXTRACT(sv) \
    if (!SvROK(sv)) \
        croak("Data::HierTimingWheel::Shared object was replaced during the call"); \
    h = INT2PTR(HwHandle*, SvIV(SvRV(sv))); \
    if (h != h0) croak("Data::HierTimingWheel::Shared object replaced or destroyed during the call")

#define MAKE_OBJ(class, handle) \
    SV *obj = newSViv(PTR2IV(handle)); \
    SV *ref = newRV_noinc(obj); \
    sv_bless(ref, gv_stashpv(class, GV_ADD)); \
    RETVAL = ref

static int parse_ticks(pTHX_ SV *value, UV *ticks) {
    SvGETMAGIC(value);
    if (SvAMAGIC(value)) {
        SV *numeric = AMG_CALLun(value, numer);
        if (numeric) {
            value = numeric;
            SvGETMAGIC(value);
        }
    }
    if (SvROK(value)) {
        *ticks = PTR2UV(SvRV(value));
        return 1;
    }

    NV n = 0;
    if (!SvIOK(value)) n = SvNV_nomg(value);
    if (SvIOK(value)) {
        if (!SvIsUV(value) && SvIVX(value) < 0) return -1;
        *ticks = SvUV_nomg(value);
        return 1;
    }

    if (!Perl_isfinite(n) || n > (NV)UINT64_MAX || n >= (NV)UINT64_MAX + 1) return 0;
    if (n < 0) return -1;
    *ticks = (UV)n;
    return 1;
}

MODULE = Data::HierTimingWheel::Shared  PACKAGE = Data::HierTimingWheel::Shared

PROTOTYPES: DISABLE

SV *
new(class, path = &PL_sv_undef, num_slots = 256, num_levels = 4, capacity = 0, ...)
    const char *class
    SV *path
    UV num_slots
    UV num_levels
    UV capacity
  PREINIT:
    char errbuf[HW_ERR_BUFLEN];
  CODE:
    /* Optional 6th arg: file mode for a newly-created file-backed segment
     * (default 0600, owner-only). Pass e.g. 0660 for cross-user sharing. */
    mode_t mode = (items > 5 && (SvGETMAGIC(ST(5)), SvOK(ST(5)))) ? (mode_t)SvUV_nomg(ST(5)) : 0600;
    if (capacity < 1)
        croak("Data::HierTimingWheel::Shared->new: capacity must be >= 1");
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    HwHandle *h = hw_create(p, (uint64_t)num_slots, (uint64_t)num_levels, (uint64_t)capacity, mode, errbuf);
    if (!h) croak("Data::HierTimingWheel::Shared->new: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_memfd(class, name = &PL_sv_undef, num_slots = 256, num_levels = 4, capacity = 0)
    const char *class
    SV *name
    UV num_slots
    UV num_levels
    UV capacity
  PREINIT:
    char errbuf[HW_ERR_BUFLEN];
  CODE:
    const char *nm = (SvGETMAGIC(name), SvOK(name)) ? SvPV_nomg_nolen(name) : NULL;   /* undef -> default label */
    if (capacity < 1)
        croak("Data::HierTimingWheel::Shared->new_memfd: capacity must be >= 1");
    HwHandle *h = hw_create_memfd(nm, (uint64_t)num_slots, (uint64_t)num_levels, (uint64_t)capacity, errbuf);
    if (!h) croak("Data::HierTimingWheel::Shared->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[HW_ERR_BUFLEN];
  CODE:
    HwHandle *h = hw_open_fd(fd, errbuf);
    if (!h) croak("Data::HierTimingWheel::Shared->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::HierTimingWheel::Shared")) {
        HwHandle *h = INT2PTR(HwHandle*, SvIV(SvRV(self)));
        if (h) { sv_setiv(SvRV(self), 0); hw_destroy(h); }   /* null first: activates EXTRACT's use-after-destroy croak + makes a double DESTROY a no-op */
    }

UV
add(self, delay, payload)
    SV *self
    SV *delay
    UV payload
  PREINIT:
    EXTRACT(self);
  CODE:
    UV wait = 0;
    int parsed = parse_ticks(aTHX_ delay, &wait);
    REEXTRACT(self);
    if (!parsed) croak("Data::HierTimingWheel::Shared->add: delay must be finite and within the tick range");
    if (parsed < 0 || !wait) wait = 1;
    uint64_t max_delay = h->tick[h->num_levels] - 1;
    if (wait > max_delay)
        croak("Data::HierTimingWheel::Shared->add: delay %" UVuf " exceeds the wheel range (max %" UVuf "); use more levels or slots",
              wait, (UV)max_delay);
    hw_rwlock_wrlock(h);
    uint64_t now = h->hdr->now;
    if (wait > UINT64_MAX - now) {
        hw_rwlock_wrunlock(h);
        croak("Data::HierTimingWheel::Shared->add: deadline exceeds the tick range");
    }
    int known = !h->hdr->count ||
                (h->hdr->next_due && h->hdr->next_due_ops == h->hdr->stat_ops);
    uint64_t previous = h->hdr->count ? h->hdr->next_due : 0;
    int64_t id = hw_add_locked(h, wait, (uint64_t)payload);
    uint64_t ops = __atomic_add_fetch(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    int earlier = !previous || now + wait < previous;
    if (id >= 0 && known) {
        h->hdr->next_due = earlier ? now + wait : previous;
        h->hdr->next_due_ops = ops;
    }
    hw_rwlock_wrunlock(h);
    if (id < 0) croak("Data::HierTimingWheel::Shared->add: timer pool is full (capacity %u)", (unsigned)h->capacity);
    if (!known || earlier) hw_notify(h);
    RETVAL = (UV)id;
  OUTPUT:
    RETVAL

int
cancel(self, timer_id)
    SV *self
    UV timer_id
  PREINIT:
    EXTRACT(self);
  CODE:
    hw_rwlock_wrlock(h);
    RETVAL = hw_cancel_locked(h, (uint64_t)timer_id);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    hw_rwlock_wrunlock(h);
  OUTPUT:
    RETVAL

void
advance(self, count = NULL)
    SV *self
    SV *count
  PREINIT:
    EXTRACT(self);
  PPCODE:
    {
        UV ticks = 1;
        int parsed = count ? parse_ticks(aTHX_ count, &ticks) : 1;
        SPAGAIN;
        SP -= items;
        REEXTRACT(self);
        if (!parsed) croak("Data::HierTimingWheel::Shared->advance: ticks must be finite and within the tick range");
        if (parsed < 0) XSRETURN_EMPTY;
        uint64_t *out = NULL, fired = 0, i, cap = h->capacity;
        if (cap) { Newx(out, (size_t)cap, uint64_t); SAVEFREEPV(out); }   /* alloc BEFORE the lock */
        hw_rwlock_wrlock(h);
        if ((uint64_t)ticks > UINT64_MAX - h->hdr->now) {
            hw_rwlock_wrunlock(h);
            croak("Data::HierTimingWheel::Shared->advance: target exceeds the tick range");
        }
        fired = cap ? hw_advance_locked(h, (uint64_t)ticks, out, cap) : 0;
        __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
        hw_rwlock_wrunlock(h);
        EXTEND(SP, (SSize_t)fired);
        for (i = 0; i < fired; i++) PUSHs(sv_2mortal(newSVuv((UV)out[i])));   /* Perl alloc AFTER unlock */
    }

void
advance_to(self, target)
    SV *self
    SV *target
  PREINIT:
    EXTRACT(self);
  PPCODE:
    UV tick;
    int parsed = parse_ticks(aTHX_ target, &tick);
    SPAGAIN;
    SP -= items;
    REEXTRACT(self);
    if (!parsed) croak("Data::HierTimingWheel::Shared->advance_to: tick must be finite and within the tick range");
    if (parsed < 0) XSRETURN_EMPTY;

    hw_rwlock_wrlock(h);
    uint64_t now = h->hdr->now;
    if (tick <= now) {
        hw_rwlock_wrunlock(h);
        XSRETURN_EMPTY;
    }
    if (!h->hdr->count) {
        hw_set_now(h, tick);
        __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
        hw_rwlock_wrunlock(h);
        XSRETURN_EMPTY;
    }

    uint32_t cap = hw_count_due(h, now, tick);
    uint64_t *out = cap ? malloc((size_t)cap * sizeof(*out)) : NULL;
    int skip = tick - now > HW_ADVANCE_SHORT;
    uint64_t *scratch = skip
                      ? malloc((size_t)((hw_num_bucket(h) + 63) / 64) * sizeof(*scratch)) : NULL;
    if ((cap && !out) || (skip && !scratch)) {
        hw_rwlock_wrunlock(h);
        free(scratch);
        free(out);
        croak("Data::HierTimingWheel::Shared->advance_to: out of memory");
    }
    uint64_t fired = hw_advance_to_locked(h, now, tick, scratch, out, cap);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    hw_rwlock_wrunlock(h);
    free(scratch);
    if (out) SAVEDESTRUCTOR(free, out);
    EXTEND(SP, (SSize_t)fired);
    for (uint64_t i = 0; i < fired; i++) PUSHs(sv_2mortal(newSVuv((UV)out[i])));

SV *
next_due(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    hw_rwlock_rdlock(h);
    uint64_t tick = hw_next_due_locked(h);
    hw_rwlock_rdunlock(h);
    RETVAL = tick ? newSVuv((UV)tick) : &PL_sv_undef;
  OUTPUT:
    RETVAL

UV
now(self)
    SV *self
  PREINIT:
    EXTRACT(self);
    UV v;
  CODE:
    hw_rwlock_rdlock(h);
    v = (UV)h->hdr->now;
    hw_rwlock_rdunlock(h);
    RETVAL = v;
  OUTPUT:
    RETVAL

UV
count(self)
    SV *self
  PREINIT:
    EXTRACT(self);
    UV v;
  CODE:
    hw_rwlock_rdlock(h);
    v = (UV)h->hdr->count;
    hw_rwlock_rdunlock(h);
    RETVAL = v;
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

UV
num_slots(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)h->hdr->num_slots;
  OUTPUT:
    RETVAL

UV
num_levels(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)h->num_levels;
  OUTPUT:
    RETVAL

UV
max_delay(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = (UV)(h->tick[h->num_levels] - 1);   /* largest schedulable delay = S^L - 1 */
  OUTPUT:
    RETVAL

void
clear(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    hw_rwlock_wrlock(h);
    hw_clear_locked(h);
    __atomic_fetch_add(&h->hdr->stat_ops, 1, __ATOMIC_RELAXED);
    hw_rwlock_wrunlock(h);

SV *
stats(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    {
        uint64_t now, count, ops;
        hw_rwlock_rdlock(h);
        now       = h->hdr->now;
        count     = h->hdr->count;
        ops       = h->hdr->stat_ops;
        hw_rwlock_rdunlock(h);
        HV *hv = newHV();
        hv_stores(hv, "now",        newSVuv((UV)now));
        hv_stores(hv, "count",      newSVuv((UV)count));
        hv_stores(hv, "num_slots",  newSVuv((UV)h->num_slots));   /* cached geometry */
        hv_stores(hv, "num_levels", newSVuv((UV)h->num_levels));
        hv_stores(hv, "max_delay",  newSVuv((UV)(h->tick[h->num_levels] - 1)));
        hv_stores(hv, "capacity",   newSVuv((UV)h->capacity));
        hv_stores(hv, "ops",        newSVuv((UV)ops));
        hv_stores(hv, "mmap_size",  newSVuv((UV)h->mmap_size));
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
    RETVAL = hw_create_eventfd(h);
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
    RETVAL = hw_notify(h);
  OUTPUT:
    RETVAL

SV *
eventfd_consume(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    uint64_t v;
    RETVAL = hw_eventfd_consume(h, &v) ? newSVuv((UV)v) : &PL_sv_undef;
  OUTPUT:
    RETVAL

void
sync(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (hw_msync(h) != 0) croak("sync: %s", strerror(errno));

void
unlink(self, ...)
    SV *self
  CODE:
    if (sv_isobject(self) && sv_derived_from(self, "Data::HierTimingWheel::Shared")) {
        HwHandle *h = INT2PTR(HwHandle*, SvIV(SvRV(self)));
        if (h && h->path && unlink(h->path) != 0 && errno != ENOENT)
            croak("Data::HierTimingWheel::Shared->unlink(%s): %s", h->path, strerror(errno));
    } else if (items >= 2 && (SvGETMAGIC(ST(1)), SvOK(ST(1)))) {
        {
            const char *up = SvPV_nomg_nolen(ST(1));
            if (unlink(up) != 0 && errno != ENOENT)
                croak("Data::HierTimingWheel::Shared->unlink(%s): %s", up, strerror(errno));
        }
    }
