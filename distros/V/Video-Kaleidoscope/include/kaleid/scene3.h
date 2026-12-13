/* scene3.h - what a seed chooses in space: the room, the solids in it and
 * how each moves, the eye's closed path and the light.
 *
 * A solid seed draws from streams of its own and takes nothing from a
 * flat seed's, so no flat picture moves. Every motion makes a whole
 * number of turns in the loop, so the scene at frame N is the scene at
 * frame 0. The order of the draws is part of the look. */
#ifndef KALEID_SCENE3_H
#define KALEID_SCENE3_H

#include "kaleid/kaleid.h"
#include "kaleid/scene.h"
#include "kaleid/room.h"
#include "kaleid/solid.h"
#include "kaleid/light.h"

/* The number of the look of a solid kaleidoscope. */
#define KALEID_SOLID_LOOK   1
#define KALEID_BODIES_LEAST 5
#define KALEID_BODIES_MOST  10
/* What a seed chooses is from the least to the most. A caller may say how
 * many, from one to as many as are held. */
#define KALEID_BODIES_HELD  16
/* The shortest and the longest a lens may be said to be, in hundredths of
 * the frame's shorter side. */
#define KALEID_LENS_LEAST   30
#define KALEID_LENS_MOST    400
/* How many mirrors deep a ray is followed where it is not said. */
#define KALEID_DEPTH_DEFAULT 8

/* How one solid moves: where its middle is in the cell, as a share of
 * each corner, a closed way round that, and how it turns, leans and rolls. */
typedef struct {
    uint32_t share[KALEID_CORNERS_MOST];
    int32_t  reach[3], times[3];
    uint32_t begin[3];
    int32_t  turns, rolls;
    uint32_t begin_turn, begin_roll, lean, sway, begin_sway;
} kaleid_course;

typedef struct {
    int      room;
    int32_t  size[3];               /* a box's three, or a length and a height, or a rosette's length, n and height */
    uint32_t colours, solids;
    kaleid_body   body[KALEID_BODIES_HELD];
    kaleid_course course[KALEID_BODIES_HELD];
    /* The eye in a room that closes: a closed way round the middle of the
     * cell, and where it looks, which turns and sways. */
    int32_t  eye_reach[3];
    uint32_t eye_begin[3];
    int32_t  look_turns;
    uint32_t look_begin, look_sway, look_sway_begin, look_tilt, look_tilt_begin;
    /* The eye round a jewel: so far out, going round once, rising and
     * falling, and looking at the middle. */
    int32_t  orbit, orbit_turns;
    uint32_t orbit_begin, orbit_tilt, orbit_tilt_begin;
    int32_t  lens;
    int32_t  lens_said;             /* the same in hundredths of the frame's shorter side, as it was drawn or said */
    uint32_t light_turn, light_lean;
} kaleid_scene3;

uint32_t kaleid_solid_look(void);
/* Everything a seed chooses in space, for so many colours. Where room is
 * not under nought it is the room, and where copies is not nought it is
 * the n of a rosette, from 2 to 12: the seed chooses the rest. extra is
 * for a test: so many draws taken from the stream `paths` first. */
int  kaleid_scene3_make(kaleid_scene3 *scene, const uint8_t *seed, size_t len, uint32_t colours, int room, uint32_t copies, uint32_t extra);
/* The same with how many solids said, from 1 to 16, and the lens in
 * hundredths of the frame's shorter side, from 30 to 400: 0 for the
 * seed's own of either. */
int  kaleid_scene3_make_said(kaleid_scene3 *scene, const uint8_t *seed, size_t len, uint32_t colours, int room, uint32_t copies, uint32_t extra,
                             uint32_t solids, uint32_t lens);
/* The room a scene chose. */
int  kaleid_scene3_room(kaleid_room *room, const kaleid_scene3 *scene);
/* A scene at a phase: every solid as it stands, the eye and the light. */
int  kaleid_scene3_at(const kaleid_scene3 *scene, const kaleid_room *room, uint32_t phase, kaleid_solid *solid, kaleid_eye *eye, kaleid_light *light);
/* The same with the eye at a phase of its own, for solids that go round
 * more than once in the loop, or not at all, and an eye that stays. */
int  kaleid_scene3_at_each(const kaleid_scene3 *scene, const kaleid_room *room, uint32_t phase, uint32_t eye_phase, kaleid_solid *solid,
                           kaleid_eye *eye, kaleid_light *light);

/* The ranges a solid scene's numbers lie in. */
extern const kaleid_range kaleid_ranges3[];
extern const unsigned kaleid_ranges3_count;

#endif
