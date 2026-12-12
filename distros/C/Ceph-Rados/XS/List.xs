#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <rados/librados.h>

MODULE = Ceph::Rados    	PACKAGE = Ceph::Rados::List

SV *
open_ctx(io)
    rados_ioctx_t    io
  PREINIT:
    rados_list_ctx_t ctx;
    int              err;
  CODE:
    err = rados_nobjects_list_open(io, &ctx);
    if (err < 0)
        croak("cannot open object list: %s", strerror(-err));
    RETVAL = child_handle(aTHX_ "Ceph::Rados::List", ctx, ST(0));
  OUTPUT:
    RETVAL

uint32_t
pos(ctx)
    rados_list_ctx_t ctx
  CODE:
    RETVAL = rados_nobjects_list_get_pg_hash_position(ctx);
  OUTPUT:
    RETVAL

uint32_t
seek(ctx, pos)
    rados_list_ctx_t ctx
    uint32_t         pos
  CODE:
    RETVAL = rados_nobjects_list_seek(ctx, pos);
  OUTPUT:
    RETVAL

SV *
next(ctx)
    rados_list_ctx_t ctx
  PREINIT:
    const char *     entry;
    const char *     key;
    const char *     nspace;
    int              err;
  CODE:
    err = rados_nobjects_list_next(ctx, &entry, &key, &nspace);
    if (err == -ENOENT) {
        RETVAL = &PL_sv_undef;
    } else if (err < 0) {
        croak("cannot read object list: %s", strerror(-err));
    } else {
        RETVAL = newSVpv(entry, 0);
    }
  OUTPUT:
    RETVAL

void
close(self)
    SV *             self
  PREINIT:
    rados_list_ctx_t ctx;
  CODE:
    ctx = take_handle(aTHX_ self, "Ceph::Rados::List", "close");
    if (ctx)
        rados_nobjects_list_close(ctx);
