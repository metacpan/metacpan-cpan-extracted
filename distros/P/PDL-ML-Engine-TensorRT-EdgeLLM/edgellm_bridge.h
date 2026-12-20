#ifndef PDL_EDGELLM_BRIDGE_H
#define PDL_EDGELLM_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct pdl_edgellm_ctx pdl_edgellm_ctx;

typedef struct pdl_edgellm_msg {
    const char* role;
    const char* text;
    const char* image_path;
} pdl_edgellm_msg;

pdl_edgellm_ctx* pdl_edgellm_create(
    const char* engine_dir,
    const char* multimodal_dir,
    int         enable_cuda_graph,
    char*       errbuf,
    size_t      errlen);
void pdl_edgellm_free(pdl_edgellm_ctx* ctx);

int  pdl_edgellm_generate(
    pdl_edgellm_ctx* ctx,
    const char*      prompt,
    const char*      system_prompt,
    float            temperature,
    float            top_p,
    int64_t          top_k,
    int64_t          max_new_tokens,
    int              apply_chat_template,
    char**           out_text,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen);

int  pdl_edgellm_generate_messages(
    pdl_edgellm_ctx*       ctx,
    const pdl_edgellm_msg* msgs,
    size_t                 nmsgs,
    float                  temperature,
    float                  top_p,
    int64_t                top_k,
    int64_t                max_new_tokens,
    int                    apply_chat_template,
    char**                 out_text,
    int32_t**              out_ids,
    size_t*                out_nids,
    char*                  errbuf,
    size_t                 errlen);

int  pdl_edgellm_tokenize(
    pdl_edgellm_ctx* ctx,
    const char*      text,
    int              add_bos,
    int              add_eos,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen);

int  pdl_edgellm_decode(
    pdl_edgellm_ctx* ctx,
    const int32_t*   ids,
    size_t           nids,
    int              skip_special,
    char**           out_text,
    char*            errbuf,
    size_t           errlen);

int  pdl_edgellm_get_embedding(
    pdl_edgellm_ctx* ctx,
    const char*      text,
    float**          out_vec,
    size_t*          out_dim,
    char*            errbuf,
    size_t           errlen);

int  pdl_edgellm_get_notify_fd(pdl_edgellm_ctx* ctx);

int64_t pdl_edgellm_generate_async(
    pdl_edgellm_ctx*       ctx,
    const pdl_edgellm_msg* msgs,
    size_t                 nmsgs,
    float                  temperature,
    float                  top_p,
    int64_t                top_k,
    int64_t                max_new_tokens,
    int                    apply_chat_template,
    int                    is_streaming,
    char*                  errbuf,
    size_t                 errlen);

int  pdl_edgellm_is_job_done(pdl_edgellm_ctx* ctx, int64_t job_id);

int  pdl_edgellm_poll_tokens(
    pdl_edgellm_ctx* ctx,
    int64_t          job_id,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen);

int  pdl_edgellm_collect_job(
    pdl_edgellm_ctx* ctx,
    int64_t          job_id,
    char**           out_text,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen);

int64_t pdl_edgellm_create_session(
    pdl_edgellm_ctx* ctx,
    int64_t          max_new_tokens,
    float            temperature,
    float            top_p,
    int64_t          top_k);

void pdl_edgellm_destroy_session(pdl_edgellm_ctx* ctx, int64_t session_id);

int  pdl_edgellm_session_push_content(
    pdl_edgellm_ctx* ctx,
    int64_t          session_id,
    const char*      role,
    const char*      text,
    char*            errbuf,
    size_t           errlen);

int  pdl_edgellm_session_poll_tokens(
    pdl_edgellm_ctx* ctx,
    int64_t          session_id,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen);

int  pdl_edgellm_session_is_done(pdl_edgellm_ctx* ctx, int64_t session_id);

int  pdl_edgellm_release_spare_memory(pdl_edgellm_ctx* ctx);

int  pdl_edgellm_build(
    const char* onnx_dir,
    const char* engine_dir,
    int64_t     max_input_len,
    int64_t     max_kv_cache_capacity,
    int64_t     max_batch_size,
    int64_t     max_lora_rank,
    int         use_trt_native_ops,
    char*       errbuf,
    size_t      errlen);

void pdl_edgellm_free_buf(void* p);

#ifdef __cplusplus
}
#endif
#endif
