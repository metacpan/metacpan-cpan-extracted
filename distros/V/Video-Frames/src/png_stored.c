#include "vidfrm/show.h"

#include <string.h>

/* A PNG whose data is stored and not packed: a row is a byte of 0 and its
 * pixels, and the rows are cut into blocks of at most 65,535 bytes. */

#define BLOCK_MOST 65535u

static size_t raw_size(uint32_t width, uint32_t height)
{
    return (size_t)height * (1 + (size_t)width * 3);
}

size_t vidfrm_png_stored_size(uint32_t width, uint32_t height)
{
    size_t raw = raw_size(width, height), blocks = (raw + BLOCK_MOST - 1) / BLOCK_MOST;

    /* The eight bytes that begin a PNG, IHDR, IDAT round a zlib stream of
     * stored blocks, and IEND. */
    return 8 + 25 + 12 + 2 + blocks * 5 + raw + 4 + 12;
}

static void put32(uint8_t *to, uint32_t value)
{
    to[0] = (uint8_t)(value >> 24);
    to[1] = (uint8_t)(value >> 16);
    to[2] = (uint8_t)(value >> 8);
    to[3] = (uint8_t)value;
}

static uint32_t crc_of(const uint8_t *bytes, size_t count)
{
    uint32_t table[256], crc = 0xFFFFFFFFu;
    unsigned n, k;

    for (n = 0; n < 256; n++) {
        uint32_t c = n;

        for (k = 0; k < 8; k++)
            c = c & 1 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
        table[n] = c;
    }
    while (count--)
        crc = table[(crc ^ *bytes++) & 0xFF] ^ (crc >> 8);
    return crc ^ 0xFFFFFFFFu;
}

/* A chunk closed: the length before its name, and the check after its
 * data. at is where its length is, and len how much data it has. */
static void chunk(uint8_t *at, size_t len)
{
    put32(at, (uint32_t)len);
    put32(at + 8 + len, crc_of(at + 4, len + 4));
}

size_t vidfrm_png_stored(uint8_t *to, const uint8_t *rgb, uint32_t width, uint32_t height)
{
    size_t raw = raw_size(width, height), row_len = 1 + (size_t)width * 3, done = 0, at;
    uint32_t a = 1, b = 0;
    uint8_t *data;

    memcpy(to, "\x89PNG\r\n\x1a\n", 8);
    memcpy(to + 12, "IHDR", 4);
    put32(to + 16, width);
    put32(to + 20, height);
    memcpy(to + 24, "\x08\x02\x00\x00\x00", 5);    /* eight bits, colour, nothing else */
    chunk(to + 8, 13);
    at = 33;
    memcpy(to + at + 4, "IDAT", 4);
    data = to + at + 8;
    *data++ = 0x78;
    *data++ = 0x01;
    while (done < raw) {
        size_t some = raw - done > BLOCK_MOST ? BLOCK_MOST : raw - done, i;

        *data++ = done + some == raw;
        *data++ = (uint8_t)some;
        *data++ = (uint8_t)(some >> 8);
        *data++ = (uint8_t)~some;
        *data++ = (uint8_t)(~some >> 8);
        for (i = 0; i < some; i++, done++) {
            size_t in_row = done % row_len;
            uint8_t byte = in_row ? rgb[(done / row_len) * (size_t)width * 3 + in_row - 1] : 0;

            *data++ = byte;
            a += byte;
            b += a;
            /* Before either sum can pass 32 bits. */
            if ((done & 4095) == 4095) {
                a %= 65521u;
                b %= 65521u;
            }
        }
    }
    put32(data, ((b % 65521u) << 16) | (a % 65521u));
    data += 4;
    chunk(to + at, (size_t)(data - (to + at + 8)));
    at = (size_t)(data - to) + 4;
    memcpy(to + at + 4, "IEND", 4);
    chunk(to + at, 0);
    return at + 12;
}
