/* cli.h - the command: a directory, a file or bytes locked, unlocked,
 * verified, listed and rekeyed from a command line.
 *
 * It is the engine's own functions and no more: what it adds is names, a way
 * to be given clicks and a passphrase, sentences, and a status to end with
 * that a script can act on.
 *
 *   0  done
 *   1  what was offered does not open it
 *   2  the file is damaged, or is not a locked file
 *   3  refused, and nothing was made
 *   4  usage
 *   5  the machine: a file, memory or random bytes could not be had
 *
 * Everything it reads, writes and asks comes through a piclock_cli, so that
 * a test can stand in for the terminal and for a person. */
#ifndef PICLOCK_CLI_H
#define PICLOCK_CLI_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#include "piclock/clicks.h"
#include "piclock/words.h"

enum {
    PICLOCK_EXIT_DONE = 0,
    PICLOCK_EXIT_WRONG,
    PICLOCK_EXIT_DAMAGED,
    PICLOCK_EXIT_REFUSED,
    PICLOCK_EXIT_USAGE,
    PICLOCK_EXIT_MACHINE
};

/* What whoever picks clicks is asked. radius is the radius of a click on
 * this picture: the one a new lock will be given, or the one the file that
 * is being opened was locked with. A picker looks as closely as the radius
 * needs, so it is told the same one each time. enrol is 1 where the clicks
 * are new: they are then asked for twice, and the second set must fall
 * within radius of the first. count is how many a file takes, or 0 where
 * that is not known. zoom is 2, 4 or 8, or 0 for the picker's own choice.
 *
 * The picture is a file, image, or where image is NULL it is the len bytes
 * at bytes: a picture that was read out of a locked file has no file of its
 * own.
 *
 * Where a file takes several pictures each is asked for by itself: which
 * is the one this is, from 1, and of how many there are, both 0 where there
 * is one. Clicks that are new are then not asked for twice at once, since
 * the whole list is asked for and then the whole list again: enrol is 0,
 * again is 1 the second time, when count is how many the first time gave,
 * and whoever asks holds the second against the first. least is the fewest
 * clicks that may be all there are, where count is 0, and 0 for what one
 * picture alone takes. note is a sentence to be shown first, or NULL. */
typedef struct {
    const char    *image;
    int            enrol;
    uint32_t       radius;
    size_t         count;
    int            marks;
    uint32_t       zoom;
    const uint8_t *bytes;
    size_t         len;
    size_t         which, of;
    int            again;
    size_t         least;
    const char    *note;
} piclock_cli_asked;

/* Picks clicks: writes the first room of them and says how many there were.
 * PICLOCK_EXIT_DONE, or PICLOCK_EXIT_REFUSED when the person gave up, or
 * PICLOCK_EXIT_USAGE when there is no way here to ask, with why in words. */
typedef int (*piclock_cli_pick)(void *ctx, const piclock_cli_asked *asked,
                                piclock_click *clicks, size_t room, size_t *count,
                                piclock_text *why);

/* Asks for a passphrase where nothing typed is shown, as
 * piclock_terminal_secret does and with its answers. */
typedef int (*piclock_cli_typed)(void *ctx, const char *prompt, char *buf, size_t cap, size_t *len);

typedef struct {
    FILE             *in, *out, *err;
    int               in_is_terminal;
    piclock_cli_pick  pick;
    void             *pick_ctx;
    piclock_cli_typed typed;
    void             *typed_ctx;
    const char       *version;
} piclock_cli;

/* The world as a program started from a shell has it: its standard input,
 * output and error, the terminal for a passphrase, and the picker that
 * shows the picture in that terminal (picker.h), or none on a system that
 * has no way to. */
void piclock_cli_world(piclock_cli *world);

/* Runs one command. argv is what came after the program's own name, the
 * verb first. Returns the status to end with. Every click and passphrase it
 * held is wiped before it returns. */
int piclock_cli_run(const piclock_cli *world, int argc, const char *const *argv);

/* The text that --help prints. */
const char *piclock_cli_usage(void);

#endif
