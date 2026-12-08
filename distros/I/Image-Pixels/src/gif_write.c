#include "imgpix/encode.h"

#include "imgpix/image.h"
#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* A GIF from pixels: the header, one table of colours, a block that names
 * the clear colour where a pixel is clear, one picture as large as the
 * screen, and the end. Nothing else is written unless the caller hands over
 * something to be said beside the pixels, so nothing is in the file but
 * what the pixels decide and what the caller said.
 *
 * Which colours the table holds, and which entry each pixel is given, is
 * src/palette.c's to say. What is here is the format: the entries packed as
 * strings of pixels that are each given a number, the numbers written as
 * codes in as few bits as will hold them, and the bytes of those set out in
 * blocks. src/gif.c reads a GIF and shares no line with this. */

#define LONGEST 65535   /* the longest side: the format keeps a side in 16 bits */
#define CODES   4096    /* the numbers a code of 12 bits can be, which is the longest code */
#define PLACES  8192    /* where strings are looked up: two places for each number */
#define BLOCK   255     /* the most bytes one block holds */

static void two(uint8_t *to, uint32_t value)
{
    to[0] = (uint8_t)value;
    to[1] = (uint8_t)(value >> 8);
}

/* The place a string is kept in, or the empty place it would be kept in. A
 * string is an earlier code and one pixel more, and key is the two of them.
 * A place holds the key and, in the 12 bits under it, the number the string
 * was given, which is never 0. No more than half of the places are taken. */
static uint32_t *strung(uint32_t *strings, uint32_t key)
{
    size_t at = (size_t)((uint32_t)(key * UINT32_C(0x9E3779B1)) >> 19);

    while (strings[at] && (strings[at] >> 12) != key)
        at = (at + 1) & (PLACES - 1);
    return strings + at;
}

/* The entries of the pixels as codes, added to out as bits.
 *
 * The numbers under clear are the entries of the table. clear itself is
 * the code that clears, the one after it is the code that ends, and strings
 * are numbered from the one after that. A string is the longest run of
 * pixels that has a number already and the pixel after it. Each time a code
 * is written the string it begins is given the next number, and when that
 * number is as many as the bits in use can count, the codes after it have
 * one bit more.
 *
 * The last number there is, 4,095, is never given. Where it would be, the
 * code that clears is written in its place, straight after the code that
 * came before, and the numbering begins again. A reader gives each number
 * one code later than a writer does, so at that moment it has given 4,094
 * and has not come to the end of what 12 bits can count: a reader that
 * mistakenly takes a thirteenth bit when its list is full is never brought
 * to it.
 *
 * After the last code of the picture no string is numbered, since no pixel
 * follows. The bits in use are counted up all the same, as a reader will
 * count them before it reads the code that ends. */
static int packed(const uint8_t *entry, size_t pixels, int least, uint32_t *strings, imgpix_bytes *out)
{
    imgpix_bits bits;
    uint32_t clear = UINT32_C(1) << least, next = clear + 2, cur, key, *at;
    size_t i;
    int size = least + 1, code;

    imgpix_bits_begin(&bits, out);
    memset(strings, 0, PLACES * sizeof *strings);
    code = imgpix_bits_put(&bits, clear, size);
    cur  = entry[0];
    for (i = 1; code == IMGPIX_OK && i < pixels; i++) {
        key = (cur << 8) | entry[i];
        at  = strung(strings, key);
        if (*at) {
            cur = *at & 0xFFF;
            continue;
        }
        /* A putting that finds no room ends the loop where it asks, at its
         * head, whichever putting it was. */
        code = imgpix_bits_put(&bits, cur, size);
        if (code == IMGPIX_OK && next == CODES - 1) {
            code = imgpix_bits_put(&bits, clear, size);
            memset(strings, 0, PLACES * sizeof *strings);
            next = clear + 2;
            size = least + 1;
        } else if (code == IMGPIX_OK) {
            *at = (key << 12) | next;
            if (next == UINT32_C(1) << size)
                size++;
            next++;
        }
        cur = entry[i];
    }
    if (code == IMGPIX_OK)
        code = imgpix_bits_put(&bits, cur, size);
    if (code == IMGPIX_OK) {
        if (next == UINT32_C(1) << size)
            size++;
        code = imgpix_bits_put(&bits, clear + 1, size);
    }
    if (code == IMGPIX_OK)
        code = imgpix_bits_flush(&bits);
    imgpix_wipe(&bits, sizeof bits);
    return code;
}

/* The bytes of the picture, which are all that out holds from at on, set
 * out in blocks where they lie: each of 255 bytes with its length before
 * it, the last as short as it is, and a block of no bytes after them. The
 * last block is moved first, so that none is moved onto one still to go. */
static int blocked(imgpix_bytes *out, size_t at)
{
    size_t len = out->len - at, blocks = (len + BLOCK - 1) / BLOCK, b, n;
    uint8_t *base;
    int code = imgpix_bytes_room(out, blocks + 1);

    if (code != IMGPIX_OK)
        return code;
    base = out->at + at;
    for (b = blocks; b-- > 0;) {
        n = b == blocks - 1 ? len - BLOCK * b : BLOCK;
        memmove(base + (BLOCK + 1) * b + 1, base + BLOCK * b, n);
        base[(BLOCK + 1) * b] = (uint8_t)n;
    }
    out->len += blocks;
    out->at[out->len++] = 0;
    return IMGPIX_OK;
}

/* Bytes set out in blocks, as everything in a GIF is that has no length of
 * its own: each block a count and that many bytes, and a count of nought
 * after the last. */
static int blocks_put(imgpix_bytes *out, const uint8_t *bytes, size_t len)
{
    uint8_t count;
    size_t n;
    int code = IMGPIX_OK;

    for (; len && code == IMGPIX_OK; bytes += n, len -= n) {
        n     = len < BLOCK ? len : BLOCK;
        count = (uint8_t)n;
        code  = imgpix_bytes_put(out, &count, 1);
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, bytes, n);
    }
    count = 0;
    return code == IMGPIX_OK ? imgpix_bytes_put(out, &count, 1) : code;
}

/* What the file says beside its pixels, of the things a GIF can hold: a
 * profile and a packet, each in an extension that a program has made its
 * own and named in eleven bytes, and each piece of text that is a comment.
 *
 * A profile is in blocks. A packet is not: part 3 of the XMP specification
 * puts it in whole, so that a program can find it without knowing what a
 * GIF is, and puts 258 bytes after it. They are a 1, then every number from
 * 255 down to 1, then two noughts, and wherever a reader that counts blocks
 * through the packet lands among them, the number it lands on carries it to
 * the second nought, which ends the run. */
static int meta_put(imgpix_bytes *out, const imgpix_meta *m)
{
    static const uint8_t profile[14] = { 0x21, 0xFF, 11, 'I', 'C', 'C', 'R', 'G', 'B', 'G', '1', '0', '1', '2' };
    static const uint8_t packet[14]  = { 0x21, 0xFF, 11, 'X', 'M', 'P', ' ', 'D', 'a', 't', 'a', 'X', 'M', 'P' };
    static const uint8_t comment[2]  = { 0x21, 0xFE };
    uint8_t trail[258];
    size_t i;
    int code = IMGPIX_OK;

    if (!m)
        return IMGPIX_OK;
    if (imgpix_meta_coloured(IMGPIX_IMAGE_GIF, m)) {
        code = imgpix_bytes_put(out, profile, sizeof profile);
        if (code == IMGPIX_OK)
            code = blocks_put(out, m->icc, m->icc_len);
    }
    if (code == IMGPIX_OK && m->xmp_len && imgpix_meta_fit(IMGPIX_IMAGE_GIF, m, IMGPIX_META_XMP, 0) == IMGPIX_FITS) {
        trail[0] = 1;
        for (i = 0; i < 255; i++)
            trail[1 + i] = (uint8_t)(255 - i);
        trail[256] = trail[257] = 0;
        code = imgpix_bytes_put(out, packet, sizeof packet);
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, m->xmp, m->xmp_len);
        if (code == IMGPIX_OK)
            code = imgpix_bytes_put(out, trail, sizeof trail);
    }
    for (i = 0; i < m->texts && code == IMGPIX_OK; i++) {
        if (imgpix_meta_fit(IMGPIX_IMAGE_GIF, m, IMGPIX_META_TEXT, i) != IMGPIX_FITS)
            continue;
        code = imgpix_bytes_put(out, comment, sizeof comment);
        if (code == IMGPIX_OK)
            code = blocks_put(out, m->text[i].text, m->text[i].text_len);
    }
    return code;
}

int imgpix_gif_write(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_bytes *out)
{
    return imgpix_gif_write_meta(rgba, width, height, NULL, out);
}

int imgpix_gif_write_meta(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_meta *meta, imgpix_bytes *out)
{
    static const uint8_t names_clear[8] = { 0x21, 0xF9, 4, 1, 0, 0, 0, 0 };
    imgpix_palette colours;
    uint32_t *strings;
    uint8_t head[13], picture[11];
    size_t begun, at = 0;
    int code, bits = 1, least;

    /* A side too long is known from the sides, so it is refused before a
     * pixel is looked at or any memory asked for. */
    if (!rgba || !out || !width || !height || width > LONGEST || height > LONGEST)
        return IMGPIX_E_ARGUMENT;
    code = imgpix_palette_make(rgba, width, height, &colours);
    if (code != IMGPIX_OK)
        return code;
    strings = (uint32_t *)imgpix_malloc(PLACES * sizeof *strings);
    if (!strings) {
        imgpix_palette_free(&colours);
        return IMGPIX_E_MEMORY;
    }

    /* The table has the fewest entries, of 2, 4, 8 and so on, that hold the
     * colours. Codes begin one bit longer than its numbers need, and never
     * at fewer than three bits: a table of two is the one the format makes
     * an exception of. */
    while ((1u << bits) < colours.entries)
        bits++;
    least = bits < 2 ? 2 : bits;

    /* The screen is the picture's size. It has a table, each colour of the
     * picture it was made from had eight bits of red, green and blue, the
     * table is in no order of importance, the colour behind the picture is
     * entry 0, and nothing is said of the shape of a pixel. */
    begun = out->len;
    memcpy(head, "GIF89a", 6);
    two(head + 6, width);
    two(head + 8, height);
    head[10] = (uint8_t)(0x80 | (7 << 4) | (bits - 1));
    head[11] = 0;
    head[12] = 0;
    code = imgpix_bytes_put(out, head, sizeof head);
    /* What the table has past its last colour are the noughts that the
     * colours came with, which is black. */
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, colours.table, (size_t)3 << bits);
    /* What is said beside the pixels comes here, before anything is said
     * of the picture. */
    if (code == IMGPIX_OK)
        code = meta_put(out, meta);
    /* The clear colour is entry 0. Its block asks for no wait and for
     * nothing to be done with the picture when it has been shown, and
     * comes straight before the picture, which is where a reader looks. */
    if (code == IMGPIX_OK && colours.clear)
        code = imgpix_bytes_put(out, names_clear, sizeof names_clear);
    /* The picture: at the corner, as large as the screen, with no table of
     * its own and its rows in order. Then how many bits its numbers need. */
    memset(picture, 0, sizeof picture);
    picture[0] = 0x2C;
    two(picture + 5, width);
    two(picture + 7, height);
    picture[10] = (uint8_t)least;
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, picture, sizeof picture);
    if (code == IMGPIX_OK) {
        at   = out->len;
        code = packed(colours.entry, colours.pixels, least, strings, out);
    }
    if (code == IMGPIX_OK)
        code = blocked(out, at);
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, ";", 1);

    imgpix_wipe(strings, PLACES * sizeof *strings);
    imgpix_free(strings);
    imgpix_palette_free(&colours);
    imgpix_wipe(head, sizeof head);
    imgpix_wipe(picture, sizeof picture);
    if (code != IMGPIX_OK)
        out->len = begun;
    return code;
}
