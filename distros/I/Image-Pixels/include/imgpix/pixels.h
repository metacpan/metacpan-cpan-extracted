/* pixels.h - a picture as pixels: what the bytes of its file draw.
 *
 * Every byte these functions read comes from a file that someone was handed,
 * so each is read as a stranger's: nothing is looked at past the end of what
 * was given, and what is not a picture of the kind it claims to be is
 * IMGPIX_E_IMAGE and never a guess. */
#ifndef IMGPIX_PIXELS_H
#define IMGPIX_PIXELS_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

/* The most pixels a picture is drawn with when no other number is given:
 * 64 million, which is 256 MiB as they are held here. */
#define IMGPIX_PIXELS_MOST (UINT64_C(1) << 26)

/* Four bytes a pixel, a row at a time from the top: red, green, blue, and
 * how solid it is, 255 for wholly and 0 for not at all. width and height are
 * the picture AS STORED: a picture that says it is to be shown turned is not
 * turned here.
 *
 * format is the kind of file the bytes were taken for, one of the numbers of
 * image.h. It is the one member that is set when a picture is refused as
 * well: a JPEG of a kind that is not drawn here is still a JPEG. */
typedef struct {
    uint32_t width, height;
    uint8_t *rgba;
    int      format;
} imgpix_pixels;

/* The pixels of a picture from the bytes of its file: a PNG, a JPEG, a GIF
 * (its first frame), a BMP or a WebP (its first frame).
 *   IMGPIX_E_ARGUMENT  a NULL
 *   IMGPIX_E_IMAGE     not one of those, or not a whole one, or one of a
 *                       kind that is not drawn here (a JPEG that is
 *                       lossless or arithmetic coded, or of 12 bits)
 *   IMGPIX_E_MEMORY    more than most pixels, or no memory for them
 * No pixels are left in out when it refuses: its width and height are 0 and
 * its rgba is NULL. Its format still says what the bytes were taken for. */
int imgpix_pixels_decode(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out);

/* The same for a file, read whole. IMGPIX_E_FILE when it cannot be read,
 * with errno as the system left it, and then its format is unknown. What was
 * read is wiped before this returns. */
int imgpix_pixels_file(const char *path, uint64_t most, imgpix_pixels *out);

/* Wipes the pixels and gives their memory back. What is left has no size,
 * no pixels and no format, so a second call does nothing. */
void imgpix_pixels_free(imgpix_pixels *p);

/* What the reading of a file asks of the system, in four calls. Whether
 * what is at a path, or behind an open file where the path is NULL, is a
 * plain file: 1, or 0 with errno set, as imgpix_image_regular answers. The
 * opening of a path to be read, which is NULL with errno set where it
 * cannot be. Up to room bytes out of an open file: how many were had, which
 * is none at the file's end and none when the reading failed. And whether
 * the reading failed, with errno as the reading left it. */
typedef struct {
    int    (*regular)(const char *path, FILE *file);
    FILE  *(*opened)(const char *path);
    size_t (*taken)(uint8_t *to, size_t room, FILE *file);
    int    (*failed)(FILE *file);
} imgpix_reading;

/* Puts four others in their place, and with NULL the system's own back. It
 * is for a test, which makes one of them fail as a disk can and looks at
 * what is answered: no test can make a disk fail otherwise, or change what
 * a name means between the asking and the opening. It is not for two
 * threads at once. */
void imgpix_set_reading(const imgpix_reading *with);

/* A file read whole, into memory that is asked for a piece at a time and
 * that grows by being asked for again, larger. Only a plain file is read.
 *   IMGPIX_E_FILE      it could not be read, with errno as the system left it
 *   IMGPIX_E_MEMORY    no memory for it
 * When it refuses nothing is held, and whole and len are as they were. What
 * it gives goes back through imgpix_file_free, with the len it gave. The
 * caller promises a path and somewhere for both answers. */
int imgpix_file_whole(const char *path, uint8_t **whole, size_t *len);

/* Wipes what imgpix_file_whole gave and gives its memory back. */
void imgpix_file_free(uint8_t *whole, size_t len);

/* ---- the parts, each a decoder for one kind of file ------------------------ */

/* Which of the five kinds some bytes begin as, one of the numbers of
 * image.h, and unknown where they begin as none. No more is looked at than
 * how they begin, and the caller promises that bytes is not NULL. */
int imgpix_pixels_format(const uint8_t *bytes, size_t len);

/* Room for width by height pixels, every one of them clear and not solid,
 * and of no format yet: that is for whoever told the kinds apart to say.
 * IMGPIX_E_IMAGE for a side of 0, IMGPIX_E_MEMORY as above. */
int imgpix_pixels_make(imgpix_pixels *out, uint32_t width, uint32_t height, uint64_t most);

int imgpix_bmp_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out);
int imgpix_gif_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out);
int imgpix_png_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out);
int imgpix_jpeg_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out);
int imgpix_webp_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out);

/* A zlib stream (RFC 1950 around RFC 1951) into exactly out_len bytes.
 * IMGPIX_E_IMAGE when it is not one, when it ends early, when it holds more
 * or fewer bytes than that, or when its check does not match. */
int imgpix_inflate(const uint8_t *in, size_t in_len, uint8_t *out, size_t out_len);

/* How many bytes a zlib stream holds, where nothing else says. It is read
 * to its end with every check made and nothing written, and no memory is
 * asked for. IMGPIX_E_IMAGE when it is not a stream, when it ends early or
 * has no room left for its check, and when it holds more than most bytes.
 * out_len is then as it was. The check itself is not looked at: a caller
 * makes room of the size this gives and has imgpix_inflate read into it,
 * which looks. */
int imgpix_inflate_length(const uint8_t *in, size_t in_len, size_t most, size_t *out_len);

#endif
