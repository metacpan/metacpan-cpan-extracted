#include "imgpix/encode.h"

/* The two sums a written file is checked by: the CRC-32 that ends each
 * chunk of a PNG, and the Adler-32 that ends a zlib stream. Each goes on
 * from where it left off, so a sum can be taken a piece at a time.
 *
 * The CRC is worked a bit at a time from its polynomial and has no table,
 * so nothing is made at run time and nothing large is compiled in. */

uint32_t imgpix_crc32(uint32_t crc, const uint8_t *bytes, size_t len)
{
    size_t i;
    int bit;

    if (!bytes)
        return crc;
    crc ^= UINT32_C(0xFFFFFFFF);
    for (i = 0; i < len; i++) {
        crc ^= bytes[i];
        for (bit = 0; bit < 8; bit++)
            crc = (crc >> 1) ^ (UINT32_C(0xEDB88320) & (UINT32_C(0) - (crc & 1)));
    }
    return crc ^ UINT32_C(0xFFFFFFFF);
}

/* The most bytes that can be added before the two halves are brought back
 * under 65521 with neither sum having passed 32 bits. */
#define PIECE 5552

uint32_t imgpix_adler32(uint32_t adler, const uint8_t *bytes, size_t len)
{
    uint32_t low = adler & 0xFFFF, high = (adler >> 16) & 0xFFFF;
    size_t piece;

    if (!bytes)
        return adler;
    while (len) {
        piece = len < PIECE ? len : PIECE;
        len  -= piece;
        while (piece--) {
            low  += *bytes++;
            high += low;
        }
        low  %= 65521;
        high %= 65521;
    }
    return (high << 16) | low;
}
