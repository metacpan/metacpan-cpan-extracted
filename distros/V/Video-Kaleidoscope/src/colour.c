#include "kaleid/colour.h"

#include <string.h>

static int digit(char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}

int kaleid_colour_read(uint8_t rgb[3], const char *text, size_t len)
{
    int value[6], i;

    if (!rgb || !text)
        return 0;
    if (len && text[0] == '#') {
        text++;
        len--;
    }
    if (len != 3 && len != 6)
        return 0;
    for (i = 0; i < (int)len; i++) {
        value[i] = digit(text[i]);
        if (value[i] < 0)
            return 0;
    }
    for (i = 0; i < 3; i++)
        rgb[i] = (uint8_t)(len == 3 ? value[i] * 17 : value[2 * i] * 16 + value[2 * i + 1]);
    return 1;
}

int kaleid_palette(kaleid_colours *palette, const kaleid_colours *given)
{
    static const uint8_t ink[3] = { 22, 22, 30 }, light[3] = { 255, 255, 255 };

    if (!palette || !given || given->count > KALEID_COLOURS_MOST)
        return 0;
    *palette = *given;
    memcpy(palette->rgb[given->count], ink, 3);
    memcpy(palette->rgb[given->count + 1], light, 3);
    palette->count = given->count + 2;
    return 1;
}

void kaleid_weights_between(kaleid_weights *w, uint32_t count, unsigned first, unsigned second, uint32_t part)
{
    memset(w, 0, sizeof *w);
    if (part > 256)
        part = 256;
    if (first >= count)
        first = 0;
    if (second >= count)
        second = 0;
    w->of[first]  += (256 - part) * 256;
    w->of[second] += part * 256;
}

void kaleid_weights_mix(kaleid_weights *w, const kaleid_weights *over, uint32_t cover, uint32_t count)
{
    uint32_t sum = 0, most = 0, i, largest = 0;

    if (!cover)
        return;
    if (cover >= 256) {
        *w = *over;
        return;
    }
    for (i = 0; i < count; i++) {
        w->of[i] = (w->of[i] * (256 - cover) + over->of[i] * cover) >> 8;
        sum += w->of[i];
        if (w->of[i] > most) {
            most    = w->of[i];
            largest = i;
        }
    }
    w->of[largest] += KALEID_WEIGHTS_SUM - sum;
}

void kaleid_weights_pixel(uint8_t rgba[4], const kaleid_weights *w, const kaleid_colours *colours)
{
    uint32_t sum[3] = { 32768, 32768, 32768 }, i;

    for (i = 0; i < colours->count; i++) {
        sum[0] += w->of[i] * colours->rgb[i][0];
        sum[1] += w->of[i] * colours->rgb[i][1];
        sum[2] += w->of[i] * colours->rgb[i][2];
    }
    rgba[0] = (uint8_t)(sum[0] >> 16);
    rgba[1] = (uint8_t)(sum[1] >> 16);
    rgba[2] = (uint8_t)(sum[2] >> 16);
    rgba[3] = 255;
}
