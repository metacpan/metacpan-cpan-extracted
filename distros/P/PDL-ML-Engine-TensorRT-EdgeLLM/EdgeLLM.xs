#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "edgellm_bridge.h"

MODULE = PDL::ML::Engine::TensorRT::EdgeLLM  PACKAGE = PDL::ML::Engine::TensorRT::EdgeLLM

IV
_xs_create(const char* engine_dir, const char* multimodal_dir, int enable_cuda_graph)
  CODE:
    char err[512] = {0};
    pdl_edgellm_ctx* ctx = pdl_edgellm_create(engine_dir, multimodal_dir, enable_cuda_graph, err, sizeof(err));
    if (!ctx) croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "init failed");
    RETVAL = PTR2IV(ctx);
  OUTPUT:
    RETVAL

void
_xs_free(IV ptr)
  CODE:
    if (ptr) pdl_edgellm_free(INT2PTR(pdl_edgellm_ctx*, ptr));

void
_xs_generate(IV ptr, const char* prompt, const char* system_prompt, double temperature, double top_p, IV top_k, IV max_new_tokens, int apply_chat_template)
  PPCODE:
    char err[512] = {0};
    char* out_text = NULL;
    int32_t* out_ids = NULL;
    size_t out_nids = 0;
    int rc = pdl_edgellm_generate(
      INT2PTR(pdl_edgellm_ctx*, ptr),
      prompt,
      system_prompt,
      (float)temperature,
      (float)top_p,
      (int64_t)top_k,
      (int64_t)max_new_tokens,
      apply_chat_template,
      &out_text,
      &out_ids,
      &out_nids,
      err,
      sizeof(err)
    );
    if (rc != 0) {
      if (out_text) pdl_edgellm_free_buf(out_text);
      if (out_ids)  pdl_edgellm_free_buf(out_ids);
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "generate failed");
    }
    SV* sv_text = sv_2mortal(newSVpv(out_text ? out_text : "", 0));
    SvUTF8_on(sv_text);
    SV* sv_ids = sv_2mortal(newSVpvn(out_ids ? (const char*)out_ids : "", out_nids * sizeof(int32_t)));
    if (out_text) pdl_edgellm_free_buf(out_text);
    if (out_ids)  pdl_edgellm_free_buf(out_ids);
    EXTEND(SP, 2);
    PUSHs(sv_text);
    PUSHs(sv_ids);

SV*
_xs_decode(IV ptr, SV* ids_bytes, int skip_special)
  CODE:
    STRLEN len = 0;
    const char* buf = SvPVbyte(ids_bytes, len);
    size_t nids = (size_t)len / sizeof(int32_t);
    char err[512] = {0};
    char* out_text = NULL;
    int rc = pdl_edgellm_decode(
      INT2PTR(pdl_edgellm_ctx*, ptr),
      (const int32_t*)buf,
      nids,
      skip_special,
      &out_text,
      err,
      sizeof(err)
    );
    if (rc != 0) {
      if (out_text) pdl_edgellm_free_buf(out_text);
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "decode failed");
    }
    SV* sv = newSVpv(out_text ? out_text : "", 0);
    SvUTF8_on(sv);
    if (out_text) pdl_edgellm_free_buf(out_text);
    RETVAL = sv;
  OUTPUT:
    RETVAL

int
_xs_build(const char* onnx_dir, const char* engine_dir, IV max_input_len, IV max_kv_cache_capacity, IV max_batch_size, IV max_lora_rank, int use_trt_native_ops)
  CODE:
    char err[512] = {0};
    int rc = pdl_edgellm_build(
      onnx_dir,
      engine_dir,
      (int64_t)max_input_len,
      (int64_t)max_kv_cache_capacity,
      (int64_t)max_batch_size,
      (int64_t)max_lora_rank,
      use_trt_native_ops,
      err,
      sizeof(err)
    );
    if (rc != 0) {
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "build failed");
    }
    RETVAL = 1;
  OUTPUT:
    RETVAL
