#include "vidfrm/decode.h"

#include <string.h>

struct vidfrm_decoder {
    /* What the sequence parameter set said. */
    uint32_t wide, high;            /* macroblocks each way */
    uint32_t shown_wide, shown_high;
    uint32_t crop_left, crop_top;   /* samples left off the picture */
    unsigned frame_num_bits, order_kind, order_bits;
    int order_delta_zero;
    unsigned sps_id;
    /* And the picture parameter set. */
    unsigned pps_id;
    int order_bottom, qp_first, chroma_offset, filter_said, redundant;
    /* One picture. */
    vidfrm_planes picture;
    uint8_t *held;
    uint8_t *modes;                 /* the way of every 4 by 4 block of luma */
    uint8_t *counts[3];             /* how many levels every block of each plane had */
    vidfrm_dfilter *of;             /* a macroblock each */
    uint32_t slices, decoded;
};

/* The block at a place in a macroblock, and the place of a block: the
 * standard's order goes round each quarter in turn. */
static const uint8_t place_x[16] = { 0, 1, 0, 1, 2, 3, 2, 3, 0, 1, 0, 1, 2, 3, 2, 3 };
static const uint8_t place_y[16] = { 0, 0, 1, 1, 0, 0, 1, 1, 2, 2, 3, 3, 2, 2, 3, 3 };

/* Where the four samples above and to the right of each block are: 1 in
 * the macroblock above, 3 in the one above and to the right, 2 inside
 * this one and read already, 0 in a block that has not been read. */
static const uint8_t right_of[16] = { 1, 1, 2, 0, 1, 3, 2, 0, 2, 2, 2, 0, 2, 0, 2, 0 };

/* ---- the parameter sets ----------------------------------------------------- */

static void hrd(vidfrm_dbits *b)
{
    uint32_t count = vidfrm_dbits_ue(b), i;

    if (count > 31) {
        b->over = 1;
        return;
    }
    vidfrm_dbits_skip(b, 8);
    for (i = 0; i <= count && !b->over; i++) {
        vidfrm_dbits_ue(b);
        vidfrm_dbits_ue(b);
        vidfrm_dbits_skip(b, 1);
    }
    vidfrm_dbits_skip(b, 20);
}

/* Usability information is read in full, to its last field, and nothing
 * in it changes what is decoded. */
static void usability(vidfrm_dbits *b)
{
    int nal, vcl;

    if (vidfrm_dbits_get(b, 1) && vidfrm_dbits_get(b, 8) == 255)
        vidfrm_dbits_skip(b, 32);
    if (vidfrm_dbits_get(b, 1))
        vidfrm_dbits_skip(b, 1);
    if (vidfrm_dbits_get(b, 1)) {
        vidfrm_dbits_skip(b, 4);
        if (vidfrm_dbits_get(b, 1))
            vidfrm_dbits_skip(b, 24);
    }
    if (vidfrm_dbits_get(b, 1)) {
        vidfrm_dbits_ue(b);
        vidfrm_dbits_ue(b);
    }
    if (vidfrm_dbits_get(b, 1)) {
        vidfrm_dbits_skip(b, 32);
        vidfrm_dbits_skip(b, 32);
        vidfrm_dbits_skip(b, 1);
    }
    nal = (int)vidfrm_dbits_get(b, 1);
    if (nal)
        hrd(b);
    vcl = (int)vidfrm_dbits_get(b, 1);
    if (vcl)
        hrd(b);
    if (nal || vcl)
        vidfrm_dbits_skip(b, 1);
    vidfrm_dbits_skip(b, 1);
    if (vidfrm_dbits_get(b, 1)) {
        int i;

        vidfrm_dbits_skip(b, 1);
        for (i = 0; i < 6; i++)
            vidfrm_dbits_ue(b);
    }
}

static int sequence_set(vidfrm_decoder *d, const uint8_t *sps, size_t len, uint64_t most)
{
    vidfrm_dbits b;
    uint32_t crop[4] = { 0, 0, 0, 0 }, i, n;

    if (len < 4 || (sps[0] & 0x80) || (sps[0] & 31) != 7)
        return VIDFRM_E_VIDEO;
    vidfrm_dbits_begin(&b, sps + 1, len - 1);
    /* Baseline, and no other profile. */
    if (vidfrm_dbits_get(&b, 8) != 66)
        return VIDFRM_E_VIDEO;
    vidfrm_dbits_skip(&b, 16);
    d->sps_id = vidfrm_dbits_ue(&b);
    d->frame_num_bits = vidfrm_dbits_ue(&b) + 4;
    d->order_kind = vidfrm_dbits_ue(&b);
    if (d->sps_id > 31 || d->frame_num_bits > 16 || d->order_kind > 2)
        return VIDFRM_E_VIDEO;
    if (d->order_kind == 0) {
        d->order_bits = vidfrm_dbits_ue(&b) + 4;
        if (d->order_bits > 16)
            return VIDFRM_E_VIDEO;
    } else if (d->order_kind == 1) {
        d->order_delta_zero = (int)vidfrm_dbits_get(&b, 1);
        vidfrm_dbits_se(&b);
        vidfrm_dbits_se(&b);
        n = vidfrm_dbits_ue(&b);
        if (n > 255)
            return VIDFRM_E_VIDEO;
        for (i = 0; i < n && !b.over; i++)
            vidfrm_dbits_se(&b);
    }
    vidfrm_dbits_ue(&b);                /* max_num_ref_frames */
    vidfrm_dbits_skip(&b, 1);
    d->wide = vidfrm_dbits_ue(&b);
    d->high = vidfrm_dbits_ue(&b);
    /* Frames, and not fields. */
    if (b.over || d->wide >= 256 || d->high >= 256 || !vidfrm_dbits_get(&b, 1))
        return VIDFRM_E_VIDEO;
    d->wide++;
    d->high++;
    vidfrm_dbits_skip(&b, 1);
    if (vidfrm_dbits_get(&b, 1))
        for (i = 0; i < 4; i++)
            crop[i] = vidfrm_dbits_ue(&b);
    if (vidfrm_dbits_get(&b, 1))
        usability(&b);
    if (b.over)
        return VIDFRM_E_VIDEO;
    /* Cropping is in units of two samples: left, right, top, bottom. */
    for (i = 0; i < 4; i++)
        if (crop[i] > 2048)
            return VIDFRM_E_VIDEO;
    if (2 * (crop[0] + crop[1]) >= d->wide * 16 || 2 * (crop[2] + crop[3]) >= d->high * 16)
        return VIDFRM_E_VIDEO;
    d->crop_left  = 2 * crop[0];
    d->crop_top   = 2 * crop[2];
    d->shown_wide = d->wide * 16 - 2 * (crop[0] + crop[1]);
    d->shown_high = d->high * 16 - 2 * (crop[2] + crop[3]);
    if (!vidfrm_size_allowed(d->shown_wide, d->shown_high) || (uint64_t)d->shown_wide * d->shown_high > most)
        return VIDFRM_E_VIDEO;
    return VIDFRM_OK;
}

static int picture_set(vidfrm_decoder *d, const uint8_t *pps, size_t len)
{
    vidfrm_dbits b;
    int32_t qp;

    if (len < 2 || (pps[0] & 0x80) || (pps[0] & 31) != 8)
        return VIDFRM_E_VIDEO;
    vidfrm_dbits_begin(&b, pps + 1, len - 1);
    d->pps_id = vidfrm_dbits_ue(&b);
    if (d->pps_id > 255 || vidfrm_dbits_ue(&b) != d->sps_id)
        return VIDFRM_E_VIDEO;
    /* CAVLC, and one slice group. */
    if (vidfrm_dbits_get(&b, 1))
        return VIDFRM_E_VIDEO;
    d->order_bottom = (int)vidfrm_dbits_get(&b, 1);
    if (vidfrm_dbits_ue(&b) != 0)
        return VIDFRM_E_VIDEO;
    vidfrm_dbits_ue(&b);
    vidfrm_dbits_ue(&b);
    vidfrm_dbits_skip(&b, 3);
    qp = vidfrm_dbits_se(&b);
    vidfrm_dbits_se(&b);
    d->chroma_offset = vidfrm_dbits_se(&b);
    d->filter_said   = (int)vidfrm_dbits_get(&b, 1);
    vidfrm_dbits_skip(&b, 1);
    d->redundant = (int)vidfrm_dbits_get(&b, 1);
    if (b.over || qp < -26 || qp > 25 || d->chroma_offset < -12 || d->chroma_offset > 12)
        return VIDFRM_E_VIDEO;
    d->qp_first = 26 + qp;
    return VIDFRM_OK;
}

int vidfrm_decoder_make(vidfrm_decoder **out, const uint8_t *sps, size_t sps_len,
                        const uint8_t *pps, size_t pps_len, uint64_t most)
{
    vidfrm_decoder *d;
    size_t macroblocks;
    int code;

    if (out)
        *out = NULL;
    if (!out || !sps || !pps)
        return VIDFRM_E_ARGUMENT;
    d = vidfrm_take(sizeof *d);
    if (!d)
        return VIDFRM_E_MEMORY;
    memset(d, 0, sizeof *d);
    code = sequence_set(d, sps, sps_len, most);
    if (code == VIDFRM_OK)
        code = picture_set(d, pps, pps_len);
    if (code == VIDFRM_OK)
        code = vidfrm_planes_make(&d->picture, d->wide * 16, d->high * 16);
    if (code == VIDFRM_OK) {
        macroblocks = (size_t)d->wide * d->high;
        d->held = vidfrm_take(macroblocks * 40);
        d->of   = vidfrm_take(macroblocks * sizeof *d->of);
        if (!d->held || !d->of) {
            code = VIDFRM_E_MEMORY;
        } else {
            d->modes     = d->held;
            d->counts[0] = d->held + macroblocks * 16;
            d->counts[1] = d->held + macroblocks * 32;
            d->counts[2] = d->held + macroblocks * 36;
        }
    }
    if (code != VIDFRM_OK) {
        vidfrm_decoder_free(d);
        return code;
    }
    *out = d;
    return VIDFRM_OK;
}

void vidfrm_decoder_free(vidfrm_decoder *d)
{
    if (!d)
        return;
    vidfrm_planes_free(&d->picture);
    vidfrm_give(d->held);
    vidfrm_give(d->of);
    vidfrm_give(d);
}

void vidfrm_decoder_size(const vidfrm_decoder *d, uint32_t *width, uint32_t *height)
{
    if (width)
        *width = d ? d->shown_wide : 0;
    if (height)
        *height = d ? d->shown_high : 0;
}

/* ---- a macroblock ----------------------------------------------------------- */

/* A slice as it is read: its number, its quantiser as it stands, and what
 * it says of the filter. */
typedef struct {
    uint32_t number;
    int qp;
    vidfrm_dfilter filter;
} slice;

/* Whether a macroblock is there for this one to rest on: inside the
 * picture, and read already as part of the same slice. */
static int there(const vidfrm_decoder *d, const slice *s, int64_t mx, int64_t my)
{
    if (mx < 0 || my < 0 || mx >= d->wide || my >= d->high)
        return 0;
    return d->of[(size_t)my * d->wide + (size_t)mx].slice == s->number;
}

/* The count that picks a block's table of codes, from the blocks to its
 * left and above. A block outside the slice is not counted at all. */
static int context(const vidfrm_decoder *d, int plane, uint32_t bx, uint32_t by, int has_left, int has_above)
{
    size_t wide = (size_t)d->wide * (plane ? 2 : 4);
    const uint8_t *counts = d->counts[plane];

    if (has_left && has_above)
        return (counts[(size_t)by * wide + bx - 1] + counts[(size_t)(by - 1) * wide + bx] + 1) >> 1;
    if (has_left)
        return counts[(size_t)by * wide + bx - 1];
    if (has_above)
        return counts[(size_t)(by - 1) * wide + bx];
    return 0;
}

static void counted(vidfrm_decoder *d, uint32_t mx, uint32_t my, int value)
{
    size_t wide = (size_t)d->wide * 4;
    int row;

    for (row = 0; row < 4; row++)
        memset(d->counts[0] + ((size_t)my * 4 + row) * wide + (size_t)mx * 4, value, 4);
    for (row = 0; row < 2; row++) {
        memset(d->counts[1] + ((size_t)my * 2 + row) * (wide / 2) + (size_t)mx * 2, value, 2);
        memset(d->counts[2] + ((size_t)my * 2 + row) * (wide / 2) + (size_t)mx * 2, value, 2);
    }
}

static int any(const int32_t *levels, int from)
{
    int i;

    for (i = from; i < 16; i++)
        if (levels[i])
            return 1;
    return 0;
}

static int macroblock(vidfrm_decoder *d, vidfrm_dbits *b, slice *s, uint32_t mx, uint32_t my)
{
    size_t stride = d->picture.width, modes_wide = (size_t)d->wide * 4;
    uint8_t *luma = d->picture.y + (size_t)my * 16 * stride + (size_t)mx * 16;
    uint8_t *colour[2];
    vidfrm_dfilter *of = &d->of[(size_t)my * d->wide + mx];
    int has_left = there(d, s, (int64_t)mx - 1, my), has_above = there(d, s, mx, (int64_t)my - 1);
    int has_corner = there(d, s, (int64_t)mx - 1, (int64_t)my - 1), has_right = there(d, s, (int64_t)mx + 1, (int64_t)my - 1);
    unsigned around = (has_above ? VIDFRM_D_ABOVE : 0) | (has_left ? VIDFRM_D_LEFT : 0) | (has_corner ? VIDFRM_D_CORNER : 0);
    int32_t levels[16], dc[16], blocks[16][16], colour_dc[2][4], colour_blocks[2][4][16];
    uint8_t is[16];
    uint32_t type, chroma_mode;
    unsigned mode16 = 0;
    int pattern, big, block, plane, i, said, qpc;

    colour[0] = d->picture.cb + (size_t)my * 8 * (stride / 2) + (size_t)mx * 8;
    colour[1] = d->picture.cr + (size_t)my * 8 * (stride / 2) + (size_t)mx * 8;
    type = vidfrm_dbits_ue(b);
    if (b->over || type > 25)
        return VIDFRM_E_VIDEO;
    if (!of->slice)
        d->decoded++;
    *of = s->filter;
    of->slice = s->number;
    for (i = 0; i < 4; i++)
        memset(d->modes + ((size_t)my * 4 + i) * modes_wide + (size_t)mx * 4, 2, 4);

    if (type == 25) {
        /* Plain samples, from the next whole byte. */
        vidfrm_dbits_whole(b);
        for (i = 0; i < 256; i++)
            luma[(size_t)(i >> 4) * stride + (i & 15)] = (uint8_t)vidfrm_dbits_get(b, 8);
        for (plane = 0; plane < 2; plane++)
            for (i = 0; i < 64; i++)
                colour[plane][(size_t)(i >> 3) * (stride / 2) + (i & 7)] = (uint8_t)vidfrm_dbits_get(b, 8);
        counted(d, mx, my, 16);
        of->qp = 0;
        return b->over ? VIDFRM_E_VIDEO : VIDFRM_OK;
    }

    big = type != 0;
    if (!big) {
        /* A way for each of the sixteen blocks: the one its neighbours
         * predict, or one of the other eight. */
        for (block = 0; block < 16; block++) {
            uint32_t bx = mx * 4 + place_x[block], by = my * 4 + place_y[block];
            int left_there = place_x[block] ? 1 : has_left, above_there = place_y[block] ? 1 : has_above;
            unsigned expected = 2, mode;

            if (left_there && above_there) {
                unsigned a = d->modes[(size_t)by * modes_wide + bx - 1], c = d->modes[(size_t)(by - 1) * modes_wide + bx];

                expected = a < c ? a : c;
            }
            if (vidfrm_dbits_get(b, 1)) {
                mode = expected;
            } else {
                mode = vidfrm_dbits_get(b, 3);
                if (mode >= expected)
                    mode++;
            }
            d->modes[(size_t)by * modes_wide + bx] = (uint8_t)mode;
        }
    }
    chroma_mode = vidfrm_dbits_ue(b);
    if (chroma_mode > 3)
        return VIDFRM_E_VIDEO;
    if (big) {
        mode16  = (type - 1) & 3;
        pattern = (int)(((type - 1) / 4) % 3) << 4 | (type > 12 ? 15 : 0);
    } else {
        pattern = vidfrm_dpattern(vidfrm_dbits_ue(b));
        if (pattern < 0)
            return VIDFRM_E_VIDEO;
    }
    if (pattern || big) {
        int32_t change = vidfrm_dbits_se(b);

        if (change < -26 || change > 25)
            return VIDFRM_E_VIDEO;
        s->qp = (s->qp + change + 52) % 52;
    }
    of->qp = (uint8_t)s->qp;
    qpc = vidfrm_dqp_chroma(s->qp, d->chroma_offset);

    /* Every level of the macroblock is read before a sample is made. */
    if (big) {
        said = vidfrm_dblock(b, levels, 16, context(d, 0, mx * 4, my * 4, has_left, has_above));
        if (said < 0)
            return VIDFRM_E_VIDEO;
        for (i = 0; i < 16; i++)
            dc[vidfrm_dscan[i]] = levels[i];
    }
    for (block = 0; block < 16; block++) {
        uint32_t bx = mx * 4 + place_x[block], by = my * 4 + place_y[block];
        int left_there = place_x[block] ? 1 : has_left, above_there = place_y[block] ? 1 : has_above;

        said = 0;
        memset(blocks[block], 0, sizeof blocks[block]);
        if (pattern & (1 << (block / 4))) {
            said = vidfrm_dblock(b, levels, big ? 15 : 16, context(d, 0, bx, by, left_there, above_there));
            if (said < 0)
                return VIDFRM_E_VIDEO;
            for (i = big; i < 16; i++)
                blocks[block][vidfrm_dscan[i]] = levels[i - big];
        }
        is[block] = (uint8_t)(said != 0);
        d->counts[0][(size_t)by * modes_wide + bx] = (uint8_t)said;
    }
    memset(colour_dc, 0, sizeof colour_dc);
    if (pattern >> 4)
        for (plane = 0; plane < 2; plane++) {
            if (vidfrm_dblock(b, levels, 4, -1) < 0)
                return VIDFRM_E_VIDEO;
            for (i = 0; i < 4; i++)
                colour_dc[plane][i] = levels[i];
        }
    for (plane = 0; plane < 2; plane++)
        for (block = 0; block < 4; block++) {
            uint32_t bx = mx * 2 + (uint32_t)(block & 1), by = my * 2 + (uint32_t)(block >> 1);
            int left_there = block & 1 ? 1 : has_left, above_there = block >> 1 ? 1 : has_above;

            said = 0;
            memset(colour_blocks[plane][block], 0, sizeof colour_blocks[plane][block]);
            if ((pattern >> 4) == 2) {
                said = vidfrm_dblock(b, levels, 15, context(d, 1 + plane, bx, by, left_there, above_there));
                if (said < 0)
                    return VIDFRM_E_VIDEO;
                for (i = 1; i < 16; i++)
                    colour_blocks[plane][block][vidfrm_dscan[i]] = levels[i - 1];
            }
            d->counts[1 + plane][(size_t)by * (modes_wide / 2) + bx] = (uint8_t)said;
        }
    if (b->over)
        return VIDFRM_E_VIDEO;

    /* Luma. */
    if (big) {
        if (!vidfrm_dpredict16(luma, stride, mode16, around))
            return VIDFRM_E_VIDEO;
        vidfrm_ddc16(dc, s->qp);
        for (block = 0; block < 16; block++) {
            int32_t *c = blocks[block];

            if (is[block])
                vidfrm_dscale(c, s->qp, 1);
            c[0] = dc[place_y[block] * 4 + place_x[block]];
            if (is[block] || c[0])
                vidfrm_dadd(luma + (size_t)place_y[block] * 4 * stride + place_x[block] * 4, stride, c);
        }
    } else {
        for (block = 0; block < 16; block++) {
            unsigned x = place_x[block], y = place_y[block], near = 0;
            uint8_t *at = luma + (size_t)y * 4 * stride + x * 4;

            if (y || has_above)
                near |= VIDFRM_D_ABOVE;
            if (x || has_left)
                near |= VIDFRM_D_LEFT;
            if (x && y ? 1 : x ? has_above : y ? has_left : has_corner)
                near |= VIDFRM_D_CORNER;
            /* The four above and to the right: in the macroblock above, in
             * the one above and to the right, in a block of this one read
             * before this, or nowhere. */
            if (right_of[block] == 1 ? has_above : right_of[block] == 3 ? has_right : right_of[block] == 2)
                near |= VIDFRM_D_RIGHT;
            if (!vidfrm_dpredict4(at, stride, d->modes[((size_t)my * 4 + y) * modes_wide + (size_t)mx * 4 + x], near))
                return VIDFRM_E_VIDEO;
            if (is[block]) {
                vidfrm_dscale(blocks[block], s->qp, 0);
                vidfrm_dadd(at, stride, blocks[block]);
            }
        }
    }
    /* Colour. */
    for (plane = 0; plane < 2; plane++) {
        if (!vidfrm_dpredict8(colour[plane], stride / 2, chroma_mode, around))
            return VIDFRM_E_VIDEO;
        vidfrm_ddc2(colour_dc[plane], qpc);
        for (block = 0; block < 4; block++) {
            int32_t *c = colour_blocks[plane][block];
            int coded = any(c, 1);

            if (coded)
                vidfrm_dscale(c, qpc, 1);
            c[0] = colour_dc[plane][block];
            if (coded || c[0])
                vidfrm_dadd(colour[plane] + (size_t)(block >> 1) * 4 * (stride / 2) + (block & 1) * 4, stride / 2, c);
        }
    }
    return VIDFRM_OK;
}

/* ---- a slice and a frame ---------------------------------------------------- */

static int slice_read(vidfrm_decoder *d, const uint8_t *nal, size_t len)
{
    vidfrm_dbits b;
    slice s;
    uint32_t first, type, mb, total = d->wide * d->high;
    unsigned kind = nal[0] & 31u, ref = (nal[0] >> 5) & 3u;
    int32_t change;
    int code = VIDFRM_OK;

    vidfrm_dbits_begin(&b, nal + 1, len - 1);
    first = vidfrm_dbits_ue(&b);
    type  = vidfrm_dbits_ue(&b);
    /* A slice predicted inside its frame, and no other kind. */
    if (b.over || (type != 2 && type != 7))
        return VIDFRM_E_VIDEO;
    if (vidfrm_dbits_ue(&b) != d->pps_id)
        return VIDFRM_E_VIDEO;
    vidfrm_dbits_skip(&b, d->frame_num_bits);
    if (kind == 5)
        vidfrm_dbits_ue(&b);                    /* idr_pic_id */
    if (d->order_kind == 0) {
        vidfrm_dbits_skip(&b, d->order_bits);
        if (d->order_bottom)
            vidfrm_dbits_se(&b);
    } else if (d->order_kind == 1 && !d->order_delta_zero) {
        vidfrm_dbits_se(&b);
        if (d->order_bottom)
            vidfrm_dbits_se(&b);
    }
    /* A second coding of a picture already read is stepped over. */
    if (d->redundant && vidfrm_dbits_ue(&b) != 0)
        return b.over ? VIDFRM_E_VIDEO : VIDFRM_OK;
    if (ref) {
        if (kind == 5) {
            vidfrm_dbits_skip(&b, 2);
        } else if (vidfrm_dbits_get(&b, 1)) {
            uint32_t what;

            /* What is to be done with pictures kept for others to rest
             * on, of which this decoder keeps none. */
            do {
                what = vidfrm_dbits_ue(&b);
                if (what == 1 || what == 3)
                    vidfrm_dbits_ue(&b);
                if (what == 2)
                    vidfrm_dbits_ue(&b);
                if (what == 3 || what == 6)
                    vidfrm_dbits_ue(&b);
                if (what == 4)
                    vidfrm_dbits_ue(&b);
            } while (what && !b.over);
        }
    }
    change = vidfrm_dbits_se(&b);
    memset(&s, 0, sizeof s);
    s.number = ++d->slices;
    s.qp     = d->qp_first + change;
    if (b.over || change < -51 || change > 51 || s.qp < 0 || s.qp > 51)
        return VIDFRM_E_VIDEO;
    if (d->filter_said) {
        uint32_t off = vidfrm_dbits_ue(&b);

        if (off > 2)
            return VIDFRM_E_VIDEO;
        s.filter.off = (uint8_t)off;
        if (off != 1) {
            int32_t alpha = vidfrm_dbits_se(&b), beta = vidfrm_dbits_se(&b);

            if (alpha < -6 || alpha > 6 || beta < -6 || beta > 6)
                return VIDFRM_E_VIDEO;
            s.filter.alpha = (int8_t)(2 * alpha);
            s.filter.beta  = (int8_t)(2 * beta);
        }
    }
    if (b.over)
        return VIDFRM_E_VIDEO;
    /* Macroblocks one after another until the slice has no more data. */
    for (mb = first; code == VIDFRM_OK; mb++) {
        if (mb >= total)
            return VIDFRM_E_VIDEO;
        code = macroblock(d, &b, &s, mb % d->wide, mb / d->wide);
        if (code == VIDFRM_OK && !vidfrm_dbits_more(&b))
            break;
    }
    return code;
}

int vidfrm_decoder_frame(vidfrm_decoder *d, const uint8_t *sample, size_t len,
                         unsigned length_bytes, vidfrm_planes *out)
{
    size_t at = 0, macroblocks;
    uint32_t y;
    int code;

    if (!d || !sample || !out || !out->y || length_bytes < 1 || length_bytes > 4
        || out->width != d->shown_wide || out->height != d->shown_high)
        return VIDFRM_E_ARGUMENT;
    macroblocks = (size_t)d->wide * d->high;
    memset(d->of, 0, macroblocks * sizeof *d->of);
    d->slices  = 0;
    d->decoded = 0;
    while (len - at >= length_bytes) {
        size_t unit = 0;
        unsigned i, kind;

        for (i = 0; i < length_bytes; i++)
            unit = (unit << 8) | sample[at + i];
        at += length_bytes;
        if (unit > len - at)
            return VIDFRM_E_VIDEO;
        if (unit) {
            if (sample[at] & 0x80)
                return VIDFRM_E_VIDEO;
            kind = sample[at] & 31u;
            /* A slice of a picture others rest on, or of one they do not.
             * A slice cut in parts is of another profile. Every other
             * kind of unit is stepped over. */
            if (kind == 1 || kind == 5) {
                code = slice_read(d, sample + at, unit);
                if (code != VIDFRM_OK)
                    return code;
            } else if (kind >= 2 && kind <= 4) {
                return VIDFRM_E_VIDEO;
            }
        }
        at += unit;
    }
    if (at != len || d->decoded != macroblocks)
        return VIDFRM_E_VIDEO;
    vidfrm_dfilter_frame(&d->picture, d->of, d->chroma_offset);
    for (y = 0; y < out->height; y++)
        memcpy(out->y + (size_t)y * out->width,
               d->picture.y + (size_t)(y + d->crop_top) * d->picture.width + d->crop_left, out->width);
    for (y = 0; y < out->height / 2; y++) {
        size_t from = (size_t)(y + d->crop_top / 2) * (d->picture.width / 2) + d->crop_left / 2;

        memcpy(out->cb + (size_t)y * (out->width / 2), d->picture.cb + from, out->width / 2);
        memcpy(out->cr + (size_t)y * (out->width / 2), d->picture.cr + from, out->width / 2);
    }
    return VIDFRM_OK;
}
