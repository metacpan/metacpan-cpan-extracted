#include "kaleid/kaleidoscope.h"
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
} part;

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
    kaleid_ready shape[KALEID_SHAPES_MOST];
    uint32_t shapes, colours;
    int32_t edge;
} moment;

static void how_read(kaleid_how *how, const kaleid_how *given)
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
        how->side = KALEID_SIDE_DEFAULT;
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
    uint32_t i;
    int code = KALEID_OK;

    if (out)
        *out = NULL;
    if (!out || !colours || !links || !count || count > KALEID_LINKS_MOST)
        return KALEID_E_ARGUMENT;
    how_read(&how, given);
    if (!side_allowed(how.wide) || !side_allowed(how.tall) || how.rate_upper > 0x7FFFFFFFu || how.seconds > 3600 || how.quality > 100)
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
    k->blend_seconds = count > 1 ? blend : 0;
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
        p->frames = (uint32_t)own;
        p->begins = (uint32_t)frames;
        frames   += own;
        seconds  += length;
        code = kaleid_scene_make(&p->scene, links[i].seed, links[i].len, colours->count);
        if (code == KALEID_OK && choice)
            p->scene.choice = *choice;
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

    one.seed    = seed;
    one.len     = len;
    one.seconds = 0;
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

int kaleid_part_of(kaleid *k, uint32_t which, uint32_t side, const kaleid_scene **scene, const kaleid_arrangement **a,
                   uint32_t *frames, uint32_t *begins)
{
    folded *f;
    int code;

    if (!k || which >= k->parts)
        return KALEID_E_ARGUMENT;
    code = fold_for(k, &k->part[which], side, &f);
    if (code != KALEID_OK)
        return code;
    if (scene)
        *scene = &k->part[which].scene;
    if (a)
        *a = &f->arrangement;
    if (frames)
        *frames = k->part[which].frames;
    if (begins)
        *begins = k->part[which].begins;
    return KALEID_OK;
}

int kaleid_arrangement_of(kaleid *k, uint32_t side, const kaleid_arrangement **a)
{
    return a ? kaleid_part_of(k, 0, side, NULL, a, NULL, NULL) : KALEID_E_ARGUMENT;
}

int kaleid_fold_of(kaleid *k, uint32_t side, uint32_t i, uint32_t j, int32_t *u, int32_t *v)
{
    folded *f;
    int code;

    if (!k || !u || !v)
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

static void moment_made(moment *m, const kaleid *k, const part *p, uint32_t local, const folded *f)
{
    uint32_t phase = kaleid_phase(local, p->frames), s;
    int32_t along = f->arrangement.box_along, across = f->arrangement.box_across;
    kaleid_slid now;

    m->shapes  = p->scene.shapes;
    m->colours = k->palette.count;
    m->edge    = f->edge;
    kaleid_ground_at(&m->ground, &p->scene.ground, phase, along, across);
    kaleid_slide_at(&now, &p->scene.slide, phase, along, across);
    for (s = 0; s < m->shapes; s++) {
        kaleid_placed at;

        kaleid_path_at(&at, &p->scene.path[s], &now, phase);
        kaleid_shape_ready(&m->shape[s], &p->scene.shape[s], &at, f->edge);
    }
}

/* The one function that draws a point: the ground, then each shape in
 * turn, back to front, laid over it. Nothing of a pixel's place is used
 * but its cell point.
 *
 * The shapes are looked at from the front first. One that covers the
 * point whole hides the ground and every shape behind it, and none of
 * those is worked out: the picture is the same, and is sooner drawn. */
static void drawn(kaleid_weights *w, const moment *m, int32_t u, int32_t v)
{
    int32_t edge = m->edge;
    int32_t distance[KALEID_SHAPES_MOST];
    uint32_t cover[KALEID_SHAPES_MOST], s, from = 0, hidden = 0;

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

/* What is showing at a frame of the chain: one seed, or over the last
 * frames of a seed that seed and the next, with how much of the next.
 * Each plays its own loop, and the next is at the end of its loop while it
 * comes in, so that it is at its beginning when it is all there is. */
typedef struct {
    part *of[2];
    uint32_t local[2];
    folded *fold[2];
    moment at[2];
    uint32_t layers, cover;
} showing;

static int shown(kaleid *k, uint32_t number, uint32_t side, showing *s)
{
    uint32_t which = 0, layer;
    int code;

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
    for (layer = 0; layer < s->layers; layer++) {
        code = fold_for(k, s->of[layer], side, &s->fold[layer]);
        if (code != KALEID_OK)
            return code;
        moment_made(&s->at[layer], k, s->of[layer], s->local[layer], s->fold[layer]);
    }
    return KALEID_OK;
}

/* The weights of one pixel of what is showing. */
static void pixel_drawn(kaleid_weights *w, const showing *s, size_t pixel)
{
    drawn(w, &s->at[0], s->fold[0]->cell[2 * pixel], s->fold[0]->cell[2 * pixel + 1]);
    if (s->layers > 1) {
        kaleid_weights next;

        drawn(&next, &s->at[1], s->fold[1]->cell[2 * pixel], s->fold[1]->cell[2 * pixel + 1]);
        kaleid_weights_mix(w, &next, s->cover, s->at[0].colours);
    }
}

int kaleid_frame(kaleid *k, uint32_t number, uint32_t side, uint8_t *rgba)
{
    showing s;
    size_t pixel, pixels;
    int code;

    if (!k || !rgba)
        return KALEID_E_ARGUMENT;
    code = shown(k, number, side, &s);
    if (code != KALEID_OK)
        return code;
    pixels = (size_t)s.fold[0]->wide * s.fold[0]->high;
    for (pixel = 0; pixel < pixels; pixel++) {
        kaleid_weights w;

        pixel_drawn(&w, &s, pixel);
        kaleid_weights_pixel(rgba + 4 * pixel, &w, &k->palette);
    }
    return KALEID_OK;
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
    if (i >= s.fold[0]->wide || j >= s.fold[0]->high)
        return KALEID_E_ARGUMENT;
    pixel_drawn(w, &s, (size_t)j * s.fold[0]->wide + i);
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
    drawn(w, m, u, v);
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
    if (code == KALEID_OK)
        code = weights_at(s.fold[0], &s.at[0], p, &w);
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

int kaleid_mirrors_hold(kaleid *k, uint32_t number, uint32_t side, kaleid_held *report)
{
    showing s;
    uint32_t layer, wall, i, j;
    uint8_t *frame;
    int code;

    if (report)
        memset(report, 0, sizeof *report);
    if (!k || !report)
        return KALEID_E_ARGUMENT;
    code = shown(k, number, side, &s);
    if (code != KALEID_OK)
        return code;
    frame = s.fold[0] == &s.of[0]->own ? k->frame : kaleid_take((size_t)s.fold[0]->wide * s.fold[0]->high * 4);
    if (!frame)
        return KALEID_E_MEMORY;
    /* Each seed that is showing is checked by itself: its own picture as
     * it is drawn, and then for each of its walls and every pixel the
     * picture at the pixel's image in that wall. Two seeds part way
     * through a transition are two kaleidoscopes, each with mirrors of its
     * own, and what is seen is a blend of the two. */
    for (layer = 0; layer < s.layers && code == KALEID_OK; layer++) {
        const folded *f = s.fold[layer];
        const moment *m = &s.at[layer];
        kaleid_arrangement mirrors = f->arrangement;
        size_t pixel, pixels = (size_t)f->wide * f->high;

        for (pixel = 0; pixel < pixels; pixel++) {
            kaleid_weights w;

            drawn(&w, m, f->cell[2 * pixel], f->cell[2 * pixel + 1]);
            kaleid_weights_pixel(frame + 4 * pixel, &w, &k->palette);
        }
        if (k->moved && !layer)
            kaleid_wall_moved(&mirrors, (unsigned)k->moved_wall, k->moved_by);
        for (wall = 0; wall < f->arrangement.walls && code == KALEID_OK; wall++)
            for (j = 0; j < f->high && code == KALEID_OK; j++)
                for (i = 0; i < f->wide; i++) {
                    const uint8_t *pixel_at = frame + ((size_t)j * f->wide + i) * 4;
                    kaleid_point p, image;
                    kaleid_weights w;
                    uint8_t at[4];

                    kaleid_point_of_place(&p, &mirrors, f->wide, f->high, i, j);
                    kaleid_image(&image, &mirrors, wall, &p);
                    code = weights_at(f, m, &image, &w);
                    if (code != KALEID_OK)
                        break;
                    kaleid_weights_pixel(at, &w, &k->palette);
                    report->compared++;
                    if (memcmp(pixel_at, at, 4) != 0) {
                        if (!report->differ) {
                            report->first_wall = report->walls + wall;
                            report->first_i = i;
                            report->first_j = j;
                            memcpy(report->first_pixel, pixel_at, 4);
                            memcpy(report->first_image, at, 4);
                        }
                        report->differ++;
                    }
                }
        report->walls += f->arrangement.walls;
    }
    if (frame != k->frame)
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
