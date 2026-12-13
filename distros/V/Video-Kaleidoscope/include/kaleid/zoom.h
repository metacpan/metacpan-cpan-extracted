/* zoom.h - realms inside realms, and a frame that goes into them.
 *
 * A realm is a ring of the frame about its middle. Inside each is the
 * next, so many times smaller. As the frame goes in, every ring grows by
 * the same part each frame, and when a realm's time is up each ring is
 * where the ring outside it was. Lengths across the frame are in half
 * pixels from its middle, so that the middle of a pixel is a whole
 * number each way. */
#ifndef KALEID_ZOOM_H
#define KALEID_ZOOM_H

#include "kaleid/kaleid.h"

/* The most rings that are told apart at one frame. What is inside the
 * innermost of them is drawn as that one goes on to the middle. */
#define KALEID_RINGS_MOST 8
/* How far out a realm reaches in its own lengths, 16.16, where it meets
 * the realm outside it. */
#define KALEID_REALM_REACH 81920

/* The rings at one moment. */
typedef struct {
    unsigned rings;
    /* The outer edge of each ring but the first, which is past the
     * corners of the frame: in 65,536ths of a half pixel, and its square
     * in half pixels, rounded down. */
    int64_t  out[KALEID_RINGS_MOST];
    uint64_t within[KALEID_RINGS_MOST];
    /* A pixel in the lengths of the realm in each ring, 16.16. */
    int32_t  edge[KALEID_RINGS_MOST];
    /* Half the width of the ink line between two rings, in 65,536ths of
     * a half pixel. */
    int64_t  line;
} kaleid_zoomed;

/* The rings of a frame so wide and so high, where each realm is 2 to the
 * power of bits times the one inside it, and the frame is so far through
 * a realm's time: a part of 65,536. */
int kaleid_zoom_at(kaleid_zoomed *z, uint32_t wide, uint32_t high, unsigned bits, uint32_t part);
/* The ring a place is in, where the place is in that realm's own lengths,
 * and how much of it is the ink line between two rings, of 256. */
unsigned kaleid_zoom_ring(const kaleid_zoomed *z, int32_t across, int32_t up, int32_t *x, int32_t *y, uint32_t *inked);

#endif
