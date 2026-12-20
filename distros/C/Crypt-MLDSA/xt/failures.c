#undef NDEBUG
#include <assert.h>
#include <string.h>

static int fail_alloc;
#define MLD_CONFIG_CUSTOM_ALLOC_FREE
#define MLD_CUSTOM_ALLOC(v, T, n, ctx) \
    MLD_ALIGN T storage_##v[n]; \
    T *v = fail_alloc ? NULL : storage_##v
#define MLD_CUSTOM_FREE(v, T, n, ctx) ((void)0)
#define MLD_ALLOW_NONCOMPLIANT_SIGNING_BOUND
#define MLD_CONFIG_MAX_SIGNING_ATTEMPTS 1
#include "../src/perl_mldsa_adapter.c"

int main(void)
{
    uint8_t seed[32] = {0}, sig[4627], zero[4627] = {0};
    pm_bytes rnd = {seed, sizeof(seed)}, empty = {seed, 0}, short_rnd = {seed, 31};
    for (int i = 0; i < PM_COUNT; i++) {
        pm_key *sk, *pk;
        size_t n = suites[i].sig;
        pm_bytes signature = {sig, n};
        int valid = 1, success = 0, exhausted = 0;
        fail_alloc = 1;
        assert(pm_create(&sk, i, 1, rnd) == MLD_ERR_OUT_OF_MEMORY && !sk);
        fail_alloc = 0;
        assert(!pm_create(&sk, i, 1, rnd));
        assert(!pm_create(&pk, i, 0, pm_public(sk)));
        fail_alloc = 1;
        assert(pm_verify(pk, (pm_bytes){zero, n}, empty, empty, &valid) == MLD_ERR_OUT_OF_MEMORY);
        assert(!valid);
        fail_alloc = 0;
        assert(pm_sign(sk, sig, n, empty, empty, short_rnd) == MLD_ERR_RNG_FAIL);
        for (int j = 0; j < 256 && !(success && exhausted); j++) {
            uint8_t m = j;
            memset(sig, 0xff, n);
            pm_bytes msg = {&m, 1};
            int rc = pm_sign(sk, sig, n, msg, empty, rnd);
            if (rc == MLD_ERR_SIGN_ATTEMPTS_EXHAUSTED) {
                assert(!memcmp(sig, zero, n));
                exhausted = 1;
            } else {
                assert(!rc && !pm_verify(pk, signature, msg, empty, &valid) && valid);
                success = exhausted;
            }
        }
        assert(success && exhausted);
        pm_free(sk);
        pm_free(pk);
    }
}
