#include "vidfrm/stream.h"

#include <string.h>

/* The id a frame's data lies behind where a caller gives none: the MD5 of
 * the text "Video::Frames frame data 1". */
static const uint8_t own_id[16] = {
    0xC7, 0xE4, 0xF9, 0xE9, 0x69, 0x38, 0xE0, 0xEF, 0xF1, 0x47, 0xC5, 0xED, 0x5C, 0x70, 0x5B, 0x5C
};

const uint8_t *vidfrm_sei_id(const uint8_t given[16])
{
    static const uint8_t none[16] = { 0 };

    return given && memcmp(given, none, 16) != 0 ? given : own_id;
}

/* The head, the kind, the longest size and the id are 277 bytes, and the
 * byte that ends the unit is one more. Half as much again is room for a
 * byte of 3 after every two of nought. */
size_t vidfrm_sei_room(uint32_t frame_data)
{
    return frame_data ? ((size_t)frame_data + 280) / 2 * 3 : 0;
}

/* User data that is not registered: message 5. */
#define USER_DATA 5

int vidfrm_sei_write(vidfrm_bytes *out, const uint8_t id[16], const uint8_t *data, size_t len)
{
    vidfrm_bits bits;
    size_t size = 16 + len;
    int code;

    /* A unit of kind 6 that no frame rests on: its nal_ref_idc is 0. */
    vidfrm_bits_begin(&bits, out);
    code = vidfrm_bits_put(&bits, VIDFRM_NAL_SEI, 8);
    bits.guard = 1;
    bits.bits  = 0;
    code |= vidfrm_bits_put(&bits, USER_DATA, 8);
    for (; size >= 255; size -= 255)
        code |= vidfrm_bits_put(&bits, 255, 8);
    code |= vidfrm_bits_put(&bits, (uint32_t)size, 8);
    code |= vidfrm_bits_bytes(&bits, id, 16);
    code |= vidfrm_bits_bytes(&bits, data, len);
    code |= vidfrm_nal_end(&bits);
    return code != VIDFRM_OK ? VIDFRM_E_MEMORY : VIDFRM_OK;
}

/* A number of a message: bytes of 255 summed, and the byte under 255 that
 * ends them. Answers 0 where the bytes run out first. */
static int summed(const uint8_t *at, size_t len, size_t *place, size_t *number)
{
    *number = 0;
    while (*place < len && at[*place] == 255) {
        *number += 255;
        ++*place;
    }
    if (*place >= len)
        return 0;
    *number += at[(*place)++];
    return 1;
}

int vidfrm_sei_find(const uint8_t *sample, size_t len, unsigned length_bytes, unsigned which,
                    uint8_t *room, size_t room_len, uint8_t id[16], size_t *found)
{
    size_t at = 0;

    *found = 0;
    if (length_bytes < 1 || length_bytes > 4)
        return 0;
    while (len - at >= length_bytes) {
        size_t unit = 0, n = 0, place = 0, i;
        unsigned zeros = 0;

        for (i = 0; i < length_bytes; i++)
            unit = (unit << 8) | sample[at + i];
        at += length_bytes;
        if (unit > len - at)
            return 0;
        if (!unit || (sample[at] & 31u) != VIDFRM_NAL_SEI || unit - 1 > room_len) {
            at += unit;
            continue;
        }
        /* What the unit holds, with each byte of 3 that was put in after
         * two of nought taken out. */
        for (i = 1; i < unit; i++) {
            uint8_t byte = sample[at + i];

            if (zeros >= 2 && byte == 3) {
                zeros = 0;
                continue;
            }
            zeros = byte ? 0 : zeros + 1;
            room[n++] = byte;
        }
        at += unit;
        /* Its messages, each passed by its size, until the byte that ends
         * the unit. A size that passes the unit ends the looking. */
        while (place < n && !(place == n - 1 && room[place] == 0x80)) {
            size_t kind, size;

            if (!summed(room, n, &place, &kind) || !summed(room, n, &place, &size) || size > n - place)
                return 0;
            if (kind == USER_DATA && size >= 16 && !which--) {
                memcpy(id, room + place, 16);
                memmove(room, room + place + 16, size - 16);
                *found = size - 16;
                return 1;
            }
            place += size;
        }
    }
    return 0;
}
