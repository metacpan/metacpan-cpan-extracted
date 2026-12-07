/* fold.h - exact points, walls, and the fold that sends every point to its
 * place in the cell between the mirrors.
 *
 * A length is a whole number of units, 120 to a pixel. Each arrangement
 * has a number N, a multiple of 4. Write z for the N-th root of unity at
 * 360 / N degrees. A point is a sum of whole numbers times the first
 * powers of z, as many as its least polynomial has for a degree. Every
 * point has exactly one such writing, so two points are the same exactly
 * when their whole numbers are the same. A step is 180 / N degrees. */
#ifndef KALEID_FOLD_H
#define KALEID_FOLD_H

#include "kaleid/kaleid.h"

#define KALEID_UNITS     120    /* to a pixel */
#define KALEID_RING_MOST 20     /* the most whole numbers a point has */
#define KALEID_WALLS_MOST 4

typedef struct { int32_t whole[KALEID_RING_MOST]; } kaleid_point;

/* What tools/ring-tables.pl writes for one N. */
typedef struct {
    unsigned n, rank;
    const int8_t *powers;       /* each of the n powers of z, rank whole numbers */
    const int32_t *sine_high;   /* the sine of m / n of a half turn, in two parts */
    const uint32_t *sine_low;
} kaleid_ring;

const kaleid_ring *kaleid_ring_of(unsigned n);

/* A wall: a line through an exact point at a whole number of steps from the
 * x axis, with an inside. The rest is worked out from those once, so that
 * an image and a side are each a pass over a point's whole numbers. */
typedef struct {
    kaleid_point through;
    unsigned steps;             /* 0 to 2N - 1 */
    int inside;                 /* the sign of the distance on the inside */
    int8_t turned[KALEID_RING_MOST][KALEID_RING_MOST];
    kaleid_point moved;
    int32_t high[KALEID_RING_MOST];
    uint32_t low[KALEID_RING_MOST];
    int64_t base_high, base_low;
    uint64_t base_size;         /* the whole numbers of `through`, without their signs, summed */
} kaleid_wall;

/* The kinds of arrangement. */
#define KALEID_ROSETTE     0
#define KALEID_RECTANGLE   1
#define KALEID_TRIANGLE_45 2
#define KALEID_TRIANGLE_60 3
#define KALEID_TRIANGLE_30 4
#define KALEID_KINDS       5

typedef struct {
    int kind;
    const kaleid_ring *ring;
    unsigned walls;
    kaleid_wall wall[KALEID_WALLS_MOST];
    unsigned corners;
    kaleid_point corner[KALEID_WALLS_MOST];
    unsigned along;             /* the direction of the first wall, in steps */
    uint32_t length;            /* of the cell, in units */
    uint32_t reach;             /* the shortest way across the cell, in units */
    uint32_t most;              /* the most images a fold may take */
    unsigned cut;               /* how many bits of the wide sines are not used */
    int32_t along_high[KALEID_RING_MOST], across_high[KALEID_RING_MOST];
    int64_t along_base, across_base;
    /* How far the cell reaches along its first wall and across it, in
     * lengths of the cell, 16.16: what a scene is laid out in. */
    int32_t box_along, box_across;
    /* For a rosette, the tangent of the angle between its mirrors, 16.16. */
    int32_t tangent;
    /* What it was made from, for a caller to say. */
    uint32_t copies, turn, wide, high, placed;
} kaleid_arrangement;

/* How far a rosette's cell reaches, in half sides of the frame: from the
 * middle to a corner, the root of two, in 16.16. */
#define KALEID_ROSETTE_LONG 92682

/* Two mirrors at 180 / n degrees, n from 2 to 12, turned by a whole number
 * of steps. Its N is the least common multiple of 4 and n. */
int kaleid_rosette(kaleid_arrangement *a, uint32_t n, uint32_t turn);

/* The four chambers. Lengths are in units. A chamber is turned by an even
 * number of steps and placed with one of its corners at the middle of the
 * frame. A length that is not allowed, an odd turn and a corner it has
 * not got are refused. */
int kaleid_rectangle(kaleid_arrangement *a, uint32_t wide, uint32_t high, uint32_t turn, unsigned corner);
int kaleid_triangle_45(kaleid_arrangement *a, uint32_t length, uint32_t turn, unsigned corner);
int kaleid_triangle_60(kaleid_arrangement *a, uint32_t length, uint32_t turn, unsigned corner);
int kaleid_triangle_30(kaleid_arrangement *a, uint32_t length, uint32_t turn, unsigned corner);

/* The lengths a chamber may have: a multiple of one pixel for the
 * rectangle and the 45-45-90 triangle, of three for the other two, and
 * never under six pixels. This is the allowed length nearest to upper /
 * lower of a frame's side. */
#define KALEID_LENGTH_LEAST (6 * KALEID_UNITS)
uint32_t kaleid_length_step(int kind);
uint32_t kaleid_length_near(int kind, uint32_t side, uint32_t upper, uint32_t lower);

/* An arrangement made ready for a frame of a side: for a rosette the
 * length of its cell is half the side, and for every kind the bound on
 * the images of a fold comes from the frame and the cell. */
int kaleid_arrangement_sized(kaleid_arrangement *a, uint32_t side);
/* The same for a frame that is wide by high. Lengths are measured against
 * its shorter side: the cell of a rosette is half of it long, and its
 * shapes are laid out as far as the frame's corner. */
int kaleid_arrangement_framed(kaleid_arrangement *a, uint32_t wide, uint32_t high);

/* The centre of the pixel i from the left and j from the top of a square
 * frame, and of a frame that is wide by high. The middle of the frame is
 * where the mirrors are placed. */
void kaleid_point_of_pixel(kaleid_point *p, const kaleid_arrangement *a, uint32_t side, uint32_t i, uint32_t j);
void kaleid_point_of_place(kaleid_point *p, const kaleid_arrangement *a, uint32_t wide, uint32_t high, uint32_t i, uint32_t j);
/* The image of a point in a wall. Exact. */
void kaleid_image(kaleid_point *out, const kaleid_arrangement *a, unsigned wall, const kaleid_point *p);
/* Which side of a wall a point is on: 1 inside, -1 outside, 0 on it. The
 * engine never guesses: where it cannot tell, the answer is KALEID_E_FOLD. */
int  kaleid_side(int *side, const kaleid_arrangement *a, unsigned wall, const kaleid_point *p);
/* The fold: while the point is outside a wall it is replaced by its image
 * in the lowest-numbered wall it is outside. images is how many were taken. */
int  kaleid_fold(kaleid_point *p, const kaleid_arrangement *a, uint32_t *images);
/* A folded point as the drawing takes it: along the first wall from the
 * cell's first corner, and across it, in lengths of the cell, 16.16. */
void kaleid_cell_point(int32_t *u, int32_t *v, const kaleid_arrangement *a, const kaleid_point *folded);

/* A point times z to the k, and whether two points are one. */
void kaleid_point_turned(kaleid_point *out, const kaleid_ring *ring, const kaleid_point *p, unsigned k);
void kaleid_point_conjugate(kaleid_point *out, const kaleid_ring *ring, const kaleid_point *p);
int  kaleid_point_same(const kaleid_ring *ring, const kaleid_point *a, const kaleid_point *b);

/* For the tests: how many bits of the wide sines an arrangement made from
 * here on uses, 60 where it is not said, and a wall moved by whole units
 * along the x axis. */
void kaleid_set_sine_bits(unsigned bits);
void kaleid_wall_moved(kaleid_arrangement *a, unsigned wall, int32_t by);
/* The largest whole number any point has had, and the nearest a point has
 * come to a wall without being on it, as a part of 2 to the 60th of a
 * unit in two parts, since they were last asked. Counted only where the
 * engine was built with KALEID_MEASURE. */
int  kaleid_fold_measured(int64_t *largest, int64_t *nearest_high, int64_t *nearest_low);

#endif
