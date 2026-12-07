/* cavlc.h - the levels of a block as bits, in the standard's variable
 * length codes, and a macroblock in the standard's order. */
#ifndef VIDFRM_CAVLC_H
#define VIDFRM_CAVLC_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/bytes.h"
#include "vidfrm/predict.h"

/* The order a block's sixteen levels are written in. */
extern const uint8_t vidfrm_zigzag[16];

/* One block. levels are in the order they are written: sixteen, or the
 * fifteen after the first, or the four DC levels of a colour plane, and
 * most says which. nc is the count that picks the table: what the blocks
 * to the left and above had, or -1 for the four DC levels. Answers how
 * many levels are not nought, or under nought: -1 where the room ran out,
 * and -2 for a level too large for the standard's codes to say. */
int vidfrm_cavlc_block(vidfrm_bits *bits, const int16_t *levels, int most, int nc);

/* The rows of the code tables, for the count of which were written. */
#define VIDFRM_ROWS_TOKEN  (5 * 68)         /* five tables of coeff_token */
#define VIDFRM_ROWS_ZEROS  (15 * 16 + 3 * 4)/* total_zeros, and the colour DC's */
#define VIDFRM_ROWS_RUN    (7 * 15)         /* run_before */
#define VIDFRM_ROWS        (VIDFRM_ROWS_TOKEN + VIDFRM_ROWS_ZEROS + VIDFRM_ROWS_RUN)
/* Where rows is not NULL every row written from here on is counted in it.
 * One counter a process: for the tests. */
void vidfrm_cavlc_counted(uint32_t *rows);
/* Whether a row is one the tables have, and its code. */
int  vidfrm_cavlc_row_is(unsigned row);
void vidfrm_cavlc_row(unsigned row, unsigned *length, unsigned *bits);

/* A macroblock that was chosen, written at (across, down). counts holds,
 * for each plane, how many levels every 4 by 4 block of the frame had, and
 * is brought up to date. Answers as vidfrm_cavlc_block does, with 0 for a
 * macroblock that was written. */
typedef struct {
    uint8_t *luma, *cb, *cr;    /* a count for each block of each plane */
    uint32_t across;            /* macroblocks in a row */
} vidfrm_counts;

int vidfrm_macroblock_write(vidfrm_bits *bits, const vidfrm_macroblock *made, vidfrm_counts *counts,
                            uint32_t across, uint32_t down);
/* The counts of a macroblock of plain samples: sixteen for every block. */
void vidfrm_macroblock_plain(vidfrm_counts *counts, uint32_t across, uint32_t down);

#endif
