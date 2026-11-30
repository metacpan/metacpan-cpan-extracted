#include "imgpix/pixels.h"

#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* A JPEG into pixels: the kinds that are met, which are the baseline one,
 * the one with more tables, and the progressive one, each coded with
 * Huffman codes at 8 bits a sample. One that is lossless, or coded
 * arithmetically, or of 12 bits, is not drawn.
 *
 * The arithmetic is that of the library nearly every JPEG is read with, to
 * the bit: the same whole-number transform, the same rounding in the turn to
 * red, green and blue, and colour that was kept at half size is doubled by
 * repeating it. So what is drawn here is what that library draws when it is
 * asked not to smooth, and the tests hold it to that. */

static const uint8_t zigzag[64] = {
     0,  1,  8, 16,  9,  2,  3, 10, 17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63
};

#define LOOK 9

/* A code: its symbols in the order of their codes, and for each length the
 * first code of that length, how many there are and where their symbols
 * begin. The table beside it answers at once for every code of LOOK bits or
 * fewer. */
typedef struct {
    int      there;
    uint8_t  symbol[256];
    int32_t  first[17], count[17], begin[17];
    uint8_t  quick_len[1 << LOOK], quick_symbol[1 << LOOK];
} huffman;

typedef struct {
    int      id, across, down, quant, dc, ac;
    uint32_t wide, high;        /* blocks, with every unit whole */
    uint32_t own_wide, own_high; /* blocks that hold some of the picture */
    int16_t *coefs;
    uint8_t *plane;
    int32_t  last_dc;
    int      scanned;
} component;

typedef struct {
    const uint8_t *b;
    size_t         n, at;
    uint32_t       held;
    int            bits, made_up, at_marker, overrun;
} bitreader;

typedef struct {
    uint16_t  quant[4][64];
    int       quant_there[4];
    huffman   codes[2][4];
    component parts[4];
    int       count, progressive, across_most, down_most, adobe, transform;
    uint32_t  width, height, units_wide, units_high, restart;
    int       seen_frame, seen_scan;
    bitreader bits;
    uint32_t  skip_blocks;
} jpeg;

static uint32_t be16(const uint8_t *p)
{
    return ((uint32_t)p[0] << 8) | p[1];
}

/* ---- bits ------------------------------------------------------------------ */

/* Bytes into the holder, upper bits first. A byte of all ones in the data is
 * followed by a zero byte that is not data. One followed by anything else is
 * a marker: the data has ended, and what is asked for after that is made up
 * of zeros and counted, so that a scan that used any of it is known. */
static void filled(bitreader *r)
{
    uint32_t byte;

    while (r->bits <= 24) {
        byte = 0;
        if (!r->at_marker && r->at < r->n) {
            byte = r->b[r->at];
            if (byte != 0xFF) {
                r->at++;
            } else if (r->at + 1 < r->n && r->b[r->at + 1] == 0) {
                r->at += 2;
            } else {
                r->at_marker = 1;
                byte = 0;
            }
        } else {
            r->at_marker = 1;
        }
        if (r->at_marker)
            r->made_up += 8;
        r->held = (r->held << 8) | byte;
        r->bits += 8;
    }
}

static uint32_t taken(bitreader *r, int count)
{
    uint32_t value;

    if (!count)
        return 0;
    if (r->bits < count)
        filled(r);
    value = (r->held >> (r->bits - count)) & ((UINT32_C(1) << count) - 1);
    r->bits -= count;
    if (r->bits < r->made_up)
        r->overrun = 1;
    return value;
}

/* A number of size bits as it is written: one whose top bit is 0 stands for
 * a number below zero. */
static int32_t extended(uint32_t value, int size)
{
    return size && value < (UINT32_C(1) << (size - 1)) ? (int32_t)value - (int32_t)(UINT32_C(1) << size) + 1
                                                        : (int32_t)value;
}

static int symbol_of(bitreader *r, const huffman *h)
{
    uint32_t peek;
    int32_t code;
    int len;

    if (r->bits < 16)
        filled(r);
    peek = (r->held >> (r->bits - LOOK)) & ((1U << LOOK) - 1);
    if (h->quick_len[peek]) {
        r->bits -= h->quick_len[peek];
        if (r->bits < r->made_up)
            r->overrun = 1;
        return h->quick_symbol[peek];
    }
    code = (int32_t)(peek);
    for (len = LOOK; len <= 16; len++) {
        if (len > LOOK)
            code = (int32_t)((r->held >> (r->bits - len)) & ((UINT32_C(1) << len) - 1));
        if (code - h->first[len] < h->count[len] && code >= h->first[len]) {
            r->bits -= len;
            if (r->bits < r->made_up)
                r->overrun = 1;
            return h->symbol[h->begin[len] + code - h->first[len]];
        }
    }
    return -1;
}

/* ---- tables ---------------------------------------------------------------- */

static int codes_read(jpeg *j, const uint8_t *seg, size_t len)
{
    huffman *h;
    size_t at = 0, total, i;
    int32_t code;
    int kind, which, l, k;

    while (at < len) {
        if (len - at < 17)
            return IMGPIX_E_IMAGE;
        kind  = seg[at] >> 4;
        which = seg[at] & 15;
        if (kind > 1 || which > 3)
            return IMGPIX_E_IMAGE;
        h = &j->codes[kind][which];
        memset(h, 0, sizeof *h);
        total = 0;
        code  = 0;
        for (l = 1; l <= 16; l++) {
            h->count[l] = seg[at + (size_t)l];
            h->first[l] = code;
            h->begin[l] = (int32_t)total;
            total += (size_t)h->count[l];
            code  += h->count[l];
            /* More codes of a length than that length has. */
            if (code > (INT32_C(1) << l))
                return IMGPIX_E_IMAGE;
            code <<= 1;
        }
        if (total > 256 || len - at - 17 < total)
            return IMGPIX_E_IMAGE;
        memcpy(h->symbol, seg + at + 17, total);
        for (l = 1; l <= LOOK; l++)
            for (k = 0; k < h->count[l]; k++) {
                code = (h->first[l] + k) << (LOOK - l);
                for (i = 0; i < (size_t)1 << (LOOK - l); i++) {
                    h->quick_len[(size_t)code + i]    = (uint8_t)l;
                    h->quick_symbol[(size_t)code + i] = h->symbol[h->begin[l] + k];
                }
            }
        h->there = 1;
        at += 17 + total;
    }
    return IMGPIX_OK;
}

static int quants_read(jpeg *j, const uint8_t *seg, size_t len)
{
    size_t at = 0;
    int wide, which, k;

    while (at < len) {
        wide  = seg[at] >> 4;
        which = seg[at] & 15;
        at++;
        if (wide > 1 || which > 3 || len - at < (size_t)(wide ? 128 : 64))
            return IMGPIX_E_IMAGE;
        for (k = 0; k < 64; k++) {
            j->quant[which][zigzag[k]] = (uint16_t)(wide ? be16(seg + at + 2 * (size_t)k) : seg[at + (size_t)k]);
        }
        j->quant_there[which] = 1;
        at += wide ? 128 : 64;
    }
    return IMGPIX_OK;
}

static int frame_read(jpeg *j, const uint8_t *seg, size_t len, uint64_t most)
{
    component *c;
    uint64_t blocks;
    int i;

    if (j->seen_frame || len < 6 || seg[0] != 8)
        return IMGPIX_E_IMAGE;
    j->height = be16(seg + 1);
    j->width  = be16(seg + 3);
    j->count  = seg[5];
    if (!j->width || !j->height || (j->count != 1 && j->count != 3 && j->count != 4)
        || len < 6 + 3 * (size_t)j->count)
        return IMGPIX_E_IMAGE;
    if ((uint64_t)j->width * j->height > most)
        return IMGPIX_E_MEMORY;
    j->across_most = j->down_most = 1;
    for (i = 0; i < j->count; i++) {
        c = &j->parts[i];
        c->id     = seg[6 + 3 * i];
        c->across = seg[7 + 3 * i] >> 4;
        c->down   = seg[7 + 3 * i] & 15;
        c->quant  = seg[8 + 3 * i];
        if (c->across < 1 || c->across > 4 || c->down < 1 || c->down > 4 || c->quant > 3)
            return IMGPIX_E_IMAGE;
        if (c->across > j->across_most)
            j->across_most = c->across;
        if (c->down > j->down_most)
            j->down_most = c->down;
    }
    j->units_wide = (j->width + 8 * (uint32_t)j->across_most - 1) / (8 * (uint32_t)j->across_most);
    j->units_high = (j->height + 8 * (uint32_t)j->down_most - 1) / (8 * (uint32_t)j->down_most);
    for (i = 0; i < j->count; i++) {
        c = &j->parts[i];
        c->wide     = j->units_wide * (uint32_t)c->across;
        c->high     = j->units_high * (uint32_t)c->down;
        c->own_wide = (((j->width * (uint32_t)c->across + (uint32_t)j->across_most - 1) / (uint32_t)j->across_most) + 7) / 8;
        c->own_high = (((j->height * (uint32_t)c->down + (uint32_t)j->down_most - 1) / (uint32_t)j->down_most) + 7) / 8;
        blocks = (uint64_t)c->wide * c->high;
        /* A JPEG's sides are 65,535 at the most, so a part of one is under
         * a thousand million blocks, and 256 bytes for each of them pass
         * what a size can count only where a size is 32 bits.
         # uncoverable branch true class:ignore_covered_err */
        if (blocks > (uint64_t)(SIZE_MAX / 256))
            return IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
        c->coefs = (int16_t *)imgpix_malloc((size_t)blocks * 64 * sizeof(int16_t));
        c->plane = (uint8_t *)imgpix_malloc((size_t)blocks * 64);
        if (!c->coefs || !c->plane)
            return IMGPIX_E_MEMORY;
        memset(c->coefs, 0, (size_t)blocks * 64 * sizeof(int16_t));
    }
    j->seen_frame = 1;
    return IMGPIX_OK;
}

/* ---- one block of one scan ------------------------------------------------- */

typedef struct {
    component *part[4];
    int        count, from, to, high, low;
} scan;

static int block_whole(jpeg *j, const scan *s, component *c, int16_t *block)
{
    bitreader *r = &j->bits;
    int size, run, k, pair;

    size = symbol_of(r, &j->codes[0][c->dc]);
    if (size < 0 || size > 15)
        return IMGPIX_E_IMAGE;
    c->last_dc += extended(taken(r, size), size);
    block[0] = (int16_t)c->last_dc;
    for (k = 1; k < 64; k++) {
        pair = symbol_of(r, &j->codes[1][c->ac]);
        if (pair < 0)
            return IMGPIX_E_IMAGE;
        run  = pair >> 4;
        size = pair & 15;
        if (!size) {
            if (run != 15)
                break;
            k += 15;
            continue;
        }
        k += run;
        if (k > 63)
            return IMGPIX_E_IMAGE;
        block[zigzag[k]] = (int16_t)extended(taken(r, size), size);
    }
    (void)s;
    return IMGPIX_OK;
}

static int block_first(jpeg *j, const scan *s, component *c, int16_t *block)
{
    bitreader *r = &j->bits;
    int size, run, k, pair;

    if (!s->from) {
        size = symbol_of(r, &j->codes[0][c->dc]);
        if (size < 0 || size > 15)
            return IMGPIX_E_IMAGE;
        c->last_dc += extended(taken(r, size), size);
        block[0] = (int16_t)(c->last_dc * (1 << s->low));
        return IMGPIX_OK;
    }
    if (j->skip_blocks) {
        j->skip_blocks--;
        return IMGPIX_OK;
    }
    for (k = s->from; k <= s->to; k++) {
        pair = symbol_of(r, &j->codes[1][c->ac]);
        if (pair < 0)
            return IMGPIX_E_IMAGE;
        run  = pair >> 4;
        size = pair & 15;
        if (!size) {
            if (run != 15) {
                j->skip_blocks = (UINT32_C(1) << run) - 1 + (run ? taken(r, run) : 0);
                break;
            }
            k += 15;
            continue;
        }
        k += run;
        if (k > 63)
            return IMGPIX_E_IMAGE;
        block[zigzag[k]] = (int16_t)(extended(taken(r, size), size) * (1 << s->low));
    }
    return IMGPIX_OK;
}

/* A coefficient that is already there is brought one bit nearer. */
static void nearer(bitreader *r, int16_t *coef, int step)
{
    if (taken(r, 1) && !(*coef & step))
        *coef = (int16_t)(*coef >= 0 ? *coef + step : *coef - step);
}

static int block_more(jpeg *j, const scan *s, component *c, int16_t *block)
{
    bitreader *r = &j->bits;
    int step = 1 << s->low, k = s->from, run, size, pair, fresh;

    if (!s->from) {
        if (taken(r, 1))
            block[0] = (int16_t)(block[0] | step);
        return IMGPIX_OK;
    }
    if (!j->skip_blocks) {
        for (; k <= s->to; k++) {
            pair = symbol_of(r, &j->codes[1][c->ac]);
            if (pair < 0)
                return IMGPIX_E_IMAGE;
            run   = pair >> 4;
            size  = pair & 15;
            fresh = 0;
            if (size) {
                if (size != 1)
                    return IMGPIX_E_IMAGE;
                fresh = taken(r, 1) ? step : -step;
            } else if (run != 15) {
                j->skip_blocks = (UINT32_C(1) << run) + (run ? taken(r, run) : 0);
                break;
            }
            /* Past the coefficients that are there, each brought nearer,
             * and past run of those that are not. */
            for (; k <= s->to; k++) {
                if (block[zigzag[k]])
                    nearer(r, &block[zigzag[k]], step);
                else if (--run < 0)
                    break;
            }
            if (fresh) {
                if (k > 63)
                    return IMGPIX_E_IMAGE;
                block[zigzag[k]] = (int16_t)fresh;
            }
        }
    }
    if (j->skip_blocks) {
        for (; k <= s->to; k++)
            if (block[zigzag[k]])
                nearer(r, &block[zigzag[k]], step);
        j->skip_blocks--;
    }
    return IMGPIX_OK;
}

/* ---- a scan ---------------------------------------------------------------- */

/* Where the data stops for a restart: the bits left of the last byte are
 * padding, and the marker is the next thing there is. */
static int restarted(jpeg *j)
{
    bitreader *r = &j->bits;
    int i;

    if (r->overrun)
        return IMGPIX_E_IMAGE;
    r->held      = 0;
    r->bits      = 0;
    r->made_up   = 0;
    r->at_marker = 0;
    while (r->at + 1 < r->n && r->b[r->at] == 0xFF && r->b[r->at + 1] == 0xFF)
        r->at++;
    if (r->n - r->at < 2 || r->b[r->at] != 0xFF || r->b[r->at + 1] < 0xD0 || r->b[r->at + 1] > 0xD7)
        return IMGPIX_E_IMAGE;
    r->at += 2;
    for (i = 0; i < j->count; i++)
        j->parts[i].last_dc = 0;
    j->skip_blocks = 0;
    return IMGPIX_OK;
}

static int scan_read(jpeg *j, const uint8_t *seg, size_t len, size_t data_at)
{
    int (*block)(jpeg *, const scan *, component *, int16_t *);
    scan s;
    component *c;
    uint32_t units_wide, units_high, ux, uy, done = 0, bx, by;
    int code = IMGPIX_OK, i, k, per_unit = 0, x, y;

    if (!j->seen_frame || len < 1)
        return IMGPIX_E_IMAGE;
    s.count = seg[0];
    if (s.count < 1 || s.count > j->count || len != 4 + 2 * (size_t)s.count)
        return IMGPIX_E_IMAGE;
    for (i = 0; i < s.count; i++) {
        for (k = 0; k < j->count && j->parts[k].id != seg[1 + 2 * i]; k++)
            ;
        if (k == j->count)
            return IMGPIX_E_IMAGE;
        c = &j->parts[k];
        for (x = 0; x < i; x++)
            if (s.part[x] == c)
                return IMGPIX_E_IMAGE;
        c->dc = seg[2 + 2 * i] >> 4;
        c->ac = seg[2 + 2 * i] & 15;
        if (c->dc > 3 || c->ac > 3)
            return IMGPIX_E_IMAGE;
        s.part[i] = c;
        per_unit += c->across * c->down;
    }
    s.from = seg[1 + 2 * s.count];
    s.to   = seg[2 + 2 * s.count];
    s.high = seg[3 + 2 * s.count] >> 4;
    s.low  = seg[3 + 2 * s.count] & 15;
    if (j->progressive) {
        if (s.from > s.to || s.to > 63 || s.low > 13 || (!s.from && s.to) || (s.from && s.count != 1))
            return IMGPIX_E_IMAGE;
        block = s.high ? block_more : block_first;
    } else {
        if (s.from || s.to != 63 || s.high || s.low)
            return IMGPIX_E_IMAGE;
        block = block_whole;
    }
    if (s.count > 1 && per_unit > 10)
        return IMGPIX_E_IMAGE;
    for (i = 0; i < s.count; i++) {
        c = s.part[i];
        if ((!j->progressive || !s.from) && !s.high && !j->codes[0][c->dc].there)
            return IMGPIX_E_IMAGE;
        if ((!j->progressive || s.from) && !j->codes[1][c->ac].there)
            return IMGPIX_E_IMAGE;
        c->last_dc = 0;
    }

    j->bits.held      = 0;
    j->bits.bits      = 0;
    j->bits.made_up   = 0;
    j->bits.at_marker = 0;
    j->bits.overrun   = 0;
    j->bits.at        = data_at;
    j->skip_blocks    = 0;
    /* One part alone is read a block at a time over the blocks that hold
     * some of the picture. More than one are read a unit at a time, each
     * unit holding as many blocks of each part as it is sampled by. */
    units_wide = s.count == 1 ? s.part[0]->own_wide : j->units_wide;
    units_high = s.count == 1 ? s.part[0]->own_high : j->units_high;
    for (uy = 0; code == IMGPIX_OK && uy < units_high; uy++) {
        for (ux = 0; code == IMGPIX_OK && ux < units_wide; ux++) {
            if (j->restart && done && done % j->restart == 0)
                code = restarted(j);
            for (i = 0; code == IMGPIX_OK && i < s.count; i++) {
                c = s.part[i];
                for (y = 0; code == IMGPIX_OK && y < (s.count == 1 ? 1 : c->down); y++)
                    for (x = 0; code == IMGPIX_OK && x < (s.count == 1 ? 1 : c->across); x++) {
                        bx = s.count == 1 ? ux : ux * (uint32_t)c->across + (uint32_t)x;
                        by = s.count == 1 ? uy : uy * (uint32_t)c->down + (uint32_t)y;
                        code = block(j, &s, c, c->coefs + ((size_t)by * c->wide + bx) * 64);
                    }
            }
            done++;
        }
    }
    if (code == IMGPIX_OK && j->bits.overrun)
        code = IMGPIX_E_IMAGE;
    /* A part has been read once a scan that holds the first number of each
     * of its blocks has been. */
    for (i = 0; code == IMGPIX_OK && i < s.count; i++)
        if (!s.from)
            s.part[i]->scanned = 1;
    j->seen_scan = 1;
    return code;
}

/* ---- from coefficients to samples ------------------------------------------ */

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

/* One row or one column of eight through the transform. in and out step
 * apart by step. scaled says which of the two passes this is: the first
 * keeps two bits more than it was given, and the second gives samples. */
static void eight(const int64_t *in, int64_t *out, int step, int second)
{
    int64_t z1, z2, z3, z4, z5, t0, t1, t2, t3, t10, t11, t12, t13;
    int shift = second ? 13 + 2 + 3 : 13 - 2;
    int64_t round = INT64_C(1) << (shift - 1);

    z2 = in[2 * step];
    z3 = in[6 * step];
    z1 = (z2 + z3) * C_0_541196100;
    t2 = z1 - z3 * C_1_847759065;
    t3 = z1 + z2 * C_0_765366865;
    t0 = (in[0] + in[4 * step]) * 8192;
    t1 = (in[0] - in[4 * step]) * 8192;
    t10 = t0 + t3;
    t13 = t0 - t3;
    t11 = t1 + t2;
    t12 = t1 - t2;

    t0 = in[7 * step];
    t1 = in[5 * step];
    t2 = in[3 * step];
    t3 = in[1 * step];
    z1 = t0 + t3;
    z2 = t1 + t2;
    z3 = t0 + t2;
    z4 = t1 + t3;
    z5 = (z3 + z4) * C_1_175875602;
    t0 *= C_0_298631336;
    t1 *= C_2_053119869;
    t2 *= C_3_072711026;
    t3 *= C_1_501321110;
    z1 *= -C_0_899976223;
    z2 *= -C_2_562915447;
    z3 = z3 * -C_1_961570560 + z5;
    z4 = z4 * -C_0_390180644 + z5;
    t0 += z1 + z3;
    t1 += z2 + z4;
    t2 += z2 + z3;
    t3 += z1 + z4;

    out[0 * step] = (t10 + t3 + round) >> shift;
    out[7 * step] = (t10 - t3 + round) >> shift;
    out[1 * step] = (t11 + t2 + round) >> shift;
    out[6 * step] = (t11 - t2 + round) >> shift;
    out[2 * step] = (t12 + t1 + round) >> shift;
    out[5 * step] = (t12 - t1 + round) >> shift;
    out[3 * step] = (t13 + t0 + round) >> shift;
    out[4 * step] = (t13 - t0 + round) >> shift;
}

static void planes_made(jpeg *j)
{
    component *c;
    int64_t in[64], half[64], out[64], value;
    const int16_t *block;
    uint8_t *to;
    uint32_t bx, by;
    int i, k;

    for (i = 0; i < j->count; i++) {
        c = &j->parts[i];
        for (by = 0; by < c->high; by++)
            for (bx = 0; bx < c->wide; bx++) {
                block = c->coefs + ((size_t)by * c->wide + bx) * 64;
                for (k = 0; k < 64; k++) {
                    /* Held to what a coefficient can be, which no picture
                     * is changed by and no made-up file can get past. */
                    value = (int64_t)block[k] * j->quant[c->quant][k];
                    in[k] = value > 32767 ? 32767 : value < -32768 ? -32768 : value;
                }
                for (k = 0; k < 8; k++)
                    eight(in + k, half + k, 8, 0);
                for (k = 0; k < 8; k++)
                    eight(half + 8 * k, out + 8 * k, 1, 1);
                to = c->plane + ((size_t)by * 8 * c->wide + bx) * 8;
                for (k = 0; k < 64; k++) {
                    value = out[k] + 128;
                    to[(size_t)(k >> 3) * 8 * c->wide + (size_t)(k & 7)] = (uint8_t)(value < 0 ? 0 : value > 255 ? 255 : value);
                }
            }
    }
}

static uint8_t held(int32_t value)
{
    return (uint8_t)(value < 0 ? 0 : value > 255 ? 255 : value);
}

/* The sample of a part that lies under a pixel. A part kept at less than
 * full size has each of its samples repeated. */
static int32_t under(const jpeg *j, const component *c, uint32_t x, uint32_t y)
{
    return c->plane[(size_t)(y * (uint32_t)c->down / (uint32_t)j->down_most) * 8 * c->wide
                    + x * (uint32_t)c->across / (uint32_t)j->across_most];
}

static void pixels_made(const jpeg *j, imgpix_pixels *out)
{
    uint8_t *to = out->rgba;
    uint32_t x, y;
    int32_t a, b, c, d, red, green, blue;
    int as_they_are = j->count == 3 && (j->adobe ? j->transform == 0
                                                 : j->parts[0].id == 'R' && j->parts[1].id == 'G' && j->parts[2].id == 'B');

    for (y = 0; y < j->height; y++)
        for (x = 0; x < j->width; x++, to += 4) {
            a = under(j, &j->parts[0], x, y);
            to[3] = 255;
            if (j->count == 1) {
                to[0] = to[1] = to[2] = (uint8_t)a;
                continue;
            }
            b = under(j, &j->parts[1], x, y);
            c = under(j, &j->parts[2], x, y);
            if (as_they_are || (j->count == 4 && j->transform != 2)) {
                red   = a;
                green = b;
                blue  = c;
            } else {
                red   = a + ((91881 * (c - 128) + 32768) >> 16);
                green = a + ((-22554 * (b - 128) - 46802 * (c - 128) + 32768) >> 16);
                blue  = a + ((116130 * (b - 128) + 32768) >> 16);
            }
            if (j->count == 4) {
                /* Four inks. The program that made such files common writes
                 * each upside down, as how much paper shows through it, and
                 * every file of four is read so, with its mark or without,
                 * as the programs that show pictures read them. Where three
                 * of the four were written as light and colour, what comes
                 * back from those is the ink itself, and the fourth is as
                 * it was. */
                d = under(j, &j->parts[3], x, y);
                if (j->transform == 2) {
                    red   = 255 - held(red);
                    green = 255 - held(green);
                    blue  = 255 - held(blue);
                }
                red   = (held(red) * d * 2 + 255) / 510;
                green = (held(green) * d * 2 + 255) / 510;
                blue  = (held(blue) * d * 2 + 255) / 510;
            }
            to[0] = held(red);
            to[1] = held(green);
            to[2] = held(blue);
        }
}

/* ---- the file -------------------------------------------------------------- */

int imgpix_jpeg_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out)
{
    jpeg *j;
    size_t at = 2, seg_len;
    int code = IMGPIX_OK, marker, ended = 0, i;

    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    if (len < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8)
        return IMGPIX_E_IMAGE;
    j = (jpeg *)imgpix_malloc(sizeof *j);
    if (!j)
        return IMGPIX_E_MEMORY;
    memset(j, 0, sizeof *j);

    while (code == IMGPIX_OK && !ended) {
        /* To the next marker: a byte of all ones, then one that is neither
         * zero nor all ones. */
        while (at < len && !(bytes[at] == 0xFF && at + 1 < len && bytes[at + 1] != 0 && bytes[at + 1] != 0xFF))
            at++;
        if (len - at < 2) {
            /* No marker for the end. A picture written in one pass, each of
             * whose parts was read whole, is a picture all the same. One
             * written in passes that each add detail is not: nothing but
             * the marker says that the last pass has come. */
            code  = j->seen_scan && !j->progressive ? IMGPIX_OK : IMGPIX_E_IMAGE;
            ended = 1;
            break;
        }
        marker = bytes[at + 1];
        at += 2;
        if (marker == 0xD9) {
            ended = 1;
            break;
        }
        if (marker == 0xD8 || (marker >= 0xD0 && marker <= 0xD7) || marker == 0x01)
            continue;
        if (len - at < 2)
            code = IMGPIX_E_IMAGE;
        seg_len = code == IMGPIX_OK ? be16(bytes + at) : 0;
        if (code == IMGPIX_OK && (seg_len < 2 || seg_len > len - at))
            code = IMGPIX_E_IMAGE;
        if (code != IMGPIX_OK)
            break;
        switch (marker) {
        case 0xC0:
        case 0xC1:
        case 0xC2:
            j->progressive = marker == 0xC2;
            code = frame_read(j, bytes + at + 2, seg_len - 2, most);
            break;
        case 0xC4:
            code = codes_read(j, bytes + at + 2, seg_len - 2);
            break;
        case 0xDB:
            code = quants_read(j, bytes + at + 2, seg_len - 2);
            break;
        case 0xDD:
            if (seg_len != 4)
                code = IMGPIX_E_IMAGE;
            else
                j->restart = be16(bytes + at + 2);
            break;
        case 0xEE:
            if (seg_len >= 14 && memcmp(bytes + at + 2, "Adobe", 5) == 0) {
                j->adobe     = 1;
                j->transform = bytes[at + 13];
            }
            break;
        case 0xDA:
            j->bits.b = bytes;
            j->bits.n = len;
            code = scan_read(j, bytes + at + 2, seg_len - 2, at + seg_len);
            /* The scan's data runs to wherever its reading stopped, and the
             * search for the next marker goes on from there. */
            at = j->bits.at;
            seg_len = 0;
            break;
        case 0xC3: case 0xC5: case 0xC6: case 0xC7: case 0xC8: case 0xC9: case 0xCA: case 0xCB:
        case 0xCD: case 0xCE: case 0xCF: case 0xDC:
            code = IMGPIX_E_IMAGE;
            break;
        default:
            break;
        }
        at += seg_len;
    }

    if (code == IMGPIX_OK && !j->seen_scan)
        code = IMGPIX_E_IMAGE;
    /* Every part was read, and has the table its numbers are scaled by. */
    for (i = 0; code == IMGPIX_OK && i < j->count; i++)
        if (!j->parts[i].scanned || !j->quant_there[j->parts[i].quant])
            code = IMGPIX_E_IMAGE;
    if (code == IMGPIX_OK)
        code = imgpix_pixels_make(out, j->width, j->height, most);
    if (code == IMGPIX_OK) {
        planes_made(j);
        pixels_made(j, out);
    }
    for (i = 0; i < 4; i++) {
        size_t blocks = (size_t)j->parts[i].wide * j->parts[i].high * 64;

        if (j->parts[i].coefs) {
            imgpix_wipe(j->parts[i].coefs, blocks * sizeof(int16_t));
            imgpix_free(j->parts[i].coefs);
        }
        if (j->parts[i].plane) {
            imgpix_wipe(j->parts[i].plane, blocks);
            imgpix_free(j->parts[i].plane);
        }
    }
    imgpix_wipe(j, sizeof *j);
    imgpix_free(j);
    if (code != IMGPIX_OK)
        imgpix_pixels_free(out);
    return code;
}
