#include "kaleid/kaleidoscope.h"
#include "kaleid/threads.h"
#include "kaleid/fixed.h"
#include "kaleid/random.h"

#include <string.h>

/* The fold of every pixel of a frame of one size: its cell point, eight
 * bytes a pixel. side is the shorter of how wide and how high it is. */
typedef struct {
    uint32_t side, wide, high;
    kaleid_arrangement arrangement;
    int32_t *cell;
    int32_t edge;               /* one pixel of the frame, in lengths of the cell */
} folded;

/* One seed of a chain: what it chose, how long it plays, where in the
 * chain it begins, and its fold at the kaleidoscope's own side and at one
 * other. */
typedef struct {
    kaleid_scene scene;
    uint32_t frames, begins;
    folded own, other;
    /* A solid seed, which is 1 here, has a scene in space and a room, and
     * no fold. A seed seen down a tube, which is 2, has its flat scene, a
     * tube and what it chose of the tube, and no fold either. */
    int solid;
    kaleid_scene3 scene3;
    kaleid_room room;
    kaleid_tube tube;
    kaleid_tube_choice down;
    int32_t along, across;      /* how far a tube's flat picture is laid out */
    uint32_t motion;            /* how many times its shapes or solids go through their motions in the loop */
    uint32_t still;             /* whether its eye stays where it begins */
} part;

#define IS_SOLID 1
#define IS_TUBE  2
#define IS_REALM 3      /* a realm of a kaleidoscope that zooms in: its flat scene and its mirrors stood on end, as a tube has them */

/* The size a tube's flat picture is laid out for, whatever size it is
 * drawn at: a seed seen down a tube is the same at every size. */
#define TUBE_LAID_FOR 1080

struct kaleid {
    kaleid_how how;
    kaleid_colours colours;     /* as they were given */
    kaleid_colours palette;     /* and with ink and light after them */
    uint32_t frames;            /* of the whole chain */
    uint32_t seconds;
    uint32_t parts, blend;      /* blend is the frames of each transition */
    uint32_t blend_seconds;
    part *part;
    uint8_t *frame;             /* a frame at the kaleidoscope's own side */
    int moved, moved_wall;      /* a wall of check one moved, for its control */
    int32_t moved_by;
    int frames_answer;
};

/* A scene at one frame: the ground and every shape made ready. */
typedef struct {
    kaleid_ground_ready ground;
    kaleid_ready shape[KALEID_SHAPES_HELD];
    uint32_t shapes, colours;
    int32_t edge;
} moment;

/* A solid scene at one frame: every solid as it stands, the eye, the
 * light, and how a ray is followed. */
typedef struct {
    const kaleid_room *room;
    /* For a seed seen down a tube, its tube: the eye is then the tube's,
     * and no solid is in it. */
    const kaleid_tube *tube;
    kaleid_solid solid[KALEID_BODIES_HELD];
    uint32_t solids, colours;
    kaleid_eye eye;
    kaleid_light light;
    kaleid_sight sight;
} moment3;

static void how_read(kaleid_how *how, const kaleid_how *given, uint32_t side)
{
    uint32_t size = 0;

    memset(how, 0, sizeof *how);
    if (given) {
        memcpy(&size, given, sizeof size);
        memcpy(how, given, (size < sizeof *how ? size : sizeof *how) & ~(size_t)3);
    }
    how->size = (uint32_t)sizeof *how;
    /* A frame is square unless it is said how wide or how tall it is. */
    if (!how->side)
        how->side = side;
    if (!how->depth)
        how->depth = KALEID_DEPTH_DEFAULT;
    if (!how->threads) {
        /* As many as the machine runs at once, less what that is over
         * the most that are used unsaid. */
        uint32_t here = kaleid_threads_here();

        how->threads = here - (here > KALEID_THREADS_UNSAID) * (here - KALEID_THREADS_UNSAID);
    }
    if (!how->wide)
        how->wide = how->side;
    if (!how->tall)
        how->tall = how->side;
    how->side = how->wide < how->tall ? how->wide : how->tall;
    if (!how->rate_upper && !how->rate_lower)
        how->rate_upper = KALEID_RATE_DEFAULT;
    if (!how->rate_lower)
        how->rate_lower = 1;
    if (!how->seconds)
        how->seconds = KALEID_SECONDS_DEFAULT;
    if (!how->quality)
        how->quality = KALEID_QUALITY_DEFAULT;
}

static int side_allowed(uint32_t side)
{
    return side >= 16 && side <= 4096 && !(side & 1);
}

/* The fold of every pixel, worked out once. */
static int fold_made(folded *f, const kaleid_choice *choice, uint32_t wide, uint32_t high)
{
    uint32_t i, j;
    int code;

    code = kaleid_choice_framed(&f->arrangement, choice, wide, high);
    if (code != KALEID_OK)
        return code;
    f->cell = kaleid_take((size_t)wide * high * 8);
    if (!f->cell)
        return KALEID_E_MEMORY;
    f->side = wide < high ? wide : high;
    f->wide = wide;
    f->high = high;
    f->edge = (int32_t)(((int64_t)KALEID_UNITS * 65536 * 2 + f->arrangement.length) / ((int64_t)f->arrangement.length * 2));
    for (j = 0; j < high; j++)
        for (i = 0; i < wide; i++) {
            kaleid_point p;
            int32_t *cell = f->cell + ((size_t)j * wide + i) * 2;

            kaleid_point_of_place(&p, &f->arrangement, wide, high, i, j);
            code = kaleid_fold(&p, &f->arrangement, NULL);
            if (code != KALEID_OK)
                return code;
            kaleid_cell_point(&cell[0], &cell[1], &f->arrangement, &p);
        }
    return KALEID_OK;
}

static void fold_freed(folded *f)
{
    kaleid_give(f->cell);
    memset(f, 0, sizeof *f);
}

int kaleid_make_chain(kaleid **out, const kaleid_colours *colours, const kaleid_link *links, uint32_t count,
                      uint32_t blend, const kaleid_how *given, const kaleid_choice *choice)
{
    kaleid *k;
    kaleid_how how;
    uint64_t frames = 0, seconds = 0;
    uint32_t i, solid = 0;
    int code = KALEID_OK;

    if (out)
        *out = NULL;
    if (!out || !colours || !links || !count || count > KALEID_LINKS_MOST)
        return KALEID_E_ARGUMENT;
    /* A seed is one kind, and every seed of a zoom is a realm: neither
     * solid nor seen down a tube. */
    for (i = 0; i < count; i++) {
        solid |= links[i].solid | links[i].tube << 1;
        if (links[i].solid && links[i].tube)
            return KALEID_E_ARGUMENT;
    }
    how_read(&how, given, solid & 1 ? KALEID_SOLID_SIDE_DEFAULT : KALEID_SIDE_DEFAULT);
    if (!side_allowed(how.wide) || !side_allowed(how.tall) || how.depth > KALEID_DEPTH_MOST || how.threads > KALEID_THREADS_MOST || (how.zoom && how.zoom != 2 && how.zoom != 4 && how.zoom != 8)
        || (how.zoom && solid) || how.rate_upper > 0x7FFFFFFFu || how.seconds > 3600 || how.quality > 100)
        return KALEID_E_ARGUMENT;
    k = kaleid_take(sizeof *k);
    if (!k)
        return KALEID_E_MEMORY;
    memset(k, 0, sizeof *k);
    k->how     = how;
    k->colours = *colours;
    if (!kaleid_palette(&k->palette, colours)) {
        kaleid_free(k);
        return KALEID_E_ARGUMENT;
    }
    k->parts   = count;
    k->part    = kaleid_take((size_t)count * sizeof *k->part);
    if (!k->part) {
        kaleid_free(k);
        return KALEID_E_MEMORY;
    }
    memset(k->part, 0, (size_t)count * sizeof *k->part);
    /* A chain of one has nothing to blend into. */
    k->blend_seconds = count > 1 && !how.zoom ? blend : 0;
    k->blend = (uint32_t)((uint64_t)k->blend_seconds * how.rate_upper / how.rate_lower);
    for (i = 0; i < count && code == KALEID_OK; i++) {
        part *p = &k->part[i];
        uint64_t length = links[i].seconds ? links[i].seconds : how.seconds;
        uint64_t own = length * how.rate_upper / how.rate_lower;

        /* Each seed plays for a frame at least, and for as long as the
         * transition into the next at least. */
        if ((!links[i].seed && links[i].len) || length > 3600 || own < 1 || own < k->blend) {
            code = KALEID_E_ARGUMENT;
            break;
        }
        if (links[i].motion > KALEID_MOTION_MOST + 1 || links[i].eye > KALEID_EYE_ROUND) {
            code = KALEID_E_ARGUMENT;
            break;
        }
        p->motion = links[i].motion ? links[i].motion - 1 : 1;
        p->still  = links[i].eye == KALEID_EYE_STILL;
        p->frames = (uint32_t)own;
        p->begins = (uint32_t)frames;
        frames   += own;
        seconds  += length;
        if (links[i].solid) {
            /* Mirrors in space: a scene and a room, and nothing folded. */
            p->solid = IS_SOLID;
            code = links[i].named > KALEID_ROOMS ? KALEID_E_ARGUMENT
                 : kaleid_scene3_make_said(&p->scene3, links[i].seed, links[i].len, colours->count, (int)links[i].named - 1, links[i].copies, 0,
                                           links[i].solids, links[i].lens);
            if (code == KALEID_OK)
                code = kaleid_scene3_room(&p->room, &p->scene3);
            continue;
        }
        code = kaleid_scene_make_said(&p->scene, links[i].seed, links[i].len, colours->count, 0, links[i].named, links[i].copies, links[i].shapes);
        if (code == KALEID_OK && choice)
            p->scene.choice = *choice;
        if (code == KALEID_OK && how.zoom) {
            /* A realm: its mirrors stood on end as a tube's are, which is
             * how a place is brought into its cell, and nothing folded. */
            kaleid_arrangement mirrors;

            memset(&mirrors, 0, sizeof mirrors);
            p->solid = IS_REALM;
            code = kaleid_choice_framed(&mirrors, &p->scene.choice, TUBE_LAID_FOR, TUBE_LAID_FOR);
            if (code == KALEID_OK)
                code = kaleid_tube_made(&p->tube, &mirrors, KALEID_ONE);
            p->along  = mirrors.box_along;
            p->across = mirrors.box_across;
            continue;
        }
        if (code == KALEID_OK && links[i].tube) {
            /* Seen down a tube: its mirrors stood on end, and nothing
             * folded. */
            kaleid_arrangement mirrors;

            memset(&mirrors, 0, sizeof mirrors);
            p->solid = IS_TUBE;
            kaleid_tube_chosen(&p->down, links[i].seed, links[i].len);
            if (links[i].length)
                p->down.length = (int32_t)links[i].length;
            code = links[i].length > KALEID_TUBE_MOST || (links[i].length && links[i].length < KALEID_TUBE_LEAST)
                || links[i].lens > KALEID_LENS_MOST || (links[i].lens && links[i].lens < KALEID_LENS_LEAST) ? KALEID_E_ARGUMENT
                 : kaleid_choice_framed(&mirrors, &p->scene.choice, TUBE_LAID_FOR, TUBE_LAID_FOR);
            if (code == KALEID_OK)
                code = kaleid_tube_made(&p->tube, &mirrors, (int32_t)((int64_t)p->down.length * KALEID_ONE / 100));
            p->along  = mirrors.box_along;
            p->across = mirrors.box_across;
            /* Its lens as it is said, or the tube's own. */
            p->down.lens = links[i].lens ? (int32_t)links[i].lens : kaleid_tube_lens(&p->tube, &p->down);
            continue;
        }
        if (code == KALEID_OK)
            code = fold_made(&p->own, &p->scene.choice, how.wide, how.tall);
    }
    if (code == KALEID_OK && (frames > 0x7FFFFFFFu || frames * how.rate_lower > 0xFFFFFFFFu))
        code = KALEID_E_ARGUMENT;
    if (code == KALEID_OK && !(k->frame = kaleid_take((size_t)how.wide * how.tall * 4)))
        code = KALEID_E_MEMORY;
    if (code != KALEID_OK) {
        kaleid_free(k);
        return code;
    }
    k->frames  = (uint32_t)frames;
    k->seconds = (uint32_t)seconds;
    *out = k;
    return KALEID_OK;
}

int kaleid_make_with(kaleid **out, const kaleid_colours *colours, const uint8_t *seed, size_t len,
                     const kaleid_how *given, const kaleid_choice *choice)
{
    kaleid_link one;

    memset(&one, 0, sizeof one);
    one.seed    = seed;
    one.len     = len;
    return kaleid_make_chain(out, colours, &one, 1, 0, given, choice);
}

int kaleid_make(kaleid **out, const kaleid_colours *colours, const uint8_t *seed, size_t len, const kaleid_how *how)
{
    return kaleid_make_with(out, colours, seed, len, how, NULL);
}

void kaleid_free(kaleid *k)
{
    uint32_t i;

    if (!k)
        return;
    for (i = 0; k->part && i < k->parts; i++) {
        fold_freed(&k->part[i].own);
        fold_freed(&k->part[i].other);
    }
    kaleid_give(k->part);
    kaleid_give(k->frame);
    kaleid_give(k);
}

uint32_t kaleid_frames_of(const kaleid *k) { return k ? k->frames : 0; }
uint32_t kaleid_seconds_of(const kaleid *k) { return k ? k->seconds : 0; }
uint32_t kaleid_parts_of(const kaleid *k) { return k ? k->parts : 0; }
uint32_t kaleid_blend_of(const kaleid *k) { return k ? k->blend : 0; }
uint32_t kaleid_blend_seconds_of(const kaleid *k) { return k ? k->blend_seconds : 0; }
const kaleid_how *kaleid_how_of(const kaleid *k) { return k ? &k->how : NULL; }
const kaleid_scene *kaleid_scene_of(const kaleid *k) { return k ? &k->part[0].scene : NULL; }
const kaleid_colours *kaleid_colours_of(const kaleid *k) { return k ? &k->colours : NULL; }
int kaleid_frames_answer(const kaleid *k) { return k ? k->frames_answer : 0; }

int kaleid_size_of(const kaleid *k, uint32_t side, uint32_t *wide, uint32_t *high)
{
    uint32_t longer, across, down;

    if (!k)
        return KALEID_E_ARGUMENT;
    across = k->how.wide;
    down   = k->how.tall;
    if (side && side != k->how.side) {
        /* The same shape: the longer side in the same part to the
         * shorter, brought to the nearest even number. */
        if (!side_allowed(side))
            return KALEID_E_ARGUMENT;
        longer = (uint32_t)(((uint64_t)side * (across > down ? across : down) / k->how.side + 1) & ~(uint64_t)1);
        if (longer > 4096)
            return KALEID_E_ARGUMENT;
        across = k->how.wide >= k->how.tall ? longer : side;
        down   = k->how.wide >= k->how.tall ? side : longer;
    }
    if (wide)
        *wide = across;
    if (high)
        *high = down;
    return KALEID_OK;
}

/* The fold of a part for a side: its own, or a second that is kept until
 * another side is asked for. */
static int fold_for(kaleid *k, part *p, uint32_t side, folded **f)
{
    uint32_t wide, high;
    int code;

    if (!side || side == k->how.side) {
        *f = &p->own;
        return KALEID_OK;
    }
    code = kaleid_size_of(k, side, &wide, &high);
    if (code != KALEID_OK)
        return code;
    if (p->other.side != side) {
        fold_freed(&p->other);
        code = fold_made(&p->other, &p->scene.choice, wide, high);
        if (code != KALEID_OK) {
            fold_freed(&p->other);
            return code;
        }
    }
    *f = &p->other;
    return KALEID_OK;
}

int kaleid_part_solid(const kaleid *k, uint32_t which, const kaleid_scene3 **scene, const kaleid_room **room)
{
    if (!k || which >= k->parts || k->part[which].solid != IS_SOLID)
        return 0;
    if (scene)
        *scene = &k->part[which].scene3;
    if (room)
        *room = &k->part[which].room;
    return 1;
}

int kaleid_part_moves(const kaleid *k, uint32_t which, uint32_t *motion, uint32_t *still, uint32_t *lens)
{
    const part *p;

    if (!k || which >= k->parts || !motion || !still || !lens)
        return 0;
    p = &k->part[which];
    *motion = p->motion;
    *still  = p->still;
    *lens   = p->solid == IS_SOLID ? (uint32_t)p->scene3.lens_said : p->solid == IS_TUBE ? (uint32_t)p->down.lens : 0;
    return 1;
}

int kaleid_part_realm(const kaleid *k, uint32_t which, const kaleid_scene **scene)
{
    if (!k || which >= k->parts || k->part[which].solid != IS_REALM)
        return 0;
    if (scene)
        *scene = &k->part[which].scene;
    return 1;
}

int kaleid_part_tube(const kaleid *k, uint32_t which, const kaleid_scene **scene, const kaleid_tube **tube, uint32_t *length)
{
    if (!k || which >= k->parts || k->part[which].solid != IS_TUBE)
        return 0;
    if (scene)
        *scene = &k->part[which].scene;
    if (tube)
        *tube = &k->part[which].tube;
    if (length)
        *length = (uint32_t)k->part[which].down.length;
    return 1;
}

int kaleid_part_of(kaleid *k, uint32_t which, uint32_t side, const kaleid_scene **scene, const kaleid_arrangement **a,
                   uint32_t *frames, uint32_t *begins)
{
    folded *f = NULL;
    int code;

    if (!k || which >= k->parts)
        return KALEID_E_ARGUMENT;
    /* A solid seed has no flat scene and no arrangement to give, and a
     * seed seen down a tube gives neither here. */
    code = k->part[which].solid ? kaleid_size_of(k, side, NULL, NULL) : fold_for(k, &k->part[which], side, &f);
    if (code != KALEID_OK)
        return code;
    if (scene)
        *scene = f ? &k->part[which].scene : NULL;
    if (a)
        *a = f ? &f->arrangement : NULL;
    if (frames)
        *frames = k->part[which].frames;
    if (begins)
        *begins = k->part[which].begins;
    return KALEID_OK;
}

int kaleid_arrangement_of(kaleid *k, uint32_t side, const kaleid_arrangement **a)
{
    /* A solid seed has a room, and no mirrors on a plane. */
    return a && k && !k->part[0].solid ? kaleid_part_of(k, 0, side, NULL, a, NULL, NULL) : KALEID_E_ARGUMENT;
}

int kaleid_fold_of(kaleid *k, uint32_t side, uint32_t i, uint32_t j, int32_t *u, int32_t *v)
{
    folded *f;
    int code;

    if (!k || !u || !v || k->part[0].solid)
        return KALEID_E_ARGUMENT;
    code = fold_for(k, &k->part[0], side, &f);
    if (code != KALEID_OK)
        return code;
    if (i >= f->wide || j >= f->high)
        return KALEID_E_ARGUMENT;
    *u = f->cell[((size_t)j * f->wide + i) * 2];
    *v = f->cell[((size_t)j * f->wide + i) * 2 + 1];
    return KALEID_OK;
}

static void moment_made(moment *m, const kaleid *k, const part *p, uint32_t phase, int32_t along, int32_t across, int32_t edge)
{
    kaleid_slid now;
    uint32_t s;

    m->shapes  = p->scene.shapes;
    m->colours = k->palette.count;
    m->edge    = edge;
    kaleid_ground_at(&m->ground, &p->scene.ground, phase, along, across);
    kaleid_slide_at(&now, &p->scene.slide, phase, along, across);
    for (s = 0; s < m->shapes; s++) {
        kaleid_placed at;

        kaleid_path_at(&at, &p->scene.path[s], &now, phase);
        kaleid_shape_ready(&m->shape[s], &p->scene.shape[s], &at, edge);
    }
}

/* The one function that draws a point: the ground, then each shape in
 * turn, back to front, laid over it. Nothing of a pixel's place is used
 * but its cell point.
 *
 * The shapes are looked at from the front first. One that covers the
 * point whole hides the ground and every shape behind it, and none of
 * those is worked out: the picture is the same, and is sooner drawn. */
static void drawn(kaleid_weights *w, const moment *m, int32_t u, int32_t v, int32_t edge)
{
    int32_t distance[KALEID_SHAPES_HELD];
    uint32_t cover[KALEID_SHAPES_HELD], s, from = 0, hidden = 0;

    for (s = m->shapes; s-- > 0 && !hidden; ) {
        const kaleid_ready *shape = &m->shape[s];

        cover[s] = 0;
        if (kaleid_ready_beyond(shape, u, v))
            continue;
        distance[s] = kaleid_ready_distance(shape, u, v);
        cover[s]    = kaleid_cover(distance[s], edge, shape->solid);
        if (cover[s] >= 256) {
            from   = s;
            hidden = 1;
        }
    }
    if (!hidden)
        kaleid_ground_weights(w, &m->ground, u, v);
    for (s = from; s < m->shapes; s++) {
        kaleid_weights own;

        if (!cover[s])
            continue;
        kaleid_ready_weights(&own, &m->shape[s], distance[s], u, v, edge, m->colours);
        kaleid_weights_mix(w, &own, cover[s], m->colours);
    }
}

/* How far through its motions a seed is at one of its own frames. It goes
 * through them so many times in its loop: the wrap of a number without a
 * sign is the loop, so a whole number of times closes. */
static uint32_t moved(const part *p, uint32_t local)
{
    return kaleid_phase(local, p->frames) * p->motion;
}

/* What is showing at a frame of the chain: one seed, or over the last
 * frames of a seed that seed and the next, with how much of the next.
 * Each plays its own loop, and the next is at the end of its loop while it
 * comes in, so that it is at its beginning when it is all there is. */
typedef struct {
    part *of[2];
    uint32_t local[2];
    folded *fold[2];
    moment at[2];
    moment3 space[2];
    uint32_t layers, cover;
    uint32_t wide, high;        /* of the frame asked for */
    /* For a kaleidoscope that zooms in: the rings at this frame, and for
     * each the realm in it and that realm's picture made ready for a
     * pixel as wide as one is there. */
    kaleid_zoomed zoom;
    const part *realm[KALEID_RINGS_MOST];
    moment ring[KALEID_RINGS_MOST];
} showing;

/* How many colours a pixel's weights are of: those given, ink and light. */
static uint32_t k_colours(const showing *s)
{
    return s->of[0]->solid == IS_SOLID ? s->space[0].colours : s->at[0].colours;
}

/* A solid seed at one of its frames: every solid as it stands, the eye
 * and the light, and how a ray is followed in a frame of a size. */
static void moment3_made(moment3 *m, const kaleid *k, const part *p, uint32_t local, uint32_t wide, uint32_t high)
{
    m->room    = &p->room;
    m->solids  = p->scene3.solids;
    m->colours = k->palette.count;
    /* A scene and its own room, with somewhere for each to go. */
    (void)kaleid_scene3_at_each(&p->scene3, &p->room, kaleid_phase(local, p->frames) * p->motion, p->still ? 0 : kaleid_phase(local, p->frames),
                                m->solid, &m->eye, &m->light);
    m->sight.depth   = k->how.depth;
    m->sight.outline = m->light.outline;
    m->sight.grain   = kaleid_eye_grain(&m->eye, wide, high);
}

/* What a pixel of a kaleidoscope that zooms in is: the ring it is in, its
 * place brought into the cell of that ring's realm by the realm's own
 * mirrors, the realm's picture there, and the ink line between rings.
 * in and moved are for check one: a mirror the realm has not got leaves
 * the pixel as it is. */
static int drawn_ring(kaleid_weights *w, const showing *s, uint32_t i, uint32_t j, int in, int32_t moved_by)
{
    static const int32_t up[3] = { 0, 0, 1 };
    kaleid_weights ink;
    kaleid_arrived a;
    int32_t at[3] = { 0, 0, 0 };
    uint32_t inked = 0;
    unsigned ring = kaleid_zoom_ring(&s->zoom, 2 * (int32_t)i + 1 - (int32_t)s->wide, (int32_t)s->high - 1 - 2 * (int32_t)j, &at[0], &at[1], &inked);
    const part *p = s->realm[ring];
    const moment *m = &s->ring[ring];
    int code;

    if (in >= (int)p->tube.room.mirrors)
        in = -1;
    code = kaleid_tube_seen(&p->tube, at, up, in, in < 0 ? 0 : moved_by, 1, 0, &a);
    kaleid_weights_between(&ink, m->colours, m->colours - 2, m->colours - 2, 0);
    *w = ink;
    if (code != KALEID_OK)
        return code;
    drawn(w, m, a.u, a.v, s->zoom.edge[ring]);
    kaleid_weights_mix(w, &ink, inked, m->colours);
    return KALEID_OK;
}

/* What a pixel of a seed seen down a tube is: its ray followed to the end
 * of the tube, the flat picture there, and ink for each wall passed. in
 * and moved are for check one. */
static int drawn_down(kaleid_weights *w, const moment *m, const moment3 *t, uint32_t wide, uint32_t high, uint32_t i, uint32_t j,
                      int in, int32_t moved)
{
    kaleid_weights ink;
    kaleid_arrived a;
    int32_t way[3];
    int code;

    kaleid_eye_way(way, &t->eye, wide, high, i, j);
    code = kaleid_tube_seen(t->tube, t->eye.at, way, in, moved, t->sight.depth, t->sight.grain, &a);
    kaleid_weights_between(&ink, m->colours, m->colours - 2, m->colours - 2, 0);
    *w = ink;
    if (a.ended != KALEID_MET_SOLID)
        return code;
    drawn(w, m, a.u, a.v, a.edge);
    kaleid_weights_mix(w, &ink, a.dark, m->colours);
    return code;
}

/* What a pixel of a solid seed is: its ray followed, and what it met lit. */
static void drawn3(kaleid_weights *w, const moment3 *m, uint32_t wide, uint32_t high, uint32_t i, uint32_t j)
{
    kaleid_met met;
    int32_t way[3];

    kaleid_eye_way(way, &m->eye, wide, high, i, j);
    (void)kaleid_room_seen(m->room, m->solid, m->solids, m->eye.at, way, -1, 0, &m->sight, &met);
    kaleid_lit(w, &m->light, m->solid, &met, m->colours, m->sight.grain);
}

static int shown(kaleid *k, uint32_t number, uint32_t side, showing *s)
{
    uint32_t which = 0, layer;
    int code;

    code = kaleid_size_of(k, side, &s->wide, &s->high);
    if (code != KALEID_OK)
        return code;
    number %= k->frames;
    while (number >= k->part[which].begins + k->part[which].frames)
        which++;
    s->of[0]    = &k->part[which];
    s->local[0] = number - s->of[0]->begins;
    s->layers   = 1;
    s->cover    = 0;
    if (k->blend && s->local[0] + k->blend >= s->of[0]->frames) {
        /* So far into the transition, eased at both ends. */
        uint32_t left = s->of[0]->frames - s->local[0];
        uint32_t part_of = 256 * (k->blend + 1 - left) / (k->blend + 1);

        s->of[1]    = &k->part[(which + 1) % k->parts];
        s->local[1] = s->of[1]->frames - left;
        s->cover    = (part_of * part_of * (768 - 2 * part_of) + 32768) >> 16;
        s->layers   = 2;
    }
    s->zoom.rings = 0;
    if (k->how.zoom) {
        /* Zooming in: the seed whose time it is has the ring that reaches
         * past the frame, the seed after it the ring inside that, and so
         * on round the chain. Each realm goes through its motions in the
         * time the whole chain takes, so that after it every ring is the
         * ring it was. */
        unsigned bits = k->how.zoom == 2 ? 1 : k->how.zoom == 4 ? 2 : 3, ring;

        s->fold[0] = NULL;
        s->space[0].tube = NULL;
        s->at[0].colours = k->palette.count;
        (void)kaleid_zoom_at(&s->zoom, s->wide, s->high, bits, (uint32_t)(((uint64_t)s->local[0] << 16) / s->of[0]->frames));
        for (ring = 0; ring < s->zoom.rings; ring++) {
            const part *p = &k->part[(which + ring) % k->parts];

            s->realm[ring] = p;
            moment_made(&s->ring[ring], k, p, kaleid_phase(number, k->frames) * p->motion, p->along, p->across, s->zoom.edge[ring]);
        }
        return KALEID_OK;
    }
    for (layer = 0; layer < s->layers; layer++) {
        const part *p = s->of[layer];

        s->fold[layer] = NULL;
        s->space[layer].tube = NULL;
        if (p->solid == IS_SOLID) {
            moment3_made(&s->space[layer], k, p, s->local[layer], s->wide, s->high);
            continue;
        }
        if (p->solid == IS_TUBE) {
            /* The tube's eye, and the flat picture at its end, with its
             * shapes made ready for a pixel as wide as one is there. */
            moment3 *t = &s->space[layer];

            t->tube = &p->tube;
            kaleid_tube_eye(&t->eye, &p->tube, &p->down, p->still ? 0 : kaleid_phase(s->local[layer], p->frames));
            t->sight.depth = k->how.depth;
            t->sight.grain = kaleid_eye_grain(&t->eye, s->wide, s->high);
            moment_made(&s->at[layer], k, p, moved(p, s->local[layer]), p->along, p->across, kaleid_mul(t->sight.grain, p->tube.length));
            continue;
        }
        code = fold_for(k, s->of[layer], side, &s->fold[layer]);
        if (code != KALEID_OK)
            return code;
        moment_made(&s->at[layer], k, p, moved(p, s->local[layer]), s->fold[layer]->arrangement.box_along, s->fold[layer]->arrangement.box_across,
                    s->fold[layer]->edge);
    }
    return KALEID_OK;
}

int kaleid_arrived_at(kaleid *k, uint32_t number, uint32_t side, uint32_t i, uint32_t j, kaleid_arrived *out)
{
    showing s;
    int32_t way[3];
    int code;

    if (!k || !out)
        return KALEID_E_ARGUMENT;
    code = shown(k, number, side, &s);
    if (code != KALEID_OK)
        return code;
    if (!s.space[0].tube || i >= s.wide || j >= s.high)
        return KALEID_E_ARGUMENT;
    kaleid_eye_way(way, &s.space[0].eye, s.wide, s.high, i, j);
    return kaleid_tube_seen(s.space[0].tube, s.space[0].eye.at, way, -1, 0, s.space[0].sight.depth, s.space[0].sight.grain, out);
}

int kaleid_ring_at(kaleid *k, uint32_t number, uint32_t side, uint32_t i, uint32_t j, uint32_t *ring, uint32_t *realm, int32_t *x, int32_t *y,
                   uint32_t *inked)
{
    showing s;
    int code;

    if (!k || !ring || !realm || !x || !y || !inked)
        return KALEID_E_ARGUMENT;
    code = shown(k, number, side, &s);
    if (code != KALEID_OK)
        return code;
    if (!s.zoom.rings || i >= s.wide || j >= s.high)
        return KALEID_E_ARGUMENT;
    *ring  = kaleid_zoom_ring(&s.zoom, 2 * (int32_t)i + 1 - (int32_t)s.wide, (int32_t)s.high - 1 - 2 * (int32_t)j, x, y, inked);
    *realm = (uint32_t)(s.realm[*ring] - k->part);
    return KALEID_OK;
}

/* The weights of one pixel of one seed that is showing. */
static void layer_drawn(kaleid_weights *w, const showing *s, uint32_t layer, size_t pixel)
{
    if (s->zoom.rings)
        (void)drawn_ring(w, s, (uint32_t)(pixel % s->wide), (uint32_t)(pixel / s->wide), -1, 0);
    else if (s->fold[layer])
        drawn(w, &s->at[layer], s->fold[layer]->cell[2 * pixel], s->fold[layer]->cell[2 * pixel + 1], s->at[layer].edge);
    else if (s->space[layer].tube)
        (void)drawn_down(w, &s->at[layer], &s->space[layer], s->wide, s->high, (uint32_t)(pixel % s->wide), (uint32_t)(pixel / s->wide), -1, 0);
    else
        drawn3(w, &s->space[layer], s->wide, s->high, (uint32_t)(pixel % s->wide), (uint32_t)(pixel / s->wide));
}

/* The weights of one pixel of what is showing. */
static void pixel_drawn(kaleid_weights *w, const showing *s, size_t pixel)
{
    layer_drawn(w, s, 0, pixel);
    if (s->layers > 1) {
        kaleid_weights next;

        layer_drawn(&next, s, 1, pixel);
        kaleid_weights_mix(w, &next, s->cover, k_colours(s));
    }
}

/* Whether every pixel folds to where the pixel so far to its right does,
 * and the pixel so far beneath it. */
static int repeats(const folded *f, uint32_t across, uint32_t down)
{
    uint32_t i, j;

    for (j = 0; j < f->high; j++)
        for (i = 0; i < f->wide; i++) {
            const int32_t *here = &f->cell[((size_t)j * f->wide + i) * 2];

            if (i + across < f->wide && memcmp(here, here + (size_t)across * 2, 2 * sizeof *here))
                return 0;
            if (j + down < f->high && memcmp(here, here + (size_t)down * f->wide * 2, 2 * sizeof *here))
                return 0;
        }
    return 1;
}

int kaleid_tile_of(kaleid *k, uint32_t side, uint32_t *wide, uint32_t *high)
{
    folded *f;
    uint32_t along, over, turned;
    int code, kind;

    if (wide)
        *wide = 0;
    if (high)
        *high = 0;
    if (!k || !wide || !high || k->parts != 1 || k->part[0].solid)
        return KALEID_E_ARGUMENT;
    kind = k->part[0].scene.choice.kind;
    if (kind != KALEID_RECTANGLE && kind != KALEID_TRIANGLE_45)
        return KALEID_E_ARGUMENT;
    code = fold_for(k, &k->part[0], side, &f);
    if (code != KALEID_OK)
        return code;
    /* The picture comes round again after two cells each way. A cell of
     * these mirrors is whole pixels, and no longer than half the frame's
     * shorter side. Which way it lies is as the mirrors are turned: it
     * lies along the frame where the picture repeats that way, and up it
     * where it does not. */
    along  = 2 * f->arrangement.wide / KALEID_UNITS;
    over   = 2 * f->arrangement.high / KALEID_UNITS;
    turned = !(along <= f->wide && over <= f->high && repeats(f, along, over));
    *wide  = turned ? over : along;
    *high  = turned ? along : over;
    return KALEID_OK;
}

int kaleid_frame_rough(kaleid *k, uint32_t number, uint32_t side, uint32_t depth, uint8_t *rgba)
{
    uint32_t own;
    int code;

    if (!k)
        return KALEID_E_ARGUMENT;
    own = k->how.depth;
    if (depth && depth < own)
        k->how.depth = depth;
    code = kaleid_frame(k, number, side, rgba);
    k->how.depth = own;
    return code;
}

/* Rows of a frame drawn, which any number of threads may do at once: a
 * pixel is worked out from its place alone. */
typedef struct {
    const showing *s;
    const kaleid_colours *palette;
    uint8_t *rgba;
    /* For check one: which seed of those showing, and which mirror of
     * its own the picture is seen in, or under nought for the seed's own
     * picture. */
    int layer, wall;
    const kaleid *k;
} rows_asked;

static int rows_drawn(void *with, uint32_t from, uint32_t to)
{
    const rows_asked *a = with;
    size_t pixel, ends = (size_t)to * a->s->wide;

    for (pixel = (size_t)from * a->s->wide; pixel < ends; pixel++) {
        kaleid_weights w;

        pixel_drawn(&w, a->s, pixel);
        kaleid_weights_pixel(a->rgba + 4 * pixel, &w, a->palette);
    }
    return KALEID_OK;
}

int kaleid_frame(kaleid *k, uint32_t number, uint32_t side, uint8_t *rgba)
{
    showing s;
    rows_asked asked;
    int code;

    if (!k || !rgba)
        return KALEID_E_ARGUMENT;
    code = shown(k, number, side, &s);
    if (code != KALEID_OK)
        return code;
    memset(&asked, 0, sizeof asked);
    asked.s       = &s;
    asked.palette = &k->palette;
    asked.rgba    = rgba;
    return kaleid_rows_shared(k->how.threads, s.high, rows_drawn, &asked);
}

int kaleid_weights_at(kaleid *k, uint32_t number, uint32_t side, uint32_t i, uint32_t j, kaleid_weights *w)
{
    showing s;
    int code;

    if (!k || !w)
        return KALEID_E_ARGUMENT;
    code = shown(k, number, side, &s);
    if (code != KALEID_OK)
        return code;
    if (i >= s.wide || j >= s.high)
        return KALEID_E_ARGUMENT;
    pixel_drawn(w, &s, (size_t)j * s.wide + i);
    return KALEID_OK;
}

/* The weights of one seed's picture at an exact point of a frame. */
static int weights_at(const folded *f, const moment *m, const kaleid_point *p, kaleid_weights *w)
{
    kaleid_point at = *p;
    int32_t u, v;
    int code = kaleid_fold(&at, &f->arrangement, NULL);

    if (code != KALEID_OK)
        return code;
    kaleid_cell_point(&u, &v, &f->arrangement, &at);
    drawn(w, m, u, v, m->edge);
    return KALEID_OK;
}

int kaleid_colour_at(kaleid *k, uint32_t number, uint32_t side, const kaleid_point *p, uint8_t rgba[4])
{
    showing s;
    kaleid_weights w;
    int code;

    if (!k || !p || !rgba)
        return KALEID_E_ARGUMENT;
    code = shown(k, number, side, &s);
    /* A solid seed has no picture at a point of a plane. */
    if (code == KALEID_OK)
        code = s.fold[0] ? weights_at(s.fold[0], &s.at[0], p, &w) : KALEID_E_ARGUMENT;
    if (code == KALEID_OK)
        kaleid_weights_pixel(rgba, &w, &k->palette);
    return code;
}

void kaleid_check_wall_moved(kaleid *k, unsigned wall, int32_t by)
{
    if (!k)
        return;
    k->moved      = by != 0;
    k->moved_wall = (int)wall;
    k->moved_by   = by;
}

/* One pixel held to what was found at its image in a mirror. */
static void held_to(kaleid_held *report, const uint8_t *pixel_at, const uint8_t *at, uint32_t wall, uint32_t i, uint32_t j)
{
    report->compared++;
    if (memcmp(pixel_at, at, 4) == 0)
        return;
    if (!report->differ) {
        report->first_wall = report->walls + wall;
        report->first_i = i;
        report->first_j = j;
        memcpy(report->first_pixel, pixel_at, 4);
        memcpy(report->first_image, at, 4);
    }
    report->differ++;
}

/* Rows of one seed's picture: its own, or what is found at the image of
 * each pixel in one of its mirrors. */
static int rows_imaged(void *with, uint32_t from, uint32_t to)
{
    const rows_asked *a = with;
    const showing *s = a->s;
    const kaleid *k = a->k;
    const folded *f = s->fold[a->layer];
    kaleid_arrangement mirrors;
    uint32_t i, j;

    /* A flat seed's mirrors, with one of them moved for the control. */
    memset(&mirrors, 0, sizeof mirrors);
    if (f) {
        mirrors = f->arrangement;
        if (k->moved && !a->layer)
            kaleid_wall_moved(&mirrors, (unsigned)k->moved_wall, k->moved_by);
    }
    for (j = from; j < to; j++)
        for (i = 0; i < s->wide; i++) {
            uint8_t *at = a->rgba + ((size_t)j * s->wide + i) * 4;
            kaleid_weights w;
            int code;

            if (a->wall < 0) {
                layer_drawn(&w, s, (uint32_t)a->layer, (size_t)j * s->wide + i);
            } else if (s->zoom.rings) {
                /* A realm of a zoom: the pixel's place in its ring, as its
                 * image in one of that realm's mirrors. */
                code = drawn_ring(&w, s, i, j, a->wall, k->moved && a->wall == k->moved_wall ? k->moved_by : 0);
                if (code != KALEID_OK)
                    return code;
            } else if (f) {
                /* A flat seed: the picture at the image of the pixel's
                 * own middle, which is a point of the plane. */
                kaleid_point p, image;

                kaleid_point_of_place(&p, &mirrors, s->wide, s->high, i, j);
                kaleid_image(&image, &mirrors, (unsigned)a->wall, &p);
                code = weights_at(f, &s->at[a->layer], &image, &w);
                if (code != KALEID_OK)
                    return code;
            } else if (s->space[a->layer].tube) {
                /* A seed seen down a tube: what is seen along the image of
                 * the pixel's ray in one of the tube's walls. */
                code = drawn_down(&w, &s->at[a->layer], &s->space[a->layer], s->wide, s->high, i, j, a->wall,
                                  k->moved && !a->layer && a->wall == k->moved_wall ? k->moved_by : 0);
                if (code != KALEID_OK)
                    return code;
            } else {
                /* A solid seed: what is seen along the image of the
                 * pixel's own ray, which is a ray in space. */
                const moment3 *m = &s->space[a->layer];
                kaleid_met met;
                int32_t way[3];

                kaleid_eye_way(way, &m->eye, s->wide, s->high, i, j);
                code = kaleid_room_seen(m->room, m->solid, m->solids, m->eye.at, way, a->wall,
                                        k->moved && !a->layer && a->wall == k->moved_wall ? k->moved_by : 0, &m->sight, &met);
                if (code != KALEID_OK)
                    return code;
                kaleid_lit(&w, &m->light, m->solid, &met, m->colours, m->sight.grain);
            }
            kaleid_weights_pixel(at, &w, a->palette);
        }
    return KALEID_OK;
}

int kaleid_mirrors_hold(kaleid *k, uint32_t number, uint32_t side, kaleid_held *report)
{
    showing s;
    rows_asked asked;
    uint32_t layer, wall, i, j;
    uint8_t *frame, *image;
    int code;

    if (report)
        memset(report, 0, sizeof *report);
    if (!k || !report)
        return KALEID_E_ARGUMENT;
    code = shown(k, number, side, &s);
    if (code != KALEID_OK)
        return code;
    /* Two pictures: a seed's own, and what is found at its image in one
     * mirror. */
    frame = kaleid_take((size_t)s.wide * s.high * 8);
    if (!frame)
        return KALEID_E_MEMORY;
    image = frame + (size_t)s.wide * s.high * 4;
    memset(&asked, 0, sizeof asked);
    asked.s       = &s;
    asked.palette = &k->palette;
    asked.k       = k;
    /* Each seed that is showing is checked by itself: its own picture as
     * it is drawn, and then for each of its mirrors and every pixel what
     * is found at the pixel's image in that mirror. Two seeds part way
     * through a transition are two kaleidoscopes, each with mirrors of its
     * own, and what is seen is a blend of the two. */
    for (layer = 0; layer < s.layers && code == KALEID_OK; layer++) {
        uint32_t walls = s.fold[layer] ? s.fold[layer]->arrangement.walls
                       : s.space[layer].tube ? s.space[layer].tube->room.mirrors : s.zoom.rings ? 0 : s.space[layer].room->mirrors;

        /* A zoom is held in as many mirrors as the realm with the most
         * has. A pixel of a realm with fewer is held to itself for the
         * rest. */
        for (wall = 0; wall < s.zoom.rings; wall++)
            if (s.realm[wall]->tube.room.mirrors > walls)
                walls = s.realm[wall]->tube.room.mirrors;

        asked.layer = (int)layer;
        asked.wall  = -1;
        asked.rgba  = frame;
        (void)kaleid_rows_shared(k->how.threads, s.high, rows_imaged, &asked);
        asked.rgba = image;
        for (wall = 0; wall < walls && code == KALEID_OK; wall++) {
            asked.wall = (int)wall;
            code = kaleid_rows_shared(k->how.threads, s.high, rows_imaged, &asked);
            /* Held in the order of the pixels, so that the first that
             * differs is the same however the rows were shared out. */
            for (j = 0; j < s.high && code == KALEID_OK; j++)
                for (i = 0; i < s.wide; i++)
                    held_to(report, frame + ((size_t)j * s.wide + i) * 4, image + ((size_t)j * s.wide + i) * 4, wall, i, j);
        }
        report->walls += walls;
    }
    kaleid_give(frame);
    return code;
}

/* Used by the video, which draws every frame at the kaleidoscope's own
 * side into the kaleidoscope's own room. */
uint8_t *kaleid_own_frame(kaleid *k, uint32_t number);
void kaleid_frames_answered(kaleid *k, int answer);

uint8_t *kaleid_own_frame(kaleid *k, uint32_t number)
{
    return kaleid_frame(k, number, 0, k->frame) == KALEID_OK ? k->frame : NULL;
}

void kaleid_frames_answered(kaleid *k, int answer)
{
    k->frames_answer = answer;
}
