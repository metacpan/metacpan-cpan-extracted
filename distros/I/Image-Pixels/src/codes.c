#include "imgpix/encode.h"

#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

/* How long each symbol's code is to be, and the codes themselves. Deflate
 * packs with these and so does lossless WebP.
 *
 * The lengths are the best there are under a limit, and are found by
 * putting packages together, which is sums and comparisons of whole numbers
 * and nothing else. The rule is in encode.h, word for word what is done
 * here, with every choice between equals named: that is what lets a test
 * hold these lengths to a second program. */

/* Whether symbol a comes before symbol b: the one used less first, and of
 * two used alike the one with the higher number. No two symbols are equal
 * by this, so whatever sorts by it gives one order. */
static int before(const uint32_t *counts, uint32_t a, uint32_t b)
{
    return counts[a] != counts[b] ? counts[a] < counts[b] : a > b;
}

/* In place, and with no memory of its own. */
static void sorted(const uint32_t *counts, uint32_t *order, size_t m)
{
    static const size_t gaps[] = { 30341, 13482, 5985, 2660, 1182, 525, 233, 103, 46, 20, 9, 4, 1 };
    size_t g, i, j, gap;
    uint32_t held;

    for (g = 0; g < sizeof gaps / sizeof gaps[0]; g++) {
        gap = gaps[g];
        for (i = gap; i < m; i++) {
            held = order[i];
            for (j = i; j >= gap && before(counts, held, order[j - gap]); j -= gap)
                order[j] = order[j - gap];
            order[j] = held;
        }
    }
}

int imgpix_codes_lengths(const uint32_t *counts, size_t n, int limit, uint8_t *lengths)
{
    uint64_t *weights, *prev, *cur, *swap, package;
    uint32_t *order;
    uint8_t *leaf, *row;
    size_t things[IMGPIX_CODES_LONGEST];
    size_t i, a, b, k, m = 0, only = 0, packages, take, leaves, bytes;
    int j;

    if (!counts || !lengths || !n || n > IMGPIX_CODES_MOST || limit < 1 || limit > IMGPIX_CODES_LONGEST)
        return IMGPIX_E_ARGUMENT;
    for (i = 0; i < n; i++) {
        lengths[i] = 0;
        if (counts[i]) {
            m++;
            only = i;
        }
    }
    if (!m)
        return IMGPIX_OK;
    if (m == 1) {
        lengths[only] = 1;
        return IMGPIX_OK;
    }
    if (m > ((size_t)1 << limit))
        return IMGPIX_E_ARGUMENT;

    /* One block for all of it: the weights of two rows, each of fewer than
     * 2m things, then the symbols in their order, then for each row which
     * of its things are leaves. */
    bytes   = m * (4 * sizeof *weights + sizeof *order + 2 * (size_t)limit);
    weights = (uint64_t *)imgpix_malloc(bytes);
    if (!weights)
        return IMGPIX_E_MEMORY;
    order = (uint32_t *)(weights + 4 * m);
    leaf  = (uint8_t *)(order + m);

    for (i = 0, k = 0; i < n; i++)
        if (counts[i])
            order[k++] = (uint32_t)i;
    sorted(counts, order, m);

    prev = weights;
    cur  = weights + 2 * m;
    for (i = 0; i < m; i++) {
        prev[i] = counts[order[i]];
        leaf[i] = 1;
    }
    things[0] = m;
    for (j = 1; j < limit; j++) {
        row      = leaf + (size_t)j * 2 * m;
        packages = things[j - 1] / 2;
        for (a = b = k = 0; a < m || b < packages; k++) {
            package = b < packages ? prev[2 * b] + prev[2 * b + 1] : 0;
            if (b == packages || (a < m && counts[order[a]] <= package)) {
                cur[k] = counts[order[a++]];
                row[k] = 1;
            } else {
                cur[k] = package;
                row[k] = 0;
                b++;
            }
        }
        things[j] = k;
        swap = prev;
        prev = cur;
        cur  = swap;
    }

    /* The last row has 2m - 2 things or more whenever m symbols can be told
     * apart in limit bits, which was looked at above. The first row is all
     * leaves, so nothing is left to take once it has been counted. */
    take = 2 * m - 2;
    for (j = limit - 1; take; j--) {
        row = leaf + (size_t)j * 2 * m;
        for (i = 0, leaves = 0; i < take; i++)
            leaves += row[i];
        for (i = 0; i < leaves; i++)
            lengths[order[i]]++;
        take = 2 * (take - leaves);
    }

    imgpix_wipe(weights, bytes);
    imgpix_free(weights);
    return IMGPIX_OK;
}

int imgpix_codes_made(const uint8_t *lengths, size_t n, uint16_t *codes)
{
    uint32_t count[IMGPIX_CODES_LONGEST + 1] = { 0 }, next[IMGPIX_CODES_LONGEST + 1], code, turned;
    size_t i;
    long left = 1;
    int bits, bit;

    if (!lengths || !codes || !n || n > IMGPIX_CODES_MOST)
        return IMGPIX_E_ARGUMENT;
    for (i = 0; i < n; i++) {
        if (lengths[i] > IMGPIX_CODES_LONGEST)
            return IMGPIX_E_ARGUMENT;
        count[lengths[i]]++;
    }
    /* More codes of some length than there are of it: no code has these. */
    for (bits = 1; bits <= IMGPIX_CODES_LONGEST; bits++) {
        left = left * 2 - (long)count[bits];
        if (left < 0)
            return IMGPIX_E_ARGUMENT;
    }
    count[0] = 0;
    code     = 0;
    for (bits = 1; bits <= IMGPIX_CODES_LONGEST; bits++) {
        code = (code + count[bits - 1]) << 1;
        next[bits] = code;
    }
    for (i = 0; i < n; i++) {
        code = lengths[i] ? next[lengths[i]]++ : 0;
        for (turned = 0, bit = 0; bit < lengths[i]; bit++)
            turned |= ((code >> bit) & 1u) << (lengths[i] - 1 - bit);
        codes[i] = (uint16_t)turned;
    }
    return IMGPIX_OK;
}
