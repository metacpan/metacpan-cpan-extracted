#include "imgpix/encode.h"

#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* The colours of a picture as a table of 256 or fewer, and the entry of
 * the table that each pixel is given. It knows nothing of any kind of file.
 *
 * The pixels are read twice. The first reading counts how many pixels have
 * each colour. Then the table is made: an entry for every colour where
 * there are few enough, and otherwise the colours cut into boxes by the
 * rule that include/imgpix/encode.h gives word for word, an entry for each
 * box. The second reading gives every pixel its entry.
 *
 * The nearest entry is found once for each colour and not once for each
 * pixel, which is the same answer in less time: a picture has no more
 * colours than pixels, and most have far fewer. */

#define MOST  IMGPIX_PALETTE_MOST
#define HALF  128       /* a pixel less solid than this is clear */
#define FIRST 1024      /* the places colours are looked up in to begin with */

/* Where colours are looked up. A place is two numbers. The first is a
 * colour and one more, so that 0 is an empty place. The second is what is
 * kept of that colour: how many pixels have it while they are counted, and
 * afterwards the entry those pixels are given. No more than half of the
 * places are ever taken, so an empty one is always found. */
typedef struct {
    uint32_t *place;
    size_t    places, colours;
    int       shift;
} seen;

/* A colour and how many pixels have it. */
typedef struct {
    uint32_t colour, weight;
} heavy;

/* Some of the colours: count of them from from, where they are kept in a
 * row. Its weight, its longest side, the least and the greatest value its
 * colours have along that side, and what it is chosen by: its weight times
 * the square of that side's length. */
typedef struct {
    size_t   from, count;
    uint64_t weight, score;
    unsigned low, high;
    int      side;
} box;

/* What the making works in, in one block that is wiped when it is done. */
typedef struct {
    uint32_t first[MOST];
    box      boxes[MOST];
    uint64_t at[256];
} work;

static uint32_t coloured(const uint8_t *p)
{
    return ((uint32_t)p[0] << 16) | ((uint32_t)p[1] << 8) | p[2];
}

/* The value a colour has along a side: 0 is red, 1 green and 2 blue. */
static unsigned along(uint32_t colour, int side)
{
    return (unsigned)(colour >> (16 - 8 * side)) & 0xFF;
}

/* The place a colour is kept in, or the empty place it would be kept in. */
static uint32_t *placed(const seen *s, uint32_t colour)
{
    size_t at = (size_t)((uint32_t)(colour * UINT32_C(0x9E3779B1)) >> s->shift);

    while (s->place[2 * at] && s->place[2 * at] != colour + 1)
        at = (at + 1) & (s->places - 1);
    return s->place + 2 * at;
}

static int begun(seen *s, size_t places, int shift)
{
    s->place = (uint32_t *)imgpix_malloc(places * 2 * sizeof(uint32_t));
    if (!s->place)
        return IMGPIX_E_MEMORY;
    memset(s->place, 0, places * 2 * sizeof(uint32_t));
    s->places  = places;
    s->colours = 0;
    s->shift   = shift;
    return IMGPIX_OK;
}

static void ended(seen *s)
{
    if (s->place) {
        imgpix_wipe(s->place, s->places * 2 * sizeof(uint32_t));
        imgpix_free(s->place);
    }
    s->place = NULL;
}

/* Twice the places, with every colour kept moved to where it now belongs.
 * There are sixteen million colours and no more, so the places never pass
 * twice that. When it refuses, the places are as they were. */
static int doubled(seen *s)
{
    seen wider;
    uint32_t *to;
    size_t i;

    if (begun(&wider, s->places * 2, s->shift - 1) != IMGPIX_OK)
        return IMGPIX_E_MEMORY;
    for (i = 0; i < s->places; i++)
        if (s->place[2 * i]) {
            to    = placed(&wider, s->place[2 * i] - 1);
            to[0] = s->place[2 * i];
            to[1] = s->place[2 * i + 1];
        }
    wider.colours = s->colours;
    ended(s);
    *s = wider;
    return IMGPIX_OK;
}

/* The first reading: how many pixels have each colour, whether any pixel is
 * clear, and the first colours in the order they are met, to as many as a
 * table holds. */
static int counted(seen *s, const uint8_t *rgba, size_t pixels, uint32_t *first, int *clear)
{
    uint32_t colour, last = 0, *at = NULL;
    size_t i;

    for (i = 0; i < pixels; i++, rgba += 4) {
        if (rgba[3] < HALF) {
            *clear = 1;
            continue;
        }
        colour = coloured(rgba);
        /* A pixel like the solid one before it is looked up nowhere. */
        if (!at || colour != last) {
            at = placed(s, colour);
            if (!at[0]) {
                if ((s->colours + 1) * 2 > s->places) {
                    if (doubled(s) != IMGPIX_OK)
                        return IMGPIX_E_MEMORY;
                    at = placed(s, colour);
                }
                if (s->colours < MOST)
                    first[s->colours] = colour;
                at[0] = colour + 1;
                s->colours++;
            }
            last = colour;
        }
        at[1]++;
    }
    return IMGPIX_OK;
}

/* What a box is chosen and cut by, from the colours it holds. */
static void measured(box *b, const heavy *all)
{
    unsigned low[3] = { 255, 255, 255 }, high[3] = { 0, 0, 0 }, value;
    uint64_t length;
    size_t i;
    int side;

    b->weight = 0;
    for (i = b->from; i < b->from + b->count; i++) {
        b->weight += all[i].weight;
        for (side = 0; side < 3; side++) {
            value = along(all[i].colour, side);
            if (value < low[side])
                low[side] = value;
            if (value > high[side])
                high[side] = value;
        }
    }
    /* Of two sides as long, the earlier stands. */
    b->side = 0;
    for (side = 1; side < 3; side++)
        if (high[side] - low[side] > high[b->side] - low[b->side])
            b->side = side;
    b->low   = low[b->side];
    b->high  = high[b->side];
    length   = b->high - b->low;
    b->score = b->weight * length * length;
}

/* The colours cut into wanted boxes, and the mean of each written as an
 * entry of the table from the entry numbered from. There are more colours
 * than boxes wanted, so while a box is still wanted one of them holds two
 * colours, has a length, and scores above nought. */
static void cut(work *w, heavy *all, size_t colours, unsigned wanted, uint8_t *table, unsigned from)
{
    box *b, *made;
    heavy swap;
    uint64_t below, sum[3];
    size_t i, j;
    unsigned n = 1, k, best, value, v;
    int side;

    w->boxes[0].from  = 0;
    w->boxes[0].count = colours;
    measured(&w->boxes[0], all);
    while (n < wanted) {
        /* Of two that score alike, the lower number stands. */
        best = 0;
        for (k = 1; k < n; k++)
            if (w->boxes[k].score > w->boxes[best].score)
                best = k;
        b = &w->boxes[best];

        /* Where it is cut: the least value at which half its weight or more
         * is at or below, and never its greatest, which would leave the new
         * box empty. */
        memset(w->at, 0, sizeof w->at);
        for (i = b->from; i < b->from + b->count; i++)
            w->at[along(all[i].colour, b->side)] += all[i].weight;
        v     = b->high - 1;
        below = 0;
        for (value = b->low; value < b->high; value++) {
            below += w->at[value];
            if (2 * below >= b->weight) {
                v = value;
                break;
            }
        }

        /* Its colours at v or below are brought to the front, and stay. */
        i = b->from;
        j = b->from + b->count;
        while (i < j) {
            if (along(all[i].colour, b->side) <= v) {
                i++;
            } else {
                swap     = all[i];
                all[i]   = all[--j];
                all[j]   = swap;
            }
        }
        made        = &w->boxes[n++];
        made->from  = i;
        made->count = b->from + b->count - i;
        b->count    = i - b->from;
        measured(b, all);
        measured(made, all);
    }

    for (k = 0; k < n; k++) {
        b = &w->boxes[k];
        sum[0] = sum[1] = sum[2] = 0;
        for (i = b->from; i < b->from + b->count; i++)
            for (side = 0; side < 3; side++)
                sum[side] += (uint64_t)along(all[i].colour, side) * all[i].weight;
        for (side = 0; side < 3; side++)
            table[3 * (from + k) + side] = (uint8_t)((2 * sum[side] + b->weight) / (2 * b->weight));
    }
    imgpix_wipe(&swap, sizeof swap);
}

/* The entry nearest a colour, among those numbered from from to one under
 * entries. They are tried in order and one is taken only when it is nearer
 * than the nearest so far, so of two as near the lower number stands. An
 * entry whose red alone is as far off as that is no nearer, and its green
 * and blue are not looked at. */
static unsigned nearest(const uint8_t *table, unsigned from, unsigned entries, uint32_t colour)
{
    int red = (int)along(colour, 0), green = (int)along(colour, 1), blue = (int)along(colour, 2), off;
    uint32_t best = UINT32_MAX, far;
    unsigned n, found = from;

    for (n = from; n < entries; n++) {
        off = red - table[3 * n];
        far = (uint32_t)(off * off);
        if (far >= best)
            continue;
        off  = green - table[3 * n + 1];
        far += (uint32_t)(off * off);
        off  = blue - table[3 * n + 2];
        far += (uint32_t)(off * off);
        if (far < best) {
            best  = far;
            found = n;
        }
    }
    return found;
}

int imgpix_palette_make(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_palette *out)
{
    seen s;
    work *w = NULL;
    heavy *all = NULL;
    uint32_t colour = 0, last = 0, *at = NULL;
    size_t pixels, i, n;
    unsigned k, from;
    int code, clear = 0;

    if (out) {
        memset(out, 0, sizeof *out);
        out->entry = NULL;
    }
    if (!rgba || !out || !width || !height || (uint64_t)width * height > UINT64_C(4294967295))
        return IMGPIX_E_ARGUMENT;
    /* More pixels than a size can count four bytes of are more than anyone
     * holds. Only where a size is 32 bits can as many pixels as were let
     * past the line above be so many: where it is 64 they are far fewer.
     # uncoverable branch true class:ignore_covered_err */
    if ((uint64_t)width * height > (uint64_t)(SIZE_MAX / 4))
        return IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
    pixels  = (size_t)width * height;
    s.place = NULL;
    code    = begun(&s, FIRST, 22);
    if (code == IMGPIX_OK) {
        w = (work *)imgpix_malloc(sizeof *w);
        if (!w)
            code = IMGPIX_E_MEMORY;
    }
    if (code == IMGPIX_OK) {
        memset(w, 0, sizeof *w);
        code = counted(&s, rgba, pixels, w->first, &clear);
    }

    if (code == IMGPIX_OK && s.colours + (size_t)clear <= MOST) {
        /* Few enough for each to have its own: clear first, then the
         * colours as they were met. */
        out->entries = (unsigned)s.colours + (unsigned)clear;
        for (k = 0; k < s.colours; k++) {
            from = k + (unsigned)clear;
            out->table[3 * from]     = (uint8_t)along(w->first[k], 0);
            out->table[3 * from + 1] = (uint8_t)along(w->first[k], 1);
            out->table[3 * from + 2] = (uint8_t)along(w->first[k], 2);
            placed(&s, w->first[k])[1] = from;
        }
    } else if (code == IMGPIX_OK) {
        /* Too many. The colours are set in a row, cut, and each is then
         * given the entry nearest to it. */
        all = (heavy *)imgpix_malloc(s.colours * sizeof *all);
        if (!all)
            code = IMGPIX_E_MEMORY;
        if (code == IMGPIX_OK) {
            for (i = 0, n = 0; i < s.places; i++)
                if (s.place[2 * i]) {
                    all[n].colour = s.place[2 * i] - 1;
                    all[n].weight = s.place[2 * i + 1];
                    n++;
                }
            out->cut     = 1;
            out->entries = MOST;
            cut(w, all, s.colours, MOST - (unsigned)clear, out->table, (unsigned)clear);
            for (i = 0; i < s.places; i++)
                if (s.place[2 * i])
                    s.place[2 * i + 1] = nearest(out->table, (unsigned)clear, MOST, s.place[2 * i] - 1);
        }
    }

    if (code == IMGPIX_OK) {
        out->entry = (uint8_t *)imgpix_malloc(pixels);
        if (!out->entry)
            code = IMGPIX_E_MEMORY;
    }
    if (code == IMGPIX_OK) {
        /* The second reading. Clear is entry 0 wherever a pixel is clear. */
        for (i = 0; i < pixels; i++, rgba += 4) {
            if (rgba[3] < HALF) {
                out->entry[i] = 0;
                continue;
            }
            colour = coloured(rgba);
            if (!at || colour != last) {
                at   = placed(&s, colour);
                last = colour;
            }
            out->entry[i] = (uint8_t)at[1];
        }
        out->clear  = clear;
        out->pixels = pixels;
    }

    if (all) {
        imgpix_wipe(all, s.colours * sizeof *all);
        imgpix_free(all);
    }
    if (w) {
        imgpix_wipe(w, sizeof *w);
        imgpix_free(w);
    }
    ended(&s);
    imgpix_wipe(&last, sizeof last);
    imgpix_wipe(&colour, sizeof colour);
    if (code != IMGPIX_OK) {
        imgpix_wipe(out, sizeof *out);
        memset(out, 0, sizeof *out);
        out->entry = NULL;
    }
    return code;
}

void imgpix_palette_free(imgpix_palette *p)
{
    if (!p)
        return;
    if (p->entry) {
        imgpix_wipe(p->entry, p->pixels);
        imgpix_free(p->entry);
    }
    imgpix_wipe(p, sizeof *p);
    memset(p, 0, sizeof *p);
    p->entry = NULL;
}
