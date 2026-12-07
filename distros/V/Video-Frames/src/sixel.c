#include "vidfrm/show.h"

#include <string.h>

/* A sixel picture in 216 colours, six levels of each of red, green and
 * blue. A sample is brought to its level through a fixed pattern of four
 * by four, so that a slow blend is not cut into bands. */

static const uint8_t pattern[4][4] = {
    {  0,  8,  2, 10 }, { 12,  4, 14,  6 }, {  3, 11,  1,  9 }, { 15,  7, 13,  5 }
};

static unsigned level(unsigned sample, unsigned x, unsigned y)
{
    unsigned made = (sample * 80 + pattern[y & 3][x & 3] * 255u + 128) / 4080;

    return made > 5 ? 5 : made;
}

size_t vidfrm_sixel_size(uint32_t width, uint32_t height)
{
    size_t bands = ((size_t)height + 5) / 6;
    size_t colours = (size_t)width * 6 < 216 ? (size_t)width * 6 : 216;

    /* Its head, 216 colours of at most 18 bytes, and for each band of six
     * rows each of its colours across the picture, and its end. */
    return 64 + 216 * 18 + bands * (colours * ((size_t)width + 6) + 2) + 8;
}

int vidfrm_sixel(vidfrm_bytes *out, const uint8_t *rgb, uint32_t width, uint32_t height, uint8_t *work)
{
    uint32_t x, y, band;
    unsigned colour;
    int code = VIDFRM_OK;

    for (y = 0; y < height; y++)
        for (x = 0; x < width; x++) {
            const uint8_t *pixel = rgb + ((size_t)y * width + x) * 3;

            work[(size_t)y * width + x] = (uint8_t)(36 * level(pixel[0], x, y) + 6 * level(pixel[1], x, y) + level(pixel[2], x, y));
        }
    code |= vidfrm_bytes_text(out, "\033Pq\"1;1;");
    code |= vidfrm_bytes_number(out, width);
    code |= vidfrm_bytes_text(out, ";");
    code |= vidfrm_bytes_number(out, height);
    for (colour = 0; colour < 216; colour++) {
        code |= vidfrm_bytes_text(out, "#");
        code |= vidfrm_bytes_number(out, colour);
        code |= vidfrm_bytes_text(out, ";2;");
        code |= vidfrm_bytes_number(out, colour / 36 * 20);
        code |= vidfrm_bytes_text(out, ";");
        code |= vidfrm_bytes_number(out, colour / 6 % 6 * 20);
        code |= vidfrm_bytes_text(out, ";");
        code |= vidfrm_bytes_number(out, colour % 6 * 20);
    }
    for (band = 0; band < height; band += 6) {
        uint8_t used[216];
        uint32_t rows = height - band < 6 ? height - band : 6;
        int first = 1;

        memset(used, 0, sizeof used);
        for (y = 0; y < rows; y++)
            for (x = 0; x < width; x++)
                used[work[(size_t)(band + y) * width + x]] = 1;
        for (colour = 0; colour < 216; colour++) {
            uint32_t run = 0;
            unsigned last = 0;

            if (!used[colour])
                continue;
            /* Back to the left of the band for each colour after its
             * first. */
            if (!first)
                code |= vidfrm_bytes_text(out, "$");
            first = 0;
            code |= vidfrm_bytes_text(out, "#");
            code |= vidfrm_bytes_number(out, colour);
            for (x = 0; x <= width; x++) {
                unsigned six = 0;

                if (x < width)
                    for (y = 0; y < rows; y++)
                        if (work[(size_t)(band + y) * width + x] == colour)
                            six |= 1u << y;
                if (x < width && run && six == last) {
                    run++;
                    continue;
                }
                /* A run of four or more is said once with its count. */
                if (run >= 4) {
                    uint8_t one = (uint8_t)(63 + last);

                    code |= vidfrm_bytes_text(out, "!");
                    code |= vidfrm_bytes_number(out, run);
                    code |= vidfrm_bytes_put(out, &one, 1);
                } else {
                    uint8_t some[3];

                    memset(some, (int)(63 + last), 3);
                    code |= vidfrm_bytes_put(out, some, run);
                }
                last = six;
                run  = 1;
            }
        }
        code |= vidfrm_bytes_text(out, "-");
    }
    code |= vidfrm_bytes_text(out, "\033\\");
    return code == VIDFRM_OK ? VIDFRM_OK : VIDFRM_E_MEMORY;
}
