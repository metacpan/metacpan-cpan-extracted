#ifndef PDL_TRT_BRIDGE_H
#define PDL_TRT_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct pdl_trt_ctx pdl_trt_ctx;
int          pdl_trt_set_device(int device_id, char* errbuf, size_t errlen);
pdl_trt_ctx* pdl_trt_load_engine(const char* engine_path, char* errbuf, size_t errlen);
void         pdl_trt_free(pdl_trt_ctx* ctx);
int          pdl_trt_io_count(pdl_trt_ctx* ctx);
/* dtype_code: 1=f32, 2=i32, 3=i64, 4=i8, 5=u8, 6=bool, 7=f16, 0=unknown */
int          pdl_trt_tensor_info(pdl_trt_ctx* ctx, int idx,
                                 char* namebuf, size_t namelen,
                                 int* is_output, int* dtype_code,
                                 int64_t* dims_out, int max_dims, int* ndims_out,
                                 char* errbuf, size_t errlen);
int          pdl_trt_set_input_shape(pdl_trt_ctx* ctx, const char* name,
                                     const int64_t* dims, int ndims,
                                     char* errbuf, size_t errlen);
int          pdl_trt_exec_tensor_shape(pdl_trt_ctx* ctx, const char* name,
                                       int64_t* dims_out, int max_dims, int* ndims_out,
                                       char* errbuf, size_t errlen);
int          pdl_trt_run_named(pdl_trt_ctx* ctx,
                               int n_in, const char* const* in_names,
                               const void* const* in_ptrs, const size_t* in_bytes,
                               int n_out, const char* const* out_names,
                               void* const* out_ptrs, const size_t* out_bytes,
                               char* errbuf, size_t errlen);
int          pdl_trt_run_f32(pdl_trt_ctx* ctx, const float* in_data, size_t in_nelem, float* out_data, size_t out_nelem, char* errbuf, size_t errlen);
#ifdef __cplusplus
}
#endif
#endif
