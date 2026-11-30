#include "symprim/symprim.h"
#include "symprim/blake2b.h"
#include "symprim/wipe.h"

#include <string.h>

static const uint64_t iv[8] = {
    UINT64_C(0x6a09e667f3bcc908), UINT64_C(0xbb67ae8584caa73b),
    UINT64_C(0x3c6ef372fe94f82b), UINT64_C(0xa54ff53a5f1d36f1),
    UINT64_C(0x510e527fade682d1), UINT64_C(0x9b05688c2b3e6c1f),
    UINT64_C(0x1f83d9abfb41bd6b), UINT64_C(0x5be0cd19137e2179)
};

static const uint8_t sigma[12][16] = {
    {  0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15 },
    { 14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3 },
    { 11,  8, 12,  0,  5,  2, 15, 13, 10, 14,  3,  6,  7,  1,  9,  4 },
    {  7,  9,  3,  1, 13, 12, 11, 14,  2,  6,  5, 10,  4,  0, 15,  8 },
    {  9,  0,  5,  7,  2,  4, 10, 15, 14,  1, 11, 12,  6,  8,  3, 13 },
    {  2, 12,  6, 10,  0, 11,  8,  3,  4, 13,  7,  5, 15, 14,  1,  9 },
    { 12,  5,  1, 15, 14, 13,  4, 10,  0,  7,  6,  3,  9,  2,  8, 11 },
    { 13, 11,  7, 14, 12,  1,  3,  9,  5,  0, 15,  4,  8,  6,  2, 10 },
    {  6, 15, 14,  9, 11,  3,  0,  8, 12,  2, 13,  7,  1,  4, 10,  5 },
    { 10,  2,  8,  4,  7,  6,  1,  5, 15, 11,  9, 14,  3, 12, 13,  0 },
    {  0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15 },
    { 14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3 }
};

/* A byte at a time, so the answer is the same whatever the machine's byte
 * order or alignment rules. */
static uint64_t load64(const uint8_t *p)
{
    return  (uint64_t)p[0]        | ((uint64_t)p[1] << 8)
         | ((uint64_t)p[2] << 16) | ((uint64_t)p[3] << 24)
         | ((uint64_t)p[4] << 32) | ((uint64_t)p[5] << 40)
         | ((uint64_t)p[6] << 48) | ((uint64_t)p[7] << 56);
}

static void store64(uint8_t *p, uint64_t v)
{
    int i;
    for (i = 0; i < 8; i++)
        p[i] = (uint8_t)(v >> (8 * i));
}

static void store32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

#define ROTR(x, n) (((x) >> (n)) | ((x) << (64 - (n))))

#define G(a, b, c, d, x, y)            \
    do {                               \
        a = a + b + (x);               \
        d = ROTR(d ^ a, 32);           \
        c = c + d;                     \
        b = ROTR(b ^ c, 24);           \
        a = a + b + (y);               \
        d = ROTR(d ^ a, 16);           \
        c = c + d;                     \
        b = ROTR(b ^ c, 63);           \
    } while (0)

static void compress(symprim_blake2b_state *s, const uint8_t *block, int last)
{
    uint64_t m[16], v[16];
    int i, round;

    for (i = 0; i < 16; i++)
        m[i] = load64(block + 8 * i);
    for (i = 0; i < 8; i++) {
        v[i]     = s->h[i];
        v[i + 8] = iv[i];
    }
    v[12] ^= s->t[0];
    v[13] ^= s->t[1];
    if (last)
        v[14] = ~v[14];

    for (round = 0; round < 12; round++) {
        const uint8_t *g = sigma[round];
        G(v[0], v[4], v[8],  v[12], m[g[0]],  m[g[1]]);
        G(v[1], v[5], v[9],  v[13], m[g[2]],  m[g[3]]);
        G(v[2], v[6], v[10], v[14], m[g[4]],  m[g[5]]);
        G(v[3], v[7], v[11], v[15], m[g[6]],  m[g[7]]);
        G(v[0], v[5], v[10], v[15], m[g[8]],  m[g[9]]);
        G(v[1], v[6], v[11], v[12], m[g[10]], m[g[11]]);
        G(v[2], v[7], v[8],  v[13], m[g[12]], m[g[13]]);
        G(v[3], v[4], v[9],  v[14], m[g[14]], m[g[15]]);
    }

    for (i = 0; i < 8; i++)
        s->h[i] ^= v[i] ^ v[i + 8];
    symprim_wipe(m, sizeof m);
    symprim_wipe(v, sizeof v);
}

/* The counter is 128 bits of bytes hashed so far. */
static void count(symprim_blake2b_state *s, uint64_t bytes)
{
    s->t[0] += bytes;
    if (s->t[0] < bytes)
        s->t[1]++;
}

int symprim_blake2b_init(symprim_blake2b_state *s, size_t outlen,
                         const void *key, size_t keylen,
                         const uint8_t *salt, const uint8_t *personal)
{
    uint8_t param[64];
    int i;

    if (!s || outlen < 1 || outlen > SYMPRIM_BLAKE2B_MAX
        || keylen > SYMPRIM_BLAKE2B_KEY_MAX || (keylen && !key))
        return SYMPRIM_E_ARGUMENT;

    memset(param, 0, sizeof param);
    param[0] = (uint8_t)outlen;
    param[1] = (uint8_t)keylen;
    param[2] = 1;
    param[3] = 1;
    if (salt)
        memcpy(param + 32, salt, SYMPRIM_BLAKE2B_SALT);
    if (personal)
        memcpy(param + 48, personal, SYMPRIM_BLAKE2B_PERSONAL);

    for (i = 0; i < 8; i++)
        s->h[i] = iv[i] ^ load64(param + 8 * i);
    s->t[0] = 0;
    s->t[1] = 0;
    s->buflen = 0;
    s->outlen = outlen;
    memset(s->buf, 0, sizeof s->buf);

    /* A key is one whole block of input, zero padded. No key is no block. */
    if (keylen) {
        memcpy(s->buf, key, keylen);
        s->buflen = SYMPRIM_BLAKE2B_BLOCK;
    }
    return SYMPRIM_OK;
}

/* A full buffer is held back, not compressed, until more input arrives: the
 * last block is compressed by final with the last flag, and a message of
 * exactly one block is that last block. */
void symprim_blake2b_update(symprim_blake2b_state *s, const void *in, size_t len)
{
    const uint8_t *p = (const uint8_t *)in;
    size_t room;

    if (!len)
        return;
    room = SYMPRIM_BLAKE2B_BLOCK - s->buflen;
    if (len > room) {
        memcpy(s->buf + s->buflen, p, room);
        count(s, SYMPRIM_BLAKE2B_BLOCK);
        compress(s, s->buf, 0);
        s->buflen = 0;
        p += room;
        len -= room;
        while (len > SYMPRIM_BLAKE2B_BLOCK) {
            count(s, SYMPRIM_BLAKE2B_BLOCK);
            compress(s, p, 0);
            p += SYMPRIM_BLAKE2B_BLOCK;
            len -= SYMPRIM_BLAKE2B_BLOCK;
        }
    }
    memcpy(s->buf + s->buflen, p, len);
    s->buflen += len;
}

void symprim_blake2b_final(symprim_blake2b_state *s, void *out)
{
    uint8_t full[SYMPRIM_BLAKE2B_MAX];
    int i;

    count(s, s->buflen);
    memset(s->buf + s->buflen, 0, SYMPRIM_BLAKE2B_BLOCK - s->buflen);
    compress(s, s->buf, 1);
    for (i = 0; i < 8; i++)
        store64(full + 8 * i, s->h[i]);
    memcpy(out, full, s->outlen);
    symprim_wipe(full, sizeof full);
    symprim_wipe(s, sizeof *s);
}

int symprim_blake2b(void *out, size_t outlen, const void *in, size_t len,
                    const void *key, size_t keylen)
{
    symprim_blake2b_state s;
    int code = symprim_blake2b_init(&s, outlen, key, keylen, NULL, NULL);

    if (code != SYMPRIM_OK)
        return code;
    symprim_blake2b_update(&s, in, len);
    symprim_blake2b_final(&s, out);
    return SYMPRIM_OK;
}

/* Up to 64 bytes it is one hash of the length and the input. Past that it is
 * a chain of 64 byte hashes, 32 bytes taken from each, and a last hash of
 * whatever length is left. */
int symprim_blake2b_long(void *out, uint32_t outlen, const void *in, size_t len)
{
    uint8_t *o = (uint8_t *)out;
    uint8_t prefix[4], v[SYMPRIM_BLAKE2B_MAX], next[SYMPRIM_BLAKE2B_MAX];
    symprim_blake2b_state s;
    uint32_t left;

    /* The long hash is not in the table, and the one door to it and the
     * password hash that calls it always have somewhere to write.
     # uncoverable condition left count:1 */
    if (!o || outlen < 1)
        return SYMPRIM_E_ARGUMENT;
    store32(prefix, outlen);

    if (outlen <= SYMPRIM_BLAKE2B_MAX) {
        symprim_blake2b_init(&s, outlen, NULL, 0, NULL, NULL);
        symprim_blake2b_update(&s, prefix, sizeof prefix);
        symprim_blake2b_update(&s, in, len);
        symprim_blake2b_final(&s, o);
        return SYMPRIM_OK;
    }

    symprim_blake2b_init(&s, SYMPRIM_BLAKE2B_MAX, NULL, 0, NULL, NULL);
    symprim_blake2b_update(&s, prefix, sizeof prefix);
    symprim_blake2b_update(&s, in, len);
    symprim_blake2b_final(&s, v);
    memcpy(o, v, 32);
    o += 32;
    left = outlen - 32;
    while (left > SYMPRIM_BLAKE2B_MAX) {
        symprim_blake2b(next, SYMPRIM_BLAKE2B_MAX, v, SYMPRIM_BLAKE2B_MAX, NULL, 0);
        memcpy(v, next, SYMPRIM_BLAKE2B_MAX);
        memcpy(o, v, 32);
        o += 32;
        left -= 32;
    }
    symprim_blake2b(next, left, v, SYMPRIM_BLAKE2B_MAX, NULL, 0);
    memcpy(o, next, left);
    symprim_wipe(v, sizeof v);
    symprim_wipe(next, sizeof next);
    return SYMPRIM_OK;
}
