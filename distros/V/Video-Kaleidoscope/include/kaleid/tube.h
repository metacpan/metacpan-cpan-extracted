/* tube.h - a tube of mirrors, seen down its length.
 *
 * The walls of the tube are the mirrors of a flat kaleidoscope stood on
 * end, and its far end is that kaleidoscope's picture. A ray from the eye
 * is replaced by its image at each wall it meets until it is as far along
 * the tube as the tube is long, and what the pixel shows is the picture
 * where the ray arrives. Lengths are in lengths of the cell between the
 * mirrors, 16.16, which are what the flat picture is laid out in. */
#ifndef KALEID_TUBE_H
#define KALEID_TUBE_H

#include "kaleid/room.h"
#include "kaleid/fold.h"
#include "kaleid/scene.h"

typedef struct {
    kaleid_room room;       /* its walls, and no floor or ceiling */
    int      kind;          /* of the flat mirrors */
    int32_t  length;        /* how far its end is from where its eye is */
    int32_t  middle[2];     /* a place within its cell that its eye goes round */
} kaleid_tube;

/* What a seed chooses of a tube, and nothing of its picture. */
typedef struct {
    int32_t  length;        /* of the tube, in hundredths of a length of the cell */
    int32_t  seen;          /* how far from the middle of the end the frame's shorter side reaches */
    int32_t  reach;         /* how far from its middle the eye goes round */
    uint32_t begin;
    int32_t  sway;          /* how far from straight ahead it looks, on the end of the tube */
    uint32_t sway_begin;
    int32_t  dive;          /* how far down the tube it goes and comes back, of the tube's length */
    uint32_t dive_begin;
    int32_t  lens;          /* in hundredths of the frame's shorter side where it is said, and 0 for the tube's own */
} kaleid_tube_choice;

/* Where a ray arrived. */
typedef struct {
    int      ended;         /* KALEID_MET_SOLID where it arrived, or as a ray in a room ends */
    int32_t  u, v;          /* in the flat cell, as its picture is laid out */
    int32_t  edge;          /* how wide a pixel is there */
    uint32_t walls;         /* how many it passed */
    uint32_t dark;          /* of 256: how much ink those walls leave on it, which is never more than half */
} kaleid_arrived;

/* The least and the most a tube is long, in hundredths of a length of the
 * cell. At eight lengths the lens that shows one length of its end is as
 * long as a lens may be. */
#define KALEID_TUBE_LEAST 100
#define KALEID_TUBE_MOST  800

/* The tube of an arrangement of flat mirrors, so long: 16.16. */
int  kaleid_tube_made(kaleid_tube *tube, const kaleid_arrangement *a, int32_t length);
/* What a seed chooses, from a stream of its own. */
void kaleid_tube_chosen(kaleid_tube_choice *choice, const uint8_t *seed, size_t len);
/* The lens a tube has where none is said, in hundredths of the frame's
 * shorter side: so long that the shorter side reaches as far out on the
 * end of the tube as the seed chose, and no longer than a lens may be. */
int32_t kaleid_tube_lens(const kaleid_tube *tube, const kaleid_tube_choice *choice);
/* The eye at a phase of the loop. It goes once round a circle about the
 * middle of the cell, looks round a circle on the end of the tube the
 * other way about, and goes down the tube toward the picture and back. */
void kaleid_tube_eye(kaleid_eye *eye, const kaleid_tube *tube, const kaleid_tube_choice *choice, uint32_t phase);
/* What is seen from a place along a way, with a pixel so wide at a
 * distance of one. A ray is followed through as many walls as a ray may
 * pass at all. depth is over how many walls the picture darkens: each
 * wall passed takes the same part of the light until half is left, and
 * no more is taken after that, so nothing down a tube is dark. A
 * rosette darkens over every plane its mirrors lie in. in and moved are
 * as kaleid_room_seen takes them, for check one. */
int  kaleid_tube_seen(const kaleid_tube *tube, const int32_t at[3], const int32_t way[3], int in, int32_t moved, uint32_t depth,
                      int32_t grain, kaleid_arrived *out);

extern const kaleid_range kaleid_ranges_tube[];
extern const unsigned kaleid_ranges_tube_count;

#endif
