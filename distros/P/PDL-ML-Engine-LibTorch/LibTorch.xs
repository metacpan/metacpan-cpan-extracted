#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "libtorch_bridge.h"

static int64_t* av_to_dims(pTHX_ AV* av, int* out_ndims) {
  int ndims = (int)(av_len(av) + 1);
  int64_t* dims = NULL;
  Newx(dims, ndims > 0 ? ndims : 1, int64_t);
  for (int i = 0; i < ndims; ++i) {
    SV** svp = av_fetch(av, i, 0);
    dims[i] = (svp && *svp) ? (int64_t)SvIV(*svp) : 1;
  }
  *out_ndims = ndims;
  return dims;
}

MODULE = PDL::ML::Engine::LibTorch  PACKAGE = PDL::ML::Engine::LibTorch

int
has_cuda()
  CODE:
    RETVAL = pdl_torch_has_cuda();
  OUTPUT:
    RETVAL

int
has_mps()
  CODE:
    RETVAL = pdl_torch_has_mps();
  OUTPUT:
    RETVAL

void
manual_seed(UV seed)
  CODE:
    pdl_torch_manual_seed((uint64_t)seed);

IV
_xs_load(const char* path, const char* device)
  CODE:
    char err[512] = {0};
    pdl_torch_mod* m = pdl_torch_load(path, device, err, sizeof(err));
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
    int ndims = 0;
    int64_t* dims = av_to_dims(aTHX_ dims_av, &ndims);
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

IV
_xs_tensor_from_raw(SV* in_bytes, int dtype, AV* dims_av, const char* device, int requires_grad)
  CODE:
    STRLEN in_len = 0;
    const char* in_buf = SvPVbyte(in_bytes, in_len);
    int ndims = 0;
    int64_t* dims = av_to_dims(aTHX_ dims_av, &ndims);
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_from_raw(in_buf, dtype, dims, ndims, device, requires_grad, err, sizeof(err));
    Safefree(dims);
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "from_raw failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_zeros(AV* dims_av, int dtype, const char* device, int requires_grad)
  CODE:
    int ndims = 0;
    int64_t* dims = av_to_dims(aTHX_ dims_av, &ndims);
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_zeros(dims, ndims, dtype, device, requires_grad, err, sizeof(err));
    Safefree(dims);
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "zeros failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_ones(AV* dims_av, int dtype, const char* device, int requires_grad)
  CODE:
    int ndims = 0;
    int64_t* dims = av_to_dims(aTHX_ dims_av, &ndims);
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_ones(dims, ndims, dtype, device, requires_grad, err, sizeof(err));
    Safefree(dims);
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "ones failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_randn(AV* dims_av, int dtype, const char* device, int requires_grad)
  CODE:
    int ndims = 0;
    int64_t* dims = av_to_dims(aTHX_ dims_av, &ndims);
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_randn(dims, ndims, dtype, device, requires_grad, err, sizeof(err));
    Safefree(dims);
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "randn failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

void
_xs_tensor_free(IV ptr)
  CODE:
    if (ptr) pdl_torch_tensor_free(INT2PTR(pdl_torch_tensor*, ptr));

void
_xs_tensor_to_cpu_raw(IV ptr)
  PPCODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    void* out_data = NULL;
    int out_dtype = 0;
    int64_t* out_dims = NULL;
    int out_ndims = 0;
    size_t out_nbytes = 0;
    char err[512] = {0};
    int rc = pdl_torch_tensor_to_cpu_raw(
      INT2PTR(pdl_torch_tensor*, ptr),
      &out_data, &out_dtype, &out_dims, &out_ndims, &out_nbytes,
      err, sizeof(err));
    if (rc != 0) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "to_cpu_raw failed");

    SV* raw_sv = newSVpvn((const char*)out_data, (STRLEN)out_nbytes);
    pdl_torch_free_raw(out_data);
    AV* odims_av = newAV();
    for (int i = 0; i < out_ndims; ++i) av_push(odims_av, newSViv((IV)out_dims[i]));
    pdl_torch_free_dims(out_dims);

    EXTEND(SP, 3);
    PUSHs(sv_2mortal(raw_sv));
    PUSHs(sv_2mortal(newSViv(out_dtype)));
    PUSHs(sv_2mortal(newRV_noinc((SV*)odims_av)));

IV
_xs_tensor_to_device(IV ptr, const char* device)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_to_device(INT2PTR(pdl_torch_tensor*, ptr), device, err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "to_device failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_to_dtype(IV ptr, int dtype)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_to_dtype(INT2PTR(pdl_torch_tensor*, ptr), dtype, err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "to_dtype failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

UV
_xs_tensor_data_ptr(IV ptr)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    RETVAL = (UV)pdl_torch_tensor_data_ptr(INT2PTR(pdl_torch_tensor*, ptr));
  OUTPUT:
    RETVAL

void
_xs_tensor_info(IV ptr)
  PPCODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    int out_dtype = 0;
    int64_t* out_dims = NULL;
    int out_ndims = 0;
    int out_req_grad = 0;
    char devbuf[64] = {0};
    int rc = pdl_torch_tensor_info(
      INT2PTR(pdl_torch_tensor*, ptr),
      &out_dtype, &out_dims, &out_ndims, &out_req_grad, devbuf, sizeof(devbuf));
    if (rc != 0) croak("PDL::ML::Engine::LibTorch::Tensor: info failed");
    AV* odims_av = newAV();
    for (int i = 0; i < out_ndims; ++i) av_push(odims_av, newSViv((IV)out_dims[i]));
    pdl_torch_free_dims(out_dims);
    EXTEND(SP, 4);
    PUSHs(sv_2mortal(newSViv(out_dtype)));
    PUSHs(sv_2mortal(newRV_noinc((SV*)odims_av)));
    PUSHs(sv_2mortal(newSViv(out_req_grad)));
    PUSHs(sv_2mortal(newSVpv(devbuf, 0)));

IV
_xs_tensor_binop(int op, IV a, IV b)
  CODE:
    if (!a || !b) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_binop(op, INT2PTR(pdl_torch_tensor*, a), INT2PTR(pdl_torch_tensor*, b), err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "binop failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_scalar_op(int op, IV a, double scalar, int swap)
  CODE:
    if (!a) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_scalar_op(op, INT2PTR(pdl_torch_tensor*, a), scalar, swap, err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "scalar_op failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_unary(int op, IV a)
  CODE:
    if (!a) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_unary(op, INT2PTR(pdl_torch_tensor*, a), err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "unary failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_matmul(IV a, IV b)
  CODE:
    if (!a || !b) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_matmul(INT2PTR(pdl_torch_tensor*, a), INT2PTR(pdl_torch_tensor*, b), err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "matmul failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_transpose(IV a, IV dim0, IV dim1)
  CODE:
    if (!a) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_transpose(INT2PTR(pdl_torch_tensor*, a), (int64_t)dim0, (int64_t)dim1, err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "transpose failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_reshape(IV a, AV* dims_av)
  CODE:
    if (!a) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    int ndims = 0;
    int64_t* dims = av_to_dims(aTHX_ dims_av, &ndims);
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_reshape(INT2PTR(pdl_torch_tensor*, a), dims, ndims, err, sizeof(err));
    Safefree(dims);
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "reshape failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_reduce(int op, IV a)
  CODE:
    if (!a) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_reduce(op, INT2PTR(pdl_torch_tensor*, a), err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "reduce failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_argmax(IV a)
  CODE:
    if (!a) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    int64_t idx = pdl_torch_tensor_argmax(INT2PTR(pdl_torch_tensor*, a), err, sizeof(err));
    if (idx < 0) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "argmax failed");
    RETVAL = (IV)idx;
  OUTPUT:
    RETVAL

IV
_xs_tensor_softmax(IV a, IV dim)
  CODE:
    if (!a) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_softmax(INT2PTR(pdl_torch_tensor*, a), (int64_t)dim, err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "softmax failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_layer_norm(IV a, double eps)
  CODE:
    if (!a) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_layer_norm(INT2PTR(pdl_torch_tensor*, a), eps, err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "layer_norm failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_mse_loss(IV pred, IV target)
  CODE:
    if (!pred || !target) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_mse_loss(INT2PTR(pdl_torch_tensor*, pred), INT2PTR(pdl_torch_tensor*, target), err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "mse_loss failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

IV
_xs_tensor_cross_entropy(IV logits, IV targets)
  CODE:
    if (!logits || !targets) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_cross_entropy(INT2PTR(pdl_torch_tensor*, logits), INT2PTR(pdl_torch_tensor*, targets), err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "cross_entropy failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

void
_xs_tensor_backward(IV ptr)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    int rc = pdl_torch_tensor_backward(INT2PTR(pdl_torch_tensor*, ptr), err, sizeof(err));
    if (rc != 0) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "backward failed");

IV
_xs_tensor_grad(IV ptr)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* g = pdl_torch_tensor_grad(INT2PTR(pdl_torch_tensor*, ptr), err, sizeof(err));
    if (!g && err[0]) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err);
    RETVAL = PTR2IV(g);
  OUTPUT:
    RETVAL

IV
_xs_tensor_detach(IV ptr)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    char err[512] = {0};
    pdl_torch_tensor* t = pdl_torch_tensor_detach(INT2PTR(pdl_torch_tensor*, ptr), err, sizeof(err));
    if (!t) croak("PDL::ML::Engine::LibTorch::Tensor: %s", err[0] ? err : "detach failed");
    RETVAL = PTR2IV(t);
  OUTPUT:
    RETVAL

void
_xs_tensor_zero_grad(IV ptr)
  CODE:
    if (ptr) pdl_torch_tensor_zero_grad(INT2PTR(pdl_torch_tensor*, ptr));

void
_xs_tensor_set_requires_grad(IV ptr, int req)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::Tensor: handle is closed");
    pdl_torch_tensor_set_requires_grad(INT2PTR(pdl_torch_tensor*, ptr), req);

IV
_xs_adamw_new(AV* ptrs_av, double lr, double beta1, double beta2, double eps, double weight_decay)
  CODE:
    int n = (int)(av_len(ptrs_av) + 1);
    if (n <= 0) croak("PDL::ML::Engine::LibTorch::AdamW: at least one parameter tensor is required");
    pdl_torch_tensor** params = NULL;
    Newx(params, n, pdl_torch_tensor*);
    for (int i = 0; i < n; ++i) {
      SV** svp = av_fetch(ptrs_av, i, 0);
      IV p = (svp && *svp) ? SvIV(*svp) : 0;
      params[i] = INT2PTR(pdl_torch_tensor*, p);
    }
    char err[512] = {0};
    pdl_torch_optim* opt = pdl_torch_adamw_new(params, n, lr, beta1, beta2, eps, weight_decay, err, sizeof(err));
    Safefree(params);
    if (!opt) croak("PDL::ML::Engine::LibTorch::AdamW: %s", err[0] ? err : "adamw_new failed");
    RETVAL = PTR2IV(opt);
  OUTPUT:
    RETVAL

void
_xs_adamw_step(IV ptr)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::AdamW: handle is closed");
    char err[512] = {0};
    int rc = pdl_torch_adamw_step(INT2PTR(pdl_torch_optim*, ptr), err, sizeof(err));
    if (rc != 0) croak("PDL::ML::Engine::LibTorch::AdamW: %s", err[0] ? err : "step failed");

void
_xs_adamw_set_lr(IV ptr, double lr)
  CODE:
    if (!ptr) croak("PDL::ML::Engine::LibTorch::AdamW: handle is closed");
    char err[512] = {0};
    int rc = pdl_torch_adamw_set_lr(INT2PTR(pdl_torch_optim*, ptr), lr, err, sizeof(err));
    if (rc != 0) croak("PDL::ML::Engine::LibTorch::AdamW: %s", err[0] ? err : "set_lr failed");

void
_xs_adamw_zero_grad(IV ptr)
  CODE:
    if (ptr) pdl_torch_adamw_zero_grad(INT2PTR(pdl_torch_optim*, ptr));

void
_xs_adamw_free(IV ptr)
  CODE:
    if (ptr) pdl_torch_adamw_free(INT2PTR(pdl_torch_optim*, ptr));
