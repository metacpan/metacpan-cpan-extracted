#include "litert_bridge.h"
#include <cstring>
#include <memory>
#include <string>
#include "tensorflow/lite/interpreter.h"
#include "tensorflow/lite/kernels/register.h"
#include "tensorflow/lite/model.h"
#ifdef HAS_CORAL
#include "edgetpu.h"
#endif
#ifdef HAS_TFLITE_GPU
#include "tensorflow/lite/delegates/gpu/delegate.h"
#endif

struct pdl_litert_ctx {
  std::unique_ptr<tflite::FlatBufferModel> model;
#ifdef HAS_CORAL
  std::shared_ptr<edgetpu::EdgeTpuContext> edgetpu_ctx;
#endif
#ifdef HAS_TFLITE_GPU
  TfLiteDelegate* gpu_delegate = nullptr;
#endif
  std::unique_ptr<tflite::Interpreter> interpreter;
};

static void set_err(char* buf, size_t len, const char* msg) {
  if (buf && len > 0) { std::strncpy(buf, msg, len - 1); buf[len - 1] = '\0'; }
}

static int tflite_type_to_code(TfLiteType t) {
  switch (t) {
    case kTfLiteFloat32: return 0;
    case kTfLiteFloat64: return 1;
    case kTfLiteInt32:   return 2;
    case kTfLiteInt64:   return 3;
    case kTfLiteUInt8:   return 4;
    case kTfLiteInt8:    return 5;
    case kTfLiteInt16:   return 6;
    default:             return -1;
  }
}

extern "C" {
int pdl_litert_has_gpu_delegate(void) {
#ifdef HAS_TFLITE_GPU
  TfLiteGpuDelegateOptionsV2 opts = TfLiteGpuDelegateOptionsV2Default();
  TfLiteDelegate* del = TfLiteGpuDelegateV2Create(&opts);
  if (del) {
    TfLiteGpuDelegateV2Delete(del);
    return 1;
  }
  return 0;
#else
  return 0;
#endif
}

int pdl_litert_has_edgetpu(void) {
#ifdef HAS_CORAL
  return 1;
#else
  return 0;
#endif
}

pdl_litert_ctx* pdl_litert_load(const char* model_path, int delegate_mode, int num_threads, char* errbuf, size_t errlen) {
  auto ctx = std::make_unique<pdl_litert_ctx>();
  ctx->model = tflite::FlatBufferModel::BuildFromFile(model_path);
  if (!ctx->model) { set_err(errbuf, errlen, "Failed to load TFLite/LiteRT model file"); return nullptr; }
  tflite::ops::builtin::BuiltinOpResolver resolver;
  if (delegate_mode == 1) {
#ifdef HAS_CORAL
    ctx->edgetpu_ctx = edgetpu::EdgeTpuManager::GetSingleton()->OpenDevice();
    if (!ctx->edgetpu_ctx) {
      set_err(errbuf, errlen, "Failed to open Coral EdgeTPU device");
      return nullptr;
    }
    resolver.AddCustom(edgetpu::kCustomOp, edgetpu::RegisterCustomOp());
#else
    set_err(errbuf, errlen, "Coral EdgeTPU delegate is not enabled in this LiteRT build");
    return nullptr;
#endif
  }
  tflite::InterpreterBuilder(*ctx->model, resolver)(&ctx->interpreter);
  if (!ctx->interpreter) { set_err(errbuf, errlen, "Failed to build TFLite/LiteRT interpreter"); return nullptr; }
#ifdef HAS_CORAL
  if (ctx->edgetpu_ctx) {
    ctx->interpreter->SetExternalContext(kTfLiteEdgeTpuContext, ctx->edgetpu_ctx.get());
  }
#endif
  if (delegate_mode == 2) {
#ifdef HAS_TFLITE_GPU
    TfLiteGpuDelegateOptionsV2 opts = TfLiteGpuDelegateOptionsV2Default();
    ctx->gpu_delegate = TfLiteGpuDelegateV2Create(&opts);
    if (!ctx->gpu_delegate) {
      set_err(errbuf, errlen, "Failed to create LiteRT GPU delegate (Vulkan/OpenCL)");
      return nullptr;
    }
    if (ctx->interpreter->ModifyGraphWithDelegate(ctx->gpu_delegate) != kTfLiteOk) {
      TfLiteGpuDelegateV2Delete(ctx->gpu_delegate);
      ctx->gpu_delegate = nullptr;
      set_err(errbuf, errlen, "ModifyGraphWithDelegate(GPU) failed");
      return nullptr;
    }
#else
    set_err(errbuf, errlen, "GPU delegate (Vulkan/OpenCL) is not enabled in this LiteRT build");
    return nullptr;
#endif
  }
  if (num_threads > 0) ctx->interpreter->SetNumThreads(num_threads);
  if (ctx->interpreter->AllocateTensors() != kTfLiteOk) {
#ifdef HAS_TFLITE_GPU
    if (ctx->gpu_delegate) { TfLiteGpuDelegateV2Delete(ctx->gpu_delegate); ctx->gpu_delegate = nullptr; }
#endif
    set_err(errbuf, errlen, "AllocateTensors failed");
    return nullptr;
  }
  return ctx.release();
}

void pdl_litert_free(pdl_litert_ctx* ctx) {
  if (!ctx) return;
  ctx->interpreter.reset();
#ifdef HAS_TFLITE_GPU
  if (ctx->gpu_delegate) {
    TfLiteGpuDelegateV2Delete(ctx->gpu_delegate);
    ctx->gpu_delegate = nullptr;
  }
#endif
  delete ctx;
}

int pdl_litert_input_count(pdl_litert_ctx* ctx) {
  if (!ctx || !ctx->interpreter) return 0;
  return static_cast<int>(ctx->interpreter->inputs().size());
}

int pdl_litert_output_count(pdl_litert_ctx* ctx) {
  if (!ctx || !ctx->interpreter) return 0;
  return static_cast<int>(ctx->interpreter->outputs().size());
}

int pdl_litert_tensor_info(
    pdl_litert_ctx* ctx, int is_input, int idx,
    const char** name_out, int* dtype_out,
    const int** dims_out, int* ndims_out, size_t* bytes_out) {
  if (!ctx || !ctx->interpreter) return -1;
  const auto& vec = is_input ? ctx->interpreter->inputs() : ctx->interpreter->outputs();
  if (idx < 0 || static_cast<size_t>(idx) >= vec.size()) return -1;
  TfLiteTensor* t = ctx->interpreter->tensor(vec[idx]);
  if (!t) return -1;
  *name_out  = t->name ? t->name : "";
  *dtype_out = tflite_type_to_code(t->type);
  *dims_out  = t->dims ? t->dims->data : nullptr;
  *ndims_out = t->dims ? t->dims->size : 0;
  *bytes_out = t->bytes;
  return 0;
}

int pdl_litert_set_input_raw(pdl_litert_ctx* ctx, int idx, const void* data, size_t nbytes, char* errbuf, size_t errlen) {
  if (!ctx || !ctx->interpreter) { set_err(errbuf, errlen, "Null interpreter"); return -1; }
  TfLiteTensor* t = ctx->interpreter->input_tensor(idx);
  if (!t) { set_err(errbuf, errlen, "Invalid input tensor index"); return -1; }
  if (nbytes != t->bytes) { set_err(errbuf, errlen, "Input tensor byte size mismatch"); return -1; }
  std::memcpy(t->data.raw, data, nbytes);
  return 0;
}

int pdl_litert_invoke(pdl_litert_ctx* ctx, char* errbuf, size_t errlen) {
  if (!ctx || !ctx->interpreter) { set_err(errbuf, errlen, "Null interpreter"); return -1; }
  if (ctx->interpreter->Invoke() != kTfLiteOk) { set_err(errbuf, errlen, "Invoke failed"); return -1; }
  return 0;
}

int pdl_litert_get_output_raw(pdl_litert_ctx* ctx, int idx, void* out_buf, size_t nbytes, char* errbuf, size_t errlen) {
  if (!ctx || !ctx->interpreter) { set_err(errbuf, errlen, "Null interpreter"); return -1; }
  TfLiteTensor* t = ctx->interpreter->output_tensor(idx);
  if (!t) { set_err(errbuf, errlen, "Invalid output tensor index"); return -1; }
  if (nbytes != t->bytes) { set_err(errbuf, errlen, "Output tensor byte size mismatch"); return -1; }
  std::memcpy(out_buf, t->data.raw, nbytes);
  return 0;
}

size_t pdl_litert_output_nelem(pdl_litert_ctx* ctx, int idx) {
  if (!ctx || !ctx->interpreter) return 0;
  int tid = ctx->interpreter->outputs()[idx];
  TfLiteTensor* t = ctx->interpreter->tensor(tid);
  size_t n = 1;
  for (int i = 0; i < t->dims->size; i++) n *= static_cast<size_t>(t->dims->data[i]);
  return n;
}

int pdl_litert_run_f32(pdl_litert_ctx* ctx, const float* in_data, size_t in_nelem, float* out_data, size_t out_nelem, char* errbuf, size_t errlen) {
  if (!ctx || !ctx->interpreter) { set_err(errbuf, errlen, "Null interpreter"); return -1; }
  if (!in_data || !out_data) { set_err(errbuf, errlen, "Null data buffer"); return -1; }
  if (in_nelem > SIZE_MAX / sizeof(float) || out_nelem > SIZE_MAX / sizeof(float)) {
    set_err(errbuf, errlen, "Tensor element count overflow");
    return -1;
  }
  const size_t in_bytes_needed  = in_nelem * sizeof(float);
  const size_t out_bytes_needed = out_nelem * sizeof(float);
  TfLiteTensor* in_tensor  = ctx->interpreter->input_tensor(0);
  TfLiteTensor* out_tensor = ctx->interpreter->output_tensor(0);
  if (!in_tensor || !out_tensor) { set_err(errbuf, errlen, "Missing input or output tensor 0"); return -1; }
  if (in_bytes_needed != in_tensor->bytes) { set_err(errbuf, errlen, "Input byte size mismatch with tensor 0"); return -1; }
  if (out_bytes_needed != out_tensor->bytes) { set_err(errbuf, errlen, "Output byte size mismatch with tensor 0"); return -1; }
  float* dst = ctx->interpreter->typed_input_tensor<float>(0);
  if (!dst) { set_err(errbuf, errlen, "Input tensor 0 is not float32"); return -1; }
  std::memcpy(dst, in_data, in_bytes_needed);
  if (ctx->interpreter->Invoke() != kTfLiteOk) { set_err(errbuf, errlen, "Invoke failed"); return -1; }
  float* src = ctx->interpreter->typed_output_tensor<float>(0);
  if (!src) { set_err(errbuf, errlen, "Output tensor 0 is not float32"); return -1; }
  std::memcpy(out_data, src, out_bytes_needed);
  return 0;
}
}
