#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "trt_bridge.h"

MODULE = PDL::ML::Engine::TensorRT  PACKAGE = PDL::ML::Engine::TensorRT

void
_xs_set_device(IV device_id)
  CODE:
    char err[512] = {0};
    if (pdl_trt_set_device((int)device_id, err, sizeof(err)) != 0) {
      croak("PDL::ML::Engine::TensorRT: %s", err[0] ? err : "cudaSetDevice failed");
    }

IV
_xs_load(const char* path)
  CODE:
    char err[512] = {0};
    pdl_trt_ctx* ctx = pdl_trt_load_engine(path, err, sizeof(err));
    if (!ctx) croak("PDL::ML::Engine::TensorRT: %s", err[0] ? err : "load failed");
    RETVAL = PTR2IV(ctx);
  OUTPUT:
    RETVAL

void
_xs_free(IV ptr)
  CODE:
    if (ptr) pdl_trt_free(INT2PTR(pdl_trt_ctx*, ptr));

SV*
_xs_io_info(IV ptr)
  CODE:
    pdl_trt_ctx* ctx = INT2PTR(pdl_trt_ctx*, ptr);
    if (!ctx) croak("PDL::ML::Engine::TensorRT: null context");
    int count = pdl_trt_io_count(ctx);
    AV* inputs  = newAV();
    AV* outputs = newAV();
    char err[512] = {0};
    for (int i = 0; i < count; ++i) {
      char name[256] = {0};
      int is_output = 0;
      int dtype_code = 0;
      int64_t dims[16];
      int ndims = 0;
      if (pdl_trt_tensor_info(ctx, i, name, sizeof(name), &is_output, &dtype_code,
                              dims, 16, &ndims, err, sizeof(err)) != 0) {
        SvREFCNT_dec((SV*)inputs);
        SvREFCNT_dec((SV*)outputs);
        croak("PDL::ML::Engine::TensorRT: %s", err[0] ? err : "tensor_info failed");
      }
      HV* entry = newHV();
      hv_stores(entry, "name", newSVpv(name, 0));
      hv_stores(entry, "dtype_code", newSViv(dtype_code));
      AV* dims_av = newAV();
      int ncopy = ndims < 16 ? ndims : 16;
      for (int d = 0; d < ncopy; ++d) {
        av_push(dims_av, newSViv((IV)dims[d]));
      }
      hv_stores(entry, "dims", newRV_noinc((SV*)dims_av));
      av_push(is_output ? outputs : inputs, newRV_noinc((SV*)entry));
    }
    HV* res = newHV();
    hv_stores(res, "inputs",  newRV_noinc((SV*)inputs));
    hv_stores(res, "outputs", newRV_noinc((SV*)outputs));
    RETVAL = newRV_noinc((SV*)res);
  OUTPUT:
    RETVAL

void
_xs_set_input_shape(IV ptr, const char* name, AV* dims_av)
  CODE:
    pdl_trt_ctx* ctx = INT2PTR(pdl_trt_ctx*, ptr);
    if (!ctx) croak("PDL::ML::Engine::TensorRT: null context");
    SSize_t len = av_len(dims_av) + 1;
    if (len < 0 || len > 16) croak("PDL::ML::Engine::TensorRT: invalid rank");
    int64_t dims[16];
    for (SSize_t i = 0; i < len; ++i) {
      SV** elem = av_fetch(dims_av, i, 0);
      dims[i] = (elem && *elem) ? (int64_t)SvIV(*elem) : 0;
    }
    char err[512] = {0};
    if (pdl_trt_set_input_shape(ctx, name, dims, (int)len, err, sizeof(err)) != 0) {
      croak("PDL::ML::Engine::TensorRT: %s", err[0] ? err : "set_input_shape failed");
    }

SV*
_xs_exec_tensor_shape(IV ptr, const char* name)
  CODE:
    pdl_trt_ctx* ctx = INT2PTR(pdl_trt_ctx*, ptr);
    if (!ctx) croak("PDL::ML::Engine::TensorRT: null context");
    int64_t dims[16];
    int ndims = 0;
    char err[512] = {0};
    if (pdl_trt_exec_tensor_shape(ctx, name, dims, 16, &ndims, err, sizeof(err)) != 0) {
      croak("PDL::ML::Engine::TensorRT: %s", err[0] ? err : "exec_tensor_shape failed");
    }
    AV* dims_av = newAV();
    int ncopy = ndims < 16 ? ndims : 16;
    for (int d = 0; d < ncopy; ++d) {
      av_push(dims_av, newSViv((IV)dims[d]));
    }
    RETVAL = newRV_noinc((SV*)dims_av);
  OUTPUT:
    RETVAL

SV*
_xs_run_named(IV ptr, AV* in_names_av, AV* in_bufs_av, AV* out_names_av, AV* out_bytes_av)
  CODE:
    pdl_trt_ctx* ctx = INT2PTR(pdl_trt_ctx*, ptr);
    if (!ctx) croak("PDL::ML::Engine::TensorRT: null context");
    int n_in  = (int)(av_len(in_names_av) + 1);
    int n_out = (int)(av_len(out_names_av) + 1);
    if (n_in <= 0 || n_in != (int)(av_len(in_bufs_av) + 1)) {
      croak("PDL::ML::Engine::TensorRT: mismatched input names/buffers");
    }
    if (n_out <= 0 || n_out != (int)(av_len(out_bytes_av) + 1)) {
      croak("PDL::ML::Engine::TensorRT: mismatched output names/byte sizes");
    }
    const char** in_names  = NULL;
    const void** in_ptrs   = NULL;
    size_t*      in_bytes  = NULL;
    const char** out_names = NULL;
    void**       out_ptrs  = NULL;
    size_t*      out_bytes = NULL;
    Newx(in_names,  n_in,  const char*);
    Newx(in_ptrs,   n_in,  const void*);
    Newx(in_bytes,  n_in,  size_t);
    Newx(out_names, n_out, const char*);
    Newx(out_ptrs,  n_out, void*);
    Newx(out_bytes, n_out, size_t);
    AV* out_av = newAV();
    for (int i = 0; i < n_in; ++i) {
      SV** nsv = av_fetch(in_names_av, i, 0);
      SV** bsv = av_fetch(in_bufs_av,  i, 0);
      STRLEN blen = 0;
      in_names[i] = (nsv && *nsv) ? SvPV_nolen(*nsv) : "";
      in_ptrs[i]  = (bsv && *bsv) ? (const void*)SvPVbyte(*bsv, blen) : NULL;
      in_bytes[i] = (size_t)blen;
    }
    for (int i = 0; i < n_out; ++i) {
      SV** nsv = av_fetch(out_names_av, i, 0);
      SV** ssv = av_fetch(out_bytes_av, i, 0);
      size_t nb = (ssv && *ssv) ? (size_t)SvUV(*ssv) : 0;
      out_names[i] = (nsv && *nsv) ? SvPV_nolen(*nsv) : "";
      out_bytes[i] = nb;
      SV* osv = newSV(nb > 0 ? nb : 1);
      SvPOK_only(osv);
      SvCUR_set(osv, nb);
      out_ptrs[i] = (void*)SvPVX(osv);
      av_push(out_av, osv);
    }
    char err[512] = {0};
    int rc = pdl_trt_run_named(ctx, n_in, in_names, in_ptrs, in_bytes,
                               n_out, out_names, out_ptrs, out_bytes,
                               err, sizeof(err));
    Safefree(in_names);
    Safefree(in_ptrs);
    Safefree(in_bytes);
    Safefree(out_names);
    Safefree(out_ptrs);
    Safefree(out_bytes);
    if (rc != 0) {
      SvREFCNT_dec((SV*)out_av);
      croak("PDL::ML::Engine::TensorRT: %s", err[0] ? err : "run_named failed");
    }
    RETVAL = newRV_noinc((SV*)out_av);
  OUTPUT:
    RETVAL

SV*
_xs_run_f32(IV ptr, SV* in_bytes, UV in_nelem, UV out_nelem)
  CODE:
    if (in_nelem > SIZE_MAX / sizeof(float) || out_nelem > SIZE_MAX / sizeof(float)) {
      croak("PDL::ML::Engine::TensorRT: tensor size overflow");
    }
    size_t in_needed  = (size_t)in_nelem * sizeof(float);
    size_t out_needed = (size_t)out_nelem * sizeof(float);
    STRLEN len = 0;
    const float* in_p = (const float*)SvPVbyte(in_bytes, len);
    if ((size_t)len < in_needed) {
      croak("PDL::ML::Engine::TensorRT: input buffer too small (%zu < %zu)", (size_t)len, in_needed);
    }
    SV* out_sv = newSV(out_needed > 0 ? out_needed : 1);
    SvPOK_only(out_sv);
    SvCUR_set(out_sv, out_needed);
    float* out_p = (float*)SvPVX(out_sv);
    char err[512] = {0};
    if (pdl_trt_run_f32(INT2PTR(pdl_trt_ctx*, ptr), in_p, (size_t)in_nelem, out_p, (size_t)out_nelem, err, sizeof(err)) != 0) {
      SvREFCNT_dec(out_sv);
      croak("PDL::ML::Engine::TensorRT: %s", err[0] ? err : "run failed");
    }
    RETVAL = out_sv;
  OUTPUT:
    RETVAL
