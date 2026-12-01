#include "piclock/terminal.h"

#include "piclock/config.h"
#include "piclock/wipe.h"

#include <string.h>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <io.h>
#define read_some(fd, to, room) _read((fd), (to), (unsigned)(room))
#else
#include <unistd.h>
#define read_some(fd, to, room) read((fd), (to), (room))
#endif

int piclock_terminal_line(int fd, char *buf, size_t cap, size_t *len)
{
    size_t have = 0;
    int answer = PICLOCK_TYPED_OK, got = 0;
    char one = '\0';

    *len = 0;
    if (!cap)
        return PICLOCK_TYPED_TOO_LONG;
    for (;;) {
        got = (int)read_some(fd, &one, 1);
        if (got != 1 || one == '\n')
            break;
        if (have + 1 < cap)
            buf[have++] = one;
        else
            answer = PICLOCK_TYPED_TOO_LONG;
    }
    if (got < 0)
        answer = PICLOCK_TYPED_NO_TERMINAL;
    else if (got == 0 && !have)
        answer = PICLOCK_TYPED_ENDED;
    if (have && buf[have - 1] == '\r')
        have--;
    buf[have] = '\0';
    piclock_wipe(&one, 1);
    if (answer != PICLOCK_TYPED_OK) {
        piclock_wipe(buf, cap);
        have = 0;
    }
    *len = have;
    return answer;
}

#if defined(_WIN32)

/* A person is at a console. The device that holds nothing is a device of
 * characters as a console is, and nobody is at it: the console is the one
 * that has a mode to give. */
int piclock_terminal_is(FILE *stream)
{
    DWORD mode = 0;
    int fd = stream ? _fileno(stream) : -1;

    if (fd < 0 || !_isatty(fd))
        return 0;
    return GetConsoleMode((HANDLE)_get_osfhandle(fd), &mode) ? 1 : 0;
}

int piclock_terminal_secret(const char *prompt, char *buf, size_t cap, size_t *len)
{
    (void)prompt;
    if (cap)
        buf[0] = '\0';
    *len = 0;
    return PICLOCK_TYPED_NO_TERMINAL;
}

#else

int piclock_terminal_is(FILE *stream)
{
    return stream && isatty(fileno(stream)) ? 1 : 0;
}

#ifdef PICLOCK_HAVE_TERMIOS
#include <fcntl.h>
#include <signal.h>
#include <termios.h>

/* The signals that would end the process or stop it with nothing shown. */
static const int taken[] = { SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGTSTP };
#define TAKEN (sizeof taken / sizeof taken[0])

static volatile sig_atomic_t came;

static void noted(int signal_number)
{
    came = signal_number;
}

/* All of what is written, however the system cuts it up. */
static void said(int fd, const char *words)
{
    size_t len = strlen(words), at = 0;
    ssize_t put = 1;

    while (at < len && put > 0) {
        put = write(fd, words + at, len - at);
        if (put > 0)
            at += (size_t)put;
    }
}

int piclock_terminal_secret(const char *prompt, char *buf, size_t cap, size_t *len)
{
    struct sigaction mine, was[TAKEN];
    struct termios shown, unseen;
    size_t have = 0, i;
    ssize_t got = 0;
    char one = '\0';
    int fd, answer = PICLOCK_TYPED_OK, sent;

    *len = 0;
    if (!cap)
        return PICLOCK_TYPED_TOO_LONG;
    buf[0] = '\0';
    fd = open("/dev/tty", O_RDWR | O_NOCTTY);
    if (fd < 0)
        return PICLOCK_TYPED_NO_TERMINAL;
    if (tcgetattr(fd, &shown) != 0) {
        close(fd);
        return PICLOCK_TYPED_NO_TERMINAL;
    }

    /* Taken without SA_RESTART, so that the read below comes back. */
    came = 0;
    memset(&mine, 0, sizeof mine);
    mine.sa_handler = noted;
    sigemptyset(&mine.sa_mask);
    for (i = 0; i < TAKEN; i++)
        sigaction(taken[i], &mine, &was[i]);

    unseen = shown;
    unseen.c_lflag &= ~(tcflag_t)ECHO;
    unseen.c_lflag |= (tcflag_t)ICANON;
    if (tcsetattr(fd, TCSAFLUSH, &unseen) != 0) {
        answer = PICLOCK_TYPED_NO_TERMINAL;
    } else {
        said(fd, prompt);
        for (;;) {
            got = read(fd, &one, 1);
            if (got != 1 || one == '\n')
                break;
            if (have + 1 < cap)
                buf[have++] = one;
            else
                answer = PICLOCK_TYPED_TOO_LONG;
        }
        if (got != 1 && !came)
            answer = PICLOCK_TYPED_ENDED;
        tcsetattr(fd, TCSAFLUSH, &shown);
        said(fd, "\n");
    }
    buf[have] = '\0';
    *len = have;
    piclock_wipe(&one, 1);

    for (i = 0; i < TAKEN; i++)
        sigaction(taken[i], &was[i], NULL);
    close(fd);
    sent = (int)came;
    if (sent) {
        /* The terminal is as it was. The signal now does what it was sent to
         * do, and if the process is still here afterwards it was stopped and
         * carried on, or the signal is one it ignores. */
        piclock_wipe(buf, cap);
        *len = 0;
        kill(getpid(), sent);
        answer = PICLOCK_TYPED_STOPPED;
    }
    if (answer != PICLOCK_TYPED_OK) {
        piclock_wipe(buf, cap);
        *len = 0;
    }
    return answer;
}

#else

int piclock_terminal_secret(const char *prompt, char *buf, size_t cap, size_t *len)
{
    (void)prompt;
    if (cap)
        buf[0] = '\0';
    *len = 0;
    return PICLOCK_TYPED_NO_TERMINAL;
}

#endif
#endif
