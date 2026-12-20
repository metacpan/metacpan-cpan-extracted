#define MLD_CONFIG_NAMESPACE_PREFIX Crypt_MLDSA
#define MLD_CONFIG_MULTILEVEL_WITH_SHARED
#define MLD_CONFIG_PARAMETER_SET 44

#ifdef PM_NATIVE
#define MLD_CONFIG_USE_NATIVE_BACKEND_ARITH
#define MLD_CONFIG_USE_NATIVE_BACKEND_FIPS202
#define MLD_CONFIG_CUSTOM_CAPABILITY_FUNC
#include "src/sys.h"

#if defined(MLD_SYS_X86_64)
#define MLD_SYS_X86_64_AVX2
#define PM_CAP MLD_SYS_CAP_X86_64_AVX2
#define PM_BACKEND "AVX2"
#elif defined(MLD_SYS_AARCH64_NEON)
#if !defined(__APPLE__) || !defined(__ARM_FEATURE_SHA3)
#define MLD_CONFIG_FIPS202_BACKEND_FILE "fips202/native/aarch64/x4_v8a_scalar.h"
#endif
#define PM_CAP MLD_SYS_CAP_AARCH64_NEON
#define PM_BACKEND "NEON"
#else
#error Unsupported native backend
#endif

#ifndef __ASSEMBLER__
#if defined(MLD_SYS_AARCH64) && defined(__linux__)
#include <sys/auxv.h>
#include <asm/hwcap.h>
#elif defined(MLD_SYS_AARCH64) && defined(__APPLE__)
#include <stddef.h>
#include <sys/sysctl.h>

static int has_feature(const char *name)
{
    int value = 0;
    size_t size = sizeof(value);
    return sysctlbyname(name, &value, &size, NULL, 0) == 0 && value;
}
#endif

static int accelerated, sha3;

__attribute__((constructor))
static void detect_cpu(void)
{
#if defined(MLD_SYS_X86_64)
    __builtin_cpu_init();
    accelerated = __builtin_cpu_supports("avx2") && __builtin_cpu_supports("popcnt");
#elif defined(__linux__)
    accelerated = (getauxval(AT_HWCAP) & HWCAP_ASIMD) != 0;
#elif defined(__APPLE__)
    accelerated = has_feature("hw.optional.neon");
#ifdef __ARM_FEATURE_SHA3
    sha3 = accelerated && (has_feature("hw.optional.arm.FEAT_SHA3") ||
                           has_feature("hw.optional.armv8_2_sha3"));
#endif
#endif
}

static inline int mld_sys_check_capability(mld_sys_cap cap)
{
    if (cap == MLD_SYS_CAP_AARCH64_SHA3) return sha3;
    return cap == PM_CAP && accelerated;
}
#endif
#endif
