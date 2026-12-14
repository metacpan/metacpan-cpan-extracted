/* Offsets of 64 bits, where the system has two kinds. */
#define _FILE_OFFSET_BITS 64

#include "vidfrm/config.h"
#include "vidfrm/amend.h"
#include "vidfrm/boxes.h"
#include "vidfrm/tables.h"
#include "vidfrm/read.h"
#include "vidfrm/file.h"

#include <errno.h>
#include <string.h>

#ifdef VIDFRM_HAVE_FCHMOD
#  include <sys/types.h>
#  include <sys/stat.h>
#  include <unistd.h>
#endif

/* The rest of a file is copied through a block of this many bytes. */
#define BLOCK 65536u

/* What a box at the top becomes in the new file. */
#define TOP_COPIED 0    /* itself */
#define TOP_MOOV   1    /* the new moov */
#define TOP_XMP    2    /* the new packet, or nothing */
#define TOP_GONE   3    /* nothing: it held the old titles and no other thing */

/* A key of a list of keys as it is to be written: its four bytes and its
 * name, and its value, which is an item's or what the file had. */
typedef struct {
    const uint8_t *space;
    vidfrm_span name;
    const vidfrm_item *item;
    vidfrm_span value;
} keyed;

/* A run of bytes of the old file that held a title of a track of chapters
 * that is not kept, and is written as noughts unless another track has a
 * sample on it. */
typedef struct {
    uint64_t at;
    uint32_t len;
    int shared;
} wiped;

/* The most samples a track of chapters may have for its titles to be
 * wiped. */
#define TITLES_MOST 4096u

typedef struct {
    /* What was asked. */
    const vidfrm_item **ordered;    /* the list in the order of a file */
    const vidfrm_item **some;       /* room to gather a few of them for a builder */
    uint8_t *placed;                /* which of them a list has taken, in this walk */
    size_t count;
    int clear;

    /* The old file. */
    int file;
    uint64_t length;
    vidfrm_top *tops;
    uint64_t *moved;                /* where each box at the top begins in the new file */
    uint8_t *kinds;
    size_t top_count, moov_top;
    uint8_t *moov;                  /* what its moov holds */
    size_t moov_len;

    /* What was found in it. */
    long video;                     /* which trak is the first of video, or under nought */
    const uint8_t *tags_at;         /* the meta that new tags are added to, or NULL */
    const uint8_t *keys_at;         /* the meta that new keys are added to, or NULL */
    const uint8_t *udta_at;         /* the udta that a new meta of tags is added to, or NULL */
    int packet_in_udta;             /* it has XMP in udta */
    int packet_at_top;              /* and in a box of its own */

    /* The new moov: counted in one walk and built in the next. */
    uint8_t *out;                   /* NULL while it is counted */
    size_t room;                    /* how many bytes it was counted to be */
    size_t at;
    keyed *keys;                    /* room for a list of keys */
    uint8_t *block;                 /* what the rest of the file is copied through */
    uint32_t reason;

    /* Chapters. */
    int chapters;                   /* 0 nothing is asked of them, 1 they go, 2 they go and others come */
    const vidfrm_item **titles;     /* those that come, in the order of their starts */
    uint64_t *starts;               /* where each begins, in the ticks of the video */
    size_t title_count;
    vidfrm_chapter_track titled;    /* the track they are written as */
    uint8_t *text;                  /* the mdat of their titles */
    size_t text_len;
    size_t text_after;              /* the box at the top that it follows */
    long traks;                     /* how many tracks the file has */
    long old_titles;                /* which of them is its track of chapters, or under nought */
    uint32_t old_titles_id;         /* and that track's number */
    uint32_t most_id, next_id;      /* the highest number a track has, and the next that mvhd names */
    uint32_t video_scale;           /* the video's ticks a second */
    uint32_t video_step;            /* the ticks of a frame, where they are all the same */
    uint64_t video_duration;        /* how long it is in its ticks */
    uint64_t movie_duration;        /* and how long the movie is in its own */
    wiped *runs;                    /* where the old titles lie */
    size_t run_count;
    uint64_t wipe_from, wipe_to;    /* and the bytes of the file that hold them all */
} amend;

/* The list of new chapters for udta, which is built further down. */
static void list_of_titles_built(amend *a);

/* ---- what was asked ------------------------------------------------------------- */

static int removes(const vidfrm_item *item)
{
    return item->type == VIDFRM_TYPE_NONE;
}

static int spelt(vidfrm_span bytes, const char *text)
{
    return strlen(text) == bytes.len && memcmp(text, bytes.at, bytes.len) == 0;
}

/* The first item of the list that names a tag, an unknown code, an own
 * name, a key, a field of the header, or that is of a kind there is one
 * of: where it is in the order, or the count where there is none. */
static size_t asked_tag(const amend *a, const char *name)
{
    size_t n;

    for (n = 0; n < a->count; n++)
        if (a->ordered[n]->kind == VIDFRM_ITEM_TAG && strcmp(a->ordered[n]->name, name) == 0)
            break;
    return n;
}

static size_t asked_code(const amend *a, const uint8_t *code)
{
    size_t n;

    for (n = 0; n < a->count; n++)
        if (a->ordered[n]->kind == VIDFRM_ITEM_CODE && memcmp(a->ordered[n]->name, code, 4) == 0)
            break;
    return n;
}

static size_t asked_own(const amend *a, vidfrm_span space, vidfrm_span name)
{
    size_t n;

    for (n = 0; n < a->count; n++)
        if (a->ordered[n]->kind == VIDFRM_ITEM_OWN && spelt(space, a->ordered[n]->space) && spelt(name, a->ordered[n]->name))
            break;
    return n;
}

static size_t asked_key(const amend *a, vidfrm_span name)
{
    size_t n;

    for (n = 0; n < a->count; n++)
        if (a->ordered[n]->kind == VIDFRM_ITEM_KEY && spelt(name, a->ordered[n]->name))
            break;
    return n;
}

static const vidfrm_item *asked_head(const amend *a, const char *name)
{
    size_t n;

    for (n = 0; n < a->count; n++)
        if (a->ordered[n]->kind == VIDFRM_ITEM_HEAD && strcmp(a->ordered[n]->name, name) == 0)
            return a->ordered[n];
    return NULL;
}

static const vidfrm_item *asked_packet(const amend *a)
{
    size_t n;

    for (n = 0; n < a->count; n++)
        if (a->ordered[n]->kind == VIDFRM_ITEM_XMP)
            return a->ordered[n];
    return NULL;
}

/* What a number of the header is to be: what was asked, nought where it
 * was removed or everything was, and otherwise what it was. */
static uint64_t wanted(const amend *a, const char *name, uint64_t was)
{
    const vidfrm_item *item = asked_head(a, name);

    if (item)
        return removes(item) ? 0 : item->number;
    return a->clear ? 0 : was;
}

/* ---- the new moov, counted and then built ----------------------------------------- */

/* A box that turns out to hold nothing is begun and then left, and the
 * place goes back to where it was. So a walk may for a moment stand past
 * the end of what it counted, and what it would put there is not put: it
 * is of a box that is about to be left. */
static void put(amend *a, const void *bytes, size_t len)
{
    if (a->out && len && len <= a->room && a->at <= a->room - len)
        memcpy(a->out + a->at, bytes, len);
    a->at += len;
}

static void put32(amend *a, uint32_t number)
{
    uint8_t bytes[4];

    bytes[0] = (uint8_t)(number >> 24);
    bytes[1] = (uint8_t)(number >> 16);
    bytes[2] = (uint8_t)(number >> 8);
    bytes[3] = (uint8_t)number;
    put(a, bytes, 4);
}

static void put64(amend *a, uint64_t number)
{
    put32(a, (uint32_t)(number >> 32));
    put32(a, (uint32_t)number);
}

/* A box begun: where its head is, for its length to be written when it
 * is ended. */
static size_t begun(amend *a, const char *name)
{
    size_t head = a->at;

    put32(a, 0);
    put(a, name, 4);
    return head;
}

static void ended(amend *a, size_t head)
{
    size_t length = a->at - head;

    /* A box of 4 GiB is in an index of 4 GiB, which no test here holds in
     * memory.
     # uncoverable branch true */
    if (length > 0xFFFFFFFFu)
        a->reason = VIDFRM_AMEND_LONG; /* # uncoverable statement */
    if (a->out && head + 4 <= a->room) {
        a->out[head]     = (uint8_t)(length >> 24);
        a->out[head + 1] = (uint8_t)(length >> 16);
        a->out[head + 2] = (uint8_t)(length >> 8);
        a->out[head + 3] = (uint8_t)length;
    }
}

/* A box that was begun and that holds nothing is not written. */
static int ended_or_left(amend *a, size_t head, size_t least)
{
    if (a->at - head <= least) {
        a->at = head;
        return 0;
    }
    ended(a, head);
    return 1;
}

/* A builder of the writer's, run on a list of items: so many bytes of it. */
typedef void builder(vidfrm_bytes *out, const vidfrm_item *const *list, size_t count);

static void built(amend *a, builder *build, size_t length, const vidfrm_item *const *list, size_t count)
{
    vidfrm_bytes out;

    if (a->out && length <= a->room && a->at <= a->room - length) {
        vidfrm_bytes_begin(&out, a->out + a->at, length);
        build(&out, list, count);
    }
    a->at += length;
}

/* ---- the list of tags ------------------------------------------------------------ */

/* The items the list was asked for that stand for one name: all of its
 * covers, all it has of one unknown code, or the one item. Gathered into
 * `some`, but for those that say remove, and marked as taken. */
static size_t gathered(amend *a, size_t first)
{
    const vidfrm_item *lead = a->ordered[first];
    int covers = lead->kind == VIDFRM_ITEM_TAG && vidfrm_tag_named(lead->name)->form == VIDFRM_FORM_COVER;
    size_t n, count = 0;

    for (n = first; n < a->count; n++) {
        const vidfrm_item *item = a->ordered[n];

        if (n != first && !(covers && item->kind == VIDFRM_ITEM_TAG && strcmp(item->name, lead->name) == 0)
            && !(lead->kind == VIDFRM_ITEM_CODE && item->kind == VIDFRM_ITEM_CODE && memcmp(item->name, lead->name, 4) == 0))
            continue;
        a->placed[n] = 1;
        if (!removes(item))
            a->some[count++] = item;
    }
    return count;
}

/* Whatever the list was asked for and no list has yet taken, of the three
 * kinds a list of tags holds, in the order of a file. */
static size_t tags_left(amend *a)
{
    size_t n, count = 0;

    for (n = 0; n < a->count; n++) {
        const vidfrm_item *item = a->ordered[n];

        if (item->kind > VIDFRM_ITEM_OWN || a->placed[n] || removes(item))
            continue;
        a->placed[n] = 1;
        a->some[count++] = item;
    }
    return count;
}

/* Which item of the list names what a box of a list of tags holds. */
static size_t asked_of(const amend *a, const uint8_t *code, vidfrm_span inside)
{
    const vidfrm_tag *tag = vidfrm_tag_coded(code);
    vidfrm_span mean, name;
    size_t at = a->count;

    if (memcmp(code, "----", 4) == 0) {
        if (vidfrm_box_child(inside, "mean", 0, &mean) && vidfrm_box_child(inside, "name", 0, &name) && mean.len >= 4 && name.len >= 4) {
            mean.at  += 4;
            mean.len -= 4;
            name.at  += 4;
            name.len -= 4;
            at = asked_own(a, mean, name);
        }
        return at;
    }
    if (tag)
        at = asked_tag(a, tag->name);
    return at < a->count ? at : asked_code(a, code);
}

/* What a list of tags holds, made again: what is not named stays where
 * it is, what is set and was there is put in its place, and in the list
 * that new tags go to, what is set and was not there follows. */
static void list_built(amend *a, vidfrm_span ilst, int target)
{
    vidfrm_span whole, inside;
    char name[4];
    size_t count;

    while (vidfrm_box_next(&ilst, name, &whole, &inside)) {
        size_t at = a->clear ? a->count : asked_of(a, whole.at + 4, inside);

        if (a->clear)
            continue;
        if (at == a->count) {
            put(a, whole.at, whole.len);
        } else if (!a->placed[at]) {
            count = gathered(a, at);
            built(a, vidfrm_ilst_build, vidfrm_ilst_length(a->some, count), a->some, count);
        }
    }
    put(a, ilst.at, ilst.len);
    if (target) {
        count = tags_left(a);
        built(a, vidfrm_ilst_build, vidfrm_ilst_length(a->some, count), a->some, count);
    }
}

/* A meta of tags. Answers whether it was written: one whose list is left
 * empty, and that holds nothing else, is not. */
static int tags_meta_built(amend *a, vidfrm_span raw, int target)
{
    vidfrm_span inside = vidfrm_meta_inside(raw), whole, in, none;
    size_t head = begun(a, "meta"), list;
    char name[4];
    int seen = 0, listed = 0, more = 0;

    put(a, raw.at, (size_t)(inside.at - raw.at));
    while (vidfrm_box_next(&inside, name, &whole, &in)) {
        if (memcmp(name, "ilst", 4) == 0) {
            list = begun(a, "ilst");
            list_built(a, in, target && !seen++);
            listed |= ended_or_left(a, list, 8);
        } else {
            put(a, whole.at, whole.len);
            more |= memcmp(name, "hdlr", 4) != 0;
        }
    }
    /* A list where this meta had none, for what is new. */
    if (target && !seen) {
        none.at  = inside.at;
        none.len = 0;
        list = begun(a, "ilst");
        list_built(a, none, 1);
        listed = ended_or_left(a, list, 8);
    }
    put(a, inside.at, inside.len);
    if (!listed && !more) {
        a->at = head;
        return 0;
    }
    ended(a, head);
    return 1;
}

/* ---- the list of keys ------------------------------------------------------------ */

/* The keys a meta is to hold: those it had whose names were not asked
 * for, each with its value as it was, those that were set in the place of
 * the first value they had, and in the meta that new keys go to, what was
 * set and was not there. */
static size_t keys_gathered(amend *a, vidfrm_span keys, vidfrm_span ilst, int target)
{
    vidfrm_span each, whole, inside, name;
    char box[4];
    uint32_t count = keys.len >= 8 ? vidfrm_be32(keys.at + 4) : 0, number, n;
    size_t made = 0, at;

    while (!a->clear && vidfrm_box_next(&ilst, box, &whole, &inside)) {
        number = vidfrm_be32(whole.at + 4);
        if (!number || number > count)
            continue;
        each.at  = keys.at + 8;
        each.len = keys.len - 8;
        name.len = 0;
        for (n = 1; n <= number; n++)
            if (!vidfrm_box_next(&each, box, &whole, &name)) {
                name.len = 0;
                break;
            }
        if (!name.len)
            continue;
        at = asked_key(a, name);
        if (at < a->count && (a->placed[at] || removes(a->ordered[at]))) {
            a->placed[at] = 1;
            continue;
        }
        a->keys[made].space = whole.at + 4;
        a->keys[made].name  = name;
        a->keys[made].item  = at < a->count ? a->ordered[at] : NULL;
        a->keys[made].value = inside;
        if (at < a->count)
            a->placed[at] = 1;
        made++;
    }
    for (at = 0; target && at < a->count; at++) {
        const vidfrm_item *item = a->ordered[at];

        if (item->kind != VIDFRM_ITEM_KEY || a->placed[at] || removes(item))
            continue;
        a->placed[at] = 1;
        a->keys[made].space    = (const uint8_t *)"mdta";
        a->keys[made].name.at  = (const uint8_t *)item->name;
        a->keys[made].name.len = strlen(item->name);
        a->keys[made].item     = item;
        made++;
    }
    return made;
}

/* The two lists of a meta of keys: the names, and the values, each under
 * the number of its name. */
static void keys_put(amend *a, size_t made)
{
    size_t head, n;

    head = begun(a, "keys");
    put32(a, 0);
    put32(a, (uint32_t)made);
    for (n = 0; n < made; n++) {
        put32(a, (uint32_t)(8 + a->keys[n].name.len));
        put(a, a->keys[n].space, 4);
        put(a, a->keys[n].name.at, a->keys[n].name.len);
    }
    ended(a, head);
    head = begun(a, "ilst");
    for (n = 0; n < made; n++) {
        const vidfrm_item *item = a->keys[n].item;

        put32(a, (uint32_t)(8 + (item ? 16 + item->len : a->keys[n].value.len)));
        put32(a, (uint32_t)(n + 1));
        if (item) {
            put32(a, (uint32_t)(16 + item->len));
            put(a, "data", 4);
            put32(a, item->type);
            put32(a, 0);
            put(a, item->bytes, item->len);
        } else {
            put(a, a->keys[n].value.at, a->keys[n].value.len);
        }
    }
    ended(a, head);
}

/* A meta of keys. Answers whether it was written. */
static int keys_meta_built(amend *a, vidfrm_span raw, int target)
{
    vidfrm_span inside = vidfrm_meta_inside(raw), keys, ilst, whole, in;
    size_t head = begun(a, "meta"), made;
    char name[4];
    int listed = 0, more = 0;

    put(a, raw.at, (size_t)(inside.at - raw.at));
    if (!vidfrm_box_child(inside, "keys", 0, &keys) || !vidfrm_box_holds(keys, 8, keys.len >= 8 ? vidfrm_be32(keys.at + 4) : 0, 8))
        keys.len = 0;
    if (!vidfrm_box_child(inside, "ilst", 0, &ilst))
        ilst.len = 0;
    made = keys_gathered(a, keys, ilst, target);
    while (vidfrm_box_next(&inside, name, &whole, &in)) {
        if (memcmp(name, "keys", 4) == 0 || memcmp(name, "ilst", 4) == 0) {
            if (!listed++ && made)
                keys_put(a, made);
        } else {
            put(a, whole.at, whole.len);
            more |= memcmp(name, "hdlr", 4) != 0;
        }
    }
    put(a, inside.at, inside.len);
    if (!listed && made)
        keys_put(a, made);
    if (!made && !more) {
        a->at = head;
        return 0;
    }
    ended(a, head);
    return 1;
}

/* A meta, wherever it lies: of keys where its hdlr says so, and of tags
 * otherwise. */
static int meta_built(amend *a, vidfrm_span raw)
{
    vidfrm_span inside = vidfrm_meta_inside(raw);
    char kind[4];

    vidfrm_meta_kind(inside, kind);
    return memcmp(kind, "mdta", 4) == 0 ? keys_meta_built(a, raw, raw.at == a->keys_at) : tags_meta_built(a, raw, raw.at == a->tags_at);
}

/* ---- udta ------------------------------------------------------------------------- */

/* Whether a box of udta that says a name in an older form is to go: where
 * everything is removed, or its name was set or removed. */
static int older_goes(const amend *a, const uint8_t *code)
{
    const vidfrm_tag *tag = vidfrm_tag_coded(code);
    const char *name = NULL;
    int third = vidfrm_third_named(code, &name);

    if (code[0] != 0xA9 && !third)
        return 0;
    if (a->clear)
        return 1;
    if (!third && tag && tag->form == VIDFRM_FORM_TEXT)
        name = tag->name;
    return (name && asked_tag(a, name) < a->count) || asked_code(a, code) < a->count;
}

/* A new meta of tags, with everything the list was asked for and no list
 * has taken. */
static void tags_added(amend *a)
{
    size_t count = tags_left(a);

    built(a, vidfrm_tags_build, vidfrm_tags_length(a->some, count), a->some, count);
}

static void udta_built(amend *a, vidfrm_span udta)
{
    const vidfrm_item *packet = asked_packet(a);
    vidfrm_span whole, inside;
    size_t head = begun(a, "udta"), box;
    char name[4];
    int target = udta.at == a->udta_at;

    while (vidfrm_box_next(&udta, name, &whole, &inside)) {
        if (memcmp(name, "meta", 4) == 0) {
            meta_built(a, inside);
        } else if (memcmp(name, "XMP_", 4) == 0) {
            if (packet && !removes(packet)) {
                box = begun(a, "XMP_");
                put(a, packet->bytes, packet->len);
                ended(a, box);
            } else if (!packet && !a->clear) {
                put(a, whole.at, whole.len);
            }
        } else if (memcmp(name, "chpl", 4) == 0) {
            if (!a->chapters)
                put(a, whole.at, whole.len);
        } else if (!older_goes(a, whole.at + 4)) {
            put(a, whole.at, whole.len);
        }
    }
    /* A meta of tags that this udta did not have, and the list of new
     * chapters, before whatever ends it: a .mov ends its udta with four
     * bytes of nought. */
    if (target && !a->tags_at)
        tags_added(a);
    if (target && a->chapters == 2)
        list_of_titles_built(a);
    put(a, udta.at, udta.len);
    if (a->at - head <= 8 + (udta.len < 8 ? udta.len : 0))
        a->at = head;
    else
        ended(a, head);
}

/* ---- the header's own boxes ------------------------------------------------------- */

#define BOX_MVHD 0
#define BOX_TKHD 1
#define BOX_MDHD 2

/* A box of times, made again: mvhd, tkhd or mdhd. Its two times are what
 * was asked, at version 1 where one of them needs it. In the video track
 * a tkhd takes the rotation and an mdhd the language. A box too short to
 * be one is copied as it is. */
static void times_built(amend *a, const char *name, vidfrm_span whole, vidfrm_span in, int which, int video)
{
    static const size_t middle[3] = { 4, 8, 4 };
    int was_wide = in.len && in.at[0] == 1, wide;
    size_t each = was_wide ? 8 : 4, rest_at = 4 + 2 * each + middle[which] + each, head;
    const vidfrm_item *item;
    const uint8_t *rest;
    uint64_t made, changed;
    size_t rest_len;

    if (in.len < rest_at) {
        put(a, whole.at, whole.len);
        return;
    }
    made    = wanted(a, "made", was_wide ? vidfrm_be64(in.at + 4) : vidfrm_be32(in.at + 4));
    changed = wanted(a, "changed", was_wide ? vidfrm_be64(in.at + 12) : vidfrm_be32(in.at + 8));
    wide    = was_wide || made > 0xFFFFFFFFu || changed > 0xFFFFFFFFu;
    head    = begun(a, name);
    put(a, wide ? "\1" : "\0", 1);
    put(a, in.at + 1, 3);
    if (wide) {
        put64(a, made);
        put64(a, changed);
    } else {
        put32(a, (uint32_t)made);
        put32(a, (uint32_t)changed);
    }
    put(a, in.at + 4 + 2 * each, middle[which]);
    if (wide && !was_wide)
        put32(a, 0);
    put(a, in.at + 4 + 2 * each + middle[which], each);
    rest     = in.at + rest_at;
    rest_len = in.len - rest_at;
    if (which == BOX_TKHD && video && rest_len >= 60 && ((item = asked_head(a, "rotation")) != NULL || a->clear)) {
        uint8_t matrix[36];

        vidfrm_matrix_turned(matrix, item && !removes(item) ? (unsigned)item->number : 0, vidfrm_be32(rest + 52), vidfrm_be32(rest + 56));
        put(a, rest, 16);
        put(a, matrix, 36);
        put(a, rest + 52, rest_len - 52);
    } else if (which == BOX_MDHD && video && rest_len >= 2 && ((item = asked_head(a, "language")) != NULL || a->clear)) {
        uint32_t packed = 0x55C4;

        if (item && !removes(item))
            packed = ((uint32_t)(item->bytes[0] - 0x60) << 10) | ((uint32_t)(item->bytes[1] - 0x60) << 5) | (uint32_t)(item->bytes[2] - 0x60);
        put(a, &(uint8_t){ (uint8_t)(packed >> 8) }, 1);
        put(a, &(uint8_t){ (uint8_t)packed }, 1);
        put(a, rest + 2, rest_len - 2);
    } else if (which == BOX_MVHD && a->chapters == 2 && rest_len >= 4) {
        /* The next track is past the new track of chapters and past every
         * track there is, where it was not already. */
        uint32_t next = a->titled.track > a->most_id ? a->titled.track + 1 : a->most_id + 1;

        put(a, rest, rest_len - 4);
        put32(a, a->next_id > next ? a->next_id : next);
    } else {
        put(a, rest, rest_len);
    }
    ended(a, head);
}

/* ---- tracks ----------------------------------------------------------------------- */

/* Where a place of the old file is in the new: moved with the box at the
 * top that it lies in. A place in no box that is copied is left as it
 * is. */
static uint64_t moved(const amend *a, uint64_t place)
{
    size_t low = 0, high = a->top_count;

    while (low < high) {
        size_t middle = low + (high - low) / 2;

        if (a->tops[middle].at + a->tops[middle].length <= place)
            low = middle + 1;
        else
            high = middle;
    }
    if (low == a->top_count || a->tops[low].at > place || a->kinds[low] != TOP_COPIED || !a->out)
        return place;
    return place - a->tops[low].at + a->moved[low];
}

/* A table of the places of a track's chunks, each moved. */
static void places_built(amend *a, const char *name, vidfrm_span whole, vidfrm_span in, int wide)
{
    uint32_t count = in.len >= 8 ? vidfrm_be32(in.at + 4) : 0, n;
    size_t head;

    if (!vidfrm_box_holds(in, 8, count, wide ? 8 : 4)) {
        put(a, whole.at, whole.len);
        return;
    }
    head = begun(a, name);
    put(a, in.at, 8);
    for (n = 0; n < count; n++) {
        uint64_t place = moved(a, wide ? vidfrm_be64(in.at + 8 + 8 * (size_t)n) : vidfrm_be32(in.at + 8 + 4 * (size_t)n));

        if (wide) {
            put64(a, place);
        } else {
            if (place > 0xFFFFFFFFu)
                a->reason = VIDFRM_AMEND_FAR;
            put32(a, (uint32_t)place);
        }
    }
    put(a, in.at + 8 + (size_t)count * (wide ? 8 : 4), in.len - 8 - (size_t)count * (wide ? 8 : 4));
    ended(a, head);
}

/* The box by which a track names others, made again: a chap that names
 * the old track of chapters goes, and so does the video track's where
 * new chapters come, which are named after what is left. A tref that
 * then holds nothing is not written. */
static void tref_built(amend *a, vidfrm_span in, int video)
{
    vidfrm_span whole, inside;
    size_t head = begun(a, "tref");
    char box[4];

    while (vidfrm_box_next(&in, box, &whole, &inside)) {
        if (memcmp(box, "chap", 4) == 0 && a->chapters
            && ((video && a->chapters == 2) || (inside.len >= 4 && a->old_titles >= 0 && vidfrm_be32(inside.at) == a->old_titles_id)))
            continue;
        put(a, whole.at, whole.len);
    }
    put(a, in.at, in.len);
    if (video && a->chapters == 2) {
        put32(a, 12);
        put(a, "chap", 4);
        put32(a, a->titled.track);
    }
    ended_or_left(a, head, 8);
}

/* A box that holds others, made again with one kind of them changed: the
 * rest are copied as they are. */
static void track_part(amend *a, const char *name, vidfrm_span in, int depth, int video)
{
    static const char *const holds[3] = { "mdia", "minf", "stbl" };
    vidfrm_span whole, inside, found;
    size_t head = begun(a, name);
    char box[4];

    while (vidfrm_box_next(&in, box, &whole, &inside)) {
        if (depth < 3 && memcmp(box, holds[depth], 4) == 0) {
            track_part(a, holds[depth], inside, depth + 1, video);
        } else if (depth == 0 && memcmp(box, "tkhd", 4) == 0) {
            times_built(a, "tkhd", whole, inside, BOX_TKHD, video);
            /* A video track that named no other names its new chapters
             * here, after its tkhd, as the writer lays it. */
            if (video && a->chapters == 2 && !vidfrm_box_child(in, "tref", 0, &found)) {
                found.at  = in.at;
                found.len = 0;
                tref_built(a, found, 1);
            }
        } else if (depth == 0 && memcmp(box, "tref", 4) == 0 && a->chapters) {
            tref_built(a, inside, video);
        } else if (depth == 1 && memcmp(box, "mdhd", 4) == 0) {
            times_built(a, "mdhd", whole, inside, BOX_MDHD, video);
        } else if (depth == 1 && video && memcmp(box, "hdlr", 4) == 0 && inside.len >= 24 && (asked_head(a, "track_name") || a->clear)) {
            const vidfrm_item *item = asked_head(a, "track_name");
            size_t hdlr = begun(a, "hdlr");

            put(a, inside.at, 24);
            if (item && !removes(item))
                put(a, item->bytes, item->len);
            put(a, "", 1);
            ended(a, hdlr);
        } else if (depth == 3 && memcmp(box, "stco", 4) == 0) {
            places_built(a, "stco", whole, inside, 0);
        } else if (depth == 3 && memcmp(box, "co64", 4) == 0) {
            places_built(a, "co64", whole, inside, 1);
        } else {
            put(a, whole.at, whole.len);
        }
    }
    put(a, in.at, in.len);
    ended(a, head);
}

/* The new track of chapters, and the list of them for udta. */
static void titles_built(amend *a)
{
    size_t length = vidfrm_chapter_track_length(a->title_count, &a->titled);
    vidfrm_bytes out;

    if (a->out && length <= a->room && a->at <= a->room - length) {
        vidfrm_bytes_begin(&out, a->out + a->at, length);
        vidfrm_chapter_track_build(&out, a->titles, a->title_count, &a->titled);
    }
    a->at += length;
}

static void list_of_titles_built(amend *a)
{
    size_t length = vidfrm_chpl_length(a->titles, a->title_count);
    vidfrm_bytes out;

    if (a->out && length <= a->room && a->at <= a->room - length) {
        vidfrm_bytes_begin(&out, a->out + a->at, length);
        vidfrm_chpl_build(&out, a->titles, a->title_count, a->starts, a->video_scale);
    }
    a->at += length;
}

/* ---- moov ------------------------------------------------------------------------- */

static void moov_built(amend *a)
{
    vidfrm_span moov, whole, inside;
    char name[4];
    size_t head, count, n;
    long trak = 0;

    a->at = 0;
    memset(a->placed, 0, a->count + 1);
    moov.at  = a->moov;
    moov.len = a->moov_len;
    while (vidfrm_box_next(&moov, name, &whole, &inside)) {
        if (memcmp(name, "mvhd", 4) == 0) {
            times_built(a, "mvhd", whole, inside, BOX_MVHD, 0);
        } else if (memcmp(name, "trak", 4) == 0) {
            /* The old track of chapters is not written where chapters go,
             * and the new one follows the last track there is. */
            if (!(a->chapters && trak == a->old_titles))
                track_part(a, "trak", inside, 0, trak == a->video);
            if (++trak == a->traks && a->chapters == 2)
                titles_built(a);
        } else if (memcmp(name, "meta", 4) == 0) {
            meta_built(a, inside);
        } else if (memcmp(name, "udta", 4) == 0) {
            udta_built(a, inside);
        } else {
            put(a, whole.at, whole.len);
        }
    }
    put(a, moov.at, moov.len);
    /* What was set and the file had no list for: a meta of keys, and a
     * udta of tags and of chapters, as the writer lays them. */
    if (!a->keys_at) {
        for (n = 0, count = 0; n < a->count; n++)
            if (a->ordered[n]->kind == VIDFRM_ITEM_KEY && !removes(a->ordered[n]))
                a->some[count++] = a->ordered[n];
        built(a, vidfrm_keys_build, vidfrm_keys_length(a->some, count), a->some, count);
    }
    if (!a->udta_at) {
        head = begun(a, "udta");
        if (!a->tags_at)
            tags_added(a);
        if (a->chapters == 2)
            list_of_titles_built(a);
        ended_or_left(a, head, 8);
    }
}

/* ---- the old file ------------------------------------------------------------------ */

/* Whether a track keeps its frames in this file, and has no table of
 * places that is not moved here. */
static int track_moves(vidfrm_span trak)
{
    vidfrm_span mdia, minf, dinf, dref, stbl, each, found, inside;
    char name[4];

    if (!vidfrm_box_child(trak, "mdia", 0, &mdia) || !vidfrm_box_child(mdia, "minf", 0, &minf))
        return 1;
    if (vidfrm_box_child(minf, "stbl", 0, &stbl) && vidfrm_box_child(stbl, "saio", 0, &found))
        return 0;
    if (!vidfrm_box_child(minf, "dinf", 0, &dinf) || !vidfrm_box_child(dinf, "dref", 0, &dref) || dref.len < 8)
        return 1;
    each.at  = dref.at + 8;
    each.len = dref.len - 8;
    while (vidfrm_box_next(&each, name, NULL, &inside))
        if (inside.len >= 4 && !(inside.at[3] & 1))
            return 0;
    return 1;
}

/* The number a track's tkhd gives it, or nought. */
static uint32_t track_id(vidfrm_span trak)
{
    vidfrm_span tkhd;
    size_t at;

    if (!vidfrm_box_child(trak, "tkhd", 0, &tkhd) || !tkhd.len)
        return 0;
    at = tkhd.at[0] == 1 ? 20 : 12;
    return tkhd.len >= at + 4 ? vidfrm_be32(tkhd.at + at) : 0;
}

/* What the video track says of its time: its ticks a second, how long it
 * is in them, and the ticks of a frame where one entry says it of all. */
static void video_timed(amend *a, vidfrm_span mdia)
{
    vidfrm_span mdhd, minf, stbl, stts;
    int wide;

    if (!vidfrm_box_child(mdia, "mdhd", 0, &mdhd) || !mdhd.len)
        return;
    wide = mdhd.at[0] == 1;
    if (mdhd.len < (wide ? 32u : 20u))
        return;
    a->video_scale    = vidfrm_be32(mdhd.at + (wide ? 20 : 12));
    a->video_duration = wide ? vidfrm_be64(mdhd.at + 24) : vidfrm_be32(mdhd.at + 16);
    if (vidfrm_box_child(mdia, "minf", 0, &minf) && vidfrm_box_child(minf, "stbl", 0, &stbl)
        && vidfrm_box_child(stbl, "stts", 0, &stts) && stts.len >= 16 && vidfrm_be32(stts.at + 4) == 1)
        a->video_step = vidfrm_be32(stts.at + 12);
}

/* What the old moov holds that decides how it is made again, and what
 * refuses the file. */
static void surveyed(amend *a)
{
    vidfrm_span moov, whole, inside, udta, in, mdia, hdlr, tref, chap;
    char name[4], kind[4];
    const uint8_t *tags_in_moov = NULL, *keys_in_udta = NULL;
    uint32_t named = 0, id;
    long trak = 0, namer = -1;

    a->video      = -1;
    a->old_titles = -1;
    moov.at  = a->moov;
    moov.len = a->moov_len;
    while (vidfrm_box_next(&moov, name, &whole, &inside)) {
        if (memcmp(name, "cmov", 4) == 0) {
            a->reason = VIDFRM_AMEND_NOT_MP4;
        } else if (memcmp(name, "mvex", 4) == 0) {
            a->reason = VIDFRM_AMEND_FRAGMENTS;
        } else if (memcmp(name, "mvhd", 4) == 0 && inside.len >= (inside.at[0] == 1 ? 32u : 20u)) {
            a->movie_duration = inside.at[0] == 1 ? vidfrm_be64(inside.at + 24) : vidfrm_be32(inside.at + 16);
            a->next_id        = vidfrm_be32(inside.at + inside.len - 4);
        } else if (memcmp(name, "trak", 4) == 0) {
            if (!track_moves(inside))
                a->reason = VIDFRM_AMEND_PLACES;
            if (a->video < 0 && vidfrm_box_child(inside, "mdia", 0, &mdia) && vidfrm_box_child(mdia, "hdlr", 0, &hdlr)
                && hdlr.len >= 12 && memcmp(hdlr.at + 8, "vide", 4) == 0) {
                a->video = trak;
                video_timed(a, mdia);
            }
            id = track_id(inside);
            if (id > a->most_id)
                a->most_id = id;
            /* The first track that names a track of chapters. */
            if (!named && vidfrm_box_child(inside, "tref", 0, &tref) && vidfrm_box_child(tref, "chap", 0, &chap) && chap.len >= 4) {
                named = vidfrm_be32(chap.at);
                namer = trak;
            }
            trak++;
        } else if (memcmp(name, "meta", 4) == 0) {
            vidfrm_meta_kind(vidfrm_meta_inside(inside), kind);
            if (memcmp(kind, "mdta", 4) == 0) {
                if (!a->keys_at)
                    a->keys_at = inside.at;
            } else if (!tags_in_moov) {
                tags_in_moov = inside.at;
            }
        } else if (memcmp(name, "udta", 4) == 0) {
            if (!a->udta_at)
                a->udta_at = inside.at;
            for (udta = inside; vidfrm_box_next(&udta, name, NULL, &in); ) {
                if (memcmp(name, "XMP_", 4) == 0)
                    a->packet_in_udta = 1;
                if (memcmp(name, "meta", 4) != 0)
                    continue;
                vidfrm_meta_kind(vidfrm_meta_inside(in), kind);
                if (memcmp(kind, "mdta", 4) == 0) {
                    if (!keys_in_udta)
                        keys_in_udta = in.at;
                } else if (!a->tags_at) {
                    a->tags_at = in.at;
                }
            }
        }
    }
    a->traks = trak;
    if (!a->tags_at)
        a->tags_at = tags_in_moov;
    if (!a->keys_at)
        a->keys_at = keys_in_udta;
    /* The track of chapters is the one that was named, where it is there
     * and is not the track that named it. */
    moov.at  = a->moov;
    moov.len = a->moov_len;
    for (trak = 0; named && vidfrm_box_child(moov, "trak", (unsigned)trak, &inside); trak++)
        if (trak != namer && track_id(inside) == named) {
            a->old_titles    = trak;
            a->old_titles_id = named;
            break;
        }
}

/* ---- chapters ---------------------------------------------------------------------- */

static void run_seen(void *with, uint32_t sample, uint64_t place, uint32_t size)
{
    amend *a = with;

    a->runs[sample].at     = place;
    a->runs[sample].len    = size;
    a->runs[sample].shared = 0;
    if (place < a->wipe_from)
        a->wipe_from = place;
    if (place + size > a->wipe_to)
        a->wipe_to = place + size;
}

/* A sample of another track: any old title it lies on is left as it is. */
static void other_seen(void *with, uint32_t sample, uint64_t place, uint32_t size)
{
    amend *a = with;
    size_t n;

    (void)sample;
    if (place >= a->wipe_to || place + size <= a->wipe_from)
        return;
    for (n = 0; n < a->run_count; n++)
        if (place < a->runs[n].at + a->runs[n].len && a->runs[n].at < place + size)
            a->runs[n].shared = 1;
}

/* Where the titles of the old track of chapters lie, for them to be
 * written as noughts. A track that lies about its samples, or has more
 * of them than chapters are read for, has none wiped. Answers what
 * stopped it, which is want of memory or nothing. */
static int titles_found(amend *a)
{
    vidfrm_span moov, trak, mdia, minf, stbl;
    vidfrm_tables t;
    long n;

    moov.at  = a->moov;
    moov.len = a->moov_len;
    memset(&t, 0, sizeof t);
    if (a->old_titles < 0 || !vidfrm_box_child(moov, "trak", (unsigned)a->old_titles, &trak) || !vidfrm_box_child(trak, "mdia", 0, &mdia)
        || !vidfrm_box_child(mdia, "minf", 0, &minf) || !vidfrm_box_child(minf, "stbl", 0, &stbl)
        || vidfrm_tables_found(stbl, &t) != VIDFRM_OK || t.frames > TITLES_MOST)
        return VIDFRM_OK;
    a->runs = vidfrm_take(t.frames * sizeof *a->runs);
    if (!a->runs)
        return VIDFRM_E_MEMORY;
    a->wipe_from = UINT64_MAX;
    a->wipe_to   = 0;
    if (vidfrm_tables_walked(&t, a->length, run_seen, a) != VIDFRM_OK)
        return VIDFRM_OK;
    a->run_count = t.frames;
    /* A title lies among the frames. One that an index says lies anywhere
     * else, in the index itself or in the box that names the kind of
     * file, is no title, and nothing is wiped by its word. */
    for (n = 0; n < (long)a->run_count; n++) {
        size_t box;

        for (box = 0; box < a->top_count; box++)
            if (a->kinds[box] == TOP_COPIED && memcmp(a->tops[box].name, "mdat", 4) == 0 && a->runs[n].at >= a->tops[box].at + a->tops[box].head
                && a->runs[n].at + a->runs[n].len <= a->tops[box].at + a->tops[box].length)
                break;
        if (box == a->top_count)
            a->runs[n].shared = 1;
    }
    for (n = 0; vidfrm_box_child(moov, "trak", (unsigned)n, &trak); n++) {
        if (n == a->old_titles || !vidfrm_box_child(trak, "mdia", 0, &mdia) || !vidfrm_box_child(mdia, "minf", 0, &minf)
            || !vidfrm_box_child(minf, "stbl", 0, &stbl) || vidfrm_tables_found(stbl, &t) != VIDFRM_OK)
            continue;
        (void)vidfrm_tables_walked(&t, a->length, other_seen, a);
    }
    /* A box of frames at the top that the old titles fill from end to end,
     * one after another, with no other track's sample on any of them, is
     * not written at all. */
    for (n = 0; n < (long)a->top_count; n++) {
        const vidfrm_top *box = &a->tops[n];
        uint64_t at = box->at + box->head;
        size_t run;

        if (a->kinds[n] != TOP_COPIED || memcmp(box->name, "mdat", 4) != 0 || at != a->wipe_from || box->at + box->length != a->wipe_to)
            continue;
        for (run = 0; run < a->run_count && !a->runs[run].shared && a->runs[run].at == at; run++)
            at += a->runs[run].len;
        if (run == a->run_count && at == a->wipe_to)
            a->kinds[n] = TOP_GONE;
    }
    return VIDFRM_OK;
}

/* The bytes of a block of the old file that held old titles, made
 * noughts. */
static void wiped_in(const amend *a, uint8_t *block, uint64_t place, size_t some)
{
    size_t n;

    if (place >= a->wipe_to || place + some <= a->wipe_from)
        return;
    for (n = 0; n < a->run_count; n++) {
        uint64_t from = a->runs[n].at, to = a->runs[n].at + a->runs[n].len;

        if (a->runs[n].shared || from >= place + some || to <= place)
            continue;
        if (from < place)
            from = place;
        if (to > place + some)
            to = place + some;
        memset(block + (from - place), 0, (size_t)(to - from));
    }
}

/* The chapters that come: each given its start in the ticks of the video,
 * put in the order of their starts, and the track they are to be laid
 * out. Answers VIDFRM_E_ARGUMENT where they do not begin at the start, do
 * not rise or do not end before the video does, and VIDFRM_E_VIDEO, with
 * its reason, where the file has no video to place them by. */
static int titles_placed(amend *a, uint64_t made, uint64_t changed)
{
    size_t n, m, count = 0;

    for (n = 0; n < a->count; n++) {
        const vidfrm_item *item = a->ordered[n];
        uint64_t start;

        if (item->kind != VIDFRM_ITEM_CHAPTER || removes(item))
            continue;
        if (a->video < 0 || !a->video_scale || (!item->second && !a->video_step)) {
            a->reason = VIDFRM_AMEND_NO_VIDEO;
            return VIDFRM_E_VIDEO;
        }
        start = item->second ? vidfrm_place_ticks(item->number, item->second, a->video_scale)
              : item->number > UINT64_MAX / a->video_step ? UINT64_MAX : item->number * a->video_step;
        for (m = count; m > 0 && a->starts[m - 1] > start; m--) {
            a->starts[m] = a->starts[m - 1];
            a->titles[m] = a->titles[m - 1];
        }
        a->starts[m] = start;
        a->titles[m] = item;
        count++;
    }
    a->title_count = count;
    for (n = 0; n < count; n++)
        if ((n == 0 && a->starts[0]) || (n > 0 && a->starts[n] <= a->starts[n - 1]) || a->starts[n] >= a->video_duration
            || (n + 1 < count ? a->starts[n + 1] : a->video_duration) - a->starts[n] > 0xFFFFFFFFu)
            return VIDFRM_E_ARGUMENT;
    memset(&a->titled, 0, sizeof a->titled);
    /* The new track takes the number of the one it takes the place of.
     * Where there was none it is the next that mvhd names, or one more
     * than the highest in use where that is nought or taken. */
    a->titled.track          = a->old_titles >= 0 ? a->old_titles_id : a->next_id > a->most_id ? a->next_id : a->most_id + 1;
    a->titled.timescale      = a->video_scale;
    a->titled.duration       = a->video_duration;
    a->titled.movie_duration = a->movie_duration;
    a->titled.made           = made;
    a->titled.changed        = changed;
    a->titled.wide           = made > 0xFFFFFFFFu || changed > 0xFFFFFFFFu;
    /* A file that is near 4 GiB may have its titles past it. */
    a->titled.wide_place     = a->length > 0xF0000000u;
    a->titled.starts         = a->starts;
    return VIDFRM_OK;
}

/* The boxes at the top, every one, which must fill the file. */
static int tops_read(amend *a)
{
    uint64_t place = 0;
    uint8_t id[16];
    int code, moov = 0;

    while (place < a->length) {
        vidfrm_top *box = &a->tops[a->top_count];

        if (a->top_count == VIDFRM_TOP_MOST)
            return VIDFRM_E_VIDEO;
        code = vidfrm_top_box(a->file, a->length, place, box);
        if (code != VIDFRM_OK)
            return code;
        a->kinds[a->top_count] = TOP_COPIED;
        if (memcmp(box->name, "moov", 4) == 0 && !moov++) {
            a->kinds[a->top_count] = TOP_MOOV;
            a->moov_top = a->top_count;
        } else if (memcmp(box->name, "moof", 4) == 0) {
            a->reason = VIDFRM_AMEND_FRAGMENTS;
        } else if (!a->reason && (memcmp(box->name, "meta", 4) == 0 || memcmp(box->name, "sidx", 4) == 0 || memcmp(box->name, "mfra", 4) == 0)) {
            a->reason = VIDFRM_AMEND_PLACES;
        } else if (memcmp(box->name, "uuid", 4) == 0 && box->length >= box->head + 16u) {
            if (vidfrm_read_all(a->file, box->at + box->head, id, 16) < 0)
                return VIDFRM_E_FILE;
            if (memcmp(id, vidfrm_xmp_id, 16) == 0) {
                a->kinds[a->top_count] = TOP_XMP;
                a->packet_at_top = 1;
            }
        }
        place += box->length;
        a->top_count++;
    }
    return moov ? VIDFRM_OK : VIDFRM_E_VIDEO;
}

/* ---- the new file ------------------------------------------------------------------- */

/* How long the box of a packet at the top is to be: nothing where it is
 * removed, and as it was where nothing was asked of it. */
static uint64_t packet_length(const amend *a, uint64_t was)
{
    const vidfrm_item *packet = asked_packet(a);

    if (packet)
        return removes(packet) ? 0 : 8 + 16 + (uint64_t)packet->len;
    return a->clear ? 0 : was;
}

/* Whether a packet is to be written in a box of its own after moov: one
 * was set, and the file had none anywhere. */
static int packet_added(const amend *a)
{
    const vidfrm_item *packet = asked_packet(a);

    return packet && !removes(packet) && !a->packet_at_top && !a->packet_in_udta;
}

/* Where each box at the top begins in the new file, and how long that
 * file is. The mdat of new titles follows moov and whatever packet
 * follows that. */
static uint64_t laid_out(amend *a, size_t moov_len)
{
    uint64_t place = 0;
    size_t n;

    a->text_after = a->moov_top;
    while (a->text_after + 1 < a->top_count && a->kinds[a->text_after + 1] == TOP_XMP)
        a->text_after++;
    for (n = 0; n < a->top_count; n++) {
        a->moved[n] = place;
        if (a->kinds[n] == TOP_MOOV)
            place += 8 + (uint64_t)moov_len + (packet_added(a) ? 8 + 16 + (uint64_t)asked_packet(a)->len : 0);
        else if (a->kinds[n] == TOP_XMP)
            place += packet_length(a, a->tops[n].length);
        else if (a->kinds[n] == TOP_COPIED)
            place += a->tops[n].length;
        if (n == a->text_after) {
            a->titled.text_at = place + 8;
            place += a->text_len;
        }
    }
    return place;
}

/* A packet in a box of its own. */
static int packet_written(const amend *a, int to)
{
    const vidfrm_item *packet = asked_packet(a);
    uint8_t head[24];
    uint32_t length = (uint32_t)(24 + packet->len);

    head[0] = (uint8_t)(length >> 24);
    head[1] = (uint8_t)(length >> 16);
    head[2] = (uint8_t)(length >> 8);
    head[3] = (uint8_t)length;
    memcpy(head + 4, "uuid", 4);
    memcpy(head + 8, vidfrm_xmp_id, 16);
    return vidfrm_file_put(to, head, 24) < 0 || vidfrm_file_put(to, packet->bytes, packet->len) < 0 ? VIDFRM_E_WRITE : VIDFRM_OK;
}

/* The new file, from its first byte to its last, with no seek. */
static int written(amend *a, int to, size_t moov_len, uint8_t *block)
{
    uint8_t head[8];
    size_t n;

    for (n = 0; n < a->top_count; n++) {
        const vidfrm_top *box = &a->tops[n];
        uint64_t place = box->at, left = box->length;

        if (a->kinds[n] == TOP_MOOV) {
            uint32_t length = (uint32_t)(8 + moov_len);

            head[0] = (uint8_t)(length >> 24);
            head[1] = (uint8_t)(length >> 16);
            head[2] = (uint8_t)(length >> 8);
            head[3] = (uint8_t)length;
            memcpy(head + 4, "moov", 4);
            if (vidfrm_file_put(to, head, 8) < 0 || vidfrm_file_put(to, a->out, moov_len) < 0)
                return VIDFRM_E_WRITE;
            if (packet_added(a) && packet_written(a, to) != VIDFRM_OK)
                return VIDFRM_E_WRITE;
            left = 0;
        } else if (a->kinds[n] == TOP_XMP && (asked_packet(a) || a->clear)) {
            if (packet_length(a, 0) && packet_written(a, to) != VIDFRM_OK)
                return VIDFRM_E_WRITE;
            left = 0;
        } else if (a->kinds[n] == TOP_GONE) {
            left = 0;
        }
        while (left) {
            size_t some = left > BLOCK ? BLOCK : (size_t)left;

            if (vidfrm_read_all(a->file, place, block, some) < 0)
                return VIDFRM_E_FILE;
            wiped_in(a, block, place, some);
            if (vidfrm_file_put(to, block, some) < 0)
                return VIDFRM_E_WRITE;
            place += some;
            left  -= some;
        }
        if (n == a->text_after && a->text_len && vidfrm_file_put(to, a->text, a->text_len) < 0)
            return VIDFRM_E_WRITE;
    }
    return VIDFRM_OK;
}

/* The mode of the old file given to the new, where the system can say
 * one and set one. A system that will not is not a reason to stop. */
static void mode_kept(int from, int to)
{
#ifdef VIDFRM_HAVE_FCHMOD
    struct stat said;

    /* The system does not refuse to say what an open file is.
     # uncoverable branch false */
    if (fstat(from, &said) == 0)
        (void)fchmod(to, said.st_mode & 07777);
#else
    (void)from;
    (void)to;
#endif
}

/* Everything that is held until the amending ends. */
static void let_go(amend *a)
{
    if (a->file >= 0)
        vidfrm_read_ended(a->file);
    vidfrm_give((void *)a->ordered);
    vidfrm_give(a->tops);
    vidfrm_give(a->moov);
    vidfrm_give(a->keys);
    vidfrm_give(a->out);
    vidfrm_give(a->block);
    vidfrm_give(a->runs);
    vidfrm_give(a->text);
}

static int amended(amend *a, const char *path, const char *to, const vidfrm_item *items, size_t count, vidfrm_amended *about)
{
    const vidfrm_filing *filing = vidfrm_filing_now();
    const vidfrm_top *moov;
    char *writing;
    size_t to_len = strlen(to), moov_len, n;
    uint64_t length;
    int handle, code, number;

    /* The list in order, room to gather it in, which of it is taken, and
     * the name of the new file while it is written. */
    a->ordered = vidfrm_take((count + 1) * (3 * sizeof *a->ordered + sizeof *a->starts + 1) + to_len + VIDFRM_ENDING_ROOM + 2);
    if (!a->ordered)
        return VIDFRM_E_MEMORY;
    a->some   = a->ordered + count + 1;
    a->titles = a->some + count + 1;
    a->starts = (uint64_t *)(void *)(a->titles + count + 1);
    a->placed = (uint8_t *)(a->starts + count + 1);
    writing   = (char *)a->placed + count + 1;
    a->count  = count;
    vidfrm_items_ordered(items, count, a->ordered);
    /* Chapters go where everything does or they are named, and others
     * come where one of those named is set. */
    a->chapters = a->clear;
    for (n = 0; n < count; n++)
        if (items[n].kind == VIDFRM_ITEM_CHAPTER)
            a->chapters = removes(&items[n]) ? (a->chapters ? a->chapters : 1) : 2;

    errno = 0;
    a->file = vidfrm_read_opened(path, &a->length);
    if (a->file < 0)
        return VIDFRM_E_FILE;
    a->tops = vidfrm_take(VIDFRM_TOP_MOST * (sizeof *a->tops + sizeof *a->moved + 1));
    if (!a->tops)
        return VIDFRM_E_MEMORY;
    a->moved = (uint64_t *)(void *)(a->tops + VIDFRM_TOP_MOST);
    a->kinds = (uint8_t *)(a->moved + VIDFRM_TOP_MOST);
    code = tops_read(a);
    if (code == VIDFRM_E_VIDEO && !a->reason)
        a->reason = VIDFRM_AMEND_NOT_MP4;
    if (code != VIDFRM_OK)
        return code;
    if (a->reason)
        return VIDFRM_E_VIDEO;
    moov = &a->tops[a->moov_top];
    /* Where memory is counted in 64 bits no file is long enough for this.
     # uncoverable branch true */
    if (moov->length - moov->head > (uint64_t)((size_t)-1) / 4) {
        a->reason = VIDFRM_AMEND_LONG; /* # uncoverable statement */
        return VIDFRM_E_VIDEO; /* # uncoverable statement */
    }
    a->moov_len = (size_t)(moov->length - moov->head);
    /* A moov that holds nothing is no index, as the reader of metadata
     * has it. */
    if (!a->moov_len) {
        a->reason = VIDFRM_AMEND_NOT_MP4;
        return VIDFRM_E_VIDEO;
    }
    a->moov = vidfrm_take(a->moov_len);
    if (!a->moov)
        return VIDFRM_E_MEMORY;
    if (vidfrm_read_all(a->file, moov->at + moov->head, a->moov, a->moov_len) < 0)
        return VIDFRM_E_FILE;
    surveyed(a);
    for (n = 0; !a->reason && a->video < 0 && n < count; n++)
        if (items[n].kind == VIDFRM_ITEM_HEAD && !removes(&items[n]) && vidfrm_head_named(items[n].name) >= 2)
            a->reason = VIDFRM_AMEND_NO_VIDEO;
    if (a->reason)
        return VIDFRM_E_VIDEO;
    if (a->chapters == 2) {
        const vidfrm_span whole = { a->moov, a->moov_len };
        vidfrm_span mvhd;
        uint64_t made = 0, changed = 0;
        vidfrm_bytes text;

        /* The new track has the times the movie is to have. */
        if (vidfrm_box_child(whole, "mvhd", 0, &mvhd) && mvhd.len >= (mvhd.at[0] == 1 ? 20u : 12u)) {
            made    = mvhd.at[0] == 1 ? vidfrm_be64(mvhd.at + 4) : vidfrm_be32(mvhd.at + 4);
            changed = mvhd.at[0] == 1 ? vidfrm_be64(mvhd.at + 12) : vidfrm_be32(mvhd.at + 8);
        }
        code = titles_placed(a, wanted(a, "made", made), wanted(a, "changed", changed));
        if (code != VIDFRM_OK)
            return code;
        a->text_len = vidfrm_chapter_text_length(a->titles, a->title_count);
        a->text     = vidfrm_take(a->text_len);
        if (!a->text)
            return VIDFRM_E_MEMORY;
        vidfrm_bytes_begin(&text, a->text, a->text_len);
        vidfrm_chapter_text_build(&text, a->titles, a->title_count);
    }
    if (a->chapters) {
        code = titles_found(a);
        if (code != VIDFRM_OK)
            return code;
    }
    /* A list of keys is no longer than the values the file has and the
     * items that were asked. */
    a->keys = vidfrm_take((a->moov_len / 8 + count + 1) * sizeof *a->keys);
    if (!a->keys)
        return VIDFRM_E_MEMORY;

    /* The new moov counted, laid out among the boxes at the top, and
     * built: every place is known before a byte is written. */
    moov_built(a);
    moov_len = a->at;
    /* An index that would pass 4 GiB was made from one of nearly that,
     * which no test here holds in memory.
     # uncoverable branch true */
    if (a->reason || moov_len > 0xFFFFFFF0u) {
        a->reason = VIDFRM_AMEND_LONG; /* # uncoverable statement */
        return VIDFRM_E_VIDEO; /* # uncoverable statement */
    }
    length   = laid_out(a, moov_len);
    a->room  = moov_len;
    a->out   = vidfrm_take(moov_len + 1);
    a->block = a->out ? vidfrm_take(BLOCK) : NULL;
    if (!a->block)
        return VIDFRM_E_MEMORY;
    moov_built(a);
    if (a->reason)
        return VIDFRM_E_VIDEO;

    errno  = 0;
    handle = vidfrm_file_beside(to, writing);
    if (handle < 0)
        return VIDFRM_E_WRITE;
    code   = written(a, handle, moov_len, a->block);
    number = errno;
    if (code == VIDFRM_OK && filing->sure(handle) < 0) {
        code   = VIDFRM_E_WRITE;
        number = errno;
    }
    if (code == VIDFRM_OK)
        mode_kept(a->file, handle);
    if (filing->ended(handle) < 0 && code == VIDFRM_OK) {
        code   = VIDFRM_E_WRITE;
        number = errno;
    }
    /* The old file is let go before the new one takes its name: a file
     * that is held open is not replaced everywhere. */
    vidfrm_read_ended(a->file);
    a->file = -1;
    if (code == VIDFRM_OK && filing->named(writing, to) < 0) {
        code   = VIDFRM_E_WRITE;
        number = errno;
    }
    if (code != VIDFRM_OK) {
        filing->gone(writing);
        errno = number;
        return code;
    }
    if (about)
        about->bytes = length;
    return VIDFRM_OK;
}

int vidfrm_amend(const char *path, const char *to, const vidfrm_item *items, size_t count,
                 unsigned flags, vidfrm_amended *about, int *why)
{
    amend a;
    int code, number;

    if (why)
        *why = 0;
    if (about)
        memset(about, 0, sizeof *about);
    if (!path || !path[0] || (to && !to[0]) || (flags & ~VIDFRM_AMEND_CLEAR)
        || vidfrm_items_held(items, count, 0, VIDFRM_ITEMS_AMENDING, NULL) != VIDFRM_OK)
        return VIDFRM_E_ARGUMENT;
    memset(&a, 0, sizeof a);
    a.file  = -1;
    a.clear = (flags & VIDFRM_AMEND_CLEAR) != 0;
    errno = 0;
    code = amended(&a, path, to ? to : path, items, count, about);
    number = errno;
    let_go(&a);
    if (about && code == VIDFRM_E_VIDEO)
        about->reason = a.reason;
    if (why && (code == VIDFRM_E_FILE || code == VIDFRM_E_WRITE))
        *why = number;
    return code;
}
