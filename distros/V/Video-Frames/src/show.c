#include "vidfrm/show.h"

#include <string.h>

/* ---- the size a kind shows at ----------------------------------------------- */

static int is_picture(int kind)
{
    return kind == VIDFRM_KIND_SIXEL || kind == VIDFRM_KIND_ITERM || kind == VIDFRM_KIND_KITTY;
}

/* The pixels of a cell: the window's own, or 8 by 16 where it has not
 * said. */
static void cell_of(const vidfrm_window *window, uint32_t *wide, uint32_t *high)
{
    *wide = window->cell_width ? window->cell_width : 8;
    *high = window->cell_height ? window->cell_height : 16;
}

void vidfrm_show_size(int kind, const vidfrm_window *window, uint32_t *width, uint32_t *height)
{
    uint32_t rows = window && window->rows > 1 ? window->rows - 1 : 1;
    uint32_t columns = window && window->columns ? window->columns : 1;
    uint32_t across, down, side, cell_wide, cell_high;

    if (is_picture(kind)) {
        cell_of(window, &cell_wide, &cell_high);
        across = columns > VIDFRM_SHOWN_MOST ? VIDFRM_SHOWN_MOST : columns * cell_wide;
        down   = rows > VIDFRM_SHOWN_MOST ? VIDFRM_SHOWN_MOST : rows * cell_high;
    } else {
        /* A cell is one pixel across and two down. */
        across = columns;
        down   = rows > VIDFRM_SHOWN_MOST ? VIDFRM_SHOWN_MOST : 2 * rows;
    }
    side = across < down ? across : down;
    if (side > VIDFRM_SHOWN_MOST)
        side = VIDFRM_SHOWN_MOST;
    side &= ~(uint32_t)1;
    if (side < 2)
        side = 2;
    if (width)
        *width = side;
    if (height)
        *height = side;
}

/* A kind whose picture the terminal brings to the size it is shown at. */
static uint32_t sent_of(int kind, uint32_t side)
{
    return (kind == VIDFRM_KIND_KITTY || kind == VIDFRM_KIND_ITERM) && side > VIDFRM_SENT_MOST ? VIDFRM_SENT_MOST : side;
}

void vidfrm_show_sent(int kind, const vidfrm_window *window, uint32_t *width, uint32_t *height)
{
    uint32_t side;

    vidfrm_show_size(kind, window, &side, NULL);
    side = sent_of(kind, side);
    if (width)
        *width = side;
    if (height)
        *height = side;
}

/* Where the shown square begins, in cells from 1, so that it sits in the
 * middle of the window less its last row. */
static void corner_of(int kind, const vidfrm_window *window, uint32_t side, uint32_t *row, uint32_t *column)
{
    uint32_t rows = window->rows > 1 ? window->rows - 1 : 1, columns = window->columns ? window->columns : 1;
    uint32_t across = side, down = side / 2, cell_wide, cell_high;

    if (is_picture(kind)) {
        cell_of(window, &cell_wide, &cell_high);
        across = (side + cell_wide - 1) / cell_wide;
        down   = (side + cell_high - 1) / cell_high;
    }
    *column = (columns > across ? (columns - across) / 2 : 0) + 1;
    *row    = (rows > down ? (rows - down) / 2 : 0) + 1;
}

size_t vidfrm_show_room(int kind, const vidfrm_window *window)
{
    uint32_t side;
    size_t pixels, text;

    if (!window)
        return 0;
    vidfrm_show_sent(kind, window, &side, NULL);
    pixels = (size_t)side * side;
    switch (kind) {
    case VIDFRM_KIND_CHARACTERS:
        text = pixels / 2 + (size_t)side / 2 * 24;
        break;
    case VIDFRM_KIND_BLOCKS256:
        text = pixels / 2 * 26 + (size_t)side / 2 * 28;
        break;
    case VIDFRM_KIND_BLOCKS:
        text = pixels / 2 * 44 + (size_t)side / 2 * 28;
        break;
    case VIDFRM_KIND_SIXEL:
        /* The picture, and a byte a pixel to work it out in. */
        text = vidfrm_sixel_size(side, side) + pixels;
        break;
    case VIDFRM_KIND_ITERM:
        /* The PNG as letters, and the PNG itself. */
        text = vidfrm_base64_size(vidfrm_png_stored_size(side, side)) + vidfrm_png_stored_size(side, side) + 128;
        break;
    case VIDFRM_KIND_KITTY:
        /* The pixels as letters in pieces of 4,096, each with a few bytes
         * round it. */
        text = vidfrm_base64_size(pixels * 3) + (vidfrm_base64_size(pixels * 3) / 4096 + 1) * 16 + 128;
        break;
    default:
        return 0;
    }
    /* What holds the screen still, where the cursor goes, and the frame
     * brought to size. */
    return text + 64 + pixels * 3;
}

/* ---- a frame brought to size ------------------------------------------------ */

int vidfrm_show_scaled(uint8_t *rgb, uint32_t to_width, uint32_t to_height,
                       const uint8_t *rgba, uint32_t width, uint32_t height)
{
    uint32_t fit_wide, fit_high, left, top, x, y;

    if (!rgb || !rgba || !to_width || !to_height || !width || !height)
        return VIDFRM_E_ARGUMENT;
    /* As large as fits, with its shape kept. */
    if ((uint64_t)width * to_height >= (uint64_t)height * to_width) {
        fit_wide = to_width;
        fit_high = (uint32_t)((uint64_t)height * to_width / width);
    } else {
        fit_high = to_height;
        fit_wide = (uint32_t)((uint64_t)width * to_height / height);
    }
    if (!fit_wide)
        fit_wide = 1;
    if (!fit_high)
        fit_high = 1;
    left = (to_width - fit_wide) / 2;
    top  = (to_height - fit_high) / 2;
    memset(rgb, 0, (size_t)to_width * to_height * 3);
    for (y = 0; y < fit_high; y++) {
        /* The rows and columns a shown pixel covers: from where it begins
         * to where the next begins, and at least one. */
        uint32_t y0 = (uint32_t)((uint64_t)y * height / fit_high), y1 = (uint32_t)((uint64_t)(y + 1) * height / fit_high);

        if (y1 <= y0)
            y1 = y0 + 1;
        for (x = 0; x < fit_wide; x++) {
            uint32_t x0 = (uint32_t)((uint64_t)x * width / fit_wide), x1 = (uint32_t)((uint64_t)(x + 1) * width / fit_wide);
            uint64_t sum[3] = { 0, 0, 0 }, count;
            uint8_t *to = rgb + ((size_t)(top + y) * to_width + left + x) * 3;
            uint32_t sx, sy;

            if (x1 <= x0)
                x1 = x0 + 1;
            for (sy = y0; sy < y1; sy++) {
                const uint8_t *from = rgba + ((size_t)sy * width + x0) * 4;

                for (sx = x0; sx < x1; sx++, from += 4) {
                    sum[0] += from[0];
                    sum[1] += from[1];
                    sum[2] += from[2];
                }
            }
            count = (uint64_t)(x1 - x0) * (y1 - y0);
            to[0] = (uint8_t)((sum[0] + count / 2) / count);
            to[1] = (uint8_t)((sum[1] + count / 2) / count);
            to[2] = (uint8_t)((sum[2] + count / 2) / count);
        }
    }
    return VIDFRM_OK;
}

/* ---- the kinds that are text ------------------------------------------------ */

unsigned vidfrm_nearest256(unsigned red, unsigned green, unsigned blue)
{
    static const uint8_t steps[6] = { 0, 95, 135, 175, 215, 255 };
    unsigned best = 16, n;
    uint32_t least = 0xFFFFFFFFu;

    /* The 216 of the cube and then the 24 greys, the lower number where
     * two are as near. The first 16 are whatever a terminal makes them. */
    for (n = 16; n < 256; n++) {
        int r, g, b;
        uint32_t far;

        if (n < 232) {
            r = steps[(n - 16) / 36];
            g = steps[(n - 16) / 6 % 6];
            b = steps[(n - 16) % 6];
        } else {
            r = g = b = (int)(8 + 10 * (n - 232));
        }
        r -= (int)red;
        g -= (int)green;
        b -= (int)blue;
        far = (uint32_t)(r * r + g * g + b * b);
        if (far < least) {
            least = far;
            best  = n;
        }
    }
    return best;
}

static int moved(vidfrm_bytes *out, uint32_t row, uint32_t column)
{
    int code = vidfrm_bytes_text(out, "\033[");

    code |= vidfrm_bytes_number(out, row);
    code |= vidfrm_bytes_text(out, ";");
    code |= vidfrm_bytes_number(out, column);
    return code | vidfrm_bytes_text(out, "H");
}

static int characters(vidfrm_bytes *out, const uint8_t *rgb, uint32_t side, uint32_t row, uint32_t column)
{
    static const char ten[] = " .:-=+*#%@";
    uint32_t x, y;
    int code = VIDFRM_OK;

    for (y = 0; y < side; y += 2) {
        code |= moved(out, row + y / 2, column);
        for (x = 0; x < side; x++) {
            const uint8_t *upper = rgb + ((size_t)y * side + x) * 3, *lower = upper + (size_t)side * 3;
            /* The mean of the two pixels of the cell, as brightness. */
            uint32_t bright = (2126u * (upper[0] + lower[0]) + 7152u * (upper[1] + lower[1]) + 722u * (upper[2] + lower[2])) / 20000;

            code |= vidfrm_bytes_put(out, &ten[bright * 10 / 256], 1);
        }
    }
    return code;
}

static int colour(vidfrm_bytes *out, int ground, int whole, const uint8_t *pixel)
{
    int code = vidfrm_bytes_text(out, ground ? "\033[48;" : "\033[38;");

    if (whole) {
        code |= vidfrm_bytes_text(out, "2;");
        code |= vidfrm_bytes_number(out, pixel[0]);
        code |= vidfrm_bytes_text(out, ";");
        code |= vidfrm_bytes_number(out, pixel[1]);
        code |= vidfrm_bytes_text(out, ";");
        code |= vidfrm_bytes_number(out, pixel[2]);
    } else {
        code |= vidfrm_bytes_text(out, "5;");
        code |= vidfrm_bytes_number(out, vidfrm_nearest256(pixel[0], pixel[1], pixel[2]));
    }
    return code | vidfrm_bytes_text(out, "m");
}

/* The upper half block: its ink is the upper pixel of the cell and its
 * ground the lower. A colour is said only where it changes along a row. */
static int blocks(vidfrm_bytes *out, const uint8_t *rgb, uint32_t side, uint32_t row, uint32_t column, int whole)
{
    uint32_t x, y;
    int code = VIDFRM_OK;

    for (y = 0; y < side; y += 2) {
        const uint8_t *ink = NULL, *ground = NULL;

        code |= moved(out, row + y / 2, column);
        for (x = 0; x < side; x++) {
            const uint8_t *upper = rgb + ((size_t)y * side + x) * 3, *lower = upper + (size_t)side * 3;

            if (!ink || memcmp(ink, upper, 3) != 0)
                code |= colour(out, 0, whole, upper);
            if (!ground || memcmp(ground, lower, 3) != 0)
                code |= colour(out, 1, whole, lower);
            ink    = upper;
            ground = lower;
            code |= vidfrm_bytes_text(out, "\xE2\x96\x80");
        }
        code |= vidfrm_bytes_text(out, "\033[0m");
    }
    return code;
}

/* ---- the kinds that are pictures -------------------------------------------- */

/* A picture of `side` pixels a side, shown `shown` pixels a side: the
 * terminal brings it to that size. */
static int iterm(vidfrm_bytes *out, const uint8_t *rgb, uint32_t side, uint32_t shown, uint8_t *work)
{
    size_t png = vidfrm_png_stored(work, rgb, side, side), letters = vidfrm_base64_size(png);
    int code;

    code = vidfrm_bytes_text(out, "\033]1337;File=inline=1;size=");
    code |= vidfrm_bytes_number(out, (uint32_t)png);
    code |= vidfrm_bytes_text(out, ";width=");
    code |= vidfrm_bytes_number(out, shown);
    code |= vidfrm_bytes_text(out, "px;height=");
    code |= vidfrm_bytes_number(out, shown);
    code |= vidfrm_bytes_text(out, "px;preserveAspectRatio=0:");
    if (code != VIDFRM_OK || letters > out->room - out->len)
        return VIDFRM_E_MEMORY;
    out->len += vidfrm_base64(out->at + out->len, work, png);
    return vidfrm_bytes_text(out, "\a");
}

/* across and down are the cells the picture is to fill, where it is
 * sent smaller than it is shown, and nought where it is sent whole. */
static int kitty(vidfrm_bytes *out, const uint8_t *rgb, uint32_t side, uint32_t across, uint32_t down)
{
    size_t left = (size_t)side * side * 3;
    int code, first = 1;

    /* One picture, number 1, sent whole each time and so replaced where
     * it stands. The cursor is not moved by it, and nothing is answered. */
    code = vidfrm_bytes_text(out, "\033_Ga=T,f=24,i=1,p=1,q=2,C=1,s=");
    code |= vidfrm_bytes_number(out, side);
    code |= vidfrm_bytes_text(out, ",v=");
    code |= vidfrm_bytes_number(out, side);
    if (across) {
        code |= vidfrm_bytes_text(out, ",c=");
        code |= vidfrm_bytes_number(out, across);
        code |= vidfrm_bytes_text(out, ",r=");
        code |= vidfrm_bytes_number(out, down);
    }
    while (code == VIDFRM_OK) {
        /* 3,072 bytes are 4,096 letters. */
        size_t some = left > 3072 ? 3072 : left;

        if (!first)
            code |= vidfrm_bytes_text(out, "\033_G");
        code |= vidfrm_bytes_text(out, first ? (left > some ? ",m=1;" : ",m=0;") : (left > some ? "m=1;" : "m=0;"));
        first = 0;
        if (code != VIDFRM_OK || vidfrm_base64_size(some) > out->room - out->len)
            return VIDFRM_E_MEMORY;
        out->len += vidfrm_base64(out->at + out->len, rgb, some);
        code |= vidfrm_bytes_text(out, "\033\\");
        rgb  += some;
        left -= some;
        if (!left)
            break;
    }
    return code;
}

int vidfrm_show_bytes(vidfrm_bytes *out, int kind, const uint8_t *rgba, uint32_t width, uint32_t height,
                      const vidfrm_window *window)
{
    uint32_t side, shown, row, column;
    size_t pixels, work_size;
    uint8_t *rgb, *work;
    vidfrm_bytes text;
    int code;

    if (!out || !out->at || !rgba || !window || !width || !height || kind < VIDFRM_KIND_CHARACTERS || kind > VIDFRM_KIND_KITTY)
        return VIDFRM_E_ARGUMENT;
    /* The square of the window it fills, and the size it is sent at,
     * which is smaller where the terminal brings a picture to size. */
    vidfrm_show_size(kind, window, &shown, NULL);
    corner_of(kind, window, shown, &row, &column);
    side = sent_of(kind, shown);
    pixels = (size_t)side * side;
    /* The frame at its shown size is kept at the end of the room, with
     * what a picture is worked out in before it, and the bytes are
     * written from the front. */
    work_size = kind == VIDFRM_KIND_SIXEL ? pixels : kind == VIDFRM_KIND_ITERM ? vidfrm_png_stored_size(side, side) : 0;
    if (out->room - out->len < pixels * 3 + work_size)
        return VIDFRM_E_MEMORY;
    rgb  = out->at + out->room - pixels * 3;
    work = rgb - work_size;
    /* A frame of a size brought to a side of a size is never refused. */
    (void)vidfrm_show_scaled(rgb, side, side, rgba, width, height);
    vidfrm_bytes_begin(&text, out->at + out->len, (size_t)(work - (out->at + out->len)));
    /* The marks that hold the screen still while a frame is drawn. */
    code = vidfrm_bytes_text(&text, "\033[?2026h");
    switch (kind) {
    case VIDFRM_KIND_CHARACTERS:
        code |= characters(&text, rgb, side, row, column);
        break;
    case VIDFRM_KIND_BLOCKS256:
    case VIDFRM_KIND_BLOCKS:
        code |= blocks(&text, rgb, side, row, column, kind == VIDFRM_KIND_BLOCKS);
        break;
    case VIDFRM_KIND_SIXEL:
        code |= moved(&text, row, column);
        code |= vidfrm_sixel(&text, rgb, side, side, work);
        break;
    case VIDFRM_KIND_ITERM:
        code |= moved(&text, row, column);
        code |= iterm(&text, rgb, side, shown, work);
        break;
    default:
        code |= moved(&text, row, column);
        if (side < shown) {
            uint32_t cell_wide, cell_high;

            cell_of(window, &cell_wide, &cell_high);
            code |= kitty(&text, rgb, side, (shown + cell_wide - 1) / cell_wide, (shown + cell_high - 1) / cell_high);
        } else {
            code |= kitty(&text, rgb, side, 0, 0);
        }
        break;
    }
    code |= vidfrm_bytes_text(&text, "\033[?2026l");
    if (code != VIDFRM_OK)
        return VIDFRM_E_MEMORY;
    out->len += text.len;
    return VIDFRM_OK;
}
