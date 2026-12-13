/* scene.h - what a seed chooses: the mirrors, the ground, the shapes, how
 * each moves, and how the whole of them slides and turns under the
 * mirrors. Every motion makes a whole number of turns in the loop, so the
 * scene at frame N is the scene at frame 0.
 *
 * This is look 1. The order of the draws is part of the look. */
#ifndef KALEID_SCENE_H
#define KALEID_SCENE_H

#include "kaleid/kaleid.h"
#include "kaleid/colour.h"
#include "kaleid/shape.h"
#include "kaleid/fold.h"
#include "kaleid/random.h"

#define KALEID_LOOK        1
#define KALEID_SHAPES_LEAST 14
#define KALEID_SHAPES_MOST  24
/* What a seed chooses is from the least to the most. A caller may say how
 * many: no fewer than six, which is the four at the back, one for an
 * ornament to sit on and one ornament, and no more than are held. */
#define KALEID_SHAPES_SAID_LEAST 6
#define KALEID_SHAPES_HELD  40
/* The shapes are drawn back to front in four ranks. The first is the
 * base, the largest of all. The next two are large. Half of the rest are
 * of a middle size, and those in front of them are small. A shape's sizes
 * are its kind's own times its rank's, in tenths. */
#define KALEID_SHAPES_LARGE 4
#define KALEID_RANK_BASE    50
#define KALEID_RANK_LARGE   32
#define KALEID_RANK_MIDDLE  20
#define KALEID_RANK_SMALL   8
/* The shapes lie on the plane under the mirrors, over the cell and a
 * little past it: this far each way from the middle of the cell, as a
 * part of how far the cell reaches that way. */
#define KALEID_FIELD        42598
/* How much of the ground is light, of 256. */
#define KALEID_GROUND_PALE  32

/* The mirrors a seed chose, before they are made for a frame of a size. */
typedef struct {
    int      kind;
    uint32_t copies;                    /* a rosette's n */
    uint32_t turn;                      /* in steps */
    uint32_t part_upper, part_lower;    /* a chamber's length as a part of the frame's side */
    uint32_t shape_upper, shape_lower;  /* a rectangle's shorter side over its longer */
    uint32_t tall;                      /* whether its longer side is the one that stands */
    uint32_t corner;                    /* which corner sits at the middle of the frame */
} kaleid_choice;

/* One wave of the ground: the way it runs, where it begins, how many of
 * it lie across a length of the cell, and how many whole lengths it moves
 * in the loop. */
typedef struct {
    uint32_t direction, begin;
    uint32_t waves;
    int32_t  turns;
} kaleid_wave;

/* The ground: every colour given, in a ring, with two waves that push a
 * point round the ring. */
typedef struct {
    unsigned order[KALEID_COLOURS_MOST];    /* the ring */
    uint32_t count;
    kaleid_wave wave[2];
    uint32_t depth;             /* how far round the ring a wave pushes, a turn being all of it */
    uint32_t begin;             /* where on the ring the ground begins */
    int32_t  drift;             /* whole turns of the ring in the loop */
} kaleid_ground;

/* A closed path: a place that crosses and climbs a whole number of times
 * in the loop, a spin of whole turns, and a swell of whole beats. */
typedef struct {
    int32_t  middle_x, middle_y, reach_x, reach_y;
    int32_t  times_x, times_y;
    uint32_t begin_x, begin_y, begin_turn;
    int32_t  spin;
    uint32_t swells;
    int32_t  depth;
} kaleid_path;

/* How the whole plane of shapes moves under the mirrors: it slides once
 * round a closed way in the loop, and rocks once about the middle of the
 * cell. reach_x and reach_y are parts of how far the cell reaches, and
 * rock is a part of a turn. */
typedef struct {
    int32_t  reach_x, reach_y;
    uint32_t begin_x, begin_y, begin_turn;
    uint32_t rock;
} kaleid_slide;

typedef struct {
    kaleid_choice choice;
    kaleid_ground ground;
    kaleid_slide  slide;
    uint32_t colours, shapes;
    kaleid_shape shape[KALEID_SHAPES_HELD];
    kaleid_path  path[KALEID_SHAPES_HELD];
} kaleid_scene;

/* Everything a seed chooses, for so many colours. extra is for a test: so
 * many draws taken from the stream `motion` before any is used. */
int  kaleid_scene_make(kaleid_scene *scene, const uint8_t *seed, size_t len, uint32_t colours);
int  kaleid_scene_make_with(kaleid_scene *scene, const uint8_t *seed, size_t len, uint32_t colours, uint32_t extra);
/* The same with the mirrors named: named is the kind and one more, or 0
 * for the seed's own, and copies is a rosette's n from 2 to 12, or 0 for
 * the seed's own. The seed still chooses everything else. */
int  kaleid_scene_make_named(kaleid_scene *scene, const uint8_t *seed, size_t len, uint32_t colours, uint32_t extra, uint32_t named, uint32_t copies);
/* The same with how many shapes said, from 6 to 40, or 0 for the seed's
 * own count. The shapes a seed has are then the first of them, as it has
 * them. */
int  kaleid_scene_make_said(kaleid_scene *scene, const uint8_t *seed, size_t len, uint32_t colours, uint32_t extra, uint32_t named, uint32_t copies,
                            uint32_t shapes);
/* The plane of shapes at a phase: how far it has slid, how far it has
 * turned, and the middle of the cell it turns about, which is box_along
 * by box_across lengths of the cell. */
typedef struct {
    int32_t  x, y, cosine, sine, middle_x, middle_y, along, across;
    uint32_t turn;
} kaleid_slid;
void kaleid_slide_at(kaleid_slid *now, const kaleid_slide *slide, uint32_t phase, int32_t box_along, int32_t box_across);
/* Where a shape is, how it is turned and how swollen, at a phase. Its
 * middle is laid out from the middle of the cell, in parts of how far the
 * cell reaches each way, and its own way round it in lengths of the cell.
 * The shape is moved on its own path, then with the plane. */
void kaleid_path_at(kaleid_placed *at, const kaleid_path *path, const kaleid_slid *now, uint32_t phase);
/* The ground made ready for a phase, and its weights at a cell point. Its
 * waves are measured from the middle of the cell, which is box_along by
 * box_across lengths of the cell. */
typedef struct {
    int32_t  cosine[2], sine[2], middle_x, middle_y;
    uint32_t at[2], waves[2];
    uint32_t base, depth, count;
    unsigned order[KALEID_COLOURS_MOST];
} kaleid_ground_ready;
void kaleid_ground_at(kaleid_ground_ready *ready, const kaleid_ground *ground, uint32_t phase, int32_t box_along, int32_t box_across);
void kaleid_ground_weights(kaleid_weights *w, const kaleid_ground_ready *ready, int32_t u, int32_t v);
/* The mirrors of a choice, made for a frame of a side. */
int  kaleid_choice_arranged(kaleid_arrangement *a, const kaleid_choice *choice, uint32_t side);
/* The same for a frame that is wide by high: a chamber's length is its
 * part of the shorter side. */
int  kaleid_choice_framed(kaleid_arrangement *a, const kaleid_choice *choice, uint32_t wide, uint32_t high);
const char *kaleid_kind_name(int kind);

/* A flat shape drawn from a stream for a solid to be made of: its kind,
 * its sides and its two sizes, which are its kind's own times so many
 * tenths. And whether a kind can be drawn as a band along its own edge. */
void kaleid_flat_drawn(kaleid_shape *s, kaleid_stream *stream, uint32_t tenths);
int  kaleid_flat_hollows(int kind);

/* The ranges a scene's numbers lie in, for the tests and for the contract
 * to be held to: a name, the least and the most. */
typedef struct { const char *name; int32_t least, most; } kaleid_range;
extern const kaleid_range kaleid_ranges[];
extern const unsigned kaleid_ranges_count;

#endif
