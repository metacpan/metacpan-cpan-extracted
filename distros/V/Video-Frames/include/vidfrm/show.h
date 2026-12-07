/* show.h - frames shown in a terminal, to the pixel quality it supports.
 *
 * What a terminal can show is known from what its environment says of it,
 * and from one question where that is not enough. A frame is brought to
 * the size the window shows and sent as one write. */
#ifndef VIDFRM_SHOW_H
#define VIDFRM_SHOW_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/bytes.h"

/* The six kinds of showing, the best last, and none. */
#define VIDFRM_KIND_NONE       0
#define VIDFRM_KIND_CHARACTERS 1    /* ten characters by brightness */
#define VIDFRM_KIND_BLOCKS256  2    /* half blocks in 256 colours */
#define VIDFRM_KIND_BLOCKS     3    /* half blocks in 24 bit colour */
#define VIDFRM_KIND_SIXEL      4    /* a sixel picture in 216 colours */
#define VIDFRM_KIND_ITERM      5    /* an inline picture, a PNG */
#define VIDFRM_KIND_KITTY      6    /* the kitty picture protocol */
/* Not a kind: the terminal must be asked whether it takes sixel. */
#define VIDFRM_KIND_ASK        (-1)

/* A kind's name, and the kind of a name, or -2 for a name that is none. */
const char *vidfrm_kind_name(int kind);
int vidfrm_kind_named(const char *name);

/* What a terminal's environment said of it. A string that is not set is
 * NULL. sixel is 1 where the terminal answered that it takes sixel, 0
 * where it answered that it does not or did not answer, and -1 where it
 * has not been asked. */
typedef struct {
    int is_terminal;
    const char *forced;         /* VIDEO_FRAMES_TERMINAL */
    const char *term, *term_program, *lc_terminal, *iterm_session_id;
    const char *kitty_window_id, *colorterm, *tmux, *no_color;
    int sixel;
} vidfrm_said;

/* The best kind such a terminal is known to take. Touches no terminal. */
int vidfrm_kind_known(const vidfrm_said *said);

/* A window: its cells, and the pixels of a cell, 0 where they are not
 * known. */
typedef struct {
    uint32_t columns, rows;
    uint32_t cell_width, cell_height;
} vidfrm_window;

/* The most a frame may measure a side when it is shown. */
#define VIDFRM_SHOWN_MOST 1080
/* The most pixels a side of a picture that the terminal can bring to size
 * itself is sent with. A larger square of the window is filled by the
 * terminal from a picture of this size, which is a quarter of the bytes
 * of one twice as large. */
#define VIDFRM_SENT_MOST 540

/* The size a kind shows at in a window: the largest square that fits,
 * less one row. */
void   vidfrm_show_size(int kind, const vidfrm_window *window, uint32_t *width, uint32_t *height);
/* The size a frame is sent at, which is the size to draw one at: the size
 * shown, or VIDFRM_SENT_MOST where that is less and the terminal scales. */
void   vidfrm_show_sent(int kind, const vidfrm_window *window, uint32_t *width, uint32_t *height);
/* The most room the bytes of one frame take there, with what is needed to
 * work them out. */
size_t vidfrm_show_room(int kind, const vidfrm_window *window);
/* The bytes that show a frame. Touches no terminal. */
int    vidfrm_show_bytes(vidfrm_bytes *out, int kind, const uint8_t *rgba, uint32_t width, uint32_t height,
                         const vidfrm_window *window);
/* A frame brought to a size: three bytes a pixel, the frame as large as
 * fits with its shape kept, in the middle, and black round it. Each pixel
 * is the mean of the pixels it covers. */
int    vidfrm_show_scaled(uint8_t *rgb, uint32_t to_width, uint32_t to_height,
                          const uint8_t *rgba, uint32_t width, uint32_t height);

/* The parts of the kinds that are pictures. */
size_t vidfrm_base64_size(size_t count);
size_t vidfrm_base64(uint8_t *to, const uint8_t *from, size_t count);
size_t vidfrm_png_stored_size(uint32_t width, uint32_t height);
size_t vidfrm_png_stored(uint8_t *to, const uint8_t *rgb, uint32_t width, uint32_t height);
size_t vidfrm_sixel_size(uint32_t width, uint32_t height);
int    vidfrm_sixel(vidfrm_bytes *out, const uint8_t *rgb, uint32_t width, uint32_t height, uint8_t *work);
/* The colour of the 256 nearest a colour, from 16 to 255. */
unsigned vidfrm_nearest256(unsigned red, unsigned green, unsigned blue);

/* How frames are shown. A member of 0 asks for this module's own choice:
 * a rate of 30 to 1, standard output and standard input. */
typedef struct {
    uint32_t size;
    uint32_t rate_upper, rate_lower;
    int32_t out, in;
} vidfrm_show;

typedef struct vidfrm_player vidfrm_player;

/* Looks at the terminal and makes it ready. VIDFRM_E_TERMINAL, with not a
 * byte written, where there is none. */
int  vidfrm_player_begin(vidfrm_player **out, const vidfrm_show *show);
int  vidfrm_player_kind(const vidfrm_player *p);
void vidfrm_player_size(const vidfrm_player *p, uint32_t *width, uint32_t *height);
/* Shows a frame no sooner than its time. key is what was pressed since
 * the last, or 0. */
int  vidfrm_player_frame(vidfrm_player *p, const uint8_t *rgba, uint32_t width, uint32_t height, int *key);
/* Puts the terminal back as it was found. */
void vidfrm_player_end(vidfrm_player *p);
/* The number of the frame to hand over next, counted from the first frame
 * shown as 0: the one that is due now, and never one before the next in
 * order. A caller that can draw any frame draws this one, and so keeps
 * time by leaving out what there was no time for. The frame handed over
 * after it is shown at that number's time. */
uint32_t vidfrm_player_next(vidfrm_player *p);

/* Whether the player that is built is the one for the Windows console. */
int  vidfrm_console_is_here(void);

/* The clock, so that a test can move it: the time now, and a wait, both
 * in thousand-millionths of a second. NULL puts the system's back. */
typedef struct {
    uint64_t (*now)(void);
    void     (*wait)(uint64_t length);
} vidfrm_clock;

void     vidfrm_set_clock(const vidfrm_clock *clock);
uint64_t vidfrm_clock_now(void);
void     vidfrm_clock_wait(uint64_t length);
/* The number of the frame that is due when `passed` thousand millionths
 * of a second have gone by since the first, at a rate. */
uint64_t vidfrm_clock_frame(uint64_t passed, uint32_t rate_upper, uint32_t rate_lower);
/* And the other way: how many thousand millionths of a second after the
 * first a frame of a number is due. */
uint64_t vidfrm_clock_due(uint64_t frame, uint32_t rate_upper, uint32_t rate_lower);

/* The most bytes from a terminal that are held until they are read as
 * keys. */
#define VIDFRM_KEYS_HELD 256

/* Keys out of what a terminal sent: the first byte that is a key is given
 * and taken from the front, with any answer of the terminal's before it.
 * 0 where none of what is held is a key. An answer that has not all come
 * is left for the next call, unless it fills all that can be held: no more
 * of it could come, so it is let go and the keys after it can. */
int vidfrm_keys_next(uint8_t *held, size_t *count);

#endif
