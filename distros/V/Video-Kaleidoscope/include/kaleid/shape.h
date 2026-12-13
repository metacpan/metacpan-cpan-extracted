/* shape.h - thirteen kinds of shape, each a distance: how far a point of the
 * cell is from the shape's edge, under nought inside it.
 *
 * Everything is in lengths of the cell, 16.16 fixed point. */
#ifndef KALEID_SHAPE_H
#define KALEID_SHAPE_H

#include "kaleid/kaleid.h"
#include "kaleid/colour.h"

#define KALEID_DISC    0    /* how far from its middle, less its radius */
#define KALEID_RING    1    /* how far from a circle, less half its width */
#define KALEID_BAR     2    /* how far from a line of a length, less half its width */
#define KALEID_POLYGON 3    /* of 3 to 8 equal sides */
#define KALEID_PETAL    4   /* what two equal discs share */
#define KALEID_CRESCENT 5   /* a disc with a smaller disc bitten out of its side */
#define KALEID_CROSS    6   /* two bars across each other */
#define KALEID_STAR     7   /* of 3 to 8 points */
#define KALEID_FLOWER   8   /* a disc with 3 to 8 round lobes on its edge */
#define KALEID_RHOMBUS  9   /* four equal sides, longer one way than the other */
#define KALEID_DROP     10  /* a disc drawn out to a point */
#define KALEID_ARC      11  /* a part of a ring, with round ends */
#define KALEID_PIE      12  /* a part of a disc, cut from its middle */
#define KALEID_SHAPES   13

/* What a shape's first colour runs to. */
#define KALEID_TO_SECOND 0
#define KALEID_TO_LIGHT  1
#define KALEID_TO_INK    2

/* size is a disc's radius, a ring's, half a bar's length, a polygon's from
 * its middle to a corner, and the radius of each of a petal's two discs.
 * other is a ring's width, a bar's width, and how far each of a petal's
 * discs is from its middle. A crescent's size is its radius and its other
 * the radius of what is bitten out. A cross's are those of its two bars.
 * A star's size is from its middle to a point and its other to where two
 * points meet. A flower's size is from its middle to the end of a lobe,
 * and its other the radius of a lobe. A star has as many points and a
 * flower as many lobes as `sides` says. A rhombus's size is half its
 * length and its other half its width. A drop's size is the radius of its
 * disc, and its other how far its point is from the disc's middle. An
 * arc's size is its radius and its other its width, and it reaches a 24th
 * of a turn each way for each of its `sides`. A pie's size is its radius,
 * and its other over its size is the part of a half turn it opens each
 * way from its middle line. */
typedef struct {
    int      kind;
    int32_t  size, other;
    uint32_t sides;
    unsigned first, second;     /* its two colours, by their numbers */
    unsigned third;             /* the colour of its rim, which is ink: light is the next */
    uint32_t to;                /* what its first colour runs to: its second, light or ink */
    uint32_t solid;             /* how much of what is under it it hides, of 256 */
    int32_t  rim;               /* how wide its rim is, and 0 for none */
    uint32_t bands;             /* how many stripes cross it, and 0 for none */
    uint32_t contour;           /* whether its stripes follow its edge, and do not cross it */
    int32_t  inset;             /* how far inside its edge a smaller one of its second colour begins, as a part of its depth, and 0 for none */
    int32_t  hollow;            /* how wide a band of it is drawn along its edge, and 0 for all of it */
    uint32_t across;            /* whether its two colours run from side to side, and not from middle to edge */
    uint32_t how_far;           /* how much of its second colour it reaches, of 256 */
} kaleid_shape;

/* Where a shape is at one frame, how it is turned, and how swollen it is:
 * its sizes are multiplied by one and swell. */
typedef struct { int32_t x, y; uint32_t turn; int32_t swell; } kaleid_placed;

/* A shape made ready for one frame, so that a distance is a few
 * multiplications. */
typedef struct {
    int      kind;
    int32_t  x, y, cosine, sine;
    int32_t  size, other, tip, half, depth;
    uint32_t sides;
    int32_t  normal[8][2];
    /* The way an edge runs and how long it is: a star's from a point to
     * where two meet, and a rhombus's from an end to a side. For a drop,
     * an arc and a pie, the way its slant or its end lies. */
    int32_t  edge_x, edge_y, edge_long;
    int32_t  end_x, end_y;      /* where an arc ends */
    uint32_t contour;
    int32_t  inset;             /* how far inside its edge its second colour begins */
    int32_t  hollow, deep;      /* deep is how far inside its first colour is whole */
    uint32_t across, how_far;
    int64_t  beyond;            /* the square of how far from its middle it reaches */
    unsigned first, second, third;
    uint32_t solid;
    int32_t  rim;
    uint32_t bands, stripe;     /* stripe is how fast the stripes turn along the shape */
} kaleid_ready;

void     kaleid_shape_ready(kaleid_ready *ready, const kaleid_shape *s, const kaleid_placed *at, int32_t edge);
/* Whether a point is so far from a shape that it covers none of it. */
static inline int kaleid_ready_beyond(const kaleid_ready *r, int32_t u, int32_t v)
{
    int64_t dx = (int64_t)u - r->x, dy = (int64_t)v - r->y;
    /* Each way is under 2 to the 32nd, so its square is whole in 64 bits
     * without a sign. The two are never summed, which could pass 64 bits:
     * one is held to the reach and the other to what the first leaves. */
    uint64_t across = (uint64_t)(dx < 0 ? -dx : dx), up = (uint64_t)(dy < 0 ? -dy : dy);
    uint64_t reach = (uint64_t)r->beyond;

    across *= across;
    up *= up;
    return across > reach || up > reach - across;
}
int32_t  kaleid_ready_distance(const kaleid_ready *ready, int32_t u, int32_t v);
int32_t  kaleid_shape_distance(const kaleid_shape *s, const kaleid_placed *at, int32_t u, int32_t v);
/* How much of a pixel a shape covers, 0 to 256, from its distance and the
 * soft edge: all of it where the distance is under minus half the edge,
 * none where it is over half, and a straight line between, rounded half
 * up. Then times how solid the shape is, over 256, rounded down. */
uint32_t kaleid_cover(int32_t distance, int32_t edge, uint32_t solid);
uint32_t kaleid_shape_cover(const kaleid_shape *s, int32_t distance, int32_t edge);
/* A shape's own colour at a point: all of its first colour at its middle
 * and all of its second at its rim. depth is how far inside its middle is. */
uint32_t kaleid_rim_part(int32_t distance, int32_t depth);
void     kaleid_shape_weights(kaleid_weights *w, const kaleid_shape *s, int32_t distance, uint32_t count);
/* All of a shape's own colour at a point, of a shape made ready: its two
 * colours blended from its middle to its rim, or in stripes across it
 * where it has them, and then its rim's colour where the point is within
 * the rim's width of its edge. */
void     kaleid_ready_weights(kaleid_weights *w, const kaleid_ready *ready, int32_t distance, int32_t u, int32_t v, int32_t edge, uint32_t count);
int32_t  kaleid_shape_depth(const kaleid_shape *s);
/* The length of (x, y), in 16.16, held to what 32 bits hold. */
int32_t  kaleid_length(int64_t x, int64_t y);

#endif
