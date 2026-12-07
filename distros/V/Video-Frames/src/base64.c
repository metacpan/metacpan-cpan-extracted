#include "vidfrm/show.h"

size_t vidfrm_base64_size(size_t count)
{
    return (count + 2) / 3 * 4;
}

size_t vidfrm_base64(uint8_t *to, const uint8_t *from, size_t count)
{
    static const char letters[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    size_t made = 0;

    for (; count >= 3; count -= 3, from += 3) {
        uint32_t three = ((uint32_t)from[0] << 16) | ((uint32_t)from[1] << 8) | from[2];

        to[made++] = (uint8_t)letters[three >> 18];
        to[made++] = (uint8_t)letters[(three >> 12) & 63];
        to[made++] = (uint8_t)letters[(three >> 6) & 63];
        to[made++] = (uint8_t)letters[three & 63];
    }
    if (count) {
        uint32_t three = ((uint32_t)from[0] << 16) | (count == 2 ? (uint32_t)from[1] << 8 : 0);

        to[made++] = (uint8_t)letters[three >> 18];
        to[made++] = (uint8_t)letters[(three >> 12) & 63];
        to[made++] = (uint8_t)(count == 2 ? letters[(three >> 6) & 63] : '=');
        to[made++] = '=';
    }
    return made;
}
