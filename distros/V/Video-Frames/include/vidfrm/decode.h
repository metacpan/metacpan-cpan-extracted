/* decode.h - frames out of H.264: the decoder that reads back what was
 * written, and what other encoders wrote.
 *
 * It is the check on the encoder, and shares nothing with it: its files
 * include vidfrm.h, frame.h and this header, and no other of the engine's.
 *
 * What it reads is baseline video whose every frame is predicted inside
 * itself: profile_idc 66, frames and not fields, one slice group, intra
 * slices, one or many to a picture, any quantiser and any change of it
 * between macroblocks, the loop filter on, off, or off across slices,
 * cropping on any side. What it has no use for it steps over. The rest it
 * refuses with VIDFRM_E_VIDEO. */
#ifndef VIDFRM_DECODE_H
#define VIDFRM_DECODE_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/frame.h"

typedef struct vidfrm_decoder vidfrm_decoder;

/* A decoder for the video the two parameter sets describe, each a whole
 * NAL unit. most is the most pixels of a frame the caller will hold. All
 * the memory it will use is asked for here. */
int  vidfrm_decoder_make(vidfrm_decoder **out, const uint8_t *sps, size_t sps_len,
                         const uint8_t *pps, size_t pps_len, uint64_t most);
/* The size its frames are shown at. */
void vidfrm_decoder_size(const vidfrm_decoder *d, uint32_t *width, uint32_t *height);
/* One frame. sample is NAL units, each behind a length of length_bytes
 * bytes, as an MP4 holds them. out is planes of the size shown. */
int  vidfrm_decoder_frame(vidfrm_decoder *d, const uint8_t *sample, size_t len,
                          unsigned length_bytes, vidfrm_planes *out);
void vidfrm_decoder_free(vidfrm_decoder *d);

/* ---- the decoder's own parts, for its own files ----------------------------- */

/* Bits read out of a NAL unit, the first bit of a byte the highest. The
 * byte that kept a start code from appearing is taken out as it goes. It
 * never reads past its bytes: past the unit's last bit of data every bit
 * is a nought, and over is set. */
typedef struct {
    const uint8_t *at;
    size_t len, next;
    unsigned zeros;
    uint64_t cache;
    unsigned have;
    uint64_t used, data;
    int over;
} vidfrm_dbits;

void     vidfrm_dbits_begin(vidfrm_dbits *b, const uint8_t *at, size_t len);
uint32_t vidfrm_dbits_peek(vidfrm_dbits *b, unsigned count);
void     vidfrm_dbits_skip(vidfrm_dbits *b, unsigned count);
uint32_t vidfrm_dbits_get(vidfrm_dbits *b, unsigned count);
uint32_t vidfrm_dbits_ue(vidfrm_dbits *b);
int32_t  vidfrm_dbits_se(vidfrm_dbits *b);
void     vidfrm_dbits_whole(vidfrm_dbits *b);
int      vidfrm_dbits_more(const vidfrm_dbits *b);

/* The levels of one block, into the order they were written in: sixteen,
 * fifteen or four of them, the rest left as noughts. nc picks the table,
 * and is -1 for the four DC levels of a colour plane. Answers how many are
 * not nought, or -1 for bits that are no block. */
int vidfrm_dblock(vidfrm_dbits *b, int32_t levels[16], int most, int nc);
/* The order levels are written in, as places in a block. */
extern const uint8_t vidfrm_dscan[16];
/* The coded_block_pattern of a code number, or -1. */
int vidfrm_dpattern(uint32_t code);
/* For the harness, which holds these tables to the encoder's: the code
 * for a row, as its length and its bits, or a length of 0. kind is 0 for
 * coeff_token (table 0 to 2 by nC, 4 for the colour DC), 1 for total_zeros
 * (table is the count of levels less 1), 2 for the colour DC's
 * total_zeros, 3 for run_before. */
void vidfrm_dcode(int kind, int table, int value, unsigned *length, unsigned *bits);

/* Which neighbours a block has. RIGHT is the four samples above and to
 * the right of a 4 by 4 block. */
#define VIDFRM_D_ABOVE  1u
#define VIDFRM_D_LEFT   2u
#define VIDFRM_D_CORNER 4u
#define VIDFRM_D_RIGHT  8u

/* A block predicted where it stands in a picture, from the samples round
 * it. Answers 0 for a way that needs a neighbour that is not there, or
 * that is no way at all. */
int  vidfrm_dpredict4(uint8_t *at, size_t stride, unsigned mode, unsigned there);
int  vidfrm_dpredict16(uint8_t *at, size_t stride, unsigned mode, unsigned there);
int  vidfrm_dpredict8(uint8_t *at, size_t stride, unsigned mode, unsigned there);
/* Levels to coefficients, from place `from` on. */
void vidfrm_dscale(int32_t block[16], int qp, int from);
/* DC levels to coefficients: the sixteen of a macroblock, and the four of
 * a colour plane, where qp is the colour quantiser. */
void vidfrm_ddc16(int32_t dc[16], int qp);
void vidfrm_ddc2(int32_t dc[4], int qp);
/* Coefficients through the transform's way back, added to the block that
 * stands at `at`. */
void vidfrm_dadd(uint8_t *at, size_t stride, const int32_t block[16]);
/* The colour quantiser of a luma one and the stream's offset. */
int  vidfrm_dqp_chroma(int qp, int offset);

/* What the filter needs to know of each macroblock. */
typedef struct {
    uint32_t slice;         /* which slice it came in, from 1 */
    uint8_t qp;             /* 0 for plain samples */
    uint8_t off;            /* disable_deblocking_filter_idc */
    int8_t alpha, beta;     /* the slice's two offsets, doubled */
} vidfrm_dfilter;

void vidfrm_dfilter_frame(vidfrm_planes *picture, const vidfrm_dfilter *of, int chroma_offset);

#endif
