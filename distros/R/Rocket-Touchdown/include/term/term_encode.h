#ifndef TERM_ENCODE_H
#define TERM_ENCODE_H

/* A raster as what a terminal understands. For every cell, the two colours and
 * the block that come nearest to its samples; for the whole, only what is not on
 * the screen already. */

#include "term/term_raster.h"

#define TERM_NEAR   3               /* colours this close are not sent again */
#define TERM_FLAT   160             /* a block that gains no more than this gains nothing */
#define TERM_EDGE   6000            /* one that gains this much is worth more than... */
#define TERM_FAINT  0.5f            /* ...dots as faint as this */

/* ---- the nearest block -------------------------------------------------- */

typedef struct { int r, g, b; } term_sum;

static void term_sum_add(term_sum *s, const term_sum *a) { s->r += a->r; s->g += a->g; s->b += a->b; }

static float term_square(const term_sum *s, int n) {
    return ((float)s->r * s->r + (float)s->g * s->g + (float)s->b * s->b) / n;
}

static uint32_t term_mean(const term_sum *s, int n) {
    return term_rgb((s->r + n / 2) / n, (s->g + n / 2) / n, (s->b + n / 2) / n);
}

/* Each block by the parts of a cell it fills: the eight rows, the four columns
 * or the four quarters. */
static const struct { uint32_t glyph; unsigned char kind, mask; } term_blocks[] = {
    { 0x2581, 0, 0x80 }, { 0x2582, 0, 0xc0 }, { 0x2583, 0, 0xe0 }, { 0x2584, 0, 0xf0 },
    { 0x2585, 0, 0xf8 }, { 0x2586, 0, 0xfc }, { 0x2587, 0, 0xfe },
    { 0x258e, 1, 0x01 }, { 0x258c, 1, 0x03 }, { 0x258a, 1, 0x07 },
    { 0x2598, 2, 0x01 }, { 0x259d, 2, 0x02 }, { 0x2596, 2, 0x04 }, { 0x2597, 2, 0x08 },
    { 0x259a, 2, 0x09 }, { 0x259e, 2, 0x06 },
};
#define TERM_BLOCKS (int)(sizeof term_blocks / sizeof *term_blocks)

/* The sixths, two across and three down. Unicode numbers them by which are
 * filled, and leaves out the half it had already. Of each and its opposite only
 * the one is tried, since the colours may be either way about. */
#define TERM_SIXTHS 32
#define TERM_HALF   21
static uint32_t term_sixth(int mask) { return 0x1fb00 + (uint32_t)mask - (mask > TERM_HALF ? 2 : 1); }

typedef struct { term_sum in, all; int n; float most, flat; uint32_t glyph; } term_best;

/* The two colours of a block are the means of what it fills and what it leaves;
 * the more the two differ the nearer it comes. */
static void term_try(term_best *b, const term_sum *in, int n, uint32_t glyph) {
    term_sum out = b->all;
    float gain;
    out.r -= in->r; out.g -= in->g; out.b -= in->b;
    gain = term_square(in, n) + term_square(&out, TERM_W * TERM_H - n) - b->flat;
    if (gain > b->most) { b->most = gain; b->in = *in; b->n = n; b->glyph = glyph; }
}

/* Returns how much is gained by it. */
static float term_fit(const term_raster *t, int column, int row, int blocks, term_cell *cell) {
    static const int parts[3] = { 8, 4, 4 }, each[3] = { 4, 8, 8 }, deep[6] = { 6, 6, 4, 4, 6, 6 };
    term_sum part[4][8];
    term_best b;
    const term_px *p = t->px + (size_t)row * TERM_H * t->wide + column * TERM_W;
    int x, y, i, j;
    memset(part, 0, sizeof part);
    memset(&b, 0, sizeof b);
    for (y = 0; y < TERM_H; y++, p += t->wide)
        for (x = 0; x < TERM_W; x++) {
            term_sum s;
            s.r = p[x].r; s.g = p[x].g; s.b = p[x].b;
            term_sum_add(&part[0][y], &s);
            term_sum_add(&part[1][x], &s);
            term_sum_add(&part[2][(y / 4) * 2 + x / 2], &s);
            term_sum_add(&part[3][(y > 2 ? y > 4 ? 4 : 2 : 0) + x / 2], &s);
        }
    for (x = 0; x < TERM_W; x++) term_sum_add(&b.all, &part[1][x]);
    b.flat = term_square(&b.all, TERM_W * TERM_H);
    b.glyph = ' ';
    for (i = 0; blocks && i < TERM_BLOCKS; i++) {
        int kind = term_blocks[i].kind, n = 0;
        term_sum in;
        memset(&in, 0, sizeof in);
        for (j = 0; j < parts[kind]; j++)
            if (term_blocks[i].mask >> j & 1) { term_sum_add(&in, &part[kind][j]); n += each[kind]; }
        term_try(&b, &in, n, term_blocks[i].glyph);
    }
    /* a cell that is flat gains nothing from being looked at more closely */
    for (i = 1; b.most > TERM_FLAT && t->fine && i < TERM_SIXTHS; i++) {
        int n = 0;
        term_sum in;
        if (i == TERM_HALF) continue;
        memset(&in, 0, sizeof in);
        for (j = 0; j < 6; j++)
            if (i >> j & 1) { term_sum_add(&in, &part[3][j]); n += deep[j]; }
        term_try(&b, &in, n, term_sixth(i));
    }
    if (b.most <= TERM_FLAT) {
        cell->glyph = ' ';
        cell->ground = cell->ink = term_mean(&b.all, TERM_W * TERM_H);
        return 0;
    }
    cell->glyph = b.glyph;
    cell->ink = term_mean(&b.in, b.n);
    b.all.r -= b.in.r; b.all.g -= b.in.g; b.all.b -= b.in.b;
    cell->ground = term_mean(&b.all, TERM_W * TERM_H - b.n);
    return b.most;
}

/* ---- without colour ----------------------------------------------------- */

static int term_luma(const term_px *p) { return (p->r * 77 + p->g * 150 + p->b * 29) >> 8; }

/* Dots where it is bright, over a pattern so that half bright is half the dots. */
static int term_dithered(const term_raster *t, int column, int row) {
    static const unsigned char above[4][2] = { { 40, 130 }, { 175, 85 }, { 62, 152 }, { 197, 107 } };
    const term_px *p = t->px + (size_t)row * TERM_H * t->wide + column * TERM_W;
    int x, y, dots = 0;
    for (y = 0; y < 4; y++, p += 2 * t->wide)
        for (x = 0; x < 2; x++) {
            const term_px *q = p + 2 * x;
            int luma = term_luma(q) + term_luma(q + 1) + term_luma(q + t->wide) + term_luma(q + t->wide + 1);
            if (luma / 4 > above[y][x]) dots |= term_dot_bit(2 * x, 2 * y);
        }
    return dots;
}

static char term_ramp(const term_raster *t, int column, int row) {
    static const char ramp[] = " .:-=+*#%@";
    const term_px *p = t->px + (size_t)row * TERM_H * t->wide + column * TERM_W;
    int x, y, sum = 0;
    for (y = 0; y < TERM_H; y++, p += t->wide)
        for (x = 0; x < TERM_W; x++) sum += term_luma(p + x);
    return ramp[sum / (TERM_W * TERM_H) * 10 / 256];
}

/* Dots as the ASCII that lies where they do. */
static char term_plain(int dots) {
    int high = dots & 0x1b, low = dots & 0xe4;
    return high && low ? ':' : high ? '\'' : '.';
}

/* ---- a cell ------------------------------------------------------------- */

/* As the 256 colours have it: their cube, or their greys, whichever is nearer. */
static uint32_t term_palette(uint32_t rgb) {
    int c[3], step[3], i, mean, ramp, to_cube = 0, to_grey = 0;
    c[0] = rgb >> 16 & 255; c[1] = rgb >> 8 & 255; c[2] = rgb & 255;
    mean = (c[0] + c[1] + c[2]) / 3;
    ramp = mean < 8 ? 0 : mean > 238 ? 23 : (mean - 3) / 10;
    for (i = 0; i < 3; i++) {
        int cube, grey = 8 + 10 * ramp;
        step[i] = c[i] < 48 ? 0 : c[i] < 115 ? 1 : (c[i] - 35) / 40;
        cube = step[i] ? 55 + 40 * step[i] : 0;
        to_cube += (c[i] - cube) * (c[i] - cube);
        to_grey += (c[i] - grey) * (c[i] - grey);
    }
    return to_grey < to_cube ? 232 + ramp : 16 + 36 * step[0] + 6 * step[1] + step[2];
}

static void term_show(const term_raster *t, int column, int row, term_cell *cell) {
    const term_over *o = t->over + (size_t)row * t->columns + column;
    int blocks = t->depth && !t->ascii && !o->glyph && (!o->dots || o->bright < TERM_FAINT);
    float gain = term_fit(t, column, row, blocks, cell);
    cell->bold = 0;
    if (o->dots && blocks && gain < TERM_EDGE) term_fit(t, column, row, 0, cell);
    if (o->glyph) {
        cell->glyph = o->glyph;
        cell->ink = o->ink;
        cell->bold = o->bold;
        if (o->ground != TERM_UNSET) cell->ground = o->ground;
    }
    else if (!t->depth && t->ascii) {
        cell->glyph = o->dots ? term_plain(o->dots) : term_ramp(t, column, row);
    }
    else if (!t->depth) {
        int dots = o->dots | term_dithered(t, column, row);
        cell->glyph = dots ? 0x2800 + dots : ' ';
    }
    else if (o->dots && gain < TERM_EDGE) {
        cell->glyph = t->ascii ? term_plain(o->dots) : 0x2800 + o->dots;
        cell->ink = o->dot;
    }
    if (!t->depth) { cell->ink = cell->ground = 0; cell->bold = 0; }
    else if (t->depth < 24) { cell->ink = term_palette(cell->ink); cell->ground = term_palette(cell->ground); }
    if (cell->glyph == ' ') { cell->ink = cell->ground; cell->bold = 0; }
}

static int term_close(const term_raster *t, uint32_t a, uint32_t b) {
    int i;
    if (t->depth < 24) return a == b;
    for (i = 0; i < 24; i += 8)
        if (abs((int)(a >> i & 255) - (int)(b >> i & 255)) > TERM_NEAR) return 0;
    return 1;
}

static int term_same(const term_raster *t, const term_cell *a, const term_cell *b) {
    return a->glyph == b->glyph && a->bold == b->bold
        && term_close(t, a->ink, b->ink) && term_close(t, a->ground, b->ground);
}

/* ---- what is written ---------------------------------------------------- */

static void term_text(term_raster *t, const char *s) {
    size_t n = strlen(s);
    memcpy(t->out + t->used, s, n);
    t->used += n;
}

static void term_number(term_raster *t, unsigned n) {
    char digit[12], *d = digit + sizeof digit;
    *--d = 0;
    do { *--d = (char)('0' + n % 10); n /= 10; } while (n);
    term_text(t, d);
}

static void term_utf8(term_raster *t, uint32_t c) {
    unsigned char *o = (unsigned char *)t->out + t->used;
    if (c < 0x80) { o[0] = (unsigned char)c; t->used += 1; return; }
    if (c < 0x800) {
        o[0] = (unsigned char)(0xc0 | c >> 6); o[1] = (unsigned char)(0x80 | (c & 63));
        t->used += 2;
        return;
    }
    if (c < 0x10000) {
        o[0] = (unsigned char)(0xe0 | c >> 12); o[1] = (unsigned char)(0x80 | (c >> 6 & 63));
        o[2] = (unsigned char)(0x80 | (c & 63));
        t->used += 3;
        return;
    }
    o[0] = (unsigned char)(0xf0 | c >> 18); o[1] = (unsigned char)(0x80 | (c >> 12 & 63));
    o[2] = (unsigned char)(0x80 | (c >> 6 & 63)); o[3] = (unsigned char)(0x80 | (c & 63));
    t->used += 4;
}

static void term_colour(term_raster *t, unsigned lead, uint32_t c) {
    term_text(t, ";");
    term_number(t, lead);
    if (t->depth < 24) {
        term_text(t, ";5;");
        term_number(t, c);
        return;
    }
    term_text(t, ";2;"); term_number(t, c >> 16 & 255);
    term_text(t, ";"); term_number(t, c >> 8 & 255);
    term_text(t, ";"); term_number(t, c & 255);
}

/* Whether a cell is as it was when it was last written, and that it is now. */
static int term_still(term_raster *t, int column, int row) {
    size_t cell = (size_t)row * t->columns + column;
    size_t at = (size_t)row * TERM_H * t->wide + column * TERM_W;
    int y, same = t->shown[cell].glyph && !memcmp(t->over + cell, t->over_seen + cell, sizeof *t->over);
    for (y = 0; y < TERM_H; y++, at += t->wide) {
        if (same && !memcmp(t->px + at, t->seen + at, TERM_W * sizeof *t->px)) continue;
        same = 0;
        memcpy(t->seen + at, t->px + at, TERM_W * sizeof *t->px);
    }
    t->over_seen[cell] = t->over[cell];
    return same;
}

/* What is not yet on the screen, written so that it is. */
static void term_changes(term_raster *t) {
    term_cell pen;
    int row, column, at, styled = 0;
    t->used = 0;
    memset(&pen, 0, sizeof pen);
    for (row = 0; row < t->rows; row++)
        for (column = 0, at = -1; column < t->columns; column++) {
            term_cell *was = t->shown + (size_t)row * t->columns + column, now;
            if (term_still(t, column, row)) continue;
            term_show(t, column, row, &now);
            if (term_same(t, &now, was)) continue;
            *was = now;
            if (at != column) {
                term_text(t, "\x1b["); term_number(t, (unsigned)row + 1);
                term_text(t, ";"); term_number(t, (unsigned)column + 1);
                term_text(t, "H");
            }
            at = column + 1;
            if (t->depth && (!styled || pen.bold != now.bold || pen.ink != now.ink || pen.ground != now.ground)) {
                term_text(t, now.bold ? "\x1b[0;1" : "\x1b[0");
                term_colour(t, 38, now.ink);
                term_colour(t, 48, now.ground);
                term_text(t, "m");
                pen = now;
                styled = 1;
            }
            term_utf8(t, now.glyph);
        }
    if (styled) term_text(t, "\x1b[0m");
}

#endif
