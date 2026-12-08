#include "imgpix/abi.h"

#include <errno.h>
#include <string.h>

#include "imgpix/imgpix.h"
#include "imgpix/encode.h"
#include "imgpix/exif.h"
#include "imgpix/image.h"
#include "imgpix/meta.h"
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

/* What is read out of an Exif block is 52 numbers of 32 bits in the header,
 * and the engine reads as many. A thing added to the one and not to the
 * other does not compile here. */
typedef char imgpix_abi_exif_is_the_engines[sizeof(imgpix_abi_exif) == sizeof(imgpix_exif) && sizeof(imgpix_abi_exif) == 208 ? 1 : -1];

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
    if (quality < 0 || quality > 100
        || (flags & ~(uint32_t)(IMGPIX_ABI_HOW_COLOUR_FULL | IMGPIX_ABI_HOW_OVER | IMGPIX_ABI_HOW_FITTING)))
        return IMGPIX_E_ARGUMENT;
    if ((flags & IMGPIX_ABI_HOW_OVER) && over[3])
        return IMGPIX_E_ARGUMENT;
    how->format      = (int)format;
    how->quality     = (int)quality;
    how->colour_full = (flags & IMGPIX_ABI_HOW_COLOUR_FULL) != 0;
    how->over_given  = (flags & IMGPIX_ABI_HOW_OVER) != 0;
    how->fitting     = (flags & IMGPIX_ABI_HOW_FITTING) != 0;
    if (how->over_given)
        memcpy(how->over, over, 3);
    return IMGPIX_OK;
}

/* What a caller says is to be written beside the pixels, as the engine has
 * it. The two are two structures, and one is written member by member from
 * the other. The engine's list of pieces is made here, in room that is
 * asked for, and is given back by said_done: nothing of the caller's own is
 * kept. A NULL is nothing to say. A part that is NULL and says it has a
 * length is the caller's mistake, and so are more pieces of text than a
 * file is read with. */
static int said_read(const imgpix_abi_meta *given, imgpix_meta *said)
{
    const imgpix_abi_text *from;
    imgpix_text *to;
    size_t i;

    memset(said, 0, sizeof *said);
    if (!given)
        return IMGPIX_OK;
    if ((!given->exif && given->exif_len) || (!given->icc && given->icc_len) || (!given->xmp && given->xmp_len)
        || (!given->text && given->texts) || given->texts > IMGPIX_META_TEXTS)
        return IMGPIX_E_ARGUMENT;
    for (i = 0; i < given->texts; i++) {
        from = &given->text[i];
        if ((!from->keyword && from->keyword_len) || (!from->text && from->text_len) || (!from->language && from->language_len)
            || (!from->translated && from->translated_len))
            return IMGPIX_E_ARGUMENT;
    }
    said->exif     = (uint8_t *)given->exif;
    said->exif_len = given->exif_len;
    said->icc      = (uint8_t *)given->icc;
    said->icc_len  = given->icc_len;
    said->xmp      = (uint8_t *)given->xmp;
    said->xmp_len  = given->xmp_len;
    if (!given->texts)
        return IMGPIX_OK;
    said->text = (imgpix_text *)imgpix_malloc(given->texts * sizeof *said->text);
    if (!said->text)
        return IMGPIX_E_MEMORY;
    said->texts = given->texts;
    for (i = 0; i < given->texts; i++) {
        from = &given->text[i];
        to   = &said->text[i];
        to->keyword        = (uint8_t *)from->keyword;
        to->keyword_len    = from->keyword_len;
        to->text           = (uint8_t *)from->text;
        to->text_len       = from->text_len;
        to->language       = (uint8_t *)from->language;
        to->language_len   = from->language_len;
        to->translated     = (uint8_t *)from->translated;
        to->translated_len = from->translated_len;
    }
    return IMGPIX_OK;
}

static void said_done(imgpix_meta *said)
{
    if (said->text) {
        imgpix_wipe(said->text, said->texts * sizeof *said->text);
        imgpix_free(said->text);
    }
    memset(said, 0, sizeof *said);
}

/* The bytes are handed over in a block of exactly their length. free_bytes
 * is told a length and nothing else, and it wipes that much: so there must
 * be no room past it that it would leave unwiped. */
static int abi_encode_meta(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_abi_how *given,
                           const imgpix_abi_meta *meta, imgpix_abi_bytes *out)
{
    imgpix_how how;
    imgpix_meta said;
    imgpix_bytes made;
    uint8_t *whole;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    out->bytes = NULL;
    out->len   = 0;
    code = how_read(given, &how);
    if (code == IMGPIX_OK)
        code = said_read(meta, &said);
    if (code != IMGPIX_OK)
        return code;
    how.meta = meta ? &said : NULL;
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
    said_done(&said);
    return code;
}

static int abi_encode(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_abi_how *given, imgpix_abi_bytes *out)
{
    return abi_encode_meta(rgba, width, height, given, NULL, out);
}

static int abi_encode_file_meta(const char *path, const uint8_t *rgba, uint32_t width, uint32_t height,
                                const imgpix_abi_how *given, const imgpix_abi_meta *meta, int *why)
{
    imgpix_how how;
    imgpix_meta said;
    int code, number = 0;

    if (why)
        *why = 0;
    code = how_read(given, &how);
    if (code == IMGPIX_OK)
        code = said_read(meta, &said);
    if (code != IMGPIX_OK)
        return code;
    how.meta = meta ? &said : NULL;
    errno = 0;
    code = imgpix_pixels_write(path, rgba, width, height, &how);
    /* Taken at once, as it is for a file that could not be read. */
    if (code == IMGPIX_E_WRITE)
        number = errno;
    said_done(&said);
    if (why)
        *why = number;
    return code;
}

static int abi_encode_file(const char *path, const uint8_t *rgba, uint32_t width, uint32_t height,
                           const imgpix_abi_how *given, int *why)
{
    return abi_encode_file_meta(path, rgba, width, height, given, NULL, why);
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

/* ---- what a file says beside its pixels ---------------------------------- */

/* What the engine found, handed over as a consumer has it. The three things
 * that are bytes, and the block each piece of text lies in, are handed over
 * as they are: they are the consumer's to give back now. The list of pieces
 * is made again as the consumer's kind of list, and the engine's own is
 * wiped and given back. Where there is no memory for that, all of it goes
 * back and nothing is handed over. */
static int found_handed(imgpix_abi_meta *out, imgpix_meta *found)
{
    imgpix_abi_text *list = NULL;
    size_t i;

    if (found->texts) {
        list = (imgpix_abi_text *)imgpix_malloc(found->texts * sizeof *list);
        if (!list) {
            imgpix_meta_free(found);
            return IMGPIX_E_MEMORY;
        }
        for (i = 0; i < found->texts; i++) {
            list[i].keyword        = found->text[i].keyword;
            list[i].keyword_len    = found->text[i].keyword_len;
            list[i].text           = found->text[i].text;
            list[i].text_len       = found->text[i].text_len;
            list[i].language       = found->text[i].language;
            list[i].language_len   = found->text[i].language_len;
            list[i].translated     = found->text[i].translated;
            list[i].translated_len = found->text[i].translated_len;
        }
        imgpix_wipe(found->text, found->texts * sizeof *found->text);
        imgpix_free(found->text);
    }
    out->exif     = found->exif;
    out->exif_len = found->exif_len;
    out->icc      = found->icc;
    out->icc_len  = found->icc_len;
    out->xmp      = found->xmp;
    out->xmp_len  = found->xmp_len;
    out->text     = list;
    out->texts    = found->texts;
    memset(found, 0, sizeof *found);
    return IMGPIX_OK;
}

static int abi_meta(const uint8_t *bytes, size_t len, imgpix_abi_meta *out)
{
    imgpix_meta found;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    code = imgpix_meta_read(bytes, len, &found);
    return code == IMGPIX_OK ? found_handed(out, &found) : code;
}

static int abi_meta_file(const char *path, imgpix_abi_meta *out, int *why)
{
    imgpix_meta found;
    int code, number = 0;

    if (why)
        *why = 0;
    if (!out)
        return IMGPIX_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    errno = 0;
    code = imgpix_meta_file(path, &found);
    /* Taken at once, as it is for a picture's file. */
    if (code == IMGPIX_E_FILE)
        number = errno;
    if (code == IMGPIX_OK)
        code = found_handed(out, &found);
    if (why)
        *why = number;
    return code;
}

/* Each part goes back as the block it is. A piece of text is one block, at
 * its keyword, as long as its four parts together. */
static void block_back(const uint8_t *block, size_t len)
{
    if (!block)
        return;
    imgpix_wipe((void *)block, len);
    imgpix_free((void *)block);
}

static void abi_free_meta(imgpix_abi_meta *meta)
{
    const imgpix_abi_text *t;
    size_t i;

    if (!meta)
        return;
    block_back(meta->exif, meta->exif_len);
    block_back(meta->icc, meta->icc_len);
    block_back(meta->xmp, meta->xmp_len);
    for (i = 0; meta->text && i < meta->texts; i++) {
        t = &meta->text[i];
        block_back(t->keyword, t->keyword_len + t->text_len + t->language_len + t->translated_len);
    }
    if (meta->text) {
        imgpix_wipe((void *)meta->text, meta->texts * sizeof *meta->text);
        imgpix_free((void *)meta->text);
    }
    memset(meta, 0, sizeof *meta);
}

/* A pair, a place or a text of the engine's, copied into a consumer's. */
#define EXIF_COPIED(member) memcpy(out->member, read.member, sizeof out->member)

static int abi_exif(const uint8_t *bytes, size_t len, imgpix_abi_exif *out)
{
    imgpix_exif read;
    int code;

    if (!out)
        return IMGPIX_E_ARGUMENT;
    code = imgpix_exif_read(bytes, len, &read);
    memset(out, 0, sizeof *out);
    if (code != IMGPIX_OK)
        return code;
    out->orientation     = read.orientation;
    out->resolution_unit = read.resolution_unit;
    out->iso             = read.iso;
    out->pixel_width     = read.pixel_width;
    out->pixel_height    = read.pixel_height;
    out->south           = read.south;
    out->west            = read.west;
    out->below           = read.below;
    EXIF_COPIED(x_resolution);
    EXIF_COPIED(y_resolution);
    EXIF_COPIED(exposure_time);
    EXIF_COPIED(f_number);
    EXIF_COPIED(focal_length);
    EXIF_COPIED(altitude);
    EXIF_COPIED(latitude);
    EXIF_COPIED(longitude);
    EXIF_COPIED(make);
    EXIF_COPIED(model);
    EXIF_COPIED(software);
    EXIF_COPIED(date);
    EXIF_COPIED(date_original);
    EXIF_COPIED(date_digitized);
    EXIF_COPIED(artist);
    EXIF_COPIED(copyright);
    EXIF_COPIED(description);
    EXIF_COPIED(lens);
    return IMGPIX_OK;
}

static int abi_exif_turn(uint8_t *bytes, size_t len, uint32_t turned, int *found)
{
    int was = 0, code = imgpix_exif_turn(bytes, len, turned, &was);

    if (found)
        *found = was;
    return code;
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
    abi_free_bytes,
    abi_meta,
    abi_meta_file,
    abi_free_meta,
    abi_encode_meta,
    abi_encode_file_meta,
    abi_exif,
    abi_exif_turn
};

const imgpix_abi *imgpix_abi_table(void)
{
    return &table;
}
