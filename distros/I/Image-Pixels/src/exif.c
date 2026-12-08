#include "imgpix/exif.h"

#include "imgpix/imgpix.h"

#include <string.h>

/* An Exif block read for the few things exif.h names (the Exif standard,
 * CIPA DC-008, and the TIFF it is made of).
 *
 * The size reader of image.c reads one of these things, how a picture is
 * turned, a byte at a time as a file goes by, and holds nothing. Here the
 * block is held whole and is read wherever its entries point. The two do
 * not share a line, and they must agree: for the first directory this reads
 * the entries that one reads, in the order it reads them, and gives the
 * same answer for the one tag they both know. t/33-meta-agree.t holds them
 * to that over every file the size reader is held to. */

/* The block, from its byte order mark, and how far into the caller's bytes
 * that is: six where the six bytes of a JPEG are still before it. */
typedef struct {
    const uint8_t *b;
    size_t         len;
    uint32_t       base;
    int            big;
} block;

static uint32_t u16(const block *t, const uint8_t *p)
{
    return t->big ? ((uint32_t)p[0] << 8) | p[1] : ((uint32_t)p[1] << 8) | p[0];
}

static uint32_t u32(const block *t, const uint8_t *p)
{
    return t->big ? ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]
                  : ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0];
}

/* The header: which way round its numbers are, the number 42, and where
 * the first directory is. 0 where the bytes do not begin as a block does. */
static int opened(block *t, const uint8_t *bytes, size_t len, uint32_t *first)
{
    t->base = 0;
    if (len >= 6 && memcmp(bytes, "Exif\0", 6) == 0) {
        bytes  += 6;
        len    -= 6;
        t->base = 6;
    }
    if (len < 8)
        return 0;
    if (bytes[0] == 'I' && bytes[1] == 'I')
        t->big = 0;
    else if (bytes[0] == 'M' && bytes[1] == 'M')
        t->big = 1;
    else
        return 0;
    /* Nothing in a block says where anything is in more than 32 bits, so
     * what lies past them is no part of it.
     # uncoverable branch true */
    if (len > UINT32_C(0xFFFFFFF0))
        len = UINT32_C(0xFFFFFFF0); /* # uncoverable statement */
    t->b   = bytes;
    t->len = len;
    if (u16(t, bytes + 2) != 42)
        return 0;
    *first = u32(t, bytes + 4);
    return 1;
}

/* The entries of the directory at at that are there to be read, and where
 * the first of them is. A directory lies after the header. Its count is not
 * held to the room that is left: the entries are read in order, each of
 * twelve bytes, for as long as a whole one is there, and no further than
 * the count. */
static uint32_t entries(const block *t, uint32_t at, const uint8_t **first)
{
    uint32_t count;
    size_t room;

    if (at < 8 || at > t->len - 2)
        return 0;
    count  = u16(t, t->b + at);
    room   = (t->len - at - 2) / 12;
    *first = t->b + at + 2;
    return count < room ? count : (uint32_t)room;
}

/* Where the value of an entry is, which is so many things of size bytes
 * each: in the entry itself when it is four bytes or fewer, and otherwise
 * where the entry says. NULL where that is not all inside the block. */
static const uint8_t *value_of(const block *t, const uint8_t *entry, uint32_t size)
{
    uint64_t bytes = (uint64_t)u32(t, entry + 4) * size;
    uint32_t at;

    if (bytes <= 4)
        return entry + 8;
    at = u32(t, entry + 8);
    if (at > t->len || bytes > t->len - at)
        return NULL;
    return t->b + at;
}

/* ---- one entry, read as the kind of thing its tag is -------------------------- */

enum {
    TEXT,      /* letters, up to their first zero byte, and at least one */
    PAIR,      /* one number over another, with something under it */
    THREE,     /* three such pairs */
    NUMBER,    /* a number of 16 bits or of 32, and not nought */
    SPEED,     /* a number of 16 bits, the first where there are more, or one of 32 */
    TURN,      /* a number of 16 bits from 1 to 8 */
    UNIT,      /* a number of 16 bits from 1 to 3 */
    WHERE,     /* a number of 32 bits that says where a directory is */
    LETTER,    /* letters, of which the first is kept */
    SIDE       /* a byte that is 0 or 1, kept as one more than it is */
};

#define SHORT    3
#define LONG     4
#define RATIONAL 5

static void taken(const block *t, const uint8_t *entry, int how, uint32_t *to)
{
    const uint8_t *value;
    uint32_t type = u16(t, entry + 2), count = u32(t, entry + 4), n, i;

    switch (how) {
    case TEXT:
    case LETTER:
        value = type == 2 && count ? value_of(t, entry, 1) : NULL;
        if (!value)
            break;
        if (how == LETTER) {
            to[0] = value[0];
            break;
        }
        for (n = 0; n < count && value[n]; n++)
            ;
        if (n) {
            to[0] = (uint32_t)(value - t->b) + t->base;
            to[1] = n;
        }
        break;

    case PAIR:
    case THREE:
        n     = how == PAIR ? 1 : 3;
        value = type == RATIONAL && count == n ? value_of(t, entry, 8) : NULL;
        if (!value)
            break;
        for (i = 0; i < n && u32(t, value + 8 * i + 4); i++)
            ;
        if (i < n)
            break;
        for (i = 0; i < 2 * n; i++)
            to[i] = u32(t, value + 4 * i);
        break;

    case NUMBER:
        if (count == 1)
            to[0] = type == SHORT ? u16(t, entry + 8) : type == LONG ? u32(t, entry + 8) : 0;
        break;

    case SPEED:
        value = type == SHORT && count ? value_of(t, entry, 2) : NULL;
        if (value)
            to[0] = u16(t, value);
        else if (type == LONG && count == 1)
            to[0] = u32(t, entry + 8);
        break;

    case TURN:
    case UNIT:
        n = u16(t, entry + 8);
        if (type == SHORT && count == 1 && n >= 1 && n <= (how == TURN ? 8u : 3u))
            to[0] = n;
        break;

    case WHERE:
        if (type == LONG && count == 1)
            to[0] = u32(t, entry + 8);
        break;

    default:
        if (type == 1 && count == 1 && entry[8] <= 1)
            to[0] = (uint32_t)entry[8] + 1;
        break;
    }
}

/* ---- the three directories ---------------------------------------------------- */

/* What is read into: what exif.h gives, and what is needed on the way to
 * it. All of it is numbers of 32 bits, so that a tag can say which of them
 * is its own by counting. */
typedef struct {
    imgpix_exif e;
    uint32_t    camera, place;
    uint32_t    north, east;
    uint32_t    sea;
} reading;

#define AT(member) ((uint16_t)(offsetof(reading, member) / sizeof(uint32_t)))

typedef struct {
    uint16_t tag;
    uint16_t how;
    uint16_t at;
} field;

static const field first_fields[] = {
    { 0x010E, TEXT, AT(e.description) },  { 0x010F, TEXT, AT(e.make) },         { 0x0110, TEXT, AT(e.model) },
    { 0x0112, TURN, AT(e.orientation) },  { 0x011A, PAIR, AT(e.x_resolution) }, { 0x011B, PAIR, AT(e.y_resolution) },
    { 0x0128, UNIT, AT(e.resolution_unit) }, { 0x0131, TEXT, AT(e.software) },  { 0x0132, TEXT, AT(e.date) },
    { 0x013B, TEXT, AT(e.artist) },       { 0x8298, TEXT, AT(e.copyright) },    { 0x8769, WHERE, AT(camera) },
    { 0x8825, WHERE, AT(place) }
};

static const field camera_fields[] = {
    { 0x829A, PAIR, AT(e.exposure_time) }, { 0x829D, PAIR, AT(e.f_number) },       { 0x8827, SPEED, AT(e.iso) },
    { 0x9003, TEXT, AT(e.date_original) }, { 0x9004, TEXT, AT(e.date_digitized) }, { 0x920A, PAIR, AT(e.focal_length) },
    { 0xA002, NUMBER, AT(e.pixel_width) }, { 0xA003, NUMBER, AT(e.pixel_height) }, { 0xA434, TEXT, AT(e.lens) }
};

static const field place_fields[] = {
    { 0x0001, LETTER, AT(north) }, { 0x0002, THREE, AT(e.latitude) }, { 0x0003, LETTER, AT(east) },
    { 0x0004, THREE, AT(e.longitude) }, { 0x0005, SIDE, AT(sea) },    { 0x0006, PAIR, AT(e.altitude) }
};

/* One directory: each entry that is there to be read, in its order. The
 * first entry with a tag is the one that tag has, whether or not anything
 * could be read from it, and a later one with the same tag is not looked
 * at. */
static void directory(const block *t, uint32_t at, const field *fields, uint32_t known, reading *r)
{
    const uint8_t *entry = NULL;
    uint32_t left = entries(t, at, &entry), met = 0, tag, i;

    for (; left; left--, entry += 12) {
        tag = u16(t, entry);
        for (i = 0; i < known && fields[i].tag != tag; i++)
            ;
        if (i == known || ((met >> i) & 1))
            continue;
        met |= UINT32_C(1) << i;
        taken(t, entry, fields[i].how, (uint32_t *)(void *)r + fields[i].at);
    }
}

/* Whether three pairs are a place on the earth: no more degrees than most,
 * no more than sixty minutes or seconds, and nothing after the last degree
 * there is. One that was not read has nothing under its first number. */
static int placed(const uint32_t *three, uint32_t most)
{
    if (!three[1])
        return 0;
    if ((uint64_t)three[0] > (uint64_t)most * three[1] || (uint64_t)three[2] > (uint64_t)60 * three[3]
        || (uint64_t)three[4] > (uint64_t)60 * three[5])
        return 0;
    return (uint64_t)three[0] < (uint64_t)most * three[1] || (!three[2] && !three[4]);
}

int imgpix_exif_read(const uint8_t *bytes, size_t len, imgpix_exif *out)
{
    block t;
    reading r;
    uint32_t first = 0;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    if (!bytes)
        return IMGPIX_E_ARGUMENT;
    if (!opened(&t, bytes, len, &first))
        return IMGPIX_E_IMAGE;
    memset(&r, 0, sizeof r);
    directory(&t, first, first_fields, sizeof first_fields / sizeof *first_fields, &r);
    directory(&t, r.camera, camera_fields, sizeof camera_fields / sizeof *camera_fields, &r);
    directory(&t, r.place, place_fields, sizeof place_fields / sizeof *place_fields, &r);

    /* A place is three pairs and which way they are counted, and without
     * either it is no place. A height is above the sea unless it says it
     * is below. */
    if ((r.north != 'N' && r.north != 'S') || !placed(r.e.latitude, 90))
        memset(r.e.latitude, 0, sizeof r.e.latitude);
    else
        r.e.south = r.north == 'S';
    if ((r.east != 'E' && r.east != 'W') || !placed(r.e.longitude, 180))
        memset(r.e.longitude, 0, sizeof r.e.longitude);
    else
        r.e.west = r.east == 'W';
    r.e.below = r.e.altitude[1] && r.sea == 2;
    *out = r.e;
    return IMGPIX_OK;
}

int imgpix_exif_turn(uint8_t *bytes, size_t len, uint32_t turned, int *found)
{
    const uint8_t *entry = NULL;
    block t;
    uint32_t first = 0, left;
    size_t at;

    if (found)
        *found = 0;
    if (!bytes || !found || turned < 1 || turned > 8)
        return IMGPIX_E_ARGUMENT;
    if (!opened(&t, bytes, len, &first))
        return IMGPIX_E_IMAGE;
    /* The first entry that has the tag, as the reading has it. Where that
     * one is not a single number of 16 bits, nothing that could be written
     * into it would be read. */
    for (left = entries(&t, first, &entry); left && u16(&t, entry) != 0x0112; left--, entry += 12)
        ;
    if (!left || u16(&t, entry + 2) != SHORT || u32(&t, entry + 4) != 1)
        return IMGPIX_OK;
    at = (size_t)(entry - t.b) + t.base + 8;
    bytes[at]     = (uint8_t)(t.big ? 0 : turned);
    bytes[at + 1] = (uint8_t)(t.big ? turned : 0);
    *found = 1;
    return IMGPIX_OK;
}
