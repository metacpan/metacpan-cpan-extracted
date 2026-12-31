#ifndef PDL_LIBTORCH_BRIDGE_H
#define PDL_LIBTORCH_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
#if defined(_WIN32) && defined(PDL_TORCH_BRIDGE_EXPORTS)
#  define PDL_TORCH_API __declspec(dllexport)
#else
#  define PDL_TORCH_API
#endif
#ifdef __cplusplus
extern "C" {
#endif
/* dtype codes (PDL-ordered): 0=bool, 1=u8, 2=i8, 3=i32, 4=i64, 5=fp8_e4m3, 6=f16, 7=bf16, 8=f32, 9=f64 */
typedef struct pdl_torch_mod    pdl_torch_mod;
typedef struct pdl_torch_tensor pdl_torch_tensor;
typedef struct pdl_torch_optim  pdl_torch_optim;

PDL_TORCH_API pdl_torch_mod* pdl_torch_load(const char* pt_path, const char* device, char* errbuf, size_t errlen);
PDL_TORCH_API void           pdl_torch_free(pdl_torch_mod* mod);
PDL_TORCH_API int            pdl_torch_input_count(pdl_torch_mod* mod);
PDL_TORCH_API int            pdl_torch_forward_f32(pdl_torch_mod* mod, const float* in_data, const int64_t* dims, int ndims, float** out_data, size_t* out_nelem, char* errbuf, size_t errlen);
PDL_TORCH_API int            pdl_torch_forward_typed(
                 pdl_torch_mod* mod,
                 const void* in_data, int in_dtype,
                 const int64_t* dims, int ndims,
                 void** out_data, int* out_dtype,
                 int64_t** out_dims, int* out_ndims, size_t* out_nbytes,
                 char* errbuf, size_t errlen);
PDL_TORCH_API void           pdl_torch_free_buf(float* buf);
PDL_TORCH_API void           pdl_torch_free_raw(void* buf);
PDL_TORCH_API void           pdl_torch_free_dims(int64_t* dims);
PDL_TORCH_API int            pdl_torch_has_cuda(void);
PDL_TORCH_API int            pdl_torch_has_mps(void);
PDL_TORCH_API void           pdl_torch_manual_seed(uint64_t seed);

/* Opaque device-resident torch::Tensor handle API */
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_from_raw(
                    const void* data, int dtype,
                    const int64_t* dims, int ndims,
                    const char* device, int requires_grad,
                    char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_zeros(
                    const int64_t* dims, int ndims, int dtype,
                    const char* device, int requires_grad,
                    char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_ones(
                    const int64_t* dims, int ndims, int dtype,
                    const char* device, int requires_grad,
                    char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_randn(
                    const int64_t* dims, int ndims, int dtype,
                    const char* device, int requires_grad,
                    char* errbuf, size_t errlen);
PDL_TORCH_API void              pdl_torch_tensor_free(pdl_torch_tensor* t);
PDL_TORCH_API int               pdl_torch_tensor_to_cpu_raw(
                    pdl_torch_tensor* t,
                    void** out_data, int* out_dtype,
                    int64_t** out_dims, int* out_ndims, size_t* out_nbytes,
                    char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_to_device(
                    pdl_torch_tensor* t, const char* device,
                    char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_to_dtype(
                    pdl_torch_tensor* t, int dtype,
                    char* errbuf, size_t errlen);
PDL_TORCH_API uint64_t          pdl_torch_tensor_data_ptr(pdl_torch_tensor* t);
PDL_TORCH_API int               pdl_torch_tensor_info(
                    pdl_torch_tensor* t,
                    int* out_dtype, int64_t** out_dims, int* out_ndims,
                    int* out_req_grad, char* devbuf, size_t devlen);

/* Tensor ops (preserve torch::autograd graph) */
/* binop: 0=add, 1=sub, 2=mul, 3=div */
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_binop(int op, pdl_torch_tensor* a, pdl_torch_tensor* b, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_scalar_op(int op, pdl_torch_tensor* a, double scalar, int swap, char* errbuf, size_t errlen);
/* unary: 0=neg, 1=relu, 2=sigmoid, 3=gelu, 4=silu */
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_unary(int op, pdl_torch_tensor* a, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_matmul(pdl_torch_tensor* a, pdl_torch_tensor* b, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_transpose(pdl_torch_tensor* a, int64_t dim0, int64_t dim1, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_reshape(pdl_torch_tensor* a, const int64_t* dims, int ndims, char* errbuf, size_t errlen);
/* reduce: 0=sum, 1=mean, 2=max, 3=min */
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_reduce(int op, pdl_torch_tensor* a, char* errbuf, size_t errlen);
PDL_TORCH_API int64_t           pdl_torch_tensor_argmax(pdl_torch_tensor* a, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_softmax(pdl_torch_tensor* a, int64_t dim, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_layer_norm(pdl_torch_tensor* a, double eps, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_mse_loss(pdl_torch_tensor* pred, pdl_torch_tensor* target, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_cross_entropy(pdl_torch_tensor* logits, pdl_torch_tensor* targets, char* errbuf, size_t errlen);

/* Autograd */
PDL_TORCH_API int               pdl_torch_tensor_backward(pdl_torch_tensor* t, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_grad(pdl_torch_tensor* t, char* errbuf, size_t errlen);
PDL_TORCH_API pdl_torch_tensor* pdl_torch_tensor_detach(pdl_torch_tensor* t, char* errbuf, size_t errlen);
PDL_TORCH_API void              pdl_torch_tensor_zero_grad(pdl_torch_tensor* t);
PDL_TORCH_API void              pdl_torch_tensor_set_requires_grad(pdl_torch_tensor* t, int req);

/* AdamW Optimizer */
PDL_TORCH_API pdl_torch_optim*  pdl_torch_adamw_new(
                    pdl_torch_tensor** params, int nparams,
                    double lr, double beta1, double beta2, double eps, double weight_decay,
                    char* errbuf, size_t errlen);
PDL_TORCH_API int               pdl_torch_adamw_step(pdl_torch_optim* opt, char* errbuf, size_t errlen);
PDL_TORCH_API int               pdl_torch_adamw_set_lr(pdl_torch_optim* opt, double lr, char* errbuf, size_t errlen);
PDL_TORCH_API void              pdl_torch_adamw_zero_grad(pdl_torch_optim* opt);
PDL_TORCH_API void              pdl_torch_adamw_free(pdl_torch_optim* opt);

#ifdef __cplusplus
}
#endif
#endif
