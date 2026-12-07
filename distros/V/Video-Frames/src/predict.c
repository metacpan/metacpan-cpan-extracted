#include "vidfrm/predict.h"

#include <string.h>

/* ---- 4 by 4 ----------------------------------------------------------------- */

/* The sample at (x, -1), at (-1, y) and at (-1, -1), as the standard names
 * them. */
#define A(x) ((int32_t)above[(x)])
#define L(y) ((int32_t)left[(y)])
#define C    ((int32_t)corner)
/* The same, where the place before the first of a row or a column is the
 * corner. */
#define AC(x) ((x) < 0 ? C : A(x))
#define LC(y) ((y) < 0 ? C : L(y))

static void flat4(uint8_t out[16], int32_t value)
{
    memset(out, value, 16);
}

int vidfrm_predict4(uint8_t out[16], int mode, const uint8_t above[8], const uint8_t left[4],
                    uint8_t corner, unsigned there)
{
    static const unsigned needs[9] = {
        VIDFRM_ABOVE, VIDFRM_LEFT, 0, VIDFRM_ABOVE, VIDFRM_ABOVE | VIDFRM_LEFT | VIDFRM_CORNER,
        VIDFRM_ABOVE | VIDFRM_LEFT | VIDFRM_CORNER, VIDFRM_ABOVE | VIDFRM_LEFT | VIDFRM_CORNER,
        VIDFRM_ABOVE, VIDFRM_LEFT
    };
    int x, y;

    if (mode < 0 || mode > 8 || (needs[mode] & ~there))
        return 0;
    switch (mode) {
    case 0:     /* vertical */
        for (y = 0; y < 4; y++)
            memcpy(out + 4 * y, above, 4);
        break;
    case 1:     /* horizontal */
        for (y = 0; y < 4; y++)
            memset(out + 4 * y, left[y], 4);
        break;
    case 2:     /* DC */
        if ((there & VIDFRM_ABOVE) && (there & VIDFRM_LEFT))
            flat4(out, (A(0) + A(1) + A(2) + A(3) + L(0) + L(1) + L(2) + L(3) + 4) >> 3);
        else if (there & VIDFRM_LEFT)
            flat4(out, (L(0) + L(1) + L(2) + L(3) + 2) >> 2);
        else if (there & VIDFRM_ABOVE)
            flat4(out, (A(0) + A(1) + A(2) + A(3) + 2) >> 2);
        else
            flat4(out, 128);
        break;
    case 3:     /* diagonal down and left */
        for (y = 0; y < 4; y++)
            for (x = 0; x < 4; x++)
                out[4 * y + x] = (uint8_t)(x == 3 && y == 3
                    ? (A(6) + 3 * A(7) + 2) >> 2
                    : (A(x + y) + 2 * A(x + y + 1) + A(x + y + 2) + 2) >> 2);
        break;
    case 4:     /* diagonal down and right */
        for (y = 0; y < 4; y++)
            for (x = 0; x < 4; x++)
                out[4 * y + x] = (uint8_t)(x > y
                    ? (AC(x - y - 2) + 2 * A(x - y - 1) + A(x - y) + 2) >> 2
                    : x < y
                    ? (LC(y - x - 2) + 2 * L(y - x - 1) + L(y - x) + 2) >> 2
                    : (A(0) + 2 * C + L(0) + 2) >> 2);
        break;
    case 5:     /* vertical and right */
        for (y = 0; y < 4; y++)
            for (x = 0; x < 4; x++) {
                int z = 2 * x - y, at = x - (y >> 1);
                int32_t made;

                if (z >= 0 && !(z & 1))
                    made = (AC(at - 1) + A(at) + 1) >> 1;
                else if (z >= 0)
                    made = (AC(at - 2) + 2 * A(at - 1) + A(at) + 2) >> 2;
                else if (z == -1)
                    made = (L(0) + 2 * C + A(0) + 2) >> 2;
                else
                    made = (L(y - 1) + 2 * L(y - 2) + LC(y - 3) + 2) >> 2;
                out[4 * y + x] = (uint8_t)made;
            }
        break;
    case 6:     /* horizontal and down */
        for (y = 0; y < 4; y++)
            for (x = 0; x < 4; x++) {
                int z = 2 * y - x, at = y - (x >> 1);
                int32_t made;

                if (z >= 0 && !(z & 1))
                    made = (LC(at - 1) + L(at) + 1) >> 1;
                else if (z >= 0)
                    made = (LC(at - 2) + 2 * L(at - 1) + L(at) + 2) >> 2;
                else if (z == -1)
                    made = (L(0) + 2 * C + A(0) + 2) >> 2;
                else
                    made = (A(x - 1) + 2 * A(x - 2) + AC(x - 3) + 2) >> 2;
                out[4 * y + x] = (uint8_t)made;
            }
        break;
    case 7:     /* vertical and left */
        for (y = 0; y < 4; y++)
            for (x = 0; x < 4; x++) {
                int at = x + (y >> 1);

                out[4 * y + x] = (uint8_t)(y & 1
                    ? (A(at) + 2 * A(at + 1) + A(at + 2) + 2) >> 2
                    : (A(at) + A(at + 1) + 1) >> 1);
            }
        break;
    default:    /* horizontal and up */
        for (y = 0; y < 4; y++)
            for (x = 0; x < 4; x++) {
                int z = x + 2 * y, at = y + (x >> 1);
                int32_t made;

                if (z > 5)
                    made = L(3);
                else if (z == 5)
                    made = (L(2) + 3 * L(3) + 2) >> 2;
                else if (z & 1)
                    made = (L(at) + 2 * L(at + 1) + L(at + 2) + 2) >> 2;
                else
                    made = (L(at) + L(at + 1) + 1) >> 1;
                out[4 * y + x] = (uint8_t)made;
            }
        break;
    }
    return 1;
}

/* ---- 16 by 16 and the colour blocks ---------------------------------------- */

/* The plane through a block of `side`: the slopes along the row above and
 * down the column to the left, and the level at the far corner. */
static void plane(uint8_t *out, int side, const uint8_t *above, const uint8_t *left, uint8_t corner)
{
    int half = side / 2, x, y;
    int32_t h = 0, v = 0, a, b, c;

    for (x = 0; x < half; x++) {
        h += (x + 1) * (A(half + x) - AC(half - 2 - x));
        v += (x + 1) * (L(half + x) - LC(half - 2 - x));
    }
    a = 16 * (L(side - 1) + A(side - 1));
    if (side == 16) {
        b = vidfrm_down(5 * h + 32, 6);
        c = vidfrm_down(5 * v + 32, 6);
    } else {
        b = vidfrm_down(34 * h + 32, 6);
        c = vidfrm_down(34 * v + 32, 6);
    }
    for (y = 0; y < side; y++)
        for (x = 0; x < side; x++)
            out[side * y + x] = vidfrm_sample(vidfrm_down(a + b * (x - half + 1) + c * (y - half + 1) + 16, 5));
}

static int32_t sum_of(const uint8_t *samples, int count)
{
    int32_t sum = 0;

    while (count--)
        sum += *samples++;
    return sum;
}

int vidfrm_predict16(uint8_t out[256], int mode, const uint8_t above[16], const uint8_t left[16],
                     uint8_t corner, unsigned there)
{
    static const unsigned needs[4] = { VIDFRM_ABOVE, VIDFRM_LEFT, 0, VIDFRM_ABOVE | VIDFRM_LEFT | VIDFRM_CORNER };
    int y;

    if (mode < 0 || mode > 3 || (needs[mode] & ~there))
        return 0;
    switch (mode) {
    case 0:
        for (y = 0; y < 16; y++)
            memcpy(out + 16 * y, above, 16);
        break;
    case 1:
        for (y = 0; y < 16; y++)
            memset(out + 16 * y, left[y], 16);
        break;
    case 2:
        if ((there & VIDFRM_ABOVE) && (there & VIDFRM_LEFT))
            memset(out, (sum_of(above, 16) + sum_of(left, 16) + 16) >> 5, 256);
        else if (there & VIDFRM_LEFT)
            memset(out, (sum_of(left, 16) + 8) >> 4, 256);
        else if (there & VIDFRM_ABOVE)
            memset(out, (sum_of(above, 16) + 8) >> 4, 256);
        else
            memset(out, 128, 256);
        break;
    default:
        plane(out, 16, above, left, corner);
        break;
    }
    return 1;
}

int vidfrm_predict8(uint8_t out[64], int mode, const uint8_t above[8], const uint8_t left[8],
                    uint8_t corner, unsigned there)
{
    static const unsigned needs[4] = { 0, VIDFRM_LEFT, VIDFRM_ABOVE, VIDFRM_ABOVE | VIDFRM_LEFT | VIDFRM_CORNER };
    int x, y, block;

    if (mode < 0 || mode > 3 || (needs[mode] & ~there))
        return 0;
    switch (mode) {
    case 0:
        /* Each quarter has a DC of its own. The first and the last take
         * both neighbours where both are there. The second prefers what is
         * above it and the third what is to its left. */
        for (block = 0; block < 4; block++) {
            int bx = 4 * (block & 1), by = 4 * (block >> 1);
            int has_above = (there & VIDFRM_ABOVE) != 0, has_left = (there & VIDFRM_LEFT) != 0;
            int32_t dc;

            if (has_above && has_left && (block == 0 || block == 3))
                dc = (sum_of(above + bx, 4) + sum_of(left + by, 4) + 4) >> 3;
            else if (has_above && (block != 2 || !has_left))
                dc = (sum_of(above + bx, 4) + 2) >> 2;
            else if (has_left)
                dc = (sum_of(left + by, 4) + 2) >> 2;
            else
                dc = 128;
            for (y = 0; y < 4; y++)
                for (x = 0; x < 4; x++)
                    out[8 * (by + y) + bx + x] = (uint8_t)dc;
        }
        break;
    case 1:
        for (y = 0; y < 8; y++)
            memset(out + 8 * y, left[y], 8);
        break;
    case 2:
        for (y = 0; y < 8; y++)
            memcpy(out + 8 * y, above, 8);
        break;
    default:
        plane(out, 8, above, left, corner);
        break;
    }
    return 1;
}
