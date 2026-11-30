#include "imgpix/config.h"
#include "imgpix/imgpix.h"
#include "imgpix/image.h"
#include "imgpix/wipe.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

#ifdef IMGPIX_HAVE_FSTAT
#include <sys/types.h>
#include <sys/stat.h>
#endif

/* Where the walk over a JPEG's marker segments has got to. Every format but
 * JPEG keeps its size in its first 30 bytes, so for those the head is kept
 * and read at the end. A JPEG's frame header can lie any distance in, behind
 * segments of metadata, so it is walked as the bytes go by. */
enum {
    WALK_OFF,
    WALK_FF,
    WALK_CODE,
    WALK_LENGTH,
    WALK_FRAME,
    WALK_APP1,
    WALK_TIFF,
    WALK_SKIP,
    WALK_FOUND,
    WALK_FAILED
};

enum {
    TIFF_HEADER,
    TIFF_SEEK,
    TIFF_COUNT,
    TIFF_ENTRY
};

static uint32_t be16(const uint8_t *p)
{
    return ((uint32_t)p[0] << 8) | p[1];
}

static uint32_t be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

static uint32_t le16(const uint8_t *p)
{
    return ((uint32_t)p[1] << 8) | p[0];
}

static uint32_t le24(const uint8_t *p)
{
    return ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0];
}

static uint32_t le32(const uint8_t *p)
{
    return ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0];
}

void imgpix_image_begin(imgpix_image_reader *r)
{
    memset(r, 0, sizeof *r);
    r->stage = WALK_OFF;
}

static int walking(const imgpix_image_reader *r)
{
    return r->stage != WALK_OFF && r->stage != WALK_FOUND && r->stage != WALK_FAILED;
}

/* The codes that begin a frame header. C4, C8 and CC sit among them and are
 * other things. */
static int is_frame(int code)
{
    return code >= 0xC0 && code <= 0xCF && code != 0xC4 && code != 0xC8 && code != 0xCC;
}

static uint32_t tiff16(const imgpix_image_reader *r, const uint8_t *p)
{
    return r->tiff_big ? be16(p) : le16(p);
}

static uint32_t tiff32(const imgpix_image_reader *r, const uint8_t *p)
{
    return r->tiff_big ? be32(p) : le32(p);
}

/* One byte of the TIFF block inside an Exif segment. It is read in order,
 * with twelve bytes held at most: the header, then on to the first
 * directory, then its entries until the orientation is met. Anything that
 * does not fit ends the search, and the rest of the segment is skipped. It
 * never stops the walk: the frame header is still to be found. */
static void tiff_step(imgpix_image_reader *r, uint8_t byte)
{
    uint32_t value;

    switch (r->tiff_stage) {
    case TIFF_HEADER:
        r->hold[r->held++] = byte;
        if (r->held < 8)
            break;
        r->held = 0;
        if (r->hold[0] == 'I' && r->hold[1] == 'I')
            r->tiff_big = 0;
        else if (r->hold[0] == 'M' && r->hold[1] == 'M')
            r->tiff_big = 1;
        else {
            r->stage = WALK_SKIP;
            break;
        }
        r->tiff_dir = tiff32(r, r->hold + 4);
        if (tiff16(r, r->hold + 2) != 42 || r->tiff_dir < 8)
            r->stage = WALK_SKIP;
        else
            r->tiff_stage = TIFF_SEEK;
        break;

    case TIFF_SEEK:
        if (r->tiff_at < r->tiff_dir)
            break;
        r->tiff_stage = TIFF_COUNT;
        /* FALLTHROUGH */

    case TIFF_COUNT:
        r->hold[r->held++] = byte;
        if (r->held < 2)
            break;
        r->held = 0;
        r->tiff_entries = tiff16(r, r->hold);
        /* The count is not checked against the room left. Entries are read
         * in order, and if the segment ends before the one that is wanted,
         * that is the end of the search. */
        if (r->tiff_entries)
            r->tiff_stage = TIFF_ENTRY;
        else
            r->stage = WALK_SKIP;
        break;

    default:
        r->hold[r->held++] = byte;
        if (r->held < 12)
            break;
        r->held = 0;
        if (tiff16(r, r->hold) == 0x0112) {
            value = tiff16(r, r->hold + 8);
            if (tiff16(r, r->hold + 2) == 3 && tiff32(r, r->hold + 4) == 1
                && value >= 1 && value <= 8)
                r->orientation = (int)value;
            r->stage = WALK_SKIP;
        } else if (--r->tiff_entries == 0) {
            r->stage = WALK_SKIP;
        }
    }
    r->tiff_at++;
}

/* One byte of a JPEG after its first two. */
static void walk_step(imgpix_image_reader *r, uint8_t byte)
{
    uint32_t length;

    switch (r->stage) {
    case WALK_FF:
        r->stage = byte == 0xFF ? WALK_CODE : WALK_FAILED;
        break;

    case WALK_CODE:
        if (byte == 0xFF)
            break;
        if (byte == 0x00 || byte == 0xD8 || byte == 0xD9 || byte == 0xDA) {
            r->stage = WALK_FAILED;
        } else if (byte == 0x01 || (byte >= 0xD0 && byte <= 0xD7)) {
            r->stage = WALK_FF;
        } else {
            r->code = byte;
            r->held = 0;
            r->stage = WALK_LENGTH;
        }
        break;

    case WALK_LENGTH:
        r->hold[r->held++] = byte;
        if (r->held < 2)
            break;
        r->held = 0;
        length = be16(r->hold);
        if (length < 2) {
            r->stage = WALK_FAILED;
            break;
        }
        r->left = length - 2;
        if (is_frame(r->code))
            r->stage = r->left >= 5 ? WALK_FRAME : WALK_FAILED;
        else if (r->code == 0xE1 && !r->exif_done && r->left >= 6)
            r->stage = WALK_APP1;
        else
            r->stage = r->left ? WALK_SKIP : WALK_FF;
        break;

    case WALK_FRAME:
        r->hold[r->held++] = byte;
        if (r->held < 5)
            break;
        r->height = be16(r->hold + 1);
        r->width = be16(r->hold + 3);
        r->stage = r->width && r->height ? WALK_FOUND : WALK_FAILED;
        break;

    case WALK_APP1:
        r->hold[r->held++] = byte;
        r->left--;
        if (r->held < 6)
            break;
        r->held = 0;
        if (memcmp(r->hold, "Exif\0", 6) == 0) {
            r->exif_done = 1;
            r->tiff_stage = TIFF_HEADER;
            r->tiff_at = 0;
            r->stage = WALK_TIFF;
        } else {
            r->stage = WALK_SKIP;
        }
        if (!r->left)
            r->stage = WALK_FF;
        break;

    case WALK_TIFF:
        r->left--;
        tiff_step(r, byte);
        if (!r->left) {
            r->held = 0;
            r->stage = WALK_FF;
        }
        break;

    default:
        if (--r->left == 0)
            r->stage = WALK_FF;
    }
}

void imgpix_image_feed(imgpix_image_reader *r, const uint8_t *bytes, size_t len)
{
    size_t i = 0, step;

    if (!len)
        return;

    while (i < len) {
        if (r->seen < IMGPIX_IMAGE_HEAD) {
            r->head[r->seen] = bytes[i];
            if (r->seen == 1 && r->head[0] == 0xFF && r->head[1] == 0xD8)
                r->stage = WALK_FF;
            else if (r->seen >= 2 && walking(r))
                walk_step(r, bytes[i]);
            r->seen++;
            i++;
        } else if (!walking(r)) {
            break;
        } else if (r->stage == WALK_SKIP) {
            step = len - i < r->left ? len - i : r->left;
            r->left -= (uint32_t)step;
            i += step;
            if (!r->left)
                r->stage = WALK_FF;
        } else {
            walk_step(r, bytes[i]);
            i++;
        }
    }
}

/* A signed 32 bit number read without leaning on how the machine holds one.
 * Gives its size, and says through negative whether it was below zero. */
static uint32_t magnitude(uint32_t raw, int *negative)
{
    *negative = (raw & UINT32_C(0x80000000)) != 0;
    return *negative ? ~raw + 1 : raw;
}

static void read_bmp(const uint8_t *head, uint32_t n, uint32_t *width, uint32_t *height)
{
    uint32_t header, w, h;
    int negative;

    if (n < 18)
        return;
    header = le32(head + 14);
    if (header == 12) {
        if (n < 22)
            return;
        *width = le16(head + 18);
        *height = le16(head + 20);
    } else if (header == 40 || header == 52 || header == 56 || header == 64
               || header == 108 || header == 124) {
        if (n < 26)
            return;
        w = magnitude(le32(head + 18), &negative);
        if (negative)
            return;
        h = magnitude(le32(head + 22), &negative);
        *width = w;
        *height = h;
    }
}

static void read_webp(const uint8_t *head, uint32_t n, uint32_t *width, uint32_t *height)
{
    uint32_t bits;

    if (n < 16)
        return;
    if (memcmp(head + 12, "VP8 ", 4) == 0) {
        if (n < 30 || (head[20] & 1) || head[23] != 0x9D || head[24] != 0x01 || head[25] != 0x2A)
            return;
        *width = le16(head + 26) & 0x3FFF;
        *height = le16(head + 28) & 0x3FFF;
    } else if (memcmp(head + 12, "VP8L", 4) == 0) {
        if (n < 25 || head[20] != 0x2F)
            return;
        bits = le32(head + 21);
        if (bits >> 29)
            return;
        *width = (bits & 0x3FFF) + 1;
        *height = ((bits >> 14) & 0x3FFF) + 1;
    } else if (memcmp(head + 12, "VP8X", 4) == 0) {
        if (n < 30)
            return;
        *width = le24(head + 24) + 1;
        *height = le24(head + 27) + 1;
    }
}

int imgpix_image_end(imgpix_image_reader *r, imgpix_image_info *info)
{
    static const uint8_t png[8] = { 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A };
    static const uint8_t ihdr[8] = { 0, 0, 0, 13, 'I', 'H', 'D', 'R' };
    const uint8_t *head = r->head;
    uint32_t n = r->seen, width = 0, height = 0;
    int format = IMGPIX_IMAGE_UNKNOWN, orientation = 0;

    if (n >= 8 && memcmp(head, png, 8) == 0) {
        format = IMGPIX_IMAGE_PNG;
        if (n >= 24 && memcmp(head + 8, ihdr, 8) == 0) {
            width = be32(head + 16);
            height = be32(head + 20);
        }
    } else if (n >= 3 && head[0] == 0xFF && head[1] == 0xD8 && head[2] == 0xFF) {
        format = IMGPIX_IMAGE_JPEG;
        if (r->stage == WALK_FOUND) {
            width = r->width;
            height = r->height;
            orientation = r->orientation;
        }
    } else if (n >= 6 && (memcmp(head, "GIF87a", 6) == 0 || memcmp(head, "GIF89a", 6) == 0)) {
        format = IMGPIX_IMAGE_GIF;
        if (n >= 10) {
            width = le16(head + 6);
            height = le16(head + 8);
        }
    } else if (n >= 2 && head[0] == 'B' && head[1] == 'M') {
        format = IMGPIX_IMAGE_BMP;
        read_bmp(head, n, &width, &height);
    } else if (n >= 12 && memcmp(head, "RIFF", 4) == 0 && memcmp(head + 8, "WEBP", 4) == 0) {
        format = IMGPIX_IMAGE_WEBP;
        read_webp(head, n, &width, &height);
    }

    imgpix_wipe(r, sizeof *r);

    info->format = format;
    if (width < 1 || width > IMGPIX_IMAGE_MAX_SIDE || height < 1 || height > IMGPIX_IMAGE_MAX_SIDE) {
        info->width = 0;
        info->height = 0;
        info->orientation = 0;
        return IMGPIX_E_IMAGE;
    }
    info->width = width;
    info->height = height;
    info->orientation = orientation;
    return IMGPIX_OK;
}

/* Whether what is at a path, or behind an open file, is a regular file,
 * with errno set when it is not. A picture is a file. A directory has no
 * bytes, a device may have no end, and a pipe with nobody writing to it
 * would hold the caller for ever. Where the system cannot say, everything
 * is taken for a file. */
int imgpix_image_regular(const char *path, FILE *file)
{
#ifdef IMGPIX_HAVE_FSTAT
    struct stat st;

    if ((file ? fstat(fileno(file), &st) : stat(path, &st)) != 0)
        return 0;
    if (!S_ISREG(st.st_mode)) {
        errno = S_ISDIR(st.st_mode) ? EISDIR : EINVAL;
        return 0;
    }
#else
    (void)path;
    (void)file;
#endif
    return 1;
}

/* begin, feed and end in one, for bytes that are held whole. */
int imgpix_image_read(const uint8_t *bytes, size_t len, imgpix_image_info *info)
{
    imgpix_image_reader reader;

    if (!info)
        return IMGPIX_E_ARGUMENT;
    info->format = IMGPIX_IMAGE_UNKNOWN;
    info->width = 0;
    info->height = 0;
    info->orientation = 0;
    if (!bytes)
        return IMGPIX_E_ARGUMENT;
    imgpix_image_begin(&reader);
    imgpix_image_feed(&reader, bytes, len);
    return imgpix_image_end(&reader, info);
}

const char *imgpix_image_format_name(int format)
{
    switch (format) {
    case IMGPIX_IMAGE_PNG:  return "png";
    case IMGPIX_IMAGE_JPEG: return "jpeg";
    case IMGPIX_IMAGE_GIF:  return "gif";
    case IMGPIX_IMAGE_BMP:  return "bmp";
    case IMGPIX_IMAGE_WEBP: return "webp";
    default:                 return "unknown";
    }
}
