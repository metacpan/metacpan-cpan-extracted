#include "imgpix/encode.h"

#include "imgpix/imgpix.h"

#include <string.h>

/* A BMP from pixels. Nothing in one is packed, so it is two headers and
 * then the pixels, a row at a time from the bottom of the picture: blue,
 * green, red, and in the second form how solid.
 *
 * There are two forms, and the pixels choose between them. Where every
 * pixel is solid: the header of 40 bytes and 24 bits a pixel, each row
 * filled out to a multiple of four bytes with noughts. Otherwise: the
 * header of 108 bytes, which has masks that say where each of the four is
 * kept, and 32 bits a pixel. A reader that knows nothing of masks shows the
 * second form as wholly solid, which is why the first is written whenever
 * it holds the picture.
 *
 * The pixels are read twice: once to learn whether all are solid, and once
 * to write the rows. No memory is asked for but the bytes of the file,
 * whose length is known before the first of them is written. src/bmp.c
 * reads a BMP and shares no line with this. */

/* The longest file: its header keeps its length in 32 bits. */
#define MOST UINT64_C(4294967295)

#define FILE_HEAD   14      /* the header every BMP begins with */
#define PLAIN_HEAD  40      /* the header of the form of 24 bits */
#define MASKED_HEAD 108     /* the header of the form of 32 bits */

static void two(uint8_t *to, uint32_t value)
{
    to[0] = (uint8_t)value;
    to[1] = (uint8_t)(value >> 8);
}

static void four(uint8_t *to, uint32_t value)
{
    to[0] = (uint8_t)value;
    to[1] = (uint8_t)(value >> 8);
    to[2] = (uint8_t)(value >> 16);
    to[3] = (uint8_t)(value >> 24);
}

/* The bytes of one row in the file: three for a pixel filled out to a
 * multiple of four, or four for a pixel. */
static uint64_t row_of(uint32_t width, int solid)
{
    return solid ? (((uint64_t)width * 3 + 3) / 4) * 4 : (uint64_t)width * 4;
}

/* Worked in 64 bits, and by a division, so that no sum of sizes is ever
 * larger than the number it is kept in. A side over 2,147,483,647, which is
 * the longest the header can say, needs no test of its own: a row of that
 * many pixels, or that many rows of one, is a longer file than there can
 * be. */
uint64_t imgpix_bmp_size(uint32_t width, uint32_t height, int solid)
{
    uint64_t head = FILE_HEAD + (uint64_t)(solid ? PLAIN_HEAD : MASKED_HEAD);
    uint64_t row  = row_of(width, solid);

    if (!width || !height || row > (MOST - head) / height)
        return 0;
    return head + row * height;
}

int imgpix_bmp_write(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_bytes *out)
{
    const uint8_t *from;
    uint8_t *to;
    uint64_t size;
    size_t pixels, row, fill, i;
    uint32_t head, x, y;
    int solid = 1, code;

    if (!rgba || !out)
        return IMGPIX_E_ARGUMENT;
    /* A picture too large for the smaller of the two forms is too large for
     * both. That much is known from its sides, so it is refused before a
     * pixel is looked at. */
    if (!imgpix_bmp_size(width, height, 1))
        return IMGPIX_E_ARGUMENT;
    /* More pixels than a size can count four bytes of are more than anyone
     * holds. Only where a size is 32 bits can a picture whose file is short
     * enough be so many.
     # uncoverable branch true class:ignore_covered_err */
    if ((uint64_t)width * height > (uint64_t)(SIZE_MAX / 4))
        return IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
    pixels = (size_t)width * height;
    for (i = 0; i < pixels && solid; i++)
        solid = rgba[4 * i + 3] == 255;
    size = imgpix_bmp_size(width, height, solid);
    if (!size)
        return IMGPIX_E_ARGUMENT;
    /* A file is under 4 GiB, which a size of 64 bits always counts.
     # uncoverable branch true class:ignore_covered_err */
    if (size > (uint64_t)SIZE_MAX)
        return IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
    code = imgpix_bytes_room(out, (size_t)size);
    if (code != IMGPIX_OK)
        return code;

    /* The room is whatever memory it was given, so every byte of the file
     * is written here, the noughts among them. */
    head = FILE_HEAD + (uint32_t)(solid ? PLAIN_HEAD : MASKED_HEAD);
    row  = (size_t)row_of(width, solid);
    to   = out->at + out->len;
    memset(to, 0, head);
    to[0] = 'B';
    to[1] = 'M';
    four(to + 2, (uint32_t)size);
    four(to + 10, head);
    four(to + 14, head - FILE_HEAD);
    four(to + 18, width);
    four(to + 22, height);
    two(to + 26, 1);
    two(to + 28, solid ? 24 : 32);
    /* 0 is pixels as they are, and 3 is pixels as the masks say. */
    four(to + 30, solid ? 0 : 3);
    four(to + 34, (uint32_t)(size - head));
    if (!solid) {
        four(to + 54, UINT32_C(0x00FF0000));
        four(to + 58, UINT32_C(0x0000FF00));
        four(to + 62, UINT32_C(0x000000FF));
        four(to + 66, UINT32_C(0xFF000000));
        /* After the masks the header says what colours its numbers are: a
         * word for the kind, then 36 bytes of primaries and three numbers
         * of gamma. All of it is left as noughts. For the kind, 0 is the
         * one value the format gives a header of this length, and a reader
         * that holds a file to the format opens no other: the names a
         * longer header has for the colours of a screen are not this
         * one's. With noughts after it, readers take no more as said than
         * the pixels themselves. */
    }
    to += head;

    fill = solid ? row - (size_t)width * 3 : 0;
    for (y = height; y-- > 0;) {
        from = rgba + (size_t)y * width * 4;
        for (x = 0; x < width; x++, from += 4) {
            *to++ = from[2];
            *to++ = from[1];
            *to++ = from[0];
            if (!solid)
                *to++ = from[3];
        }
        for (i = 0; i < fill; i++)
            *to++ = 0;
    }
    out->len += (size_t)size;
    return IMGPIX_OK;
}
