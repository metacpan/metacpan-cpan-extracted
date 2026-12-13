#include "kaleid/scene3.h"
#include "kaleid/random.h"
#include "kaleid/fixed.h"

#include <string.h>

/* A part of one as 16.16, and a part of a turn. */
#define P(upper, lower) ((int32_t)(((int64_t)(upper) * 65536) / (lower)))
#define T(upper, lower) ((int32_t)(((int64_t)(upper) * 2147483648) / (lower)))

enum {
    S_BODIES, S_BALL, S_FLAT, S_THICK, S_ROUND, S_HOLLOW,
    S_REACH, S_TIMES, S_TURNS, S_LEAN, S_SWAY,
    S_BOX, S_PRISM, S_PRISM_HIGH, S_TETRA_1, S_TETRA_2, S_TETRA_3, S_ROSETTE,
    S_EYE_REACH, S_LOOK_TURNS, S_LOOK_SWAY, S_LOOK_TILT,
    S_ORBIT, S_ORBIT_TILT, S_LENS, S_LIGHT_LEAN, S_COUNT
};
/* Lengths are parts of the cell's length. A part of a turn is written as
 * a part of half a turn, which 32 bits with a sign hold. */
const kaleid_range kaleid_ranges3[] = {
    { "solids",       KALEID_BODIES_LEAST, KALEID_BODIES_MOST },
    { "ball",         P(6, 100),    P(14, 100) },
    { "flat",         10,           18 },            /* a flat shape's sizes, in tenths of its kind's own */
    { "thick",        P(20, 100),   P(55, 100) },    /* of its size */
    { "round",        P(70, 100),   P(160, 100) },   /* of its size */
    { "hollow",       P(18, 100),   P(40, 100) },    /* of its size */
    { "reach",        P(2, 100),    P(8, 100) },
    { "times",        -1,           1 },
    { "turns",        -1,           1 },
    { "lean",         0,            T(1, 2) },       /* up to a quarter turn */
    { "sway",         0,            T(1, 6) },       /* up to a twelfth */
    { "box",          P(80, 100),   P(130, 100) },
    { "prism",        P(100, 100),  P(150, 100) },
    { "prism high",   P(70, 100),   P(120, 100) },
    { "tetrahedron 1", P(130, 100), P(170, 100) },
    { "tetrahedron 2", P(200, 100), P(260, 100) },
    { "tetrahedron 3", P(170, 100), P(220, 100) },
    { "rosette",      3,            10 },            /* its n, where the seed chooses it */
    { "eye reach",    P(3, 100),    P(9, 100) },
    { "look turns",   -1,           1 },
    { "look sway",    0,            T(1, 4) },       /* up to an eighth */
    { "look tilt",    0,            T(1, 8) },       /* up to a sixteenth */
    { "orbit",        P(190, 100),  P(250, 100) },
    { "orbit tilt",   T(1, 24),     T(1, 6) },
    { "lens",         65,           105 },           /* in hundredths of the frame's shorter side */
    { "light lean",   T(1, 6),      T(2, 5) }
};
const unsigned kaleid_ranges3_count = S_COUNT;

static int32_t drawn(kaleid_stream *s, int range)
{
    return kaleid_stream_between(s, kaleid_ranges3[range].least, kaleid_ranges3[range].most);
}

uint32_t kaleid_solid_look(void)
{
    return KALEID_SOLID_LOOK;
}

/* Twice a part of half a turn is a part of a turn. */
static uint32_t turned(int32_t half)
{
    return (uint32_t)half * 2u;
}

/* A phase times a whole number, which may be under nought: the wrap of a
 * number without a sign is the loop. */
static uint32_t whole_turns(int32_t whole, uint32_t phase)
{
    return (uint32_t)whole * phase;
}

/* A part of a turn times a sine, as a turn of either sign kept as a
 * number without one. */
static uint32_t swayed(uint32_t sway, uint32_t at)
{
    return (uint32_t)kaleid_down((int64_t)sway * kaleid_sin(at) + 0x20000000, 30);
}

/* Shares that sum to the whole, of so many things. */
static void parted(uint32_t share[], kaleid_stream *s, unsigned count)
{
    uint32_t drew[KALEID_CORNERS_MOST], sum = 0, given = 0;
    unsigned c;

    for (c = 0; c < count; c++) {
        drew[c] = 1 + kaleid_stream_below(s, 65535);
        sum += drew[c];
    }
    for (c = 0; c + 1 < count; c++) {
        share[c] = (uint32_t)((uint64_t)drew[c] * 65536 / sum);
        given   += share[c];
    }
    share[count - 1] = 65536 - given;
}

/* Shares of a cell's corners that sum to the whole: a place somewhere in
 * the cell. In a box it is so far along each of the three ways. In a
 * prism it is somewhere in the triangle and so far up. In a cell of four
 * corners it is a share of each. */
static void shared(uint32_t share[KALEID_CORNERS_MOST], kaleid_stream *s, const kaleid_room *room)
{
    uint32_t along[3], part[3], given = 0;
    unsigned c, k;

    memset(share, 0, KALEID_CORNERS_MOST * sizeof share[0]);
    if (room->corners == 4) {
        parted(share, s, 4);
        return;
    }
    if (room->corners == 6) {
        parted(part, s, 3);
        along[0] = kaleid_stream_below(s, 65537);
        for (c = 0; c < 6; c++)
            share[c] = (uint32_t)((uint64_t)part[c % 3] * (c < 3 ? 65536 - along[0] : along[0]) >> 16);
    } else {
        for (k = 0; k < 3; k++)
            along[k] = kaleid_stream_below(s, 65537);
        for (c = 0; c < 8; c++) {
            uint64_t all = 65536;

            for (k = 0; k < 3; k++)
                all = all * (c >> k & 1 ? along[k] : 65536 - along[k]) >> 16;
            share[c] = (uint32_t)all;
        }
    }
    /* What rounding down left over goes to the first corner. */
    for (c = 0; c < room->corners; c++)
        given += share[c];
    share[0] += 65536 - given;
}

/* The middle of a cell: an equal share of each corner. */
static void middle_of(int32_t at[3], const kaleid_room *room)
{
    uint32_t share[KALEID_CORNERS_MOST];
    unsigned c;

    memset(share, 0, sizeof share);
    for (c = 0; c < room->corners; c++)
        share[c] = 65536 / room->corners;
    share[0] += 65536 - (65536 / room->corners) * room->corners;
    kaleid_room_place(at, room, share);
}

int kaleid_scene3_room(kaleid_room *room, const kaleid_scene3 *scene)
{
    if (!room || !scene)
        return KALEID_E_ARGUMENT;
    if (scene->room == KALEID_ROOM_BOX)
        return kaleid_room_box(room, scene->size[0], scene->size[1], scene->size[2]);
    if (scene->room >= KALEID_ROOM_ROSETTE)
        return kaleid_room_rosette(room, (uint32_t)scene->size[1], scene->room == KALEID_ROOM_ROSETTE_FLOOR, scene->size[0], scene->size[2]);
    return kaleid_room_made(room, scene->room, scene->size[0], scene->size[1]);
}

/* A solid of a scene with all its sizes halved. */
static void halved(kaleid_body *body)
{
    body->size        /= 2;
    body->thick       /= 2;
    body->round       /= 2;
    body->flat.size   /= 2;
    body->flat.other  /= 2;
    body->flat.hollow /= 2;
}

int kaleid_scene3_make(kaleid_scene3 *scene, const uint8_t *seed, size_t len, uint32_t colours, int room, uint32_t copies, uint32_t extra)
{
    return kaleid_scene3_make_said(scene, seed, len, colours, room, copies, extra, 0, 0);
}

int kaleid_scene3_make_said(kaleid_scene3 *scene, const uint8_t *seed, size_t len, uint32_t colours, int room, uint32_t copies, uint32_t extra,
                            uint32_t said, uint32_t lens)
{
    kaleid_stream rooms, solids, paths, eye, light, deal;
    kaleid_room made;
    unsigned order[KALEID_COLOURS_MOST], dealt = 0;
    int32_t middle[3];
    uint32_t i, k;

    if (!scene || (!seed && len) || colours < KALEID_COLOURS_LEAST || colours > KALEID_COLOURS_MOST || room >= KALEID_ROOMS
        || (copies && (room < KALEID_ROOM_ROSETTE || copies < 2 || copies > 12)) || said > KALEID_BODIES_HELD
        || (lens && (lens < KALEID_LENS_LEAST || lens > KALEID_LENS_MOST)))
        return KALEID_E_ARGUMENT;
    memset(scene, 0, sizeof *scene);
    scene->colours = colours;
    kaleid_stream_begin(&rooms, "room", seed, len);
    kaleid_stream_begin(&solids, "solids", seed, len);
    kaleid_stream_begin(&paths, "paths", seed, len);
    kaleid_stream_begin(&eye, "eye", seed, len);
    kaleid_stream_begin(&light, "light", seed, len);
    kaleid_stream_begin(&deal, "solid colours", seed, len);
    while (extra--)
        kaleid_stream_next(&paths);

    /* The room, each as likely as the others, and its sizes. Every draw
     * is taken whichever room it is, so that naming the room moves none
     * of them. */
    scene->room = (int)kaleid_stream_below(&rooms, KALEID_ROOMS);
    if (room >= 0)
        scene->room = room;
    {
        int32_t box[3], prism[2], tetra[3], rosette;

        for (k = 0; k < 3; k++)
            box[k] = drawn(&rooms, S_BOX);
        prism[0] = drawn(&rooms, S_PRISM);
        prism[1] = drawn(&rooms, S_PRISM_HIGH);
        tetra[0] = drawn(&rooms, S_TETRA_1);
        tetra[1] = drawn(&rooms, S_TETRA_2);
        tetra[2] = drawn(&rooms, S_TETRA_3);
        rosette  = drawn(&rooms, S_ROSETTE);
        switch (scene->room) {
        case KALEID_ROOM_BOX:
            memcpy(scene->size, box, sizeof box);
            break;
        case KALEID_ROOM_PRISM_45:
        case KALEID_ROOM_PRISM_60:
        case KALEID_ROOM_PRISM_30:
            scene->size[0] = prism[0];
            scene->size[1] = prism[1];
            break;
        case KALEID_ROOM_ROSETTE:
        case KALEID_ROOM_ROSETTE_FLOOR:
            /* As far out from its line as one length, and as high. */
            scene->size[0] = KALEID_ONE;
            scene->size[1] = copies ? (int32_t)copies : rosette;
            scene->size[2] = KALEID_ONE;
            break;
        case KALEID_ROOM_TETRAHEDRON_1:
        case KALEID_ROOM_TETRAHEDRON_2:
        case KALEID_ROOM_TETRAHEDRON_3:
            scene->size[0] = tetra[scene->room - KALEID_ROOM_TETRAHEDRON_1];
            break;
        default:
            /* A jewel's three edges are one length long. */
            scene->size[0] = KALEID_ONE;
            break;
        }
    }
    (void)kaleid_scene3_room(&made, scene);
    middle_of(middle, &made);

    /* The eye and the light. */
    for (k = 0; k < 3; k++) {
        scene->eye_reach[k] = drawn(&eye, S_EYE_REACH);
        scene->eye_begin[k] = (uint32_t)kaleid_stream_next(&eye);
    }
    scene->look_begin       = (uint32_t)kaleid_stream_next(&eye);
    scene->look_turns       = drawn(&eye, S_LOOK_TURNS);
    scene->look_sway        = turned(drawn(&eye, S_LOOK_SWAY));
    scene->look_sway_begin  = (uint32_t)kaleid_stream_next(&eye);
    scene->look_tilt        = turned(drawn(&eye, S_LOOK_TILT));
    scene->look_tilt_begin  = (uint32_t)kaleid_stream_next(&eye);
    scene->orbit            = drawn(&eye, S_ORBIT);
    scene->orbit_turns      = kaleid_stream_below(&eye, 2) ? 1 : -1;
    scene->orbit_begin      = (uint32_t)kaleid_stream_next(&eye);
    scene->orbit_tilt       = turned(drawn(&eye, S_ORBIT_TILT));
    scene->orbit_tilt_begin = (uint32_t)kaleid_stream_next(&eye);
    scene->lens_said        = drawn(&eye, S_LENS);
    if (lens)
        scene->lens_said = (int32_t)lens;
    scene->lens             = P(scene->lens_said, 100);
    scene->light_turn       = (uint32_t)kaleid_stream_next(&light);
    scene->light_lean       = turned(drawn(&light, S_LIGHT_LEAN));

    /* The solids. Each takes the same draws whatever it is made as. One
     * in five is a ball, two a slab of a flat shape and two a flat shape
     * turned. Their colours are dealt, so that every colour is used
     * before any is used twice. */
    scene->solids = (uint32_t)drawn(&solids, S_BODIES);
    /* How many that are said take the seed's place. Each solid takes its
     * draws in turn, so the first of them are the seed's own. */
    if (said)
        scene->solids = said;
    for (i = 0; i < scene->solids; i++) {
        kaleid_body *b = &scene->body[i];
        uint32_t making = kaleid_stream_below(&solids, 5), plain, hollowed;
        int32_t ball = drawn(&solids, S_BALL), thick = drawn(&solids, S_THICK), round = drawn(&solids, S_ROUND), hollow = drawn(&solids, S_HOLLOW);
        uint32_t tenths = (uint32_t)drawn(&solids, S_FLAT);

        kaleid_flat_drawn(&b->flat, &solids, tenths);
        plain    = kaleid_stream_below(&solids, 3);
        hollowed = kaleid_stream_below(&solids, 4);
        b->making = making == 0 ? KALEID_BALL : making < 3 ? KALEID_SLAB : KALEID_TURNED;
        b->size   = ball;
        b->thick  = kaleid_mul(b->flat.size, thick);
        /* One turned solid in three is turned about its own middle. */
        b->round  = plain ? kaleid_mul(b->flat.size, round) : 0;
        /* One slab in four, of the kinds that can be, is a band. */
        b->flat.hollow = b->making == KALEID_SLAB && !hollowed && kaleid_flat_hollows(b->flat.kind) ? kaleid_mul(b->flat.size, hollow) : 0;
        if (!dealt) {
            /* A new shuffle of the colours. */
            for (k = 0; k < colours; k++)
                order[k] = k;
            for (k = colours - 1; k > 0; k--) {
                uint32_t j = kaleid_stream_below(&deal, k + 1);
                unsigned t = order[k];

                order[k] = order[j];
                order[j] = t;
            }
            dealt = colours;
        }
        b->colour = order[--dealt];
    }
    /* How each moves, and where. A solid is kept clear of the eye: of
     * where the eye goes in a room, and a jewel's solids are near its
     * middle while the eye goes round outside. A place too near is drawn
     * again, and after twenty-four the solid is made half the size. */
    for (i = 0; i < scene->solids; i++) {
        kaleid_course *c = &scene->course[i];
        kaleid_solid stood;
        int32_t at[3] = { 0, 0, 0 };
        int64_t clear, off;
        uint32_t tries = 0;

        for (k = 0; k < 3; k++) {
            c->reach[k] = drawn(&paths, S_REACH);
            c->times[k] = drawn(&paths, S_TIMES);
            c->begin[k] = (uint32_t)kaleid_stream_next(&paths);
        }
        /* It goes somewhere. */
        if (!c->times[0] && !c->times[1] && !c->times[2])
            c->times[i % 3] = 1;
        c->turns      = drawn(&paths, S_TURNS);
        c->rolls      = drawn(&paths, S_TURNS);
        c->begin_turn = (uint32_t)kaleid_stream_next(&paths);
        c->begin_roll = (uint32_t)kaleid_stream_next(&paths);
        c->lean       = turned(drawn(&paths, S_LEAN));
        c->sway       = turned(drawn(&paths, S_SWAY));
        c->begin_sway = (uint32_t)kaleid_stream_next(&paths);
        for (;;) {
            shared(c->share, &paths, &made);
            if (!made.closed)
                break;
            kaleid_room_place(at, &made, c->share);
            kaleid_solid_ready(&stood, &scene->body[i], at, 0, 0, 0);
            /* From the middle of the cell, where the eye's way is: as far
             * as the solid reaches, as far as its own way and the eye's
             * each reach, and a twentieth more. */
            clear = (int64_t)stood.reach + kaleid_length(kaleid_length(c->reach[0], c->reach[1]), c->reach[2])
                  + kaleid_length(kaleid_length(scene->eye_reach[0], scene->eye_reach[1]), scene->eye_reach[2]) + P(5, 100);
            off   = kaleid_length(kaleid_length((int64_t)at[0] - middle[0], (int64_t)at[1] - middle[1]), (int64_t)at[2] - middle[2]);
            if (off >= clear)
                break;
            if (++tries % 24 == 0)
                halved(&scene->body[i]);
        }
    }
    return KALEID_OK;
}

int kaleid_scene3_at(const kaleid_scene3 *scene, const kaleid_room *room, uint32_t phase, kaleid_solid *solid, kaleid_eye *eye, kaleid_light *light)
{
    return kaleid_scene3_at_each(scene, room, phase, phase, solid, eye, light);
}

int kaleid_scene3_at_each(const kaleid_scene3 *scene, const kaleid_room *room, uint32_t phase, uint32_t eye_phase, kaleid_solid *solid,
                          kaleid_eye *eye, kaleid_light *light)
{
    int32_t at[3], toward[3], middle[3];
    uint32_t i, turn, tilt;
    unsigned k;

    if (!scene || !room || !solid || !eye || !light)
        return KALEID_E_ARGUMENT;
    for (i = 0; i < scene->solids; i++) {
        const kaleid_course *c = &scene->course[i];

        kaleid_room_place(at, room, c->share);
        for (k = 0; k < 3; k++)
            at[k] += kaleid_by_sine(c->reach[k], kaleid_sin(c->begin[k] + whole_turns(c->times[k], phase)));
        kaleid_solid_ready(&solid[i], &scene->body[i], at, c->begin_turn + whole_turns(c->turns, phase),
                           c->lean + swayed(c->sway, c->begin_sway + phase), c->begin_roll + whole_turns(c->rolls, phase));
    }
    if (room->closed) {
        /* In a room: a closed way round the middle of the cell, looking
         * level and round, with a sway. */
        middle_of(middle, room);
        for (k = 0; k < 3; k++)
            at[k] = middle[k] + kaleid_by_sine(scene->eye_reach[k], kaleid_sin(scene->eye_begin[k] + eye_phase));
        turn = scene->look_begin + whole_turns(scene->look_turns, eye_phase) + swayed(scene->look_sway, scene->look_sway_begin + eye_phase);
        tilt = swayed(scene->look_tilt, scene->look_tilt_begin + eye_phase);
        toward[0] = at[0] + kaleid_by_sine(kaleid_by_sine(KALEID_ONE, kaleid_cos(tilt)), kaleid_cos(turn));
        toward[1] = at[1] + kaleid_by_sine(kaleid_by_sine(KALEID_ONE, kaleid_cos(tilt)), kaleid_sin(turn));
        toward[2] = at[2] + kaleid_by_sine(KALEID_ONE, kaleid_sin(tilt));
    } else {
        /* Round a jewel: so far out, once round, rising and falling, and
         * looking at its middle. */
        turn = scene->orbit_begin + whole_turns(scene->orbit_turns, eye_phase);
        tilt = swayed(scene->orbit_tilt, scene->orbit_tilt_begin + eye_phase);
        /* Round a rosette it rises and falls about an eighth of a turn
         * up, from where the rosette is seen as one. */
        if (room->copies)
            tilt += 0x20000000u;
        at[0] = kaleid_by_sine(kaleid_by_sine(scene->orbit, kaleid_cos(tilt)), kaleid_cos(turn));
        at[1] = kaleid_by_sine(kaleid_by_sine(scene->orbit, kaleid_cos(tilt)), kaleid_sin(turn));
        at[2] = kaleid_by_sine(scene->orbit, kaleid_sin(tilt));
        toward[0] = toward[1] = toward[2] = 0;
    }
    /* A way that is never straight up or down, and a lens over nought. */
    (void)kaleid_eye_looking(eye, at, toward, scene->lens);
    memset(light, 0, sizeof *light);
    light->from[0] = (int32_t)kaleid_near((int64_t)kaleid_sin(scene->light_lean) * kaleid_cos(scene->light_turn), KALEID_SINE_ONE);
    light->from[1] = (int32_t)kaleid_near((int64_t)kaleid_sin(scene->light_lean) * kaleid_sin(scene->light_turn), KALEID_SINE_ONE);
    light->from[2] = kaleid_cos(scene->light_lean);
    light->lit     = 72;
    light->shade   = 72;
    light->outline = P(1, 100);
    light->dim     = 8;
    return KALEID_OK;
}
