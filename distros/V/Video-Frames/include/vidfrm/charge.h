/* charge.h - what it costs, in the measure of the choice of mode, to say
 * a way of predicting that a block's neighbours did not predict: one
 * number for each quantiser.
 *
 * Each is 16 times 2 to the (QP - 12) / 6, rounded: the charge doubles
 * as the step of the quantiser does. The 16 was measured on the test
 * frames with tools/charge-measure.pl before any test pinned a file. */
#ifndef VIDFRM_CHARGE_H
#define VIDFRM_CHARGE_H

static const unsigned short vidfrm_charge[52] = {
       4,    4,    5,    6,    6,    7,    8,    9,   10,   11,   13,   14,
      16,   18,   20,   23,   25,   29,   32,   36,   40,   45,   51,   57,
      64,   72,   81,   91,  102,  114,  128,  144,  161,  181,  203,  228,
     256,  287,  323,  362,  406,  456,  512,  575,  645,  724,  813,  912,
    1024, 1149, 1290, 1448
};

#endif
