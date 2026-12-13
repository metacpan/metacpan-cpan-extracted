/* solid.h - a solid: a ball, or one of the flat shapes given thickness or
 * turned about an axis. Each is a distance in space: how far a place is
 * from its surface, under nought inside it.
 *
 * Places are in lengths of the cell, 16.16. A way of length one is 2.30. */
#ifndef KALEID_SOLID_H
#define KALEID_SOLID_H

#include "kaleid/kaleid.h"
#include "kaleid/shape.h"

#define KALEID_BALL    0    /* how far from its middle, less its radius */
#define KALEID_SLAB    1    /* a flat shape, so thick each way from its own plane */
#define KALEID_TURNED  2    /* a flat shape turned about an axis in its own plane */
#define KALEID_MAKINGS 3
/* The most solids a room holds. */
#define KALEID_SOLIDS_MOST 32
/* The most steps a ray takes toward one solid before it is said to have
 * missed it. */
#define KALEID_STEPS_MOST  64

/* A solid as a seed chose it. size is a ball's radius. For the other two
 * the flat shape says the sizes, thick is half a slab's thickness, and
 * round is how far from the axis the middle of a turned shape is. */
typedef struct {
    int      making;
    kaleid_shape flat;
    int32_t  size, thick, round;
    unsigned colour;
} kaleid_body;

/* A solid as it stands at one frame: where its middle is, the three ways
 * of its own that it is turned to, each of length one, the flat shape made
 * ready, and the radius of the ball that bounds it. A slab's flat shape
 * lies across its first two ways and is thick along its third. A turned
 * solid's axis is its third. */
typedef struct {
    int      making;
    int32_t  at[3];
    int32_t  reach;
    unsigned colour;
    int32_t  own[3][3];
    kaleid_ready flat;
    int32_t  thick, round;
} kaleid_solid;

/* A solid stood at a place and turned: its axis leans so far from
 * straight up toward the way `turn` points, and it is rolled about its
 * axis. Each of the three is a part of a turn. */
void    kaleid_solid_ready(kaleid_solid *out, const kaleid_body *body, const int32_t at[3], uint32_t turn, uint32_t lean, uint32_t roll);
/* How far a place is from a solid's surface. Never more than it truly is. */
int32_t kaleid_solid_distance(const kaleid_solid *s, const int32_t at[3]);
/* Where a ray meets a solid, within so far of where it begins. The ray is
 * a place and a way of length one. Answers 1 where it meets it, with how
 * far along. Where it passes within `margin` of it and misses, nearest is
 * the least it comes to it and nearest_far where along the ray that is,
 * and where it passes no nearer than that nearest is a number over any
 * distance. fine is how near counts as met.
 *
 * A ball is met where a root says. Any other solid is stepped toward by
 * its own distance, inside the ball that bounds it. Distances to a ball
 * are worked out with eight bits below a place's own, from a beginning
 * that is near the solid, so that a ball an eye is far from is as round
 * as one it is near. */
int     kaleid_solid_met(const kaleid_solid *s, const int32_t from[3], const int32_t way[3], int64_t within, int32_t margin, int32_t fine,
                         int64_t *how_far, int64_t *nearest, int64_t *nearest_far);
/* Which way a solid's surface faces at a place on it, of length one. */
void    kaleid_solid_faces(int32_t facing[3], const kaleid_solid *s, const int32_t at[3]);

#endif
