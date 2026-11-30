#include "imgpix/abi.h"

#include <errno.h>
#include <string.h>

#include "imgpix/imgpix.h"
#include "imgpix/encode.h"
#include "imgpix/image.h"
#include "imgpix/pixels.h"
#include "imgpix/wipe.h"

/* imgpix_abi.h spells out numbers that are the engine's, and a consumer was
 * compiled with them as they were on the day it was built. Where this does
 * not compile, a number of the engine's has moved, or the engine has an
 * answer or a kind the header has no number for: put it right there, since
 * no consumer can be told. */
typedef char imgpix_abi_numbers_are_the_engines[(
       IMGPIX_ABI_OK         == IMGPIX_OK
    && IMGPIX_ABI_E_ARGUMENT == IMGPIX_E_ARGUMENT
    && IMGPIX_ABI_E_MEMORY   == IMGPIX_E_MEMORY
    && IMGPIX_ABI_E_IMAGE    == IMGPIX_E_IMAGE
    && IMGPIX_ABI_E_FILE     == IMGPIX_E_FILE
    && IMGPIX_ABI_E_WRITE    == IMGPIX_E_WRITE
    && IMGPIX_E_COUNT        == 6
    && IMGPIX_ABI_UNKNOWN    == IMGPIX_IMAGE_UNKNOWN
    && IMGPIX_ABI_PNG        == IMGPIX_IMAGE_PNG
    && IMGPIX_ABI_JPEG       == IMGPIX_IMAGE_JPEG
    && IMGPIX_ABI_GIF        == IMGPIX_IMAGE_GIF
    && IMGPIX_ABI_BMP        == IMGPIX_IMAGE_BMP
    && IMGPIX_ABI_WEBP       == IMGPIX_IMAGE_WEBP
    && IMGPIX_ABI_MOST       == IMGPIX_PIXELS_MOST) ? 1 : -1];

/* The engine's picture and a consumer's are two structures, and each is
 * written member by member from the other. Nothing here rests on the two
 * being laid out alike. */
static void handed(imgpix_abi_pixels *out, const imgpix_pixels *p)
{
    out->width  = p->width;
    out->height = p->height;
    out->rgba   = p->rgba;
    out->format = (int32_t)p->format;
}

static int abi_decode(const uint8_t *bytes, size_t len, uint64_t most, imgpix_abi_pixels *out)
{
    imgpix_pixels p;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    code = imgpix_pixels_decode(bytes, len, most, &p);
    handed(out, &p);
    return code;
}

static int abi_decode_file(const char *path, uint64_t most, imgpix_abi_pixels *out, int *why)
{
    imgpix_pixels p;
    int code, number = 0;

    if (why)
        *why = 0;
    if (!out)
        return IMGPIX_E_ARGUMENT;
    errno = 0;
    code = imgpix_pixels_file(path, most, &p);
    /* Taken at once: the engine leaves it as the system set it, and nothing
     * between there and here asks the system for anything. */
    if (code == IMGPIX_E_FILE)
        number = errno;
    handed(out, &p);
    if (why)
        *why = number;
    return code;
}

static void abi_free_pixels(imgpix_abi_pixels *pixels)
{
    imgpix_pixels p;

    if (!pixels)
        return;
    p.width  = pixels->width;
    p.height = pixels->height;
    p.rgba   = pixels->rgba;
    p.format = (int)pixels->format;
    imgpix_pixels_free(&p);
    handed(pixels, &p);
}

static int abi_info(const uint8_t *bytes, size_t len, imgpix_abi_info *out)
{
    imgpix_image_info about;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    code = imgpix_image_read(bytes, len, &about);
    out->format = (int32_t)about.format;
    out->width  = about.width;
    out->height = about.height;
    out->turned = (int32_t)about.orientation;
    return code;
}

/* The engine calls a NULL here no stream. To a consumer it is the caller's
 * mistake, as a NULL is everywhere else in the table. Nowhere to write is
 * no mistake when there is nothing to be written. */
static int abi_inflate(const uint8_t *in, size_t in_len, uint8_t *out, size_t out_len)
{
    if (!in || (!out && out_len))
        return IMGPIX_E_ARGUMENT;
    return imgpix_inflate(in, in_len, out, out_len);
}

/* ---- writing --------------------------------------------------------------- */

/* A member of a caller's imgpix_abi_how, where the size the structure says
 * it is reaches the end of that member, and 0 where it does not. Nothing is
 * read past that size: a caller built against a shorter structure handed
 * over no more, and one built against a longer one has members here that
 * this does not know and does not look at. They are read as bytes, since
 * what was handed over may be shorter than the structure this was compiled
 * with. */
#define HOW_HAS(size, member) \
    ((size) >= offsetof(imgpix_abi_how, member) + sizeof(((const imgpix_abi_how *)0)->member))
#define HOW_READ(given, size, member, to) \
    do { \
        if (HOW_HAS(size, member)) \
            memcpy(&(to), (const uint8_t *)(given) + offsetof(imgpix_abi_how, member), sizeof(to)); \
    } while (0)

/* The engine's way of saying how a picture is written, out of a caller's.
 * The two are two structures, and one is written member by member from the
 * other. What is the caller's mistake whatever the kind is refused here: no
 * structure, one too short to name a kind, a quality that is none, a flag
 * with no name, and a colour to lay pixels on whose fourth byte is not 0.
 * What the kind has no use for is the engine's to refuse. */
static int how_read(const imgpix_abi_how *given, imgpix_how *how)
{
    uint32_t size = 0, flags = 0;
    int32_t format = 0, quality = 0;
    uint8_t over[4] = { 0, 0, 0, 0 };

    memset(how, 0, sizeof *how);
    if (!given)
        return IMGPIX_E_ARGUMENT;
    memcpy(&size, given, sizeof size);
    if (!HOW_HAS(size, format))
        return IMGPIX_E_ARGUMENT;
    HOW_READ(given, size, format, format);
    HOW_READ(given, size, quality, quality);
    HOW_READ(given, size, flags, flags);
    HOW_READ(given, size, over, over);
    if (quality < 0 || quality > 100 || (flags & ~(uint32_t)(IMGPIX_ABI_HOW_COLOUR_FULL | IMGPIX_ABI_HOW_OVER)))
        return IMGPIX_E_ARGUMENT;
    if ((flags & IMGPIX_ABI_HOW_OVER) && over[3])
        return IMGPIX_E_ARGUMENT;
    how->format      = (int)format;
    how->quality     = (int)quality;
    how->colour_full = (flags & IMGPIX_ABI_HOW_COLOUR_FULL) != 0;
    how->over_given  = (flags & IMGPIX_ABI_HOW_OVER) != 0;
    if (how->over_given)
        memcpy(how->over, over, 3);
    return IMGPIX_OK;
}

/* The bytes are handed over in a block of exactly their length. free_bytes
 * is told a length and nothing else, and it wipes that much: so there must
 * be no room past it that it would leave unwiped. */
static int abi_encode(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_abi_how *given, imgpix_abi_bytes *out)
{
    imgpix_how how;
    imgpix_bytes made;
    uint8_t *whole;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    out->bytes = NULL;
    out->len   = 0;
    code = how_read(given, &how);
    if (code != IMGPIX_OK)
        return code;
    imgpix_bytes_begin(&made);
    code = imgpix_pixels_encode(rgba, width, height, &how, &made);
    if (code == IMGPIX_OK) {
        whole = (uint8_t *)imgpix_malloc(made.len);
        if (whole) {
            memcpy(whole, made.at, made.len);
            out->bytes = whole;
            out->len   = made.len;
        } else {
            code = IMGPIX_E_MEMORY;
        }
    }
    imgpix_bytes_free(&made);
    return code;
}

static int abi_encode_file(const char *path, const uint8_t *rgba, uint32_t width, uint32_t height,
                           const imgpix_abi_how *given, int *why)
{
    imgpix_how how;
    int code, number = 0;

    if (why)
        *why = 0;
    code = how_read(given, &how);
    if (code != IMGPIX_OK)
        return code;
    errno = 0;
    code = imgpix_pixels_write(path, rgba, width, height, &how);
    /* Taken at once, as it is for a file that could not be read. */
    if (code == IMGPIX_E_WRITE)
        number = errno;
    if (why)
        *why = number;
    return code;
}

static void abi_free_bytes(imgpix_abi_bytes *bytes)
{
    if (!bytes)
        return;
    if (bytes->bytes) {
        imgpix_wipe(bytes->bytes, bytes->len);
        imgpix_free(bytes->bytes);
    }
    bytes->bytes = NULL;
    bytes->len   = 0;
}

/* ---- the table ------------------------------------------------------------- */

/* In the order of the structure, which is the order they were added in and
 * never changes. A new member goes at the end of both. */
static const imgpix_abi table = {
    IMGPIX_ABI_VERSION,
    (uint32_t)sizeof(imgpix_abi),
    abi_decode,
    abi_decode_file,
    abi_free_pixels,
    abi_info,
    abi_inflate,
    imgpix_image_format_name,
    imgpix_error_message,
    abi_encode,
    abi_encode_file,
    abi_free_bytes
};

const imgpix_abi *imgpix_abi_table(void)
{
    return &table;
}
