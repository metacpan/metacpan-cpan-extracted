#include "vidfrm/decode.h"

/* The standard's Tables 8-16 and 8-17, a row for each index: the two
 * thresholds, and how far a sample may be moved at an edge of strength 1,
 * 2 and 3. */
static const uint8_t limits[52][5] = {
    {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 },
    {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 },
    {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 },
    {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 }, {   0,  0,  0,  0,  0 },
    {   4,  2,  0,  0,  0 }, {   4,  2,  0,  0,  1 }, {   5,  2,  0,  0,  1 }, {   6,  3,  0,  0,  1 },
    {   7,  3,  0,  0,  1 }, {   8,  3,  0,  1,  1 }, {   9,  3,  0,  1,  1 }, {  10,  4,  1,  1,  1 },
    {  12,  4,  1,  1,  1 }, {  13,  4,  1,  1,  1 }, {  15,  6,  1,  1,  1 }, {  17,  6,  1,  1,  2 },
    {  20,  7,  1,  1,  2 }, {  22,  7,  1,  1,  2 }, {  25,  8,  1,  1,  2 }, {  28,  8,  1,  2,  3 },
    {  32,  9,  1,  2,  3 }, {  36,  9,  2,  2,  3 }, {  40, 10,  2,  2,  4 }, {  45, 10,  2,  3,  4 },
    {  50, 11,  2,  3,  4 }, {  56, 11,  3,  3,  5 }, {  63, 12,  3,  4,  6 }, {  71, 12,  3,  4,  6 },
    {  80, 13,  4,  5,  7 }, {  90, 13,  4,  5,  8 }, { 101, 14,  4,  6,  9 }, { 113, 14,  5,  7, 10 },
    { 127, 15,  6,  8, 11 }, { 144, 15,  6,  8, 13 }, { 162, 16,  7, 10, 14 }, { 182, 16,  8, 11, 16 },
    { 203, 17,  9, 12, 18 }, { 226, 17, 10, 13, 20 }, { 255, 18, 11, 15, 23 }, { 255, 18, 13, 17, 25 }
};

static int32_t gap(int32_t a, int32_t b)
{
    return a > b ? a - b : b - a;
}

/* One edge, `count` places long. At each place p[0] is the nearest sample
 * on the first side and q[0] the nearest on the second. step is from one
 * sample to the next away from the edge on the second side, and along is
 * from one place on the edge to the next. */
static void edge(uint8_t *q, ptrdiff_t step, ptrdiff_t along, int count, int strength, int index_a, int index_b, int colour)
{
    int32_t alpha = limits[index_a][0], beta = limits[index_b][1];
    int n;

    /* No two samples are nearer than nought: at such an edge none is moved. */
    if (!alpha)
        return;
    for (n = 0; n < count; n++, q += along) {
        uint8_t *p = q - step;
        int32_t p0 = p[0], p1 = p[-step], q0 = q[0], q1 = q[step];
        int32_t p2, q2;
        int near_p, near_q;

        if (gap(p0, q0) >= alpha || gap(p1, p0) >= beta || gap(q1, q0) >= beta)
            continue;
        if (colour) {
            if (strength == 4) {
                p[0] = (uint8_t)((2 * p1 + p0 + q1 + 2) >> 2);
                q[0] = (uint8_t)((2 * q1 + q0 + p1 + 2) >> 2);
            } else {
                int32_t most = limits[index_a][1 + strength] + 1;
                int32_t move = vidfrm_held(vidfrm_down(4 * (q0 - p0) + (p1 - q1) + 4, 3), -most, most);

                p[0] = vidfrm_sample(p0 + move);
                q[0] = vidfrm_sample(q0 - move);
            }
            continue;
        }
        p2 = p[-2 * step];
        q2 = q[2 * step];
        near_p = gap(p2, p0) < beta;
        near_q = gap(q2, q0) < beta;
        if (strength == 4) {
            int close = gap(p0, q0) < (alpha >> 2) + 2;

            if (near_p && close) {
                int32_t p3 = p[-3 * step];

                p[0]         = (uint8_t)((p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4) >> 3);
                p[-step]     = (uint8_t)((p2 + p1 + p0 + q0 + 2) >> 2);
                p[-2 * step] = (uint8_t)((2 * p3 + 3 * p2 + p1 + p0 + q0 + 4) >> 3);
            } else {
                p[0] = (uint8_t)((2 * p1 + p0 + q1 + 2) >> 2);
            }
            if (near_q && close) {
                int32_t q3 = q[3 * step];

                q[0]        = (uint8_t)((p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4) >> 3);
                q[step]     = (uint8_t)((p0 + q0 + q1 + q2 + 2) >> 2);
                q[2 * step] = (uint8_t)((2 * q3 + 3 * q2 + q1 + q0 + p0 + 4) >> 3);
            } else {
                q[0] = (uint8_t)((2 * q1 + q0 + p1 + 2) >> 2);
            }
        } else {
            int32_t least = limits[index_a][1 + strength];
            int32_t most = least + near_p + near_q;
            int32_t move = vidfrm_held(vidfrm_down(4 * (q0 - p0) + (p1 - q1) + 4, 3), -most, most);
            int32_t middle = (p0 + q0 + 1) >> 1;

            p[0] = vidfrm_sample(p0 + move);
            q[0] = vidfrm_sample(q0 - move);
            if (near_p)
                p[-step] = (uint8_t)(p1 + vidfrm_held(vidfrm_down(p2 + middle - 2 * p1, 1), -least, least));
            if (near_q)
                q[step] = (uint8_t)(q1 + vidfrm_held(vidfrm_down(q2 + middle - 2 * q1, 1), -least, least));
        }
    }
}

void vidfrm_dfilter_frame(vidfrm_planes *picture, const vidfrm_dfilter *of, int chroma_offset)
{
    uint32_t wide = picture->width / 16, high = picture->height / 16, mx, my;

    for (my = 0; my < high; my++)
        for (mx = 0; mx < wide; mx++) {
            const vidfrm_dfilter *here = &of[(size_t)my * wide + mx];
            const vidfrm_dfilter *beside[2];
            int plane, direction, e;

            if (here->off == 1)
                continue;
            /* The macroblock to the left and the one above, where its edge
             * with them is to be filtered: not at the border of the frame,
             * and not across slices where the slice says so. */
            beside[0] = mx ? here - 1 : NULL;
            beside[1] = my ? here - wide : NULL;
            for (direction = 0; direction < 2; direction++)
                if (beside[direction] && here->off == 2 && beside[direction]->slice != here->slice)
                    beside[direction] = NULL;
            for (plane = 0; plane < 3; plane++) {
                int colour = plane > 0, side = colour ? 8 : 16;
                size_t stride = colour ? picture->width / 2 : picture->width;
                uint8_t *corner = (plane == 0 ? picture->y : plane == 1 ? picture->cb : picture->cr)
                                + (size_t)my * side * stride + (size_t)mx * side;

                /* Upright edges from the left, then level edges from the
                 * top. */
                for (direction = 0; direction < 2; direction++)
                    for (e = 0; e < side; e += 4) {
                        const vidfrm_dfilter *other = e ? here : beside[direction];
                        int qp_p, qp_q, mean, index_a, index_b;

                        if (!other)
                            continue;
                        qp_p = colour ? vidfrm_dqp_chroma(other->qp, chroma_offset) : other->qp;
                        qp_q = colour ? vidfrm_dqp_chroma(here->qp, chroma_offset) : here->qp;
                        mean = (qp_p + qp_q + 1) >> 1;
                        index_a = vidfrm_held(mean + here->alpha, 0, 51);
                        index_b = vidfrm_held(mean + here->beta, 0, 51);
                        if (direction == 0)
                            edge(corner + e, 1, (ptrdiff_t)stride, side, e ? 3 : 4, index_a, index_b, colour);
                        else
                            edge(corner + (size_t)e * stride, (ptrdiff_t)stride, 1, side, e ? 3 : 4, index_a, index_b, colour);
                    }
            }
        }
}
