#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <limits.h>
#include <rados/librados.h>

#include "const-c.inc"

#if !defined(_STDINT_H) && !defined(__WORDSIZE)
// stdint.h and bits/types.h also have these:
typedef unsigned long long uint64_t;
typedef unsigned int       uint32_t;
#endif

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

static bool
cluster_gone(pTHX_ SV *obj)
{
    SV *sv = SvRV(obj);
    MAGIC *mg;

    while ((mg = mg_findext(sv, PERL_MAGIC_ext, &parent_vtbl)))
        sv = mg->mg_obj;
    return !SvIV(sv);
}

static void *
take_handle(pTHX_ SV *self, const char *classname, const char *method)
{
    SV *ref;
    void *handle;

    if (!sv_isobject(self) || SvTYPE(SvRV(self)) != SVt_PVMG
        || !sv_derived_from(self, classname))
        croak("%s() called on a non %s object", method, classname);
    ref = SvRV(self);
    handle = INT2PTR(void *, SvIV(ref));
    if (handle)
        sv_setiv(ref, 0);
    return handle;
}

MODULE = Ceph::Rados		PACKAGE = Ceph::Rados

INCLUDE: const-xs.inc

rados_t
create(id = &PL_sv_undef)
    SV *             id
  PREINIT:
    rados_t          cluster;
    int              err;
  CODE:
    err = rados_create(&cluster, SvOK(id) ? pv_no_nul(aTHX_ id, "id") : NULL);
    if (err < 0)
        croak("cannot create a cluster handle: %s", strerror(-err));
    RETVAL = cluster;
  OUTPUT:
    RETVAL

int
set_config_file(cluster, path = NULL)
    rados_t *        cluster
    const char *     path
  PREINIT:
    int              err;
  CODE:
    err = rados_conf_read_file(cluster, path);
    if (err < 0)
        croak("cannot read config file '%s': %s", path, strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

int
set_config_option(cluster, option, value)
    rados_t          cluster
    const char *     option
    const char *     value
  PREINIT:
    int              err;
  CODE:
    err = rados_conf_set(cluster, option, value);
    if (err < 0)
        croak("cannot set config option '%s': %s", option, strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

int
connect(cluster)
    rados_t          cluster
  PREINIT:
    int              err;
  CODE:
    err = rados_connect(cluster);
    if (err < 0)
        croak("cannot connect to cluster: %s", strerror(-err));
    RETVAL = err == 0;
  OUTPUT:
    RETVAL

void
shutdown(self)
    SV *             self
  PREINIT:
    rados_t          cluster;
  CODE:
    cluster = take_handle(aTHX_ self, "Ceph::Rados", "shutdown");
    if (cluster)
        rados_shutdown(cluster);

INCLUDE: XS/IO.xs
INCLUDE: XS/List.xs

