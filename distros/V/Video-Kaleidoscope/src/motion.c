#include "kaleid/scene.h"
#include "kaleid/fixed.h"

/* A phase times a whole number, which may be under nought. Multiplied as
 * numbers without signs, where wrapping is defined: the wrap is the loop. */
static uint32_t whole_turns(int32_t whole, uint32_t phase)
{
    return (uint32_t)whole * phase;
}

void kaleid_slide_at(kaleid_slid *now, const kaleid_slide *slide, uint32_t phase, int32_t box_along, int32_t box_across)
{
    /* Once round its way in the loop, and rocked once each way. A part
     * of a turn times a sine is a turn of either sign, kept as a number
     * without one. */
    now->x        = kaleid_by_sine(slide->reach_x, kaleid_sin(slide->begin_x + phase));
    now->y        = kaleid_by_sine(slide->reach_y, kaleid_sin(slide->begin_y + phase));
    now->turn     = (uint32_t)kaleid_down((int64_t)slide->rock * kaleid_sin(slide->begin_turn + phase) + 0x20000000, 30);
    now->along    = box_along;
    now->across   = box_across;
    now->cosine   = kaleid_cos(now->turn);
    now->sine     = kaleid_sin(now->turn);
    now->middle_x = box_along / 2;
    now->middle_y = box_across / 2;
}

void kaleid_path_at(kaleid_placed *at, const kaleid_path *path, const kaleid_slid *now, uint32_t phase)
{
    /* Where it is on the plane, from the plane's middle: its own way, and
     * the slide of the whole. Then the plane's turn about the middle of
     * the cell. */
    int64_t x = (int64_t)kaleid_mul(path->middle_x + now->x, now->along)
              + kaleid_by_sine(path->reach_x, kaleid_sin(path->begin_x + whole_turns(path->times_x, phase)));
    int64_t y = (int64_t)kaleid_mul(path->middle_y + now->y, now->across)
              + kaleid_by_sine(path->reach_y, kaleid_sin(path->begin_y + whole_turns(path->times_y, phase)));

    at->x     = now->middle_x + (int32_t)kaleid_down(x * now->cosine - y * now->sine + 0x20000000, 30);
    at->y     = now->middle_y + (int32_t)kaleid_down(x * now->sine + y * now->cosine + 0x20000000, 30);
    at->turn  = path->begin_turn + whole_turns(path->spin, phase) + now->turn;
    at->swell = kaleid_by_sine(path->depth, kaleid_sin(path->swells * phase));
}

void kaleid_ground_at(kaleid_ground_ready *ready, const kaleid_ground *ground, uint32_t phase, int32_t box_along, int32_t box_across)
{
    int i;

    for (i = 0; i < 2; i++) {
        ready->cosine[i] = kaleid_cos(ground->wave[i].direction);
        ready->sine[i]   = kaleid_sin(ground->wave[i].direction);
        ready->at[i]     = ground->wave[i].begin + whole_turns(ground->wave[i].turns, phase);
        ready->waves[i]  = ground->wave[i].waves;
    }
    ready->base     = ground->begin + whole_turns(ground->drift, phase);
    ready->depth    = ground->depth;
    ready->count    = ground->count;
    ready->middle_x = box_along / 2;
    ready->middle_y = box_across / 2;
    for (i = 0; i < KALEID_COLOURS_MOST; i++)
        ready->order[i] = ground->order[i];
}

/* Where on the ring of colours a point is: where the ground stands, and
 * the two waves' heights there, each pushing it one way or the other. A
 * point between two colours of the ring is a blend of the two. */
void kaleid_ground_weights(kaleid_weights *w, const kaleid_ground_ready *ready, int32_t u, int32_t v)
{
    kaleid_weights light;
    int64_t high = 0;
    uint64_t place;
    uint32_t at, colour, part;
    int i;

    for (i = 0; i < 2; i++) {
        int64_t along = kaleid_down(((int64_t)u - ready->middle_x) * ready->cosine[i] + ((int64_t)v - ready->middle_y) * ready->sine[i] + 0x20000000, 30);

        /* A length of the cell is so many waves, and a wave is a turn. */
        high += kaleid_sin(ready->at[i] + (uint32_t)((uint64_t)along * ((uint64_t)ready->waves[i] << 16)));
    }
    at     = ready->base + (uint32_t)(uint64_t)kaleid_down(high * (int64_t)(ready->depth >> 1), 30);
    place  = (uint64_t)at * ready->count;
    colour = (uint32_t)(place >> 32);
    /* Bands of the colours given, each flat, with a short blend from one
     * to the next: a 32nd of the way from colour to colour, half way
     * between the two. */
    part = (uint32_t)(place & 0xFFFFFFFFu) >> 23;
    part = part < 248 ? 0 : part > 264 ? 256 : (part - 248) * 16;
    kaleid_weights_between(w, ready->count + 2, ready->order[colour], ready->order[(colour + 1) % ready->count], part);
    /* The ground is pale: so much of it is light, which is the colour
     * after ink in the palette. */
    kaleid_weights_between(&light, ready->count + 2, ready->count + 1, ready->count + 1, 0);
    kaleid_weights_mix(w, &light, KALEID_GROUND_PALE, ready->count + 2);
}
