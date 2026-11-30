#include "piclock/base64.h"

#include "piclock/piclock.h"

static const char alphabet[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

size_t piclock_base64url_length(size_t bytes)
{
    return bytes / 3 * 4 + (bytes % 3 ? bytes % 3 + 1 : 0);
}

void piclock_base64url_encode(const uint8_t *in, size_t len, char *out)
{
    uint32_t held = 0;
    unsigned bits = 0;
    size_t i;

    for (i = 0; i < len; i++) {
        held = (held << 8) | in[i];
        bits += 8;
        while (bits >= 6) {
            bits -= 6;
            *out++ = alphabet[(held >> bits) & 63];
        }
    }
    if (bits)
        *out = alphabet[(held << (6 - bits)) & 63];
}

/* 0 to 63, or 64 for a character that is not of the alphabet. Written as
 * comparisons so that it does not lean on the letters being in one run. */
static unsigned value_of(char c)
{
    unsigned i;

    for (i = 0; i < 64; i++)
        if (alphabet[i] == c)
            return i;
    return 64;
}

int piclock_base64url_decode(const char *in, size_t len, uint8_t *out, size_t out_len)
{
    uint32_t held = 0;
    unsigned bits = 0, value;
    size_t i, written = 0;

    if (len != piclock_base64url_length(out_len))
        return PICLOCK_E_FORMAT;
    for (i = 0; i < len; i++) {
        value = value_of(in[i]);
        if (value > 63)
            return PICLOCK_E_FORMAT;
        held = (held << 6) | value;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out[written++] = (uint8_t)(held >> bits);
        }
    }
    /* What is left over belongs to no byte. If it is not zero the same
     * bytes have been spelt a second way. */
    if (held & ((UINT32_C(1) << bits) - 1))
        return PICLOCK_E_FORMAT;
    return PICLOCK_OK;
}
