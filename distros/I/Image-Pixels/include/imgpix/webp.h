/* webp.h - the two streams a WebP file can hold, each read by itself.
 *
 * These are the parts that imgpix_webp_pixels (pixels.h) is made of, and
 * nothing else calls them. */
#ifndef IMGPIX_WEBP_H
#define IMGPIX_WEBP_H

#include <stddef.h>
#include <stdint.h>

/* A lossless stream (RFC 9649, section 3) WITHOUT its five bytes of header:
 * what follows them in a 'VP8L' chunk, and all of what a compressed 'ALPH'
 * chunk holds after its first byte. width by height pixels are written to
 * argb, each a number of four bytes: how solid it is in the highest, then
 * red, green and blue. The caller has seen to it that width * height * 4
 * bytes can be asked for.
 *   IMGPIX_E_IMAGE     not such a stream, or not a whole one
 *   IMGPIX_E_MEMORY    no memory for it */
int imgpix_vp8l_argb(const uint8_t *bytes, size_t len, uint32_t width, uint32_t height, uint32_t *argb);

/* A lossy picture as it is decoded: three planes, the light and two of
 * colour, the colour at half the size each way. The planes cover whole
 * macroblocks of 16 pixels, so wide and high may be more than the picture
 * is, and what is past width and height is not part of it. A pixel of light
 * is y[row * y_stride + column], and its colour is at half the row and half
 * the column in u and v. */
typedef struct {
    uint32_t width, height, wide, high;
    size_t   y_stride, c_stride;
    uint8_t *y, *u, *v;
    uint8_t *room[3];
    size_t   room_len[3];
} imgpix_vp8_frame;

/* The size a key frame of VP8 (RFC 6386) says it has, from its first ten
 * bytes. IMGPIX_E_IMAGE when it is not one that is shown. */
int imgpix_vp8_size(const uint8_t *bytes, size_t len, uint32_t *width, uint32_t *height);

/* The planes of a key frame: all that a 'VP8 ' chunk holds. The caller has
 * seen to it that the size is one it will hold. Nothing is left in out when
 * it refuses.
 *   IMGPIX_E_IMAGE     not a key frame, or not a whole one
 *   IMGPIX_E_MEMORY    no memory for it */
int imgpix_vp8_decode(const uint8_t *bytes, size_t len, imgpix_vp8_frame *out);

/* Wipes the planes and gives their memory back. */
void imgpix_vp8_free(imgpix_vp8_frame *frame);

#endif
