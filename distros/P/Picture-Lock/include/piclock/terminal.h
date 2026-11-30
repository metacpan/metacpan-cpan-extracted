/* terminal.h - the terminal a person is sitting at.
 *
 * Not a file that happens to be standard input: the terminal the process
 * was started from, which a person can type at while standard input comes
 * from somewhere else. */
#ifndef PICLOCK_TERMINAL_H
#define PICLOCK_TERMINAL_H

#include <stddef.h>
#include <stdio.h>

/* 1 when a stream is a terminal, else 0. */
int piclock_terminal_is(FILE *stream);

enum {
    PICLOCK_TYPED_OK = 0,
    PICLOCK_TYPED_NO_TERMINAL,   /* there is none, or none that will stop showing what is typed */
    PICLOCK_TYPED_TOO_LONG,      /* more than there is room for. The rest of the line was read and thrown away */
    PICLOCK_TYPED_ENDED,         /* the terminal ended before a line did */
    PICLOCK_TYPED_STOPPED        /* a signal came, and came back */
};

/* A line typed at the terminal with nothing of it shown: for a passphrase.
 * prompt is written first. What was typed is put in buf, which has room for
 * cap bytes, with a zero byte after it that *len does not count. The end of
 * the line is not part of it.
 *
 * A signal that would end or stop the process is taken while nothing is
 * shown: the terminal is put back as it was, buf is wiped, and the signal is
 * sent again so that it does what it was sent to do. A process that is ended
 * while it waits for a passphrase must not leave a terminal that shows
 * nothing. */
int piclock_terminal_secret(const char *prompt, char *buf, size_t cap, size_t *len);

/* One line read from a descriptor that is open, as a passphrase is handed
 * to a program by another: read a byte at a time, so that nothing after the
 * line is taken from whoever reads next. The same answers, but for
 * PICLOCK_TYPED_STOPPED, and PICLOCK_TYPED_NO_TERMINAL is a descriptor that
 * cannot be read. A carriage return before the end of the line is not part
 * of it. */
int piclock_terminal_line(int fd, char *buf, size_t cap, size_t *len);

#endif
