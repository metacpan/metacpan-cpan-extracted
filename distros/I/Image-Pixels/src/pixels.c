#include "imgpix/pixels.h"

#include "imgpix/imgpix.h"
#include "imgpix/image.h"
#include "imgpix/wipe.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

/* A picture as pixels: which decoder a file is for, the room its pixels
 * take, and the reading of a whole file. The decoders are a file each. */

#define PIECE 65536

int imgpix_pixels_make(imgpix_pixels *out, uint32_t width, uint32_t height, uint64_t most)
{
    uint64_t count = (uint64_t)width * height;

    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    out->format = IMGPIX_IMAGE_UNKNOWN;
    if (!width || !height)
        return IMGPIX_E_IMAGE;
    if (count > most || count > (uint64_t)(SIZE_MAX / 4))
        return IMGPIX_E_MEMORY;
    out->rgba = (uint8_t *)imgpix_malloc((size_t)count * 4);
    if (!out->rgba)
        return IMGPIX_E_MEMORY;
    memset(out->rgba, 0, (size_t)count * 4);
    out->width  = width;
    out->height = height;
    return IMGPIX_OK;
}

void imgpix_pixels_free(imgpix_pixels *p)
{
    if (p->rgba) {
        imgpix_wipe(p->rgba, (size_t)p->width * p->height * 4);
        imgpix_free(p->rgba);
    }
    p->rgba   = NULL;
    p->width  = 0;
    p->height = 0;
    p->format = IMGPIX_IMAGE_UNKNOWN;
}

int imgpix_pixels_format(const uint8_t *bytes, size_t len)
{
    static const uint8_t png[8] = { 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A };

    /* Told apart as image.h tells them, by how each begins. */
    if (len >= 8 && memcmp(bytes, png, 8) == 0)
        return IMGPIX_IMAGE_PNG;
    if (len >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF)
        return IMGPIX_IMAGE_JPEG;
    if (len >= 6 && (memcmp(bytes, "GIF87a", 6) == 0 || memcmp(bytes, "GIF89a", 6) == 0))
        return IMGPIX_IMAGE_GIF;
    if (len >= 2 && bytes[0] == 'B' && bytes[1] == 'M')
        return IMGPIX_IMAGE_BMP;
    if (len >= 12 && memcmp(bytes, "RIFF", 4) == 0 && memcmp(bytes + 8, "WEBP", 4) == 0)
        return IMGPIX_IMAGE_WEBP;
    return IMGPIX_IMAGE_UNKNOWN;
}

int imgpix_pixels_decode(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out)
{
    int code = IMGPIX_E_IMAGE, format;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    out->format = IMGPIX_IMAGE_UNKNOWN;
    if (!bytes)
        return IMGPIX_E_ARGUMENT;
    format = imgpix_pixels_format(bytes, len);
    switch (format) {
    case IMGPIX_IMAGE_PNG:  code = imgpix_png_pixels(bytes, len, most, out);  break;
    case IMGPIX_IMAGE_JPEG: code = imgpix_jpeg_pixels(bytes, len, most, out); break;
    case IMGPIX_IMAGE_GIF:  code = imgpix_gif_pixels(bytes, len, most, out);  break;
    case IMGPIX_IMAGE_BMP:  code = imgpix_bmp_pixels(bytes, len, most, out);  break;
    case IMGPIX_IMAGE_WEBP: code = imgpix_webp_pixels(bytes, len, most, out); break;
    default:                break;
    }
    if (code != IMGPIX_OK)
        imgpix_pixels_free(out);
    /* Said whether or not it was drawn, and after the pixels were given
     * back, which leaves no format behind. */
    out->format = format;
    return code;
}

/* ---- a file ----------------------------------------------------------------- */

/* The system's own three, each the one call it is named for, and the
 * fourth, which is imgpix_image_regular. */
static FILE *opened(const char *path)
{
    return fopen(path, "rb");
}

static size_t taken(uint8_t *to, size_t room, FILE *file)
{
    return fread(to, 1, room, file);
}

static int failed(FILE *file)
{
    return ferror(file);
}

/* What the reading of a file asks of the system, which is those four unless
 * a test has put others in their place. */
static const imgpix_reading systems = { imgpix_image_regular, opened, taken, failed };
static const imgpix_reading *reading = &systems;

void imgpix_set_reading(const imgpix_reading *with)
{
    reading = with ? with : &systems;
}

int imgpix_file_whole(const char *path, uint8_t **whole, size_t *len)
{
    FILE *file = NULL;
    uint8_t *bytes = NULL, *grown;
    size_t have = 0, room = 0, got;
    int code = IMGPIX_OK, why = 0;

    /* Asked of the name first, so that nothing is opened that would wait
     * for a pipe's other end, and then of what was opened, which is what is
     * read: between the two the name may have come to mean something else. */
    if (reading->regular(path, NULL))
        file = reading->opened(path);
    if (!file || !reading->regular(NULL, file)) {
        why = errno;
        if (file)
            fclose(file);
        errno = why;
        return IMGPIX_E_FILE;
    }
    /* No buffer of the library's own between the file and this one, which
     * is wiped. */
    setvbuf(file, NULL, _IONBF, 0);
    /* Until the file ends, the reading fails or there is no memory: each of
     * those leaves by its own break. */
    for (;;) {
        if (room - have < PIECE) {
            grown = (uint8_t *)imgpix_malloc(room * 2 + PIECE);
            if (!grown) {
                code = IMGPIX_E_MEMORY;
                break;
            }
            if (have)
                memcpy(grown, bytes, have);
            if (bytes) {
                imgpix_wipe(bytes, have);
                imgpix_free(bytes);
            }
            bytes = grown;
            room  = room * 2 + PIECE;
        }
        errno = 0;
        got = reading->taken(bytes + have, room - have, file);
        have += got;
        if (got)
            continue;
        /* A reading that a signal cut short is made again. */
        if (reading->failed(file) && errno == EINTR) {
            clearerr(file);
            continue;
        }
        if (reading->failed(file)) {
            why  = errno ? errno : EIO;
            code = IMGPIX_E_FILE;
        }
        break;
    }
    fclose(file);
    if (code == IMGPIX_OK) {
        *whole = bytes;
        *len   = have;
        return IMGPIX_OK;
    }
    imgpix_file_free(bytes, have);
    if (code == IMGPIX_E_FILE)
        errno = why;
    return code;
}

void imgpix_file_free(uint8_t *whole, size_t len)
{
    if (!whole)
        return;
    imgpix_wipe(whole, len);
    imgpix_free(whole);
}

int imgpix_pixels_file(const char *path, uint64_t most, imgpix_pixels *out)
{
    uint8_t *bytes;
    size_t have;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    out->format = IMGPIX_IMAGE_UNKNOWN;
    if (!path)
        return IMGPIX_E_ARGUMENT;
    code = imgpix_file_whole(path, &bytes, &have);
    if (code != IMGPIX_OK)
        return code;
    code = imgpix_pixels_decode(bytes, have, most, out);
    imgpix_file_free(bytes, have);
    return code;
}
