#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "edgellm_bridge.h"

static size_t unpack_messages_av(pTHX_ AV* av, pdl_edgellm_msg** out_msgs) {
  SSize_t n = av_len(av) + 1;
  if (n <= 0) { *out_msgs = NULL; return 0; }
  pdl_edgellm_msg* arr = NULL;
  Newxz(arr, (size_t)n, pdl_edgellm_msg);
  for (SSize_t i = 0; i < n; ++i) {
    SV** elem = av_fetch(av, i, 0);
    if (!elem || !SvROK(*elem) || SvTYPE(SvRV(*elem)) != SVt_PVHV) {
      arr[i].role = "user";
      arr[i].text = elem ? SvPV_nolen(*elem) : "";
      continue;
    }
    HV* hv = (HV*)SvRV(*elem);
    SV** r = hv_fetchs(hv, "role", 0);
    SV** t = hv_fetchs(hv, "text", 0);
    SV** img = hv_fetchs(hv, "image_path", 0);
    arr[i].role       = (r && SvOK(*r)) ? SvPV_nolen(*r) : "user";
    arr[i].text       = (t && SvOK(*t)) ? SvPV_nolen(*t) : "";
    arr[i].image_path = (img && SvOK(*img)) ? SvPV_nolen(*img) : NULL;
  }
  *out_msgs = arr;
  return (size_t)n;
}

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
      prompt, system_prompt,
      (float)temperature, (float)top_p, (int64_t)top_k, (int64_t)max_new_tokens,
      apply_chat_template,
      &out_text, &out_ids, &out_nids, err, sizeof(err));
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

void
_xs_generate_messages(IV ptr, AV* messages, double temperature, double top_p, IV top_k, IV max_new_tokens, int apply_chat_template)
  PPCODE:
    char err[512] = {0};
    char* out_text = NULL;
    int32_t* out_ids = NULL;
    size_t out_nids = 0;
    pdl_edgellm_msg* msgs = NULL;
    size_t nmsgs = unpack_messages_av(aTHX_ messages, &msgs);
    int rc = pdl_edgellm_generate_messages(
      INT2PTR(pdl_edgellm_ctx*, ptr),
      msgs, nmsgs,
      (float)temperature, (float)top_p, (int64_t)top_k, (int64_t)max_new_tokens,
      apply_chat_template,
      &out_text, &out_ids, &out_nids, err, sizeof(err));
    if (msgs) Safefree(msgs);
    if (rc != 0) {
      if (out_text) pdl_edgellm_free_buf(out_text);
      if (out_ids)  pdl_edgellm_free_buf(out_ids);
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "generate_messages failed");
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
_xs_tokenize(IV ptr, const char* text, int add_bos, int add_eos)
  CODE:
    char err[512] = {0};
    int32_t* out_ids = NULL;
    size_t out_nids = 0;
    int rc = pdl_edgellm_tokenize(
      INT2PTR(pdl_edgellm_ctx*, ptr), text, add_bos, add_eos,
      &out_ids, &out_nids, err, sizeof(err));
    if (rc != 0) {
      if (out_ids) pdl_edgellm_free_buf(out_ids);
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "tokenize failed");
    }
    SV* sv = newSVpvn(out_ids ? (const char*)out_ids : "", out_nids * sizeof(int32_t));
    if (out_ids) pdl_edgellm_free_buf(out_ids);
    RETVAL = sv;
  OUTPUT:
    RETVAL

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
      (const int32_t*)buf, nids, skip_special,
      &out_text, err, sizeof(err));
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

SV*
_xs_get_embedding(IV ptr, const char* text)
  CODE:
    char err[512] = {0};
    float* out_vec = NULL;
    size_t out_dim = 0;
    int rc = pdl_edgellm_get_embedding(
      INT2PTR(pdl_edgellm_ctx*, ptr), text,
      &out_vec, &out_dim, err, sizeof(err));
    if (rc != 0) {
      if (out_vec) pdl_edgellm_free_buf(out_vec);
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "get_embedding failed");
    }
    SV* sv = newSVpvn(out_vec ? (const char*)out_vec : "", out_dim * sizeof(float));
    if (out_vec) pdl_edgellm_free_buf(out_vec);
    RETVAL = sv;
  OUTPUT:
    RETVAL

int
_xs_get_notify_fd(IV ptr)
  CODE:
    RETVAL = pdl_edgellm_get_notify_fd(INT2PTR(pdl_edgellm_ctx*, ptr));
  OUTPUT:
    RETVAL

IV
_xs_generate_async(IV ptr, AV* messages, double temperature, double top_p, IV top_k, IV max_new_tokens, int apply_chat_template, int is_streaming)
  CODE:
    char err[512] = {0};
    pdl_edgellm_msg* msgs = NULL;
    size_t nmsgs = unpack_messages_av(aTHX_ messages, &msgs);
    int64_t jid = pdl_edgellm_generate_async(
      INT2PTR(pdl_edgellm_ctx*, ptr),
      msgs, nmsgs,
      (float)temperature, (float)top_p, (int64_t)top_k, (int64_t)max_new_tokens,
      apply_chat_template, is_streaming, err, sizeof(err));
    if (msgs) Safefree(msgs);
    if (jid == 0) {
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "generate_async failed");
    }
    RETVAL = (IV)jid;
  OUTPUT:
    RETVAL

int
_xs_is_job_done(IV ptr, IV job_id)
  CODE:
    RETVAL = pdl_edgellm_is_job_done(INT2PTR(pdl_edgellm_ctx*, ptr), (int64_t)job_id);
  OUTPUT:
    RETVAL

SV*
_xs_poll_tokens(IV ptr, IV job_id)
  CODE:
    char err[512] = {0};
    int32_t* out_ids = NULL;
    size_t out_nids = 0;
    int rc = pdl_edgellm_poll_tokens(
      INT2PTR(pdl_edgellm_ctx*, ptr), (int64_t)job_id,
      &out_ids, &out_nids, err, sizeof(err));
    if (rc != 0) {
      if (out_ids) pdl_edgellm_free_buf(out_ids);
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "poll_tokens failed");
    }
    SV* sv = newSVpvn(out_ids ? (const char*)out_ids : "", out_nids * sizeof(int32_t));
    if (out_ids) pdl_edgellm_free_buf(out_ids);
    RETVAL = sv;
  OUTPUT:
    RETVAL

void
_xs_collect_job(IV ptr, IV job_id)
  PPCODE:
    char err[512] = {0};
    char* out_text = NULL;
    int32_t* out_ids = NULL;
    size_t out_nids = 0;
    int rc = pdl_edgellm_collect_job(
      INT2PTR(pdl_edgellm_ctx*, ptr), (int64_t)job_id,
      &out_text, &out_ids, &out_nids, err, sizeof(err));
    if (rc != 0) {
      if (out_text) pdl_edgellm_free_buf(out_text);
      if (out_ids)  pdl_edgellm_free_buf(out_ids);
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "collect_job failed");
    }
    SV* sv_text = sv_2mortal(newSVpv(out_text ? out_text : "", 0));
    SvUTF8_on(sv_text);
    SV* sv_ids = sv_2mortal(newSVpvn(out_ids ? (const char*)out_ids : "", out_nids * sizeof(int32_t)));
    if (out_text) pdl_edgellm_free_buf(out_text);
    if (out_ids)  pdl_edgellm_free_buf(out_ids);
    EXTEND(SP, 2);
    PUSHs(sv_text);
    PUSHs(sv_ids);

IV
_xs_create_session(IV ptr, IV max_new_tokens, double temperature, double top_p, IV top_k)
  CODE:
    RETVAL = (IV)pdl_edgellm_create_session(
      INT2PTR(pdl_edgellm_ctx*, ptr),
      (int64_t)max_new_tokens, (float)temperature, (float)top_p, (int64_t)top_k);
  OUTPUT:
    RETVAL

void
_xs_destroy_session(IV ptr, IV session_id)
  CODE:
    pdl_edgellm_destroy_session(INT2PTR(pdl_edgellm_ctx*, ptr), (int64_t)session_id);

void
_xs_session_push_content(IV ptr, IV session_id, const char* role, const char* text)
  CODE:
    char err[512] = {0};
    int rc = pdl_edgellm_session_push_content(
      INT2PTR(pdl_edgellm_ctx*, ptr), (int64_t)session_id, role, text, err, sizeof(err));
    if (rc != 0) {
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "session_push_content failed");
    }

SV*
_xs_session_poll_tokens(IV ptr, IV session_id)
  CODE:
    char err[512] = {0};
    int32_t* out_ids = NULL;
    size_t out_nids = 0;
    int rc = pdl_edgellm_session_poll_tokens(
      INT2PTR(pdl_edgellm_ctx*, ptr), (int64_t)session_id,
      &out_ids, &out_nids, err, sizeof(err));
    if (rc != 0) {
      if (out_ids) pdl_edgellm_free_buf(out_ids);
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "session_poll_tokens failed");
    }
    SV* sv = newSVpvn(out_ids ? (const char*)out_ids : "", out_nids * sizeof(int32_t));
    if (out_ids) pdl_edgellm_free_buf(out_ids);
    RETVAL = sv;
  OUTPUT:
    RETVAL

int
_xs_session_is_done(IV ptr, IV session_id)
  CODE:
    RETVAL = pdl_edgellm_session_is_done(INT2PTR(pdl_edgellm_ctx*, ptr), (int64_t)session_id);
  OUTPUT:
    RETVAL

int
_xs_release_spare_memory(IV ptr)
  CODE:
    RETVAL = pdl_edgellm_release_spare_memory(INT2PTR(pdl_edgellm_ctx*, ptr));
  OUTPUT:
    RETVAL

int
_xs_build(const char* onnx_dir, const char* engine_dir, IV max_input_len, IV max_kv_cache_capacity, IV max_batch_size, IV max_lora_rank, int use_trt_native_ops)
  CODE:
    char err[512] = {0};
    int rc = pdl_edgellm_build(
      onnx_dir, engine_dir,
      (int64_t)max_input_len, (int64_t)max_kv_cache_capacity,
      (int64_t)max_batch_size, (int64_t)max_lora_rank,
      use_trt_native_ops, err, sizeof(err));
    if (rc != 0) {
      croak("PDL::ML::Engine::TensorRT::EdgeLLM: %s", err[0] ? err : "build failed");
    }
    RETVAL = 1;
  OUTPUT:
    RETVAL
