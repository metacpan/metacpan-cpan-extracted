#ifndef RT_WIND_H
#define RT_WIND_H

#include "rt_fixed.h"

/* The wind one way: a mean that grows with height, gusts about it, and a single gust
 * on request. The same numbers come out for the same seed whatever the
 * vehicle does, since a value is drawn every frame whether it is used or not.
 * In space there are two of them, across and away. */

#define RT_GUST_FRAMES  64              /* how long the single gust lasts */

typedef struct {
    rt_fx mean;                 /* at the reference height, 200 m */
    rt_fx gusts;                /* deviation of the gusts, a fraction of mean */
    rt_fx sway;                 /* the gust process, deviation 1 */
    rt_fx kick;                 /* peak of the single gust */
    int   kick_left;
    rt_fx now;                  /* everything but the height, this frame */
    rt_fx blow;                 /* the single gust, this frame */
} rt_wind;

/* Once a frame. The gusts are first order Gauss-Markov, 2 s long: 1/64 of
 * the past forgotten a frame, and sqrt(1 - (63/64)^2) of chance added. */
static inline void rt_wind_frame(rt_wind *w, rt_rng *rng) {
    rt_fx chance = rt_rng_normal(rng);
    w->sway += rt_mul(chance, RT_Q(176085, 1000000)) - rt_shr(w->sway, 6);
    w->now = w->mean + rt_mul(rt_mul(w->mean, w->gusts), w->sway);
    w->blow = 0;
    if (w->kick_left > 0) {
        rt_fx s, c;
        rt_sincos(RT_PI / RT_GUST_FRAMES * w->kick_left, &s, &c);
        w->blow = rt_mul(w->kick, rt_mul(s, s));
        w->kick_left--;
    }
}

/* A second single gust before the first is over takes its place. */
static inline void rt_wind_kick(rt_wind *w, rt_fx peak) {
    w->kick = peak;
    w->kick_left = RT_GUST_FRAMES;
}

/* The horizontal wind at a height: half the reference at the ground, all of
 * it at 200 m, half as much again at 2200 m and above. */
static inline rt_fx rt_wind_at(const rt_wind *w, rt_fx z) {
    rt_fx share;
    z = rt_clamp(z, 0, RT_I(2200));
    share = z < RT_I(200) ? RT_HALF + z / 400 : RT_ONE + (z - RT_I(200)) / 4000;
    return rt_mul(w->now + w->blow, share);
}

#endif
