#include "vidfrm/bytes.h"

#include <string.h>

void vidfrm_bytes_begin(vidfrm_bytes *bytes, uint8_t *room, size_t size)
{
    bytes->at   = room;
    bytes->room = room ? size : 0;
    bytes->len  = 0;
}

int vidfrm_bytes_put(vidfrm_bytes *bytes, const void *from, size_t count)
{
    if (count > bytes->room - bytes->len)
        return VIDFRM_E_MEMORY;
    if (count)
        memcpy(bytes->at + bytes->len, from, count);
    bytes->len += count;
    return VIDFRM_OK;
}

int vidfrm_bytes_text(vidfrm_bytes *bytes, const char *text)
{
    return vidfrm_bytes_put(bytes, text, strlen(text));
}

/* A whole number in the digits of ten, as an escape code spells one. */
int vidfrm_bytes_number(vidfrm_bytes *bytes, uint32_t number)
{
    char digits[10];
    size_t at = sizeof digits;

    do {
        digits[--at] = (char)('0' + number % 10);
        number /= 10;
    } while (number);
    return vidfrm_bytes_put(bytes, digits + at, sizeof digits - at);
}

int vidfrm_bytes_16(vidfrm_bytes *bytes, uint32_t number)
{
    uint8_t made[2];

    made[0] = (uint8_t)(number >> 8);
    made[1] = (uint8_t)number;
    return vidfrm_bytes_put(bytes, made, 2);
}

int vidfrm_bytes_32(vidfrm_bytes *bytes, uint32_t number)
{
    uint8_t made[4];

    made[0] = (uint8_t)(number >> 24);
    made[1] = (uint8_t)(number >> 16);
    made[2] = (uint8_t)(number >> 8);
    made[3] = (uint8_t)number;
    return vidfrm_bytes_put(bytes, made, 4);
}

void vidfrm_bits_begin(vidfrm_bits *bits, vidfrm_bytes *out)
{
    memset(bits, 0, sizeof *bits);
    bits->out = out;
}

int vidfrm_bits_put(vidfrm_bits *bits, uint32_t value, unsigned count)
{
    /* At most 39 bits are in hand, which is four whole bytes, and each may
     * have a guarding byte before it. */
    uint8_t made[8];
    size_t n = 0;
    uint64_t held;
    unsigned have, zeros = bits->zeros;

    if (count > 32)
        return VIDFRM_E_ARGUMENT;
    if (bits->full)
        return VIDFRM_E_MEMORY;
    if (count < 32)
        value &= ((uint32_t)1 << count) - 1;
    held = ((uint64_t)bits->held << count) | value;
    have = bits->count + count;
    while (have >= 8) {
        uint8_t byte = (uint8_t)(held >> (have - 8));

        have -= 8;
        if (bits->guard) {
            if (zeros >= 2 && byte <= 3) {
                made[n++] = 3;
                zeros = 0;
            }
            zeros = byte ? 0 : zeros + 1;
        }
        made[n++] = byte;
    }
    if (n) {
        if (n > bits->out->room - bits->out->len) {
            bits->full = 1;
            return VIDFRM_E_MEMORY;
        }
        memcpy(bits->out->at + bits->out->len, made, n);
        bits->out->len += n;
    }
    bits->held  = (uint32_t)(held & (((uint32_t)1 << have) - 1));
    bits->count = have;
    bits->zeros = zeros;
    bits->bits += count;
    return VIDFRM_OK;
}

int vidfrm_bits_whole(vidfrm_bits *bits)
{
    return bits->count ? vidfrm_bits_put(bits, 0, 8 - bits->count) : (bits->full ? VIDFRM_E_MEMORY : VIDFRM_OK);
}

int vidfrm_bits_bytes(vidfrm_bits *bits, const uint8_t *from, size_t count)
{
    size_t i;
    int code = VIDFRM_OK;

    if (bits->count)
        return VIDFRM_E_ARGUMENT;
    for (i = 0; i < count && code == VIDFRM_OK; i++)
        code = vidfrm_bits_put(bits, from[i], 8);
    return code;
}
