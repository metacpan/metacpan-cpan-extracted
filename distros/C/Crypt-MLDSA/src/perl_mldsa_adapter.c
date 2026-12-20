#include <stdlib.h>
#include <string.h>
#include "perl_mldsa_adapter.h"

/* Each signature consumes one pre-fetched Crypt::SysRandom response. */
static int pm_randombytes(pm_bytes *source, uint8_t *out, size_t length)
{
    if (!source || !source->data || length != source->len)
        return -1;
    memcpy(out, source->data, length);
    source->data = NULL;
    return 0;
}

#include "backend.h"
#define MLD_CONFIG_INTERNAL_API_QUALIFIER static
#define MLD_CONFIG_EXTERNAL_API_QUALIFIER static
#define MLD_CONFIG_REDUCE_RAM
#define MLD_CONFIG_CONTEXT_PARAMETER
#define MLD_CONFIG_CONTEXT_PARAMETER_TYPE pm_bytes *
#define MLD_CONFIG_CUSTOM_RANDOMBYTES
/* In v2.1.0 the per-operation context argument is named context. */
#define mld_randombytes(out, len) pm_randombytes(context, out, len)

/* Keep Clang from emitting SHA-3 instructions outside the guarded assembly. */
#if defined(__APPLE__) && defined(__ARM_FEATURE_SHA3) && defined(__clang__)
#pragma clang attribute push(__attribute__((target("no-sha3"))), apply_to = function)
#endif

#define MLD_CONFIG_MONOBUILD_KEEP_SHARED_HEADERS
#include "mldsa_native.c"
#undef MLD_CONFIG_PARAMETER_SET
#undef MLD_CONFIG_MULTILEVEL_WITH_SHARED

#define MLD_CONFIG_MULTILEVEL_NO_SHARED
#define MLD_CONFIG_PARAMETER_SET 65
#include "mldsa_native.c"
#undef MLD_CONFIG_PARAMETER_SET
#undef MLD_CONFIG_MONOBUILD_KEEP_SHARED_HEADERS

#define MLD_CONFIG_PARAMETER_SET 87
#include "mldsa_native.c"

#if defined(__APPLE__) && defined(__ARM_FEATURE_SHA3) && defined(__clang__)
#pragma clang attribute pop
#endif

#define MLD_CONFIG_CONSTANTS_ONLY
#include "mldsa_native.h"

#ifdef PM_NATIVE
const char *pm_implementation(void)
{
    if (sha3) return "NEON+SHA3";
    return accelerated ? PM_BACKEND : "portable C";
}
#endif

typedef struct {
    size_t pk, sk, sig;
    int (*derive)(uint8_t *, uint8_t *, const uint8_t *, pm_bytes *);
    int (*sign)(uint8_t *, const uint8_t *, size_t, const uint8_t *, size_t,
                const uint8_t *, pm_bytes *);
    int (*verify)(const uint8_t *, const uint8_t *, size_t, const uint8_t *,
                  size_t, const uint8_t *, pm_bytes *);
} pm_suite;

#define SUITE(n) { MLDSA##n##_PUBLICKEYBYTES, MLDSA##n##_SECRETKEYBYTES, \
    MLDSA##n##_BYTES, Crypt_MLDSA##n##_keypair_internal, \
    Crypt_MLDSA##n##_signature, Crypt_MLDSA##n##_verify }
static const pm_suite suites[PM_COUNT] = { SUITE(44), SUITE(65), SUITE(87) };

#define CHECK_SIZES(n,p,s,b) typedef char check_##n[ \
    MLDSA##n##_PUBLICKEYBYTES == p && MLDSA##n##_SECRETKEYBYTES == s && \
    MLDSA##n##_BYTES == b && MLDSA_SEEDBYTES == PM_SEED && \
    MLDSA_RNDBYTES == PM_SEED ? 1 : -1 ]
CHECK_SIZES(44, 1312, 2560, 2420);
CHECK_SIZES(65, 1952, 4032, 3309);
CHECK_SIZES(87, 2592, 4896, 4627);

/* Bytes are pk || (seed || expanded sk) for private keys, pk otherwise. */
struct pm_key {
    const pm_suite *suite;
    size_t allocation;
    uint8_t *seed;
    uint8_t bytes[];
};

void pm_wipe(void *p, size_t n)
{
    volatile uint8_t *v = p;
    while (n--) *v++ = 0;
}

void pm_free(pm_key *key)
{
    if (key) {
        pm_wipe(key, key->allocation);
        free(key);
    }
}

size_t pm_public_size(enum pm_set n)
{
    return (unsigned)n < PM_COUNT ? suites[n].pk : 0;
}
size_t pm_signature_size(const pm_key *k) { return k->suite->sig; }
enum pm_set pm_parameter_set(const pm_key *k) { return (enum pm_set)(k->suite - suites); }
pm_bytes pm_public(const pm_key *k) { return (pm_bytes){ k->bytes, k->suite->pk }; }
const uint8_t *pm_seed(const pm_key *k) { return k->seed; }

int pm_create(pm_key **result, enum pm_set n, int secret, pm_bytes input)
{
    const pm_suite *s;
    size_t size;
    pm_key *k;
    int rc;
    *result = NULL;
    if ((unsigned)n >= PM_COUNT || !input.data) return MLD_ERR_INVALID_ARG;
    s = &suites[n];
    if (input.len != (secret ? PM_SEED : s->pk)) return MLD_ERR_INVALID_ARG;
    size = sizeof(*k) + s->pk + (secret ? PM_SEED + s->sk : 0);
    k = calloc(1, size);
    if (!k) return MLD_ERR_OUT_OF_MEMORY;
    k->allocation = size;
    k->suite = s;
    if (secret) {
        k->seed = k->bytes + s->pk;
        memcpy(k->seed, input.data, PM_SEED);
        rc = s->derive(k->bytes, k->seed + PM_SEED, k->seed, NULL);
        if (rc) {
            pm_free(k);
            return rc;
        }
    } else {
        memcpy(k->bytes, input.data, input.len);
    }
    *result = k;
    return 0;
}

int pm_sign(const pm_key *k, uint8_t *sig, size_t len,
            pm_bytes msg, pm_bytes ctx, pm_bytes rnd)
{
    if (!k->seed || len != k->suite->sig || ctx.len > 255)
        return MLD_ERR_INVALID_ARG;
    int rc = k->suite->sign(sig, msg.data, msg.len, ctx.data, ctx.len,
                            k->seed + PM_SEED, &rnd);
    if (!rc && rnd.data) rc = MLD_ERR_RNG_FAIL;
    if (rc) pm_wipe(sig, len);
    return rc;
}

int pm_verify(const pm_key *k, pm_bytes sig, pm_bytes msg, pm_bytes ctx, int *valid)
{
    *valid = 0;
    if (k->seed || ctx.len > 255) return MLD_ERR_INVALID_ARG;
    if (sig.len != k->suite->sig) return 0;
    int rc = k->suite->verify(sig.data, msg.data, msg.len, ctx.data, ctx.len,
                              k->bytes, NULL);
    if (rc == MLD_ERR_INVALID_SIGNATURE) return 0;
    *valid = rc == 0;
    return rc;
}

const char *pm_error(int rc)
{
    switch (rc) {
    case MLD_ERR_INVALID_ARG: return "invalid argument";
    case MLD_ERR_RNG_FAIL: return "randomness failure";
    case MLD_ERR_OUT_OF_MEMORY: return "allocation failure";
    case MLD_ERR_SIGN_ATTEMPTS_EXHAUSTED: return "signing attempts exhausted";
    case MLD_ERR_PCT_FAIL: return "consistency test failed";
    default: return "backend failure";
    }
}
