#ifndef RT_FLIGHT_H
#define RT_FLIGHT_H

/* A flight: a seed and a start, and a frame at a time after that.
 *
 * A frame is 1/32 s: what the viewer did, the wind, the guidance, eight steps
 * of control and physics, and the fingerprint. Nothing is read that is not in
 * the struct and nothing in the struct comes from anywhere but the seed, the
 * start and the inputs, so those are the flight, with the type of vehicle and
 * whether it flies in the plane or in space. */

#include "rt_gfold.h"
#include "rt_wind.h"
#include "rt_vehicle.h"
#include "rt_attitude.h"

#define RT_ENGINE       1       /* raised when the same flight would differ */

#define RT_FRAME_SHIFT  5
#define RT_FRAME_TIME   (RT_ONE >> RT_FRAME_SHIFT)
#define RT_STEPS        (1 << (RT_STEP_SHIFT - RT_FRAME_SHIFT))

/* The solver's budget, in work and not in time: passes, and evaluations of the
 * dual. Cold is the first frame; lost is when the last plan did not land. */
#define RT_COLD_PASSES  24
#define RT_COLD_EVALS   400
#define RT_WARM_PASSES  4
#define RT_WARM_EVALS   80
#define RT_LOST_PASSES  10
#define RT_LOST_EVALS   160

#define RT_SLOPE        RT_Q(25, 100)
#define RT_SLOPE_SLACK  RT_I(4)

#define RT_LEAD_NEXT    (RT_ONE / 4)
#define RT_TURN_UNTIL   RT_I(2)

/* The last of it: straight down and upright. The plan is still solved, to the
 * ground now, but is not what is flown. */
#define RT_FINAL_DOWN   RT_ONE

#define RT_FEEL_MOST    RT_I(80)

#define RT_FAR          RT_I(12000)     /* off or up, and it is gone */

enum { RT_FLYING, RT_LANDED, RT_MISSED, RT_HARD, RT_TIPPED, RT_GONE, RT_OUTCOMES };

enum {
    RT_IN_WIND, RT_IN_GUSTS, RT_IN_KICK,
    RT_IN_ENGINE, RT_IN_GIMBAL, RT_IN_VALVE,        /* what breaks */
    RT_IN_MANUAL, RT_IN_STICK, RT_IN_THRUST,        /* the viewer's own hand */
    RT_IN_CROSSWIND, RT_IN_CROSSKICK, RT_IN_CROSSSTICK,     /* in space */
    RT_INPUTS
};

/* The start, an array so that it can be walked. Angles in radians. */
enum {
    RT_HEIGHT, RT_SPEED, RT_DOWNRANGE, RT_DRIFT, RT_LEAN, RT_FUEL, RT_WIND,
    RT_GUSTS,
    RT_CROSSRANGE, RT_CROSSDRIFT, RT_CROSSLEAN, RT_CROSSWIND,       /* in space */
    RT_START
};
#define RT_START2       RT_CROSSRANGE   /* how many there are in the plane */
#define RT_INPUTS2      RT_IN_CROSSWIND

typedef struct {
    uint64_t   seed, hash;
    rt_fx      start[RT_START];
    rt_vehicle v;
    rt_wind    w, wy;                   /* across and away */
    rt_rng     rng;
    rt_plan    plan, kept;
    rt_want    want;
    rt_fx      throttle, gimbal, gimbal_y;      /* as last commanded */
    rt_fx      felt, push;              /* wind guidance believes in, and the
                                           side acceleration it makes */
    rt_fx      felt_y, push_y;
    rt_fx      relax;                   /* how much of the extra lean is on */
    int        frame, final, outcome;
    int        manual, fresh;           /* the viewer flies; start from cold */
    rt_fx      stick, stick_y, thrust;  /* the lean and the throttle he asks */
    rt_fx      first;                   /* what the first plan was to burn */
} rt_flight;

/* ---- guidance ---------------------------------------------------------- */

/* The wind, from what the accelerometers say the air did to the side of the
 * vehicle. The force is air speed times a constant plus side speed squared
 * times another; it is read as a side speed at the slope it has now. */
static void rt_feel_plane(rt_flight *f) {
    const rt_vehicle *v = &f->v;
    const rt_model *m = v->m;
    rt_fx s, c, ts, tc, air, side, per, thrust, ax, az;
    rt_sincos(v->pitch, &s, &c);
    rt_sincos(v->pitch + v->gimbal, &ts, &tc);
    air  = rt_density(v->z);
    side = rt_mul(v->vx - f->felt, c) - rt_mul(v->vz, s);
    per  = rt_mul(rt_mul(air, rt_hypot(v->vx - f->felt, v->vz)), m->across)
         + rt_mul(rt_mul(air, m->broad), rt_abs(side));
    thrust = rt_div(rt_mul(v->level, m->thrust) * rt_alive(v), rt_mass(v));
    ax = v->ax - rt_mul(thrust, ts);
    az = v->az - rt_mul(thrust, tc) + RT_G;
    f->push = rt_mul(ax, c) - rt_mul(az, s);
    if (per < m->feel_least) return;
    side += rt_div(rt_mul(f->push, rt_mass(v)), per);
    f->felt = rt_clamp(f->felt + rt_div(side, rt_max(c, RT_HALF)) / 16,
                       -RT_FEEL_MOST, RT_FEEL_MOST);
}

/* In space, along the body's own two sides. What is left over of them is as much
 * of the wind that was not believed in as is square to the axis, so the part of it
 * the way the axis leans is the more for that. */
static void rt_feel_space(rt_flight *f) {
    const rt_vehicle *v = &f->v;
    const rt_model *m = v->m;
    rt_fx R[3][3], t[3], a[3], air, thrust, per, side[2], push[2], wx, wy, rx = 0, ry = 0, part;
    int i;
    rt_axes(v, R);
    rt_nozzle(v, t);
    air = rt_density(v->z);
    wx = v->vx - f->felt; wy = v->vy - f->felt_y;
    thrust = rt_div(rt_mul(v->level, m->thrust) * rt_alive(v), rt_mass(v));
    a[0] = v->ax; a[1] = v->ay; a[2] = v->az + RT_G;
    f->push = f->push_y = 0;
    for (i = 0; i < 2; i++) {
        side[i] = rt_mul(wx, R[i][0]) + rt_mul(wy, R[i][1]) + rt_mul(v->vz, R[i][2]);
        push[i] = rt_mul(a[0], R[i][0]) + rt_mul(a[1], R[i][1]) + rt_mul(a[2], R[i][2])
                - rt_mul(thrust, t[i]);
        f->push   += rt_mul(push[i], R[i][0]);
        f->push_y += rt_mul(push[i], R[i][1]);
    }
    per = rt_mul(rt_mul(air, rt_hypot(rt_hypot(wx, wy), v->vz)), m->across)
        + rt_mul(rt_mul(air, m->broad), rt_hypot(side[0], side[1]));
    if (per < m->feel_least) return;
    for (i = 0; i < 2; i++) {
        side[i] += rt_div(rt_mul(push[i], rt_mass(v)), per);
        rx += rt_mul(side[i], R[i][0]);
        ry += rt_mul(side[i], R[i][1]);
    }
    part = rt_div(rt_mul(rx, R[2][0]) + rt_mul(ry, R[2][1]),
                  rt_max(rt_mul(R[2][2], R[2][2]), RT_ONE / 4));
    rx += rt_mul(part, R[2][0]);
    ry += rt_mul(part, R[2][1]);
    f->felt   = rt_clamp(f->felt + rx / 16, -RT_FEEL_MOST, RT_FEEL_MOST);
    f->felt_y = rt_clamp(f->felt_y + ry / 16, -RT_FEEL_MOST, RT_FEEL_MOST);
}

static void rt_feel(rt_flight *f) {
    if (f->v.dims == 2) rt_feel_plane(f);
    else rt_feel_space(f);
}

/* How far above the pad the plan ends: not at all, once it is the last of it. */
static inline rt_fx rt_above(const rt_flight *f) {
    return f->final ? 0 : f->v.m->plan_above;
}

/* The problem from where the vehicle is. */
static void rt_problem_of(const rt_flight *f, rt_problem *p) {
    const rt_vehicle *v = &f->v;
    const rt_model *m = v->m;
    rt_fx all;
    p->dims = v->dims;
    p->x  = v->x; p->y = v->y;
    p->z  = v->z - rt_com(v) - m->foot_down - rt_above(f);
    p->vx = v->vx; p->vz = v->vz; p->vy = v->vy;
    p->mass = rt_mass(v); p->fuel = v->fuel; p->exhaust = m->exhaust;
    all = m->thrust * rt_max(rt_alive(v), 1);
    p->tmin = rt_mul(all, m->plan_least);
    p->tmax = rt_mul(all, m->plan_most);
    p->treserve = all;
    if (v->stuck) p->tmin = p->tmax = p->treserve = rt_mul(all, rt_max(v->level, m->throttle_least));
    p->vfz = f->final ? -RT_FINAL_DOWN : -m->plan_down;
    p->tilt = m->tilt + rt_mul(f->relax, m->tilt_extra);
    p->tilt_end = m->tilt_end + rt_min((v->dims == 2 ? rt_abs(f->push) : rt_hypot(f->push, f->push_y)) / 8, m->tilt_wind);
    p->tilt_rate = m->tilt_rate + rt_mul(f->relax, m->tilt_rate_extra);
    p->slope = RT_SLOPE; p->slope_slack = RT_SLOPE_SLACK;
    p->along = m->along; p->across = m->across; p->broad = m->broad;
    p->wind = f->felt; p->wind_y = f->felt_y;
}

static void rt_solve_now(rt_flight *f, const rt_problem *p) {
    if (f->fresh) {
        f->fresh = 0;
        rt_gfold_cold(p, &f->plan);
        rt_gfold_solve(p, &f->plan, &f->kept, RT_COLD_PASSES, RT_COLD_EVALS);
    }
    else {
        int lost = f->plan.status != RT_PLAN_GOOD;
        rt_gfold_shift(&f->plan, RT_FRAME_TIME);
        rt_gfold_solve(p, &f->plan, &f->kept, lost ? RT_LOST_PASSES : RT_WARM_PASSES,
                       lost ? RT_LOST_EVALS : RT_WARM_EVALS);
    }
    if (!f->frame) f->first = f->plan.fuel;
    f->relax = rt_clamp(f->relax + (rt_level_of(&f->plan, f->plan.miss) > RT_ONE / 4
                                    ? RT_ONE / 8 : -RT_ONE / 32), 0, RT_ONE);
}

/* No longer than so much, the way it is. */
static inline void rt_shorten(rt_fx *x, rt_fx *y, rt_fx most) {
    rt_fx ex, ey;
    if (rt_unit(*x, *y, &ex, &ey) <= most) return;
    *x = rt_mul(ex, most);
    *y = rt_mul(ey, most);
}

/* A direction for the thrust, from how it leans across and away; and for the
 * axis, which leans by what the gimbal is turned to balance the engines. */
static void rt_point(rt_flight *f, rt_fx across, rt_fx away) {
    rt_want *w = &f->want;
    rt_fx R[3][3], s, c, t, u, tx = rt_trim(&f->v, 0), ty = rt_trim(&f->v, 1);
    int i;
    rt_sincos(across, &s, &c);
    rt_sincos(away, &t, &u);
    rt_unit3(rt_mul(s, u), rt_mul(t, c), rt_mul(c, u), &w->dir[0], &w->dir[1], &w->dir[2]);
    rt_axes(&f->v, R);
    for (i = 0; i < 3; i++) {
        w->dir[i] -= rt_mul(tx, R[0][i]) + rt_mul(ty, R[1][i]);
        w->swing[i] = 0;
    }
    rt_unit3(w->dir[0], w->dir[1], w->dir[2], &w->dir[0], &w->dir[1], &w->dir[2]);
    w->pitch = rt_lean(w->dir[0], w->dir[2]);
}

/* The last of it: too near for the plan to be flown, which goes on being made. */
static void rt_guide_down(rt_flight *f, const rt_problem *p) {
    const rt_model *m = f->v.m;
    rt_want *w = &f->want;
    rt_fx down = -RT_FINAL_DOWN - rt_mul(m->final_fall, rt_max(p->z - RT_ONE, 0));
    rt_fx lean = -rt_mul(p->vx, m->final_drift) - rt_mul(p->x, m->final_offset);
    w->lift = RT_G + rt_mul(m->final_lift, down - p->vz);
    w->rate = 0;
    if (f->v.dims == 2) {
        lean = rt_clamp(lean, -m->final_lean, m->final_lean) - f->push / 10;
        w->pitch = rt_clamp(lean, -m->final_tilt, m->final_tilt) - rt_trim(&f->v, 0);
    }
    else {
        rt_fx away = -rt_mul(p->vy, m->final_drift) - rt_mul(p->y, m->final_offset);
        rt_shorten(&lean, &away, m->final_lean);
        lean -= f->push / 10; away -= f->push_y / 10;
        rt_shorten(&lean, &away, m->final_tilt);
        rt_point(f, lean, away);
    }
}

/* The plan, read so far ahead. */
static void rt_guide_plan(rt_flight *f) {
    const rt_model *m = f->v.m;
    rt_want *w = &f->want;
    rt_fx u[RT_AXES], n[RT_AXES], d[3], most;
    int late = f->plan.tf < RT_TURN_UNTIL, i;
    rt_gfold_at(&f->plan, m->lead_thrust, u);
    w->lift = u[RT_UP];
    rt_gfold_at(&f->plan, m->lead_turn, u);
    rt_gfold_at(&f->plan, m->lead_turn + RT_LEAD_NEXT, n);
    if (f->v.dims == 2) {
        rt_fx lean = rt_lean(u[0], u[1]);
        rt_fx next = rt_div(rt_lean(n[0], n[1]) - lean, RT_LEAD_NEXT);
        w->pitch = lean - rt_trim(&f->v, 0);
        w->rate = late ? 0 : rt_clamp(next, -m->turn_most, m->turn_most);
        return;
    }
    rt_point(f, rt_lean(u[0], u[1]), rt_lean(u[2], u[1]));
    if (late) return;
    rt_unit3(u[0], u[2], u[1], &u[0], &u[2], &u[1]);
    rt_unit3(n[0], n[2], n[1], &n[0], &n[2], &n[1]);
    d[0] = n[0] - u[0]; d[1] = n[2] - u[2]; d[2] = n[1] - u[1];
    for (i = 0; i < 3; i++) w->swing[i] = rt_div(d[i], RT_LEAD_NEXT);
    most = rt_hypot(rt_hypot(w->swing[0], w->swing[1]), w->swing[2]);
    if (most > m->turn_most)
        for (i = 0; i < 3; i++) w->swing[i] = rt_mul(w->swing[i], rt_div(m->turn_most, most));
}

/* What to do, in terms the attitude controller has. */
static void rt_guide(rt_flight *f) {
    rt_problem p;
    rt_problem_of(f, &p);
    if (!f->manual && (p.z < 0 || (!f->fresh && f->plan.tf < f->v.m->final_time))) {
        f->final = 1;
        rt_problem_of(f, &p);
    }
    rt_solve_now(f, &p);
    if (f->final) rt_guide_down(f, &p);
    else if (!f->manual) rt_guide_plan(f);
    else {
        f->want.rate = 0;
        if (f->v.dims == 2) f->want.pitch = f->stick;
        else rt_point(f, f->stick, f->stick_y);
    }
}

/* ---- the frame --------------------------------------------------------- */

/* A foot has touched. */
static int rt_judge(const rt_vehicle *v) {
    const rt_model *m = v->m;
    if (v->dims == 2) {
        if (rt_abs(v->pitch) > m->safe_tilt || rt_abs(v->rate) > m->safe_rate) return RT_TIPPED;
        if (rt_abs(v->vz) > m->safe_down || rt_abs(v->vx) > m->safe_side) return RT_HARD;
        return rt_abs(rt_foot_x(v)) > RT_PAD_HALF ? RT_MISSED : RT_LANDED;
    }
    else {
        rt_fx c, s = rt_slant(v, &c);
        if (rt_lean(s, c) > m->safe_tilt || rt_hypot(v->spin[0], v->spin[1]) > m->safe_rate) return RT_TIPPED;
        if (rt_abs(v->vz) > m->safe_down || rt_hypot(v->vx, v->vy) > m->safe_side) return RT_HARD;
        return rt_hypot(rt_foot_x(v), rt_foot_y(v)) > RT_PAD_HALF ? RT_MISSED : RT_LANDED;
    }
}

/* Fold all of the state that decides the next frame into the hash. */
static void rt_stamp(rt_flight *f) {
    const rt_vehicle *v = &f->v;
    const rt_plan *s = &f->plan;
    uint64_t h = f->hash;
    int i;
    h = rt_hash(h, f->frame); h = rt_hash(h, f->outcome); h = rt_hash(h, f->final);
    h = rt_hash(h, v->x);     h = rt_hash(h, v->z);
    h = rt_hash(h, v->vx);    h = rt_hash(h, v->vz);
    h = rt_hash(h, v->pitch); h = rt_hash(h, v->rate);
    h = rt_hash(h, v->fuel);  h = rt_hash(h, v->level); h = rt_hash(h, v->gimbal);
    h = rt_hash(h, v->out);   h = rt_hash(h, v->jammed); h = rt_hash(h, v->stuck);
    h = rt_hash(h, f->manual); h = rt_hash(h, f->stick); h = rt_hash(h, f->thrust);
    h = rt_hash(h, f->w.sway); h = rt_hash(h, f->w.now); h = rt_hash(h, f->w.blow);
    h = rt_hash(h, f->felt);  h = rt_hash(h, f->push);  h = rt_hash(h, f->relax);
    for (i = 0; i < 4; i++) h = rt_hash(h, (int64_t)f->rng.s[i]);
    h = rt_hash(h, s->tf);    h = rt_hash(h, s->step);  h = rt_hash(h, s->status);
    for (i = 0; i < 2 * s->dims + s->rows; i++) h = rt_hash(h, s->nu[i]);
    for (i = 0; i < RT_N; i++) { h = rt_hash(h, s->u[0][i]); h = rt_hash(h, s->u[1][i]); }
    if (v->dims == 3) {
        h = rt_hash(h, v->y); h = rt_hash(h, v->vy); h = rt_hash(h, v->gimbal_y);
        for (i = 0; i < 4; i++) h = rt_hash(h, v->q[i]);
        for (i = 0; i < 3; i++) h = rt_hash(h, v->spin[i]);
        h = rt_hash(h, f->stick_y);
        h = rt_hash(h, f->wy.sway); h = rt_hash(h, f->wy.now); h = rt_hash(h, f->wy.blow);
        h = rt_hash(h, f->felt_y);  h = rt_hash(h, f->push_y);
        for (i = 0; i < RT_N; i++) h = rt_hash(h, s->u[2][i]);
    }
    f->hash = h;
}

/* A type other than the first, and space, are in the hash from the start. */
static void rt_flight_begin(rt_flight *f, const rt_model *m, int dims, uint64_t seed,
                            const rt_fx *start) {
    memset(f, 0, sizeof *f);
    memcpy(f->start, start, sizeof f->start);
    f->seed = seed;
    f->hash = RT_HASH_START;
    rt_rng_seed(&f->rng, seed);
    f->v.m     = m;
    f->v.dims  = dims;
    f->v.fuel  = start[RT_FUEL];
    f->v.x     = start[RT_DOWNRANGE];
    f->v.vx    = start[RT_DRIFT];
    f->v.vz    = -start[RT_SPEED];
    f->v.pitch = start[RT_LEAN];
    f->v.level = RT_ONE / 3;
    f->v.z     = start[RT_HEIGHT] + rt_com(&f->v) + m->foot_down;
    f->w.mean  = start[RT_WIND];
    f->w.gusts = start[RT_GUSTS];
    f->fresh   = 1;
    f->thrust  = f->v.level;
    if (dims == 3) {
        f->v.pitch = 0;
        f->v.y  = start[RT_CROSSRANGE];
        f->v.vy = start[RT_CROSSDRIFT];
        f->wy.mean  = start[RT_CROSSWIND];
        f->wy.gusts = start[RT_GUSTS];
        rt_lean_to(&f->v, start[RT_LEAN], start[RT_CROSSLEAN]);
    }
    if (m != rt_models || dims != 2) f->hash = rt_hash(rt_hash(f->hash, m - rt_models), dims);
}

/* What the viewer does, before the next frame. */
static void rt_flight_input(rt_flight *f, int kind, rt_fx value) {
    rt_vehicle *v = &f->v;
    int n = (int)(value >> 32);
    switch (kind) {
    case RT_IN_WIND:   f->w.mean = value; break;
    case RT_IN_GUSTS:  f->w.gusts = f->wy.gusts = value; break;
    case RT_IN_KICK:   rt_wind_kick(&f->w, value); break;
    case RT_IN_ENGINE: v->out = n ? v->out | 1 << (n - 1) : 0; break;
    case RT_IN_GIMBAL: v->jammed = n; break;
    case RT_IN_VALVE:  v->stuck = n; break;
    case RT_IN_STICK:  f->stick = value; break;
    case RT_IN_THRUST: f->thrust = value; break;
    case RT_IN_CROSSWIND:  f->wy.mean = value; break;
    case RT_IN_CROSSKICK:  rt_wind_kick(&f->wy, value); break;
    case RT_IN_CROSSSTICK: f->stick_y = value; break;
    default:
        /* guidance takes it back from wherever it is, its old plan forgotten */
        if (n != f->manual) { f->final = 0; f->fresh = 1; }
        f->manual = n;
        f->stick = f->stick_y = 0;
        f->thrust = v->level;
        break;
    }
}

/* A step of the control and of the vehicle, so long after the frame began. */
static inline void rt_flight_step(rt_flight *f, rt_fx since) {
    rt_vehicle *v = &f->v;
    if (v->dims == 2) {
        f->gimbal = rt_gimbal_for(v, &f->want, since);
        f->throttle = f->manual ? f->thrust : rt_throttle_for(v, &f->want);
        rt_step_plane(v, f->throttle, f->gimbal, rt_wind_at(&f->w, v->z));
    }
    else {
        rt_gimbals_for(v, &f->want, since, &f->gimbal, &f->gimbal_y);
        f->throttle = f->manual ? f->thrust : rt_throttle_for(v, &f->want);
        rt_step_space(v, f->throttle, f->gimbal, f->gimbal_y,
                      rt_wind_at(&f->w, v->z), rt_wind_at(&f->wy, v->z));
    }
}

/* One frame, of a flight that is not over. Every flight ends: with no fuel it
 * falls, and at the least throttle it burns. */
static void rt_flight_frame(rt_flight *f) {
    rt_vehicle *v = &f->v;
    int i;
    rt_wind_frame(&f->w, &f->rng);
    if (v->dims == 3) rt_wind_frame(&f->wy, &f->rng);
    if (f->frame) rt_feel(f);
    rt_guide(f);
    for (i = 0; i < RT_STEPS && !f->outcome; i++) {
        rt_flight_step(f, RT_FRAME_TIME / RT_STEPS * i);
        if (rt_clearance(v) <= 0) {
            f->outcome = rt_judge(v);
            v->level = 0;
        }
    }
    f->frame++;
    if (rt_abs(v->x) > RT_FAR || rt_abs(v->y) > RT_FAR || v->z > RT_FAR) f->outcome = RT_GONE;
    rt_stamp(f);
}

/* ---- what a seed stands for -------------------------------------------- */

/* The standard start: so high, as fast as leaves room to stop, off to one side
 * and drifting, in some wind with gusts of up to half as much again. In space it
 * is off to the other side as well, which is drawn last, so that a seed is the
 * same across the screen in both. */
static void rt_start_of(const rt_model *m, uint64_t seed, rt_fx *start) {
    rt_rng r;
    rt_fx h;
    rt_rng_seed(&r, seed ^ 0x5261636b65745464u);
    h = start[RT_HEIGHT] = rt_rng_range(&r, m->height_least, m->height_most);
    start[RT_SPEED]     = rt_rng_range(&r, m->speed_least, m->speed_least + (h - m->speed_from) / m->speed_per);
    start[RT_DOWNRANGE] = rt_rng_range(&r, -h / m->side, h / m->side);
    start[RT_DRIFT]     = rt_rng_range(&r, -m->drift, m->drift);
    start[RT_LEAN]      = rt_rng_range(&r, -m->lean, m->lean);
    start[RT_FUEL]      = rt_rng_range(&r, m->fuel_least, m->fuel_likely);
    start[RT_WIND]      = rt_rng_range(&r, -m->wind, m->wind);
    start[RT_GUSTS]     = rt_rng_range(&r, 0, RT_HALF);
    start[RT_CROSSRANGE] = rt_rng_range(&r, -h / m->side, h / m->side);
    start[RT_CROSSDRIFT] = rt_rng_range(&r, -m->drift, m->drift);
    start[RT_CROSSLEAN]  = rt_rng_range(&r, -m->lean, m->lean);
    start[RT_CROSSWIND]  = rt_rng_range(&r, -m->wind, m->wind);
}

#endif
