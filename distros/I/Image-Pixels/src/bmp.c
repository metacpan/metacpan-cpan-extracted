#include "imgpix/pixels.h"

#include "imgpix/imgpix.h"

#include <string.h>

/* A BMP into pixels: every header there has been (the 12 byte one, the 40
 * byte one and those that grew out of it), 1, 4, 8, 16, 24 and 32 bits a
 * pixel, a palette, bit fields, and the two run length codings. A BMP that
 * holds a JPEG or a PNG inside it is not read. */

static uint32_t le16(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8);
}

static uint32_t le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

/* One colour's bits within a pixel. */
typedef struct {
    uint32_t mask, most;
    int      shift;
} field;

typedef struct {
    uint32_t       width, height, bits, compression;
    int            top_down;
    size_t         data;
    const uint8_t *palette;
    uint32_t       colours, entry;
    field          red, green, blue, alpha;
} bitmap;

/* The bits of a mask must lie together: a field is then a number from 0 to
 * most. 0 when they do not. */
static int field_of(field *f, uint32_t mask)
{
    f->mask  = mask;
    f->shift = 0;
    f->most  = 0;
    if (!mask)
        return 1;
    while (!((mask >> f->shift) & 1))
        f->shift++;
    f->most = mask >> f->shift;
    return (f->most & (f->most + 1)) == 0;
}

static uint8_t scaled(uint32_t pixel, const field *f, uint8_t without)
{
    uint64_t value;

    if (!f->mask)
        return without;
    value = (pixel & f->mask) >> f->shift;
    return (uint8_t)((value * 255 + f->most / 2) / f->most);
}

static int head_read(const uint8_t *b, size_t n, bitmap *m)
{
    uint32_t header, raw, used = 0, red = 0, green = 0, blue = 0, alpha = 0;
    size_t after;

    memset(m, 0, sizeof *m);
    if (n < 26 || b[0] != 'B' || b[1] != 'M')
        return IMGPIX_E_IMAGE;
    m->data = le32(b + 10);
    header  = le32(b + 14);
    after   = 14 + (size_t)header;
    if (header == 12) {
        m->width  = le16(b + 18);
        m->height = le16(b + 20);
        m->bits   = le16(b + 24);
        m->entry  = 3;
        if (m->bits == 16 || m->bits == 32)
            return IMGPIX_E_IMAGE;
    } else if (header == 40 || header == 52 || header == 56 || header == 64 || header == 108 || header == 124) {
        if (n < 54 || n < after)
            return IMGPIX_E_IMAGE;
        raw = le32(b + 18);
        if (raw & UINT32_C(0x80000000))
            return IMGPIX_E_IMAGE;
        m->width = raw;
        raw = le32(b + 22);
        m->top_down    = (raw & UINT32_C(0x80000000)) != 0;
        m->height      = m->top_down ? ~raw + 1 : raw;
        m->bits        = le16(b + 28);
        m->compression = le32(b + 30);
        m->entry       = 4;
        used           = le32(b + 46);
        if (header == 64 && m->compression > 2)
            return IMGPIX_E_IMAGE;
        if (m->compression == 3 || m->compression == 6) {
            /* The masks are in the header where it is long enough to hold
             * them, and straight after it where it is not. */
            if (header >= 52) {
                red   = le32(b + 54);
                green = le32(b + 58);
                blue  = le32(b + 62);
                alpha = header >= 56 ? le32(b + 66) : 0;
            } else {
                if (n < after + (m->compression == 6 ? 16 : 12))
                    return IMGPIX_E_IMAGE;
                red   = le32(b + after);
                green = le32(b + after + 4);
                blue  = le32(b + after + 8);
                alpha = m->compression == 6 ? le32(b + after + 12) : 0;
                after += m->compression == 6 ? 16 : 12;
            }
        }
    } else {
        return IMGPIX_E_IMAGE;
    }

    switch (m->compression) {
    case 0:
        if (m->bits == 16) {
            red   = 0x7C00;
            green = 0x03E0;
            blue  = 0x001F;
        } else if (m->bits == 32) {
            red   = 0x00FF0000;
            green = 0x0000FF00;
            blue  = 0x000000FF;
        } else if (m->bits != 1 && m->bits != 4 && m->bits != 8 && m->bits != 24) {
            return IMGPIX_E_IMAGE;
        }
        break;
    case 1:
        if (m->bits != 8 || m->top_down)
            return IMGPIX_E_IMAGE;
        break;
    case 2:
        if (m->bits != 4 || m->top_down)
            return IMGPIX_E_IMAGE;
        break;
    case 3:
    case 6:
        if (m->bits != 16 && m->bits != 32)
            return IMGPIX_E_IMAGE;
        break;
    default:
        return IMGPIX_E_IMAGE;
    }
    if (!field_of(&m->red, red) || !field_of(&m->green, green) || !field_of(&m->blue, blue)
        || !field_of(&m->alpha, alpha))
        return IMGPIX_E_IMAGE;
    if (m->bits <= 8) {
        m->colours = used ? used : UINT32_C(1) << m->bits;
        if (m->colours > 256 || after > n || (size_t)m->colours * m->entry > n - after)
            return IMGPIX_E_IMAGE;
        m->palette = b + after;
    }
    if (m->data > n)
        return IMGPIX_E_IMAGE;
    return IMGPIX_OK;
}

/* A pixel that is a number in the palette. One past the palette's end is
 * black: it is a colour nobody named. */
static void put_index(const bitmap *m, uint8_t *to, uint32_t index)
{
    const uint8_t *colour = m->palette + (size_t)index * m->entry;

    if (index < m->colours) {
        to[0] = colour[2];
        to[1] = colour[1];
        to[2] = colour[0];
    } else {
        to[0] = to[1] = to[2] = 0;
    }
    to[3] = 255;
}

static int rows_read(const uint8_t *b, size_t n, const bitmap *m, imgpix_pixels *out)
{
    uint64_t row_bytes = (((uint64_t)m->width * m->bits + 31) / 32) * 4;
    const uint8_t *row;
    uint8_t *to;
    uint32_t x, y, pixel;

    if (row_bytes > (uint64_t)(n - m->data) / m->height)
        return IMGPIX_E_IMAGE;
    for (y = 0; y < m->height; y++) {
        row = b + m->data + (size_t)row_bytes * (m->top_down ? y : m->height - 1 - y);
        to  = out->rgba + (size_t)y * m->width * 4;
        for (x = 0; x < m->width; x++, to += 4) {
            switch (m->bits) {
            case 1:
                put_index(m, to, (row[x >> 3] >> (7 - (x & 7))) & 1);
                break;
            case 4:
                put_index(m, to, (row[x >> 1] >> (x & 1 ? 0 : 4)) & 15);
                break;
            case 8:
                put_index(m, to, row[x]);
                break;
            case 24:
                to[0] = row[3 * (size_t)x + 2];
                to[1] = row[3 * (size_t)x + 1];
                to[2] = row[3 * (size_t)x];
                to[3] = 255;
                break;
            default:
                pixel = m->bits == 16 ? le16(row + 2 * (size_t)x) : le32(row + 4 * (size_t)x);
                to[0] = scaled(pixel, &m->red, 0);
                to[1] = scaled(pixel, &m->green, 0);
                to[2] = scaled(pixel, &m->blue, 0);
                to[3] = scaled(pixel, &m->alpha, 255);
                break;
            }
        }
    }
    return IMGPIX_OK;
}

/* Runs: a count and a value, and where the count is 0 the value is an
 * order. Rows come from the bottom. What an order steps over is left clear,
 * and nothing is written off the picture whatever the orders say. The runs
 * end with the order that says so, or past the last row: a file that stops
 * before either is not all there. */
static int runs_read(const uint8_t *b, size_t n, const bitmap *m, imgpix_pixels *out)
{
    size_t at = m->data, held, i;
    uint32_t x = 0, y = 0, count, value, index;
    int nibbles = m->bits == 4, ended = 0;

    while (!ended && n - at >= 2) {
        count = b[at++];
        value = b[at++];
        if (count) {
            for (i = 0; i < count; i++, x++) {
                index = nibbles ? (i & 1 ? value & 15 : value >> 4) : value;
                if (x < m->width && y < m->height)
                    put_index(m, out->rgba + ((size_t)(m->height - 1 - y) * m->width + x) * 4, index);
            }
        } else if (value == 0) {
            x = 0;
            y++;
        } else if (value == 1) {
            ended = 1;
        } else if (value == 2) {
            if (n - at < 2)
                return IMGPIX_E_IMAGE;
            x += b[at++];
            y += b[at++];
        } else {
            held = nibbles ? ((size_t)value + 1) / 2 : value;
            if (n - at < held)
                return IMGPIX_E_IMAGE;
            for (i = 0; i < value; i++, x++) {
                index = nibbles ? (i & 1 ? b[at + i / 2] & 15 : b[at + i / 2] >> 4) : b[at + i];
                if (x < m->width && y < m->height)
                    put_index(m, out->rgba + ((size_t)(m->height - 1 - y) * m->width + x) * 4, index);
            }
            at += held + (held & 1);
            if (at > n)
                at = n;
        }
        if (y >= m->height)
            ended = 1;
    }
    return ended ? IMGPIX_OK : IMGPIX_E_IMAGE;
}

int imgpix_bmp_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out)
{
    bitmap m;
    int code;

    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    code = head_read(bytes, len, &m);
    if (code == IMGPIX_OK)
        code = imgpix_pixels_make(out, m.width, m.height, most);
    if (code == IMGPIX_OK)
        code = m.compression == 1 || m.compression == 2 ? runs_read(bytes, len, &m, out)
                                                        : rows_read(bytes, len, &m, out);
    if (code != IMGPIX_OK)
        imgpix_pixels_free(out);
    return code;
}
