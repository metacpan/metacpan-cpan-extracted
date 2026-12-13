#ifndef RT_VEHICLE_H
#define RT_VEHICLE_H

#include "rt_fixed.h"
#include "rt_air.h"
#include "rt_model.h"

/* The vehicle: a rigid body, in the plane of the screen or in space.
 *
 * x is to the right, z is up and y is away, from the pad. In the plane it leans
 * by an angle, pitch, from upright and positive to the right. In space it has an
 * attitude, a quaternion, and the rates of its body about its own three axes, of
 * which the third is the long one.
 *
 * The engines share one gimbal at the foot, which in space turns two ways. They
 * cannot be throttled below a least, and neither throttle nor gimbal moves faster
 * than its slew. Mass, centre of mass and inertia follow the fuel. The air pushes
 * along the body and across it, at a point above the centre of mass, so that it
 * tends to turn the foot into the flow. Small thrusters keep it from rolling.
 *
 * What can break: an engine goes out and takes its thrust and its share of the
 * balance with it, the gimbal jams, the throttle valve sticks. */

#define RT_STEP_SHIFT   8               /* 256 steps a second */
#define RT_PAD_HALF     RT_I(15)
#define RT_ROLL_GAIN    RT_I(2)         /* 1/s */

typedef struct {
    const rt_model *m;
    int   dims;                 /* 2 or 3; what is said of y is 0 in two */
    rt_fx x, z, vx, vz;         /* of the centre of mass */
    rt_fx y, vy;
    rt_fx pitch, rate;          /* in the plane */
    rt_fx q[4], spin[3];        /* in space */
    rt_fx fuel;
    rt_fx level;                /* throttle as it is */
    rt_fx gimbal, gimbal_y;     /* gimbal as it is, across and away */
    rt_fx ax, az, ay;           /* acceleration of the last step, with gravity */
    int   out;                  /* engines that are, a bit each */
    int   jammed, stuck;        /* the gimbal; the throttle */
} rt_vehicle;

static inline rt_fx rt_mass(const rt_vehicle *v) { return v->m->dry + v->fuel; }

/* How many engines there are. */
static inline int rt_alive(const rt_vehicle *v) {
    int i, n = 0;
    for (i = 0; i < v->m->engines; i++) n += !(v->out >> i & 1);
    return n;
}

/* Where their middle is from the axis, across or away, times that many. */
static inline rt_fx rt_askew(const rt_vehicle *v, int way) {
    int i;
    rt_fx sum = 0;
    for (i = 0; i < v->m->engines; i++) if (!(v->out >> i & 1)) sum += v->m->place[i][way];
    return sum;
}

/* Centre of mass above the engines. */
static inline rt_fx rt_com(const rt_vehicle *v) {
    rt_fx share = rt_div(v->fuel, rt_mass(v));
    return v->m->com_dry + rt_mul(share, v->m->com_fuel - v->m->com_dry);
}

static inline rt_fx rt_inertia(const rt_vehicle *v) {
    rt_fx apart = v->m->com_dry - v->m->com_fuel;
    rt_fx reduced = rt_mul(rt_div(v->fuel, rt_mass(v)), v->m->dry);
    return v->m->inertia_dry + rt_mul(v->m->inertia_fuel, v->fuel)
         + rt_mul(reduced, rt_mul(apart, apart));
}

/* ---- which way it is --------------------------------------------------- */

/* Its own three axes in the world, a column each: x, y and z of the first, of the
 * second, and of the long one. */
static void rt_axes(const rt_vehicle *v, rt_fx R[3][3]) {
    rt_fx w = v->q[0], x = v->q[1], y = v->q[2], z = v->q[3];
    rt_fx xx = rt_mul(x, x), yy = rt_mul(y, y), zz = rt_mul(z, z);
    rt_fx xy = rt_mul(x, y), xz = rt_mul(x, z), yz = rt_mul(y, z);
    rt_fx wx = rt_mul(w, x), wy = rt_mul(w, y), wz = rt_mul(w, z);
    R[0][0] = RT_ONE - 2 * (yy + zz); R[0][1] = 2 * (xy + wz); R[0][2] = 2 * (xz - wy);
    R[1][0] = 2 * (xy - wz); R[1][1] = RT_ONE - 2 * (xx + zz); R[1][2] = 2 * (yz + wx);
    R[2][0] = 2 * (xz + wy); R[2][1] = 2 * (yz - wx); R[2][2] = RT_ONE - 2 * (xx + yy);
}

/* The long axis alone: across, away and up. */
static inline void rt_axis(const rt_vehicle *v, rt_fx *x, rt_fx *y, rt_fx *z) {
    if (v->dims == 2) {
        rt_sincos(v->pitch, x, z);
        *y = 0;
        return;
    }
    *x = 2 * (rt_mul(v->q[1], v->q[3]) + rt_mul(v->q[0], v->q[2]));
    *y = 2 * (rt_mul(v->q[2], v->q[3]) - rt_mul(v->q[0], v->q[1]));
    *z = RT_ONE - 2 * (rt_mul(v->q[1], v->q[1]) + rt_mul(v->q[2], v->q[2]));
}

/* The attitude that leans so far across and so far away and has not rolled. */
static void rt_lean_to(rt_vehicle *v, rt_fx across, rt_fx away) {
    rt_fx s, c, t, u, ex, ey, ez;
    rt_sincos(across, &s, &c);
    rt_sincos(away, &t, &u);
    /* half way between upright and where it leans is half the turn there */
    rt_unit3(rt_mul(s, u), rt_mul(t, c), rt_mul(c, u), &ex, &ey, &ez);
    rt_unit3(ex, ey, ez + RT_ONE, &ex, &ey, &ez);
    v->q[0] = ez; v->q[1] = -ey; v->q[2] = ex; v->q[3] = 0;
}

/* The sine of how far it leans, whichever way. */
static inline rt_fx rt_slant(const rt_vehicle *v, rt_fx *up) {
    rt_fx x, y;
    rt_axis(v, &x, &y, up);
    return v->dims == 2 ? rt_abs(x) : rt_hypot(x, y);
}

/* The lower foot above the ground. */
static inline rt_fx rt_clearance(const rt_vehicle *v) {
    rt_fx c, s = rt_slant(v, &c);
    return v->z - rt_mul(rt_com(v) + v->m->foot_down, c) - rt_mul(v->m->foot_out, s);
}

/* Where the axis meets the ground when a foot touches: the offset that counts. */
static inline rt_fx rt_foot_x(const rt_vehicle *v) {
    rt_fx x, y, z;
    rt_axis(v, &x, &y, &z);
    return v->x - rt_mul(rt_com(v) + v->m->foot_down, x);
}

static inline rt_fx rt_foot_y(const rt_vehicle *v) {
    rt_fx x, y, z;
    rt_axis(v, &x, &y, &z);
    return v->y - rt_mul(rt_com(v) + v->m->foot_down, y);
}

/* ---- a step ------------------------------------------------------------ */

static inline rt_fx rt_slew(rt_fx at, rt_fx to, rt_fx per_second) {
    rt_fx most = per_second >> RT_STEP_SHIFT;
    return at + rt_clamp(to - at, -most, most);
}

/* The valves and the gimbal move and the fuel burns. Returns the thrust of one
 * engine. */
static inline rt_fx rt_drive(rt_vehicle *v, rt_fx throttle, rt_fx gimbal, rt_fx gimbal_y) {
    const rt_model *m = v->m;
    rt_fx each, burn;
    if (!v->jammed) {
        v->gimbal = rt_slew(v->gimbal, rt_clamp(gimbal, -m->gimbal_most, m->gimbal_most),
                            m->gimbal_slew);
        if (v->dims == 3)
            v->gimbal_y = rt_slew(v->gimbal_y, rt_clamp(gimbal_y, -m->gimbal_most, m->gimbal_most),
                                  m->gimbal_slew);
    }
    if (v->fuel > 0 && !v->stuck)
        v->level = rt_slew(v->level, rt_clamp(throttle, m->throttle_least, RT_ONE),
                           m->throttle_slew);
    each = rt_mul(v->level, m->thrust);
    burn = rt_div(each * rt_alive(v), m->exhaust) >> RT_STEP_SHIFT;
    v->fuel = rt_max(v->fuel - burn, 0);
    if (!v->fuel) v->level = 0;
    return each;
}

/* One step of 1/256 s, in the plane. wind is the horizontal wind where it is. */
static void rt_step_plane(rt_vehicle *v, rt_fx throttle, rt_fx gimbal, rt_fx wind) {
    const rt_model *m = v->m;
    rt_fx each = rt_drive(v, throttle, gimbal, 0), thrust = each * rt_alive(v);
    rt_fx mass = rt_mass(v), s, c, ts, tc, wx, wz, along, across, air, q;
    rt_fx fx, fz, turn;

    rt_sincos(v->pitch, &s, &c);
    rt_sincos(v->pitch + v->gimbal, &ts, &tc);
    wx = v->vx - wind; wz = v->vz;
    along  = rt_mul(wx, s) + rt_mul(wz, c);
    across = rt_mul(wx, c) - rt_mul(wz, s);
    air = rt_density(v->z);
    q = rt_mul(air, rt_hypot(wx, wz));
    turn   = -rt_mul(rt_mul(q, m->damp), v->rate);
    along  = -rt_mul(rt_mul(q, m->along), along);
    across = -rt_mul(rt_mul(q, m->across) + rt_mul(rt_mul(air, m->broad), rt_abs(across)), across);
    turn  += rt_mul(across, m->arm);
    turn  -= rt_mul(rt_mul(thrust, rt_com(v)), rt_mul(ts, c) - rt_mul(tc, s));
    turn  -= rt_mul(rt_mul(each, rt_askew(v, 0)), rt_mul(tc, c) + rt_mul(ts, s));
    fx = rt_mul(thrust, ts) + rt_mul(along, s) + rt_mul(across, c);
    fz = rt_mul(thrust, tc) + rt_mul(along, c) - rt_mul(across, s);

    v->ax = rt_div(fx, mass);
    v->az = rt_div(fz, mass) - RT_G;
    v->vx += rt_shr(v->ax, RT_STEP_SHIFT);
    v->vz += rt_shr(v->az, RT_STEP_SHIFT);
    v->x  += rt_shr(v->vx, RT_STEP_SHIFT);
    v->z  += rt_shr(v->vz, RT_STEP_SHIFT);
    v->rate  += rt_shr(rt_div(turn, rt_inertia(v)), RT_STEP_SHIFT);
    v->pitch += rt_shr(v->rate, RT_STEP_SHIFT);
}

/* The direction of the thrust in the body's own axes. */
static inline void rt_nozzle(const rt_vehicle *v, rt_fx t[3]) {
    rt_fx c;
    rt_sincos(v->gimbal, &t[0], &c);
    rt_sincos(v->gimbal_y, &t[1], &c);
    t[2] = rt_sqrt(RT_ONE - rt_mul(t[0], t[0]) - rt_mul(t[1], t[1]));
}

/* The same step in space. Forces and turns are in the body's own axes. */
static void rt_step_space(rt_vehicle *v, rt_fx throttle, rt_fx gimbal, rt_fx gimbal_y,
                          rt_fx wind, rt_fx wind_y) {
    const rt_model *m = v->m;
    rt_fx each = rt_drive(v, throttle, gimbal, gimbal_y), thrust = each * rt_alive(v);
    rt_fx mass = rt_mass(v), inertia = rt_inertia(v), com = rt_com(v);
    rt_fx roll = m->inertia_roll + 2 * v->fuel, apart = inertia - roll;
    rt_fx R[3][3], t[3], a[3], f[3], turn[3], wx, wy, air, q, side, p[4];
    rt_fx skew = rt_askew(v, 0), skew_y = rt_askew(v, 1);
    int i;

    rt_axes(v, R);
    rt_nozzle(v, t);
    wx = v->vx - wind; wy = v->vy - wind_y;
    for (i = 0; i < 3; i++)
        a[i] = rt_mul(wx, R[i][0]) + rt_mul(wy, R[i][1]) + rt_mul(v->vz, R[i][2]);
    air = rt_density(v->z);
    q = rt_mul(air, rt_hypot(rt_hypot(wx, wy), v->vz));
    side = -(rt_mul(q, m->across) + rt_mul(rt_mul(air, m->broad), rt_hypot(a[0], a[1])));
    f[0] = rt_mul(side, a[0]);
    f[1] = rt_mul(side, a[1]);
    turn[0] = -rt_mul(f[1], m->arm) - rt_mul(rt_mul(q, m->damp), v->spin[0]);
    turn[1] =  rt_mul(f[0], m->arm) - rt_mul(rt_mul(q, m->damp), v->spin[1]);
    turn[2] = rt_clamp(-rt_mul(rt_mul(roll, RT_ROLL_GAIN), v->spin[2]), -m->roll_most, m->roll_most);
    for (i = 0; i < 2; i++) f[i] += rt_mul(thrust, t[i]);
    f[2] = rt_mul(thrust, t[2]) - rt_mul(rt_mul(q, m->along), a[2]);
    turn[0] += rt_mul(rt_mul(thrust, com), t[1]) + rt_mul(rt_mul(each, skew_y), t[2]);
    turn[1] -= rt_mul(rt_mul(thrust, com), t[0]) + rt_mul(rt_mul(each, skew), t[2]);
    turn[2] += rt_mul(rt_mul(each, skew), t[1]) - rt_mul(rt_mul(each, skew_y), t[0]);

    v->ax = rt_div(rt_mul(f[0], R[0][0]) + rt_mul(f[1], R[1][0]) + rt_mul(f[2], R[2][0]), mass);
    v->ay = rt_div(rt_mul(f[0], R[0][1]) + rt_mul(f[1], R[1][1]) + rt_mul(f[2], R[2][1]), mass);
    v->az = rt_div(rt_mul(f[0], R[0][2]) + rt_mul(f[1], R[1][2]) + rt_mul(f[2], R[2][2]), mass) - RT_G;
    v->vx += rt_shr(v->ax, RT_STEP_SHIFT);
    v->vy += rt_shr(v->ay, RT_STEP_SHIFT);
    v->vz += rt_shr(v->az, RT_STEP_SHIFT);
    v->x  += rt_shr(v->vx, RT_STEP_SHIFT);
    v->y  += rt_shr(v->vy, RT_STEP_SHIFT);
    v->z  += rt_shr(v->vz, RT_STEP_SHIFT);

    turn[0] += rt_mul(rt_mul(apart, v->spin[1]), v->spin[2]);
    turn[1] -= rt_mul(rt_mul(apart, v->spin[0]), v->spin[2]);
    v->spin[0] += rt_shr(rt_div(turn[0], inertia), RT_STEP_SHIFT);
    v->spin[1] += rt_shr(rt_div(turn[1], inertia), RT_STEP_SHIFT);
    v->spin[2] += rt_shr(rt_div(turn[2], roll), RT_STEP_SHIFT);

    /* the attitude turns by half of what it spins, and is made one long again */
    memcpy(p, v->q, sizeof p);
    v->q[0] -= rt_shr(rt_mul(p[1], v->spin[0]) + rt_mul(p[2], v->spin[1]) + rt_mul(p[3], v->spin[2]), RT_STEP_SHIFT + 1);
    v->q[1] += rt_shr(rt_mul(p[0], v->spin[0]) + rt_mul(p[2], v->spin[2]) - rt_mul(p[3], v->spin[1]), RT_STEP_SHIFT + 1);
    v->q[2] += rt_shr(rt_mul(p[0], v->spin[1]) + rt_mul(p[3], v->spin[0]) - rt_mul(p[1], v->spin[2]), RT_STEP_SHIFT + 1);
    v->q[3] += rt_shr(rt_mul(p[0], v->spin[2]) + rt_mul(p[1], v->spin[1]) - rt_mul(p[2], v->spin[0]), RT_STEP_SHIFT + 1);
    q = 0;
    for (i = 0; i < 4; i++) q += rt_mul(v->q[i], v->q[i]);
    q = (3 * RT_ONE - q) / 2;
    for (i = 0; i < 4; i++) v->q[i] = rt_mul(v->q[i], q);
}

#endif
