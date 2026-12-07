/* predict.h - prediction inside a frame, and the choice of how each
 * macroblock is predicted.
 *
 * A block is predicted from the samples above it and to its left as they
 * were rebuilt, and which of them are there decides which ways are open. */
#ifndef VIDFRM_PREDICT_H
#define VIDFRM_PREDICT_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/frame.h"

/* Which neighbours a block has. */
#define VIDFRM_ABOVE  1u
#define VIDFRM_LEFT   2u
#define VIDFRM_CORNER 4u

/* The nine ways of a 4 by 4 block, by the standard's numbers. above is the
 * four samples over the block and the four to their right. Where those
 * four are not there the caller has put the fourth sample in their place.
 * Answers 0, and writes nothing, where the way needs a neighbour that is
 * not there. */
int vidfrm_predict4(uint8_t out[16], int mode, const uint8_t above[8], const uint8_t left[4],
                    uint8_t corner, unsigned there);
/* The four ways of a 16 by 16 macroblock: vertical, horizontal, DC, plane. */
int vidfrm_predict16(uint8_t out[256], int mode, const uint8_t above[16], const uint8_t left[16],
                     uint8_t corner, unsigned there);
/* The four ways of a colour block of 8 by 8: DC, horizontal, vertical,
 * plane. */
int vidfrm_predict8(uint8_t out[64], int mode, const uint8_t above[8], const uint8_t left[8],
                    uint8_t corner, unsigned there);

/* The kinds of macroblock. */
#define VIDFRM_MB_4     0
#define VIDFRM_MB_16    1
#define VIDFRM_MB_PLAIN 2

/* A macroblock as it was chosen: how it is predicted and the levels of
 * every block. A block's levels are a row at a time from the top, and
 * blocks are in the standard's order, which goes round each quarter of
 * the macroblock in turn. */
typedef struct {
    int kind;
    int mode16;
    uint8_t mode4[16];
    uint8_t expected4[16];      /* the way each block's neighbours predict for it */
    int mode_chroma;
    int16_t dc[16];             /* a 16 by 16 macroblock's DC levels */
    int16_t luma[16][16];
    int16_t chroma_dc[2][16];   /* four each, with noughts after them */
    int16_t chroma[2][4][16];
    unsigned pattern;           /* coded_block_pattern */
    uint32_t cost16, cost4;     /* what the two ways cost, for the tests */
} vidfrm_macroblock;

/* Where each block of a macroblock is, in blocks from its corner. */
extern const uint8_t vidfrm_block_across[16], vidfrm_block_down[16];

/* The macroblock at (across, down) chosen by the rule of the contract:
 * made is filled, the samples it rebuilds to are written into rebuilt, and
 * the ways of its sixteen blocks into modes, which holds one for every
 * 4 by 4 block of the frame. It is never chosen as plain samples: that is
 * decided when its bits are counted. */
int vidfrm_choose(vidfrm_macroblock *made, const vidfrm_planes *source, vidfrm_planes *rebuilt,
                  uint8_t *modes, uint32_t across, uint32_t down, int qp);

/* For a measurement: 52 charges put in the place of the table's, one for
 * each quantiser, which must stay where they are while they are in use.
 * NULL puts the table's back. */
void vidfrm_choose_charges(const unsigned short *table);

#endif
