#include "libtorch_bridge.h"
#include <torch/script.h>
#include <torch/torch.h>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

struct pdl_torch_mod {
  torch::jit::script::Module module;
  torch::Device device{torch::kCPU};
};

static void set_err(char* buf, size_t len, const char* msg) {
  if (buf && len > 0) { std::strncpy(buf, msg, len - 1); buf[len - 1] = '\0'; }
}

static torch::ScalarType code_to_torch_dtype(int code) {
  switch (code) {
    case 0: return torch::kFloat32;
    case 1: return torch::kFloat64;
    case 2: return torch::kInt32;
    case 3: return torch::kInt64;
    default: return torch::kFloat32;
  }
}

static int torch_dtype_to_code(torch::ScalarType st, size_t* elem_sz) {
  switch (st) {
    case torch::kFloat32: *elem_sz = 4; return 0;
    case torch::kFloat64: *elem_sz = 8; return 1;
    case torch::kInt32:   *elem_sz = 4; return 2;
    case torch::kInt64:   *elem_sz = 8; return 3;
    default:              *elem_sz = 4; return -1;
  }
}

extern "C" {
int pdl_torch_has_cuda(void) { return torch::cuda::is_available() ? 1 : 0; }

pdl_torch_mod* pdl_torch_load(const char* pt_path, int use_cuda, char* errbuf, size_t errlen) {
  try {
    auto m = std::make_unique<pdl_torch_mod>();
    m->device = (use_cuda && torch::cuda::is_available()) ? torch::Device(torch::kCUDA) : torch::Device(torch::kCPU);
    m->module = torch::jit::load(pt_path, m->device);
    m->module.eval();
    return m.release();
  } catch (const std::exception& e) {
    std::string msg = e.what();
    if (msg.find("PytorchStreamReader") != std::string::npos || msg.find("constants.pkl") != std::string::npos) {
      msg += " (hint: PDL::ML::Engine::LibTorch requires a TorchScript archive exported via torch.jit.script/trace, not a plain state_dict .pt file)";
    }
    set_err(errbuf, errlen, msg.c_str());
    return nullptr;
  }
}

int pdl_torch_input_count(pdl_torch_mod* mod) {
  if (!mod) return 1;
  try {
    auto method = mod->module.get_method("forward");
    size_t n = method.function().getSchema().arguments().size();
    return (n > 1) ? static_cast<int>(n - 1) : 1;
  } catch (...) {
    return 1;
  }
}

void pdl_torch_free(pdl_torch_mod* mod) { delete mod; }
void pdl_torch_free_buf(float* buf) { delete[] buf; }
void pdl_torch_free_raw(void* buf) { delete[] static_cast<char*>(buf); }
void pdl_torch_free_dims(int64_t* dims) { delete[] dims; }

int pdl_torch_forward_f32(pdl_torch_mod* mod, const float* in_data, const int64_t* dims, int ndims, float** out_data, size_t* out_nelem, char* errbuf, size_t errlen) {
  try {
    torch::NoGradGuard no_grad;
    std::vector<int64_t> shape(dims, dims + ndims);
    auto t = torch::from_blob(const_cast<float*>(in_data), shape, torch::kFloat32).to(mod->device);
    auto out = mod->module.forward({t}).toTensor().to(torch::kCPU).contiguous();
    size_t n = static_cast<size_t>(out.numel());
    float* buf = new float[n];
    std::memcpy(buf, out.data_ptr<float>(), n * sizeof(float));
    *out_data = buf;
    *out_nelem = n;
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}

int pdl_torch_forward_typed(
    pdl_torch_mod* mod,
    const void* in_data, int in_dtype,
    const int64_t* dims, int ndims,
    void** out_data, int* out_dtype,
    int64_t** out_dims, int* out_ndims, size_t* out_nbytes,
    char* errbuf, size_t errlen) {
  try {
    torch::NoGradGuard no_grad;
    std::vector<int64_t> shape(dims, dims + ndims);
    auto opts = torch::TensorOptions().dtype(code_to_torch_dtype(in_dtype));
    auto t = torch::from_blob(const_cast<void*>(in_data), shape, opts).clone().to(mod->device);
    auto out = mod->module.forward({t}).toTensor().to(torch::kCPU).contiguous();

    size_t elem_sz = 4;
    int ocode = torch_dtype_to_code(out.scalar_type(), &elem_sz);
    if (ocode < 0) {
      out = out.to(torch::kFloat32).contiguous();
      ocode = 0;
      elem_sz = 4;
    }
    size_t nbytes = static_cast<size_t>(out.numel()) * elem_sz;
    char* buf = new char[nbytes > 0 ? nbytes : 1];
    if (nbytes > 0) {
      std::memcpy(buf, out.data_ptr(), nbytes);
    }
    int od = static_cast<int>(out.dim());
    int64_t* oshape = new int64_t[od > 0 ? od : 1];
    for (int i = 0; i < od; ++i) oshape[i] = out.size(i);

    *out_data   = buf;
    *out_dtype  = ocode;
    *out_dims   = oshape;
    *out_ndims  = od;
    *out_nbytes = nbytes;
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}
}
