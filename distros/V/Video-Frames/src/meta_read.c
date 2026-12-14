#include "vidfrm/meta.h"
#include "vidfrm/boxes.h"
#include "vidfrm/read.h"
#include "vidfrm/tables.h"

#include <errno.h>
#include <string.h>

/* The most items a file is read for. */
#define ITEMS_READ_MOST 65536u

/* Text that was made here, and is not the file's own bytes. */
typedef struct made {
    struct made *next;
} made;

struct vidfrm_meta {
    uint8_t *moov;          /* a copy of what moov holds, this handle's own */
    size_t moov_len;
    vidfrm_item *items;     /* NULL while they are being counted */
    size_t count;
    made *texts;
    uint8_t *xmp;           /* a packet from the top of the file, read whole */
    size_t xmp_len;
    struct titled *chapters;    /* of a track of chapters, read whole */
    size_t chapter_count;
    uint32_t chapter_scale;     /* its ticks a second */
    uint8_t *chapter_text;      /* its samples, one after another */
    uint32_t video_scale;       /* the video's ticks a second */
    uint32_t video_step;        /* and the ticks of a frame, where they are all the same */
    int short_of_memory;
};

/* A chapter of a track: where it begins in the track's ticks, and where
 * its title lies among the samples that were read. */
struct titled {
    uint64_t start;
    size_t at, len;
};

/* The most chapters, and the most samples a track of them may have. */
#define CHAPTERS_READ_MOST 4096u

/* ---- items as they are found ---------------------------------------------------
 *
 * A file is walked twice. The first walk counts, and changes nothing. The
 * second fills the room the count asked for. */

static int filling(const vidfrm_meta *m)
{
    return m->items != NULL;
}

/* Whether a tag of this name has been found already: what is said in the
 * file's own list is not said again from an older form. */
static int said(const vidfrm_meta *m, const char *name)
{
    size_t n;

    for (n = 0; filling(m) && n < m->count; n++)
        if (m->items[n].kind == VIDFRM_ITEM_TAG && strcmp(m->items[n].name, name) == 0)
            return 1;
    return 0;
}

static void found(vidfrm_meta *m, const vidfrm_item *item)
{
    if (m->count >= ITEMS_READ_MOST)
        return;
    if (item->from != VIDFRM_FROM_LIST && item->kind == VIDFRM_ITEM_TAG && said(m, item->name))
        return;
    if (filling(m))
        m->items[m->count] = *item;
    m->count++;
}

/* Room for text that is made here, kept until the handle is closed. NULL
 * while counting, and where there is no memory. */
static uint8_t *room_for(vidfrm_meta *m, size_t len)
{
    made *text;

    if (!filling(m))
        return NULL;
    text = vidfrm_take(sizeof *text + len + 1);
    if (!text) {
        m->short_of_memory = 1;
        return NULL;
    }
    text->next = m->texts;
    m->texts   = text;
    return (uint8_t *)(text + 1);
}

/* A name of the file's made a string where it lies, in this handle's own
 * copy: moved back one byte over the four bytes before it, which have
 * been read and are not read again, with a nought put after it. NULL for
 * a name of no bytes, of more than 255, or with a nought inside it. */
static const char *name_made(const vidfrm_meta *m, const uint8_t *at, size_t len)
{
    uint8_t *mine = (uint8_t *)(m->moov + (at - m->moov));

    if (len < 1 || len > VIDFRM_NAME_MOST || memchr(at, 0, len))
        return NULL;
    if (!filling(m))
        return "";
    memmove(mine - 1, mine, len);
    mine[len - 1] = 0;
    return (const char *)(mine - 1);
}

/* Text of a stranger's, as an item's value: as far as its first nought,
 * TEXT where that is UTF-8 and BYTES where it is not. */
static void text_given(vidfrm_item *item, const uint8_t *at, size_t len)
{
    const uint8_t *end = memchr(at, 0, len);

    item->bytes = at;
    item->len   = end ? (size_t)(end - at) : len;
    item->type  = vidfrm_text_held(item->bytes, item->len) ? VIDFRM_TYPE_TEXT : VIDFRM_TYPE_BYTES;
}

/* The same from UTF-16, turned in room of the handle's. Answers 0 where
 * there was no room. */
static int utf16_given(vidfrm_meta *m, vidfrm_item *item, const uint8_t *at, size_t len, int little)
{
    size_t turned = vidfrm_text_from_utf16(at, len, little, NULL);
    uint8_t *to = room_for(m, turned);

    item->type  = VIDFRM_TYPE_TEXT;
    item->len   = turned;
    item->bytes = to;
    if (to)
        vidfrm_text_from_utf16(at, len, little, to);
    return to != NULL || !filling(m);
}

/* ---- the list of tags ------------------------------------------------------------ */

/* The first value of a box of a list: its kind and its bytes. */
static int value_of(vidfrm_span in, unsigned skip, uint32_t *type, vidfrm_span *bytes)
{
    vidfrm_span data;

    if (!vidfrm_box_child(in, "data", skip, &data) || data.len < 8)
        return 0;
    *type      = vidfrm_be32(data.at) & 0x00FFFFFFu;
    bytes->at  = data.at + 8;
    bytes->len = data.len - 8;
    return 1;
}

/* A whole number of one, two, three, four or eight bytes. */
static int number_of(vidfrm_span bytes, uint64_t *number)
{
    size_t n;

    if (bytes.len < 1 || (bytes.len > 4 && bytes.len != 8))
        return 0;
    *number = 0;
    for (n = 0; n < bytes.len; n++)
        *number = (*number << 8) | bytes.at[n];
    return 1;
}

static void own_found(vidfrm_meta *m, vidfrm_span in)
{
    vidfrm_span mean, name, bytes;
    vidfrm_item item;
    uint32_t type;

    memset(&item, 0, sizeof item);
    item.kind = VIDFRM_ITEM_OWN;
    if (!vidfrm_box_child(in, "mean", 0, &mean) || !vidfrm_box_child(in, "name", 0, &name) || mean.len < 4 || name.len < 4
        || !value_of(in, 0, &type, &bytes))
        return;
    item.space = name_made(m, mean.at + 4, mean.len - 4);
    item.name  = name_made(m, name.at + 4, name.len - 4);
    if (!item.space || !item.name)
        return;
    if (type == VIDFRM_TYPE_TEXT) {
        text_given(&item, bytes.at, bytes.len);
    } else {
        item.type  = type;
        item.bytes = bytes.at;
        item.len   = bytes.len;
    }
    found(m, &item);
}

/* One box of a list of tags. `code` is its four bytes in the copy. */
static void tag_found(vidfrm_meta *m, const uint8_t *code, vidfrm_span in, uint32_t from)
{
    const vidfrm_tag *tag = vidfrm_tag_coded(code);
    vidfrm_span bytes;
    vidfrm_item item;
    uint32_t type;
    unsigned n;

    memset(&item, 0, sizeof item);
    item.from = from;
    if (tag && tag->form == VIDFRM_FORM_COVER) {
        for (n = 0; value_of(in, n, &type, &bytes); n++) {
            item.kind  = VIDFRM_ITEM_TAG;
            item.name  = tag->name;
            item.type  = type;
            item.bytes = bytes.at;
            item.len   = bytes.len;
            found(m, &item);
        }
        return;
    }
    if (!value_of(in, 0, &type, &bytes))
        return;
    item.kind = VIDFRM_ITEM_TAG;
    item.name = tag ? tag->name : NULL;
    if (tag && tag->form == VIDFRM_FORM_TEXT && type == VIDFRM_TYPE_TEXT) {
        text_given(&item, bytes.at, bytes.len);
    } else if (tag && tag->form == VIDFRM_FORM_TEXT && type == VIDFRM_TYPE_UTF16) {
        if (!utf16_given(m, &item, bytes.at, bytes.len, 0))
            return;
    } else if (tag && tag->form == VIDFRM_FORM_NUMBER && (type == VIDFRM_TYPE_NUMBER || type == VIDFRM_TYPE_UNSIGNED || type == VIDFRM_TYPE_BYTES)
               && number_of(bytes, &item.number)) {
        item.type = VIDFRM_TYPE_NUMBER;
    } else if (tag && tag->form == VIDFRM_FORM_PAIR && (type == VIDFRM_TYPE_BYTES || type == VIDFRM_TYPE_NUMBER) && bytes.len >= 6) {
        item.type   = VIDFRM_TYPE_PAIR;
        item.number = vidfrm_be16(bytes.at + 2);
        item.second = vidfrm_be16(bytes.at + 4);
    } else {
        /* A code in no table, or a value of a kind its tag does not
         * have: given as it is, under its four bytes. */
        item.kind  = VIDFRM_ITEM_CODE;
        item.name  = (const char *)code;
        item.type  = type;
        item.bytes = bytes.at;
        item.len   = bytes.len;
    }
    found(m, &item);
}

static void list_found(vidfrm_meta *m, vidfrm_span ilst)
{
    vidfrm_span whole, inside;
    char name[4];

    while (vidfrm_box_next(&ilst, name, &whole, &inside)) {
        if (memcmp(name, "----", 4) == 0)
            own_found(m, inside);
        else
            tag_found(m, whole.at + 4, inside, VIDFRM_FROM_LIST);
    }
}

/* What a meta box holds past its head. Some writers begin it with four
 * bytes of nought and some do not: it has them where a box named hdlr
 * begins after them, and where none begins without them. */
vidfrm_span vidfrm_meta_inside(vidfrm_span meta)
{
    if (meta.len >= 4 && !(meta.len >= 8 && memcmp(meta.at + 4, "hdlr", 4) == 0)) {
        meta.at  += 4;
        meta.len -= 4;
    }
    return meta;
}

/* Which kind of list a meta box holds, as its hdlr says: four bytes, or
 * noughts where it has none. */
void vidfrm_meta_kind(vidfrm_span inside, char kind[4])
{
    vidfrm_span hdlr;

    memset(kind, 0, 4);
    if (vidfrm_box_child(inside, "hdlr", 0, &hdlr) && hdlr.len >= 12)
        memcpy(kind, hdlr.at + 8, 4);
}

/* The name of key number `number`, from 1, as a string of the handle's
 * own: NULL where there is no such key, or its name is none. */
static const char *key_named(vidfrm_meta *m, vidfrm_span keys, uint32_t number)
{
    vidfrm_span each, inside;
    char space[4];
    uint8_t *name;
    uint32_t n;

    if (keys.len < 8 || !number || number > vidfrm_be32(keys.at + 4))
        return NULL;
    each.at  = keys.at + 8;
    each.len = keys.len - 8;
    /* A key is laid out as a box is: a length, four bytes that say which
     * kind of name follows, and the name. */
    for (n = 1; vidfrm_box_next(&each, space, NULL, &inside); n++) {
        if (n < number)
            continue;
        if (inside.len < 1 || inside.len > VIDFRM_NAME_MOST || memchr(inside.at, 0, inside.len))
            return NULL;
        if (!filling(m))
            return "";
        name = room_for(m, inside.len);
        if (name) {
            memcpy(name, inside.at, inside.len);
            name[inside.len] = 0;
        }
        return (const char *)name;
    }
    return NULL;
}

/* A list of keys: each value is named by the number of its key. */
static void keys_found(vidfrm_meta *m, vidfrm_span keys, vidfrm_span ilst)
{
    vidfrm_span whole, inside, bytes;
    vidfrm_item item;
    char name[4];
    uint32_t type;

    while (vidfrm_box_next(&ilst, name, &whole, &inside)) {
        memset(&item, 0, sizeof item);
        item.kind = VIDFRM_ITEM_KEY;
        if (!value_of(inside, 0, &type, &bytes))
            continue;
        item.name = key_named(m, keys, vidfrm_be32(whole.at + 4));
        if (!item.name)
            continue;
        if (type == VIDFRM_TYPE_TEXT) {
            text_given(&item, bytes.at, bytes.len);
        } else {
            item.type  = type;
            item.bytes = bytes.at;
            item.len   = bytes.len;
        }
        found(m, &item);
    }
}

static void meta_found(vidfrm_meta *m, vidfrm_span meta)
{
    vidfrm_span inside = vidfrm_meta_inside(meta), ilst, keys;
    char kind[4];

    vidfrm_meta_kind(inside, kind);
    if (!vidfrm_box_child(inside, "ilst", 0, &ilst))
        return;
    if (memcmp(kind, "mdta", 4) != 0)
        list_found(m, ilst);
    else if (vidfrm_box_child(inside, "keys", 0, &keys))
        keys_found(m, keys, ilst);
}

/* ---- the older forms ------------------------------------------------------------- */

/* Text in udta itself: runs of a length in two bytes, a language in two
 * and text, of which the first is given. A box that holds a value as a
 * list does is read as one of a list. */
static void udta_text_found(vidfrm_meta *m, const uint8_t *code, vidfrm_span in)
{
    const vidfrm_tag *tag = vidfrm_tag_coded(code);
    vidfrm_item item;
    size_t len;

    if (in.len >= 8 && memcmp(in.at + 4, "data", 4) == 0) {
        tag_found(m, code, in, VIDFRM_FROM_UDTA);
        return;
    }
    if (in.len < 4)
        return;
    len = vidfrm_be16(in.at);
    if (len > in.len - 4)
        return;
    memset(&item, 0, sizeof item);
    item.from = VIDFRM_FROM_UDTA;
    if (len >= 2 && ((in.at[4] == 0xFE && in.at[5] == 0xFF) || (in.at[4] == 0xFF && in.at[5] == 0xFE))) {
        if (!utf16_given(m, &item, in.at + 6, len - 2, in.at[4] == 0xFF))
            return;
    } else {
        text_given(&item, in.at + 4, len);
    }
    if (tag && tag->form == VIDFRM_FORM_TEXT) {
        item.kind = VIDFRM_ITEM_TAG;
        item.name = tag->name;
    } else {
        item.kind = VIDFRM_ITEM_CODE;
        item.name = (const char *)code;
    }
    found(m, &item);
}

/* A 3GPP box: four bytes of nought, a language in two, and text as UTF-8
 * or as UTF-16 behind its mark. The one of the year holds a number. */
static void third_found(vidfrm_meta *m, const char *tag, const uint8_t *code, vidfrm_span in)
{
    vidfrm_item item;

    memset(&item, 0, sizeof item);
    item.kind = tag ? VIDFRM_ITEM_TAG : VIDFRM_ITEM_CODE;
    item.from = VIDFRM_FROM_3GPP;
    item.name = tag ? tag : (const char *)code;
    if (in.len < 6)
        return;
    if (memcmp(code, "yrrc", 4) == 0) {
        uint32_t year = vidfrm_be16(in.at + 4) % 10000;
        uint8_t *text = room_for(m, 4);
        int n;

        if (!text && filling(m))
            return;
        item.type  = VIDFRM_TYPE_TEXT;
        item.len   = 4;
        item.bytes = text;
        for (n = 3; text && n >= 0; n--, year /= 10)
            text[n] = (uint8_t)('0' + year % 10);
    } else if (in.len >= 8 && ((in.at[6] == 0xFE && in.at[7] == 0xFF) || (in.at[6] == 0xFF && in.at[7] == 0xFE))) {
        if (!utf16_given(m, &item, in.at + 8, in.len - 8, in.at[6] == 0xFF))
            return;
    } else {
        text_given(&item, in.at + 6, in.len - 6);
    }
    found(m, &item);
}

/* ---- the header's own fields ------------------------------------------------------ */

int vidfrm_tkhd_rotation(const uint8_t *at, size_t len)
{
    const uint32_t one = 0x10000, less = 0xFFFF0000u;
    size_t matrix = len && at[0] == 1 ? 52 : 40;
    uint32_t a, b, c, d;

    if (len < matrix + 36)
        return -1;
    a = vidfrm_be32(at + matrix);
    b = vidfrm_be32(at + matrix + 4);
    c = vidfrm_be32(at + matrix + 12);
    d = vidfrm_be32(at + matrix + 16);
    if (a == one && b == 0 && c == 0 && d == one)
        return 0;
    if (a == 0 && b == one && c == less && d == 0)
        return 90;
    if (a == less && b == 0 && c == 0 && d == less)
        return 180;
    if (a == 0 && b == less && c == one && d == 0)
        return 270;
    return -1;
}

static void head_found(vidfrm_meta *m, const char *name, uint32_t type, uint64_t number, const uint8_t *bytes, size_t len)
{
    vidfrm_item item;

    memset(&item, 0, sizeof item);
    item.kind   = VIDFRM_ITEM_HEAD;
    item.name   = name;
    item.type   = type;
    item.number = number;
    item.bytes  = bytes;
    item.len    = len;
    found(m, &item);
}

/* The two times of mvhd, each given where it is not nought. */
static void times_found(vidfrm_meta *m, vidfrm_span mvhd)
{
    int wide = mvhd.len && mvhd.at[0] == 1;
    uint64_t made, changed;

    if (mvhd.len < (wide ? 20u : 12u))
        return;
    made    = wide ? vidfrm_be64(mvhd.at + 4) : vidfrm_be32(mvhd.at + 4);
    changed = wide ? vidfrm_be64(mvhd.at + 12) : vidfrm_be32(mvhd.at + 8);
    if (made)
        head_found(m, "made", VIDFRM_TYPE_NUMBER, made, NULL, 0);
    if (changed)
        head_found(m, "changed", VIDFRM_TYPE_NUMBER, changed, NULL, 0);
}

/* The language of a track where it is three letters and says something:
 * und says nothing. The letters are written over the two bytes that
 * packed them and the two after, in this handle's own copy. */
static void language_found(vidfrm_meta *m, vidfrm_span mdhd)
{
    size_t at = mdhd.len && mdhd.at[0] == 1 ? 32 : 20;
    uint8_t letters[3], *mine;
    uint32_t packed;
    int n;

    if (mdhd.len < at + 4)
        return;
    packed = vidfrm_be16(mdhd.at + at);
    for (n = 0; n < 3; n++) {
        letters[n] = (uint8_t)(0x60 + ((packed >> (10 - 5 * n)) & 31));
        if (letters[n] < 'a' || letters[n] > 'z')
            return;
    }
    if (packed & 0x8000 || memcmp(letters, "und", 3) == 0)
        return;
    mine = m->moov + (mdhd.at + at - m->moov);
    if (filling(m))
        memcpy(mine, letters, 3);
    head_found(m, "language", VIDFRM_TYPE_TEXT, 0, mine, 3);
}

/* The name of a track: text ended by a nought, or as a .mov has it, a
 * byte that counts it and then the text. */
static void name_found(vidfrm_meta *m, vidfrm_span hdlr)
{
    vidfrm_item item;
    const uint8_t *at;
    size_t len;

    if (hdlr.len <= 24)
        return;
    at  = hdlr.at + 24;
    len = hdlr.len - 24;
    if (at[0] == len - 1) {
        at++;
        len--;
    }
    memset(&item, 0, sizeof item);
    text_given(&item, at, len);
    if (item.len)
        head_found(m, "track_name", item.type, 0, item.bytes, item.len);
}

/* The fields of the first video track, or of the first track where none
 * is video. */
static void track_found(vidfrm_meta *m, vidfrm_span moov)
{
    vidfrm_span trak, chosen, mdia, hdlr, box;
    unsigned n;
    int rotation, any = 0;

    for (n = 0; vidfrm_box_child(moov, "trak", n, &trak); n++) {
        if (!any++)
            chosen = trak;
        if (vidfrm_box_child(trak, "mdia", 0, &mdia) && vidfrm_box_child(mdia, "hdlr", 0, &hdlr)
            && hdlr.len >= 12 && memcmp(hdlr.at + 8, "vide", 4) == 0) {
            chosen = trak;
            break;
        }
    }
    if (!any)
        return;
    if (vidfrm_box_child(chosen, "mdia", 0, &mdia)) {
        vidfrm_span minf, stbl, stts;

        /* How long a frame lasts, where one entry says it of them all. */
        if (vidfrm_box_child(mdia, "mdhd", 0, &box) && box.len >= (box.at[0] == 1 ? 24u : 16u)
            && vidfrm_box_child(mdia, "minf", 0, &minf) && vidfrm_box_child(minf, "stbl", 0, &stbl)
            && vidfrm_box_child(stbl, "stts", 0, &stts) && stts.len >= 16 && vidfrm_be32(stts.at + 4) == 1) {
            m->video_scale = vidfrm_be32(box.at + (box.at[0] == 1 ? 20 : 12));
            m->video_step  = vidfrm_be32(stts.at + 12);
        }
        if (vidfrm_box_child(mdia, "mdhd", 0, &box))
            language_found(m, box);
        if (vidfrm_box_child(mdia, "hdlr", 0, &box))
            name_found(m, box);
    }
    if (vidfrm_box_child(chosen, "tkhd", 0, &box)) {
        rotation = vidfrm_tkhd_rotation(box.at, box.len);
        if (rotation > 0)
            head_found(m, "rotation", VIDFRM_TYPE_NUMBER, (uint64_t)rotation, NULL, 0);
    }
}

/* ---- XMP ---------------------------------------------------------------------------- */

/* A packet, from a box of its own at the top of the file, or where there
 * is none there, from udta. */
static void xmp_found(vidfrm_meta *m, vidfrm_span moov)
{
    vidfrm_span udta, inside;
    vidfrm_item item;

    memset(&item, 0, sizeof item);
    item.kind  = VIDFRM_ITEM_XMP;
    item.bytes = m->xmp;
    item.len   = m->xmp_len;
    if (!m->xmp) {
        if (!vidfrm_box_child(moov, "udta", 0, &udta) || !vidfrm_box_child(udta, "XMP_", 0, &inside) || !inside.len)
            return;
        item.bytes = inside.at;
        item.len   = inside.len;
    }
    found(m, &item);
}

/* A uuid box at the top of a file: where it is XMP, its packet is read
 * into room of the handle's. A packet too long to be metadata is passed
 * by. */
static int top_uuid(vidfrm_meta *m, int file, const vidfrm_top *box)
{
    uint8_t id[16];
    uint64_t len;

    if (m->xmp || box->length < box->head + 16u + 1)
        return VIDFRM_OK;
    if (vidfrm_read_all(file, box->at + box->head, id, 16) < 0)
        return VIDFRM_E_FILE;
    len = box->length - box->head - 16;
    if (memcmp(id, vidfrm_xmp_id, 16) != 0 || len > VIDFRM_BEFORE_MOST)
        return VIDFRM_OK;
    m->xmp = vidfrm_take((size_t)len);
    if (!m->xmp)
        return VIDFRM_E_MEMORY;
    m->xmp_len = (size_t)len;
    return vidfrm_read_all(file, box->at + box->head + 16, m->xmp, m->xmp_len) < 0 ? VIDFRM_E_FILE : VIDFRM_OK;
}

/* ---- chapters ------------------------------------------------------------------------ */

/* The track that another names as the track of its chapters: its tables
 * and its timescale. Answers 0 where no track names one, or names one
 * that is not there, or names itself. */
static int chapter_track(vidfrm_span moov, vidfrm_tables *t, vidfrm_span *stts, uint32_t *scale)
{
    vidfrm_span trak, box, chap, mdia, minf, stbl;
    uint32_t wanted = 0;
    unsigned n, by = 0;
    size_t at;

    for (n = 0; !wanted && vidfrm_box_child(moov, "trak", n, &trak); n++)
        if (vidfrm_box_child(trak, "tref", 0, &box) && vidfrm_box_child(box, "chap", 0, &chap) && chap.len >= 4) {
            wanted = vidfrm_be32(chap.at);
            by     = n;
        }
    if (!wanted)
        return 0;
    for (n = 0; vidfrm_box_child(moov, "trak", n, &trak); n++) {
        if (n == by || !vidfrm_box_child(trak, "tkhd", 0, &box))
            continue;
        at = box.at[0] == 1 ? 20 : 12;
        if (box.len < at + 4 || vidfrm_be32(box.at + at) != wanted)
            continue;
        if (!vidfrm_box_child(trak, "mdia", 0, &mdia) || !vidfrm_box_child(mdia, "mdhd", 0, &box))
            return 0;
        at = box.at[0] == 1 ? 20 : 12;
        if (box.len < at + 4)
            return 0;
        *scale = vidfrm_be32(box.at + at);
        return *scale && vidfrm_box_child(mdia, "minf", 0, &minf) && vidfrm_box_child(minf, "stbl", 0, &stbl)
            && vidfrm_tables_found(stbl, t) == VIDFRM_OK && vidfrm_box_child(stbl, "stts", 0, stts);
    }
    return 0;
}

/* The titles of a track of chapters, read from the file while it is
 * open: every sample, one after another, into room of the handle's. A
 * track that lies about where its samples are has no chapters. */
static int chapters_read(vidfrm_meta *m, int file, uint64_t length)
{
    vidfrm_span moov, stts;
    vidfrm_tables t;
    uint64_t *places, total = 0, start = 0;
    uint32_t *sizes, scale = 0, n, run = 0, left = 0, runs;
    size_t at = 0;
    int code = VIDFRM_OK;

    moov.at  = m->moov;
    moov.len = m->moov_len;
    memset(&t, 0, sizeof t);
    if (!chapter_track(moov, &t, &stts, &scale) || t.frames > CHAPTERS_READ_MOST
        || vidfrm_tables_measured(&t, length) != VIDFRM_OK)
        return VIDFRM_OK;
    places = vidfrm_take(t.frames * (sizeof *places + sizeof *sizes));
    if (!places)
        return VIDFRM_E_MEMORY;
    sizes = (uint32_t *)(void *)(places + t.frames);
    if (vidfrm_tables_placed(&t, length, places, sizes) != VIDFRM_OK) {
        vidfrm_give(places);
        return VIDFRM_OK;
    }
    for (n = 0; n < t.frames; n++)
        total += sizes[n];
    m->chapters     = vidfrm_take(t.frames * sizeof *m->chapters);
    m->chapter_text = total <= VIDFRM_BEFORE_MOST ? vidfrm_take((size_t)total) : NULL;
    if (!m->chapters || !m->chapter_text) {
        vidfrm_give(places);
        return total <= VIDFRM_BEFORE_MOST ? VIDFRM_E_MEMORY : VIDFRM_OK;
    }
    /* A title lasts as long as the table of times says its sample does. */
    runs = stts.len >= 8 && vidfrm_box_holds(stts, 8, vidfrm_be32(stts.at + 4), 8) ? vidfrm_be32(stts.at + 4) : 0;
    for (n = 0; n < t.frames && code == VIDFRM_OK; n++) {
        uint8_t *sample = m->chapter_text + at;

        if (vidfrm_read_all(file, places[n], sample, sizes[n]) < 0) {
            code = VIDFRM_E_FILE;
            break;
        }
        m->chapters[n].start = start;
        m->chapters[n].at    = at + 2;
        m->chapters[n].len   = sizes[n] >= 2 ? vidfrm_be16(sample) : 0;
        if (m->chapters[n].len > sizes[n] - 2u)
            m->chapters[n].len = sizes[n] >= 2 ? sizes[n] - 2u : 0;
        at += sizes[n];
        while (!left && run < runs) {
            left = vidfrm_be32(stts.at + 8 + 8 * (size_t)run);
            run++;
        }
        if (left) {
            start += vidfrm_be32(stts.at + 8 + 8 * (size_t)(run - 1) + 4);
            left--;
        }
    }
    vidfrm_give(places);
    if (code == VIDFRM_OK) {
        m->chapter_count = t.frames;
        m->chapter_scale = scale;
    }
    return code;
}

/* A title as an item: text, turned where it is behind the mark of UTF-16. */
static void chapter_found(vidfrm_meta *m, const uint8_t *at, size_t len, uint64_t start, uint64_t second)
{
    vidfrm_item item;

    memset(&item, 0, sizeof item);
    item.kind   = VIDFRM_ITEM_CHAPTER;
    item.number = start;
    item.second = second;
    if (len >= 2 && ((at[0] == 0xFE && at[1] == 0xFF) || (at[0] == 0xFF && at[1] == 0xFE))) {
        if (!utf16_given(m, &item, at + 2, len - 2, at[0] == 0xFF))
            return;
    } else {
        text_given(&item, at, len);
    }
    found(m, &item);
}

/* The chapters of a file: those of its track of chapters, and where it
 * has none, those of the list in udta, whose starts are in units of 100
 * nanoseconds. */
static void chapters_found(vidfrm_meta *m, vidfrm_span moov)
{
    vidfrm_span udta, chpl;
    size_t n, at, count;

    for (n = 0; n < m->chapter_count; n++)
        chapter_found(m, m->chapter_text + m->chapters[n].at, m->chapters[n].len, m->chapters[n].start, m->chapter_scale);
    if (m->chapter_count || !vidfrm_box_child(moov, "udta", 0, &udta) || !vidfrm_box_child(udta, "chpl", 0, &chpl))
        return;
    at = chpl.len && chpl.at[0] ? 8 : 4;
    if (chpl.len < at + 1)
        return;
    count = chpl.at[at++];
    for (n = 0; n < count && chpl.len - at >= 9 && chpl.at[at + 8] <= chpl.len - at - 9; n++) {
        chapter_found(m, chpl.at + at + 9, chpl.at[at + 8], vidfrm_be64(chpl.at + at), 10000000);
        at += 9 + chpl.at[at + 8];
    }
}

/* ---- a file ------------------------------------------------------------------------ */

static void moov_walked(vidfrm_meta *m)
{
    vidfrm_span moov, udta, each, whole, inside;
    const char *tag;
    char name[4];
    unsigned n;

    m->count  = 0;
    moov.at   = m->moov;
    moov.len  = m->moov_len;
    /* The file's own lists first, so that what they say is not said
     * again from an older form. */
    for (n = 0; vidfrm_box_child(moov, "udta", n, &udta); n++)
        for (each = udta; vidfrm_box_next(&each, name, NULL, &inside); )
            if (memcmp(name, "meta", 4) == 0)
                meta_found(m, inside);
    for (n = 0; vidfrm_box_child(moov, "meta", n, &inside); n++)
        meta_found(m, inside);
    for (n = 0; vidfrm_box_child(moov, "udta", n, &udta); n++)
        for (each = udta; vidfrm_box_next(&each, name, &whole, &inside); )
            if ((uint8_t)name[0] == 0xA9)
                udta_text_found(m, whole.at + 4, inside);
    for (n = 0; vidfrm_box_child(moov, "udta", n, &udta); n++)
        for (each = udta; vidfrm_box_next(&each, name, &whole, &inside); )
            if (vidfrm_third_named(whole.at + 4, &tag))
                third_found(m, tag, whole.at + 4, inside);
    if (vidfrm_box_child(moov, "mvhd", 0, &inside))
        times_found(m, inside);
    track_found(m, moov);
    xmp_found(m, moov);
    chapters_found(m, moov);
}

static int read_from(vidfrm_meta *m, int file, uint64_t length)
{
    uint64_t place = 0, moov_at = 0, moov_len = 0;
    unsigned n;
    int code;

    /* The boxes at the top, as far as they are boxes. */
    for (n = 0; n < VIDFRM_TOP_MOST && place < length; n++) {
        vidfrm_top box;

        code = vidfrm_top_box(file, length, place, &box);

        if (code == VIDFRM_E_FILE)
            return code;
        if (code != VIDFRM_OK)
            break;
        if (!moov_at && memcmp(box.name, "moov", 4) == 0) {
            moov_at  = place + box.head;
            moov_len = box.length - box.head;
        }
        if (memcmp(box.name, "uuid", 4) == 0) {
            code = top_uuid(m, file, &box);
            if (code != VIDFRM_OK)
                return code;
        }
        place += box.length;
    }
    if (!moov_len || moov_len > (uint64_t)((size_t)-1) / 2)
        return VIDFRM_E_VIDEO;
    m->moov = vidfrm_take((size_t)moov_len);
    if (!m->moov)
        return VIDFRM_E_MEMORY;
    m->moov_len = (size_t)moov_len;
    if (vidfrm_read_all(file, moov_at, m->moov, m->moov_len) < 0)
        return VIDFRM_E_FILE;
    code = chapters_read(m, file, length);
    if (code != VIDFRM_OK)
        return code;
    moov_walked(m);
    /* Room for one more than were counted, so that a file of none has
     * room all the same and the walk that fills knows itself by it. */
    m->items = vidfrm_take((m->count + 1) * sizeof *m->items);
    if (!m->items)
        return VIDFRM_E_MEMORY;
    moov_walked(m);
    return m->short_of_memory ? VIDFRM_E_MEMORY : VIDFRM_OK;
}

static int opened(vidfrm_meta **out, const char *path, vidfrm_reader *reader, int *why)
{
    vidfrm_meta *m;
    uint64_t length = 0;
    int file, code, number;

    if (why)
        *why = 0;
    if (out)
        *out = NULL;
    if (!out || (!reader && (!path || !path[0])))
        return VIDFRM_E_ARGUMENT;
    m = vidfrm_take(sizeof *m);
    if (!m)
        return VIDFRM_E_MEMORY;
    memset(m, 0, sizeof *m);
    errno = 0;
    file  = reader ? vidfrm_reader_file(reader, &length) : vidfrm_read_opened(path, &length);
    code  = file < 0 ? VIDFRM_E_FILE : read_from(m, file, length);
    number = errno;
    if (file >= 0 && !reader)
        vidfrm_read_ended(file);
    if (code != VIDFRM_OK) {
        vidfrm_meta_close(m);
        if (why && code == VIDFRM_E_FILE)
            *why = number;
        return code;
    }
    *out = m;
    return VIDFRM_OK;
}

int vidfrm_meta_open(vidfrm_meta **out, const char *path, int *why)
{
    return opened(out, path, NULL, why);
}

int vidfrm_meta_of(vidfrm_meta **out, vidfrm_reader *reader, int *why)
{
    if (!reader) {
        if (why)
            *why = 0;
        if (out)
            *out = NULL;
        return VIDFRM_E_ARGUMENT;
    }
    return opened(out, NULL, reader, why);
}

size_t vidfrm_meta_count(const vidfrm_meta *meta)
{
    return meta ? meta->count : 0;
}

void vidfrm_meta_video(const vidfrm_meta *meta, uint32_t *scale, uint32_t *step)
{
    *scale = meta ? meta->video_scale : 0;
    *step  = meta ? meta->video_step : 0;
}

int vidfrm_meta_item(const vidfrm_meta *meta, size_t number, vidfrm_item *out)
{
    if (out)
        memset(out, 0, sizeof *out);
    if (!meta || !out || number >= meta->count)
        return VIDFRM_E_ARGUMENT;
    *out = meta->items[number];
    return VIDFRM_OK;
}

void vidfrm_meta_close(vidfrm_meta *meta)
{
    if (!meta)
        return;
    while (meta->texts) {
        made *next = meta->texts->next;

        vidfrm_give(meta->texts);
        meta->texts = next;
    }
    vidfrm_give(meta->items);
    vidfrm_give(meta->chapters);
    vidfrm_give(meta->chapter_text);
    vidfrm_give(meta->xmp);
    vidfrm_give(meta->moov);
    vidfrm_give(meta);
}
