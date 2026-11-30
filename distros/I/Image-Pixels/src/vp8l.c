#include "imgpix/webp.h"

#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* The lossless half of WebP (RFC 9649, section 3): pixels written as codes
 * of varying length, with copies of what came before, a small store of the
 * colours last seen, and up to four changes made to the picture before it
 * was written, each undone here in turn. */

#define MAXBITS 15

typedef struct {
    const uint8_t *in;
    size_t         len, at;
    uint64_t       held;
    int            bits, over;
} bitreader;

/* count bits, low bit first. Past the end there are only zeros, and over
 * says that some were asked for. */
static uint32_t taken(bitreader *r, int count)
{
    uint32_t value;

    while (r->bits < count) {
        if (r->at < r->len)
            r->held |= (uint64_t)r->in[r->at++] << r->bits;
        else
            r->over = 1;
        r->bits += 8;
    }
    value = (uint32_t)(r->held & ((UINT64_C(1) << count) - 1));
    r->held >>= count;
    r->bits  -= count;
    return value;
}

/* A code. One with a single symbol costs no bits to read: lone says so. */
typedef struct {
    uint16_t  count[MAXBITS + 1];
    uint16_t *symbol;
    uint32_t  used;
    int       lone;
} prefix;

static void prefix_free(prefix *p)
{
    if (p->symbol)
        imgpix_free(p->symbol);
    p->symbol = NULL;
}

static int prefix_built(prefix *p, const uint8_t *length, uint32_t n)
{
    uint16_t offset[MAXBITS + 2];
    uint32_t symbol;
    int len, left = 1;

    memset(p->count, 0, sizeof p->count);
    p->used = 0;
    p->lone = -1;
    for (symbol = 0; symbol < n; symbol++) {
        p->count[length[symbol]]++;
        if (length[symbol]) {
            p->used++;
            p->lone = (int)symbol;
        }
    }
    if (!p->used)
        return IMGPIX_E_IMAGE;
    p->symbol = (uint16_t *)imgpix_malloc(p->used * sizeof(uint16_t));
    if (!p->symbol)
        return IMGPIX_E_MEMORY;
    if (p->used == 1)
        return IMGPIX_OK;
    p->lone = -1;
    for (len = 1; len <= MAXBITS; len++) {
        left <<= 1;
        left -= p->count[len];
        if (left < 0)
            return IMGPIX_E_IMAGE;
    }
    /* The codes must use up every one there is. */
    if (left)
        return IMGPIX_E_IMAGE;
    offset[1] = 0;
    for (len = 1; len <= MAXBITS; len++)
        offset[len + 1] = (uint16_t)(offset[len] + p->count[len]);
    for (symbol = 0; symbol < n; symbol++)
        if (length[symbol])
            p->symbol[offset[length[symbol]]++] = (uint16_t)symbol;
    return IMGPIX_OK;
}

/* The symbol that the next bits of the stream are the code of. A code that
 * was built uses up every code there is, since prefix_built refuses any
 * other. So what no shorter length takes is a code of the longest, and the
 * longest is not asked whether it is: there is always a symbol, and none
 * is ever missing for a caller to test for. Where it is read from is held
 * within the symbols the code has, whatever the bits were. */
static int symbol_of(bitreader *r, const prefix *p)
{
    uint32_t code = 0, first = 0, index = 0, count;
    int len;

    if (p->lone >= 0)
        return p->lone;
    for (len = 1; len < MAXBITS; len++) {
        code |= taken(r, 1);
        count = p->count[len];
        if (code - first < count)
            return p->symbol[index + (code - first)];
        index += count;
        first += count;
        first <<= 1;
        code  <<= 1;
    }
    code |= taken(r, 1);
    return p->symbol[(index + (code - first)) % p->used];
}

/* One code out of the stream, for an alphabet of n symbols. length is room
 * for n bytes. */
static int prefix_read(bitreader *r, prefix *p, uint32_t n, uint8_t *length)
{
    static const uint8_t order[19] = { 17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
    prefix lengths;
    uint8_t of_lengths[19];
    uint32_t symbol = 0, most, repeat, first, second;
    int code, i, count, value, last = 8;

    memset(length, 0, n);
    p->symbol = NULL;
    if (taken(r, 1)) {
        /* One symbol or two, each of length 1. */
        count  = (int)taken(r, 1) + 1;
        first  = taken(r, taken(r, 1) ? 8 : 1);
        second = count == 2 ? taken(r, 8) : first;
        if (first >= n || second >= n)
            return IMGPIX_E_IMAGE;
        length[first]  = 1;
        length[second] = 1;
        return prefix_built(p, length, n);
    }
    memset(of_lengths, 0, sizeof of_lengths);
    count = 4 + (int)taken(r, 4);
    for (i = 0; i < count; i++)
        of_lengths[order[i]] = (uint8_t)taken(r, 3);
    most = n;
    if (taken(r, 1)) {
        most = 2 + taken(r, 2 + 2 * (int)taken(r, 3));
        if (most > n)
            return IMGPIX_E_IMAGE;
    }
    lengths.symbol = NULL;
    code = prefix_built(&lengths, of_lengths, 19);
    while (code == IMGPIX_OK && symbol < n && most--) {
        value = symbol_of(r, &lengths);
        if (r->over) {
            code = IMGPIX_E_IMAGE;
        } else if (value < 16) {
            length[symbol++] = (uint8_t)value;
            if (value)
                last = value;
        } else {
            repeat = value == 16 ? 3 + taken(r, 2) : value == 17 ? 3 + taken(r, 3) : 11 + taken(r, 7);
            if (repeat > n - symbol)
                code = IMGPIX_E_IMAGE;
            else
                for (; repeat; repeat--)
                    length[symbol++] = (uint8_t)(value == 16 ? last : 0);
        }
    }
    prefix_free(&lengths);
    return code == IMGPIX_OK ? prefix_built(p, length, n) : code;
}

/* A length or a distance, from the code it is written under and the bits
 * that follow. */
static uint32_t lz_value(bitreader *r, uint32_t code)
{
    int more;

    if (code < 4)
        return code + 1;
    more = (int)((code - 2) >> 1);
    return ((2 + (code & 1)) << more) + taken(r, more) + 1;
}

/* How far back a distance code points, in pixels a row at a time. The first
 * 120 are the pixels nearest by, in the order the format lists them. */
static uint32_t distance_of(uint32_t code, uint32_t wide)
{
    static const int8_t near[120][2] = {
        { 0, 1 },  { 1, 0 },  { 1, 1 },  { -1, 1 }, { 0, 2 },  { 2, 0 },  { 1, 2 },  { -1, 2 },
        { 2, 1 },  { -2, 1 }, { 2, 2 },  { -2, 2 }, { 0, 3 },  { 3, 0 },  { 1, 3 },  { -1, 3 },
        { 3, 1 },  { -3, 1 }, { 2, 3 },  { -2, 3 }, { 3, 2 },  { -3, 2 }, { 0, 4 },  { 4, 0 },
        { 1, 4 },  { -1, 4 }, { 4, 1 },  { -4, 1 }, { 3, 3 },  { -3, 3 }, { 2, 4 },  { -2, 4 },
        { 4, 2 },  { -4, 2 }, { 0, 5 },  { 3, 4 },  { -3, 4 }, { 4, 3 },  { -4, 3 }, { 5, 0 },
        { 1, 5 },  { -1, 5 }, { 5, 1 },  { -5, 1 }, { 2, 5 },  { -2, 5 }, { 5, 2 },  { -5, 2 },
        { 4, 4 },  { -4, 4 }, { 3, 5 },  { -3, 5 }, { 5, 3 },  { -5, 3 }, { 0, 6 },  { 6, 0 },
        { 1, 6 },  { -1, 6 }, { 6, 1 },  { -6, 1 }, { 2, 6 },  { -2, 6 }, { 6, 2 },  { -6, 2 },
        { 4, 5 },  { -4, 5 }, { 5, 4 },  { -5, 4 }, { 3, 6 },  { -3, 6 }, { 6, 3 },  { -6, 3 },
        { 0, 7 },  { 7, 0 },  { 1, 7 },  { -1, 7 }, { 5, 5 },  { -5, 5 }, { 7, 1 },  { -7, 1 },
        { 4, 6 },  { -4, 6 }, { 6, 4 },  { -6, 4 }, { 2, 7 },  { -2, 7 }, { 7, 2 },  { -7, 2 },
        { 3, 7 },  { -3, 7 }, { 7, 3 },  { -7, 3 }, { 5, 6 },  { -5, 6 }, { 6, 5 },  { -6, 5 },
        { 8, 0 },  { 4, 7 },  { -4, 7 }, { 7, 4 },  { -7, 4 }, { 8, 1 },  { 8, 2 },  { 6, 6 },
        { -6, 6 }, { 8, 3 },  { 5, 7 },  { -5, 7 }, { 7, 5 },  { -7, 5 }, { 8, 4 },  { 6, 7 },
        { -6, 7 }, { 7, 6 },  { -7, 6 }, { 8, 5 },  { 7, 7 },  { -7, 7 }, { 8, 6 },  { 8, 7 }
    };
    int64_t back;

    if (code > 120)
        return code - 120;
    back = near[code - 1][0] + (int64_t)near[code - 1][1] * wide;
    return back < 1 ? 1 : (uint32_t)back;
}

#define ROUND_UP(size, bits) (((size) + (UINT32_C(1) << (bits)) - 1) >> (bits))

/* Where a colour is kept in a store of the colours last seen. */
#define STORED(pixel, bits) ((UINT32_C(0x1e35a7bd) * (pixel)) >> (32 - (bits)))

/* An image as it lies in the stream: whether it keeps a store of colours,
 * and at the top the picture of which codes are used where, then the codes,
 * then the pixels. out has room for wide * high of them. */
static int image_read(bitreader *r, uint32_t wide, uint32_t high, int top, uint32_t *out)
{
    static const uint32_t letters[5] = { 256 + 24, 256, 256, 256, 40 };
    prefix *codes = NULL, *group;
    uint32_t *where = NULL, *store = NULL;
    uint8_t *length = NULL;
    uint64_t total = (uint64_t)wide * high, at = 0, i;
    uint32_t store_bits = 0, block_bits = 0, across = 0, groups = 1, n, g, symbol, len, back, pixel;
    int code = IMGPIX_OK, value, red, blue, alpha;

    if (taken(r, 1)) {
        store_bits = taken(r, 4);
        if (store_bits < 1 || store_bits > 11)
            return IMGPIX_E_IMAGE;
    }
    if (top && taken(r, 1)) {
        block_bits = taken(r, 3) + 2;
        across = ROUND_UP(wide, block_bits);
        n = ROUND_UP(high, block_bits);
        where = (uint32_t *)imgpix_malloc((size_t)across * n * sizeof(uint32_t));
        if (!where)
            return IMGPIX_E_MEMORY;
        code = image_read(r, across, n, 0, where);
        for (i = 0; code == IMGPIX_OK && i < (uint64_t)across * n; i++) {
            where[i] = (where[i] >> 8) & 0xFFFF;
            if (where[i] >= groups)
                groups = where[i] + 1;
        }
    }
    if (code == IMGPIX_OK) {
        codes  = (prefix *)imgpix_malloc((size_t)groups * 5 * sizeof(prefix));
        length = (uint8_t *)imgpix_malloc(256 + 24 + 2048);
        /* Cleared wherever there are codes at all, and not only where there
         * is room for both: what is given back at the end is whatever each
         * of them points at. */
        if (codes)
            memset(codes, 0, (size_t)groups * 5 * sizeof(prefix));
        if (!codes || !length)
            code = IMGPIX_E_MEMORY;
    }
    for (g = 0; code == IMGPIX_OK && g < groups * 5; g++) {
        n = letters[g % 5] + (g % 5 == 0 && store_bits ? UINT32_C(1) << store_bits : 0);
        code = prefix_read(r, &codes[g], n, length);
        if (code == IMGPIX_OK && r->over)
            code = IMGPIX_E_IMAGE;
    }
    if (code == IMGPIX_OK && store_bits) {
        store = (uint32_t *)imgpix_malloc(((size_t)1 << store_bits) * sizeof(uint32_t));
        if (!store)
            code = IMGPIX_E_MEMORY;
        else
            memset(store, 0, ((size_t)1 << store_bits) * sizeof(uint32_t));
    }

    while (code == IMGPIX_OK && at < total) {
        group = codes;
        if (where)
            group += 5 * (size_t)where[(size_t)((at / wide) >> block_bits) * across + ((at % wide) >> block_bits)];
        value = symbol_of(r, &group[0]);
        if (r->over) {
            code = IMGPIX_E_IMAGE;
        } else if (value < 256) {
            red   = symbol_of(r, &group[1]);
            blue  = symbol_of(r, &group[2]);
            alpha = symbol_of(r, &group[3]);
            pixel = ((uint32_t)alpha << 24) | ((uint32_t)red << 16) | ((uint32_t)value << 8) | (uint32_t)blue;
            out[at++] = pixel;
            if (store)
                store[STORED(pixel, store_bits)] = pixel;
        } else if (value < 256 + 24) {
            len    = lz_value(r, (uint32_t)value - 256);
            value  = symbol_of(r, &group[4]);
            symbol = lz_value(r, (uint32_t)value);
            back   = distance_of(symbol, wide);
            if (r->over || back > at || len > total - at) {
                code = IMGPIX_E_IMAGE;
            } else {
                for (; len; len--, at++) {
                    pixel = out[at - back];
                    out[at] = pixel;
                    if (store)
                        store[STORED(pixel, store_bits)] = pixel;
                }
            }
        } else {
            /* A colour out of the store goes back into it like any other,
             * which moves nothing unless the place it came from had never
             * been written. */
            symbol = (uint32_t)value - (256 + 24);
            /* A symbol is one of the alphabet its code was read for. The
             * first code of a group has 280 symbols where there is no
             * store, so none comes here, and where there is a store it has
             * one more for each place of the store and no more: so the
             * store is there, and the place is in it. No file makes it
             * otherwise. The test stays because what it guards is memory.
             # uncoverable branch true */
            if (!store || symbol >= (UINT32_C(1) << store_bits)) {
                code = IMGPIX_E_IMAGE; /* # uncoverable statement */
            } else {
                pixel = store[symbol];
                out[at++] = pixel;
                store[STORED(pixel, store_bits)] = pixel;
            }
        }
    }
    if (code == IMGPIX_OK && r->over)
        code = IMGPIX_E_IMAGE;

    if (codes) {
        for (g = 0; g < groups * 5; g++)
            prefix_free(&codes[g]);
        imgpix_free(codes);
    }
    if (length)
        imgpix_free(length);
    if (store)
        imgpix_free(store);
    if (where)
        imgpix_free(where);
    return code;
}

/* ---- the changes that were made to a picture before it was written -------- */

enum { PREDICT, COLOUR, GREEN, INDEX };

typedef struct {
    int       kind;
    uint32_t  bits, wide, entries;
    uint32_t *data;
} change;

#define A(p) ((p) >> 24)
#define R(p) (((p) >> 16) & 255)
#define G(p) (((p) >> 8) & 255)
#define B(p) ((p) & 255)

static uint32_t average(uint32_t a, uint32_t b)
{
    return (((A(a) + A(b)) / 2) << 24) | (((R(a) + R(b)) / 2) << 16) | (((G(a) + G(b)) / 2) << 8) | ((B(a) + B(b)) / 2);
}

static int32_t apart(int32_t a, int32_t b)
{
    return a > b ? a - b : b - a;
}

static uint32_t chosen(uint32_t left, uint32_t above, uint32_t corner)
{
    int32_t alpha = (int32_t)A(left) + (int32_t)A(above) - (int32_t)A(corner);
    int32_t red   = (int32_t)R(left) + (int32_t)R(above) - (int32_t)R(corner);
    int32_t green = (int32_t)G(left) + (int32_t)G(above) - (int32_t)G(corner);
    int32_t blue  = (int32_t)B(left) + (int32_t)B(above) - (int32_t)B(corner);
    int32_t by_left = apart(alpha, (int32_t)A(left)) + apart(red, (int32_t)R(left))
                    + apart(green, (int32_t)G(left)) + apart(blue, (int32_t)B(left));
    int32_t by_above = apart(alpha, (int32_t)A(above)) + apart(red, (int32_t)R(above))
                     + apart(green, (int32_t)G(above)) + apart(blue, (int32_t)B(above));

    return by_left < by_above ? left : above;
}

static uint32_t held(int32_t value)
{
    return value < 0 ? 0 : value > 255 ? 255 : (uint32_t)value;
}

static uint32_t full(uint32_t a, uint32_t b, uint32_t c)
{
    return (held((int32_t)A(a) + (int32_t)A(b) - (int32_t)A(c)) << 24)
         | (held((int32_t)R(a) + (int32_t)R(b) - (int32_t)R(c)) << 16)
         | (held((int32_t)G(a) + (int32_t)G(b) - (int32_t)G(c)) << 8)
         | held((int32_t)B(a) + (int32_t)B(b) - (int32_t)B(c));
}

static uint32_t half(uint32_t a, uint32_t b)
{
    return (held((int32_t)A(a) + ((int32_t)A(a) - (int32_t)A(b)) / 2) << 24)
         | (held((int32_t)R(a) + ((int32_t)R(a) - (int32_t)R(b)) / 2) << 16)
         | (held((int32_t)G(a) + ((int32_t)G(a) - (int32_t)G(b)) / 2) << 8)
         | held((int32_t)B(a) + ((int32_t)B(a) - (int32_t)B(b)) / 2);
}

static uint32_t added(uint32_t a, uint32_t b)
{
    return (((a & UINT32_C(0xFF00FF00)) + (b & UINT32_C(0xFF00FF00))) & UINT32_C(0xFF00FF00))
         | (((a & UINT32_C(0x00FF00FF)) + (b & UINT32_C(0x00FF00FF))) & UINT32_C(0x00FF00FF));
}

/* Each pixel was written as what it differs by from a guess made out of its
 * neighbours. The pixel after the last of the row above is the first of
 * this row, which is what the format means the corner pixel to be there. */
static void unpredicted(const change *c, uint32_t *p, uint32_t wide, uint32_t high)
{
    uint32_t x, y, across = ROUND_UP(wide, c->bits), guess, left, above, corner, next;
    uint32_t *at;

    for (y = 0; y < high; y++)
        for (x = 0; x < wide; x++) {
            at = p + (size_t)y * wide + x;
            if (!y) {
                guess = x ? at[-1] : UINT32_C(0xFF000000);
            } else if (!x) {
                guess = at[-(ptrdiff_t)wide];
            } else {
                left   = at[-1];
                above  = at[-(ptrdiff_t)wide];
                corner = at[-(ptrdiff_t)wide - 1];
                next   = at[-(ptrdiff_t)wide + 1];
                switch (G(c->data[(size_t)(y >> c->bits) * across + (x >> c->bits)]) & 15) {
                case 1:  guess = left; break;
                case 2:  guess = above; break;
                case 3:  guess = next; break;
                case 4:  guess = corner; break;
                case 5:  guess = average(average(left, next), above); break;
                case 6:  guess = average(left, corner); break;
                case 7:  guess = average(left, above); break;
                case 8:  guess = average(corner, above); break;
                case 9:  guess = average(above, next); break;
                case 10: guess = average(average(left, corner), average(above, next)); break;
                case 11: guess = chosen(left, above, corner); break;
                case 12: guess = full(left, above, corner); break;
                case 13: guess = half(average(left, above), corner); break;
                default: guess = UINT32_C(0xFF000000); break;
                }
            }
            *at = added(*at, guess);
        }
}

/* A part of one colour was taken out of another. What is put back is the
 * low byte of a product of two numbers that may be below zero. */
static uint32_t share(uint32_t by, uint32_t colour)
{
    int32_t product = (int32_t)(int8_t)(uint8_t)by * (int32_t)(int8_t)(uint8_t)colour;

    return ((uint32_t)product >> 5) & 255;
}

static void uncoloured(const change *c, uint32_t *p, uint32_t wide, uint32_t high)
{
    uint32_t x, y, across = ROUND_UP(wide, c->bits), how, red, blue, pixel;

    for (y = 0; y < high; y++)
        for (x = 0; x < wide; x++) {
            pixel = p[(size_t)y * wide + x];
            how   = c->data[(size_t)(y >> c->bits) * across + (x >> c->bits)];
            red   = (R(pixel) + share(B(how), G(pixel))) & 255;
            blue  = (B(pixel) + share(G(how), G(pixel)) + share(R(how), red)) & 255;
            p[(size_t)y * wide + x] = (pixel & UINT32_C(0xFF00FF00)) | (red << 16) | blue;
        }
}

int imgpix_vp8l_argb(const uint8_t *bytes, size_t len, uint32_t width, uint32_t height, uint32_t *argb)
{
    bitreader r;
    change changes[4];
    uint32_t *made = NULL, *wider;
    uint32_t wide = width, seen = 0, kind, x, y, i, per, green, pixel;
    size_t made_len = 0;
    int count = 0, code = IMGPIX_OK, n;

    memset(&r, 0, sizeof r);
    r.in  = bytes;
    r.len = len;
    memset(changes, 0, sizeof changes);
    while (code == IMGPIX_OK && taken(&r, 1)) {
        kind = taken(&r, 2);
        if (seen & (UINT32_C(1) << kind)) {
            code = IMGPIX_E_IMAGE;
            break;
        }
        seen |= UINT32_C(1) << kind;
        changes[count].kind = (int)kind;
        changes[count].wide = wide;
        if (kind == PREDICT || kind == COLOUR) {
            changes[count].bits = taken(&r, 3) + 2;
            x = ROUND_UP(wide, changes[count].bits);
            y = ROUND_UP(height, changes[count].bits);
            changes[count].data = (uint32_t *)imgpix_malloc((size_t)x * y * sizeof(uint32_t));
            code = changes[count].data ? image_read(&r, x, y, 0, changes[count].data) : IMGPIX_E_MEMORY;
        } else if (kind == INDEX) {
            /* The table of colours, each written as what it differs by from
             * the one before, in room for every number a pixel can hold, so
             * that a number past the table's end is a pixel that is clear. */
            changes[count].entries = taken(&r, 8) + 1;
            changes[count].bits    = changes[count].entries <= 2 ? 3 : changes[count].entries <= 4 ? 2
                                   : changes[count].entries <= 16 ? 1 : 0;
            changes[count].data = (uint32_t *)imgpix_malloc(256 * sizeof(uint32_t));
            if (!changes[count].data) {
                code = IMGPIX_E_MEMORY;
            } else {
                memset(changes[count].data, 0, 256 * sizeof(uint32_t));
                code = image_read(&r, changes[count].entries, 1, 0, changes[count].data);
                for (i = 1; code == IMGPIX_OK && i < changes[count].entries; i++)
                    changes[count].data[i] = added(changes[count].data[i], changes[count].data[i - 1]);
                wide = ROUND_UP(wide, changes[count].bits);
            }
        }
        count++;
        if (r.over)
            code = IMGPIX_E_IMAGE;
    }

    if (code == IMGPIX_OK) {
        made_len = (size_t)wide * height * sizeof(uint32_t);
        made     = (uint32_t *)imgpix_malloc(made_len);
        code     = made ? image_read(&r, wide, height, 1, made) : IMGPIX_E_MEMORY;
    }
    for (n = count - 1; code == IMGPIX_OK && n >= 0; n--) {
        switch (changes[n].kind) {
        case PREDICT:
            unpredicted(&changes[n], made, changes[n].wide, height);
            break;
        case COLOUR:
            uncoloured(&changes[n], made, changes[n].wide, height);
            break;
        case GREEN:
            for (i = 0; i < changes[n].wide * (uint64_t)height; i++) {
                green = G(made[i]);
                made[i] = (made[i] & UINT32_C(0xFF00FF00)) | (((R(made[i]) + green) & 255) << 16) | ((B(made[i]) + green) & 255);
            }
            break;
        default:
            /* Each pixel written holds the numbers of several pixels, the
             * first in its lowest bits. */
            wider = (uint32_t *)imgpix_malloc((size_t)changes[n].wide * height * sizeof(uint32_t));
            if (!wider) {
                code = IMGPIX_E_MEMORY;
                break;
            }
            per = 8 >> changes[n].bits;
            for (y = 0; y < height; y++)
                for (x = 0; x < changes[n].wide; x++) {
                    pixel = made[(size_t)y * wide + (x >> changes[n].bits)];
                    green = (G(pixel) >> (per * (x & ((UINT32_C(1) << changes[n].bits) - 1)))) & ((UINT32_C(1) << per) - 1);
                    wider[(size_t)y * changes[n].wide + x] = changes[n].data[green];
                }
            imgpix_wipe(made, made_len);
            imgpix_free(made);
            made     = wider;
            made_len = (size_t)changes[n].wide * height * sizeof(uint32_t);
            break;
        }
        wide = changes[n].wide;
    }
    if (code == IMGPIX_OK)
        memcpy(argb, made, (size_t)width * height * sizeof(uint32_t));

    for (n = 0; n < 4; n++)
        if (changes[n].data)
            imgpix_free(changes[n].data);
    if (made) {
        imgpix_wipe(made, made_len);
        imgpix_free(made);
    }
    return code;
}
