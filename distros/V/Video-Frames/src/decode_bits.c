#include "vidfrm/decode.h"

#include <string.h>

/* The next byte of the unit, with the byte of 3 that follows two noughts
 * stepped over. -1 where there is none. */
static int fetched(vidfrm_dbits *b)
{
    uint8_t byte;

    if (b->next >= b->len)
        return -1;
    byte = b->at[b->next++];
    if (b->zeros >= 2 && byte == 3) {
        b->zeros = 0;
        if (b->next >= b->len)
            return -1;
        byte = b->at[b->next++];
    }
    b->zeros = byte ? 0 : b->zeros + 1;
    return byte;
}

void vidfrm_dbits_begin(vidfrm_dbits *b, const uint8_t *at, size_t len)
{
    uint64_t bytes = 0, last = 0;
    uint8_t last_byte = 0;
    unsigned zeros = 0, low = 0;
    size_t i;

    memset(b, 0, sizeof *b);
    b->at  = at;
    b->len = at ? len : 0;
    /* How many bits of data the unit has: all that come before its last
     * bit of 1, which closes it. One pass over its bytes finds that. */
    for (i = 0; i < b->len; i++) {
        uint8_t byte = at[i];

        if (zeros >= 2 && byte == 3) {
            zeros = 0;
            continue;
        }
        zeros = byte ? 0 : zeros + 1;
        if (byte) {
            last = bytes;
            last_byte = byte;
        }
        bytes++;
    }
    if (last_byte) {
        while (!((last_byte >> low) & 1))
            low++;
        b->data = last * 8 + (7 - low);
    }
}

static void filled(vidfrm_dbits *b)
{
    while (b->have <= 56) {
        int byte = fetched(b);

        if (byte < 0)
            break;
        b->cache = (b->cache << 8) | (uint64_t)byte;
        b->have += 8;
    }
}

uint32_t vidfrm_dbits_peek(vidfrm_dbits *b, unsigned count)
{
    uint64_t mask;

    if (!count || count > 32)
        return 0;
    filled(b);
    mask = (((uint64_t)1 << count) - 1);
    if (b->have >= count)
        return (uint32_t)((b->cache >> (b->have - count)) & mask);
    return (uint32_t)((b->cache << (count - b->have)) & mask);
}

void vidfrm_dbits_skip(vidfrm_dbits *b, unsigned count)
{
    filled(b);
    b->used += count;
    if (b->used > b->data)
        b->over = 1;
    b->have = b->have >= count ? b->have - count : 0;
    if (b->have < 64)
        b->cache &= (((uint64_t)1 << b->have) - 1);
}

uint32_t vidfrm_dbits_get(vidfrm_dbits *b, unsigned count)
{
    uint32_t value = vidfrm_dbits_peek(b, count);

    vidfrm_dbits_skip(b, count);
    return value;
}

uint32_t vidfrm_dbits_ue(vidfrm_dbits *b)
{
    uint32_t ahead = vidfrm_dbits_peek(b, 32);
    unsigned zeros = 0;

    /* 32 noughts or more begin no number that 32 bits hold. */
    if (!ahead) {
        b->over = 1;
        vidfrm_dbits_skip(b, 32);
        return 0;
    }
    while (!(ahead & 0x80000000u)) {
        ahead <<= 1;
        zeros++;
    }
    vidfrm_dbits_skip(b, zeros + 1);
    return zeros ? (((uint32_t)1 << zeros) - 1) + vidfrm_dbits_get(b, zeros) : 0;
}

int32_t vidfrm_dbits_se(vidfrm_dbits *b)
{
    uint32_t code = vidfrm_dbits_ue(b);

    return code & 1 ? (int32_t)(code / 2 + 1) : -(int32_t)(code / 2);
}

void vidfrm_dbits_whole(vidfrm_dbits *b)
{
    if (b->used & 7)
        vidfrm_dbits_skip(b, 8 - (unsigned)(b->used & 7));
}

int vidfrm_dbits_more(const vidfrm_dbits *b)
{
    return b->used < b->data;
}
