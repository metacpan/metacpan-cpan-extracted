#include "kaleid/shape.h"
#include "kaleid/fixed.h"

#include <string.h>

/* A number without its sign, held to what 32 bits hold. */
static int32_t without_sign(int32_t x)
{
    return x >= 0 ? x : x == INT32_MIN ? INT32_MAX : -x;
}

/* A number of 64 bits held to what 32 hold. */
static int32_t held(int64_t x)
{
    return x > INT32_MAX ? INT32_MAX : x < INT32_MIN ? INT32_MIN : (int32_t)x;
}

/* The length of (x, y), in 16.16, of numbers held to 32 bits first and
 * held to them after. */
int32_t kaleid_length(int64_t x, int64_t y)
{
    uint64_t root;

    x = held(x);
    y = held(y);
    root = kaleid_root((uint64_t)(x * x) + (uint64_t)(y * y));
    return root > INT32_MAX ? INT32_MAX : (int32_t)root;
}

/* How far from a crescent's middle the middle of its bite is. */
#define BITE(size) ((int32_t)((int64_t)(size) * 45 / 100))

/* The way an edge runs from a corner straight along from the middle to
 * the next corner, and how long it is. The next corner is given for a
 * shape of size one, in 30 bits, and the way is worked out in 30 bits, so
 * that a small shape's edge is as true as a large one's. */
static void edge_to(int32_t size, int64_t next_x, int64_t next_y, int32_t *edge_x, int32_t *edge_y, int32_t *edge_long)
{
    int64_t long_x = next_x - 0x40000000, long_y = next_y;
    int64_t length = (int64_t)kaleid_root((uint64_t)(long_x * long_x) + (uint64_t)(long_y * long_y));

    *edge_x    = (int32_t)(long_x * 0x40000000 / (length ? length : 1));
    *edge_y    = (int32_t)(long_y * 0x40000000 / (length ? length : 1));
    /* Longer than the shape is across, and held to what 32 bits hold. */
    *edge_long = held(kaleid_down(size * length + 0x20000000, 30));
}

/* One size as a part of another, in 30 bits, and no more than the whole. */
static int64_t part_of(int32_t other, int32_t size)
{
    int64_t part = (int64_t)(other > 0 ? other : 0) * 0x40000000 / (size > 0 ? size : 1);

    return part > 0x40000000 ? 0x40000000 : part;
}

/* A star's edge runs from a point to where that point meets the next,
 * half a point's turn round and nearer the middle. */
static void star_edge(int32_t size, int32_t other, uint32_t points, int32_t *edge_x, int32_t *edge_y, int32_t *edge_long)
{
    uint32_t half = (uint32_t)(UINT64_C(0x80000000) / points);
    int64_t inner = part_of(other, size);

    edge_to(size, kaleid_down(inner * kaleid_cos(half) + 0x20000000, 30), kaleid_down(inner * kaleid_sin(half) + 0x20000000, 30), edge_x, edge_y, edge_long);
}

/* A polygon has from 3 to 8 sides, a star as many points and a flower as
 * many lobes. */
static uint32_t sides_held(uint32_t sides)
{
    return sides < 3 ? 3 : sides > 8 ? 8 : sides;
}

/* How far a pie opens each way from its middle line: its other over its
 * size is the part of a half turn. */
static uint32_t pie_open(int32_t size, int32_t other)
{
    return (uint32_t)(part_of(other, size) << 1);
}

/* How far inside a shape its middle is, which is where its first colour
 * is whole. */
static int32_t depth_of(int kind, int32_t size, int32_t other, uint32_t sides)
{
    switch (kind) {
    case KALEID_RING:
    case KALEID_BAR:
    case KALEID_CROSS:
        return other / 2;
    case KALEID_POLYGON:
        /* From the middle to the middle of a side. */
        return kaleid_by_sine(size, kaleid_cos((uint32_t)(UINT64_C(0x80000000) / (sides ? sides : 3))));
    case KALEID_PETAL:
        return size > other ? held((int64_t)size - other) : 0;
    case KALEID_CRESCENT:
        /* Half of how thick it is where it is thickest. */
        return held(((int64_t)size + BITE(size) - other) / 2);
    case KALEID_ARC:
        return other / 2;
    case KALEID_PIE:
        /* The largest disc that fits in it touches its round edge and
         * both its straight ones: r s / (1 + s), s being the sine of how
         * far it opens, and one where it opens a quarter turn or more. */
        {
            uint32_t open = pie_open(size, other);
            int64_t sine = open >= 0x40000000u ? 0x40000000 : kaleid_sin(open);

            return (int32_t)((int64_t)size * sine / (0x40000000 + sine));
        }
    case KALEID_STAR:
    case KALEID_RHOMBUS:
        /* Straight out from its middle to the line of an edge. */
        {
            int32_t edge_x, edge_y, edge_long;

            if (kind == KALEID_STAR)
                star_edge(size, other, sides_held(sides), &edge_x, &edge_y, &edge_long);
            else
                edge_to(size, 0, part_of(other, size), &edge_x, &edge_y, &edge_long);
            if (other > size)
                other = size;
            /* Where that meets the line past the end of the edge, the
             * nearest of the star is where two points meet. */
            return kaleid_by_sine(size, -edge_x) > edge_long ? other : kaleid_by_sine(size, edge_y);
        }
    case KALEID_FLOWER:
        /* The disc its lobes sit on. */
        return size > other ? held((int64_t)size - other) : 0;
    default:
        return size;
    }
}

int32_t kaleid_shape_depth(const kaleid_shape *s)
{
    return depth_of(s->kind, s->size, s->other, s->sides);
}

void kaleid_shape_ready(kaleid_ready *ready, const kaleid_shape *s, const kaleid_placed *at, int32_t edge)
{
    /* One and the swell, held to what 32 bits hold and to nought. */
    int64_t grown = (int64_t)KALEID_ONE + at->swell;
    int32_t swell = grown < 0 ? 0 : grown > INT32_MAX ? INT32_MAX : (int32_t)grown;
    int64_t reach;
    uint32_t k;

    memset(ready, 0, sizeof *ready);
    ready->kind   = s->kind;
    ready->x      = at->x;
    ready->y      = at->y;
    ready->cosine = kaleid_cos(at->turn);
    ready->sine   = kaleid_sin(at->turn);
    ready->size   = kaleid_mul(s->size < 0 ? 0 : s->size, swell < 0 ? 0 : swell);
    ready->other  = kaleid_mul(s->other < 0 ? 0 : s->other, swell < 0 ? 0 : swell);
    ready->sides  = sides_held(s->sides);
    ready->hollow = s->hollow > 0 ? s->hollow : 0;
    ready->across = s->across;
    ready->how_far    = s->how_far > 256 ? 256 : s->how_far;
    ready->first  = s->first;
    ready->second = s->to == KALEID_TO_LIGHT ? s->third + 1 : s->to == KALEID_TO_INK ? s->third : s->second;
    ready->third  = s->third;
    ready->solid  = s->solid > 256 ? 256 : s->solid;
    ready->rim    = s->rim > 0 ? s->rim : 0;
    ready->bands   = s->bands;
    ready->contour = s->contour;
    ready->depth  = depth_of(s->kind, ready->size, ready->other, ready->sides);
    /* A band along its edge is deepest half way across the band. */
    ready->deep   = ready->hollow && ready->hollow / 2 < ready->depth ? ready->hollow / 2 : ready->depth;
    /* So many stripes across the shape from side to side, each a whole
     * turn of the stripes' wave: from one colour to the other and back.
     * Stripes that follow its edge are so many from its edge to where it
     * is deepest, each half a turn. */
    ready->inset  = s->inset > 0 ? kaleid_mul(ready->deep, s->inset > KALEID_ONE ? KALEID_ONE : s->inset) : 0;
    ready->stripe = (uint32_t)(((uint64_t)s->bands << 31) / (uint32_t)(s->contour ? (ready->deep > 0 ? ready->deep : 1) : (ready->size ? ready->size : 1)));
    reach = ready->size;
    switch (s->kind) {
    case KALEID_RING:
    case KALEID_BAR:
    case KALEID_CROSS:
        reach += ready->other / 2;
        break;
    case KALEID_CRESCENT:
        ready->half = BITE(ready->size);
        break;
    case KALEID_POLYGON:
        /* The half of a side, and the way out of the middle of each side. */
        ready->half = kaleid_by_sine(ready->size, kaleid_sin((uint32_t)(UINT64_C(0x80000000) / ready->sides)));
        for (k = 0; k < ready->sides; k++) {
            uint32_t turn = (uint32_t)((UINT64_C(0x100000000) * (2 * k + 1)) / (2 * ready->sides));

            ready->normal[k][0] = kaleid_cos(turn);
            ready->normal[k][1] = kaleid_sin(turn);
        }
        break;
    case KALEID_RHOMBUS:
        edge_to(ready->size, 0, part_of(ready->other, ready->size), &ready->edge_x, &ready->edge_y, &ready->edge_long);
        if (ready->other > ready->size)
            ready->other = ready->size;
        break;
    case KALEID_DROP:
        /* Its point is no nearer than its disc reaches. Its sides lean in
         * by its radius over that length: edge_y is that lean and edge_x
         * what is left of one, and tip is how far along the lean a side
         * runs. */
        if (ready->other < ready->size)
            ready->other = ready->size;
        ready->edge_y = (int32_t)part_of(ready->size, ready->other);
        ready->edge_x = (int32_t)kaleid_root((uint64_t)(UINT64_C(0x1000000000000000) - (uint64_t)((int64_t)ready->edge_y * ready->edge_y)));
        ready->tip    = kaleid_by_sine(ready->other, ready->edge_x);
        reach = ready->other;
        break;
    case KALEID_ARC:
        /* A 24th of a turn each way for each of its sides, and where it
         * ends. */
        {
            uint32_t open = (uint32_t)(UINT64_C(0x100000000) * ready->sides / 24);

            ready->edge_x = kaleid_cos(open);
            ready->edge_y = kaleid_sin(open);
            ready->end_x  = kaleid_by_sine(ready->size, ready->edge_x);
            ready->end_y  = kaleid_by_sine(ready->size, ready->edge_y);
            reach += ready->other / 2;
        }
        break;
    case KALEID_PIE:
        {
            uint32_t open = pie_open(ready->size, ready->other);

            ready->edge_x = kaleid_cos(open);
            ready->edge_y = kaleid_sin(open);
        }
        break;
    case KALEID_STAR:
    case KALEID_FLOWER:
        /* The way out of the middle to each point or lobe. */
        if (ready->other > ready->size)
            ready->other = ready->size;
        for (k = 0; k < ready->sides; k++) {
            uint32_t turn = (uint32_t)((UINT64_C(0x100000000) * k) / ready->sides);

            ready->normal[k][0] = kaleid_cos(turn);
            ready->normal[k][1] = kaleid_sin(turn);
        }
        if (s->kind == KALEID_STAR) {
            star_edge(ready->size, ready->other, ready->sides, &ready->edge_x, &ready->edge_y, &ready->edge_long);
        } else {
            /* Its lobes sit on the edge of a disc, whose radius is tip. */
            ready->tip = ready->size - ready->other;
        }
        break;
    case KALEID_PETAL:
        /* Its two tips are where its two discs cross. */
        if (ready->other > ready->size)
            ready->other = ready->size;
        ready->tip = (int32_t)kaleid_root((uint64_t)((int64_t)ready->size * ready->size - (int64_t)ready->other * ready->other));
        break;
    default:
        break;
    }
    /* Past its reach and half the soft edge it covers nothing. */
    reach += without_sign(edge) / 2 + 2;
    if (reach > INT32_MAX)
        reach = INT32_MAX;
    ready->beyond = reach * reach;
}

/* How far a point is from a bar that lies along x. */
static int32_t bar(const kaleid_ready *r, int32_t x, int32_t y)
{
    x = without_sign(x) - r->size;
    return (x <= 0 ? without_sign(y) : kaleid_length(x, y)) - r->other / 2;
}

/* The way out of the middle that a point lies nearest to, of a star or a
 * flower: the point as that point or lobe sees it, along its way and to
 * one side of it. */
static void sector(const kaleid_ready *r, int32_t *x, int32_t *y)
{
    int32_t far = INT32_MIN, along;
    uint32_t k, best = 0;

    for (k = 0; k < r->sides; k++) {
        along = held(kaleid_down((int64_t)*x * r->normal[k][0] + (int64_t)*y * r->normal[k][1] + 0x20000000, 30));
        if (along > far) {
            far  = along;
            best = k;
        }
    }
    along = without_sign(held(kaleid_down((int64_t)*y * r->normal[best][0] - (int64_t)*x * r->normal[best][1] + 0x20000000, 30)));
    *x = far;
    *y = along;
}

/* How far a point is from an edge that runs from a corner straight along
 * from the middle: beside it the distance is straight out from it, and
 * past either end it is to that end. Inside is to the left of the edge. */
static int32_t edge_distance(const kaleid_ready *r, int32_t x, int32_t y)
{
    int32_t far = held(kaleid_down(((int64_t)x - r->size) * r->edge_x + (int64_t)y * r->edge_y + 0x20000000, 30));
    int32_t out = held(kaleid_down((int64_t)y * r->edge_x - ((int64_t)x - r->size) * r->edge_y + 0x20000000, 30));

    if (far < 0)
        far = without_sign(far);
    else if (far > r->edge_long)
        far -= r->edge_long;
    else
        return held(-(int64_t)out);
    far = kaleid_length(far, out);
    return out > 0 ? -far : far;
}

static int32_t whole_distance(const kaleid_ready *r, int32_t u, int32_t v)
{
    int64_t dx = (int64_t)u - r->x, dy = (int64_t)v - r->y;
    int32_t x, y, far;
    uint32_t k, best = 0;

    /* Held to what 32 bits hold: a point this far is far from any shape. */
    if (dx > 0x3FFFFFFF)
        dx = 0x3FFFFFFF;
    if (dx < -0x3FFFFFFF)
        dx = -0x3FFFFFFF;
    if (dy > 0x3FFFFFFF)
        dy = 0x3FFFFFFF;
    if (dy < -0x3FFFFFFF)
        dy = -0x3FFFFFFF;
    if (r->kind == KALEID_DISC)
        return kaleid_length(dx, dy) - r->size;
    if (r->kind == KALEID_RING)
        return without_sign(kaleid_length(dx, dy) - r->size) - r->other / 2;
    /* The point as the shape sees it: turned back by the shape's turn. */
    x = held(kaleid_down(dx * r->cosine + dy * r->sine + 0x20000000, 30));
    y = held(kaleid_down(dy * r->cosine - dx * r->sine + 0x20000000, 30));
    switch (r->kind) {
    case KALEID_BAR:
        return bar(r, x, y);
    case KALEID_CROSS:
        /* The nearer of its two bars. */
        far = bar(r, x, y);
        x   = bar(r, y, x);
        return far < x ? far : x;
    case KALEID_CRESCENT:
        /* Outside its disc, or inside what is bitten out of it: the
         * further of the two says how far. */
        far = kaleid_length(x, y) - r->size;
        x   = r->other - kaleid_length((int64_t)x - r->half, y);
        return far > x ? far : x;
    case KALEID_STAR:
        sector(r, &x, &y);
        return edge_distance(r, x, y);
    case KALEID_RHOMBUS:
        return edge_distance(r, without_sign(x), without_sign(y));
    case KALEID_DROP:
        /* Behind where its sides leave its disc it is the disc. Past
         * where they meet it is its point. Between, it is a side. */
        y   = without_sign(y);
        far = held(kaleid_down((int64_t)x * r->edge_x - (int64_t)y * r->edge_y + 0x20000000, 30));
        if (far <= 0)
            return kaleid_length(x, y) - r->size;
        if (far > r->tip)
            return kaleid_length((int64_t)x - r->other, y);
        return held(kaleid_down((int64_t)y * r->edge_x + (int64_t)x * r->edge_y + 0x20000000, 30) - r->size);
    case KALEID_ARC:
        /* Past its end the nearest of it is the end. Else it is as far
         * as the ring it is a part of. */
        y = without_sign(y);
        if ((int64_t)y * r->edge_x - (int64_t)x * r->edge_y > 0)
            far = kaleid_length((int64_t)x - r->end_x, (int64_t)y - r->end_y);
        else
            far = without_sign(kaleid_length(x, y) - r->size);
        return far - r->other / 2;
    case KALEID_PIE:
        /* The further of two: how far outside its disc, and how far from
         * its straight edge, which is under nought between its edges. */
        y   = without_sign(y);
        far = held(kaleid_down((int64_t)x * r->edge_x + (int64_t)y * r->edge_y + 0x20000000, 30));
        far = far < 0 ? 0 : far > r->size ? r->size : far;
        far = kaleid_length((int64_t)x - kaleid_by_sine(far, r->edge_x), (int64_t)y - kaleid_by_sine(far, r->edge_y));
        if ((int64_t)y * r->edge_x - (int64_t)x * r->edge_y <= 0)
            far = -far;
        x = kaleid_length(x, y) - r->size;
        return far > x ? far : x;
    case KALEID_FLOWER:
        /* The nearer of its lobe and the disc the lobes sit on. */
        sector(r, &x, &y);
        far = kaleid_length((int64_t)x - r->tip, y) - r->other;
        x   = kaleid_length(x, y) - r->tip;
        return far < x ? far : x;
    case KALEID_PETAL:
        x = without_sign(x);
        y = without_sign(y);
        /* Past a tip the nearest of the petal is the tip itself. Else it
         * is the far disc's rim, whose middle is `other` the other way. */
        if (((int64_t)y - r->tip) * r->other > (int64_t)x * r->tip)
            return kaleid_length(x, (int64_t)y - r->tip);
        return kaleid_length((int64_t)x + r->other, y) - r->size;
    default:
        /* The side the point is most outside of. Along that side it is
         * either beside it, and the distance is straight out from it, or
         * past one of its ends, and the distance is to that corner. */
        far = INT32_MIN;
        for (k = 0; k < r->sides; k++) {
            int32_t out = held(kaleid_down((int64_t)x * r->normal[k][0] + (int64_t)y * r->normal[k][1] + 0x20000000, 30));

            if (out > far) {
                far  = out;
                best = k;
            }
        }
        far = held((int64_t)far - r->depth);
        x = without_sign(held(kaleid_down((int64_t)y * r->normal[best][0] - (int64_t)x * r->normal[best][1] + 0x20000000, 30))) - r->half;
        if (x <= 0 || far <= 0)
            return far;
        return kaleid_length(x, far);
    }
}

int32_t kaleid_ready_distance(const kaleid_ready *r, int32_t u, int32_t v)
{
    int32_t distance = whole_distance(r, u, v);

    /* A band along the edge: as far inside as the band is wide is its
     * other edge. */
    if (r->hollow)
        distance = without_sign(held((int64_t)distance + r->hollow / 2)) - r->hollow / 2;
    return distance;
}

int32_t kaleid_shape_distance(const kaleid_shape *s, const kaleid_placed *at, int32_t u, int32_t v)
{
    kaleid_ready ready;

    kaleid_shape_ready(&ready, s, at, 0);
    return kaleid_ready_distance(&ready, u, v);
}

uint32_t kaleid_cover(int32_t distance, int32_t edge, uint32_t solid)
{
    int64_t half = edge / 2, cover;

    if (edge <= 0)
        cover = distance < 0 ? 256 : 0;
    else if (distance <= -half)
        cover = 256;
    else if (distance >= half)
        cover = 0;
    else
        cover = (256 * (half - distance) * 2 + edge) / ((int64_t)edge * 2);
    return (uint32_t)(cover * (solid > 256 ? 256 : solid) >> 8);
}

uint32_t kaleid_shape_cover(const kaleid_shape *s, int32_t distance, int32_t edge)
{
    return kaleid_cover(distance, edge, s->solid);
}

uint32_t kaleid_rim_part(int32_t distance, int32_t depth)
{
    int64_t part;

    if (depth <= 0 || distance >= 0)
        return 256;
    if (distance <= -depth)
        return 0;
    part = 256 + kaleid_floor((int64_t)distance * 256 * 2 + depth, (int64_t)depth * 2);
    return part < 0 ? 0 : part > 256 ? 256 : (uint32_t)part;
}

void kaleid_shape_weights(kaleid_weights *w, const kaleid_shape *s, int32_t distance, uint32_t count)
{
    kaleid_weights_between(w, count, s->first, s->second, kaleid_rim_part(distance, kaleid_shape_depth(s)) * (s->how_far > 256 ? 256 : s->how_far) >> 8);
}

void kaleid_ready_weights(kaleid_weights *w, const kaleid_ready *r, int32_t distance, int32_t u, int32_t v, int32_t edge, uint32_t count)
{
    uint32_t part;

    if (r->bands || r->across) {
        /* How far along the shape the point is. */
        int64_t dx = (int64_t)u - r->x, dy = (int64_t)v - r->y;
        int32_t along = held(kaleid_down(held(dx) * (int64_t)r->cosine + held(dy) * (int64_t)r->sine + 0x20000000, 30));

        if (r->bands && r->contour) {
            /* Stripes that follow its edge: by how far inside it the
             * point is, its first colour at the edge, and each stripe
             * flat with a short blend into the next. */
            uint32_t wave = (uint32_t)((uint64_t)(distance < 0 ? -(int64_t)distance : 0) * r->stripe) >> 23;
            int32_t sharp = 128 + 4 * ((int32_t)(wave < 256 ? wave : 511 - wave) - 128);

            part = sharp < 0 ? 0 : sharp > 256 ? 256 : (uint32_t)sharp;
        } else if (r->bands) {
            /* Stripes across it: a wave that runs from one colour to the
             * other and back. */
            uint32_t wave = (uint32_t)((uint64_t)(int64_t)along * r->stripe) >> 23;

            part = wave < 256 ? wave : 511 - wave;
        } else {
            /* From one side of it to the other: its first colour at one
             * end of its size and its second at the other. */
            int64_t place = 128 + kaleid_floor((int64_t)along * 128, r->size ? r->size : 1);

            part = place < 0 ? 0 : place > 256 ? 256 : (uint32_t)place;
        }
    } else if (r->inset) {
        /* A smaller one inside it: its first colour as far in as the
         * inset, and its second from there. */
        part = kaleid_cover(held((int64_t)distance + r->inset), edge, 256);
    } else {
        part = kaleid_rim_part(distance, r->deep);
    }
    kaleid_weights_between(w, count, r->first, r->second, part * r->how_far >> 8);
    if (r->rim) {
        kaleid_weights rim;

        kaleid_weights_between(&rim, count, r->third, r->third, 0);
        /* The smaller one inside it has an outline as well, half on each
         * side of where it begins. */
        if (r->inset)
            kaleid_weights_mix(w, &rim, kaleid_cover(held((int64_t)without_sign(held((int64_t)distance + r->inset)) - r->rim / 2), edge, 256), count);
        kaleid_weights_mix(w, &rim, 256 - kaleid_cover(held((int64_t)distance + r->rim), edge, 256), count);
    }
}
