/* colour.h - colours read from text, and a pixel held as how much of each
 * given colour it has.
 *
 * A pixel is never held as a colour until the last step. It is whole
 * weights, one for each colour given, that sum to 65,536. Whatever is
 * drawn over it changes those weights and never their sum. */
#ifndef KALEID_COLOUR_H
#define KALEID_COLOUR_H

#include "kaleid/kaleid.h"

#define KALEID_COLOURS_LEAST 2
#define KALEID_COLOURS_MOST  16
/* Two more are held beside the colours given: ink, which outlines a shape
 * and shades it, and light, which a shape glows to. In a palette they are
 * the two after the last colour given. */
#define KALEID_COLOURS_HELD  (KALEID_COLOURS_MOST + 2)
#define KALEID_WEIGHTS_SUM   65536

typedef struct { uint32_t count; uint8_t rgb[KALEID_COLOURS_HELD][3]; } kaleid_colours;
typedef struct { uint32_t of[KALEID_COLOURS_HELD]; } kaleid_weights;

/* The colours given with ink and light after them: what a picture is
 * drawn in. Answers 0 where there are more colours than may be given. */
int  kaleid_palette(kaleid_colours *palette, const kaleid_colours *given);

/* Three or six hex digits, in letters of either size, with or without a #
 * before them. A colour of three digits has each digit doubled. Answers 1
 * for text that is a colour and 0 for text that is none. */
int  kaleid_colour_read(uint8_t rgb[3], const char *text, size_t len);
/* All of the first colour at part 0 and all of the second at 256. */
void kaleid_weights_between(kaleid_weights *w, uint32_t count, unsigned first, unsigned second, uint32_t part);
/* `over` laid on w with a cover of 0 to 256. Each weight becomes (its own
 * times 256 less the cover, plus the other's times the cover) over 256,
 * rounded down, and what the rounding leaves short of the sum is added to
 * the largest weight, the earlier of equals. */
void kaleid_weights_mix(kaleid_weights *w, const kaleid_weights *over, uint32_t cover, uint32_t count);
/* A byte is the weights times that byte of each colour, summed, plus
 * 32,768, over 65,536 rounded down. The fourth byte is 255. */
void kaleid_weights_pixel(uint8_t rgba[4], const kaleid_weights *w, const kaleid_colours *colours);

#endif
