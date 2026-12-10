#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "libtorch_bridge.h"

MODULE = PDL::ML::Engine::LibTorch  PACKAGE = PDL::ML::Engine::LibTorch

int
has_cuda()
  CODE:
    RETVAL = pdl_torch_has_cuda();
  OUTPUT:
    RETVAL

IV
_xs_load(const char* path, int use_cuda)
  CODE:
    char err[512] = {0};
    pdl_torch_mod* m = pdl_torch_load(path, use_cuda, err, sizeof(err));
    if (!m) croak("PDL::ML::Engine::LibTorch: %s", err[0] ? err : "load failed");
    RETVAL = PTR2IV(m);
  OUTPUT:
    RETVAL

int
_xs_input_count(IV ptr)
  CODE:
    RETVAL = ptr ? pdl_torch_input_count(INT2PTR(pdl_torch_mod*, ptr)) : 1;
  OUTPUT:
    RETVAL

void
_xs_forward_typed(IV ptr, SV* in_bytes, int in_dtype, AV* dims_av)
  PPCODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch: handle is closed");
    STRLEN in_len = 0;
    const char* in_buf = SvPVbyte(in_bytes, in_len);
    int ndims = (int)(av_len(dims_av) + 1);
    int64_t* dims = NULL;
    Newx(dims, ndims > 0 ? ndims : 1, int64_t);
    for (int i = 0; i < ndims; ++i) {
      SV** svp = av_fetch(dims_av, i, 0);
      dims[i] = (svp && *svp) ? (int64_t)SvIV(*svp) : 1;
    }
    void* out_data = NULL;
    int out_dtype = 0;
    int64_t* out_dims = NULL;
    int out_ndims = 0;
    size_t out_nbytes = 0;
    char err[512] = {0};
    int rc = pdl_torch_forward_typed(
      INT2PTR(pdl_torch_mod*, ptr),
      in_buf, in_dtype, dims, ndims,
      &out_data, &out_dtype, &out_dims, &out_ndims, &out_nbytes,
      err, sizeof(err));
    Safefree(dims);
    if (rc != 0) croak("PDL::ML::Engine::LibTorch: %s", err[0] ? err : "forward failed");

    SV* raw_sv = newSVpvn((const char*)out_data, (STRLEN)out_nbytes);
    pdl_torch_free_raw(out_data);
    AV* odims_av = newAV();
    for (int i = 0; i < out_ndims; ++i) av_push(odims_av, newSViv((IV)out_dims[i]));
    pdl_torch_free_dims(out_dims);

    EXTEND(SP, 3);
    PUSHs(sv_2mortal(raw_sv));
    PUSHs(sv_2mortal(newSViv(out_dtype)));
    PUSHs(sv_2mortal(newRV_noinc((SV*)odims_av)));

void
_xs_free(IV ptr)
  CODE:
    if (ptr) pdl_torch_free(INT2PTR(pdl_torch_mod*, ptr));
