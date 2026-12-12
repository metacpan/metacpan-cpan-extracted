#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <rados/librados.h>

MODULE = Ceph::Rados    	PACKAGE = Ceph::Rados::IO

SV *
create(cluster, pool_name)
    rados_t *        cluster
    const char *     pool_name
  PREINIT:
    rados_ioctx_t    io;
    int              err;
  CODE:
    err = rados_ioctx_create(cluster, pool_name, &io);
    if (err < 0)
        croak("cannot open rados pool '%s': %s", pool_name, strerror(-err));
    RETVAL = child_handle(aTHX_ "Ceph::Rados::IO", io, ST(0));
  OUTPUT:
    RETVAL

int
_write(io, oid, data, len, off)
    rados_ioctx_t    io
    const char *     oid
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
    err = rados_write(io, oid, buf, len, off);
    if (err < 0)
        croak("cannot write object '%s': %s", oid, strerror(-err));
    RETVAL = (err == 0) || (err == len);
  OUTPUT:
    RETVAL

int
_write_full(io, oid, data, len)
    rados_ioctx_t    io
    const char *     oid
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
    err = rados_write_full(io, oid, buf, len);
    if (err < 0)
        croak("cannot write object '%s': %s", oid, strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

uint64_t
_write_from_fh(ioctx, oid, fh, psize, debug=false, chk_sz=1024*1024)
    rados_ioctx_t  ioctx
    const char *     oid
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
    Newx(buf, chk_sz, char);
    SAVEFREEPV(buf);
  CODE:
    if (debug)
        fprintf(stderr, "preparing to write from FH to %s\n", oid);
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
            fprintf(stderr, "writing %" PRIu64 "-%" PRIu64 " / %" PRIu64 " bytes from FH to %s\n", off, off+got, psize, oid);
        err = off ? rados_write(ioctx, oid, buf, got, off)
                  : rados_write_full(ioctx, oid, buf, got);
        if (err < 0)
            croak("cannot write object '%s': %s", oid, strerror(-err));
        retlen += got;
    }
    if (debug)
        fprintf(stderr, "wrote %" PRIu64 " bytes from FH to %s\n", retlen, oid);
    RETVAL = retlen;
  OUTPUT:
    RETVAL

int
_append(io, oid, data, len)
    rados_ioctx_t    io
    const char *     oid
    SV *             data
    size_t           len
  PREINIT:
    const char *     buf;
    int              err;
  CODE:
    buf = SvPVbyte(data, len);
    err = rados_append(io, oid, buf, len);
    if (err < 0)
        croak("cannot append to object '%s': %s", oid, strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

void
_stat(io, oid)
    rados_ioctx_t    io
    const char *     oid
  PREINIT:
    uint64_t         size;
    time_t           mtime;
    int              err;
  PPCODE:
    err = rados_stat(io, oid, &size, &mtime);
    if (err < 0)
        croak("cannot stat object '%s': %s", oid, strerror(-err));
    XPUSHs(sv_2mortal(newSVuv(size)));
    XPUSHs(sv_2mortal(newSVuv(mtime)));


SV *
_read(io, oid, len, off = 0)
    rados_ioctx_t    io
    const char *     oid
    size_t           len
    uint64_t         off
  PREINIT:
    char *           buf;
    int              retlen;
    uint64_t         size;
    time_t           mtime;
  CODE:
    if (len > INT_MAX)
        croak("cannot read %zu bytes from object '%s' in one call", len, oid);
    if (len == 0) {
        /* OSDs read a zero-length extent to end of object */
        /* https://github.com/ceph/ceph/blob/main/src/osd/PrimaryLogPG.cc */
        retlen = rados_stat(io, oid, &size, &mtime);
        if (retlen < 0)
            croak("cannot read object '%s': %s", oid, strerror(-retlen));
        RETVAL = newSVpvn("", 0);
    } else {
        Newx(buf, len, char);
        SAVEFREEPV(buf);
        retlen = rados_read(io, oid, buf, len, off);
        if (retlen < 0)
            croak("cannot read object '%s': %s", oid, strerror(-retlen));
        RETVAL = newSVpvn(buf, retlen);
    }
  OUTPUT:
    RETVAL

uint64_t
_read_to_fh(ioctx, oid, fh, len = 0, off = 0, debug=false)
    rados_ioctx_t    ioctx
    const char *     oid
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
        err = rados_stat(ioctx, oid, &psize, &pmtime);
        if (err < 0)
            croak("cannot stat object '%s': %s", oid, strerror(-err));
        len = off < psize ? psize - off : 0;
    }
    end = off + len;
    if (debug)
        fprintf(stderr, "preparing to write %" PRIu64 "-%" PRIu64 " from %s to FH\n", off, end, oid);
    Newx(buf, chk_sz, char);
    SAVEFREEPV(buf);
    for (bufpos=off; bufpos<end; bufpos+=got) {
        buflen = end - bufpos < chk_sz ? end - bufpos : chk_sz;
        got = rados_read(ioctx, oid, buf, buflen, bufpos);
        if (got < 0)
            croak("cannot read object '%s': %s", oid, strerror(-got));
        if (got == 0)
            break;
        if (debug)
            fprintf(stderr, "read %i of %zu bytes at offset %" PRIu64 " from %s\n", got, buflen, bufpos, oid);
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


uint64_t
_pool_required_alignment(io)
    rados_ioctx_t    io
  PREINIT:
    uint64_t         req;
    int              err;
  CODE:
    err = rados_ioctx_pool_required_alignment2(io, &req);
    if (err < 0)
        croak("cannot rados_ioctx_pool_required_alignment2(): %s", strerror(-err));
    RETVAL = req;
  OUTPUT:
    RETVAL

int
remove(io, oid)
    rados_ioctx_t    io
    const char *     oid
  PREINIT:
    int              err;
  CODE:
    err = rados_remove(io, oid);
    if (err < 0)
        croak("cannot remove object '%s': %s", oid, strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

void
destroy(self)
    SV *             self
  PREINIT:
    rados_ioctx_t    io;
  CODE:
    io = take_handle(aTHX_ self, "Ceph::Rados::IO", "destroy");
    if (io)
        rados_ioctx_destroy(io);
