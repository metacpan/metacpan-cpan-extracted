#ifndef RT_GFOLD_H
#define RT_GFOLD_H

/* Fuel optimal powered descent, solved in fixed point.
 *
 * The problem is GFOLD's (Acikmese and Ploen 2007; Blackmore, Acikmese and
 * Scharf 2010; Acikmese, Carson and Blackmore 2013). A point mass, thrust
 * acceleration u and its slack sigma constant over each of RT_N intervals,
 * z the log of the mass:
 *
 *     minimise    the integral of sigma
 *     subject to  r' = v,  v' = u + g + d,  z' = -sigma / ve
 *                 |u| <= sigma
 *                 rho1 e^-z <= sigma <= rho2 e^-z
 *                 u_z >= cos(theta) sigma, theta by node
 *                 r above the glide slope
 *                 r = 0 and v = (0, vfz) at tf
 *
 * and tf chosen to make the cost least. What differs from the papers is how
 * it is solved; docs: Rocket::Touchdown::Manual::Guidance.
 *
 * With tf fixed, multipliers nu on the terminal state and on the glide slope
 * nodes that touch turn the problem into one per node, whose answer is closed
 * form: thrust along the primer vector p, clipped to the sector, at a thrust
 * bound unless p is within a whisker of the price of thrust. A linear function
 * over the relaxed cone |u| <= sigma has its least value where |u| = sigma,
 * which is the lossless part of lossless convexification seen from the dual.
 * So the unknowns are the multipliers, two for each axis and at most RT_ROWS
 * more, and the dual is maximised by a semismooth Newton method. A proximal term
 * centred on the last plan makes the dual smooth, and makes the last plan worth
 * having.
 *
 * The problem is in the plane or in space; the axes are x, z and then y, so that
 * up is always RT_UP. In space the answer of a node lies in the plane of its
 * primer vector and the vertical, and is the planar one there. Only the dual and
 * the drag are written twice.
 *
 * The sums over nodes are left as sums, not means, throughout. */

#include <string.h>
#include "rt_fixed.h"
#include "rt_air.h"

#define RT_N            60
#define RT_ROWS         8               /* glide slope nodes held at once */
#define RT_AXES         3               /* at most */
#define RT_UP           1
#define RT_M            (2 * RT_AXES + RT_ROWS)
#define RT_SAME         RT_Q(98, 100)   /* cosine of two ways that are one, round the glide slope */

#define RT_PROX         4               /* the proximal weight is 2^-4 */
#define RT_CALM         1               /* its centre is 2^-1 of the way to upright */
#define RT_PRICE        RT_I(4)         /* of thrust above the planning bound */
#define RT_RIDGE        (RT_ONE >> 12)  /* dual proximal weight */

/* A multiplier held in a box is an exact penalty on its constraint, and the box
 * is the price of breaking it: m/s of thrust for each m/s of the wrong speed, and
 * times tf for each metre of the wrong place. In the last seconds, where it
 * matters, the pad is the cheapest of them. */
#define RT_CAP          RT_I(8)         /* vertical speed */
#define RT_CAP_FALL     RT_I(16)        /* height, over tf */
#define RT_CAP_DRIFT    RT_I(6)         /* drift, and up to 8 times that with tf */
#define RT_PAD_PRICE    3               /* the pad, whatever tf is */
#define RT_CAP_SLOPE    RT_I(16)

#define RT_NEWTON       8               /* steps in a pass */
#define RT_TOL          (RT_ONE >> 11)  /* of a gradient, summed over the nodes */
#define RT_REACH        RT_I(8)         /* of one step, any multiplier */
#define RT_CUTS         5               /* of a step that went too far */

#define RT_GRACE        3               /* passes for a new row to settle in */

#define RT_FAST         RT_I(500)       /* m/s, the most drag is worked out for */

#define RT_TF_LEAST     RT_Q(3, 4)
#define RT_TF_MOST      RT_I(150)

typedef struct {
    int   dims;                 /* 2 or 3 */
    rt_fx x, z, vx, vz;         /* from the point to arrive at */
    rt_fx y, vy;
    rt_fx mass, fuel, exhaust;
    rt_fx tmin, tmax;           /* newtons the plan may use */
    rt_fx treserve;             /* and may use at RT_PRICE */
    rt_fx vfz;                  /* vertical speed to arrive with */
    rt_fx tilt, tilt_end, tilt_rate;    /* sector: least of tilt and
                                           tilt_end + tilt_rate * time left */
    rt_fx slope, slope_slack;   /* tangent of the glide slope, and how far
                                   below the pad its apex is */
    rt_fx along, across, broad; /* half the drag areas, as the vehicle has them;
                                   along of 0 plans in a vacuum */
    rt_fx wind, wind_y;         /* horizontal, as guidance believes it */
} rt_problem;

enum { RT_PLAN_GOOD, RT_PLAN_SHORT, RT_PLAN_HARD, RT_PLAN_DRY };

typedef struct {
    /* the answer */
    int   dims;
    rt_fx tf, fuel, dv;
    rt_fx miss[RT_AXES], miss_v[RT_AXES];
    int   status, passes, evals, budget, settled;
    rt_fx u[RT_AXES][RT_N], sg[RT_N];
    rt_fx r[RT_AXES][RT_N + 1], v[RT_AXES][RT_N + 1];
    rt_fx d[RT_AXES][RT_N];
    /* carried from one solve to the next: the multipliers of the speeds, of the
     * places, and of the rows */
    rt_fx nu[RT_M];
    int   rows, row_node[RT_ROWS], row_side[RT_ROWS];
    rt_fx row_way[RT_ROWS][2];  /* the way from the pad, in space */
    int   grace;                /* passes left for a new row to settle in */
    rt_fx along[RT_N];          /* primer vector along the thrust */
    rt_fx slant, step;          /* dJ/dtf, and how far tf last moved */
    /* the problem at this tf */
    rt_fx h, b[RT_M], tau[RT_N], weight[RT_ROWS][RT_N], slope;
    rt_fx low[RT_M], high[RT_M];
    rt_fx lo[RT_N], hi[RT_N], top[RT_N], c[RT_N];
    rt_fx ex[RT_N], ez[RT_N];   /* right edge of the sector; the left mirrors */
    /* the trial point of the last evaluation */
    rt_fx tu[RT_AXES][RT_N], ts[RT_N], ta[RT_N];
} rt_plan;

/* How far it is along the ground, of the three axes. */
static inline rt_fx rt_level_of(const rt_plan *s, const rt_fx *a) {
    return s->dims == 2 ? rt_abs(a[0]) : rt_hypot(a[0], a[2]);
}

/* The right edge of the sector of thrust directions, this long before the end. */
static inline void rt_sector(const rt_problem *p, rt_fx left, rt_fx *x, rt_fx *z) {
    rt_sincos(rt_min(p->tilt, p->tilt_end + rt_mul(p->tilt_rate, left)), x, z);
}

/* The direction nearest w that the sector allows, and w along it. Returns
 * the length of w when that was inside and 0 when it was not. */
static inline rt_fx rt_aim(rt_fx wx, rt_fx wz, rt_fx ex, rt_fx ez,
                           rt_fx *dx, rt_fx *dz, rt_fx *along) {
    /* both edges are the right one when w is folded to the right */
    if (rt_mul(ex, wz) > rt_mul(ez, rt_abs(wx)))
        return *along = rt_unit(wx, wz, dx, dz);
    *dx = wx < 0 ? -ex : ex; *dz = ez;
    *along = rt_mul(wx, *dx) + rt_mul(wz, *dz);
    return 0;
}

/* What the air does to a node of the plan, about the last one: the acceleration
 * wanted of it. air is its density over the mass, times 1024. */
static inline void rt_gfold_drag(const rt_problem *p, const rt_plan *s, int k, rt_fx air, rt_fx *f) {
    /* a plan that cannot land can be going at any speed at all */
    rt_fx rx = rt_clamp((s->v[0][k] + s->v[0][k + 1]) / 2 - p->wind, -RT_FAST, RT_FAST);
    rt_fx rz = rt_clamp((s->v[1][k] + s->v[1][k + 1]) / 2, -RT_FAST, RT_FAST);
    rt_fx ex, ez, fa, fn, q;
    if (s->dims == 2) {
        q = rt_mul(air, rt_hypot(rx, rz));
        rt_unit(s->u[0][k], s->u[1][k], &ex, &ez);
        fa = rt_mul(rx, ex) + rt_mul(rz, ez);
        fn = rt_mul(rx, ez) - rt_mul(rz, ex);
        fa = -rt_mul(rt_mul(q, p->along), fa) / 1024;
        fn = -rt_mul(rt_mul(q, p->across) + rt_mul(rt_mul(air, p->broad), rt_abs(fn)), fn) / 1024;
        f[0] = rt_mul(fa, ex) + rt_mul(fn, ez);
        f[1] = rt_mul(fa, ez) - rt_mul(fn, ex);
    }
    else {
        rt_fx ry = rt_clamp((s->v[2][k] + s->v[2][k + 1]) / 2 - p->wind_y, -RT_FAST, RT_FAST);
        rt_fx ey, nx, ny, nz;
        q = rt_mul(air, rt_hypot(rt_hypot(rx, ry), rz));
        rt_unit3(s->u[0][k], s->u[2][k], s->u[1][k], &ex, &ey, &ez);
        fa = rt_mul(rx, ex) + rt_mul(rz, ez) + rt_mul(ry, ey);
        nx = rx - rt_mul(fa, ex); nz = rz - rt_mul(fa, ez); ny = ry - rt_mul(fa, ey);
        fn = rt_hypot(rt_hypot(nx, ny), nz);
        fn = -(rt_mul(q, p->across) + rt_mul(rt_mul(air, p->broad), fn));
        fa = -rt_mul(rt_mul(q, p->along), fa);
        f[0] = (rt_mul(fa, ex) + rt_mul(fn, nx)) / 1024;
        f[1] = (rt_mul(fa, ez) + rt_mul(fn, nz)) / 1024;
        f[2] = (rt_mul(fa, ey) + rt_mul(fn, ny)) / 1024;
    }
}

/* The problem as it is at this tf, about the last plan: thrust bounds from its
 * mass, price of thrust from the adjoint of its log-mass, drag from its path. */
static void rt_gfold_frame(const rt_problem *p, rt_plan *s) {
    const rt_fx from[RT_AXES] = { p->x, p->z, p->y }, fast[RT_AXES] = { p->vx, p->vz, p->vy };
    rt_fx tf = s->tf, h = s->h = tf / RT_N;
    rt_fx lo0 = rt_div(p->tmin, p->mass), hi0 = rt_div(p->tmax, p->mass);
    rt_fx top0 = rt_div(p->treserve, p->mass);
    rt_fx per = rt_div(RT_ONE, p->exhaust), spent = 0, c = RT_ONE;
    rt_fx reach, sum[RT_AXES] = { 0, 0, 0 }, turn[RT_AXES] = { 0, 0, 0 };
    int n = s->dims, k, i, a;

    for (k = 0; k < RT_N; k++) {
        rt_fx burn = rt_mul(s->sg[k], h), grow;
        /* no plan that lands burns the half of this */
        grow = rt_exp(rt_min(rt_mul(spent + burn / 2, per), RT_ONE));
        spent += burn;
        s->lo[k]  = rt_mul(lo0, grow);
        s->hi[k]  = rt_mul(hi0, grow);
        s->top[k] = rt_mul(top0, grow);
        rt_sector(p, tf - h * k - h / 2, &s->ex[k], &s->ez[k]);
        if (p->along) {
            rt_fx f[RT_AXES];
            rt_gfold_drag(p, s, k, rt_mul(rt_density(s->r[1][k]), rt_div(grow, p->mass / 1024)), f);
            for (a = 0; a < n; a++) s->d[a][k] += (f[a] - s->d[a][k]) / 4;
        }
        else for (a = 0; a < n; a++) s->d[a][k] = 0;
        for (a = 0; a < n; a++) {
            sum[a] += s->d[a][k];
            turn[a] += rt_mul(s->d[a][k], s->tau[k]);
        }
    }
    per = rt_mul(per, h) / 2;
    for (k = RT_N - 1; k >= 0; k--) {
        rt_fx half = rt_mul(rt_mul(per, s->sg[k]), s->along[k] - c);
        s->c[k] = c - half;
        c = s->c[k] - half;
    }

    for (a = 0; a < n; a++) {
        int up = a == RT_UP;
        rt_fx g = up ? RT_G : 0;
        s->b[a] = RT_N * (rt_div((up ? p->vfz : 0) - fast[a], tf) + g) - sum[a];
        s->b[n + a] = RT_N * (rt_div(rt_div(-from[a], tf) - fast[a], tf) + g / 2) - turn[a];
        s->high[a] = up ? RT_CAP : rt_clamp(tf, RT_CAP_DRIFT, 8 * RT_CAP_DRIFT);
        s->high[n + a] = up ? RT_CAP_FALL : RT_PAD_PRICE * tf;
        s->low[a] = -s->high[a]; s->low[n + a] = -s->high[n + a];
    }
    s->slope = p->slope;
    for (i = 0; i < s->rows; i++) {
        int m = 2 * n + i, j = s->row_node[i];
        rt_fx nx = s->row_side[i] * p->slope, ny = 0, tau = RT_I(j) / RT_N, held = 0;
        if (n == 3) { nx = -rt_mul(p->slope, s->row_way[i][0]); ny = -rt_mul(p->slope, s->row_way[i][1]); }
        for (k = 0; k < RT_N; k++) {
            rt_fx w = k < j ? RT_I(2 * (j - k) - 1) / (2 * RT_N) : 0;
            s->weight[i][k] = w;
            held += rt_mul(w, rt_mul(nx, s->d[0][k]) + s->d[1][k] + rt_mul(ny, s->d[2][k]));
        }
        reach = rt_div(rt_mul(nx, p->x) + p->z + rt_mul(ny, p->y) + p->slope_slack, tf);
        reach = rt_div(reach + rt_mul(rt_mul(nx, p->vx) + p->vz + rt_mul(ny, p->vy), tau), tf);
        reach -= rt_mul(RT_G / 2, rt_mul(tau, tau));
        s->b[m] = -RT_N * reach - held;
        s->low[m] = 0; s->high[m] = RT_CAP_SLOPE;
    }
}

/* How hard to burn for a thrust along the primer of this much, and how that turns
 * with it: not at all, at a bound. */
static inline rt_fx rt_gfold_burn(const rt_plan *s, int k, rt_fx sg, rt_fx *push) {
    if (sg <= s->lo[k]) return s->lo[k];
    if (sg <= s->hi[k]) { *push = RT_I(1 << RT_PROX); return sg; }
    sg -= rt_mul(s->c[k], RT_PRICE - RT_ONE) * (1 << RT_PROX);
    if (sg <= s->hi[k]) return s->hi[k];
    if (sg <= s->top[k]) { *push = RT_I(1 << RT_PROX); return sg; }
    return s->top[k];
}

/* The dual at nu: its gradient and minus its generalised Hessian, the lower
 * triangle of an RT_M square. The thrust that answers nu is left in tu, ts, ta.
 * This one is for the plane. */
static void rt_gfold_dual2(rt_plan *s, const rt_fx *nu, rt_fx *grad, rt_fx *H) {
    int m = 4 + s->rows, i, j, k;
    rt_fx ax = 0, az = 0, bx = 0, bz = 0;
    rt_fx one[3] = { 0, 0, 0 }, two[3] = { 0, 0, 0 }, three[3] = { 0, 0, 0 };
    for (k = 0; k < RT_N; k++) {
        rt_fx tau = s->tau[k];
        rt_fx px = nu[0] + rt_mul(nu[2], tau), pz = nu[1] + rt_mul(nu[3], tau);
        rt_fx cx, wx, wz, ex, ez, along, len, sg, ux, uz, turn, push, D[3], T[3];
        if (m > 4) {
            rt_fx left = 0, right = 0;
            for (i = 4; i < m; i++) {
                rt_fx w = rt_mul(nu[i], s->weight[i - 4][k]);
                if (s->row_side[i - 4] > 0) right += w;
                else left += w;
            }
            px += rt_mul(s->slope, right - left);
            pz += right + left;
        }
        cx = s->u[0][k] - rt_shr(s->u[0][k], RT_CALM);
        wx = cx + px * (1 << RT_PROX);
        wz = s->u[1][k] + pz * (1 << RT_PROX);
        len = rt_aim(wx, wz, s->ex[k], s->ez[k], &ex, &ez, &along);
        sg = along - s->c[k] * (1 << RT_PROX);
        push = turn = D[1] = 0;
        if (sg <= s->lo[k] && len < s->lo[k]) {
            /* below the least thrust, where u may be shorter than sigma: inside
             * the segment the pointing limit cuts from the disc, or on its chord */
            rt_fx chord = rt_mul(s->lo[k], s->ez[k]);
            rt_fx half = rt_mul(s->lo[k], s->ex[k]);
            sg = s->lo[k];
            ux = rt_clamp(wx, -half, half);
            uz = len ? rt_max(wz, chord) : chord;
            D[0] = ux == wx ? RT_I(1 << RT_PROX) : 0;
            D[2] = uz == wz ? RT_I(1 << RT_PROX) : 0;
            s->ta[k] = rt_div(rt_mul(px, ux) + rt_mul(pz, uz), sg);
        }
        else {
            sg = rt_gfold_burn(s, k, sg, &push);
            ux = rt_mul(ex, sg); uz = rt_mul(ez, sg);
            s->ta[k] = rt_mul(px, ex) + rt_mul(pz, ez);
            if (len) turn = rt_div(sg, len) * (1 << RT_PROX);
            push -= turn;
            D[1] = rt_mul(push, ex);
            D[0] = rt_mul(D[1], ex) + turn;
            D[1] = rt_mul(D[1], ez);
            D[2] = rt_mul(rt_mul(push, ez), ez) + turn;
        }
        s->tu[0][k] = ux; s->tu[1][k] = uz; s->ts[k] = sg;
        ax += ux; bx += rt_mul(tau, ux);
        az += uz; bz += rt_mul(tau, uz);
        for (i = 0; i < 3; i++) {
            T[i] = rt_mul(tau, D[i]);
            one[i] += D[i]; two[i] += T[i]; three[i] += rt_mul(tau, T[i]);
        }
        if (m > 4) {
            /* a row's direction is (side slope, 1): what D makes of the two there
             * are, and of each with each, is the same for every row */
            rt_fx lean = rt_mul(s->slope, ux);
            rt_fx tilt = rt_mul(s->slope, D[1]), across = rt_mul(s->slope, D[0]);
            rt_fx apart = rt_mul(s->slope, across);
            for (i = 4; i < m; i++) {
                rt_fx w = s->weight[i - 4][k], fx, fz;
                int side = s->row_side[i - 4];
                if (!w) continue;
                grad[i] -= rt_mul(w, side * lean + uz);
                fx = rt_mul(w, side * across + D[1]);
                fz = rt_mul(w, side * tilt + D[2]);
                H[i * RT_M + 0] += fx; H[i * RT_M + 2] += rt_mul(tau, fx);
                H[i * RT_M + 1] += fz; H[i * RT_M + 3] += rt_mul(tau, fz);
                fz = rt_mul(w, D[2] + apart + 2 * side * tilt);     /* with its own side */
                fx = rt_mul(w, D[2] - apart);                       /* and the other */
                for (j = 4; j <= i; j++)
                    H[i * RT_M + j] += rt_mul(s->weight[j - 4][k], s->row_side[j - 4] == side ? fz : fx);
            }
        }
    }
    grad[0] -= ax; grad[1] -= az; grad[2] -= bx; grad[3] -= bz;
    H[0 * RT_M + 0] += one[0];
    H[1 * RT_M + 0] += one[1]; H[1 * RT_M + 1] += one[2];
    H[2 * RT_M + 0] += two[0]; H[2 * RT_M + 1] += two[1]; H[2 * RT_M + 2] += three[0];
    H[3 * RT_M + 0] += two[1]; H[3 * RT_M + 1] += two[2]; H[3 * RT_M + 2] += three[1];
    H[3 * RT_M + 3] += three[2];
}

/* And in space. The direction is found in the plane of w and the vertical, where
 * it is h along the ground; what turns it there is as before, and what swings it
 * round the vertical is the rest. A symmetric 3 x 3 is its lower triangle. */
static void rt_gfold_dual3(rt_plan *s, const rt_fx *nu, rt_fx *grad, rt_fx *H) {
    static const int at[3][3] = { { 0, 1, 3 }, { 1, 2, 4 }, { 3, 4, 5 } };
    int m = 6 + s->rows, i, j, k;
    rt_fx a[3] = { 0, 0, 0 }, b[3] = { 0, 0, 0 };
    rt_fx one[6] = { 0 }, two[6] = { 0 }, three[6] = { 0 };
    for (k = 0; k < RT_N; k++) {
        rt_fx tau = s->tau[k], p[3], u[3], D[6], wx, wy, wz, h, hx, hy;
        rt_fx ea, ez, along, len, sg, turn, push;
        for (i = 0; i < 3; i++) p[i] = nu[i] + rt_mul(nu[3 + i], tau);
        for (i = 6; i < m; i++) {
            rt_fx w = rt_mul(nu[i], s->weight[i - 6][k]);
            rt_fx out = rt_mul(w, s->slope);
            p[0] -= rt_mul(out, s->row_way[i - 6][0]);
            p[1] += w;
            p[2] -= rt_mul(out, s->row_way[i - 6][1]);
        }
        wx = s->u[0][k] - rt_shr(s->u[0][k], RT_CALM) + p[0] * (1 << RT_PROX);
        wy = s->u[2][k] - rt_shr(s->u[2][k], RT_CALM) + p[2] * (1 << RT_PROX);
        wz = s->u[1][k] + p[1] * (1 << RT_PROX);
        h = rt_unit(wx, wy, &hx, &hy);
        len = rt_aim(h, wz, s->ex[k], s->ez[k], &ea, &ez, &along);
        sg = along - s->c[k] * (1 << RT_PROX);
        push = turn = 0;
        if (sg <= s->lo[k] && len < s->lo[k]) {
            rt_fx chord = rt_mul(s->lo[k], s->ez[k]), half = rt_mul(s->lo[k], s->ex[k]);
            sg = s->lo[k];
            u[0] = wx; u[2] = wy;
            turn = RT_I(1 << RT_PROX);
            push = turn;                /* along the ground, and across that */
            if (h > half) {
                u[0] = rt_mul(hx, half); u[2] = rt_mul(hy, half);
                push = 0;
                turn = rt_div(half, h) * (1 << RT_PROX);
            }
            u[1] = len ? rt_max(wz, chord) : chord;
            D[0] = rt_mul(rt_mul(push, hx), hx) + rt_mul(rt_mul(turn, hy), hy);
            D[3] = rt_mul(rt_mul(push - turn, hx), hy);
            D[5] = rt_mul(rt_mul(push, hy), hy) + rt_mul(rt_mul(turn, hx), hx);
            D[1] = D[4] = 0;
            D[2] = u[1] == wz ? RT_I(1 << RT_PROX) : 0;
            s->ta[k] = rt_div(rt_mul(p[0], u[0]) + rt_mul(p[1], u[1]) + rt_mul(p[2], u[2]), sg);
        }
        else {
            rt_fx ex = rt_mul(ea, hx), ey = rt_mul(ea, hy), round = 0;
            sg = rt_gfold_burn(s, k, sg, &push);
            u[0] = rt_mul(ex, sg); u[1] = rt_mul(ez, sg); u[2] = rt_mul(ey, sg);
            s->ta[k] = rt_mul(p[0], ex) + rt_mul(p[1], ez) + rt_mul(p[2], ey);
            if (len) turn = rt_div(sg, len) * (1 << RT_PROX);
            else round = rt_div(rt_mul(ea, sg), rt_max(h, rt_mul(ea, sg))) * (1 << RT_PROX);
            push -= turn;
            D[0] = rt_mul(rt_mul(push, ex), ex) + rt_mul(rt_mul(round, hy), hy) + turn;
            D[1] = rt_mul(rt_mul(push, ex), ez);
            D[2] = rt_mul(rt_mul(push, ez), ez) + turn;
            D[3] = rt_mul(rt_mul(push, ex), ey) - rt_mul(rt_mul(round, hx), hy);
            D[4] = rt_mul(rt_mul(push, ez), ey);
            D[5] = rt_mul(rt_mul(push, ey), ey) + rt_mul(rt_mul(round, hx), hx) + turn;
        }
        s->ts[k] = sg;
        for (i = 0; i < 3; i++) {
            s->tu[i][k] = u[i];
            a[i] += u[i];
            b[i] += rt_mul(tau, u[i]);
        }
        for (i = 0; i < 6; i++) {
            rt_fx t = rt_mul(tau, D[i]);
            one[i] += D[i]; two[i] += t; three[i] += rt_mul(tau, t);
        }
        for (i = 6; i < m; i++) {
            rt_fx w = s->weight[i - 6][k], r[3], f[3];
            if (!w) continue;
            r[0] = -rt_mul(s->slope, s->row_way[i - 6][0]);
            r[2] = -rt_mul(s->slope, s->row_way[i - 6][1]);
            grad[i] -= rt_mul(w, rt_mul(r[0], u[0]) + u[1] + rt_mul(r[2], u[2]));
            for (j = 0; j < 3; j++) {
                f[j] = rt_mul(w, rt_mul(D[at[j][0]], r[0]) + D[at[j][1]] + rt_mul(D[at[j][2]], r[2]));
                H[i * RT_M + j] += f[j];
                H[i * RT_M + 3 + j] += rt_mul(tau, f[j]);
            }
            for (j = 6; j <= i; j++)
                H[i * RT_M + j] += rt_mul(s->weight[j - 6][k], f[1] - rt_mul(s->slope,
                    rt_mul(f[0], s->row_way[j - 6][0]) + rt_mul(f[2], s->row_way[j - 6][1])));
        }
    }
    for (i = 0; i < 3; i++) {
        grad[i] -= a[i]; grad[3 + i] -= b[i];
        for (j = 0; j < 3; j++) {
            if (j <= i) {
                H[i * RT_M + j] += one[at[i][j]];
                H[(3 + i) * RT_M + 3 + j] += three[at[i][j]];
            }
            H[(3 + i) * RT_M + j] += two[at[i][j]];
        }
    }
}

static void rt_gfold_dual(rt_plan *s, const rt_fx *nu, rt_fx *grad, rt_fx *H) {
    int m = 2 * s->dims + s->rows, i, j;
    for (i = 0; i < m; i++) {
        rt_fx off = nu[i] - s->nu[i];
        grad[i] = s->b[i] - rt_mul(RT_RIDGE, off);
        for (j = 0; j <= i; j++) H[i * RT_M + j] = i == j ? RT_RIDGE : 0;
    }
    s->evals += 1 + s->rows / 2;        /* what it costs, in evaluations with no rows */
    if (s->dims == 2) rt_gfold_dual2(s, nu, grad, H);
    else rt_gfold_dual3(s, nu, grad, H);
}

/* A multiplier at an end of its box that the gradient would push past it. */
static inline int rt_held(const rt_plan *s, const rt_fx *nu, const rt_fx *grad, int i) {
    return grad[i] < 0 ? nu[i] <= s->low[i] : nu[i] >= s->high[i];
}

/* The step: H d = grad for the multipliers not held, by LDL, no component
 * longer than RT_REACH. */
static void rt_gfold_step(rt_plan *s, const rt_fx *nu, const rt_fx *grad,
                          rt_fx *H, rt_fx *d) {
    int m = 2 * s->dims + s->rows, i, j, k;
    rt_fx diag[RT_M], most = RT_REACH;
    for (i = 0; i < m; i++) {
        d[i] = grad[i];
        if (rt_held(s, nu, grad, i)) {
            d[i] = 0;
            for (j = 0; j < i; j++) H[i * RT_M + j] = 0;
            for (j = i + 1; j < m; j++) H[j * RT_M + i] = 0;
        }
    }
    for (i = 0; i < m; i++) {
        for (j = 0; j <= i; j++) {
            rt_fx a = H[i * RT_M + j];
            for (k = 0; k < j; k++)
                a -= rt_mul(rt_mul(H[i * RT_M + k], diag[k]), H[j * RT_M + k]);
            if (i == j) diag[i] = rt_max(a, RT_RIDGE);
            else H[i * RT_M + j] = rt_div(a, diag[j]);
        }
        for (k = 0; k < i; k++) d[i] -= rt_mul(H[i * RT_M + k], d[k]);
    }
    for (i = m - 1; i >= 0; i--) {
        d[i] = rt_div(rt_clamp(d[i], -RT_ONE * 4096, RT_ONE * 4096), diag[i]);
        for (k = i + 1; k < m; k++) d[i] -= rt_mul(H[k * RT_M + i], d[k]);
        most = rt_max(most, rt_abs(d[i]));
    }
    for (i = 0; i < m; i++) d[i] = rt_mul(d[i], rt_div(RT_REACH, most));
}

/* How steep the dual is at nu + t d, towards d. */
static rt_fx rt_gfold_slope(rt_plan *s, const rt_fx *nu, const rt_fx *d, rt_fx t,
                            rt_fx *to, rt_fx *grad, rt_fx *H) {
    int m = 2 * s->dims + s->rows, i;
    rt_fx slope = 0;
    for (i = 0; i < m; i++) to[i] = nu[i] + rt_mul(t, d[i]);
    rt_gfold_dual(s, to, grad, H);
    for (i = 0; i < m; i++) slope += rt_mul(grad[i], d[i]);
    return slope;
}

/* Maximise the dual from where the multipliers are. It is concave and its
 * slope continuous, so a step is judged by the slope where it ends: when that
 * has turned steeply down, the top is between, and is closed in on. */
static void rt_gfold_newton(rt_plan *s) {
    int m = 2 * s->dims + s->rows, step, cut = 0, i;
    rt_fx nu[RT_M], to[RT_M], grad[RT_M], d[RT_M], own[RT_M];
    rt_fx H[RT_M * RT_M], W[RT_M * RT_M];
    s->settled = 0;
    for (i = 0; i < m; i++) nu[i] = rt_clamp(s->nu[i], s->low[i], s->high[i]);
    rt_gfold_dual(s, nu, grad, H);
    for (step = 0; step < RT_NEWTON && s->evals < s->budget; step++) {
        rt_fx worst = 0, rise = 0, a = 0, b = RT_ONE, t = RT_ONE, sa, sb, st;
        for (i = 0; i < m; i++)
            if (!rt_held(s, nu, grad, i)) worst = rt_max(worst, rt_abs(grad[i]));
        if (worst < RT_TOL) { s->settled = 1; break; }
        /* a step cut short stopped at a crease, where the curvature is between
         * what it is on the two sides */
        if (cut) for (i = 0; i < m * RT_M; i++) H[i] = (H[i] + W[i]) / 2;
        memcpy(W, H, sizeof W);
        for (i = 0; i < m; i++) own[i] = H[i * RT_M + i];
        rt_gfold_step(s, nu, grad, H, d);
        for (i = 0; i < m; i++) {
            d[i] = rt_clamp(nu[i] + d[i], s->low[i], s->high[i]) - nu[i];
            rise += rt_mul(grad[i], d[i]);
        }
        if (rise <= 0) {
            /* the box bent it downhill: each multiplier for itself is uphill */
            rise = 0;
            for (i = 0; i < m; i++) {
                d[i] = rt_clamp(nu[i] + rt_div(grad[i], own[i]), s->low[i], s->high[i]) - nu[i];
                rise += rt_mul(grad[i], d[i]);
            }
            if (rise <= 0) break;
        }
        sa = rise;
        sb = st = rt_gfold_slope(s, nu, d, t, to, grad, H);
        for (cut = 0; cut < RT_CUTS && rt_abs(st) > rise / 4; cut++) {
            if (!cut && st > 0) break;
            t = a + rt_mul(b - a, rt_clamp(rt_div(sa, sa - sb), RT_ONE / 16, RT_ONE - RT_ONE / 16));
            st = rt_gfold_slope(s, nu, d, t, to, grad, H);
            if (st > 0) { a = t; sa = st; }
            else { b = t; sb = st; }
        }
        memcpy(nu, to, sizeof nu);
    }
    memcpy(s->nu, nu, sizeof nu);
    memcpy(s->u, s->tu, sizeof s->u);
    memcpy(s->sg, s->ts, sizeof s->sg);
    memcpy(s->along, s->ta, sizeof s->along);
}

/* Fly the plan: the nodes, the misses, the fuel. */
static void rt_gfold_fly(const rt_problem *p, rt_plan *s) {
    const rt_fx from[RT_AXES] = { p->x, p->z, p->y }, fast[RT_AXES] = { p->vx, p->vz, p->vy };
    rt_fx h = s->h, dv = 0;
    int k, a;
    for (a = 0; a < s->dims; a++) {
        rt_fx r = from[a], v = fast[a], g = a == RT_UP ? RT_G : 0;
        for (k = 0; k < RT_N; k++) {
            rt_fx gain = rt_mul(s->u[a][k] + s->d[a][k] - g, h);
            s->r[a][k] = r; s->v[a][k] = v;
            r += rt_mul(h, v + gain / 2);
            v += gain;
        }
        s->r[a][RT_N] = s->miss[a] = r;
        s->v[a][RT_N] = v;
        s->miss_v[a] = a == RT_UP ? v - p->vfz : v;
    }
    for (k = 0; k < RT_N; k++) dv += rt_mul(s->sg[k], h);
    s->dv = dv;
    s->fuel = p->mass - rt_mul(p->mass, rt_exp(-rt_div(dv, p->exhaust)));
}

/* Drop the glide slope nodes that no longer touch, add the one that breaks
 * it worst. In space a row is the plane that touches the cone on the side the
 * node was, and a node may have another for another side. */
static void rt_gfold_rows(const rt_problem *p, rt_plan *s) {
    int nu = 2 * s->dims, i, n = 0, j, side, node = 0, turn = 0;
    rt_fx worst = RT_Q(1, 8), way[2] = { 0, 0 };
    for (i = 0; i < s->rows; i++) {
        if (s->nu[nu + i] <= 0) continue;
        s->nu[nu + n] = s->nu[nu + i];
        s->row_node[n] = s->row_node[i];
        memcpy(s->row_way[n], s->row_way[i], sizeof way);
        s->row_side[n++] = s->row_side[i];
    }
    if (rt_level_of(s, s->miss) > RT_ONE) n = 0;
    s->rows = n;
    if (n == RT_ROWS || rt_level_of(s, s->miss) > RT_ONE) return;
    for (j = 1; j < RT_N; j++) {
        rt_fx ex = 0, ey = 0, off = s->dims == 2 ? rt_abs(s->r[0][j])
                                  : rt_unit(s->r[0][j], s->r[2][j], &ex, &ey);
        rt_fx lack = rt_mul(p->slope, off) - s->r[1][j] - p->slope_slack;
        side = s->r[0][j] > 0 ? -1 : 1;
        for (i = 0; i < n; i++)
            if (s->row_node[i] == j && (s->dims == 2 ? s->row_side[i] == side
                : rt_mul(ex, s->row_way[i][0]) + rt_mul(ey, s->row_way[i][1]) > RT_SAME)) lack = 0;
        if (lack > worst) { worst = lack; node = j; turn = side; way[0] = ex; way[1] = ey; }
    }
    if (node) {
        s->row_node[n] = node; s->row_side[n] = turn;
        memcpy(s->row_way[n], way, sizeof way);
        s->nu[nu + n] = 0;
        s->rows = n + 1;
        s->grace = RT_GRACE;
    }
}

/* dJ/dtf: the Hamiltonian at the end of the plan. */
static rt_fx rt_gfold_slant(const rt_problem *p, const rt_plan *s) {
    rt_fx ex, ez, along, sx, sz, sg, price, work = 0;
    int last = RT_N - 1, a;
    rt_sector(p, 0, &sx, &sz);
    rt_aim(s->dims == 2 ? s->nu[0] : rt_hypot(s->nu[0], s->nu[2]), s->nu[1], sx, sz, &ex, &ez, &along);
    sg = along > RT_PRICE ? s->top[last] : along > RT_ONE ? s->hi[last] : s->lo[last];
    price = sg + rt_mul(RT_PRICE - RT_ONE, rt_max(sg - s->hi[last], 0));
    for (a = 0; a < s->dims; a++) work += rt_mul(s->nu[s->dims + a], s->v[a][RT_N]);
    return price - rt_mul(along, sg) + rt_mul(s->nu[1], RT_G) - rt_div(work, s->tf);
}

/* Whether the dual was maximised and the plan arrives. Falling short of the
 * pad is something a maximised dual can mean to do; being at the wrong height
 * is not. */
static inline int rt_gfold_lands(const rt_plan *s) {
    return s->settled && rt_abs(s->miss[RT_UP]) < RT_HALF && rt_abs(s->miss_v[RT_UP]) < RT_HALF;
}

/* Move tf against the slant. The cost falls gently until tf is nearly too
 * short and then climbs like a wall, so the size of the slant says nothing:
 * its sign does, and the step grows while that holds and halves when not. */
static void rt_gfold_move(rt_plan *s, rt_fx slant) {
    rt_fx least = s->tf >> 12;
    if ((slant < 0) != (s->slant < 0)) s->step = s->step / 2;
    else s->step = s->step + s->step / 2;
    s->step = rt_clamp(s->step, least, s->tf / 16);
    s->slant = slant;
    if (s->step == least && slant > 0 && s->passes > 1) return;
    s->tf = rt_clamp(slant < 0 ? s->tf + s->step : s->tf - s->step,
                     RT_TF_LEAST, RT_TF_MOST);
}

/* One pass: the problem about the last plan, the dual solved, the plan flown. */
static void rt_gfold_pass(const rt_problem *p, rt_plan *s) {
    rt_gfold_frame(p, s);
    rt_gfold_newton(s);
    rt_gfold_fly(p, s);
    s->passes++;
}

/* Passes until there have been enough. A pass at a tf too short for any plan
 * to land leaves wild multipliers behind, so when one does not land and an
 * earlier one did, tf goes half way back to that one, with its multipliers:
 * what is returned lands if any pass did. */
static void rt_gfold_solve(const rt_problem *p, rt_plan *s, rt_plan *kept,
                           int passes, int budget) {
    int have = 0;
    s->passes = s->evals = 0;
    s->budget = budget;
    for (;;) {
        int lands;
        rt_gfold_pass(p, s);
        lands = rt_gfold_lands(s);
        if (!s->settled && s->grace > 0 && s->passes < passes && s->evals < budget) {
            s->grace--;
            continue;
        }
        if (lands || !have) {
            if (s->passes >= passes || s->evals >= budget) break;
            rt_gfold_rows(p, s);
            if (lands) { *kept = *s; have = 1; }
            rt_gfold_move(s, rt_gfold_slant(p, s));
        }
        else {
            rt_fx wall = s->tf;
            kept->passes = s->passes; kept->evals = s->evals;
            *s = *kept;
            if (s->passes >= passes || s->evals >= budget) break;
            s->step = rt_abs(wall - s->tf) / 2;
            s->tf = (s->tf + wall) / 2;
            if (s->step < s->tf >> 12) {
                /* as near the wall as it is worth going, unless there is a row
                 * the plan that was kept has not been made to keep to */
                if (!s->rows || s->nu[2 * s->dims - 1 + s->rows] > 0) break;
                s->tf += s->tf / 32;
                s->grace = RT_GRACE;
            }
        }
    }
    s->status = rt_abs(s->miss[RT_UP]) > RT_ONE || rt_abs(s->miss_v[RT_UP]) > RT_ONE ? RT_PLAN_HARD
              : rt_level_of(s, s->miss) > RT_ONE || rt_level_of(s, s->miss_v) > RT_ONE ? RT_PLAN_SHORT
              : s->fuel > p->fuel ? RT_PLAN_DRY : RT_PLAN_GOOD;
}

/* A first guess at tf: up to the top, if it is going up, and then straight
 * down, least thrust and then most. */
static rt_fx rt_gfold_guess(const rt_problem *p) {
    rt_fx a1 = rt_max(RT_G - rt_div(p->tmin, p->mass), RT_HALF);
    rt_fx a2 = rt_max(rt_div(p->tmax, p->mass) - RT_G, RT_ONE);
    rt_fx v = -p->vz, z = rt_max(p->z, RT_ONE), v1, t = 0;
    z += rt_div(rt_mul(v, v), 2 * a1);
    v1 = rt_sqrt(rt_mul(z, 2 * rt_div(rt_mul(a1, a2), a1 + a2)));
    if (v1 > v) t = rt_div(v1 - v, a1);
    return rt_clamp(t + rt_div(v1, a2), RT_TF_LEAST, RT_TF_MOST);
}

/* Start from nothing. */
static void rt_gfold_cold(const rt_problem *p, rt_plan *s) {
    rt_fx even = rt_div((p->tmin + p->tmax) / 2, p->mass);
    int k;
    memset(s, 0, sizeof *s);
    s->dims = p->dims;
    for (k = 0; k < RT_N; k++) {
        s->u[RT_UP][k] = s->sg[k] = even;
        s->along[k] = RT_ONE;
        s->tau[k] = RT_I(2 * (RT_N - k) - 1) / (2 * RT_N);
    }
    for (k = 0; k <= RT_N; k++) {
        s->v[0][k] = p->vx; s->v[1][k] = p->vz; s->v[2][k] = p->vy;
        s->r[RT_UP][k] = p->z - p->z * k / RT_N;
    }
    s->nu[RT_UP] = RT_Q(3, 2);
    s->nu[p->dims + RT_UP] = -RT_ONE;
    s->tf = rt_gfold_guess(p);
    s->step = s->tf / 32;
    s->slant = -RT_ONE;
}

/* The plan's thrust acceleration a time after its start. */
static void rt_gfold_at(const rt_plan *s, rt_fx t, rt_fx *u) {
    rt_fx at = rt_clamp(rt_div(t, s->tf) * RT_N - RT_HALF, 0, RT_I(RT_N - 1) - 1), f;
    int i = (int)(at >> 32), j = i + 1, a;
    f = at - RT_I(i);
    for (a = 0; a < RT_AXES; a++) u[a] = s->u[a][i] + rt_mul(s->u[a][j] - s->u[a][i], f);
}

/* Start from the last plan, a time dt later. */
static void rt_gfold_shift(rt_plan *s, rt_fx dt) {
    rt_fx tf = rt_max(s->tf - dt, RT_TF_LEAST), ratio = rt_div(tf, s->tf);
    rt_fx from = rt_div(rt_min(dt, s->tf), s->tf) * RT_N;
    rt_fx u[RT_AXES][RT_N], g[RT_N], along[RT_N];
    int k, a;
    for (k = 0; k < RT_N; k++) {
        rt_fx at = from + rt_mul(RT_I(k) + RT_HALF, ratio) - RT_HALF, f;
        int i, j;
        at = rt_clamp(at, 0, RT_I(RT_N - 1) - 1);
        i = (int)(at >> 32);
        j = i + 1;
        f = at - RT_I(i);
        for (a = 0; a < RT_AXES; a++) u[a][k] = s->u[a][i] + rt_mul(s->u[a][j] - s->u[a][i], f);
        g[k] = s->sg[i] + rt_mul(s->sg[j] - s->sg[i], f);
        along[k] = s->along[i] + rt_mul(s->along[j] - s->along[i], f);
    }
    memcpy(s->u, u, sizeof u);
    memcpy(s->sg, g, sizeof g); memcpy(s->along, along, sizeof along);
    for (a = 0; a < s->dims; a++) s->nu[s->dims + a] = rt_mul(s->nu[s->dims + a], ratio);
    s->tf = tf;
}

#endif
