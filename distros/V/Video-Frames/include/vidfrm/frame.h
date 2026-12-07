/* frame.h - a frame as pixels and as planes.
 *
 * A frame comes in as RGBA, four bytes a pixel, rows from the top, and the
 * fourth byte is not read. It is coded as three planes: Y for every pixel,
 * and Cb and Cr for every 2 by 2 block of them. BT.709, limited range. */
#ifndef VIDFRM_FRAME_H
#define VIDFRM_FRAME_H

#include "vidfrm/vidfrm.h"

/* width * height bytes of y, and a quarter as many each of cb and cr. The
 * three are one block of memory that begins at y. */
typedef struct {
    uint32_t width, height;
    uint8_t *y, *cb, *cr;
} vidfrm_planes;

/* The sides a frame may have: each even, from 16 to 4096. */
#define VIDFRM_SIDE_LEAST 16
#define VIDFRM_SIDE_MOST  4096

int  vidfrm_size_allowed(uint32_t width, uint32_t height);

/* Planes of a size, their samples not yet written. On a refusal p holds
 * noughts. */
int  vidfrm_planes_make(vidfrm_planes *p, uint32_t width, uint32_t height);
void vidfrm_planes_free(vidfrm_planes *p);

/* The planes of a frame of p's own size. */
int  vidfrm_planes_from_rgba(vidfrm_planes *p, const uint8_t *rgba);
/* The frame of planes, into width * height * 4 bytes of the caller's. */
void vidfrm_rgba_from_planes(uint8_t *rgba, const vidfrm_planes *p);

/* shown brought to coded's size, which is each side of shown taken up to a
 * multiple of 16, by repeating the last column and then the last row. */
int  vidfrm_planes_filled(vidfrm_planes *coded, const vidfrm_planes *shown);

/* A side taken up to a multiple of 16. */
#define VIDFRM_SIDE_CODED(side) (((side) + 15u) & ~15u)

#endif
