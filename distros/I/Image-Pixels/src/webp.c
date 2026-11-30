#include "imgpix/pixels.h"

#include "imgpix/imgpix.h"
#include "imgpix/webp.h"
#include "imgpix/wipe.h"

#include <string.h>

/* A WebP into pixels (RFC 9649): the file of chunks, with a lossy picture
 * (vp8.c) or a lossless one (vp8l.c) in it, how solid each pixel of a lossy
 * one is when a chunk beside it says, and of a picture that moves the first
 * frame, placed where it is shown and with nothing around it. Nothing is
 * done with what a file says of a colour profile. */

static uint32_t le24(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16);
}

static uint32_t le32(const uint8_t *p)
{
    return le24(p) | ((uint32_t)p[3] << 24);
}

typedef struct {
    const uint8_t *name, *data;
    size_t         len;
} chunk;

/* The chunk that what is left begins with: four letters, a length and that
 * many bytes, then one more when the length is odd. 0 when there is none
 * that is all there. */
static int chunk_take(const uint8_t **at, size_t *left, chunk *c)
{
    size_t len;

    if (*left < 8)
        return 0;
    len = le32(*at + 4);
    if (len > *left - 8)
        return 0;
    c->name = *at;
    c->data = *at + 8;
    c->len  = len;
    if ((len & 1) && len < *left - 8)
        len++;
    *at   += 8 + len;
    *left -= 8 + len;
    return 1;
}

static int named(const chunk *c, const char *name)
{
    return memcmp(c->name, name, 4) == 0;
}

/* A lossless picture: its five bytes of header, then its stream decoded
 * where the pixels will lie and each turned in its place from one number
 * into four bytes. A header that says no pixel is see-through is believed. */
static int lossless_frame(const chunk *c, uint64_t most, imgpix_pixels *frame)
{
    uint32_t bits, pixel, *argb;
    size_t i, count;
    int code, solid;

    if (c->len < 5 || c->data[0] != 0x2F)
        return IMGPIX_E_IMAGE;
    bits = le32(c->data + 1);
    if (bits >> 29)
        return IMGPIX_E_IMAGE;
    solid = !((bits >> 28) & 1);
    code  = imgpix_pixels_make(frame, (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1, most);
    if (code != IMGPIX_OK)
        return code;
    argb  = (uint32_t *)(void *)frame->rgba;
    count = (size_t)frame->width * frame->height;
    code  = imgpix_vp8l_argb(c->data + 5, c->len - 5, frame->width, frame->height, argb);
    for (i = 0; code == IMGPIX_OK && i < count; i++) {
        pixel = argb[i];
        frame->rgba[4 * i]     = (uint8_t)(pixel >> 16);
        frame->rgba[4 * i + 1] = (uint8_t)(pixel >> 8);
        frame->rgba[4 * i + 2] = (uint8_t)pixel;
        frame->rgba[4 * i + 3] = (uint8_t)(solid ? 255 : pixel >> 24);
    }
    if (code != IMGPIX_OK)
        imgpix_pixels_free(frame);
    return code;
}

/* How solid each pixel of a lossy picture is, from the chunk that says: a
 * byte a pixel, bare or packed as a lossless picture's green, and each
 * written as what it differs by from the one to its left, the one above it,
 * or a guess made of both and the one in the corner. */
static int solid_put(const chunk *c, imgpix_pixels *frame)
{
    size_t count = (size_t)frame->width * frame->height, i, wide = frame->width;
    uint32_t *argb;
    uint32_t x, y;
    uint8_t *at;
    int code = IMGPIX_OK, packed, filter, left, above, corner, guess;

    if (c->len < 1)
        return IMGPIX_E_IMAGE;
    packed = c->data[0] & 3;
    filter = (c->data[0] >> 2) & 3;
    if (packed > 1)
        return IMGPIX_E_IMAGE;
    if (!packed) {
        if (c->len - 1 < count)
            return IMGPIX_E_IMAGE;
        for (i = 0; i < count; i++)
            frame->rgba[4 * i + 3] = c->data[1 + i];
    } else {
        argb = (uint32_t *)imgpix_malloc(count * 4);
        if (!argb)
            return IMGPIX_E_MEMORY;
        code = imgpix_vp8l_argb(c->data + 1, c->len - 1, frame->width, frame->height, argb);
        for (i = 0; code == IMGPIX_OK && i < count; i++)
            frame->rgba[4 * i + 3] = (uint8_t)(argb[i] >> 8);
        imgpix_wipe(argb, count * 4);
        imgpix_free(argb);
    }
    if (code != IMGPIX_OK || !filter)
        return code;
    for (y = 0; y < frame->height; y++)
        for (x = 0; x < frame->width; x++) {
            at     = frame->rgba + 4 * ((size_t)y * wide + x) + 3;
            left   = x ? at[-4] : 0;
            above  = y ? *(at - 4 * wide) : 0;
            corner = x && y ? *(at - 4 * wide - 4) : 0;
            /* On the top row there is only the pixel to the left, and in
             * the left column only the one above. */
            if (!y)
                guess = left;
            else if (!x || filter == 2)
                guess = above;
            else if (filter == 1)
                guess = left;
            else
                guess = left + above - corner < 0 ? 0 : left + above - corner > 255 ? 255 : left + above - corner;
            *at = (uint8_t)(*at + guess);
        }
    return IMGPIX_OK;
}

/* A plane of light and two of colour into red, green and blue, with the
 * arithmetic libwebp does it by: 14 bits of fraction, the first 8 of them
 * dropped after each multiplying. A pixel takes the colour of the one
 * sample that covers it. */
static uint8_t shade(int value)
{
    return (uint8_t)(value < 0 ? 0 : value > 16383 ? 255 : value >> 6);
}

static int lossy_frame(const chunk *c, const chunk *alpha, uint64_t most, imgpix_pixels *frame)
{
    imgpix_vp8_frame planes;
    uint32_t width, height, x, y;
    uint8_t *to;
    int code, light, u, v;

    code = imgpix_vp8_size(c->data, c->len, &width, &height);
    if (code == IMGPIX_OK)
        code = imgpix_pixels_make(frame, width, height, most);
    if (code != IMGPIX_OK)
        return code;
    code = imgpix_vp8_decode(c->data, c->len, &planes);
    if (code == IMGPIX_OK) {
        for (y = 0; y < height; y++)
            for (x = 0; x < width; x++) {
                light = (planes.y[(size_t)y * planes.y_stride + x] * 19077) >> 8;
                u     = planes.u[(size_t)(y / 2) * planes.c_stride + x / 2];
                v     = planes.v[(size_t)(y / 2) * planes.c_stride + x / 2];
                to    = frame->rgba + 4 * ((size_t)y * width + x);
                to[0] = shade(light + ((v * 26149) >> 8) - 14234);
                to[1] = shade(light - ((u * 6419) >> 8) - ((v * 13320) >> 8) + 8708);
                to[2] = shade(light + ((u * 33050) >> 8) - 17685);
                to[3] = 255;
            }
        imgpix_vp8_free(&planes);
        if (alpha->data)
            code = solid_put(alpha, frame);
    }
    if (code != IMGPIX_OK)
        imgpix_pixels_free(frame);
    return code;
}

int imgpix_webp_pixels(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out)
{
    imgpix_pixels frame;
    chunk c, image, alpha;
    const uint8_t *at;
    size_t left;
    uint32_t riff, wide = 0, high = 0, x = 0, y = 0, frame_wide = 0, frame_high = 0, row;
    int code = IMGPIX_OK, extended = 0, moving = 0;

    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    memset(&image, 0, sizeof image);
    memset(&alpha, 0, sizeof alpha);
    memset(&frame, 0, sizeof frame);
    if (len < 12 || memcmp(bytes, "RIFF", 4) != 0 || memcmp(bytes + 8, "WEBP", 4) != 0)
        return IMGPIX_E_IMAGE;
    /* The file says how long it is. One that is shorter is not all there,
     * and what lies past the length it gives is not part of it. */
    riff = le32(bytes + 4);
    if (riff < 4 || riff > len - 8)
        return IMGPIX_E_IMAGE;
    at   = bytes + 12;
    left = (size_t)riff - 4;
    if (!chunk_take(&at, &left, &c))
        return IMGPIX_E_IMAGE;

    if (named(&c, "VP8X")) {
        /* The long form: a canvas, and after it a picture the size of the
         * canvas, or frames that each cover a part of it. */
        if (c.len < 10)
            return IMGPIX_E_IMAGE;
        extended = 1;
        moving   = (c.data[0] >> 1) & 1;
        wide     = le24(c.data + 4) + 1;
        high     = le24(c.data + 7) + 1;
        while (!image.data && chunk_take(&at, &left, &c)) {
            if (moving && named(&c, "ANMF")) {
                if (c.len < 16)
                    return IMGPIX_E_IMAGE;
                x          = le24(c.data) * 2;
                y          = le24(c.data + 3) * 2;
                frame_wide = le24(c.data + 6) + 1;
                frame_high = le24(c.data + 9) + 1;
                /* The frame's own chunks: how solid it is, when that is
                 * said, and then the picture. */
                at   = c.data + 16;
                left = c.len - 16;
                while (!image.data && chunk_take(&at, &left, &c)) {
                    if (named(&c, "VP8 ") || named(&c, "VP8L"))
                        image = c;
                    else if (named(&c, "ALPH") && !alpha.data)
                        alpha = c;
                    else
                        return IMGPIX_E_IMAGE;
                }
                break;
            }
            if (!moving && (named(&c, "VP8 ") || named(&c, "VP8L")))
                image = c;
            else if (!moving && named(&c, "ALPH"))
                alpha = c;
        }
    } else if (named(&c, "VP8 ") || named(&c, "VP8L")) {
        image = c;
    }
    if (!image.data)
        return IMGPIX_E_IMAGE;

    code = named(&image, "VP8L") ? lossless_frame(&image, most, &frame) : lossy_frame(&image, &alpha, most, &frame);
    if (code != IMGPIX_OK)
        return code;
    if (!extended) {
        *out = frame;
        return IMGPIX_OK;
    }
    /* A picture that does not move is the size of its canvas. A frame is
     * the size its own chunk says, and lies wholly on the canvas. */
    if (moving ? frame.width != frame_wide || frame.height != frame_high || x > wide || y > high
                 || frame.width > wide - x || frame.height > high - y
               : frame.width != wide || frame.height != high) {
        imgpix_pixels_free(&frame);
        return IMGPIX_E_IMAGE;
    }
    if (frame.width == wide && frame.height == high) {
        *out = frame;
        return IMGPIX_OK;
    }
    code = imgpix_pixels_make(out, wide, high, most);
    for (row = 0; code == IMGPIX_OK && row < frame.height; row++)
        memcpy(out->rgba + 4 * ((size_t)(y + row) * wide + x), frame.rgba + 4 * (size_t)row * frame.width,
               4 * (size_t)frame.width);
    imgpix_pixels_free(&frame);
    return code;
}
