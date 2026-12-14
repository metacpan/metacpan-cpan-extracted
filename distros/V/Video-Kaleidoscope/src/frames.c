#include "kaleid/frames.h"

#include <string.h>

/* Every member answers that it was given a wrong argument, and leaves what
 * it was to fill holding noughts. */
static const char *no_words(int code) { (void)code; return "Video::Frames is not here"; }

static int no_planes(const uint8_t *rgba, uint32_t width, uint32_t height, vidfrm_abi_planes *out)
{
    (void)rgba; (void)width; (void)height;
    if (out)
        memset(out, 0, sizeof *out);
    return VIDFRM_ABI_E_ARGUMENT;
}

static int no_rgba(const vidfrm_abi_planes *planes, uint8_t *rgba) { (void)planes; (void)rgba; return VIDFRM_ABI_E_ARGUMENT; }
static void no_free(vidfrm_abi_planes *planes) { (void)planes; }

static int no_coded(const uint8_t *rgba, const vidfrm_abi_how *how, vidfrm_abi_planes *out)
{
    (void)rgba; (void)how;
    if (out)
        memset(out, 0, sizeof *out);
    return VIDFRM_ABI_E_ARGUMENT;
}

static int no_begin(const char *path, const vidfrm_abi_how *how, vidfrm_abi_writer **out, int *why)
{
    (void)path; (void)how;
    if (out)
        *out = NULL;
    if (why)
        *why = 0;
    return VIDFRM_ABI_E_ARGUMENT;
}

static int no_frame(vidfrm_abi_writer *writer, const uint8_t *rgba, int *why)
{
    (void)writer; (void)rgba;
    if (why)
        *why = 0;
    return VIDFRM_ABI_E_ARGUMENT;
}

static int no_end(vidfrm_abi_writer *writer, vidfrm_abi_written *about, int *why)
{
    (void)writer;
    if (about)
        memset(about, 0, sizeof *about);
    if (why)
        *why = 0;
    return VIDFRM_ABI_E_ARGUMENT;
}

static void no_abandon(vidfrm_abi_writer *writer) { (void)writer; }

static int no_open(const char *path, uint64_t most, vidfrm_abi_reader **out, vidfrm_abi_info *info, int *why)
{
    (void)path; (void)most;
    if (out)
        *out = NULL;
    if (info)
        memset(info, 0, sizeof *info);
    if (why)
        *why = 0;
    return VIDFRM_ABI_E_ARGUMENT;
}

static int no_read(vidfrm_abi_reader *reader, uint32_t number, vidfrm_abi_planes *out)
{
    (void)reader; (void)number;
    if (out)
        memset(out, 0, sizeof *out);
    return VIDFRM_ABI_E_ARGUMENT;
}

static void no_close(vidfrm_abi_reader *reader) { (void)reader; }

static int no_player(const vidfrm_abi_show *show, vidfrm_abi_player **out)
{
    (void)show;
    if (out)
        *out = NULL;
    return VIDFRM_ABI_E_ARGUMENT;
}

static void no_size(const vidfrm_abi_player *player, uint32_t *width, uint32_t *height)
{
    (void)player;
    if (width)
        *width = 0;
    if (height)
        *height = 0;
}

static int no_show(vidfrm_abi_player *player, const uint8_t *rgba, uint32_t width, uint32_t height, int *key)
{
    (void)player; (void)rgba; (void)width; (void)height;
    if (key)
        *key = 0;
    return VIDFRM_ABI_E_ARGUMENT;
}

static void no_stop(vidfrm_abi_player *player) { (void)player; }

static uint32_t no_next(vidfrm_abi_player *player) { (void)player; return 0; }

static int no_begin_with(const char *path, const vidfrm_abi_how *how, const vidfrm_abi_item *items, size_t count, vidfrm_abi_writer **out, int *why)
{
    (void)path; (void)how; (void)items; (void)count;
    if (out)
        *out = NULL;
    if (why)
        *why = 0;
    return VIDFRM_ABI_E_ARGUMENT;
}

static const vidfrm_abi refusals = {
    VIDFRM_ABI_VERSION, (uint32_t)sizeof(vidfrm_abi), no_words, no_planes, no_rgba, no_free, no_coded,
    no_begin, no_frame, no_end, no_abandon, no_open, no_read, no_close, no_player, no_size, no_show, no_stop,
    no_next, no_begin_with, NULL, NULL, NULL, NULL, NULL, NULL, NULL
};

static const vidfrm_abi *held = &refusals;

const vidfrm_abi *kaleid_frames(void)
{
    return held;
}

void kaleid_set_frames(const vidfrm_abi *table)
{
    held = table ? table : &refusals;
}

int kaleid_frames_had(void)
{
    return held != &refusals;
}
