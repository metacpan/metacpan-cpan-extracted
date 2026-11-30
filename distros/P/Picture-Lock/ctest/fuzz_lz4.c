/* fuzz_lz4.c - the LZ4 block decoder, handed a block nobody made.
 *
 * The first three bytes of an input are the length the block is said to
 * decode to, and the rest is the block. The output is memory of exactly
 * that length, so a byte written past it is seen. A block that decodes is
 * held to three rules: the sieve had not ruled it out, the encoder packs
 * what it decoded to and the decoder gives that back, and a second decode
 * of the same block is the same bytes. */
#include "fuzz.h"

#include "piclock/lz4.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    size_t out_len = (size_t)fuzz_byte(data, size, 0) | ((size_t)fuzz_byte(data, size, 1) << 8)
                   | ((size_t)(fuzz_byte(data, size, 2) & 0x0F) << 16);
    const uint8_t *block = size > 3 ? data + 3 : data + size;
    size_t len = size > 3 ? size - 3 : 0, packed_len, bound;
    uint8_t *out, *again, *packed;
    int plausible, code;

    /* The codec wipes what it worked in, and the wipe is the primitives'. */
    fuzz_ready();
    plausible = piclock_lz4_plausible(len, out_len);
    out = (uint8_t *)malloc(out_len ? out_len : 1);
    if (!out)
        return 0;
    code = piclock_lz4_decompress(block, len, out, out_len);
    if (code == PICLOCK_OK) {
        if (!plausible)
            fuzz_broken("a block that decodes was ruled out by the sieve");
        again = (uint8_t *)malloc(out_len ? out_len : 1);
        bound = piclock_lz4_bound(out_len);
        packed = (uint8_t *)malloc(bound ? bound : 1);
        if (again && packed) {
            if (piclock_lz4_decompress(block, len, again, out_len) != PICLOCK_OK || memcmp(out, again, out_len) != 0)
                fuzz_broken("the same block decoded twice is not the same bytes");
            packed_len = piclock_lz4_compress(out, out_len, packed, bound);
            if (!packed_len || piclock_lz4_decompress(packed, packed_len, again, out_len) != PICLOCK_OK
                || memcmp(out, again, out_len) != 0)
                fuzz_broken("what a block decoded to does not come back from the encoder and the decoder");
        }
        free(again);
        free(packed);
    } else if (code != PICLOCK_E_DAMAGED) {
        fuzz_broken("the decoder answered something other than done or damaged");
    }
    free(out);
    return 0;
}

#ifndef FUZZ_ENGINE

static void fuzz_seeds(void (*emit)(const uint8_t *bytes, size_t len))
{
    static const char *const texts[] = {
        "", "a", "hello hello hello hello hello hello hello hello",
        "the quick brown fox jumps over the lazy dog, and the quick brown fox jumps over the lazy dog again"
    };
    uint8_t in[70000], out[3 + 80000];
    size_t i, len, packed;

    for (i = 0; i < sizeof texts / sizeof texts[0]; i++) {
        len = strlen(texts[i]);
        packed = piclock_lz4_compress((const uint8_t *)texts[i], len, out + 3, sizeof out - 3);
        out[0] = (uint8_t)len;
        out[1] = (uint8_t)(len >> 8);
        out[2] = (uint8_t)(len >> 16);
        emit(out, 3 + packed);
    }
    for (i = 0; i < sizeof in; i++)
        in[i] = (uint8_t)((i * 31 + (i >> 5)) % 7 ? 'a' + i % 3 : i);
    packed = piclock_lz4_compress(in, sizeof in, out + 3, sizeof out - 3);
    out[0] = (uint8_t)sizeof in;
    out[1] = (uint8_t)(sizeof in >> 8);
    out[2] = (uint8_t)(sizeof in >> 16);
    emit(out, 3 + packed);
}

#endif
