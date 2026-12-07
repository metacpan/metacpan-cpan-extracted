#include "vidfrm/decode.h"

#include <string.h>

/* ---- prediction ------------------------------------------------------------- */

/* The thirteen samples round a 4 by 4 block as one run: the four to its
 * left from the lowest up, the corner, then the eight above from the left.
 * A diagonal of the block is then a step along the run. */
static void run_of(int32_t e[13], const uint8_t *at, size_t stride, unsigned there)
{
    int i;

    for (i = 0; i < 13; i++)
        e[i] = 128;
    if (there & VIDFRM_D_LEFT)
        for (i = 0; i < 4; i++)
            e[3 - i] = at[(ptrdiff_t)i * (ptrdiff_t)stride - 1];
    if (there & VIDFRM_D_CORNER)
        e[4] = at[-(ptrdiff_t)stride - 1];
    if (there & VIDFRM_D_ABOVE) {
        for (i = 0; i < 4; i++)
            e[5 + i] = at[(ptrdiff_t)i - (ptrdiff_t)stride];
        /* Where the four to the right are not there the fourth stands in
         * for each of them. */
        for (i = 4; i < 8; i++)
            e[5 + i] = there & VIDFRM_D_RIGHT ? at[(ptrdiff_t)i - (ptrdiff_t)stride] : e[8];
    }
}

static int32_t three(int32_t a, int32_t b, int32_t c)
{
    return (a + 2 * b + c + 2) >> 2;
}

static int32_t two(int32_t a, int32_t b)
{
    return (a + b + 1) >> 1;
}

int vidfrm_dpredict4(uint8_t *at, size_t stride, unsigned mode, unsigned there)
{
    static const unsigned needs[9] = {
        VIDFRM_D_ABOVE, VIDFRM_D_LEFT, 0, VIDFRM_D_ABOVE,
        VIDFRM_D_ABOVE | VIDFRM_D_LEFT | VIDFRM_D_CORNER, VIDFRM_D_ABOVE | VIDFRM_D_LEFT | VIDFRM_D_CORNER,
        VIDFRM_D_ABOVE | VIDFRM_D_LEFT | VIDFRM_D_CORNER, VIDFRM_D_ABOVE, VIDFRM_D_LEFT
    };
    int32_t e[13], made[16], dc;
    const int32_t *l = e + 3, *t = e + 5;   /* l[-y] is the sample left of row y, t[x] the one above column x */
    int x, y;

    if (mode > 8 || (needs[mode] & ~there))
        return 0;
    run_of(e, at, stride, there);
    for (y = 0; y < 4; y++)
        for (x = 0; x < 4; x++) {
            int32_t *out = &made[4 * y + x];
            int z, k;

            switch (mode) {
            case 0:
                *out = t[x];
                break;
            case 1:
                *out = l[-y];
                break;
            case 2:
                if ((there & VIDFRM_D_ABOVE) && (there & VIDFRM_D_LEFT))
                    dc = (t[0] + t[1] + t[2] + t[3] + l[0] + l[-1] + l[-2] + l[-3] + 4) >> 3;
                else if (there & VIDFRM_D_LEFT)
                    dc = (l[0] + l[-1] + l[-2] + l[-3] + 2) >> 2;
                else if (there & VIDFRM_D_ABOVE)
                    dc = (t[0] + t[1] + t[2] + t[3] + 2) >> 2;
                else
                    dc = 128;
                *out = dc;
                break;
            case 3:
                *out = x + y == 6 ? (t[6] + 3 * t[7] + 2) >> 2 : three(t[x + y], t[x + y + 1], t[x + y + 2]);
                break;
            case 4:
                k = 4 + x - y;
                *out = three(e[k - 1], e[k], e[k + 1]);
                break;
            case 5:
                z = 2 * x - y;
                k = x - (y >> 1);
                if (z >= 0)
                    *out = z & 1 ? three(e[3 + k], e[4 + k], e[5 + k]) : two(e[4 + k], e[5 + k]);
                else if (z == -1)
                    *out = three(e[3], e[4], e[5]);
                else
                    *out = three(e[6 - y], e[5 - y], e[4 - y]);
                break;
            case 6:
                z = 2 * y - x;
                k = y - (x >> 1);
                if (z >= 0)
                    *out = z & 1 ? three(e[5 - k], e[4 - k], e[3 - k]) : two(e[4 - k], e[3 - k]);
                else if (z == -1)
                    *out = three(e[3], e[4], e[5]);
                else
                    *out = three(e[2 + x], e[3 + x], e[4 + x]);
                break;
            case 7:
                k = x + (y >> 1);
                *out = y & 1 ? three(t[k], t[k + 1], t[k + 2]) : two(t[k], t[k + 1]);
                break;
            default:
                z = x + 2 * y;
                k = y + (x >> 1);
                if (z > 5)
                    *out = l[-3];
                else if (z == 5)
                    *out = (l[-2] + 3 * l[-3] + 2) >> 2;
                else
                    *out = z & 1 ? three(l[-k], l[-k - 1], l[-k - 2]) : two(l[-k], l[-k - 1]);
                break;
            }
        }
    for (y = 0; y < 4; y++)
        for (x = 0; x < 4; x++)
            at[(size_t)y * stride + x] = (uint8_t)made[4 * y + x];
    return 1;
}

/* A whole block of one value, and the mean of a run of samples. */
static void flat(uint8_t *at, size_t stride, int wide, int high, int32_t value)
{
    int y;

    for (y = 0; y < high; y++)
        memset(at + (size_t)y * stride, value, (size_t)wide);
}

static int32_t above_sum(const uint8_t *at, size_t stride, int from, int count)
{
    int32_t sum = 0;
    int i;

    for (i = 0; i < count; i++)
        sum += at[(ptrdiff_t)(from + i) - (ptrdiff_t)stride];
    return sum;
}

static int32_t left_sum(const uint8_t *at, size_t stride, int from, int count)
{
    int32_t sum = 0;
    int i;

    for (i = 0; i < count; i++)
        sum += at[(ptrdiff_t)(from + i) * (ptrdiff_t)stride - 1];
    return sum;
}

/* The plane through a block of `side`, 16 or 8, from the row above it,
 * the column to its left and the corner between them. */
static void plane(uint8_t *at, size_t stride, int side)
{
    uint8_t above[17], left[17];
    int32_t h = 0, v = 0, a, b, c;
    int half = side / 2, i, x, y;

    /* above[0] and left[0] are the corner. */
    for (i = 0; i <= side; i++) {
        above[i] = at[(ptrdiff_t)i - 1 - (ptrdiff_t)stride];
        left[i]  = at[(ptrdiff_t)(i - 1) * (ptrdiff_t)stride - 1];
    }
    for (i = 1; i <= half; i++) {
        h += i * (above[half + i] - above[half - i]);
        v += i * (left[half + i] - left[half - i]);
    }
    a = 16 * (above[side] + left[side]);
    b = side == 16 ? vidfrm_down(5 * h + 32, 6) : vidfrm_down(34 * h + 32, 6);
    c = side == 16 ? vidfrm_down(5 * v + 32, 6) : vidfrm_down(34 * v + 32, 6);
    for (y = 0; y < side; y++)
        for (x = 0; x < side; x++)
            at[(size_t)y * stride + x] = vidfrm_sample(vidfrm_down(a + b * (x + 1 - half) + c * (y + 1 - half) + 16, 5));
}

int vidfrm_dpredict16(uint8_t *at, size_t stride, unsigned mode, unsigned there)
{
    int has_above = (there & VIDFRM_D_ABOVE) != 0, has_left = (there & VIDFRM_D_LEFT) != 0;
    uint8_t row[16];
    int y;

    switch (mode) {
    case 0:
        if (!has_above)
            return 0;
        memcpy(row, at - stride, 16);
        for (y = 0; y < 16; y++)
            memcpy(at + (size_t)y * stride, row, 16);
        return 1;
    case 1:
        if (!has_left)
            return 0;
        for (y = 0; y < 16; y++)
            memset(at + (size_t)y * stride, at[(ptrdiff_t)y * (ptrdiff_t)stride - 1], 16);
        return 1;
    case 2:
        if (has_above && has_left)
            flat(at, stride, 16, 16, (above_sum(at, stride, 0, 16) + left_sum(at, stride, 0, 16) + 16) >> 5);
        else if (has_left)
            flat(at, stride, 16, 16, (left_sum(at, stride, 0, 16) + 8) >> 4);
        else if (has_above)
            flat(at, stride, 16, 16, (above_sum(at, stride, 0, 16) + 8) >> 4);
        else
            flat(at, stride, 16, 16, 128);
        return 1;
    case 3:
        if (!has_above || !has_left || !(there & VIDFRM_D_CORNER))
            return 0;
        plane(at, stride, 16);
        return 1;
    default:
        return 0;
    }
}

int vidfrm_dpredict8(uint8_t *at, size_t stride, unsigned mode, unsigned there)
{
    int has_above = (there & VIDFRM_D_ABOVE) != 0, has_left = (there & VIDFRM_D_LEFT) != 0;
    uint8_t row[8];
    int32_t dc[4];
    int y, q;

    switch (mode) {
    case 0:
        /* A DC for each quarter, all four worked out before any is
         * written, since the lower ones read the column the upper ones
         * stand beside and not the upper ones themselves. */
        for (q = 0; q < 4; q++) {
            int x0 = 4 * (q & 1), y0 = 4 * (q >> 1);
            int32_t above = has_above ? above_sum(at, stride, x0, 4) : 0;
            int32_t left = has_left ? left_sum(at, stride, y0, 4) : 0;

            if (!has_above && !has_left)
                dc[q] = 128;
            else if (has_above && has_left && (q == 0 || q == 3))
                dc[q] = (above + left + 4) >> 3;
            else if (q == 1)
                dc[q] = has_above ? (above + 2) >> 2 : (left + 2) >> 2;
            else if (q == 2)
                dc[q] = has_left ? (left + 2) >> 2 : (above + 2) >> 2;
            else
                dc[q] = has_above ? (above + 2) >> 2 : (left + 2) >> 2;
        }
        for (q = 0; q < 4; q++)
            flat(at + (size_t)(4 * (q >> 1)) * stride + 4 * (q & 1), stride, 4, 4, dc[q]);
        return 1;
    case 1:
        if (!has_left)
            return 0;
        for (y = 0; y < 8; y++)
            memset(at + (size_t)y * stride, at[(ptrdiff_t)y * (ptrdiff_t)stride - 1], 8);
        return 1;
    case 2:
        if (!has_above)
            return 0;
        memcpy(row, at - stride, 8);
        for (y = 0; y < 8; y++)
            memcpy(at + (size_t)y * stride, row, 8);
        return 1;
    case 3:
        if (!has_above || !has_left || !(there & VIDFRM_D_CORNER))
            return 0;
        plane(at, stride, 8);
        return 1;
    default:
        return 0;
    }
}

/* ---- the way back ----------------------------------------------------------- */

/* The standard's numbers, by QP % 6 and by the place in a block: the
 * first for a place whose row and column are both even, the second for
 * one where both are odd, the third for the rest. */
static int32_t scale_of(int qp, int place)
{
    static const uint8_t v[6][3] = {
        { 10, 16, 13 }, { 11, 18, 14 }, { 13, 20, 16 }, { 14, 23, 18 }, { 16, 25, 20 }, { 18, 29, 23 }
    };
    int row = place >> 2, column = place & 3;

    return v[qp % 6][(row & 1) && (column & 1) ? 1 : (row & 1) || (column & 1) ? 2 : 0];
}

void vidfrm_dscale(int32_t block[16], int qp, int from)
{
    int32_t step = (int32_t)1 << (qp / 6);
    int i;

    for (i = from; i < 16; i++)
        block[i] = block[i] * scale_of(qp, i) * step;
}

void vidfrm_ddc16(int32_t dc[16], int qp)
{
    int32_t mid[16], out[16], scale = 16 * scale_of(qp, 0);
    int i, steps = qp / 6;

    for (i = 0; i < 4; i++) {
        const int32_t *c = dc + 4 * i;

        mid[4 * i]     = c[0] + c[1] + c[2] + c[3];
        mid[4 * i + 1] = c[0] + c[1] - c[2] - c[3];
        mid[4 * i + 2] = c[0] - c[1] - c[2] + c[3];
        mid[4 * i + 3] = c[0] - c[1] + c[2] - c[3];
    }
    for (i = 0; i < 4; i++) {
        out[i]      = mid[i] + mid[4 + i] + mid[8 + i] + mid[12 + i];
        out[4 + i]  = mid[i] + mid[4 + i] - mid[8 + i] - mid[12 + i];
        out[8 + i]  = mid[i] - mid[4 + i] - mid[8 + i] + mid[12 + i];
        out[12 + i] = mid[i] - mid[4 + i] + mid[8 + i] - mid[12 + i];
    }
    for (i = 0; i < 16; i++)
        dc[i] = steps >= 6 ? out[i] * scale * ((int32_t)1 << (steps - 6))
                           : vidfrm_down(out[i] * scale + ((int32_t)1 << (5 - steps)), (unsigned)(6 - steps));
}

void vidfrm_ddc2(int32_t dc[4], int qp)
{
    int32_t a = dc[0] + dc[1], b = dc[0] - dc[1], c = dc[2] + dc[3], d = dc[2] - dc[3];
    int32_t scale = 16 * scale_of(qp, 0) * ((int32_t)1 << (qp / 6));

    dc[0] = vidfrm_down((a + c) * scale, 5);
    dc[1] = vidfrm_down((b + d) * scale, 5);
    dc[2] = vidfrm_down((a - c) * scale, 5);
    dc[3] = vidfrm_down((b - d) * scale, 5);
}

void vidfrm_dadd(uint8_t *at, size_t stride, const int32_t block[16])
{
    int32_t mid[16];
    int i;

    for (i = 0; i < 4; i++) {
        const int32_t *d = block + 4 * i;
        int32_t e = d[0] + d[2], f = d[0] - d[2];
        int32_t g = vidfrm_down(d[1], 1) - d[3], h = d[1] + vidfrm_down(d[3], 1);

        mid[4 * i]     = e + h;
        mid[4 * i + 1] = f + g;
        mid[4 * i + 2] = f - g;
        mid[4 * i + 3] = e - h;
    }
    for (i = 0; i < 4; i++) {
        int32_t e = mid[i] + mid[8 + i], f = mid[i] - mid[8 + i];
        int32_t g = vidfrm_down(mid[4 + i], 1) - mid[12 + i], h = mid[4 + i] + vidfrm_down(mid[12 + i], 1);
        uint8_t *column = at + i;

        column[0]          = vidfrm_sample(column[0] + vidfrm_down(e + h + 32, 6));
        column[stride]     = vidfrm_sample(column[stride] + vidfrm_down(f + g + 32, 6));
        column[2 * stride] = vidfrm_sample(column[2 * stride] + vidfrm_down(f - g + 32, 6));
        column[3 * stride] = vidfrm_sample(column[3 * stride] + vidfrm_down(e - h + 32, 6));
    }
}

int vidfrm_dqp_chroma(int qp, int offset)
{
    static const uint8_t from_30[22] = {
        29, 30, 31, 32, 32, 33, 34, 34, 35, 35, 36, 36, 37, 37, 37, 38, 38, 38, 39, 39, 39, 39
    };

    qp = vidfrm_held(qp + offset, 0, 51);
    return qp < 30 ? qp : from_30[qp - 30];
}
