/* transform.h - the 4 by 4 integer transform, the two transforms of DC
 * coefficients, the quantiser and the way back. All whole numbers.
 *
 * A block is sixteen numbers, a row at a time from the top. */
#ifndef VIDFRM_TRANSFORM_H
#define VIDFRM_TRANSFORM_H

#include "vidfrm/vidfrm.h"

/* What is left of a block when its prediction is taken away, to
 * coefficients. */
void vidfrm_forward4(int16_t out[16], const int16_t left[16]);
/* Coefficients as vidfrm_restore gives them, back to what was left. */
void vidfrm_inverse4(int16_t out[16], const int16_t coefficients[16]);

/* The sixteen DC coefficients of a 16 by 16 macroblock, in place: forward
 * to what is quantised, and from levels back to coefficients, scaled. */
void vidfrm_dc16_forward(int16_t dc[16]);
void vidfrm_dc16_inverse(int16_t dc[16], int qp);
/* The four of a colour plane. qp is the colour quantiser. */
void vidfrm_dc2_forward(int16_t dc[4]);
void vidfrm_dc2_inverse(int16_t dc[4], int qp);

/* Coefficients to levels. dc is 0 for a block of its own and 1 for a
 * block of DC coefficients, sixteen or four with noughts after them.
 * Answers how many levels are not nought. */
int  vidfrm_quantise(int16_t levels[16], const int16_t coefficients[16], int qp, int dc);
/* Levels of a block of its own back to coefficients. DC coefficients go
 * back through the two functions above, which scale them. */
void vidfrm_restore(int16_t coefficients[16], const int16_t levels[16], int qp);

/* The colour quantiser of a luma one. */
int  vidfrm_qp_chroma(int qp);

/* The largest number any of these has kept since it was last asked, where
 * the engine was built with VIDFRM_MEASURE, and the asking sets it to 0.
 * -1 where it was not. For the harness. */
int32_t vidfrm_transform_largest(void);

#endif
