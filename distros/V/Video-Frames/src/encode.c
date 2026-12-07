#include "vidfrm/encode.h"
#include "vidfrm/predict.h"
#include "vidfrm/cavlc.h"
#include "vidfrm/filter.h"

#include <string.h>

struct vidfrm_encoder {
    vidfrm_how how;
    unsigned flags;
    uint32_t across, down;      /* macroblocks each way */
    uint32_t number;            /* frames so far */
    int qp;
    vidfrm_planes shown;        /* the frame as it came */
    vidfrm_planes source;       /* filled out to whole macroblocks */
    vidfrm_planes rebuilt;      /* as a decoder will give it */
    uint8_t *room;              /* the NAL unit */
    size_t room_size;
    uint8_t *held;              /* one block of memory for the five below */
    uint8_t *modes;             /* the way of every 4 by 4 block of luma */
    vidfrm_counts counts;       /* how many levels every block had */
    uint8_t *qps;               /* each macroblock's quantiser, 0 for plain samples */
};

int vidfrm_encoder_make(vidfrm_encoder **out, const vidfrm_how *given, unsigned flags)
{
    return vidfrm_encoder_make_in(out, given, flags, 0);
}

int vidfrm_encoder_make_in(vidfrm_encoder **out, const vidfrm_how *given, unsigned flags, size_t room)
{
    vidfrm_encoder *e;
    vidfrm_how how;
    int code;

    if (out)
        *out = NULL;
    if (!out || !given)
        return VIDFRM_E_ARGUMENT;
    how  = *given;
    /* An encoder codes a frame at a time and has no use for their count. */
    if (!how.frames)
        how.frames = 1;
    code = vidfrm_how_settled(&how);
    if (code != VIDFRM_OK)
        return code;
    e = vidfrm_take(sizeof *e);
    if (!e)
        return VIDFRM_E_MEMORY;
    memset(e, 0, sizeof *e);
    e->how    = how;
    e->flags  = flags;
    e->across = VIDFRM_SIDE_CODED(how.width) / 16;
    e->down   = VIDFRM_SIDE_CODED(how.height) / 16;
    e->qp     = vidfrm_qp_of_quality(how.quality);
    e->room_size = room ? room : VIDFRM_FRAME_ROOM((size_t)e->across * e->down);
    code = vidfrm_planes_make(&e->shown, how.width, how.height);
    if (code == VIDFRM_OK)
        code = vidfrm_planes_make(&e->source, e->across * 16, e->down * 16);
    if (code == VIDFRM_OK)
        code = vidfrm_planes_make(&e->rebuilt, e->across * 16, e->down * 16);
    if (code == VIDFRM_OK && !(e->room = vidfrm_take(e->room_size)))
        code = VIDFRM_E_MEMORY;
    if (code == VIDFRM_OK) {
        size_t macroblocks = (size_t)e->across * e->down;

        /* Sixteen ways and sixteen counts of luma, four counts of each
         * colour plane and one quantiser, for every macroblock. */
        e->held = vidfrm_take(macroblocks * 41);
        if (!e->held) {
            code = VIDFRM_E_MEMORY;
        } else {
            e->modes         = e->held;
            e->counts.luma   = e->held + macroblocks * 16;
            e->counts.cb     = e->held + macroblocks * 32;
            e->counts.cr     = e->held + macroblocks * 36;
            e->qps           = e->held + macroblocks * 40;
            e->counts.across = e->across;
        }
    }
    if (code != VIDFRM_OK) {
        vidfrm_encoder_free(e);
        return code;
    }
    *out = e;
    return VIDFRM_OK;
}

void vidfrm_encoder_free(vidfrm_encoder *e)
{
    if (!e)
        return;
    vidfrm_planes_free(&e->shown);
    vidfrm_planes_free(&e->source);
    vidfrm_planes_free(&e->rebuilt);
    vidfrm_give(e->room);
    vidfrm_give(e->held);
    vidfrm_give(e);
}

/* A macroblock written as plain samples: what it rebuilds to is what it
 * was, its blocks count as sixteen levels each to their neighbours, and
 * as DC to the blocks that predict a way from theirs. */
static int plain(vidfrm_encoder *e, vidfrm_bits *bits, uint32_t across, uint32_t down)
{
    size_t wide = e->source.width, at;
    int row;

    for (row = 0; row < 16; row++) {
        at = ((size_t)down * 16 + row) * wide + (size_t)across * 16;
        memcpy(e->rebuilt.y + at, e->source.y + at, 16);
    }
    for (row = 0; row < 8; row++) {
        at = ((size_t)down * 8 + row) * (wide / 2) + (size_t)across * 8;
        memcpy(e->rebuilt.cb + at, e->source.cb + at, 8);
        memcpy(e->rebuilt.cr + at, e->source.cr + at, 8);
    }
    for (row = 0; row < 4; row++)
        memset(e->modes + ((size_t)down * 4 + row) * (wide / 4) + (size_t)across * 4, 2, 4);
    vidfrm_macroblock_plain(&e->counts, across, down);
    e->qps[(size_t)down * e->across + across] = 0;
    return vidfrm_slice_plain(bits, &e->source, across, down);
}

/* The frame in e->source, to a NAL unit and to e->rebuilt. */
static int coded(vidfrm_encoder *e, const uint8_t **nal, size_t *len)
{
    vidfrm_bytes out;
    vidfrm_bits bits;
    vidfrm_macroblock made;
    uint32_t across, down;
    int filter = !(e->flags & VIDFRM_ENCODE_UNFILTERED), code;

    vidfrm_bytes_begin(&out, e->room, e->room_size);
    code = vidfrm_slice_begin(&bits, &out, e->number, filter);
    for (down = 0; down < e->down && code == VIDFRM_OK; down++)
        for (across = 0; across < e->across && code == VIDFRM_OK; across++) {
            vidfrm_bits before = bits;
            size_t before_len = out.len;
            int said;

            if (e->flags & VIDFRM_ENCODE_PLAIN) {
                code = plain(e, &bits, across, down);
                continue;
            }
            /* A macroblock of this frame, at this frame's quantiser, is
             * never refused. */
            (void)vidfrm_choose(&made, &e->source, &e->rebuilt, e->modes, across, down, e->qp);
            said = vidfrm_macroblock_write(&bits, &made, &e->counts, across, down);
            if (said == -1) {
                code = VIDFRM_E_MEMORY;
            } else if (said < 0 || bits.bits - before.bits > VIDFRM_MACROBLOCK_MOST) {
                /* More bits than a macroblock may take, or a level no code
                 * can say: what was written is taken back. */
                bits    = before;
                out.len = before_len;
                code    = plain(e, &bits, across, down);
            } else {
                e->qps[(size_t)down * e->across + across] = (uint8_t)e->qp;
            }
        }
    if (code == VIDFRM_OK)
        code = vidfrm_slice_end(&bits);
    if (code != VIDFRM_OK)
        return code;
    if (filter)
        vidfrm_filter_frame(&e->rebuilt, e->qps);
    e->number++;
    *nal = e->room;
    *len = out.len;
    return VIDFRM_OK;
}

int vidfrm_encoder_frame(vidfrm_encoder *e, const uint8_t *rgba, const uint8_t **nal, size_t *len)
{
    if (!e || !rgba || !nal || !len)
        return VIDFRM_E_ARGUMENT;
    /* Planes of the encoder's own making, of its own two sizes: neither
     * step refuses them. */
    (void)vidfrm_planes_from_rgba(&e->shown, rgba);
    (void)vidfrm_planes_filled(&e->source, &e->shown);
    return coded(e, nal, len);
}

const vidfrm_planes *vidfrm_encoder_rebuilt(const vidfrm_encoder *e)
{
    return e ? &e->rebuilt : NULL;
}

int vidfrm_encoder_shown(const vidfrm_encoder *e, vidfrm_planes *out)
{
    uint32_t y;

    if (!e || !out || !out->y || out->width != e->how.width || out->height != e->how.height)
        return VIDFRM_E_ARGUMENT;
    for (y = 0; y < out->height; y++)
        memcpy(out->y + (size_t)y * out->width, e->rebuilt.y + (size_t)y * e->rebuilt.width, out->width);
    for (y = 0; y < out->height / 2; y++) {
        memcpy(out->cb + (size_t)y * (out->width / 2), e->rebuilt.cb + (size_t)y * (e->rebuilt.width / 2), out->width / 2);
        memcpy(out->cr + (size_t)y * (out->width / 2), e->rebuilt.cr + (size_t)y * (e->rebuilt.width / 2), out->width / 2);
    }
    return VIDFRM_OK;
}

int vidfrm_coded(const uint8_t *rgba, const vidfrm_how *how, vidfrm_planes *out)
{
    vidfrm_encoder *e = NULL;
    const uint8_t *nal;
    size_t len;
    int code;

    if (out)
        memset(out, 0, sizeof *out);
    if (!rgba || !how || !out)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_encoder_make(&e, how, 0);
    if (code == VIDFRM_OK)
        code = vidfrm_encoder_frame(e, rgba, &nal, &len);
    if (code == VIDFRM_OK)
        code = vidfrm_planes_make(out, how->width, how->height);
    if (code == VIDFRM_OK)
        code = vidfrm_encoder_shown(e, out);
    if (code != VIDFRM_OK)
        vidfrm_planes_free(out);
    vidfrm_encoder_free(e);
    return code;
}
