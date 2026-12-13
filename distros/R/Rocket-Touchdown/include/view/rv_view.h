#ifndef RV_VIEW_H
#define RV_VIEW_H

/* What there is to see of a run: the plan, the plans before it, where it has been,
 * gauges, a sentence. It knows nothing of terminals, or of any other way of showing
 * it. It reads the run and puts nothing in.
 *
 * This is for the eye, and the one place where the engine's numbers become floating
 * point. Nothing of it gets into a flight. */

#include <math.h>
#include "rt/rt_run.h"

#define RV_TRAIL    8           /* frames between the places remembered */
#define RV_GHOST    16          /* frames between the plans remembered */
#define RV_GHOSTS   6           /* and how many are */
#define RV_PAST     4           /* frames between the gauges remembered */
#define RV_GAUGES   8
#define RV_POINT    6           /* numbers to a point of a plan */
#define RV_DEGREES  57.29577951308232

#define RV_NUMBER(x) ((double)(x) / 4294967296.0)

/* A point: across and up, how hard it burns and how far it leans; and away, and how
 * far it leans that way. */
typedef float rv_plan[RT_N + 1][RV_POINT];

typedef struct { float x, z, y; } rv_place;
typedef struct { int frame; float level, share[RV_GAUGES]; } rv_moment;

typedef struct {
    rt_run    *run;
    rv_place  *trail;
    rv_moment *past;
    int        places, room, moments, space;
    rv_plan    ghost[RV_GHOSTS], now;
    int        ghosts, planned;         /* whether there has been a plan */
    double     moved;
} rv_view;

typedef struct {
    const char *name, *label, *unit;
    char   text[16];
    double value, share;
    int    warn;
} rv_gauge;

/* ---- the plan ---------------------------------------------------------- */

static void rv_points(const rt_run *run, rv_plan to) {
    const rt_plan *s = &run->f.plan;
    int k;
    for (k = 0; k <= RT_N; k++) {
        int i = k < RT_N ? k : RT_N - 1;
        rt_fx span = s->hi[i] - s->lo[i];
        /* a throttle that is stuck has no span */
        rt_fx burn = span > 0 ? rt_clamp(rt_div(s->sg[i] - s->lo[i], span), 0, RT_ONE) : RT_ONE;
        to[k][0] = (float)RV_NUMBER(s->r[0][k]);
        to[k][1] = (float)RV_NUMBER(s->r[RT_UP][k] + rt_above(&run->f));
        to[k][2] = (float)RV_NUMBER(burn);
        to[k][3] = (float)RV_NUMBER(rt_lean(s->u[0][i], s->u[RT_UP][i]));
        to[k][4] = (float)RV_NUMBER(s->r[2][k]);
        to[k][5] = (float)RV_NUMBER(rt_lean(s->u[2][i], s->u[RT_UP][i]));
    }
}

/* Whether there is a plan to follow. */
static int rv_planning(const rv_view *v) { return v->planned && !v->run->f.outcome; }

/* How far a plan is to the side of another, at its most: at the same heights, since
 * one that only comes sooner or later has not moved. */
static double rv_between(const float (*was)[RV_POINT], int n, const float (*is)[RV_POINT], int m) {
    double most = 0;
    int k, at = 0;
    for (k = 0; k < m; k++) {
        const float *p = is[k];
        double f = 0, drop, dx, dy;
        while (at < n - 1 && was[at + 1][1] > p[1]) at++;
        if (at >= n - 1) break;
        drop = was[at][1] - was[at + 1][1];
        if (drop > 0 && p[1] < was[at][1]) f = (was[at][1] - p[1]) / drop;
        dx = p[0] - was[at][0] - f * (was[at + 1][0] - was[at][0]);
        dy = p[4] - was[at][4] - f * (was[at + 1][4] - was[at][4]);
        dx = sqrt(dx * dx + dy * dy);
        if (dx > most) most = dx;
    }
    return most;
}

/* Seconds from one point of the plan to the next. */
static double rv_apart(const rv_view *v) { return RV_NUMBER(v->run->f.plan.tf) / RT_N; }

/* The point where the plan goes from idling to burning, when that is a second off or
 * more; or 0. */
static int rv_ignition(const rv_view *v) {
    int k;
    for (k = 1; rv_planning(v) && k <= RT_N; k++)
        if (k * rv_apart(v) >= 1 && v->now[k][2] >= 0.5f && v->now[k - 1][2] < 0.5f) return k;
    return 0;
}

/* ---- gauges ------------------------------------------------------------ */

static double rv_share(double value, double most) {
    double share = value / most;
    return share < 0 ? 0 : share > 1 ? 1 : share;
}

static void rv_set(rv_gauge *g, const char *name, const char *label, const char *unit,
                   double value, double most, const char *form, int warn) {
    g->name = name; g->label = label; g->unit = unit;
    g->value = value; g->warn = warn;
    g->share = rv_share(fabs(value), most);
    snprintf(g->text, sizeof g->text, form, value);
}

/* How far it leans and how hard the wind blows: in the plane that has a side. */
static double rv_lean(const rt_flight *f) {
    rt_fx c, s;
    if (f->v.dims == 2) return RV_NUMBER(f->v.pitch) * RV_DEGREES;
    s = rt_slant(&f->v, &c);
    return RV_NUMBER(rt_lean(s, c)) * RV_DEGREES;
}

static double rv_wind(const rt_flight *f) {
    double across = RV_NUMBER(rt_wind_at(&f->w, f->v.z));
    double away = RV_NUMBER(rt_wind_at(&f->wy, f->v.z));
    return f->v.dims == 2 ? across : sqrt(across * across + away * away);
}

static void rv_gauges(const rt_flight *f, double moved, rv_gauge *g) {
    const rt_vehicle *v = &f->v;
    const rt_model *m = v->m;
    double high = RV_NUMBER(rt_clearance(v)), down = -RV_NUMBER(v->vz), lean = rv_lean(f);
    double wind = rv_wind(f), fuel = RV_NUMBER(v->fuel), level = 100 * RV_NUMBER(v->level);
    int low = high < 50;
    rv_set(g + 0, "altitude", "ALT", "m", high > 0 ? high : 0, RV_NUMBER(f->start[RT_HEIGHT]), "%.0f", 0);
    rv_set(g + 1, "velocity", "VEL", "m/s", down, 150, "%.1f", low && down > 30);
    if (down < 0) g[1].share = 0;
    rv_set(g + 2, "fuel", "FUEL", "kg", fuel, RV_NUMBER(m->fuel_most), "%.0f",
           f->plan.status == RT_PLAN_DRY || fuel < 0.0375 * RV_NUMBER(m->fuel_most));
    rv_set(g + 3, "throttle", "THR", "%", level, 100, "%.0f", level > 95);
    rv_set(g + 4, "togo", "T-GO", f->final ? "" : "s", RV_NUMBER(f->plan.tf), 40, f->final ? "final" : "%.1f", 0);
    rv_set(g + 5, "lean", "LEAN", "deg", lean, 30, "%+.1f",
           low && fabs(lean) > RV_NUMBER(m->safe_tilt) * RV_DEGREES);
    rv_set(g + 6, "wind", "WIND", "m/s", wind, 40, "%+.1f", fabs(wind) > 25);
    rv_set(g + 7, "replan", "MOVE", "m", moved, 40, "%.1f", moved > 20);
}

/* ---- words ------------------------------------------------------------- */

/* How it goes, or how it went, in a sentence. */
static void rv_says(const rt_flight *f, char *to, size_t room) {
    static const char *const ends[RT_OUTCOMES] = { "", "LANDED", "DOWN, OFF THE PAD",
        "CRASHED: too fast", "CRASHED: tipped over", "LOST" };
    const rt_vehicle *v = &f->v;
    const rt_plan *s = &f->plan;
    double miss = RV_NUMBER(rt_hypot(s->miss[0], s->miss[2]));
    if (f->outcome)
        snprintf(to, room, "%s, %.1f m from the centre at %.1f m/s, %.0f kg left; burned %.0f, planned %.0f",
            ends[f->outcome], RV_NUMBER(rt_hypot(rt_foot_x(v), rt_foot_y(v))),
            RV_NUMBER(rt_hypot(rt_hypot(v->vx, v->vy), v->vz)), RV_NUMBER(v->fuel),
            RV_NUMBER(f->start[RT_FUEL] - v->fuel), RV_NUMBER(f->first));
    else if (!f->frame) snprintf(to, room, "ready");
    else if (f->manual && v->dims == 2)
        snprintf(to, room, "by hand: lean %+.0f, throttle %.0f%%",
            RV_NUMBER(f->stick) * RV_DEGREES, 100 * RV_NUMBER(f->thrust));
    else if (f->manual)
        snprintf(to, room, "by hand: lean %+.0f and %+.0f away, throttle %.0f%%",
            RV_NUMBER(f->stick) * RV_DEGREES, RV_NUMBER(f->stick_y) * RV_DEGREES, 100 * RV_NUMBER(f->thrust));
    else if (f->final) snprintf(to, room, "final descent");
    else if (s->status == RT_PLAN_DRY)
        snprintf(to, room, "the plan needs %.0f kg and there is not enough", RV_NUMBER(s->fuel));
    else if (s->status == RT_PLAN_SHORT && miss < 1) snprintf(to, room, "the plan arrives drifting");
    else if (s->status == RT_PLAN_SHORT) snprintf(to, room, "the plan falls %.0f m short of the pad", miss);
    else if (s->status == RT_PLAN_HARD) snprintf(to, room, "no plan stops in time");
    else snprintf(to, room, "on plan: %.0f kg, %.1f s", RV_NUMBER(s->fuel), RV_NUMBER(s->tf));
}

/* What is broken, in words, each: the one after so many, or nothing. */
static const char *rv_fault(const rt_vehicle *v, int which, char *to, size_t room) {
    int i;
    for (i = 0; i < v->m->engines; i++) {
        if (!(v->out >> i & 1) || which--) continue;
        snprintf(to, room, "engine %d out", i + 1);
        return to;
    }
    if (v->jammed && !which--) return "gimbal jammed";
    if (v->stuck && !which--) return "throttle stuck";
    return NULL;
}

/* ---- looking ----------------------------------------------------------- */

static void rv_end(rv_view *v) {
    if (v->run) rt_run_drop(v->run);
    RT_FREE(v->trail);
    RT_FREE(v->past);
    memset(v, 0, sizeof *v);
}

/* After a frame, or before the first. */
static void rv_update(rv_view *v) {
    const rt_flight *f = &v->run->f;
    if (f->frame) {
        rv_points(v->run, v->now);
        v->planned = 1;
        if (f->frame % RV_GHOST == 1) {
            if (v->ghosts) v->moved = rv_between((const float (*)[RV_POINT])v->ghost[0], RT_N + 1,
                                                  (const float (*)[RV_POINT])v->now, RT_N + 1);
            memmove(v->ghost + 1, v->ghost, (RV_GHOSTS - 1) * sizeof *v->ghost);
            memcpy(v->ghost, v->now, sizeof v->now);
            if (v->ghosts < RV_GHOSTS) v->ghosts++;
        }
    }
    if (f->frame % RV_TRAIL == 0) {
        rv_place p;
        p.x = (float)RV_NUMBER(rt_foot_x(&f->v));
        p.z = (float)RV_NUMBER(rt_clearance(&f->v));
        p.y = (float)RV_NUMBER(rt_foot_y(&f->v));
        if (v->places == v->room) {
            v->room = 2 * v->room + 64;
            v->trail = (rv_place *)RT_AGAIN(v->trail, v->room * sizeof *v->trail);
        }
        v->trail[v->places++] = p;
    }
    if (f->frame % RV_PAST == 0) {
        rv_gauge g[RV_GAUGES];
        rv_moment m;
        int i;
        rv_gauges(f, v->moved, g);
        m.frame = f->frame;
        m.level = (float)RV_NUMBER(f->v.level);
        for (i = 0; i < RV_GAUGES; i++) m.share[i] = (float)g[i].share;
        if (v->moments == v->space) {
            v->space = 2 * v->space + 128;
            v->past = (rv_moment *)RT_AGAIN(v->past, v->space * sizeof *v->past);
        }
        v->past[v->moments++] = m;
    }
}

/* A view of a run, with nothing remembered. */
static void rv_begin(rv_view *v, rt_run *run) {
    rt_run_hold(run);               /* it may be the one there is */
    rv_end(v);
    v->run = run;
    rv_update(v);
}

#endif
