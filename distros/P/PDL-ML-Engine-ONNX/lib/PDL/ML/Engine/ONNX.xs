#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "pdl.h"
#include "pdlcore.h"

#if defined(_WIN32) && defined(__MINGW32__)
#  ifndef _Frees_ptr_opt_
#    define _Frees_ptr_opt_
#  endif
#endif
#include <onnxruntime_c_api.h>
#if defined(__has_include)
#  if __has_include(<coreml_provider_factory.h>)
#    include <coreml_provider_factory.h>
#    define PDL_ORT_HAS_COREML 1
#  endif
#endif

static Core* PDL;
static SV*   CoreSV;
static const OrtApi* g_ort = NULL;
static OrtEnv*       g_env = NULL;

static void check_ort(OrtStatus* status, const char* fn) {
    if (status != NULL) {
        const char* msg = g_ort->GetErrorMessage(status);
        char buf[512];
        snprintf(buf, sizeof(buf), "PDL::ML::Engine::ONNX %s failed: %s", fn, msg ? msg : "unknown error");
        g_ort->ReleaseStatus(status);
        croak("%s", buf);
    }
}

static OrtSession* sv_to_session(pTHX_ SV* sv) {
    if (!sv_isobject(sv) || !sv_derived_from(sv, "PDL::ML::Engine::ONNX::Session")) {
        croak("Expected a PDL::ML::Engine::ONNX::Session object");
    }
    IV ptr = SvIV(SvRV(sv));
    if (!ptr) {
        croak("PDL::ML::Engine::ONNX::Session has already been destroyed");
    }
    return INT2PTR(OrtSession*, ptr);
}

static ONNXTensorElementDataType pdl_to_ort_type(int pdl_type) {
    switch (pdl_type) {
        case PDL_F:  return ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT;
        case PDL_D:  return ONNX_TENSOR_ELEMENT_DATA_TYPE_DOUBLE;
        case PDL_L:  return ONNX_TENSOR_ELEMENT_DATA_TYPE_INT32;
        case PDL_LL: return ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64;
        case PDL_B:  return ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT8;
        case PDL_SB: return ONNX_TENSOR_ELEMENT_DATA_TYPE_INT8;
        case PDL_S:  return ONNX_TENSOR_ELEMENT_DATA_TYPE_INT16;
        case PDL_US: return ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT16;
        default:     return ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
    }
}

static int ort_to_pdl_type(ONNXTensorElementDataType ort_type, size_t* elem_bytes) {
    switch (ort_type) {
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT:  *elem_bytes = 4; return PDL_F;
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_DOUBLE: *elem_bytes = 8; return PDL_D;
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_INT32:  *elem_bytes = 4; return PDL_L;
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64:  *elem_bytes = 8; return PDL_LL;
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT8:  *elem_bytes = 1; return PDL_B;
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_INT8:   *elem_bytes = 1; return PDL_SB;
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_INT16:  *elem_bytes = 2; return PDL_S;
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT16: *elem_bytes = 2; return PDL_US;
        case ONNX_TENSOR_ELEMENT_DATA_TYPE_BOOL:   *elem_bytes = 1; return PDL_B;
        default:                                   *elem_bytes = 0; return -1;
    }
}

static AV* build_io_info(pTHX_ OrtSession* sess, int is_input) {
    OrtAllocator* alloc = NULL;
    check_ort(g_ort->GetAllocatorWithDefaultOptions(&alloc), "GetAllocator");
    size_t count = 0;
    check_ort(is_input
        ? g_ort->SessionGetInputCount(sess, &count)
        : g_ort->SessionGetOutputCount(sess, &count),
        is_input ? "SessionGetInputCount" : "SessionGetOutputCount");

    AV* res = newAV();
    for (size_t i = 0; i < count; ++i) {
        char* name = NULL;
        check_ort(is_input
            ? g_ort->SessionGetInputName(sess, i, alloc, &name)
            : g_ort->SessionGetOutputName(sess, i, alloc, &name),
            is_input ? "SessionGetInputName" : "SessionGetOutputName");

        OrtTypeInfo* tinfo = NULL;
        OrtStatus* st = is_input
            ? g_ort->SessionGetInputTypeInfo(sess, i, &tinfo)
            : g_ort->SessionGetOutputTypeInfo(sess, i, &tinfo);

        HV* entry = newHV();
        hv_stores(entry, "name", newSVpv(name, 0));
        alloc->Free(alloc, name);

        AV* dims_av = newAV();
        int ort_etype = ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
        if (st == NULL && tinfo != NULL) {
            const OrtTensorTypeAndShapeInfo* sinfo = NULL;
            if (g_ort->CastTypeInfoToTensorInfo(tinfo, &sinfo) == NULL && sinfo != NULL) {
                ONNXTensorElementDataType et = ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
                if (g_ort->GetTensorElementType(sinfo, &et) == NULL) {
                    ort_etype = (int)et;
                }
                size_t ndims = 0;
                if (g_ort->GetDimensionsCount(sinfo, &ndims) == NULL && ndims > 0) {
                    int64_t* raw_dims = NULL;
                    Newx(raw_dims, ndims, int64_t);
                    if (g_ort->GetDimensions(sinfo, raw_dims, ndims) == NULL) {
                        for (size_t d = ndims; d > 0; --d) {
                            av_push(dims_av, newSViv((IV)raw_dims[d - 1]));
                        }
                    }
                    Safefree(raw_dims);
                }
            }
            g_ort->ReleaseTypeInfo(tinfo);
        } else if (st != NULL) {
            g_ort->ReleaseStatus(st);
        }
        hv_stores(entry, "dims", newRV_noinc((SV*)dims_av));
        hv_stores(entry, "ort_type", newSViv(ort_etype));
        av_push(res, newRV_noinc((SV*)entry));
    }
    return res;
}

MODULE = PDL::ML::Engine::ONNX    PACKAGE = PDL::ML::Engine::ONNX

PROTOTYPES: DISABLE

BOOT:
{
    CoreSV = get_sv("PDL::SHARE", FALSE);
    if (!CoreSV) {
        croak("PDL::ML::Engine::ONNX requires PDL::Core to be loaded first");
    }
    PDL = INT2PTR(Core*, SvIV(CoreSV));
    if (PDL->Version != PDL_CORE_VERSION) {
        croak("PDL::ML::Engine::ONNX needs to be recompiled against the newly installed PDL");
    }
    g_ort = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!g_ort) {
        croak("Failed to initialize ONNX Runtime C API");
    }
    check_ort(g_ort->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "PDL::ML::Engine::ONNX", &g_env), "CreateEnv");
}

const char*
onnx_version()
CODE:
    RETVAL = OrtGetApiBase()->GetVersionString();
OUTPUT:
    RETVAL

void
available_providers()
PPCODE:
    char** providers = NULL;
    int count = 0;
    check_ort(g_ort->GetAvailableProviders(&providers, &count), "GetAvailableProviders");
    EXTEND(SP, count);
    for (int i = 0; i < count; ++i) {
        PUSHs(sv_2mortal(newSVpv(providers[i], 0)));
    }
    g_ort->ReleaseAvailableProviders(providers, count);

MODULE = PDL::ML::Engine::ONNX    PACKAGE = PDL::ML::Engine::ONNX::Session

SV*
_xs_create(const char* model_path, int threads = 0, int use_coreml = 0, SV* coreml_opts_sv = &PL_sv_undef)
CODE:
    OrtSessionOptions* opts = NULL;
    check_ort(g_ort->CreateSessionOptions(&opts), "CreateSessionOptions");
    if (threads > 0) {
        OrtStatus* tst = g_ort->SetIntraOpNumThreads(opts, threads);
        if (tst != NULL) {
            g_ort->ReleaseSessionOptions(opts);
            check_ort(tst, "SetIntraOpNumThreads");
        }
    }
    if (use_coreml) {
        /* The string provider options for CoreML ("ModelFormat",
           "MLComputeUnits", ...) and creating the CoreML EP through
           SessionOptionsAppendExecutionProvider exist from ONNX Runtime 1.21
           (ORT_API_VERSION 21); 1.20's coreml_provider_factory.h has only
           the COREMLFlags API. Older versions use the flags path below. */
#if defined(ORT_API_VERSION) && ORT_API_VERSION >= 21
        const char* default_keys[1] = { "ModelFormat" };
        const char* default_vals[1] = { "MLProgram" };
        const char** keys = default_keys;
        const char** vals = default_vals;
        size_t n_keys = 1;
        int allocated = 0;

        if (SvOK(coreml_opts_sv)) {
            if (!SvROK(coreml_opts_sv) || SvTYPE(SvRV(coreml_opts_sv)) != SVt_PVHV) {
                g_ort->ReleaseSessionOptions(opts);
                croak("PDL::ML::Engine::ONNX: coreml options must be a hashref");
            }
            HV* hv = (HV*)SvRV(coreml_opts_sv);
            I32 count = hv_iterinit(hv);
            if (count > 0) {
                Newx(keys, (size_t)count, const char*);
                Newx(vals, (size_t)count, const char*);
                allocated = 1;
                n_keys = 0;
                HE* entry;
                while ((entry = hv_iternext(hv)) != NULL) {
                    STRLEN klen = 0;
                    const char* kstr = HePV(entry, klen);
                    SV* val_sv = HeVAL(entry);
                    if (!val_sv || !SvOK(val_sv)) {
                        Safefree(keys);
                        Safefree(vals);
                        g_ort->ReleaseSessionOptions(opts);
                        croak("PDL::ML::Engine::ONNX: coreml option '%s' value must be defined", kstr);
                    }
                    keys[n_keys] = kstr;
                    vals[n_keys] = SvPV_nolen(val_sv);
                    n_keys++;
                }
            }
        }
        OrtStatus* cst = g_ort->SessionOptionsAppendExecutionProvider(
            opts, "CoreML", keys, vals, n_keys);
        if (allocated) {
            Safefree(keys);
            Safefree(vals);
        }
        if (cst != NULL) {
            g_ort->ReleaseSessionOptions(opts);
            check_ort(cst, "SessionOptionsAppendExecutionProvider(CoreML)");
        }
#elif defined(PDL_ORT_HAS_COREML)
        /* Request the ML Program model format. With flags 0 (the legacy
           NeuralNetwork format) the CoreML EP rejects, for example, a MatMul
           whose B input is not a constant initializer, and those nodes
           silently run on the CPU EP instead. The flag exists from ONNX
           Runtime 1.18 (ORT_API_VERSION 18). */
#  if defined(ORT_API_VERSION) && ORT_API_VERSION >= 18
        uint32_t coreml_flags = COREML_FLAG_CREATE_MLPROGRAM;
#  else
        uint32_t coreml_flags = 0;
#  endif
        OrtStatus* cst = OrtSessionOptionsAppendExecutionProvider_CoreML(opts, coreml_flags);
        if (cst != NULL) {
            g_ort->ReleaseSessionOptions(opts);
            check_ort(cst, "AppendExecutionProvider_CoreML");
        }
#else
        (void)coreml_opts_sv;
        g_ort->ReleaseSessionOptions(opts);
        croak("PDL::ML::Engine::ONNX: CoreML Execution Provider is not available in this build");
#endif
    }
    OrtSession* sess = NULL;
#ifdef _WIN32
    int wlen = MultiByteToWideChar(CP_UTF8, 0, model_path, -1, NULL, 0);
    if (wlen <= 0) {
        g_ort->ReleaseSessionOptions(opts);
        croak("PDL::ML::Engine::ONNX: invalid UTF-8 model path");
    }
    wchar_t* wpath = NULL;
    Newx(wpath, (size_t)wlen, wchar_t);
    MultiByteToWideChar(CP_UTF8, 0, model_path, -1, wpath, wlen);
    OrtStatus* st = g_ort->CreateSession(g_env, wpath, opts, &sess);
    Safefree(wpath);
#else
    OrtStatus* st = g_ort->CreateSession(g_env, model_path, opts, &sess);
#endif
    g_ort->ReleaseSessionOptions(opts);
    check_ort(st, "CreateSession");

    SV* iv  = newSViv(PTR2IV(sess));
    SV* ref = newRV_noinc(iv);
    sv_bless(ref, gv_stashpv("PDL::ML::Engine::ONNX::Session", GV_ADD));
    RETVAL = ref;
OUTPUT:
    RETVAL

SV*
_xs_input_info(SV* self)
CODE:
    OrtSession* sess = sv_to_session(aTHX_ self);
    RETVAL = newRV_noinc((SV*)build_io_info(aTHX_ sess, 1));
OUTPUT:
    RETVAL

SV*
_xs_output_info(SV* self)
CODE:
    OrtSession* sess = sv_to_session(aTHX_ self);
    RETVAL = newRV_noinc((SV*)build_io_info(aTHX_ sess, 0));
OUTPUT:
    RETVAL

SV*
_xs_run(SV* self, SV* inputs_sv)
CODE:
    OrtSession* sess = sv_to_session(aTHX_ self);
    if (!SvROK(inputs_sv) || SvTYPE(SvRV(inputs_sv)) != SVt_PVHV) {
        croak("_xs_run expects a hashref of input ndarrays");
    }
    HV* inputs_hv = (HV*)SvRV(inputs_sv);

    OrtAllocator* alloc = NULL;
    check_ort(g_ort->GetAllocatorWithDefaultOptions(&alloc), "GetAllocator");

    size_t n_in = 0, n_out = 0;
    check_ort(g_ort->SessionGetInputCount(sess, &n_in), "SessionGetInputCount");
    check_ort(g_ort->SessionGetOutputCount(sess, &n_out), "SessionGetOutputCount");

    OrtMemoryInfo* mem_info = NULL;
    check_ort(g_ort->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &mem_info), "CreateCpuMemoryInfo");

    char** in_names  = NULL;
    char** out_names = NULL;
    OrtValue** in_vals  = NULL;
    OrtValue** out_vals = NULL;
    Newxz(in_names,  n_in  > 0 ? n_in  : 1, char*);
    Newxz(out_names, n_out > 0 ? n_out : 1, char*);
    Newxz(in_vals,   n_in  > 0 ? n_in  : 1, OrtValue*);
    Newxz(out_vals,  n_out > 0 ? n_out : 1, OrtValue*);

    OrtStatus* run_status = NULL;
    const char* err_fn = NULL;
    char err_msg[512];
    err_msg[0] = '\0';

    for (size_t i = 0; i < n_in; ++i) {
        OrtStatus* st = g_ort->SessionGetInputName(sess, i, alloc, &in_names[i]);
        if (st != NULL) { run_status = st; err_fn = "SessionGetInputName"; goto cleanup; }

        SV** svp = hv_fetch(inputs_hv, in_names[i], (I32)strlen(in_names[i]), 0);
        if (!svp || !*svp) {
            snprintf(err_msg, sizeof(err_msg), "Missing required input '%s'", in_names[i]);
            goto cleanup;
        }
        pdl* p = PDL->SvPDLV(*svp);
        if (!p) {
            snprintf(err_msg, sizeof(err_msg), "Input '%s' is not a PDL ndarray", in_names[i]);
            goto cleanup;
        }
        PDL->make_physical(p);
        ONNXTensorElementDataType ort_type = pdl_to_ort_type(p->datatype);
        if (ort_type == ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED) {
            snprintf(err_msg, sizeof(err_msg), "Unsupported PDL datatype %d for input '%s'", p->datatype, in_names[i]);
            goto cleanup;
        }
        size_t ndims = (size_t)p->ndims;
        int64_t* shape = NULL;
        Newx(shape, ndims > 0 ? ndims : 1, int64_t);
        for (size_t d = 0; d < ndims; ++d) {
            shape[d] = (int64_t)p->dims[ndims - 1 - d];
        }
        size_t elem_sz = 0;
        ort_to_pdl_type(ort_type, &elem_sz);
        size_t byte_len = (size_t)p->nvals * elem_sz;

        st = g_ort->CreateTensorWithDataAsOrtValue(
            mem_info, p->data, byte_len, shape, ndims, ort_type, &in_vals[i]);
        Safefree(shape);
        if (st != NULL) { run_status = st; err_fn = "CreateTensorWithDataAsOrtValue"; goto cleanup; }
    }

    for (size_t i = 0; i < n_out; ++i) {
        OrtStatus* st = g_ort->SessionGetOutputName(sess, i, alloc, &out_names[i]);
        if (st != NULL) { run_status = st; err_fn = "SessionGetOutputName"; goto cleanup; }
    }

    run_status = g_ort->Run(
        sess, NULL,
        (const char* const*)in_names, (const OrtValue* const*)in_vals, n_in,
        (const char* const*)out_names, n_out, out_vals);
    if (run_status != NULL) { err_fn = "Run"; goto cleanup; }

    {
        HV* ret_hv = newHV();
        for (size_t i = 0; i < n_out; ++i) {
            OrtTensorTypeAndShapeInfo* sinfo = NULL;
            OrtStatus* st = g_ort->GetTensorTypeAndShape(out_vals[i], &sinfo);
            if (st != NULL) { SvREFCNT_dec((SV*)ret_hv); run_status = st; err_fn = "GetTensorTypeAndShape"; goto cleanup; }

            ONNXTensorElementDataType et = ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
            size_t ndims = 0;
            g_ort->GetTensorElementType(sinfo, &et);
            g_ort->GetDimensionsCount(sinfo, &ndims);

            size_t elem_sz = 0;
            int pdl_dt = ort_to_pdl_type(et, &elem_sz);
            if (pdl_dt < 0) {
                g_ort->ReleaseTensorTypeAndShapeInfo(sinfo);
                SvREFCNT_dec((SV*)ret_hv);
                snprintf(err_msg, sizeof(err_msg), "Unsupported ONNX output element type %d for '%s'", (int)et, out_names[i]);
                goto cleanup;
            }

            int64_t* raw_dims = NULL;
            PDL_Indx* pdl_dims = NULL;
            size_t nvals = 1;
            if (ndims > 0) {
                Newx(raw_dims, ndims, int64_t);
                Newx(pdl_dims, ndims, PDL_Indx);
                g_ort->GetDimensions(sinfo, raw_dims, ndims);
                for (size_t d = 0; d < ndims; ++d) {
                    int64_t dim = raw_dims[ndims - 1 - d];
                    pdl_dims[d] = (PDL_Indx)dim;
                    nvals *= (size_t)dim;
                }
                Safefree(raw_dims);
            }
            g_ort->ReleaseTensorTypeAndShapeInfo(sinfo);

            void* raw_data = NULL;
            st = g_ort->GetTensorMutableData(out_vals[i], &raw_data);
            if (st != NULL) {
                if (pdl_dims) Safefree(pdl_dims);
                SvREFCNT_dec((SV*)ret_hv);
                run_status = st; err_fn = "GetTensorMutableData"; goto cleanup;
            }

            pdl* out_p = PDL->pdlnew();
            out_p->datatype = pdl_dt;
            PDL->setdims(out_p, pdl_dims, (PDL_Indx)ndims);
            PDL->allocdata(out_p);
            if (nvals > 0 && raw_data != NULL) {
                Copy(raw_data, out_p->data, nvals * elem_sz, char);
            }
            if (pdl_dims) Safefree(pdl_dims);

            SV* out_sv = newSV(0);
            PDL->SetSV_PDL(out_sv, out_p);
            hv_store(ret_hv, out_names[i], (I32)strlen(out_names[i]), out_sv, 0);
        }
        RETVAL = newRV_noinc((SV*)ret_hv);
    }

    cleanup:
    for (size_t i = 0; i < n_in; ++i) {
        if (in_vals[i])  g_ort->ReleaseValue(in_vals[i]);
        if (in_names[i]) alloc->Free(alloc, in_names[i]);
    }
    for (size_t i = 0; i < n_out; ++i) {
        if (out_vals[i])  g_ort->ReleaseValue(out_vals[i]);
        if (out_names[i]) alloc->Free(alloc, out_names[i]);
    }
    Safefree(in_vals);
    Safefree(out_vals);
    Safefree(in_names);
    Safefree(out_names);
    if (mem_info) g_ort->ReleaseMemoryInfo(mem_info);

    if (run_status != NULL) {
        check_ort(run_status, err_fn ? err_fn : "OrtRun");
    }
    if (err_msg[0] != '\0') {
        croak("PDL::ML::Engine::ONNX %s", err_msg);
    }
OUTPUT:
    RETVAL

void
input_names(SV* self)
PPCODE:
    OrtSession* sess = sv_to_session(aTHX_ self);
    OrtAllocator* alloc = NULL;
    check_ort(g_ort->GetAllocatorWithDefaultOptions(&alloc), "GetAllocator");
    size_t count = 0;
    check_ort(g_ort->SessionGetInputCount(sess, &count), "SessionGetInputCount");
    EXTEND(SP, (SSize_t)count);
    for (size_t i = 0; i < count; ++i) {
        char* name = NULL;
        check_ort(g_ort->SessionGetInputName(sess, i, alloc, &name), "SessionGetInputName");
        PUSHs(sv_2mortal(newSVpv(name, 0)));
        alloc->Free(alloc, name);
    }

void
output_names(SV* self)
PPCODE:
    OrtSession* sess = sv_to_session(aTHX_ self);
    OrtAllocator* alloc = NULL;
    check_ort(g_ort->GetAllocatorWithDefaultOptions(&alloc), "GetAllocator");
    size_t count = 0;
    check_ort(g_ort->SessionGetOutputCount(sess, &count), "SessionGetOutputCount");
    EXTEND(SP, (SSize_t)count);
    for (size_t i = 0; i < count; ++i) {
        char* name = NULL;
        check_ort(g_ort->SessionGetOutputName(sess, i, alloc, &name), "SessionGetOutputName");
        PUSHs(sv_2mortal(newSVpv(name, 0)));
        alloc->Free(alloc, name);
    }

void
_xs_destroy(SV* self)
CODE:
    if (SvROK(self)) {
        SV* iv = SvRV(self);
        IV ptr = SvIV(iv);
        if (ptr) {
            g_ort->ReleaseSession(INT2PTR(OrtSession*, ptr));
            sv_setiv(iv, 0);
        }
    }
