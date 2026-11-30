#include "piclock/picker.h"

#include "piclock/piclock.h"
#include "piclock/wipe.h"

#include <string.h>

/* The picker: how a picture lies over the cells of a terminal, what a press
 * on a cell means, what is written to draw it, and the asking itself. All of
 * it speaks to a terminal through four things it is handed (picker.h), so
 * that it can be run against a terminal that is not there. */

/* No terminal has more cells a side than this, and every sum here is made
 * for that many. */
#define CELLS_MOST 4096

/* ---- how a picture lies over the cells ------------------------------------ */

static int view_begun(piclock_view *v, uint32_t width, uint32_t height, int turn, uint32_t cols, uint32_t rows)
{
    memset(v, 0, sizeof *v);
    if (!width || !height || !cols || !rows || turn < 1 || turn > 8)
        return 0;
    v->width  = width;
    v->height = height;
    v->turn   = turn;
    v->wide   = turn >= 5 ? height : width;
    v->high   = turn >= 5 ? width : height;
    v->cols   = cols > CELLS_MOST ? CELLS_MOST : cols;
    v->rows   = rows > CELLS_MOST ? CELLS_MOST : rows;
    return 1;
}

static void view_centred(piclock_view *v)
{
    v->left = (v->cols - v->across) / 2;
    v->top  = (v->rows - (v->down + 1) / 2) / 2;
}

int piclock_view_whole(piclock_view *view, uint32_t width, uint32_t height, int turn, uint32_t cols, uint32_t rows,
                       uint32_t cell_wide, uint32_t cell_high)
{
    piclock_view *v = view;
    uint64_t m, n, across, down;

    if (!view_begun(v, width, height, turn, cols, rows))
        return 0;
    /* The picture's shape, in dots that are as wide as a cell and half as
     * high: its width times this, over its height times that. */
    if (!cell_wide || !cell_high || cell_wide > 4096 || cell_high > 4096) {
        cell_wide = 1;
        cell_high = 2;
    }
    across = (uint64_t)v->wide * cell_high;
    down   = (uint64_t)v->high * 2 * cell_wide;
    if (v->wide <= v->cols && v->high <= 2 * v->rows) {
        /* It fits as it is: each pixel is as many dots as there is room for. */
        m = v->cols / v->wide;
        n = 2 * v->rows / v->high;
        if (n < m)
            m = n;
        v->across = (uint32_t)(v->wide * m);
        v->down   = (uint32_t)(v->high * m);
        v->num_x  = v->num_y = 1;
        v->den_x  = v->den_y = (uint32_t)m;
    } else {
        /* It does not: as wide as the cells, or as high, and of its shape. */
        v->across = v->cols;
        n = (down * v->cols + across / 2) / across;
        if (n > 2 * (uint64_t)v->rows) {
            n = 2 * (uint64_t)v->rows;
            m = (across * n + down / 2) / down;
            v->across = (uint32_t)(m < 1 ? 1 : m > v->cols ? v->cols : m);
        }
        v->down  = (uint32_t)(n < 1 ? 1 : n);
        v->num_x = v->wide;
        v->den_x = v->across;
        v->num_y = v->high;
        v->den_y = v->down;
    }
    view_centred(v);
    return 1;
}

/* Where a window of room places begins on a line of all of them, so that
 * place at is near its middle and the window does not run off either end. */
static uint64_t begun_at(uint64_t at, uint64_t room, uint64_t all)
{
    uint64_t first = at > room / 2 ? at - room / 2 : 0;

    return first > all - room ? all - room : first;
}

int piclock_view_near(piclock_view *view, uint32_t width, uint32_t height, int turn, uint32_t cols, uint32_t rows,
                      uint32_t u, uint32_t w, uint32_t radius, uint32_t reach)
{
    piclock_view *v = view;
    uint64_t per = 2 * (uint64_t)radius + 1, across = reach ? reach : PICLOCK_PICKER_REACH, s, m, cells, fit;

    if (!view_begun(v, width, height, turn, cols, rows))
        return 0;
    if (u >= v->wide)
        u = v->wide - 1;
    if (w >= v->high)
        w = v->high - 1;
    if (per >= across) {
        /* A dot is s pixels each way, so a cell is s wide and twice s high,
         * and the cells are counted from the picture's corner. */
        s = per / across;
        cells = (v->wide + s - 1) / s;
        if (cells <= v->cols) {
            v->across = (uint32_t)cells;
        } else {
            v->x0     = (uint32_t)(begun_at(u / s, v->cols, cells) * s);
            v->across = v->cols;
        }
        cells = (v->high + 2 * s - 1) / (2 * s);
        if (cells <= v->rows) {
            v->down = (uint32_t)((v->high + s - 1) / s);
        } else {
            v->y0   = (uint32_t)(begun_at(w / (2 * s), v->rows, cells) * 2 * s);
            v->down = 2 * v->rows;
        }
        v->num_x = v->num_y = (uint32_t)s;
        v->den_x = v->den_y = 1;
    } else {
        /* A pixel is m dots each way, so it is m columns wide and half of m
         * rows high: an even number, and a smaller one where there are not
         * that many cells. */
        m = 2 * ((across + 2 * per - 1) / (2 * per));
        while (m > 2 && (m > v->cols || m / 2 > v->rows))
            m -= 2;
        fit = v->cols / m ? v->cols / m : 1;
        if (v->wide <= fit) {
            v->across = (uint32_t)(v->wide * m);
        } else {
            v->x0     = (uint32_t)begun_at(u, fit, v->wide);
            v->across = (uint32_t)(fit * m);
        }
        if (v->across > v->cols)
            v->across = v->cols;
        fit = v->rows / (m / 2) ? v->rows / (m / 2) : 1;
        if (v->high <= fit) {
            v->down = (uint32_t)(v->high * m);
        } else {
            v->y0   = (uint32_t)begun_at(w, fit, v->high);
            v->down = (uint32_t)(fit * m);
        }
        if (v->down > 2 * v->rows)
            v->down = 2 * v->rows;
        v->num_x = v->num_y = 1;
        v->den_x = v->den_y = (uint32_t)m;
    }
    view_centred(v);
    return 1;
}

int piclock_view_shown(const piclock_view *view, uint32_t col, uint32_t row, uint32_t *u, uint32_t *v)
{
    uint64_t c, r, x, y;

    if (!view->den_x || col < view->left || row < view->top)
        return 0;
    c = col - view->left;
    r = row - view->top;
    if (c >= view->across || 2 * r >= view->down)
        return 0;
    x = view->x0 + (2 * c + 1) * view->num_x / (2 * (uint64_t)view->den_x);
    y = view->y0 + (2 * r + 1) * view->num_y / view->den_y;
    *u = (uint32_t)(x >= view->wide ? view->wide - 1 : x);
    *v = (uint32_t)(y >= view->high ? view->high - 1 : y);
    return 1;
}

/* The turns, as a JPEG's Exif block numbers them: where a pixel of the
 * picture as shown is in the picture as stored, and the other way. */
static void stored_of(const piclock_view *v, uint32_t u, uint32_t w, uint32_t *x, uint32_t *y)
{
    uint32_t right = v->width - 1, foot = v->height - 1;

    switch (v->turn) {
    case 2:  *x = right - u; *y = w;        break;
    case 3:  *x = right - u; *y = foot - w; break;
    case 4:  *x = u;         *y = foot - w; break;
    case 5:  *x = w;         *y = u;        break;
    case 6:  *x = w;         *y = foot - u; break;
    case 7:  *x = right - w; *y = foot - u; break;
    case 8:  *x = right - w; *y = u;        break;
    default: *x = u;         *y = w;        break;
    }
}

static void shown_of(const piclock_view *v, uint32_t x, uint32_t y, uint32_t *u, uint32_t *w)
{
    uint32_t right = v->width - 1, foot = v->height - 1;

    switch (v->turn) {
    case 2:  *u = right - x; *w = y;         break;
    case 3:  *u = right - x; *w = foot - y;  break;
    case 4:  *u = x;         *w = foot - y;  break;
    case 5:  *u = y;         *w = x;         break;
    case 6:  *u = foot - y;  *w = x;         break;
    case 7:  *u = foot - y;  *w = right - x; break;
    case 8:  *u = y;         *w = right - x; break;
    default: *u = x;         *w = y;         break;
    }
}

int piclock_view_click(const piclock_view *view, uint32_t col, uint32_t row, piclock_click *click)
{
    uint32_t u, w, x, y;

    if (!piclock_view_shown(view, col, row, &u, &w))
        return 0;
    stored_of(view, u, w, &x, &y);
    click->x = x;
    click->y = y;
    return 1;
}

int piclock_view_cell(const piclock_view *view, const piclock_click *click, uint32_t *col, uint32_t *row)
{
    uint32_t u, w;
    uint64_t c, r;

    if (!view->den_x || click->x < 0 || click->y < 0 || click->x >= (int64_t)view->width
        || click->y >= (int64_t)view->height)
        return 0;
    shown_of(view, (uint32_t)click->x, (uint32_t)click->y, &u, &w);
    if (u < view->x0 || w < view->y0)
        return 0;
    c = (uint64_t)(u - view->x0) * view->den_x / view->num_x;
    r = (uint64_t)(w - view->y0) * view->den_y / view->num_y;
    if (c >= view->across || r >= view->down)
        return 0;
    *col = view->left + (uint32_t)c;
    *row = view->top + (uint32_t)(r / 2);
    return 1;
}

void piclock_view_image(const piclock_view *view, const piclock_pixels *picture,
                        uint32_t cell_wide, uint32_t cell_high, uint8_t *rgb)
{
    const piclock_view *v = view;
    const uint8_t *at;
    uint64_t sum[3], solid, count, whole, xa, xb, ya, yb, X, Y, wide, high, by_x, by_y;
    uint32_t x1, y1, x2, y2, x, y, swap, backdrop;
    int k;

    wide = (uint64_t)v->across * cell_wide;
    high = (uint64_t)((v->down + 1) / 2) * cell_high;
    if (!v->den_x || !cell_wide || !cell_high || !picture->rgba || picture->width != v->width
        || picture->height != v->height) {
        memset(rgb, 0, (size_t)(wide * high * 3));
        return;
    }
    /* A cell is one dot wide and two high, so a pixel of what is made here
     * is this much of the picture each way, as two fractions over these. */
    by_x = (uint64_t)v->den_x * cell_wide;
    by_y = (uint64_t)v->den_y * cell_high;
    for (Y = 0; Y < high; Y++) {
        ya = v->y0 + Y * 2 * v->num_y / by_y;
        yb = v->y0 + ((Y + 1) * 2 * v->num_y + by_y - 1) / by_y;
        if (yb > v->high)
            yb = v->high;
        if (ya >= yb)
            ya = yb - 1;
        for (X = 0; X < wide; X++, rgb += 3) {
            xa = v->x0 + X * v->num_x / by_x;
            xb = v->x0 + ((X + 1) * v->num_x + by_x - 1) / by_x;
            if (xb > v->wide)
                xb = v->wide;
            if (xa >= xb)
                xa = xb - 1;
            /* A block of the picture as shown is a block of it as stored. */
            stored_of(v, (uint32_t)xa, (uint32_t)ya, &x1, &y1);
            stored_of(v, (uint32_t)(xb - 1), (uint32_t)(yb - 1), &x2, &y2);
            if (x1 > x2) {
                swap = x1;
                x1   = x2;
                x2   = swap;
            }
            if (y1 > y2) {
                swap = y1;
                y1   = y2;
                y2   = swap;
            }
            sum[0] = sum[1] = sum[2] = solid = 0;
            for (y = y1; y <= y2; y++) {
                at = picture->rgba + ((size_t)y * v->width + x1) * 4;
                for (x = x1; x <= x2; x++, at += 4) {
                    sum[0] += (uint64_t)at[0] * at[3];
                    sum[1] += (uint64_t)at[1] * at[3];
                    sum[2] += (uint64_t)at[2] * at[3];
                    solid  += at[3];
                }
            }
            count    = (uint64_t)(x2 - x1 + 1) * (y2 - y1 + 1);
            whole    = count * 255;
            backdrop = (X / cell_wide + Y * 2 / cell_high) & 1 ? 0x58 : 0x38;
            for (k = 0; k < 3; k++)
                rgb[k] = (uint8_t)((sum[k] + backdrop * (whole - solid) + whole / 2) / whole);
        }
    }
}

/* ---- what is written ------------------------------------------------------ */

typedef struct {
    uint8_t *bytes;
    size_t   len, room;
    int      failed;
} buffer;

static void put(buffer *b, const void *bytes, size_t len)
{
    uint8_t *grown;
    size_t room;

    if (b->failed)
        return;
    if (len > b->room - b->len) {
        room  = (b->room + len) * 2 + 256;
        grown = (uint8_t *)piclock_malloc(room);
        if (!grown) {
            b->failed = 1;
            return;
        }
        if (b->len)
            memcpy(grown, b->bytes, b->len);
        if (b->bytes) {
            piclock_wipe(b->bytes, b->room);
            piclock_free(b->bytes);
        }
        b->bytes = grown;
        b->room  = room;
    }
    memcpy(b->bytes + b->len, bytes, len);
    b->len += len;
}

static void put_text(buffer *b, const char *text)
{
    put(b, text, strlen(text));
}

static void put_number(buffer *b, uint64_t number)
{
    char digits[24];
    size_t at = sizeof digits;

    do {
        digits[--at] = (char)('0' + number % 10);
        number /= 10;
    } while (number);
    put(b, digits + at, sizeof digits - at);
}

static void put_32(buffer *b, uint32_t number)
{
    uint8_t four[4];

    four[0] = (uint8_t)(number >> 24);
    four[1] = (uint8_t)(number >> 16);
    four[2] = (uint8_t)(number >> 8);
    four[3] = (uint8_t)number;
    put(b, four, 4);
}

static void buffer_free(buffer *b)
{
    if (b->bytes) {
        piclock_wipe(b->bytes, b->room);
        piclock_free(b->bytes);
    }
    memset(b, 0, sizeof *b);
}

/* To a cell, counted from 0. */
static void put_place(buffer *b, uint32_t col, uint32_t row)
{
    put_text(b, "\033[");
    put_number(b, (uint64_t)row + 1);
    put_text(b, ";");
    put_number(b, (uint64_t)col + 1);
    put_text(b, "H");
}

/* Bytes as base64, with its padding. */
static void put_base64(buffer *b, const uint8_t *in, size_t len)
{
    static const char letters[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    char four[4];
    uint32_t three;
    size_t i;

    for (i = 0; i < len; i += 3) {
        three = (uint32_t)in[i] << 16;
        if (i + 1 < len)
            three |= (uint32_t)in[i + 1] << 8;
        if (i + 2 < len)
            three |= in[i + 2];
        four[0] = letters[three >> 18];
        four[1] = letters[(three >> 12) & 63];
        four[2] = i + 1 < len ? letters[(three >> 6) & 63] : '=';
        four[3] = i + 2 < len ? letters[three & 63] : '=';
        put(b, four, 4);
    }
}

/* One of the 256 colours for a colour, and which one depends on where it is
 * drawn: between the two nearest of the six levels each of red, green and
 * blue has, or of the greys for what is nearly grey, the choice goes by a
 * pattern laid over the cells, so that an area of one colour is drawn as a
 * mix that is nearer that colour than either. The pattern is laid at half
 * its strength: a cell is a large thing to scatter, and a colour within a
 * quarter of the way to a level is drawn as that level. */
static int colour_256(const uint8_t *rgb, uint32_t x, uint32_t y)
{
    static const uint8_t pattern[4][4] = { { 0, 8, 2, 10 }, { 12, 4, 14, 6 }, { 3, 11, 1, 9 }, { 15, 7, 13, 5 } };
    static const int level[6] = { 0, 95, 135, 175, 215, 255 };
    int threshold = 8 + pattern[y & 3][x & 3], most = rgb[0], least = rgb[0], at[3], k, i, grey, low, high;

    for (k = 1; k < 3; k++) {
        most  = rgb[k] > most ? rgb[k] : most;
        least = rgb[k] < least ? rgb[k] : least;
    }
    if (most - least < 12) {
        /* Black, 24 greys from 8 up in tens, and white. */
        grey = (rgb[0] + rgb[1] + rgb[2]) / 3;
        i    = grey < 8 ? -1 : grey >= 238 ? 23 : (grey - 8) / 10;
        low  = i < 0 ? 0 : 8 + 10 * i;
        high = i >= 23 ? 255 : 18 + 10 * i;
        if ((grey - low) * 32 > threshold * (high - low))
            i++;
        return i < 0 ? 16 : i > 23 ? 231 : 232 + i;
    }
    for (k = 0; k < 3; k++) {
        for (i = 0; i < 4 && rgb[k] >= level[i + 1]; i++)
            ;
        at[k] = (rgb[k] - level[i]) * 32 > threshold * (level[i + 1] - level[i]) ? i + 1 : i;
    }
    return 16 + 36 * at[0] + 6 * at[1] + at[2];
}

/* The colour of what is written next, or of what it is written on: only
 * where it is not the one already set. */
static void put_colour(buffer *b, int colours, int ground, const uint8_t *rgb, uint32_t x, uint32_t y, long *set)
{
    long wanted = colours == PICLOCK_PICKER_FULL ? ((long)rgb[0] << 16) | ((long)rgb[1] << 8) | rgb[2]
                                                 : colour_256(rgb, x, y);

    if (*set == wanted)
        return;
    *set = wanted;
    put_text(b, ground ? "\033[48;" : "\033[38;");
    if (colours == PICLOCK_PICKER_FULL) {
        put_text(b, "2;");
        put_number(b, rgb[0]);
        put_text(b, ";");
        put_number(b, rgb[1]);
        put_text(b, ";");
        put_number(b, rgb[2]);
    } else {
        put_text(b, "5;");
        put_number(b, (uint64_t)wanted);
    }
    put_text(b, "m");
}

/* ---- a picture, as a file a terminal can be sent --------------------------- */

/* The check a PNG ends each of its chunks with. */
static uint32_t crc_more(uint32_t crc, const uint8_t *bytes, size_t len)
{
    uint32_t table[16], c;
    size_t i;
    int k;

    for (i = 0; i < 16; i++) {
        c = (uint32_t)i;
        for (k = 0; k < 4; k++)
            c = c & 1 ? (c >> 1) ^ UINT32_C(0xEDB88320) : c >> 1;
        table[i] = c;
    }
    for (i = 0; i < len; i++) {
        crc ^= bytes[i];
        crc  = table[crc & 15] ^ (crc >> 4);
        crc  = table[crc & 15] ^ (crc >> 4);
    }
    return crc;
}

static void put_chunk_end(buffer *f, size_t from)
{
    if (!f->failed)
        put_32(f, ~crc_more(UINT32_C(0xFFFFFFFF), f->bytes + from, f->len - from));
}

/* Pixels as a PNG: wide by high of them, three bytes each, a row of them
 * every stride bytes. Nothing in it is packed: each row goes in as it is,
 * in blocks that say only how long they are. */
static void png_made(buffer *f, const uint8_t *rgb, uint32_t wide, uint32_t high, size_t stride)
{
    static const uint8_t first[8] = { 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A };
    size_t raw = (size_t)high * (1 + 3 * (size_t)wide), left = raw, in_block = 0, from, at, piece, row_len = 3 * (size_t)wide;
    uint32_t a = 1, b = 0, y;
    uint8_t head[5];
    const uint8_t *row;
    size_t i;

    f->len = 0;
    put(f, first, 8);
    put_32(f, 13);
    from = f->len;
    put_text(f, "IHDR");
    put_32(f, wide);
    put_32(f, high);
    put(f, "\x08\x02\x00\x00\x00", 5);
    put_chunk_end(f, from);

    put_32(f, (uint32_t)(2 + raw + 5 * ((raw + 65534) / 65535) + 4));
    from = f->len;
    put_text(f, "IDAT");
    put(f, "\x78\x01", 2);
    for (y = 0; y < high; y++) {
        row = rgb + (size_t)y * stride;
        /* A row is a byte that says it is not filtered, and then its
         * pixels: at stands at -1 for that byte. */
        for (at = 0; at < row_len + 1; at += piece) {
            if (!in_block) {
                in_block = left > 65535 ? 65535 : left;
                head[0]  = (uint8_t)(left <= 65535);
                head[1]  = (uint8_t)in_block;
                head[2]  = (uint8_t)(in_block >> 8);
                head[3]  = (uint8_t)~head[1];
                head[4]  = (uint8_t)~head[2];
                put(f, head, 5);
            }
            piece = row_len + 1 - at < in_block ? row_len + 1 - at : in_block;
            if (!at) {
                put(f, "\0", 1);
                if (piece > 1)
                    put(f, row, piece - 1);
            } else {
                put(f, row + at - 1, piece);
            }
            in_block -= piece;
            left     -= piece;
        }
        /* The check of what was packed, which here is the rows themselves. */
        b = (b + a) % 65521;
        for (i = 0; i < row_len; i++) {
            a += row[i];
            b += a;
            if ((i & 4095) == 4095) {
                a %= 65521;
                b %= 65521;
            }
        }
        a %= 65521;
        b %= 65521;
    }
    put_32(f, (b << 16) | a);
    put_chunk_end(f, from);

    put_32(f, 0);
    from = f->len;
    put_text(f, "IEND");
    put_chunk_end(f, from);
}

/* ---- the asking ----------------------------------------------------------- */

enum { NOTHING, PRESS, BACK, UNDO, DONE, QUIT, MOVE, POKE, RESIZE, STOP };

typedef struct {
    int      kind, dx, dy;
    uint32_t col, row;
} event;

typedef struct {
    const piclock_picker_io *io;
    const piclock_pixels    *picture;
    const piclock_cli_asked *asked;
    int           turn, near, again, pointed, starved;
    uint32_t      cols, rows, cell_wide, cell_high, near_u, near_v, point_col, point_row;
    uint32_t      per_wide, per_high;
    piclock_view  view;
    piclock_click made[2][PICLOCK_CLICKS_MAX];
    size_t        count, wanted;
    const char   *note;
    buffer        out, file;
    uint8_t      *shown;
    size_t        shown_len;
} session;

#define ENTER "\033[?1049h\033[?25l\033[?1000h\033[?1006h\033[2J"
#define LEAVE "\033[?1006l\033[?1000l\033[0m\033[?25h\033[?1049l"
#define FORGET "\033_Ga=d,d=A,q=2\033\\"

/* How many pixels of what is drawn go to a cell. In characters it is the
 * four dots a cell can show, or the one where it can show no blocks. As a
 * picture it is as fine as the screen is, where the terminal said how fine
 * that is, and no finer than the picture itself is under a cell, with a
 * floor that keeps a picture shown larger than life from being a blur, and
 * then no more in all than a picture sent to a terminal may have. */
static void per_cell(session *s)
{
    const piclock_view *v = &s->view;
    uint64_t cells = (uint64_t)v->across * ((v->down + 1) / 2), wide, high, most;

    if (!s->io->pictures) {
        s->per_wide = s->per_high = s->io->blocks && s->io->colours != PICLOCK_PICKER_PLAIN ? 2 : 1;
        return;
    }
    wide = (v->num_x + (uint64_t)v->den_x - 1) / v->den_x;
    high = (2 * (uint64_t)v->num_y + v->den_y - 1) / v->den_y;
    wide = wide < 4 ? 4 : wide;
    high = high < 8 ? 8 : high;
    most = s->cell_wide ? s->cell_wide : 16;
    wide = wide > most ? most : wide;
    most = s->cell_high ? s->cell_high : 32;
    high = high > most ? most : high;
    while (cells * wide * high > PICLOCK_PICKER_PIXELS_MOST && (wide > 1 || high > 1)) {
        if (high > 1 && high >= 2 * wide)
            high--;
        else if (wide > 1)
            wide--;
        else
            high--;
    }
    s->per_wide = (uint32_t)wide;
    s->per_high = (uint32_t)high;
}

/* The view for the size the terminal is now, and the pixels it is drawn
 * from. The last row of the terminal is kept for words. 0 when there is no
 * memory for the pixels. */
static int laid_out(session *s)
{
    uint32_t rows, zoom = s->asked->zoom, reach;
    size_t len;
    int shown;

    s->io->size(s->io->ctx, &s->cols, &s->rows, &s->cell_wide, &s->cell_high);
    rows  = s->rows > 1 ? s->rows - 1 : 0;
    reach = (s->io->pictures ? PICLOCK_PICKER_REACH_PIXELS : PICLOCK_PICKER_REACH)
          * (zoom == 2 || zoom == 4 || zoom == 8 ? zoom : 1);
    shown = s->near ? piclock_view_near(&s->view, s->picture->width, s->picture->height, s->turn, s->cols, rows,
                                        s->near_u, s->near_v, s->asked->radius, reach)
                    : piclock_view_whole(&s->view, s->picture->width, s->picture->height, s->turn, s->cols, rows,
                                         s->cell_wide, s->cell_high);
    if (s->shown) {
        piclock_wipe(s->shown, s->shown_len);
        piclock_free(s->shown);
        s->shown = NULL;
    }
    s->shown_len = 0;
    if (!shown) {
        memset(&s->view, 0, sizeof s->view);
        return 1;
    }
    per_cell(s);
    len      = (size_t)s->view.across * s->per_wide * ((s->view.down + 1) / 2) * s->per_high * 3;
    s->shown = (uint8_t *)piclock_malloc(len ? len : 1);
    if (!s->shown) {
        s->starved = 1;
        memset(&s->view, 0, sizeof s->view);
        return 0;
    }
    s->shown_len = len;
    piclock_view_image(&s->view, s->picture, s->per_wide, s->per_high, s->shown);
    if (s->point_col >= s->cols || s->point_row >= rows)
        s->pointed = 0;
    return 1;
}

/* The words on the last row: what was just refused, when something was,
 * then which picture this is where there are several, which click, what a
 * press does here, and which keys do what. For one picture and without a
 * refusal they are at most 74 letters, so that they are whole on a terminal
 * of 80 columns. What does not fit in the row is left out and not cut
 * short: the key that takes a click back first, then the key that ends or
 * the key that goes back, and only then, from its end, the rest. */
static void put_words(session *s)
{
    buffer *b = &s->out;
    size_t from = b->len, most = s->cols ? s->cols - 1 : 0, core, undo = 0, done = 0, back = 0;

    if (s->note) {
        put_text(b, s->note);
        put_text(b, ".  ");
    }
    if (s->asked->of > 1) {
        put_text(b, "picture ");
        put_number(b, s->asked->which);
        put_text(b, " of ");
        put_number(b, s->asked->of);
        put_text(b, ", ");
    }
    if (s->again || s->asked->again)
        put_text(b, "again, ");
    put_text(b, "click ");
    put_number(b, s->count + 1);
    if (s->wanted) {
        put_text(b, " of ");
        put_number(b, s->wanted);
    }
    put_text(b, s->near ? ": press the place" : ": press to look closer");
    /* What is always said, with the way out at its end. */
    core = b->len - from + sizeof ".  q: leave" - 1;
    if (s->near)
        back = sizeof ".  esc: back" - 1;
    if (!s->near && !s->wanted)
        done = sizeof ".  enter: done" - 1;
    if (!s->near && s->count)
        undo = sizeof ".  u: take one back" - 1;
    if (core + back + done + undo > most)
        undo = 0;
    if (core + back + done > most)
        done = 0;
    if (core + back > most)
        back = 0;
    if (back)
        put_text(b, ".  esc: back");
    if (done)
        put_text(b, ".  enter: done");
    if (undo)
        put_text(b, ".  u: take one back");
    put_text(b, ".  q: leave");
    /* No more of it than the row holds, less one cell: a terminal that is
     * written to in its last cell may move everything up a row. */
    if (!b->failed && b->len - from > most)
        b->len = from + most;
}

static int on_picture(const session *s, uint32_t col, uint32_t row)
{
    const piclock_view *v = &s->view;

    return s->shown && col >= v->left && col - v->left < v->across && row >= v->top
        && 2 * (uint64_t)(row - v->top) < v->down;
}

/* Whether a click that was made fell in this cell, where the marks of
 * clicks were asked for. */
static int marked(const session *s, uint32_t col, uint32_t row)
{
    uint32_t c, r;
    size_t i;

    for (i = 0; s->asked->marks && i < s->count; i++)
        if (piclock_view_cell(&s->view, &s->made[s->again][i], &c, &r) && c == col && r == row)
            return 1;
    return 0;
}

/* The pointer the keys move, or the mark of a click: a character of its own
 * in colours no picture is likely to be made of, and a letter where there
 * are no colours. */
static void put_sign(session *s, int pointer)
{
    if (s->io->colours == PICLOCK_PICKER_PLAIN)
        put_text(&s->out, pointer ? "O" : "X");
    else if (s->io->colours == PICLOCK_PICKER_FULL)
        put_text(&s->out, pointer ? "\033[38;2;0;0;0;48;2;255;255;255m+" : "\033[38;2;255;255;255;48;2;200;0;0mx");
    else
        put_text(&s->out, pointer ? "\033[38;5;16;48;5;231m+" : "\033[38;5;231;48;5;160mx");
}

/* One cell of the picture in characters: the two colours and the shape, of
 * the eight a cell split in four can take with its last quarter in the
 * second colour, that are nearest its four dots. ink and ground are the
 * colours set as this is written, which it changes only when it must. */
static void put_cell(session *s, uint32_t col, uint32_t row, long *ink, long *ground)
{
    static const char ramp[] = " .:-=+*#%@";
    static const char *const shape[8] = { " ", "\xE2\x96\x98", "\xE2\x96\x9D", "\xE2\x96\x80",
                                          "\xE2\x96\x96", "\xE2\x96\x8C", "\xE2\x96\x9E", "\xE2\x96\x9B" };
    buffer *b = &s->out;
    const piclock_view *v = &s->view;
    uint32_t c = col - v->left, r = row - v->top;
    size_t stride = (size_t)v->across * s->per_wide * 3;
    const uint8_t *dot[4];
    uint8_t mean[2][3], best[2][3];
    uint32_t sum[2][3], many[2], error, least = UINT32_C(0xFFFFFFFF), mask, chosen = 0;
    int k, i, side, pointer = s->pointed && s->point_col == col && s->point_row == row, colours = s->io->colours;

    if (pointer || marked(s, col, row)) {
        put_sign(s, pointer);
        *ink = *ground = -1;
        return;
    }
    dot[0] = s->shown + (size_t)r * s->per_high * stride + (size_t)c * s->per_wide * 3;
    if (s->per_wide == 1) {
        /* One dot to the cell: its colour, or how light it is. */
        if (colours == PICLOCK_PICKER_PLAIN) {
            put(b, &ramp[(dot[0][0] * 299 + dot[0][1] * 587 + dot[0][2] * 114) / 1000 * 10 / 256], 1);
        } else {
            put_colour(b, colours, 1, dot[0], col, row, ground);
            put(b, " ", 1);
        }
        return;
    }
    dot[1] = dot[0] + 3;
    dot[2] = dot[0] + stride;
    dot[3] = dot[2] + 3;
    for (mask = 0; mask < 8; mask++) {
        memset(sum, 0, sizeof sum);
        many[0] = many[1] = 0;
        for (i = 0; i < 4; i++) {
            side = (mask >> i) & 1;
            many[side]++;
            for (k = 0; k < 3; k++)
                sum[side][k] += dot[i][k];
        }
        error = 0;
        for (side = 0; side < 2; side++)
            for (k = 0; k < 3; k++)
                mean[side][k] = (uint8_t)(many[side] ? (sum[side][k] + many[side] / 2) / many[side] : 0);
        for (i = 0; i < 4; i++)
            for (k = 0; k < 3; k++) {
                side   = dot[i][k] - mean[(mask >> i) & 1][k];
                error += (uint32_t)(side * side);
            }
        if (error < least) {
            least  = error;
            chosen = mask;
            memcpy(best, mean, sizeof best);
        }
    }
    if (chosen)
        put_colour(b, colours, 0, best[1], 2 * col + 1, 2 * row + 1, ink);
    put_colour(b, colours, 1, best[0], 2 * col, 2 * row, ground);
    put_text(b, shape[chosen]);
}

/* A block of cells of the picture, sent as a picture for the terminal to
 * show over exactly those cells, at the cell the cursor is on. */
static void put_picture(session *s, uint32_t c, uint32_t r, uint32_t across, uint32_t down)
{
    buffer *b = &s->out, *f = &s->file;
    size_t stride = (size_t)s->view.across * s->per_wide * 3, at, piece;
    const uint8_t *from = s->shown + (size_t)r * s->per_high * stride + (size_t)c * s->per_wide * 3;
    uint32_t wide = across * s->per_wide, high = down * s->per_high, y;

    if (s->io->pictures == PICLOCK_PICKER_ITERM) {
        png_made(f, from, wide, high, stride);
        put_text(b, "\033]1337;File=inline=1;size=");
        put_number(b, f->len);
        put_text(b, ";width=");
        put_number(b, across);
        put_text(b, ";height=");
        put_number(b, down);
        put_text(b, ";preserveAspectRatio=0:");
        if (!f->failed)
            put_base64(b, f->bytes, f->len);
        put_text(b, "\a");
    } else {
        /* The rows one after another, and then 3072 bytes at a time, which
         * is the 4096 letters one piece of it may be. */
        f->len = 0;
        for (y = 0; y < high; y++)
            put(f, from + (size_t)y * stride, (size_t)wide * 3);
        for (at = 0; !f->failed && at < f->len; at += piece) {
            piece = f->len - at > 3072 ? 3072 : f->len - at;
            put_text(b, "\033_G");
            if (!at) {
                put_text(b, "a=T,f=24,s=");
                put_number(b, wide);
                put_text(b, ",v=");
                put_number(b, high);
                put_text(b, ",c=");
                put_number(b, across);
                put_text(b, ",r=");
                put_number(b, down);
                put_text(b, ",z=-1,C=1,q=2,");
            }
            put_text(b, at + piece < f->len ? "m=1;" : "m=0;");
            put_base64(b, f->bytes + at, piece);
            put_text(b, "\033\\");
        }
    }
    if (f->failed)
        b->failed = 1;
}

/* Everything, from the top. 0 when it could not be written. */
static int drawn(session *s)
{
    buffer *b = &s->out;
    const piclock_view *v = &s->view;
    uint32_t r, c, cells_down = (v->down + 1) / 2, col, row;
    long ink, ground;
    size_t i;

    b->len = 0;
    put_text(b, "\033[0m\033[2J");
    if (s->io->pictures == PICLOCK_PICKER_KITTY)
        put_text(b, FORGET);
    if (s->shown && s->io->pictures) {
        put_place(b, v->left, v->top);
        put_picture(s, 0, 0, v->across, cells_down);
        /* The marks of the clicks, and the pointer, over the picture. */
        for (i = 0; s->asked->marks && i < s->count; i++)
            if (piclock_view_cell(v, &s->made[s->again][i], &col, &row)) {
                put_place(b, col, row);
                put_sign(s, 0);
            }
        put_text(b, "\033[0m");
    }
    for (r = 0; s->shown && !s->io->pictures && r < cells_down; r++) {
        put_place(b, v->left, v->top + r);
        ink = ground = -1;
        for (c = 0; c < v->across; c++)
            put_cell(s, v->left + c, v->top + r, &ink, &ground);
        put_text(b, "\033[0m");
    }
    if (s->pointed && (s->io->pictures || !on_picture(s, s->point_col, s->point_row))) {
        put_place(b, s->point_col, s->point_row);
        put_sign(s, 1);
        put_text(b, "\033[0m");
    }
    if (s->rows) {
        put_place(b, 0, s->rows - 1);
        put_words(s);
    }
    s->note = NULL;
    return !b->failed && s->io->write(s->io->ctx, b->bytes, b->len);
}

/* The pointer has moved from one cell to another, and nothing else has
 * changed: those two cells and no more. */
static int moved(session *s, uint32_t from_col, uint32_t from_row)
{
    buffer *b = &s->out;
    long ink = -1, ground = -1;

    b->len = 0;
    put_place(b, from_col, from_row);
    if (!on_picture(s, from_col, from_row)) {
        put_text(b, " ");
    } else if (!s->io->pictures) {
        s->pointed = 0;
        put_cell(s, from_col, from_row, &ink, &ground);
        s->pointed = 1;
    } else if (marked(s, from_col, from_row)) {
        put_sign(s, 0);
    } else {
        put_picture(s, from_col - s->view.left, from_row - s->view.top, 1, 1);
    }
    put_text(b, "\033[0m");
    put_place(b, s->point_col, s->point_row);
    put_sign(s, 1);
    put_text(b, "\033[0m");
    return !b->failed && s->io->write(s->io->ctx, b->bytes, b->len);
}

/* A byte that follows the one before it at once, as the bytes of one key
 * or of one press do. */
static int next_of(const session *s, uint8_t *byte)
{
    return s->io->read(s->io->ctx, byte, 50) == PICLOCK_PICKER_BYTE;
}

/* A press as the terminal tells it: which button, and where, counted from
 * 1. Buttons past the third are a wheel, and a press that is a move with a
 * button held is not a press. */
static void pressed(const session *s, event *e, unsigned button, unsigned long col, unsigned long row)
{
    if ((button & (32 | 64)) || !col || !row || col > s->cols || row > s->rows)
        return;
    if ((button & 3) == 0) {
        e->kind = PRESS;
        e->col  = (uint32_t)col - 1;
        e->row  = (uint32_t)row - 1;
    } else if ((button & 3) == 2) {
        e->kind = BACK;
    }
}

static void arrow(event *e, uint8_t letter)
{
    e->kind = MOVE;
    e->dx   = letter == 'C' ? 1 : letter == 'D' ? -1 : 0;
    e->dy   = letter == 'B' ? 1 : letter == 'A' ? -1 : 0;
    if (!e->dx && !e->dy)
        e->kind = NOTHING;
}

/* What happened next: a key, a press, the terminal changing size, or the
 * end of it all. A key or a press nothing is done with is NOTHING. */
static void event_next(const session *s, event *e)
{
    unsigned long number[3];
    uint8_t byte, more[3];
    int got, count, mouse, strange, first;

    memset(e, 0, sizeof *e);
    got = s->io->read(s->io->ctx, &byte, -1);
    if (got != PICLOCK_PICKER_BYTE) {
        e->kind = got == PICLOCK_PICKER_RESIZED ? RESIZE : got == PICLOCK_PICKER_STOPPED ? STOP
                : got == PICLOCK_PICKER_QUIET ? NOTHING : QUIT;
        return;
    }
    switch (byte) {
    case 'q': case 'Q': case 3: case 4:
        e->kind = QUIT;
        return;
    case 'u': case 'U': case 8: case 127:
        e->kind = UNDO;
        return;
    case '\r': case '\n':
        e->kind = DONE;
        return;
    case ' ':
        e->kind = POKE;
        return;
    case 'b': case 'B':
        e->kind = BACK;
        return;
    case 'h': arrow(e, 'D'); return;
    case 'j': arrow(e, 'B'); return;
    case 'k': arrow(e, 'A'); return;
    case 'l': arrow(e, 'C'); return;
    case 27:
        break;
    default:
        return;
    }
    /* An escape with nothing after it is the key. With something after it,
     * it is the head of what an arrow or the mouse sends. */
    if (!next_of(s, &byte)) {
        e->kind = BACK;
        return;
    }
    if (byte == 'O') {
        if (next_of(s, &byte))
            arrow(e, byte);
        return;
    }
    if (byte != '[')
        return;
    /* Numbers with semicolons between them, then a letter that says what
     * they were. A press told the newer way has a "<" before its numbers.
     * Anything else that can stand there is read to its letter and let go,
     * so that none of it is taken for keys. */
    number[0] = number[1] = number[2] = 0;
    count = mouse = strange = 0;
    for (first = 1;; first = 0) {
        if (!next_of(s, &byte))
            return;
        if (byte >= '0' && byte <= '9') {
            if (count < 3 && number[count] < 100000)
                number[count] = number[count] * 10 + (unsigned long)(byte - '0');
        } else if (byte == ';') {
            count++;
        } else if (byte == '<' && first) {
            mouse = 1;
        } else if (byte >= 0x20 && byte <= 0x3F) {
            strange = 1;
        } else {
            break;
        }
    }
    if (byte == 'M' && first) {
        /* The older telling of a press: three bytes, each 32 more than what
         * it says. */
        if (next_of(s, &more[0]) && next_of(s, &more[1]) && next_of(s, &more[2])
            && more[0] >= 32 && more[1] > 32 && more[2] > 32 && (more[0] & 3) != 3)
            pressed(s, e, (unsigned)more[0] - 32, (unsigned long)more[1] - 32, (unsigned long)more[2] - 32);
        return;
    }
    if (strange)
        return;
    if (mouse && byte == 'M' && count == 2)
        pressed(s, e, (unsigned)number[0], number[1], number[2]);
    else if (!mouse && byte >= 'A' && byte <= 'D')
        arrow(e, byte);
}

/* A press on a cell: on the whole picture it looks closer, and on the
 * nearer view it is a click. 0 when there is no memory to draw with. */
static int press_on(session *s, uint32_t col, uint32_t row)
{
    piclock_click click;
    uint32_t u, v;

    if (!s->near) {
        if (!piclock_view_shown(&s->view, col, row, &u, &v))
            return 1;
        s->near   = 1;
        s->near_u = u;
        s->near_v = v;
        return laid_out(s);
    }
    if (!piclock_view_click(&s->view, col, row, &click))
        return 1;
    s->made[s->again][s->count++] = click;
    piclock_wipe(&click, sizeof click);
    s->near = 0;
    return laid_out(s);
}

/* A set of clicks is whole. 1 when the asking is over. Clicks that are new
 * are held to what an enrolment refuses and then asked for again, and the
 * second set must fall within the radius of the first. */
static int set_made(session *s)
{
    piclock_offset offsets[PICLOCK_CLICKS_MAX];
    uint8_t encoded[PICLOCK_CLICKS_ENCODED_MAX];
    int64_t dx, dy, radius = s->asked->radius;
    size_t i;
    int code, same = 1;

    if (!s->asked->enrol)
        return 1;
    if (!s->again) {
        code = piclock_clicks_enrol(s->made[0], s->count, s->picture->width, s->picture->height,
                                    s->asked->radius, offsets, encoded);
        piclock_wipe(offsets, sizeof offsets);
        piclock_wipe(encoded, sizeof encoded);
        if (code != PICLOCK_OK) {
            s->note  = piclock_error_message(code);
            s->count = 0;
            return 0;
        }
        s->again  = 1;
        s->wanted = s->count;
        s->count  = 0;
        return 0;
    }
    for (i = 0; i < s->count; i++) {
        dx = s->made[1][i].x - s->made[0][i].x;
        dy = s->made[1][i].y - s->made[0][i].y;
        if (dx < -radius || dx > radius || dy < -radius || dy > radius)
            same = 0;
    }
    if (same)
        return 1;
    piclock_wipe(s->made, sizeof s->made);
    s->note   = "those were not the same clicks, so begin again";
    s->again  = 0;
    s->wanted = 0;
    s->count  = 0;
    return 0;
}

int piclock_picker_run(const piclock_picker_io *io, const piclock_pixels *picture, int turn,
                       const piclock_cli_asked *asked, piclock_click *clicks, size_t room,
                       size_t *count, piclock_text *why)
{
    session *s;
    event e;
    uint32_t rows, was_col, was_row;
    size_t i;
    int status = -1, ok, whole;

    *count = 0;
    if (!io || !io->size || !io->read || !io->write || !picture || !picture->rgba || !asked || turn < 1 || turn > 8
        || asked->count > PICLOCK_CLICKS_MAX) {
        piclock_text_add(why, "the picker was asked for what it cannot give");
        return PICLOCK_EXIT_USAGE;
    }
    s = (session *)piclock_malloc(sizeof *s);
    if (!s) {
        piclock_text_add(why, "there is no memory to show the picture with");
        return PICLOCK_EXIT_USAGE;
    }
    memset(s, 0, sizeof *s);
    s->io      = io;
    s->picture = picture;
    s->asked   = asked;
    s->turn    = turn;
    s->wanted  = asked->enrol ? 0 : asked->count;
    s->note    = asked->note;

    ok = io->write(io->ctx, (const uint8_t *)ENTER, sizeof ENTER - 1) && laid_out(s) && drawn(s);
    while (ok && status < 0) {
        event_next(s, &e);
        rows    = s->rows > 1 ? s->rows - 1 : 0;
        whole   = 1;
        was_col = s->point_col;
        was_row = s->point_row;
        switch (e.kind) {
        case PRESS:
            ok = press_on(s, e.col, e.row);
            break;
        case POKE:
            if (s->pointed)
                ok = press_on(s, s->point_col, s->point_row);
            break;
        case MOVE:
            /* The keys move a pointer that is not there until they are
             * first used, and it starts in the middle. */
            if (!s->pointed && s->cols && rows) {
                s->pointed   = 1;
                s->point_col = s->cols / 2;
                s->point_row = rows / 2;
            } else if (s->pointed) {
                if (e.dx < 0 ? s->point_col > 0 : s->point_col + 1 < s->cols)
                    s->point_col = (uint32_t)((int64_t)s->point_col + e.dx);
                if (e.dy < 0 ? s->point_row > 0 : s->point_row + 1 < rows)
                    s->point_row = (uint32_t)((int64_t)s->point_row + e.dy);
                whole = 0;
            }
            break;
        case BACK:
            if (s->near) {
                s->near = 0;
                ok = laid_out(s);
            }
            break;
        case UNDO:
            if (!s->near && s->count)
                piclock_wipe(&s->made[s->again][--s->count], sizeof s->made[0][0]);
            break;
        case DONE:
            if (!s->near && !s->wanted) {
                /* One picture alone takes four clicks. One of several takes
                 * as few as it was asked to. */
                if (s->count < (asked->least ? asked->least : PICLOCK_CLICKS_MIN))
                    s->note = asked->least ? "a picture takes at least one click" : piclock_error_message(PICLOCK_E_CLICK_COUNT);
                else if (set_made(s))
                    status = PICLOCK_EXIT_DONE;
            }
            break;
        case RESIZE:
            ok = laid_out(s);
            break;
        case QUIT:
        case STOP:
            status = PICLOCK_EXIT_REFUSED;
            break;
        default:
            continue;
        }
        /* A set that is as many as were wanted, or as many as there can be,
         * is whole without being told so. */
        if (ok && status < 0 && !s->near && s->count && s->count == (s->wanted ? s->wanted : PICLOCK_CLICKS_MAX)
            && set_made(s))
            status = PICLOCK_EXIT_DONE;
        if (ok && status < 0)
            ok = whole ? drawn(s) : moved(s, was_col, was_row);
    }
    /* What the terminal was sent to keep is taken back, and then it is as
     * it was found. */
    if (io->pictures == PICLOCK_PICKER_KITTY)
        (void)io->write(io->ctx, (const uint8_t *)FORGET, sizeof FORGET - 1);
    (void)io->write(io->ctx, (const uint8_t *)LEAVE, sizeof LEAVE - 1);

    if (!ok) {
        piclock_text_add(why, s->out.failed || s->file.failed || s->starved ? "there is no memory to show the picture with"
                                                                            : "the terminal could not be written to");
        status = PICLOCK_EXIT_USAGE;
    }
    if (status == PICLOCK_EXIT_DONE) {
        for (i = 0; i < s->count && i < room; i++)
            clicks[i] = s->made[0][i];
        *count = s->count;
    }
    buffer_free(&s->out);
    buffer_free(&s->file);
    if (s->shown) {
        piclock_wipe(s->shown, s->shown_len);
        piclock_free(s->shown);
    }
    piclock_wipe(s, sizeof *s);
    piclock_free(s);
    piclock_wipe(&e, sizeof e);
    return status;
}
