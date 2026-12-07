#include "vidfrm/transform.h"
#include "vidfrm/stream.h"

/* The standard's numbers for the way back, a row for each of QP % 6. The
 * first is for the places (0,0), (0,2), (2,0) and (2,2), the second for
 * (1,1), (1,3), (3,1) and (3,3), the third for the rest. */
static const int16_t back[6][3] = {
    { 10, 16, 13 }, { 11, 18, 14 }, { 13, 20, 16 },
    { 14, 23, 18 }, { 16, 25, 20 }, { 18, 29, 23 }
};

/* And the numbers that go forward, each 2 to the 15th over the number
 * above it and over the transform's own gain in its place. */
static const int16_t forth[6][3] = {
    { 13107, 5243, 8066 }, { 11916, 4660, 7490 }, { 10082, 4194, 6554 },
    {  9362, 3647, 5825 }, {  8192, 3355, 5243 }, {  7282, 2893, 4559 }
};

/* Which of the three a place takes. */
static const uint8_t kind_of[16] = { 0, 2, 0, 2, 2, 1, 2, 1, 0, 2, 0, 2, 2, 1, 2, 1 };

/* The standard's table from the luma quantiser to the colour one, from 30. */
static const uint8_t chroma_of[22] = {
    29, 30, 31, 32, 32, 33, 34, 34, 35, 35, 36, 36, 37, 37, 37, 38, 38, 38, 39, 39, 39, 39
};

/* Every number these functions keep fits 16 bits for any block of samples.
 * The harness is built to measure that: it counts the largest it met. The
 * module itself is built without the counting, which is not safe where
 * two threads code at once. */
#ifdef VIDFRM_MEASURE
static int32_t largest = 0;

static int16_t kept(int32_t x)
{
    int32_t size = x < 0 ? -x : x;

    if (size > largest)
        largest = size;
    return (int16_t)x;
}

int32_t vidfrm_transform_largest(void)
{
    int32_t was = largest;

    largest = 0;
    return was;
}
#else
#define kept(x) ((int16_t)(x))

int32_t vidfrm_transform_largest(void)
{
    return -1;
}
#endif

int vidfrm_qp_of_quality(uint32_t quality)
{
    if (quality < 1 || quality > 100)
        return -1;
    return 12 + (int)((100 - quality) * 36 / 100);
}

int vidfrm_qp_chroma(int qp)
{
    qp = vidfrm_held(qp, 0, 51);
    return qp < 30 ? qp : chroma_of[qp - 30];
}

void vidfrm_forward4(int16_t out[16], const int16_t left[16])
{
    int32_t mid[16];
    int i;

    for (i = 0; i < 4; i++) {
        const int16_t *x = left + 4 * i;
        int32_t a = x[0] + x[3], b = x[1] + x[2], c = x[1] - x[2], d = x[0] - x[3];

        mid[4 * i]     = a + b;
        mid[4 * i + 1] = 2 * d + c;
        mid[4 * i + 2] = a - b;
        mid[4 * i + 3] = d - 2 * c;
    }
    for (i = 0; i < 4; i++) {
        int32_t a = mid[i] + mid[12 + i], b = mid[4 + i] + mid[8 + i];
        int32_t c = mid[4 + i] - mid[8 + i], d = mid[i] - mid[12 + i];

        out[i]      = kept(a + b);
        out[4 + i]  = kept(2 * d + c);
        out[8 + i]  = kept(a - b);
        out[12 + i] = kept(d - 2 * c);
    }
}

void vidfrm_inverse4(int16_t out[16], const int16_t coefficients[16])
{
    int32_t mid[16];
    int i;

    for (i = 0; i < 4; i++) {
        const int16_t *d = coefficients + 4 * i;
        int32_t e0 = d[0] + d[2], e1 = d[0] - d[2];
        int32_t e2 = vidfrm_down(d[1], 1) - d[3], e3 = d[1] + vidfrm_down(d[3], 1);

        mid[4 * i]     = e0 + e3;
        mid[4 * i + 1] = e1 + e2;
        mid[4 * i + 2] = e1 - e2;
        mid[4 * i + 3] = e0 - e3;
    }
    for (i = 0; i < 4; i++) {
        int32_t g0 = mid[i] + mid[8 + i], g1 = mid[i] - mid[8 + i];
        int32_t g2 = vidfrm_down(mid[4 + i], 1) - mid[12 + i], g3 = mid[4 + i] + vidfrm_down(mid[12 + i], 1);

        out[i]      = kept(vidfrm_down(g0 + g3 + 32, 6));
        out[4 + i]  = kept(vidfrm_down(g1 + g2 + 32, 6));
        out[8 + i]  = kept(vidfrm_down(g1 - g2 + 32, 6));
        out[12 + i] = kept(vidfrm_down(g0 - g3 + 32, 6));
    }
}

/* Sixteen numbers through the matrix of ones and minus ones, both ways. */
static void hadamard4(int32_t out[16], const int16_t in[16])
{
    int32_t mid[16];
    int i;

    for (i = 0; i < 4; i++) {
        const int16_t *x = in + 4 * i;
        int32_t a = x[0] + x[3], b = x[1] + x[2], c = x[1] - x[2], d = x[0] - x[3];

        mid[4 * i]     = a + b;
        mid[4 * i + 1] = d + c;
        mid[4 * i + 2] = a - b;
        mid[4 * i + 3] = d - c;
    }
    for (i = 0; i < 4; i++) {
        int32_t a = mid[i] + mid[12 + i], b = mid[4 + i] + mid[8 + i];
        int32_t c = mid[4 + i] - mid[8 + i], d = mid[i] - mid[12 + i];

        out[i]      = a + b;
        out[4 + i]  = d + c;
        out[8 + i]  = a - b;
        out[12 + i] = d - c;
    }
}

void vidfrm_dc16_forward(int16_t dc[16])
{
    int32_t made[16];
    int i;

    hadamard4(made, dc);
    for (i = 0; i < 16; i++)
        dc[i] = kept(vidfrm_down(made[i] + 1, 1));
}

/* The standard scales a DC coefficient of luma by its number, 16 times
 * what the table above holds, and then shifts left where QP is 36 or more
 * and right, with rounding, where it is less. */
void vidfrm_dc16_inverse(int16_t dc[16], int qp)
{
    int32_t made[16], scale = 16 * back[qp % 6][0];
    int i, steps = qp / 6;

    hadamard4(made, dc);
    for (i = 0; i < 16; i++)
        dc[i] = kept(steps >= 6 ? made[i] * scale * (1 << (steps - 6))
                                : vidfrm_down(made[i] * scale + (1 << (5 - steps)), 6 - steps));
}

static void hadamard2(int32_t out[4], const int16_t in[4])
{
    out[0] = in[0] + in[1] + in[2] + in[3];
    out[1] = in[0] - in[1] + in[2] - in[3];
    out[2] = in[0] + in[1] - in[2] - in[3];
    out[3] = in[0] - in[1] - in[2] + in[3];
}

void vidfrm_dc2_forward(int16_t dc[4])
{
    int32_t made[4];
    int i;

    hadamard2(made, dc);
    for (i = 0; i < 4; i++)
        dc[i] = kept(made[i]);
}

void vidfrm_dc2_inverse(int16_t dc[4], int qp)
{
    int32_t made[4], scale = 16 * back[qp % 6][0] * (1 << (qp / 6));
    int i;

    hadamard2(made, dc);
    for (i = 0; i < 4; i++)
        dc[i] = kept(vidfrm_down(made[i] * scale, 5));
}

int vidfrm_quantise(int16_t levels[16], const int16_t coefficients[16], int qp, int dc)
{
    const int16_t *row = forth[qp % 6];
    unsigned bits = 15 + (unsigned)(qp / 6) + (dc ? 1 : 0);
    int32_t add = (int32_t)(((uint32_t)1 << (15 + qp / 6)) / 3) * (dc ? 2 : 1);
    int i, count = 0;

    for (i = 0; i < 16; i++) {
        int32_t c = coefficients[i], size = c < 0 ? -c : c;
        int32_t level = (int32_t)(((int64_t)size * row[dc ? 0 : kind_of[i]] + add) >> bits);

        levels[i] = kept(c < 0 ? -level : level);
        count += level != 0;
    }
    return count;
}

void vidfrm_restore(int16_t coefficients[16], const int16_t levels[16], int qp)
{
    const int16_t *row = back[qp % 6];
    int32_t scale = 1 << (qp / 6);
    int i;

    for (i = 0; i < 16; i++)
        coefficients[i] = kept(levels[i] * row[kind_of[i]] * scale);
}
