#include "imgpix/encode.h"

#include "imgpix/image.h"
#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* A PNG from pixels: the eight bytes that begin one, its header, a palette
 * where it has one, its rows filtered and packed as one stream, and its end.
 * No other chunk is written unless the caller hands over something to be
 * said beside the pixels, so nothing is in the file but what the pixels
 * decide and what the caller said.
 *
 * The pixels are read twice. The first reading learns which forms hold them
 * exactly, and the form that takes the fewest bits a pixel is the one
 * written. The second makes the rows. src/png.c reads a PNG and shares no
 * line with this. */

/* The kinds of colour a PNG has, numbered as the format numbers them. */
#define GREY         0
#define COLOUR       2
#define PALETTE      3
#define GREY_SOLID   4
#define COLOUR_SOLID 6

#define MOST    256     /* the colours a palette holds */
#define PLACES  1024    /* where colours are looked up: four places for each one a palette holds */
#define LONGEST UINT32_C(2147483647)    /* the longest side, and the longest chunk, the format has */

/* What the first reading learns, and the form that follows from it. */
typedef struct {
    /* Every colour met, all four of its bytes, in the order it was first
     * met, to as many as a palette holds. place is where each is looked up:
     * one more than its number, so that 0 is an empty place. */
    uint32_t colour[MOST];
    uint16_t place[PLACES];
    /* How many were met, and one more than a palette holds for any more. */
    unsigned colours;
    /* Where each colour comes in the palette as it is written, the palette
     * itself, how solid each of its entries is, and how many are not wholly
     * solid: those come first. */
    uint8_t  entry[MOST];
    uint8_t  table[3 * MOST];
    uint8_t  solid[MOST];
    unsigned clear;
    /* Every pixel is wholly solid. Every pixel has its red, green and blue
     * alike. And every red is 0 or 255, a multiple of 85, a multiple of 17. */
    int      all_solid, all_grey, by255, by85, by17;
    /* The form: its kind of colour, the bits of a sample, the bits of a
     * pixel, and the bytes of a row without the byte that names its filter. */
    int      kind, depth, bits;
    size_t   row;
} form;

static uint32_t keyed(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

/* The place a colour is kept in, or the empty place it would be kept in.
 * No more than a quarter of the places are ever taken, so one is found. */
static unsigned placed(const form *f, uint32_t key)
{
    unsigned at = (unsigned)((key * UINT32_C(0x9E3779B1)) >> 22);

    while (f->place[at] && f->colour[f->place[at] - 1] != key)
        at = (at + 1) & (PLACES - 1);
    return at;
}

/* The first reading. Colours stop being kept at one more than a palette
 * holds: a picture of sixteen million colours has no table made of them. */
static void looked(form *f, const uint8_t *rgba, size_t pixels)
{
    uint32_t key, last = 0;
    unsigned at;
    size_t i;

    f->all_solid = f->all_grey = f->by255 = f->by85 = f->by17 = 1;
    for (i = 0; i < pixels; i++, rgba += 4) {
        if (rgba[3] != 255)
            f->all_solid = 0;
        if (rgba[0] != rgba[1] || rgba[1] != rgba[2])
            f->all_grey = 0;
        if (rgba[0] % 17)
            f->by17 = 0;
        if (rgba[0] % 85)
            f->by85 = 0;
        if (rgba[0] % 255)
            f->by255 = 0;
        key = keyed(rgba);
        /* A pixel like the one before it is no new colour. */
        if (f->colours > MOST || (i && key == last))
            continue;
        last = key;
        at   = placed(f, key);
        if (f->place[at])
            continue;
        if (f->colours == MOST) {
            f->colours = MOST + 1;
            continue;
        }
        f->colour[f->colours] = key;
        f->place[at] = (uint16_t)++f->colours;
    }
}

static void taken(form *f, int kind, int depth, int bits)
{
    f->kind  = kind;
    f->depth = depth;
    f->bits  = bits;
}

/* The form that takes the fewest bits a pixel among those that hold the
 * pixels exactly. They are tried in the order of the rule, and one is taken
 * only when it takes fewer than the one before, so of two that take the
 * same the earlier stands. Then the palette, where there is one: the
 * entries that are not wholly solid first, each set in the order its
 * colours were first met. */
static void formed(form *f, uint32_t width, int coloured)
{
    unsigned i, n = 0;
    int bits;

    taken(f, COLOUR_SOLID, 8, 32);
    f->bits = 33;
    /* A picture that is to have a profile of red, green and blue beside it
     * is not written in either of the two forms that have no colour. */
    if (f->all_solid && f->all_grey && !coloured) {
        bits = f->by255 ? 1 : f->by85 ? 2 : f->by17 ? 4 : 8;
        taken(f, GREY, bits, bits);
    }
    if (f->colours <= MOST) {
        bits = f->colours <= 2 ? 1 : f->colours <= 4 ? 2 : f->colours <= 16 ? 4 : 8;
        if (bits < f->bits)
            taken(f, PALETTE, bits, bits);
    }
    if (f->all_grey && !coloured && 16 < f->bits)
        taken(f, GREY_SOLID, 8, 16);
    if (f->all_solid && 24 < f->bits)
        taken(f, COLOUR, 8, 24);
    if (32 < f->bits)
        taken(f, COLOUR_SOLID, 8, 32);
    f->row = (size_t)(((uint64_t)width * (unsigned)f->bits + 7) / 8);

    if (f->kind != PALETTE)
        return;
    for (i = 0; i < f->colours; i++)
        if ((f->colour[i] & 0xFF) != 255)
            f->entry[i] = (uint8_t)n++;
    f->clear = n;
    for (i = 0; i < f->colours; i++)
        if ((f->colour[i] & 0xFF) == 255)
            f->entry[i] = (uint8_t)n++;
    for (i = 0; i < f->colours; i++) {
        n = f->entry[i];
        f->table[3 * n]     = (uint8_t)(f->colour[i] >> 24);
        f->table[3 * n + 1] = (uint8_t)(f->colour[i] >> 16);
        f->table[3 * n + 2] = (uint8_t)(f->colour[i] >> 8);
        f->solid[n]         = (uint8_t)f->colour[i];
    }
}

/* One row of pixels as the form holds them, in room for a row. At fewer
 * than 8 bits the first pixel is in the highest bits of its byte, and the
 * bits of the last byte that belong to no pixel are noughts. */
static void row_made(const form *f, const uint8_t *rgba, uint32_t width, uint8_t *to)
{
    unsigned value, bit = 0, step;
    size_t at = 0;
    uint32_t x;

    switch (f->kind) {
    case COLOUR_SOLID:
        memcpy(to, rgba, (size_t)width * 4);
        return;
    case COLOUR:
        for (x = 0; x < width; x++, rgba += 4, to += 3) {
            to[0] = rgba[0];
            to[1] = rgba[1];
            to[2] = rgba[2];
        }
        return;
    case GREY_SOLID:
        for (x = 0; x < width; x++, rgba += 4, to += 2) {
            to[0] = rgba[0];
            to[1] = rgba[3];
        }
        return;
    default:
        break;
    }
    /* One number of depth bits a pixel: a grey as so many steps of white,
     * or where the pixel's colour is in the palette. */
    memset(to, 0, f->row);
    step = 255u / ((1u << f->depth) - 1);
    for (x = 0; x < width; x++, rgba += 4) {
        value = f->kind == GREY ? rgba[0] / step : f->entry[f->place[placed(f, keyed(rgba))] - 1];
        to[at] |= (uint8_t)(value << (8 - f->depth - (int)bit));
        bit += (unsigned)f->depth;
        at  += bit >> 3;
        bit &= 7;
    }
}

/* What is taken from a byte of a row by each of the five filters: nothing,
 * the byte one pixel before it, the byte above it, the half of those two,
 * or whichever of those and the byte above the one before is nearest to
 * where the three point. */
static void guessed(const uint8_t *cur, const uint8_t *prev, size_t x, size_t step, unsigned guess[5])
{
    int a = x >= step ? cur[x - step] : 0, b = prev[x], c = x >= step ? prev[x - step] : 0;
    int p = a + b - c, pa = p > a ? p - a : a - p, pb = p > b ? p - b : b - p, pc = p > c ? p - c : c - p;

    guess[0] = 0;
    guess[1] = (unsigned)a;
    guess[2] = (unsigned)b;
    guess[3] = (unsigned)((a + b) / 2);
    guess[4] = (unsigned)(pa <= pb && pa <= pc ? a : pb <= pc ? b : c);
}

/* A row with the filter whose bytes, read as numbers from -128 to 127, have
 * the smallest sum of sizes, and of two as small the lower number. to has
 * room for the byte that names the filter and the row. The row above is as
 * it was handed in and not as it was filtered. */
static void row_filtered(const uint8_t *cur, const uint8_t *prev, size_t row, size_t step, uint8_t *to)
{
    uint64_t sum[5] = { 0, 0, 0, 0, 0 };
    unsigned guess[5], left;
    size_t x;
    int filter, best = 0;

    for (x = 0; x < row; x++) {
        guessed(cur, prev, x, step, guess);
        for (filter = 0; filter < 5; filter++) {
            left = (cur[x] - guess[filter]) & 0xFF;
            sum[filter] += left < 128 ? left : 256 - left;
        }
    }
    for (filter = 1; filter < 5; filter++)
        if (sum[filter] < sum[best])
            best = filter;
    to[0] = (uint8_t)best;
    for (x = 0; x < row; x++) {
        guessed(cur, prev, x, step, guess);
        to[1 + x] = (uint8_t)(cur[x] - guess[best]);
    }
}

static void four(uint8_t *to, uint32_t value)
{
    to[0] = (uint8_t)(value >> 24);
    to[1] = (uint8_t)(value >> 16);
    to[2] = (uint8_t)(value >> 8);
    to[3] = (uint8_t)value;
}

/* A chunk: how long its data is, its name, the data, and the check of the
 * name and the data. */
static int chunk(imgpix_bytes *out, const char *name, const uint8_t *data, size_t len)
{
    uint8_t ends[8];
    int code;

    four(ends, (uint32_t)len);
    memcpy(ends + 4, name, 4);
    code = imgpix_bytes_put(out, ends, 8);
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, data, len);
    four(ends, imgpix_crc32(imgpix_crc32(0, ends + 4, 4), data, len));
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, ends, 4);
    return code;
}

/* A chunk whose data is not all in one place, or is not yet made: its name
 * now, after a length that is not yet known, and whatever is put between
 * this and chunk_ended is its data. at is where it began. */
static int chunk_begun(imgpix_bytes *out, const char *name, size_t *at)
{
    uint8_t ends[8];

    *at = out->len;
    four(ends, 0);
    memcpy(ends + 4, name, 4);
    return imgpix_bytes_put(out, ends, 8);
}

/* The length written in where it was left out, and the check of the name
 * and the data where they lie. */
static int chunk_ended(imgpix_bytes *out, size_t at)
{
    uint8_t check[4];
    size_t len = out->len - at - 8;

    /* What is said beside the pixels was handed over in memory, and a
     * chunk holds two thousand million bytes of it. No test has that much
     * to say.
     # uncoverable branch true */
    if (len > LONGEST)
        return IMGPIX_E_ARGUMENT; /* # uncoverable statement */
    four(out->at + at, (uint32_t)len);
    four(check, imgpix_crc32(0, out->at + at + 4, len + 4));
    return imgpix_bytes_put(out, check, 4);
}

/* What is said beside the pixels and comes before the palette: a profile,
 * under a name that says no more than that it is one, packed. */
static int profile_put(imgpix_bytes *out, const imgpix_meta *m)
{
    static const uint8_t named[13] = { 'I', 'C', 'C', ' ', 'P', 'r', 'o', 'f', 'i', 'l', 'e', 0, 0 };
    size_t at;
    int code;

    if (!imgpix_meta_coloured(IMGPIX_IMAGE_PNG, m))
        return IMGPIX_OK;
    code = chunk_begun(out, "iCCP", &at);
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, named, sizeof named);
    if (code == IMGPIX_OK)
        code = imgpix_deflate(m->icc, m->icc_len, out, NULL);
    return code == IMGPIX_OK ? chunk_ended(out, at) : code;
}

/* The rest of it, which comes before the pixels: an Exif block, a packet,
 * and each piece of text. A piece goes into a chunk of the older kind,
 * which is its keyword, a zero byte and its text, or into one of the newer,
 * which has between the two that it is not packed, twice over, and a
 * language and the keyword translated, each with a zero byte after it. A
 * packet is text of the newer kind under a keyword of its own. */
static int said_put(imgpix_bytes *out, const imgpix_meta *m)
{
    static const uint8_t packet[22] = { 'X', 'M', 'L', ':', 'c', 'o', 'm', '.', 'a', 'd', 'o', 'b', 'e', '.', 'x', 'm', 'p', 0, 0, 0, 0, 0 };
    static const uint8_t noughts[2] = { 0, 0 };
    const imgpix_text *t;
    size_t at, i;
    int code = IMGPIX_OK, latin;

    if (!m)
        return IMGPIX_OK;
    if (m->exif_len && imgpix_meta_fit(IMGPIX_IMAGE_PNG, m, IMGPIX_META_EXIF, 0) == IMGPIX_FITS)
        code = chunk(out, "eXIf", m->exif, m->exif_len);
    if (code == IMGPIX_OK && m->xmp_len && imgpix_meta_fit(IMGPIX_IMAGE_PNG, m, IMGPIX_META_XMP, 0) == IMGPIX_FITS) {
        code = chunk_begun(out, "iTXt", &at);
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, packet, sizeof packet);
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, m->xmp, m->xmp_len);
        if (code == IMGPIX_OK)
            code = chunk_ended(out, at);
    }
    for (i = 0; i < m->texts && code == IMGPIX_OK; i++) {
        t = &m->text[i];
        if (imgpix_meta_fit(IMGPIX_IMAGE_PNG, m, IMGPIX_META_TEXT, i) != IMGPIX_FITS)
            continue;
        latin = imgpix_text_latin(t);
        code  = chunk_begun(out, latin ? "tEXt" : "iTXt", &at);
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, t->keyword, t->keyword_len);
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, noughts, 1);
        if (code == IMGPIX_OK && !latin) {
            code = imgpix_bytes_put(out, noughts, 2);
            if (code == IMGPIX_OK)
                code = imgpix_bytes_put(out, t->language, t->language_len);
            if (code == IMGPIX_OK)
                code = imgpix_bytes_put(out, noughts, 1);
            if (code == IMGPIX_OK)
                code = imgpix_bytes_put(out, t->translated, t->translated_len);
            if (code == IMGPIX_OK)
                code = imgpix_bytes_put(out, noughts, 1);
        }
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, t->text, t->text_len);
        if (code == IMGPIX_OK)
            code = chunk_ended(out, at);
    }
    return code;
}

int imgpix_png_write(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_bytes *out)
{
    return imgpix_png_write_meta(rgba, width, height, NULL, out);
}

int imgpix_png_write_meta(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_meta *meta, imgpix_bytes *out)
{
    static const uint8_t begins[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
    form *f;
    uint8_t *packed = NULL, *lines = NULL, *cur, *prev, *swap, head[13];
    size_t begun, total = 0, at, len, step;
    uint32_t y;
    int code = IMGPIX_OK, plain;

    if (!rgba || !out || !width || !height || width > LONGEST || height > LONGEST)
        return IMGPIX_E_ARGUMENT;
    /* More pixels than a size can count four bytes of are more than anyone
     * holds. Only where a size is 32 bits can two sides a PNG may have be
     * so many: where it is 64, the longest two are fewer.
     # uncoverable branch true class:ignore_covered_err */
    if ((uint64_t)width * height > (uint64_t)(SIZE_MAX / 4))
        return IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
    f = (form *)imgpix_malloc(sizeof *f);
    if (!f)
        return IMGPIX_E_MEMORY;
    memset(f, 0, sizeof *f);
    looked(f, rgba, (size_t)width * height);
    formed(f, width, imgpix_meta_coloured(IMGPIX_IMAGE_PNG, meta));

    /* The rows as they are packed: each a byte that names its filter and
     * then the row. With a palette, and at fewer than 8 bits, the filter is
     * always the one that takes nothing. */
    plain = f->kind == PALETTE || f->depth < 8;
    step  = (size_t)f->bits / 8;
    /* The rows together are more bytes than a size counts only where a
     * size is 32 bits, and so only there is the answer not IMGPIX_OK when
     * the line after this one asks.
     # uncoverable branch true class:ignore_covered_err */
    if (f->row + 1 > SIZE_MAX / height)
        code = IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
    if (code == IMGPIX_OK) { /* # uncoverable branch false class:ignore_covered_err */
        total  = (f->row + 1) * height;
        packed = (uint8_t *)imgpix_malloc(total);
        if (!packed)
            code = IMGPIX_E_MEMORY;
    }
    if (code == IMGPIX_OK && !plain) {
        lines = (uint8_t *)imgpix_malloc(2 * f->row);
        if (!lines)
            code = IMGPIX_E_MEMORY;
    }
    if (code == IMGPIX_OK && plain) {
        for (y = 0; y < height; y++) {
            packed[(f->row + 1) * y] = 0;
            row_made(f, rgba + (size_t)width * 4 * y, width, packed + (f->row + 1) * y + 1);
        }
    }
    if (code == IMGPIX_OK && !plain) {
        prev = lines;
        cur  = lines + f->row;
        memset(prev, 0, f->row);
        for (y = 0; y < height; y++) {
            row_made(f, rgba + (size_t)width * 4 * y, width, cur);
            row_filtered(cur, prev, f->row, step, packed + (f->row + 1) * y);
            swap = prev;
            prev = cur;
            cur  = swap;
        }
    }

    begun = out->len;
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, begins, sizeof begins);
    four(head, width);
    four(head + 4, height);
    head[8]  = (uint8_t)f->depth;
    head[9]  = (uint8_t)f->kind;
    head[10] = head[11] = head[12] = 0;
    if (code == IMGPIX_OK)
        code = chunk(out, "IHDR", head, sizeof head);
    if (code == IMGPIX_OK)
        code = profile_put(out, meta);
    if (code == IMGPIX_OK && f->kind == PALETTE)
        code = chunk(out, "PLTE", f->table, 3 * (size_t)f->colours);
    if (code == IMGPIX_OK && f->kind == PALETTE && f->clear)
        code = chunk(out, "tRNS", f->solid, f->clear);
    if (code == IMGPIX_OK)
        code = said_put(out, meta);

    /* The rows are packed straight into the bytes of the file, after a
     * length that is not yet known and the chunk's name. The length is
     * written in when the stream is whole, and the check is taken of the
     * name and the stream where they lie. */
    at = out->len;
    four(head, 0);
    memcpy(head + 4, "IDAT", 4);
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, head, 8);
    if (code == IMGPIX_OK)
        code = imgpix_deflate(packed, total, out, NULL);
    if (code == IMGPIX_OK) {
        len = out->len - at - 8;
        /* One chunk holds the whole stream, and a chunk is no longer than
         * this. A picture whose rows pack to more is too large for a PNG as
         * it is written here. No test packs a picture to two thousand
         * million bytes, so no test has been here.
         # uncoverable branch true */
        if (len > LONGEST) {
            code = IMGPIX_E_ARGUMENT; /* # uncoverable statement */
        } else {
            four(out->at + at, (uint32_t)len);
            four(head, imgpix_crc32(0, out->at + at + 4, len + 4));
            code = imgpix_bytes_put(out, head, 4);
        }
    }
    if (code == IMGPIX_OK)
        code = chunk(out, "IEND", head, 0);

    if (lines) {
        imgpix_wipe(lines, 2 * f->row);
        imgpix_free(lines);
    }
    if (packed) {
        imgpix_wipe(packed, total);
        imgpix_free(packed);
    }
    imgpix_wipe(f, sizeof *f);
    imgpix_free(f);
    imgpix_wipe(head, sizeof head);
    if (code != IMGPIX_OK)
        out->len = begun;
    return code;
}
