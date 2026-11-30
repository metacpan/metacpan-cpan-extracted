/* pixels.h - a picture as pixels, so that it can be drawn for a person to
 * click on.
 *
 * NOTHING HERE IS IN ANY KEY. A picture is its bytes and is hashed as its
 * bytes (image.h): two programs need not agree on what a JPEG's pixels are,
 * and nothing that locks or unlocks asks. This is the other use of a
 * picture, which is to be looked at.
 *
 * The decoders are not this engine's own. They are those of Image::Pixels,
 * and every call here goes through the table that module hands over when
 * Picture::Lock loads. imgpix_abi.h, which that module installs, says what
 * the table holds.
 *
 * THE TABLE MAY NOT BE THERE. Nothing that locks or unlocks draws a picture,
 * so Picture::Lock loads without Image::Pixels, and with one that is older
 * than the header this was compiled against. A decoder is then never
 * between a person and a file they locked. What cannot be done without it
 * is the showing of a picture, and whatever shows one asks
 * piclock_pixels_here first and says piclock_pixels_missing where the
 * answer is no. */
#ifndef PICLOCK_PIXELS_H
#define PICLOCK_PIXELS_H

#include <stddef.h>
#include <stdint.h>

#include "imgpix_abi.h"

/* The most pixels a picture is drawn with when no other number is given:
 * the table's own number, 64 million, which is 256 MiB as they are held. */
#define PICLOCK_PIXELS_MOST IMGPIX_ABI_MOST

/* Four bytes a pixel, a row at a time from the top: red, green, blue, and
 * how solid it is, 255 for wholly and 0 for not at all. width and height are
 * the picture AS STORED, which is what clicks are counted on: a picture that
 * says it is to be shown turned is not turned here.
 *
 * It is the table's own structure. Its fourth member, format, is the kind
 * of file the bytes were taken for, and nothing in this engine reads it.
 * rgba is Image::Pixels' memory: it is given back with piclock_pixels_free
 * and in no other way. */
typedef imgpix_abi_pixels piclock_pixels;

/* The table is given, or with NULL taken away. PICLOCK_OK, or
 * PICLOCK_E_ARGUMENT for a table of a version below the one this was
 * compiled against and for one too short to hold every member that is
 * called here. A table that is refused is not kept, and what was there
 * before stands. One a process and not guarded: it is set before any other
 * thread runs, by the binding as it loads, and by a program with no perl in
 * it first of all. */
int piclock_set_pixels(const imgpix_abi *table);

/* Whether there is a table, which is whether a picture can be drawn at
 * all. */
int piclock_pixels_here(void);

/* Why not, in words, for whoever was asked to show a picture and cannot.
 * Never NULL, and not the caller's to free or to change. */
const char *piclock_pixels_missing(void);

/* The pixels of a picture from the bytes of its file: a PNG, a JPEG, a GIF
 * (its first frame), a BMP or a WebP (its first frame).
 *   PICLOCK_E_ARGUMENT  a NULL
 *   PICLOCK_E_IMAGE     not one of those, or not a whole one, or one of a
 *                       kind that is not drawn (a JPEG that is lossless or
 *                       arithmetic coded, or of 12 bits). And every picture
 *                       there is, where there is no table
 *   PICLOCK_E_MEMORY    more than most pixels, or no memory for them
 * Nothing is left in out when it refuses. The answers are this engine's own
 * numbers, which are not the table's. */
int piclock_pixels_decode(const uint8_t *bytes, size_t len, uint64_t most, piclock_pixels *out);

/* The same for a file, read whole by Image::Pixels, which wipes what it
 * read. PICLOCK_E_FILE when it cannot be read, with errno as the system
 * left it. */
int piclock_pixels_file(const char *path, uint64_t most, piclock_pixels *out);

/* Gives the pixels back to Image::Pixels, which wipes them first, and
 * leaves p empty. Nothing is done for a NULL or for a p that is empty. */
void piclock_pixels_free(piclock_pixels *p);

#endif
