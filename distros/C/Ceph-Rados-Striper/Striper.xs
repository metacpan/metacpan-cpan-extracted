#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include <limits.h>

#include <rados/librados.h>
#include <radosstriper/libradosstriper.h>

#include "const-c.inc"

static const char *
pv_no_nul(pTHX_ SV *sv, const char *name)
{
    STRLEN len;
    const char *pv = SvPV(sv, len);

    if (memchr(pv, '\0', len))
        croak("%s contains a NUL byte", name);
    return pv;
}

static MGVTBL parent_vtbl;

static SV *
child_handle(pTHX_ const char *classname, void *handle, SV *parent)
{
    SV *obj = sv_setref_pv(newSV(0), classname, handle);

    /* parent must outlive child */
    sv_magicext(SvRV(obj), SvRV(parent), PERL_MAGIC_ext, &parent_vtbl, NULL, 0);
    return obj;
}

static SV *
parent_of(SV *sv)
{
    MAGIC *mg;

    for (mg = SvMAGIC(sv); mg; mg = mg->mg_moremagic)
        if (mg->mg_type == PERL_MAGIC_ext && mg->mg_obj
            && SvOBJECT(mg->mg_obj) && SvTYPE(mg->mg_obj) == SVt_PVMG)
            return mg->mg_obj;
    return NULL;
}

/* Ceph::Rados links io contexts to their cluster the same way */
static bool
cluster_gone(pTHX_ SV *obj)
{
    SV *sv = SvRV(obj);
    SV *parent;

    while ((parent = parent_of(sv)))
        sv = parent;
    return !SvIV(sv);
}

MODULE = Ceph::Rados::Striper		PACKAGE = Ceph::Rados::Striper

INCLUDE: const-xs.inc

SV *
create(io)
    rados_ioctx_t *  io
  PREINIT:
    rados_striper_t  striper;
    int              err;
  CODE:
    err = rados_striper_create(io, &striper);
    if (err < 0)
        croak("cannot create rados striper: %s", strerror(-err));
    RETVAL = child_handle(aTHX_ "Ceph::Rados::Striper", striper, ST(0));
  OUTPUT:
    RETVAL

int
_object_layout(striper, stripe_unit, stripe_count, object_size)
    rados_striper_t  striper
    unsigned int     stripe_unit
    unsigned int     stripe_count
    unsigned int     object_size
  PREINIT:
    int              err;
  CODE:
    err = rados_striper_set_object_layout_stripe_unit(striper, stripe_unit);
    if (err < 0)
        croak("cannot set rados stripe unit to %u: %s", stripe_unit, strerror(-err));
    err = rados_striper_set_object_layout_stripe_count(striper, stripe_count);
    if (err < 0)
        croak("cannot set rados stripe count to %u: %s", stripe_count, strerror(-err));
    err = rados_striper_set_object_layout_object_size(striper, object_size);
    if (err < 0)
        croak("cannot set rados object size to %u: %s", object_size, strerror(-err));
    RETVAL = err;
  OUTPUT:
    RETVAL

int
_write(striper, soid, data, len, off)
    rados_striper_t  striper
    const char *     soid
    SV *             data
    size_t           len
    uint64_t         off
  PREINIT:
    const char *     buf;
    STRLEN           avail;
    int              err;
  CODE:
    buf = SvPVbyte(data, avail);
    if (len > avail)
        len = avail;
    err = rados_striper_write(striper, soid, buf, len, off);
    if (err < 0)
        croak("cannot write striped object '%s': %s", soid, strerror(-err));
    RETVAL = (err == 0) || (err == len);
  OUTPUT:
    RETVAL

int
_write_full(striper, soid, data, len)
    rados_striper_t  striper
    const char *     soid
    SV *             data
    size_t           len
  PREINIT:
    const char *     buf;
    STRLEN           avail;
    int              err;
  CODE:
    buf = SvPVbyte(data, avail);
    if (len > avail)
        len = avail;
    err = rados_striper_write_full(striper, soid, buf, len);
    if (err < 0)
        croak("cannot write striped object '%s': %s", soid, strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

uint64_t
_write_from_fh(striper, soid, fh, psize, debug=false, chk_sz=1024*1024)
    rados_striper_t  striper
    const char *     soid
    SV *             fh
    uint64_t         psize
    bool             debug
    size_t           chk_sz
  PREINIT:
    char *           buf;
    size_t           len;
    SSize_t          got;
    SSize_t          n;
    int              err;
    uint64_t         off;
  INIT:
    PerlIO *  io     = IoIFP(sv_2io(fh));
    uint64_t  retlen = 0;
  CODE:
    if (debug)
        fprintf(stderr, "preparing to write from FH to %s\n", soid);
    Newx(buf, chk_sz, char);
    SAVEFREEPV(buf);
    for (off=0; off<psize; off+=got) {
        len = psize - off < chk_sz ? psize - off : chk_sz;
        for (got=0; (size_t)got<len; got+=n) {
            n = PerlIO_read(io, buf+got, len-got);
            if (n < 0 || (n == 0 && PerlIO_error(io)))
                croak("cannot read from filehandle: %s", strerror(errno));
            if (n == 0)
                break;
        }
        if (got == 0)
            break;
        if (debug)
            fprintf(stderr, "writing %" PRIu64 "-%" PRIu64 " / %" PRIu64 " bytes from FH to %s\n", off, off+got, psize, soid);
        err = off ? rados_striper_write(striper, soid, buf, got, off)
                  : rados_striper_write_full(striper, soid, buf, got);
        if (err < 0)
            croak("cannot write striped object '%s': %s", soid, strerror(-err));
        retlen += got;
    }
    if (debug)
        fprintf(stderr, "wrote %" PRIu64 " bytes from FH to %s\n", retlen, soid);
    RETVAL = retlen;
  OUTPUT:
    RETVAL

int
_append(striper, soid, data, len)
    rados_striper_t  striper
    const char *     soid
    SV *             data
    size_t           len
  PREINIT:
    const char *     buf;
    int              err;
  CODE:
    buf = SvPVbyte(data, len);
    err = rados_striper_append(striper, soid, buf, len);
    if (err < 0)
        croak("cannot append to striped object '%s': %s", soid, strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

void
_stat(striper, soid)
    rados_striper_t  striper
    const char *     soid
  PREINIT:
    uint64_t         psize;
    time_t           pmtime;
    int              err;
  PPCODE:
    err = rados_striper_stat(striper, soid, &psize, &pmtime);
    if (err < 0)
        croak("cannot stat object '%s': %s", soid, strerror(-err));
    XPUSHs(sv_2mortal(newSVuv(psize)));
    XPUSHs(sv_2mortal(newSVuv(pmtime)));

SV *
_read(striper, soid, len, off = 0)
    rados_striper_t  striper
    const char *     soid
    size_t           len
    uint64_t         off
  PREINIT:
    char *           buf;
    int              retlen;
  CODE:
    // rados_striper_read returns int, so refuse larger reads insteaad of overflowing it
    if (len > INT_MAX)
        croak("cannot read %zu bytes from object '%s' in one call", len, soid);
    Newx(buf, len, char);
    SAVEFREEPV(buf);
    retlen = rados_striper_read(striper, soid, buf, len, off);
    if (retlen < 0)
        croak("cannot read object '%s': %s", soid, strerror(-retlen));
    /* newSVpv treats len 0 as strlen(); newSVpvn does not */
    RETVAL = newSVpvn(buf, retlen);
  OUTPUT:
    RETVAL

uint64_t
_read_to_fh(striper, soid, fh, len = 0, off = 0, debug=false)
    rados_striper_t  striper
    const char *     soid
    SV *             fh
    size_t           len
    uint64_t         off
    bool             debug
  PREINIT:
    char *           buf;
    size_t           buflen;
    uint64_t         bufpos;
    uint64_t         end;
    uint64_t         psize;
    time_t           pmtime;
    int              got;
    SSize_t          wrote;
    int              err;
  INIT:
    PerlIO *  io     = IoOFP(sv_2io(fh));
    uint64_t  retlen = 0;
    size_t    chk_sz = 1024 * 1024;
  CODE:
    if (0 == len) {
        err = rados_striper_stat(striper, soid, &psize, &pmtime);
        if (err < 0)
            croak("cannot stat object '%s': %s", soid, strerror(-err));
        len = off < psize ? psize - off : 0;
    }
    end = off + len;
    if (debug)
        fprintf(stderr, "preparing to write %" PRIu64 "-%" PRIu64 " from %s to FH\n", off, end, soid);
    Newx(buf, chk_sz, char);
    SAVEFREEPV(buf);
    for (bufpos=off; bufpos<end; bufpos+=got) {
        buflen = end - bufpos < chk_sz ? end - bufpos : chk_sz;
        got = rados_striper_read(striper, soid, buf, buflen, bufpos);
        if (got < 0)
            croak("cannot read object '%s': %s", soid, strerror(-got));
        if (got == 0)
            break;
        if (debug)
            fprintf(stderr, "read %i of %zu bytes at offset %" PRIu64 " from %s\n", got, buflen, bufpos, soid);
        wrote = PerlIO_write(io, buf, got);
        if (wrote < 0)
            croak("cannot write to filehandle: %s", strerror(errno));
        if (wrote < got)
            croak("short write to filehandle: %zd of %i bytes", wrote, got);
        retlen += got;
    }
    RETVAL = retlen;
  OUTPUT:
    RETVAL


int
_remove(striper, soid)
    rados_striper_t  striper
    const char *     soid
  PREINIT:
    int              err;
  CODE:
    err = rados_striper_remove(striper, soid);
    if (err < 0)
        croak("cannot remove striped object '%s': %s", soid, strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

void
destroy(self)
    SV *  self
  PREINIT:
    SV *             ref;
    rados_striper_t  striper;
  CODE:
    if (!sv_isobject(self) || !sv_derived_from(self, "Ceph::Rados::Striper"))
        croak("destroy() called on a non Ceph::Rados::Striper object");
    ref = SvRV(self);
    striper = INT2PTR(rados_striper_t, SvIV(ref));
    // DESTROY will run after an explicit destroy, zero handle so DESTROY won't redundantly destroy it again
    if (striper) {
        /* the striper's cluster reference dangles after shutdown */
        if (!cluster_gone(aTHX_ self))
            rados_striper_destroy(striper);
        sv_setiv(ref, 0);
    }
