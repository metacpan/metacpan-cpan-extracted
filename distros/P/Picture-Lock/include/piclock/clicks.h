/* clicks.h - clicks on an image as a secret.
 *
 * A click is a pixel of the image as stored, x from the left and y from the
 * top, from 0. A later click within radius pixels of an enrolled one, on
 * both axes, counts as the same click, and one pixel further does not.
 *
 * That is done by giving every click a square cell of side 2 * radius + 1
 * with the click at its centre. The grid that puts the click there is shifted
 * from the image's corner by an offset, one for each click and axis, which
 * is stored in the clear. What is secret is the cell: it is carried in the
 * encoding as its corner, the pixel its left or top edge is on. */
#ifndef PICLOCK_CLICKS_H
#define PICLOCK_CLICKS_H

#include <stddef.h>
#include <stdint.h>

#define PICLOCK_CLICKS_MIN        4
#define PICLOCK_CLICKS_MAX        16
#define PICLOCK_CLICKS_PLACES     3
#define PICLOCK_CLICKS_RADIUS_MAX 65535
#define PICLOCK_CLICKS_VERSION    1

/* The encoding of n clicks: five 32 bit numbers, then two for each click. */
#define PICLOCK_CLICKS_ENCODED(n)  (20 + 8 * (size_t)(n))
#define PICLOCK_CLICKS_ENCODED_MAX PICLOCK_CLICKS_ENCODED(PICLOCK_CLICKS_MAX)

/* As given: when it is not an enrolment a click may be anywhere, outside the
 * image included. */
typedef struct {
    int64_t x, y;
} piclock_click;

/* Each under 2 * radius + 1. */
typedef struct {
    uint32_t x, y;
} piclock_offset;

/* PROVISIONAL, until a radius has been measured on people. A radius a
 * header or a stored password may hold is one of 0, 1, 4, 13, 40, 121, 364,
 * 1093, 3280, 9841 and 29524, so that the side of a cell is a power of 3
 * (keys.h says why). This is the one of those nearest a hundredth of the
 * longer side, nearest by ratio, never under 4 unless sixteen cells of it
 * would not fit along that side, and then the largest that does fit. */
uint32_t piclock_clicks_default_radius(uint32_t width, uint32_t height);

/* Enrolment. Writes one offset for each click, and the encoding, which is
 * PICLOCK_CLICKS_ENCODED(count) bytes. Refuses, in this order:
 *   PICLOCK_E_ARGUMENT       width or height not from 1 to the longest side
 *                            an image may have, or radius over the largest
 *   PICLOCK_E_CLICK_COUNT    count not from 4 to 16
 *   PICLOCK_E_CLICK_OUTSIDE  a click not on the image
 *   PICLOCK_E_CLICK_PLACES   no three of the clicks are three different
 *                            places. Two clicks are one place when they are
 *                            within radius of each other on both axes. The
 *                            order of the clicks has no part in it
 * Nothing is written when it refuses. */
int piclock_clicks_enrol(const piclock_click *clicks, size_t count,
                         uint32_t width, uint32_t height, uint32_t radius,
                         piclock_offset *offsets, uint8_t *encoded);

/* Later: the encoding these clicks give under the stored offsets. It is the
 * enrolled encoding exactly when every click is within radius of its
 * enrolled click on both axes, in the same order. Refuses:
 *   PICLOCK_E_ARGUMENT       as above, or a stored offset not under
 *                            2 * radius + 1
 *   PICLOCK_E_CLICK_COUNT    count not from 4 to 16
 * A click off the image is not refused. It is encoded as a corner no
 * enrolment gives, so it matches nothing. Nothing is written when it
 * refuses. */
int piclock_clicks_locate(const piclock_click *clicks, size_t count,
                          uint32_t width, uint32_t height, uint32_t radius,
                          const piclock_offset *offsets, uint8_t *encoded);

/* ONE PICTURE OF A SET. A file may open with more than one picture, each
 * with clicks of its own, and then the rules above are the set's and not
 * each picture's: a picture of a set takes 1 to 16 clicks, and it is the set
 * that takes 4 at the least and three different places (keys.h). These two
 * are the two above for such a picture. They refuse a count that is not from
 * 1 to 16, and enrolment has no rule of places. */
int piclock_clicks_enrol_part(const piclock_click *clicks, size_t count,
                              uint32_t width, uint32_t height, uint32_t radius,
                              piclock_offset *offsets, uint8_t *encoded);
int piclock_clicks_locate_part(const piclock_click *clicks, size_t count,
                               uint32_t width, uint32_t height, uint32_t radius,
                               const piclock_offset *offsets, uint8_t *encoded);

/* How many of these clicks are different places, counted as far as three: no
 * two of them within radius of each other on both axes. 0 for no clicks. */
int piclock_clicks_places(const piclock_click *clicks, size_t count, uint32_t radius);

/* Clicks spelt as text, so that they fit where a text password goes:
 *
 *     412,96 1310,540 88,901 960,333 1702,77
 *
 * A pair is two numbers with a comma between them, and one space stands
 * between pairs. A number is 0, or a digit from 1 to 9 and up to seven more
 * digits. There is no sign, no point, no leading zero and nothing before the
 * first pair or after the last, so clicks have one spelling.
 *
 * Writes the first room of them and says how many there were, so that too
 * many is for whoever counts them to refuse. PICLOCK_E_CLICK_TEXT for text
 * that is not of this form, and then what was written is wiped. */
int piclock_clicks_parse(const char *text, size_t len,
                         piclock_click *clicks, size_t room, size_t *count);

#endif
