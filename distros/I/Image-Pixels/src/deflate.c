#include "imgpix/encode.h"

#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* A zlib stream (RFC 1950 around RFC 1951) from bytes: what a PNG packs its
 * rows with. src/inflate.c reads one and this writes one. They share no
 * line, and the tables of the format are spelt out again here.
 *
 * Three things are done. Bytes that came before are looked for, along
 * chains of the places that began with the same three bytes, and a run of
 * them is written as how many bytes and how far back. The input is cut into
 * blocks. And each block is written the way that takes the fewest bits.
 *
 * It is whole numbers throughout, it makes no table that two calls share,
 * and all that it works with is one piece of memory that is wiped before it
 * is given back. */

#define WINDOW    32768     /* the furthest back a match may be */
#define SHORTEST  3         /* the bytes of the shortest match */
#define LONGEST   258       /* and of the longest */
#define BLOCK     65535     /* the bytes of input in a block: the most a stored block holds */
#define HASHES    32768     /* the chains that places are kept on */
#define DEPTH     128       /* how many earlier places are tried for one match */
#define NEAR      4096      /* a match of three bytes is taken only this near, or it costs more than it saves */
#define LENGTHS   286       /* the symbols a literal, the end and a length are written with */
#define DISTANCES 30        /* the symbols a distance is written with */
#define FIXED     288       /* the symbols the fixed codes are numbered over */
#define PACKERS   19        /* the symbols the lengths of the codes are themselves written with */
#define END       256       /* the symbol that ends a block */

static const uint16_t length_from[29] = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                                          35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
static const uint8_t length_more[29] = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                                         3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
static const uint16_t distance_from[DISTANCES] = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                                                   257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                                                   8193, 12289, 16385, 24577 };
static const uint8_t distance_more[DISTANCES] = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
                                                  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 };
/* The order the lengths of the packers' own codes are written in, and the
 * bits of the number that follows each packer. */
static const uint8_t packer_order[PACKERS] = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };
static const uint8_t packer_more[PACKERS] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 3, 7 };

/* All that a stream is worked out in. */
typedef struct {
    /* For each chain, the last place on it, and for each place of the
     * window, the place before it on its chain. A place is held as one more
     * than itself, so that 0 is no place. */
    uint32_t head[HASHES];
    uint32_t prev[WINDOW];
    /* The block's symbols in order: how far back a match is and how long,
     * or 0 and the byte of a literal. */
    uint16_t far[BLOCK];
    uint16_t what[BLOCK];
    uint32_t symbols;
    /* How often each symbol is used in the block. */
    uint32_t lengths[LENGTHS];
    uint32_t distances[DISTANCES];
    uint32_t packers[PACKERS];
    /* The codes the block is written with, and how long each is. */
    uint8_t  length_bits[FIXED];
    uint8_t  distance_bits[DISTANCES];
    uint8_t  packer_bits[PACKERS];
    uint16_t length_code[FIXED];
    uint16_t distance_code[DISTANCES];
    uint16_t packer_code[PACKERS];
    /* The lengths of built codes as one list, and that list as it is
     * packed: a packer, and the number that follows it. */
    uint8_t  listed[LENGTHS + DISTANCES];
    uint8_t  run[LENGTHS + DISTANCES];
    uint8_t  run_more[LENGTHS + DISTANCES];
    unsigned runs, hlit, hdist, hclen;
    imgpix_bits bits;
    /* The first thing that went wrong. Nothing is put after it. */
    int code;
} work;

static unsigned length_symbol(unsigned len)
{
    unsigned s = 28;

    while (len < length_from[s])
        s--;
    return s;
}

static unsigned distance_symbol(unsigned back)
{
    unsigned s = DISTANCES - 1;

    while (back < distance_from[s])
        s--;
    return s;
}

/* ---- matches -------------------------------------------------------------- */

static uint32_t hashed(const uint8_t *p)
{
    return (((uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16)) * UINT32_C(0x9E3779B1)) >> 17;
}

/* Puts the place pos, which has three bytes, on the chain of those bytes. */
static void placed(work *w, const uint8_t *in, size_t pos)
{
    uint32_t chain = hashed(in + pos);

    w->prev[pos & (WINDOW - 1)] = w->head[chain];
    w->head[chain] = (uint32_t)(pos + 1);
}

/* The longest match for the bytes at pos among the earlier places tried, no
 * longer than most, which is 3 or more. 0 where there is none worth taking.
 *
 * A place is kept in 32 bits, which is fewer than a place has where the
 * input is long. That loses nothing: how far back a place is comes out
 * right whenever it is as far as a match can be, the bytes there are then
 * compared and never trusted, and a place is taken only when it is further
 * back than the one before it, so that no walk goes round. */
static unsigned matched(const work *w, const uint8_t *in, size_t pos, unsigned most, unsigned *back)
{
    const uint8_t *here = in + pos, *there;
    uint32_t next = w->head[hashed(here)], away, further = 0;
    unsigned best = SHORTEST - 1, len, tries = DEPTH;

    while (next && tries--) {
        away = (uint32_t)(pos + 1) - next;
        if (away <= further || away > WINDOW)
            break;
        further = away;
        there   = here - away;
        /* The byte that would make it longer than the best so far is looked
         * at first. */
        if (there[best] == here[best]) {
            for (len = 0; len < most && there[len] == here[len]; len++)
                ;
            if (len > best) {
                best  = len;
                *back = away;
                if (len == most)
                    break;
            }
        }
        next = w->prev[(pos - away) & (WINDOW - 1)];
    }
    if (best < SHORTEST || (best == SHORTEST && *back > NEAR))
        return 0;
    return best;
}

static void literal(work *w, uint8_t byte)
{
    w->far[w->symbols]    = 0;
    w->what[w->symbols++] = byte;
    w->lengths[byte]++;
}

static void copied(work *w, unsigned len, unsigned back)
{
    w->far[w->symbols]    = (uint16_t)back;
    w->what[w->symbols++] = (uint16_t)len;
    w->lengths[257 + length_symbol(len)]++;
    w->distances[distance_symbol(back)]++;
}

/* The symbols of one block: the bytes of in from the place `from` up to the
 * place `to`. No match runs past the block's end, so the block is those
 * bytes and no others whichever way it is written.
 *
 * A match is not written as soon as it is found. The next place is looked
 * at first, and where that has a longer one the first byte goes as it is
 * and the longer match is the one held, to be put off in its turn or
 * written. A match that is held is always settled before the block ends:
 * it is at least three bytes, so the place after it is still in the block. */
static void parsed(work *w, const uint8_t *in, size_t len, size_t from, size_t to)
{
    size_t pos = from, at;
    unsigned held = 0, held_back = 0, found, back = 0, most;

    while (pos < to) {
        most  = to - pos < LONGEST ? (unsigned)(to - pos) : LONGEST;
        /* Nothing here can beat a match that is already as long as one
         * could be from here. */
        found = most >= SHORTEST && held < most ? matched(w, in, pos, most, &back) : 0;
        if (len - pos >= SHORTEST)
            placed(w, in, pos);
        if (held && found <= held) {
            copied(w, held, held_back);
            for (at = pos + 1; at < pos - 1 + held; at++)
                if (len - at >= SHORTEST)
                    placed(w, in, at);
            pos  = pos - 1 + held;
            held = 0;
            continue;
        }
        if (held)
            literal(w, in[pos - 1]);
        else if (!found)
            literal(w, in[pos]);
        held      = found;
        held_back = back;
        pos++;
    }
}

/* ---- what a block costs --------------------------------------------------- */

/* A stored block of n bytes, begun `held` bits into a byte: its three bits,
 * noughts to the end of that byte, its length twice, and the bytes. */
static uint64_t stored_bits(size_t n, int held)
{
    return (uint64_t)(((held + 3 + 7) & ~7) - held) + 32 + 8 * (uint64_t)n;
}

/* The numbers that follow lengths and distances, which take the same bits
 * whichever codes a block is written with. */
static uint64_t more_bits(const work *w)
{
    uint64_t bits = 0;
    unsigned s;

    for (s = 0; s < 29; s++)
        bits += (uint64_t)w->lengths[257 + s] * length_more[s];
    for (s = 0; s < DISTANCES; s++)
        bits += (uint64_t)w->distances[s] * distance_more[s];
    return bits;
}

/* The symbols of the block, its end among them, in the codes whose lengths
 * are in the work. */
static uint64_t coded_bits(const work *w)
{
    uint64_t bits = 0;
    unsigned s;

    for (s = 0; s < LENGTHS; s++)
        bits += (uint64_t)w->lengths[s] * w->length_bits[s];
    for (s = 0; s < DISTANCES; s++)
        bits += (uint64_t)w->distances[s] * w->distance_bits[s];
    return bits;
}

/* The lengths of the fixed codes, which the format gives. */
static void fixed_lengths(work *w)
{
    unsigned s;

    for (s = 0; s < FIXED; s++)
        w->length_bits[s] = (uint8_t)(s < 144 ? 8 : s < 256 ? 9 : s < 280 ? 7 : 8);
    for (s = 0; s < DISTANCES; s++)
        w->distance_bits[s] = 5;
}

static void packer(work *w, unsigned symbol, unsigned more)
{
    w->run[w->runs]        = (uint8_t)symbol;
    w->run_more[w->runs++] = (uint8_t)more;
    w->packers[symbol]++;
}

/* The lengths of codes built for this block, and how they are written down.
 *
 * Both tables are cut after their last symbol that is used, the first to no
 * fewer than 257 and the second to no fewer than 1, and are packed as one
 * list, so a run may cross from the first into the second. A run of noughts
 * is written 138 at a time while 11 or more are left, then as one number of
 * 3 to 10, and what is left of it under 3 as noughts. A run of any other
 * length is that length once, then "the same again" 6 times at a go while 3
 * or more are left, and what is left under 3 as the length itself.
 *
 * A block with no match in it still names one distance, whose code has no
 * bits. Answers the bits that all of this takes ahead of the symbols. */
static int built(work *w, uint64_t *head)
{
    unsigned n, i, run, take, value;
    int code;

    code = imgpix_codes_lengths(w->lengths, LENGTHS, IMGPIX_CODES_LONGEST, w->length_bits);
    if (code == IMGPIX_OK)
        code = imgpix_codes_lengths(w->distances, DISTANCES, IMGPIX_CODES_LONGEST, w->distance_bits);
    if (code != IMGPIX_OK)
        return code;
    /* The end of a block is always used, so the first of these stops there. */
    for (w->hlit = LENGTHS; !w->length_bits[w->hlit - 1]; w->hlit--)
        ;
    for (w->hdist = DISTANCES; w->hdist > 1 && !w->distance_bits[w->hdist - 1]; w->hdist--)
        ;
    memcpy(w->listed, w->length_bits, w->hlit);
    memcpy(w->listed + w->hlit, w->distance_bits, w->hdist);
    n = w->hlit + w->hdist;

    memset(w->packers, 0, sizeof w->packers);
    w->runs = 0;
    for (i = 0; i < n; i += run) {
        value = w->listed[i];
        for (run = 1; i + run < n && w->listed[i + run] == value; run++)
            ;
        take = run;
        if (!value) {
            for (; take >= 11; take -= take > 138 ? 138 : take)
                packer(w, 18, (take > 138 ? 138 : take) - 11);
            if (take >= 3) {
                packer(w, 17, take - 3);
                take = 0;
            }
        } else {
            packer(w, value, 0);
            for (take--; take >= 3; take -= take > 6 ? 6 : take)
                packer(w, 16, (take > 6 ? 6 : take) - 3);
        }
        for (; take; take--)
            packer(w, value, 0);
    }

    /* The packers are of two kinds or more whatever the lengths are, so
     * their own codes are a whole code, which is what a reader asks. */
    code = imgpix_codes_lengths(w->packers, PACKERS, 7, w->packer_bits);
    if (code != IMGPIX_OK)
        return code;
    for (w->hclen = PACKERS; w->hclen > 4 && !w->packer_bits[packer_order[w->hclen - 1]]; w->hclen--)
        ;
    *head = 5 + 5 + 4 + 3 * (uint64_t)w->hclen;
    for (i = 0; i < w->runs; i++)
        *head += (uint64_t)w->packer_bits[w->run[i]] + packer_more[w->run[i]];
    return IMGPIX_OK;
}

/* ---- writing -------------------------------------------------------------- */

static void put(work *w, uint32_t value, int count)
{
    if (w->code == IMGPIX_OK)
        w->code = imgpix_bits_put(&w->bits, value, count);
}

/* Every symbol of the block in the codes that are in the work, then its
 * end. */
static void body(work *w)
{
    uint32_t i;
    unsigned s;

    for (i = 0; i < w->symbols; i++) {
        if (!w->far[i]) {
            put(w, w->length_code[w->what[i]], w->length_bits[w->what[i]]);
            continue;
        }
        s = length_symbol(w->what[i]);
        put(w, w->length_code[257 + s], w->length_bits[257 + s]);
        put(w, (uint32_t)(w->what[i] - length_from[s]), length_more[s]);
        s = distance_symbol(w->far[i]);
        put(w, w->distance_code[s], w->distance_bits[s]);
        put(w, (uint32_t)(w->far[i] - distance_from[s]), distance_more[s]);
    }
    put(w, w->length_code[END], w->length_bits[END]);
}

int imgpix_deflate_watched(const uint8_t *in, size_t len, imgpix_bytes *out, imgpix_deflate_seen *seen,
                           imgpix_deflate_watch watch, void *ctx)
{
    static const uint8_t begins[2] = { 0x78, 0x9C };
    work *w;
    size_t begun, from = 0, to;
    uint64_t stored, fixed, made, head, more;
    uint32_t sum;
    unsigned i;
    int kind, last, code;

    if (seen)
        seen->stored = seen->fixed = seen->built = 0;
    if (!out || (!in && len))
        return IMGPIX_E_ARGUMENT;
    w = (work *)imgpix_malloc(sizeof *w);
    if (!w)
        return IMGPIX_E_MEMORY;
    memset(w, 0, sizeof *w);
    begun = out->len;
    imgpix_bits_begin(&w->bits, out);
    w->code = imgpix_bytes_put(out, begins, sizeof begins);

    /* No bytes at all are a block like any other: one that holds only its
     * end, which the fixed codes write in the fewest bits. */
    while (w->code == IMGPIX_OK) {
        to   = len - from > BLOCK ? from + BLOCK : len;
        last = to == len;
        w->symbols = 0;
        memset(w->lengths, 0, sizeof w->lengths);
        memset(w->distances, 0, sizeof w->distances);
        w->lengths[END] = 1;
        parsed(w, in, len, from, to);

        /* The three ways, each with the three bits that say which it is.
         * The earlier of two that take the same is the one written. */
        more   = more_bits(w);
        stored = stored_bits(to - from, w->bits.count);
        fixed_lengths(w);
        fixed  = 3 + coded_bits(w) + more;
        head   = 0;
        w->code = built(w, &head);
        if (w->code != IMGPIX_OK)
            break;
        made = 3 + head + coded_bits(w) + more;
        kind = stored <= fixed && stored <= made ? IMGPIX_DEFLATE_STORED
             : fixed <= made ? IMGPIX_DEFLATE_FIXED : IMGPIX_DEFLATE_BUILT;

        /* The codes are made from lengths that are a code by their making,
         * the format's own or the ones built above, so the making of them
         * has nothing to refuse and its answer is not looked at. */
        put(w, (uint32_t)last, 1);
        put(w, (uint32_t)kind, 2);
        if (kind == IMGPIX_DEFLATE_STORED) {
            if (w->code == IMGPIX_OK)
                w->code = imgpix_bits_flush(&w->bits);
            put(w, (uint32_t)(to - from), 16);
            put(w, (uint32_t)(to - from) ^ 0xFFFF, 16);
            if (w->code == IMGPIX_OK)
                w->code = imgpix_bytes_put(out, in + from, to - from);
            if (seen)
                seen->stored++;
        } else if (kind == IMGPIX_DEFLATE_FIXED) {
            fixed_lengths(w);
            (void)imgpix_codes_made(w->length_bits, FIXED, w->length_code);
            (void)imgpix_codes_made(w->distance_bits, DISTANCES, w->distance_code);
            body(w);
            if (seen)
                seen->fixed++;
        } else {
            (void)imgpix_codes_made(w->length_bits, LENGTHS, w->length_code);
            (void)imgpix_codes_made(w->distance_bits, DISTANCES, w->distance_code);
            (void)imgpix_codes_made(w->packer_bits, PACKERS, w->packer_code);
            put(w, w->hlit - 257, 5);
            put(w, w->hdist - 1, 5);
            put(w, w->hclen - 4, 4);
            for (i = 0; i < w->hclen; i++)
                put(w, w->packer_bits[packer_order[i]], 3);
            for (i = 0; i < w->runs; i++) {
                put(w, w->packer_code[w->run[i]], w->packer_bits[w->run[i]]);
                put(w, w->run_more[i], packer_more[w->run[i]]);
            }
            body(w);
            if (seen)
                seen->built++;
        }
        if (watch)
            watch(ctx, kind, to - from, w->lengths, w->distances);
        if (last)
            break;
        from = to;
    }

    /* The sum of what went in follows on a whole byte, its highest byte
     * first. */
    if (w->code == IMGPIX_OK)
        w->code = imgpix_bits_flush(&w->bits);
    sum = imgpix_adler32(1, in, len);
    put(w, sum >> 24, 8);
    put(w, (sum >> 16) & 0xFF, 8);
    put(w, (sum >> 8) & 0xFF, 8);
    put(w, sum & 0xFF, 8);

    code = w->code;
    imgpix_wipe(w, sizeof *w);
    imgpix_free(w);
    if (code != IMGPIX_OK)
        out->len = begun;
    return code;
}

int imgpix_deflate(const uint8_t *in, size_t len, imgpix_bytes *out, imgpix_deflate_seen *seen)
{
    return imgpix_deflate_watched(in, len, out, seen, NULL, NULL);
}
