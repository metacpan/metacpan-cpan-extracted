#ifndef PDL_LITERT_BRIDGE_H
#define PDL_LITERT_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* dtype codes: 0=f32, 1=f64, 2=i32, 3=i64, 4=u8, 5=i8, 6=i16 */
/* delegate_mode: 0=cpu, 1=edgetpu, 2=gpu (Vulkan/OpenCL) */
typedef struct pdl_litert_ctx pdl_litert_ctx;
int             pdl_litert_has_gpu_delegate(void);
int             pdl_litert_has_edgetpu(void);
pdl_litert_ctx* pdl_litert_load(const char* model_path, int delegate_mode, int num_threads, char* errbuf, size_t errlen);
void            pdl_litert_free(pdl_litert_ctx* ctx);
int             pdl_litert_input_count(pdl_litert_ctx* ctx);
int             pdl_litert_output_count(pdl_litert_ctx* ctx);
int             pdl_litert_tensor_info(
                  pdl_litert_ctx* ctx, int is_input, int idx,
                  const char** name_out, int* dtype_out,
                  const int** dims_out, int* ndims_out, size_t* bytes_out);
int             pdl_litert_set_input_raw(pdl_litert_ctx* ctx, int idx, const void* data, size_t nbytes, char* errbuf, size_t errlen);
int             pdl_litert_invoke(pdl_litert_ctx* ctx, char* errbuf, size_t errlen);
int             pdl_litert_get_output_raw(pdl_litert_ctx* ctx, int idx, void* out_buf, size_t nbytes, char* errbuf, size_t errlen);
int             pdl_litert_run_f32(pdl_litert_ctx* ctx, const float* in_data, size_t in_nelem, float* out_data, size_t out_nelem, char* errbuf, size_t errlen);
size_t          pdl_litert_output_nelem(pdl_litert_ctx* ctx, int idx);
#ifdef __cplusplus
}
#endif
#endif
