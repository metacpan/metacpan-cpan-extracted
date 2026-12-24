#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include "dlpack/dlpack.h"

static pthread_mutex_t g_dlpack_lock = PTHREAD_MUTEX_INITIALIZER;
static int g_dlpack_atfork_registered = 0;

#ifndef _WIN32
static void dlpack_atfork_prepare(void) { pthread_mutex_lock(&g_dlpack_lock); }
static void dlpack_atfork_parent(void)  { pthread_mutex_unlock(&g_dlpack_lock); }
static void dlpack_atfork_child(void)   { pthread_mutex_init(&g_dlpack_lock, NULL); }
#endif

static void ensure_dlpack_init(void) {
  pthread_mutex_lock(&g_dlpack_lock);
#ifndef _WIN32
  if (!g_dlpack_atfork_registered) {
    pthread_atfork(dlpack_atfork_prepare, dlpack_atfork_parent, dlpack_atfork_child);
    g_dlpack_atfork_registered = 1;
  }
#else
  g_dlpack_atfork_registered = 1;
#endif
  pthread_mutex_unlock(&g_dlpack_lock);
}

typedef struct {
  int64_t* shape;
  int64_t* strides;
  void*    owned_data;
  SV*      owner_sv;
} PdlDlpackCtx;

static void pdl_dlpack_deleter(DLManagedTensor* mt) {
  dTHX;
  PdlDlpackCtx* ctx;
  if (!mt) return;
  ctx = (PdlDlpackCtx*)mt->manager_ctx;
  if (ctx) {
    if (ctx->shape)      PerlMemShared_free(ctx->shape);
    if (ctx->strides)    PerlMemShared_free(ctx->strides);
    if (ctx->owned_data) PerlMemShared_free(ctx->owned_data);
    if (ctx->owner_sv)   SvREFCNT_dec(ctx->owner_sv);
    PerlMemShared_free(ctx);
  }
  PerlMemShared_free(mt);
}

MODULE = PDL::ML::NDArray  PACKAGE = PDL::ML::NDArray

PROTOTYPES: DISABLE

BOOT:
  ensure_dlpack_init();

IV
_has_dlpack_xs()
  CODE:
    RETVAL = 1;
  OUTPUT:
    RETVAL

SV*
_dlpack_capsule_create(data_ptr, device_type, device_id, dtype_code, dtype_bits, shape_av, strides_av, byte_offset, owner_sv)
    UV data_ptr
    IV device_type
    IV device_id
    IV dtype_code
    IV dtype_bits
    AV* shape_av
    AV* strides_av
    UV byte_offset
    SV* owner_sv
  PREINIT:
    DLManagedTensor* mt;
    PdlDlpackCtx* ctx;
    SSize_t ndim, i;
    SV* cap;
  CODE:
    ndim = av_len(shape_av) + 1;
    if (ndim < 0) croak("shape must be a valid arrayref");
    mt  = (DLManagedTensor*)PerlMemShared_calloc(1, sizeof(DLManagedTensor));
    ctx = (PdlDlpackCtx*)PerlMemShared_calloc(1, sizeof(PdlDlpackCtx));
    if (!mt || !ctx) {
      if (mt)  PerlMemShared_free(mt);
      if (ctx) PerlMemShared_free(ctx);
      croak("out of memory allocating DLManagedTensor");
    }
    ctx->shape   = ndim > 0 ? (int64_t*)PerlMemShared_calloc((size_t)ndim, sizeof(int64_t)) : NULL;
    ctx->strides = ndim > 0 ? (int64_t*)PerlMemShared_calloc((size_t)ndim, sizeof(int64_t)) : NULL;
    if (ndim > 0 && (!ctx->shape || !ctx->strides)) {
      if (ctx->shape)   PerlMemShared_free(ctx->shape);
      if (ctx->strides) PerlMemShared_free(ctx->strides);
      PerlMemShared_free(ctx);
      PerlMemShared_free(mt);
      croak("out of memory allocating DLPack shape/strides");
    }
    for (i = 0; i < ndim; ++i) {
      SV** svp = av_fetch(shape_av, i, 0);
      ctx->shape[i] = svp && *svp ? (int64_t)SvIV(*svp) : 0;
    }
    for (i = 0; i < ndim; ++i) {
      SV** svp = av_fetch(strides_av, i, 0);
      ctx->strides[i] = svp && *svp ? (int64_t)SvIV(*svp) : 0;
    }
    if (SvOK(owner_sv)) {
      SvREFCNT_inc(owner_sv);
      ctx->owner_sv = owner_sv;
    }
    mt->dl_tensor.data = INT2PTR(void*, data_ptr);
    mt->dl_tensor.device.device_type = (DLDeviceType)device_type;
    mt->dl_tensor.device.device_id   = (int32_t)device_id;
    mt->dl_tensor.ndim = (int32_t)ndim;
    mt->dl_tensor.dtype.code  = (uint8_t)dtype_code;
    mt->dl_tensor.dtype.bits  = (uint8_t)dtype_bits;
    mt->dl_tensor.dtype.lanes = 1;
    mt->dl_tensor.shape   = ctx->shape;
    mt->dl_tensor.strides = ctx->strides;
    mt->dl_tensor.byte_offset = (uint64_t)byte_offset;
    mt->manager_ctx = ctx;
    mt->deleter     = pdl_dlpack_deleter;

    cap = newSV(0);
    sv_setref_pv(cap, "PDL::ML::NDArray::DLPackCapsule", (void*)mt);
    RETVAL = cap;
  OUTPUT:
    RETVAL

HV*
_dlpack_capsule_inspect(cap_sv)
    SV* cap_sv
  PREINIT:
    DLManagedTensor* mt;
    HV* info;
    AV* shape_av;
    AV* strides_av;
    int32_t i;
  CODE:
    if (!sv_derived_from(cap_sv, "PDL::ML::NDArray::DLPackCapsule")) {
      croak("Expected PDL::ML::NDArray::DLPackCapsule");
    }
    mt = INT2PTR(DLManagedTensor*, SvIV((SV*)SvRV(cap_sv)));
    if (!mt) croak("DLPackCapsule has already been consumed or freed");
    info = newHV();
    hv_stores(info, "data_ptr",    newSVuv(PTR2UV(mt->dl_tensor.data)));
    hv_stores(info, "device_type", newSViv((IV)mt->dl_tensor.device.device_type));
    hv_stores(info, "device_id",   newSViv((IV)mt->dl_tensor.device.device_id));
    hv_stores(info, "dtype_code",  newSViv((IV)mt->dl_tensor.dtype.code));
    hv_stores(info, "dtype_bits",  newSViv((IV)mt->dl_tensor.dtype.bits));
    hv_stores(info, "byte_offset", newSVuv((UV)mt->dl_tensor.byte_offset));
    shape_av   = newAV();
    strides_av = newAV();
    for (i = 0; i < mt->dl_tensor.ndim; ++i) {
      av_push(shape_av, newSViv((IV)mt->dl_tensor.shape[i]));
      av_push(strides_av, newSViv((IV)(mt->dl_tensor.strides ? mt->dl_tensor.strides[i] : 0)));
    }
    hv_stores(info, "shape",   newRV_noinc((SV*)shape_av));
    hv_stores(info, "strides", newRV_noinc((SV*)strides_av));
    RETVAL = info;
  OUTPUT:
    RETVAL

MODULE = PDL::ML::NDArray  PACKAGE = PDL::ML::NDArray::DLPackCapsule

void
DESTROY(self_sv)
    SV* self_sv
  PREINIT:
    DLManagedTensor* mt;
  CODE:
    if (!SvROK(self_sv)) return;
    mt = INT2PTR(DLManagedTensor*, SvIV((SV*)SvRV(self_sv)));
    if (mt) {
      sv_setiv((SV*)SvRV(self_sv), 0);
      if (mt->deleter) mt->deleter(mt);
    }
