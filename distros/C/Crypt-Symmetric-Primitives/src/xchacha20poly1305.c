#include "symprim/symprim.h"
#include "symprim/xchacha20poly1305.h"
#include "symprim/wipe.h"

#include <string.h>

static uint32_t load32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8)
         | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void store32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

static void store64(uint8_t *p, uint64_t v)
{
    int i;
    for (i = 0; i < 8; i++)
        p[i] = (uint8_t)(v >> (8 * i));
}

/* ---- ChaCha20 ---------------------------------------------------------- */

#define ROTL(x, n) (((x) << (n)) | ((x) >> (32 - (n))))

#define QUARTER(a, b, c, d)            \
    do {                               \
        a += b; d ^= a; d = ROTL(d, 16); \
        c += d; b ^= c; b = ROTL(b, 12); \
        a += b; d ^= a; d = ROTL(d, 8);  \
        c += d; b ^= c; b = ROTL(b, 7);  \
    } while (0)

static void rounds(uint32_t x[16])
{
    int i;
    for (i = 0; i < 10; i++) {
        QUARTER(x[0], x[4], x[8],  x[12]);
        QUARTER(x[1], x[5], x[9],  x[13]);
        QUARTER(x[2], x[6], x[10], x[14]);
        QUARTER(x[3], x[7], x[11], x[15]);
        QUARTER(x[0], x[5], x[10], x[15]);
        QUARTER(x[1], x[6], x[11], x[12]);
        QUARTER(x[2], x[7], x[8],  x[13]);
        QUARTER(x[3], x[4], x[9],  x[14]);
    }
}

/* "expand 32-byte k", then the key, then four words the caller fills. */
static void key_setup(uint32_t state[16], const uint8_t key[32])
{
    int i;
    state[0] = 0x61707865;
    state[1] = 0x3320646e;
    state[2] = 0x79622d32;
    state[3] = 0x6b206574;
    for (i = 0; i < 8; i++)
        state[4 + i] = load32(key + 4 * i);
}

static void block(uint8_t out[64], const uint32_t state[16])
{
    uint32_t x[16];
    int i;

    memcpy(x, state, sizeof x);
    rounds(x);
    for (i = 0; i < 16; i++)
        store32(out + 4 * i, x[i] + state[i]);
    symprim_wipe(x, sizeof x);
}

/* The counter is 32 bits and is never allowed to wrap into the nonce: a
 * length that would need more blocks than are left is refused. */
int symprim_chacha20(uint8_t *out, const uint8_t *in, size_t len,
                     const uint8_t key[32], const uint8_t nonce[12], uint32_t counter)
{
    uint32_t state[16];
    uint8_t stream[64];
    /* Counted so that no length wraps: adding 63 first would make a length
     * within 63 of the largest one look like less than a block. */
    uint64_t blocks = (uint64_t)len / 64 + ((uint64_t)len % 64 != 0);
    size_t i, n;

    if (blocks > UINT64_C(0x100000000) - counter)
        return SYMPRIM_E_ARGUMENT;

    key_setup(state, key);
    state[12] = counter;
    state[13] = load32(nonce);
    state[14] = load32(nonce + 4);
    state[15] = load32(nonce + 8);

    while (len) {
        block(stream, state);
        state[12]++;
        n = len < 64 ? len : 64;
        for (i = 0; i < n; i++)
            out[i] = in[i] ^ stream[i];
        out += n;
        in += n;
        len -= n;
    }
    symprim_wipe(state, sizeof state);
    symprim_wipe(stream, sizeof stream);
    return SYMPRIM_OK;
}

/* The rounds with no final addition: the first and last rows are the key
 * XChaCha20 then runs ChaCha20 under. */
void symprim_hchacha20(uint8_t out[32], const uint8_t key[32], const uint8_t nonce[16])
{
    uint32_t x[16];
    int i;

    key_setup(x, key);
    for (i = 0; i < 4; i++)
        x[12 + i] = load32(nonce + 4 * i);
    rounds(x);
    for (i = 0; i < 4; i++) {
        store32(out + 4 * i, x[i]);
        store32(out + 16 + 4 * i, x[12 + i]);
    }
    symprim_wipe(x, sizeof x);
}

/* ---- Poly1305 ---------------------------------------------------------- */

/* Five limbs of 26 bits, so a product of two fits 64 bits with room for the
 * carries and no 128 bit type is needed. */

#define LIMB 0x3ffffff

void symprim_poly1305_init(symprim_poly1305_state *s, const uint8_t key[32])
{
    int i;

    s->r[0] =  load32(key)            & 0x3ffffff;
    s->r[1] = (load32(key + 3)  >> 2) & 0x3ffff03;
    s->r[2] = (load32(key + 6)  >> 4) & 0x3ffc0ff;
    s->r[3] = (load32(key + 9)  >> 6) & 0x3f03fff;
    s->r[4] = (load32(key + 12) >> 8) & 0x00fffff;
    for (i = 0; i < 5; i++)
        s->h[i] = 0;
    for (i = 0; i < 4; i++)
        s->pad[i] = load32(key + 16 + 4 * i);
    s->buflen = 0;
}

/* One 16 byte block. high is the 2^128 bit every full block carries, and 0
 * for the padded last one, which carries its own 1 byte. */
static void absorb(symprim_poly1305_state *s, const uint8_t *m, uint32_t high)
{
    uint32_t r0 = s->r[0], r1 = s->r[1], r2 = s->r[2], r3 = s->r[3], r4 = s->r[4];
    uint32_t s1 = r1 * 5, s2 = r2 * 5, s3 = r3 * 5, s4 = r4 * 5;
    uint32_t h0 = s->h[0], h1 = s->h[1], h2 = s->h[2], h3 = s->h[3], h4 = s->h[4];
    uint64_t d0, d1, d2, d3, d4;
    uint32_t c;

    h0 +=  load32(m)            & LIMB;
    h1 += (load32(m + 3)  >> 2) & LIMB;
    h2 += (load32(m + 6)  >> 4) & LIMB;
    h3 += (load32(m + 9)  >> 6) & LIMB;
    h4 += (load32(m + 12) >> 8) | high;

    d0 = (uint64_t)h0 * r0 + (uint64_t)h1 * s4 + (uint64_t)h2 * s3 + (uint64_t)h3 * s2 + (uint64_t)h4 * s1;
    d1 = (uint64_t)h0 * r1 + (uint64_t)h1 * r0 + (uint64_t)h2 * s4 + (uint64_t)h3 * s3 + (uint64_t)h4 * s2;
    d2 = (uint64_t)h0 * r2 + (uint64_t)h1 * r1 + (uint64_t)h2 * r0 + (uint64_t)h3 * s4 + (uint64_t)h4 * s3;
    d3 = (uint64_t)h0 * r3 + (uint64_t)h1 * r2 + (uint64_t)h2 * r1 + (uint64_t)h3 * r0 + (uint64_t)h4 * s4;
    d4 = (uint64_t)h0 * r4 + (uint64_t)h1 * r3 + (uint64_t)h2 * r2 + (uint64_t)h3 * r1 + (uint64_t)h4 * r0;

    c = (uint32_t)(d0 >> 26); h0 = (uint32_t)d0 & LIMB; d1 += c;
    c = (uint32_t)(d1 >> 26); h1 = (uint32_t)d1 & LIMB; d2 += c;
    c = (uint32_t)(d2 >> 26); h2 = (uint32_t)d2 & LIMB; d3 += c;
    c = (uint32_t)(d3 >> 26); h3 = (uint32_t)d3 & LIMB; d4 += c;
    c = (uint32_t)(d4 >> 26); h4 = (uint32_t)d4 & LIMB; h0 += c * 5;
    c = h0 >> 26;             h0 &= LIMB;               h1 += c;

    s->h[0] = h0; s->h[1] = h1; s->h[2] = h2; s->h[3] = h3; s->h[4] = h4;
}

void symprim_poly1305_update(symprim_poly1305_state *s, const uint8_t *in, size_t len)
{
    size_t room;

    if (s->buflen) {
        room = 16 - s->buflen;
        if (room > len)
            room = len;
        memcpy(s->buf + s->buflen, in, room);
        s->buflen += room;
        in += room;
        len -= room;
        if (s->buflen < 16)
            return;
        absorb(s, s->buf, 1UL << 24);
        s->buflen = 0;
    }
    while (len >= 16) {
        absorb(s, in, 1UL << 24);
        in += 16;
        len -= 16;
    }
    if (len) {
        memcpy(s->buf, in, len);
        s->buflen = len;
    }
}

void symprim_poly1305_final(symprim_poly1305_state *s, uint8_t tag[16])
{
    uint32_t h0, h1, h2, h3, h4, g0, g1, g2, g3, g4, c, mask;
    uint64_t f;

    if (s->buflen) {
        s->buf[s->buflen++] = 1;
        while (s->buflen < 16)
            s->buf[s->buflen++] = 0;
        absorb(s, s->buf, 0);
    }
    h0 = s->h[0]; h1 = s->h[1]; h2 = s->h[2]; h3 = s->h[3]; h4 = s->h[4];

    c = h1 >> 26; h1 &= LIMB; h2 += c;
    c = h2 >> 26; h2 &= LIMB; h3 += c;
    c = h3 >> 26; h3 &= LIMB; h4 += c;
    c = h4 >> 26; h4 &= LIMB; h0 += c * 5;
    c = h0 >> 26; h0 &= LIMB; h1 += c;

    /* h is below 2^130 but may still be p or more. g is h - p. Which one is
     * kept is chosen by a mask, not a branch: the choice depends on the key. */
    g0 = h0 + 5;  c = g0 >> 26; g0 &= LIMB;
    g1 = h1 + c;  c = g1 >> 26; g1 &= LIMB;
    g2 = h2 + c;  c = g2 >> 26; g2 &= LIMB;
    g3 = h3 + c;  c = g3 >> 26; g3 &= LIMB;
    g4 = h4 + c - (1UL << 26);

    mask = (g4 >> 31) - 1;
    g0 &= mask; g1 &= mask; g2 &= mask; g3 &= mask; g4 &= mask;
    mask = ~mask;
    h0 = (h0 & mask) | g0;
    h1 = (h1 & mask) | g1;
    h2 = (h2 & mask) | g2;
    h3 = (h3 & mask) | g3;
    h4 = (h4 & mask) | g4;

    h0 =  h0        | (h1 << 26);
    h1 = (h1 >> 6)  | (h2 << 20);
    h2 = (h2 >> 12) | (h3 << 14);
    h3 = (h3 >> 18) | (h4 << 8);

    f = (uint64_t)h0 + s->pad[0];             store32(tag,      (uint32_t)f);
    f = (uint64_t)h1 + s->pad[1] + (f >> 32); store32(tag + 4,  (uint32_t)f);
    f = (uint64_t)h2 + s->pad[2] + (f >> 32); store32(tag + 8,  (uint32_t)f);
    f = (uint64_t)h3 + s->pad[3] + (f >> 32); store32(tag + 12, (uint32_t)f);

    symprim_wipe(s, sizeof *s);
}

/* ---- The AEAD of RFC 8439 --------------------------------------------- */

/* The tag covers the associated data and the ciphertext, each padded with
 * zeros to 16 bytes, then both lengths. The Poly1305 key is the first 32
 * bytes of keystream block 0, so encryption starts at block 1. */
static void aead_tag(uint8_t tag[16], const uint8_t *cipher, size_t len,
                     const uint8_t *ad, size_t ad_len,
                     const uint8_t nonce[12], const uint8_t key[32])
{
    static const uint8_t zeros[16] = { 0 };
    symprim_poly1305_state mac;
    uint8_t one_time[32], lengths[16];

    memset(one_time, 0, sizeof one_time);
    symprim_chacha20(one_time, one_time, sizeof one_time, key, nonce, 0);
    symprim_poly1305_init(&mac, one_time);
    if (ad_len)
        symprim_poly1305_update(&mac, ad, ad_len);
    if (ad_len % 16)
        symprim_poly1305_update(&mac, zeros, 16 - ad_len % 16);
    if (len)
        symprim_poly1305_update(&mac, cipher, len);
    if (len % 16)
        symprim_poly1305_update(&mac, zeros, 16 - len % 16);
    store64(lengths, (uint64_t)ad_len);
    store64(lengths + 8, (uint64_t)len);
    symprim_poly1305_update(&mac, lengths, sizeof lengths);
    symprim_poly1305_final(&mac, tag);
    symprim_wipe(one_time, sizeof one_time);
}

/* One nonce carries 2**32 - 1 blocks of 64 bytes, the counter starting at 1.
 * Compared as bytes, so that no length wraps on its way to being blocks. */
static int fits(size_t len)
{
    return (uint64_t)len <= UINT64_C(0xFFFFFFFF) * 64;
}

int symprim_chacha20poly1305_seal(uint8_t *out, uint8_t tag[16],
                                  const uint8_t *in, size_t len,
                                  const uint8_t *ad, size_t ad_len,
                                  const uint8_t nonce[12], const uint8_t key[32])
{
    if (!fits(len))
        return SYMPRIM_E_ARGUMENT;
    symprim_chacha20(out, in, len, key, nonce, 1);
    aead_tag(tag, out, len, ad, ad_len, nonce, key);
    return SYMPRIM_OK;
}

int symprim_chacha20poly1305_open(uint8_t *out,
                                  const uint8_t *in, size_t len, const uint8_t tag[16],
                                  const uint8_t *ad, size_t ad_len,
                                  const uint8_t nonce[12], const uint8_t key[32])
{
    uint8_t want[16];
    int same;

    if (!fits(len))
        return SYMPRIM_E_ARGUMENT;
    aead_tag(want, in, len, ad, ad_len, nonce, key);
    same = symprim_equal(want, tag, sizeof want);
    symprim_wipe(want, sizeof want);
    if (!same)
        return SYMPRIM_E_AUTH;
    symprim_chacha20(out, in, len, key, nonce, 1);
    return SYMPRIM_OK;
}

/* ---- XChaCha20-Poly1305 ------------------------------------------------ */

/* The first 16 nonce bytes and the key make a subkey. The last 8, behind
 * four zero bytes, are the nonce the RFC 8439 AEAD runs with under it. */
static void extend(uint8_t subkey[32], uint8_t short_nonce[12],
                   const uint8_t nonce[24], const uint8_t key[32])
{
    symprim_hchacha20(subkey, key, nonce);
    memset(short_nonce, 0, 4);
    memcpy(short_nonce + 4, nonce + 16, 8);
}

int symprim_aead_seal(uint8_t *out, uint8_t tag[SYMPRIM_AEAD_TAG],
                      const uint8_t *in, size_t len,
                      const uint8_t *ad, size_t ad_len,
                      const uint8_t nonce[SYMPRIM_AEAD_NONCE],
                      const uint8_t key[SYMPRIM_AEAD_KEY])
{
    uint8_t subkey[32], short_nonce[12];
    int code;

    extend(subkey, short_nonce, nonce, key);
    code = symprim_chacha20poly1305_seal(out, tag, in, len, ad, ad_len, short_nonce, subkey);
    symprim_wipe(subkey, sizeof subkey);
    return code;
}

int symprim_aead_open(uint8_t *out,
                      const uint8_t *in, size_t len,
                      const uint8_t tag[SYMPRIM_AEAD_TAG],
                      const uint8_t *ad, size_t ad_len,
                      const uint8_t nonce[SYMPRIM_AEAD_NONCE],
                      const uint8_t key[SYMPRIM_AEAD_KEY])
{
    uint8_t subkey[32], short_nonce[12];
    int code;

    extend(subkey, short_nonce, nonce, key);
    code = symprim_chacha20poly1305_open(out, in, len, tag, ad, ad_len, short_nonce, subkey);
    symprim_wipe(subkey, sizeof subkey);
    return code;
}
