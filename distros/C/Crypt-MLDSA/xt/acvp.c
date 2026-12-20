#include <stdio.h>
#include "../src/perl_mldsa_adapter.c"
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

static void read_bytes(uint8_t *p, size_t n)
{
    if (fread(p, 1, n, stdin) != n) exit(2);
}

#define INTERNAL(n) \
    case PM_##n: \
        if (verify) return Crypt_MLDSA##n##_verify_internal( \
            sig, msg, len, NULL, 0, pk, mu, NULL); \
        return Crypt_MLDSA##n##_signature_internal( \
            sig, msg, len, NULL, 0, rnd, sk, mu, NULL)

static int internal(int set, int verify, int mu, uint8_t *sig, uint8_t *msg,
                    size_t len, uint8_t *pk, uint8_t *sk, uint8_t *rnd)
{
    switch (set) {
        INTERNAL(44);
        INTERNAL(65);
        INTERNAL(87);
        default: exit(2);
    }
}

int main(int argc, char **argv)
{
    if (argc != 2) return 2;
#ifdef PM_NATIVE
    if (!strcmp(argv[1], "portable C")) accelerated = sha3 = 0;
    if (!strcmp(argv[1], "NEON")) sha3 = 0;
    if (strcmp(argv[1], pm_implementation())) return 2;
    _Alignas(32) int32_t poly[256] = {0};
    _Alignas(32) uint64_t state[4 * 25] = {0};
    if ((mld_ntt_native(poly) == 0) != accelerated) return 2;
    uint64_t reference[25] = {0};
    mld_keccakf1600_permute_c(reference);
#if defined(__APPLE__) && defined(__ARM_FEATURE_SHA3)
    uint64_t single[25] = {0};
    if ((mld_keccak_f1600_x1_native(single) == 0) != sha3) return 2;
    if (sha3 && memcmp(single, reference, sizeof(reference))) return 1;
    int batched = sha3;
#else
    int batched = accelerated;
#endif
    if ((mld_keccak_f1600_x4_native(state) == 0) != batched) return 2;
    for (int i = 0; batched && i < 4; i++)
        if (memcmp(state + i * 25, reference, sizeof(reference))) return 1;
#endif
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    uint8_t pk[2592], sk[4896], seed[32], sig[4627], rnd[32], ctx[255];
    uint8_t msg[65536], expected[4896];
    unsigned set, mode, format, len, cl;
    while (scanf("%u %u %u %u %u", &set, &mode, &format, &len, &cl) == 5) {
        if (getchar() != '\n' || set >= PM_COUNT || len > sizeof(msg) ||
            cl > sizeof(ctx) || mode > 3 || format > 2) return 2;
        if ((!mode && format) || (mode == 3 && len != MLDSA_CRHBYTES)) return 2;
        const pm_suite *s = &suites[set];
        int verify = format == 2;
        if (verify) {
            read_bytes(pk, s->pk);
        } else if (format == 1) {
            read_bytes(sk, s->sk);
        } else {
            read_bytes(seed, sizeof(seed));
            if (s->derive(pk, sk, seed, NULL)) return 2;
        }
        if (mode == 0) {
            read_bytes(expected, s->pk);
            if (memcmp(expected, pk, s->pk)) return 1;
            read_bytes(expected, s->sk);
            if (memcmp(expected, sk, s->sk)) return 1;
        } else {
            read_bytes(msg, len);
            read_bytes(ctx, cl);
            read_bytes(verify ? sig : expected, s->sig);
            if (!verify) read_bytes(rnd, sizeof(rnd));
            pm_bytes source = { rnd, sizeof(rnd) };
            int rc;
            if (mode != 1)
                rc = internal(set, verify, mode == 3, sig, msg, len, pk, sk, rnd);
            else if (verify)
                rc = s->verify(sig, msg, len, ctx, cl, pk, NULL);
            else
                rc = s->sign(sig, msg, len, ctx, cl, sk, &source);
            if (verify) {
                int expected_valid = getchar();
                if (expected_valid != 0 && expected_valid != 1) return 2;
                if (rc != (expected_valid ? 0 : MLD_ERR_INVALID_SIGNATURE)) return 1;
            } else if (rc || memcmp(sig, expected, s->sig)) return 1;
        }
        puts("ok");
        fflush(stdout);
    }
    return feof(stdin) ? 0 : 2;
}
