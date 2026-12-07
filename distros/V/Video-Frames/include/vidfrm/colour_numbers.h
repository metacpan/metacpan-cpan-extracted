/* Written by tools/colour-numbers.pl. Do not edit.
 *
 * BT.709 in the limited range, each number its true value times 65,536. */
#ifndef VIDFRM_COLOUR_NUMBERS_H
#define VIDFRM_COLOUR_NUMBERS_H

/* Red, green and blue to Y, to Cb and to Cr. */
#define VIDFRM_Y_R   11966
#define VIDFRM_Y_G   40254
#define VIDFRM_Y_B   4064
#define VIDFRM_CB_R  (-6596)
#define VIDFRM_CB_G  (-22189)
#define VIDFRM_CB_B  28785
#define VIDFRM_CR_R  28784
#define VIDFRM_CR_G  (-26145)
#define VIDFRM_CR_B  (-2639)

/* Y, Cb and Cr back to red, to green and to blue. */
#define VIDFRM_R_Y   76309
#define VIDFRM_R_CB  0
#define VIDFRM_R_CR  117489
#define VIDFRM_G_Y   76309
#define VIDFRM_G_CB  (-13975)
#define VIDFRM_G_CR  (-34925)
#define VIDFRM_B_Y   76309
#define VIDFRM_B_CB  138438
#define VIDFRM_B_CR  0

#endif
