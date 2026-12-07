/* The player on Windows: the console is asked to take escape codes. Where
 * it will, frames are shown as half blocks in 24 bit colour. Where it will
 * not, as characters. */
#include "vidfrm/show.h"

#ifdef _WIN32

#include <windows.h>
#include <conio.h>
#include <io.h>
#include <stdlib.h>
#include <string.h>

#ifndef ENABLE_VIRTUAL_TERMINAL_PROCESSING
#  define ENABLE_VIRTUAL_TERMINAL_PROCESSING 0x0004
#endif

struct vidfrm_player {
    HANDLE console;
    DWORD found;                /* the console's mode as it was */
    int kind, codes;
    vidfrm_window window;
    uint32_t rate_upper, rate_lower;
    uint64_t began, frames;
    uint8_t *room;
    size_t room_size;
};

static void said(vidfrm_player *p, const void *bytes, size_t count)
{
    const char *at = bytes;

    while (count) {
        DWORD took = 0;

        if (!WriteFile(p->console, at, (DWORD)(count > 0x10000 ? 0x10000 : count), &took, NULL) || !took)
            return;
        at    += took;
        count -= took;
    }
}

static void measured(vidfrm_player *p)
{
    CONSOLE_SCREEN_BUFFER_INFO info;

    memset(&p->window, 0, sizeof p->window);
    if (GetConsoleScreenBufferInfo(p->console, &info)) {
        p->window.columns = (uint32_t)(info.srWindow.Right - info.srWindow.Left + 1);
        p->window.rows    = (uint32_t)(info.srWindow.Bottom - info.srWindow.Top + 1);
    } else {
        p->window.columns = 80;
        p->window.rows    = 25;
    }
}

int vidfrm_player_begin(vidfrm_player **out, const vidfrm_show *show)
{
    vidfrm_player *p;
    vidfrm_show how;
    HANDLE console;
    DWORD mode;
    const char *forced = getenv("VIDEO_FRAMES_TERMINAL");
    int kind = vidfrm_kind_named(forced);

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
    if (!how.rate_upper)
        return VIDFRM_E_ARGUMENT;
    console = (HANDLE)_get_osfhandle(how.out ? how.out : 1);
    if (console == INVALID_HANDLE_VALUE || !GetConsoleMode(console, &mode) || kind == VIDFRM_KIND_NONE)
        return VIDFRM_E_TERMINAL;
    p = vidfrm_take(sizeof *p);
    if (!p)
        return VIDFRM_E_MEMORY;
    memset(p, 0, sizeof *p);
    p->console = console;
    p->found   = mode;
    p->codes   = SetConsoleMode(console, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING) != 0;
    p->kind    = p->codes ? VIDFRM_KIND_BLOCKS : VIDFRM_KIND_CHARACTERS;
    if (kind == VIDFRM_KIND_CHARACTERS || kind == VIDFRM_KIND_BLOCKS256 || (kind == VIDFRM_KIND_BLOCKS && p->codes))
        p->kind = kind;
    p->rate_upper = how.rate_upper;
    p->rate_lower = how.rate_lower;
    measured(p);
    p->room_size = vidfrm_show_room(p->kind, &p->window);
    p->room = vidfrm_take(p->room_size);
    if (!p->room) {
        SetConsoleMode(console, mode);
        vidfrm_give(p);
        return VIDFRM_E_MEMORY;
    }
    if (p->codes)
        said(p, "\033[?1049h\033[?25l\033[2J", 18);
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

int vidfrm_player_frame(vidfrm_player *p, const uint8_t *rgba, uint32_t width, uint32_t height, int *key)
{
    vidfrm_bytes out;
    uint64_t due, now;
    int code;

    if (key)
        *key = 0;
    if (!p || !rgba || !width || !height)
        return VIDFRM_E_ARGUMENT;
    vidfrm_bytes_begin(&out, p->room, p->room_size);
    code = vidfrm_show_bytes(&out, p->kind, rgba, width, height, &p->window);
    if (code != VIDFRM_OK)
        return code;
    now = vidfrm_clock_now();
    if (!p->frames)
        p->began = now;
    due = p->began + vidfrm_clock_due(p->frames, p->rate_upper, p->rate_lower);
    if (due > now)
        vidfrm_clock_wait(due - now);
    said(p, out.at, out.len);
    p->frames++;
    if (key && _kbhit())
        *key = _getch();
    return VIDFRM_OK;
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

void vidfrm_player_end(vidfrm_player *p)
{
    if (!p)
        return;
    if (p->codes)
        said(p, "\033[0m\033[?25h\033[?1049l", 18);
    SetConsoleMode(p->console, p->found);
    vidfrm_give(p->room);
    vidfrm_give(p);
}

int vidfrm_console_is_here(void)
{
    return 1;
}

#else

/* Not the system this file is for. The player of terminal.c is the one
 * that is built. */
int vidfrm_console_is_here(void)
{
    return 0;
}

#endif
