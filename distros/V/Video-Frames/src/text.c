#include "vidfrm/meta.h"

int vidfrm_text_held(const uint8_t *bytes, size_t len)
{
    size_t at = 0;

    while (at < len) {
        uint8_t first = bytes[at];
        uint32_t code, least;
        size_t more, n;

        if (first == 0)
            return 0;
        if (first < 0x80) {
            at++;
            continue;
        }
        if (first >= 0xC2 && first <= 0xDF) {
            more  = 1;
            code  = first & 0x1Fu;
            least = 0x80;
        } else if ((first & 0xF0) == 0xE0) {
            more  = 2;
            code  = first & 0x0Fu;
            least = 0x800;
        } else if (first >= 0xF0 && first <= 0xF4) {
            more  = 3;
            code  = first & 0x07u;
            least = 0x10000;
        } else {
            return 0;
        }
        if (len - at <= more)
            return 0;
        for (n = 1; n <= more; n++) {
            if ((bytes[at + n] & 0xC0) != 0x80)
                return 0;
            code = (code << 6) | (bytes[at + n] & 0x3Fu);
        }
        if (code < least || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF))
            return 0;
        at += more + 1;
    }
    return 1;
}

static uint32_t unit_at(const uint8_t *from, int little)
{
    return little ? (uint32_t)from[0] | ((uint32_t)from[1] << 8) : ((uint32_t)from[0] << 8) | from[1];
}

size_t vidfrm_text_from_utf16(const uint8_t *from, size_t len, int little, uint8_t *to)
{
    size_t at, out = 0;

    for (at = 0; len - at >= 2; at += 2) {
        uint32_t code = unit_at(from + at, little);
        uint8_t made[4];
        size_t count, n;

        if (code >= 0xD800 && code <= 0xDBFF && len - at >= 4) {
            uint32_t low = unit_at(from + at + 2, little);

            if (low >= 0xDC00 && low <= 0xDFFF) {
                code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                at += 2;
            }
        }
        if (code >= 0xD800 && code <= 0xDFFF)
            code = 0xFFFD;
        if (code == 0)
            break;
        if (code < 0x80) {
            made[0] = (uint8_t)code;
            count = 1;
        } else if (code < 0x800) {
            made[0] = (uint8_t)(0xC0 | (code >> 6));
            made[1] = (uint8_t)(0x80 | (code & 0x3F));
            count = 2;
        } else if (code < 0x10000) {
            made[0] = (uint8_t)(0xE0 | (code >> 12));
            made[1] = (uint8_t)(0x80 | ((code >> 6) & 0x3F));
            made[2] = (uint8_t)(0x80 | (code & 0x3F));
            count = 3;
        } else {
            made[0] = (uint8_t)(0xF0 | (code >> 18));
            made[1] = (uint8_t)(0x80 | ((code >> 12) & 0x3F));
            made[2] = (uint8_t)(0x80 | ((code >> 6) & 0x3F));
            made[3] = (uint8_t)(0x80 | (code & 0x3F));
            count = 4;
        }
        if (to)
            for (n = 0; n < count; n++)
                to[out + n] = made[n];
        out += count;
    }
    return out;
}
