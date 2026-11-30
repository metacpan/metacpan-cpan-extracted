#include "piclock/picker.h"

#include "piclock/config.h"
#include "piclock/image.h"
#include "piclock/piclock.h"
#include "piclock/wipe.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>

/* The picker at the terminal a process was started from: the picture read
 * from its file, the terminal put into the state a picker needs and put
 * back, and the four things the picker itself asks of a terminal. */

#ifdef PICLOCK_HAVE_SCREEN
#include <fcntl.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/time.h>
#include <termios.h>
#include <unistd.h>

/* The signals that would end the process or stop it with the picture still
 * on the terminal and the terminal still set for a picker. */
static const int taken[] = { SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGTSTP };
#define TAKEN (sizeof taken / sizeof taken[0])

/* How long a read that waits for as long as it takes sleeps between looks
 * at whether a signal came: a signal that lands between the look and the
 * sleep is seen this many thousandths of a second later. */
#define LOOK 200

static volatile sig_atomic_t came, turned;

static void noted(int signal_number)
{
    came = signal_number;
}

static void resized(int signal_number)
{
    (void)signal_number;
    turned = 1;
}

/* The terminal: where it is open, and how many pixels of the screen one of
 * its cells is, where it was asked and said. */
typedef struct {
    int      fd;
    uint32_t cell_wide, cell_high;
} screen;

static void screen_size(void *ctx, uint32_t *cols, uint32_t *rows, uint32_t *cell_wide, uint32_t *cell_high)
{
    const screen *sc = (const screen *)ctx;
    struct winsize size;

    *cols      = 80;
    *rows      = 24;
    *cell_wide = sc->cell_wide;
    *cell_high = sc->cell_high;
    if (ioctl(sc->fd, TIOCGWINSZ, &size) == 0 && size.ws_col && size.ws_row) {
        *cols = size.ws_col;
        *rows = size.ws_row;
        /* Where the terminal was not asked, the size of its window in
         * pixels says, when it gives one. */
        if (!*cell_wide && size.ws_xpixel && size.ws_ypixel) {
            *cell_wide = size.ws_xpixel / size.ws_col;
            *cell_high = size.ws_ypixel / size.ws_row;
        }
    }
}

/* A byte from the terminal, or what came in its place. The wait is made
 * with select. There are systems where poll says of a terminal opened by
 * the name every process has for its own that it is no descriptor at all,
 * and says so at once, which is no wait: a key that is one byte alone was
 * then never told from the head of a longer one. */
static int screen_read(void *ctx, uint8_t *byte, int wait)
{
    const screen *sc = (const screen *)ctx;
    struct timeval slice;
    fd_set look;
    ssize_t got;
    int ready, left = wait, now;

    for (;;) {
        if (came)
            return PICLOCK_PICKER_STOPPED;
        if (turned) {
            turned = 0;
            return PICLOCK_PICKER_RESIZED;
        }
        now = wait < 0 || left > LOOK ? LOOK : left;
        FD_ZERO(&look);
        FD_SET(sc->fd, &look);
        slice.tv_sec  = 0;
        slice.tv_usec = now * 1000;
        ready = select(sc->fd + 1, &look, NULL, NULL, &slice);
        if (ready < 0 && errno != EINTR)
            return PICLOCK_PICKER_ENDED;
        if (ready <= 0) {
            if (ready == 0 && wait >= 0) {
                left -= now;
                if (!left)
                    return PICLOCK_PICKER_QUIET;
            }
            continue;
        }
        got = read(sc->fd, byte, 1);
        if (got == 1)
            return PICLOCK_PICKER_BYTE;
        if (got < 0 && errno == EINTR)
            continue;
        return PICLOCK_PICKER_ENDED;
    }
}

static int screen_write(void *ctx, const uint8_t *bytes, size_t len)
{
    const screen *sc = (const screen *)ctx;
    size_t at = 0;
    ssize_t put;

    while (at < len) {
        put = write(sc->fd, bytes + at, len - at);
        if (put > 0)
            at += (size_t)put;
        else if (put < 0 && errno == EINTR)
            continue;
        else
            return 0;
    }
    return 1;
}

/* How much colour to write with. A terminal that says nothing of itself, or
 * that says it is a dumb one, and a person who has asked every program for
 * none, get none. One that says it has all of it gets all of it. The rest
 * get the 256 that nearly every terminal there is can show. */
static int colours_here(void)
{
    const char *none = getenv("NO_COLOR"), *term = getenv("TERM"), *all = getenv("COLORTERM");

    if ((none && *none) || !term || !*term || strcmp(term, "dumb") == 0)
        return PICLOCK_PICKER_PLAIN;
    if ((all && (strstr(all, "truecolor") || strstr(all, "24bit"))) || strstr(term, "direct"))
        return PICLOCK_PICKER_FULL;
    return PICLOCK_PICKER_256;
}

/* Whether what is written is read as UTF-8, by the first of the three
 * settings that says anything. */
static int blocks_here(void)
{
    static const char *const names[3] = { "LC_ALL", "LC_CTYPE", "LANG" };
    const char *said = NULL;
    size_t i;

    for (i = 0; i < 3 && !(said && *said); i++)
        said = getenv(names[i]);
    if (!said)
        return 0;
    for (; *said; said++)
        if ((said[0] == 'U' || said[0] == 'u') && (said[1] == 'T' || said[1] == 't')
            && (said[2] == 'F' || said[2] == 'f') && (said[3] == '8' || (said[3] == '-' && said[4] == '8')))
            return 1;
    return 0;
}

static int named(const char *name, const char *value)
{
    const char *said = getenv(name);

    return said && strcmp(said, value) == 0;
}

static int holds(const char *name, const char *part)
{
    const char *said = getenv(name);

    return said && strstr(said, part) != NULL;
}

/* A question put to the terminal and what it answers, up to the byte that
 * ends an answer of that kind: the letter c for what it says of itself,
 * and a bell or an escape and a backslash for an answer in a string. No
 * answer inside a fifth of a second is no answer. What a person typed
 * meanwhile is taken for part of it and lost, which is why this is asked
 * before anything is shown. The length of what was answered. */
static size_t asked_of(screen *sc, const char *question, int ends_with_c, char *answer, size_t room)
{
    size_t len = 0;
    uint8_t byte;

    if (!screen_write(sc, (const uint8_t *)question, strlen(question)))
        return 0;
    while (len + 1 < room && screen_read(sc, &byte, 200) == PICLOCK_PICKER_BYTE) {
        answer[len++] = (char)byte;
        if (ends_with_c ? byte == 'c' : byte == 7 || (byte == '\\' && len > 1 && answer[len - 2] == 27))
            break;
    }
    answer[len] = '\0';
    return len;
}

/* A number with a point in it, times ten, from where at stands, which is
 * moved past it. */
static uint32_t tenths(const char **at)
{
    uint32_t value = 0;

    for (; **at >= '0' && **at <= '9' && value < 100000; (*at)++)
        value = value * 10 + (uint32_t)(**at - '0');
    value *= 10;
    if (**at == '.') {
        (*at)++;
        if (**at >= '0' && **at <= '9')
            value += (uint32_t)(**at - '0');
        while (**at >= '0' && **at <= '9')
            (*at)++;
    }
    return value;
}

/* How the terminal is sent a picture, if it can be. PICLOCK_PICTURES says
 * so outright: iterm, kitty, or anything else for no pictures. Otherwise
 * the terminal is known by what it leaves in the environment of what runs
 * in it, and one that stands between this and the terminal, as tmux and
 * screen do, is taken to show none. iTerm2 is asked how many points a cell
 * is and how many pixels of the screen a point is. The terminal of VS Code
 * shows pictures only where it was set to, and then it says, when asked
 * what it is, that it draws sixels, which it takes with pictures sent this
 * way. */
static int pictures_here(screen *sc)
{
    const char *asked = getenv("PICLOCK_PICTURES"), *at;
    char answer[96];
    uint32_t high, wide, scale;

    if (asked && *asked)
        return strcmp(asked, "iterm") == 0 ? PICLOCK_PICKER_ITERM
             : strcmp(asked, "kitty") == 0 ? PICLOCK_PICKER_KITTY : PICLOCK_PICKER_CHARACTERS;
    if (getenv("TMUX") || holds("TERM", "screen") || holds("TERM", "tmux"))
        return PICLOCK_PICKER_CHARACTERS;
    if (named("TERM_PROGRAM", "iTerm.app") || named("LC_TERMINAL", "iTerm2") || getenv("ITERM_SESSION_ID")) {
        if (asked_of(sc, "\033]1337;ReportCellSize\033\\", 0, answer, sizeof answer)
            && (at = strstr(answer, "ReportCellSize=")) != NULL) {
            at  += 15;
            high = tenths(&at);
            wide = *at == ';' ? (at++, tenths(&at)) : 0;
            scale = *at == ';' ? (at++, tenths(&at)) : 10;
            if (high && wide && scale && high < 10000 && wide < 10000 && scale <= 80) {
                sc->cell_wide = (wide * scale + 50) / 100;
                sc->cell_high = (high * scale + 50) / 100;
            }
        }
        return PICLOCK_PICKER_ITERM;
    }
    if (named("TERM_PROGRAM", "WezTerm"))
        return PICLOCK_PICKER_ITERM;
    if (getenv("KITTY_WINDOW_ID") || holds("TERM", "kitty") || named("TERM_PROGRAM", "ghostty") || holds("TERM", "ghostty"))
        return PICLOCK_PICKER_KITTY;
    if (named("TERM_PROGRAM", "vscode") && asked_of(sc, "\033[c", 1, answer, sizeof answer)
        && (strstr(answer, ";4;") || strstr(answer, ";4c")))
        return PICLOCK_PICKER_ITERM;
    return PICLOCK_PICKER_CHARACTERS;
}

int piclock_picker_here(void)
{
    return 1;
}

int piclock_picker_pick(void *ctx, const piclock_cli_asked *asked, piclock_click *clicks,
                        size_t room, size_t *count, piclock_text *why)
{
    struct sigaction mine, was[TAKEN], was_size;
    struct termios found, raw;
    piclock_picker_io io;
    piclock_pixels picture;
    piclock_image_reader reader;
    piclock_image_info info;
    screen sc;
    uint8_t hash[PICLOCK_IMAGE_HASH];
    size_t i;
    int fd, code, status, sent;

    (void)ctx;
    *count = 0;
    /* With no decoders there is no picture to show, and that is said as
     * what it is, before anything is read or any terminal is opened. */
    if (!piclock_pixels_here()) {
        piclock_text_add(why, piclock_pixels_missing());
        return PICLOCK_EXIT_USAGE;
    }
    /* The picture, as pixels and as the size and the turn that clicks are
     * counted by. It has been read once already by whoever asks, for its
     * hash, so that it cannot be read now is a file that changed. One that
     * was read out of a locked file has no file of its own and comes as
     * its bytes. */
    if (asked->image) {
        code = piclock_image_file(asked->image, hash, &info);
    } else if (asked->bytes) {
        piclock_image_begin(&reader);
        piclock_image_feed(&reader, asked->bytes, asked->len);
        code = piclock_image_end(&reader, hash, &info);
    } else {
        code = PICLOCK_E_IMAGE;
    }
    piclock_wipe(hash, sizeof hash);
    if (code == PICLOCK_OK)
        code = asked->image ? piclock_pixels_file(asked->image, PICLOCK_PIXELS_MOST, &picture)
                            : piclock_pixels_decode(asked->bytes, asked->len, PICLOCK_PIXELS_MOST, &picture);
    if (code == PICLOCK_OK && (picture.width != info.width || picture.height != info.height)) {
        piclock_pixels_free(&picture);
        code = PICLOCK_E_IMAGE;
    }
    if (code != PICLOCK_OK) {
        piclock_text_add(why, code == PICLOCK_E_FILE ? "the picture could not be read to be shown"
                            : code == PICLOCK_E_MEMORY ? "the picture is too large to be shown here"
                            : "this is not a picture that can be shown here");
        return PICLOCK_EXIT_USAGE;
    }

    /* A terminal that cannot be waited on is no terminal to a picker, and
     * one whose number is past what select can be asked about is that. */
    fd = open("/dev/tty", O_RDWR | O_NOCTTY);
    if (fd < 0 || fd >= FD_SETSIZE || tcgetattr(fd, &found) != 0) {
        if (fd >= 0)
            close(fd);
        piclock_pixels_free(&picture);
        piclock_text_add(why, "there is no terminal to show the picture at");
        return PICLOCK_EXIT_USAGE;
    }

    /* Taken without SA_RESTART, so that a read comes back. */
    came   = 0;
    turned = 0;
    memset(&mine, 0, sizeof mine);
    sigemptyset(&mine.sa_mask);
    mine.sa_handler = noted;
    for (i = 0; i < TAKEN; i++)
        sigaction(taken[i], &mine, &was[i]);
    mine.sa_handler = resized;
    sigaction(SIGWINCH, &mine, &was_size);

    /* A key at a time and none of them shown. The keys that send a signal
     * still send it. */
    raw = found;
    raw.c_lflag &= ~(tcflag_t)(ICANON | ECHO);
    raw.c_iflag &= ~(tcflag_t)(IXON | IXOFF | ICRNL | INLCR | ISTRIP);
    raw.c_cc[VMIN]  = 1;
    raw.c_cc[VTIME] = 0;
    if (tcsetattr(fd, TCSAFLUSH, &raw) != 0) {
        piclock_text_add(why, "there is no terminal to show the picture at");
        status = PICLOCK_EXIT_USAGE;
    } else {
        sc.fd        = fd;
        sc.cell_wide = 0;
        sc.cell_high = 0;
        io.ctx       = &sc;
        io.size      = screen_size;
        io.read      = screen_read;
        io.write     = screen_write;
        io.colours   = colours_here();
        io.blocks    = blocks_here();
        io.pictures  = pictures_here(&sc);
        status = piclock_picker_run(&io, &picture, info.orientation ? info.orientation : 1, asked,
                                    clicks, room, count, why);
        tcsetattr(fd, TCSAFLUSH, &found);
    }

    for (i = 0; i < TAKEN; i++)
        sigaction(taken[i], &was[i], NULL);
    sigaction(SIGWINCH, &was_size, NULL);
    close(fd);
    piclock_pixels_free(&picture);
    sent = (int)came;
    if (sent) {
        /* The terminal is as it was. The signal now does what it was sent to
         * do, and if the process is still here afterwards it was stopped and
         * carried on, or the signal is one it ignores. */
        piclock_wipe(clicks, room * sizeof *clicks);
        *count = 0;
        kill(getpid(), sent);
        status = PICLOCK_EXIT_REFUSED;
    }
    return status;
}

#else

int piclock_picker_here(void)
{
    return 0;
}

int piclock_picker_pick(void *ctx, const piclock_cli_asked *asked, piclock_click *clicks,
                        size_t room, size_t *count, piclock_text *why)
{
    (void)ctx;
    (void)asked;
    (void)clicks;
    (void)room;
    *count = 0;
    piclock_text_add(why, "this system has no way here to show a picture in a terminal");
    return PICLOCK_EXIT_USAGE;
}

#endif
