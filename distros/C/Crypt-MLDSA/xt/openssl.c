#include <stdio.h>
#include <openssl/opensslv.h>

#if OPENSSL_VERSION_NUMBER < 0x30500000L
#error OpenSSL 3.5 or later is required for ML-DSA interoperability tests
#else
#include <openssl/core_names.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

int main(int argc, char **argv)
{
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    unsigned char seed[32], len[2], msg[255], ctx[255], pub[2592], sig[4627];
    if (argc != 2 || fread(seed, 1, sizeof(seed), stdin) != sizeof(seed) ||
        fread(len, 1, 2, stdin) != 2 || fread(msg, 1, len[0], stdin) != len[0] ||
        fread(ctx, 1, len[1], stdin) != len[1]) return 2;
    size_t input_len = fread(sig, 1, sizeof(sig), stdin);
    if (getchar() != EOF || ferror(stdin)) return 2;

    OSSL_PARAM key_params[] = {
        OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_ML_DSA_SEED, seed, sizeof(seed)),
        OSSL_PARAM_END
    };
    OSSL_PARAM params[] = {
        OSSL_PARAM_octet_string(OSSL_SIGNATURE_PARAM_CONTEXT_STRING, ctx, len[1]),
        OSSL_PARAM_END
    };
    EVP_PKEY_CTX *pctx = EVP_PKEY_CTX_new_from_name(NULL, argv[1], NULL);
    EVP_PKEY *key = NULL;
    EVP_MD_CTX *md = EVP_MD_CTX_new();
    size_t pklen = sizeof(pub), siglen = sizeof(sig);
    int ok = pctx && md && EVP_PKEY_fromdata_init(pctx) == 1 &&
        EVP_PKEY_fromdata(pctx, &key, EVP_PKEY_KEYPAIR, key_params) == 1 &&
        EVP_PKEY_get_raw_public_key(key, pub, &pklen) == 1 &&
        EVP_DigestVerifyInit_ex(md, NULL, NULL, NULL, NULL, key, params) == 1 &&
        EVP_DigestVerify(md, sig, input_len, msg, len[0]) == 1 &&
        EVP_DigestSignInit_ex(md, NULL, NULL, NULL, NULL, key, params) == 1 &&
        EVP_DigestSign(md, sig, &siglen, msg, len[0]) == 1;
    EVP_MD_CTX_free(md);
    EVP_PKEY_free(key);
    EVP_PKEY_CTX_free(pctx);
    if (!ok) {
        ERR_print_errors_fp(stderr);
        return 1;
    }
    return fwrite(pub, 1, pklen, stdout) != pklen || fwrite(sig, 1, siglen, stdout) != siglen;
}
#endif
