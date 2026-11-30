#include "imgpix/webp.h"

#include "imgpix/imgpix.h"
#include "imgpix/vp8tables.h"
#include "imgpix/wipe.h"

#include <string.h>

/* The lossy half of WebP: one key frame of VP8, read as RFC 6386 says and as
 * the decoder printed in it reads one. A frame is a tag of ten bytes, a first
 * part that holds its header and how each macroblock of 16 by 16 pixels is
 * guessed from its neighbours, and up to eight more parts that hold what
 * each macroblock differs from its guess by. A guess is made from pixels as
 * they were before the edges between blocks were smoothed, so the whole
 * picture is put together first and smoothed afterwards. */

/* Numbers below zero are shifted right here, as they are in the RFC, and
 * what that gives is the compiler's to say. Every compiler this is built
 * with keeps the sign. One that did not stops here. */
typedef char vp8_shift_keeps_the_sign[((-8) >> 1) == -4 ? 1 : -1];

enum { DC_PRED, V_PRED, H_PRED, TM_PRED, B_PRED };
enum { B_DC_PRED, B_TM_PRED, B_VE_PRED, B_HE_PRED, B_LD_PRED, B_RD_PRED, B_VR_PRED, B_VL_PRED, B_HD_PRED, B_HU_PRED };
enum { DCT_0, DCT_1, DCT_2, DCT_3, DCT_4, DCT_CAT1, DCT_CAT2, DCT_CAT3, DCT_CAT4, DCT_CAT5, DCT_CAT6, DCT_EOB };
enum { Y1, Y2, CHROMA };

/* The trees of sections 10, 11.2, 11.4 and 13.2: a number above zero is
 * where to look next, and one that is not is what was read, with its sign
 * turned. */
static const int8_t segment_tree[6] = { 2, 4, -0, -1, -2, -3 };
static const int8_t ymode_tree[8]   = { -B_PRED, 2, 4, 6, -DC_PRED, -V_PRED, -H_PRED, -TM_PRED };
static const int8_t uvmode_tree[6]  = { -DC_PRED, 2, -V_PRED, 4, -H_PRED, -TM_PRED };
static const int8_t bmode_tree[18]  = { -B_DC_PRED, 2, -B_TM_PRED, 4, -B_VE_PRED, 6, 8, 12, -B_HE_PRED, 10,
                                        -B_RD_PRED, -B_VR_PRED, -B_LD_PRED, 14, -B_VL_PRED, 16, -B_HD_PRED, -B_HU_PRED };
static const int8_t token_tree[22]  = { -DCT_EOB, 2, -DCT_0, 4, -DCT_1, 6, 8, 12, -DCT_2, 10, -DCT_3, -DCT_4, 14, 16,
                                        -DCT_CAT1, -DCT_CAT2, 18, 20, -DCT_CAT3, -DCT_CAT4, -DCT_CAT5, -DCT_CAT6 };

/* ---- the reader of bits, each with a likelihood (section 7) --------------- */

typedef struct {
    const uint8_t *in;
    size_t         len, at;
    uint32_t       value, range;
    int            count, over;
    int64_t        shifted, most;
} booler;

/* over says that this is not a part an encoder wrote whole: it has no bytes,
 * or it begins with a number past the range every part begins with, or more
 * was asked of it than its bytes can answer. */
static void booler_begin(booler *d, const uint8_t *in, size_t len)
{
    memset(d, 0, sizeof *d);
    d->in    = in;
    d->len   = len;
    d->range = 255;
    d->most  = (int64_t)len * 8 - 8;
    for (; d->at < 2; d->at++)
        d->value = (d->value << 8) | (d->at < len ? in[d->at] : 0);
    d->over = len == 0 || d->value >= (d->range << 8);
}

static int flag(booler *d, int likely)
{
    uint32_t split = 1 + (((d->range - 1) * (uint32_t)likely) >> 8), whole = split << 8;
    int bit = 0;

    if (d->shifted > d->most)
        d->over = 1;
    if (d->value >= whole) {
        bit = 1;
        d->range -= split;
        d->value -= whole;
    } else {
        d->range = split;
    }
    while (d->range < 128) {
        d->value <<= 1;
        d->range <<= 1;
        d->shifted++;
        if (++d->count == 8) {
            d->count = 0;
            if (d->at < d->len)
                d->value |= d->in[d->at++];
        }
    }
    return bit;
}

static int number(booler *d, int bits)
{
    int value = 0;

    while (bits--)
        value = (value << 1) | flag(d, 128);
    return value;
}

/* A number with its sign after it, when a flag says that there is one. */
static int maybe(booler *d, int bits)
{
    int value;

    if (!flag(d, 128))
        return 0;
    value = number(d, bits);
    return flag(d, 128) ? -value : value;
}

static int tree_read(booler *d, const int8_t *tree, const uint8_t *likely, int from)
{
    int at = from;

    while ((at = tree[at + flag(d, likely[at >> 1])]) > 0) {
    }
    return -at;
}

/* ---- the header of a frame (sections 9 and 19.2) -------------------------- */

typedef struct {
    int     segmented, mapped, absolute, quant[4], strength[4];
    uint8_t segment_likely[3];
    int     simple, level, sharpness, adjusted, ref_delta[4], mode_delta[4];
    int     parts;
    int     q, y1_dc, y2_dc, y2_ac, uv_dc, uv_ac;
    int     skipping, skip_likely, colour;
    uint8_t likely[4][8][3][11];
} header;

static void header_read(booler *d, header *h)
{
    int i, j, k, l;

    memset(h, 0, sizeof *h);
    memcpy(h->likely, vp8_default_probs, sizeof h->likely);
    /* Which colours these are, and a promise that no pixel will need
     * holding to a byte: every pixel is held to one whatever is promised. */
    h->colour = flag(d, 128);
    (void)flag(d, 128);

    h->segmented = flag(d, 128);
    if (h->segmented) {
        h->mapped = flag(d, 128);
        if (flag(d, 128)) {
            h->absolute = flag(d, 128);
            for (i = 0; i < 4; i++)
                h->quant[i] = maybe(d, 7);
            for (i = 0; i < 4; i++)
                h->strength[i] = maybe(d, 6);
        }
        if (h->mapped)
            for (i = 0; i < 3; i++)
                h->segment_likely[i] = (uint8_t)(flag(d, 128) ? number(d, 8) : 255);
    }

    h->simple    = flag(d, 128);
    h->level     = number(d, 6);
    h->sharpness = number(d, 3);
    h->adjusted  = flag(d, 128);
    if (h->adjusted && flag(d, 128)) {
        for (i = 0; i < 4; i++)
            h->ref_delta[i] = maybe(d, 6);
        for (i = 0; i < 4; i++)
            h->mode_delta[i] = maybe(d, 6);
    }

    h->parts = 1 << number(d, 2);

    h->q     = number(d, 7);
    h->y1_dc = maybe(d, 4);
    h->y2_dc = maybe(d, 4);
    h->y2_ac = maybe(d, 4);
    h->uv_dc = maybe(d, 4);
    h->uv_ac = maybe(d, 4);

    /* Whether the likelihoods outlive this frame, and no frame follows it. */
    (void)flag(d, 128);
    for (i = 0; i < 4; i++)
        for (j = 0; j < 8; j++)
            for (k = 0; k < 3; k++)
                for (l = 0; l < 11; l++)
                    if (flag(d, vp8_update_probs[i][j][k][l]))
                        h->likely[i][j][k][l] = (uint8_t)number(d, 8);

    h->skipping = flag(d, 128);
    if (h->skipping)
        h->skip_likely = number(d, 8);
}

/* ---- the decoder ---------------------------------------------------------- */

typedef struct {
    header             h;
    booler             first, tokens[8];
    int                factor[4][3][2];
    uint32_t           across, down;
    uint8_t           *above_modes, *above_some, *edges;
    uint8_t            left_modes[4], left_some[9];
    imgpix_vp8_frame *frame;
} decoder;

typedef struct {
    int     segment, skip, ymode, uvmode;
    uint8_t modes[16];
} macroblock;

static int held(int value, int most)
{
    return value < 0 ? 0 : value > most ? most : value;
}

/* What a coefficient is multiplied by (sections 9.6 and 14.1): one number
 * for the first of a block and one for the rest, for each kind of block and
 * for each of the four segments a macroblock can say it is in. */
static void factors_set(decoder *v)
{
    const header *h = &v->h;
    int segment, q;

    for (segment = 0; segment < 4; segment++) {
        q = h->q;
        if (h->segmented)
            q = h->absolute ? h->quant[segment] : q + h->quant[segment];
        v->factor[segment][Y1][0]     = vp8_dc_q[held(q + h->y1_dc, 127)];
        v->factor[segment][Y1][1]     = vp8_ac_q[held(q, 127)];
        v->factor[segment][CHROMA][0] = vp8_dc_q[held(q + h->uv_dc, 127)];
        v->factor[segment][CHROMA][1] = vp8_ac_q[held(q + h->uv_ac, 127)];
        v->factor[segment][Y2][0]     = vp8_dc_q[held(q + h->y2_dc, 127)] * 2;
        v->factor[segment][Y2][1]     = vp8_ac_q[held(q + h->y2_ac, 127)] * 155 / 100;
        if (v->factor[segment][Y2][1] < 8)
            v->factor[segment][Y2][1] = 8;
        if (v->factor[segment][CHROMA][0] > 132)
            v->factor[segment][CHROMA][0] = 132;
    }
}

/* How a macroblock is guessed (section 11): the segment it is in, whether it
 * has nothing to add to its guess, the way its light is guessed, a way for
 * each of its sixteen small blocks when they are guessed one at a time, and
 * the way its colour is guessed. A small block's way is read by the light of
 * the ways of the block above it and of the one to its left. */
static void modes_read(decoder *v, uint32_t mbx, macroblock *m)
{
    static const uint8_t implied[4] = { B_DC_PRED, B_VE_PRED, B_HE_PRED, B_TM_PRED };
    booler *d = &v->first;
    uint8_t *above = v->above_modes + 4 * (size_t)mbx;
    int i, a, l;

    m->segment = v->h.mapped ? tree_read(d, segment_tree, v->h.segment_likely, 0) : 0;
    m->skip    = v->h.skipping ? flag(d, v->h.skip_likely) : 0;
    m->ymode   = tree_read(d, ymode_tree, vp8_ymode_probs, 0);
    for (i = 0; i < 16; i++) {
        if (m->ymode == B_PRED) {
            a = i < 4 ? above[i] : m->modes[i - 4];
            l = i & 3 ? m->modes[i - 1] : v->left_modes[i >> 2];
            m->modes[i] = (uint8_t)tree_read(d, bmode_tree, vp8_bmode_probs[a][l], 0);
        } else {
            m->modes[i] = implied[m->ymode];
        }
    }
    m->uvmode = tree_read(d, uvmode_tree, vp8_uvmode_probs, 0);
    for (i = 0; i < 4; i++) {
        above[i]         = m->modes[12 + i];
        v->left_modes[i] = m->modes[4 * i + 3];
    }
}

/* A number as the sixteen bits it is kept in. */
static int16_t as16(int32_t value)
{
    uint32_t low = (uint32_t)value & 0xFFFF;

    return (int16_t)(low >= 0x8000 ? (int32_t)low - 0x10000 : (int32_t)low);
}

static int extra(booler *d, const uint8_t *likely)
{
    int value = 0;

    do {
        value += value + flag(d, *likely);
    } while (*++likely);
    return value;
}

/* The coefficients of one block (section 13). Where the reading stopped is
 * returned: from first when there was nothing. */
static int block_read(booler *d, uint8_t likely[8][3][11], int before, int first, const int *factor, int16_t *out)
{
    int at = first, token, value, after_zero = 0;

    while (at < 16) {
        token = tree_read(d, token_tree, likely[vp8_bands[at]][before], after_zero ? 2 : 0);
        if (token == DCT_EOB)
            break;
        if (token == DCT_0) {
            after_zero = 1;
            before     = 0;
            at++;
            continue;
        }
        switch (token) {
        case DCT_CAT1: value = 5 + extra(d, vp8_cat1); break;
        case DCT_CAT2: value = 7 + extra(d, vp8_cat2); break;
        case DCT_CAT3: value = 11 + extra(d, vp8_cat3); break;
        case DCT_CAT4: value = 19 + extra(d, vp8_cat4); break;
        case DCT_CAT5: value = 35 + extra(d, vp8_cat5); break;
        case DCT_CAT6: value = 67 + extra(d, vp8_cat6); break;
        default:       value = token; break;
        }
        if (flag(d, 128))
            value = -value;
        out[vp8_zigzag[at]] = as16(value * factor[at > 0]);
        before     = token == DCT_1 ? 1 : 2;
        after_zero = 0;
        at++;
    }
    return at;
}

/* What a macroblock adds to its guess: the block of sixteen firsts when
 * there is one, the sixteen of light, and four of each colour. Whether each
 * block had anything in it is kept for the blocks below and to the right to
 * be read by, in nine places: four of light, two of each colour, and the
 * block of firsts. 1 when anything was read at all. */
static int residue_read(decoder *v, booler *d, uint32_t mbx, const macroblock *m, int16_t coeffs[25][16])
{
    static const uint8_t left_place[25]  = { 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8 };
    static const uint8_t above_place[25] = { 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 4, 5, 4, 5, 6, 7, 6, 7, 8 };
    uint8_t *above = v->above_some + 9 * (size_t)mbx, *left = v->left_some;
    int i, at, kind = 3, first = 0, any = 0;

    if (m->skip) {
        memset(above, 0, 8);
        memset(left, 0, 8);
        if (m->ymode != B_PRED)
            above[8] = left[8] = 0;
        return 0;
    }
    if (m->ymode != B_PRED) {
        at = block_read(d, v->h.likely[1], above[8] + left[8], 0, v->factor[m->segment][Y2], coeffs[24]);
        above[8] = left[8] = at > 0;
        any  |= at > 0;
        kind  = 0;
        first = 1;
    }
    for (i = 0; i < 24; i++) {
        if (i == 16) {
            kind  = 2;
            first = 0;
        }
        at = block_read(d, v->h.likely[kind], above[above_place[i]] + left[left_place[i]], first,
                        v->factor[m->segment][i < 16 ? Y1 : CHROMA], coeffs[i]);
        above[above_place[i]] = left[left_place[i]] = at > first;
        any |= at > first;
    }
    return any;
}

/* ---- from coefficients to pixels (section 14) ----------------------------- */

/* The block of firsts, turned back into the first coefficient of each of the
 * sixteen blocks of light. */
static void firsts_put(int16_t coeffs[25][16])
{
    const int16_t *in = coeffs[24];
    int32_t mid[16], a, b, c, d;
    int i;

    for (i = 0; i < 4; i++) {
        a = in[i] + in[12 + i];
        b = in[4 + i] + in[8 + i];
        c = in[4 + i] - in[8 + i];
        d = in[i] - in[12 + i];
        mid[i]      = a + b;
        mid[4 + i]  = c + d;
        mid[8 + i]  = a - b;
        mid[12 + i] = d - c;
    }
    for (i = 0; i < 4; i++) {
        a = mid[4 * i] + mid[4 * i + 3];
        b = mid[4 * i + 1] + mid[4 * i + 2];
        c = mid[4 * i + 1] - mid[4 * i + 2];
        d = mid[4 * i] - mid[4 * i + 3];
        coeffs[4 * i][0]     = as16((a + b + 3) >> 3);
        coeffs[4 * i + 1][0] = as16((c + d + 3) >> 3);
        coeffs[4 * i + 2][0] = as16((a - b + 3) >> 3);
        coeffs[4 * i + 3][0] = as16((d - c + 3) >> 3);
    }
}

static uint8_t pixel(int64_t value)
{
    return (uint8_t)(value < 0 ? 0 : value > 255 ? 255 : value);
}

#define BY_SINE(n)   (((n) * 35468) >> 16)
#define BY_COSINE(n) ((n) + (((n) * 20091) >> 16))

/* One block of coefficients turned back into sixteen differences, each
 * added to the guess that is already where the pixel goes. */
static void block_add(const int16_t *in, uint8_t *to, ptrdiff_t stride)
{
    int64_t mid[16], a, b, c, d;
    int i;

    for (i = 0; i < 16 && !in[i]; i++) {
    }
    if (i == 16)
        return;
    for (i = 0; i < 4; i++) {
        a = (int64_t)in[i] + in[8 + i];
        b = (int64_t)in[i] - in[8 + i];
        c = BY_SINE((int64_t)in[4 + i]) - BY_COSINE((int64_t)in[12 + i]);
        d = BY_COSINE((int64_t)in[4 + i]) + BY_SINE((int64_t)in[12 + i]);
        mid[i]      = a + d;
        mid[4 + i]  = b + c;
        mid[8 + i]  = b - c;
        mid[12 + i] = a - d;
    }
    for (i = 0; i < 4; i++, to += stride) {
        a = mid[4 * i] + mid[4 * i + 2];
        b = mid[4 * i] - mid[4 * i + 2];
        c = BY_SINE(mid[4 * i + 1]) - BY_COSINE(mid[4 * i + 3]);
        d = BY_COSINE(mid[4 * i + 1]) + BY_SINE(mid[4 * i + 3]);
        to[0] = pixel(to[0] + ((a + d + 4) >> 3));
        to[1] = pixel(to[1] + ((b + c + 4) >> 3));
        to[2] = pixel(to[2] + ((b - c + 4) >> 3));
        to[3] = pixel(to[3] + ((a - d + 4) >> 3));
    }
}

/* ---- the guesses (section 12) --------------------------------------------- */

/* A whole block of size pixels a side, guessed from the row above it and
 * the column to its left. Past the top of the picture the row is all 127 and
 * past its left the column is all 129, which is how the planes are edged,
 * but an average is taken only of what is in the picture. */
static void whole_guess(uint8_t *to, ptrdiff_t stride, int size, int mode, int has_above, int has_left)
{
    const uint8_t *above = to - stride;
    int x, y, sum = 0, shift = size == 16 ? 3 : 2, value = 128;

    switch (mode) {
    case DC_PRED:
        for (x = 0; x < size; x++)
            sum += (has_above ? above[x] : 0) + (has_left ? to[x * stride - 1] : 0);
        shift += has_above + has_left;
        if (has_above || has_left)
            value = (sum + (1 << (shift - 1))) >> shift;
        for (y = 0; y < size; y++)
            memset(to + y * stride, value, (size_t)size);
        break;
    case V_PRED:
        for (y = 0; y < size; y++)
            memcpy(to + y * stride, above, (size_t)size);
        break;
    case H_PRED:
        for (y = 0; y < size; y++)
            memset(to + y * stride, to[y * stride - 1], (size_t)size);
        break;
    default:
        for (y = 0; y < size; y++)
            for (x = 0; x < size; x++)
                to[y * stride + x] = pixel(to[y * stride - 1] + above[x] - above[-1]);
        break;
    }
}

static int avg2(int x, int y)
{
    return (x + y + 1) >> 1;
}

static int avg3(int x, int y, int z)
{
    return (x + y + y + z + 2) >> 2;
}

#define AVG2P(p) avg2((p)[0], (p)[1])
#define AVG3P(p) avg3((p)[-1], (p)[0], (p)[1])

/* The nth small block of a macroblock of light, guessed from the four pixels
 * to its left, the eight above it and to the right of those, and the one in
 * the corner. The four above and to the right of a block on the macroblock's
 * right edge are the ones above the macroblock, whichever row the block is
 * in: what lies to the right of the others has not been made yet. This is
 * the RFC's subblock_intra_predict, with its names. */
static void small_guess(uint8_t *mb, ptrdiff_t stride, int n, int mode)
{
    uint8_t *to = mb + (n >> 2) * 4 * stride + (n & 3) * 4;
    const uint8_t *right = (n & 3) == 3 ? mb - stride + 16 : to - stride + 4;
    uint8_t above[9], left[5], E[9], B[4][4];
    const uint8_t *A = above + 1, *L = left + 1;
    int r, c, v;

    above[0] = left[0] = to[-stride - 1];
    for (c = 0; c < 4; c++) {
        above[1 + c] = to[c - stride];
        above[5 + c] = right[c];
        left[1 + c]  = to[c * stride - 1];
    }
    E[0] = L[3];
    E[1] = L[2];
    E[2] = L[1];
    E[3] = L[0];
    E[4] = A[-1];
    E[5] = A[0];
    E[6] = A[1];
    E[7] = A[2];
    E[8] = A[3];

    switch (mode) {
    case B_DC_PRED:
        v = 4;
        for (c = 0; c < 4; c++)
            v += A[c] + L[c];
        memset(B, v >> 3, sizeof B);
        break;
    case B_TM_PRED:
        for (r = 0; r < 4; r++)
            for (c = 0; c < 4; c++)
                B[r][c] = pixel(L[r] + A[c] - A[-1]);
        break;
    case B_VE_PRED:
        for (c = 0; c < 4; c++)
            B[0][c] = B[1][c] = B[2][c] = B[3][c] = (uint8_t)AVG3P(A + c);
        break;
    case B_HE_PRED:
        memset(B[3], avg3(L[2], L[3], L[3]), 4);
        for (r = 2; r >= 0; r--)
            memset(B[r], AVG3P(L + r), 4);
        break;
    case B_LD_PRED:
        B[0][0] = (uint8_t)AVG3P(A + 1);
        B[0][1] = B[1][0] = (uint8_t)AVG3P(A + 2);
        B[0][2] = B[1][1] = B[2][0] = (uint8_t)AVG3P(A + 3);
        B[0][3] = B[1][2] = B[2][1] = B[3][0] = (uint8_t)AVG3P(A + 4);
        B[1][3] = B[2][2] = B[3][1] = (uint8_t)AVG3P(A + 5);
        B[2][3] = B[3][2] = (uint8_t)AVG3P(A + 6);
        B[3][3] = (uint8_t)avg3(A[6], A[7], A[7]);
        break;
    case B_RD_PRED:
        B[3][0] = (uint8_t)AVG3P(E + 1);
        B[3][1] = B[2][0] = (uint8_t)AVG3P(E + 2);
        B[3][2] = B[2][1] = B[1][0] = (uint8_t)AVG3P(E + 3);
        B[3][3] = B[2][2] = B[1][1] = B[0][0] = (uint8_t)AVG3P(E + 4);
        B[2][3] = B[1][2] = B[0][1] = (uint8_t)AVG3P(E + 5);
        B[1][3] = B[0][2] = (uint8_t)AVG3P(E + 6);
        B[0][3] = (uint8_t)AVG3P(E + 7);
        break;
    case B_VR_PRED:
        B[3][0] = (uint8_t)AVG3P(E + 2);
        B[2][0] = (uint8_t)AVG3P(E + 3);
        B[3][1] = B[1][0] = (uint8_t)AVG3P(E + 4);
        B[2][1] = B[0][0] = (uint8_t)AVG2P(E + 4);
        B[3][2] = B[1][1] = (uint8_t)AVG3P(E + 5);
        B[2][2] = B[0][1] = (uint8_t)AVG2P(E + 5);
        B[3][3] = B[1][2] = (uint8_t)AVG3P(E + 6);
        B[2][3] = B[0][2] = (uint8_t)AVG2P(E + 6);
        B[1][3] = (uint8_t)AVG3P(E + 7);
        B[0][3] = (uint8_t)AVG2P(E + 7);
        break;
    case B_VL_PRED:
        B[0][0] = (uint8_t)AVG2P(A);
        B[1][0] = (uint8_t)AVG3P(A + 1);
        B[2][0] = B[0][1] = (uint8_t)AVG2P(A + 1);
        B[1][1] = B[3][0] = (uint8_t)AVG3P(A + 2);
        B[2][1] = B[0][2] = (uint8_t)AVG2P(A + 2);
        B[3][1] = B[1][2] = (uint8_t)AVG3P(A + 3);
        B[2][2] = B[0][3] = (uint8_t)AVG2P(A + 3);
        B[3][2] = B[1][3] = (uint8_t)AVG3P(A + 4);
        B[2][3] = (uint8_t)AVG3P(A + 5);
        B[3][3] = (uint8_t)AVG3P(A + 6);
        break;
    case B_HD_PRED:
        B[3][0] = (uint8_t)AVG2P(E);
        B[3][1] = (uint8_t)AVG3P(E + 1);
        B[2][0] = B[3][2] = (uint8_t)AVG2P(E + 1);
        B[2][1] = B[3][3] = (uint8_t)AVG3P(E + 2);
        B[2][2] = B[1][0] = (uint8_t)AVG2P(E + 2);
        B[2][3] = B[1][1] = (uint8_t)AVG3P(E + 3);
        B[1][2] = B[0][0] = (uint8_t)AVG2P(E + 3);
        B[1][3] = B[0][1] = (uint8_t)AVG3P(E + 4);
        B[0][2] = (uint8_t)AVG3P(E + 5);
        B[0][3] = (uint8_t)AVG3P(E + 6);
        break;
    default:
        B[0][0] = (uint8_t)AVG2P(L);
        B[0][1] = (uint8_t)AVG3P(L + 1);
        B[0][2] = B[1][0] = (uint8_t)AVG2P(L + 1);
        B[0][3] = B[1][1] = (uint8_t)AVG3P(L + 2);
        B[1][2] = B[2][0] = (uint8_t)AVG2P(L + 2);
        B[1][3] = B[2][1] = (uint8_t)avg3(L[2], L[3], L[3]);
        B[2][2] = B[2][3] = B[3][0] = B[3][1] = B[3][2] = B[3][3] = L[3];
        break;
    }
    for (r = 0; r < 4; r++)
        memcpy(to + r * stride, B[r], 4);
}

/* A macroblock's pixels: each guess, and what was read added to it. */
static void macroblock_put(decoder *v, uint32_t mbx, uint32_t mby, const macroblock *m, int16_t coeffs[25][16])
{
    imgpix_vp8_frame *f = v->frame;
    ptrdiff_t ys = (ptrdiff_t)f->y_stride, cs = (ptrdiff_t)f->c_stride;
    uint8_t *y = f->y + (ptrdiff_t)mby * 16 * ys + (ptrdiff_t)mbx * 16;
    uint8_t *u = f->u + (ptrdiff_t)mby * 8 * cs + (ptrdiff_t)mbx * 8;
    uint8_t *w = f->v + (ptrdiff_t)mby * 8 * cs + (ptrdiff_t)mbx * 8;
    int i;

    if (m->ymode == B_PRED) {
        for (i = 0; i < 16; i++) {
            small_guess(y, ys, i, m->modes[i]);
            block_add(coeffs[i], y + (i >> 2) * 4 * ys + (i & 3) * 4, ys);
        }
    } else {
        firsts_put(coeffs);
        whole_guess(y, ys, 16, m->ymode, mby > 0, mbx > 0);
        for (i = 0; i < 16; i++)
            block_add(coeffs[i], y + (i >> 2) * 4 * ys + (i & 3) * 4, ys);
    }
    whole_guess(u, cs, 8, m->uvmode, mby > 0, mbx > 0);
    whole_guess(w, cs, 8, m->uvmode, mby > 0, mbx > 0);
    for (i = 0; i < 4; i++) {
        block_add(coeffs[16 + i], u + (i >> 1) * 4 * cs + (i & 1) * 4, cs);
        block_add(coeffs[20 + i], w + (i >> 1) * 4 * cs + (i & 1) * 4, cs);
    }
}

/* ---- the smoothing of edges (section 15) ---------------------------------- */

static int gap(int a, int b)
{
    return a > b ? a - b : b - a;
}

static int held8(int value)
{
    return value < -128 ? -128 : value > 127 ? 127 : value;
}

/* p is the first pixel past an edge and step is the way across it. */
static int flat(const uint8_t *p, ptrdiff_t step, int limit)
{
    return gap(p[-step], p[0]) * 2 + (gap(p[-2 * step], p[step]) >> 1) <= limit;
}

static int calm(const uint8_t *p, ptrdiff_t step, int edge, int interior)
{
    return flat(p, step, 2 * edge + interior)
        && gap(p[-4 * step], p[-3 * step]) <= interior && gap(p[-3 * step], p[-2 * step]) <= interior
        && gap(p[-2 * step], p[-step]) <= interior && gap(p[3 * step], p[2 * step]) <= interior
        && gap(p[2 * step], p[step]) <= interior && gap(p[step], p[0]) <= interior;
}

static int sharp(const uint8_t *p, ptrdiff_t step, int threshold)
{
    return gap(p[-2 * step], p[-step]) > threshold || gap(p[step], p[0]) > threshold;
}

static void common(uint8_t *p, ptrdiff_t step, int outer)
{
    int p1 = p[-2 * step], p0 = p[-step], q0 = p[0], q1 = p[step], a, f1, f2;

    a = 3 * (q0 - p0);
    if (outer)
        a += held8(p1 - q1);
    a  = held8(a);
    f1 = (a + 4 > 127 ? 127 : a + 4) >> 3;
    f2 = (a + 3 > 127 ? 127 : a + 3) >> 3;
    p[-step] = pixel(p0 + f2);
    p[0]     = pixel(q0 - f1);
    if (!outer) {
        a = (f1 + 1) >> 1;
        p[-2 * step] = pixel(p1 + a);
        p[step]      = pixel(q1 - a);
    }
}

static void between(uint8_t *p, ptrdiff_t step)
{
    int p2 = p[-3 * step], p1 = p[-2 * step], p0 = p[-step], q0 = p[0], q1 = p[step], q2 = p[2 * step], w, a;

    w = held8(held8(p1 - q1) + 3 * (q0 - p0));
    a = (27 * w + 63) >> 7;
    p[-step] = pixel(p0 + a);
    p[0]     = pixel(q0 - a);
    a = (18 * w + 63) >> 7;
    p[-2 * step] = pixel(p1 + a);
    p[step]      = pixel(q1 - a);
    a = (9 * w + 63) >> 7;
    p[-3 * step] = pixel(p2 + a);
    p[2 * step]  = pixel(q2 - a);
}

/* An edge count pixels long: step is the way across it and along the way
 * down it. outer says that it lies between two macroblocks. */
static void edge_normal(uint8_t *p, ptrdiff_t step, ptrdiff_t along, int count, int limit, int interior,
                        int threshold, int outer)
{
    int is_sharp;

    for (; count; count--, p += along)
        if (calm(p, step, limit, interior)) {
            is_sharp = sharp(p, step, threshold);
            if (outer && !is_sharp)
                between(p, step);
            else
                common(p, step, is_sharp);
        }
}

static void edge_simple(uint8_t *p, ptrdiff_t step, ptrdiff_t along, int limit)
{
    int count;

    for (count = 16; count; count--, p += along)
        if (flat(p, step, limit))
            common(p, step, 1);
}

/* Macroblock by macroblock as they are read: the edge to its left, the
 * edges down its middle, the edge above it and the edges across its middle,
 * in that order, each over what the ones before it left. */
static void edges_smooth(decoder *v)
{
    imgpix_vp8_frame *f = v->frame;
    ptrdiff_t ys = (ptrdiff_t)f->y_stride, cs = (ptrdiff_t)f->c_stride;
    uint32_t mbx, mby;
    uint8_t *y, *u, *w;
    int level, inner, interior, threshold, k;

    for (mby = 0; mby < v->down; mby++)
        for (mbx = 0; mbx < v->across; mbx++) {
            level = v->edges[2 * ((size_t)mby * v->across + mbx)];
            inner = v->edges[2 * ((size_t)mby * v->across + mbx) + 1];
            if (!level)
                continue;
            interior = level;
            if (v->h.sharpness) {
                interior >>= v->h.sharpness > 4 ? 2 : 1;
                if (interior > 9 - v->h.sharpness)
                    interior = 9 - v->h.sharpness;
            }
            if (interior < 1)
                interior = 1;
            threshold = (level >= 15) + (level >= 40);
            y = f->y + (ptrdiff_t)mby * 16 * ys + (ptrdiff_t)mbx * 16;
            u = f->u + (ptrdiff_t)mby * 8 * cs + (ptrdiff_t)mbx * 8;
            w = f->v + (ptrdiff_t)mby * 8 * cs + (ptrdiff_t)mbx * 8;
            if (v->h.simple) {
                if (mbx)
                    edge_simple(y, 1, ys, (level + 2) * 2 + interior);
                for (k = 4; inner && k < 16; k += 4)
                    edge_simple(y + k, 1, ys, level * 2 + interior);
                if (mby)
                    edge_simple(y, ys, 1, (level + 2) * 2 + interior);
                for (k = 4; inner && k < 16; k += 4)
                    edge_simple(y + k * ys, ys, 1, level * 2 + interior);
                continue;
            }
            if (mbx) {
                edge_normal(y, 1, ys, 16, level + 2, interior, threshold, 1);
                edge_normal(u, 1, cs, 8, level + 2, interior, threshold, 1);
                edge_normal(w, 1, cs, 8, level + 2, interior, threshold, 1);
            }
            if (inner) {
                for (k = 4; k < 16; k += 4)
                    edge_normal(y + k, 1, ys, 16, level, interior, threshold, 0);
                edge_normal(u + 4, 1, cs, 8, level, interior, threshold, 0);
                edge_normal(w + 4, 1, cs, 8, level, interior, threshold, 0);
            }
            if (mby) {
                edge_normal(y, ys, 1, 16, level + 2, interior, threshold, 1);
                edge_normal(u, cs, 1, 8, level + 2, interior, threshold, 1);
                edge_normal(w, cs, 1, 8, level + 2, interior, threshold, 1);
            }
            if (inner) {
                for (k = 4; k < 16; k += 4)
                    edge_normal(y + k * ys, ys, 1, 16, level, interior, threshold, 0);
                edge_normal(u + 4 * cs, cs, 1, 8, level, interior, threshold, 0);
                edge_normal(w + 4 * cs, cs, 1, 8, level, interior, threshold, 0);
            }
        }
}

/* How strongly a macroblock's edges are smoothed (section 15.4 as the
 * RFC's decoder reckons it): the frame's level or its segment's, held to
 * what a level can be, then moved by what the header says of a frame guessed
 * from itself and of a macroblock guessed a small block at a time. */
static int level_of(const header *h, const macroblock *m)
{
    int level = h->level;

    if (h->segmented)
        level = h->absolute ? h->strength[m->segment] : level + h->strength[m->segment];
    level = held(level, 63);
    if (h->adjusted) {
        level += h->ref_delta[0];
        if (m->ymode == B_PRED)
            level += h->mode_delta[0];
    }
    return held(level, 63);
}

/* ---- a frame -------------------------------------------------------------- */

int imgpix_vp8_size(const uint8_t *bytes, size_t len, uint32_t *width, uint32_t *height)
{
    uint32_t tag;

    *width  = 0;
    *height = 0;
    if (!bytes || len < 10)
        return IMGPIX_E_IMAGE;
    /* A key frame, of one of the four profiles there are, that is shown. */
    tag = (uint32_t)bytes[0] | ((uint32_t)bytes[1] << 8) | ((uint32_t)bytes[2] << 16);
    if ((tag & 1) || ((tag >> 1) & 7) > 3 || !((tag >> 4) & 1))
        return IMGPIX_E_IMAGE;
    if (bytes[3] != 0x9D || bytes[4] != 0x01 || bytes[5] != 0x2A)
        return IMGPIX_E_IMAGE;
    *width  = ((uint32_t)bytes[6] | ((uint32_t)bytes[7] << 8)) & 0x3FFF;
    *height = ((uint32_t)bytes[8] | ((uint32_t)bytes[9] << 8)) & 0x3FFF;
    return *width && *height ? IMGPIX_OK : IMGPIX_E_IMAGE;
}

void imgpix_vp8_free(imgpix_vp8_frame *frame)
{
    int i;

    for (i = 0; i < 3; i++)
        if (frame->room[i]) {
            imgpix_wipe(frame->room[i], frame->room_len[i]);
            imgpix_free(frame->room[i]);
        }
    memset(frame, 0, sizeof *frame);
}

/* The three planes, with a row above each and a column to the left of it
 * for the guesses made at the picture's edges, and four more columns to the
 * right of the light for the guesses that look above and to the right. */
static int planes_make(imgpix_vp8_frame *f)
{
    size_t rows[3];
    uint32_t y;
    int i;

    f->y_stride    = (size_t)f->wide + 5;
    f->c_stride    = (size_t)f->wide / 2 + 1;
    rows[0]        = (size_t)f->high + 1;
    rows[1]        = rows[2] = (size_t)f->high / 2 + 1;
    f->room_len[0] = f->y_stride * rows[0];
    f->room_len[1] = f->room_len[2] = f->c_stride * rows[1];
    for (i = 0; i < 3; i++) {
        f->room[i] = (uint8_t *)imgpix_malloc(f->room_len[i]);
        if (!f->room[i])
            return IMGPIX_E_MEMORY;
        memset(f->room[i], 0, f->room_len[i]);
        memset(f->room[i], 127, i ? f->c_stride : f->y_stride);
        for (y = 1; y < rows[i]; y++)
            f->room[i][y * (i ? f->c_stride : f->y_stride)] = 129;
    }
    f->y = f->room[0] + f->y_stride + 1;
    f->u = f->room[1] + f->c_stride + 1;
    f->v = f->room[2] + f->c_stride + 1;
    return IMGPIX_OK;
}

int imgpix_vp8_decode(const uint8_t *bytes, size_t len, imgpix_vp8_frame *out)
{
    decoder v;
    macroblock m;
    int16_t coeffs[25][16];
    const uint8_t *sizes, *rest = NULL;
    booler *tokens;
    size_t first_len = 0, rest_len = 0, part_len;
    uint32_t mbx, mby;
    uint8_t *last;
    int code, i, any;

    memset(out, 0, sizeof *out);
    memset(&v, 0, sizeof v);
    memset(coeffs, 0, sizeof coeffs);
    v.frame = out;
    code = imgpix_vp8_size(bytes, len, &out->width, &out->height);

    /* The first part, as long as the tag says, and the header at its head.
     * The one kind of colour there is has the number 0. */
    if (code == IMGPIX_OK) {
        first_len = ((size_t)bytes[0] | ((size_t)bytes[1] << 8) | ((size_t)bytes[2] << 16)) >> 5;
        if (first_len > len - 10)
            code = IMGPIX_E_IMAGE;
    }
    if (code == IMGPIX_OK) {
        booler_begin(&v.first, bytes + 10, first_len);
        header_read(&v.first, &v.h);
        if (v.first.over || v.h.colour)
            code = IMGPIX_E_IMAGE;
    }

    /* The other parts: three bytes of length for each but the last, which is
     * all that is left. One that says it is longer than what is left is not
     * all there. */
    if (code == IMGPIX_OK) {
        sizes    = bytes + 10 + first_len;
        rest_len = len - 10 - first_len;
        if (rest_len < 3 * (size_t)(v.h.parts - 1)) {
            code = IMGPIX_E_IMAGE;
        } else {
            rest      = sizes + 3 * (size_t)(v.h.parts - 1);
            rest_len -= 3 * (size_t)(v.h.parts - 1);
        }
        for (i = 0; code == IMGPIX_OK && i < v.h.parts; i++) {
            part_len = rest_len;
            if (i < v.h.parts - 1)
                part_len = (size_t)sizes[3 * i] | ((size_t)sizes[3 * i + 1] << 8) | ((size_t)sizes[3 * i + 2] << 16);
            if (part_len > rest_len) {
                code = IMGPIX_E_IMAGE;
            } else {
                booler_begin(&v.tokens[i], rest, part_len);
                rest     += part_len;
                rest_len -= part_len;
            }
        }
    }

    if (code == IMGPIX_OK) {
        factors_set(&v);
        v.across  = (out->width + 15) / 16;
        v.down    = (out->height + 15) / 16;
        out->wide = v.across * 16;
        out->high = v.down * 16;
        code = planes_make(out);
    }
    if (code == IMGPIX_OK) {
        v.above_modes = (uint8_t *)imgpix_malloc((size_t)v.across * 4);
        v.above_some  = (uint8_t *)imgpix_malloc((size_t)v.across * 9);
        v.edges       = (uint8_t *)imgpix_malloc((size_t)v.across * v.down * 2);
        if (!v.above_modes || !v.above_some || !v.edges) {
            code = IMGPIX_E_MEMORY;
        } else {
            memset(v.above_modes, B_DC_PRED, (size_t)v.across * 4);
            memset(v.above_some, 0, (size_t)v.across * 9);
        }
    }

    for (mby = 0; code == IMGPIX_OK && mby < v.down; mby++) {
        tokens = &v.tokens[mby & (uint32_t)(v.h.parts - 1)];
        memset(v.left_modes, B_DC_PRED, sizeof v.left_modes);
        memset(v.left_some, 0, sizeof v.left_some);
        for (mbx = 0; mbx < v.across; mbx++) {
            memset(coeffs, 0, sizeof coeffs);
            modes_read(&v, mbx, &m);
            any = residue_read(&v, tokens, mbx, &m, coeffs);
            macroblock_put(&v, mbx, mby, &m, coeffs);
            v.edges[2 * ((size_t)mby * v.across + mbx)]     = (uint8_t)level_of(&v.h, &m);
            v.edges[2 * ((size_t)mby * v.across + mbx) + 1] = (uint8_t)(any || m.ymode == B_PRED);
        }
        /* The last pixel of the row's last line, four times over to its
         * right: what the last macroblock of the next row has above it and
         * to its right. */
        last = out->y + ((size_t)mby * 16 + 15) * out->y_stride + out->wide;
        memset(last, last[-1], 4);
        if (v.first.over || tokens->over)
            code = IMGPIX_E_IMAGE;
    }
    if (code == IMGPIX_OK && v.h.level)
        edges_smooth(&v);

    if (v.above_modes)
        imgpix_free(v.above_modes);
    if (v.above_some)
        imgpix_free(v.above_some);
    if (v.edges)
        imgpix_free(v.edges);
    imgpix_wipe(coeffs, sizeof coeffs);
    if (code != IMGPIX_OK)
        imgpix_vp8_free(out);
    return code;
}
