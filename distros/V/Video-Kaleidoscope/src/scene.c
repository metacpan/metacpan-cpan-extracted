#include "kaleid/scene.h"
#include "kaleid/random.h"
#include "kaleid/fixed.h"

#include <string.h>

/* A part of one as 16.16: 0.15 is P(15, 100). */
#define P(upper, lower) ((int32_t)(((int64_t)(upper) * 65536) / (lower)))

/* Every range a seed draws from, in one table. Sizes are parts of the
 * cell's length, before a shape's rank is counted. */
enum {
    R_SOLID, R_DISC, R_RING, R_RING_WIDTH, R_BAR, R_BAR_WIDTH, R_POLYGON, R_PETAL, R_PETAL_APART,
    R_CRESCENT, R_CRESCENT_BITE, R_CROSS, R_CROSS_WIDTH, R_STAR, R_STAR_INNER, R_FLOWER, R_FLOWER_LOBE,
    R_RHOMBUS, R_RHOMBUS_ACROSS, R_DROP, R_DROP_LONG, R_ARC, R_ARC_WIDTH, R_PIE, R_PIE_OPEN,
    R_RIM, R_BANDS, R_HOLLOW, R_SHADE, R_INSET,
    R_MIDDLE_X, R_MIDDLE_Y, R_REACH_X, R_REACH_Y, R_TIMES, R_SPIN, R_SWELLS, R_DEPTH,
    R_SLIDE, R_SLIDE_ROCK,
    R_GROUND_WAVES, R_GROUND_TURNS, R_GROUND_DEPTH, R_GROUND_DRIFT, R_SHAPES, R_COUNT
};
const kaleid_range kaleid_ranges[] = {
    { "solid",         170,          225 },
    { "disc",          P(5, 100),    P(13, 100) },
    { "ring",          P(7, 100),    P(20, 100) },
    { "ring width",    P(2, 100),    P(5, 100) },
    { "bar",           P(8, 100),    P(26, 100) },
    { "bar width",     P(2, 100),    P(5, 100) },
    { "polygon",       P(5, 100),    P(15, 100) },
    { "petal",         P(8, 100),    P(20, 100) },
    { "petal apart",   P(40, 100),   P(75, 100) },
    { "crescent",      P(6, 100),    P(17, 100) },
    { "crescent bite", P(60, 100),   P(85, 100) },
    { "cross",         P(6, 100),    P(18, 100) },
    { "cross width",   P(2, 100),    P(5, 100) },
    { "star",          P(6, 100),    P(16, 100) },
    { "star inner",    P(30, 100),   P(65, 100) },
    { "flower",        P(6, 100),    P(16, 100) },
    { "flower lobe",   P(28, 100),   P(42, 100) },
    { "rhombus",       P(6, 100),    P(17, 100) },
    { "rhombus across", P(35, 100),  P(75, 100) },
    { "drop",          P(4, 100),    P(10, 100) },
    { "drop long",     P(160, 100),  P(280, 100) },
    { "arc",           P(7, 100),    P(20, 100) },
    { "arc width",     P(2, 100),    P(5, 100) },
    { "pie",           P(8, 100),    P(20, 100) },
    { "pie open",      P(10, 100),   P(35, 100) },
    { "rim",           P(6, 1000),   P(14, 1000) },
    { "bands",         2,            5 },
    { "hollow",        P(18, 100),   P(40, 100) },
    { "shade",         80,           160 },
    { "inset",         P(30, 100),   P(60, 100) },
    { "middle x",      -KALEID_FIELD, KALEID_FIELD },
    { "middle y",      -KALEID_FIELD, KALEID_FIELD },
    { "reach x",       P(2, 100),    P(12, 100) },
    { "reach y",       P(2, 100),    P(12, 100) },
    { "times",         -2,           2 },
    { "spin",          -2,           2 },
    { "swells",        0,            2 },
    { "depth",         P(0, 100),    P(20, 100) },
    { "slide",         P(10, 100),   P(25, 100) },
    { "slide rock",    0,            357913941 },
    { "ground waves",  1,            4 },
    { "ground turns",  -2,           2 },
    { "ground depth",  P(20, 100),   P(50, 100) },
    { "ground drift",  -1,           1 },
    { "shapes",        KALEID_SHAPES_LEAST, KALEID_SHAPES_MOST }
};
const unsigned kaleid_ranges_count = R_COUNT;

static int32_t drawn(kaleid_stream *s, int range)
{
    return kaleid_stream_between(s, kaleid_ranges[range].least, kaleid_ranges[range].most);
}

/* The parts of the frame's side a chamber's length may be, and the shapes
 * a rectangle may have. */
static const uint32_t parts[6][2]  = { { 1, 2 }, { 2, 5 }, { 1, 3 }, { 1, 4 }, { 1, 5 }, { 1, 6 } };
static const uint32_t shapes[4][2] = { { 1, 1 }, { 3, 4 }, { 2, 3 }, { 1, 2 } };

const char *kaleid_kind_name(int kind)
{
    static const char *const names[KALEID_KINDS] = { "rosette", "rectangle", "45-45-90", "60-60-60", "30-60-90" };

    return kind >= 0 && kind < KALEID_KINDS ? names[kind] : "unknown";
}

/* Colours are dealt and not drawn: shuffled and handed out in turn, and
 * shuffled again when all have been handed out. So every colour is used
 * before any is used twice. */
typedef struct {
    kaleid_stream stream;
    uint32_t count, at;
    unsigned order[KALEID_COLOURS_MOST];
} dealer;

static void shuffled(dealer *d)
{
    uint32_t i;

    for (i = 0; i < d->count; i++)
        d->order[i] = i;
    for (i = d->count - 1; i > 0; i--) {
        uint32_t j = kaleid_stream_below(&d->stream, i + 1);
        unsigned t = d->order[i];

        d->order[i] = d->order[j];
        d->order[j] = t;
    }
    d->at = 0;
}

static unsigned dealt(dealer *d)
{
    if (d->at >= d->count)
        shuffled(d);
    return d->order[d->at++];
}

/* The ranges each kind of flat shape takes its two sizes from, whether a
 * kind can be a band along its own edge, and whether its second size is a
 * part of its first. The flat scene has the same tables in its own
 * drawing, which is not touched: its bytes are promised. */
static const int flat_size[KALEID_SHAPES]    = { R_DISC, R_RING, R_BAR, R_POLYGON, R_PETAL, R_CRESCENT, R_CROSS, R_STAR, R_FLOWER, R_RHOMBUS, R_DROP, R_ARC, R_PIE };
static const int flat_other[KALEID_SHAPES]   = { R_DISC, R_RING_WIDTH, R_BAR_WIDTH, R_POLYGON, R_PETAL_APART, R_CRESCENT_BITE, R_CROSS_WIDTH,
                                                 R_STAR_INNER, R_FLOWER_LOBE, R_RHOMBUS_ACROSS, R_DROP_LONG, R_ARC_WIDTH, R_PIE_OPEN };
static const int flat_hollows[KALEID_SHAPES] = { 1, 0, 0, 1, 1, 0, 0, 1, 1, 1, 1, 0, 1 };
static const int flat_shares[KALEID_SHAPES]  = { 0, 0, 0, 0, 1, 1, 0, 1, 1, 1, 1, 0, 1 };

int kaleid_flat_hollows(int kind)
{
    return kind >= 0 && kind < KALEID_SHAPES ? flat_hollows[kind] : 0;
}

void kaleid_flat_drawn(kaleid_shape *s, kaleid_stream *stream, uint32_t tenths)
{
    const kaleid_range *sizes, *others;
    int32_t size, other;

    memset(s, 0, sizeof *s);
    s->kind  = (int)kaleid_stream_below(stream, KALEID_SHAPES);
    s->sides = 3 + kaleid_stream_below(stream, 6);
    size     = (int32_t)kaleid_stream_below(stream, 65536);
    other    = (int32_t)kaleid_stream_below(stream, 65536);
    sizes    = &kaleid_ranges[flat_size[s->kind]];
    others   = &kaleid_ranges[flat_other[s->kind]];
    s->size  = (int32_t)((int64_t)(sizes->least + kaleid_mul(size, sizes->most - sizes->least)) * tenths / 10);
    s->other = others->least + kaleid_mul(other, others->most - others->least);
    s->other = flat_shares[s->kind] ? kaleid_mul(s->size, s->other) : (int32_t)((int64_t)s->other * tenths / 10);
    s->how_far = 256;
    s->solid   = 256;
}

int kaleid_scene_make_with(kaleid_scene *scene, const uint8_t *seed, size_t len, uint32_t colours, uint32_t extra)
{
    return kaleid_scene_make_named(scene, seed, len, colours, extra, 0, 0);
}

int kaleid_scene_make_named(kaleid_scene *scene, const uint8_t *seed, size_t len, uint32_t colours, uint32_t extra, uint32_t named, uint32_t copies)
{
    return kaleid_scene_make_said(scene, seed, len, colours, extra, named, copies, 0);
}

int kaleid_scene_make_said(kaleid_scene *scene, const uint8_t *seed, size_t len, uint32_t colours, uint32_t extra, uint32_t named, uint32_t copies,
                           uint32_t said)
{
    kaleid_stream arrangement, ground, shape, motion, slide;
    kaleid_choice *c;
    dealer deal;
    uint32_t i, ring;

    if (!scene || (!seed && len) || colours < KALEID_COLOURS_LEAST || colours > KALEID_COLOURS_MOST || named > KALEID_KINDS
        || (copies && (named != KALEID_ROSETTE + 1 || copies < 2 || copies > 12))
        || (said && (said < KALEID_SHAPES_SAID_LEAST || said > KALEID_SHAPES_HELD)))
        return KALEID_E_ARGUMENT;
    memset(scene, 0, sizeof *scene);
    scene->colours = colours;
    kaleid_stream_begin(&arrangement, "arrangement", seed, len);
    kaleid_stream_begin(&deal.stream, "colours", seed, len);
    kaleid_stream_begin(&ground, "ground", seed, len);
    kaleid_stream_begin(&shape, "shapes", seed, len);
    kaleid_stream_begin(&motion, "motion", seed, len);
    kaleid_stream_begin(&slide, "slide", seed, len);
    while (extra--)
        kaleid_stream_next(&motion);

    /* The mirrors: a rosette for 4 of 8, and each chamber for 1 of 8. */
    c = &scene->choice;
    i = kaleid_stream_below(&arrangement, 8);
    c->kind = i < 4 ? KALEID_ROSETTE : (int)(i - 3);
    /* Mirrors that are named take the seed's place here, and the draws
     * after this one are those of the kind named. No other stream is
     * touched, so the shapes and how they move are the seed's own. */
    if (named)
        c->kind = (int)named - 1;
    if (c->kind == KALEID_ROSETTE) {
        c->copies = 4 + kaleid_stream_below(&arrangement, 9);
        if (copies)
            c->copies = copies;
        ring = c->copies % 4 == 0 ? c->copies : c->copies % 2 == 0 ? 2 * c->copies : 4 * c->copies;
        c->turn = kaleid_stream_below(&arrangement, ring);
    } else {
        i = kaleid_stream_below(&arrangement, 6);
        c->part_upper = parts[i][0];
        c->part_lower = parts[i][1];
        c->shape_upper = c->shape_lower = 1;
        if (c->kind == KALEID_RECTANGLE) {
            i = kaleid_stream_below(&arrangement, 4);
            c->shape_upper = shapes[i][0];
            c->shape_lower = shapes[i][1];
            c->tall = kaleid_stream_below(&arrangement, 2);
        }
        ring = c->kind == KALEID_RECTANGLE || c->kind == KALEID_TRIANGLE_45 ? 4 : 12;
        c->turn   = 2 * kaleid_stream_below(&arrangement, ring);
        c->corner = kaleid_stream_below(&arrangement, c->kind == KALEID_RECTANGLE ? 4 : 3);
    }

    /* The ground: every colour in a ring, in the order they were first
     * shuffled into, and two waves that push a point round it. Something
     * of it always moves. */
    deal.count = colours;
    shuffled(&deal);
    scene->ground.count = colours;
    for (i = 0; i < colours; i++)
        scene->ground.order[i] = deal.order[i];
    scene->ground.begin = (uint32_t)kaleid_stream_next(&ground);
    /* A part of the ring as a part of a turn: 16.16 brought to 32 bits. */
    scene->ground.depth = (uint32_t)drawn(&ground, R_GROUND_DEPTH) << 16;
    for (i = 0; i < 2; i++) {
        scene->ground.wave[i].direction = (uint32_t)kaleid_stream_next(&ground);
        scene->ground.wave[i].begin     = (uint32_t)kaleid_stream_next(&ground);
        scene->ground.wave[i].waves     = (uint32_t)drawn(&ground, R_GROUND_WAVES);
    }
    do {
        scene->ground.wave[0].turns = drawn(&ground, R_GROUND_TURNS);
        scene->ground.wave[1].turns = drawn(&ground, R_GROUND_TURNS);
        scene->ground.drift         = drawn(&ground, R_GROUND_DRIFT);
    } while (!scene->ground.wave[0].turns && !scene->ground.wave[1].turns && !scene->ground.drift);
    /* The shapes, back to front. Each takes the same draws whatever its
     * kind is, so that the kind of one moves no draw of the next. Their
     * colours are dealt, two to a shape, so that every colour is used
     * before any is used twice. */
    scene->shapes = (uint32_t)drawn(&shape, R_SHAPES);
    /* How many that are said take the seed's place. Each shape takes its
     * draws in turn, so the first of them are the seed's own. */
    if (said)
        scene->shapes = said;
    for (i = 0; i < scene->shapes; i++) {
        static const int size_of[KALEID_SHAPES]  = { R_DISC, R_RING, R_BAR, R_POLYGON, R_PETAL, R_CRESCENT, R_CROSS, R_STAR, R_FLOWER,
                                                     R_RHOMBUS, R_DROP, R_ARC, R_PIE };
        static const int other_of[KALEID_SHAPES] = { R_DISC, R_RING_WIDTH, R_BAR_WIDTH, R_POLYGON, R_PETAL_APART, R_CRESCENT_BITE, R_CROSS_WIDTH,
                                                     R_STAR_INNER, R_FLOWER_LOBE, R_RHOMBUS_ACROSS, R_DROP_LONG, R_ARC_WIDTH, R_PIE_OPEN };
        /* A kind that can be drawn as a band along its own edge, and one
         * whose second size is a part of its first. */
        static const int hollows[KALEID_SHAPES]  = { 1, 0, 0, 1, 1, 0, 0, 1, 1, 1, 1, 0, 1 };
        static const int shares[KALEID_SHAPES]   = { 0, 0, 0, 0, 1, 1, 0, 1, 1, 1, 1, 0, 1 };
        kaleid_shape *s = &scene->shape[i];
        const kaleid_range *sizes, *others;
        int32_t size, other, rim, hollow, inset;
        uint32_t rimmed, style, bands, solid, clear, hollowed, shade, rank;

        s->kind  = (int)kaleid_stream_below(&shape, KALEID_SHAPES);
        solid    = (uint32_t)drawn(&shape, R_SOLID);
        clear    = kaleid_stream_below(&shape, 4);
        s->sides = 3 + kaleid_stream_below(&shape, 6);
        size     = (int32_t)kaleid_stream_below(&shape, 65536);
        other    = (int32_t)kaleid_stream_below(&shape, 65536);
        rimmed   = kaleid_stream_below(&shape, 8);
        rim      = drawn(&shape, R_RIM);
        style    = kaleid_stream_below(&shape, 8);
        bands    = (uint32_t)drawn(&shape, R_BANDS);
        hollowed = kaleid_stream_below(&shape, 4);
        hollow   = drawn(&shape, R_HOLLOW);
        shade    = (uint32_t)drawn(&shape, R_SHADE);
        inset    = drawn(&shape, R_INSET);
        sizes    = &kaleid_ranges[size_of[s->kind]];
        others   = &kaleid_ranges[other_of[s->kind]];
        s->size  = sizes->least + kaleid_mul(size, sizes->most - sizes->least);
        s->other = others->least + kaleid_mul(other, others->most - others->least);
        /* Its rank: the base, the large, the middle and the small. */
        rank = i == 0 ? KALEID_RANK_BASE : i < KALEID_SHAPES_LARGE ? KALEID_RANK_LARGE
             : i < KALEID_SHAPES_LARGE + (scene->shapes - KALEID_SHAPES_LARGE) * 3 / 5 ? KALEID_RANK_MIDDLE : KALEID_RANK_SMALL;
        s->size = (int32_t)((int64_t)s->size * rank / 10);
        /* A petal's discs, a crescent's bite, a star's inside, a flower's
         * lobe, a rhombus's width, a drop's length and how far a pie opens
         * are parts of its size. The widths of the others grow with it. */
        if (shares[s->kind])
            s->other = kaleid_mul(s->size, s->other);
        else
            s->other = (int32_t)((int64_t)s->other * rank / 10);
        /* Seven in eight have an outline of ink. */
        s->rim   = rimmed ? rim : 0;
        s->third = colours;
        /* One in four of the kinds that can be is a band along its edge. */
        s->hollow = hollows[s->kind] && !hollowed ? kaleid_mul(s->size, hollow) : 0;
        /* Its two colours, by its style, one of eight. 0: a smaller one
         * of its second colour inside it. 1: from the first at its middle
         * to the second at its edge. 2: stripes of the two that follow
         * its edge. 3: a glow, from the first to light. 4: rounded, from
         * the first at its middle part of the way to ink at its edge. 5
         * and 6: shaded from side to side, from the first part of the way
         * to ink. 7: stripes across it. */
        s->first  = dealt(&deal);
        s->second = dealt(&deal);
        s->how_far    = 256;
        /* Those at the back are never plain: one that would be is rounded
         * or shaded, so that the mirrors have something to fold. */
        if (i < KALEID_SHAPES_LARGE && style < 2)
            style += 4;
        /* And the base, which is seen everywhere, is striped or rounded:
         * four in eight with stripes that follow its edge, two with
         * stripes across it, and two rounded. */
        if (i == 0) {
            static const uint32_t of_base[4] = { 2, 7, 2, 4 };

            style = of_base[style % 4];
        }
        if (style == 0) {
            s->inset = inset;
        } else if (style == 2 || style == 7) {
            s->bands   = bands;
            s->contour = style == 2;
        } else if (style == 3) {
            s->to = KALEID_TO_LIGHT;
        } else if (style >= 4) {
            s->to     = KALEID_TO_INK;
            s->across = style > 4;
            s->how_far    = shade;
        }
        /* Those at the back hide what is behind them, and so do three in
         * four of the rest. */
        s->solid = i < KALEID_SHAPES_LARGE || clear ? 256 : solid;
    }
    /* How each moves: a little, on a way of its own. */
    for (i = 0; i < scene->shapes; i++) {
        kaleid_path *p = &scene->path[i];

        p->middle_x = drawn(&motion, R_MIDDLE_X);
        p->middle_y = drawn(&motion, R_MIDDLE_Y);
        p->reach_x  = drawn(&motion, R_REACH_X);
        p->reach_y  = drawn(&motion, R_REACH_Y);
        do {
            p->times_x = drawn(&motion, R_TIMES);
            p->times_y = drawn(&motion, R_TIMES);
        } while (!p->times_x && !p->times_y);
        p->begin_x    = (uint32_t)kaleid_stream_next(&motion);
        p->begin_y    = (uint32_t)kaleid_stream_next(&motion);
        p->begin_turn = (uint32_t)kaleid_stream_next(&motion);
        p->spin   = drawn(&motion, R_SPIN);
        p->swells = (uint32_t)drawn(&motion, R_SWELLS);
        p->depth  = drawn(&motion, R_DEPTH);
    }
    /* The base sits at the middle of the plane. */
    scene->path[0].middle_x /= 4;
    scene->path[0].middle_y /= 4;
    /* The small shapes are ornaments: each sits on one of the middle
     * shapes and goes where it goes, with a spin and a swell of its own. */
    {
        uint32_t first = KALEID_SHAPES_LARGE + (scene->shapes - KALEID_SHAPES_LARGE) * 3 / 5, middles = first - KALEID_SHAPES_LARGE;

        for (i = first; i < scene->shapes; i++) {
            kaleid_path *p = &scene->path[i];
            const kaleid_path *on = &scene->path[KALEID_SHAPES_LARGE + (i - first) % middles];

            p->middle_x = on->middle_x;
            p->middle_y = on->middle_y;
            p->reach_x  = on->reach_x;
            p->reach_y  = on->reach_y;
            p->times_x  = on->times_x;
            p->times_y  = on->times_y;
            p->begin_x  = on->begin_x;
            p->begin_y  = on->begin_y;
        }
    }
    /* How the whole plane moves: once round a closed way, rocking as it
     * goes by up to a twelfth of a turn each way. */
    scene->slide.reach_x    = drawn(&slide, R_SLIDE);
    scene->slide.reach_y    = drawn(&slide, R_SLIDE);
    scene->slide.begin_x    = (uint32_t)kaleid_stream_next(&slide);
    scene->slide.begin_y    = (uint32_t)kaleid_stream_next(&slide);
    scene->slide.begin_turn = (uint32_t)kaleid_stream_next(&slide);
    scene->slide.rock       = (uint32_t)drawn(&slide, R_SLIDE_ROCK);
    return KALEID_OK;
}

int kaleid_scene_make(kaleid_scene *scene, const uint8_t *seed, size_t len, uint32_t colours)
{
    return kaleid_scene_make_with(scene, seed, len, colours, 0);
}

int kaleid_choice_arranged(kaleid_arrangement *a, const kaleid_choice *choice, uint32_t side)
{
    return kaleid_choice_framed(a, choice, side, side);
}

int kaleid_choice_framed(kaleid_arrangement *a, const kaleid_choice *choice, uint32_t wide, uint32_t high)
{
    uint32_t side = wide < high ? wide : high;
    uint32_t length, shorter, step;
    int code;

    if (!a || !choice)
        return KALEID_E_ARGUMENT;
    if (choice->kind == KALEID_ROSETTE) {
        code = kaleid_rosette(a, choice->copies, choice->turn);
    } else {
        length = kaleid_length_near(choice->kind, side, choice->part_upper, choice->part_lower);
        switch (choice->kind) {
        case KALEID_RECTANGLE:
            /* The shorter side is its part of the longer, brought to the
             * nearest length that is allowed. */
            step = kaleid_length_step(KALEID_RECTANGLE);
            if (!choice->shape_lower)
                return KALEID_E_ARGUMENT;
            shorter = (uint32_t)(((uint64_t)length * choice->shape_upper / choice->shape_lower + step / 2) / step * step);
            if (shorter < KALEID_LENGTH_LEAST)
                shorter = KALEID_LENGTH_LEAST;
            /* The longer side is always the one a cell is measured along.
             * A rectangle whose longer side stands is the same rectangle
             * turned a quarter of the way round. */
            code = kaleid_rectangle(a, length, shorter, (choice->turn + (choice->tall ? 2 : 0)) % 8, choice->corner);
            break;
        case KALEID_TRIANGLE_45:
            code = kaleid_triangle_45(a, length, choice->turn, choice->corner);
            break;
        case KALEID_TRIANGLE_60:
            code = kaleid_triangle_60(a, length, choice->turn, choice->corner);
            break;
        case KALEID_TRIANGLE_30:
            code = kaleid_triangle_30(a, length, choice->turn, choice->corner);
            break;
        default:
            return KALEID_E_ARGUMENT;
        }
    }
    return code == KALEID_OK ? kaleid_arrangement_framed(a, wide, high) : code;
}
