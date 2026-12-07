/* stream.h - the H.264 stream outside its macroblocks: the codes numbers
 * are written in, a NAL unit, the two parameter sets, the level, the
 * head of a slice, and a macroblock of plain samples. */
#ifndef VIDFRM_STREAM_H
#define VIDFRM_STREAM_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/bytes.h"
#include "vidfrm/frame.h"

/* How a video is made. A member of 0 asks for this module's own choice:
 * a rate of 30 to 1, a quality of 70, coding 1. */
typedef struct {
    uint32_t width, height;         /* as shown: each even, 16 to 4096 */
    uint32_t rate_upper, rate_lower;/* frames a second, as a fraction */
    uint32_t frames;                /* how many there will be */
    uint32_t quality;               /* 1 to 100 */
    uint32_t coding;                /* 1 */
} vidfrm_how;

#define VIDFRM_RATE_DEFAULT    30
#define VIDFRM_QUALITY_DEFAULT 70
#define VIDFRM_CODING          1

/* The choices filled in, and every member held to what it may be. */
int vidfrm_how_settled(vidfrm_how *how);

/* Exp-Golomb codes. The unsigned one takes 0 to 2**32 - 2, and the signed
 * one every number but the lowest that 32 bits hold. */
int vidfrm_put_ue(vidfrm_bits *bits, uint32_t number);
int vidfrm_put_se(vidfrm_bits *bits, int32_t number);

/* The kinds of NAL unit written here. */
#define VIDFRM_NAL_IDR 5
#define VIDFRM_NAL_SPS 7
#define VIDFRM_NAL_PPS 8

/* A NAL unit begun in out: its one byte of head, and a writer that from
 * there keeps a start code from appearing. Ended, it has the bit of 1 and
 * the noughts that bring it to a whole byte. */
int vidfrm_nal_begin(vidfrm_bits *bits, vidfrm_bytes *out, unsigned kind);
int vidfrm_nal_end(vidfrm_bits *bits);

/* The two parameter sets, each a whole NAL unit. The level is the fourth
 * byte of the first, whatever its value. */
#define VIDFRM_SETS_ROOM 64
#define VIDFRM_SPS_LEVEL_AT 3
int vidfrm_sps_write(vidfrm_bytes *out, const vidfrm_how *how, unsigned level);
int vidfrm_pps_write(vidfrm_bytes *out, const vidfrm_how *how);

/* The lowest level of the standard's Table A-1 that holds a frame of so
 * many macroblocks each way, at such a rate, with so many bits in its
 * busiest second. Ten times the level: 32 is level 3.2. */
unsigned vidfrm_level(uint32_t across, uint32_t down, uint32_t rate_upper, uint32_t rate_lower, uint64_t bits_a_second);
/* How many levels the table has, and each of its rows, for the tests. */
#define VIDFRM_LEVELS 19
void vidfrm_level_row(unsigned row, uint32_t limits[5]);

/* The head of the one slice of frame number `number`, begun in out. filter
 * says whether a decoder is to run the loop filter. */
int vidfrm_slice_begin(vidfrm_bits *bits, vidfrm_bytes *out, uint32_t number, int filter);
/* The macroblock at (across, down) of coded planes, as plain samples. */
int vidfrm_slice_plain(vidfrm_bits *bits, const vidfrm_planes *coded, uint32_t across, uint32_t down);
int vidfrm_slice_end(vidfrm_bits *bits);

/* The most bytes a coded frame of so many macroblocks takes: 400 a
 * macroblock, half as much again for guarding bytes, its head, and room
 * for one macroblock that is written, found to be over its 3,200 bits and
 * taken back. */
#define VIDFRM_FRAME_ROOM(macroblocks) ((size_t)(macroblocks) * 600 + 4096)
/* The most bits the standard lets a macroblock take. */
#define VIDFRM_MACROBLOCK_MOST 3200

/* The quantiser of a quality, 12 to 47, or -1 for a quality that is none. */
int vidfrm_qp_of_quality(uint32_t quality);

#endif
