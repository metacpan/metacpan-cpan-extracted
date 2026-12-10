#include "trt_bridge.h"
#include <NvInfer.h>
#include <cuda_runtime_api.h>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <type_traits>
#include <unordered_map>
#include <vector>

class TrtLogger : public nvinfer1::ILogger {
  void log(Severity s, const char* msg) noexcept override { (void)s; (void)msg; }
};
static TrtLogger gLogger;

struct CachedDevBuf {
  void*  ptr = nullptr;
  size_t cap = 0;
};

struct pdl_trt_ctx {
  std::unique_ptr<nvinfer1::IRuntime> runtime;
  std::unique_ptr<nvinfer1::ICudaEngine> engine;
  std::unique_ptr<nvinfer1::IExecutionContext> exec;
  cudaStream_t stream = nullptr;
  bool is_unified = false;
  std::unordered_map<std::string, CachedDevBuf> dev_bufs;

  ~pdl_trt_ctx() {
    exec.reset();
    engine.reset();
    runtime.reset();
    for (auto& kv : dev_bufs) {
      if (kv.second.ptr) cudaFree(kv.second.ptr);
    }
    if (stream) cudaStreamDestroy(stream);
  }
};

static void set_err(char* buf, size_t len, const char* msg) {
  if (buf && len > 0) { std::strncpy(buf, msg, len - 1); buf[len - 1] = '\0'; }
}

extern "C" {
int pdl_trt_set_device(int device_id, char* errbuf, size_t errlen) {
  if (device_id < 0) { set_err(errbuf, errlen, "Invalid CUDA device index"); return -1; }
  cudaError_t ce = cudaSetDevice(device_id);
  if (ce != cudaSuccess) {
    set_err(errbuf, errlen, cudaGetErrorString(ce));
    return -1;
  }
  return 0;
}

pdl_trt_ctx* pdl_trt_load_engine(const char* engine_path, char* errbuf, size_t errlen) {
  std::ifstream f(engine_path, std::ios::binary | std::ios::ate);
  if (!f) { set_err(errbuf, errlen, "Cannot open TensorRT engine file"); return nullptr; }
  std::streampos sz = f.tellg();
  if (sz <= 0) { set_err(errbuf, errlen, "Empty or unreadable TensorRT engine file"); return nullptr; }
  f.seekg(0, std::ios::beg);
  std::vector<char> buf(static_cast<size_t>(sz));
  if (!f.read(buf.data(), static_cast<std::streamsize>(sz))) { set_err(errbuf, errlen, "Failed to read engine file"); return nullptr; }

  auto ctx = std::make_unique<pdl_trt_ctx>();
  ctx->runtime.reset(nvinfer1::createInferRuntime(gLogger));
  if (!ctx->runtime) { set_err(errbuf, errlen, "createInferRuntime failed"); return nullptr; }
  ctx->engine.reset(ctx->runtime->deserializeCudaEngine(buf.data(), buf.size()));
  if (!ctx->engine) { set_err(errbuf, errlen, "deserializeCudaEngine failed"); return nullptr; }
  ctx->exec.reset(ctx->engine->createExecutionContext());
  if (!ctx->exec) { set_err(errbuf, errlen, "createExecutionContext failed"); return nullptr; }
  if (cudaStreamCreate(&ctx->stream) != cudaSuccess) {
    set_err(errbuf, errlen, "cudaStreamCreate failed");
    return nullptr;
  }
  int dev = 0, integrated = 0, can_map = 0;
  if (cudaGetDevice(&dev) == cudaSuccess) {
    cudaDeviceGetAttribute(&integrated, cudaDevAttrIntegrated, dev);
    cudaDeviceGetAttribute(&can_map, cudaDevAttrCanMapHostMemory, dev);
    ctx->is_unified = (integrated != 0 && can_map != 0);
  }
  return ctx.release();
}

void pdl_trt_free(pdl_trt_ctx* ctx) { delete ctx; }

int pdl_trt_io_count(pdl_trt_ctx* ctx) {
  if (!ctx || !ctx->engine) return 0;
  return static_cast<int>(ctx->engine->getNbIOTensors());
}

static int trt_dtype_to_code(nvinfer1::DataType dt) {
  switch (dt) {
    case nvinfer1::DataType::kFLOAT: return 1;
    case nvinfer1::DataType::kINT32: return 2;
#if defined(NV_TENSORRT_MAJOR) && (NV_TENSORRT_MAJOR >= 9)
    case nvinfer1::DataType::kINT64: return 3;
#endif
    case nvinfer1::DataType::kINT8:  return 4;
    case nvinfer1::DataType::kUINT8: return 5;
    case nvinfer1::DataType::kBOOL:  return 6;
    case nvinfer1::DataType::kHALF:  return 7;
    default: return 0;
  }
}

int pdl_trt_tensor_info(pdl_trt_ctx* ctx, int idx,
                        char* namebuf, size_t namelen,
                        int* is_output, int* dtype_code,
                        int64_t* dims_out, int max_dims, int* ndims_out,
                        char* errbuf, size_t errlen) {
  if (!ctx || !ctx->engine) { set_err(errbuf, errlen, "Null TensorRT context"); return -1; }
  int count = static_cast<int>(ctx->engine->getNbIOTensors());
  if (idx < 0 || idx >= count) { set_err(errbuf, errlen, "Tensor index out of range"); return -1; }
  const char* name = ctx->engine->getIOTensorName(idx);
  if (!name) { set_err(errbuf, errlen, "Null tensor name"); return -1; }
  if (namebuf && namelen > 0) {
    std::strncpy(namebuf, name, namelen - 1);
    namebuf[namelen - 1] = '\0';
  }
  nvinfer1::TensorIOMode mode = ctx->engine->getTensorIOMode(name);
  if (is_output) *is_output = (mode == nvinfer1::TensorIOMode::kOUTPUT) ? 1 : 0;
  if (dtype_code) *dtype_code = trt_dtype_to_code(ctx->engine->getTensorDataType(name));
  nvinfer1::Dims dims = ctx->engine->getTensorShape(name);
  int nd = dims.nbDims > 0 ? dims.nbDims : 0;
  if (ndims_out) *ndims_out = nd;
  if (dims_out && max_dims > 0) {
    int ncopy = nd < max_dims ? nd : max_dims;
    for (int i = 0; i < ncopy; ++i) {
      dims_out[i] = static_cast<int64_t>(dims.d[i]);
    }
  }
  return 0;
}

int pdl_trt_set_input_shape(pdl_trt_ctx* ctx, const char* name,
                            const int64_t* dims, int ndims,
                            char* errbuf, size_t errlen) {
  if (!ctx || !ctx->exec || !name) { set_err(errbuf, errlen, "Null TensorRT context or name"); return -1; }
  if (ndims < 0 || ndims > nvinfer1::Dims::MAX_DIMS) {
    set_err(errbuf, errlen, "Input rank exceeds TensorRT MAX_DIMS");
    return -1;
  }
  nvinfer1::Dims d;
  d.nbDims = ndims;
  for (int i = 0; i < ndims; ++i) {
    d.d[i] = static_cast<std::decay_t<decltype(d.d[0])>>(dims[i]);
  }
  if (!ctx->exec->setInputShape(name, d)) {
    set_err(errbuf, errlen, "TensorRT setInputShape failed");
    return -1;
  }
  return 0;
}

int pdl_trt_exec_tensor_shape(pdl_trt_ctx* ctx, const char* name,
                              int64_t* dims_out, int max_dims, int* ndims_out,
                              char* errbuf, size_t errlen) {
  if (!ctx || !ctx->exec || !name) { set_err(errbuf, errlen, "Null TensorRT context or name"); return -1; }
  nvinfer1::Dims dims = ctx->exec->getTensorShape(name);
  if (dims.nbDims < 0) {
    set_err(errbuf, errlen, "TensorRT getTensorShape failed");
    return -1;
  }
  if (ndims_out) *ndims_out = dims.nbDims;
  if (dims_out && max_dims > 0) {
    int ncopy = dims.nbDims < max_dims ? dims.nbDims : max_dims;
    for (int i = 0; i < ncopy; ++i) {
      dims_out[i] = static_cast<int64_t>(dims.d[i]);
    }
  }
  return 0;
}

static void* get_cached_dev_buf(pdl_trt_ctx* ctx, const char* name, size_t nbytes) {
  size_t need = nbytes > 0 ? nbytes : 1;
  auto& entry = ctx->dev_bufs[std::string(name)];
  if (entry.cap < need) {
    if (entry.ptr) { cudaFree(entry.ptr); entry.ptr = nullptr; entry.cap = 0; }
    if (cudaMalloc(&entry.ptr, need) != cudaSuccess) return nullptr;
    entry.cap = need;
  }
  return entry.ptr;
}

int pdl_trt_run_named(pdl_trt_ctx* ctx,
                      int n_in, const char* const* in_names,
                      const void* const* in_ptrs, const size_t* in_bytes,
                      int n_out, const char* const* out_names,
                      void* const* out_ptrs, const size_t* out_bytes,
                      char* errbuf, size_t errlen) {
  if (!ctx || !ctx->exec || !ctx->engine || !ctx->stream) {
    set_err(errbuf, errlen, "Null TensorRT context");
    return -1;
  }
  if (n_in <= 0 || n_out <= 0) {
    set_err(errbuf, errlen, "Engine requires at least 1 input and 1 output");
    return -1;
  }

  cudaStream_t stream = ctx->stream;
  std::vector<void*> registered_ptrs;
  std::vector<void*> out_dev_copied(static_cast<size_t>(n_out), nullptr);
  int rc = -1;

  for (int i = 0; i < n_in; ++i) {
    void* d_ptr = nullptr;
    bool zero_copy = false;
    if (ctx->is_unified && in_bytes[i] > 0 && in_ptrs[i]) {
      void* h_ptr = const_cast<void*>(in_ptrs[i]);
      if (cudaHostRegister(h_ptr, in_bytes[i], cudaHostRegisterMapped) == cudaSuccess) {
        if (cudaHostGetDevicePointer(&d_ptr, h_ptr, 0) == cudaSuccess) {
          registered_ptrs.push_back(h_ptr);
          zero_copy = true;
        } else {
          cudaHostUnregister(h_ptr);
        }
      }
    }
    if (!zero_copy) {
      d_ptr = get_cached_dev_buf(ctx, in_names[i], in_bytes[i]);
      if (!d_ptr) { set_err(errbuf, errlen, "cudaMalloc failed for input tensor"); goto cleanup; }
      if (in_bytes[i] > 0 &&
          cudaMemcpyAsync(d_ptr, in_ptrs[i], in_bytes[i], cudaMemcpyHostToDevice, stream) != cudaSuccess) {
        set_err(errbuf, errlen, "cudaMemcpyAsync H2D failed");
        goto cleanup;
      }
    }
    if (!ctx->exec->setTensorAddress(in_names[i], d_ptr)) {
      set_err(errbuf, errlen, "setTensorAddress failed for input tensor");
      goto cleanup;
    }
  }

  for (int i = 0; i < n_out; ++i) {
    void* d_ptr = nullptr;
    bool zero_copy = false;
    if (ctx->is_unified && out_bytes[i] > 0 && out_ptrs[i]) {
      if (cudaHostRegister(out_ptrs[i], out_bytes[i], cudaHostRegisterMapped) == cudaSuccess) {
        if (cudaHostGetDevicePointer(&d_ptr, out_ptrs[i], 0) == cudaSuccess) {
          registered_ptrs.push_back(out_ptrs[i]);
          zero_copy = true;
        } else {
          cudaHostUnregister(out_ptrs[i]);
        }
      }
    }
    if (!zero_copy) {
      d_ptr = get_cached_dev_buf(ctx, out_names[i], out_bytes[i]);
      if (!d_ptr) { set_err(errbuf, errlen, "cudaMalloc failed for output tensor"); goto cleanup; }
      out_dev_copied[i] = d_ptr;
    }
    if (!ctx->exec->setTensorAddress(out_names[i], d_ptr)) {
      set_err(errbuf, errlen, "setTensorAddress failed for output tensor");
      goto cleanup;
    }
  }

  if (!ctx->exec->enqueueV3(stream)) {
    set_err(errbuf, errlen, "TensorRT enqueueV3 failed");
    goto cleanup;
  }

  for (int i = 0; i < n_out; ++i) {
    if (out_dev_copied[i] && out_bytes[i] > 0 &&
        cudaMemcpyAsync(out_ptrs[i], out_dev_copied[i], out_bytes[i], cudaMemcpyDeviceToHost, stream) != cudaSuccess) {
      set_err(errbuf, errlen, "cudaMemcpyAsync D2H failed");
      goto cleanup;
    }
  }

  if (cudaStreamSynchronize(stream) != cudaSuccess) {
    set_err(errbuf, errlen, "cudaStreamSynchronize failed");
    goto cleanup;
  }
  rc = 0;

cleanup:
  for (void* p : registered_ptrs) { cudaHostUnregister(p); }
  return rc;
}

static bool tensor_nelem_f32(nvinfer1::ICudaEngine* engine, const char* name, size_t* out_nelem) {
  if (!engine || !name) return false;
  if (engine->getTensorDataType(name) != nvinfer1::DataType::kFLOAT) return false;
  nvinfer1::Dims dims = engine->getTensorShape(name);
  if (dims.nbDims <= 0) return false;
  size_t n = 1;
  for (int i = 0; i < dims.nbDims; ++i) {
    if (dims.d[i] <= 0) return false;
    if (n > SIZE_MAX / static_cast<size_t>(dims.d[i])) return false;
    n *= static_cast<size_t>(dims.d[i]);
  }
  *out_nelem = n;
  return true;
}

int pdl_trt_run_f32(pdl_trt_ctx* ctx, const float* in_data, size_t in_nelem, float* out_data, size_t out_nelem, char* errbuf, size_t errlen) {
  if (!ctx || !ctx->exec || !ctx->engine) { set_err(errbuf, errlen, "Null TensorRT context"); return -1; }
  if (!in_data || !out_data) { set_err(errbuf, errlen, "Null data buffer"); return -1; }
  if (ctx->engine->getNbIOTensors() < 2) { set_err(errbuf, errlen, "Engine must have at least 2 IO tensors"); return -1; }
  const char* in_name  = ctx->engine->getIOTensorName(0);
  const char* out_name = ctx->engine->getIOTensorName(1);
  size_t exp_in = 0, exp_out = 0;
  if (!tensor_nelem_f32(ctx->engine.get(), in_name, &exp_in) || in_nelem != exp_in) {
    set_err(errbuf, errlen, "Input tensor shape or dtype mismatch");
    return -1;
  }
  if (!tensor_nelem_f32(ctx->engine.get(), out_name, &exp_out) || out_nelem != exp_out) {
    set_err(errbuf, errlen, "Output tensor shape or dtype mismatch");
    return -1;
  }
  if (in_nelem > SIZE_MAX / sizeof(float) || out_nelem > SIZE_MAX / sizeof(float)) {
    set_err(errbuf, errlen, "Tensor byte size overflow");
    return -1;
  }
  const size_t in_bytes  = in_nelem * sizeof(float);
  const size_t out_bytes = out_nelem * sizeof(float);

  void *d_in = nullptr, *d_out = nullptr;
  cudaStream_t stream = nullptr;
  int rc = -1;
  if (cudaStreamCreate(&stream) != cudaSuccess) {
    set_err(errbuf, errlen, "cudaStreamCreate failed");
    return -1;
  }
  if (cudaMalloc(&d_in, in_bytes) != cudaSuccess || cudaMalloc(&d_out, out_bytes) != cudaSuccess) {
    set_err(errbuf, errlen, "cudaMalloc failed");
    goto cleanup;
  }
  if (cudaMemcpyAsync(d_in, in_data, in_bytes, cudaMemcpyHostToDevice, stream) != cudaSuccess) {
    set_err(errbuf, errlen, "cudaMemcpyAsync H2D failed");
    goto cleanup;
  }
  ctx->exec->setTensorAddress(in_name, d_in);
  ctx->exec->setTensorAddress(out_name, d_out);
  if (!ctx->exec->enqueueV3(stream)) {
    set_err(errbuf, errlen, "TensorRT enqueueV3 failed");
    goto cleanup;
  }
  if (cudaMemcpyAsync(out_data, d_out, out_bytes, cudaMemcpyDeviceToHost, stream) != cudaSuccess) {
    set_err(errbuf, errlen, "cudaMemcpyAsync D2H failed");
    goto cleanup;
  }
  if (cudaStreamSynchronize(stream) != cudaSuccess) {
    set_err(errbuf, errlen, "cudaStreamSynchronize failed");
    goto cleanup;
  }
  rc = 0;

cleanup:
  if (d_in) cudaFree(d_in);
  if (d_out) cudaFree(d_out);
  if (stream) cudaStreamDestroy(stream);
  return rc;
}
}
