#include "kaleid/solid.h"
#include "kaleid/space.h"
#include "kaleid/fixed.h"

#include <string.h>

/* Over any distance a ray can be from a solid. */
#define NOWHERE (INT64_C(1) << 62)
/* The furthest a middle is taken to be from where a ray begins, and the
 * largest a radius is taken to be. */
#define HELD_TO (INT64_C(1) << 21)

/* One number of 2.30 times another, in 2.30. */
static int32_t times(int32_t a, int32_t b)
{
    return (int32_t)kaleid_near((int64_t)a * b, KALEID_SINE_ONE);
}

void kaleid_solid_ready(kaleid_solid *out, const kaleid_body *body, const int32_t at[3], uint32_t turn, uint32_t lean, uint32_t roll)
{
    static const kaleid_placed still = { 0, 0, 0, 0 };
    int32_t turn_cos = kaleid_cos(turn), turn_sin = kaleid_sin(turn), lean_cos = kaleid_cos(lean), lean_sin = kaleid_sin(lean);
    int32_t roll_cos = kaleid_cos(roll), roll_sin = kaleid_sin(roll), first[3], second[3];
    int64_t flat_reach;
    int k;

    memset(out, 0, sizeof *out);
    out->making = body->making;
    out->colour = body->colour;
    for (k = 0; k < 3; k++)
        out->at[k] = at[k];
    /* Its axis leans from straight up toward where turn points. Across
     * it are two ways square to it and to each other, and its first two
     * ways are those two rolled about the axis. */
    out->own[2][0] = times(lean_sin, turn_cos);
    out->own[2][1] = times(lean_sin, turn_sin);
    out->own[2][2] = lean_cos;
    first[0]  = times(lean_cos, turn_cos);
    first[1]  = times(lean_cos, turn_sin);
    first[2]  = -lean_sin;
    second[0] = -turn_sin;
    second[1] = turn_cos;
    second[2] = 0;
    for (k = 0; k < 3; k++) {
        out->own[0][k] = times(first[k], roll_cos) + times(second[k], roll_sin);
        out->own[1][k] = times(second[k], roll_cos) - times(first[k], roll_sin);
    }
    if (body->making == KALEID_BALL) {
        out->reach = body->size > 0 ? body->size : 0;
        return;
    }
    /* The flat shape, at the middle of its own plane and not turned in
     * it, and how far it reaches from there. */
    kaleid_shape_ready(&out->flat, &body->flat, &still, 0);
    flat_reach = (int64_t)kaleid_root((uint64_t)out->flat.beyond) + 1;
    out->thick = body->thick > 0 ? body->thick : 0;
    out->round = body->round > 0 ? body->round : 0;
    if (body->making == KALEID_SLAB)
        flat_reach = (int64_t)kaleid_length(flat_reach, out->thick) + 1;
    else
        flat_reach += out->round;
    out->reach = flat_reach > 0x3FFFFFFF ? 0x3FFFFFFF : (int32_t)flat_reach;
}

int32_t kaleid_solid_distance(const kaleid_solid *s, const int32_t at[3])
{
    int64_t off[3], mine[3];
    int32_t flat, past;
    int k;

    for (k = 0; k < 3; k++)
        off[k] = (int64_t)at[k] - s->at[k];
    if (s->making == KALEID_BALL)
        return kaleid_length(kaleid_length(off[0], off[1]), off[2]) - s->reach;
    /* The place as the solid sees it: along each of its own three ways. */
    for (k = 0; k < 3; k++)
        mine[k] = kaleid_near(off[0] * s->own[k][0] + off[1] * s->own[k][1] + off[2] * s->own[k][2], KALEID_SINE_ONE);
    for (k = 0; k < 3; k++)
        mine[k] = mine[k] > 0x3FFFFFFF ? 0x3FFFFFFF : mine[k] < -0x3FFFFFFF ? -0x3FFFFFFF : mine[k];
    if (s->making == KALEID_TURNED)
        /* The flat shape, at how far from the axis and how far along it. */
        return kaleid_ready_distance(&s->flat, kaleid_length(mine[0], mine[1]) - s->round, (int32_t)mine[2]);
    /* A slab: outside the flat shape, past a face, or both. Past both it
     * is as far as the corner where they meet. */
    flat = kaleid_ready_distance(&s->flat, (int32_t)mine[0], (int32_t)mine[1]);
    past = (int32_t)(mine[2] < 0 ? -mine[2] : mine[2]) - s->thick;
    if (flat > 0 && past > 0)
        return kaleid_length(flat, past);
    return flat > past ? flat : past;
}

/* A ray and a ball: how far along the ray the ball's middle is nearest,
 * half of how much of the ray is inside the ball, and how far the ray
 * passes from the ball where it misses it, where by is given. All in 256ths of a place's
 * own smallest part. Answers whether the ray goes through the ball. */
static int through(const int32_t middle[3], int64_t radius, const int32_t from[3], const int32_t way[3], int64_t *along, int64_t *half, int64_t *by)
{
    int64_t off, whole = 0, aside, inside;
    int k;

    /* A middle or a radius of more than 32 lengths of the cell is held to
     * that: no room is so large, and the sums below then stay whole. */
    if (radius > HELD_TO)
        radius = HELD_TO;
    *along = 0;
    for (k = 0; k < 3; k++) {
        off     = (int64_t)middle[k] - from[k];
        off     = (off > HELD_TO ? HELD_TO : off < -HELD_TO ? -HELD_TO : off) * 256;
        *along += off * way[k];
        whole  += off * off;
    }
    *along = kaleid_near(*along, KALEID_SINE_ONE);
    aside  = whole - *along * *along;
    if (aside < 0)
        aside = 0;
    radius *= 256;
    inside  = radius * radius - aside;
    if (inside < 0) {
        /* How far it passes by is a root, and is worked out only where it
         * is asked for. */
        *half = 0;
        if (by)
            *by = (int64_t)kaleid_root((uint64_t)aside) - radius;
        return 0;
    }
    *half = (int64_t)kaleid_root((uint64_t)inside);
    return 1;
}

int kaleid_solid_met(const kaleid_solid *s, const int32_t from[3], const int32_t way[3], int64_t within, int32_t margin, int32_t fine,
                     int64_t *how_far, int64_t *nearest, int64_t *nearest_far)
{
    int64_t along, half, by, at, ends, least = NOWHERE, least_far = 0;
    int32_t place[3], distance;
    int step, k;

    *nearest = NOWHERE;
    *nearest_far = 0;
    if (s->making == KALEID_BALL) {
        if (!through(s->at, s->reach, from, way, &along, &half, &by)) {
            /* It passes the ball by: so near, and there. */
            *nearest     = kaleid_near(by, 256);
            *nearest_far = kaleid_near(along, 256);
            return 0;
        }
        /* It is met where the ray goes into it, or where the ray begins
         * if that is already inside it. */
        /* How far a ray may go can be further than 256 times it can be said. */
        if (along + half <= 0 || along - half > (within > INT64_MAX / 256 ? INT64_MAX : within * 256))
            return 0;
        *how_far = along - half < 0 ? 0 : kaleid_near(along - half, 256);
        return 1;
    }
    /* Any other solid is inside its ball. A ray that passes the ball by
     * further than the margin comes no nearer the solid than that. */
    if (!through(s->at, (int64_t)s->reach + (margin > 0 ? margin : 0), from, way, &along, &half, NULL))
        return 0;
    at   = kaleid_near(along - half, 256);
    ends = kaleid_near(along + half, 256);
    if (at < 0)
        at = 0;
    if (ends > within)
        ends = within;
    /* Stepped toward by its own distance, which is never more than the
     * truth, so no step passes through it. */
    for (step = 0; step < KALEID_STEPS_MOST && at <= ends; step++) {
        for (k = 0; k < 3; k++)
            place[k] = (int32_t)(from[k] + kaleid_near((int64_t)way[k] * at, KALEID_SINE_ONE));
        distance = kaleid_solid_distance(s, place);
        if (distance <= fine) {
            *how_far = at;
            return 1;
        }
        if (distance < least) {
            least     = distance;
            least_far = at;
        }
        at += distance;
    }
    /* Missed. How near it came is said where that is within the margin. */
    if (least <= margin) {
        *nearest     = least;
        *nearest_far = least_far;
    }
    return 0;
}

/* How far apart the places are that the way a surface faces is worked out
 * from. */
#define FACING_STEP 96

/* Whether a place on a slab is on one of its two faces, and not on its
 * side: where it is, the way it faces is the slab's third way or the
 * opposite, said in whole numbers. */
static int on_face(const kaleid_solid *s, const int32_t at[3], int64_t out[3])
{
    int64_t off[3], mine[3];
    int k;

    for (k = 0; k < 3; k++)
        off[k] = (int64_t)at[k] - s->at[k];
    for (k = 0; k < 3; k++) {
        mine[k] = kaleid_near(off[0] * s->own[k][0] + off[1] * s->own[k][1] + off[2] * s->own[k][2], KALEID_SINE_ONE);
        mine[k] = mine[k] > 0x3FFFFFFF ? 0x3FFFFFFF : mine[k] < -0x3FFFFFFF ? -0x3FFFFFFF : mine[k];
    }
    /* Nearer a face than the side by more than the places are apart. */
    if ((mine[2] < 0 ? -mine[2] : mine[2]) - s->thick <= (int64_t)kaleid_ready_distance(&s->flat, (int32_t)mine[0], (int32_t)mine[1]) + FACING_STEP)
        return 0;
    for (k = 0; k < 3; k++)
        out[k] = kaleid_near(mine[2] < 0 ? -(int64_t)s->own[2][k] : s->own[2][k], 4096);
    return 1;
}

void kaleid_solid_faces(int32_t facing[3], const kaleid_solid *s, const int32_t at[3])
{
    /* Four places round it, at the corners of a tetrahedron: the surface
     * faces the way the distance grows. For a ball that is straight out
     * from its middle. */
    static const int corner[4][3] = { { 1, -1, -1 }, { -1, -1, 1 }, { -1, 1, -1 }, { 1, 1, 1 } };
    int64_t out[3] = { 0, 0, 0 }, far_out;
    uint64_t sum = 0;
    int32_t place[3];
    int c, k;

    if (s->making == KALEID_BALL) {
        /* A place on a ball is no further from its middle than a room
         * is across: one that is, is held to that. */
        for (k = 0; k < 3; k++) {
            out[k] = (int64_t)at[k] - s->at[k];
            out[k] = out[k] > 262144 ? 262144 : out[k] < -262144 ? -262144 : out[k];
        }
    } else if (s->making == KALEID_SLAB && on_face(s, at, out)) {
        /* On a face of a slab it faces straight along the slab's third
         * way, one way or the other. */
    } else {
        for (c = 0; c < 4; c++) {
            int32_t distance;

            for (k = 0; k < 3; k++) {
                int64_t round = (int64_t)at[k] + corner[c][k] * FACING_STEP;

                place[k] = round > INT32_MAX ? INT32_MAX : round < INT32_MIN ? INT32_MIN : (int32_t)round;
            }
            distance = kaleid_solid_distance(s, place);
            for (k = 0; k < 3; k++)
                out[k] += (int64_t)corner[c][k] * distance;
        }
    }
    /* Brought to length one. The numbers are small, so they are made
     * 4,096 times as large first, and the root loses nothing that shows. */
    for (k = 0; k < 3; k++) {
        out[k] *= 4096;
        sum    += (uint64_t)(out[k] * out[k]);
    }
    far_out = (int64_t)kaleid_root(sum);
    for (k = 0; k < 3; k++)
        facing[k] = far_out ? (int32_t)kaleid_near(out[k] * KALEID_SINE_ONE, far_out) : 0;
}
