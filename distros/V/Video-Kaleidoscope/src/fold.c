#include "kaleid/fold.h"
#include "kaleid/ring_tables.h"
#include "kaleid/fixed.h"

#include <string.h>

static unsigned sine_bits = KALEID_SINE_BITS;

void kaleid_set_sine_bits(unsigned bits)
{
    sine_bits = bits >= 1 && bits <= KALEID_SINE_BITS ? bits : KALEID_SINE_BITS;
}

#ifdef KALEID_MEASURE
static int64_t met_largest = 0, met_high = INT64_MAX, met_low = 0;

static void met(const kaleid_point *p, unsigned rank)
{
    unsigned r;

    for (r = 0; r < rank; r++) {
        int64_t size = p->whole[r] < 0 ? -(int64_t)p->whole[r] : p->whole[r];

        if (size > met_largest)
            met_largest = size;
    }
}

static void came_near(int64_t high, int64_t low)
{
    if (high < met_high || (high == met_high && low < met_low)) {
        met_high = high;
        met_low  = low;
    }
}

int kaleid_fold_measured(int64_t *largest, int64_t *nearest_high, int64_t *nearest_low)
{
    *largest      = met_largest;
    *nearest_high = met_high;
    *nearest_low  = met_low;
    met_largest = 0;
    met_high    = INT64_MAX;
    met_low     = 0;
    return 1;
}
#else
#define met(p, rank) ((void)0)
#define came_near(high, low) ((void)0)

int kaleid_fold_measured(int64_t *largest, int64_t *nearest_high, int64_t *nearest_low)
{
    *largest = *nearest_high = *nearest_low = 0;
    return 0;
}
#endif

#define LIMB 30
#define LIMB_ONE ((int64_t)1 << LIMB)

/* A wall's tables, from the point it passes through and its steps. The
 * image of p is z^a times the conjugate of (p - q), plus q, where a is the
 * wall's steps: that is a table times p, plus a point. The distance of p
 * from the wall is the sum over its whole numbers of each times the sine
 * of (2k - a) / N of a half turn. */
static void wall_made(kaleid_wall *w, const kaleid_ring *ring, unsigned cut)
{
    unsigned n = ring->n, rank = ring->rank, k, r;
    kaleid_point image;

    w->steps %= 2 * n;
    for (k = 0; k < rank; k++) {
        const int8_t *power = ring->powers + ((w->steps + n - k) % n) * rank;
        unsigned m = (2 * k + 2 * n - w->steps) % (2 * n);
        int64_t high = ring->sine_high[m];
        uint32_t low = ring->sine_low[m];

        for (r = 0; r < rank; r++)
            w->turned[r][k] = power[r];
        /* For a test, the low bits of a sine can be left out. */
        if (cut >= LIMB) {
            low  = 0;
            high = high >= 0 ? (high >> (cut - LIMB)) * ((int64_t)1 << (cut - LIMB))
                             : -(((-high) >> (cut - LIMB)) * ((int64_t)1 << (cut - LIMB)));
        } else if (cut) {
            low = (low >> cut) << cut;
        }
        w->high[k] = (int32_t)high;
        w->low[k]  = low;
    }
    memset(&image, 0, sizeof image);
    w->base_high = w->base_low = 0;
    w->base_size = 0;
    for (k = 0; k < rank; k++) {
        int64_t q = w->through.whole[k];

        for (r = 0; r < rank; r++)
            image.whole[r] += w->through.whole[k] * w->turned[r][k];
        w->base_high += q * w->high[k];
        w->base_low  += q * (int64_t)w->low[k];
        w->base_size += (uint64_t)(q < 0 ? -q : q);
    }
    for (r = 0; r < rank; r++)
        w->moved.whole[r] = w->through.whole[r] - image.whole[r];
}

void kaleid_image(kaleid_point *out, const kaleid_arrangement *a, unsigned wall, const kaleid_point *p)
{
    const kaleid_wall *w = &a->wall[wall];
    unsigned rank = a->ring->rank, k, r;
    kaleid_point made = w->moved;

    for (k = 0; k < rank; k++) {
        int32_t c = p->whole[k];

        if (!c)
            continue;
        for (r = 0; r < rank; r++)
            made.whole[r] += c * w->turned[r][k];
    }
    met(&made, rank);
    *out = made;
}

/* The rounded distance of a point from a wall as two parts, the first
 * times 2 to the 30th plus the second, which is under 2 to the 30th and
 * not under nought, and the whole numbers of the point less the wall's,
 * without their signs, summed: the rounding is under half of that. */
static uint64_t distance(const kaleid_wall *w, unsigned rank, const kaleid_point *p, int64_t *high, int64_t *low)
{
    int64_t a = -w->base_high, b = -w->base_low, carry;
    uint64_t size = w->base_size;
    unsigned k;

    for (k = 0; k < rank; k++) {
        int64_t c = p->whole[k];

        a += c * w->high[k];
        b += c * (int64_t)w->low[k];
        size += (uint64_t)(c < 0 ? -c : c);
    }
    carry = kaleid_floor(b, LIMB_ONE);
    *high = a + carry;
    *low  = b - carry * LIMB_ONE;
    return size;
}

int kaleid_side(int *side, const kaleid_arrangement *a, unsigned wall, const kaleid_point *p)
{
    const kaleid_wall *w = &a->wall[wall];
    unsigned rank = a->ring->rank;
    int64_t high, low, size_high, size_low, bound_high, bound_low;
    uint64_t size;
    int sign;
    kaleid_point image;

    if (wall >= a->walls)
        return KALEID_E_ARGUMENT;
    size = distance(w, rank, p, &high, &low);
    /* The distance without its sign, and the bound on its rounding, which
     * is the sum of the whole numbers times what a sine is rounded by. */
    sign = high < 0 ? -1 : 1;
    if (high < 0) {
        size_high = low ? -high - 1 : -high;
        size_low  = low ? LIMB_ONE - low : 0;
    } else {
        size_high = high;
        size_low  = low;
    }
    if (a->cut >= LIMB) {
        bound_high = (int64_t)(size << (a->cut - LIMB));
        bound_low  = 0;
    } else {
        bound_high = (int64_t)(size >> (LIMB - a->cut));
        bound_low  = (int64_t)((size << a->cut) & (uint64_t)(LIMB_ONE - 1));
    }
    if (size_high > bound_high || (size_high == bound_high && size_low > bound_low)) {
        came_near(size_high, size_low);
        *side = sign * w->inside;
        return KALEID_OK;
    }
    /* Too near to tell by rounded numbers. A point is on a wall exactly
     * when it is its own image, which is a comparison of whole numbers.
     * One that is not, and is this near, is never guessed at. */
    kaleid_image(&image, a, wall, p);
    if (kaleid_point_same(a->ring, &image, p)) {
        *side = 0;
        return KALEID_OK;
    }
    return KALEID_E_FOLD;
}

int kaleid_fold(kaleid_point *p, const kaleid_arrangement *a, uint32_t *images)
{
    uint32_t taken = 0;
    unsigned wall = 0;
    int side, code;

    if (images)
        *images = 0;
    while (wall < a->walls) {
        code = kaleid_side(&side, a, wall, p);
        if (code != KALEID_OK)
            return code;
        if (side >= 0) {
            wall++;
            continue;
        }
        /* Outside the lowest-numbered wall it is outside: its image there
         * takes its place, and the walls are asked again from the first. */
        if (++taken > a->most)
            return KALEID_E_FOLD;
        kaleid_image(p, a, wall, p);
        wall = 0;
    }
    if (images)
        *images = taken;
    return KALEID_OK;
}

/* Along the first wall and across it, from the first parts of the wide
 * sines alone, which are 30 bits and more than a cell point has. */
void kaleid_cell_point(int32_t *u, int32_t *v, const kaleid_arrangement *a, const kaleid_point *folded)
{
    int64_t along = -a->along_base, across = -a->across_base, bottom = (int64_t)a->length * 16384;
    unsigned rank = a->ring->rank, k;

    for (k = 0; k < rank; k++) {
        along  += (int64_t)folded->whole[k] * a->along_high[k];
        across += (int64_t)folded->whole[k] * a->across_high[k];
    }
    /* In lengths of the cell, 16.16, rounded half up. */
    *u = (int32_t)kaleid_floor(along + bottom / 2, bottom);
    *v = (int32_t)kaleid_floor(across + bottom / 2, bottom);
}

/* What every arrangement has worked out once its walls and corners are
 * set: each wall's tables, each wall's inside, and the two rows that give
 * a cell point. */
static int arranged(kaleid_arrangement *a)
{
    const kaleid_ring *ring = a->ring;
    unsigned n = ring->n, rank = ring->rank, wall, corner, k;

    a->cut = KALEID_SINE_BITS - sine_bits;
    for (wall = 0; wall < a->walls; wall++) {
        kaleid_wall *w = &a->wall[wall];
        int64_t high, low, sum_high = 0, sum_low = 0;

        wall_made(w, ring, a->cut);
        if (w->inside)
            continue;
        /* The inside of a wall is the side its cell's other corners are
         * on. The distances of all the corners are summed: those on the
         * wall are nought and the rest agree. */
        for (corner = 0; corner < a->corners; corner++) {
            distance(w, rank, &a->corner[corner], &high, &low);
            sum_high += high;
            sum_low  += low;
        }
        sum_high += kaleid_floor(sum_low, LIMB_ONE);
        w->inside = sum_high < 0 ? -1 : 1;
    }
    a->along_base = a->across_base = 0;
    for (k = 0; k < rank; k++) {
        a->across_high[k] = ring->sine_high[(2 * k + 2 * n - a->along) % (2 * n)];
        a->along_high[k]  = ring->sine_high[(2 * k + 2 * n - a->along + n / 2) % (2 * n)];
        a->along_base  += (int64_t)a->corner[0].whole[k] * a->along_high[k];
        a->across_base += (int64_t)a->corner[0].whole[k] * a->across_high[k];
    }
    return KALEID_OK;
}

/* A wall moved across itself: the point it passes through goes `by`
 * units along the x axis, or up the y axis where the wall lies along the
 * x axis and a step along it would leave it where it was. */
void kaleid_wall_moved(kaleid_arrangement *a, unsigned wall, int32_t by)
{
    const kaleid_ring *ring = a->ring;
    kaleid_wall *w;
    unsigned r;

    if (wall >= a->walls)
        return;
    w = &a->wall[wall];
    if (w->steps % ring->n == 0) {
        const int8_t *quarter = ring->powers + (ring->n / 4) * ring->rank;

        for (r = 0; r < ring->rank; r++)
            w->through.whole[r] += by * quarter[r];
    } else {
        w->through.whole[0] += by;
    }
    wall_made(w, ring, a->cut);
}

/* A rosette's cell as its shapes are laid out in it: so long, and as far
 * across as that times the tangent of its angle, or as far as it is long
 * where it is a quarter of the plane or more. */
static void rosette_boxed(kaleid_arrangement *a, int32_t reach)
{
    a->box_along  = reach;
    a->box_across = a->copies == 4 ? reach : kaleid_mul(reach, a->tangent);
    if (a->box_across > reach)
        a->box_across = reach;
}

int kaleid_rosette(kaleid_arrangement *a, uint32_t n, uint32_t turn)
{
    unsigned ring_n;

    if (!a)
        return KALEID_E_ARGUMENT;
    memset(a, 0, sizeof *a);
    if (n < 2 || n > 12)
        return KALEID_E_ARGUMENT;
    /* The least common multiple of 4 and n. */
    ring_n = n % 4 == 0 ? n : n % 2 == 0 ? 2 * n : 4 * n;
    a->ring = kaleid_ring_of(ring_n);
    if (!a->ring || turn >= ring_n)
        return KALEID_E_ARGUMENT;
    a->kind   = KALEID_ROSETTE;
    a->copies = 2 * n;
    a->turn   = turn;
    a->walls  = 2;
    /* Both walls pass through the middle, 180 / n degrees apart, and the
     * cell is the wedge between them. */
    a->wall[0].steps  = turn;
    a->wall[0].inside = 1;
    a->wall[1].steps  = turn + ring_n / n;
    a->wall[1].inside = -1;
    a->corners = 1;
    a->along   = turn;
    a->length  = 60;
    a->reach   = 60;
    a->most    = 2 * n + 4;
    /* The wedge reaches from the middle to the frame's corner, which is
     * the root of two half sides away, and there it is as far across as
     * that times the tangent of its angle, or as far as it is long where
     * it is a quarter of the plane or more. */
    a->tangent = n == 2 ? KALEID_ONE : kaleid_div(kaleid_sin((uint32_t)(UINT64_C(0x80000000) / n)) >> 14, kaleid_cos((uint32_t)(UINT64_C(0x80000000) / n)) >> 14);
    rosette_boxed(a, KALEID_ROSETTE_LONG);
    return arranged(a);
}

uint32_t kaleid_length_step(int kind)
{
    return kind == KALEID_TRIANGLE_60 || kind == KALEID_TRIANGLE_30 ? 3 * KALEID_UNITS : KALEID_UNITS;
}

uint32_t kaleid_length_near(int kind, uint32_t side, uint32_t upper, uint32_t lower)
{
    uint64_t step = kaleid_length_step(kind), wanted, length;

    if (!lower)
        return KALEID_LENGTH_LEAST;
    wanted = (uint64_t)side * KALEID_UNITS * upper / lower;
    length = (wanted + step / 2) / step * step;
    if (length < KALEID_LENGTH_LEAST)
        length = KALEID_LENGTH_LEAST;
    if (length > UINT64_C(0x7FFFFF))
        length = UINT64_C(0x7FFFFF) / step * step;
    return (uint32_t)length;
}

/* A chamber from its corners and walls as they lie before it is turned
 * and placed. Each wall passes through one of the corners. */
static int chamber(kaleid_arrangement *a, int kind, unsigned ring_n, unsigned corners, const kaleid_point *at,
                   unsigned walls, const unsigned *steps, const unsigned *through,
                   uint32_t turn, unsigned placed)
{
    kaleid_point moved[KALEID_WALLS_MOST];
    unsigned i;

    a->kind = kind;
    a->ring = kaleid_ring_of(ring_n);
    if (!a->ring || (turn & 1) || turn >= 2 * ring_n || placed >= corners)
        return KALEID_E_ARGUMENT;
    /* Turned by an even number of steps, which is every corner times a
     * power of z. Placed by taking one corner from every point, so that
     * it sits at the middle of the frame. */
    for (i = 0; i < corners; i++)
        kaleid_point_turned(&moved[i], a->ring, &at[i], turn / 2);
    for (i = 0; i < corners; i++) {
        unsigned r;

        for (r = 0; r < a->ring->rank; r++)
            a->corner[i].whole[r] = moved[i].whole[r] - moved[placed].whole[r];
    }
    a->corners = corners;
    a->walls   = walls;
    for (i = 0; i < walls; i++) {
        a->wall[i].steps   = steps[i] + turn;
        a->wall[i].through = a->corner[through[i]];
        a->wall[i].inside  = 0;
    }
    a->along  = steps[0] + turn;
    a->turn   = turn;
    a->placed = placed;
    a->box_along  = KALEID_ONE;
    a->box_across = (int32_t)(((uint64_t)a->high * KALEID_ONE + a->length / 2) / a->length);
    return arranged(a);
}

static int allowed(int kind, uint32_t length)
{
    return length >= KALEID_LENGTH_LEAST && length <= 0x7FFFFF && length % kaleid_length_step(kind) == 0;
}

int kaleid_rectangle(kaleid_arrangement *a, uint32_t wide, uint32_t high, uint32_t turn, unsigned corner)
{
    static const unsigned steps[4] = { 0, 0, 2, 2 }, through[4] = { 0, 3, 0, 1 };
    kaleid_point at[4];

    if (!a)
        return KALEID_E_ARGUMENT;
    memset(a, 0, sizeof *a);
    if (!allowed(KALEID_RECTANGLE, wide) || !allowed(KALEID_RECTANGLE, high))
        return KALEID_E_ARGUMENT;
    /* 0, w, w + h z and h z, where z is the square root of -1. */
    memset(at, 0, sizeof at);
    at[1].whole[0] = (int32_t)wide;
    at[2].whole[0] = (int32_t)wide;
    at[2].whole[1] = (int32_t)high;
    at[3].whole[1] = (int32_t)high;
    a->wide   = wide;
    a->high   = high;
    a->length = wide;
    a->reach  = wide < high ? wide : high;
    return chamber(a, KALEID_RECTANGLE, 4, 4, at, 4, steps, through, turn, corner);
}

int kaleid_triangle_45(kaleid_arrangement *a, uint32_t length, uint32_t turn, unsigned corner)
{
    static const unsigned steps[3] = { 0, 2, 1 }, through[3] = { 0, 1, 0 };
    kaleid_point at[3];

    if (!a)
        return KALEID_E_ARGUMENT;
    memset(a, 0, sizeof *a);
    if (!allowed(KALEID_TRIANGLE_45, length))
        return KALEID_E_ARGUMENT;
    /* 0, L and L + L z. */
    memset(at, 0, sizeof at);
    at[1].whole[0] = (int32_t)length;
    at[2].whole[0] = (int32_t)length;
    at[2].whole[1] = (int32_t)length;
    a->wide = a->high = a->length = length;
    /* The shortest way across is from the right angle to the long side. */
    a->reach = (uint32_t)((uint64_t)length * 7 / 10);
    return chamber(a, KALEID_TRIANGLE_45, 4, 3, at, 3, steps, through, turn, corner);
}

int kaleid_triangle_60(kaleid_arrangement *a, uint32_t length, uint32_t turn, unsigned corner)
{
    static const unsigned steps[3] = { 0, 4, 8 }, through[3] = { 0, 0, 1 };
    kaleid_point at[3];

    if (!a)
        return KALEID_E_ARGUMENT;
    memset(a, 0, sizeof *a);
    if (!allowed(KALEID_TRIANGLE_60, length))
        return KALEID_E_ARGUMENT;
    /* 0, L and L z^2, where z^2 is at 60 degrees. */
    memset(at, 0, sizeof at);
    at[1].whole[0] = (int32_t)length;
    at[2].whole[2] = (int32_t)length;
    a->wide = a->length = length;
    a->high = a->reach = (uint32_t)((uint64_t)length * 866 / 1000);
    return chamber(a, KALEID_TRIANGLE_60, 12, 3, at, 3, steps, through, turn, corner);
}

int kaleid_triangle_30(kaleid_arrangement *a, uint32_t length, uint32_t turn, unsigned corner)
{
    static const unsigned steps[3] = { 0, 2, 6 }, through[3] = { 0, 0, 1 };
    kaleid_point at[3];

    if (!a)
        return KALEID_E_ARGUMENT;
    memset(a, 0, sizeof *a);
    if (!allowed(KALEID_TRIANGLE_30, length))
        return KALEID_E_ARGUMENT;
    /* 0, L, and L with L over the square root of 3 above it: that is two
     * thirds of L, plus two thirds of L times z^2, which is why L is a
     * multiple of three. */
    memset(at, 0, sizeof at);
    at[1].whole[0] = (int32_t)length;
    at[2].whole[0] = (int32_t)(length / 3 * 2);
    at[2].whole[2] = (int32_t)(length / 3 * 2);
    a->wide = a->length = length;
    a->high = (uint32_t)((uint64_t)length * 577 / 1000);
    a->reach = length / 2;
    return chamber(a, KALEID_TRIANGLE_30, 12, 3, at, 3, steps, through, turn, corner);
}

int kaleid_arrangement_sized(kaleid_arrangement *a, uint32_t side)
{
    return kaleid_arrangement_framed(a, side, side);
}

int kaleid_arrangement_framed(kaleid_arrangement *a, uint32_t wide, uint32_t high)
{
    uint32_t side = wide < high ? wide : high, longer = wide < high ? high : wide;
    uint64_t far;

    if (!a || !a->ring || side < 2 || longer > 4096)
        return KALEID_E_ARGUMENT;
    if (a->kind == KALEID_ROSETTE) {
        /* The cell of a rosette is measured in halves of the frame's
         * shorter side, and its fold takes no more images than it has
         * copies. Its shapes are laid out to the frame's corner, which is
         * the root of the two sides squared and summed over the shorter:
         * the root of two for a square, rounded to the nearest. */
        uint64_t both = (uint64_t)wide * wide + (uint64_t)high * high;

        a->length = 60 * side;
        a->reach  = a->length;
        a->along_base = a->across_base = 0;
        rosette_boxed(a, (int32_t)((kaleid_root((both << 34) / ((uint64_t)side * side)) + 1) / 2));
        return KALEID_OK;
    }
    /* Each image brings a point nearer the cell by a part of the way
     * across it, from no further than the frame's corner. */
    far = (uint64_t)longer * 170 + 2 * (uint64_t)a->length;
    a->most = (uint32_t)(16 + 8 * (far / a->reach + 1));
    return KALEID_OK;
}
