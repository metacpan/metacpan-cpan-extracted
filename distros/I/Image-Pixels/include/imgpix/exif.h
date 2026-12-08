/* exif.h - the few things read out of an Exif block: how the picture is to
 * be turned, when and where and with what it was taken.
 *
 * An Exif block is a TIFF: a header of eight bytes and directories of
 * entries, each a tag, a type, a count and a value or where the value is.
 * Three directories are read, each once: the first, and the two the first
 * may point at, the camera's and the place's. Nothing else in the block is
 * followed, so the reading ends however the block is made, and it asks for
 * no memory.
 *
 * Every byte is read as a stranger's. An entry that is not of the type and
 * the count its tag has, or whose value does not lie inside the block, is
 * as if it were not there. Of two entries with one tag the first decides,
 * as the size reader of image.c has it for the one tag it reads. */
#ifndef IMGPIX_EXIF_H
#define IMGPIX_EXIF_H

#include <stddef.h>
#include <stdint.h>

/* What was read. Everything in it is a number of 32 bits, and what was not
 * there says so by what it holds, with nothing beside it to say so:
 *
 *   a plain number that is 0 was not there
 *   a pair is one number over another, and one with nothing under it was
 *     not there
 *   a text is where it begins in the bytes that were handed over and how
 *     long it is, and one of no length was not there
 *
 * No text is copied: the two numbers point into the caller's own bytes. */
typedef struct {
    uint32_t orientation;         /* 1 to 8, as image.h has them */
    uint32_t resolution_unit;     /* 1 for none, 2 for an inch, 3 for a centimetre */
    uint32_t iso;
    uint32_t pixel_width, pixel_height;
    uint32_t x_resolution[2], y_resolution[2];
    uint32_t exposure_time[2];    /* seconds */
    uint32_t f_number[2];
    uint32_t focal_length[2];     /* millimetres */
    uint32_t altitude[2];         /* metres, and below says which side of the sea */
    /* Degrees, minutes and seconds, each a pair. No degree is more than 90
     * of latitude or 180 of longitude, and no minute or second more than
     * 60. south and west say which way they are counted. */
    uint32_t latitude[6], longitude[6];
    uint32_t south, west, below;
    uint32_t make[2], model[2], software[2];
    uint32_t date[2], date_original[2], date_digitized[2];
    uint32_t artist[2], copyright[2], description[2], lens[2];
} imgpix_exif;

/* What an Exif block says, of the things above. The block is as meta.h
 * gives one, from its byte order mark, and one that still has the six bytes
 * "Exif\0\0" of a JPEG before it is read as well.
 *   IMGPIX_E_ARGUMENT  a NULL
 *   IMGPIX_E_IMAGE     bytes that do not begin as an Exif block does: fewer
 *                       than eight, or no byte order mark, or not the
 *                       number 42 after it
 * A block that begins as one is IMGPIX_OK however little of it is sound,
 * with whatever was read, which may be nothing. When it refuses, out holds
 * nothing. */
int imgpix_exif_read(const uint8_t *bytes, size_t len, imgpix_exif *out);

/* Writes how the picture is to be turned, a number from 1 to 8, into the
 * entry that says it, in place: two bytes of the block, and nothing else of
 * it is changed. The entry is the one imgpix_exif_read reads, so what is
 * written is what is read back. found is 1 when there was such an entry and
 * 0 when there was none, and then nothing was written: an entry cannot be
 * added without making the block again.
 *   IMGPIX_E_ARGUMENT  a NULL, or a number that is not from 1 to 8
 *   IMGPIX_E_IMAGE     bytes that do not begin as an Exif block does */
int imgpix_exif_turn(uint8_t *bytes, size_t len, uint32_t turned, int *found);

#endif
