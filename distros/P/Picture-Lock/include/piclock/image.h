/* image.h - an image as a key file: the hash of its bytes, and the width and
 * height read from its own header so that clicks can be placed on it.
 * Nothing else of the image is decoded.
 *
 * The hash is BLAKE2b with 64 bytes of output, no key, and the
 * personalisation "piclock image" (padded with zero bytes to 16). It is not
 * what a checksum tool prints for the file, on purpose: the hash is the
 * picture's whole part in a key, and a list of plain checksums that someone
 * published or backed up must not stand in for the picture. */
#ifndef PICLOCK_IMAGE_H
#define PICLOCK_IMAGE_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#include "piclock/blake2b.h"

#define PICLOCK_IMAGE_HASH     64
#define PICLOCK_IMAGE_MAX_SIDE 16777216
#define PICLOCK_IMAGE_HEAD     32

enum {
    PICLOCK_IMAGE_UNKNOWN = 0,
    PICLOCK_IMAGE_PNG,
    PICLOCK_IMAGE_JPEG,
    PICLOCK_IMAGE_GIF,
    PICLOCK_IMAGE_BMP,
    PICLOCK_IMAGE_WEBP
};

/* width and height are the picture as the file stores it, each from 1 to
 * PICLOCK_IMAGE_MAX_SIDE. orientation is 1 to 8 from a JPEG's Exif block, the
 * way a viewer is asked to turn the picture, and 0 when the file gives none.
 * It changes nothing here: clicks are always on the picture as stored. */
typedef struct {
    int      format;
    uint32_t width, height;
    int      orientation;
} piclock_image_info;

/* Everything a read in progress has to remember. It is a fixed size, holds
 * no pointer, and nothing is allocated for it. Its members are the reader's
 * own. */
typedef struct {
    piclock_blake2b_state hash;
    uint32_t begun;
    uint8_t  head[PICLOCK_IMAGE_HEAD];
    uint32_t seen;
    int      stage;
    int      code;
    uint32_t left;
    uint8_t  hold[12];
    uint32_t held;
    int      exif_done;
    int      tiff_stage;
    int      tiff_big;
    uint32_t tiff_at;
    uint32_t tiff_dir;
    uint32_t tiff_entries;
    uint32_t width, height;
    int      orientation;
} piclock_image_reader;

/* begin, then feed the file in pieces of any size, then end. However the
 * bytes are cut into pieces the answer is the same. feed keeps no pointer
 * into what it is given and reads only that. */
void piclock_image_begin(piclock_image_reader *r);
void piclock_image_feed(piclock_image_reader *r, const uint8_t *bytes, size_t len);

/* Writes the personalised BLAKE2b hash of every byte fed, whether or not
 * the size could be read. Returns PICLOCK_OK with info filled when it was,
 * and PICLOCK_E_IMAGE when it was not: then info holds the format the file
 * looked like, or unknown, and zeros. The size is read from a PNG, a JPEG, a
 * GIF, a BMP and a WebP. The reader is wiped, and must be begun again before
 * it is used again.
 *
 * A reader that was not begun since it was last ended, or that is all zero
 * bytes and was never begun, is PICLOCK_E_ARGUMENT: the hash is written as
 * zeros and info as unknown, so that neither is left holding what a call
 * before put there. feed does nothing with such a reader. */
int piclock_image_end(piclock_image_reader *r, uint8_t hash[PICLOCK_IMAGE_HASH],
                      piclock_image_info *info);

/* The same for a whole file, read 64 KiB at a time. PICLOCK_E_FILE when it
 * cannot be opened or read, with errno left as the system set it, and then
 * neither hash nor info means anything. PICLOCK_E_MEMORY when there is no
 * memory for the buffer.
 *
 * A picture is a regular file. Where the system can tell, anything else is
 * PICLOCK_E_FILE and is not read: errno is EISDIR for a directory and EINVAL
 * for a device, a pipe or a socket, which may have no end. */
int piclock_image_file(const char *path, uint8_t hash[PICLOCK_IMAGE_HASH],
                       piclock_image_info *info);

/* 1 when what is at a path, or behind an open file when path is NULL, is a
 * plain file, and 0 with errno set when it is not: EISDIR for a directory
 * and EINVAL for a device, a pipe or a socket. Where the system cannot say,
 * everything is taken for a file. */
int piclock_image_regular(const char *path, FILE *file);

/* "png", "jpeg", "gif", "bmp", "webp" or "unknown". */
const char *piclock_image_format_name(int format);

#endif
