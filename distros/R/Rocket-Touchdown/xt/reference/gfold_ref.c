/* The offline reference: GFOLD as the papers pose it, solved slowly.
 *
 * Nothing here is shared with the solver it judges. It is double precision,
 * primal, interior point, dense and unhurried: for a fixed time of flight the
 * second order cone program is solved by a log barrier with infeasible-start
 * Newton steps on all 3 N + 1 variables (u, sigma and one elastic), log-mass
 * is relinearised until the fuel stops moving, and the time of flight is
 * found by a scan and then a golden section.
 *
 *     cc -O2 -o gfold_ref gfold_ref.c -lm
 *     ./gfold_ref < problems > answers
 *
 * A problem is a line: a name, then x z vx vz mass tmin tmax vfz tilt tilt_end
 * tilt_rate slope slack. An answer is: the name, the fuel, the time of flight;
 * or the name and "none".
 *
 * With -DDIMS=3 a problem has y and vy after vz, and the glide slope, a cone, is
 * SIDES planes that touch it: less than the cone by under 1%. Those are only asked
 * of it when the answer without them goes below the cone. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#ifndef N
#define N 60
#endif
#ifndef DIMS
#define DIMS 2
#endif
#if DIMS == 2
#define SIDES 2
#else
#define SIDES 24
#endif
#define ROWS (2 * DIMS)
#define NV ((DIMS + 1) * N + 1)
#define EL ((DIMS + 1) * N)             /* the elastic */
#define UX(k) (DIMS * (k))
#define UZ(k) (DIMS * (k) + 1)
#define UY(k) (DIMS * (k) + 2)          /* in space */
#define SG(k) (DIMS * N + (k))
#define G 9.80665
#define VE 2844.0
#define MAXLIN (2 * N + SIDES * N + 2)

typedef struct { double x, z, vx, vz, y, vy, m, tmin, tmax, vfz, tilt, tend, trate, slope, slack; } prob;

static double A[ROWS][NV], be[ROWS];
static double Lc[MAXLIN][NV], Lb[MAXLIN];       /* Lc.v + Lb > 0 */
static int    sloped = 1;
static int    nlin, nz[MAXLIN], ix[MAXLIN][NV];  /* where Lc is not zero */
static double cs[N];                             /* pointing */

static void setup(const prob *p, double tf, const double *sig) {
    double h = tf / N, spent = 0, shift[N], mk[N];
    int k, j, s;
    memset(A, 0, sizeof A); memset(Lc, 0, sizeof Lc); nlin = 0;
    for (k = 0; k < N; k++) {
        double t = h * (k + 0.5), th = fmin(p->tilt, p->tend + p->trate * (tf - t));
        double w = 1 - (k + 0.5) / N;
        cs[k] = cos(th);
        shift[k] = -(spent + 0.5 * sig[k] * h) / VE;
        spent += sig[k] * h;
        mk[k] = p->m * exp(shift[k]);
        A[0][UX(k)] = 1.0 / N; A[1][UZ(k)] = 1.0 / N;
        A[DIMS][UX(k)] = w / N; A[DIMS + 1][UZ(k)] = w / N;
#if DIMS == 3
        A[2][UY(k)] = 1.0 / N; A[5][UY(k)] = w / N;
#endif
    }
    be[0] = -p->vx / tf;
    be[1] = (p->vfz - p->vz) / tf + G;
    be[DIMS] = (-p->x / tf - p->vx) / tf;
    be[DIMS + 1] = (-p->z / tf - p->vz) / tf + G / 2;
#if DIMS == 3
    be[2] = -p->vy / tf;
    be[5] = (-p->y / tf - p->vy) / tf;
#endif
    /* rho1 e^-z <= sigma <= rho2 e^-z, about the last log-mass */
    for (k = 0; k < N; k++) {
        double hi = p->tmax / mk[k], lo = p->tmin / mk[k];
        /* z - zhat = -(sum)/ve - shift */
        for (j = 0; j <= k; j++) {
            double c = -(j < k ? h : 0.5 * h) / VE;
            Lc[nlin][SG(j)] = -hi * c;           /* hi (1 - (z - zhat)) - sigma */
            Lc[nlin + 1][SG(j)] = lo * c;        /* sigma - lo (1 - (z - zhat)) */
        }
        Lc[nlin][SG(k)] -= 1;     Lb[nlin] = hi * (1 + shift[k]);
        Lc[nlin + 1][SG(k)] += 1; Lb[nlin + 1] = -lo * (1 + shift[k]);
        nlin += 2;
    }
    for (j = 1; sloped && j < N; j++) {
        double t = h * j;
        for (s = 0; s < SIDES; s++) {
            double nx = DIMS == 2 ? 2 * s - 1 : cos(6.283185307179586 * s / SIDES);
            double ny = DIMS == 2 ? 0 : sin(6.283185307179586 * s / SIDES);
            for (k = 0; k < j; k++) {
                double w = h * h * (j - k - 0.5);
                Lc[nlin][UX(k)] = nx * p->slope * w;
                Lc[nlin][UZ(k)] = w;
#if DIMS == 3
                Lc[nlin][UY(k)] = ny * p->slope * w;
#endif
            }
            Lc[nlin][EL] = 1;
            Lb[nlin] = p->slope * (nx * (p->x + p->vx * t) + ny * (p->y + p->vy * t))
                     + p->z + p->vz * t - 0.5 * G * t * t + p->slack;
            nlin++;
        }
    }
    Lc[nlin][EL] = 1; Lb[nlin] = 0; nlin++;
    for (j = 0; j < nlin; j++)
        for (nz[j] = 0, k = 0; k < NV; k++) if (Lc[j][k] != 0) ix[j][nz[j]++] = k;
}

static int inside(const double *v) {
    int i, k;
    for (k = 0; k < N; k++) {
        double s = v[SG(k)], q = s * s;
        for (i = 0; i < DIMS; i++) q -= v[UX(k) + i] * v[UX(k) + i];
        if (s <= 0 || q <= 0) return 0;
        if (v[UZ(k)] - cs[k] * s <= 0) return 0;
    }
    for (i = 0; i < nlin; i++) {
        double r = Lb[i];
        for (k = 0; k < nz[i]; k++) r += Lc[i][ix[i][k]] * v[ix[i][k]];
        if (r <= 0) return 0;
    }
    return 1;
}

static double H[NV][NV], g[NV], answer[NV];

static void barrier(const double *v, double t, double h) {
    int i, j, k;
    memset(H, 0, sizeof H); memset(g, 0, sizeof g);
    for (k = 0; k < N; k++) {
        double s = v[SG(k)], q = s * s, r = v[UZ(k)] - cs[k] * s;
        int id[DIMS + 1];
        double dq[DIMS + 1], dr[DIMS + 1], d2[DIMS + 1];
        for (i = 0; i < DIMS; i++) {
            double u = v[UX(k) + i];
            q -= u * u;
            id[i] = UX(k) + i; dq[i] = -2 * u; d2[i] = -2; dr[i] = i == 1;
        }
        id[DIMS] = SG(k); dq[DIMS] = 2 * s; d2[DIMS] = 2; dr[DIMS] = -cs[k];
        g[SG(k)] += t * h;
        for (i = 0; i <= DIMS; i++) {
            g[id[i]] -= dq[i] / q + dr[i] / r;
            H[id[i]][id[i]] -= d2[i] / q;
            for (j = 0; j <= DIMS; j++)
                H[id[i]][id[j]] += dq[i] * dq[j] / (q * q) + dr[i] * dr[j] / (r * r);
        }
    }
    g[EL] += t * 1e4;
    for (i = 0; i < nlin; i++) {
        double r = Lb[i];
        int *idx = ix[i], n = nz[i];
        for (k = 0; k < n; k++) r += Lc[i][idx[k]] * v[idx[k]];
        for (k = 0; k < n; k++) {
            double a = Lc[i][idx[k]] / (r * r);
            g[idx[k]] -= Lc[i][idx[k]] / r;
            for (j = 0; j <= k; j++) H[idx[k]][idx[j]] += a * Lc[i][idx[j]];
        }
    }
    for (i = 0; i < NV; i++) for (j = 0; j < i; j++) H[j][i] = H[i][j] = H[i][j];
}

static int chol(void) {
    int i, j, k;
    for (i = 0; i < NV; i++) {
        for (j = 0; j <= i; j++) {
            double a = H[i][j];
            for (k = 0; k < j; k++) a -= H[i][k] * H[j][k];
            if (i == j) { if (a <= 0) return 0; H[i][i] = sqrt(a); }
            else H[i][j] = a / H[j][j];
        }
    }
    return 1;
}
static void back(double *b) {
    int i, k;
    for (i = 0; i < NV; i++) { for (k = 0; k < i; k++) b[i] -= H[i][k] * b[k]; b[i] /= H[i][i]; }
    for (i = NV - 1; i >= 0; i--) { for (k = i + 1; k < NV; k++) b[i] -= H[k][i] * b[k]; b[i] /= H[i][i]; }
}

/* dv at this tf about this sigma profile, or -1 */
static double solve(const prob *p, double tf, double *sig) {
    static double v[NV], y[ROWS][NV], d[NV], w[NV];
    double t = 1, h = tf / N, worst;
    int i, j, k, outer, it;
    setup(p, tf, sig);
    for (k = 0; k < N; k++) {
        double s = sig[k];
        double m = p->m * 0.9;
        s = 0.5 * (p->tmin + p->tmax) / m;
        v[SG(k)] = s; v[UX(k)] = 0; v[UX(k) + DIMS - 1] = 0; v[UZ(k)] = 0.5 * (1 + cs[k]) * s;
    }
    v[EL] = 1e4;
    /* a flat profile that satisfies every bound */
    for (j = 0; j < 60 && !inside(v); j++)
        for (k = 0; k < N; k++) {
            double f = 0.30 + 0.01 * j;
            v[SG(k)] = (p->tmin * (1 - f) + p->tmax * f) / (p->m * exp(-f * 0.1));
            v[UZ(k)] = 0.5 * (1 + cs[k]) * v[SG(k)];
        }
    if (!inside(v)) return -1;
    for (outer = 0; outer < 6; outer++, t *= 12) {
        for (it = 0; it < 60; it++) {
            double S[ROWS][ROWS + 1], nu[ROWS], dec = 0, a = 1;
            barrier(v, t, h);
            for (i = 0; i < NV; i++) H[i][i] *= 1 + 1e-12;
            if (!chol()) return -1;
            for (i = 0; i < ROWS; i++) { memcpy(y[i], A[i], sizeof y[i]); back(y[i]); }
            memcpy(d, g, sizeof d); back(d);
            worst = 0;
            for (i = 0; i < ROWS; i++) {
                double r = -be[i];
                for (k = 0; k < NV; k++) r += A[i][k] * v[k];
                if (fabs(r) > worst) worst = fabs(r);
                S[i][ROWS] = r;
                for (k = 0; k < NV; k++) S[i][ROWS] -= A[i][k] * d[k];
                for (j = 0; j < ROWS; j++) { S[i][j] = 0; for (k = 0; k < NV; k++) S[i][j] += A[i][k] * y[j][k]; }
            }
            for (i = 0; i < ROWS; i++) {
                int pv = i;
                for (j = i; j < ROWS; j++) if (fabs(S[j][i]) > fabs(S[pv][i])) pv = j;
                for (k = 0; k < ROWS + 1; k++) { double q = S[i][k]; S[i][k] = S[pv][k]; S[pv][k] = q; }
                for (j = i + 1; j < ROWS; j++) {
                    double f = S[j][i] / S[i][i];
                    for (k = i; k < ROWS + 1; k++) S[j][k] -= f * S[i][k];
                }
            }
            for (i = ROWS - 1; i >= 0; i--) {
                nu[i] = S[i][ROWS];
                for (j = i + 1; j < ROWS; j++) nu[i] -= S[i][j] * nu[j];
                nu[i] /= S[i][i];
            }
            for (k = 0; k < NV; k++) {
                d[k] = -d[k];
                for (i = 0; i < ROWS; i++) d[k] -= y[i][k] * nu[i];
                dec -= g[k] * d[k];
            }
            for (;;) {
                for (k = 0; k < NV; k++) w[k] = v[k] + a * d[k];
                if (inside(w)) break;
                a *= 0.7;
                if (a < 1e-9) return -1;
            }
            if (a < 1) a *= 0.95;
            for (k = 0; k < NV; k++) v[k] += a * d[k];
            if (!outer && it == 35 && worst > 1e-6) return -1;
            if (a > 0.99 && worst < 1e-9 && fabs(dec) < 1e-4) break;
        }
        if (it == 60 && worst > 1e-6) return -1;
    }
    if (v[EL] > 1e-2) return -1;
    memcpy(answer, v, sizeof answer);
    for (k = 0, t = 0; k < N; k++) { sig[k] = v[SG(k)]; t += v[SG(k)] * h; }
    return t;
}

#if DIMS == 3
/* Whether the last answer is above the cone. */
static int above(const prob *p, double tf, const double *v) {
    double h = tf / N, x = p->x, y = p->y, z = p->z, vx = p->vx, vy = p->vy, vz = p->vz;
    int k;
    for (k = 0; k < N; k++) {
        double ax = v[UX(k)], ay = v[UY(k)], az = v[UZ(k)] - G;
        x += h * (vx + ax * h / 2); y += h * (vy + ay * h / 2); z += h * (vz + az * h / 2);
        vx += ax * h; vy += ay * h; vz += az * h;
        if (k + 1 < N && z + p->slack < p->slope * hypot(x, y) - 1e-6) return 0;
    }
    return 1;
}
#endif

static double fuel_with(const prob *p, double tf);

static double fuel_at(const prob *p, double tf) {
#if DIMS == 3
    double f;
    sloped = 0;
    f = fuel_with(p, tf);
    if (f > 1e8 || above(p, tf, answer)) return f;
    sloped = 1;
#endif
    return fuel_with(p, tf);
}

static double fuel_with(const prob *p, double tf) {
    double sig[N], f = -1, last;
    int k, it;
    for (k = 0; k < N; k++) sig[k] = 0.5 * (p->tmin + p->tmax) / p->m;
    for (it = 0; it < 6; it++) {
        double dv = solve(p, tf, sig);
        if (dv < 0) return 1e9;
        last = f; f = p->m * (1 - exp(-dv / VE));
        if (fabs(f - last) < 0.02) break;
    }
    return f;
}

static double guess(const prob *p) {
    double a1 = fmax(G - p->tmin / p->m, 0.5), a2 = fmax(p->tmax / p->m - G, 1);
    double v = fmax(-p->vz, 0), v1 = sqrt((p->z + v * v / (2 * a1)) * 2 * a1 * a2 / (a1 + a2));
    return v1 / a2 + (v1 > v ? (v1 - v) / a1 : 0);
}

int main(void) {
    char name[64];
    prob p;
    for (;;) {
        p.y = p.vy = 0;
        if (scanf("%63s %lf %lf %lf %lf", name, &p.x, &p.z, &p.vx, &p.vz) != 5) break;
#if DIMS == 3
        if (scanf("%lf %lf", &p.y, &p.vy) != 2) break;
#endif
        if (scanf("%lf %lf %lf %lf %lf %lf %lf %lf %lf", &p.m, &p.tmin, &p.tmax, &p.vfz, &p.tilt,
                  &p.tend, &p.trate, &p.slope, &p.slack) != 9) break;
        {
        double tf0 = guess(&p), best = 1e9, at = 0, step = 0.02 * tf0, a, b;
        int i, since = 0;
        for (i = 0; i < 60; i++) {
            double tf = tf0 * 0.9 + step * i, f = fuel_at(&p, tf);
            if (f < best) { best = f; at = tf; since = 0; }
            else if (best < 1e8 && ++since >= 4) break;
        }
        if (best > 1e8) { printf("%s none\n", name); fflush(stdout); continue; }
        a = at - step; b = at + step;
        for (i = 0; i < 10; i++) {
            double c = a + (b - a) * 0.381966, d = a + (b - a) * 0.618034;
            double fc = fuel_at(&p, c), fd = fuel_at(&p, d);
            if (fc < best) { best = fc; at = c; }
            if (fd < best) { best = fd; at = d; }
            if (fc < fd) b = d; else if (fd < 1e8) a = c; else a = (fc < 1e8) ? a : c;
        }
        printf("%s %.6f %.6f\n", name, best, at);
        fflush(stdout);
        }
    }
    return 0;
}
