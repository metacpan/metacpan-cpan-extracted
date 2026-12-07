#include "vidfrm/cavlc.h"
#include "vidfrm/stream.h"

#include <string.h>

/* The standard's Table 9-4, for a macroblock predicted inside its frame:
 * the coded_block_pattern that each code number stands for. */
static const uint8_t pattern_of[48] = {
    47, 31, 15,  0, 23, 27, 29, 30,  7, 11, 13, 14, 39, 43, 45, 46,
    16,  3,  5, 10, 12, 19, 21, 26, 28, 35, 37, 42, 44,  1,  2,  4,
     8, 17, 18, 20, 24,  6,  9, 22, 25, 32, 33, 34, 36, 40, 38, 41
};

/* The count that picks a block's table: the mean of the counts of the
 * blocks to its left and above, rounded up, or the one that is there, or
 * 0 where neither is. */
static int context(const uint8_t *counts, size_t wide, uint32_t bx, uint32_t by)
{
    if (bx > 0 && by > 0)
        return (counts[(size_t)by * wide + bx - 1] + counts[(size_t)(by - 1) * wide + bx] + 1) >> 1;
    if (bx > 0)
        return counts[(size_t)by * wide + bx - 1];
    if (by > 0)
        return counts[(size_t)(by - 1) * wide + bx];
    return 0;
}

void vidfrm_macroblock_plain(vidfrm_counts *counts, uint32_t across, uint32_t down)
{
    size_t wide = (size_t)counts->across * 4;
    int row;

    for (row = 0; row < 4; row++)
        memset(counts->luma + ((size_t)down * 4 + row) * wide + (size_t)across * 4, 16, 4);
    for (row = 0; row < 2; row++) {
        memset(counts->cb + ((size_t)down * 2 + row) * (wide / 2) + (size_t)across * 2, 16, 2);
        memset(counts->cr + ((size_t)down * 2 + row) * (wide / 2) + (size_t)across * 2, 16, 2);
    }
}

int vidfrm_macroblock_write(vidfrm_bits *bits, const vidfrm_macroblock *made, vidfrm_counts *counts,
                            uint32_t across, uint32_t down)
{
    size_t wide = (size_t)counts->across * 4;
    unsigned luma = made->pattern & 15, chroma = made->pattern >> 4;
    int16_t scanned[16];
    int put = VIDFRM_OK, block, plane, i, said;

    if (made->kind == VIDFRM_MB_16) {
        put |= vidfrm_put_ue(bits, 1 + (unsigned)made->mode16 + 4 * chroma + (luma ? 12 : 0));
    } else {
        put |= vidfrm_put_ue(bits, 0);
        for (block = 0; block < 16; block++) {
            int mode = made->mode4[block], expected = made->expected4[block];

            if (mode == expected)
                put |= vidfrm_bits_put(bits, 1, 1);
            else
                put |= vidfrm_bits_put(bits, (uint32_t)(mode < expected ? mode : mode - 1), 4);
        }
    }
    put |= vidfrm_put_ue(bits, (unsigned)made->mode_chroma);
    if (made->kind == VIDFRM_MB_4) {
        for (i = 0; pattern_of[i] != made->pattern; i++)
            ;
        put |= vidfrm_put_ue(bits, (unsigned)i);
    }
    if (made->pattern || made->kind == VIDFRM_MB_16)
        put |= vidfrm_put_se(bits, 0);          /* mb_qp_delta */
    if (made->kind == VIDFRM_MB_16) {
        /* The DC levels are written whatever else is, and from the count
         * of the first block's neighbours. */
        for (i = 0; i < 16; i++)
            scanned[i] = made->dc[vidfrm_zigzag[i]];
        said = vidfrm_cavlc_block(bits, scanned, 16, context(counts->luma, wide, across * 4, down * 4));
        if (said < 0)
            return said;
    }
    for (block = 0; block < 16; block++) {
        uint32_t bx = across * 4 + vidfrm_block_across[block], by = down * 4 + vidfrm_block_down[block];

        said = 0;
        if (luma & (1u << (block / 4))) {
            for (i = 0; i < 16; i++)
                scanned[i] = made->luma[block][vidfrm_zigzag[i]];
            if (made->kind == VIDFRM_MB_16)
                said = vidfrm_cavlc_block(bits, scanned + 1, 15, context(counts->luma, wide, bx, by));
            else
                said = vidfrm_cavlc_block(bits, scanned, 16, context(counts->luma, wide, bx, by));
            if (said < 0)
                return said;
        }
        counts->luma[(size_t)by * wide + bx] = (uint8_t)said;
    }
    if (chroma)
        for (plane = 0; plane < 2; plane++) {
            said = vidfrm_cavlc_block(bits, made->chroma_dc[plane], 4, -1);
            if (said < 0)
                return said;
        }
    for (plane = 0; plane < 2; plane++) {
        uint8_t *held = plane ? counts->cr : counts->cb;

        for (block = 0; block < 4; block++) {
            uint32_t bx = across * 2 + (unsigned)(block & 1), by = down * 2 + (unsigned)(block >> 1);

            said = 0;
            if (chroma == 2) {
                for (i = 0; i < 16; i++)
                    scanned[i] = made->chroma[plane][block][vidfrm_zigzag[i]];
                said = vidfrm_cavlc_block(bits, scanned + 1, 15, context(held, wide / 2, bx, by));
                if (said < 0)
                    return said;
            }
            held[(size_t)by * (wide / 2) + bx] = (uint8_t)said;
        }
    }
    return put == VIDFRM_OK && !bits->full ? 0 : -1;
}
