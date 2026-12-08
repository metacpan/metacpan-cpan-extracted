#include "imgpix/meta.h"

#include "imgpix/encode.h"
#include "imgpix/image.h"
#include "imgpix/imgpix.h"
#include "imgpix/pixels.h"
#include "imgpix/wipe.h"

#include <string.h>

/* What a file says beside its pixels, found in each of the kinds of file.
 *
 * The decoders are not asked. Each of them stops where its pixels end and
 * refuses a file for faults that are nothing to what is looked for here, so
 * each kind is walked again, from its beginning to its end, by a walker
 * that reads nothing but where one part of the file stops and the next
 * begins. A walk asks for no memory but for what it keeps.
 *
 * A part that is not sound is passed over and the walk goes on. Where the
 * file itself stops making sense the walk stops, and what was found before
 * that is what there is. The one thing that is said aloud is that there was
 * no memory. */

static uint32_t be16(const uint8_t *p)
{
    return ((uint32_t)p[0] << 8) | p[1];
}

static uint32_t be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

static uint32_t le32(const uint8_t *p)
{
    return ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0];
}

/* A walk in progress: what it has found, how many bytes it has unpacked so
 * far, and how many pieces of text there is room for. */
typedef struct {
    imgpix_meta *m;
    size_t       unpacked;
    size_t       room;
} walk;

/* ---- what is kept ---------------------------------------------------------- */

/* n bytes kept as a block of their own. No bytes are nothing to keep, and
 * then what was there is left as it was: not there. */
static int kept(uint8_t **to, size_t *to_len, const uint8_t *from, size_t n)
{
    uint8_t *block;

    if (!n)
        return IMGPIX_OK;
    block = (uint8_t *)imgpix_malloc(n);
    if (!block)
        return IMGPIX_E_MEMORY;
    memcpy(block, from, n);
    *to     = block;
    *to_len = n;
    return IMGPIX_OK;
}

/* An Exif block, where none was found before it. A PNG and a WebP keep one
 * as it is, from its byte order mark. A JPEG puts six bytes before it, and
 * there are writers that carry those six into the other two kinds as well,
 * so they are taken off wherever they are met. */
static int exif_kept(walk *w, const uint8_t *from, size_t n)
{
    if (w->m->exif)
        return IMGPIX_OK;
    if (n >= 6 && memcmp(from, "Exif\0", 6) == 0) {
        from += 6;
        n    -= 6;
    }
    return kept(&w->m->exif, &w->m->exif_len, from, n);
}

/* Room for one more piece of text, whose four parts are of these lengths:
 * one block for all four, end to end, with the parts of the piece pointing
 * into it. The caller fills them. made is NULL, and nothing was asked for,
 * where the file has had all the pieces that are kept from one file.
 *
 * The list of pieces grows as bytes.c grows bytes: a new block, a copy, and
 * the old one wiped and given back. Every piece of it that is not yet used
 * is noughts, so that the whole of it is noughts when it is wiped up to
 * the pieces that are. */
static int text_new(walk *w, size_t keyword_len, size_t text_len, size_t language_len, size_t translated_len,
                    imgpix_text **made)
{
    imgpix_meta *m = w->m;
    imgpix_text *grown, *t;
    uint8_t *block;
    size_t room;

    *made = NULL;
    if (m->texts == IMGPIX_META_TEXTS)
        return IMGPIX_OK;
    if (m->texts == w->room) {
        room  = w->room ? w->room * 2 : 8;
        grown = (imgpix_text *)imgpix_malloc(room * sizeof *grown);
        if (!grown)
            return IMGPIX_E_MEMORY;
        memset(grown, 0, room * sizeof *grown);
        if (m->text) {
            memcpy(grown, m->text, m->texts * sizeof *grown);
            imgpix_wipe(m->text, m->texts * sizeof *grown);
            imgpix_free(m->text);
        }
        m->text = grown;
        w->room = room;
    }
    /* A keyword is never no bytes at all, so neither is the block. */
    block = (uint8_t *)imgpix_malloc(keyword_len + text_len + language_len + translated_len);
    if (!block)
        return IMGPIX_E_MEMORY;
    t = &m->text[m->texts++];
    t->keyword        = block;
    t->keyword_len    = keyword_len;
    t->text           = block + keyword_len;
    t->text_len       = text_len;
    t->language       = language_len ? t->text + text_len : NULL;
    t->language_len   = language_len;
    t->translated     = translated_len ? t->text + text_len + language_len : NULL;
    t->translated_len = translated_len;
    *made = t;
    return IMGPIX_OK;
}

/* A piece of text whose letters nothing names: a comment, kept as it is
 * stored and filed under the word a PNG has for one. */
static int comment_new(walk *w, size_t len, imgpix_text **made)
{
    int code = text_new(w, 7, len, 0, 0, made);

    if (*made)
        memcpy((*made)->keyword, "Comment", 7);
    return code;
}

/* A piece of text that is Latin-1, as the two older text chunks of a PNG
 * are, kept as UTF-8: a byte under 128 is itself, and one above is two. */
static int latin_new(walk *w, const uint8_t *keyword, size_t keyword_len, const uint8_t *text, size_t text_len)
{
    imgpix_text *t;
    uint8_t *to;
    size_t i, high = 0;
    int code;

    /* It is twice as long at the most, and a size holds twice any text
     * that there was room to be handed.
     # uncoverable branch true */
    if (text_len > SIZE_MAX / 2)
        return IMGPIX_OK; /* # uncoverable statement */
    for (i = 0; i < text_len; i++)
        high += text[i] >> 7;
    code = text_new(w, keyword_len, text_len + high, 0, 0, &t);
    if (!t)
        return code;
    memcpy(t->keyword, keyword, keyword_len);
    to = t->text;
    for (i = 0; i < text_len; i++) {
        if (text[i] < 0x80) {
            *to++ = text[i];
        } else {
            *to++ = (uint8_t)(0xC0 | (text[i] >> 6));
            *to++ = (uint8_t)(0x80 | (text[i] & 0x3F));
        }
    }
    return IMGPIX_OK;
}

/* A stream unpacked into a block of exactly what it holds. It is measured
 * first, with no memory asked for, and passed over where it is no stream or
 * holds more than this file may still unpack. got says whether there is
 * anything: a stream that is sound and holds nothing gives no block and is
 * there all the same. */
static int unpacked(walk *w, const uint8_t *in, size_t in_len, uint8_t **out, size_t *out_len, int *got)
{
    uint8_t *block = NULL;
    size_t holds = 0;

    *out     = NULL;
    *out_len = 0;
    *got     = 0;
    if (imgpix_inflate_length(in, in_len, IMGPIX_META_UNPACKED - w->unpacked, &holds) != IMGPIX_OK)
        return IMGPIX_OK;
    if (holds) {
        block = (uint8_t *)imgpix_malloc(holds);
        if (!block)
            return IMGPIX_E_MEMORY;
    }
    if (imgpix_inflate(in, in_len, block, holds) != IMGPIX_OK) {
        if (block) {
            imgpix_wipe(block, holds);
            imgpix_free(block);
        }
        return IMGPIX_OK;
    }
    w->unpacked += holds;
    *out     = block;
    *out_len = holds;
    *got     = 1;
    return IMGPIX_OK;
}

static void given_back(uint8_t *block, size_t len)
{
    if (!block)
        return;
    imgpix_wipe(block, len);
    imgpix_free(block);
}

/* ---- a PNG ----------------------------------------------------------------- */

/* How long the keyword is that a chunk of text begins with: 1 to 79 bytes
 * and then a zero byte. 0 where it begins with none. */
static size_t keyword_of(const uint8_t *data, size_t n)
{
    size_t i;

    for (i = 0; i < n && i < 80; i++)
        if (!data[i])
            return i;
    return 0;
}

/* How many bytes there are before the next zero byte, or n where there is
 * none in the n that are there. */
static size_t until_zero(const uint8_t *data, size_t n)
{
    const uint8_t *zero = (const uint8_t *)memchr(data, 0, n);

    return zero ? (size_t)(zero - data) : n;
}

/* The profile: a name, a zero byte, how it is packed, and the stream. The
 * name is nothing to anyone and is not kept. */
static int png_profile(walk *w, const uint8_t *data, size_t n)
{
    size_t name = keyword_of(data, n);
    int code, got;

    if (w->m->icc || !name || n - name < 2 || data[name + 1] != 0)
        return IMGPIX_OK;
    code = unpacked(w, data + name + 2, n - name - 2, &w->m->icc, &w->m->icc_len, &got);
    return code;
}

/* tEXt: a keyword, a zero byte and the text. zTXt: a keyword, a zero byte,
 * how it is packed, and the text as a stream. Both are Latin-1. */
static int png_latin(walk *w, const uint8_t *data, size_t n, int packed)
{
    size_t keyword = keyword_of(data, n);
    uint8_t *block;
    size_t holds;
    int code, got;

    if (!keyword)
        return IMGPIX_OK;
    if (!packed)
        return latin_new(w, data, keyword, data + keyword + 1, n - keyword - 1);
    if (n - keyword < 2 || data[keyword + 1] != 0)
        return IMGPIX_OK;
    code = unpacked(w, data + keyword + 2, n - keyword - 2, &block, &holds, &got);
    if (got)
        code = latin_new(w, data, keyword, block, holds);
    given_back(block, holds);
    return code;
}

/* iTXt: a keyword, a zero byte, whether the text is packed and how, a
 * language and a zero byte, the keyword translated and a zero byte, and
 * the text, which is UTF-8. One whose keyword is the one XMP is kept under
 * is the packet, and is no piece of text. */
static int png_text(walk *w, const uint8_t *data, size_t n)
{
    static const char packet[] = "XML:com.adobe.xmp";
    const uint8_t *language, *translated, *text;
    imgpix_text *t;
    uint8_t *block = NULL;
    size_t keyword = keyword_of(data, n), at, language_len, translated_len, text_len, holds = 0;
    int code = IMGPIX_OK, got = 1, is_packet;

    if (!keyword || n - keyword < 3 || data[keyword + 1] > 1 || (data[keyword + 1] && data[keyword + 2]))
        return IMGPIX_OK;
    at           = keyword + 3;
    language     = data + at;
    language_len = until_zero(language, n - at);
    if (language_len == n - at)
        return IMGPIX_OK;
    at            += language_len + 1;
    translated     = data + at;
    translated_len = until_zero(translated, n - at);
    if (translated_len == n - at)
        return IMGPIX_OK;
    at      += translated_len + 1;
    text     = data + at;
    text_len = n - at;

    is_packet = keyword == sizeof packet - 1 && memcmp(data, packet, keyword) == 0;
    if (is_packet && w->m->xmp)
        return IMGPIX_OK;
    if (data[keyword + 1]) {
        code = unpacked(w, text, text_len, &block, &holds, &got);
        text     = block;
        text_len = holds;
    }
    if (got && is_packet) {
        code = kept(&w->m->xmp, &w->m->xmp_len, text, text_len);
    } else if (got) {
        code = text_new(w, keyword, text_len, language_len, translated_len, &t);
        if (t) {
            memcpy(t->keyword, data, keyword);
            if (text_len)
                memcpy(t->text, text, text_len);
            if (language_len)
                memcpy(t->language, language, language_len);
            if (translated_len)
                memcpy(t->translated, translated, translated_len);
        }
    }
    given_back(block, holds);
    return code;
}

/* Chunk by chunk from the eighth byte to the chunk that ends the file. A
 * chunk that is kept is first held to the check at its end, which the
 * decoder holds no chunk to: a wrong pixel is seen and wrong words are
 * believed. */
static int png_meta(walk *w, const uint8_t *bytes, size_t len)
{
    const uint8_t *name, *data;
    size_t at = 8;
    uint32_t chunk;
    int code = IMGPIX_OK, which;

    while (code == IMGPIX_OK && len - at >= 12) {
        chunk = be32(bytes + at);
        if (chunk > len - at - 12)
            break;
        name = bytes + at + 4;
        data = name + 4;
        if (memcmp(name, "IEND", 4) == 0)
            break;
        which = memcmp(name, "eXIf", 4) == 0 ? 1 : memcmp(name, "iCCP", 4) == 0 ? 2 : memcmp(name, "tEXt", 4) == 0 ? 3
              : memcmp(name, "zTXt", 4) == 0 ? 4 : memcmp(name, "iTXt", 4) == 0 ? 5 : 0;
        if (which && imgpix_crc32(0, name, 4 + (size_t)chunk) == be32(data + chunk)) {
            switch (which) {
            case 1:  code = exif_kept(w, data, chunk);        break;
            case 2:  code = png_profile(w, data, chunk);      break;
            case 3:  code = png_latin(w, data, chunk, 0);     break;
            case 4:  code = png_latin(w, data, chunk, 1);     break;
            default: code = png_text(w, data, chunk);         break;
            }
        }
        at += 12 + (size_t)chunk;
    }
    return code;
}

/* ---- a JPEG ---------------------------------------------------------------- */

/* The pieces a profile is cut into, since no segment holds more than 64
 * KiB: each says which piece it is and how many there are. */
typedef struct {
    const uint8_t *at[255];
    size_t         len[255];
    unsigned       count, found;
    int            unsound;
} pieces;

static void piece_met(pieces *p, const uint8_t *data, size_t n)
{
    unsigned which = data[12], count = data[13];

    /* Every piece says the same count, each is one of that many, and none
     * comes twice. Anything else and there is no telling what the profile
     * was. */
    if (!count || which < 1 || which > count || (p->count && p->count != count) || p->at[which - 1]) {
        p->unsound = 1;
        return;
    }
    p->count          = count;
    p->at[which - 1]  = data + 14;
    p->len[which - 1] = n - 14;
    p->found++;
}

static int pieces_joined(const pieces *p, imgpix_meta *m)
{
    uint8_t *block;
    size_t total = 0, at = 0;
    unsigned i;

    if (p->unsound || !p->count || p->found != p->count)
        return IMGPIX_OK;
    for (i = 0; i < p->count; i++)
        total += p->len[i];
    if (!total)
        return IMGPIX_OK;
    block = (uint8_t *)imgpix_malloc(total);
    if (!block)
        return IMGPIX_E_MEMORY;
    for (i = 0; i < p->count; i++) {
        if (p->len[i])
            memcpy(block + at, p->at[i], p->len[i]);
        at += p->len[i];
    }
    m->icc     = block;
    m->icc_len = total;
    return IMGPIX_OK;
}

/* Segment by segment, found as the decoder finds them, and on through the
 * picture itself to the marker that ends the file, since a comment may come
 * after the picture. Nothing in the picture's own bytes can be taken for a
 * segment: a byte of all ones in them is followed by a zero.
 *
 * The first segment that says it is Exif is the Exif block, even when it
 * holds nothing more than that, which is the rule the size reader of
 * image.c has. */
static int jpeg_meta(walk *w, const uint8_t *bytes, size_t len)
{
    static const char packet[] = "http://ns.adobe.com/xap/1.0/";
    const uint8_t *data;
    imgpix_text *t;
    pieces profile;
    size_t at = 2, seg_len, n;
    int code = IMGPIX_OK, marker, exif_met = 0;

    memset(&profile, 0, sizeof profile);
    while (code == IMGPIX_OK) {
        while (at < len && !(bytes[at] == 0xFF && at + 1 < len && bytes[at + 1] != 0 && bytes[at + 1] != 0xFF))
            at++;
        if (len - at < 2)
            break;
        marker = bytes[at + 1];
        at += 2;
        if (marker == 0xD9)
            break;
        if (marker == 0xD8 || (marker >= 0xD0 && marker <= 0xD7) || marker == 0x01)
            continue;
        if (len - at < 2)
            break;
        seg_len = be16(bytes + at);
        if (seg_len < 2 || seg_len > len - at)
            break;
        data = bytes + at + 2;
        n    = seg_len - 2;
        if (marker == 0xE1 && n >= 6 && memcmp(data, "Exif\0", 6) == 0) {
            if (!exif_met)
                code = kept(&w->m->exif, &w->m->exif_len, data + 6, n - 6);
            exif_met = 1;
        } else if (marker == 0xE1 && n >= sizeof packet && memcmp(data, packet, sizeof packet) == 0) {
            if (!w->m->xmp)
                code = kept(&w->m->xmp, &w->m->xmp_len, data + sizeof packet, n - sizeof packet);
        } else if (marker == 0xE2 && n >= 14 && memcmp(data, "ICC_PROFILE", 12) == 0) {
            piece_met(&profile, data, n);
        } else if (marker == 0xFE) {
            code = comment_new(w, n, &t);
            if (t && n)
                memcpy(t->text, data, n);
        }
        at += seg_len;
    }
    if (code == IMGPIX_OK)
        code = pieces_joined(&profile, w->m);
    return code;
}

/* ---- a GIF ----------------------------------------------------------------- */

/* Where the run of blocks that begins at at stops: each a count and that
 * many bytes, and a count of nought to end them. end is the byte after the
 * nought. 0 where the file stops first. */
static int blocks_end(const uint8_t *bytes, size_t len, size_t at, size_t *end)
{
    while (at < len && bytes[at]) {
        if (len - at < (size_t)bytes[at] + 1)
            return 0;
        at += (size_t)bytes[at] + 1;
    }
    if (at >= len)
        return 0;
    *end = at + 1;
    return 1;
}

/* How many bytes a run of blocks holds, with their counts taken out, and
 * those bytes put end to end. */
static size_t blocks_hold(const uint8_t *blocks)
{
    size_t holds = 0;

    for (; *blocks; blocks += (size_t)*blocks + 1)
        holds += *blocks;
    return holds;
}

static void blocks_put(const uint8_t *blocks, uint8_t *to)
{
    for (; *blocks; to += *blocks, blocks += (size_t)*blocks + 1)
        memcpy(to, blocks + 1, *blocks);
}

/* An extension that some program has made its own, which begins with a
 * block of eleven bytes that name the program. Two are known. A profile is
 * in blocks as everything else in a GIF is. A packet of XMP is not: it is
 * put in whole, as it is, and after it come 258 bytes made so that a reader
 * counting blocks through the packet lands among them wherever it comes
 * from, and is led by them to the nought that ends the run. So the packet
 * is what lies between the eleven bytes and those 258, and one that is not
 * followed by exactly those is no packet. */
static int gif_application(walk *w, const uint8_t *blocks, size_t n)
{
    const uint8_t *trail;
    uint8_t *block;
    size_t holds;
    int i;

    if (memcmp(blocks + 1, "XMP DataXMP", 11) == 0) {
        if (w->m->xmp || n - 12 < 258)
            return IMGPIX_OK;
        trail = blocks + n - 258;
        if (trail[0] != 1 || trail[256] != 0)
            return IMGPIX_OK;
        for (i = 0; i < 255; i++)
            if (trail[1 + i] != 255 - i)
                return IMGPIX_OK;
        return kept(&w->m->xmp, &w->m->xmp_len, blocks + 12, n - 12 - 258);
    }
    if (memcmp(blocks + 1, "ICCRGBG1012", 11) == 0) {
        holds = blocks_hold(blocks + 12);
        if (w->m->icc || !holds)
            return IMGPIX_OK;
        block = (uint8_t *)imgpix_malloc(holds);
        if (!block)
            return IMGPIX_E_MEMORY;
        blocks_put(blocks + 12, block);
        w->m->icc     = block;
        w->m->icc_len = holds;
    }
    return IMGPIX_OK;
}

/* Block by block from the screen's table of colours to the byte that ends
 * the file: every picture is stepped over by the lengths of its blocks, and
 * every extension is looked at, wherever it lies. */
static int gif_meta(walk *w, const uint8_t *bytes, size_t len)
{
    imgpix_text *t;
    size_t at = 13, end = 0, table;
    int code = IMGPIX_OK;

    if (len < 13)
        return IMGPIX_OK;
    if (bytes[10] & 0x80)
        at += (size_t)3 * ((size_t)2 << (bytes[10] & 7));
    while (code == IMGPIX_OK && at < len) {
        if (bytes[at] == 0x2C) {
            if (len - at < 10)
                break;
            table = bytes[at + 9] & 0x80 ? (size_t)3 * ((size_t)2 << (bytes[at + 9] & 7)) : 0;
            at += 10;
            /* Its own table of colours, where it has one, and the byte that
             * says how its pixels are packed. */
            if (len - at < table + 1 || !blocks_end(bytes, len, at + table + 1, &end))
                break;
        } else if (bytes[at] == 0x21) {
            if (len - at < 2 || !blocks_end(bytes, len, at + 2, &end))
                break;
            if (bytes[at + 1] == 0xFE) {
                code = comment_new(w, blocks_hold(bytes + at + 2), &t);
                if (t)
                    blocks_put(bytes + at + 2, t->text);
            } else if (bytes[at + 1] == 0xFF && bytes[at + 2] == 11) {
                code = gif_application(w, bytes + at + 2, end - at - 2);
            }
        } else {
            break;
        }
        at = end;
    }
    return code;
}

/* ---- a WebP ---------------------------------------------------------------- */

/* Chunk by chunk through a file of the long form, which is the form that
 * has any of this, to the end the file gives for itself and past the
 * picture, where the decoder stops: a profile comes before a picture, and
 * the other two after it. The bits at the head of the file that say which
 * of them are there are not asked. What is there is there. */
static int webp_meta(walk *w, const uint8_t *bytes, size_t len)
{
    const uint8_t *name, *data;
    size_t at = 12, left, n;
    uint32_t riff = le32(bytes + 4);
    int code = IMGPIX_OK;

    left = riff < 4 ? 0 : (size_t)riff - 4;
    if (left > len - 12)
        left = len - 12;
    if (left < 8 || memcmp(bytes + 12, "VP8X", 4) != 0)
        return IMGPIX_OK;
    while (code == IMGPIX_OK && left >= 8) {
        n = le32(bytes + at + 4);
        if (n > left - 8)
            break;
        name = bytes + at;
        data = name + 8;
        if (memcmp(name, "ICCP", 4) == 0) {
            if (!w->m->icc)
                code = kept(&w->m->icc, &w->m->icc_len, data, n);
        } else if (memcmp(name, "EXIF", 4) == 0) {
            code = exif_kept(w, data, n);
        } else if (memcmp(name, "XMP ", 4) == 0) {
            if (!w->m->xmp)
                code = kept(&w->m->xmp, &w->m->xmp_len, data, n);
        }
        /* A chunk of an odd length has a byte after it that is no part of
         * it. */
        if ((n & 1) && n < left - 8)
            n++;
        at   += 8 + n;
        left -= 8 + n;
    }
    return code;
}

/* ---- what a kind of file can hold -------------------------------------------- */

/* A profile begins with how long it is, and says which colours it is of at
 * its sixteenth byte and that it is a profile at its thirty-sixth. */
static int profile_unfit(const uint8_t *icc, size_t len)
{
    if (len < 128 || be32(icc) != len || memcmp(icc + 36, "acsp", 4) != 0)
        return IMGPIX_UNFIT_PROFILE;
    return memcmp(icc + 16, "RGB ", 4) == 0 ? IMGPIX_FITS : IMGPIX_UNFIT_COLOUR;
}

/* A keyword as the PNG specification allows one. */
static int keyword_fits(const uint8_t *keyword, size_t len)
{
    size_t i;

    if (len < 1 || len > 79 || keyword[0] == ' ' || keyword[len - 1] == ' ')
        return 0;
    for (i = 0; i < len; i++)
        if (keyword[i] < 32 || (keyword[i] > 126 && keyword[i] < 161) || (keyword[i] == ' ' && keyword[i + 1] == ' '))
            return 0;
    return 1;
}

static int is_comment(const imgpix_text *t)
{
    return t->keyword_len == 7 && memcmp(t->keyword, "Comment", 7) == 0;
}

/* Whether bytes are UTF-8 as RFC 3629 has it: no byte that begins nothing,
 * none left without what follows it, nothing spelt longer than it need be,
 * and no half of a pair. ascii is told whether every byte was under 128. */
static int is_utf8(const uint8_t *p, size_t len, int *ascii)
{
    size_t i = 0, more;
    uint32_t c, least;

    *ascii = 1;
    while (i < len) {
        c = p[i++];
        if (c < 0x80)
            continue;
        *ascii = 0;
        if (c >= 0xC2 && c <= 0xDF) {
            more  = 1;
            least = 0x80;
            c    &= 0x1F;
        } else if (c >= 0xE0 && c <= 0xEF) {
            more  = 2;
            least = 0x800;
            c    &= 0x0F;
        } else if (c >= 0xF0 && c <= 0xF4) {
            more  = 3;
            least = 0x10000;
            c    &= 0x07;
        } else {
            return 0;
        }
        if (len - i < more)
            return 0;
        for (; more; more--, i++) {
            if ((p[i] & 0xC0) != 0x80)
                return 0;
            c = (c << 6) | (p[i] & 0x3F);
        }
        if (c < least || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF))
            return 0;
    }
    return 1;
}

int imgpix_text_latin(const imgpix_text *t)
{
    int ascii;

    if (t->language_len || t->translated_len)
        return 0;
    return !is_utf8(t->text, t->text_len, &ascii) || ascii;
}

static int text_fit(int format, const imgpix_text *t)
{
    switch (format) {
    case IMGPIX_IMAGE_PNG:
        if (!keyword_fits(t->keyword, t->keyword_len))
            return IMGPIX_UNFIT_KEYWORD;
        if ((t->text_len && memchr(t->text, 0, t->text_len)) || (t->language_len && memchr(t->language, 0, t->language_len))
            || (t->translated_len && memchr(t->translated, 0, t->translated_len)))
            return IMGPIX_UNFIT_ZERO;
        return IMGPIX_FITS;
    case IMGPIX_IMAGE_JPEG:
        if (!is_comment(t))
            return IMGPIX_UNFIT_KEYWORD;
        return t->text_len > IMGPIX_JPEG_COMMENT_MOST ? IMGPIX_UNFIT_LONG : IMGPIX_FITS;
    case IMGPIX_IMAGE_GIF:
        return is_comment(t) ? IMGPIX_FITS : IMGPIX_UNFIT_KEYWORD;
    default:
        return IMGPIX_UNFIT_KIND;
    }
}

int imgpix_meta_fit(int format, const imgpix_meta *m, int what, size_t entry)
{
    int png = format == IMGPIX_IMAGE_PNG, jpeg = format == IMGPIX_IMAGE_JPEG, gif = format == IMGPIX_IMAGE_GIF,
        webp = format == IMGPIX_IMAGE_WEBP;

    if (!m)
        return IMGPIX_FITS;
    switch (what) {
    case IMGPIX_META_EXIF:
        if (!m->exif_len)
            return IMGPIX_FITS;
        if (!png && !jpeg && !webp)
            return IMGPIX_UNFIT_KIND;
        return jpeg && m->exif_len > IMGPIX_JPEG_EXIF_MOST ? IMGPIX_UNFIT_LONG : IMGPIX_FITS;
    case IMGPIX_META_ICC:
        if (!m->icc_len)
            return IMGPIX_FITS;
        if (!png && !jpeg && !gif && !webp)
            return IMGPIX_UNFIT_KIND;
        if (jpeg && m->icc_len > IMGPIX_JPEG_ICC_MOST)
            return IMGPIX_UNFIT_LONG;
        return profile_unfit(m->icc, m->icc_len);
    case IMGPIX_META_XMP:
        if (!m->xmp_len)
            return IMGPIX_FITS;
        if (!png && !jpeg && !gif && !webp)
            return IMGPIX_UNFIT_KIND;
        if (jpeg && m->xmp_len > IMGPIX_JPEG_XMP_MOST)
            return IMGPIX_UNFIT_LONG;
        return (png || gif) && memchr(m->xmp, 0, m->xmp_len) ? IMGPIX_UNFIT_ZERO : IMGPIX_FITS;
    default:
        return entry < m->texts ? text_fit(format, &m->text[entry]) : IMGPIX_FITS;
    }
}

int imgpix_meta_unfit(int format, const imgpix_meta *m, int *what, size_t *entry)
{
    size_t i, texts = m ? m->texts : 0;
    int which, reason = IMGPIX_FITS;

    for (which = IMGPIX_META_EXIF; which <= IMGPIX_META_XMP && reason == IMGPIX_FITS; which++)
        reason = imgpix_meta_fit(format, m, which, 0);
    which--;
    for (i = 0; i < texts && reason == IMGPIX_FITS; i++) {
        which  = IMGPIX_META_TEXT;
        reason = imgpix_meta_fit(format, m, which, i);
    }
    if (reason != IMGPIX_FITS && what)
        *what = which;
    if (reason != IMGPIX_FITS && entry)
        *entry = which == IMGPIX_META_TEXT ? i - 1 : 0;
    return reason;
}

int imgpix_meta_coloured(int format, const imgpix_meta *m)
{
    return m && m->icc_len && imgpix_meta_fit(format, m, IMGPIX_META_ICC, 0) == IMGPIX_FITS;
}

/* ---- all five --------------------------------------------------------------- */

void imgpix_meta_free(imgpix_meta *m)
{
    imgpix_text *t;
    size_t i;

    if (!m)
        return;
    given_back(m->exif, m->exif_len);
    given_back(m->icc, m->icc_len);
    given_back(m->xmp, m->xmp_len);
    for (i = 0; i < m->texts; i++) {
        t = &m->text[i];
        given_back(t->keyword, t->keyword_len + t->text_len + t->language_len + t->translated_len);
    }
    if (m->text) {
        imgpix_wipe(m->text, m->texts * sizeof *m->text);
        imgpix_free(m->text);
    }
    memset(m, 0, sizeof *m);
}

int imgpix_meta_read(const uint8_t *bytes, size_t len, imgpix_meta *out)
{
    walk w;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    if (!bytes)
        return IMGPIX_E_ARGUMENT;
    memset(&w, 0, sizeof w);
    w.m = out;
    switch (imgpix_pixels_format(bytes, len)) {
    case IMGPIX_IMAGE_PNG:  code = png_meta(&w, bytes, len);  break;
    case IMGPIX_IMAGE_JPEG: code = jpeg_meta(&w, bytes, len); break;
    case IMGPIX_IMAGE_GIF:  code = gif_meta(&w, bytes, len);  break;
    case IMGPIX_IMAGE_WEBP: code = webp_meta(&w, bytes, len); break;
    /* A BMP has nowhere to say any of it. */
    case IMGPIX_IMAGE_BMP:  code = IMGPIX_OK;                 break;
    default:                code = IMGPIX_E_IMAGE;            break;
    }
    if (code != IMGPIX_OK)
        imgpix_meta_free(out);
    return code;
}

int imgpix_meta_file(const char *path, imgpix_meta *out)
{
    uint8_t *bytes;
    size_t len;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    if (!path)
        return IMGPIX_E_ARGUMENT;
    code = imgpix_file_whole(path, &bytes, &len);
    if (code != IMGPIX_OK)
        return code;
    code = imgpix_meta_read(bytes, len, out);
    imgpix_file_free(bytes, len);
    return code;
}

int imgpix_pixels_decode_meta(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out, imgpix_meta *meta)
{
    int code, format;

    if (!meta)
        return IMGPIX_E_ARGUMENT;
    memset(meta, 0, sizeof *meta);
    code = imgpix_pixels_decode(bytes, len, most, out);
    if (code != IMGPIX_OK)
        return code;
    /* The bytes were a picture, so they are of a kind, and all that can
     * be wrong now is that there is no memory. The pixels go back then,
     * and what kind of file it was is still said. */
    code = imgpix_meta_read(bytes, len, meta);
    if (code != IMGPIX_OK) {
        format = out->format;
        imgpix_pixels_free(out);
        out->format = format;
    }
    return code;
}

int imgpix_pixels_file_meta(const char *path, uint64_t most, imgpix_pixels *out, imgpix_meta *meta)
{
    uint8_t *bytes;
    size_t len;
    int code;

    if (!out || !meta)
        return IMGPIX_E_ARGUMENT;
    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    out->format = IMGPIX_IMAGE_UNKNOWN;
    memset(meta, 0, sizeof *meta);
    if (!path)
        return IMGPIX_E_ARGUMENT;
    code = imgpix_file_whole(path, &bytes, &len);
    if (code != IMGPIX_OK)
        return code;
    code = imgpix_pixels_decode_meta(bytes, len, most, out, meta);
    imgpix_file_free(bytes, len);
    return code;
}
