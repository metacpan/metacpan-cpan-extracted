#ifdef __cplusplus
extern "C" {
#endif

#define PERL_NO_GET_CONTEXT /* we want efficiency */
#include <EXTERN.h>
#include <perl.h>
#include <XSUB.h>

#ifdef __cplusplus
} /* extern "C" */
#endif

#include "ppport.h"

#include <dlfcn.h>
#include <unistd.h>
#include <float.h>
#include <math.h>
#include <stdint.h>

#include <cuda.h>
#include <nvrtc.h>

#if CUDA_VERSION < 12000
#error "CUDA::DriverAPI requires CUDA 12.0 or later (cuLibrary* API)"
#endif

/* ------------------------------------------------------------------------
 * libcuda comes with the NVIDIA driver, so it is not linked but loaded at
 * run time by load_driver(): the module then loads, and its tests skip, on
 * machines with the toolkit but no driver. Every driver call goes through
 * CU(name), a pointer with the exact type of the cuda.h prototype (which
 * may be a _v2 variant), resolved with cuGetProcAddress.
 * ------------------------------------------------------------------------ */

#define CU_FUNCTIONS(X)                                                         \
    X(cuInit) X(cuDeviceGet) X(cuDeviceGetAttribute) X(cuDeviceGetCount)        \
    X(cuDeviceGetName) X(cuDeviceTotalMem) X(cuMemGetInfo)                      \
    X(cuDevicePrimaryCtxRetain) X(cuDevicePrimaryCtxRelease)                    \
    X(cuCtxSetCurrent) X(cuCtxSynchronize) X(cuGetErrorName) X(cuGetErrorString) \
    X(cuMemAlloc) X(cuMemFree) X(cuMemcpyHtoD) X(cuMemcpyDtoH) X(cuMemsetD8Async) \
    X(cuLibraryLoadFromFile) X(cuLibraryLoadData) X(cuLibraryUnload)             \
    X(cuLibraryGetKernel) X(cuKernelGetFunction) X(cuLaunchKernel)              \
    X(cuMemcpyHtoDAsync) X(cuMemcpyDtoHAsync) X(cuMemcpyDtoDAsync)              \
    X(cuMemAllocHost) X(cuMemFreeHost)                                          \
    X(cuStreamCreateWithPriority) X(cuStreamDestroy) X(cuStreamSynchronize)     \
    X(cuStreamQuery) X(cuStreamWaitEvent) X(cuCtxGetStreamPriorityRange)        \
    X(cuEventCreate) X(cuEventDestroy) X(cuEventRecord) X(cuEventSynchronize)   \
    X(cuEventQuery) X(cuEventElapsedTime)                                       \
    X(cuLibraryGetGlobal) X(cuFuncGetAttribute) X(cuFuncSetAttribute)           \
    X(cuOccupancyMaxActiveBlocksPerMultiprocessor)                              \
    X(cuOccupancyMaxPotentialBlockSize) X(cuLaunchCooperativeKernel)            \
    X(cuMemsetD16Async) X(cuMemsetD32Async) X(cuDeviceGetUuid)                  \
    X(cuDeviceGetPCIBusId) X(cuCtxGetLimit) X(cuCtxSetLimit)                    \
    X(cuStreamBeginCapture) X(cuStreamEndCapture) X(cuGraphInstantiateWithFlags) \
    X(cuGraphLaunch) X(cuGraphExecDestroy) X(cuGraphDestroy)                    \
    X(cuLinkCreate) X(cuLinkAddData) X(cuLinkAddFile) X(cuLinkComplete)         \
    X(cuLinkDestroy) X(cuMemAllocManaged)

#define CU_DECLARE(name) static __typeof__(&name) p_##name;
CU_FUNCTIONS(CU_DECLARE)
#undef CU_DECLARE

#define CU(name) p_##name

static const struct {
    const char *name;
    void **slot;
} CU_TABLE[] = {
#define CU_ENTRY(name) { #name, (void **)&p_##name },
    CU_FUNCTIONS(CU_ENTRY)
#undef CU_ENTRY
};

/* Optional, from CUDA 12.4 drivers on: lets run() check kernel arguments.
 * Declared by hand so that the module still builds with older headers. */
typedef CUresult (CUDAAPI *func_get_param_info_t)(CUfunction func, size_t index, size_t *offset, size_t *size);
static func_get_param_info_t p_func_get_param_info;

static int driver_loaded = 0;
static int loaded_driver_version = 0;

/* Gives up a partial load, so that a later new() starts over cleanly. */
static void
unload_driver(void *lib)
{
    size_t i;

    for (i = 0; i < sizeof(CU_TABLE) / sizeof(CU_TABLE[0]); i++) {
        *CU_TABLE[i].slot = NULL;
    }
    p_func_get_param_info = NULL;
    dlclose(lib);
}

static void
load_driver(pTHX)
{
    void *lib;
    __typeof__(&cuDriverGetVersion) get_version;
    __typeof__(&cuGetProcAddress) get_proc;
    int driver_version = 0;
    int version;
    CUresult err;
    size_t i;

    if (driver_loaded) {
        return;
    }
    /* WSL keeps the driver's libcuda in /usr/lib/wsl/lib, which the loader
     * normally knows through ld.so.conf; try it directly as a fallback. */
    lib = dlopen("libcuda.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!lib) {
        const char *message = dlerror();
        SV *error = sv_2mortal(newSVpv(message ? message : "unknown dlopen error", 0));

        lib = dlopen("/usr/lib/wsl/lib/libcuda.so.1", RTLD_NOW | RTLD_LOCAL);
        if (!lib) {
            /* Report the WSL attempt too unless the file is simply absent. */
            const char *wsl_error = dlerror();

            if (access("/usr/lib/wsl/lib/libcuda.so.1", F_OK) == 0) {
                croak("CUDA driver not found: %" SVf "; %s", SVfARG(error), wsl_error ? wsl_error : "unknown dlopen error");
            }
            croak("CUDA driver not found: %" SVf, SVfARG(error));
        }
    }
    get_version = (__typeof__(get_version))dlsym(lib, "cuDriverGetVersion");
    get_proc    = (__typeof__(get_proc))dlsym(lib, "cuGetProcAddress_v2");
    if (!get_version || !get_proc) {
        unload_driver(lib);
        croak("CUDA driver too old: libcuda.so.1 lacks cuGetProcAddress_v2 (CUDA 12.0 or later is required)");
    }
    if ((err = get_version(&driver_version)) != CUDA_SUCCESS) {
        unload_driver(lib);
        croak("CUDA driver not usable: cuDriverGetVersion returned CUresult %d"
              " (34 means the toolkit's stub libcuda was loaded instead of a driver)", (int)err);
    }
    if (driver_version < 12000) {
        unload_driver(lib);
        croak("CUDA driver too old: version %d, CUDA 12.0 or later is required", driver_version);
    }

    /* Every entry point is asked for at CUDA 12.0, the minimum, and gets the
     * ABI it had there. Asking for a newer version can return a different
     * ABI under the same name: from 13.0 on, "cuCtxSynchronize" resolves to
     * cuCtxSynchronize_v2(CUcontext), which a call without arguments passes
     * garbage. The pointers are typed from the prototypes in cuda.h, so a
     * function must keep its 12.0 signature there (or get a hand-written
     * typedef, like cuFuncGetParamInfo below). The legacy-stream variants
     * keep the ordering that kernel launches and fill() rely on (see
     * AGENTS.md). */
    version = 12000;
    for (i = 0; i < sizeof(CU_TABLE) / sizeof(CU_TABLE[0]); i++) {
        CUdriverProcAddressQueryResult status;

        if (get_proc(CU_TABLE[i].name, CU_TABLE[i].slot, version, CU_GET_PROC_ADDRESS_LEGACY_STREAM, &status)
                != CUDA_SUCCESS
            || status != CU_GET_PROC_ADDRESS_SUCCESS || !*CU_TABLE[i].slot) {
            unload_driver(lib);
            croak("CUDA driver (version %d) does not provide %s", driver_version, CU_TABLE[i].name);
        }
    }
    {
        /* Asked for at 12.4, the version that introduced it, so that it has
         * the ABI declared above even if a later version changes it. */
        CUdriverProcAddressQueryResult status;

        if (get_proc("cuFuncGetParamInfo", (void **)&p_func_get_param_info, 12040,
                     CU_GET_PROC_ADDRESS_LEGACY_STREAM, &status) != CUDA_SUCCESS
            || status != CU_GET_PROC_ADDRESS_SUCCESS) {
            p_func_get_param_info = NULL;
        }
    }
    loaded_driver_version = driver_version;
    driver_loaded = 1;
}

/* Number of values accepted by cuLaunchKernel's launch configuration:
 * gridDimX, gridDimY, gridDimZ, blockDimX, blockDimY, blockDimZ, sharedMemBytes */
#define LAUNCH_CONFIG_SIZE 7

/* Dies with a CUDA::DriverAPI::Error object. It is built on the Perl side so
 * that it reports the caller's file and line like croak. kind is "CUDA" or
 * "NVRTC"; desc and log may be NULL. */
static void
throw_error(pTHX_ const char *kind, const char *what, int code, const char *name, const char *desc, SV *log)
{
    dSP;

    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    EXTEND(SP, 6);
    mPUSHp(kind, strlen(kind));
    mPUSHp(what, strlen(what));
    mPUSHi(code);
    mPUSHp(name, strlen(name));
    PUSHs(desc ? sv_2mortal(newSVpv(desc, 0)) : &PL_sv_undef);
    PUSHs(log ? log : &PL_sv_undef);
    PUTBACK;
    call_pv("CUDA::DriverAPI::Error::_throw", G_VOID | G_DISCARD);
    croak("CUDA::DriverAPI::Error::_throw returned"); /* not reached */
}

static void
check_cu(pTHX_ CUresult err, const char *what)
{
    const char *name = NULL;
    const char *desc = NULL;

    if (err == CUDA_SUCCESS) {
        return;
    }
    /* The lookups themselves fail on e.g. the libcuda stub; fall back to the code. */
    if (CU(cuGetErrorName)(err, &name) != CUDA_SUCCESS || CU(cuGetErrorString)(err, &desc) != CUDA_SUCCESS) {
        throw_error(aTHX_ "CUDA", what, (int)err, "CUresult", NULL, NULL);
    }
    if (err == CUDA_ERROR_UNSUPPORTED_PTX_VERSION) {
        SV *hint = sv_2mortal(newSVpvf("%s Hint: the PTX needs a newer driver, as it was generated by a"
                                       " newer toolkit; update the driver, build with an older toolkit, or"
                                       " compile for the device's own sm_XY", desc));
        throw_error(aTHX_ "CUDA", what, (int)err, name, SvPV_nolen(hint), NULL);
    }
    throw_error(aTHX_ "CUDA", what, (int)err, name, desc, NULL);
}

#define CHECK_CU(call, what) check_cu(aTHX_ (call), (what))

static void
check_nvrtc(pTHX_ nvrtcResult err, const char *what)
{
    if (err != NVRTC_SUCCESS) {
        throw_error(aTHX_ "NVRTC", what, (int)err, nvrtcGetErrorString(err), NULL, NULL);
    }
}

#define CHECK_NVRTC(call, what) check_nvrtc(aTHX_ (call), (what))

static void
set_buffer_length(pTHX_ SV *sv, size_t len)
{
    SvCUR_set(sv, len);
    *SvEND(sv) = '\0';
}

/* Perl aborts the process when an allocation fails, so a size that cannot
 * be allocated croaks first instead (len + 1 must not wrap). */
static void
check_allocatable(pTHX_ size_t len, const char *what)
{
    void *probe;

    if (len >= (size_t)SSize_t_MAX)
        croak("Cannot allocate %" UVuf " bytes for %s", (UV)len, what);
    if (len == 0)
        return;
    probe = malloc(len + 1);
    if (!probe)
        croak("Out of memory: cannot allocate %" UVuf " bytes for %s", (UV)len, what);
    free(probe);
}

/* Empty mortal byte string with room for len bytes plus a trailing NUL;
 * mortal so that a croak before it is returned does not leak it. */
static SV *
new_buffer(pTHX_ size_t len)
{
    SV *sv;

    check_allocatable(aTHX_ len, "a Perl string");
    sv = sv_2mortal(newSV(len ? len : 1));

    SvPOK_only(sv);
    set_buffer_length(aTHX_ sv, 0);
    return sv;
}

/* Every entry point makes the object's context current, so that the calling
 * thread always operates on the right device. */
#define SET_CONTEXT(ctx_sv)                                                              \
    do {                                                                                 \
        load_driver(aTHX);                                                               \
        CHECK_CU(CU(cuCtxSetCurrent)(INT2PTR(CUcontext, SvIV(ctx_sv))), "CtxSetCurrent"); \
    } while (0)

/* Streams travel through Perl as UVs; 0 is the legacy default stream. */
#define STREAM(uv) INT2PTR(CUstream, (uv))

/* Copies between Perl-owned (pageable) host memory and the device. On the
 * legacy default stream the synchronous calls are used. On another stream an
 * upload returns once the driver has staged the data, so the source may be
 * freed at once, and a download waits for that stream before returning. */
static void
copy_h2d(pTHX_ CUdeviceptr dst, const void *src, size_t bytes, CUstream stream)
{
    if (stream) {
        CHECK_CU(CU(cuMemcpyHtoDAsync)(dst, src, bytes, stream), "MemcpyHtoDAsync");
    }
    else {
        CHECK_CU(CU(cuMemcpyHtoD)(dst, src, bytes), "MemcpyHtoD");
    }
}

static void
copy_d2h(pTHX_ void *dst, CUdeviceptr src, size_t bytes, CUstream stream)
{
    if (stream) {
        CHECK_CU(CU(cuMemcpyDtoHAsync)(dst, src, bytes, stream), "MemcpyDtoHAsync");
        CHECK_CU(CU(cuStreamSynchronize)(stream), "StreamSynchronize");
    }
    else {
        CHECK_CU(CU(cuMemcpyDtoH)(dst, src, bytes), "MemcpyDtoH");
    }
}

/* The bytes of data to copy. A reference is a mistake (its text is an
 * address, "ARRAY(0x...)", which would be copied as if it were the data),
 * unless it is an object that overloads stringification. The Perl entry
 * points check this first, with a message of their own; this guards the
 * private ones (and link and load input) too. */
static const char *
data_bytes(pTHX_ SV *data, STRLEN *len)
{
    SvGETMAGIC(data);
    if (SvROK(data) && !SvAMAGIC(data)) {
        croak("Data must be a byte string, not a reference");
    }
    return SvPVbyte_nomg(data, *len);
}

/* A string handed to a C API as a NUL-terminated string: a NUL inside would
 * silently end it there. */
static const char *
c_string(pTHX_ SV *sv, const char *what)
{
    STRLEN len;
    const char *pv = SvPV(sv, len);

    if (memchr(pv, '\0', len)) {
        croak("%s cannot contain a NUL byte", what);
    }
    return pv;
}

/* Croaks with the same message as the Perl side when a transfer would run past
 * the end of a tracked allocation. */
static void
check_bounds(pTHX_ STRLEN len, UV limit)
{
    if (len > limit) {
        croak("Transfer of %" UVuf " bytes exceeds the allocation of %" UVuf " bytes", (UV)len, limit);
    }
}

/* ------------------------------------------------------------------------
 * Nested array <-> packed element conversion for Buffer->write_array and
 * Buffer->read_array. Arrays are rectangular, row-major, of rank 1..3.
 * ------------------------------------------------------------------------ */

#define MAX_RANK 3

typedef enum {
    ET_I8, ET_U8, ET_I16, ET_U16, ET_I32, ET_U32, ET_I64, ET_U64, ET_F32, ET_F64
} elem_type;

static const struct {
    const char *name;
    elem_type type;
    size_t size;
} ELEM_TYPES[] = {
    { "i8",  ET_I8,  1 }, { "u8",  ET_U8,  1 },
    { "i16", ET_I16, 2 }, { "u16", ET_U16, 2 },
    { "i32", ET_I32, 4 }, { "u32", ET_U32, 4 },
    { "i64", ET_I64, 8 }, { "u64", ET_U64, 8 },
    { "f32", ET_F32, 4 }, { "f64", ET_F64, 8 },
};

static elem_type
lookup_elem_type(pTHX_ const char *name, size_t *size)
{
    size_t i;

    for (i = 0; i < sizeof(ELEM_TYPES) / sizeof(ELEM_TYPES[0]); i++) {
        if (strEQ(name, ELEM_TYPES[i].name)) {
            *size = ELEM_TYPES[i].size;
            return ELEM_TYPES[i].type;
        }
    }
    croak("Unknown array element type: %s", name);
    return ET_F32; /* not reached */
}

/* "[3][1]" for the first depth indices of path, for error messages. */
static const char *
format_path(pTHX_ const size_t *path, int depth)
{
    SV *sv = sv_2mortal(newSVpvs(""));
    int i;

    for (i = 0; i < depth; i++) {
        sv_catpvf(sv, "[%" UVuf "]", (UV)path[i]);
    }
    return SvPV_nolen(sv);
}

/* Reading a tied array element or an element with get-magic runs Perl code,
 * which may shrink, grow or free the arrays being converted; so may a
 * __WARN__ handler called while a string is numified. Whenever such code may
 * have run, *magic is set: from that point on, every row is checked for its
 * length before it is read again. */
static void
check_unchanged(pTHX_ AV *row, size_t n, const size_t *path, int depth)
{
    if ((size_t)av_count(row) != n) {
        croak("Row %s changed while it was being converted", format_path(aTHX_ path, depth));
    }
}

/* Element i of a row of n elements with its get-magic already applied, so
 * callers use the _nomg conversions. A magical element is kept alive until
 * the end of the statement in case its magic drops the other references. */
static SV *
fetch_elem(pTHX_ AV *row, size_t i, size_t n, const size_t *path, int depth, int *magic)
{
    SV *sv;

    /* Magic on an element of a nested row may have changed this row too. */
    if (*magic) {
        check_unchanged(aTHX_ row, n, path, depth);
    }
    if (!SvRMAGICAL(row)) {
        sv = AvARRAY(row)[i];
    }
    else {
        SV **svp = av_fetch(row, (SSize_t)i, FALSE);
        sv     = svp ? *svp : NULL;
        *magic = 1;
        check_unchanged(aTHX_ row, n, path, depth);
    }
    if (sv && SvGMAGICAL(sv)) {
        sv_2mortal(SvREFCNT_inc_simple_NN(sv));
        mg_get(sv);
        *magic = 1;
        check_unchanged(aTHX_ row, n, path, depth);
    }
    return sv;
}

/* The array an element refers to, kept alive until the caller's scope ends. */
static AV *
elem_as_av(pTHX_ SV *sv, const size_t *path, int depth)
{
    AV *av;

    if (!sv || !SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVAV) {
        croak("Element %s is not an array reference", format_path(aTHX_ path, depth));
    }
    av = (AV *)SvRV(sv);
    SvREFCNT_inc_simple_void_NN(av);
    SAVEFREESV(av);
    return av;
}

/* Casting a finite double outside float's range is undefined behaviour.
 * Map anything beyond FLT_MAX to infinity, which is what pack 'f' does. */
static float
nv_to_float(NV v)
{
    if (v > FLT_MAX) {
        return (float)INFINITY;
    }
    if (v < -FLT_MAX) {
        return -(float)INFINITY;
    }
    return (float)v;
}

/* An integer converts to float directly: through a double, one beyond 2**53
 * would be rounded twice and could end up on the wrong float. */
static float
sv_to_float(pTHX_ SV *sv)
{
    if (SvIOK(sv) && !SvNOK(sv)) {
        return SvIsUV(sv) ? (float)SvUVX(sv) : (float)SvIVX(sv);
    }
    /* The same for an integer given as a string, as large ones often are. */
    if (SvPOK(sv) && !SvNIOK(sv)) {
        STRLEN len;
        const char *pv = SvPV_nomg(sv, len);
        UV uv;
        int flags = grok_number(pv, len, &uv);

        if ((flags & (IS_NUMBER_IN_UV | IS_NUMBER_NOT_INT | IS_NUMBER_GREATER_THAN_UV_MAX)) == IS_NUMBER_IN_UV) {
            return (flags & IS_NUMBER_NEG) ? -(float)uv : (float)uv;
        }
    }
    return nv_to_float(SvNV_nomg(sv));
}

#define SvFLOAT_nomg(sv) sv_to_float(aTHX_ sv)

static const char *
elem_type_name(elem_type type)
{
    size_t i;

    for (i = 0; i < sizeof(ELEM_TYPES) / sizeof(ELEM_TYPES[0]); i++) {
        if (ELEM_TYPES[i].type == type) {
            return ELEM_TYPES[i].name;
        }
    }
    return "?";
}

/* The integer types' ranges, indexed by elem_type (ET_I8 .. ET_U64). */
static const struct {
    uint64_t pos_max; /* the largest value */
    uint64_t neg_max; /* the magnitude of the smallest value; 0 if unsigned */
    const char *outside;
} INT_RANGE[] = {
    { 127, 128, "outside -128..127" },
    { 255, 0, "outside 0..255" },
    { 32767, 32768, "outside -32768..32767" },
    { 65535, 0, "outside 0..65535" },
    { 2147483647, UINT64_C(2147483648), "outside -2147483648..2147483647" },
    { UINT64_C(4294967295), 0, "outside 0..4294967295" },
    { INT64_MAX, (uint64_t)INT64_MAX + 1, "outside -9223372036854775808..9223372036854775807" },
    { UINT64_MAX, 0, "outside 0..18446744073709551615" },
};

/* Why a defined, non-reference scalar (get-magic already applied) cannot be
 * stored as type, or NULL if it can; then *bits holds an integer's two's
 * complement bits. The single check behind write_array, fill and kernel
 * arguments: numbers only, and for integer types integral values in range,
 * 64-bit types included. With truncate, a fraction is cut toward zero first
 * (nan and infinity stay refused). Nothing here warns or runs Perl code. */
static const char *
element_problem(pTHX_ SV *sv, elem_type type, int truncate, uint64_t *bits)
{
    int neg = 0;
    int over = 0;
    uint64_t mag = 0;

    if (type == ET_F32 || type == ET_F64) {
        return SvNIOK(sv) || looks_like_number(sv) ? NULL : "not a number";
    }
    if (SvIOK(sv)) {
        if (SvIsUV(sv)) {
            mag = (uint64_t)SvUVX(sv);
        }
        else {
            IV iv = SvIVX(sv);
            neg   = iv < 0;
            mag   = neg ? (uint64_t)0 - (uint64_t)iv : (uint64_t)iv;
        }
    }
    else {
        NV nv;
        int exact = 0;

        if (!SvNOK(sv)) {
            STRLEN len;
            const char *pv = SvPV_nomg_const(sv, len);
            UV uv          = 0;
            int flags      = grok_number(pv, len, &uv);

            if (!flags) {
                return "not a number";
            }
            if ((flags & IS_NUMBER_IN_UV) && !(flags & (IS_NUMBER_NOT_INT | IS_NUMBER_GREATER_THAN_UV_MAX))) {
                neg   = (flags & IS_NUMBER_NEG) != 0;
                mag   = (uint64_t)uv;
                exact = 1;
            }
        }
        if (!exact) {
            nv = SvNV_nomg(sv);
            if (Perl_isnan(nv) || Perl_isinf(nv)) {
                return "not an integer";
            }
            if (nv != Perl_floor(nv)) {
                if (!truncate) {
                    return "not an integer";
                }
                nv = nv < 0 ? Perl_ceil(nv) : Perl_floor(nv);
            }
            neg = nv < 0;
            if (neg) {
                nv = -nv;
            }
            if (nv >= 18446744073709551616.0) {
                over = 1;
            }
            else {
                mag = (uint64_t)nv;
            }
        }
    }
    /* -0 is 0, but a magnitude beyond 64 bits (mag is 0 then) is not. */
    if (neg && mag == 0 && !over) {
        neg = 0;
    }
    if (neg && INT_RANGE[type].neg_max == 0) {
        return "negative";
    }
    if (over || mag > (neg ? INT_RANGE[type].neg_max : INT_RANGE[type].pos_max)) {
        return INT_RANGE[type].outside;
    }
    *bits = neg ? (uint64_t)0 - mag : mag;
    return NULL;
}

/* Converts one innermost row of n elements into dst. */
static void
pack_row(pTHX_ AV *row, size_t n, elem_type type, int truncate, char *dst, size_t *path, int depth, int *magic)
{
    size_t i;

    for (i = 0; i < n; i++) {
        SV *sv = NULL;
        int defined;
        uint64_t bits = 0;

        /* Fast path for the common case of plain scalars in a plain array. */
        if (!*magic && !SvRMAGICAL(row)) {
            sv = AvARRAY(row)[i];
        }
        if (*magic || SvRMAGICAL(row) || (sv && SvGMAGICAL(sv))) {
            sv = fetch_elem(aTHX_ row, i, n, path, depth, magic);
        }
        defined = sv && SvOK(sv);

        if (defined && SvROK(sv)) {
            path[depth] = i;
            croak("Element %s is a reference, not a number", format_path(aTHX_ path, depth + 1));
        }
        /* Checked before any conversion, so a non-numeric string croaks
         * instead of warning (a __WARN__ handler would run Perl code). */
        if (defined) {
            const char *problem = NULL;

            if (type == ET_F32 || type == ET_F64) {
                problem = element_problem(aTHX_ sv, type, truncate, &bits);
            }
            /* Inline fast path for an in-range IV; the full check (strings,
             * UVs, NVs) otherwise. */
            else if (SvIOK(sv) && !SvIsUV(sv)
                     && (SvIVX(sv) >= 0 ? (uint64_t)SvIVX(sv) <= INT_RANGE[type].pos_max
                                        : (uint64_t)0 - (uint64_t)SvIVX(sv) <= INT_RANGE[type].neg_max)) {
                bits = (uint64_t)SvIVX(sv);
            }
            else {
                problem = element_problem(aTHX_ sv, type, truncate, &bits);
            }
            if (problem) {
                path[depth] = i;
                croak("Invalid %s element %s: %s (%s)", elem_type_name(type), format_path(aTHX_ path, depth + 1),
                      SvPV_nomg_nolen(sv), problem);
            }
        }
        else {
            bits = 0;
        }

#define PACK_AS(ctype, value) \
        { ctype v = (ctype)(value); Copy(&v, dst + i * sizeof(ctype), 1, ctype); } break
        switch (type) {
        case ET_I8:  PACK_AS(I8,  (int64_t)bits);
        case ET_U8:  PACK_AS(U8,  bits);
        case ET_I16: PACK_AS(I16, (int64_t)bits);
        case ET_U16: PACK_AS(U16, bits);
        case ET_I32: PACK_AS(I32, (int64_t)bits);
        case ET_U32: PACK_AS(U32, bits);
        case ET_I64: PACK_AS(int64_t,  (int64_t)bits);
        case ET_U64: PACK_AS(uint64_t, bits);
        case ET_F32: PACK_AS(float,  defined ? SvFLOAT_nomg(sv) : 0.0f);
        case ET_F64: PACK_AS(double, defined ? SvNV_nomg(sv) : 0.0);
        }
#undef PACK_AS
    }
}

static void
pack_level(pTHX_ AV *av, int level, int rank, const size_t *dims, elem_type type, int truncate, size_t esize,
           char **dst, size_t *path, int *magic)
{
    size_t n = dims[level];
    size_t i;

    if ((size_t)av_count(av) != n) {
        croak("Row %s has %" UVuf " elements, expected %" UVuf,
              format_path(aTHX_ path, level), (UV)av_count(av), (UV)n);
    }
    if (level == rank - 1) {
        pack_row(aTHX_ av, n, type, truncate, *dst, path, level, magic);
        *dst += n * esize;
        return;
    }
    for (i = 0; i < n; i++) {
        path[level] = i;
        pack_level(aTHX_ elem_as_av(aTHX_ fetch_elem(aTHX_ av, i, n, path, level, magic), path, level + 1),
                   level + 1, rank, dims, type, truncate, esize, dst, path, magic);
    }
}

/* Shape from the first element at each level; pack_level checks the rest. */
static void
discover_dims(pTHX_ AV *av, int rank, size_t *dims, int *magic)
{
    size_t path[MAX_RANK] = { 0 };
    int level;

    for (level = 0; level < rank; level++) {
        dims[level] = (size_t)av_count(av);
        if (level == rank - 1) {
            break;
        }
        if (dims[level] == 0) {
            for (level++; level < rank; level++) {
                dims[level] = 0;
            }
            break;
        }
        av = elem_as_av(aTHX_ fetch_elem(aTHX_ av, 0, dims[level], path, level, magic), path, level + 1);
    }
}

static size_t
count_elems(pTHX_ const size_t *dims, int rank, size_t esize)
{
    size_t total = esize;
    int i;

    for (i = 0; i < rank; i++) {
        if (dims[i] != 0 && total > (size_t)-1 / dims[i]) {
            croak("Array is too large");
        }
        total *= dims[i];
    }
    return total;
}

static SV *
unpack_elem(pTHX_ elem_type type, const char *src)
{
#define UNPACK_AS(ctype, make) { ctype v; Copy(src, &v, 1, ctype); return make(v); }
    switch (type) {
    case ET_I8:  UNPACK_AS(I8,  newSViv);
    case ET_U8:  UNPACK_AS(U8,  newSVuv);
    case ET_I16: UNPACK_AS(I16, newSViv);
    case ET_U16: UNPACK_AS(U16, newSVuv);
    case ET_I32: UNPACK_AS(I32, newSViv);
    case ET_U32: UNPACK_AS(U32, newSVuv);
    case ET_I64: UNPACK_AS(int64_t,  newSViv);
    case ET_U64: UNPACK_AS(uint64_t, newSVuv);
    case ET_F32: UNPACK_AS(float,  newSVnv);
    case ET_F64: UNPACK_AS(double, newSVnv);
    }
#undef UNPACK_AS
    return newSV(0); /* not reached */
}

static void
set_elem(pTHX_ SV *sv, elem_type type, const char *src)
{
#define SET_AS(ctype, set) { ctype v; Copy(src, &v, 1, ctype); set(sv, v); } break
    switch (type) {
    case ET_I8:  SET_AS(I8,  sv_setiv);
    case ET_U8:  SET_AS(U8,  sv_setuv);
    case ET_I16: SET_AS(I16, sv_setiv);
    case ET_U16: SET_AS(U16, sv_setuv);
    case ET_I32: SET_AS(I32, sv_setiv);
    case ET_U32: SET_AS(U32, sv_setuv);
    case ET_I64: SET_AS(int64_t,  sv_setiv);
    case ET_U64: SET_AS(uint64_t, sv_setuv);
    case ET_F32: SET_AS(float,  sv_setnv);
    case ET_F64: SET_AS(double, sv_setnv);
    }
#undef SET_AS
    SvSETMAGIC(sv);
}

/* Builds a fresh nested array; nothing in here croaks, so nothing leaks. */
static AV *
build_level(pTHX_ int level, int rank, const size_t *dims, elem_type type, size_t esize, const char **src)
{
    AV *av = newAV();
    size_t n = dims[level];
    size_t i;
    SV **slots;

    if (n == 0) {
        return av;
    }
    av_extend(av, (SSize_t)n - 1);
    slots = AvARRAY(av);
    for (i = 0; i < n; i++) {
        if (level == rank - 1) {
            slots[i] = unpack_elem(aTHX_ type, *src);
            *src += esize;
        }
        else {
            slots[i] = newRV_noinc((SV *)build_level(aTHX_ level + 1, rank, dims, type, esize, src));
        }
    }
    AvFILLp(av) = (SSize_t)n - 1;
    return av;
}

/* Fills an existing nested array in place, reusing its scalars and rows and
 * resizing every level to the requested shape. */
/* Checks the shape of an into array before fill_level changes anything, so
 * that a misshaped row croaks with the array untouched: every row that
 * exists must be undef or an array reference. Magical (tied) arrays and
 * elements are left to fill_level, which reads each of them once. */
static void
check_level(pTHX_ AV *av, int level, int rank, const size_t *dims, size_t *path)
{
    SSize_t i, n;

    if (SvMAGICAL(av)) {
        return;
    }
    n = AvFILLp(av) + 1;

    /* A read-only array can still be filled in place at its own length. */
    if (SvREADONLY(av) && (size_t)n != dims[level]) {
        croak("Modification of a read-only array in into%s", level ? format_path(aTHX_ path, level) : "");
    }
    if ((size_t)n > dims[level]) {
        n = (SSize_t)dims[level];
    }
    for (i = 0; i < n; i++) {
        SV *sv = AvARRAY(av)[i];

        path[level] = (size_t)i;
        if (!sv && SvREADONLY(av)) {    /* a missing element cannot be stored */
            croak("Element %s of into is read-only", format_path(aTHX_ path, level + 1));
        }
        if (!sv || SvMAGICAL(sv)) {
            continue;
        }
        if (level == rank - 1) {
            if (SvREADONLY(sv)) {
                croak("Element %s of into is read-only", format_path(aTHX_ path, level + 1));
            }
            continue;
        }
        if (!SvOK(sv)) {
            if (SvREADONLY(sv)) {
                croak("Element %s of into is read-only", format_path(aTHX_ path, level + 1));
            }
            continue;
        }
        if (!SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVAV) {
            croak("Element %s is not an array reference", format_path(aTHX_ path, level + 1));
        }
        check_level(aTHX_ (AV *)SvRV(sv), level + 1, rank, dims, path);
    }
}

static void
fill_level(pTHX_ AV *av, int level, int rank, const size_t *dims, elem_type type, size_t esize,
           const char **src, size_t *path)
{
    size_t n = dims[level];
    size_t i;

    av_fill(av, (SSize_t)n - 1);
    for (i = 0; i < n; i++) {
        SV *sv = *av_fetch(av, (SSize_t)i, TRUE);

        if (level == rank - 1) {
            set_elem(aTHX_ sv, type, *src);
            *src += esize;
            continue;
        }
        path[level] = i;
        SvGETMAGIC(sv);
        if (!SvOK(sv)) {
            sv_setrv_noinc(sv, (SV *)newAV());
            SvSETMAGIC(sv);
        }
        fill_level(aTHX_ elem_as_av(aTHX_ sv, path, level + 1), level + 1, rank, dims, type, esize, src, path);
    }
}

MODULE = CUDA::DriverAPI    PACKAGE = CUDA::DriverAPI

PROTOTYPES: DISABLE

SV *
_init(int ordinal)
CODE:
{
    CUdevice dev;
    CUcontext ctx;
    CUresult err;

    load_driver(aTHX);
    CHECK_CU(CU(cuInit)(0), "Init");
    CHECK_CU(CU(cuDeviceGet)(&dev, ordinal), "DeviceGet");
    CHECK_CU(CU(cuDevicePrimaryCtxRetain)(&ctx, dev), "DevicePrimaryCtxRetain");
    /* The caller never sees ctx if this fails, so give the reference back. */
    err = CU(cuCtxSetCurrent)(ctx);
    if (err != CUDA_SUCCESS) {
        CU(cuDevicePrimaryCtxRelease)(dev);
    }
    CHECK_CU(err, "CtxSetCurrent");

    RETVAL = newSViv(PTR2IV(ctx));
}
OUTPUT:
    RETVAL

int
_driver_version()
CODE:
{
    load_driver(aTHX);
    RETVAL = loaded_driver_version;
}
OUTPUT:
    RETVAL

void
_nvrtc_version()
PPCODE:
{
    int major, minor;

    CHECK_NVRTC(nvrtcVersion(&major, &minor), "Version");
    EXTEND(SP, 2);
    mPUSHi(major);
    mPUSHi(minor);
}

int
_device_count()
CODE:
{
    load_driver(aTHX);
    CHECK_CU(CU(cuInit)(0), "Init");
    CHECK_CU(CU(cuDeviceGetCount)(&RETVAL), "DeviceGetCount");
}
OUTPUT:
    RETVAL

SV *
_device_name(SV *ctx, int ordinal)
CODE:
{
    CUdevice dev;
    char name[256];

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuDeviceGet)(&dev, ordinal), "DeviceGet");
    CHECK_CU(CU(cuDeviceGetName)(name, sizeof(name), dev), "DeviceGetName");
    RETVAL = newSVpv(name, 0);
}
OUTPUT:
    RETVAL

UV
_device_total_memory(SV *ctx, int ordinal)
CODE:
{
    CUdevice dev;
    size_t bytes;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuDeviceGet)(&dev, ordinal), "DeviceGet");
    CHECK_CU(CU(cuDeviceTotalMem)(&bytes, dev), "DeviceTotalMem");
    RETVAL = (UV)bytes;
}
OUTPUT:
    RETVAL

void
_memory_info(SV *ctx)
PPCODE:
{
    size_t free_bytes, total_bytes;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemGetInfo)(&free_bytes, &total_bytes), "MemGetInfo");
    EXTEND(SP, 2);
    mPUSHu((UV)free_bytes);
    mPUSHu((UV)total_bytes);
}

void
_destroy(int ordinal)
CODE:
{
    CUdevice dev;

    load_driver(aTHX);
    CHECK_CU(CU(cuDeviceGet)(&dev, ordinal), "DeviceGet");
    CHECK_CU(CU(cuDevicePrimaryCtxRelease)(dev), "DevicePrimaryCtxRelease");
}

void
_synchronize(SV *ctx)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuCtxSynchronize)(), "CtxSynchronize");
}

SV *
_element_problem(const char *type_name, SV *value, int truncate = 0)
CODE:
{
    size_t size;
    elem_type type = lookup_elem_type(aTHX_ type_name, &size);
    uint64_t bits;
    const char *problem;

    SvGETMAGIC(value);
    problem = !SvOK(value) || SvROK(value) ? "not a number" : element_problem(aTHX_ value, type, truncate, &bits);
    RETVAL  = problem ? newSVpv(problem, 0) : newSV(0);
}
OUTPUT:
    RETVAL

UV
_byte_length(SV *data)
CODE:
{
    STRLEN len;

    (void)data_bytes(aTHX_ data, &len);
    RETVAL = (UV)len;
}
OUTPUT:
    RETVAL

SV *
_pack_f32(SV *value)
CODE:
{
    float v;

    SvGETMAGIC(value);
    v = sv_to_float(aTHX_ value);
    RETVAL = newSVpvn((const char *)&v, sizeof v);
}
OUTPUT:
    RETVAL

SV *
_malloc(SV *ctx, UV size)
CODE:
{
    CUdeviceptr dev_ptr;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemAlloc)(&dev_ptr, (size_t)size), "MemAlloc");

    RETVAL = newSVuv((UV)dev_ptr);
}
OUTPUT:
    RETVAL

void
_memset(SV *ctx, SV *dev_ptr, unsigned int byte, UV size, UV stream)
CODE:
{
    /* Asynchronous, like kernel launches; stream 0 is the legacy default stream. */
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemsetD8Async)((CUdeviceptr)SvUV(dev_ptr), (unsigned char)byte, (size_t)size, STREAM(stream)),
             "MemsetD8Async");
}

void
_memset_wide(SV *ctx, SV *dev_ptr, UV pattern, int width, UV count, UV stream)
CODE:
{
    /* count elements of width 2 or 4 bytes, each set to pattern. */
    SET_CONTEXT(ctx);
    if (width == 2) {
        CHECK_CU(CU(cuMemsetD16Async)((CUdeviceptr)SvUV(dev_ptr), (unsigned short)pattern, (size_t)count,
                                      STREAM(stream)), "MemsetD16Async");
    }
    else if (width == 4) {
        CHECK_CU(CU(cuMemsetD32Async)((CUdeviceptr)SvUV(dev_ptr), (unsigned int)pattern, (size_t)count,
                                      STREAM(stream)), "MemsetD32Async");
    }
    else {
        croak("Invalid fill width: %d", width);
    }
}

int
_device_attribute(SV *ctx, int ordinal, int attribute)
CODE:
{
    CUdevice dev;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuDeviceGet)(&dev, ordinal), "DeviceGet");
    CHECK_CU(CU(cuDeviceGetAttribute)(&RETVAL, (CUdevice_attribute)attribute, dev), "DeviceGetAttribute");
}
OUTPUT:
    RETVAL

SV *
_device_uuid(SV *ctx, int ordinal)
CODE:
{
    CUdevice dev;
    CUuuid uuid;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuDeviceGet)(&dev, ordinal), "DeviceGet");
    CHECK_CU(CU(cuDeviceGetUuid)(&uuid, dev), "DeviceGetUuid");
    RETVAL = newSVpvn(uuid.bytes, sizeof(uuid.bytes));
}
OUTPUT:
    RETVAL

SV *
_device_pci_bus_id(SV *ctx, int ordinal)
CODE:
{
    CUdevice dev;
    char id[64];

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuDeviceGet)(&dev, ordinal), "DeviceGet");
    CHECK_CU(CU(cuDeviceGetPCIBusId)(id, sizeof(id), dev), "DeviceGetPCIBusId");
    RETVAL = newSVpv(id, 0);
}
OUTPUT:
    RETVAL

UV
_get_limit(SV *ctx, int limit)
CODE:
{
    size_t value;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuCtxGetLimit)(&value, (CUlimit)limit), "CtxGetLimit");
    RETVAL = (UV)value;
}
OUTPUT:
    RETVAL

void
_set_limit(SV *ctx, int limit, UV value)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuCtxSetLimit)((CUlimit)limit, (size_t)value), "CtxSetLimit");
}

void
_library_global(SV *ctx, SV *library, const char *name)
PPCODE:
{
    CUdeviceptr ptr;
    size_t bytes;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuLibraryGetGlobal)(&ptr, &bytes, INT2PTR(CUlibrary, SvIV(library)), name), "LibraryGetGlobal");
    EXTEND(SP, 2);
    mPUSHu((UV)ptr);
    mPUSHu((UV)bytes);
}

int
_function_attribute(SV *ctx, SV *function, int attribute)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuFuncGetAttribute)(&RETVAL, (CUfunction_attribute)attribute, INT2PTR(CUfunction, SvIV(function))),
             "FuncGetAttribute");
}
OUTPUT:
    RETVAL

void
_set_function_attribute(SV *ctx, SV *function, int attribute, int value)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuFuncSetAttribute)(INT2PTR(CUfunction, SvIV(function)), (CUfunction_attribute)attribute, value),
             "FuncSetAttribute");
}

int
_occupancy_max_blocks(SV *ctx, SV *function, int block, UV shared)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuOccupancyMaxActiveBlocksPerMultiprocessor)(&RETVAL, INT2PTR(CUfunction, SvIV(function)), block,
                                                             (size_t)shared),
             "OccupancyMaxActiveBlocksPerMultiprocessor");
}
OUTPUT:
    RETVAL

void
_occupancy_block_size(SV *ctx, SV *function, UV shared, int limit)
PPCODE:
{
    int min_grid, block;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuOccupancyMaxPotentialBlockSize)(&min_grid, &block, INT2PTR(CUfunction, SvIV(function)), NULL,
                                                  (size_t)shared, limit),
             "OccupancyMaxPotentialBlockSize");
    EXTEND(SP, 2);
    mPUSHi(min_grid);
    mPUSHi(block);
}

SV *
_managed_alloc(SV *ctx, UV size)
CODE:
{
    CUdeviceptr ptr;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemAllocManaged)(&ptr, (size_t)size, CU_MEM_ATTACH_GLOBAL), "MemAllocManaged");
    RETVAL = newSVuv((UV)ptr);
}
OUTPUT:
    RETVAL

void
_stream_begin_capture(SV *ctx, UV stream)
CODE:
{
    /* Thread-local mode: only this thread's unsafe calls (synchronous
     * copies, legacy-stream work) invalidate the capture. */
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuStreamBeginCapture)(STREAM(stream), CU_STREAM_CAPTURE_MODE_THREAD_LOCAL), "StreamBeginCapture");
}

UV
_stream_end_capture(SV *ctx, UV stream)
CODE:
{
    CUgraph graph = NULL;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuStreamEndCapture)(STREAM(stream), &graph), "StreamEndCapture");
    RETVAL = PTR2UV(graph);
}
OUTPUT:
    RETVAL

UV
_graph_instantiate(SV *ctx, UV graph)
CODE:
{
    CUgraphExec exec;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuGraphInstantiateWithFlags)(&exec, INT2PTR(CUgraph, graph), 0), "GraphInstantiateWithFlags");
    RETVAL = PTR2UV(exec);
}
OUTPUT:
    RETVAL

void
_graph_launch(SV *ctx, UV exec, UV stream)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuGraphLaunch)(INT2PTR(CUgraphExec, exec), STREAM(stream)), "GraphLaunch");
}

void
_graph_destroy(SV *ctx, UV graph)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuGraphDestroy)(INT2PTR(CUgraph, graph)), "GraphDestroy");
}

void
_graph_exec_destroy(SV *ctx, UV exec)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuGraphExecDestroy)(INT2PTR(CUgraphExec, exec)), "GraphExecDestroy");
}

void
_link(SV *ctx, AV *inputs)
PPCODE:
{
    /* inputs: [ CUjitInputType, data or path, name, is_file ] each.
     * Returns the linked cubin and the linker's info log. */
    enum { LOG_SIZE = 65536 };
    CUlinkState state;
    CUjit_option options[5];
    void *values[5];
    char *info_log;
    char *error_log;
    CUresult err = CUDA_SUCCESS;
    const char *stage = "LinkCreate";
    void *cubin = NULL;
    size_t cubin_size = 0;
    SV *image = NULL;
    SV *info;
    SSize_t n = av_count(inputs);
    SSize_t i;
    CUjitInputType *types;
    const char **datas;
    STRLEN *lengths;
    const char **names;
    int *files;

    Newxz(info_log, LOG_SIZE, char);
    SAVEFREEPV(info_log);
    Newxz(error_log, LOG_SIZE, char);
    SAVEFREEPV(error_log);
    options[0] = CU_JIT_INFO_LOG_BUFFER;
    values[0] = info_log;
    options[1] = CU_JIT_INFO_LOG_BUFFER_SIZE_BYTES;
    values[1] = (void *)(uintptr_t)LOG_SIZE;
    options[2] = CU_JIT_ERROR_LOG_BUFFER;
    values[2] = error_log;
    options[3] = CU_JIT_ERROR_LOG_BUFFER_SIZE_BYTES;
    values[3] = (void *)(uintptr_t)LOG_SIZE;
    options[4] = CU_JIT_LOG_VERBOSE;
    values[4] = (void *)(uintptr_t)0;

    /* Read and convert every input first: nothing may croak while the link
     * state lives, or it would leak. */
    Newxz(types, n ? n : 1, CUjitInputType);
    SAVEFREEPV(types);
    Newxz(datas, n ? n : 1, const char *);
    SAVEFREEPV(datas);
    Newxz(lengths, n ? n : 1, STRLEN);
    SAVEFREEPV(lengths);
    Newxz(names, n ? n : 1, const char *);
    SAVEFREEPV(names);
    Newxz(files, n ? n : 1, int);
    SAVEFREEPV(files);
    for (i = 0; i < n; i++) {
        SV **entry = av_fetch(inputs, i, FALSE);
        AV *av;

        if (!entry || !SvROK(*entry) || SvTYPE(SvRV(*entry)) != SVt_PVAV || av_count((AV *)SvRV(*entry)) != 4) {
            croak("Invalid link input %d", (int)i);
        }
        av = (AV *)SvRV(*entry);
        types[i] = (CUjitInputType)SvIV(*av_fetch(av, 0, FALSE));
        files[i] = SvTRUE(*av_fetch(av, 3, FALSE)) ? 1 : 0;
        /* A path is passed as Perl stores it, as file tests and load_file
         * do; data must be bytes. */
        if (files[i]) {
            datas[i] = SvPV(*av_fetch(av, 1, FALSE), lengths[i]);
            names[i] = NULL;
        }
        else {
            datas[i] = data_bytes(aTHX_ *av_fetch(av, 1, FALSE), &lengths[i]);
            names[i] = SvPVbyte_nolen(*av_fetch(av, 2, FALSE));
        }
    }

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuLinkCreate)(5, options, values, &state), "LinkCreate");
    for (i = 0; i < n && err == CUDA_SUCCESS; i++) {
        CUjitInputType type = types[i];
        STRLEN len = lengths[i];
        const char *data = datas[i];
        const char *name = names[i];

        if (files[i]) {
            stage = "LinkAddFile";
            err = CU(cuLinkAddFile)(state, type, data, 0, NULL, NULL);
        }
        else {
            /* PTX must be NUL-terminated and the size includes the
             * terminator. Perl strings always have one after their end; PTX
             * from NVRTC may already end with it. */
            size_t size = len;

            if (type == CU_JIT_INPUT_PTX && (len == 0 || data[len - 1] != '\0')) {
                size = len + 1;
            }
            stage = "LinkAddData";
            err = CU(cuLinkAddData)(state, type, (void *)data, size, name, 0, NULL, NULL);
        }
    }
    if (err == CUDA_SUCCESS) {
        stage = "LinkComplete";
        err = CU(cuLinkComplete)(state, &cubin, &cubin_size);
    }
    if (err == CUDA_SUCCESS) {
        image = sv_2mortal(newSVpvn((const char *)cubin, cubin_size));
    }
    CU(cuLinkDestroy)(state);

    if (err != CUDA_SUCCESS) {
        const char *name = NULL;
        const char *desc = NULL;
        SV *log = sv_2mortal(newSVpv(error_log, 0));

        if (*info_log) {
            sv_catpvf(log, "%s%s", SvCUR(log) ? "\n" : "", info_log);
        }

        if (CU(cuGetErrorName)(err, &name) != CUDA_SUCCESS || CU(cuGetErrorString)(err, &desc) != CUDA_SUCCESS) {
            name = "CUresult";
            desc = NULL;
        }
        throw_error(aTHX_ "CUDA", stage, (int)err, name, desc, log);
    }
    info = sv_2mortal(newSVpv(info_log, 0));
    EXTEND(SP, 2);
    PUSHs(image);
    PUSHs(info);
}

void
_copy_d2d(SV *ctx, SV *dst_ptr, SV *src_ptr, UV size, UV stream)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemcpyDtoDAsync)((CUdeviceptr)SvUV(dst_ptr), (CUdeviceptr)SvUV(src_ptr), (size_t)size,
                                   STREAM(stream)), "MemcpyDtoDAsync");
}

void
_copy_h2d_async(SV *ctx, SV *dst_ptr, UV host_ptr, UV size, UV stream)
CODE:
{
    /* From pinned host memory: truly asynchronous. */
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemcpyHtoDAsync)((CUdeviceptr)SvUV(dst_ptr), INT2PTR(const void *, host_ptr), (size_t)size,
                                   STREAM(stream)), "MemcpyHtoDAsync");
}

void
_copy_d2h_async(SV *ctx, UV host_ptr, SV *src_ptr, UV size, UV stream)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemcpyDtoHAsync)(INT2PTR(void *, host_ptr), (CUdeviceptr)SvUV(src_ptr), (size_t)size,
                                   STREAM(stream)), "MemcpyDtoHAsync");
}

UV
_host_alloc(SV *ctx, UV size)
CODE:
{
    void *ptr;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemAllocHost)(&ptr, (size_t)(size ? size : 1)), "MemAllocHost");
    RETVAL = PTR2UV(ptr);
}
OUTPUT:
    RETVAL

void
_host_free(SV *ctx, UV ptr)
CODE:
{
    CUresult synced;

    /* Asynchronous copies may still use the memory, so wait for them. The
     * memory is freed even if that fails (e.g. a sticky kernel error), since
     * nothing will free it later; the error is reported afterwards. */
    SET_CONTEXT(ctx);
    synced = CU(cuCtxSynchronize)();
    CHECK_CU(CU(cuMemFreeHost)(INT2PTR(void *, ptr)), "MemFreeHost");
    CHECK_CU(synced, "CtxSynchronize");
}

void
_host_write(UV ptr, SV *data, UV limit)
CODE:
{
    STRLEN len;
    const char *buf = data_bytes(aTHX_ data, &len);

    /* The caller checked the range, but stringifying data again can give
     * another length (overloading, ties): check the bytes actually copied. */
    check_bounds(aTHX_ len, limit);
    if (len) {
        memcpy(INT2PTR(void *, ptr), buf, len);
    }
}

SV *
_host_read(UV ptr, UV size)
CODE:
{
    SV *buf = new_buffer(aTHX_ size);

    if (size) {
        memcpy(SvPVX(buf), INT2PTR(const void *, ptr), (size_t)size);
    }
    set_buffer_length(aTHX_ buf, size);
    RETVAL = SvREFCNT_inc_simple_NN(buf);
}
OUTPUT:
    RETVAL

void
_host_read_into(UV ptr, SV *dst, UV limit)
CODE:
{
    STRLEN len;
    char *buf;

    if (!sv_utf8_downgrade(dst, TRUE)) {
        croak("Destination buffer must be a byte string");
    }
    buf = SvPV_force(dst, len);
    check_bounds(aTHX_ len, limit);
    if (len) {
        memcpy(buf, INT2PTR(const void *, ptr), len);
    }
    SvSETMAGIC(dst);
}

UV
_stream_create(SV *ctx, unsigned int flags, int priority)
CODE:
{
    CUstream stream;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuStreamCreateWithPriority)(&stream, flags, priority), "StreamCreateWithPriority");
    RETVAL = PTR2UV(stream);
}
OUTPUT:
    RETVAL

void
_stream_destroy(SV *ctx, UV stream)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuStreamDestroy)(STREAM(stream)), "StreamDestroy");
}

void
_stream_synchronize(SV *ctx, UV stream)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuStreamSynchronize)(STREAM(stream)), "StreamSynchronize");
}

int
_stream_query(SV *ctx, UV stream)
CODE:
{
    CUresult err;

    SET_CONTEXT(ctx);
    err = CU(cuStreamQuery)(STREAM(stream));
    if (err != CUDA_ERROR_NOT_READY) {
        CHECK_CU(err, "StreamQuery");
    }
    RETVAL = err == CUDA_SUCCESS;
}
OUTPUT:
    RETVAL

void
_stream_wait_event(SV *ctx, UV stream, UV event)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuStreamWaitEvent)(STREAM(stream), INT2PTR(CUevent, event), 0), "StreamWaitEvent");
}

void
_stream_priority_range(SV *ctx)
PPCODE:
{
    int least, greatest;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuCtxGetStreamPriorityRange)(&least, &greatest), "CtxGetStreamPriorityRange");
    EXTEND(SP, 2);
    mPUSHi(least);
    mPUSHi(greatest);
}

UV
_event_create(SV *ctx, unsigned int flags)
CODE:
{
    CUevent event;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuEventCreate)(&event, flags), "EventCreate");
    RETVAL = PTR2UV(event);
}
OUTPUT:
    RETVAL

void
_event_destroy(SV *ctx, UV event)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuEventDestroy)(INT2PTR(CUevent, event)), "EventDestroy");
}

void
_event_record(SV *ctx, UV event, UV stream)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuEventRecord)(INT2PTR(CUevent, event), STREAM(stream)), "EventRecord");
}

void
_event_synchronize(SV *ctx, UV event)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuEventSynchronize)(INT2PTR(CUevent, event)), "EventSynchronize");
}

int
_event_query(SV *ctx, UV event)
CODE:
{
    CUresult err;

    SET_CONTEXT(ctx);
    err = CU(cuEventQuery)(INT2PTR(CUevent, event));
    if (err != CUDA_ERROR_NOT_READY) {
        CHECK_CU(err, "EventQuery");
    }
    RETVAL = err == CUDA_SUCCESS;
}
OUTPUT:
    RETVAL

NV
_event_elapsed(SV *ctx, UV start, UV end)
CODE:
{
    float ms;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuEventElapsedTime)(&ms, INT2PTR(CUevent, start), INT2PTR(CUevent, end)), "EventElapsedTime");
    RETVAL = (NV)ms;
}
OUTPUT:
    RETVAL

SV *
_write_array(SV *ctx, SV *dst_ptr, UV limit, SV *array, const char *type_name, int rank, UV stream, int host, int truncate = 0)
CODE:
{
    size_t esize;
    elem_type type = lookup_elem_type(aTHX_ type_name, &esize);
    size_t dims[MAX_RANK];
    size_t path[MAX_RANK] = { 0 };
    size_t bytes;
    char *staging;
    char *cursor;
    AV *dims_av;
    int i;
    int magic = 0;

    if (rank < 1 || rank > MAX_RANK) {
        croak("Invalid rank: %d (expected 1 to %d)", rank, MAX_RANK);
    }
    SvGETMAGIC(array);
    if (!SvROK(array) || SvTYPE(SvRV(array)) != SVt_PVAV) {
        croak("Expected an array reference");
    }
    /* Keep the array alive while element magic runs Perl code. */
    SvREFCNT_inc_simple_void_NN(SvRV(array));
    SAVEFREESV(SvRV(array));

    discover_dims(aTHX_ (AV *)SvRV(array), rank, dims, &magic);
    bytes = count_elems(aTHX_ dims, rank, esize);
    if (bytes > limit) {
        croak("Array of %" UVuf " bytes exceeds the buffer of %" UVuf " bytes", (UV)bytes, limit);
    }

    /* Packed into a staging area first, so that a ragged row croaks before
     * the target changes. It is freed when the caller's scope ends; an
     * asynchronous copy from it returns once the driver has taken the data. */
    check_allocatable(aTHX_ bytes, "the staging copy of the array");
    Newx(staging, bytes ? bytes : 1, char);
    SAVEFREEPV(staging);
    cursor = staging;
    pack_level(aTHX_ (AV *)SvRV(array), 0, rank, dims, type, truncate, esize, &cursor, path, &magic);

    if (bytes && host) {
        memcpy(INT2PTR(char *, SvUV(dst_ptr)), staging, bytes);
    }
    else if (bytes) {
        SET_CONTEXT(ctx);
        copy_h2d(aTHX_ (CUdeviceptr)SvUV(dst_ptr), staging, bytes, STREAM(stream));
    }

    dims_av = newAV();
    av_extend(dims_av, rank - 1);
    for (i = 0; i < rank; i++) {
        av_store(dims_av, i, newSVuv((UV)dims[i]));
    }
    RETVAL = newRV_noinc((SV *)dims_av);
}
OUTPUT:
    RETVAL

SV *
_read_array(SV *ctx, SV *src_ptr, UV limit, const char *type_name, AV *dims_av, SV *into, UV stream, int host)
CODE:
{
    size_t esize;
    elem_type type = lookup_elem_type(aTHX_ type_name, &esize);
    size_t dims[MAX_RANK];
    size_t path[MAX_RANK] = { 0 };
    int rank = (int)av_count(dims_av);
    size_t bytes;
    char *staging;
    const char *cursor;
    int i;

    if (rank < 1 || rank > MAX_RANK) {
        croak("dims must have 1 to %d sizes", MAX_RANK);
    }
    for (i = 0; i < rank; i++) {
        SV **v = av_fetch(dims_av, i, FALSE);
        dims[i] = v ? (size_t)SvUV(*v) : 0;
    }
    bytes = count_elems(aTHX_ dims, rank, esize);
    if (bytes > limit) {
        croak("Array of %" UVuf " bytes exceeds the buffer of %" UVuf " bytes", (UV)bytes, limit);
    }
    SvGETMAGIC(into);
    if (SvOK(into) && (!SvROK(into) || SvTYPE(SvRV(into)) != SVt_PVAV)) {
        croak("into must be an array reference");
    }
    if (SvOK(into)) {
        check_level(aTHX_ (AV *)SvRV(into), 0, rank, dims, path);
    }

    if (host) {
        staging = INT2PTR(char *, SvUV(src_ptr));
    }
    else {
        check_allocatable(aTHX_ bytes, "the data read");
        Newx(staging, bytes ? bytes : 1, char);
        SAVEFREEPV(staging);
        if (bytes) {
            SET_CONTEXT(ctx);
            copy_d2h(aTHX_ staging, (CUdeviceptr)SvUV(src_ptr), bytes, STREAM(stream));
        }
    }

    cursor = staging;
    if (SvOK(into)) {
        AV *target = (AV *)SvRV(into);

        /* Store magic on the elements may drop the caller's reference. */
        SvREFCNT_inc_simple_void_NN(target);
        SAVEFREESV(target);
        fill_level(aTHX_ target, 0, rank, dims, type, esize, &cursor, path);
        RETVAL = newRV_inc((SV *)target);
    }
    else {
        RETVAL = newRV_noinc((SV *)build_level(aTHX_ 0, rank, dims, type, esize, &cursor));
    }
}
OUTPUT:
    RETVAL

void
_free(SV *ctx, SV *dev_ptr)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuMemFree)((CUdeviceptr)SvUV(dev_ptr)), "MemFree");
}

void
_transfer_h2d(SV *ctx, SV *src, SV *dst_ptr, UV limit, UV stream)
CODE:
{
    STRLEN len;
    const char *buf = data_bytes(aTHX_ src, &len);

    check_bounds(aTHX_ len, limit);
    SET_CONTEXT(ctx);
    copy_h2d(aTHX_ (CUdeviceptr)SvUV(dst_ptr), buf, len, STREAM(stream));
}

void
_transfer_d2h(SV *ctx, SV *src_ptr, SV *dst, UV limit, UV stream)
CODE:
{
    STRLEN len;
    char *buf;

    if (!sv_utf8_downgrade(dst, TRUE)) {
        croak("Destination buffer must be a byte string");
    }
    buf = SvPV_force(dst, len);
    check_bounds(aTHX_ len, limit);

    SET_CONTEXT(ctx);
    copy_d2h(aTHX_ buf, (CUdeviceptr)SvUV(src_ptr), len, STREAM(stream));
    SvSETMAGIC(dst);
}

SV *
_read(SV *ctx, SV *src_ptr, UV size, UV stream)
CODE:
{
    /* Mortal until the copy succeeds, so that a croak does not leak it. */
    SV *buf = new_buffer(aTHX_ size);

    SET_CONTEXT(ctx);
    copy_d2h(aTHX_ SvPVX(buf), (CUdeviceptr)SvUV(src_ptr), (size_t)size, STREAM(stream));
    set_buffer_length(aTHX_ buf, size);

    RETVAL = SvREFCNT_inc_simple_NN(buf);
}
OUTPUT:
    RETVAL

SV *
_load_library(SV *ctx, const char *path)
CODE:
{
    CUlibrary library;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuLibraryLoadFromFile)(&library, path, NULL, NULL, 0, NULL, NULL, 0), "LibraryLoadFromFile");

    RETVAL = newSViv(PTR2IV(library));
}
OUTPUT:
    RETVAL

SV *
_load_library_data(SV *ctx, SV *image)
CODE:
{
    CUlibrary library;
    STRLEN len;
    /* PTX must be NUL-terminated; byte-string SVs always are. */
    const char *code = data_bytes(aTHX_ image, &len);

    /* A binary image (ELF cubin, fatbin) holds NUL bytes and carries its own
     * size. Text (PTX: whitespace, then a directive or a comment) ends at the
     * first one, which would silently drop the rest; NUL bytes at the end are
     * only terminators or padding. */
    if (len > 0) {
        STRLEN text = strlen(code), i, first = 0;
        while (first < text && (code[first] == ' ' || code[first] == '\t' || code[first] == '\r' || code[first] == '\n')) {
            first++;
        }
        if (first < text && (code[first] == '.' || code[first] == '/')) {
            for (i = text; i < len; i++) {
                if (code[i] != '\0') {
                    croak("The image is PTX text with a NUL byte at offset %" UVuf, (UV)text);
                }
            }
        }
    }

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuLibraryLoadData)(&library, code, NULL, NULL, 0, NULL, NULL, 0), "LibraryLoadData");

    RETVAL = newSViv(PTR2IV(library));
}
OUTPUT:
    RETVAL

void
_compute_capability(SV *ctx, int ordinal)
PPCODE:
{
    CUdevice dev;
    int major, minor;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuDeviceGet)(&dev, ordinal), "DeviceGet");
    CHECK_CU(CU(cuDeviceGetAttribute)(&major, CU_DEVICE_ATTRIBUTE_COMPUTE_CAPABILITY_MAJOR, dev), "DeviceGetAttribute");
    CHECK_CU(CU(cuDeviceGetAttribute)(&minor, CU_DEVICE_ATTRIBUTE_COMPUTE_CAPABILITY_MINOR, dev), "DeviceGetAttribute");

    EXTEND(SP, 2);
    mPUSHi(major);
    mPUSHi(minor);
}

void
_nvrtc_supported_archs()
PPCODE:
{
    int n, i;
    int *archs;

    CHECK_NVRTC(nvrtcGetNumSupportedArchs(&n), "GetNumSupportedArchs");
    Newx(archs, n ? n : 1, int);
    SAVEFREEPV(archs);
    CHECK_NVRTC(nvrtcGetSupportedArchs(archs), "GetSupportedArchs");

    EXTEND(SP, n);
    for (i = 0; i < n; i++) {
        mPUSHi(archs[i]);
    }
}

void
_compile(SV *source_sv, SV *name_sv, AV *options, AV *expressions)
PPCODE:
{
    const char *source = c_string(aTHX_ source_sv, "The source");
    const char *name = c_string(aTHX_ name_sv, "The name");
    nvrtcProgram prog;
    nvrtcResult res = NVRTC_SUCCESS;
    SSize_t nopts = av_count(options);
    SSize_t nexprs = av_count(expressions);
    const char **exprs;
    AV *lowered = (AV *)sv_2mortal((SV *)newAV());
    SSize_t i;
    const char **opts;
    size_t log_size = 0;
    size_t image_size = 0;
    SV *log;
    SV *image = NULL;
    const char *stage = "CompileProgram";

    /* Everything that can croak happens before or after the program exists. */
    Newxz(opts, nopts ? nopts : 1, const char *);
    SAVEFREEPV(opts);
    for (i = 0; i < nopts; i++) {
        SV **v = av_fetch(options, i, FALSE);
        opts[i] = v ? c_string(aTHX_ *v, "An option") : "";
    }
    Newxz(exprs, nexprs ? nexprs : 1, const char *);
    SAVEFREEPV(exprs);
    for (i = 0; i < nexprs; i++) {
        SV **v = av_fetch(expressions, i, FALSE);
        exprs[i] = v ? c_string(aTHX_ *v, "A name expression") : "";
    }
    log = new_buffer(aTHX_ 0);

    CHECK_NVRTC(nvrtcCreateProgram(&prog, source, name, 0, NULL, NULL), "CreateProgram");
    for (i = 0; i < nexprs && res == NVRTC_SUCCESS; i++) {
        stage = "AddNameExpression";
        res = nvrtcAddNameExpression(prog, exprs[i]);
    }
    if (res == NVRTC_SUCCESS) {
        stage = "CompileProgram";
        res = nvrtcCompileProgram(prog, (int)nopts, opts);
    }

    if (nvrtcGetProgramLogSize(prog, &log_size) == NVRTC_SUCCESS && log_size > 1) {
        SvGROW(log, log_size);
        if (nvrtcGetProgramLog(prog, SvPVX(log)) == NVRTC_SUCCESS) {
            set_buffer_length(aTHX_ log, log_size - 1);
        }
    }

    /* The lowered names belong to the program: copy them before it goes. */
    for (i = 0; i < nexprs && res == NVRTC_SUCCESS; i++) {
        const char *mangled;

        stage = "GetLoweredName";
        if ((res = nvrtcGetLoweredName(prog, exprs[i], &mangled)) == NVRTC_SUCCESS) {
            av_push(lowered, newSVpv(mangled, 0));
        }
    }

    if (res == NVRTC_SUCCESS) {
        /* A real architecture (sm_XY) yields a cubin; a virtual one (compute_XY)
         * only PTX, whose size includes the trailing NUL. */
        stage = "GetCUBINSize";
        res = nvrtcGetCUBINSize(prog, &image_size);
        if (res == NVRTC_SUCCESS && image_size > 0) {
            image = new_buffer(aTHX_ image_size);
            stage = "GetCUBIN";
            res = nvrtcGetCUBIN(prog, SvPVX(image));
        }
        else if (res == NVRTC_SUCCESS) {
            stage = "GetPTXSize";
            if ((res = nvrtcGetPTXSize(prog, &image_size)) == NVRTC_SUCCESS) {
                if (image_size > 1) {
                    image = new_buffer(aTHX_ image_size);
                    stage = "GetPTX";
                    res = nvrtcGetPTX(prog, SvPVX(image));
                    image_size--; /* without the terminating NUL */
                }
                else {
                    /* Options such as -dlto produce LTO IR, which is neither. */
                    image_size = 0;
                }
            }
        }
    }
    nvrtcDestroyProgram(&prog);

    if (res != NVRTC_SUCCESS) {
        throw_error(aTHX_ "NVRTC", stage, (int)res, nvrtcGetErrorString(res), NULL, log);
    }
    if (!image || image_size == 0) {
        throw_error(aTHX_ "NVRTC", "GetCUBIN", (int)NVRTC_ERROR_INVALID_OPTION,
                    nvrtcGetErrorString(NVRTC_ERROR_INVALID_OPTION),
                    "the compilation produced neither a cubin nor PTX (options such as -dlto produce LTO IR, which "
                    "compile does not return)",
                    log);
    }
    set_buffer_length(aTHX_ image, image_size);

    EXTEND(SP, 3);
    PUSHs(image);
    PUSHs(log);
    mPUSHs(newRV_inc((SV *)lowered));
}

void
_unload_library(SV *ctx, SV *library)
CODE:
{
    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuLibraryUnload)(INT2PTR(CUlibrary, SvIV(library))), "LibraryUnload");
}

SV *
_get_function(SV *ctx, SV *library, const char *name)
CODE:
{
    CUkernel kernel;
    CUfunction func;

    SET_CONTEXT(ctx);
    CHECK_CU(CU(cuLibraryGetKernel)(&kernel, INT2PTR(CUlibrary, SvIV(library)), name), "LibraryGetKernel");
    CHECK_CU(CU(cuKernelGetFunction)(&func, kernel), "KernelGetFunction");

    RETVAL = newSViv(PTR2IV(func));
}
OUTPUT:
    RETVAL

SV *
_param_sizes(SV *ctx, SV *function)
CODE:
{
    AV *sizes;
    size_t i;

    SET_CONTEXT(ctx);
    if (!p_func_get_param_info) {
        XSRETURN_UNDEF;
    }
    sizes = (AV *)sv_2mortal((SV *)newAV());
    for (i = 0;; i++) {
        size_t offset, size;
        CUresult err = p_func_get_param_info(INT2PTR(CUfunction, SvIV(function)), i, &offset, &size);

        if (err == CUDA_ERROR_INVALID_VALUE) {
            break; /* past the last parameter */
        }
        if (err != CUDA_SUCCESS) {
            XSRETURN_UNDEF; /* the check is optional: launch unchecked */
        }
        av_push(sizes, newSVuv((UV)size));
    }
    /* INVALID_VALUE at index 0 may also be a failure; extra arguments to a
     * kernel without parameters are harmless anyway. */
    if (av_count(sizes) == 0) {
        XSRETURN_UNDEF;
    }
    RETVAL = newRV_inc((SV *)sizes);
}
OUTPUT:
    RETVAL

void
_launch(SV *ctx, SV *function, AV *args, AV *config, UV stream, int cooperative)
CODE:
{
    void **params;
    unsigned int cnf[LAUNCH_CONFIG_SIZE] = { 1, 1, 1, 1, 1, 1, 0 };
    SSize_t nargs = av_count(args);
    SSize_t ncnf = av_count(config);
    SSize_t i;

    if (ncnf > LAUNCH_CONFIG_SIZE) {
        croak("Too many launch config values (%d > %d)", (int)ncnf, LAUNCH_CONFIG_SIZE);
    }
    for (i = 0; i < ncnf; i++) {
        SV **v = av_fetch(config, i, FALSE);
        if (v) {
            cnf[i] = (unsigned int)SvUV(*v);
        }
    }

    /* Each element of args is a kernel argument already packed into its
     * native byte representation; cuLaunchKernel copies them at launch time.
     * The array is freed when the caller's scope ends. */
    Newxz(params, nargs ? nargs : 1, void *);
    SAVEFREEPV(params);
    for (i = 0; i < nargs; i++) {
        SV **v = av_fetch(args, i, FALSE);
        if (!v) {
            croak("Kernel argument %d is undefined", (int)i);
        }
        params[i] = SvPVbyte_nolen(*v);
    }

    /* Launched without waiting, on the given stream or (0) the legacy
     * default stream: later work on it orders itself after the kernel. */
    SET_CONTEXT(ctx);
    if (cooperative) {
        CHECK_CU(CU(cuLaunchCooperativeKernel)(INT2PTR(CUfunction, SvIV(function)),
                                               cnf[0], cnf[1], cnf[2], cnf[3], cnf[4], cnf[5], cnf[6],
                                               STREAM(stream), params), "LaunchCooperativeKernel");
    }
    else {
        CHECK_CU(CU(cuLaunchKernel)(INT2PTR(CUfunction, SvIV(function)),
                                    cnf[0], cnf[1], cnf[2], cnf[3], cnf[4], cnf[5], cnf[6],
                                    STREAM(stream), params, NULL), "LaunchKernel");
    }
}
