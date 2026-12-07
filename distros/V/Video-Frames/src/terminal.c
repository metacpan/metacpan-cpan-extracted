#include "vidfrm/config.h"
#include "vidfrm/show.h"

#include <string.h>

/* ---- keys ------------------------------------------------------------------- */

/* What a terminal sends is keys, and answers to what it was asked, and the
 * codes of keys that are more than one byte. An answer or such a code
 * begins with Escape and a bracket, an O or a closing bracket. It is not a
 * key. Escape by itself is. */
int vidfrm_keys_next(uint8_t *held, size_t *count)
{
    size_t at = 0, n = *count;
    int key = 0;

    while (at < n && !key) {
        size_t end;

        if (held[at] != 27 || at + 1 >= n || (held[at + 1] != '[' && held[at + 1] != 'O' && held[at + 1] != ']')) {
            /* Escape with nothing after it yet may be the head of an
             * answer still on its way, but a key is not kept waiting for
             * one: what follows a lone Escape is read as it comes. */
            key = held[at++];
            break;
        }
        end = at + 2;
        if (held[at + 1] == '[') {
            while (end < n && (held[end] < 0x40 || held[end] > 0x7E))
                end++;
            end++;
        } else if (held[at + 1] == 'O') {
            end++;
        } else {
            while (end < n && held[end] != 7 && !(held[end] == 27 && end + 1 < n && held[end + 1] == '\\'))
                end++;
            end += end < n && held[end] == 27 ? 2 : 1;
        }
        /* Not all of it has come. It is kept, unless it has filled all
         * that is held: then no more of it can come, and neither can a
         * key, so it is let go. */
        if (end > n) {
            if (n - at >= VIDFRM_KEYS_HELD)
                at = n;
            break;
        }
        at = end;
    }
    memmove(held, held + at, n - at);
    *count = n - at;
    return key;
}

#if defined(VIDFRM_HAVE_TERMIOS) && !defined(_WIN32)

#include <errno.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/time.h>
#include <sys/types.h>
#include <termios.h>
#include <unistd.h>

struct vidfrm_player {
    int out, in, kind;
    int in_is_terminal;
    struct termios found;       /* the terminal as it was */
    vidfrm_window window;
    uint32_t rate_upper, rate_lower;
    uint64_t began, frames;
    uint8_t *room;
    size_t room_size;
    uint8_t held[VIDFRM_KEYS_HELD];     /* what was read and is not yet given as keys */
    size_t held_count;
};

/* The one player a process has at a time, for the signals to find. */
static vidfrm_player *playing = NULL;
static volatile sig_atomic_t window_changed = 0, came_back = 0;

static const int ending[4] = { SIGINT, SIGTERM, SIGHUP, SIGQUIT };
static struct sigaction before[7];

/* The other screen and no cursor, and back. */
static const char ready_text[] = "\033[?1049h\033[?25l\033[2J";
static const char back_text[]  = "\033[0m\033[?25h\033[?1049l";

static void put_all(int file, const void *bytes, size_t count)
{
    const uint8_t *at = bytes;

    /* A write to a terminal may take part of what it was given. */
    while (count) {
        ssize_t took = write(file, at, count);

        /* A terminal that is gone takes nothing more. One that is full,
         * or a write that a signal cut short, is tried again. */
        if (took < 0) {
            if (errno != EINTR && errno != EAGAIN)
                return;
            took = 0;
        }
        at    += took;
        count -= (size_t)took;
    }
}

static void made_ready(vidfrm_player *p)
{
    if (p->in_is_terminal) {
        struct termios raw = p->found;

        raw.c_lflag &= ~(tcflag_t)(ECHO | ICANON | ISIG | IEXTEN);
        raw.c_cc[VMIN]  = 0;
        raw.c_cc[VTIME] = 0;
        tcsetattr(p->in, TCSANOW, &raw);
    }
    put_all(p->out, ready_text, sizeof ready_text - 1);
}

static void put_back(vidfrm_player *p)
{
    put_all(p->out, back_text, sizeof back_text - 1);
    if (p->in_is_terminal)
        tcsetattr(p->in, TCSANOW, &p->found);
}

/* A signal that ends the process: the terminal is put back, and the
 * signal is given on to whatever was to have it. */
static void on_ending(int sig)
{
    int i;

    /* While these are the handlers there is a player, and one only. */
    put_back(playing);
    for (i = 0; i < 4; i++)
        if (ending[i] == sig)
            sigaction(sig, &before[i], NULL);
    raise(sig);
}

/* One that asks it to stop: the terminal is put back, and the process
 * stops itself with the signal that cannot be refused. A stop asked for
 * from the keyboard is not given to a process whose group has no shell
 * over it, and one that only seemed to stop would play on into a terminal
 * it had just put back. When it is brought back it goes on from here, and
 * finds the terminal as the shell left it, and makes it ready again. */
static void on_stop(int sig)
{
    (void)sig;
    put_back(playing);
    kill(getpid(), SIGSTOP);
    made_ready(playing);
    window_changed = 1;
}

/* Brought back after a stop that was not this module's doing. */
static void on_continue(int sig)
{
    (void)sig;
    made_ready(playing);
    came_back = 1;
    window_changed = 1;
}

static void on_window(int sig)
{
    (void)sig;
    window_changed = 1;
}

static void signals_taken(void)
{
    struct sigaction mine;
    int i;

    memset(&mine, 0, sizeof mine);
    sigemptyset(&mine.sa_mask);
    mine.sa_handler = on_ending;
    for (i = 0; i < 4; i++)
        sigaction(ending[i], &mine, &before[i]);
    mine.sa_handler = on_stop;
    sigaction(SIGTSTP, &mine, &before[4]);
    mine.sa_handler = on_continue;
    sigaction(SIGCONT, &mine, &before[5]);
    mine.sa_handler = on_window;
    sigaction(SIGWINCH, &mine, &before[6]);
}

static void signals_given_back(void)
{
    int i;

    for (i = 0; i < 4; i++)
        sigaction(ending[i], &before[i], NULL);
    sigaction(SIGTSTP, &before[4], NULL);
    sigaction(SIGCONT, &before[5], NULL);
    sigaction(SIGWINCH, &before[6], NULL);
}

/* What the terminal has sent, read into what is held. Waits at most
 * `wait` for the first of it. On macOS poll says a terminal is no
 * descriptor at all, so the wait is select's. */
static void heard(vidfrm_player *p, uint64_t wait)
{
    for (;;) {
        fd_set set;
        struct timeval t;
        ssize_t got;

        if (p->held_count >= sizeof p->held || p->in < 0 || p->in >= FD_SETSIZE)
            return;
        FD_ZERO(&set);
        FD_SET(p->in, &set);
        t.tv_sec  = (time_t)(wait / UINT64_C(1000000000));
        t.tv_usec = (suseconds_t)(wait % UINT64_C(1000000000) / 1000);
        if (select(p->in + 1, &set, NULL, NULL, &t) <= 0)
            return;
        got = read(p->in, p->held + p->held_count, sizeof p->held - p->held_count);
        if (got <= 0)
            return;
        p->held_count += (size_t)got;
        wait = 0;
    }
}

/* A question put to the terminal and its answer looked for among what
 * comes back within a fifth of a second: an answer begins with `opens`
 * and ends with the byte `closes`. What is not the answer stays held, and
 * is keys. Answers where the answer's numbers begin, or NULL. */
static const char *asked(vidfrm_player *p, const char *question, const char *opens, char closes, size_t *len)
{
    uint64_t until = vidfrm_clock_now() + UINT64_C(200000000);
    size_t open_len = strlen(opens);

    if (!p->in_is_terminal)
        return NULL;
    put_all(p->out, question, strlen(question));
    for (;;) {
        uint64_t now = vidfrm_clock_now();
        size_t at, end;

        for (at = 0; at + open_len <= p->held_count; at++) {
            if (memcmp(p->held + at, opens, open_len) != 0)
                continue;
            for (end = at + open_len; end < p->held_count; end++)
                if (p->held[end] == (uint8_t)closes) {
                    static char answer[64];
                    size_t n = end - at - open_len;

                    if (n >= sizeof answer)
                        n = sizeof answer - 1;
                    memcpy(answer, p->held + at + open_len, n);
                    answer[n] = 0;
                    *len = n;
                    memmove(p->held + at, p->held + end + 1, p->held_count - end - 1);
                    p->held_count -= end + 1 - at;
                    return answer;
                }
        }
        if (now >= until)
            return NULL;
        heard(p, until - now);
    }
}

/* The window: its cells, and the pixels of a cell from the system where
 * it gives them, and from the terminal where it does not and the kind is
 * a picture. */
static void measured(vidfrm_player *p)
{
    struct winsize size;

    memset(&p->window, 0, sizeof p->window);
    memset(&size, 0, sizeof size);
    if (ioctl(p->out, TIOCGWINSZ, &size) == 0 && size.ws_col && size.ws_row) {
        p->window.columns = size.ws_col;
        p->window.rows    = size.ws_row;
        if (size.ws_xpixel && size.ws_ypixel) {
            p->window.cell_width  = size.ws_xpixel / size.ws_col;
            p->window.cell_height = size.ws_ypixel / size.ws_row;
        }
    } else {
        p->window.columns = 80;
        p->window.rows    = 24;
    }
    if (!p->window.cell_width && p->kind >= VIDFRM_KIND_SIXEL) {
        size_t len;
        const char *answer = asked(p, "\033[16t", "\033[6;", 't', &len);
        unsigned long high = 0, wide = 0;

        if (answer) {
            high = strtoul(answer, (char **)&answer, 10);
            if (*answer == ';')
                wide = strtoul(answer + 1, NULL, 10);
        }
        if (high && wide && high < 1000 && wide < 1000) {
            p->window.cell_width  = (uint32_t)wide;
            p->window.cell_height = (uint32_t)high;
        }
    }
}

static int roomed(vidfrm_player *p)
{
    size_t need = vidfrm_show_room(p->kind, &p->window);
    uint8_t *more;

    if (need <= p->room_size)
        return VIDFRM_OK;
    more = p->room ? vidfrm_more(p->room, need) : vidfrm_take(need);
    if (!more)
        return VIDFRM_E_MEMORY;
    p->room      = more;
    p->room_size = need;
    return VIDFRM_OK;
}

int vidfrm_player_begin(vidfrm_player **out, const vidfrm_show *show)
{
    vidfrm_player *p;
    vidfrm_said said;
    vidfrm_show how;
    int code;

    if (out)
        *out = NULL;
    if (!out || !show || show->size < sizeof show->size)
        return VIDFRM_E_ARGUMENT;
    memset(&how, 0, sizeof how);
    memcpy(&how, show, show->size < sizeof how ? show->size : sizeof how);
    if (!how.rate_upper && !how.rate_lower)
        how.rate_upper = 30;
    if (!how.rate_lower)
        how.rate_lower = 1;
    if (!how.rate_upper || how.out < 0 || how.in < 0)
        return VIDFRM_E_ARGUMENT;
    if (!how.out)
        how.out = 1;
    memset(&said, 0, sizeof said);
    said.is_terminal      = isatty(how.out);
    said.forced           = getenv("VIDEO_FRAMES_TERMINAL");
    said.term             = getenv("TERM");
    said.term_program     = getenv("TERM_PROGRAM");
    said.lc_terminal      = getenv("LC_TERMINAL");
    said.iterm_session_id = getenv("ITERM_SESSION_ID");
    said.kitty_window_id  = getenv("KITTY_WINDOW_ID");
    said.colorterm        = getenv("COLORTERM");
    said.tmux             = getenv("TMUX");
    said.no_color         = getenv("NO_COLOR");
    said.sixel            = -1;
    code = vidfrm_kind_known(&said);
    /* Nothing here to show a frame on, and not a byte is written. */
    if (code == VIDFRM_KIND_NONE)
        return VIDFRM_E_TERMINAL;
    if (playing)
        return VIDFRM_E_ARGUMENT;
    p = vidfrm_take(sizeof *p);
    if (!p)
        return VIDFRM_E_MEMORY;
    memset(p, 0, sizeof *p);
    p->out  = how.out;
    p->in   = how.in;
    p->kind = code;
    p->rate_upper = how.rate_upper;
    p->rate_lower = how.rate_lower;
    p->in_is_terminal = isatty(p->in) && tcgetattr(p->in, &p->found) == 0;
    playing = p;
    signals_taken();
    made_ready(p);
    if (p->kind == VIDFRM_KIND_ASK) {
        /* Its device attributes: a terminal that takes sixel has a 4
         * among them. */
        size_t len, i;
        const char *answer = asked(p, "\033[c", "\033[?", 'c', &len);

        said.sixel = 0;
        for (i = 0; answer && i < len; i++)
            if (answer[i] == '4' && (i == 0 || answer[i - 1] == ';') && (i + 1 == len || answer[i + 1] == ';'))
                said.sixel = 1;
        p->kind = vidfrm_kind_known(&said);
    }
    measured(p);
    code = roomed(p);
    if (code != VIDFRM_OK) {
        vidfrm_player_end(p);
        return code;
    }
    *out = p;
    return VIDFRM_OK;
}

int vidfrm_player_kind(const vidfrm_player *p)
{
    return p ? p->kind : VIDFRM_KIND_NONE;
}

void vidfrm_player_size(const vidfrm_player *p, uint32_t *width, uint32_t *height)
{
    if (width)
        *width = 0;
    if (height)
        *height = 0;
    if (p)
        vidfrm_show_sent(p->kind, &p->window, width, height);
}

uint32_t vidfrm_player_next(vidfrm_player *p)
{
    uint64_t due;

    /* Before a frame has been shown the first is due. */
    if (!p || !p->frames)
        return 0;
    /* Never one before the next in order: a caller that is early hands
     * over the next, and the player waits for its time. */
    due = vidfrm_clock_frame(vidfrm_clock_now() - p->began, p->rate_upper, p->rate_lower);
    if (due > p->frames)
        p->frames = due;
    return (uint32_t)p->frames;
}

int vidfrm_player_frame(vidfrm_player *p, const uint8_t *rgba, uint32_t width, uint32_t height, int *key)
{
    vidfrm_bytes out;
    uint64_t due, now;
    int code;

    if (key)
        *key = 0;
    if (!p || !rgba || !width || !height)
        return VIDFRM_E_ARGUMENT;
    /* A window whose size has changed is measured again. */
    if (window_changed) {
        window_changed = 0;
        came_back = 0;
        measured(p);
        code = roomed(p);
        if (code != VIDFRM_OK)
            return code;
        put_all(p->out, "\033[2J", 4);
    }
    vidfrm_bytes_begin(&out, p->room, p->room_size);
    /* The room is what this window takes, so the frame fits it. */
    (void)vidfrm_show_bytes(&out, p->kind, rgba, width, height, &p->window);
    /* No sooner than its time, counted from the first frame. One that is
     * ready late is shown at once. None is dropped here: a caller that
     * would keep time asks which frame is due, and draws that one. */
    now = vidfrm_clock_now();
    if (!p->frames)
        p->began = now;
    due = p->began + vidfrm_clock_due(p->frames, p->rate_upper, p->rate_lower);
    if (due > now)
        vidfrm_clock_wait(due - now);
    put_all(p->out, out.at, out.len);
    p->frames++;
    heard(p, 0);
    if (key)
        *key = vidfrm_keys_next(p->held, &p->held_count);
    return VIDFRM_OK;
}

void vidfrm_player_end(vidfrm_player *p)
{
    if (!p)
        return;
    put_back(p);
    signals_given_back();
    playing = NULL;
    vidfrm_give(p->room);
    vidfrm_give(p);
}

#elif !defined(_WIN32)

/* A system with no terminal of the kind played on. */
int vidfrm_player_begin(vidfrm_player **out, const vidfrm_show *show)
{
    if (out)
        *out = NULL;
    return out && show ? VIDFRM_E_TERMINAL : VIDFRM_E_ARGUMENT;
}

int vidfrm_player_kind(const vidfrm_player *p)
{
    (void)p;
    return VIDFRM_KIND_NONE;
}

void vidfrm_player_size(const vidfrm_player *p, uint32_t *width, uint32_t *height)
{
    (void)p;
    if (width)
        *width = 0;
    if (height)
        *height = 0;
}

int vidfrm_player_frame(vidfrm_player *p, const uint8_t *rgba, uint32_t width, uint32_t height, int *key)
{
    (void)p;
    (void)rgba;
    (void)width;
    (void)height;
    if (key)
        *key = 0;
    return VIDFRM_E_ARGUMENT;
}

uint32_t vidfrm_player_next(vidfrm_player *p)
{
    (void)p;
    return 0;
}

void vidfrm_player_end(vidfrm_player *p)
{
    (void)p;
}

#endif
