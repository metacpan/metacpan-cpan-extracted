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
    && VIDFRM_E_COUNT        == 7) ? 1 : -1];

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
    abi_player_next
};

const vidfrm_abi *vidfrm_abi_table(void)
{
    return &table;
}
