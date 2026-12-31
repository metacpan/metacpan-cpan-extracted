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

struct pdl_torch_tensor {
  torch::Tensor t;
};

struct pdl_torch_optim {
  std::unique_ptr<torch::optim::AdamW> opt;
};

static void set_err(char* buf, size_t len, const char* msg) {
  if (buf && len > 0) { std::strncpy(buf, msg, len - 1); buf[len - 1] = '\0'; }
}

static torch::ScalarType code_to_torch_dtype(int code) {
  switch (code) {
    case 0: return torch::kBool;
    case 1: return torch::kUInt8;
    case 2: return torch::kInt8;
    case 3: return torch::kInt32;
    case 4: return torch::kInt64;
    case 5: return torch::kFloat8_e4m3fn;
    case 6: return torch::kFloat16;
    case 7: return torch::kBFloat16;
    case 8: return torch::kFloat32;
    case 9: return torch::kFloat64;
    default: return torch::kFloat32;
  }
}

static int torch_dtype_to_code(torch::ScalarType st, size_t* elem_sz) {
  switch (st) {
    case torch::kBool:           *elem_sz = 1; return 0;
    case torch::kUInt8:          *elem_sz = 1; return 1;
    case torch::kInt8:           *elem_sz = 1; return 2;
    case torch::kInt32:          *elem_sz = 4; return 3;
    case torch::kInt64:          *elem_sz = 8; return 4;
    case torch::kFloat8_e4m3fn:  *elem_sz = 1; return 5;
    case torch::kFloat16:        *elem_sz = 2; return 6;
    case torch::kBFloat16:       *elem_sz = 2; return 7;
    case torch::kFloat32:        *elem_sz = 4; return 8;
    case torch::kFloat64:        *elem_sz = 8; return 9;
    default:                     *elem_sz = 4; return -1;
  }
}

static torch::Device parse_device(const char* dev_str) {
  if (!dev_str || dev_str[0] == '\0' || std::strcmp(dev_str, "cpu") == 0) {
    return torch::Device(torch::kCPU);
  }
  return torch::Device(std::string(dev_str));
}

static pdl_torch_tensor* wrap_tensor(torch::Tensor t) {
  auto h = std::make_unique<pdl_torch_tensor>();
  h->t = std::move(t);
  return h.release();
}

extern "C" {
int pdl_torch_has_cuda(void) {
  try { return torch::cuda::is_available() ? 1 : 0; } catch (...) { return 0; }
}
int pdl_torch_has_mps(void) {
  try { return torch::hasMPS() ? 1 : 0; } catch (...) { return 0; }
}
void pdl_torch_manual_seed(uint64_t seed) { torch::manual_seed(seed); }

pdl_torch_mod* pdl_torch_load(const char* pt_path, const char* device, char* errbuf, size_t errlen) {
  try {
    auto m = std::make_unique<pdl_torch_mod>();
    m->device = parse_device(device);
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
    if (ocode < 0 || (ocode >= 5 && ocode <= 7)) { /* no PDL type for fp8/f16/bf16 */
      out = out.to(torch::kFloat32).contiguous();
      ocode = 8;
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

/* ---------- Opaque torch::Tensor handle API ---------- */

pdl_torch_tensor* pdl_torch_tensor_from_raw(
    const void* data, int dtype,
    const int64_t* dims, int ndims,
    const char* device, int requires_grad,
    char* errbuf, size_t errlen) {
  try {
    torch::Device dev = parse_device(device);
    std::vector<int64_t> shape(dims, dims + ndims);
    auto opts = torch::TensorOptions().dtype(code_to_torch_dtype(dtype));
    torch::Tensor t = torch::from_blob(const_cast<void*>(data), shape, opts).clone().to(dev);
    if (requires_grad) {
      t = t.detach().set_requires_grad(true);
    }
    return wrap_tensor(std::move(t));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_zeros(
    const int64_t* dims, int ndims, int dtype,
    const char* device, int requires_grad,
    char* errbuf, size_t errlen) {
  try {
    torch::Device dev = parse_device(device);
    std::vector<int64_t> shape(dims, dims + ndims);
    auto opts = torch::TensorOptions().dtype(code_to_torch_dtype(dtype)).device(dev).requires_grad(requires_grad != 0);
    return wrap_tensor(torch::zeros(shape, opts));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_ones(
    const int64_t* dims, int ndims, int dtype,
    const char* device, int requires_grad,
    char* errbuf, size_t errlen) {
  try {
    torch::Device dev = parse_device(device);
    std::vector<int64_t> shape(dims, dims + ndims);
    auto opts = torch::TensorOptions().dtype(code_to_torch_dtype(dtype)).device(dev).requires_grad(requires_grad != 0);
    return wrap_tensor(torch::ones(shape, opts));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_randn(
    const int64_t* dims, int ndims, int dtype,
    const char* device, int requires_grad,
    char* errbuf, size_t errlen) {
  try {
    torch::Device dev = parse_device(device);
    std::vector<int64_t> shape(dims, dims + ndims);
    auto opts = torch::TensorOptions().dtype(code_to_torch_dtype(dtype)).device(dev).requires_grad(requires_grad != 0);
    return wrap_tensor(torch::randn(shape, opts));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

void pdl_torch_tensor_free(pdl_torch_tensor* t) { delete t; }

int pdl_torch_tensor_to_cpu_raw(
    pdl_torch_tensor* t,
    void** out_data, int* out_dtype,
    int64_t** out_dims, int* out_ndims, size_t* out_nbytes,
    char* errbuf, size_t errlen) {
  if (!t) { set_err(errbuf, errlen, "tensor handle is null"); return -1; }
  try {
    torch::NoGradGuard no_grad;
    torch::Tensor cpu = t->t.detach().to(torch::kCPU).contiguous();
    size_t elem_sz = 4;
    int ocode = torch_dtype_to_code(cpu.scalar_type(), &elem_sz);
    if (ocode < 0) {
      cpu = cpu.to(torch::kFloat32).contiguous();
      ocode = 8;
      elem_sz = 4;
    }
    size_t nbytes = static_cast<size_t>(cpu.numel()) * elem_sz;
    char* buf = new char[nbytes > 0 ? nbytes : 1];
    if (nbytes > 0) {
      std::memcpy(buf, cpu.data_ptr(), nbytes);
    }
    int od = static_cast<int>(cpu.dim());
    int64_t* oshape = new int64_t[od > 0 ? od : 1];
    for (int i = 0; i < od; ++i) oshape[i] = cpu.size(i);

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

pdl_torch_tensor* pdl_torch_tensor_to_device(
    pdl_torch_tensor* t, const char* device,
    char* errbuf, size_t errlen) {
  if (!t) { set_err(errbuf, errlen, "tensor handle is null"); return nullptr; }
  try {
    torch::Device dev = parse_device(device);
    if (t->t.is_leaf() && t->t.requires_grad()) {
      return wrap_tensor(t->t.detach().to(dev).set_requires_grad(true));
    }
    return wrap_tensor(t->t.to(dev));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_to_dtype(
    pdl_torch_tensor* t, int dtype,
    char* errbuf, size_t errlen) {
  if (!t) { set_err(errbuf, errlen, "tensor handle is null"); return nullptr; }
  if (dtype < 0 || dtype > 9) { set_err(errbuf, errlen, "unsupported dtype code"); return nullptr; }
  try {
    torch::ScalarType st = code_to_torch_dtype(dtype);
    bool is_float = (st == torch::kFloat16 || st == torch::kBFloat16 ||
                     st == torch::kFloat32 || st == torch::kFloat64);
    if (t->t.is_leaf() && t->t.requires_grad()) {
      torch::Tensor out = t->t.detach().to(st);
      if (is_float) out.set_requires_grad(true);
      return wrap_tensor(std::move(out));
    }
    return wrap_tensor(t->t.to(st));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

uint64_t pdl_torch_tensor_data_ptr(pdl_torch_tensor* t) {
  if (!t || !t->t.defined()) return 0;
  return reinterpret_cast<uint64_t>(t->t.data_ptr());
}

int pdl_torch_tensor_info(
    pdl_torch_tensor* t,
    int* out_dtype, int64_t** out_dims, int* out_ndims,
    int* out_req_grad, char* devbuf, size_t devlen) {
  if (!t || !t->t.defined()) return -1;
  size_t elem_sz = 4;
  *out_dtype = torch_dtype_to_code(t->t.scalar_type(), &elem_sz);
  int od = static_cast<int>(t->t.dim());
  int64_t* oshape = new int64_t[od > 0 ? od : 1];
  for (int i = 0; i < od; ++i) oshape[i] = t->t.size(i);
  *out_dims     = oshape;
  *out_ndims    = od;
  *out_req_grad = t->t.requires_grad() ? 1 : 0;
  std::string dstr = t->t.device().str();
  set_err(devbuf, devlen, dstr.c_str());
  return 0;
}

/* ---------- Tensor Ops ---------- */

pdl_torch_tensor* pdl_torch_tensor_binop(int op, pdl_torch_tensor* a, pdl_torch_tensor* b, char* errbuf, size_t errlen) {
  if (!a || !b) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    switch (op) {
      case 0: return wrap_tensor(torch::add(a->t, b->t));
      case 1: return wrap_tensor(torch::sub(a->t, b->t));
      case 2: return wrap_tensor(torch::mul(a->t, b->t));
      case 3: return wrap_tensor(torch::div(a->t, b->t));
      default: set_err(errbuf, errlen, "unsupported binop code"); return nullptr;
    }
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_scalar_op(int op, pdl_torch_tensor* a, double scalar, int swap, char* errbuf, size_t errlen) {
  if (!a) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    switch (op) {
      case 0: return wrap_tensor(a->t + scalar);
      case 1: return wrap_tensor(swap ? (scalar - a->t) : (a->t - scalar));
      case 2: return wrap_tensor(a->t * scalar);
      case 3: return wrap_tensor(swap ? (scalar / a->t) : (a->t / scalar));
      default: set_err(errbuf, errlen, "unsupported scalar_op code"); return nullptr;
    }
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_unary(int op, pdl_torch_tensor* a, char* errbuf, size_t errlen) {
  if (!a) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    switch (op) {
      case 0: return wrap_tensor(-a->t);
      case 1: return wrap_tensor(torch::relu(a->t));
      case 2: return wrap_tensor(torch::sigmoid(a->t));
      case 3: return wrap_tensor(torch::gelu(a->t));
      case 4: return wrap_tensor(torch::silu(a->t));
      default: set_err(errbuf, errlen, "unsupported unary op code"); return nullptr;
    }
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_matmul(pdl_torch_tensor* a, pdl_torch_tensor* b, char* errbuf, size_t errlen) {
  if (!a || !b) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    return wrap_tensor(torch::matmul(a->t, b->t));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_transpose(pdl_torch_tensor* a, int64_t dim0, int64_t dim1, char* errbuf, size_t errlen) {
  if (!a) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    return wrap_tensor(a->t.transpose(dim0, dim1));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_reshape(pdl_torch_tensor* a, const int64_t* dims, int ndims, char* errbuf, size_t errlen) {
  if (!a) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    std::vector<int64_t> shape(dims, dims + ndims);
    return wrap_tensor(a->t.reshape(shape));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_reduce(int op, pdl_torch_tensor* a, char* errbuf, size_t errlen) {
  if (!a) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    switch (op) {
      case 0: return wrap_tensor(a->t.sum());
      case 1: return wrap_tensor(a->t.mean());
      case 2: return wrap_tensor(a->t.max());
      case 3: return wrap_tensor(a->t.min());
      default: set_err(errbuf, errlen, "unsupported reduce op code"); return nullptr;
    }
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

int64_t pdl_torch_tensor_argmax(pdl_torch_tensor* a, char* errbuf, size_t errlen) {
  if (!a) { set_err(errbuf, errlen, "null tensor operand"); return -1; }
  try {
    return a->t.argmax().item<int64_t>();
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}

pdl_torch_tensor* pdl_torch_tensor_softmax(pdl_torch_tensor* a, int64_t dim, char* errbuf, size_t errlen) {
  if (!a) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    return wrap_tensor(torch::softmax(a->t, dim));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_layer_norm(pdl_torch_tensor* a, double eps, char* errbuf, size_t errlen) {
  if (!a) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    if (a->t.dim() < 1) {
      set_err(errbuf, errlen, "layer_norm requires at least a 1-D tensor");
      return nullptr;
    }
    int64_t last_dim = a->t.size(a->t.dim() - 1);
    return wrap_tensor(torch::layer_norm(a->t, {last_dim}, c10::nullopt, c10::nullopt, eps));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_mse_loss(pdl_torch_tensor* pred, pdl_torch_tensor* target, char* errbuf, size_t errlen) {
  if (!pred || !target) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    return wrap_tensor(torch::mse_loss(pred->t, target->t));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_cross_entropy(pdl_torch_tensor* logits, pdl_torch_tensor* targets, char* errbuf, size_t errlen) {
  if (!logits || !targets) { set_err(errbuf, errlen, "null tensor operand"); return nullptr; }
  try {
    return wrap_tensor(torch::nn::functional::cross_entropy(logits->t, targets->t.to(torch::kInt64)));
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

/* ---------- Autograd ---------- */

int pdl_torch_tensor_backward(pdl_torch_tensor* t, char* errbuf, size_t errlen) {
  if (!t) { set_err(errbuf, errlen, "tensor handle is null"); return -1; }
  try {
    t->t.backward();
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}

pdl_torch_tensor* pdl_torch_tensor_grad(pdl_torch_tensor* t, char* errbuf, size_t errlen) {
  if (!t) { set_err(errbuf, errlen, "tensor handle is null"); return nullptr; }
  try {
    const torch::Tensor& g = t->t.grad();
    if (!g.defined()) return nullptr;
    return wrap_tensor(g.clone());
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

pdl_torch_tensor* pdl_torch_tensor_detach(pdl_torch_tensor* t, char* errbuf, size_t errlen) {
  if (!t) { set_err(errbuf, errlen, "tensor handle is null"); return nullptr; }
  try {
    return wrap_tensor(t->t.detach().clone());
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

void pdl_torch_tensor_zero_grad(pdl_torch_tensor* t) {
  if (!t || !t->t.defined()) return;
  if (t->t.grad().defined()) {
    t->t.mutable_grad().zero_();
  }
}

void pdl_torch_tensor_set_requires_grad(pdl_torch_tensor* t, int req) {
  if (!t || !t->t.defined()) return;
  t->t.set_requires_grad(req != 0);
}

/* ---------- AdamW Optimizer ---------- */

pdl_torch_optim* pdl_torch_adamw_new(
    pdl_torch_tensor** params, int nparams,
    double lr, double beta1, double beta2, double eps, double weight_decay,
    char* errbuf, size_t errlen) {
  if (!params || nparams <= 0) {
    set_err(errbuf, errlen, "AdamW requires at least one parameter tensor");
    return nullptr;
  }
  try {
    std::vector<torch::Tensor> vec;
    vec.reserve(static_cast<size_t>(nparams));
    for (int i = 0; i < nparams; ++i) {
      if (!params[i] || !params[i]->t.defined()) {
        set_err(errbuf, errlen, "AdamW received null parameter tensor");
        return nullptr;
      }
      vec.push_back(params[i]->t);
    }
    auto opts = torch::optim::AdamWOptions(lr)
      .betas(std::make_tuple(beta1, beta2))
      .eps(eps)
      .weight_decay(weight_decay);
    auto o = std::make_unique<pdl_torch_optim>();
    o->opt = std::make_unique<torch::optim::AdamW>(std::move(vec), opts);
    return o.release();
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return nullptr;
  }
}

int pdl_torch_adamw_step(pdl_torch_optim* opt, char* errbuf, size_t errlen) {
  if (!opt || !opt->opt) { set_err(errbuf, errlen, "optimizer handle is null"); return -1; }
  try {
    opt->opt->step();
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}

int pdl_torch_adamw_set_lr(pdl_torch_optim* opt, double lr, char* errbuf, size_t errlen) {
  if (!opt || !opt->opt) { set_err(errbuf, errlen, "optimizer handle is null"); return -1; }
  if (!(lr >= 0.0) || std::isinf(lr)) {
    set_err(errbuf, errlen, "learning rate must be finite and >= 0");
    return -1;
  }
  try {
    for (auto& group : opt->opt->param_groups()) {
      static_cast<torch::optim::AdamWOptions&>(group.options()).lr(lr);
    }
    return 0;
  } catch (const std::exception& e) {
    set_err(errbuf, errlen, e.what());
    return -1;
  }
}

void pdl_torch_adamw_zero_grad(pdl_torch_optim* opt) {
  if (opt && opt->opt) opt->opt->zero_grad();
}

void pdl_torch_adamw_free(pdl_torch_optim* opt) { delete opt; }
}
