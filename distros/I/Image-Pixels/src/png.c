#include "imgpix/pixels.h"

#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* A PNG into pixels: every colour type and depth the format has, a palette,
 * the colour or the palette entries it calls see-through, and both orders of
 * rows. A sample of 16 bits is shown by its upper 8. Nothing is done with
 * what a file says of gamma or of a colour profile, and the checks at the
 * end of each chunk are not held against it: what matters here is that it
 * can be drawn, and the check of the packed pixels themselves is made. */

static uint32_t be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

typedef struct {
    uint32_t       width, height;
    int            depth, type, interlaced, channels;
    const uint8_t *palette, *clear;
    uint32_t       colours, clear_len;
} png;

/* The seven passes of an interlaced picture: where each starts and how far
 * apart its pixels are. A picture that is not interlaced is one pass. */
static const uint32_t pass_x[7] = { 0, 4, 0, 2, 0, 1, 0 }, pass_dx[7] = { 8, 8, 4, 4, 2, 2, 1 };
static const uint32_t pass_y[7] = { 0, 0, 4, 0, 2, 0, 1 }, pass_dy[7] = { 8, 8, 8, 4, 4, 2, 2 };

static uint32_t pass_wide(const png *p, int pass)
{
    if (!p->interlaced)
        return p->width;
    return p->width > pass_x[pass] ? (p->width - pass_x[pass] + pass_dx[pass] - 1) / pass_dx[pass] : 0;
}

static uint32_t pass_high(const png *p, int pass)
{
    if (!p->interlaced)
        return p->height;
    return p->height > pass_y[pass] ? (p->height - pass_y[pass] + pass_dy[pass] - 1) / pass_dy[pass] : 0;
}

static uint64_t row_bytes(const png *p, uint32_t wide)
{
    return ((uint64_t)wide * (uint64_t)(p->channels * p->depth) + 7) / 8;
}

static int head_read(const uint8_t *b, size_t n, png *p)
{
    memset(p, 0, sizeof *p);
    if (n < 33 || be32(b + 8) != 13 || memcmp(b + 12, "IHDR", 4) != 0)
        return IMGPIX_E_IMAGE;
    p->width      = be32(b + 16);
    p->height     = be32(b + 20);
    p->depth      = b[24];
    p->type       = b[25];
    p->interlaced = b[28];
    if (b[26] != 0 || b[27] != 0 || p->interlaced > 1 || (p->width >> 31) || (p->height >> 31))
        return IMGPIX_E_IMAGE;
    switch (p->type) {
    case 0:
        p->channels = 1;
        if (p->depth != 1 && p->depth != 2 && p->depth != 4 && p->depth != 8 && p->depth != 16)
            return IMGPIX_E_IMAGE;
        break;
    case 3:
        p->channels = 1;
        if (p->depth != 1 && p->depth != 2 && p->depth != 4 && p->depth != 8)
            return IMGPIX_E_IMAGE;
        break;
    case 2:
    case 4:
    case 6:
        p->channels = p->type == 2 ? 3 : p->type == 4 ? 2 : 4;
        if (p->depth != 8 && p->depth != 16)
            return IMGPIX_E_IMAGE;
        break;
    default:
        return IMGPIX_E_IMAGE;
    }
    return IMGPIX_OK;
}

static int paeth(int left, int above, int corner)
{
    int estimate = left + above - corner;
    int by_left = estimate > left ? estimate - left : left - estimate;
    int by_above = estimate > above ? estimate - above : above - estimate;
    int by_corner = estimate > corner ? estimate - corner : corner - estimate;

    return by_left <= by_above && by_left <= by_corner ? left : by_above <= by_corner ? above : corner;
}

/* One row put back as it was before it was filtered. step is how many bytes
 * back the pixel to the left begins, and before is the row above, or NULL
 * for the first row of a pass. */
static int unfiltered(uint8_t *row, const uint8_t *before, size_t len, size_t step, int filter)
{
    size_t i;
    int left, above, corner;

    for (i = 0; i < len; i++) {
        left   = i >= step ? row[i - step] : 0;
        above  = before ? before[i] : 0;
        corner = before && i >= step ? before[i - step] : 0;
        switch (filter) {
        case 0:
            break;
        case 1:
            row[i] = (uint8_t)(row[i] + left);
            break;
        case 2:
            row[i] = (uint8_t)(row[i] + above);
            break;
        case 3:
            row[i] = (uint8_t)(row[i] + (left + above) / 2);
            break;
        case 4:
            row[i] = (uint8_t)(row[i] + paeth(left, above, corner));
            break;
        default:
            return IMGPIX_E_IMAGE;
        }
    }
    return IMGPIX_OK;
}

/* The nth sample of a row: a number of depth bits, the first of a byte in
 * its upper bits, and one of 16 bits with its upper byte first. */
static uint32_t sample(const uint8_t *row, uint64_t nth, int depth)
{
    if (depth == 8)
        return row[nth];
    if (depth == 16)
        return ((uint32_t)row[2 * nth] << 8) | row[2 * nth + 1];
    return (row[(nth * (uint64_t)depth) >> 3] >> (8 - depth - (int)((nth * (uint64_t)depth) & 7))) & ((1U << depth) - 1);
}

/* A sample as one byte of colour. */
static uint8_t shade(uint32_t value, int depth)
{
    switch (depth) {
    case 1:  return (uint8_t)(value * 255);
    case 2:  return (uint8_t)(value * 85);
    case 4:  return (uint8_t)(value * 17);
    case 16: return (uint8_t)(value >> 8);
    default: return (uint8_t)value;
    }
}

static int pixel_put(const png *p, const uint8_t *row, uint32_t x, uint8_t *to)
{
    uint32_t a, b, c, index;
    uint64_t at = (uint64_t)x * (uint64_t)p->channels;

    switch (p->type) {
    case 0:
        a = sample(row, at, p->depth);
        to[0] = to[1] = to[2] = shade(a, p->depth);
        to[3] = p->clear_len >= 2 && a == ((((uint32_t)p->clear[0] << 8) | p->clear[1]) & ((1U << p->depth) - 1)) ? 0 : 255;
        break;
    case 2:
        a = sample(row, at, p->depth);
        b = sample(row, at + 1, p->depth);
        c = sample(row, at + 2, p->depth);
        to[0] = shade(a, p->depth);
        to[1] = shade(b, p->depth);
        to[2] = shade(c, p->depth);
        to[3] = 255;
        if (p->clear_len >= 6
            && a == ((((uint32_t)p->clear[0] << 8) | p->clear[1]) & ((1U << p->depth) - 1))
            && b == ((((uint32_t)p->clear[2] << 8) | p->clear[3]) & ((1U << p->depth) - 1))
            && c == ((((uint32_t)p->clear[4] << 8) | p->clear[5]) & ((1U << p->depth) - 1)))
            to[3] = 0;
        break;
    case 3:
        index = sample(row, at, p->depth);
        if (index >= p->colours)
            return IMGPIX_E_IMAGE;
        to[0] = p->palette[3 * index];
        to[1] = p->palette[3 * index + 1];
        to[2] = p->palette[3 * index + 2];
        to[3] = index < p->clear_len ? p->clear[index] : 255;
        break;
    case 4:
        to[0] = to[1] = to[2] = shade(sample(row, at, p->depth), p->depth);
        to[3] = shade(sample(row, at + 1, p->depth), p->depth);
        break;
    default:
        to[0] = shade(sample(row, at, p->depth), p->depth);
        to[1] = shade(sample(row, at + 1, p->depth), p->depth);
        to[2] = shade(sample(row, at + 2, p->depth), p->depth);
        to[3] = shade(sample(row, at + 3, p->depth), p->depth);
        break;
    }
    return IMGPIX_OK;
}

int imgpix_png_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out)
{
    png p;
    uint8_t *packed = NULL, *raw = NULL, *row, *before;
    size_t at = 8, packed_len = 0, packed_at = 0, raw_at = 0, step;
    uint64_t raw_len = 0, wide_bytes;
    uint32_t chunk, wide, high, x, y;
    int code, pass, passes, ended = 0;

    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    code = head_read(bytes, len, &p);
    if (code != IMGPIX_OK)
        return code;

    /* Once through the chunks for the palette, what is see-through and how
     * much packed data there is, and once more to gather that data. */
    while (!ended) {
        if (len - at < 12)
            return IMGPIX_E_IMAGE;
        chunk = be32(bytes + at);
        if (chunk > len - at - 12)
            return IMGPIX_E_IMAGE;
        if (memcmp(bytes + at + 4, "PLTE", 4) == 0) {
            if (chunk % 3 || chunk > 768)
                return IMGPIX_E_IMAGE;
            p.palette = bytes + at + 8;
            p.colours = chunk / 3;
        } else if (memcmp(bytes + at + 4, "tRNS", 4) == 0) {
            p.clear     = bytes + at + 8;
            p.clear_len = chunk;
        } else if (memcmp(bytes + at + 4, "IDAT", 4) == 0) {
            packed_len += chunk;
        } else if (memcmp(bytes + at + 4, "IEND", 4) == 0) {
            ended = 1;
        }
        at += 12 + (size_t)chunk;
    }
    if (!packed_len || (p.type == 3 && !p.colours) || (p.type == 3 && p.clear_len > p.colours))
        return IMGPIX_E_IMAGE;

    passes = p.interlaced ? 7 : 1;
    for (pass = 0; pass < passes; pass++)
        if (pass_wide(&p, pass) && pass_high(&p, pass))
            raw_len += (uint64_t)pass_high(&p, pass) * (1 + row_bytes(&p, pass_wide(&p, pass)));

    code = imgpix_pixels_make(out, p.width, p.height, most);
    /* The rows as they were packed are no more than eight bytes a pixel and
     * a byte a row. Where a size is 64 bits, a picture whose pixels there
     * was memory for just above has rows far short of this. Where it is 32
     * bits a picture of sixteen bits a sample can pass it.
     # uncoverable branch true class:ignore_covered_err */
    if (code == IMGPIX_OK && raw_len > (uint64_t)(SIZE_MAX / 2))
        code = IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
    if (code == IMGPIX_OK) {
        packed = (uint8_t *)imgpix_malloc(packed_len);
        raw    = (uint8_t *)imgpix_malloc((size_t)raw_len);
        if (!packed || !raw)
            code = IMGPIX_E_MEMORY;
    }
    if (code == IMGPIX_OK) {
        for (at = 8; packed_at < packed_len; at += 12 + (size_t)chunk) {
            chunk = be32(bytes + at);
            if (memcmp(bytes + at + 4, "IDAT", 4) == 0) {
                memcpy(packed + packed_at, bytes + at + 8, chunk);
                packed_at += chunk;
            }
        }
        code = imgpix_inflate(packed, packed_len, raw, (size_t)raw_len);
    }

    step = (size_t)((p.channels * p.depth + 7) / 8);
    for (pass = 0; code == IMGPIX_OK && pass < passes; pass++) {
        wide = pass_wide(&p, pass);
        high = pass_high(&p, pass);
        if (!wide || !high)
            continue;
        wide_bytes = row_bytes(&p, wide);
        before = NULL;
        for (y = 0; code == IMGPIX_OK && y < high; y++) {
            row  = raw + raw_at + 1;
            code = unfiltered(row, before, (size_t)wide_bytes, step, raw[raw_at]);
            for (x = 0; code == IMGPIX_OK && x < wide; x++)
                code = pixel_put(&p, row, x,
                                 out->rgba + ((size_t)(p.interlaced ? pass_y[pass] + y * pass_dy[pass] : y) * p.width
                                              + (p.interlaced ? pass_x[pass] + x * pass_dx[pass] : x)) * 4);
            before  = row;
            raw_at += 1 + (size_t)wide_bytes;
        }
    }

    if (packed) {
        imgpix_wipe(packed, packed_len);
        imgpix_free(packed);
    }
    if (raw) {
        imgpix_wipe(raw, (size_t)raw_len);
        imgpix_free(raw);
    }
    if (code != IMGPIX_OK)
        imgpix_pixels_free(out);
    return code;
}
