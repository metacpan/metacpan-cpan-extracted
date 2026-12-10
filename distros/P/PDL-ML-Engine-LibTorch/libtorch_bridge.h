#ifndef PDL_LIBTORCH_BRIDGE_H
#define PDL_LIBTORCH_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* dtype codes: 0=f32, 1=f64, 2=i32, 3=i64 */
typedef struct pdl_torch_mod pdl_torch_mod;
pdl_torch_mod* pdl_torch_load(const char* pt_path, int use_cuda, char* errbuf, size_t errlen);
void           pdl_torch_free(pdl_torch_mod* mod);
int            pdl_torch_input_count(pdl_torch_mod* mod);
int            pdl_torch_forward_f32(pdl_torch_mod* mod, const float* in_data, const int64_t* dims, int ndims, float** out_data, size_t* out_nelem, char* errbuf, size_t errlen);
int            pdl_torch_forward_typed(
                 pdl_torch_mod* mod,
                 const void* in_data, int in_dtype,
                 const int64_t* dims, int ndims,
                 void** out_data, int* out_dtype,
                 int64_t** out_dims, int* out_ndims, size_t* out_nbytes,
                 char* errbuf, size_t errlen);
void           pdl_torch_free_buf(float* buf);
void           pdl_torch_free_raw(void* buf);
void           pdl_torch_free_dims(int64_t* dims);
int            pdl_torch_has_cuda(void);
#ifdef __cplusplus
}
#endif
#endif
