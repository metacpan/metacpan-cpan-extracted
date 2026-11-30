/* picker.h - a picture shown in a terminal, and clicks made on it.
 *
 * The picture is drawn over the cells of a terminal: in real pixels where
 * the terminal can show a picture, and elsewhere in characters, four dots of
 * the picture to a cell. A press on it is made in two steps. The first is on
 * the whole picture: it records nothing, and what it does is look closer at
 * the place pressed. The second is on that nearer view, and it is the click.
 *
 * WHAT A PRESS MEANS. A press is on a cell, however the picture is drawn,
 * and a cell is the pixel under its middle: the pixel the middle falls in,
 * by rounding down, once. In the nearer view the cells lie on a grid that is
 * laid from the corner of the picture, and whose step comes from the radius
 * of a click and from whether the terminal draws pixels or characters. So
 * the same place pressed there is the same pixel however large the terminal
 * is and wherever the first press fell, and between a terminal that draws
 * pixels and one that draws characters it is within a quarter of the
 * radius.
 *
 * A click is a pixel of the picture AS STORED (clicks.h). A picture that
 * says it is to be shown turned is shown turned, and the turn is undone
 * before a click is given to anyone.
 *
 * Nothing of the picture or of the clicks is written anywhere but to the
 * terminal, and what was held of the clicks is wiped. */
#ifndef PICLOCK_PICKER_H
#define PICLOCK_PICKER_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/cli.h"
#include "piclock/clicks.h"
#include "piclock/pixels.h"

/* ---- how a picture lies in the cells -------------------------------------- */

/* How many columns a click's whole reach, twice its radius and one, is drawn
 * across in the nearer view when nothing asks for more: this many where the
 * picture is drawn in characters, and half as many where it is drawn in
 * pixels, which show as much in half the room. */
#define PICLOCK_PICKER_REACH        16
#define PICLOCK_PICKER_REACH_PIXELS 8

/* One way of showing a picture. width and height are the picture as stored
 * and turn is how it is turned to be shown, 1 to 8 as a JPEG's Exif block
 * numbers them. wide and high are its sides once turned. The cells it may be
 * drawn in are cols by rows, and it is drawn from the cell at left and top
 * with across dots a row and down rows of dots, two rows of dots to a row of
 * cells. Its first dot begins at the shown pixel x0, y0, and a dot is
 * num_x / den_x shown pixels wide and num_y / den_y high. */
typedef struct {
    uint32_t width, height, wide, high;
    int      turn;
    uint32_t cols, rows, left, top, across, down;
    uint32_t x0, y0, num_x, den_x, num_y, den_y;
} piclock_view;

/* The whole picture, as large as the cells allow and of its own shape. A
 * cell is cell_wide by cell_high pixels of the screen, which is what the
 * shape is kept by, and where either is 0 a cell is taken to be twice as
 * high as it is wide. 0 when there is no cell or no picture, or turn is not
 * 1 to 8. */
int piclock_view_whole(piclock_view *view, uint32_t width, uint32_t height, int turn,
                       uint32_t cols, uint32_t rows, uint32_t cell_wide, uint32_t cell_high);

/* The picture near the shown pixel u, v, at the scale a click of this radius
 * is made at: a click's reach, twice the radius and one, is reach columns
 * across, or PICLOCK_PICKER_REACH of them when reach is 0. Where a dot is
 * more than a pixel it is a whole number of pixels and the grid of cells is
 * laid from the picture's corner. Where a pixel is more than a dot it is a
 * whole number of cells. 0 as above. */
int piclock_view_near(piclock_view *view, uint32_t width, uint32_t height, int turn,
                      uint32_t cols, uint32_t rows, uint32_t u, uint32_t v,
                      uint32_t radius, uint32_t reach);

/* The shown pixel under the middle of a cell, or the picture's last pixel
 * that way where the middle is past it. 1, or 0 for a cell that shows
 * nothing of the picture. */
int piclock_view_shown(const piclock_view *view, uint32_t col, uint32_t row, uint32_t *u, uint32_t *v);

/* The same as a pixel of the picture as stored: the click a press on that
 * cell is. */
int piclock_view_click(const piclock_view *view, uint32_t col, uint32_t row, piclock_click *click);

/* The cell a pixel of the picture as stored is drawn in. 1, or 0 when this
 * view does not show it. */
int piclock_view_cell(const piclock_view *view, const piclock_click *click, uint32_t *col, uint32_t *row);

/* The view as a picture of its own, each of its cells cell_wide pixels wide
 * and cell_high high: across * cell_wide pixels a row and as many rows as
 * its cells have, three bytes a pixel, red, green and blue, from the top.
 * A pixel of it is the average of the pixels of the picture it covers, or
 * the one it lies in where it covers less than one, and where the picture
 * is see-through a pattern of two greys shows through it. Where the view's
 * last cells reach past the picture's edge they repeat the edge. picture is
 * the picture the view was made for. */
void piclock_view_image(const piclock_view *view, const piclock_pixels *picture,
                        uint32_t cell_wide, uint32_t cell_high, uint8_t *rgb);

/* ---- the terminal, as a picker needs one ---------------------------------- */

/* How much colour a terminal has. */
enum { PICLOCK_PICKER_PLAIN = 0, PICLOCK_PICKER_256, PICLOCK_PICKER_FULL };

/* Whether a terminal can be sent a picture to show in its own pixels, and
 * which of the two ways there are of sending one it takes: the one iTerm2
 * began, a file in base64 (its Inline Images Protocol), or the one kitty
 * began, bare pixels in base64 (its graphics protocol). */
enum { PICLOCK_PICKER_CHARACTERS = 0, PICLOCK_PICKER_ITERM, PICLOCK_PICKER_KITTY };

/* The most pixels a picture sent to a terminal is made of. */
#define PICLOCK_PICKER_PIXELS_MOST 1600000

/* What reading a byte can answer. */
enum {
    PICLOCK_PICKER_BYTE = 0,   /* here is one */
    PICLOCK_PICKER_QUIET,      /* none came in the time given */
    PICLOCK_PICKER_ENDED,      /* there will be no more */
    PICLOCK_PICKER_RESIZED,    /* the terminal is another size now */
    PICLOCK_PICKER_STOPPED     /* the process was told to end or to stop */
};

/* A terminal: how large it is, a byte typed at it or sent by its mouse, and
 * bytes written to it. size gives its cells, and how many pixels of the
 * screen one cell is wide and high, or 0 for each where that is not known.
 * read waits for wait thousandths of a second, or for as long as it takes
 * when wait is under 0. colours is one of the three above, blocks is 1
 * where the block characters of Unicode can be written, and pictures is how
 * it is sent a picture, when it can be. */
typedef struct {
    void *ctx;
    void (*size)(void *ctx, uint32_t *cols, uint32_t *rows, uint32_t *cell_wide, uint32_t *cell_high);
    int  (*read)(void *ctx, uint8_t *byte, int wait);
    int  (*write)(void *ctx, const uint8_t *bytes, size_t len);
    int  colours, blocks, pictures;
} piclock_picker_io;

/* Asks for clicks on a picture that is already pixels, at a terminal that
 * is already there. turn is how the picture is to be shown turned, 1 to 8,
 * and asked is what a command asks of a picker (cli.h): its image is not
 * looked at. Writes the first room of the clicks and says how many there
 * were, as that asks:
 *   PICLOCK_EXIT_DONE     the clicks were made. Where they are new they were
 *                         made twice and the second time fell within radius
 *                         of the first, and it is the first that is given
 *   PICLOCK_EXIT_REFUSED  the person left before they were made
 *   PICLOCK_EXIT_USAGE    they could not be asked for, with why in words
 * The terminal is left as it was found however this ends. */
int piclock_picker_run(const piclock_picker_io *io, const piclock_pixels *picture, int turn,
                       const piclock_cli_asked *asked, piclock_click *clicks, size_t room,
                       size_t *count, piclock_text *why);

/* The same from a file and at the terminal the process was started from:
 * the picker a command is given (cli.h, piclock_cli_pick). ctx is not used.
 * PICLOCK_EXIT_USAGE where there is no such terminal, where the system has
 * no way to read one a key at a time, and for a picture that cannot be read
 * or cannot be drawn.
 *
 * A signal that would end or stop the process is taken while the picture is
 * shown: the terminal is put back, the clicks are wiped, and the signal is
 * sent again so that it does what it was sent to do. */
int piclock_picker_pick(void *ctx, const piclock_cli_asked *asked, piclock_click *clicks,
                        size_t room, size_t *count, piclock_text *why);

/* 1 where piclock_picker_pick can ask at all on this system, else 0. */
int piclock_picker_here(void);

#endif
