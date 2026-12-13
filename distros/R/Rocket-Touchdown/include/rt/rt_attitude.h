#ifndef RT_ATTITUDE_H
#define RT_ATTITUDE_H

#include "rt_vehicle.h"

/* From the thrust that is wanted to a throttle and a gimbal angle.
 *
 * The attitude error asks for a rate, the rate error for an angular
 * acceleration, and that for a gimbal angle through the torque there is in a
 * radian of it: thrust times arm over inertia, which changes as the throttle
 * and the fuel do. The rate asked for is never more than can be stopped from
 * in the angle that is left, so a large turn does not overshoot.
 *
 * In space the two ways of the gimbal are two of these, in the body's own axes:
 * the turn from where the long axis is to where it is wanted is about a line
 * across the body, and has a part about each. */

#define RT_LEAN_LEAST   RT_HALF         /* cosine the lift is divided by */

typedef struct {
    rt_fx pitch, rate;          /* wanted now, and how it is changing; in space the
                                   angle is of the direction, for show */
    rt_fx dir[3], swing[3];     /* in space: the direction, and how that changes */
    rt_fx lift;                 /* vertical thrust acceleration wanted */
} rt_want;

/* The gimbal angle that balances the engines there are: the middle of their
 * thrust off the axis, over the arm. */
static inline rt_fx rt_trim(const rt_vehicle *v, int way) {
    return -rt_div(rt_askew(v, way), rt_com(v) * rt_max(rt_alive(v), 1));
}

/* The angular acceleration for an angle to turn through, a rate that is wanted on
 * top of that, and the rate there is; most is what the gimbal has. */
static inline rt_fx rt_spin_for(const rt_model *m, rt_fx off, rt_fx wanted, rt_fx is, rt_fx most) {
    rt_fx rate = rt_min(rt_mul(m->gain_turn, rt_abs(off)), rt_sqrt(rt_mul(most, rt_abs(off))));
    rate = rt_clamp(wanted + (off < 0 ? -rate : rate), -m->rate_most, m->rate_most);
    return rt_clamp(rt_mul(m->gain_rate, rate - is), -most, most);
}

/* The gimbal angle, this long after the want was formed. */
static inline rt_fx rt_gimbal_for(const rt_vehicle *v, const rt_want *w, rt_fx since) {
    const rt_model *m = v->m;
    rt_fx off = w->pitch + rt_mul(w->rate, since) - v->pitch;
    rt_fx arm = rt_mul(rt_mul(v->level, m->thrust) * rt_alive(v), rt_com(v));
    rt_fx inertia = rt_inertia(v), most, spin;
    if (arm < m->arm_least) return 0;
    most = rt_div(rt_mul(arm, m->gimbal_most), inertia);
    spin = rt_spin_for(m, off, w->rate, v->rate, most);
    return rt_trim(v, 0) - rt_div(rt_mul(spin, inertia), arm);
}

/* Both of them, in space. */
static inline void rt_gimbals_for(const rt_vehicle *v, const rt_want *w, rt_fx since,
                                  rt_fx *gimbal, rt_fx *gimbal_y) {
    const rt_model *m = v->m;
    rt_fx arm = rt_mul(rt_mul(v->level, m->thrust) * rt_alive(v), rt_com(v));
    rt_fx inertia = rt_inertia(v), most, spin, R[3][3], d[3], r[2], hx, hy, h, angle;
    int i;
    *gimbal = *gimbal_y = 0;
    if (arm < m->arm_least) return;
    most = rt_div(rt_mul(arm, m->gimbal_most), inertia);
    rt_axes(v, R);
    for (i = 0; i < 3; i++) {
        d[i] = rt_mul(w->dir[0] + rt_mul(w->swing[0], since), R[i][0])
             + rt_mul(w->dir[1] + rt_mul(w->swing[1], since), R[i][1])
             + rt_mul(w->dir[2] + rt_mul(w->swing[2], since), R[i][2]);
        if (i < 2) r[i] = rt_mul(w->swing[0], R[i][0]) + rt_mul(w->swing[1], R[i][1])
                        + rt_mul(w->swing[2], R[i][2]);
    }
    h = rt_unit(d[0], d[1], &hx, &hy);
    angle = rt_lean(h, d[2]);
    if (!h) hx = hy = 0;
    /* a turn towards the body's first axis is about its second, and so on */
    spin = rt_spin_for(m, rt_mul(angle, hx), r[0], v->spin[1], most);
    *gimbal = rt_trim(v, 0) - rt_div(rt_mul(spin, inertia), arm);
    spin = rt_spin_for(m, rt_mul(angle, hy), r[1], -v->spin[0], most);
    *gimbal_y = rt_trim(v, 1) - rt_div(rt_mul(spin, inertia), arm);
}

/* The throttle that gives the lift, leaning as the thrust does. */
static inline rt_fx rt_throttle_for(const rt_vehicle *v, const rt_want *w) {
    rt_fx c;
    if (v->dims == 2) {
        rt_fx s;
        rt_sincos(v->pitch + v->gimbal, &s, &c);
    }
    else {
        rt_fx R[3][3], t[3];
        rt_axes(v, R);
        rt_nozzle(v, t);
        c = rt_mul(t[0], R[0][2]) + rt_mul(t[1], R[1][2]) + rt_mul(t[2], R[2][2]);
    }
    return rt_div(rt_div(rt_mul(w->lift, rt_mass(v)), rt_max(c, RT_LEAN_LEAST)),
                  v->m->thrust * rt_max(rt_alive(v), 1));
}

#endif
