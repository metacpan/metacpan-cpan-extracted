/* image.h - what a picture's file says of itself before any of it is
 * decoded: which kind it is, and the width and height read from its own
 * header. */
#ifndef IMGPIX_IMAGE_H
#define IMGPIX_IMAGE_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#define IMGPIX_IMAGE_MAX_SIDE 16777216
#define IMGPIX_IMAGE_HEAD     32

enum {
    IMGPIX_IMAGE_UNKNOWN = 0,
    IMGPIX_IMAGE_PNG,
    IMGPIX_IMAGE_JPEG,
    IMGPIX_IMAGE_GIF,
    IMGPIX_IMAGE_BMP,
    IMGPIX_IMAGE_WEBP
};

/* width and height are the picture as the file stores it, each from 1 to
 * IMGPIX_IMAGE_MAX_SIDE. orientation is 1 to 8 from a JPEG's Exif block, the
 * way a viewer is asked to turn the picture, and 0 when the file gives none.
 * It changes nothing here: the pixels are never turned. */
typedef struct {
    int      format;
    uint32_t width, height;
    int      orientation;
} imgpix_image_info;

/* Everything a read in progress has to remember. It is a fixed size, holds
 * no pointer, and nothing is allocated for it. Its members are the reader's
 * own. */
typedef struct {
    uint8_t  head[IMGPIX_IMAGE_HEAD];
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
} imgpix_image_reader;

/* begin, then feed the file in pieces of any size, then end. However the
 * bytes are cut into pieces the answer is the same. feed keeps no pointer
 * into what it is given and reads only that. */
void imgpix_image_begin(imgpix_image_reader *r);
void imgpix_image_feed(imgpix_image_reader *r, const uint8_t *bytes, size_t len);

/* Returns IMGPIX_OK with info filled when the size was read, and
 * IMGPIX_E_IMAGE when it was not: then info holds the format the file
 * looked like, or unknown, and zeros. The size is read from a PNG, a JPEG, a
 * GIF, a BMP and a WebP. The reader is wiped, and is then as one that was
 * just begun: it has been fed nothing. */
int imgpix_image_end(imgpix_image_reader *r, imgpix_image_info *info);

/* The three in one, for bytes that are held whole. IMGPIX_E_ARGUMENT for a
 * NULL, and then info, where there is one, is unknown and zeros. No more of
 * the bytes is looked at than the reader needs: the first 32 of every kind
 * but a JPEG, and of a JPEG as far as its frame header. */
int imgpix_image_read(const uint8_t *bytes, size_t len, imgpix_image_info *info);

/* 1 when what is at a path, or behind an open file when path is NULL, is a
 * plain file, and 0 with errno set when it is not: EISDIR for a directory
 * and EINVAL for a device, a pipe or a socket. Where the system cannot say,
 * everything is taken for a file. */
int imgpix_image_regular(const char *path, FILE *file);

/* "png", "jpeg", "gif", "bmp", "webp" or "unknown". */
const char *imgpix_image_format_name(int format);

#endif
