/* space.h - a place and a way in space, a ray, and a mirror that is exact.
 *
 * A room is given coordinates in which the image of a point in any of its
 * mirrors is made of swaps, changes of sign and whole shifts alone. Those
 * are exact on fixed point numbers, so a ray and its image in a mirror are
 * held exactly however many mirrors lie between.
 *
 * A place is 16.16, as a length is. A way is whole numbers in any one
 * scale. Nothing here rounds but kaleid_near, and that rounds the same
 * way either side of nought. */
#ifndef KALEID_SPACE_H
#define KALEID_SPACE_H

#include "kaleid/kaleid.h"

/* Three coordinates for a room on the cube's own, and four for one whose
 * plane is held as three numbers that sum to nought with a height beside. */
#define KALEID_DIMS_MOST 4
/* The furthest a coordinate of an eye or of a way may be from nought, so
 * that two fractions made of them are compared in 64 bits. */
#define KALEID_EYE_MOST  (1 << 24)
#define KALEID_WAY_MOST  (1 << 27)

typedef struct { int32_t at[KALEID_DIMS_MOST]; } kaleid_vec;
typedef struct { kaleid_vec eye, way; } kaleid_ray;

/* A mirror: the plane where across . v is at. Its inside is where that is
 * no less than at. over is across . across, which is 1, 2 or 6. */
typedef struct {
    int32_t across[KALEID_DIMS_MOST];
    int32_t at;
    int32_t over;
} kaleid_mirror;

/* a over b for b over nought, to the nearest, a half going away from
 * nought: the answer for -a is the answer for a with its sign changed. */
static inline int64_t kaleid_near(int64_t a, int64_t b)
{
    return a >= 0 ? (a + b / 2) / b : -((-a + b / 2) / b);
}
/* How far inside a mirror a place is, times the length of across: nought
 * on it and under nought outside it. */
int64_t  kaleid_mirror_side(const kaleid_mirror *m, const kaleid_vec *v, unsigned dims);
/* The image of a ray in a mirror: of its eye, and of its way, which no
 * shift moves. Exact. */
void     kaleid_ray_image(kaleid_ray *ray, const kaleid_mirror *m, unsigned dims);
/* Whether a ray is heading out through a mirror's plane, and where along
 * it as upper over lower, lower over nought: the place is the eye and the
 * way times that. */
int      kaleid_ray_meets(const kaleid_ray *ray, const kaleid_mirror *m, unsigned dims, int64_t *upper, int64_t *lower);
/* Which of some mirrors a ray meets first, and where: the lowest numbered
 * of those it meets at one place. -1 where it meets none. Decided by
 * comparing fractions, with nothing rounded. */
int      kaleid_first_of(const kaleid_ray *ray, const kaleid_mirror *mirrors, unsigned count, unsigned dims, int64_t *upper, int64_t *lower);
/* How long a way is, in its own scale, rounded down. */
uint32_t kaleid_way_long(const kaleid_vec *way, unsigned dims);

/* An eye: where it is, the three ways it faces, each of length one in
 * 2.30, and how long its lens is in sides of the frame, 16.16. */
typedef struct {
    int32_t at[3];
    int32_t ahead[3], right[3], up[3];
    int32_t lens;
} kaleid_eye;

/* An eye at a place that looks toward another, upright. KALEID_E_ARGUMENT
 * where the two are one place, or one is straight above the other. */
int      kaleid_eye_looking(kaleid_eye *eye, const int32_t at[3], const int32_t toward[3], int32_t lens);
/* The way from the eye through the middle of pixel i from the left and j
 * from the top of a frame that is wide by high, as whole numbers. */
void     kaleid_eye_way(int32_t way[3], const kaleid_eye *eye, uint32_t wide, uint32_t high, uint32_t i, uint32_t j);

#endif
