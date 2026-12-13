/* room.h - a room of mirrors, and a ray followed through it.
 *
 * A ray is followed from the eye. Where it meets a mirror it is replaced
 * by its image in that mirror, so the solids of the room never move: only
 * the ray does. The first solid it meets ends it. */
#ifndef KALEID_ROOM_H
#define KALEID_ROOM_H

#include "kaleid/kaleid.h"
#include "kaleid/space.h"
#include "kaleid/solid.h"

#define KALEID_MIRRORS_MOST 8
#define KALEID_CORNERS_MOST 8
/* The rooms. A box and three prisms and three tetrahedra fill space by
 * their own images: a ray in one always meets a mirror. A jewel is three
 * mirrors through one point, and a rosette two upright mirrors through
 * one line, with a mirror floor or without: a ray leaves each. */
#define KALEID_ROOM_BOX             0
#define KALEID_ROOM_PRISM_45        1   /* a 45-45-90 triangle with a floor and a ceiling */
#define KALEID_ROOM_TETRAHEDRON_1   2   /* a >= x >= y >= z >= 0 */
#define KALEID_ROOM_TETRAHEDRON_2   3   /* x >= y >= z >= 0 and x + y <= a */
#define KALEID_ROOM_TETRAHEDRON_3   4   /* x >= y >= |z| and x + y <= a */
#define KALEID_ROOM_JEWEL_4         5   /* the mirrors of a tetrahedron: 24 images */
#define KALEID_ROOM_JEWEL_8         6   /* the mirrors of an octahedron: 48 images */
#define KALEID_ROOM_PRISM_60        7   /* a 60-60-60 triangle with a floor and a ceiling */
#define KALEID_ROOM_PRISM_30        8   /* a 30-60-90 triangle with a floor and a ceiling */
#define KALEID_ROOM_JEWEL_20        9   /* the mirrors of an icosahedron: 120 images */
#define KALEID_ROOM_ROSETTE         10  /* two upright mirrors at half a turn over n: 2n images */
#define KALEID_ROOM_ROSETTE_FLOOR   11  /* the same on a mirror floor: 4n images */
#define KALEID_ROOMS                12
/* The most images of its cell a room of mirrors through one point or one
 * line has, and the most planes those mirrors lie in. */
#define KALEID_TURNS_MOST   120
#define KALEID_PLANES_MOST  15
/* The most mirrors a ray is followed through. */
#define KALEID_DEPTH_MOST   32

typedef struct {
    int      kind;
    unsigned dims, mirrors;
    kaleid_mirror mirror[KALEID_MIRRORS_MOST];
    int32_t  wide, deep, high;      /* a box's three sizes, or a length and a height */
    /* Whether its mirrors close it. The corners of its cell, which for a
     * jewel are where its three edges are one length from its middle. */
    int      closed;
    unsigned corners;
    int32_t  corner[KALEID_CORNERS_MOST][3];
    /* A rosette's n. */
    uint32_t copies;
    /* A room whose mirrors pass through one point or one line, at angles
     * that are not those of a cube, is kept another way: every image of
     * its cell, each as the turn that brings a place in that image to
     * its place in the cell (2.30), every plane a mirror lies in as the
     * way across it, and for each image and each mirror of the cell the
     * image beyond that mirror, the plane it lies in there, and whether
     * the inside is where the plane's way across points. lies is the
     * way across each mirror of the cell itself. One more of each is
     * kept than there can be. */
    unsigned turns, planes;
    int32_t  lies[3][3];
    int32_t  plane[KALEID_PLANES_MOST + 1][3];
    int32_t  turn[KALEID_TURNS_MOST + 1][3][3];
    uint8_t  next[3][KALEID_TURNS_MOST + 1];
    uint8_t  wall[3][KALEID_TURNS_MOST + 1];
    int8_t   toward[3][KALEID_TURNS_MOST + 1];
} kaleid_room;

/* The largest a room is along any one way, so that an eye's image behind
 * as many mirrors as a ray may pass is still no further from nought than
 * an eye may be. */
#define KALEID_ROOM_MOST    (4 * 65536)

/* A box of six mirrors: from nought to wide, to deep and to high, each a
 * length over nought and no more than a room may be. */
int kaleid_room_box(kaleid_room *room, int32_t wide, int32_t deep, int32_t high);

/* Any room but a rosette by its kind: a length, and for a prism a height.
 * A box made this way is a cube. KALEID_E_ARGUMENT for a kind there is
 * none of, or a size that is not over nought or is more than a room may
 * be. */
int kaleid_room_made(kaleid_room *room, int kind, int32_t length, int32_t high);
/* A rosette in space: two upright mirrors through one line at half a turn
 * over copies, which is from 2 to 12, with a mirror floor or without. Its
 * cell is as long out from the line as length, and as high as high. */
int kaleid_room_rosette(kaleid_room *room, uint32_t copies, int floor, int32_t length, int32_t high);
const char *kaleid_room_name(int kind);
/* A place in a room's cell: its corners, each by its share, the shares
 * being parts of 65,536 that sum to it. */
void kaleid_room_place(int32_t at[3], const kaleid_room *room, const uint32_t share[KALEID_CORNERS_MOST]);

/* How a ray ended. */
#define KALEID_MET_SOLID 0
#define KALEID_MET_DEPTH 1      /* it passed as many mirrors as it may */
#define KALEID_MET_LEFT  2      /* it left a room that does not close */

/* What a ray met: which solid, how far along the ray, how many mirrors it
 * passed on the way, where in the cell, and which way the surface faces
 * there. nearest is the least it came to a solid it passed before that,
 * and nearest_far how far along the ray that was: 2 to the 62nd where it
 * passed none. */
typedef struct {
    int      ended;
    int      solid;
    int64_t  how_far;
    uint32_t mirrors;
    int32_t  at[3], facing[3];
    int32_t  way[3];                /* the way the ray was going there, of length one */
    int64_t  nearest, nearest_far;
    uint32_t nearest_mirrors;
} kaleid_met;

#define KALEID_FAR_OFF (INT64_C(1) << 62)

/* A ray from a place inside the room's cell along a way, as the room
 * holds them. KALEID_E_ARGUMENT for a way of no length, or a place or a
 * way further from nought than it may be. */
int kaleid_room_ray(kaleid_ray *ray, const kaleid_room *room, const int32_t at[3], const int32_t way[3]);
/* A ray brought into the room's cell: while its eye is outside a mirror,
 * the ray is replaced by its image in the lowest numbered mirror it is
 * outside. images is how many were taken. KALEID_E_FOLD where it is not
 * inside after as many images as a ray may take. */
#define KALEID_IMAGES_MOST 64
int kaleid_room_within(const kaleid_room *room, kaleid_ray *ray, uint32_t *images);
/* How a ray is followed: through no more than so many mirrors in a room
 * that closes, and until it leaves in one that does not, noting
 * what it passes within an outline's width of, an outline being so wide
 * at a distance of one, with a pixel so wide at a distance of one
 * (16.16), which says how near a solid counts as met. */
typedef struct {
    uint32_t depth;
    int32_t  outline;
    int32_t  grain;
} kaleid_sight;

/* What is seen from a place along a way: a ray made of the two, brought
 * into the cell and followed. Where in is not under nought it is a mirror
 * of the room, and it is the ray's image in that mirror that is followed,
 * which is what check one asks. moved is for its control: the mirror is
 * taken to be so far from where it is. Where there is no such ray the
 * answer is that of a ray that met nothing and left. */
int kaleid_room_seen(const kaleid_room *room, const kaleid_solid *solid, unsigned solids, const int32_t at[3], const int32_t way[3],
                     int in, int32_t moved, const kaleid_sight *sight, kaleid_met *met);
/* A ray followed past the walls of a room until it is so high, for a
 * room whose every mirror stands upright: where it is then, in the cell,
 * how many mirrors it passed and how far it went. ended is
 * KALEID_MET_SOLID where it got there, KALEID_MET_DEPTH where it had
 * passed as many mirrors as it may first, and KALEID_MET_LEFT where it
 * does not rise, or would get there only 32,768 lengths on. in and moved
 * are as kaleid_room_seen takes them. */
typedef struct {
    int      ended;
    uint32_t mirrors;
    int64_t  how_far;
    int32_t  at[3];
} kaleid_reached;
int kaleid_room_reached(const kaleid_room *room, const int32_t at[3], const int32_t way[3], int in, int32_t moved, uint32_t depth,
                        int32_t high, kaleid_reached *out);
/* A place or a way as a room holds it, said as x, y and z. */
void kaleid_room_three(int32_t out[3], const kaleid_vec *v, const kaleid_room *room);
/* A place brought into the room's cell by its mirrors: where its image in
 * the cell is, and of how many mirrors that is the image. */
int kaleid_room_brought(const kaleid_room *room, const int32_t at[3], int32_t in[3], uint32_t *images);
/* The ray, brought into the cell and followed. */
int kaleid_ray_followed(const kaleid_room *room, const kaleid_solid *solid, unsigned solids, const kaleid_ray *ray,
                        const kaleid_sight *sight, kaleid_met *met);

#endif
