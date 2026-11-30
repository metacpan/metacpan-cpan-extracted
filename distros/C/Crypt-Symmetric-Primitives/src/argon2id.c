#include "symprim/symprim.h"
#include "symprim/argon2id.h"
#include "symprim/blake2b.h"
#include "symprim/wipe.h"

#include <string.h>

#define WORDS      128
#define BLOCK      1024
#define SLICES     4
#define ARGON2_VERSION 0x13
#define TYPE_ID    2

typedef struct { uint64_t v[WORDS]; } block;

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

static void hash32(symprim_blake2b_state *s, uint32_t v)
{
    uint8_t b[4];
    store32(b, v);
    symprim_blake2b_update(s, b, 4);
}

static void hash_field(symprim_blake2b_state *s, const uint8_t *p, size_t len)
{
    hash32(s, (uint32_t)len);
    if (len)
        symprim_blake2b_update(s, p, len);
}

#define ROTR(x, n) (((x) >> (n)) | ((x) << (64 - (n))))

/* BLAKE2b's addition with a multiplication of the low halves mixed in. */
static uint64_t mul_add(uint64_t x, uint64_t y)
{
    return x + y + 2 * (x & UINT64_C(0xFFFFFFFF)) * (y & UINT64_C(0xFFFFFFFF));
}

#define GB(a, b, c, d)                 \
    do {                               \
        a = mul_add(a, b);             \
        d = ROTR(d ^ a, 32);           \
        c = mul_add(c, d);             \
        b = ROTR(b ^ c, 24);           \
        a = mul_add(a, b);             \
        d = ROTR(d ^ a, 16);           \
        c = mul_add(c, d);             \
        b = ROTR(b ^ c, 63);           \
    } while (0)

#define ROUND(v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13, v14, v15) \
    do {                               \
        GB(v0, v4, v8,  v12);          \
        GB(v1, v5, v9,  v13);          \
        GB(v2, v6, v10, v14);          \
        GB(v3, v7, v11, v15);          \
        GB(v0, v5, v10, v15);          \
        GB(v1, v6, v11, v12);          \
        GB(v2, v7, v8,  v13);          \
        GB(v3, v4, v9,  v14);          \
    } while (0)

/* The compression function G: out = P(x ^ y) ^ x ^ y, and from the second
 * pass on that is XORed over what out held before. out may be x or y. */
static void compress(const block *x, const block *y, block *out, int over)
{
    block r, z;
    int i;

    for (i = 0; i < WORDS; i++)
        r.v[i] = x->v[i] ^ y->v[i];
    z = r;
    for (i = 0; i < 8; i++) {
        uint64_t *p = z.v + 16 * i;
        ROUND(p[0], p[1], p[2],  p[3],  p[4],  p[5],  p[6],  p[7],
              p[8], p[9], p[10], p[11], p[12], p[13], p[14], p[15]);
    }
    for (i = 0; i < 8; i++) {
        uint64_t *p = z.v + 2 * i;
        ROUND(p[0],  p[1],  p[16], p[17], p[32], p[33], p[48],  p[49],
              p[64], p[65], p[80], p[81], p[96], p[97], p[112], p[113]);
    }
    if (over) {
        for (i = 0; i < WORDS; i++)
            out->v[i] ^= z.v[i] ^ r.v[i];
    } else {
        for (i = 0; i < WORDS; i++)
            out->v[i] = z.v[i] ^ r.v[i];
    }
    symprim_wipe(&r, sizeof r);
    symprim_wipe(&z, sizeof z);
}

typedef struct {
    block   *memory;
    uint32_t passes, lanes, segment, lane_length, blocks;
} work;

/* The next 128 reference words for the data-independent part: the position
 * and a counter, compressed twice against a block of zeros. */
static void next_addresses(block *address, block *input, const block *zero)
{
    input->v[6]++;
    compress(zero, input, address, 0);
    compress(zero, address, address, 0);
}

static void fill_segment(const work *w, uint32_t pass, uint32_t lane, uint32_t slice)
{
    /* Argon2id reads its references from a counter, not from the data, for
     * the first half of the first pass, and from the data after that. */
    int independent = pass == 0 && slice < SLICES / 2;
    uint32_t start = (pass == 0 && slice == 0) ? 2 : 0;
    block address, input, zero;
    uint32_t i;

    if (independent) {
        memset(&zero, 0, sizeof zero);
        memset(&input, 0, sizeof input);
        input.v[0] = pass;
        input.v[1] = lane;
        input.v[2] = slice;
        input.v[3] = w->blocks;
        input.v[4] = w->passes;
        input.v[5] = TYPE_ID;
        if (start)
            next_addresses(&address, &input, &zero);
    }

    for (i = start; i < w->segment; i++) {
        uint32_t current  = slice * w->segment + i;
        uint32_t previous = current ? current - 1 : w->lane_length - 1;
        block   *row      = w->memory + (size_t)lane * w->lane_length;
        uint64_t random, j1, area, relative, base;
        uint32_t ref_lane, ref_index;

        if (independent) {
            if (i % WORDS == 0)
                next_addresses(&address, &input, &zero);
            random = address.v[i % WORDS];
        } else {
            random = row[previous].v[0];
        }

        ref_lane = (uint32_t)((random >> 32) % w->lanes);
        if (pass == 0 && slice == 0)
            ref_lane = lane;

        /* How many blocks may be referred to: everything finished, less the
         * block just written in this lane, less one more in another lane when
         * this is the first block of a segment. */
        if (pass == 0)
            area = (uint64_t)slice * w->segment;
        else
            area = (uint64_t)w->lane_length - w->segment;
        if (ref_lane == lane)
            area = area + i - 1;
        else if (i == 0)
            area -= 1;

        j1 = random & UINT64_C(0xFFFFFFFF);
        j1 = (j1 * j1) >> 32;
        relative = area - 1 - ((area * j1) >> 32);

        base = (pass == 0 || slice == SLICES - 1) ? 0 : (uint64_t)(slice + 1) * w->segment;
        ref_index = (uint32_t)((base + relative) % w->lane_length);

        compress(row + previous,
                 w->memory + (size_t)ref_lane * w->lane_length + ref_index,
                 row + current, pass != 0);
    }

    if (independent) {
        symprim_wipe(&address, sizeof address);
        symprim_wipe(&input, sizeof input);
    }
}

static int too_long(size_t len)
{
    return (uint64_t)len > UINT64_C(0xFFFFFFFF);
}

int symprim_argon2id(const symprim_argon2_in *in, uint8_t *tag, size_t tag_len)
{
    symprim_blake2b_state s;
    uint8_t seed[SYMPRIM_BLAKE2B_MAX + 8], bytes[BLOCK];
    block last;
    work w;
    uint32_t pass, slice, lane, i;
    int k;

    /* The table looks for nothing given before this is reached, and the door
     * always gives something.
     # uncoverable condition left count:1 */
    if (!in || !tag)
        return SYMPRIM_E_ARGUMENT;
    if (in->lanes < 1 || in->lanes > SYMPRIM_ARGON2_LANES_MAX || in->passes < 1
        || in->memory_kib < 8 * in->lanes
        || tag_len < SYMPRIM_ARGON2_TAG_MIN || too_long(tag_len)
        || in->salt_len < SYMPRIM_ARGON2_SALT_MIN || too_long(in->salt_len)
        || too_long(in->password_len) || too_long(in->secret_len) || too_long(in->data_len)
        || (in->password_len && !in->password) || !in->salt
        || (in->secret_len && !in->secret) || (in->data_len && !in->data))
        return SYMPRIM_E_ARGUMENT;

    /* The memory is rounded down to a whole number of segments. */
    w.passes      = in->passes;
    w.lanes       = in->lanes;
    w.segment     = in->memory_kib / (SLICES * in->lanes);
    w.lane_length = w.segment * SLICES;
    w.blocks      = w.lane_length * in->lanes;

    /* Only where a size_t is 32 bits can a count of blocks be more than a
     * size_t holds in bytes. Where it is 64 no memory cost reaches this.
     # uncoverable branch true class:ignore_covered_err */
    if ((uint64_t)w.blocks > (uint64_t)((size_t)-1) / sizeof(block))
        return SYMPRIM_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
    w.memory = (block *)symprim_malloc((size_t)w.blocks * sizeof(block));
    if (!w.memory)
        return SYMPRIM_E_MEMORY;

    /* H0 takes the memory as it was asked for, not as it was rounded. */
    symprim_blake2b_init(&s, SYMPRIM_BLAKE2B_MAX, NULL, 0, NULL, NULL);
    hash32(&s, in->lanes);
    hash32(&s, (uint32_t)tag_len);
    hash32(&s, in->memory_kib);
    hash32(&s, in->passes);
    hash32(&s, ARGON2_VERSION);
    hash32(&s, TYPE_ID);
    hash_field(&s, in->password, in->password_len);
    hash_field(&s, in->salt, in->salt_len);
    hash_field(&s, in->secret, in->secret_len);
    hash_field(&s, in->data, in->data_len);
    symprim_blake2b_final(&s, seed);

    /* The first two blocks of every lane come straight from H0. */
    for (lane = 0; lane < w.lanes; lane++) {
        for (i = 0; i < 2; i++) {
            block *b = w.memory + (size_t)lane * w.lane_length + i;
            store32(seed + SYMPRIM_BLAKE2B_MAX, i);
            store32(seed + SYMPRIM_BLAKE2B_MAX + 4, lane);
            symprim_blake2b_long(bytes, BLOCK, seed, sizeof seed);
            for (k = 0; k < WORDS; k++)
                b->v[k] = load64(bytes + 8 * k);
        }
    }

    for (pass = 0; pass < w.passes; pass++)
        for (slice = 0; slice < SLICES; slice++)
            for (lane = 0; lane < w.lanes; lane++)
                fill_segment(&w, pass, lane, slice);

    last = w.memory[w.lane_length - 1];
    for (lane = 1; lane < w.lanes; lane++) {
        const block *b = w.memory + (size_t)lane * w.lane_length + w.lane_length - 1;
        for (k = 0; k < WORDS; k++)
            last.v[k] ^= b->v[k];
    }
    for (k = 0; k < WORDS; k++)
        store64(bytes + 8 * k, last.v[k]);
    symprim_blake2b_long(tag, (uint32_t)tag_len, bytes, BLOCK);

    symprim_wipe(w.memory, (size_t)w.blocks * sizeof(block));
    symprim_free(w.memory);
    symprim_wipe(seed, sizeof seed);
    symprim_wipe(bytes, sizeof bytes);
    symprim_wipe(&last, sizeof last);
    return SYMPRIM_OK;
}
