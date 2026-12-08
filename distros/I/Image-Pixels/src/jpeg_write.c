#include "imgpix/encode.h"

#include "imgpix/image.h"
#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* A JPEG from pixels: the baseline kind, at 8 bits a sample, in one scan,
 * with the tables of codes the standard gives in its Annex K.
 *
 * It is the one kind written here that does not keep the pixels it is
 * given, so no reading of it can say whether it is right. Every step is
 * therefore the arithmetic of the common JPEG library, in whole numbers,
 * and the aim is that the same pixels at the same settings are the very
 * bytes that library's own program writes: which lays each step beside
 * something from outside. The steps, in their order:
 *
 *   a pixel that is not solid is laid on a colour
 *   red, green and blue become brightness and two of colour
 *   the two of colour are halved both ways, unless they are kept whole
 *   each is cut into blocks of 8 by 8, the edges of the picture repeated
 *   each block is transformed, and each of its 64 values divided
 *   the values are written in the codes of Annex K
 *
 * A picture that is grey in every pixel has brightness alone. src/jpeg.c
 * reads a JPEG and shares no line with this. */

#define LONGEST 65535u      /* the longest side: the frame keeps a side in 16 bits */
#define USUAL   85          /* the quality where none is asked for */

/* Where each of a block's 64 values comes when they are written in the
 * order the format has, from the corner out. */
static const uint8_t order[64] = {
    0,  1,  8,  16, 9,  2,  3,  10, 17, 24, 32, 25, 18, 11, 4,  5,  12, 19, 26, 33, 40, 48,
    41, 34, 27, 20, 13, 6,  7,  14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23,
    30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63
};

/* The divisors of Annex K, for brightness and for colour, a row at a time.
 * A quality scales them. */
static const uint8_t divisors[2][64] = {
    { 16, 11, 10, 16, 24,  40,  51,  61,  12, 12, 14, 19, 26,  58,  60,  55,
      14, 13, 16, 24, 40,  57,  69,  56,  14, 17, 22, 29, 51,  87,  80,  62,
      18, 22, 37, 56, 68,  109, 103, 77,  24, 35, 55, 64, 81,  104, 113, 92,
      49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99 },
    { 17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99,
      24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
      99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
      99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99 }
};

/* The tables of codes of Annex K: how many codes there are of each length
 * from 1 bit to 16, and then the values they stand for, shortest first.
 * Two for the first value of a block, which is coded as its distance from
 * the one before, and two for the other 63. */
static const uint8_t first_counts[2][16] = {
    { 0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0 },
    { 0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0 }
};
static const uint8_t first_values[12] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 };

static const uint8_t rest_counts[2][16] = {
    { 0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 125 },
    { 0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 119 }
};
static const uint8_t rest_values[2][162] = {
    { 0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71,
      0x14, 0x32, 0x81, 0x91, 0xa1, 0x08, 0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72,
      0x82, 0x09, 0x0a, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x34, 0x35, 0x36, 0x37,
      0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
      0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x83,
      0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3,
      0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3,
      0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2,
      0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa },
    { 0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71, 0x13, 0x22,
      0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15, 0x62, 0x72, 0xd1,
      0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x35, 0x36,
      0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
      0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a,
      0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a,
      0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba,
      0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda,
      0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa }
};

/* A table of codes as it is written with: for each value, its code and how
 * many bits that is. */
typedef struct {
    uint16_t code[256];
    uint8_t  bits[256];
} codes;

/* All that one writing holds. It is asked for once, with the rows after it
 * in the same block, and is wiped before it is given back. */
typedef struct {
    uint32_t width, height;
    /* One component for a picture that is grey, three for any other. The
     * colour at half size both ways, or whole. A unit is as many pixels a
     * side as hold one block of the smallest component: 16 when colour is
     * halved, and 8. across and down count the units, and wide is the
     * pixels in a row of them. */
    int      parts, halved;
    uint32_t unit, across, down;
    size_t   wide;
    /* The blocks of brightness that have picture in them, across and down. */
    uint32_t bright_across, bright_down;
    uint8_t  over[3];
    uint16_t divisor[2][64];
    codes    first[2], rest[2];
    /* The rows of one row of units. Brightness at full size, unit rows of
     * it. The two of colour at full size: two rows where they are halved,
     * which is all that one halving needs, and 8 where they are not. And
     * where they are halved, 8 rows of each at half size. */
    uint8_t *bright, *blue, *red, *blue_half, *red_half;
    /* The first value of the block before, for each component. */
    int      before[3];
    /* A block as it is transformed, and the blocks of one unit's brightness
     * once they are divided. They are here so that they are wiped with the
     * rest. */
    int64_t  work[64];
    int      block[4][64];
    /* Bits not yet written: the next goes below the lowest of them. */
    imgpix_bytes *out;
    uint32_t held;
    int      count;
    /* What the file is to say beside its pixels, or NULL. */
    const imgpix_meta *meta;
} jpeg;

/* ---- the marks -------------------------------------------------------------- */

static int two_put(imgpix_bytes *out, uint32_t value)
{
    uint8_t b[2];

    b[0] = (uint8_t)(value >> 8);
    b[1] = (uint8_t)value;
    return imgpix_bytes_put(out, b, 2);
}

/* A mark and the length that follows it, which counts itself. */
static int mark(imgpix_bytes *out, int which, size_t len)
{
    uint8_t b[2];
    int code;

    b[0] = 0xFF;
    b[1] = (uint8_t)which;
    code = imgpix_bytes_put(out, b, 2);
    return code == IMGPIX_OK ? two_put(out, (uint32_t)len + 2) : code;
}

/* The divisors a quality gives, as the common library scales them: a scale
 * of 5000 / quality below 50 and of 200 - 2 * quality from 50 up, each
 * divisor (base * scale + 50) / 100, and none below 1 or above 255. */
static void divisors_made(jpeg *j, int quality)
{
    long scale = quality < 50 ? 5000 / quality : 200 - 2 * quality, value;
    int which, k;

    for (which = 0; which < 2; which++)
        for (k = 0; k < 64; k++) {
            value = ((long)divisors[which][k] * scale + 50) / 100;
            j->divisor[which][k] = (uint16_t)(value < 1 ? 1 : value > 255 ? 255 : value);
        }
}

/* The codes of a table, from its counts and its values: the shortest
 * first, each one more than the last, and a nought added at each step to a
 * longer length. */
static void codes_made(codes *c, const uint8_t *counts, const uint8_t *values)
{
    unsigned code = 0;
    int len, n, at = 0;

    memset(c, 0, sizeof *c);
    for (len = 1; len <= 16; len++) {
        for (n = 0; n < counts[len - 1]; n++, at++) {
            c->code[values[at]] = (uint16_t)code++;
            c->bits[values[at]] = (uint8_t)len;
        }
        code <<= 1;
    }
}

static int table_put(imgpix_bytes *out, int which, const uint8_t *counts, const uint8_t *values, size_t n)
{
    uint8_t named = (uint8_t)which;
    int code = mark(out, 0xC4, 1 + 16 + n);

    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, &named, 1);
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, counts, 16);
    return code == IMGPIX_OK ? imgpix_bytes_put(out, values, n) : code;
}

/* A segment of something said beside the pixels: its mark, the words that
 * say what it holds, and what it holds. */
static int said_put(imgpix_bytes *out, int which, const char *words, size_t words_len, const uint8_t *holds, size_t len)
{
    int code = mark(out, which, words_len + len);

    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, words, words_len);
    return code == IMGPIX_OK ? imgpix_bytes_put(out, holds, len) : code;
}

/* What the file says beside its pixels, each thing that a JPEG can hold in
 * a segment of its own: an Exif block, a packet, a profile, and each piece
 * of text that is a comment. A profile longer than a segment is cut into
 * pieces, each of which says which it is and how many there are. */
static int meta_put(imgpix_bytes *out, const imgpix_meta *m)
{
    static const char block[6] = { 'E', 'x', 'i', 'f', 0, 0 }, packet[29] = "http://ns.adobe.com/xap/1.0/";
    char piece[14] = "ICC_PROFILE";
    size_t at, n, i, pieces;
    int code = IMGPIX_OK;

    if (!m)
        return IMGPIX_OK;
    if (m->exif_len && imgpix_meta_fit(IMGPIX_IMAGE_JPEG, m, IMGPIX_META_EXIF, 0) == IMGPIX_FITS)
        code = said_put(out, 0xE1, block, sizeof block, m->exif, m->exif_len);
    if (code == IMGPIX_OK && m->xmp_len && imgpix_meta_fit(IMGPIX_IMAGE_JPEG, m, IMGPIX_META_XMP, 0) == IMGPIX_FITS)
        code = said_put(out, 0xE1, packet, sizeof packet, m->xmp, m->xmp_len);
    if (imgpix_meta_coloured(IMGPIX_IMAGE_JPEG, m)) {
        pieces = (m->icc_len + IMGPIX_JPEG_ICC_PIECE - 1) / IMGPIX_JPEG_ICC_PIECE;
        for (i = 0, at = 0; i < pieces && code == IMGPIX_OK; i++, at += n) {
            n = m->icc_len - at < IMGPIX_JPEG_ICC_PIECE ? m->icc_len - at : IMGPIX_JPEG_ICC_PIECE;
            piece[12] = (char)(i + 1);
            piece[13] = (char)pieces;
            code = said_put(out, 0xE2, piece, sizeof piece, m->icc + at, n);
        }
    }
    for (i = 0; i < m->texts && code == IMGPIX_OK; i++)
        if (imgpix_meta_fit(IMGPIX_IMAGE_JPEG, m, IMGPIX_META_TEXT, i) == IMGPIX_FITS)
            code = said_put(out, 0xFE, NULL, 0, m->text[i].text, m->text[i].text_len);
    return code;
}

/* All that comes before the scan: the start, the block that says what kind
 * of JPEG this is, what is said beside the pixels, the divisors, the frame,
 * the tables of codes, and the head of the scan. */
static int head_put(jpeg *j)
{
    static const uint8_t named[14] = { 'J', 'F', 'I', 'F', 0, 1, 1, 0, 0, 1, 0, 1, 0, 0 };
    imgpix_bytes *out = j->out;
    uint8_t b[64];
    int code, which, k, tables = j->parts == 1 ? 1 : 2;

    b[0] = 0xFF;
    b[1] = 0xD8;
    code = imgpix_bytes_put(out, b, 2);
    if (code == IMGPIX_OK)
        code = mark(out, 0xE0, sizeof named);
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, named, sizeof named);
    if (code == IMGPIX_OK)
        code = meta_put(out, j->meta);
    for (which = 0; which < tables && code == IMGPIX_OK; which++) {
        code = mark(out, 0xDB, 65);
        b[0] = (uint8_t)which;
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, b, 1);
        for (k = 0; k < 64; k++)
            b[k] = (uint8_t)j->divisor[which][order[k]];
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, b, 64);
    }
    /* The frame: 8 bits a sample, the sides, and for each component its
     * number, how many of it there are to a unit each way, and which
     * divisors it has. */
    if (code == IMGPIX_OK)
        code = mark(out, 0xC0, 6 + 3 * (size_t)j->parts);
    b[0] = 8;
    b[1] = (uint8_t)(j->height >> 8);
    b[2] = (uint8_t)j->height;
    b[3] = (uint8_t)(j->width >> 8);
    b[4] = (uint8_t)j->width;
    b[5] = (uint8_t)j->parts;
    for (k = 0; k < j->parts; k++) {
        b[6 + 3 * k] = (uint8_t)(k + 1);
        b[7 + 3 * k] = (uint8_t)(k == 0 && j->halved ? 0x22 : 0x11);
        b[8 + 3 * k] = (uint8_t)(k ? 1 : 0);
    }
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, b, 6 + 3 * (size_t)j->parts);
    for (which = 0; which < tables && code == IMGPIX_OK; which++) {
        code = table_put(out, which, first_counts[which], first_values, sizeof first_values);
        if (code == IMGPIX_OK)
            code = table_put(out, 0x10 | which, rest_counts[which], rest_values[which], sizeof rest_values[which]);
    }
    /* The scan: each component and its two tables, then that it holds all
     * 64 values of every block, whole. */
    if (code == IMGPIX_OK)
        code = mark(out, 0xDA, 4 + 2 * (size_t)j->parts);
    b[0] = (uint8_t)j->parts;
    for (k = 0; k < j->parts; k++) {
        b[1 + 2 * k] = (uint8_t)(k + 1);
        b[2 + 2 * k] = (uint8_t)(k ? 0x11 : 0x00);
    }
    b[1 + 2 * j->parts] = 0;
    b[2 + 2 * j->parts] = 63;
    b[3 + 2 * j->parts] = 0;
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, b, 4 + 2 * (size_t)j->parts);
    imgpix_wipe(b, sizeof b);
    return code;
}

/* ---- the bits ----------------------------------------------------------------- */

/* The most that one block can come to: a code of 16 bits and a value of 11
 * for each of its 64, and every byte of that followed by another. */
#define BLOCK_MOST 512

/* Bits put below those that are held, and whole bytes written from the top.
 * A byte of 0xFF in a scan would be read as the beginning of a mark, so it
 * is followed by one of 0x00. There is room for them: it was asked for
 * before the block. */
static void bits_put(jpeg *j, uint32_t value, int count)
{
    imgpix_bytes *out = j->out;
    uint8_t byte;

    j->held   = (j->held << count) | (value & ((UINT32_C(1) << count) - 1));
    j->count += count;
    while (j->count >= 8) {
        byte = (uint8_t)(j->held >> (j->count - 8));
        out->at[out->len++] = byte;
        if (byte == 0xFF)
            out->at[out->len++] = 0;
        j->count -= 8;
    }
    j->held &= (UINT32_C(1) << j->count) - 1;
}

/* How many bits a number takes: 0 for nought. */
static int bits_of(int value)
{
    int n = 0;

    for (; value; value >>= 1)
        n++;
    return n;
}

/* A value of a block as the format writes one: how many bits its size
 * takes, and then that many bits, which are the value itself where it is
 * above nought and one less than it, cut to those bits, where it is below. */
static void value_put(jpeg *j, const codes *c, int run, int value)
{
    int size = bits_of(value < 0 ? -value : value);
    int named = (run << 4) | size;

    bits_put(j, c->code[named], c->bits[named]);
    if (size)
        bits_put(j, (uint32_t)(value < 0 ? value - 1 : value), size);
}

/* One block: its first value as its distance from the first of the block
 * before in the same component, then the other 63 in the format's order,
 * each with the count of noughts before it. Sixteen noughts in a row have
 * a code of their own, and noughts to the end of the block have another. */
static int block_put(jpeg *j, const int *block, int part)
{
    const codes *first = &j->first[part ? 1 : 0], *rest = &j->rest[part ? 1 : 0];
    int code = imgpix_bytes_room(j->out, BLOCK_MOST), k, run = 0, value;

    if (code != IMGPIX_OK)
        return code;
    value_put(j, first, 0, block[0] - j->before[part]);
    j->before[part] = block[0];
    for (k = 1; k < 64; k++) {
        value = block[order[k]];
        if (!value) {
            run++;
            continue;
        }
        for (; run > 15; run -= 16)
            bits_put(j, rest->code[0xF0], rest->bits[0xF0]);
        value_put(j, rest, run, value);
        run = 0;
    }
    if (run)
        bits_put(j, rest->code[0], rest->bits[0]);
    return IMGPIX_OK;
}

/* ---- a block ------------------------------------------------------------------ */

/* A number divided by 2 to the n and rounded down, below nought as above
 * it. C leaves it to the compiler what a shift does to a number below
 * nought, and the bytes written here are to be the same under every one. */
static int64_t floored(int64_t value, int n)
{
    return value >= 0 ? value >> n : -((-value + ((int64_t)1 << n) - 1) >> n);
}

/* The same, rounded to the nearest. */
static int64_t scaled(int64_t value, int n)
{
    return floored(value + ((int64_t)1 << (n - 1)), n);
}

/* The numbers of the transform: each is a cosine, or a sum of them, times
 * 2 to the 13th. */
#define C_0_298631336 2446
#define C_0_390180644 3196
#define C_0_541196100 4433
#define C_0_765366865 6270
#define C_0_899976223 7373
#define C_1_175875602 9633
#define C_1_501321110 12299
#define C_1_847759065 15137
#define C_1_961570560 16069
#define C_2_053119869 16819
#define C_2_562915447 20995
#define C_3_072711026 25172

/* Eight values transformed, in place, step apart. It is done to every row
 * of a block and then to every column. The first time the values are left
 * 4 times too large, which keeps two more bits of them for the second, and
 * the second takes that out again. What is left is 8 times the transform,
 * which the dividing allows for. */
static void eight(int64_t *v, int step, int second)
{
    int64_t t0 = v[0] + v[7 * step], t7 = v[0] - v[7 * step];
    int64_t t1 = v[step] + v[6 * step], t6 = v[step] - v[6 * step];
    int64_t t2 = v[2 * step] + v[5 * step], t5 = v[2 * step] - v[5 * step];
    int64_t t3 = v[3 * step] + v[4 * step], t4 = v[3 * step] - v[4 * step];
    int64_t t10 = t0 + t3, t13 = t0 - t3, t11 = t1 + t2, t12 = t1 - t2;
    int64_t z1, z2, z3, z4, z5;
    int down = second ? 13 + 2 : 13 - 2;

    if (second) {
        v[0]        = scaled(t10 + t11, 2);
        v[4 * step] = scaled(t10 - t11, 2);
    } else {
        v[0]        = (t10 + t11) * 4;
        v[4 * step] = (t10 - t11) * 4;
    }
    z1 = (t12 + t13) * C_0_541196100;
    v[2 * step] = scaled(z1 + t13 * C_0_765366865, down);
    v[6 * step] = scaled(z1 - t12 * C_1_847759065, down);

    z1 = t4 + t7;
    z2 = t5 + t6;
    z3 = t4 + t6;
    z4 = t5 + t7;
    z5 = (z3 + z4) * C_1_175875602;
    t4 *= C_0_298631336;
    t5 *= C_2_053119869;
    t6 *= C_3_072711026;
    t7 *= C_1_501321110;
    z1 *= -C_0_899976223;
    z2 *= -C_2_562915447;
    z3 = z3 * -C_1_961570560 + z5;
    z4 = z4 * -C_0_390180644 + z5;
    v[7 * step] = scaled(t4 + z1 + z3, down);
    v[5 * step] = scaled(t5 + z2 + z4, down);
    v[3 * step] = scaled(t6 + z2 + z3, down);
    v[step]     = scaled(t7 + z1 + z4, down);
}

/* A block of 8 by 8 samples, the first at from and each row a stride after
 * the last, transformed and divided. 128 is taken from each sample first,
 * so that they lie about nought. Each value is then divided by its divisor
 * and rounded to the nearest, a half going away from nought: the dividing
 * is done on the size of the value, since C rounds one way above nought and
 * leaves the other to the compiler. */
static void block_made(jpeg *j, const uint8_t *from, size_t stride, int which, int *block)
{
    int64_t *v = j->work, size, by;
    int x, y, k;

    for (y = 0; y < 8; y++)
        for (x = 0; x < 8; x++)
            v[8 * y + x] = (int64_t)from[stride * (size_t)y + (size_t)x] - 128;
    for (y = 0; y < 8; y++)
        eight(v + 8 * y, 1, 0);
    for (x = 0; x < 8; x++)
        eight(v + x, 8, 1);
    for (k = 0; k < 64; k++) {
        by   = (int64_t)j->divisor[which][k] * 8;
        size = ((v[k] < 0 ? -v[k] : v[k]) + by / 2) / by;
        block[k] = (int)(v[k] < 0 ? -size : size);
    }
}

/* A block that holds no picture. Where colour is halved a unit has four
 * blocks of brightness, and a picture may end before the second across or
 * the second down. Such a block is all noughts but its first value, which
 * is the first of the block before it: so it costs the fewest bits there
 * are, and a reader, which cuts it off, never shows it. */
static void block_empty(int *block, int first)
{
    memset(block, 0, 64 * sizeof *block);
    block[0] = first;
}

/* ---- the rows ----------------------------------------------------------------- */

/* One of red, green and blue of a pixel that is solid to some degree, laid
 * on the same of the colour beneath it. */
static uint32_t laid(uint32_t value, uint32_t solid, uint32_t beneath)
{
    return (value * solid + beneath * (255 - solid) + 127) / 255;
}

/* One row of the picture as brightness and two of colour, wide samples of
 * each: the pixels, and then the last of them again to the end of the row.
 * A pixel that is not solid is laid on the colour first. The numbers are
 * the common library's: each is a part of 65,536, and a half is added to
 * brightness where a half less one is added to the colours, which keeps
 * them from ever passing 255. */
static void row_made(const jpeg *j, const uint8_t *rgba, uint8_t *bright, uint8_t *blue, uint8_t *red)
{
    uint32_t x, solid, r, g, b;
    size_t at;

    for (x = 0; x < j->width; x++, rgba += 4) {
        solid = rgba[3];
        r = rgba[0];
        g = rgba[1];
        b = rgba[2];
        if (solid != 255) {
            r = laid(r, solid, j->over[0]);
            g = laid(g, solid, j->over[1]);
            b = laid(b, solid, j->over[2]);
        }
        bright[x] = (uint8_t)((19595 * r + 38470 * g + 7471 * b + 32768) >> 16);
        if (j->parts == 3) {
            blue[x] = (uint8_t)((UINT32_C(8421375) + 32768 * b - 11059 * r - 21709 * g) >> 16);
            red[x]  = (uint8_t)((UINT32_C(8421375) + 32768 * r - 27439 * g - 5329 * b) >> 16);
        }
    }
    for (at = j->width; at < j->wide; at++) {
        bright[at] = bright[j->width - 1];
        if (j->parts == 3) {
            blue[at] = blue[j->width - 1];
            red[at]  = red[j->width - 1];
        }
    }
}

/* Two rows of colour made one of half the length: each value the mean of
 * four, rounded by adding 1 and then 2 by turns along the row, so that the
 * halves are not all rounded the same way. */
static void rows_halved(const uint8_t *upper, const uint8_t *lower, uint8_t *to, size_t half)
{
    size_t x;
    unsigned turn = 1;

    for (x = 0; x < half; x++, turn ^= 3)
        to[x] = (uint8_t)((upper[2 * x] + upper[2 * x + 1] + lower[2 * x] + lower[2 * x + 1] + turn) >> 2);
}

/* The rows of one row of units, the one that begins at row top of the
 * picture. Where the picture ends inside it, what is left is filled with
 * the last row there was. Where colour is halved that is done as the common
 * library does it: a last row with none below it is halved with itself,
 * and after that it is the last row of the halved colour that is repeated,
 * not a halving of the picture's last row. */
static void rows_made(const jpeg *j, const uint8_t *rgba, uint32_t top)
{
    size_t wide = j->wide, half = wide / 2, across = (size_t)j->width * 4;
    uint32_t r, g, row;

    if (!j->halved) {
        for (r = 0; r < 8; r++) {
            row = top + r;
            if (row < j->height) {
                row_made(j, rgba + across * row, j->bright + wide * r, j->parts == 3 ? j->blue + wide * r : NULL,
                         j->parts == 3 ? j->red + wide * r : NULL);
            } else {
                memcpy(j->bright + wide * r, j->bright + wide * (r - 1), wide);
                if (j->parts == 3) {
                    memcpy(j->blue + wide * r, j->blue + wide * (r - 1), wide);
                    memcpy(j->red + wide * r, j->red + wide * (r - 1), wide);
                }
            }
        }
        return;
    }
    for (g = 0; g < 8; g++) {
        row = top + 2 * g;
        if (row >= j->height) {
            memcpy(j->bright + wide * (2 * g), j->bright + wide * (2 * g - 1), wide);
            memcpy(j->bright + wide * (2 * g + 1), j->bright + wide * (2 * g - 1), wide);
            memcpy(j->blue_half + half * g, j->blue_half + half * (g - 1), half);
            memcpy(j->red_half + half * g, j->red_half + half * (g - 1), half);
            continue;
        }
        row_made(j, rgba + across * row, j->bright + wide * (2 * g), j->blue, j->red);
        if (row + 1 < j->height) {
            row_made(j, rgba + across * (row + 1), j->bright + wide * (2 * g + 1), j->blue + wide, j->red + wide);
        } else {
            memcpy(j->bright + wide * (2 * g + 1), j->bright + wide * (2 * g), wide);
            memcpy(j->blue + wide, j->blue, wide);
            memcpy(j->red + wide, j->red, wide);
        }
        rows_halved(j->blue, j->blue + wide, j->blue_half + half * g, half);
        rows_halved(j->red, j->red + wide, j->red_half + half * g, half);
    }
}

/* One row of units written, the one that is down from the top. */
static int units_put(jpeg *j, uint32_t down)
{
    int (*block)[64] = j->block, code = IMGPIX_OK, i;
    size_t wide = j->wide, half = wide / 2;
    uint32_t at, x, y;

    for (at = 0; at < j->across && code == IMGPIX_OK; at++) {
        if (!j->halved) {
            block_made(j, j->bright + 8 * (size_t)at, wide, 0, block[0]);
            code = block_put(j, block[0], 0);
            if (j->parts == 3 && code == IMGPIX_OK) {
                block_made(j, j->blue + 8 * (size_t)at, wide, 1, block[0]);
                code = block_put(j, block[0], 1);
                if (code == IMGPIX_OK) {
                    block_made(j, j->red + 8 * (size_t)at, wide, 1, block[0]);
                    code = block_put(j, block[0], 2);
                }
            }
            continue;
        }
        /* Four blocks of brightness, the upper two and then the lower two.
         * One that has no picture in it follows the one before it. */
        for (i = 0; i < 4; i++) {
            x = 2 * at + (uint32_t)(i & 1);
            y = 2 * down + (uint32_t)(i >> 1);
            if (x < j->bright_across && y < j->bright_down)
                block_made(j, j->bright + wide * 8 * (size_t)(i >> 1) + 8 * (size_t)x, wide, 0, block[i]);
            else
                block_empty(block[i], block[y < j->bright_down ? i - 1 : 1][0]);
        }
        for (i = 0; i < 4 && code == IMGPIX_OK; i++)
            code = block_put(j, block[i], 0);
        if (code == IMGPIX_OK) {
            block_made(j, j->blue_half + 8 * (size_t)at, half, 1, block[0]);
            code = block_put(j, block[0], 1);
        }
        if (code == IMGPIX_OK) {
            block_made(j, j->red_half + 8 * (size_t)at, half, 1, block[0]);
            code = block_put(j, block[0], 2);
        }
    }
    return code;
}

/* ---- a picture ---------------------------------------------------------------- */

/* Whether red, green and blue are alike in every pixel, once those that are
 * not solid have been laid on the colour. */
static int all_grey(const uint8_t *rgba, size_t pixels, const uint8_t *over)
{
    uint32_t solid, r, g, b;
    size_t i;

    for (i = 0; i < pixels; i++, rgba += 4) {
        solid = rgba[3];
        r = rgba[0];
        g = rgba[1];
        b = rgba[2];
        if (solid != 255) {
            r = laid(r, solid, over[0]);
            g = laid(g, solid, over[1]);
            b = laid(b, solid, over[2]);
        }
        if (r != g || g != b)
            return 0;
    }
    return 1;
}

int imgpix_jpeg_write(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_how *how, imgpix_bytes *out)
{
    static const uint8_t end[2] = { 0xFF, 0xD9 };
    jpeg *j;
    uint8_t *rows;
    size_t begun, wide, held;
    uint32_t down;
    int code, quality, which;

    if (!rgba || !how || !out || !width || !height || width > LONGEST || height > LONGEST)
        return IMGPIX_E_ARGUMENT;
    quality = how->quality ? how->quality : USUAL;
    if (quality < 1 || quality > 100)
        return IMGPIX_E_ARGUMENT;
    /* More pixels than a size can count four bytes of are more than anyone
     * holds. Only where a size is 32 bits can two sides a JPEG may have be
     * so many: where it is 64, 65,535 by 65,535 is fewer.
     # uncoverable branch true class:ignore_covered_err */
    if ((uint64_t)width * height > (uint64_t)(SIZE_MAX / 4))
        return IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */

    j = (jpeg *)imgpix_malloc(sizeof *j);
    if (!j)
        return IMGPIX_E_MEMORY;
    memset(j, 0, sizeof *j);
    j->width  = width;
    j->height = height;
    j->out    = out;
    memset(j->over, 255, sizeof j->over);
    if (how->over_given)
        memcpy(j->over, how->over, sizeof j->over);
    j->meta   = how->meta;
    /* A picture that is to have a profile of red, green and blue beside it
     * is written with colour, whatever its pixels are. */
    j->parts  = !imgpix_meta_coloured(IMGPIX_IMAGE_JPEG, how->meta) && all_grey(rgba, (size_t)width * height, j->over) ? 1 : 3;
    j->halved = j->parts == 3 && !how->colour_full;
    j->unit   = j->halved ? 16 : 8;
    j->across = (width + j->unit - 1) / j->unit;
    j->down   = (height + j->unit - 1) / j->unit;
    j->wide   = (size_t)j->across * j->unit;
    j->bright_across = (width + 7) / 8;
    j->bright_down   = (height + 7) / 8;
    divisors_made(j, quality);
    for (which = 0; which < 2; which++) {
        codes_made(&j->first[which], first_counts[which], first_values);
        codes_made(&j->rest[which], rest_counts[which], rest_values[which]);
    }

    /* The rows of one row of units, in one block: brightness, then the two
     * of colour at full size, then the two at half size. */
    wide = j->wide;
    held = wide * j->unit;
    if (j->parts == 3)
        held += j->halved ? 2 * (2 * wide) + 2 * (8 * (wide / 2)) : 2 * (8 * wide);
    rows = (uint8_t *)imgpix_malloc(held);
    if (!rows) {
        imgpix_wipe(j, sizeof *j);
        imgpix_free(j);
        return IMGPIX_E_MEMORY;
    }
    j->bright = rows;
    if (j->parts == 3) {
        j->blue = j->bright + wide * j->unit;
        j->red  = j->blue + (j->halved ? 2 : 8) * wide;
        if (j->halved) {
            j->blue_half = j->red + 2 * wide;
            j->red_half  = j->blue_half + 8 * (wide / 2);
        }
    }

    begun = out->len;
    code  = head_put(j);
    for (down = 0; down < j->down && code == IMGPIX_OK; down++) {
        rows_made(j, rgba, down * j->unit);
        code = units_put(j, down);
    }
    /* What is left of the last byte is filled with ones. */
    if (code == IMGPIX_OK)
        code = imgpix_bytes_room(out, 4);
    if (code == IMGPIX_OK) {
        if (j->count)
            bits_put(j, 0x7F, 8 - j->count);
        code = imgpix_bytes_put(out, end, sizeof end);
    }

    imgpix_wipe(rows, held);
    imgpix_free(rows);
    imgpix_wipe(j, sizeof *j);
    imgpix_free(j);
    if (code != IMGPIX_OK)
        out->len = begun;
    return code;
}
