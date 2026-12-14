#include "vidfrm/meta.h"

#include <string.h>

static void box(vidfrm_bytes *out, const char *name, size_t length)
{
    vidfrm_bytes_32(out, (uint32_t)length);
    vidfrm_bytes_put(out, name, 4);
}

/* Up to sixteen bytes of nought. */
static void noughts(vidfrm_bytes *out, size_t count)
{
    static const uint8_t none[16] = { 0 };

    vidfrm_bytes_put(out, none, count);
}

static void put64(vidfrm_bytes *out, uint64_t number)
{
    vidfrm_bytes_32(out, (uint32_t)(number >> 32));
    vidfrm_bytes_32(out, (uint32_t)number);
}

/* ---- the list in udta ---------------------------------------------------------- */

size_t vidfrm_chpl_length(const vidfrm_item *const *chapters, size_t count)
{
    size_t n, length = 8 + 9;

    for (n = 0; n < count; n++)
        length += 9 + chapters[n]->len;
    return count ? length : 0;
}

/* A start in units of 100 nanoseconds: whole seconds first, and then what
 * is left of a second, so that no product passes 64 bits. A start past
 * what 64 bits hold is the last that they do. */
static uint64_t in_100ns(uint64_t ticks, uint32_t timescale)
{
    const uint64_t each = 10000000;
    uint64_t seconds = ticks / timescale, left = ticks % timescale;

    if (seconds > (UINT64_MAX - each) / each)
        return UINT64_MAX;
    return seconds * each + left * each / timescale;
}

void vidfrm_chpl_build(vidfrm_bytes *out, const vidfrm_item *const *chapters, size_t count,
                       const uint64_t *starts, uint32_t timescale)
{
    size_t n;

    if (!count)
        return;
    box(out, "chpl", vidfrm_chpl_length(chapters, count));
    vidfrm_bytes_32(out, 0x01000000);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_put(out, &(uint8_t){ (uint8_t)count }, 1);
    for (n = 0; n < count; n++) {
        put64(out, in_100ns(starts[n], timescale));
        vidfrm_bytes_put(out, &(uint8_t){ (uint8_t)chapters[n]->len }, 1);
        vidfrm_bytes_put(out, chapters[n]->bytes, chapters[n]->len);
    }
}

/* ---- the track of titles -------------------------------------------------------- */

void vidfrm_tref_build(vidfrm_bytes *out, uint32_t track)
{
    box(out, "tref", VIDFRM_TREF_LENGTH);
    box(out, "chap", 12);
    vidfrm_bytes_32(out, track);
}

/* What follows a title in its sample: a box that says the title is UTF-8. */
static const uint8_t encoded[12] = { 0, 0, 0, 12, 'e', 'n', 'c', 'd', 0, 0, 1, 0 };

size_t vidfrm_chapter_text_length(const vidfrm_item *const *chapters, size_t count)
{
    size_t n, length = 8;

    for (n = 0; n < count; n++)
        length += 2 + chapters[n]->len + sizeof encoded;
    return count ? length : 0;
}

void vidfrm_chapter_text_build(vidfrm_bytes *out, const vidfrm_item *const *chapters, size_t count)
{
    size_t n;

    if (!count)
        return;
    box(out, "mdat", vidfrm_chapter_text_length(chapters, count));
    for (n = 0; n < count; n++) {
        vidfrm_bytes_16(out, (uint32_t)chapters[n]->len);
        vidfrm_bytes_put(out, chapters[n]->bytes, chapters[n]->len);
        vidfrm_bytes_put(out, encoded, sizeof encoded);
    }
}

/* How its one kind of sample is described: text, with the look a title
 * has no use for, and a table of one font with no name. */
static const uint8_t text_entry[] = {
    0, 0, 0, 0, 0, 0,           /* reserved */
    0, 1,                       /* the one data reference */
    0, 0, 0, 1,                 /* how it is shown */
    0, 0,                       /* justified */
    0, 0, 0, 0,                 /* the colour behind it */
    0, 0, 0, 0, 0, 0, 0, 0,     /* the box it is shown in */
    0, 0, 0, 0,                 /* the run a style is for */
    0, 1,                       /* font */
    0, 0,                       /* face and size */
    0, 0, 0, 0,                 /* colour */
    0, 0, 0, 13, 'f', 't', 'a', 'b', 0, 1, 0, 1, 0
};

#define TEXT_STSD (16 + 8 + sizeof text_entry)
#define TEXT_GMHD 76
#define TEXT_DINF 36
#define TEXT_HDLR 33

size_t vidfrm_chapter_track_length(size_t count, const vidfrm_chapter_track *how)
{
    size_t more = how->wide ? 12 : 0;
    size_t stbl = 8 + TEXT_STSD + (16 + 8 * count) + 28 + (20 + 4 * count) + (how->wide_place ? 24 : 20);
    size_t minf = 8 + TEXT_GMHD + TEXT_DINF + stbl;
    size_t mdia = 8 + 32 + more + TEXT_HDLR + minf;

    return count ? 8 + 92 + more + mdia : 0;
}

static void sized(vidfrm_bytes *out, const vidfrm_chapter_track *how, uint64_t number)
{
    if (how->wide)
        vidfrm_bytes_32(out, (uint32_t)(number >> 32));
    vidfrm_bytes_32(out, (uint32_t)number);
}

static void times(vidfrm_bytes *out, const vidfrm_chapter_track *how, uint32_t flags)
{
    vidfrm_bytes_32(out, (how->wide ? 0x01000000u : 0) | flags);
    sized(out, how, how->made);
    sized(out, how, how->changed);
}

static void unit_matrix(vidfrm_bytes *out)
{
    static const uint32_t unit[9] = { 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 };
    int i;

    for (i = 0; i < 9; i++)
        vidfrm_bytes_32(out, unit[i]);
}

void vidfrm_chapter_track_build(vidfrm_bytes *out, const vidfrm_item *const *chapters, size_t count,
                                const vidfrm_chapter_track *how)
{
    size_t more = how->wide ? 12 : 0, n;
    size_t stbl = 8 + TEXT_STSD + (16 + 8 * count) + 28 + (20 + 4 * count) + (how->wide_place ? 24 : 20);
    size_t minf = 8 + TEXT_GMHD + TEXT_DINF + stbl;
    size_t mdia = 8 + 32 + more + TEXT_HDLR + minf;

    if (!count)
        return;
    box(out, "trak", 8 + 92 + more + mdia);
    box(out, "tkhd", 92 + more);
    times(out, how, 2);                         /* in the movie, and not enabled */
    vidfrm_bytes_32(out, how->track);
    noughts(out, 4);
    sized(out, how, how->movie_duration);
    noughts(out, 16);
    unit_matrix(out);
    noughts(out, 8);                            /* no width and no height */
    box(out, "mdia", mdia);
    box(out, "mdhd", 32 + more);
    times(out, how, 0);
    vidfrm_bytes_32(out, how->timescale);
    sized(out, how, how->duration);
    vidfrm_bytes_16(out, 0x55C4);               /* und */
    vidfrm_bytes_16(out, 0);
    box(out, "hdlr", TEXT_HDLR);
    noughts(out, 8);
    vidfrm_bytes_put(out, "text", 4);
    noughts(out, 13);
    box(out, "minf", minf);
    box(out, "gmhd", TEXT_GMHD);
    box(out, "gmin", 24);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_16(out, 0x40);
    vidfrm_bytes_16(out, 0x8000);
    vidfrm_bytes_16(out, 0x8000);
    vidfrm_bytes_16(out, 0x8000);
    vidfrm_bytes_32(out, 0);
    box(out, "text", 44);
    unit_matrix(out);
    box(out, "dinf", TEXT_DINF);
    box(out, "dref", 28);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, 1);
    box(out, "url ", 12);
    vidfrm_bytes_32(out, 1);                    /* the titles are in this file */
    box(out, "stbl", stbl);
    box(out, "stsd", TEXT_STSD);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, 1);
    box(out, "text", 8 + sizeof text_entry);
    vidfrm_bytes_put(out, text_entry, sizeof text_entry);
    /* A title lasts until the next begins, and the last to the end. */
    box(out, "stts", 16 + 8 * count);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, (uint32_t)count);
    for (n = 0; n < count; n++) {
        vidfrm_bytes_32(out, 1);
        vidfrm_bytes_32(out, (uint32_t)((n + 1 < count ? how->starts[n + 1] : how->duration) - how->starts[n]));
    }
    box(out, "stsc", 28);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, 1);
    vidfrm_bytes_32(out, 1);
    vidfrm_bytes_32(out, (uint32_t)count);      /* every title is in the one chunk */
    vidfrm_bytes_32(out, 1);
    box(out, "stsz", 20 + 4 * count);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, (uint32_t)count);
    for (n = 0; n < count; n++)
        vidfrm_bytes_32(out, (uint32_t)(2 + chapters[n]->len + sizeof encoded));
    if (how->wide_place) {
        box(out, "co64", 24);
        vidfrm_bytes_32(out, 0);
        vidfrm_bytes_32(out, 1);
        put64(out, how->text_at);
    } else {
        box(out, "stco", 20);
        vidfrm_bytes_32(out, 0);
        vidfrm_bytes_32(out, 1);
        vidfrm_bytes_32(out, (uint32_t)how->text_at);
    }
}
