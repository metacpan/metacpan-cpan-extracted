#include "vidfrm/predict.h"
#include "vidfrm/transform.h"
#include "vidfrm/charge.h"

#include <string.h>

/* The standard's order of the sixteen blocks goes round each quarter of
 * the macroblock in turn. */
const uint8_t vidfrm_block_across[16] = { 0, 1, 0, 1, 2, 3, 2, 3, 0, 1, 0, 1, 2, 3, 2, 3 };
const uint8_t vidfrm_block_down[16]   = { 0, 0, 1, 1, 0, 0, 1, 1, 2, 2, 3, 3, 2, 2, 3, 3 };

/* The block at a place, which is the order turned round. */
static const uint8_t block_at[4][4] = {
    { 0, 1, 4, 5 }, { 2, 3, 6, 7 }, { 8, 9, 12, 13 }, { 10, 11, 14, 15 }
};

/* The charges in use: the table of charge.h, or for a measurement one put
 * in its place. One a process, not guarded. */
static const unsigned short *charges = vidfrm_charge;

void vidfrm_choose_charges(const unsigned short *table)
{
    charges = table ? table : vidfrm_charge;
}

/* What is left of a 4 by 4 block when a prediction is taken from it. */
static void left_over(int16_t out[16], const uint8_t *source, size_t source_wide,
                      const uint8_t *predicted, size_t predicted_wide)
{
    int x, y;

    for (y = 0; y < 4; y++)
        for (x = 0; x < 4; x++)
            out[4 * y + x] = (int16_t)(source[y * source_wide + x] - predicted[y * predicted_wide + x]);
}

/* The cost of a way of predicting a block: the sum of the absolute values
 * of what is left, through the matrix of ones and minus ones both ways. */
static uint32_t cost_of(const int16_t left[16])
{
    int32_t mid[16];
    uint32_t sum = 0;
    int i;

    for (i = 0; i < 4; i++) {
        const int16_t *x = left + 4 * i;
        int32_t a = x[0] + x[3], b = x[1] + x[2], c = x[1] - x[2], d = x[0] - x[3];

        mid[4 * i]     = a + b;
        mid[4 * i + 1] = d + c;
        mid[4 * i + 2] = a - b;
        mid[4 * i + 3] = d - c;
    }
    for (i = 0; i < 4; i++) {
        int32_t a = mid[i] + mid[12 + i], b = mid[4 + i] + mid[8 + i];
        int32_t c = mid[4 + i] - mid[8 + i], d = mid[i] - mid[12 + i];
        int32_t e = a + b, f = d + c, g = a - b, h = d - c;

        sum += (uint32_t)(e < 0 ? -e : e) + (uint32_t)(f < 0 ? -f : f)
             + (uint32_t)(g < 0 ? -g : g) + (uint32_t)(h < 0 ? -h : h);
    }
    return sum;
}

/* The cost of a prediction of `side` by `side`, summed over its 4 by 4
 * blocks. */
static uint32_t cost_of_many(const uint8_t *source, size_t source_wide, const uint8_t *predicted, int side)
{
    int16_t left[16];
    uint32_t sum = 0;
    int x, y;

    for (y = 0; y < side; y += 4)
        for (x = 0; x < side; x += 4) {
            left_over(left, source + y * source_wide + x, source_wide, predicted + y * side + x, (size_t)side);
            sum += cost_of(left);
        }
    return sum;
}

/* A block rebuilt: its prediction and what came back, held to a sample. */
static void rebuild(uint8_t *to, size_t to_wide, const uint8_t *predicted, size_t predicted_wide, const int16_t back[16])
{
    int x, y;

    for (y = 0; y < 4; y++)
        for (x = 0; x < 4; x++)
            to[y * to_wide + x] = vidfrm_sample(predicted[y * predicted_wide + x] + back[4 * y + x]);
}

/* The neighbours of a block of `side` whose corner is at `at`. above has
 * room for twice the side. */
static unsigned neighbours(uint8_t *above, uint8_t *left, uint8_t *corner, const uint8_t *at, size_t wide,
                           int side, int has_above, int has_left)
{
    unsigned there = 0;
    int i;

    *corner = 0;
    if (has_above) {
        memcpy(above, at - wide, (size_t)side);
        there |= VIDFRM_ABOVE;
    }
    if (has_left) {
        for (i = 0; i < side; i++)
            left[i] = at[(ptrdiff_t)i * (ptrdiff_t)wide - 1];
        there |= VIDFRM_LEFT;
    }
    if (has_above && has_left) {
        *corner = at[-(ptrdiff_t)wide - 1];
        there |= VIDFRM_CORNER;
    }
    return there;
}

/* ---- 4 by 4 ----------------------------------------------------------------- */

/* Each block is chosen, coded and rebuilt before the next is tried, since
 * the next predicts from it. Stops, and answers a cost no lower than
 * `ceiling`, as soon as the cost has reached it. */
static uint32_t choose4(vidfrm_macroblock *made, const vidfrm_planes *source, vidfrm_planes *rebuilt,
                        uint8_t *modes, uint32_t across, uint32_t down, int qp, uint32_t ceiling)
{
    size_t wide = rebuilt->width, modes_wide = wide / 4;
    uint32_t charge = charges[qp], cost = 6 * charge;
    int block;

    for (block = 0; block < 16 && cost < ceiling; block++) {
        uint32_t bx = across * 4 + vidfrm_block_across[block], by = down * 4 + vidfrm_block_down[block];
        const uint8_t *from = source->y + (size_t)by * 4 * wide + (size_t)bx * 4;
        uint8_t *to = rebuilt->y + (size_t)by * 4 * wide + (size_t)bx * 4;
        uint8_t above[8], left[4], corner, predicted[16], best_predicted[16];
        int16_t over[16], coefficients[16], back[16];
        uint32_t best = 0;
        unsigned there;
        int mode, best_mode = -1, expected = 2, right;

        there = neighbours(above, left, &corner, to, wide, 4, by > 0, bx > 0);
        /* The four samples above and to the right are there when the block
         * that holds them has been rebuilt: one in the row of macroblocks
         * above, or one before this in this macroblock. Never for the
         * blocks down the right side under the first. */
        if (vidfrm_block_down[block] == 0)
            right = by > 0 && (bx + 1) * 4 < wide;
        else
            right = vidfrm_block_across[block] < 3
                 && block_at[vidfrm_block_down[block] - 1][vidfrm_block_across[block] + 1] < block;
        if (there & VIDFRM_ABOVE) {
            if (right)
                memcpy(above + 4, to - wide + 4, 4);
            else
                memset(above + 4, above[3], 4);
        }
        /* The way the neighbours predict: the lower of the two, and DC
         * where either is not there. A neighbour that is not predicted in
         * 4 by 4 blocks holds DC in modes. */
        if (bx > 0 && by > 0) {
            int a = modes[(size_t)by * modes_wide + bx - 1], b = modes[(size_t)(by - 1) * modes_wide + bx];

            expected = a < b ? a : b;
        }
        for (mode = 0; mode < 9; mode++) {
            uint32_t this_cost;

            if (!vidfrm_predict4(predicted, mode, above, left, corner, there))
                continue;
            left_over(over, from, wide, predicted, 4);
            this_cost = cost_of(over) + (mode == expected ? 0 : charge);
            if (best_mode < 0 || this_cost < best) {
                best = this_cost;
                best_mode = mode;
                memcpy(best_predicted, predicted, 16);
            }
        }
        cost += best;
        made->mode4[block]     = (uint8_t)best_mode;
        made->expected4[block] = (uint8_t)expected;
        modes[(size_t)by * modes_wide + bx] = (uint8_t)best_mode;
        left_over(over, from, wide, best_predicted, 4);
        vidfrm_forward4(coefficients, over);
        vidfrm_quantise(made->luma[block], coefficients, qp, 0);
        vidfrm_restore(coefficients, made->luma[block], qp);
        vidfrm_inverse4(back, coefficients);
        rebuild(to, wide, best_predicted, 4, back);
    }
    return cost;
}

/* ---- 16 by 16 --------------------------------------------------------------- */

static uint32_t choose16(vidfrm_macroblock *made, uint8_t predicted[256], const vidfrm_planes *source,
                         const vidfrm_planes *rebuilt, uint32_t across, uint32_t down)
{
    size_t wide = rebuilt->width;
    const uint8_t *from = source->y + (size_t)down * 16 * wide + (size_t)across * 16;
    const uint8_t *at = rebuilt->y + (size_t)down * 16 * wide + (size_t)across * 16;
    uint8_t above[32], left[16], corner, tried[256];
    uint32_t best = 0;
    unsigned there = neighbours(above, left, &corner, at, wide, 16, down > 0, across > 0);
    int mode;

    made->mode16 = -1;
    for (mode = 0; mode < 4; mode++) {
        uint32_t cost;

        if (!vidfrm_predict16(tried, mode, above, left, corner, there))
            continue;
        cost = cost_of_many(from, wide, tried, 16);
        if (made->mode16 < 0 || cost < best) {
            best = cost;
            made->mode16 = mode;
            memcpy(predicted, tried, 256);
        }
    }
    return best;
}

static void code16(vidfrm_macroblock *made, const uint8_t predicted[256], const vidfrm_planes *source,
                   vidfrm_planes *rebuilt, uint32_t across, uint32_t down, int qp)
{
    size_t wide = rebuilt->width;
    const uint8_t *from = source->y + (size_t)down * 16 * wide + (size_t)across * 16;
    uint8_t *to = rebuilt->y + (size_t)down * 16 * wide + (size_t)across * 16;
    int16_t over[16], coefficients[16][16], back[16], dc[16];
    int block;

    for (block = 0; block < 16; block++) {
        int x = 4 * vidfrm_block_across[block], y = 4 * vidfrm_block_down[block];

        left_over(over, from + y * wide + x, wide, predicted + 16 * y + x, 16);
        vidfrm_forward4(coefficients[block], over);
        /* The DC coefficients are a block of their own, laid out as the
         * blocks lie in the macroblock. */
        dc[vidfrm_block_down[block] * 4 + vidfrm_block_across[block]] = coefficients[block][0];
        coefficients[block][0] = 0;
        vidfrm_quantise(made->luma[block], coefficients[block], qp, 0);
    }
    vidfrm_dc16_forward(dc);
    vidfrm_quantise(made->dc, dc, qp, 1);
    memcpy(dc, made->dc, sizeof dc);
    vidfrm_dc16_inverse(dc, qp);
    for (block = 0; block < 16; block++) {
        int x = 4 * vidfrm_block_across[block], y = 4 * vidfrm_block_down[block];

        vidfrm_restore(coefficients[block], made->luma[block], qp);
        coefficients[block][0] = dc[vidfrm_block_down[block] * 4 + vidfrm_block_across[block]];
        vidfrm_inverse4(back, coefficients[block]);
        rebuild(to + y * wide + x, wide, predicted + 16 * y + x, 16, back);
    }
}

/* ---- colour ----------------------------------------------------------------- */

static void choose_chroma(vidfrm_macroblock *made, const vidfrm_planes *source, vidfrm_planes *rebuilt,
                          uint32_t across, uint32_t down, int qp)
{
    size_t wide = rebuilt->width / 2, at = (size_t)down * 8 * wide + (size_t)across * 8;
    const uint8_t *from[2];
    uint8_t *to[2], above[2][16], left[2][8], corner[2], predicted[2][64], tried[2][64];
    uint32_t best = 0;
    unsigned there = 0;
    int mode, plane, block, qpc = vidfrm_qp_chroma(qp);

    from[0] = source->cb + at;
    from[1] = source->cr + at;
    to[0]   = rebuilt->cb + at;
    to[1]   = rebuilt->cr + at;
    for (plane = 0; plane < 2; plane++)
        there = neighbours(above[plane], left[plane], &corner[plane], to[plane], wide, 8, down > 0, across > 0);
    made->mode_chroma = -1;
    for (mode = 0; mode < 4; mode++) {
        uint32_t cost = 0;

        if (!vidfrm_predict8(tried[0], mode, above[0], left[0], corner[0], there))
            continue;
        vidfrm_predict8(tried[1], mode, above[1], left[1], corner[1], there);
        for (plane = 0; plane < 2; plane++)
            cost += cost_of_many(from[plane], wide, tried[plane], 8);
        if (made->mode_chroma < 0 || cost < best) {
            best = cost;
            made->mode_chroma = mode;
            memcpy(predicted, tried, sizeof predicted);
        }
    }
    for (plane = 0; plane < 2; plane++) {
        int16_t over[16], coefficients[4][16], back[16], dc[16];

        memset(dc, 0, sizeof dc);
        for (block = 0; block < 4; block++) {
            int x = 4 * (block & 1), y = 4 * (block >> 1);

            left_over(over, from[plane] + y * wide + x, wide, predicted[plane] + 8 * y + x, 8);
            vidfrm_forward4(coefficients[block], over);
            dc[block] = coefficients[block][0];
            coefficients[block][0] = 0;
            vidfrm_quantise(made->chroma[plane][block], coefficients[block], qpc, 0);
        }
        vidfrm_dc2_forward(dc);
        vidfrm_quantise(made->chroma_dc[plane], dc, qpc, 1);
        memcpy(dc, made->chroma_dc[plane], sizeof dc);
        vidfrm_dc2_inverse(dc, qpc);
        for (block = 0; block < 4; block++) {
            int x = 4 * (block & 1), y = 4 * (block >> 1);

            vidfrm_restore(coefficients[block], made->chroma[plane][block], qpc);
            coefficients[block][0] = dc[block];
            vidfrm_inverse4(back, coefficients[block]);
            rebuild(to[plane] + y * wide + x, wide, predicted[plane] + 8 * y + x, 8, back);
        }
    }
}

/* ---- the macroblock --------------------------------------------------------- */

static int any(const int16_t *levels, int from, int count)
{
    int i;

    for (i = from; i < count; i++)
        if (levels[i])
            return 1;
    return 0;
}

int vidfrm_choose(vidfrm_macroblock *made, const vidfrm_planes *source, vidfrm_planes *rebuilt,
                  uint8_t *modes, uint32_t across, uint32_t down, int qp)
{
    uint8_t predicted[256];
    size_t modes_wide;
    unsigned luma = 0, chroma = 0;
    int block, plane;

    if (!made || !source || !rebuilt || !modes || !source->y || !rebuilt->y
        || source->width != rebuilt->width || source->height != rebuilt->height
        || (rebuilt->width & 15) || (rebuilt->height & 15)
        || across >= rebuilt->width / 16 || down >= rebuilt->height / 16 || qp < 0 || qp > 51)
        return VIDFRM_E_ARGUMENT;
    memset(made, 0, sizeof *made);
    modes_wide = rebuilt->width / 4;
    /* 16 by 16 is costed first, from samples outside the macroblock alone.
     * 4 by 4 is then tried in place, and must cost less to be taken. */
    made->cost16 = choose16(made, predicted, source, rebuilt, across, down);
    made->cost4  = choose4(made, source, rebuilt, modes, across, down, qp, made->cost16);
    if (made->cost4 < made->cost16) {
        made->kind = VIDFRM_MB_4;
        for (block = 0; block < 16; block++)
            if (any(made->luma[block], 0, 16))
                luma |= 1u << (block / 4);
    } else {
        made->kind = VIDFRM_MB_16;
        memset(made->luma, 0, sizeof made->luma);
        for (block = 0; block < 16; block++)
            modes[(size_t)(down * 4 + vidfrm_block_down[block]) * modes_wide + across * 4 + vidfrm_block_across[block]] = 2;
        code16(made, predicted, source, rebuilt, across, down, qp);
        for (block = 0; block < 16; block++)
            if (any(made->luma[block], 1, 16))
                luma = 15;
    }
    choose_chroma(made, source, rebuilt, across, down, qp);
    for (plane = 0; plane < 2; plane++) {
        if (any(made->chroma_dc[plane], 0, 4) && !chroma)
            chroma = 1;
        for (block = 0; block < 4; block++)
            if (any(made->chroma[plane][block], 1, 16))
                chroma = 2;
    }
    made->pattern = luma | (chroma << 4);
    return VIDFRM_OK;
}
