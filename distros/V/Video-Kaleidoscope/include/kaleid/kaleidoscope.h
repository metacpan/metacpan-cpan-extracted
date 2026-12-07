/* kaleidoscope.h - a kaleidoscope: colours and a seed in, frames and a
 * looping video out, and the two checks. */
#ifndef KALEID_KALEIDOSCOPE_H
#define KALEID_KALEIDOSCOPE_H

#include "kaleid/kaleid.h"
#include "kaleid/colour.h"
#include "kaleid/fold.h"
#include "kaleid/scene.h"

/* The settings. size is this structure's size as the caller was compiled:
 * no more is read than that, and a member that is not there, or is 0, asks
 * for this module's own choice: 1080 a side, 30 frames a second, 10
 * seconds, quality 70.
 *
 * A frame is square, of side, unless wide or tall says otherwise: each of
 * the two is side where it is 0. Once a kaleidoscope is made, wide and
 * tall are its frame and side is the shorter of them. */
typedef struct {
    uint32_t size;
    uint32_t side;                      /* even, 16 to 4096 */
    uint32_t rate_upper, rate_lower;
    uint32_t seconds;                   /* 1 to 3600 */
    uint32_t quality;                   /* 1 to 100 */
    uint32_t wide, tall;                /* each even, 16 to 4096 */
} kaleid_how;

#define KALEID_SIDE_DEFAULT    1080
#define KALEID_RATE_DEFAULT    30
#define KALEID_SECONDS_DEFAULT 10
#define KALEID_QUALITY_DEFAULT 70

typedef struct kaleid kaleid;

/* What check one found: the walls, the pixels compared, how many differ,
 * and the first that differs with its wall, its place and the two colours. */
typedef struct {
    uint32_t walls;
    uint64_t compared, differ;
    uint32_t first_wall, first_i, first_j;
    uint8_t  first_pixel[4], first_image[4];
} kaleid_held;

/* A kaleidoscope from colours and a seed. The scene is drawn from the
 * seed, the mirrors are made, and the fold of every pixel is worked out
 * once and kept. KALEID_E_FOLD where these mirrors cannot be drawn at
 * this size. */
int  kaleid_make(kaleid **out, const kaleid_colours *colours, const uint8_t *seed, size_t len, const kaleid_how *how);
/* One seed of a chain, and how many seconds it plays: 0 for the settings'
 * own. */
typedef struct {
    const uint8_t *seed;
    size_t len;
    uint32_t seconds;
} kaleid_link;
#define KALEID_LINKS_MOST 64

/* A kaleidoscope of many seeds, one after another. Each plays its own
 * loop for its own length, and over the last `blend` seconds of each the
 * next comes in over it, the first over the last, so that the whole chain
 * is a loop. A transition is no longer than the shortest seed plays. A
 * chain of one seed has none. choice names the mirrors of every seed, for
 * the tests, and is NULL otherwise. */
int  kaleid_make_chain(kaleid **out, const kaleid_colours *colours, const kaleid_link *links, uint32_t count,
                       uint32_t blend, const kaleid_how *how, const kaleid_choice *choice);
/* The same with the mirrors named, for the tests. */
int  kaleid_make_with(kaleid **out, const kaleid_colours *colours, const uint8_t *seed, size_t len,
                      const kaleid_how *how, const kaleid_choice *choice);
void kaleid_free(kaleid *k);

/* Frame `number` at a side, into side * side * 4 bytes. A number goes
 * round the loop: frame N is frame 0. A side of 0 is the kaleidoscope's
 * own. A frame at another side has a second fold worked
 * out, and kept until yet another side is asked for. */
int  kaleid_frame(kaleid *k, uint32_t number, uint32_t side, uint8_t *rgba);
/* The picture at any exact point, by the one function that draws a pixel.
 * Where two seeds are showing it is the first's alone, whose mirrors the
 * point is a point of. */
int  kaleid_colour_at(kaleid *k, uint32_t number, uint32_t side, const kaleid_point *p, uint8_t rgba[4]);
/* The weights of a pixel, before they are bytes. */
int  kaleid_weights_at(kaleid *k, uint32_t number, uint32_t side, uint32_t i, uint32_t j, kaleid_weights *w);
/* Check one: for each wall and every pixel, the picture at the pixel's
 * image in that wall is the colour of the pixel. All four bytes. Where two
 * seeds are showing each is checked by itself, in its own mirrors. */
int  kaleid_mirrors_hold(kaleid *k, uint32_t number, uint32_t side, kaleid_held *report);
/* For the control of that check: the wall it reflects in, moved. */
void kaleid_check_wall_moved(kaleid *k, unsigned wall, int32_t by);

uint32_t kaleid_frames_of(const kaleid *k);
/* How wide and how high a frame is whose shorter side is side, which is
 * this kaleidoscope's own frame where side is 0 or its own. A frame at
 * another size has the kaleidoscope's own shape: its longer side is in
 * the same part to its shorter, brought to the nearest even number.
 * KALEID_E_ARGUMENT for a side that is odd, under 16 or over 4096, or
 * whose longer side would be over 4096. */
int  kaleid_size_of(const kaleid *k, uint32_t side, uint32_t *wide, uint32_t *high);
/* Of the whole chain: its seconds, its seeds, and the frames of each
 * transition. */
uint32_t kaleid_seconds_of(const kaleid *k);
uint32_t kaleid_parts_of(const kaleid *k);
uint32_t kaleid_blend_of(const kaleid *k);
uint32_t kaleid_blend_seconds_of(const kaleid *k);
/* One seed of the chain: what it chose, its mirrors as they are made for
 * a side, its frames and the frame of the chain it begins at. Any of the
 * four may be NULL. */
int  kaleid_part_of(kaleid *k, uint32_t which, uint32_t side, const kaleid_scene **scene, const kaleid_arrangement **a,
                    uint32_t *frames, uint32_t *begins);
const kaleid_how *kaleid_how_of(const kaleid *k);
const kaleid_scene *kaleid_scene_of(const kaleid *k);
const kaleid_colours *kaleid_colours_of(const kaleid *k);
/* The first seed's mirrors as they are made for a side, and its cell point
 * of a pixel. */
int  kaleid_arrangement_of(kaleid *k, uint32_t side, const kaleid_arrangement **a);
int  kaleid_fold_of(kaleid *k, uint32_t side, uint32_t i, uint32_t j, int32_t *u, int32_t *v);

/* Called after every frame of a video that is written or checked. An
 * answer that is not 0 stops the work. */
typedef int (*kaleid_each)(void *with, uint32_t done, uint32_t of);

typedef struct {
    uint64_t bytes;
    uint32_t frames, level;
} kaleid_written;

/* What check two found: whether the file says what was asked, the frames
 * compared, how many were exact, the largest mean squared difference
 * times 100, the bound it was held to, and the first frame that failed
 * either comparison, or -1. */
typedef struct {
    uint32_t said, frames, exact;
    uint64_t largest, bound;
    int64_t  first;
    uint32_t ok;
} kaleid_decoded;

/* The MP4, through the table of Video::Frames, a frame at a time. about is
 * where what was written is said, and is not NULL. On any
 * refusal of Video::Frames' the answer is KALEID_E_FRAMES, with its own
 * answer kept, and why is the system's number where it gave one. */
int  kaleid_write(kaleid *k, const char *path, kaleid_each each, void *with, kaleid_written *about, int *why);
/* Check two: the file read back through the table and each frame held to
 * the one drawn again. */
int  kaleid_decodes(kaleid *k, const char *path, kaleid_each each, void *with, kaleid_decoded *report, int *why);
/* Video::Frames' own answer to the last thing asked of it. */
int  kaleid_frames_answer(const kaleid *k);
/* The most a decoded frame may be from the one drawn, as the mean squared
 * difference times 100, at a quality. */
uint64_t kaleid_distance_most(uint32_t quality);

#endif
