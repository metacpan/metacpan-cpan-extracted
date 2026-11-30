#include "imgpix/pixels.h"

#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* A GIF into pixels: its first picture, laid on the screen the file says it
 * has. A GIF that moves is drawn as it first appears. What the first picture
 * does not cover, and the colour the file calls see-through, are clear. */

#define CODES 4096

static uint32_t le16(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8);
}

/* The data of a picture comes in blocks of up to 255 bytes, each with its
 * length before it, and a block of no length ends them. Codes are read out
 * of the blocks low bit first, with no regard for where one block ends. */
typedef struct {
    const uint8_t *bytes;
    size_t         len, at;
    uint32_t       left;      /* bytes of the block being read that are still to come */
    uint32_t       held;
    int            bits;
} blocks;

/* The next byte of the blocks, or -1 where they end: at the block of no
 * length, or where the file stops. Asked again after that it answers -1
 * again, since neither of those moves it on. */
static int next_byte(blocks *b)
{
    if (!b->left) {
        if (b->at >= b->len || !b->bytes[b->at])
            return -1;
        b->left = b->bytes[b->at++];
    }
    if (b->at >= b->len)
        return -1;
    b->left--;
    return b->bytes[b->at++];
}

static int next_code(blocks *b, int size)
{
    int byte, code;

    while (b->bits < size) {
        byte = next_byte(b);
        if (byte < 0)
            return -1;
        b->held |= (uint32_t)byte << b->bits;
        b->bits += 8;
    }
    code = (int)(b->held & ((UINT32_C(1) << size) - 1));
    b->held >>= size;
    b->bits  -= size;
    return code;
}

/* The numbers of a picture's pixels, want of them, out of its data. The
 * table of strings is the one every reader of these files keeps: a string
 * is an earlier string and one more pixel. */
static int unpacked(blocks *b, int least, uint8_t *index, size_t want)
{
    uint16_t before[CODES];
    uint8_t  last[CODES], pending[CODES + 1];
    size_t   have = 0, held;
    int clear = 1 << least, end = clear + 1, next = clear + 2, size = least + 1;
    int old = -1, code, taken, first = 0;

    while (have < want) {
        code = next_code(b, size);
        if (code < 0 || code == end)
            return IMGPIX_E_IMAGE;
        if (code == clear) {
            next = clear + 2;
            size = least + 1;
            old  = -1;
            continue;
        }
        if (old < 0) {
            if (code >= clear)
                return IMGPIX_E_IMAGE;
            index[have++] = (uint8_t)code;
            first = old = code;
            continue;
        }
        taken = code;
        held  = 0;
        if (code >= next) {
            if (code != next)
                return IMGPIX_E_IMAGE;
            pending[held++] = (uint8_t)first;
            code = old;
        }
        while (code >= clear) {
            /* A string is an earlier string and one pixel more, and the
             * earlier one has the lower number. So this walk goes down
             * through numbers that were given, never meets the two codes
             * that are no string, and ends at an entry of the table in
             * fewer steps than there are numbers. No file can make it do
             * otherwise: every code that comes here was held, above, to
             * the numbers given so far. The test stays for the day a change
             * to those lines lets one through, since what it guards is the
             * room of pending.
             # uncoverable branch true */
            if (code == clear || code == end || held >= CODES)
                return IMGPIX_E_IMAGE; /* # uncoverable statement */
            pending[held++] = last[code];
            code = before[code];
        }
        first = code;
        pending[held++] = (uint8_t)code;
        while (held && have < want)
            index[have++] = pending[--held];
        if (next < CODES) {
            before[next] = (uint16_t)old;
            last[next]   = (uint8_t)first;
            next++;
            if (next == (1 << size) && size < 12)
                size++;
        }
        old = taken;
    }
    return IMGPIX_OK;
}

/* The row a picture's nth row of data belongs on. One that is interlaced
 * comes in four passes: every eighth row, the ones half way between, the
 * ones between those, and every other row. The first three are asked in
 * turn whether the row is theirs. One that is none of theirs is the
 * fourth's, which has every row the others left. */
static uint32_t row_of(uint32_t nth, uint32_t rows, int interlaced)
{
    static const uint32_t from[3] = { 0, 4, 2 }, step[3] = { 8, 8, 4 };
    uint32_t in_pass;
    int pass;

    if (!interlaced)
        return nth;
    for (pass = 0; pass < 3; pass++) {
        in_pass = rows > from[pass] ? (rows - from[pass] + step[pass] - 1) / step[pass] : 0;
        if (nth < in_pass)
            return from[pass] + nth * step[pass];
        nth -= in_pass;
    }
    return 1 + nth * 2;
}

int imgpix_gif_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out)
{
    const uint8_t *table = NULL, *colour;
    uint8_t *index = NULL, *to;
    blocks data;
    size_t at = 13, size;
    uint32_t width, height, colours = 0, left, top, wide, high, x, y, row, value;
    int code = IMGPIX_OK, clear = -1, flags, least, found = 0;

    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    if (len < 13 || (memcmp(bytes, "GIF87a", 6) != 0 && memcmp(bytes, "GIF89a", 6) != 0))
        return IMGPIX_E_IMAGE;
    width  = le16(bytes + 6);
    height = le16(bytes + 8);
    if (bytes[10] & 0x80) {
        colours = UINT32_C(2) << (bytes[10] & 7);
        if (len - at < (size_t)colours * 3)
            return IMGPIX_E_IMAGE;
        table = bytes + at;
        at += (size_t)colours * 3;
    }

    /* To the first picture, past whatever is said before it. The one thing
     * said that matters is which colour is see-through. */
    while (!found) {
        if (len - at < 1)
            return IMGPIX_E_IMAGE;
        if (bytes[at] == 0x2C) {
            found = 1;
        } else if (bytes[at] == 0x21) {
            if (len - at < 3)
                return IMGPIX_E_IMAGE;
            if (bytes[at + 1] == 0xF9 && bytes[at + 2] == 4 && len - at >= 7)
                clear = bytes[at + 3] & 1 ? bytes[at + 6] : -1;
            at += 2;
            while (at < len && bytes[at]) {
                if (len - at < (size_t)bytes[at] + 1)
                    return IMGPIX_E_IMAGE;
                at += (size_t)bytes[at] + 1;
            }
            if (at >= len)
                return IMGPIX_E_IMAGE;
            at++;
        } else {
            return IMGPIX_E_IMAGE;
        }
    }
    if (len - at < 11)
        return IMGPIX_E_IMAGE;
    left  = le16(bytes + at + 1);
    top   = le16(bytes + at + 3);
    wide  = le16(bytes + at + 5);
    high  = le16(bytes + at + 7);
    flags = bytes[at + 9];
    at += 10;
    if (flags & 0x80) {
        colours = UINT32_C(2) << (flags & 7);
        if (len - at < (size_t)colours * 3 + 1)
            return IMGPIX_E_IMAGE;
        table = bytes + at;
        at += (size_t)colours * 3;
    }
    least = bytes[at++];
    if (!table || !wide || !high || least < 2 || least > 8)
        return IMGPIX_E_IMAGE;

    code = imgpix_pixels_make(out, width, height, most);
    size = (size_t)wide * high;
    if (code == IMGPIX_OK && (uint64_t)wide * high > most)
        code = IMGPIX_E_MEMORY;
    if (code == IMGPIX_OK) {
        index = (uint8_t *)imgpix_malloc(size);
        if (!index)
            code = IMGPIX_E_MEMORY;
    }
    if (code == IMGPIX_OK) {
        memset(&data, 0, sizeof data);
        data.bytes = bytes;
        data.len   = len;
        data.at    = at;
        code = unpacked(&data, least, index, size);
    }
    if (code == IMGPIX_OK) {
        for (y = 0; y < high; y++) {
            row = top + row_of(y, high, flags & 0x40);
            if (row >= height)
                continue;
            for (x = 0; x < wide && left + x < width; x++) {
                value = index[(size_t)y * wide + x];
                if ((int)value == clear)
                    continue;
                to = out->rgba + ((size_t)row * width + left + x) * 4;
                if (value < colours) {
                    colour = table + (size_t)value * 3;
                    to[0] = colour[0];
                    to[1] = colour[1];
                    to[2] = colour[2];
                }
                to[3] = 255;
            }
        }
    }
    if (index) {
        imgpix_wipe(index, size);
        imgpix_free(index);
    }
    if (code != IMGPIX_OK)
        imgpix_pixels_free(out);
    return code;
}
