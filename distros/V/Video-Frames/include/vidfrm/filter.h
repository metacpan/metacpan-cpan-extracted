/* filter.h - the loop filter, which smooths the edges of blocks once a
 * frame is rebuilt. */
#ifndef VIDFRM_FILTER_H
#define VIDFRM_FILTER_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/frame.h"

/* A whole frame of macroblocks that were each predicted inside it, in
 * place. qp holds the quantiser of each macroblock, and 0 for one of
 * plain samples. */
void vidfrm_filter_frame(vidfrm_planes *rebuilt, const uint8_t *qp);

#endif
