#include "piclock/piclock.h"
#include "piclock/lz4.h"
#include "piclock/wipe.h"

#include <string.h>

/* The numbers of the block format. A match is at least 4 bytes and reaches
 * back at most 65535. The last 5 bytes of a block are literals, and the last
 * match starts at least 12 bytes before the end. */
#define MIN_MATCH     4
#define LAST_LITERALS 5
#define MATCH_MARGIN  12
#define MAX_OFFSET    65535

#define HASH_BITS 12
#define HASH_SIZE (1U << HASH_BITS)

size_t piclock_lz4_bound(size_t len)
{
    if (len > PICLOCK_LZ4_MAX_INPUT)
        return 0;
    return len + len / 255 + 16;
}

/* A byte at a time, so the same input hashes the same on every machine and
 * the block does not depend on byte order. */
static uint32_t load32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8)
         | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

/* Multiplied in 64 bits, where the product cannot overflow whatever width
 * an int is here, and cut to 32 before the shift, so the answer is always
 * under HASH_SIZE and is the same on every machine. */
static uint32_t hash(uint32_t four)
{
    return (uint32_t)((uint64_t)four * UINT64_C(2654435761)) >> (32 - HASH_BITS);
}

/* A length keeps up to 15 in its half of the token. The rest follows in
 * bytes that are added up, 255 meaning another byte comes, so a length that
 * leaves a multiple of 255 over ends in a byte of 0. */
static size_t extension(size_t length)
{
    return length < 15 ? 0 : (length - 15) / 255 + 1;
}

static size_t put_extension(uint8_t *out, size_t op, size_t length)
{
    if (length < 15)
        return op;
    for (length -= 15; length >= 255; length -= 255)
        out[op++] = 255;
    out[op++] = (uint8_t)length;
    return op;
}

/* One sequence: the token, count literals from in[start], and for a match
 * its offset and length. match is 0 for the last sequence, whose token then
 * names no match. Returns the new write position, or 0 when the sequence
 * does not fit: its size is worked out before a byte is written, so nothing
 * lands past cap. */
static size_t put_sequence(uint8_t *out, size_t cap, size_t op,
                           const uint8_t *in, size_t start, size_t count,
                           size_t offset, size_t match)
{
    size_t code = match ? match - MIN_MATCH : 0;
    size_t need = 1 + extension(count) + count;

    if (match)
        need += 2 + extension(code);
    if (need > cap - op)
        return 0;

    out[op++] = (uint8_t)(((count < 15 ? count : 15) << 4) | (code < 15 ? code : 15));
    op = put_extension(out, op, count);
    if (count)
        memcpy(out + op, in + start, count);
    op += count;
    if (match) {
        out[op++] = (uint8_t)offset;
        out[op++] = (uint8_t)(offset >> 8);
        op = put_extension(out, op, code);
    }
    return op;
}

/* Greedy and single pass. A table remembers the last place each hash of four
 * bytes was seen. When the four bytes there are the four bytes here, and it
 * is near enough, that is a match, and it is stretched as far as it goes.
 *
 * The table starts at zero on every call, so a block never depends on an
 * earlier one. An entry of zero may be an empty slot or position 0: either
 * way the bytes are compared, so it does not matter which. */
size_t piclock_lz4_compress(const uint8_t *in, size_t len, uint8_t *out, size_t cap)
{
    uint32_t table[HASH_SIZE];
    size_t ip = 0, anchor = 0, op = 0;

    if (len > PICLOCK_LZ4_MAX_INPUT)
        return 0;
    memset(table, 0, sizeof table);

    while (ip + MATCH_MARGIN <= len) {
        uint32_t four = load32(in + ip);
        uint32_t slot = hash(four);
        size_t candidate = table[slot];
        size_t match, limit;

        table[slot] = (uint32_t)ip;
        if (candidate >= ip || ip - candidate > MAX_OFFSET
            || load32(in + candidate) != four) {
            ip++;
            continue;
        }

        limit = len - LAST_LITERALS - ip;
        for (match = MIN_MATCH; match < limit; match++)
            if (in[candidate + match] != in[ip + match])
                break;

        op = put_sequence(out, cap, op, in, anchor, ip - anchor, ip - candidate, match);
        if (!op) {
            piclock_wipe(table, sizeof table);
            return 0;
        }
        ip += match;
        anchor = ip;
    }

    op = put_sequence(out, cap, op, in, anchor, len - anchor, 0, 0);
    piclock_wipe(table, sizeof table);
    return op;
}

/* A block is never longer than the bound for what it holds, and never gives
 * 255 bytes or more for each byte of its own: the most one byte adds is the
 * 255 of a length extension, a token adds 34 at most and an offset nothing,
 * and every block has a token. Both are true of every block that decodes, so
 * this never turns one away. It lets through many pairs that no block
 * reaches. */
int piclock_lz4_plausible(size_t len, size_t out_len)
{
    return len >= 1
        && out_len <= PICLOCK_LZ4_MAX_INPUT
        && len <= piclock_lz4_bound(out_len)
        && out_len / 255 < len;
}

/* Every position is an index checked against a length before it is used. No
 * pointer is ever formed outside either buffer, and nothing is copied past
 * an end to be trimmed afterwards. */
int piclock_lz4_decompress(const uint8_t *in, size_t len, uint8_t *out, size_t out_len)
{
    size_t ip = 0, op = 0;

    /* With both lengths capped here, no sum below can overflow a size_t of
     * 32 bits or more. */
    if (!piclock_lz4_plausible(len, out_len))
        return PICLOCK_E_DAMAGED;

    /* Nothing is the byte 0 and no other block. */
    if (out_len == 0)
        return len == 1 && in[0] == 0 ? PICLOCK_OK : PICLOCK_E_DAMAGED;

    for (;;) {
        size_t literals, match, offset, from;
        unsigned token, byte;

        if (ip == len)
            return PICLOCK_E_DAMAGED;
        token = in[ip++];

        literals = token >> 4;
        if (literals == 15) {
            do {
                if (ip == len)
                    return PICLOCK_E_DAMAGED;
                byte = in[ip++];
                literals += byte;
                if (literals > len - ip)
                    return PICLOCK_E_DAMAGED;
            } while (byte == 255);
        }
        if (literals > len - ip || literals > out_len - op)
            return PICLOCK_E_DAMAGED;
        if (literals)
            memcpy(out + op, in + ip, literals);
        ip += literals;
        op += literals;

        /* The input ends with the literals of the last sequence and nowhere
         * else. That sequence has no match, and the half of its token that
         * would give a match length is ignored, as the format says. */
        if (ip == len)
            return op == out_len ? PICLOCK_OK : PICLOCK_E_DAMAGED;

        /* A match starts at least 12 bytes before the end of the output. */
        if (out_len - op < MATCH_MARGIN || len - ip < 2)
            return PICLOCK_E_DAMAGED;
        offset = (size_t)in[ip] | ((size_t)in[ip + 1] << 8);
        ip += 2;
        if (offset == 0 || offset > op)
            return PICLOCK_E_DAMAGED;

        match = (token & 15) + MIN_MATCH;
        if ((token & 15) == 15) {
            do {
                if (ip == len)
                    return PICLOCK_E_DAMAGED;
                byte = in[ip++];
                match += byte;
                if (match > out_len - op)
                    return PICLOCK_E_DAMAGED;
            } while (byte == 255);
        }

        /* And it stops at least 5 bytes short of that end. */
        if (match > out_len - op - LAST_LITERALS)
            return PICLOCK_E_DAMAGED;

        /* Forwards, a byte at a time. When the offset is shorter than the
         * match the source runs into bytes this loop has just written, and
         * repeating them is what the format means by it. */
        for (from = op - offset; match; match--)
            out[op++] = out[from++];
    }
}
