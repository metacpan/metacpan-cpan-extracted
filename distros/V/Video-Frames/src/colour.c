#include "vidfrm/frame.h"
#include "vidfrm/colour_numbers.h"

#include <string.h>

int vidfrm_size_allowed(uint32_t width, uint32_t height)
{
    return width >= VIDFRM_SIDE_LEAST && width <= VIDFRM_SIDE_MOST && !(width & 1)
        && height >= VIDFRM_SIDE_LEAST && height <= VIDFRM_SIDE_MOST && !(height & 1);
}

int vidfrm_planes_make(vidfrm_planes *p, uint32_t width, uint32_t height)
{
    size_t luma, chroma;
    uint8_t *at;

    if (!p)
        return VIDFRM_E_ARGUMENT;
    memset(p, 0, sizeof *p);
    if (!vidfrm_size_allowed(width, height))
        return VIDFRM_E_ARGUMENT;
    luma   = (size_t)width * height;
    chroma = luma / 4;
    at = vidfrm_take(luma + 2 * chroma);
    if (!at)
        return VIDFRM_E_MEMORY;
    p->width  = width;
    p->height = height;
    p->y  = at;
    p->cb = at + luma;
    p->cr = at + luma + chroma;
    return VIDFRM_OK;
}

void vidfrm_planes_free(vidfrm_planes *p)
{
    if (!p)
        return;
    vidfrm_give(p->y);
    memset(p, 0, sizeof *p);
}

/* A colour sample's sum is under nought for some pixels, and C leaves the
 * shift of a negative number open. The offset of 128, and the half that
 * rounds, are added before the shift, so the sum is never under nought. */
#define HALF      32768
#define MIDDLE    (128 * 65536)

int vidfrm_planes_from_rgba(vidfrm_planes *p, const uint8_t *rgba)
{
    uint32_t x, y, width, height;

    if (!p || !p->y || !rgba)
        return VIDFRM_E_ARGUMENT;
    width  = p->width;
    height = p->height;
    for (y = 0; y < height; y += 2) {
        const uint8_t *upper = rgba + (size_t)y * width * 4;
        const uint8_t *lower = upper + (size_t)width * 4;
        uint8_t *luma  = p->y + (size_t)y * width;
        uint8_t *blue  = p->cb + (size_t)(y / 2) * (width / 2);
        uint8_t *red   = p->cr + (size_t)(y / 2) * (width / 2);

        /* The luma of the two rows, which lie one after the other in the
         * frame and in the plane alike. */
        for (x = 0; x < 2 * width; x++) {
            const uint8_t *pixel = upper + (size_t)x * 4;
            int32_t r = pixel[0], g = pixel[1], b = pixel[2];

            luma[x] = (uint8_t)(16 + ((VIDFRM_Y_R * r + VIDFRM_Y_G * g + VIDFRM_Y_B * b + HALF) >> 16));
        }
        /* And the colour of each four pixels. */
        for (x = 0; x < width; x += 2) {
            uint32_t cb = 0, cr = 0;
            int i;

            for (i = 0; i < 4; i++) {
                const uint8_t *pixel = (i < 2 ? upper : lower) + (size_t)(x + (i & 1)) * 4;
                int32_t r = pixel[0], g = pixel[1], b = pixel[2];

                cb += (uint32_t)(VIDFRM_CB_R * r + VIDFRM_CB_G * g + VIDFRM_CB_B * b + HALF + MIDDLE) >> 16;
                cr += (uint32_t)(VIDFRM_CR_R * r + VIDFRM_CR_G * g + VIDFRM_CR_B * b + HALF + MIDDLE) >> 16;
            }
            blue[x / 2] = (uint8_t)((cb + 2) >> 2);
            red[x / 2]  = (uint8_t)((cr + 2) >> 2);
        }
    }
    return VIDFRM_OK;
}

/* The same for the way back: 512 times 65,536 is more than any sum here is
 * under nought, and is taken off again after the shift. */
#define LIFT 512

static uint8_t back(int32_t sum)
{
    return vidfrm_sample((int32_t)((uint32_t)(sum + HALF + LIFT * 65536) >> 16) - LIFT);
}

void vidfrm_rgba_from_planes(uint8_t *rgba, const vidfrm_planes *p)
{
    uint32_t x, y;

    if (!rgba || !p || !p->y)
        return;
    for (y = 0; y < p->height; y++) {
        const uint8_t *luma = p->y + (size_t)y * p->width;
        const uint8_t *blue = p->cb + (size_t)(y / 2) * (p->width / 2);
        const uint8_t *red  = p->cr + (size_t)(y / 2) * (p->width / 2);
        uint8_t *pixel = rgba + (size_t)y * p->width * 4;

        for (x = 0; x < p->width; x++, pixel += 4) {
            int32_t l = luma[x] - 16, cb = blue[x / 2] - 128, cr = red[x / 2] - 128;

            pixel[0] = back(VIDFRM_R_Y * l + VIDFRM_R_CR * cr);
            pixel[1] = back(VIDFRM_G_Y * l + VIDFRM_G_CB * cb + VIDFRM_G_CR * cr);
            pixel[2] = back(VIDFRM_B_Y * l + VIDFRM_B_CB * cb);
            pixel[3] = 255;
        }
    }
}

static void filled(uint8_t *to, uint32_t to_width, uint32_t to_height,
                   const uint8_t *from, uint32_t width, uint32_t height)
{
    uint32_t y;

    for (y = 0; y < height; y++) {
        uint8_t *row = to + (size_t)y * to_width;

        memcpy(row, from + (size_t)y * width, width);
        if (to_width > width)
            memset(row + width, row[width - 1], to_width - width);
    }
    for (; y < to_height; y++)
        memcpy(to + (size_t)y * to_width, to + (size_t)(height - 1) * to_width, to_width);
}

int vidfrm_planes_filled(vidfrm_planes *coded, const vidfrm_planes *shown)
{
    if (!coded || !coded->y || !shown || !shown->y
        || coded->width != VIDFRM_SIDE_CODED(shown->width) || coded->height != VIDFRM_SIDE_CODED(shown->height))
        return VIDFRM_E_ARGUMENT;
    filled(coded->y, coded->width, coded->height, shown->y, shown->width, shown->height);
    filled(coded->cb, coded->width / 2, coded->height / 2, shown->cb, shown->width / 2, shown->height / 2);
    filled(coded->cr, coded->width / 2, coded->height / 2, shown->cr, shown->width / 2, shown->height / 2);
    return VIDFRM_OK;
}
