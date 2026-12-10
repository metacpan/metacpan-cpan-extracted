#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "litert_bridge.h"

MODULE = PDL::ML::Engine::LiteRT  PACKAGE = PDL::ML::Engine::LiteRT

int
_xs_has_gpu_delegate()
  CODE:
    RETVAL = pdl_litert_has_gpu_delegate();
  OUTPUT:
    RETVAL

int
_xs_has_edgetpu()
  CODE:
    RETVAL = pdl_litert_has_edgetpu();
  OUTPUT:
    RETVAL

IV
_xs_load(const char* path, int delegate_mode, int num_threads)
  CODE:
    char err[512] = {0};
    pdl_litert_ctx* ctx = pdl_litert_load(path, delegate_mode, num_threads, err, sizeof(err));
    if (!ctx) croak("PDL::ML::Engine::LiteRT: %s", err[0] ? err : "load failed");
    RETVAL = PTR2IV(ctx);
  OUTPUT:
    RETVAL

void
_xs_free(IV ptr)
  CODE:
    if (ptr) pdl_litert_free(INT2PTR(pdl_litert_ctx*, ptr));

SV*
_xs_io_info(IV ptr, int is_input)
  CODE:
    pdl_litert_ctx* ctx = INT2PTR(pdl_litert_ctx*, ptr);
    int count = is_input ? pdl_litert_input_count(ctx) : pdl_litert_output_count(ctx);
    AV* res = newAV();
    for (int i = 0; i < count; ++i) {
      const char* name = "";
      int dtype = -1;
      const int* dims = NULL;
      int ndims = 0;
      size_t bytes = 0;
      if (pdl_litert_tensor_info(ctx, is_input, i, &name, &dtype, &dims, &ndims, &bytes) == 0) {
        HV* h = newHV();
        hv_stores(h, "name", newSVpv(name, 0));
        hv_stores(h, "dtype", newSViv(dtype));
        hv_stores(h, "bytes", newSVuv((UV)bytes));
        hv_stores(h, "index", newSViv(i));
        AV* da = newAV();
        for (int d = ndims - 1; d >= 0; --d) av_push(da, newSViv(dims[d]));
        hv_stores(h, "dims", newRV_noinc((SV*)da));
        av_push(res, newRV_noinc((SV*)h));
      }
    }
    RETVAL = newRV_noinc((SV*)res);
  OUTPUT:
    RETVAL

void
_xs_set_input_raw(IV ptr, int idx, SV* raw_sv)
  CODE:
    STRLEN len = 0;
    const char* buf = SvPVbyte(raw_sv, len);
    char err[512] = {0};
    if (pdl_litert_set_input_raw(INT2PTR(pdl_litert_ctx*, ptr), idx, buf, (size_t)len, err, sizeof(err)) != 0) {
      croak("PDL::ML::Engine::LiteRT: %s", err[0] ? err : "set_input failed");
    }

void
_xs_invoke(IV ptr)
  CODE:
    char err[512] = {0};
    if (pdl_litert_invoke(INT2PTR(pdl_litert_ctx*, ptr), err, sizeof(err)) != 0) {
      croak("PDL::ML::Engine::LiteRT: %s", err[0] ? err : "invoke failed");
    }

SV*
_xs_get_output_raw(IV ptr, int idx, UV nbytes)
  CODE:
    SV* out_sv = newSV(nbytes > 0 ? (STRLEN)nbytes : 1);
    SvPOK_only(out_sv);
    SvCUR_set(out_sv, (STRLEN)nbytes);
    char err[512] = {0};
    if (pdl_litert_get_output_raw(INT2PTR(pdl_litert_ctx*, ptr), idx, SvPVX(out_sv), (size_t)nbytes, err, sizeof(err)) != 0) {
      SvREFCNT_dec(out_sv);
      croak("PDL::ML::Engine::LiteRT: %s", err[0] ? err : "get_output failed");
    }
    RETVAL = out_sv;
  OUTPUT:
    RETVAL

UV
_xs_output_nelem(IV ptr, int idx)
  CODE:
    RETVAL = (UV)pdl_litert_output_nelem(INT2PTR(pdl_litert_ctx*, ptr), idx);
  OUTPUT:
    RETVAL

SV*
_xs_run_f32(IV ptr, SV* in_bytes, UV in_nelem, UV out_nelem)
  CODE:
    if (in_nelem > SIZE_MAX / sizeof(float) || out_nelem > SIZE_MAX / sizeof(float)) {
      croak("PDL::ML::Engine::LiteRT: tensor size overflow");
    }
    size_t in_needed  = (size_t)in_nelem * sizeof(float);
    size_t out_needed = (size_t)out_nelem * sizeof(float);
    STRLEN len = 0;
    const float* in_p = (const float*)SvPVbyte(in_bytes, len);
    if ((size_t)len < in_needed) {
      croak("PDL::ML::Engine::LiteRT: input buffer too small (%zu < %zu)", (size_t)len, in_needed);
    }
    SV* out_sv = newSV(out_needed > 0 ? out_needed : 1);
    SvPOK_only(out_sv);
    SvCUR_set(out_sv, out_needed);
    float* out_p = (float*)SvPVX(out_sv);
    char err[512] = {0};
    if (pdl_litert_run_f32(INT2PTR(pdl_litert_ctx*, ptr), in_p, (size_t)in_nelem, out_p, (size_t)out_nelem, err, sizeof(err)) != 0) {
      SvREFCNT_dec(out_sv);
      croak("PDL::ML::Engine::LiteRT: %s", err[0] ? err : "run failed");
    }
    RETVAL = out_sv;
  OUTPUT:
    RETVAL
