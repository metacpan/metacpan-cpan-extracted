#include "edgellm_bridge.h"
#include <builder/llmBuilder.h>
#include <runtime/llmInferenceRuntime.h>
#include <tokenizer/tokenizer.h>
#include <cuda_runtime_api.h>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <filesystem>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

struct pdl_edgellm_ctx {
  std::unique_ptr<trt_edgellm::rt::LLMInferenceRuntime> runtime;
  std::unique_ptr<trt_edgellm::tokenizer::Tokenizer> tokenizer;
  cudaStream_t stream = nullptr;
  std::string engine_dir;
};

static void set_err(char* buf, size_t len, const char* msg) {
  if (buf && len > 0) {
    std::strncpy(buf, msg ? msg : "unknown error", len - 1);
    buf[len - 1] = '\0';
  }
}

extern "C" {

pdl_edgellm_ctx* pdl_edgellm_create(
    const char* engine_dir,
    const char* multimodal_dir,
    int         enable_cuda_graph,
    char*       errbuf,
    size_t      errlen) {
  if (!engine_dir || !engine_dir[0]) {
    set_err(errbuf, errlen, "engine_dir is required");
    return nullptr;
  }
  auto ctx = std::make_unique<pdl_edgellm_ctx>();
  ctx->engine_dir = engine_dir;
  cudaError_t ce = cudaStreamCreate(&ctx->stream);
  if (ce != cudaSuccess) {
    set_err(errbuf, errlen, cudaGetErrorString(ce));
    return nullptr;
  }
  try {
    std::unordered_map<std::string, std::string> lora_map;
    std::string mm_dir = multimodal_dir ? multimodal_dir : "";
    ctx->runtime = std::make_unique<trt_edgellm::rt::LLMInferenceRuntime>(
        ctx->engine_dir, mm_dir, lora_map, ctx->stream);
    if (enable_cuda_graph) {
      ctx->runtime->captureDecodingCUDAGraph(ctx->stream);
    }
    return ctx.release();
  } catch (const std::exception& e) {
    if (ctx->stream) { cudaStreamDestroy(ctx->stream); ctx->stream = nullptr; }
    set_err(errbuf, errlen, e.what());
    return nullptr;
  } catch (...) {
    if (ctx->stream) { cudaStreamDestroy(ctx->stream); ctx->stream = nullptr; }
    set_err(errbuf, errlen, "Unknown C++ exception in LLMInferenceRuntime constructor");
    return nullptr;
  }
}

void pdl_edgellm_free(pdl_edgellm_ctx* ctx) {
  if (!ctx) return;
  ctx->runtime.reset();
  if (ctx->stream) {
    cudaStreamDestroy(ctx->stream);
    ctx->stream = nullptr;
  }
  delete ctx;
}

int pdl_edgellm_generate(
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
    size_t           errlen) {
  if (!ctx || !ctx->runtime) {
    set_err(errbuf, errlen, "Null TensorRT-Edge-LLM context");
    return -1;
  }
  if (!prompt) {
    set_err(errbuf, errlen, "Null prompt");
    return -1;
  }
  try {
    trt_edgellm::rt::LLMGenerationRequest req;
    trt_edgellm::rt::LLMGenerationRequest::Request item;
    if (system_prompt && system_prompt[0]) {
      trt_edgellm::rt::Message sys_msg;
      sys_msg.role = "system";
      sys_msg.contents.push_back({ "text", std::string(system_prompt) });
      item.messages.push_back(std::move(sys_msg));
    }
    trt_edgellm::rt::Message user_msg;
    user_msg.role = "user";
    user_msg.contents.push_back({ "text", std::string(prompt) });
    item.messages.push_back(std::move(user_msg));
    req.requests.push_back(std::move(item));
    req.temperature       = temperature;
    req.topP              = top_p;
    req.topK              = top_k;
    req.maxGenerateLength = max_new_tokens;
    req.applyChatTemplate = (apply_chat_template != 0);

    trt_edgellm::rt::LLMGenerationResponse resp;
    if (!ctx->runtime->handleRequest(req, resp, ctx->stream)) {
      set_err(errbuf, errlen, "LLMInferenceRuntime::handleRequest returned false");
      return -1;
    }

    std::string text = resp.outputTexts.empty() ? std::string() : resp.outputTexts[0];
    if (out_text) {
      char* tbuf = static_cast<char*>(std::malloc(text.size() + 1));
      if (!tbuf) { set_err(errbuf, errlen, "Out of memory"); return -1; }
      std::memcpy(tbuf, text.data(), text.size());
      tbuf[text.size()] = '\0';
      *out_text = tbuf;
    }
    if (out_ids && out_nids) {
      if (resp.outputIds.empty() || resp.outputIds[0].empty()) {
        *out_ids  = nullptr;
        *out_nids = 0;
      } else {
        const auto& ids = resp.outputIds[0];
        size_t nb = ids.size() * sizeof(int32_t);
        int32_t* ibuf = static_cast<int32_t*>(std::malloc(nb));
        if (!ibuf) {
          if (out_text && *out_text) { std::free(*out_text); *out_text = nullptr; }
          set_err(errbuf, errlen, "Out of memory");
          return -1;
        }
        std::memcpy(ibuf, ids.data(), nb);
        *out_ids  = ibuf;
        *out_nids = ids.size();
      }
    }
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}

int pdl_edgellm_decode(
    pdl_edgellm_ctx* ctx,
    const int32_t*   ids,
    size_t           nids,
    int              skip_special,
    char**           out_text,
    char*            errbuf,
    size_t           errlen) {
  if (!ctx || !ctx->runtime) {
    set_err(errbuf, errlen, "Null TensorRT-Edge-LLM context");
    return -1;
  }
  try {
    if (!ctx->tokenizer) {
      auto tok = std::make_unique<trt_edgellm::tokenizer::Tokenizer>();
      if (!tok->loadFromHF(std::filesystem::path(ctx->engine_dir))) {
        set_err(errbuf, errlen, "Failed to load tokenizer from engine_dir");
        return -1;
      }
      ctx->tokenizer = std::move(tok);
    }
    std::vector<trt_edgellm::tokenizer::Rank> vec(ids, ids + nids);
    std::string text = ctx->tokenizer->decode(vec, skip_special != 0);
    if (out_text) {
      char* tbuf = static_cast<char*>(std::malloc(text.size() + 1));
      if (!tbuf) { set_err(errbuf, errlen, "Out of memory"); return -1; }
      std::memcpy(tbuf, text.data(), text.size());
      tbuf[text.size()] = '\0';
      *out_text = tbuf;
    }
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}

int pdl_edgellm_build(
    const char* onnx_dir,
    const char* engine_dir,
    int64_t     max_input_len,
    int64_t     max_kv_cache_capacity,
    int64_t     max_batch_size,
    int64_t     max_lora_rank,
    int         use_trt_native_ops,
    char*       errbuf,
    size_t      errlen) {
  if (!onnx_dir || !onnx_dir[0] || !engine_dir || !engine_dir[0]) {
    set_err(errbuf, errlen, "onnx_dir and engine_dir are required");
    return -1;
  }
  try {
    trt_edgellm::builder::LLMBuilderConfig cfg;
    if (max_input_len > 0)         cfg.maxInputLen        = max_input_len;
    if (max_kv_cache_capacity > 0) cfg.maxKVCacheCapacity = max_kv_cache_capacity;
    if (max_batch_size > 0)        cfg.maxBatchSize       = max_batch_size;
    if (max_lora_rank >= 0)        cfg.maxLoraRank        = max_lora_rank;
    cfg.useTrtNativeOps = (use_trt_native_ops != 0);

    trt_edgellm::builder::LLMBuilder builder(
        std::filesystem::path(onnx_dir),
        std::filesystem::path(engine_dir),
        cfg);
    if (!builder.build()) {
      set_err(errbuf, errlen, "LLMBuilder::build() returned false");
      return -1;
    }
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  } catch (...) {
    set_err(errbuf, errlen, "Unknown C++ exception in LLMBuilder::build()");
    return -1;
  }
}

void pdl_edgellm_free_buf(void* p) {
  std::free(p);
}

}
