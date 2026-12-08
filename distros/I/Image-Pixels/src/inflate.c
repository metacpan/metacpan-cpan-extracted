#include "imgpix/pixels.h"

#include "imgpix/imgpix.h"

#include <string.h>

/* DEFLATE as RFC 1951, inside the wrapper of RFC 1950: what a PNG's pixels
 * are packed with. It is read into room of exactly the size the picture's
 * header says its pixels take, so nothing here grows anything, and a stream
 * that holds more or less than that is not the picture's.
 *
 * A stream whose length nothing says beforehand, as the text and the colour
 * profile of a PNG are, is read twice. The first time it is only measured:
 * every step is taken and every check is made, and no byte is written. Its
 * room is then asked for, of exactly that size, and it is read into it. */

#define MAXBITS   15
#define MAXLCODES 286
#define MAXDCODES 30
#define FIXLCODES 288

typedef struct {
    const uint8_t *in;
    size_t         in_len, in_at;
    uint8_t       *out;
    size_t         out_len, out_at;
    uint32_t       held;
    int            bits;
    int            measuring;   /* nothing is written, and out is not there */
} stream;

/* A code as a count of the codes of each length, and the symbols in the
 * order of their codes. */
typedef struct {
    uint16_t count[MAXBITS + 1];
    uint16_t symbol[FIXLCODES];
} huffman;

/* need bits, low bit first, or -1 when the stream has no more. */
static int taken(stream *s, int need)
{
    uint32_t value;

    while (s->bits < need) {
        if (s->in_at == s->in_len)
            return -1;
        s->held |= (uint32_t)s->in[s->in_at++] << s->bits;
        s->bits += 8;
    }
    value = s->held & ((UINT32_C(1) << need) - 1);
    s->held >>= need;
    s->bits  -= need;
    return (int)value;
}

/* One symbol, or -1 for a code that is none or a stream that ended. */
static int symbol_of(stream *s, const huffman *h)
{
    int code = 0, first = 0, index = 0, len, bit, count;

    for (len = 1; len <= MAXBITS; len++) {
        bit = taken(s, 1);
        if (bit < 0)
            return -1;
        code |= bit;
        count = h->count[len];
        if (code - count < first)
            return h->symbol[index + (code - first)];
        index += count;
        first += count;
        first <<= 1;
        code  <<= 1;
    }
    return -1;
}

/* Builds a code from the length of each symbol's. 0 when the lengths make a
 * whole code, a number above it when some codes are not used, and one under
 * it when there are more codes than their lengths can hold. */
static int built(huffman *h, const uint8_t *length, int n)
{
    uint16_t offset[MAXBITS + 1];
    int symbol, len, left = 1;

    for (len = 0; len <= MAXBITS; len++)
        h->count[len] = 0;
    for (symbol = 0; symbol < n; symbol++)
        h->count[length[symbol]]++;
    if (h->count[0] == n)
        return 0;
    for (len = 1; len <= MAXBITS; len++) {
        left <<= 1;
        left -= h->count[len];
        if (left < 0)
            return left;
    }
    offset[1] = 0;
    for (len = 1; len < MAXBITS; len++)
        offset[len + 1] = (uint16_t)(offset[len] + h->count[len]);
    for (symbol = 0; symbol < n; symbol++)
        if (length[symbol])
            h->symbol[offset[length[symbol]]++] = (uint16_t)symbol;
    return left;
}

/* The body of a block: literals, and lengths with the distance back to
 * copy from. */
static int packed(stream *s, const huffman *lencode, const huffman *distcode)
{
    static const uint16_t lens[29] = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                                       35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
    static const uint16_t lext[29] = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                                       3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
    static const uint16_t dists[30] = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385,
                                        513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 };
    static const uint16_t dext[30] = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7,
                                       8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 };
    int symbol, more;
    size_t len, dist;

    for (;;) {
        symbol = symbol_of(s, lencode);
        if (symbol < 0)
            return IMGPIX_E_IMAGE;
        if (symbol < 256) {
            if (s->out_at == s->out_len)
                return IMGPIX_E_IMAGE;
            if (!s->measuring)
                s->out[s->out_at] = (uint8_t)symbol;
            s->out_at++;
            continue;
        }
        if (symbol == 256)
            return IMGPIX_OK;
        symbol -= 257;
        if (symbol >= 29)
            return IMGPIX_E_IMAGE;
        more = taken(s, lext[symbol]);
        if (more < 0)
            return IMGPIX_E_IMAGE;
        len = (size_t)lens[symbol] + (size_t)more;
        symbol = symbol_of(s, distcode);
        if (symbol < 0 || symbol >= 30)
            return IMGPIX_E_IMAGE;
        more = taken(s, dext[symbol]);
        if (more < 0)
            return IMGPIX_E_IMAGE;
        dist = (size_t)dists[symbol] + (size_t)more;
        if (dist > s->out_at || len > s->out_len - s->out_at)
            return IMGPIX_E_IMAGE;
        if (s->measuring) {
            s->out_at += len;
            continue;
        }
        /* A byte at a time: what is copied may be what was just written. */
        for (; len; len--, s->out_at++)
            s->out[s->out_at] = s->out[s->out_at - dist];
    }
}

static int stored(stream *s)
{
    size_t len;

    s->held = 0;
    s->bits = 0;
    if (s->in_len - s->in_at < 4)
        return IMGPIX_E_IMAGE;
    len = (size_t)s->in[s->in_at] | ((size_t)s->in[s->in_at + 1] << 8);
    if (s->in[s->in_at + 2] != (uint8_t)~s->in[s->in_at] || s->in[s->in_at + 3] != (uint8_t)~s->in[s->in_at + 1])
        return IMGPIX_E_IMAGE;
    s->in_at += 4;
    if (len > s->in_len - s->in_at || len > s->out_len - s->out_at)
        return IMGPIX_E_IMAGE;
    if (len && !s->measuring)
        memcpy(s->out + s->out_at, s->in + s->in_at, len);
    s->in_at  += len;
    s->out_at += len;
    return IMGPIX_OK;
}

static int fixed(stream *s)
{
    huffman lencode, distcode;
    uint8_t length[FIXLCODES];
    int symbol;

    for (symbol = 0; symbol < 144; symbol++)
        length[symbol] = 8;
    for (; symbol < 256; symbol++)
        length[symbol] = 9;
    for (; symbol < 280; symbol++)
        length[symbol] = 7;
    for (; symbol < FIXLCODES; symbol++)
        length[symbol] = 8;
    (void)built(&lencode, length, FIXLCODES);
    for (symbol = 0; symbol < MAXDCODES; symbol++)
        length[symbol] = 5;
    (void)built(&distcode, length, MAXDCODES);
    return packed(s, &lencode, &distcode);
}

static int dynamic(stream *s)
{
    static const uint8_t order[19] = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };
    huffman lencode, distcode;
    uint8_t length[MAXLCODES + MAXDCODES];
    int nlen, ndist, ncode, index, symbol, repeat, value, left;

    nlen  = taken(s, 5);
    ndist = taken(s, 5);
    ncode = taken(s, 4);
    if (nlen < 0 || ndist < 0 || ncode < 0)
        return IMGPIX_E_IMAGE;
    nlen  += 257;
    ndist += 1;
    ncode += 4;
    if (nlen > MAXLCODES || ndist > MAXDCODES)
        return IMGPIX_E_IMAGE;

    /* The lengths of the codes that the lengths themselves are written in. */
    for (index = 0; index < 19; index++)
        length[index] = 0;
    for (index = 0; index < ncode; index++) {
        value = taken(s, 3);
        if (value < 0)
            return IMGPIX_E_IMAGE;
        length[order[index]] = (uint8_t)value;
    }
    if (built(&lencode, length, 19) != 0)
        return IMGPIX_E_IMAGE;

    index = 0;
    while (index < nlen + ndist) {
        symbol = symbol_of(s, &lencode);
        if (symbol < 0)
            return IMGPIX_E_IMAGE;
        if (symbol < 16) {
            length[index++] = (uint8_t)symbol;
            continue;
        }
        value = 0;
        if (symbol == 16) {
            if (!index)
                return IMGPIX_E_IMAGE;
            value  = length[index - 1];
            repeat = taken(s, 2);
            repeat = repeat < 0 ? -1 : repeat + 3;
        } else if (symbol == 17) {
            repeat = taken(s, 3);
            repeat = repeat < 0 ? -1 : repeat + 3;
        } else {
            repeat = taken(s, 7);
            repeat = repeat < 0 ? -1 : repeat + 11;
        }
        if (repeat < 0 || index + repeat > nlen + ndist)
            return IMGPIX_E_IMAGE;
        while (repeat--)
            length[index++] = (uint8_t)value;
    }
    /* A block with no way to say that it has ended is not one. */
    if (!length[256])
        return IMGPIX_E_IMAGE;
    /* A code may be short of whole only when it is one code long. */
    left = built(&lencode, length, nlen);
    if (left && (left < 0 || nlen != lencode.count[0] + lencode.count[1]))
        return IMGPIX_E_IMAGE;
    left = built(&distcode, length + nlen, ndist);
    if (left && (left < 0 || ndist != distcode.count[0] + distcode.count[1]))
        return IMGPIX_E_IMAGE;
    return packed(s, &lencode, &distcode);
}

/* A stream from its wrapper to the end of its last block, into the room s
 * has, or into none where s only measures. The caller has seen that the six
 * bytes of the shortest stream there is are there. */
static int unpacked(stream *s)
{
    const uint8_t *in = s->in;
    int last, type, code;

    /* The wrapper: this method, a window no wider than there is, its own
     * two bytes a multiple of 31, and no dictionary agreed beforehand. */
    if ((in[0] & 0x0F) != 8 || (in[0] >> 4) > 7 || (((uint32_t)in[0] << 8) | in[1]) % 31 != 0 || (in[1] & 0x20))
        return IMGPIX_E_IMAGE;
    s->in_at = 2;
    do {
        last = taken(s, 1);
        type = taken(s, 2);
        if (last < 0 || type < 0)
            code = IMGPIX_E_IMAGE;
        else
            code = type == 0 ? stored(s) : type == 1 ? fixed(s) : type == 2 ? dynamic(s) : IMGPIX_E_IMAGE;
    } while (code == IMGPIX_OK && !last);
    return code;
}

int imgpix_inflate_length(const uint8_t *in, size_t in_len, size_t most, size_t *out_len)
{
    stream s;

    if (!in || !out_len || in_len < 6)
        return IMGPIX_E_IMAGE;
    memset(&s, 0, sizeof s);
    s.in        = in;
    s.in_len    = in_len;
    s.out_len   = most;
    s.measuring = 1;
    /* The four bytes of its check have to be there as well. Whether they
     * are the check of what it holds is for the reading to say. */
    if (unpacked(&s) != IMGPIX_OK || s.in_len - s.in_at < 4)
        return IMGPIX_E_IMAGE;
    *out_len = s.out_at;
    return IMGPIX_OK;
}

int imgpix_inflate(const uint8_t *in, size_t in_len, uint8_t *out, size_t out_len)
{
    stream s;
    uint32_t low = 1, high = 0, check;
    size_t at, piece;
    int last;

    if (!in || (!out && out_len) || in_len < 6)
        return IMGPIX_E_IMAGE;
    memset(&s, 0, sizeof s);
    s.in      = in;
    s.in_len  = in_len;
    s.out     = out;
    s.out_len = out_len;
    if (unpacked(&s) != IMGPIX_OK || s.out_at != out_len)
        return IMGPIX_E_IMAGE;

    /* The check of what came out, which follows on the next whole byte. */
    if (s.in_len - s.in_at < 4)
        return IMGPIX_E_IMAGE;
    for (at = 0; at < out_len; at += piece) {
        piece = out_len - at < 5552 ? out_len - at : 5552;
        for (last = 0; last < (int)piece; last++) {
            low  += out[at + (size_t)last];
            high += low;
        }
        low  %= 65521;
        high %= 65521;
    }
    check = ((uint32_t)in[s.in_at] << 24) | ((uint32_t)in[s.in_at + 1] << 16)
          | ((uint32_t)in[s.in_at + 2] << 8) | (uint32_t)in[s.in_at + 3];
    return check == ((high << 16) | low) ? IMGPIX_OK : IMGPIX_E_IMAGE;
}
