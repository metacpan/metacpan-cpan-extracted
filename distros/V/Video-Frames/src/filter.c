#include "vidfrm/filter.h"
#include "vidfrm/transform.h"

/* The standard's Table 8-16: the two thresholds, by the mean quantiser of
 * the two sides of an edge. */
static const uint8_t alpha_of[52] = {
      0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
      4,   4,   5,   6,   7,   8,   9,  10,  12,  13,  15,  17,  20,  22,  25,  28,
     32,  36,  40,  45,  50,  56,  63,  71,  80,  90, 101, 113, 127, 144, 162, 182,
    203, 226, 255, 255
};
static const uint8_t beta_of[52] = {
     0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,
     2,  2,  2,  3,  3,  3,  3,  4,  4,  4,  6,  6,  7,  7,  8,  8,
     9,  9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14, 15, 15, 16, 16,
    17, 17, 18, 18
};

/* Table 8-17, its row for an edge of strength 3: how far a sample may be
 * moved. Every edge inside a frame of this kind is of strength 3 or 4,
 * and one of strength 4 has a filter of its own. */
static const uint8_t clip_of[52] = {
     0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,
     0,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  2,  2,  2,  2,  3,
     3,  3,  4,  4,  4,  5,  6,  6,  7,  8,  9, 10, 11, 13, 14, 16,
    18, 20, 23, 25
};

static int32_t size(int32_t x)
{
    return x < 0 ? -x : x;
}

/* One edge. at is the first sample past it, across is the step over it
 * and along the step down it. strong is an edge between two macroblocks. */
static void edge(uint8_t *at, ptrdiff_t across, ptrdiff_t along, int count, int strong, int qp, int colour)
{
    int32_t alpha = alpha_of[qp], beta = beta_of[qp], clip = clip_of[qp];
    int n;

    if (!alpha)
        return;
    for (n = 0; n < count; n++, at += along) {
        int32_t p0 = at[-across], p1 = at[-2 * across], q0 = at[0], q1 = at[across];
        int32_t p2 = 0, q2 = 0, ap = beta, aq = beta;

        if (size(p0 - q0) >= alpha || size(p1 - p0) >= beta || size(q1 - q0) >= beta)
            continue;
        if (!colour) {
            p2 = at[-3 * across];
            q2 = at[2 * across];
            ap = size(p2 - p0);
            aq = size(q2 - q0);
        }
        if (!strong) {
            int32_t most = colour ? clip + 1 : clip + (ap < beta) + (aq < beta);
            int32_t delta = vidfrm_held(vidfrm_down(4 * (q0 - p0) + (p1 - q1) + 4, 3), -most, most);

            at[-across] = vidfrm_sample(p0 + delta);
            at[0]       = vidfrm_sample(q0 - delta);
            if (ap < beta)
                at[-2 * across] = (uint8_t)(p1 + vidfrm_held(vidfrm_down(p2 + ((p0 + q0 + 1) >> 1) - 2 * p1, 1), -clip, clip));
            if (aq < beta)
                at[across] = (uint8_t)(q1 + vidfrm_held(vidfrm_down(q2 + ((p0 + q0 + 1) >> 1) - 2 * q1, 1), -clip, clip));
        } else if (colour) {
            at[-across] = (uint8_t)((2 * p1 + p0 + q1 + 2) >> 2);
            at[0]       = (uint8_t)((2 * q1 + q0 + p1 + 2) >> 2);
        } else {
            int close = size(p0 - q0) < (alpha >> 2) + 2;

            if (ap < beta && close) {
                int32_t p3 = at[-4 * across];

                at[-across]     = (uint8_t)((p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4) >> 3);
                at[-2 * across] = (uint8_t)((p2 + p1 + p0 + q0 + 2) >> 2);
                at[-3 * across] = (uint8_t)((2 * p3 + 3 * p2 + p1 + p0 + q0 + 4) >> 3);
            } else {
                at[-across] = (uint8_t)((2 * p1 + p0 + q1 + 2) >> 2);
            }
            if (aq < beta && close) {
                int32_t q3 = at[3 * across];

                at[0]          = (uint8_t)((p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4) >> 3);
                at[across]     = (uint8_t)((p0 + q0 + q1 + q2 + 2) >> 2);
                at[2 * across] = (uint8_t)((2 * q3 + 3 * q2 + q1 + q0 + p0 + 4) >> 3);
            } else {
                at[0] = (uint8_t)((2 * q1 + q0 + p1 + 2) >> 2);
            }
        }
    }
}

/* The quantiser an edge is filtered with: the mean of its two sides,
 * rounded up. For a colour plane each side's is looked up first and the
 * two are then averaged, not the other way about. */
static int between(int qp_p, int qp_q, int colour)
{
    if (colour) {
        qp_p = vidfrm_qp_chroma(qp_p);
        qp_q = vidfrm_qp_chroma(qp_q);
    }
    return (qp_p + qp_q + 1) >> 1;
}

void vidfrm_filter_frame(vidfrm_planes *rebuilt, const uint8_t *qp)
{
    uint32_t across, down, wide, high;
    int plane, e;

    if (!rebuilt || !rebuilt->y || !qp)
        return;
    wide = rebuilt->width / 16;
    high = rebuilt->height / 16;
    /* One pass in order: a macroblock's edges are filtered from samples
     * its left and upper neighbours have already had filtered. For each
     * macroblock its upright edges from the left, and then its level
     * edges from the top. No edge at the border of the frame. */
    for (down = 0; down < high; down++)
        for (across = 0; across < wide; across++) {
            int here = qp[(size_t)down * wide + across];
            int left = across ? qp[(size_t)down * wide + across - 1] : -1;
            int above = down ? qp[(size_t)(down - 1) * wide + across] : -1;

            for (plane = 0; plane < 3; plane++) {
                int colour = plane > 0, side = colour ? 8 : 16;
                size_t stride = colour ? rebuilt->width / 2 : rebuilt->width;
                uint8_t *at = (plane == 0 ? rebuilt->y : plane == 1 ? rebuilt->cb : rebuilt->cr)
                            + (size_t)down * side * stride + (size_t)across * side;

                for (e = 0; e < side; e += 4) {
                    if (e == 0 && left < 0)
                        continue;
                    edge(at + e, 1, (ptrdiff_t)stride, side, e == 0, between(e == 0 ? left : here, here, colour), colour);
                }
                for (e = 0; e < side; e += 4) {
                    if (e == 0 && above < 0)
                        continue;
                    edge(at + (size_t)e * stride, (ptrdiff_t)stride, 1, side, e == 0, between(e == 0 ? above : here, here, colour), colour);
                }
            }
        }
}
