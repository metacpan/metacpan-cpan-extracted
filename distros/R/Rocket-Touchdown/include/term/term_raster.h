#ifndef TERM_RASTER_H
#define TERM_RASTER_H

/* A picture for a terminal. Every character cell is 4 samples wide and 8 high,
 * which makes them square, and things are drawn on the samples with edges that
 * are smoothed and colours that may be seen through. Over them each cell may hold
 * dots, for lines finer than a block, and over those a character.
 *
 * This is for the eye. There is floating point in it, it knows nothing of the
 * engine, and nothing of it gets into a flight. */

#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define TERM_W      4               /* samples to a cell */
#define TERM_H      8
#define TERM_FINE   4               /* lines to a sample, where an edge crosses it */
#define TERM_MOST   1000            /* columns, or rows */
#define TERM_POINTS 64              /* corners a polygon may have */
#define TERM_SOLID  0.6f            /* covered this much, what was dotted is gone */
#define TERM_UNSET  0xffffffffu

#ifndef TERM_ALLOC                  /* memory, zeroed; whoever includes this may say */
#define TERM_ALLOC(n, size) calloc(n, size)
#define TERM_FREE(p)        free(p)
#endif

typedef struct { unsigned char r, g, b, pad; } term_px;

/* What a cell says over the samples: a character, or dots. */
typedef struct {
    uint32_t glyph;                 /* 0 is none */
    uint32_t ink, ground;           /* TERM_UNSET is what is under it */
    uint32_t dot;                   /* the colour of the dots */
    float bright;                   /* and how strong the strongest is */
    unsigned char bold, dots;
} term_over;

/* What a cell shows. */
typedef struct {
    uint32_t glyph, ink, ground;
    int bold;
} term_cell;

typedef struct {
    int columns, rows, wide, high;
    int depth, ascii, fine;         /* fine: the terminal has sixths of a cell */
    int x0, y0, x1, y1;             /* where drawing is kept to */
    term_px *px, *kept, *seen;      /* seen: as it was when it was last written */
    term_over *over, *over_kept, *over_seen;
    term_cell *shown;               /* no glyph is not shown yet */
    float *cover;                   /* of a line of samples */
    char *out;
    size_t used;
} term_raster;

static void term_free(term_raster *t) {
    TERM_FREE(t->px); TERM_FREE(t->kept); TERM_FREE(t->seen);
    TERM_FREE(t->over); TERM_FREE(t->over_kept); TERM_FREE(t->over_seen);
    TERM_FREE(t->shown); TERM_FREE(t->cover); TERM_FREE(t->out);
    TERM_FREE(t);
}

static size_t term_samples(const term_raster *t) { return (size_t)t->wide * t->high; }
static size_t term_cells(const term_raster *t) { return (size_t)t->columns * t->rows; }

static void term_clip(term_raster *t, int x, int y, int w, int h) {
    t->x0 = x < 0 ? 0 : x;
    t->y0 = y < 0 ? 0 : y;
    t->x1 = x + w > t->wide ? t->wide : x + w;
    t->y1 = y + h > t->high ? t->high : y + h;
    if (t->x1 <= t->x0 || t->y1 <= t->y0) t->x0 = t->x1 = t->y0 = t->y1 = 0;
}

static term_raster *term_new(int columns, int rows, int depth, int ascii, int fine) {
    term_raster *t = (term_raster *)TERM_ALLOC(1, sizeof *t);
    t->columns = columns; t->rows = rows;
    t->wide = columns * TERM_W; t->high = rows * TERM_H;
    t->depth = depth; t->ascii = ascii; t->fine = fine;
    t->px = (term_px *)TERM_ALLOC(term_samples(t), sizeof *t->px);
    t->kept = (term_px *)TERM_ALLOC(term_samples(t), sizeof *t->px);
    t->seen = (term_px *)TERM_ALLOC(term_samples(t), sizeof *t->px);
    t->over_seen = (term_over *)TERM_ALLOC(term_cells(t), sizeof *t->over);
    t->over = (term_over *)TERM_ALLOC(term_cells(t), sizeof *t->over);
    t->over_kept = (term_over *)TERM_ALLOC(term_cells(t), sizeof *t->over);
    t->shown = (term_cell *)TERM_ALLOC(term_cells(t), sizeof *t->shown);
    t->cover = (float *)TERM_ALLOC(t->wide + 1, sizeof *t->cover);
    t->out = (char *)TERM_ALLOC(term_cells(t) * 72 + 16, 1);
    term_clip(t, 0, 0, t->wide, t->high);
    return t;
}

/* Put by what is drawn, and have it back: for what is the same every time. */
static void term_keep(term_raster *t) {
    memcpy(t->kept, t->px, term_samples(t) * sizeof *t->px);
    memcpy(t->over_kept, t->over, term_cells(t) * sizeof *t->over);
}

static void term_back(term_raster *t) {
    memcpy(t->px, t->kept, term_samples(t) * sizeof *t->px);
    memcpy(t->over, t->over_kept, term_cells(t) * sizeof *t->over);
}

/* ---- a sample ----------------------------------------------------------- */

static int term_byte(float v) { return v > 0 ? v < 255 ? (int)(v + 0.5f) : 255 : 0; }

static uint32_t term_rgb(int r, int g, int b) {
    return (uint32_t)r << 16 | (uint32_t)g << 8 | (uint32_t)b;
}

static uint32_t term_mix(uint32_t a, uint32_t b, float f) {
    int i;
    uint32_t out = 0;
    for (i = 0; i < 24; i += 8) {
        float p = (float)(a >> i & 255), q = (float)(b >> i & 255);
        out |= (uint32_t)term_byte(p + (q - p) * f) << i;
    }
    return out;
}

static term_over *term_over_at(term_raster *t, int x, int y) {
    return t->over + (size_t)(y / TERM_H) * t->columns + x / TERM_W;
}

/* Braille numbers its dots down the left, down the right, and then along the
 * bottom, which came later. */
static int term_dot_bit(int x, int y) {
    static const unsigned char bit[4][2] = { { 1, 8 }, { 2, 16 }, { 4, 32 }, { 64, 128 } };
    return bit[y % TERM_H / 2][x % TERM_W / 2];
}

/* What was dotted there cannot be seen for what is in front of it. */
static void term_cover(term_raster *t, int x, int y) {
    term_over_at(t, x, y)->dots &= (unsigned char)~term_dot_bit(x, y);
}

static void term_blend(term_raster *t, int x, int y, uint32_t rgb, float a) {
    term_px *p = t->px + (size_t)y * t->wide + x;
    float r = (float)(rgb >> 16 & 255), g = (float)(rgb >> 8 & 255), b = (float)(rgb & 255);
    p->r = (unsigned char)term_byte(p->r + (r - p->r) * a);
    p->g = (unsigned char)term_byte(p->g + (g - p->g) * a);
    p->b = (unsigned char)term_byte(p->b + (b - p->b) * a);
    if (a >= TERM_SOLID) term_cover(t, x, y);
}

static void term_add(term_raster *t, int x, int y, uint32_t rgb, float a) {
    term_px *p = t->px + (size_t)y * t->wide + x;
    p->r = (unsigned char)term_byte(p->r + (float)(rgb >> 16 & 255) * a);
    p->g = (unsigned char)term_byte(p->g + (float)(rgb >> 8 & 255) * a);
    p->b = (unsigned char)term_byte(p->b + (float)(rgb & 255) * a);
    if (a >= TERM_SOLID) term_cover(t, x, y);
}

/* ---- shapes ------------------------------------------------------------- */

/* A colour that turns into another along a line, and how much of it is seen. */
typedef struct { uint32_t from, to; float a0, a1, x0, y0, dx, dy; } term_ink;

static term_ink term_ink_of(uint32_t from, float a0, uint32_t to, float a1,
                            float x0, float y0, float x1, float y1) {
    term_ink k;
    float dx = x1 - x0, dy = y1 - y0, d = dx * dx + dy * dy;
    k.from = from; k.to = to; k.a0 = a0; k.a1 = a1; k.x0 = x0; k.y0 = y0;
    k.dx = d > 0 ? dx / d : 0;
    k.dy = d > 0 ? dy / d : 0;
    return k;
}

static float term_along(const term_ink *k, float x, float y) {
    float f = (x - k->x0) * k->dx + (y - k->y0) * k->dy;
    return f < 0 ? 0 : f > 1 ? 1 : f;
}

static void term_wash(term_raster *t, int x, int y, float cover, const term_ink *k) {
    float f = term_along(k, x + 0.5f, y + 0.5f);
    float a = (k->a0 + (k->a1 - k->a0) * f) * cover;
    term_blend(t, x, y, k->from == k->to ? k->from : term_mix(k->from, k->to, f), a);
}

/* Whether any of a box is where drawing is kept to. */
static int term_in(const term_raster *t, float left, float low, float right, float high) {
    return right > t->x0 && left < t->x1 && high > t->y0 && low < t->y1;
}

/* The share of each sample of a line that lies between two places on it. */
static void term_span(term_raster *t, float from, float to) {
    int a, b;
    if (from < t->x0) from = (float)t->x0;
    if (to > t->x1) to = (float)t->x1;
    if (!(to > from)) return;
    a = (int)from; b = (int)to;
    if (a == b) { t->cover[a] += to - from; return; }
    t->cover[a] += a + 1 - from;
    t->cover[b] += to - b;              /* there is one more than the line has */
    while (++a < b) t->cover[a] += 1;
}

/* A polygon, inside where a line to the left crosses its edge an odd number of
 * times. */
static void term_poly(term_raster *t, const float *p, int n, const term_ink *k) {
    float low = p[1], high = p[1], left = p[0], right = p[0];
    int i, x, y, fine, y0, y1, x0, x1;
    for (i = 1; i < n; i++) {
        if (p[2 * i] < left) left = p[2 * i];
        if (p[2 * i] > right) right = p[2 * i];
        if (p[2 * i + 1] < low) low = p[2 * i + 1];
        if (p[2 * i + 1] > high) high = p[2 * i + 1];
    }
    if (!term_in(t, left, low, right, high)) return;
    y0 = low < t->y0 ? t->y0 : (int)low;
    y1 = high >= t->y1 ? t->y1 - 1 : (int)high;
    x0 = left < t->x0 ? t->x0 : (int)left;
    x1 = right >= t->x1 ? t->x1 - 1 : (int)right;
    for (y = y0; y <= y1; y++) {
        memset(t->cover + x0, 0, (size_t)(x1 - x0 + 2) * sizeof *t->cover);
        for (fine = 0; fine < TERM_FINE; fine++) {
            float at = y + (fine + 0.5f) / TERM_FINE, cross[TERM_POINTS];
            int m = 0;
            for (i = 0; i < n; i++) {
                const float *a = p + 2 * i, *b = p + 2 * (i + 1 == n ? 0 : i + 1);
                float c;
                int j = m;
                if ((a[1] < at) == (b[1] < at)) continue;
                c = a[0] + (at - a[1]) / (b[1] - a[1]) * (b[0] - a[0]);
                while (j > 0 && cross[j - 1] > c) { cross[j] = cross[j - 1]; j--; }
                cross[j] = c;
                m++;
            }
            for (i = 0; i + 1 < m; i += 2) term_span(t, cross[i], cross[i + 1]);
        }
        for (x = x0; x <= x1; x++)
            if (t->cover[x] > 0) term_wash(t, x, y, t->cover[x] / TERM_FINE, k);
    }
}

/* A line so many samples wide. */
static void term_line(term_raster *t, float x0, float y0, float x1, float y1,
                      float width, const term_ink *k) {
    float dx = x1 - x0, dy = y1 - y0, d = sqrtf(dx * dx + dy * dy), p[8];
    if (d <= 0) return;
    dx *= width / 2 / d; dy *= width / 2 / d;
    p[0] = x0 - dy; p[1] = y0 + dx; p[2] = x1 - dy; p[3] = y1 + dx;
    p[4] = x1 + dy; p[5] = y1 - dx; p[6] = x0 + dy; p[7] = y0 - dx;
    term_poly(t, p, 4, k);
}

/* Light, added to what is there: round, fading from its middle. */
static void term_glow(term_raster *t, float cx, float cy, float rx, float ry,
                      uint32_t rgb, float strength) {
    int x, y, x0, y0, x1, y1;
    if (!term_in(t, cx - rx, cy - ry, cx + rx, cy + ry)) return;
    y0 = cy - ry < t->y0 ? t->y0 : (int)(cy - ry);
    y1 = cy + ry >= t->y1 ? t->y1 : (int)(cy + ry) + 1;
    x0 = cx - rx < t->x0 ? t->x0 : (int)(cx - rx);
    x1 = cx + rx >= t->x1 ? t->x1 : (int)(cx + rx) + 1;
    for (y = y0; y < y1; y++)
        for (x = x0; x < x1; x++) {
            float dx = (x + 0.5f - cx) / rx, dy = (y + 0.5f - cy) / ry, d = dx * dx + dy * dy;
            if (d < 1) term_add(t, x, y, rgb, strength * (1 - d) * (1 - d));
        }
}

/* Light in a jet, from one place to another: hard at its edges where it leaves
 * and soft where it ends, its colour and its width turning on the way. */
static void term_jet(term_raster *t, float x0, float y0, float x1, float y1, float w0, float w1,
                     uint32_t from, uint32_t to, float strength) {
    float dx = x1 - x0, dy = y1 - y0, d = sqrtf(dx * dx + dy * dy);
    float most = 1.6f * (w0 > w1 ? w0 : w1);
    float left = (x0 < x1 ? x0 : x1) - most, right = (x0 > x1 ? x0 : x1) + most;
    float low = (y0 < y1 ? y0 : y1) - most, high = (y0 > y1 ? y0 : y1) + most;
    int x, y, xa, ya, xb, yb;
    if (!(d > 0 && term_in(t, left, low, right, high))) return;
    ya = low < t->y0 ? t->y0 : (int)low;
    yb = high >= t->y1 ? t->y1 : (int)high + 1;
    xa = left < t->x0 ? t->x0 : (int)left;
    xb = right >= t->x1 ? t->x1 : (int)right + 1;
    dx /= d; dy /= d;
    for (y = ya; y < yb; y++)
        for (x = xa; x < xb; x++) {
            float px = x + 0.5f - x0, py = y + 0.5f - y0;
            float f = (px * dx + py * dy) / d, s = px * dy - py * dx, w, q;
            if (f < 0 || f > 1) continue;
            w = w0 + (w1 - w0) * f;
            q = s * s / (w * w);
            if (q > 2.5f) continue;
            term_add(t, x, y, term_mix(from, to, f),
                     strength * (1 - f) * (1 - q / 2.5f) * (f < 0.06f ? f / 0.06f : 1));
        }
}

/* ---- dots --------------------------------------------------------------- */

static void term_dot(term_raster *t, float fx, float fy, uint32_t rgb, float a) {
    term_over *o;
    const term_px *p;
    int x, y;
    if (!(fx >= t->x0 && fy >= t->y0 && fx < t->x1 && fy < t->y1)) return;
    x = (int)fx; y = (int)fy;
    o = term_over_at(t, x, y);
    p = t->px + (size_t)y * t->wide + x;
    if (!o->dots) o->bright = 0;
    if (a > o->bright) o->bright = a;
    o->dots |= (unsigned char)term_dot_bit(x, y);
    o->dot = term_mix(term_rgb(p->r, p->g, p->b), rgb, a);
}

/* A line of them, $on drawn and $off not. Returns how far along the pattern it
 * ends, for the next to go on from. */
static float term_dots(term_raster *t, float x0, float y0, float x1, float y1,
                       uint32_t rgb, float a, float on, float off, float at) {
    float dx = x1 - x0, dy = y1 - y0, most = fabsf(dx) > fabsf(dy) ? fabsf(dx) : fabsf(dy);
    int i, n = most < 4096 ? (int)(most / 2) + 1 : 2048;
    float step = most / n;
    for (i = 0; i < n; i++, at += step) {
        float f = (float)i / n;
        if (off > 0) at = fmodf(at, on + off);
        if (off <= 0 || at < on) term_dot(t, x0 + dx * f, y0 + dy * f, rgb, a);
    }
    return at;
}

/* ---- characters --------------------------------------------------------- */

static void term_put(term_raster *t, int column, int row, uint32_t glyph,
                     uint32_t ink, uint32_t ground, int bold) {
    term_over *o;
    if (column < 0 || row < 0 || column >= t->columns || row >= t->rows) return;
    o = t->over + (size_t)row * t->columns + column;
    o->glyph = glyph; o->ink = ink; o->ground = ground; o->bold = (unsigned char)bold;
}

#endif
