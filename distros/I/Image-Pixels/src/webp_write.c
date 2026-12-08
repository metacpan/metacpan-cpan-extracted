#include "imgpix/encode.h"

#include "imgpix/image.h"
#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <stddef.h>
#include <string.h>

/* A WebP from pixels: the lossless kind, which keeps every pixel as it is,
 * the colour of a pixel that is wholly clear among them. The other kind of
 * WebP is a frame of video and is not written.
 *
 * A pixel is one number of four bytes: how solid, red, green and blue. The
 * picture is a row of such numbers, written as the format writes one: a
 * pixel as its four bytes, each in a code of its own, or as a pointing back
 * to pixels that were written before, by how many and how far. The codes
 * are made for the picture from how often each thing is used.
 *
 * Before that the pixels are changed, and a reader changes them back. There
 * are three ways of it here. With a table: where the picture has 256
 * colours or fewer, all four bytes counted, it is written as a table of
 * them and a number for each pixel, and with 16 or fewer several numbers go
 * into one pixel. Plain: green is taken from red and from blue, which
 * leaves little in either where a picture is near grey. Guessed: the same,
 * and then each pixel is written as what it differs by from a guess made
 * out of the pixels beside it and above it. The format has fourteen ways
 * of guessing, and the picture is cut into blocks of 16 by 16 that each
 * have the one that leaves the least.
 *
 * Nothing tells which of the three makes the shortest file so well as
 * writing it. So a picture is written in each way that is open to it, and
 * the shortest file is the one kept. A picture of 16 colours or fewer is
 * written with its table and in no other way, since nothing comes near
 * several pixels in one.
 *
 * The format has one more change, which takes a part of one colour out of
 * another, and a store of colours last seen. Neither is used here.
 *
 * src/vp8l.c reads such a picture and shares no line with this. */

#define LONGEST  16384u     /* the longest side: the header keeps a side less one in 14 bits */
#define TABLE    256        /* the colours a table of colours holds */
#define SHARED   16         /* the most colours whose numbers share a pixel, several to one */
#define PLACES   1024       /* where colours are looked up: four places for each one a table holds */
#define SHORTEST 3u         /* the fewest pixels worth pointing back at */
#define MOST     4096u      /* the most pixels one pointing back takes */
#define FURTHEST 1048456u   /* how far back one may point: the format's furthest, less its 120 short codes */
#define WINDOW   1048576u   /* the places kept of where a run of pixels was last seen: a power of two over FURTHEST */
#define HEADS    65536u     /* the runs of pixels that are told apart when one is looked for */
#define TRIES    64         /* how many earlier places are looked at for one pointing back */
#define BLOCK    4          /* a block that has one way of guessing is 16 pixels a side: 2 to the 4th */
#define WAYS     14         /* the ways of guessing the format has */

/* The five codes of an image: green together with the lengths of pointing
 * back, red, blue, how solid, and how far back. */
#define GREEN    0
#define RED      1
#define BLUE     2
#define SOLID    3
#define FAR      4
#define LETTERS  280        /* the most symbols a code here has: 256 greens and 24 lengths */

static const uint16_t letters[5] = { LETTERS, 256, 256, 256, 40 };

/* One code: how often each symbol is used, how long its code is, and the
 * code. used is how many symbols have a use. A code with one, and no
 * other, is written in no bits at all. */
typedef struct {
    uint32_t count[LETTERS];
    uint8_t  length[LETTERS];
    uint16_t code[LETTERS];
    uint32_t used;
} letter_code;

/* All that one writing holds, in one block of memory with what follows it.
 * It is wiped before it is given back. */
typedef struct {
    imgpix_bits  bits;
    /* The first thing that went wrong with the stream being written, which
     * is memory that ran out. After it nothing more is put. */
    int          code;
    letter_code  codes[5], of_lengths;
    /* The lengths of a code as they are written: a number for a length or
     * for a run, the bits that follow it, and how many those are. */
    uint8_t      run[LETTERS], run_more[LETTERS], run_bits[LETTERS];
    /* The colours met, all four bytes of each, in the order they were first
     * met, to one more than a table holds. place is where each is looked
     * up: one more than its number, so that 0 is an empty place. */
    uint32_t     colour[TABLE + 1];
    uint16_t     place[PLACES];
    unsigned     colours;
    /* How far back each of the 120 short codes points in this image. */
    uint32_t     near[120];
    /* Where a run of three pixels was last seen, and where the one before
     * each place was: both hold one more than the place, and 0 for none. */
    uint32_t    *head, *before;
    uint32_t     window;
    /* What is written for each pixel or run of them: 0 for a pixel as it
     * is, and otherwise how many pixels less one, above how far back less
     * one as the format numbers it. */
    uint32_t    *marks;
    /* The pixels as they are changed. And where pixels are guessed, the
     * way of guessing each block has, how many blocks there are across and
     * down, and the pixels once the guesses are taken from them. */
    uint32_t    *pixels, *ways, *left;
    uint32_t     across, down;
} webp;

/* ---- numbers as the format writes them ------------------------------------ */

/* Bits put into the stream. Once anything has gone wrong nothing more is
 * put and the first answer is the one kept, so what writes a stream goes
 * straight on and its answer is looked at where the stream ends. */
static void put(webp *w, uint32_t value, int count)
{
    if (w->code == IMGPIX_OK)
        w->code = imgpix_bits_put(&w->bits, value, count);
}

/* A length or a distance as a symbol and the bits that follow it. The
 * first four have a symbol each. After that a symbol stands for a run of
 * numbers that begins at a power of two or half way to the next, and the
 * bits say which of them. */
static uint32_t prefixed(uint32_t value, int *more, uint32_t *bits)
{
    uint32_t less = value - 1, top = 0;

    if (less < 4) {
        *more = 0;
        *bits = 0;
        return less;
    }
    while (less >> (top + 1))
        top++;
    *more = (int)top - 1;
    *bits = less & ((UINT32_C(1) << *more) - 1);
    return 2 * top + ((less >> (top - 1)) & 1);
}

/* How far back a pointing back is, as the format numbers it. The pixels
 * nearest by, in the rows above and to the left, have 120 short numbers,
 * in the order below: across and then up. Any other distance is itself and
 * 120. The lowest number that stands for the distance is the one used. */
static const int8_t nearby[120][2] = {
    { 0, 1 },  { 1, 0 },  { 1, 1 },  { -1, 1 }, { 0, 2 },  { 2, 0 },  { 1, 2 },  { -1, 2 },
    { 2, 1 },  { -2, 1 }, { 2, 2 },  { -2, 2 }, { 0, 3 },  { 3, 0 },  { 1, 3 },  { -1, 3 },
    { 3, 1 },  { -3, 1 }, { 2, 3 },  { -2, 3 }, { 3, 2 },  { -3, 2 }, { 0, 4 },  { 4, 0 },
    { 1, 4 },  { -1, 4 }, { 4, 1 },  { -4, 1 }, { 3, 3 },  { -3, 3 }, { 2, 4 },  { -2, 4 },
    { 4, 2 },  { -4, 2 }, { 0, 5 },  { 3, 4 },  { -3, 4 }, { 4, 3 },  { -4, 3 }, { 5, 0 },
    { 1, 5 },  { -1, 5 }, { 5, 1 },  { -5, 1 }, { 2, 5 },  { -2, 5 }, { 5, 2 },  { -5, 2 },
    { 4, 4 },  { -4, 4 }, { 3, 5 },  { -3, 5 }, { 5, 3 },  { -5, 3 }, { 0, 6 },  { 6, 0 },
    { 1, 6 },  { -1, 6 }, { 6, 1 },  { -6, 1 }, { 2, 6 },  { -2, 6 }, { 6, 2 },  { -6, 2 },
    { 4, 5 },  { -4, 5 }, { 5, 4 },  { -5, 4 }, { 3, 6 },  { -3, 6 }, { 6, 3 },  { -6, 3 },
    { 0, 7 },  { 7, 0 },  { 1, 7 },  { -1, 7 }, { 5, 5 },  { -5, 5 }, { 7, 1 },  { -7, 1 },
    { 4, 6 },  { -4, 6 }, { 6, 4 },  { -6, 4 }, { 2, 7 },  { -2, 7 }, { 7, 2 },  { -7, 2 },
    { 3, 7 },  { -3, 7 }, { 7, 3 },  { -7, 3 }, { 5, 6 },  { -5, 6 }, { 6, 5 },  { -6, 5 },
    { 8, 0 },  { 4, 7 },  { -4, 7 }, { 7, 4 },  { -7, 4 }, { 8, 1 },  { 8, 2 },  { 6, 6 },
    { -6, 6 }, { 8, 3 },  { 5, 7 },  { -5, 7 }, { 7, 5 },  { -7, 5 }, { 8, 4 },  { 6, 7 },
    { -6, 7 }, { 7, 6 },  { -7, 6 }, { 8, 5 },  { 7, 7 },  { -7, 7 }, { 8, 6 },  { 8, 7 }
};

static void near_made(webp *w, uint32_t wide)
{
    int64_t back;
    int i;

    for (i = 0; i < 120; i++) {
        back = nearby[i][0] + (int64_t)nearby[i][1] * wide;
        w->near[i] = back < 1 ? 1 : (uint32_t)back;
    }
}

static uint32_t numbered(const webp *w, uint32_t back)
{
    uint32_t i;

    for (i = 0; i < 120; i++)
        if (w->near[i] == back)
            return i + 1;
    return back + 120;
}

/* ---- a code ----------------------------------------------------------------- */

/* The lengths and the codes that go with how often each symbol is used.
 * The lengths are a code by their making, so the making of the codes from
 * them has nothing to refuse. */
static void code_made(webp *w, letter_code *c, uint32_t n)
{
    uint32_t i;

    c->used = 0;
    for (i = 0; i < n; i++)
        c->used += c->count[i] != 0;
    memset(c->length, 0, sizeof c->length);
    memset(c->code, 0, sizeof c->code);
    if (!c->used || w->code != IMGPIX_OK)
        return;
    w->code = imgpix_codes_lengths(c->count, n, IMGPIX_CODES_LONGEST, c->length);
    (void)imgpix_codes_made(c->length, n, c->code);
}

/* A symbol in its code. Where the code has one symbol and no other, it is
 * written in no bits: a reader that finds one symbol in a code reads none. */
static void symbol_put(webp *w, const letter_code *c, uint32_t symbol)
{
    if (c->used > 1)
        put(w, c->code[symbol], c->length[symbol]);
}

/* A code as it is written before the pixels that use it. The format has a
 * short way for a code of one symbol or of two, each under 256, and that
 * is used wherever it can be. A code that nothing uses is written as the
 * one symbol 0.
 *
 * Any other code is written as the length of each symbol's code, and those
 * lengths are themselves in a code, of 19 symbols: a length from 0 to 15,
 * 16 for the last length that was not 0 again 3 to 6 times, 17 for 3 to 10
 * noughts and 18 for 11 to 138. A run of noughts is written 138 at a time
 * while 11 or more are left, then as one run of 3 to 10, and what is left
 * under 3 as noughts. A run of any other length is the length once, then
 * the same again 6 at a time while 3 or more are left, and what is left
 * under 3 as the length. */
static void code_put(webp *w, const letter_code *c, uint32_t n)
{
    static const uint8_t order[19] = { 17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
    letter_code *of = &w->of_lengths;
    uint32_t symbol[2] = { 0, 0 }, found = 0, i, at, run, runs = 0, kept;
    int count;

    for (i = 0; i < n && found < 2; i++)
        if (c->count[i])
            symbol[found++] = i;
    if (!c->used || (c->used <= 2 && symbol[c->used - 1] < 256)) {
        put(w, 1, 1);
        put(w, c->used == 2, 1);
        put(w, symbol[0] > 1, 1);
        put(w, symbol[0], symbol[0] > 1 ? 8 : 1);
        if (c->used == 2)
            put(w, symbol[1], 8);
        return;
    }

    /* The lengths as runs, and how often each of the 19 symbols is used
     * for them, which gives the code they are written in. */
    memset(of->count, 0, sizeof of->count);
    for (at = 0; at < n; at += run) {
        for (run = 1; at + run < n && c->length[at + run] == c->length[at]; run++)
            ;
        kept = run;
        if (c->length[at] == 0) {
            for (; kept >= 3; kept -= i) {
                i = kept >= 11 ? (kept > 138 ? 138 : kept) : kept;
                w->run[runs]      = (uint8_t)(i >= 11 ? 18 : 17);
                w->run_more[runs] = (uint8_t)(i >= 11 ? i - 11 : i - 3);
                w->run_bits[runs] = (uint8_t)(i >= 11 ? 7 : 3);
                of->count[w->run[runs++]]++;
            }
        } else {
            w->run[runs]      = c->length[at];
            w->run_bits[runs] = 0;
            of->count[w->run[runs++]]++;
            for (kept--; kept >= 3; kept -= i) {
                i = kept > 6 ? 6 : kept;
                w->run[runs]      = 16;
                w->run_more[runs] = (uint8_t)(i - 3);
                w->run_bits[runs] = 2;
                of->count[w->run[runs++]]++;
            }
        }
        for (; kept; kept--) {
            w->run[runs]      = c->length[at];
            w->run_bits[runs] = 0;
            of->count[w->run[runs++]]++;
        }
    }
    of->used = 0;
    for (i = 0; i < 19; i++)
        of->used += of->count[i] != 0;
    memset(of->length, 0, sizeof of->length);
    memset(of->code, 0, sizeof of->code);
    if (w->code == IMGPIX_OK)
        w->code = imgpix_codes_lengths(of->count, 19, 7, of->length);
    (void)imgpix_codes_made(of->length, 19, of->code);

    /* That this is no short code, how many of the 19 lengths follow, each
     * in three bits in the format's own order, and that every symbol has a
     * length written for it. */
    for (count = 19; count > 4 && !of->length[order[count - 1]]; count--)
        ;
    put(w, 0, 1);
    put(w, (uint32_t)count - 4, 4);
    for (i = 0; i < (uint32_t)count; i++)
        put(w, of->length[order[i]], 3);
    put(w, 0, 1);
    for (i = 0; i < runs; i++) {
        symbol_put(w, of, w->run[i]);
        if (w->run_bits[i])
            put(w, w->run_more[i], w->run_bits[i]);
    }
}

/* ---- pointing back ------------------------------------------------------------ */

/* Which of the places three pixels in a row are kept under. */
static uint32_t kept_under(const uint32_t *p)
{
    return ((p[0] * UINT32_C(0x9E3779B1)) ^ (p[1] * UINT32_C(0x85EBCA6B)) ^ (p[2] * UINT32_C(0xC2B2AE35))) >> 16;
}

/* That the three pixels at a place are there, for whatever looks later. */
static void noted(webp *w, const uint32_t *pixels, size_t total, size_t at)
{
    uint32_t under;

    if (total - at < SHORTEST)
        return;
    under = kept_under(pixels + at);
    w->before[at & (w->window - 1)] = w->head[under];
    w->head[under] = (uint32_t)at + 1;
}

/* The longest run of pixels before a place that is the same as the run at
 * it, among the earlier places that begin with the same three: how many
 * pixels, and how far back. Of two as long, the nearer. 0 where there is
 * none of three pixels or more. No more than TRIES places are looked at,
 * none further back than the format can point. */
static uint32_t longest(const webp *w, const uint32_t *pixels, size_t total, size_t at, uint32_t *back)
{
    uint32_t most = total - at > MOST ? MOST : (uint32_t)(total - at), best = 0, len, was;
    int tries;

    if (most < SHORTEST)
        return 0;
    was = w->head[kept_under(pixels + at)];
    for (tries = TRIES; was && tries; tries--) {
        was--;
        if (at - was > FURTHEST)
            break;
        if (pixels[was + best] == pixels[at + best]) {
            for (len = 0; len < most && pixels[was + len] == pixels[at + len]; len++)
                ;
            if (len > best) {
                best  = len;
                *back = (uint32_t)(at - was);
                if (len == most)
                    break;
            }
        }
        was = w->before[was & (w->window - 1)];
    }
    return best >= SHORTEST ? best : 0;
}

/* What is written for every pixel of an image, and how many things that is.
 * At each place the longest run that can be pointed back at is looked for.
 * Where the next place has a longer one, this pixel is written as it is
 * and the next place is looked at in the same way, as often as that
 * happens. */
static size_t marked(webp *w, const uint32_t *pixels, size_t total)
{
    size_t at = 0, marks = 0, k;
    uint32_t len, back = 0, next, next_back = 0;

    memset(w->head, 0, HEADS * sizeof *w->head);
    len = longest(w, pixels, total, 0, &back);
    while (at < total) {
        noted(w, pixels, total, at);
        if (!len) {
            w->marks[marks++] = 0;
            at++;
            len = at < total ? longest(w, pixels, total, at, &back) : 0;
            continue;
        }
        /* A run of three pixels or more begins here, so the next place is
         * a place. */
        next = longest(w, pixels, total, at + 1, &next_back);
        if (next > len) {
            w->marks[marks++] = 0;
            at++;
            len  = next;
            back = next_back;
            continue;
        }
        w->marks[marks++] = ((len - 1) << 20) | (numbered(w, back) - 1);
        for (k = 1; k < len; k++)
            noted(w, pixels, total, at + k);
        at += len;
        len = at < total ? longest(w, pixels, total, at, &back) : 0;
    }
    return marks;
}

/* ---- guessing a pixel from its neighbours ---------------------------------- */

/* One colour less another, each of their four bytes by itself: taken as
 * one number, what one byte borrows would come out of the byte above it. */
static uint32_t less(uint32_t a, uint32_t b)
{
    uint32_t by = 0;
    int shift;

    for (shift = 0; shift < 32; shift += 8)
        by |= (((a >> shift) - (b >> shift)) & 255) << shift;
    return by;
}

static int32_t part(uint32_t pixel, int shift)
{
    return (int32_t)((pixel >> shift) & 255);
}

static uint32_t within(int32_t value)
{
    return value < 0 ? 0 : value > 255 ? 255 : (uint32_t)value;
}

/* Half way between two pixels, each byte by itself and rounded down. */
static uint32_t mean(uint32_t a, uint32_t b)
{
    uint32_t by = 0;
    int shift;

    for (shift = 0; shift < 32; shift += 8)
        by |= (uint32_t)((part(a, shift) + part(b, shift)) / 2) << shift;
    return by;
}

/* Of the pixel to the left and the pixel above, the one that lies nearer
 * to left and above together less the corner between them, the four bytes
 * summed. Of two as near, the one above. */
static uint32_t nearer(uint32_t left, uint32_t above, uint32_t corner)
{
    int32_t by_left = 0, by_above = 0, both, off;
    int shift;

    for (shift = 0; shift < 32; shift += 8) {
        both = part(left, shift) + part(above, shift) - part(corner, shift);
        off  = both - part(left, shift);
        by_left += off < 0 ? -off : off;
        off  = both - part(above, shift);
        by_above += off < 0 ? -off : off;
    }
    return by_left < by_above ? left : above;
}

/* Two pixels together less a third, each byte held to what a byte can be. */
static uint32_t sloped(uint32_t a, uint32_t b, uint32_t c)
{
    uint32_t by = 0;
    int shift;

    for (shift = 0; shift < 32; shift += 8)
        by |= within(part(a, shift) + part(b, shift) - part(c, shift)) << shift;
    return by;
}

/* A pixel and half of what it is over another, each byte held likewise. The
 * half is rounded towards nought, as C divides. */
static uint32_t half_sloped(uint32_t a, uint32_t b)
{
    uint32_t by = 0;
    int shift;

    for (shift = 0; shift < 32; shift += 8)
        by |= within(part(a, shift) + (part(a, shift) - part(b, shift)) / 2) << shift;
    return by;
}

/* The guess that one of the format's fourteen ways makes of a pixel, from
 * the pixel to its left, the one above it, the one in the corner between
 * those, and the one after the one above. */
static uint32_t guessed(int way, uint32_t left, uint32_t above, uint32_t corner, uint32_t next)
{
    switch (way) {
    case 1:  return left;
    case 2:  return above;
    case 3:  return next;
    case 4:  return corner;
    case 5:  return mean(mean(left, next), above);
    case 6:  return mean(left, corner);
    case 7:  return mean(left, above);
    case 8:  return mean(corner, above);
    case 9:  return mean(above, next);
    case 10: return mean(mean(left, corner), mean(above, next));
    case 11: return nearer(left, above, corner);
    case 12: return sloped(left, above, corner);
    case 13: return half_sloped(mean(left, above), corner);
    default: return UINT32_C(0xFF000000);
    }
}

/* How much is left of a pixel once a guess is taken from it: its four
 * bytes, each read as a number from -128 to 127, as sizes and summed. */
static uint32_t left_over(uint32_t pixel)
{
    uint32_t sum = 0, byte;
    int shift;

    for (shift = 0; shift < 32; shift += 8) {
        byte = (pixel >> shift) & 255;
        sum += byte < 128 ? byte : 256 - byte;
    }
    return sum;
}

/* The way of guessing each block has: the one of the fourteen that leaves
 * the least, summed over the pixels of the block that have a pixel to
 * their left and one above. Of two that leave as little, the one with the
 * lower number. Each is written as a pixel that holds it in its green. */
static void ways_made(const uint32_t *pixels, uint32_t wide, uint32_t high, uint32_t *ways, uint32_t across, uint32_t down)
{
    const uint32_t *at;
    uint32_t bx, by, x, y, sum, least;
    int way, best;

    for (by = 0; by < down; by++)
        for (bx = 0; bx < across; bx++) {
            best  = 0;
            least = UINT32_C(0xFFFFFFFF);
            for (way = 0; way < WAYS; way++) {
                sum = 0;
                for (y = by << BLOCK; y < ((by + 1) << BLOCK) && y < high && sum < least; y++)
                    for (x = bx << BLOCK; x < ((bx + 1) << BLOCK) && x < wide; x++) {
                        if (!x || !y)
                            continue;
                        at   = pixels + (size_t)y * wide + x;
                        sum += left_over(less(*at, guessed(way, at[-1], at[-(ptrdiff_t)wide], at[-(ptrdiff_t)wide - 1], at[-(ptrdiff_t)wide + 1])));
                    }
                if (sum < least) {
                    least = sum;
                    best  = way;
                }
            }
            ways[(size_t)by * across + bx] = UINT32_C(0xFF000000) | ((uint32_t)best << 8);
        }
}

/* Each pixel as what it differs by from the guess made of it. The first
 * pixel of all is guessed as solid black. The rest of the first row are
 * guessed as the pixel to their left, and the first of every other row as
 * the pixel above it, whatever way their block has. */
static void guesses_taken(const uint32_t *pixels, uint32_t wide, uint32_t high, const uint32_t *ways, uint32_t across, uint32_t *to)
{
    const uint32_t *at = pixels;
    uint32_t x, y, guess;

    for (y = 0; y < high; y++)
        for (x = 0; x < wide; x++, at++) {
            if (!y)
                guess = x ? at[-1] : UINT32_C(0xFF000000);
            else if (!x)
                guess = at[-(ptrdiff_t)wide];
            else
                guess = guessed((int)((ways[(size_t)(y >> BLOCK) * across + (x >> BLOCK)] >> 8) & 255), at[-1],
                                at[-(ptrdiff_t)wide], at[-(ptrdiff_t)wide - 1], at[-(ptrdiff_t)wide + 1]);
            *to++ = less(*at, guess);
        }
}

/* ---- an image -------------------------------------------------------------- */

/* An image as it lies in the stream: that it keeps no store of colours,
 * and for the picture itself that one set of codes serves all of it, then
 * the five codes, then the pixels. wide is how many pixels are in a row,
 * which is what the short numbers for how far back turn on. */
static void image_put(webp *w, const uint32_t *pixels, size_t total, uint32_t wide, int top)
{
    size_t marks, at, i;
    uint32_t pixel, mark, symbol, bits;
    int which, more;

    /* Nothing is worked out for a stream that has already failed. */
    if (w->code != IMGPIX_OK)
        return;
    near_made(w, wide);
    marks = marked(w, pixels, total);
    for (which = 0; which < 5; which++)
        memset(w->codes[which].count, 0, sizeof w->codes[which].count);
    for (at = 0, i = 0; i < marks; i++) {
        mark = w->marks[i];
        if (!mark) {
            pixel = pixels[at++];
            w->codes[GREEN].count[(pixel >> 8) & 255]++;
            w->codes[RED].count[(pixel >> 16) & 255]++;
            w->codes[BLUE].count[pixel & 255]++;
            w->codes[SOLID].count[pixel >> 24]++;
        } else {
            w->codes[GREEN].count[256 + prefixed((mark >> 20) + 1, &more, &bits)]++;
            w->codes[FAR].count[prefixed((mark & 0xFFFFF) + 1, &more, &bits)]++;
            at += (mark >> 20) + 1;
        }
    }

    put(w, 0, 1);
    if (top)
        put(w, 0, 1);
    for (which = 0; which < 5; which++) {
        code_made(w, &w->codes[which], letters[which]);
        code_put(w, &w->codes[which], letters[which]);
    }
    for (at = 0, i = 0; i < marks && w->code == IMGPIX_OK; i++) {
        mark = w->marks[i];
        if (!mark) {
            pixel = pixels[at++];
            symbol_put(w, &w->codes[GREEN], (pixel >> 8) & 255);
            symbol_put(w, &w->codes[RED], (pixel >> 16) & 255);
            symbol_put(w, &w->codes[BLUE], pixel & 255);
            symbol_put(w, &w->codes[SOLID], pixel >> 24);
            continue;
        }
        symbol = prefixed((mark >> 20) + 1, &more, &bits);
        symbol_put(w, &w->codes[GREEN], 256 + symbol);
        if (more)
            put(w, bits, more);
        symbol = prefixed((mark & 0xFFFFF) + 1, &more, &bits);
        symbol_put(w, &w->codes[FAR], symbol);
        if (more)
            put(w, bits, more);
        at += (mark >> 20) + 1;
    }
}

/* ---- a picture ---------------------------------------------------------------- */

static uint32_t pixel_of(const uint8_t *rgba)
{
    return ((uint32_t)rgba[3] << 24) | ((uint32_t)rgba[0] << 16) | ((uint32_t)rgba[1] << 8) | rgba[2];
}

/* The place a colour is kept in, or the empty place it would be kept in.
 * No more than a quarter of the places are ever taken, so one is found. */
static unsigned place_of(const webp *w, uint32_t pixel)
{
    unsigned at = (unsigned)((pixel * UINT32_C(0x9E3779B1)) >> 22);

    while (w->place[at] && w->colour[w->place[at] - 1] != pixel)
        at = (at + 1) & (PLACES - 1);
    return at;
}

/* The first reading: the colours of the picture, to one more than a table
 * holds, and whether any pixel is not solid. */
static int looked(webp *w, const uint8_t *rgba, size_t pixels)
{
    uint32_t pixel;
    unsigned at;
    size_t i;
    int clear = 0;

    for (i = 0; i < pixels; i++, rgba += 4) {
        clear |= rgba[3] != 255;
        if (w->colours > TABLE)
            continue;
        pixel = pixel_of(rgba);
        at    = place_of(w, pixel);
        if (w->place[at])
            continue;
        if (w->colours < TABLE) {
            w->colour[w->colours] = pixel;
            w->place[at]          = (uint16_t)(w->colours + 1);
        }
        w->colours++;
    }
    return clear;
}

/* The ways a picture is written, in the order in which one is kept before
 * another where their files are as long. They are the numbers of
 * imgpix/encode.h. */
#define TABLED   IMGPIX_WEBP_TABLE      /* a table of its colours */
#define PLAIN    IMGPIX_WEBP_PLAIN      /* green taken from red and blue, and no pixel guessed */
#define GUESSED  IMGPIX_WEBP_GUESSED    /* the same, and every pixel guessed from its neighbours */
#define CHOSEN   3                      /* whichever of those that are open to the picture makes the shortest file */

/* The picture as it lies inside the wrapper: its header, the change or
 * changes made to its pixels, and the pixels, in one of the three ways. */
static int picture_put(webp *w, const uint8_t *rgba, uint32_t width, uint32_t height, int clear, int way, imgpix_bytes *to)
{
    uint32_t table[TABLE], green, wide, x, y, per, each;
    size_t total = (size_t)width * height, i;

    /* The byte that begins a picture, each side less one in 14 bits,
     * whether any pixel is not solid, and three bits of nought. */
    imgpix_bits_begin(&w->bits, to);
    w->code = IMGPIX_OK;
    put(w, 0x2F, 8);
    put(w, width - 1, 14);
    put(w, height - 1, 14);
    put(w, (uint32_t)clear, 1);
    put(w, 0, 3);

    if (way == TABLED) {
        /* A table of colours: that there is one, how many it holds less
         * one, and the colours as an image of one row, each as what it
         * differs by from the one before. Then each pixel as its number in
         * the table. Where the table is small several numbers go into one
         * pixel as it is written, the first in its lowest bits: eight of
         * them for two colours, four for four and two for sixteen. */
        put(w, 1, 1);
        put(w, 3, 2);
        put(w, w->colours - 1, 8);
        for (i = 0; i < w->colours; i++)
            table[i] = i ? less(w->colour[i], w->colour[i - 1]) : w->colour[0];
        image_put(w, table, w->colours, w->colours, 0);
        per  = w->colours <= 2 ? 3 : w->colours <= 4 ? 2 : w->colours <= 16 ? 1 : 0;
        each = 8u >> per;
        wide = (width + (UINT32_C(1) << per) - 1) >> per;
        for (y = 0; y < height; y++) {
            for (x = 0; x < wide; x++)
                w->pixels[(size_t)y * wide + x] = UINT32_C(0xFF000000);
            for (x = 0; x < width; x++) {
                green = (uint32_t)(w->place[place_of(w, pixel_of(rgba + ((size_t)y * width + x) * 4))] - 1);
                w->pixels[(size_t)y * wide + (x >> per)] |= green << (8 + each * (x & ((UINT32_C(1) << per) - 1)));
            }
        }
        put(w, 0, 1);
        image_put(w, w->pixels, (size_t)wide * height, wide, 1);
        imgpix_wipe(table, sizeof table);
    } else {
        /* That green is taken from red and blue. Then, where pixels are
         * guessed: that they are, how large a block is, and the way each
         * block has, as an image of one pixel a block. */
        put(w, 1, 1);
        put(w, 2, 2);
        if (way == GUESSED) {
            put(w, 1, 1);
            put(w, 0, 2);
            put(w, BLOCK - 2, 3);
            image_put(w, w->ways, (size_t)w->across * w->down, w->across, 0);
        }
        put(w, 0, 1);
        image_put(w, way == GUESSED ? w->left : w->pixels, total, width, 1);
    }
    if (w->code == IMGPIX_OK)
        w->code = imgpix_bits_flush(&w->bits);
    return w->code;
}

static int written(const uint8_t *rgba, uint32_t width, uint32_t height, int way, imgpix_bytes *out)
{
    static const uint8_t wrapper[20] = { 'R', 'I', 'F', 'F', 0, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', 'L', 0, 0, 0, 0 };
    imgpix_bytes made[3];
    webp *w;
    uint32_t *block, pixel, green;
    size_t total, held, begun, len, i;
    int code = IMGPIX_OK, clear, wanted[3], kept = -1, each;

    if (!rgba || !out || !width || !height || width > LONGEST || height > LONGEST)
        return IMGPIX_E_ARGUMENT;
    /* More pixels than a size can count the work of are more than anyone
     * holds. Only where a size is 32 bits are sides this long so many:
     * where it is 64, 16,384 by 16,384 is far fewer.
     # uncoverable branch true class:ignore_covered_err */
    if ((uint64_t)width * height > (uint64_t)((SIZE_MAX - (HEADS + WINDOW) * sizeof(uint32_t)) / (4 * sizeof(uint32_t))))
        return IMGPIX_E_MEMORY; /* # uncoverable statement class:ignore_covered_err */
    total = (size_t)width * height;

    w = (webp *)imgpix_malloc(sizeof *w);
    if (!w)
        return IMGPIX_E_MEMORY;
    memset(w, 0, sizeof *w);
    for (w->window = 1; w->window < total && w->window < WINDOW; w->window <<= 1)
        ;
    w->across = (width + (UINT32_C(1) << BLOCK) - 1) >> BLOCK;
    w->down   = (height + (UINT32_C(1) << BLOCK) - 1) >> BLOCK;
    clear     = looked(w, rgba, total);

    /* The ways this picture is written in. Asked for by itself, a way is
     * the one written, and a table asked of a picture with more colours
     * than one holds is no way at all: nothing is written. Left to choose,
     * a picture is written with its table where it has one, and in the
     * other two ways where it has more than 16 colours. */
    wanted[TABLED]  = w->colours <= TABLE && (way == TABLED || way == CHOSEN);
    wanted[PLAIN]   = way == PLAIN || (way == CHOSEN && w->colours > SHARED);
    wanted[GUESSED] = way == GUESSED || (way == CHOSEN && w->colours > SHARED);

    /* Where runs of pixels were last seen, the place before each, the
     * pixels as they are changed, and what is written for each. Where
     * pixels are guessed there are also the pixels once the guesses are
     * taken from them, and the way each block has. */
    held = HEADS + w->window + 2 * total;
    if (wanted[GUESSED])
        held += total + (size_t)w->across * w->down;
    held *= sizeof(uint32_t);
    block = (uint32_t *)imgpix_malloc(held);
    if (!block) {
        imgpix_wipe(w, sizeof *w);
        imgpix_free(w);
        return IMGPIX_E_MEMORY;
    }
    w->head   = block;
    w->before = w->head + HEADS;
    w->pixels = w->before + w->window;
    w->marks  = w->pixels + total;
    if (wanted[GUESSED]) {
        w->left = w->marks + total;
        w->ways = w->left + total;
    }

    /* Each way that is wanted, written whole into bytes of its own. */
    for (each = 0; each < 3; each++)
        imgpix_bytes_begin(&made[each]);
    if (wanted[TABLED])
        code = picture_put(w, rgba, width, height, clear, TABLED, &made[TABLED]);
    if (code == IMGPIX_OK && (wanted[PLAIN] || wanted[GUESSED])) {
        /* Green taken from red and from blue, each as a byte that wraps
         * round. */
        for (i = 0; i < total; i++) {
            pixel = pixel_of(rgba + 4 * i);
            green = (pixel >> 8) & 255;
            w->pixels[i] = (pixel & UINT32_C(0xFF00FF00)) | ((((pixel >> 16) - green) & 255) << 16) | ((pixel - green) & 255);
        }
        if (wanted[PLAIN])
            code = picture_put(w, rgba, width, height, clear, PLAIN, &made[PLAIN]);
        if (code == IMGPIX_OK && wanted[GUESSED]) {
            ways_made(w->pixels, width, height, w->ways, w->across, w->down);
            guesses_taken(w->pixels, width, height, w->ways, w->across, w->left);
            code = picture_put(w, rgba, width, height, clear, GUESSED, &made[GUESSED]);
        }
    }

    /* The one that makes the shortest file, and of two that make files as
     * long, the earlier. A file is counted with the byte that fills an odd
     * length, so of two pictures a byte apart that fill to the same length
     * the earlier is kept. */
    for (each = 0; each < 3 && code == IMGPIX_OK; each++)
        if (wanted[each] && (kept < 0 || made[each].len + (made[each].len & 1) < made[kept].len + (made[kept].len & 1)))
            kept = each;

    /* The wrapper, the picture, and one byte of nought after a picture of
     * an odd length. The first length in the wrapper is of all that
     * follows the first eight bytes, and counts that byte. The second is
     * of the picture, and does not. Room for all of it is asked for once. */
    begun = out->len;
    if (code == IMGPIX_OK && kept >= 0) {
        len  = made[kept].len;
        code = imgpix_bytes_room(out, sizeof wrapper + len + (len & 1));
        if (code == IMGPIX_OK) {
            memcpy(out->at + begun, wrapper, sizeof wrapper);
            memcpy(out->at + begun + sizeof wrapper, made[kept].at, len);
            if (len & 1)
                out->at[begun + sizeof wrapper + len] = 0;
            out->len = begun + sizeof wrapper + len + (len & 1);
            for (i = 0; i < 4; i++) {
                out->at[begun + 4 + i]  = (uint8_t)((out->len - begun - 8) >> (8 * i));
                out->at[begun + 16 + i] = (uint8_t)(len >> (8 * i));
            }
        }
    }

    for (each = 0; each < 3; each++)
        imgpix_bytes_free(&made[each]);
    imgpix_wipe(block, held);
    imgpix_free(block);
    imgpix_wipe(w, sizeof *w);
    imgpix_free(w);
    return code;
}

int imgpix_webp_write(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_bytes *out)
{
    return written(rgba, width, height, CHOSEN, out);
}

/* A chunk: four letters, how long what it holds is, what it holds, and a
 * byte of nought where that is an odd number of bytes. */
static int chunk_put(imgpix_bytes *out, const char *name, const uint8_t *holds, size_t len)
{
    uint8_t head[8];
    int code, i;

    memcpy(head, name, 4);
    for (i = 0; i < 4; i++)
        head[4 + i] = (uint8_t)(len >> (8 * i));
    code = imgpix_bytes_put(out, head, sizeof head);
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, holds, len);
    head[0] = 0;
    return code == IMGPIX_OK && (len & 1) ? imgpix_bytes_put(out, head, 1) : code;
}

int imgpix_webp_write_meta(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_meta *meta, imgpix_bytes *out)
{
    imgpix_bytes plain;
    uint8_t head[12], canvas[10];
    size_t begun, whole;
    int code, profile, block, packet, i;

    profile = imgpix_meta_coloured(IMGPIX_IMAGE_WEBP, meta);
    block   = meta && meta->exif_len && imgpix_meta_fit(IMGPIX_IMAGE_WEBP, meta, IMGPIX_META_EXIF, 0) == IMGPIX_FITS;
    packet  = meta && meta->xmp_len && imgpix_meta_fit(IMGPIX_IMAGE_WEBP, meta, IMGPIX_META_XMP, 0) == IMGPIX_FITS;
    if (!profile && !block && !packet)
        return written(rgba, width, height, CHOSEN, out);
    if (!out)
        return IMGPIX_E_ARGUMENT;

    /* The picture first, as the file of the short form that it would be
     * with nothing said beside it: twelve bytes, and then the one chunk
     * that is the picture. */
    imgpix_bytes_begin(&plain);
    code = written(rgba, width, height, CHOSEN, &plain);
    if (code != IMGPIX_OK) {
        imgpix_bytes_free(&plain);
        return code;
    }
    begun = out->len;
    /* The file of the long form. It begins with a chunk that says which of
     * the three are there, whether any pixel is not solid, which the
     * picture's own first bytes have said already, and each side of the
     * picture less one in three bytes. */
    memcpy(head, plain.at, sizeof head);
    memset(canvas, 0, sizeof canvas);
    canvas[0] = (uint8_t)((profile ? 0x20 : 0) | (plain.at[24] & 0x10) | (block ? 0x08 : 0) | (packet ? 0x04 : 0));
    for (i = 0; i < 3; i++) {
        canvas[4 + i] = (uint8_t)((width - 1) >> (8 * i));
        canvas[7 + i] = (uint8_t)((height - 1) >> (8 * i));
    }
    code = imgpix_bytes_put(out, head, sizeof head);
    if (code == IMGPIX_OK)
        code = chunk_put(out, "VP8X", canvas, sizeof canvas);
    if (code == IMGPIX_OK && profile)
        code = chunk_put(out, "ICCP", meta->icc, meta->icc_len);
    if (code == IMGPIX_OK)
        code = imgpix_bytes_put(out, plain.at + 12, plain.len - 12);
    if (code == IMGPIX_OK && block)
        code = chunk_put(out, "EXIF", meta->exif, meta->exif_len);
    if (code == IMGPIX_OK && packet)
        code = chunk_put(out, "XMP ", meta->xmp, meta->xmp_len);
    imgpix_bytes_free(&plain);
    /* The file says how long it is in 32 bits, after its first eight bytes.
     * One that is longer is no WebP, and no test has four thousand million
     * bytes to say beside a picture.
     # uncoverable branch true */
    if (code == IMGPIX_OK && out->len - begun - 8 > UINT32_C(0xFFFFFFFE))
        code = IMGPIX_E_ARGUMENT; /* # uncoverable statement */
    if (code == IMGPIX_OK) {
        whole = out->len - begun - 8;
        for (i = 0; i < 4; i++)
            out->at[begun + 4 + i] = (uint8_t)(whole >> (8 * i));
    } else {
        out->len = begun;
    }
    imgpix_wipe(head, sizeof head);
    return code;
}

int imgpix_webp_write_one(const uint8_t *rgba, uint32_t width, uint32_t height, int way, imgpix_bytes *out)
{
    if (way != TABLED && way != PLAIN && way != GUESSED)
        return IMGPIX_E_ARGUMENT;
    return written(rgba, width, height, way, out);
}
