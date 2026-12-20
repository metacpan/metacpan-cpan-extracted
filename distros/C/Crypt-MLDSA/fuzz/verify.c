#include "../src/perl_mldsa_adapter.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    if (size < 2) return 0;
    enum pm_set set = data[0] % PM_COUNT;
    size_t n = pm_public_size(set);
    size_t cl = data[1];
    data += 2;
    size -= 2;
    pm_key *key;
    pm_bytes raw = {data, size < n ? size : n};
    if (pm_create(&key, set, 0, raw)) return 0;
    data += n;
    size -= n;
    if (cl <= size) {
        int valid;
        pm_bytes sig = {data + cl, size - cl}, msg = {data, 0}, ctx = {data, cl};
        pm_verify(key, sig, msg, ctx, &valid);
    }
    pm_free(key);
    return 0;
}
