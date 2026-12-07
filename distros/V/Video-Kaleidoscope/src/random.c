#include "kaleid/random.h"

#include <string.h>

uint64_t kaleid_fnv1a(uint64_t so_far, const uint8_t *bytes, size_t len)
{
    size_t i;

    for (i = 0; i < len; i++) {
        so_far ^= bytes[i];
        so_far *= UINT64_C(0x100000001b3);
    }
    return so_far;
}

uint64_t kaleid_splitmix(uint64_t *state)
{
    uint64_t z = (*state += UINT64_C(0x9e3779b97f4a7c15));

    z = (z ^ (z >> 30)) * UINT64_C(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)) * UINT64_C(0x94d049bb133111eb);
    return z ^ (z >> 31);
}

void kaleid_stream_seeded(kaleid_stream *s, uint64_t first)
{
    int i;

    for (i = 0; i < 4; i++)
        s->word[i] = kaleid_splitmix(&first);
}

void kaleid_stream_begin(kaleid_stream *s, const char *name, const uint8_t *seed, size_t len)
{
    static const uint8_t between = 0;
    uint64_t hash = kaleid_fnv1a(KALEID_FNV_BEGIN, (const uint8_t *)name, strlen(name));

    hash = kaleid_fnv1a(hash, &between, 1);
    hash = kaleid_fnv1a(hash, seed, seed ? len : 0);
    kaleid_stream_seeded(s, hash);
}

static uint64_t turned(uint64_t x, int k)
{
    return (x << k) | (x >> (64 - k));
}

uint64_t kaleid_stream_next(kaleid_stream *s)
{
    uint64_t *w = s->word;
    uint64_t result = turned(w[1] * 5, 7) * 9, t = w[1] << 17;

    w[2] ^= w[0];
    w[3] ^= w[1];
    w[1] ^= w[2];
    w[0] ^= w[3];
    w[2] ^= t;
    w[3] = turned(w[3], 45);
    return result;
}

/* 64 bits hold 2 to the 64th numbers, of which the last few, as many as
 * are left when 2 to the 64th is divided by n, are thrown away. */
int kaleid_below_kept(uint64_t drawn, uint32_t n)
{
    uint64_t over = n ? (UINT64_C(0) - n) % n : 0;

    return drawn <= UINT64_MAX - over;
}

uint32_t kaleid_stream_below(kaleid_stream *s, uint32_t n)
{
    uint64_t drawn;

    if (!n)
        return 0;
    do {
        drawn = kaleid_stream_next(s);
    } while (!kaleid_below_kept(drawn, n));
    return (uint32_t)(drawn % n);
}

int32_t kaleid_stream_between(kaleid_stream *s, int32_t low, int32_t high)
{
    uint32_t span;

    if (high < low)
        return low;
    span = (uint32_t)((int64_t)high - low);
    if (span == UINT32_MAX)
        return (int32_t)(uint32_t)kaleid_stream_next(s);
    return (int32_t)((int64_t)low + kaleid_stream_below(s, span + 1));
}
