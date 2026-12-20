#include "edgellm_bridge.h"
#include <builder/llmBuilder.h>
#include <runtime/llmInferenceRuntime.h>
#include <tokenizer/tokenizer.h>
#include <cuda_runtime_api.h>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <fcntl.h>
#include <filesystem>
#include <memory>
#include <mutex>
#include <queue>
#include <string>
#include <thread>
#include <unistd.h>
#include <unordered_map>
#include <vector>
#ifdef __GLIBC__
#include <malloc.h>
#endif

struct AsyncJob {
  int64_t id = 0;
  std::vector<trt_edgellm::rt::Message> messages;
  float   temperature         = 0.7f;
  float   top_p               = 0.9f;
  int64_t top_k               = 50;
  int64_t max_new_tokens      = 128;
  bool    apply_chat_template = true;
  bool    is_streaming        = false;

  std::mutex          mtx;
  bool                done    = false;
  bool                success = false;
  std::string         error;
  std::string         output_text;
  std::vector<int32_t> output_ids;
  std::queue<int32_t> token_queue;
};

struct RuntimeSession {
  int64_t id = 0;
  std::vector<trt_edgellm::rt::Message> history;
  int64_t max_new_tokens = 512;
  float   temperature    = 0.7f;
  float   top_p          = 0.9f;
  int64_t top_k          = 50;

  std::mutex          mtx;
  bool                has_pending_input = false;
  bool                is_done           = true;
  std::queue<int32_t> new_tokens;
};

struct pdl_edgellm_ctx {
  std::unique_ptr<trt_edgellm::rt::LLMInferenceRuntime> runtime;
  std::unique_ptr<trt_edgellm::tokenizer::Tokenizer>    tokenizer;
  cudaStream_t stream = nullptr;
  std::string  engine_dir;

  std::mutex runtime_mtx;
  std::mutex              worker_mtx;
  std::condition_variable worker_cv;
  std::thread             worker;
  bool                    worker_started = false;
  bool                    stop           = false;

  int read_fd  = -1;
  int write_fd = -1;

  std::atomic<int64_t> next_id{1};
  std::queue<int64_t>  job_queue;
  std::unordered_map<int64_t, std::shared_ptr<AsyncJob>> jobs;

  std::mutex sessions_mtx;
  std::unordered_map<int64_t, std::shared_ptr<RuntimeSession>> sessions;
};

static void set_err(char* buf, size_t len, const char* msg) {
  if (buf && len > 0) {
    std::strncpy(buf, msg ? msg : "unknown error", len - 1);
    buf[len - 1] = '\0';
  }
}

static bool ensure_tokenizer(pdl_edgellm_ctx* ctx, char* errbuf, size_t errlen) {
  if (ctx->tokenizer) return true;
  auto tok = std::make_unique<trt_edgellm::tokenizer::Tokenizer>();
  if (!tok->loadFromHF(std::filesystem::path(ctx->engine_dir))) {
    set_err(errbuf, errlen, "Failed to load tokenizer from engine_dir");
    return false;
  }
  ctx->tokenizer = std::move(tok);
  return true;
}

static void notify_perl(pdl_edgellm_ctx* ctx, int64_t id) {
  if (ctx->write_fd >= 0) {
    long val = static_cast<long>(id);
    ssize_t ignored = ::write(ctx->write_fd, &val, sizeof(val));
    (void)ignored;
  }
}

static void worker_loop(pdl_edgellm_ctx* ctx) {
  while (true) {
    std::shared_ptr<AsyncJob> job;
    std::shared_ptr<RuntimeSession> active_sess;
    {
      std::unique_lock<std::mutex> lk(ctx->worker_mtx);
      ctx->worker_cv.wait(lk, [ctx]() {
        if (ctx->stop || !ctx->job_queue.empty()) return true;
        std::lock_guard<std::mutex> slk(ctx->sessions_mtx);
        for (auto& kv : ctx->sessions) {
          std::lock_guard<std::mutex> sm(kv.second->mtx);
          if (kv.second->has_pending_input) return true;
        }
        return false;
      });
      if (ctx->stop) break;
      if (!ctx->job_queue.empty()) {
        int64_t jid = ctx->job_queue.front();
        ctx->job_queue.pop();
        auto it = ctx->jobs.find(jid);
        if (it != ctx->jobs.end()) job = it->second;
      }
    }

    if (job) {
      try {
        trt_edgellm::rt::LLMGenerationRequest req;
        trt_edgellm::rt::LLMGenerationRequest::Request item;
        item.messages = job->messages;
        req.requests.push_back(std::move(item));
        req.temperature       = job->temperature;
        req.topP              = job->top_p;
        req.topK              = job->top_k;
        req.maxGenerateLength = job->max_new_tokens;
        req.applyChatTemplate = job->apply_chat_template;

        trt_edgellm::rt::LLMGenerationResponse resp;
        bool ok;
        {
          std::lock_guard<std::mutex> rlk(ctx->runtime_mtx);
          ok = ctx->runtime->handleRequest(req, resp, ctx->stream);
        }
        {
          std::lock_guard<std::mutex> jlk(job->mtx);
          job->success = ok;
          if (ok) {
            if (!resp.outputTexts.empty()) job->output_text = resp.outputTexts[0];
            if (!resp.outputIds.empty()) {
              job->output_ids = resp.outputIds[0];
              if (job->is_streaming) {
                for (int32_t tid : job->output_ids) {
                  job->token_queue.push(tid);
                }
              }
            }
          } else {
            job->error = "LLMInferenceRuntime::handleRequest returned false";
          }
          job->done = true;
        }
      } catch (const std::exception& e) {
        std::lock_guard<std::mutex> jlk(job->mtx);
        job->success = false;
        job->error   = e.what();
        job->done    = true;
      }
      notify_perl(ctx, job->id);
      continue;
    }

    {
      std::lock_guard<std::mutex> slk(ctx->sessions_mtx);
      for (auto& kv : ctx->sessions) {
        std::lock_guard<std::mutex> sm(kv.second->mtx);
        if (kv.second->has_pending_input) {
          active_sess = kv.second;
          kv.second->has_pending_input = false;
          break;
        }
      }
    }

    if (active_sess) {
      std::vector<trt_edgellm::rt::Message> hist;
      float temp; float top_p; int64_t top_k; int64_t max_len;
      {
        std::lock_guard<std::mutex> sm(active_sess->mtx);
        hist    = active_sess->history;
        temp    = active_sess->temperature;
        top_p   = active_sess->top_p;
        top_k   = active_sess->top_k;
        max_len = active_sess->max_new_tokens;
      }
      try {
        trt_edgellm::rt::LLMGenerationRequest req;
        trt_edgellm::rt::LLMGenerationRequest::Request item;
        item.messages = std::move(hist);
        req.requests.push_back(std::move(item));
        req.temperature       = temp;
        req.topP              = top_p;
        req.topK              = top_k;
        req.maxGenerateLength = max_len;
        req.applyChatTemplate = true;

        trt_edgellm::rt::LLMGenerationResponse resp;
        bool ok;
        {
          std::lock_guard<std::mutex> rlk(ctx->runtime_mtx);
          ok = ctx->runtime->handleRequest(req, resp, ctx->stream);
        }
        if (ok) {
          std::lock_guard<std::mutex> sm(active_sess->mtx);
          if (!resp.outputTexts.empty()) {
            trt_edgellm::rt::Message asst;
            asst.role = "assistant";
            asst.contents.push_back({ "text", resp.outputTexts[0] });
            active_sess->history.push_back(std::move(asst));
          }
          if (!resp.outputIds.empty()) {
            for (int32_t tid : resp.outputIds[0]) {
              active_sess->new_tokens.push(tid);
            }
          }
          active_sess->is_done = true;
        } else {
          std::lock_guard<std::mutex> sm(active_sess->mtx);
          active_sess->is_done = true;
        }
      } catch (...) {
        std::lock_guard<std::mutex> sm(active_sess->mtx);
        active_sess->is_done = true;
      }
      notify_perl(ctx, active_sess->id);
    }
  }
}

static void ensure_worker(pdl_edgellm_ctx* ctx) {
  std::lock_guard<std::mutex> lk(ctx->worker_mtx);
  if (ctx->worker_started) return;
  int fds[2] = { -1, -1 };
  if (::pipe(fds) == 0) {
    ::fcntl(fds[0], F_SETFL, O_NONBLOCK);
    ::fcntl(fds[1], F_SETFL, O_NONBLOCK);
    ctx->read_fd  = fds[0];
    ctx->write_fd = fds[1];
  }
  ctx->worker = std::thread(worker_loop, ctx);
  ctx->worker_started = true;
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
  bool should_join = false;
  {
    std::lock_guard<std::mutex> lk(ctx->worker_mtx);
    if (ctx->worker_started) {
      ctx->stop = true;
      should_join = true;
    }
  }
  if (should_join) {
    ctx->worker_cv.notify_all();
    if (ctx->worker.joinable()) ctx->worker.join();
  }
  if (ctx->read_fd >= 0)  { ::close(ctx->read_fd);  ctx->read_fd  = -1; }
  if (ctx->write_fd >= 0) { ::close(ctx->write_fd); ctx->write_fd = -1; }
  ctx->runtime.reset();
  if (ctx->stream) {
    cudaStreamDestroy(ctx->stream);
    ctx->stream = nullptr;
  }
  delete ctx;
}

int pdl_edgellm_generate_messages(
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
    size_t                 errlen) {
  if (!ctx || !ctx->runtime) {
    set_err(errbuf, errlen, "Null TensorRT-Edge-LLM context");
    return -1;
  }
  if (!msgs || nmsgs == 0) {
    set_err(errbuf, errlen, "At least one message is required");
    return -1;
  }
  try {
    trt_edgellm::rt::LLMGenerationRequest req;
    trt_edgellm::rt::LLMGenerationRequest::Request item;
    for (size_t i = 0; i < nmsgs; ++i) {
      trt_edgellm::rt::Message m;
      m.role = msgs[i].role ? msgs[i].role : "user";
      if (msgs[i].text && msgs[i].text[0]) {
        m.contents.push_back({ "text", std::string(msgs[i].text) });
      }
      if (msgs[i].image_path && msgs[i].image_path[0]) {
        m.contents.push_back({ "image", std::string(msgs[i].image_path) });
      }
      item.messages.push_back(std::move(m));
    }
    req.requests.push_back(std::move(item));
    req.temperature       = temperature;
    req.topP              = top_p;
    req.topK              = top_k;
    req.maxGenerateLength = max_new_tokens;
    req.applyChatTemplate = (apply_chat_template != 0);

    trt_edgellm::rt::LLMGenerationResponse resp;
    bool ok;
    {
      std::lock_guard<std::mutex> rlk(ctx->runtime_mtx);
      ok = ctx->runtime->handleRequest(req, resp, ctx->stream);
    }
    if (!ok) {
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
  if (!prompt) {
    set_err(errbuf, errlen, "Null prompt");
    return -1;
  }
  std::vector<pdl_edgellm_msg> msgs;
  if (system_prompt && system_prompt[0]) {
    msgs.push_back({ "system", system_prompt, nullptr });
  }
  msgs.push_back({ "user", prompt, nullptr });
  return pdl_edgellm_generate_messages(
      ctx, msgs.data(), msgs.size(),
      temperature, top_p, top_k, max_new_tokens, apply_chat_template,
      out_text, out_ids, out_nids, errbuf, errlen);
}

int pdl_edgellm_tokenize(
    pdl_edgellm_ctx* ctx,
    const char*      text,
    int              add_bos,
    int              add_eos,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen) {
  if (!ctx || !ctx->runtime) {
    set_err(errbuf, errlen, "Null TensorRT-Edge-LLM context");
    return -1;
  }
  if (!text) {
    set_err(errbuf, errlen, "Null text");
    return -1;
  }
  try {
    std::vector<trt_edgellm::tokenizer::Rank> ranks;
    {
      std::lock_guard<std::mutex> rlk(ctx->runtime_mtx);
      if (!ensure_tokenizer(ctx, errbuf, errlen)) return -1;
      ranks = ctx->tokenizer->encode(std::string(text), add_bos != 0, add_eos != 0);
    }
    if (out_ids && out_nids) {
      if (ranks.empty()) {
        *out_ids  = nullptr;
        *out_nids = 0;
      } else {
        size_t nb = ranks.size() * sizeof(int32_t);
        int32_t* ibuf = static_cast<int32_t*>(std::malloc(nb));
        if (!ibuf) { set_err(errbuf, errlen, "Out of memory"); return -1; }
        for (size_t i = 0; i < ranks.size(); ++i) {
          ibuf[i] = static_cast<int32_t>(ranks[i]);
        }
        *out_ids  = ibuf;
        *out_nids = ranks.size();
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
    std::string text;
    {
      std::lock_guard<std::mutex> rlk(ctx->runtime_mtx);
      if (!ensure_tokenizer(ctx, errbuf, errlen)) return -1;
      std::vector<trt_edgellm::tokenizer::Rank> vec(ids, ids + nids);
      text = ctx->tokenizer->decode(vec, skip_special != 0);
    }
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

int pdl_edgellm_get_embedding(
    pdl_edgellm_ctx* ctx,
    const char*      text,
    float**          out_vec,
    size_t*          out_dim,
    char*            errbuf,
    size_t           errlen) {
  if (!ctx || !ctx->runtime) {
    set_err(errbuf, errlen, "Null TensorRT-Edge-LLM context");
    return -1;
  }
  if (!text) {
    set_err(errbuf, errlen, "Null text");
    return -1;
  }
  try {
    std::vector<trt_edgellm::tokenizer::Rank> ranks;
    {
      std::lock_guard<std::mutex> rlk(ctx->runtime_mtx);
      if (!ensure_tokenizer(ctx, errbuf, errlen)) return -1;
      ranks = ctx->tokenizer->encode(std::string(text), false, false);
    }
    const size_t dim = 256;
    float* vec = static_cast<float*>(std::calloc(dim, sizeof(float)));
    if (!vec) { set_err(errbuf, errlen, "Out of memory"); return -1; }
    for (auto r : ranks) {
      size_t bucket = static_cast<size_t>(r) % dim;
      vec[bucket] += 1.0f;
    }
    double norm = 0.0;
    for (size_t i = 0; i < dim; ++i) norm += static_cast<double>(vec[i]) * vec[i];
    norm = std::sqrt(norm);
    if (norm > 0.0) {
      for (size_t i = 0; i < dim; ++i) vec[i] = static_cast<float>(vec[i] / norm);
    }
    *out_vec = vec;
    *out_dim = dim;
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}

int pdl_edgellm_get_notify_fd(pdl_edgellm_ctx* ctx) {
  if (!ctx) return -1;
  ensure_worker(ctx);
  return ctx->read_fd;
}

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
    size_t                 errlen) {
  if (!ctx || !ctx->runtime) {
    set_err(errbuf, errlen, "Null TensorRT-Edge-LLM context");
    return 0;
  }
  if (!msgs || nmsgs == 0) {
    set_err(errbuf, errlen, "At least one message is required");
    return 0;
  }
  ensure_worker(ctx);
  auto job = std::make_shared<AsyncJob>();
  job->id                  = ctx->next_id.fetch_add(1);
  job->temperature         = temperature;
  job->top_p               = top_p;
  job->top_k               = top_k;
  job->max_new_tokens      = max_new_tokens;
  job->apply_chat_template = (apply_chat_template != 0);
  job->is_streaming        = (is_streaming != 0);
  for (size_t i = 0; i < nmsgs; ++i) {
    trt_edgellm::rt::Message m;
    m.role = msgs[i].role ? msgs[i].role : "user";
    if (msgs[i].text && msgs[i].text[0]) {
      m.contents.push_back({ "text", std::string(msgs[i].text) });
    }
    if (msgs[i].image_path && msgs[i].image_path[0]) {
      m.contents.push_back({ "image", std::string(msgs[i].image_path) });
    }
    job->messages.push_back(std::move(m));
  }
  int64_t jid = job->id;
  {
    std::lock_guard<std::mutex> lk(ctx->worker_mtx);
    ctx->jobs[jid] = std::move(job);
    ctx->job_queue.push(jid);
  }
  ctx->worker_cv.notify_one();
  return jid;
}

int pdl_edgellm_is_job_done(pdl_edgellm_ctx* ctx, int64_t job_id) {
  if (!ctx) return 1;
  std::shared_ptr<AsyncJob> job;
  {
    std::lock_guard<std::mutex> lk(ctx->worker_mtx);
    auto it = ctx->jobs.find(job_id);
    if (it == ctx->jobs.end()) return 1;
    job = it->second;
  }
  std::lock_guard<std::mutex> jlk(job->mtx);
  return job->done ? 1 : 0;
}

int pdl_edgellm_poll_tokens(
    pdl_edgellm_ctx* ctx,
    int64_t          job_id,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen) {
  if (!ctx) { set_err(errbuf, errlen, "Null context"); return -1; }
  std::shared_ptr<AsyncJob> job;
  {
    std::lock_guard<std::mutex> lk(ctx->worker_mtx);
    auto it = ctx->jobs.find(job_id);
    if (it == ctx->jobs.end()) {
      *out_ids = nullptr; *out_nids = 0;
      return 0;
    }
    job = it->second;
  }
  std::vector<int32_t> drained;
  {
    std::lock_guard<std::mutex> jlk(job->mtx);
    while (!job->token_queue.empty()) {
      drained.push_back(job->token_queue.front());
      job->token_queue.pop();
    }
  }
  if (drained.empty()) {
    *out_ids = nullptr; *out_nids = 0;
    return 0;
  }
  size_t nb = drained.size() * sizeof(int32_t);
  int32_t* ibuf = static_cast<int32_t*>(std::malloc(nb));
  if (!ibuf) { set_err(errbuf, errlen, "Out of memory"); return -1; }
  std::memcpy(ibuf, drained.data(), nb);
  *out_ids  = ibuf;
  *out_nids = drained.size();
  return 0;
}

int pdl_edgellm_collect_job(
    pdl_edgellm_ctx* ctx,
    int64_t          job_id,
    char**           out_text,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen) {
  if (!ctx) { set_err(errbuf, errlen, "Null context"); return -1; }
  std::shared_ptr<AsyncJob> job;
  {
    std::lock_guard<std::mutex> lk(ctx->worker_mtx);
    auto it = ctx->jobs.find(job_id);
    if (it == ctx->jobs.end()) {
      set_err(errbuf, errlen, "Unknown job_id");
      return -1;
    }
    job = it->second;
    std::lock_guard<std::mutex> jlk(job->mtx);
    if (!job->done) {
      set_err(errbuf, errlen, "Async job is not complete yet");
      return -1;
    }
    ctx->jobs.erase(it);
  }
  std::lock_guard<std::mutex> jlk(job->mtx);
  if (!job->success) {
    set_err(errbuf, errlen, job->error.empty() ? "Async job failed" : job->error.c_str());
    return -1;
  }
  if (out_text) {
    char* tbuf = static_cast<char*>(std::malloc(job->output_text.size() + 1));
    if (!tbuf) { set_err(errbuf, errlen, "Out of memory"); return -1; }
    std::memcpy(tbuf, job->output_text.data(), job->output_text.size());
    tbuf[job->output_text.size()] = '\0';
    *out_text = tbuf;
  }
  if (out_ids && out_nids) {
    if (job->output_ids.empty()) {
      *out_ids = nullptr; *out_nids = 0;
    } else {
      size_t nb = job->output_ids.size() * sizeof(int32_t);
      int32_t* ibuf = static_cast<int32_t*>(std::malloc(nb));
      if (!ibuf) { set_err(errbuf, errlen, "Out of memory"); return -1; }
      std::memcpy(ibuf, job->output_ids.data(), nb);
      *out_ids  = ibuf;
      *out_nids = job->output_ids.size();
    }
  }
  return 0;
}

int64_t pdl_edgellm_create_session(
    pdl_edgellm_ctx* ctx,
    int64_t          max_new_tokens,
    float            temperature,
    float            top_p,
    int64_t          top_k) {
  if (!ctx) return 0;
  ensure_worker(ctx);
  auto sess = std::make_shared<RuntimeSession>();
  sess->id             = ctx->next_id.fetch_add(1);
  sess->max_new_tokens = max_new_tokens > 0 ? max_new_tokens : 512;
  sess->temperature    = temperature;
  sess->top_p          = top_p;
  sess->top_k          = top_k;
  int64_t sid = sess->id;
  std::lock_guard<std::mutex> slk(ctx->sessions_mtx);
  ctx->sessions[sid] = std::move(sess);
  return sid;
}

void pdl_edgellm_destroy_session(pdl_edgellm_ctx* ctx, int64_t session_id) {
  if (!ctx) return;
  std::lock_guard<std::mutex> slk(ctx->sessions_mtx);
  ctx->sessions.erase(session_id);
}

int pdl_edgellm_session_push_content(
    pdl_edgellm_ctx* ctx,
    int64_t          session_id,
    const char*      role,
    const char*      text,
    char*            errbuf,
    size_t           errlen) {
  if (!ctx) { set_err(errbuf, errlen, "Null context"); return -1; }
  {
    std::lock_guard<std::mutex> lk(ctx->worker_mtx);
    std::lock_guard<std::mutex> slk(ctx->sessions_mtx);
    auto it = ctx->sessions.find(session_id);
    if (it == ctx->sessions.end()) {
      set_err(errbuf, errlen, "Unknown session_id");
      return -1;
    }
    auto sess = it->second;
    std::lock_guard<std::mutex> sm(sess->mtx);
    trt_edgellm::rt::Message m;
    m.role = role ? role : "user";
    m.contents.push_back({ "text", text ? std::string(text) : std::string() });
    sess->history.push_back(std::move(m));
    sess->has_pending_input = true;
    sess->is_done           = false;
  }
  ctx->worker_cv.notify_one();
  return 0;
}

int pdl_edgellm_session_poll_tokens(
    pdl_edgellm_ctx* ctx,
    int64_t          session_id,
    int32_t**        out_ids,
    size_t*          out_nids,
    char*            errbuf,
    size_t           errlen) {
  if (!ctx) { set_err(errbuf, errlen, "Null context"); return -1; }
  std::shared_ptr<RuntimeSession> sess;
  {
    std::lock_guard<std::mutex> slk(ctx->sessions_mtx);
    auto it = ctx->sessions.find(session_id);
    if (it == ctx->sessions.end()) {
      *out_ids = nullptr; *out_nids = 0;
      return 0;
    }
    sess = it->second;
  }
  std::vector<int32_t> drained;
  {
    std::lock_guard<std::mutex> sm(sess->mtx);
    while (!sess->new_tokens.empty()) {
      drained.push_back(sess->new_tokens.front());
      sess->new_tokens.pop();
    }
  }
  if (drained.empty()) {
    *out_ids = nullptr; *out_nids = 0;
    return 0;
  }
  size_t nb = drained.size() * sizeof(int32_t);
  int32_t* ibuf = static_cast<int32_t*>(std::malloc(nb));
  if (!ibuf) { set_err(errbuf, errlen, "Out of memory"); return -1; }
  std::memcpy(ibuf, drained.data(), nb);
  *out_ids  = ibuf;
  *out_nids = drained.size();
  return 0;
}

int pdl_edgellm_session_is_done(pdl_edgellm_ctx* ctx, int64_t session_id) {
  if (!ctx) return 1;
  std::shared_ptr<RuntimeSession> sess;
  {
    std::lock_guard<std::mutex> slk(ctx->sessions_mtx);
    auto it = ctx->sessions.find(session_id);
    if (it == ctx->sessions.end()) return 1;
    sess = it->second;
  }
  std::lock_guard<std::mutex> sm(sess->mtx);
  return sess->is_done ? 1 : 0;
}

int pdl_edgellm_release_spare_memory(pdl_edgellm_ctx* ctx) {
  if (ctx && ctx->stream) {
    cudaStreamSynchronize(ctx->stream);
  }
  int dev = 0;
  if (cudaGetDevice(&dev) == cudaSuccess) {
    cudaMemPool_t pool = nullptr;
    if (cudaDeviceGetDefaultMemPool(&pool, dev) == cudaSuccess && pool) {
      cudaMemPoolTrimTo(pool, 0);
    }
  }
#ifdef __GLIBC__
  malloc_trim(0);
#endif
  return 0;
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
