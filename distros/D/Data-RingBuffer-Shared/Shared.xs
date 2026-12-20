#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "ring.h"

#define EXTRACT_RING(sv) \
    if (!sv_isobject(sv) || !sv_derived_from(sv, "Data::RingBuffer::Shared")) \
        croak("Expected a Data::RingBuffer::Shared object"); \
    RingHandle *h = INT2PTR(RingHandle*, SvIV(SvRV(sv))); \
    if (!h) croak("Attempted to use a destroyed Data::RingBuffer::Shared object"); \
    RingHandle *h0 = h; PERL_UNUSED_VAR(h0); \
    sv_2mortal(SvREFCNT_inc(SvRV(sv)))

/* Re-read the handle after a call that can run Perl code (tied/overloaded
 * argument magic, tied-array fetches).  That code may call $obj->DESTROY
 * explicitly, which frees the handle and zeroes the IV; EXTRACT_RING's mortal
 * pins the referent only against refcount-driven destruction, not an
 * explicit DESTROY, so the local `h` would dangle.  Used only where magic
 * can actually intervene between EXTRACT_RING and the first use of h. */
#define REEXTRACT(sv) \
    if (!SvROK(sv)) \
        croak("Data::RingBuffer::Shared object was replaced during the call"); \
    h = INT2PTR(RingHandle*, SvIV(SvRV(sv))); \
    if (h != h0) croak("Data::RingBuffer::Shared object replaced or destroyed during the call")

#define MAKE_OBJ(class, handle) \
    SV *obj = newSViv(PTR2IV(handle)); \
    SV *ref = newRV_noinc(obj); \
    sv_bless(ref, gv_stashpv(class, GV_ADD)); \
    RETVAL = ref

#define RING_WRITABLE(method) \
    if (h->readonly) croak("Data::RingBuffer::Shared->" method ": structure is read-only")

#define RING_VARIANT(id, name) \
    if (h->variant_id != id) croak("Expected a Data::RingBuffer::Shared::" name " object")

#define REC_CLASS "Data::RingBuffer::Shared::Rec"

static SV *ring_read_records(pTHX_ RingHandle *h, uint64_t first, uint64_t count) {
    if (!count) return sv_2mortal(newSVpvn("", 0));
    uint64_t head = ring_head(h);
    if (first >= head || head - first > h->capacity) return &PL_sv_undef;
    STRLEN len = (STRLEN)(count * h->elem_size);
    SV *sv = sv_2mortal(newSV(len + 1));
    char *out = SvPVX(sv);
    for (uint64_t i = 0; i < count; i++)
        if (!ring_read_seq(h, first + i, out + i * h->elem_size)) return &PL_sv_undef;
    out[len] = '\0';
    SvCUR_set(sv, len);
    SvPOK_only(sv);
    return sv;
}

MODULE = Data::RingBuffer::Shared  PACKAGE = Data::RingBuffer::Shared

PROTOTYPES: DISABLE

void
DESTROY(self)
    SV *self
  CODE:
    if (!sv_isobject(self) || !sv_derived_from(self, "Data::RingBuffer::Shared")) return;
    RingHandle *h = INT2PTR(RingHandle*, SvIV(SvRV(self)));
    if (!h) return;
    sv_setiv(SvRV(self), 0);
    ring_destroy(h);

UV
size(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = (UV)ring_size(h);
  OUTPUT:
    RETVAL

UV
capacity(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = (UV)h->capacity;
  OUTPUT:
    RETVAL

UV
head(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = (UV)ring_head(h);
  OUTPUT:
    RETVAL

UV
count(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = (UV)__atomic_load_n(&h->hdr->count, __ATOMIC_ACQUIRE);
  OUTPUT:
    RETVAL

bool
wait_for(self, expected_count, ...)
    SV *self
    UV expected_count
  PREINIT:
    EXTRACT_RING(self);
    double timeout = -1;
  CODE:
    if (items > 2 && (SvGETMAGIC(ST(2)), SvOK(ST(2)))) timeout = SvNV_nomg(ST(2));
    REEXTRACT(self);
    RING_WRITABLE("wait_for");
    if (__atomic_load_n(&h->hdr->count, __ATOMIC_ACQUIRE) != expected_count) {
        RETVAL = 1;
    } else if (timeout == 0) {
        RETVAL = 0;
    } else {
        struct timespec dl;
        if (timeout > 0) ring_make_deadline(timeout, &dl);
        int result;
        while ((result = ring_wait_until(h, expected_count, timeout > 0 ? &dl : NULL)) < 0) {
            if (errno != EINTR) croak("futex wait: %s", strerror(errno));
            PERL_ASYNC_CHECK();
            REEXTRACT(self);
        }
        RETVAL = result;
    }
  OUTPUT:
    RETVAL

void
clear(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RING_WRITABLE("clear");
    ring_clear(h);

SV *
path(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = h->path ? newSVpv(h->path, 0) : &PL_sv_undef;
  OUTPUT:
    RETVAL

IV
memfd(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = h->backing_fd;
  OUTPUT:
    RETVAL

IV
eventfd(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = ring_create_eventfd(h);
    if (RETVAL < 0) croak("eventfd: %s", strerror(errno));
  OUTPUT:
    RETVAL

void
eventfd_set(self, fd)
    SV *self
    int fd
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    if (h->notify_fd >= 0 && h->notify_fd != fd) close(h->notify_fd);
    h->notify_fd = fd;

IV
fileno(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = h->notify_fd;
  OUTPUT:
    RETVAL

bool
notify(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RETVAL = ring_notify(h);
  OUTPUT:
    RETVAL

SV *
eventfd_consume(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    int64_t v = ring_eventfd_consume(h);
    RETVAL = (v >= 0) ? newSViv((IV)v) : &PL_sv_undef;
  OUTPUT:
    RETVAL

void
sync(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RING_WRITABLE("sync");
    if (ring_msync(h) != 0) croak("msync: %s", strerror(errno));

void
unlink(self_or_class, ...)
    SV *self_or_class
  CODE:
    const char *p;
    if (sv_isobject(self_or_class) && sv_derived_from(self_or_class, "Data::RingBuffer::Shared")) {
        RingHandle *h = INT2PTR(RingHandle*, SvIV(SvRV(self_or_class)));
        if (!h) croak("Attempted to use a destroyed object");
        RING_WRITABLE("unlink");
        p = h->path;
    } else {
        if (items < 2) croak("Usage: ...->unlink($path)");
        p = SvPV_nolen(ST(1));
    }
    if (!p) croak("cannot unlink anonymous or memfd object");
    if (unlink(p) != 0 && errno != ENOENT) croak("unlink(%s): %s", p, strerror(errno));

SV *
stats(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    HV *hv = newHV();
    RingHeader *hdr = h->hdr;
    hv_store(hv, "size", 4, newSVuv((UV)ring_size(h)), 0);
    hv_store(hv, "capacity", 8, newSVuv((UV)h->capacity), 0);
    hv_store(hv, "head", 4, newSVuv((UV)ring_head(h)), 0);
    hv_store(hv, "count", 5, newSVuv((UV)__atomic_load_n(&hdr->count, __ATOMIC_ACQUIRE)), 0);
    hv_store(hv, "writes", 6, newSVuv((UV)__atomic_load_n(&hdr->stat_writes, __ATOMIC_RELAXED)), 0);
    hv_store(hv, "overwrites", 10, newSVuv((UV)__atomic_load_n(&hdr->stat_overwrites, __ATOMIC_RELAXED)), 0);
    hv_store(hv, "mmap_size", 9, newSVuv((UV)h->mmap_size), 0);
    RETVAL = newRV_noinc((SV *)hv);
  OUTPUT:
    RETVAL


MODULE = Data::RingBuffer::Shared  PACKAGE = Data::RingBuffer::Shared::Int

PROTOTYPES: DISABLE

SV *
new(class, path, capacity, ...)
    const char *class
    SV *path
    UV capacity
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    /* Optional 4th arg: file mode for a newly-created file-backed segment
     * (default 0600, owner-only). Pass e.g. 0660 to opt into cross-user
     * sharing. Ignored for anonymous/existing segments. */
    UV mv = (items > 3 && (SvGETMAGIC(ST(3)), SvOK(ST(3)))) ? SvUV_nomg(ST(3)) : 0600;
    if (mv & ~(UV)0777) croak("file mode 0%o out of range (max 0777; did you pass the mode as a string?)", (unsigned)mv);
    mode_t mode = (mode_t)mv;
    /* Capture the path PV only after all trailing-arg get-magic above has
     * run: magic on ST(3) could realloc or free the PV, so grab it last. */
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    RingHandle *h = ring_create(p, capacity, sizeof(int64_t), RING_VAR_INT, mode, errbuf);
    if (!h) croak("Data::RingBuffer::Shared::Int->new: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_memfd(class, name, capacity)
    const char *class
    SV *name
    UV capacity
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    /* Capture the name PV here in CODE, after all INPUT conversions (incl.
     * capacity get-magic) have run; INPUT order would capture it too early. */
    const char *nm = (SvGETMAGIC(name), SvOK(name)) ? SvPV_nomg_nolen(name) : NULL;
    RingHandle *h = ring_create_memfd(nm, capacity, sizeof(int64_t), RING_VAR_INT, errbuf);
    if (!h) croak("Data::RingBuffer::Shared::Int->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    RingHandle *h = ring_open_fd(fd, RING_VAR_INT, errbuf);
    if (!h) croak("Data::RingBuffer::Shared::Int->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

UV
write(self, val)
    SV *self
    IV val
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RING_VARIANT(RING_VAR_INT, "Int");
    int64_t v = (int64_t)val;
    RETVAL = (UV)ring_write(h, &v, sizeof(v));
  OUTPUT:
    RETVAL

SV *
latest(self, ...)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    UV n = (items > 1 && (SvGETMAGIC(ST(1)), SvOK(ST(1)))) ? SvUV_nomg(ST(1)) : 0;
    int64_t v;
    REEXTRACT(self);
    RING_VARIANT(RING_VAR_INT, "Int");
    RETVAL = ring_read_latest(h, n, &v) ? newSViv((IV)v) : &PL_sv_undef;
  OUTPUT:
    RETVAL

SV *
read_seq(self, seq)
    SV *self
    UV seq
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RING_VARIANT(RING_VAR_INT, "Int");
    int64_t v;
    RETVAL = ring_read_seq(h, seq, &v) ? newSViv((IV)v) : &PL_sv_undef;
  OUTPUT:
    RETVAL


MODULE = Data::RingBuffer::Shared  PACKAGE = Data::RingBuffer::Shared::F64

PROTOTYPES: DISABLE

SV *
new(class, path, capacity, ...)
    const char *class
    SV *path
    UV capacity
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    /* Optional 4th arg: file mode for a new file-backed segment (default 0600);
     * pass e.g. 0660 to opt into cross-user sharing. */
    UV mv = (items > 3 && (SvGETMAGIC(ST(3)), SvOK(ST(3)))) ? SvUV_nomg(ST(3)) : 0600;
    if (mv & ~(UV)0777) croak("file mode 0%o out of range (max 0777; did you pass the mode as a string?)", (unsigned)mv);
    mode_t mode = (mode_t)mv;
    /* Capture the path PV only after all trailing-arg get-magic above has
     * run: magic on ST(3) could realloc or free the PV, so grab it last. */
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg_nolen(path) : NULL;
    RingHandle *h = ring_create(p, capacity, sizeof(double), RING_VAR_F64, mode, errbuf);
    if (!h) croak("Data::RingBuffer::Shared::F64->new: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_memfd(class, name, capacity)
    const char *class
    SV *name
    UV capacity
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    /* Capture the name PV here in CODE, after all INPUT conversions (incl.
     * capacity get-magic) have run; INPUT order would capture it too early. */
    const char *nm = (SvGETMAGIC(name), SvOK(name)) ? SvPV_nomg_nolen(name) : NULL;
    RingHandle *h = ring_create_memfd(nm, capacity, sizeof(double), RING_VAR_F64, errbuf);
    if (!h) croak("Data::RingBuffer::Shared::F64->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    RingHandle *h = ring_open_fd(fd, RING_VAR_F64, errbuf);
    if (!h) croak("Data::RingBuffer::Shared::F64->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

UV
write(self, val)
    SV *self
    NV val
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RING_VARIANT(RING_VAR_F64, "F64");
    double v = (double)val;
    RETVAL = (UV)ring_write(h, &v, sizeof(v));
  OUTPUT:
    RETVAL

SV *
latest(self, ...)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    UV n = (items > 1 && (SvGETMAGIC(ST(1)), SvOK(ST(1)))) ? SvUV_nomg(ST(1)) : 0;
    double v;
    REEXTRACT(self);
    RING_VARIANT(RING_VAR_F64, "F64");
    RETVAL = ring_read_latest(h, n, &v) ? newSVnv(v) : &PL_sv_undef;
  OUTPUT:
    RETVAL

SV *
read_seq(self, seq)
    SV *self
    UV seq
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RING_VARIANT(RING_VAR_F64, "F64");
    double v;
    RETVAL = ring_read_seq(h, seq, &v) ? newSVnv(v) : &PL_sv_undef;
  OUTPUT:
    RETVAL


MODULE = Data::RingBuffer::Shared  PACKAGE = Data::RingBuffer::Shared::Rec

PROTOTYPES: DISABLE

SV *
new(class, path, capacity, record_size, ...)
    const char *class
    SV *path
    UV capacity
    UV record_size
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    if (!record_size || record_size > UINT32_MAX)
        croak(REC_CLASS "->new: invalid record_size");
    UV mv = (items > 4 && (SvGETMAGIC(ST(4)), SvOK(ST(4)))) ? SvUV_nomg(ST(4)) : 0600;
    if (mv & ~(UV)0777) croak("file mode 0%o out of range (max 0777; did you pass the mode as a string?)", (unsigned)mv);
    STRLEN len;
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg(path, len) : NULL;
    RingHandle *h = ring_create(p, capacity, (uint32_t)record_size, RING_VAR_REC, (mode_t)mv, errbuf);
    if (!h) croak(REC_CLASS "->new: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_memfd(class, name, capacity, record_size)
    const char *class
    SV *name
    UV capacity
    UV record_size
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    if (!record_size || record_size > UINT32_MAX)
        croak(REC_CLASS "->new_memfd: invalid record_size");
    STRLEN len;
    const char *nm = (SvGETMAGIC(name), SvOK(name)) ? SvPV_nomg(name, len) : NULL;
    RingHandle *h = ring_create_memfd(nm, capacity, (uint32_t)record_size, RING_VAR_REC, errbuf);
    if (!h) croak(REC_CLASS "->new_memfd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd)
    const char *class
    int fd
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    RingHandle *h = ring_open_fd(fd, RING_VAR_REC, errbuf);
    if (!h) croak(REC_CLASS "->new_from_fd: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

SV *
new_readonly(class, path)
    const char *class
    SV *path
  PREINIT:
    char errbuf[RING_ERR_BUFLEN];
  CODE:
    STRLEN len;
    const char *p = (SvGETMAGIC(path), SvOK(path)) ? SvPV_nomg(path, len) : NULL;
    if (!p) croak(REC_CLASS "->new_readonly: path is required");
    RingHandle *h = ring_open_readonly(p, RING_VAR_REC, errbuf);
    if (!h) croak(REC_CLASS "->new_readonly: %s", errbuf[0] ? errbuf : "out of memory");
    MAKE_OBJ(class, h);
  OUTPUT:
    RETVAL

UV
record_size(self)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  CODE:
    RING_VARIANT(RING_VAR_REC, "Rec");
    RETVAL = h->elem_size;
  OUTPUT:
    RETVAL

UV
write(self, value)
    SV *self
    SV *value
  PREINIT:
    EXTRACT_RING(self);
    STRLEN len;
  CODE:
    RING_VARIANT(RING_VAR_REC, "Rec");
    RING_WRITABLE("write");
    if (!SvGMAGICAL(value) && !SvOK(value)) croak(REC_CLASS "->write: expected packed record bytes");
    const char *bytes = SvPVbyte(value, len);
    REEXTRACT(self);
    if (len != h->elem_size) croak(REC_CLASS "->write: invalid record length (expected %u bytes)", h->elem_size);
    uint64_t pos = ring_claim(h);
    RingLockWait wait = {0, 0};
    SV *copy = NULL;
    int err;
    while ((err = ring_store_record(h, pos, (const uint8_t *)bytes, &wait)) == EINTR) {
        if (!copy) { copy = sv_2mortal(newSVpvn(bytes, len)); bytes = SvPVX(copy); }
        PERL_ASYNC_CHECK();
        REEXTRACT(self);
    }
    if (err) croak(REC_CLASS "->write: slot lock: %s", strerror(err));
    ring_publish(h);
    RETVAL = (UV)pos;
  OUTPUT:
    RETVAL

void
latest(self, ...)
    SV *self
  PREINIT:
    EXTRACT_RING(self);
  PPCODE:
    UV n = (items > 1 && (SvGETMAGIC(ST(1)), SvOK(ST(1)))) ? SvUV_nomg(ST(1)) : 0;
    REEXTRACT(self);
    RING_VARIANT(RING_VAR_REC, "Rec");
    uint64_t head = ring_head(h);
    SPAGAIN;
    SP -= items;
    if (n >= head || n >= h->capacity) XSRETURN_UNDEF;
    XPUSHs(ring_read_records(aTHX_ h, head - 1 - n, 1));

void
read_seq(self, seq)
    SV *self
    UV seq
  PREINIT:
    EXTRACT_RING(self);
  PPCODE:
    RING_VARIANT(RING_VAR_REC, "Rec");
    SPAGAIN;
    SP -= items;
    XPUSHs(ring_read_records(aTHX_ h, seq, 1));

void
latest_multi(self, count)
    SV *self
    UV count
  PREINIT:
    EXTRACT_RING(self);
  PPCODE:
    RING_VARIANT(RING_VAR_REC, "Rec");
    uint64_t head = ring_head(h);
    uint64_t available = head < h->capacity ? head : h->capacity;
    if (count > available) count = available;
    SPAGAIN;
    SP -= items;
    XPUSHs(ring_read_records(aTHX_ h, head - count, count));
