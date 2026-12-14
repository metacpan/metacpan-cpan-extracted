#include "vidfrm/abi.h"

#include <errno.h>
#include <string.h>

#include "vidfrm/vidfrm.h"
#include "vidfrm/frame.h"
#include "vidfrm/stream.h"
#include "vidfrm/file.h"
#include "vidfrm/encode.h"
#include "vidfrm/read.h"
#include "vidfrm/show.h"
#include "vidfrm/meta.h"
#include "vidfrm/amend.h"

/* vidfrm_abi.h spells out numbers that are the engine's, and a consumer
 * was compiled with them as they were on the day it was built. Where this
 * does not compile, a number of the engine's has moved, or the engine has
 * an answer the header has no number for: put it right there, since no
 * consumer can be told. */
typedef char vidfrm_abi_numbers_are_the_engines[(
       VIDFRM_ABI_OK         == VIDFRM_OK
    && VIDFRM_ABI_E_ARGUMENT == VIDFRM_E_ARGUMENT
    && VIDFRM_ABI_E_MEMORY   == VIDFRM_E_MEMORY
    && VIDFRM_ABI_E_VIDEO    == VIDFRM_E_VIDEO
    && VIDFRM_ABI_E_FILE     == VIDFRM_E_FILE
    && VIDFRM_ABI_E_WRITE    == VIDFRM_E_WRITE
    && VIDFRM_ABI_E_TERMINAL == VIDFRM_E_TERMINAL
    && VIDFRM_E_COUNT        == 7
    && VIDFRM_ABI_ITEM_TAG   == VIDFRM_ITEM_TAG   && VIDFRM_ABI_ITEM_CODE == VIDFRM_ITEM_CODE
    && VIDFRM_ABI_ITEM_OWN   == VIDFRM_ITEM_OWN   && VIDFRM_ABI_ITEM_KEY  == VIDFRM_ITEM_KEY
    && VIDFRM_ABI_ITEM_HEAD  == VIDFRM_ITEM_HEAD  && VIDFRM_ABI_ITEM_XMP  == VIDFRM_ITEM_XMP
    && VIDFRM_ABI_ITEM_CHAPTER == VIDFRM_ITEM_CHAPTER
    && VIDFRM_ABI_TYPE_BYTES == VIDFRM_TYPE_BYTES && VIDFRM_ABI_TYPE_TEXT == VIDFRM_TYPE_TEXT
    && VIDFRM_ABI_TYPE_JPEG  == VIDFRM_TYPE_JPEG  && VIDFRM_ABI_TYPE_PNG  == VIDFRM_TYPE_PNG
    && VIDFRM_ABI_TYPE_NUMBER == VIDFRM_TYPE_NUMBER && VIDFRM_ABI_TYPE_PAIR == VIDFRM_TYPE_PAIR
    && VIDFRM_ABI_TYPE_NONE  == VIDFRM_TYPE_NONE
    && VIDFRM_ABI_FROM_LIST  == VIDFRM_FROM_LIST  && VIDFRM_ABI_FROM_UDTA == VIDFRM_FROM_UDTA
    && VIDFRM_ABI_FROM_3GPP  == VIDFRM_FROM_3GPP
    && VIDFRM_ABI_AMEND_CLEAR == VIDFRM_AMEND_CLEAR
    && VIDFRM_ABI_AMEND_NOT_MP4 == VIDFRM_AMEND_NOT_MP4 && VIDFRM_ABI_AMEND_FRAGMENTS == VIDFRM_AMEND_FRAGMENTS
    && VIDFRM_ABI_AMEND_PLACES == VIDFRM_AMEND_PLACES && VIDFRM_ABI_AMEND_FAR == VIDFRM_AMEND_FAR
    && VIDFRM_ABI_AMEND_NO_VIDEO == VIDFRM_AMEND_NO_VIDEO && VIDFRM_ABI_AMEND_LONG == VIDFRM_AMEND_LONG) ? 1 : -1];

/* The engine's planes and a consumer's are two structures, and each is
 * written member by member from the other. Nothing here rests on the two
 * being laid out alike. */
static void handed(vidfrm_abi_planes *out, const vidfrm_planes *p)
{
    out->width  = p->width;
    out->height = p->height;
    out->y  = p->y;
    out->cb = p->cb;
    out->cr = p->cr;
}

static int abi_planes_from_rgba(const uint8_t *rgba, uint32_t width, uint32_t height, vidfrm_abi_planes *out)
{
    vidfrm_planes p;
    int code;

    if (!out)
        return VIDFRM_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    if (!rgba)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_planes_make(&p, width, height);
    if (code != VIDFRM_OK)
        return code;
    vidfrm_planes_from_rgba(&p, rgba);
    handed(out, &p);
    return VIDFRM_OK;
}

static int abi_rgba_from_planes(const vidfrm_abi_planes *planes, uint8_t *rgba)
{
    vidfrm_planes p;

    if (!planes || !rgba || !planes->y || !planes->cb || !planes->cr
        || !planes->width || !planes->height || (planes->width & 1) || (planes->height & 1))
        return VIDFRM_E_ARGUMENT;
    p.width  = planes->width;
    p.height = planes->height;
    p.y  = planes->y;
    p.cb = planes->cb;
    p.cr = planes->cr;
    vidfrm_rgba_from_planes(rgba, &p);
    return VIDFRM_OK;
}

static void abi_free_planes(vidfrm_abi_planes *planes)
{
    if (!planes)
        return;
    /* The three are one block that begins at y. */
    vidfrm_give(planes->y);
    memset(planes, 0, sizeof *planes);
}

/* How a video is made, as a consumer says it: no more of the structure is
 * read than its own size says it has, and a member is there only when its
 * last byte is. A size under that of the size, the width and the height
 * together is the caller's mistake. */
static int how_read(const vidfrm_abi_how *given, vidfrm_how *how)
{
    vidfrm_abi_how whole;
    uint32_t size;

    memset(how, 0, sizeof *how);
    if (!given)
        return VIDFRM_E_ARGUMENT;
    memcpy(&size, given, sizeof size);
    if (size < 12)
        return VIDFRM_E_ARGUMENT;
    memset(&whole, 0, sizeof whole);
    /* Whole members only: a size that ends inside one leaves it out. */
    memcpy(&whole, given, (size < sizeof whole ? size : sizeof whole) & ~(size_t)3);
    how->width      = whole.width;
    how->height     = whole.height;
    how->rate_upper = whole.rate_upper;
    how->rate_lower = whole.rate_lower;
    how->frames     = whole.frames;
    how->quality    = whole.quality;
    how->coding     = whole.coding;
    how->frame_data = whole.frame_data;
    /* An id is there when all sixteen of its bytes are. */
    if (size >= sizeof whole)
        memcpy(how->data_id, whole.data_id, sizeof how->data_id);
    return VIDFRM_OK;
}

static int abi_coded(const uint8_t *rgba, const vidfrm_abi_how *given, vidfrm_abi_planes *out)
{
    vidfrm_how how;
    vidfrm_planes p;
    int code;

    if (!out)
        return VIDFRM_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    code = how_read(given, &how);
    if (code != VIDFRM_OK)
        return code;
    /* One frame is coded by itself, whatever count was given. */
    how.frames = 1;
    code = vidfrm_coded(rgba, &how, &p);
    if (code == VIDFRM_OK)
        handed(out, &p);
    return code;
}

static int abi_writer_begin(const char *path, const vidfrm_abi_how *given, vidfrm_abi_writer **out, int *why)
{
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    int code, number = 0;

    if (why)
        *why = 0;
    if (!out)
        return VIDFRM_E_ARGUMENT;
    *out = NULL;
    code = how_read(given, &how);
    if (code != VIDFRM_OK)
        return code;
    if (!how.frames)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_writer_begin(&writer, path, &how, 0, &number);
    if (why)
        *why = code == VIDFRM_E_WRITE ? number : 0;
    *out = (vidfrm_abi_writer *)writer;
    return code;
}

static int abi_writer_frame(vidfrm_abi_writer *writer, const uint8_t *rgba, int *why)
{
    int code, number = 0;

    code = vidfrm_writer_frame((vidfrm_writer *)writer, rgba, &number);
    if (why)
        *why = code == VIDFRM_E_WRITE ? number : 0;
    return code;
}

static int abi_writer_end(vidfrm_abi_writer *writer, vidfrm_abi_written *about, int *why)
{
    vidfrm_written written;
    int code, number = 0;

    code = vidfrm_writer_end((vidfrm_writer *)writer, &written, &number);
    if (why)
        *why = code == VIDFRM_E_WRITE ? number : 0;
    if (about) {
        about->bytes  = written.bytes;
        about->frames = written.frames;
        about->level  = written.level;
    }
    return code;
}

static void abi_writer_abandon(vidfrm_abi_writer *writer)
{
    vidfrm_writer_abandon((vidfrm_writer *)writer);
}

static int abi_reader_open(const char *path, uint64_t most, vidfrm_abi_reader **out, vidfrm_abi_info *info, int *why)
{
    vidfrm_video *video = NULL;
    vidfrm_info found;
    int code, number = 0;

    if (why)
        *why = 0;
    if (out)
        *out = NULL;
    if (info)
        memset(info, 0, sizeof *info);
    if (!out || !info)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_video_open(&video, path, most, &found, &number);
    if (why)
        *why = code == VIDFRM_E_FILE ? number : 0;
    if (code != VIDFRM_OK)
        return code;
    info->width      = found.width;
    info->height     = found.height;
    info->rate_upper = found.rate_upper;
    info->rate_lower = found.rate_lower;
    info->frames     = found.frames;
    *out = (vidfrm_abi_reader *)video;
    return VIDFRM_OK;
}

static int abi_reader_frame(vidfrm_abi_reader *reader, uint32_t number, vidfrm_abi_planes *out)
{
    vidfrm_planes p;
    int code;

    if (!out)
        return VIDFRM_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    code = vidfrm_video_frame((vidfrm_video *)reader, number, &p, NULL);
    if (code == VIDFRM_OK)
        handed(out, &p);
    return code;
}

static void abi_reader_close(vidfrm_abi_reader *reader)
{
    vidfrm_video_close((vidfrm_video *)reader);
}

static int abi_player_begin(const vidfrm_abi_show *given, vidfrm_abi_player **out)
{
    vidfrm_abi_show whole;
    vidfrm_show show;
    vidfrm_player *player = NULL;
    uint32_t size;
    int code;

    if (!out)
        return VIDFRM_E_ARGUMENT;
    *out = NULL;
    if (!given)
        return VIDFRM_E_ARGUMENT;
    memcpy(&size, given, sizeof size);
    if (size < sizeof size)
        return VIDFRM_E_ARGUMENT;
    memset(&whole, 0, sizeof whole);
    memcpy(&whole, given, (size < sizeof whole ? size : sizeof whole) & ~(size_t)3);
    memset(&show, 0, sizeof show);
    show.size       = (uint32_t)sizeof show;
    show.rate_upper = whole.rate_upper;
    show.rate_lower = whole.rate_lower;
    show.out        = whole.out;
    show.in         = whole.in;
    code = vidfrm_player_begin(&player, &show);
    *out = (vidfrm_abi_player *)player;
    return code;
}

static void abi_player_size(const vidfrm_abi_player *player, uint32_t *width, uint32_t *height)
{
    vidfrm_player_size((const vidfrm_player *)player, width, height);
}

static int abi_player_frame(vidfrm_abi_player *player, const uint8_t *rgba, uint32_t width, uint32_t height, int *key)
{
    return vidfrm_player_frame((vidfrm_player *)player, rgba, width, height, key);
}

static void abi_player_end(vidfrm_abi_player *player)
{
    vidfrm_player_end((vidfrm_player *)player);
}

static uint32_t abi_player_next(vidfrm_abi_player *player)
{
    return vidfrm_player_next((vidfrm_player *)player);
}

/* ---- the table ------------------------------------------------------------- */

/* In the order of the structure, which is the order they were added in and
 * never changes. A new member goes at the end of both. */
/* ---- metadata --------------------------------------------------------------- */

/* A consumer's item and the engine's are two structures, each written
 * member by member from the other. */
static void item_taken(vidfrm_item *to, const vidfrm_abi_item *from)
{
    to->kind   = from->kind;
    to->type   = from->type;
    to->from   = from->from;
    to->name   = from->name;
    to->space  = from->space;
    to->bytes  = from->bytes;
    to->len    = from->len;
    to->number = from->number;
    to->second = from->second;
}

/* A consumer's list as the engine's own, in memory asked for here and
 * given back by the caller. A list of none needs none. */
static int items_taken(const vidfrm_abi_item *items, size_t count, vidfrm_item **out)
{
    size_t n;

    *out = NULL;
    if (!count)
        return VIDFRM_OK;
    if (!items || count > VIDFRM_ITEMS_MOST)
        return VIDFRM_E_ARGUMENT;
    *out = vidfrm_take(count * sizeof **out);
    if (!*out)
        return VIDFRM_E_MEMORY;
    for (n = 0; n < count; n++)
        item_taken(&(*out)[n], &items[n]);
    return VIDFRM_OK;
}

static int abi_writer_begin_with(const char *path, const vidfrm_abi_how *given, const vidfrm_abi_item *items, size_t count,
                                 vidfrm_abi_writer **out, int *why)
{
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    vidfrm_item *list;
    int code, number = 0;

    if (why)
        *why = 0;
    if (!out)
        return VIDFRM_E_ARGUMENT;
    *out = NULL;
    code = how_read(given, &how);
    if (code != VIDFRM_OK)
        return code;
    if (!how.frames)
        return VIDFRM_E_ARGUMENT;
    code = items_taken(items, count, &list);
    if (code != VIDFRM_OK)
        return code;
    code = vidfrm_writer_begin_with(&writer, path, &how, 0, list, count, &number);
    vidfrm_give(list);
    if (why)
        *why = code == VIDFRM_E_WRITE ? number : 0;
    *out = (vidfrm_abi_writer *)writer;
    return code;
}

static int abi_writer_frame_with(vidfrm_abi_writer *writer, const uint8_t *rgba, const uint8_t *data, size_t len, int *why)
{
    int code, number = 0;

    code = vidfrm_writer_frame_with((vidfrm_writer *)writer, rgba, data, len, &number);
    if (why)
        *why = code == VIDFRM_E_WRITE ? number : 0;
    return code;
}

static int abi_meta_open(const char *path, vidfrm_abi_meta **out, int *why)
{
    return vidfrm_meta_open((vidfrm_meta **)out, path, why);
}

static int abi_meta_item(const vidfrm_abi_meta *meta, size_t number, vidfrm_abi_item *out)
{
    vidfrm_item item;
    int code;

    if (!out)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_meta_item((const vidfrm_meta *)meta, number, &item);
    out->kind   = item.kind;
    out->type   = item.type;
    out->from   = item.from;
    out->name   = item.name;
    out->space  = item.space;
    out->bytes  = item.bytes;
    out->len    = item.len;
    out->number = item.number;
    out->second = item.second;
    return code;
}

static void abi_meta_close(vidfrm_abi_meta *meta)
{
    vidfrm_meta_close((vidfrm_meta *)meta);
}

static int abi_reader_meta(vidfrm_abi_reader *reader, vidfrm_abi_meta **out, int *why)
{
    return vidfrm_meta_of((vidfrm_meta **)out, vidfrm_video_reader((vidfrm_video *)reader), why);
}

static int abi_reader_frame_data(vidfrm_abi_reader *reader, uint32_t number, unsigned which, uint8_t id[16],
                                 const uint8_t **bytes, size_t *len, int *why)
{
    return vidfrm_video_data((vidfrm_video *)reader, number, which, id, bytes, len, why);
}

static int abi_amend(const char *path, const char *to, const vidfrm_abi_item *items, size_t count, unsigned flags,
                     vidfrm_abi_amended *about, int *why)
{
    vidfrm_amended said;
    vidfrm_item *list;
    uint32_t size = 0;
    int code;

    if (why)
        *why = 0;
    /* What is told back is written as far as the caller's structure
     * goes, in whole members. */
    if (about) {
        memcpy(&size, about, sizeof size);
        if (size < sizeof size)
            return VIDFRM_E_ARGUMENT;
        memset((uint8_t *)about + sizeof size, 0, (size < sizeof *about ? size : sizeof *about) - sizeof size);
    }
    code = items_taken(items, count, &list);
    if (code != VIDFRM_OK)
        return code;
    memset(&said, 0, sizeof said);
    code = vidfrm_amend(path, to, list, count, flags, &said, why);
    vidfrm_give(list);
    if (about && size >= 8)
        about->reason = said.reason;
    if (about && size >= sizeof *about)
        about->bytes = said.bytes;
    return code;
}

static const vidfrm_abi table = {
    VIDFRM_ABI_VERSION,
    (uint32_t)sizeof(vidfrm_abi),
    vidfrm_error_message,
    abi_planes_from_rgba,
    abi_rgba_from_planes,
    abi_free_planes,
    abi_coded,
    abi_writer_begin,
    abi_writer_frame,
    abi_writer_end,
    abi_writer_abandon,
    abi_reader_open,
    abi_reader_frame,
    abi_reader_close,
    abi_player_begin,
    abi_player_size,
    abi_player_frame,
    abi_player_end,
    abi_player_next,
    abi_writer_begin_with,
    abi_writer_frame_with,
    abi_meta_open,
    abi_meta_item,
    abi_meta_close,
    abi_reader_meta,
    abi_reader_frame_data,
    abi_amend
};

const vidfrm_abi *vidfrm_abi_table(void)
{
    return &table;
}
